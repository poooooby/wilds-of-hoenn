-- The Battler role: the companion fights wild overworld Pokemon near the player.
--
--   idle     standing with the player; when everything is still and a wild
--            Pokemon is within `radius` cells of the PLAYER (and reachable), ->
--   chase    charges it quickly, cell by cell, to the cell beside it ->
--   fight    short turns (lib/ow_combat.lua: real moves, damage, PP); each turn
--            the attacker leans in, the blow lands with a hit flash + impact,
--            the target plays its hurt animation, the health bars drop ->
--   win      the knockout blow shows an effect of the finishing move's TYPE (a water
--            splash, flames, leaves, Fairy sparkles ... lib/finisher_fx.lua); the wild
--            Pokemon cries and sinks into the ground (a Ghost blow: fades) and is gone;
--            the Battler earns a share of the EXP ->  return -> idle
--   (exhausted) the Battler is at 1 HP / out of attacks: the wild Pokemon is
--            let go, the Battler runs back to the player, cries and shrinks
--            into them (retreat -> cry -> recall -> rest); it stays inside until
--            it is healed (rest -> emerge -> idle).
--
-- All motion is cosmetic and draw-time, like lib/follower_actions.lua and
-- lib/forager.lua: the engine owns the follower's real position. This module
-- keeps the Battler's WORLD pixel position (`wx`, `wy`) and reports it back as
-- an offset from the follower's own tile, in the same state shape:
--   { dx, dy, facing, moving, walkMul, anim, animSpeed, flash, away, popup }
-- Wild Pokemon are the SpawnManager's entities; the ones in a skirmish are
-- flagged `engaged` (so they stand still) and animated here.
local V = ...
-- this mod's translations (lib/tr.lua: English when lib/i18n.lua cannot be loaded)
local T = V.require("tr")
local tr = T.t
local Config = V.require("config")
local CellPath = V.require("cell_path")
local OwCombat = V.require("ow_combat")
local ActorRenderer = V.require("actor_renderer")
local HealthBar = V.require("health_bar")
local PopupText = V.require("popup_text")
local ForageSparkle = V.require("forage_sparkle")
local PartnerFx = V.require("partner_fx")
local FinisherFx = V.require("finisher_fx")
local PanelMarks = V.require("panel_marks")

local OverworldBattle = {}
OverworldBattle.__index = OverworldBattle

local CELL = 16

--- deps = {
---   combat = { battlerOf, moveRow, moveDamage, moveNumber, expGain, expApply, buildWild, rng }
---   targets() -> entities       wild Pokemon that may be fought (SpawnManager:fightTargets)
---   cellFree(x, y) -> bool      a creature can stand there
---   swimFree(x, y) -> bool      optional: a water cell it can swim through
---   occupied(x, y) -> bool      optional: a wild Pokemon is there
---   occupiedSet() -> set         optional: the same as a set keyed by CellPath.key (read
---                                once per target search instead of per cell)
---   defeat(id)                  remove a defeated wild Pokemon
---   chainRecord(species, result) optional: count a win toward a shiny chain
---   playCry(species)            the engine cry
---   playSe(name)                optional: an engine sound effect by SE_* name (the
---                               knockout's move sound; the game's SFX volume applies)
---   rng() -> [0,1)              optional
---   cfg                         optional (Config.OW_BATTLE)
--- }
function OverworldBattle.new(deps)
  local self = setmetatable({ deps = deps }, OverworldBattle)
  self.cfg = deps.cfg or Config.OW_BATTLE
  self.combatDeps = deps.combat
  self:reset()
  return self
end

function OverworldBattle:reset()
  -- one it knocked out (0 HP, sinking) never goes back to wandering: it is gone
  local ko = self.target
  if ko and ko.defeated and self.deps and self.deps.defeat then pcall(self.deps.defeat, ko.id) end
  self:_release()
  self.mode, self.t = "idle", 0
  self.wx, self.wy, self.dx, self.dy = nil, nil, 0, 0
  self.cooldown, self.scan = 0, 0
  self.facing = nil
  self.fight, self.turn, self.wild, self.target = nil, nil, nil, nil
  self.popup, self.popupAge = nil, 0
  self.popupQueue = {} -- labels waiting after the current one (Exp. Share level-ups, a find)
  self.drop = nil
  self.levelAge = nil
  self.hits = {}
  self.barA, self.barW = {}, {} -- the health bars' own state (HealthBar.track)
  self.finisher = nil
  self.awarded = nil -- (false from a knockout until its EXP is given: OverworldBattle:_award)
  self.barRaise = 0
  self.marks = {}
  self.flash = 0
  self.away = false
  self.path, self.pathIdx = nil, 0
  -- the first idle tick checks at once whether it is still too tired to come out (a map
  -- change or save load resets this Battler): otherwise it popped out of the player and
  -- went straight back in
  self.checkRest = true
end

--- A new map: everything resets, but a Pokemon it had already knocked out still pays its
--- EXP (the map changed while it was sinking away).
function OverworldBattle:mapChanged()
  local ko = self.target
  if ko and ko.defeated then pcall(self._award, self, self.env) end
  self:reset()
end

-- Frees the wild Pokemon this Battler had engaged (it goes back to wandering).
function OverworldBattle:_release()
  local e = self.target
  if e then
    e.engaged, e.owPose = false, nil
    if e.renderer then
      e.renderer.act = nil
      -- a knockout's tint / fade (lib/finisher_fx.lua) never outlives the fight
      if self.shadedBy == e then e.renderer.shade, e.renderer.alpha = nil, nil end
    end
  end
  self.shadedBy, self.koFades = nil, nil
  self:_clearAura()
  self.target = nil
end

--- Its job was taken away mid-skirmish (the Battler hotkey, the party menu): like running
--- from a battle. A wild Pokemon it was fighting runs off and disappears (`deps.runAway`;
--- no EXP), one it had already knocked out is simply gone (`deps.defeat`); one it was only
--- charging at is let go. Then everything resets.
function OverworldBattle:abandon()
  local e = self.target
  if e and (self.mode == "fight" or self.mode == "win") then
    local defeated = e.defeated or self.mode == "win"
    self.drop = nil -- nothing is bagged
    -- knocked out already: the EXP was earned (it only waited for the sink to end)
    if defeated then pcall(self._award, self, self.env) end
    self:_release()
    if defeated then
      if self.deps.defeat then pcall(self.deps.defeat, e.id) end
    elseif self.deps.runAway then
      pcall(self.deps.runAway, e)
    end
  end
  self:reset()
end

-- the level of the side making an effect (its size, lib/finisher_fx.lua scale): the
-- Battler's or the wild Pokemon's; nil when unknown
function OverworldBattle:_levelOf(isAlly)
  local mon = isAlly and (self.env and self.env.mon) or self.wild
  return mon and tonumber(mon.level) or nil
end

--- Where it is drawn now, as an offset from its place behind the player (px), for the
--- run home when its job is taken away; nil while it is in its ball or already there.
function OverworldBattle:homeOffset()
  if self.away then return nil end
  local dx, dy = self.dx or 0, self.dy or 0
  if dx == 0 and dy == 0 then return nil end
  return dx, dy
end

--- Away from its place (the follower menu must not open on it)?
function OverworldBattle:isBusy()
  return self.mode ~= "idle" or self.away or (self.dx or 0) ~= 0 or (self.dy or 0) ~= 0
end

-- ---------------------------------------------------------------- helpers

local function cheb(ax, ay, bx, by)
  return math.max(math.abs(ax - bx), math.abs(ay - by))
end

local DIRS = { right = { 1, 0 }, left = { -1, 0 }, down = { 0, 1 }, up = { 0, -1 } }
local function dirFacing(fromX, fromY, toX, toY)
  local dx, dy = toX - fromX, toY - fromY
  if math.abs(dx) >= math.abs(dy) then return dx >= 0 and "right" or "left" end
  return dy >= 0 and "down" or "up"
end

-- Moves (wx, wy) toward (tx, ty) by at most `speed` px, one axis at a time.
-- Returns true on arrival.
function OverworldBattle:_moveTo(tx, ty, speed)
  local ddx, ddy = tx - self.wx, ty - self.wy
  if ddx == 0 and ddy == 0 then return true end
  if ddx ~= 0 then
    self.wx = self.wx + math.max(-speed, math.min(speed, ddx))
    self.facing = ddx > 0 and "right" or "left"
  else
    self.wy = self.wy + math.max(-speed, math.min(speed, ddy))
    self.facing = ddy > 0 and "down" or "up"
  end
  return self.wx == tx and self.wy == ty
end

local exhaustedNow = OwCombat.exhausted

-- ---------------------------------------------------------------- targets

--- Where a wild Pokemon will be standing: the cell it is stepping into while it moves
--- (an engaged one finishes its step, lib/spawn_manager.lua), else its own.
local function restingCell(e)
  if e.moving and e.targetX then return e.targetX, e.targetY end
  return e.cellX, e.cellY
end
OverworldBattle._restingCell = restingCell

--- The nearest wild Pokemon within `radius` of the PLAYER that it can walk up to from
--- (fromX, fromY) -- its follower tile by default, the spot it just fought on when going
--- from one fight to the next.
function OverworldBattle:_findTarget(env, fromX, fromY)
  local cfg, deps = self.cfg, self.deps
  fromX, fromY = fromX or env.fx, fromY or env.fy
  -- it keeps to the ground it stands on: from land it fights land Pokemon, never swimming
  -- out to one in the water; while the player surfs (its own cell water, `swimFree`) it
  -- fights water Pokemon and never comes ashore
  local onWater = deps.swimFree ~= nil and deps.swimFree(fromX, fromY) == true
  -- the wild Pokemon's cells, gathered once for the whole search
  local occ = deps.occupiedSet and deps.occupiedSet()
  local key = CellPath.key
  local res = CellPath.search(fromX, fromY, {
    maxDepth = cfg.maxWalk,
    free = function(x, y)
      if occ then
        if occ[key(x, y)] then return false end
      elseif deps.occupied and deps.occupied(x, y) then
        return false
      end
      if onWater then return deps.swimFree(x, y) == true end
      return deps.cellFree(x, y) == true
    end,
  })
  local best, bestPath
  for _, e in ipairs(deps.targets()) do
    local ex, ey = restingCell(e)
    if (e.terrain == "water") == onWater and cheb(ex, ey, env.px, env.py) <= cfg.radius then
      -- the cell beside it that is nearest to walk to
      for _, s in ipairs(CellPath.STEPS) do
        local cx, cy = ex - s[1], ey - s[2] -- standing here, facing s
        local path = not (cx == env.px and cy == env.py) -- never on top of the player
          and CellPath.pathTo(res, cx, cy) or nil
        if path and (not bestPath or #path < #bestPath) then
          best, bestPath = e, path
          best._standX, best._standY = cx, cy
        end
      end
    end
  end
  return best, bestPath
end

function OverworldBattle:_engage(env, e, path)
  -- never a roaming legendary, however it got here: worn down or knocked out in a skirmish, the
  -- one there is would be lost (SpawnManager:fightTargets leaves it out already)
  if e.roamer then
    e.noFight = true
    return false
  end
  local c = self.combatDeps
  -- one fighter per wild Pokemon, kept on it (`owWild`): a second skirmish picks up its HP
  -- where the last left it, and walking into it starts the real battle with that HP and
  -- those IVs (lib/battle_trigger.lua onPlayerBumped)
  local wild = e.owWild or c.buildWild(e.species, e.level, e.personality, e.ivs)
  if not wild then
    e.noFight = true -- never try this one again
    return false
  end
  e.owWild = wild
  e.engaged = true
  self.target, self.wild = e, wild
  self.fight = OwCombat.new(env.mon, wild, c)
  self.shownAlly, self.shownWild = env.mon.hp, wild.hp
  self.barA, self.barW = {}, {}
  self.path, self.pathIdx = path, 1
  self.baseX, self.baseY = env.fx * CELL, env.fy * CELL
  self.mode, self.t = "chase", 0
  return true
end

-- ---------------------------------------------------------------- visuals

-- Animates the wild Pokemon of a skirmish (a PMD sheet, or the HGSS flap).
function OverworldBattle:_wildVisual(anim, speed, dx, dy, flash, sink)
  local e = self.target
  if not (e and e.renderer) then return end
  local r = e.renderer
  r.act = { dx = dx or 0, dy = dy or 0, flash = flash, sink = sink }
  if r.isPmd then
    r:advanceAs(anim or "idle", speed or 1)
    e.owPose = nil
  else
    self.wildClock = (self.wildClock or 0) + 1
    e.owPose = anim and ActorRenderer.idleFlapPose(self.wildClock, 4) or ActorRenderer.POSE_STAND
  end
end

local function leanOffset(dir, amount)
  local d = DIRS[dir] or DIRS.down
  return d[1] * amount, d[2] * amount
end

-- ---------------------------------------------------------------- the tick

local function state(self, env, t)
  t.dx, t.dy = self.wx - env.fpx, self.wy - env.fpy
  t.facing = t.facing or self.facing
  t.away = self.away
  if self.popup then
    local p = self.popupOut or {}
    self.popupOut = p
    p.text, p.age, p.kind, p.left = self.popup, self.popupAge, self.popupKind, self.cfg.popupTicks - self.popupAge
    t.popup = p
  end
  if self.flash > 0 then t.flash = self.flash / self.cfg.flashTicks end
  return t
end

--- One field tick. `env` = { still, fx, fy (follower cell), fpx, fpy (follower
--- tile px), px, py (player cell), mon (the Battler's party Pokemon),
--- renderer (the follower's, for sprite height) }.
--- Returns the state to draw, or nil while it just stands with the player.
function OverworldBattle:step(env)
  local cfg = self.cfg
  env = env or {}
  if not (env.mon and env.fpx) then
    if self.mode ~= "idle" then self:reset() end
    return nil
  end
  self.env = env
  if not self.wx then self.wx, self.wy = env.fpx, env.fpy end
  self.t = self.t + 1
  if self.flash > 0 then self.flash = self.flash - 1 end
  if self.popup then
    self.popupAge = self.popupAge + 1
    if self.popupAge >= cfg.popupTicks then
      self.popup = nil
      -- the next label waiting (an Exp. Share holder's level-up, a held item found)
      self:_nextPopup()
    end
  end
  for i = #self.hits, 1, -1 do
    self.hits[i].age = self.hits[i].age + 1
    if self.hits[i].age >= FinisherFx.HIT_TICKS then table.remove(self.hits, i) end
  end
  for i = #self.marks, 1, -1 do
    local m = self.marks[i]
    m.age = m.age + 1
    if m.age >= FinisherFx.MARK_TICKS then table.remove(self.marks, i) end
  end
  if self.drop then self.drop.age = self.drop.age + 1 end
  if self.levelAge then
    self.levelAge = self.levelAge + 1
    if self.levelAge >= PartnerFx.LEVEL_TICKS then self.levelAge = nil end
  end
  local fin = self.finisher
  if fin then
    fin.age = fin.age + 1
    if fin.age >= FinisherFx.TICKS then self.finisher = nil end
  end
  self.dx, self.dy = self.wx - env.fpx, self.wy - env.fpy
  if self.fight and self.wild then
    HealthBar.track(self.barA, self.shownAlly, env.mon.maxHp)
    HealthBar.track(self.barW, self.shownWild, self.wild.maxHp)
  end
  self:_tickBarRaise(env)

  -- a skirmish whose wild Pokemon vanished (the player started their own battle
  -- with it, it was despawned ...) is dropped
  local gone = self.target and (self.target.state ~= Config.STATE.AVAILABLE
    or (self.deps.alive and not self.deps.alive(self.target)))
  if gone then
    if self.mode == "chase" or self.mode == "fight" or self.mode == "win" then
      -- one it knocked out, gone before its sink ended: the EXP all the same
      if self.target.defeated then self:_award(env) end
      self.drop = nil -- nothing is bagged until it is picked up
      self:_release()
      self.fight, self.wild = nil, nil
      self.mode = "return"
    end
  end

  local handler = self["_mode_" .. self.mode]
  return handler and handler(self, env) or nil
end

-- idle: tracks the follower exactly; looks for a fight when everything is still
function OverworldBattle:_mode_idle(env)
  local cfg = self.cfg
  self.wx, self.wy = env.fpx, env.fpy
  self.dx, self.dy = 0, 0
  self.facing = nil
  if self.cooldown > 0 then self.cooldown = self.cooldown - 1 end
  self.scan = self.scan + 1
  local looking = self.scan >= cfg.scanEvery
  local checkRest = self.checkRest
  self.checkRest = false
  if (looking or checkRest) and exhaustedNow(env.mon, self.combatDeps) then
    -- carried over a save / map change: it cannot fight, so it stays inside
    self.mode, self.t, self.away = "rest", 0, true
    return state(self, env, { moving = false })
  end
  if not env.still or self.cooldown > 0 then
    if looking then self.scan = 0 end
    if self.popup then return state(self, env, { moving = false }) end
    return nil
  end
  if looking then
    self.scan = 0
    if OwCombat.canFight(env.mon, self.combatDeps, cfg) then
      local e, path = self:_findTarget(env)
      if e and path then
        if self:_engage(env, e, path) then return self:_mode_chase(env) end
      end
    end
  end
  if self.popup then return state(self, env, { moving = false }) end
  return nil
end

function OverworldBattle:_mode_chase(env)
  local cfg = self.cfg
  -- the player walked on: a Pokemon now well outside their reach is let go, and it comes back
  local e = self.target
  if e and env.px then
    local ex, ey = restingCell(e)
    if cheb(ex, ey, env.px, env.py) > cfg.radius + (cfg.chainSlack or 0) then
      self:_release()
      self.fight, self.wild = nil, nil
      self.mode, self.t = "return", 0
      return self:_mode_return(env)
    end
  end
  local path = self.path
  if not path or #path == 0 then
    self.mode, self.t = "fight", 0
    return self:_mode_fight(env)
  end
  local c = path[self.pathIdx]
  if self:_moveTo(c[1] * CELL, c[2] * CELL, cfg.chaseSpeed) then
    if self.pathIdx >= #path then
      self.baseX, self.baseY = self.wx, self.wy
      self.mode, self.t, self.turn = "fight", 0, nil
      self.facing = dirFacing(self.wx, self.wy, self.target.px, self.target.py)
      return state(self, env, { moving = false })
    end
    self.pathIdx = self.pathIdx + 1
  end
  return state(self, env, { moving = true, walkMul = cfg.walkMul })
end

function OverworldBattle:_mode_fight(env)
  local cfg = self.cfg
  local e = self.target
  if not self.turn then
    local ev = self.fight:turn()
    if not ev then
      return self:_finishFight(env)
    end
    self.turnCount = (self.turnCount or 0) + 1
    self.turn = { ev = ev, t = 0 }
    -- the move's look while it is used (lib/finisher_fx.lua moveParticles): its type, and
    -- whether it makes contact (a lunge with a trail) or not (a projectile)
    local c = self.combatDeps
    local row = c.moveRow and ev.moveId and c.moveRow(ev.moveId)
    if row and not ev.skipped then
      self.turn.kind, self.turn.contact = FinisherFx.kindFor(row.type), row.contact ~= false
    end
  end
  local turn = self.turn
  turn.t = turn.t + 1
  local ev = turn.ev
  local attackerIsAlly = ev.actor == "ally"

  -- directions: from each side to the other
  local toWild = dirFacing(self.baseX, self.baseY, e.px, e.py)
  local toAlly = dirFacing(e.px, e.py, self.baseX, self.baseY)
  e.facing = toAlly
  self.facing = toWild

  -- the lean: out during the wind-up, back during the recovery
  local lean
  if turn.t <= cfg.windup then
    lean = cfg.lunge * (turn.t / cfg.windup)
  else
    lean = cfg.lunge * math.max(0, 1 - (turn.t - cfg.windup) / (cfg.turnTicks - cfg.windup))
  end

  -- the blow lands
  if turn.t == cfg.windup and not ev.skipped then
    if ev.hit and attackerIsAlly and ev.result == "win" then
      -- the knockout: the finishing move's type effect instead of the plain impact; at 0 HP
      -- it can no longer be met (SpawnManager:entityAt skips it) while it sinks away
      e.defeated = true
      self.awarded = false
      self:_startFinisher(ev, e)
      self.wildFlash = cfg.flashTicks
    elseif ev.hit then
      local defenderIsWild = attackerIsAlly
      local hx, hy = self.baseX, self.baseY
      if defenderIsWild then hx, hy = e.px, e.py end
      -- a burst of the move's type sized by how well it landed, and the real battle's hit
      -- sound for it (lib/finisher_fx.lua)
      local c = self.combatDeps
      local row = c.moveRow and ev.moveId and c.moveRow(ev.moveId)
      local power = FinisherFx.powerFor(ev.effectiveness)
      self.hits[#self.hits + 1] = { x = hx, y = hy, age = 0, level = self:_levelOf(attackerIsAlly),
        seed = self.turnCount,
        kind = FinisherFx.kindFor(row and row.type), power = power, crit = ev.critical == true }
      local se = FinisherFx.hitSound(ev.effectiveness)
      if se and self.deps.playSe then pcall(self.deps.playSe, se) end
      if defenderIsWild then
        self.wildFlash = cfg.flashTicks
      else
        self.flash = cfg.flashTicks
      end
    end
    self.shownAlly, self.shownWild = ev.allyHp, ev.wildHp
  end
  if self.wildFlash and self.wildFlash > 0 then self.wildFlash = self.wildFlash - 1 end

  -- positions this tick
  local allyLeanX, allyLeanY, wildLeanX, wildLeanY = 0, 0, 0, 0
  if attackerIsAlly then allyLeanX, allyLeanY = leanOffset(toWild, lean)
  else wildLeanX, wildLeanY = leanOffset(toAlly, lean) end
  -- ... and the one hit is knocked back
  if ev.hit and not ev.skipped and turn.t >= cfg.windup then
    local back = FinisherFx.recoil(turn.t - cfg.windup, (ev.effectiveness or 1) > 1 or ev.critical)
    if attackerIsAlly then wildLeanX, wildLeanY = leanOffset(toWild, back)
    else allyLeanX, allyLeanY = leanOffset(toAlly, back) end
  end
  self.wx, self.wy = self.baseX + allyLeanX, self.baseY + allyLeanY

  local allyAnim, wildAnim
  if attackerIsAlly then allyAnim = "attack" elseif self.flash > 0 then allyAnim = "hurt" end
  if not attackerIsAlly then wildAnim = "attack" elseif (self.wildFlash or 0) > 0 then wildAnim = "hurt" end
  local flashRatio = (self.wildFlash or 0) / cfg.flashTicks
  self:_wildVisual(wildAnim, cfg.attackSpeed, wildLeanX, wildLeanY, flashRatio, nil)

  -- the attacker glows its move's colour over the wind-up
  local attackerR = attackerIsAlly and env.renderer or e.renderer
  local aura = turn.kind and FinisherFx.auraShade(turn.kind, turn.t, cfg.windup)
  if aura and attackerR and self.shadedBy ~= e then
    attackerR.shade, self.auraOn = aura, attackerR
  else
    self:_clearAura()
  end

  if turn.t >= cfg.turnTicks then self.turn = nil end
  return state(self, env, { moving = false, anim = allyAnim or "idle", animSpeed = cfg.attackSpeed,
    bounce = allyAnim ~= nil, flapTicks = 4 })
end

--- The knockout blow's effect: the finishing move's type (lib/finisher_fx.lua), on the
--- defeated Pokemon's tile; its tint goes on the Pokemon while it goes down.
function OverworldBattle:_startFinisher(ev, e)
  local c = self.combatDeps
  local row = c.moveRow and ev.moveId and c.moveRow(ev.moveId)
  local kind = FinisherFx.kindFor(row and row.type)
  self.finisher = { kind = kind, age = 0, x = e.px, y = e.py, level = self:_levelOf(true) }
  self:_rollDrop(e)
  -- a mark left on the ground (never on water; one per tile, the newest)
  if FinisherFx.leavesMark(kind) and e.terrain ~= "water" then
    for i = #self.marks, 1, -1 do
      if self.marks[i].x == e.px and self.marks[i].y == e.py then table.remove(self.marks, i) end
    end
    self.marks[#self.marks + 1] = { kind = kind, age = 0, x = e.px, y = e.py, elevation = e.elevation }
  end
  local recipe = FinisherFx.recipe(kind)
  self.koFades = recipe.fade == true -- outlives the drawn effect: the whole win
  if recipe.se and self.deps.playSe then pcall(self.deps.playSe, recipe.se) end
  if e.renderer and recipe.shade then
    e.renderer.shade = recipe.shade
    self.shadedBy = e
  end
end

-- The knockout may shake loose the wild Pokemon's held item: `dropChance` % of knockouts
-- (the Battler's ability can raise it: `dropByAbility`, Super Luck / Compound Eyes 50,
-- Pickpocket / Magician 100), of the item it was seen holding (`e.heldItem`, rolled the
-- game's way as it appeared -- what Frisk shows; a spawn without one: the game's roll now).
-- Only an item that fits in the bag drops; it is bagged when the Battler picks it up.
function OverworldBattle:_rollDrop(e)
  self.drop = nil
  local d = self.deps
  if not d.bagAdd then return end
  local rng = d.rng or math.random
  local ability = self.env and self.env.ability
  local chance = (ability and self.cfg.dropByAbility and self.cfg.dropByAbility[ability])
    or self.cfg.dropChance or 0
  if rng(1, 100) > chance then return end
  local ok, item
  if e.heldRolled then
    ok, item = true, e.heldItem
  elseif d.heldItem then
    ok, item = pcall(d.heldItem, e.species)
  end
  if not (ok and item) then return end
  if d.bagCanAdd and not d.bagCanAdd(item) then return end
  -- it lands a little toward the Battler, in front of the fallen Pokemon (on its own tile
  -- the sprite would hide the glint)
  local function toward(a, b) return (b > a and 1) or (b < a and -1) or 0 end
  local bx, by = self.baseX or e.px, self.baseY or e.py
  self.drop = { item = item, age = 0, elevation = e.elevation, sortY = e.py + 1,
    x = e.px + toward(e.px, bx) * 6, y = e.py + toward(e.py, by) * 6 + 3 }
end

-- Picks the dropped item up: into the bag, "Found X!" after the EXP label.
function OverworldBattle:_pickUpDrop()
  local drop = self.drop
  self.drop = nil
  if not drop then return end
  local ok, added = pcall(self.deps.bagAdd, drop.item, 1)
  if not (ok and added) then return end
  local name = self.deps.itemName and self.deps.itemName(drop.item) or tr("an item")
  self.popupQueue[#self.popupQueue + 1] = { text = tr("Found %s!", tostring(name)), sound = true, kind = "found" }
end

-- Shows the first queued label (its sound, if it has one). False when none is waiting.
function OverworldBattle:_nextPopup()
  local nxt = table.remove(self.popupQueue, 1)
  if not nxt then return false end
  self.popup, self.popupAge, self.popupKind = nxt.text, 0, nxt.kind
  if nxt.sound and self.deps.playFound then pcall(self.deps.playFound) end
  return true
end

-- Gives one Pokemon its part of a win: none while it waits for the player to learn a move or
-- evolve (lib/level_ready.lua: another level on top could skip one of those); a level gained
-- is reported to the owner, which asks the player (`holder`: an Exp. Share holder's, whose
-- screens open by themselves -- lib/holder_ready.lua). Returns the engine's result (nil when it
-- gave none) and whether any EXP was given.
function OverworldBattle:_giveExp(mon, amount, holder)
  if amount <= 0 or (self.deps.expFrozen and self.deps.expFrozen(mon)) then return nil, false end
  local result = self.combatDeps.expApply(mon, amount)
  if result and result.toLevel and result.fromLevel and result.toLevel > result.fromLevel
    and self.deps.levelUp then
    pcall(self.deps.levelUp, mon, result.fromLevel, result.toLevel, holder)
  end
  return result, true
end

-- Takes the wind-up glow off whoever had it.
function OverworldBattle:_clearAura()
  local r = self.auraOn
  if r then
    if r ~= (self.shadedBy and self.shadedBy.renderer) then r.shade = nil end
    self.auraOn = nil
  end
end

-- A knockout's rewards, once per knockout: the EXP (shared with the party's Exp. Share
-- holders the way a real battle shares it; their level-ups queued as labels) and a count
-- toward a shiny chain. Given when the fallen Pokemon has sunk away -- or earlier, when it
-- leaves before that (a map change, a job change, despawned). Returns the Battler's own
-- label ("+N EXP" / "Lv.N!") or nil.
function OverworldBattle:_award(env)
  local e = self.target
  if self.awarded ~= false or not (e and self.wild) then return nil end
  self.awarded = true
  env = env or self.env or {}
  local text
  if env.mon then
    local pool = OwCombat.expReward(self.wild, self.combatDeps, self.cfg.expShare)
    local party = self.deps.partyMons and self.deps.partyMons() or nil
    local parts = OwCombat.expSplit(pool, env.mon, party, self.deps.holdsExpShare)
    for i, part in ipairs(parts) do
      -- (Black / White: a share is worth less to a Pokemon far above the foe's level)
      if part.amount > 0 and self.combatDeps.expScale then
        part.amount = self.combatDeps.expScale(part.mon, part.amount, self.wild.level)
      end
      local result, given = self:_giveExp(part.mon, part.amount, i > 1)
      local levelled = result and result.toLevel and result.fromLevel and result.toLevel > result.fromLevel
      if i == 1 then
        if given then text = tr("+%d EXP", math.floor(part.amount)) end
        if levelled then
          text = tr("Lv.%d!", math.floor(result.toLevel))
          self.levelAge = 0 -- a gold ring and sparkles round it (lib/partner_fx.lua)
        end
      elseif levelled then
        -- a holder grew a level: its own label after the Battler's
        local name = self.deps.displayName and self.deps.displayName(part.mon) or "?"
        self.popupQueue[#self.popupQueue + 1] = { text = tr("%s Lv.%d!", tostring(name), math.floor(result.toLevel)), kind = "up" }
      end
    end
  end
  -- an overworld win counts toward a shiny chain like a battle won
  if self.deps.chainRecord then pcall(self.deps.chainRecord, e.species, "win") end
  return text
end

function OverworldBattle:_finishFight(env)
  local result = self.fight and self.fight:outcome()
  if result == "win" then
    self.mode, self.t, self.cried = "win", 0, false
    return self:_mode_win(env)
  end
  -- exhausted (or any other end): let the wild Pokemon go, run home
  self:_release()
  self.fight, self.wild = nil, nil
  self.mode, self.t = "retreat", 0
  return self:_mode_retreat(env)
end

function OverworldBattle:_mode_win(env)
  local cfg = self.cfg
  local e = self.target
  if not e then
    self.mode = "return"
    return self:_mode_return(env)
  end
  if not self.cried then
    self.cried = true
    if self.deps.playCry then self.deps.playCry(e.species) end
  end
  self.wx, self.wy = self.baseX, self.baseY
  local sink = 0
  if self.t > cfg.winPause then sink = math.min(1, (self.t - cfg.winPause) / cfg.sinkTicks) end
  -- it keels over where it stood (Faint art, on land), then lies there while it sinks
  local r = e.renderer
  local down = (r and r.isPmd and not r.swimming and r.info and r.info.faint) and "faint" or "idle"
  -- a Ghost-type knockout: it fades away where it stood instead of sinking
  if self.koFades and r then
    r.alpha = 1 - sink
    self.shadedBy = e
    self:_wildVisual(down, 1, 0, 0, nil, nil)
  else
    self:_wildVisual(down, 1, 0, 0, nil, sink)
  end
  if sink >= 1 then
    -- gone; the EXP
    local text = self:_award(env)
    local id = e.id
    self:_release()
    if self.deps.defeat then self.deps.defeat(id) end
    self.fight, self.wild = nil, nil
    self.popup, self.popupAge, self.popupKind = text, 0, "exp"
    self:_pickUpDrop()
    -- no EXP label of its own: the next one waiting shows at once
    if not self.popup then self:_nextPopup() end
    self.mode, self.t = "between", 0
    return state(self, env, { moving = false })
  end
  return state(self, env, { moving = false, bounce = false })
end

-- after a win: a beat where it stood, then straight on to the next wild Pokemon near the
-- player (searched from this spot), or home when none is left or it is worn out
function OverworldBattle:_mode_between(env)
  local cfg = self.cfg
  self.wx, self.wy = self.baseX, self.baseY
  if self.t < (cfg.chainPause or 0) then return state(self, env, { moving = false }) end
  if env.px and OwCombat.canFight(env.mon, self.combatDeps, cfg) then
    local fromX, fromY = math.floor(self.baseX / CELL + 0.5), math.floor(self.baseY / CELL + 0.5)
    local e, path = self:_findTarget(env, fromX, fromY)
    if e and path and self:_engage(env, e, path) then
      self.baseX, self.baseY = fromX * CELL, fromY * CELL
      return self:_mode_chase(env)
    end
  end
  self.mode, self.t = "return", 0
  return self:_mode_return(env)
end

-- run back to the follower's own tile
function OverworldBattle:_mode_return(env)
  local cfg = self.cfg
  if self:_moveTo(env.fpx, env.fpy, cfg.chaseSpeed) then
    self.mode, self.t, self.cooldown = "idle", 0, cfg.cooldown
    self.dx, self.dy, self.facing = 0, 0, nil
    return state(self, env, { moving = false })
  end
  return state(self, env, { moving = true, walkMul = cfg.walkMul })
end

function OverworldBattle:_mode_retreat(env)
  local cfg = self.cfg
  if self:_moveTo(env.fpx, env.fpy, cfg.chaseSpeed) then
    self.mode, self.t, self.cried = "cry", 0, false
    return self:_mode_cry(env)
  end
  return state(self, env, { moving = true, walkMul = cfg.walkMul })
end

function OverworldBattle:_mode_cry(env)
  local cfg = self.cfg
  self.wx, self.wy = env.fpx, env.fpy
  if not self.cried then
    self.cried = true
    if self.deps.playCry then self.deps.playCry(env.mon.species) end
  end
  if self.t >= cfg.cryPause then
    self.mode, self.t, self.away = "rest", 0, true -- the adapter shrinks it into the player
  end
  return state(self, env, { moving = false })
end

-- inside the player until healed at all: out again by the rule that sent it in, the one a map
-- change goes by too. (It waited for `resumeFrac` of its HP before: after a small Potion it
-- stayed gone until the next map brought it out.) Below that it walks along without fighting.
function OverworldBattle:_mode_rest(env)
  local cfg = self.cfg
  self.wx, self.wy = env.fpx, env.fpy
  self.away = true
  if self.t % cfg.restCheck == 0 and not exhaustedNow(env.mon, self.combatDeps) then
    self.mode, self.t, self.away = "emerge", 0, false
  end
  return state(self, env, { moving = false })
end

function OverworldBattle:_mode_emerge(env)
  local cfg = self.cfg
  self.wx, self.wy = env.fpx, env.fpy
  if self.t >= cfg.recallTicks then
    self.mode, self.t, self.cooldown = "idle", 0, cfg.cooldown
  end
  return state(self, env, { moving = false })
end

-- ---------------------------------------------------------------- overlays

--- How high a health bar floats: just over the top of the art as drawn (`headLift`, the
--- highest point any Walk / Idle frame reaches, Species Sizes included -- what the emotes
--- and shiny sparkle use), `HEAD_GAP` px of air between. Pure; for testing.
local HEAD_GAP = 2
function OverworldBattle.barLift(r)
  local h = r and ((r.headLift and r:headLift()) or (r.visualHeight and r:visualHeight()))
  h = tonumber(h) or 20
  return math.max(10, math.min(96, h)) + HEAD_GAP
end

--- How many px the Battler's own health bar has to rise to clear the wild one's: two
--- fighters side by side at about the same height would draw their bars over each other,
--- so the Battler's goes on top, a row of air between. 0 when they do not touch.
--- (ax, ay) / (wx, wy) = the fighters' tiles (world px), lifts from `barLift`. Pure.
local BAR_W, BAR_H = HealthBar.WIDTH + 4, HealthBar.HEIGHT
function OverworldBattle.barRaise(ax, ay, aLift, wx, wy, wLift)
  if not (ax and ay and wx and wy) then return 0 end
  local aTop, wTop = ay - aLift, wy - wLift
  if math.abs(ax - wx) >= BAR_W or math.abs(aTop - wTop) > BAR_H then return 0 end
  return math.max(0, aTop - (wTop - BAR_H - 1))
end

-- Eases `barRaise` toward where the Battler's bar has to sit: quickly, but never a jump.
function OverworldBattle:_tickBarRaise(env)
  local e = self.target
  local goal = 0
  if self.fight and e and (self.mode == "fight" or self.mode == "chase" or self.mode == "win") then
    goal = OverworldBattle.barRaise(self.wx, self.wy, OverworldBattle.barLift(env.renderer),
      e.px, e.py, OverworldBattle.barLift(e.renderer))
  end
  local cur = self.barRaise or 0
  local diff = goal - cur
  if math.abs(diff) <= 0.5 then
    self.barRaise = goal
  else
    self.barRaise = cur + diff * (self.cfg.barEase or 0.3)
  end
end

-- where a pipeline stands each actor up as a panel (Papermon), an effect drawn in code stands on
-- the feet of whoever it is over (lib/panel_marks.lua; no-op otherwise)
local function panelK(r) return (r and r.panelFactor and r:panelFactor()) or 1 end

--- Health bars, hit effects and the "+EXP" label as field actors.
function OverworldBattle:collectActors(actors)
  local env = self.env
  if not env or not self.wx then return end
  local from = #actors + 1
  self:_collectActors(actors)
  if #actors < from or not PanelMarks.on() then return end
  local e = self.target
  for i = from, #actors do
    local a = actors[i]
    if type(a) == "table" and a.draw and a._ow then
      local o = a._ow
      PanelMarks.mark(a, o[1] + 8, o[2] + 16, o[3], o[4], o[5], o[6], o[7])
    end
  end
  -- the rest (sparkles, ground marks, hits) over the target's feet, or the Battler's
  local ox, oy = (e and e.px) or self.wx, (e and e.py) or self.wy
  PanelMarks.markAll(actors, from, ox + 8, oy + 16, 40, panelK(e and e.renderer), 96)
end

local UNDER = PanelMarks.UNDER
local function noteOwner(a, x, y, lift, k, body, width, room)
  if a and PanelMarks.on() then a._ow = a._ow or {} local o = a._ow o[1], o[2], o[3], o[4], o[5], o[6], o[7] = x, y, lift, k, body, width, room end
  return a
end

function OverworldBattle:_collectActors(actors)
  local env = self.env
  -- (the bars stay up into a knockout: the wild one's runs out, then both go)
  local fade = self.mode == "win" and math.max(0, 1 - math.max(0, self.t - 24) / 12) or 1
  local fighting = self.fight ~= nil and self.wild and fade > 0
    and (self.mode == "fight" or self.mode == "chase" or self.mode == "win")
  if fighting and self.target then
    local e = self.target
    local allyLift = OverworldBattle.barLift(env.renderer) + math.floor((self.barRaise or 0) + 0.5)
    actors[#actors + 1] = noteOwner(HealthBar.actor(self.wx, self.wy, self.shownAlly, env.mon.maxHp,
      allyLift, 3, 1, self.barA, fade), self.wx, self.wy, allyLift, panelK(env.renderer), false)
    local wildLift = OverworldBattle.barLift(e.renderer)
    actors[#actors + 1] = noteOwner(HealthBar.actor(e.px, e.py, self.shownWild, self.wild.maxHp,
      wildLift, 3, 2, self.barW, fade), e.px, e.py, wildLift, panelK(e.renderer), false)
  end
  if self.levelAge then
    local a = PartnerFx.actor(PartnerFx.levelUpParts(self.levelAge), self.wx, self.wy,
      OverworldBattle.barLift(env.renderer) - 2, 3, 1)
    if a then actors[#actors + 1] = noteOwner(a, self.wx, self.wy + UNDER,
      OverworldBattle.barLift(env.renderer) + UNDER, panelK(env.renderer), true, nil, 36) end
  end
  local drop = self.drop
  if drop and drop.age >= (self.cfg.dropShowAt or 0) then
    local a = ForageSparkle.actor(drop.x, drop.y, drop.age - (self.cfg.dropShowAt or 0), drop.elevation or 3, 7)
    a.sortY = math.max(a.sortY, drop.sortY or a.sortY) -- over the fallen Pokemon's feet
    actors[#actors + 1] = a
  end
  for i, m in ipairs(self.marks) do
    local a = FinisherFx.markActor(m.kind, m.age, m.x, m.y, m.elevation or 3, i)
    if a then actors[#actors + 1] = a end
  end
  local turn = self.turn
  if turn and turn.kind and self.target and self.mode == "fight" then
    local e = self.target
    local ax, ay, tx, ty = self.baseX, self.baseY, e.px, e.py
    if turn.ev.actor ~= "ally" then ax, ay, tx, ty = e.px, e.py, self.baseX, self.baseY end
    if ax and tx then
      local a = FinisherFx.moveActor(turn.kind, turn.contact, turn.t, self.cfg.windup, ax, ay,
        tx - ax, ty - ay, self.cfg.lunge, 3, 1, self:_levelOf(turn.ev.actor == "ally"))
      -- (the panel spans both fighters: centred between them, on the lower one's feet)
      if a then actors[#actors + 1] = noteOwner(a, (ax + tx) / 2, math.max(ay, ty) + UNDER, 48 + UNDER, 1, true, PanelMarks.MAX) end
    end
  end
  for i, h in ipairs(self.hits) do
    local sp = FinisherFx.hitActor(h.kind, h.age, h.x, h.y, h.power, h.crit, 3, i, h.level, h.seed)
    if sp then actors[#actors + 1] = noteOwner(sp, h.x, h.y + UNDER, 40 + UNDER, 1, true, 96) end
  end
  local fin = self.finisher
  if fin then
    local a = FinisherFx.actor(fin.kind, fin.age, fin.x, fin.y, 3, 0, fin.level)
    -- (lightning comes from high up)
    if a then actors[#actors + 1] = noteOwner(a, fin.x, fin.y + UNDER, 56 + UNDER, 1, true, PanelMarks.MAX, 56) end
  end
end

return OverworldBattle
