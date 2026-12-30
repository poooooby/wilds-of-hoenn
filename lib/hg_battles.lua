-- The mod's own two wild battles in HeartGold / SoulSilver, bent out of the engine's plain wild
-- battle for its length (the Gen 3 ones are in lib/engine_patch.lua; the rules they share are in
-- lib/wild_herd.lua and lib/wild_double.lua):
--
--   herd    the leader of a group is fought, the rest of it stands behind it on the field:
--           drawn before the leader, painted onto the scenery while a move's pictures play
--           (the engine paints the whole field anew then), fleeing once it is caught or down
--   double  a sea bird and the fish it caught, both at once: the engine's trainer-doubles
--           layout with no trainer
--
-- What belongs to the battle is set on the battle object itself (its class is untouched); the
-- few drawing functions wrapped are put back when it ends.
local V = ...
local HgMons = V.require("hg_mons")
local load = HgMons.load
local B = "src.core.game4.battle."

local HgBattles = {}

local current -- { battle, kind, undo = {} } while one runs
local floor, max, min = math.floor, math.max, math.min

local warn = function() end
function HgBattles.onError(fn) warn = fn end

local function wrap(run, path, name, make)
  local m = load(path)
  local first = m and m[name]
  if type(first) ~= "function" then error("the engine has no " .. path .. "." .. name, 0) end
  local ours = make(first)
  local mine = function(...)
    if current == run then return ours(...) end
    return first(...)
  end
  m[name] = mine
  run.undo[#run.undo + 1] = function() if m[name] == mine then m[name] = first end end
end

--- Takes down whatever this module set up (also when a battle never opened).
function HgBattles.stop()
  local run = current
  current = nil
  if not run then return end
  for i = #run.undo, 1, -1 do run.undo[i]() end
  if run.canvas then run.canvas:release() run.canvas = nil end
end

-- ------- herd ------------------------------------------------------------------------

-- Gen 3's stat names in this engine
local STATS = { spAtk = "specialAttack", spDef = "specialDefense" }
HgBattles.STATS = STATS

local GROUND = 90      -- the line a foe's feet are on (its picture is 80 px about y = 50)
local WIDER = 256 / 240 -- WildHerd's places are for a 240 px wide screen

--- How dark (0 .. 1) the group still is while the leader comes out of the dark. Pure.
function HgBattles.dusk(anim)
  if type(anim) ~= "table" or anim.kind ~= "entrance" or not anim.entry then return 1 end
  return 1 - max(0, min(8, math.ceil(anim.entry - anim.frame))) / 16
end

local function drawHerd(run, g)
  local b, WildHerd = run.battle, run.rules
  local Portrait, Motion, Anim = load(B .. "Portrait"), load(B .. "MotionView"), load(B .. "Animation")
  local foe = run.leader
  local a = b.anim
  local entering = a and a.kind == "entrance"
  if not entering and not run.since then run.since = b.time end
  local tick = run.since and floor((b.time - run.since) * 60) or 0
  if not run.gone and (b.caughtBall or Anim.fallen(b, foe)) then run.gone = b.time end
  local fleeing = run.gone and floor((b.time - run.gone) * 60)

  local style = WildHerd.styleOf(run.kind)
  local slots = WildHerd.slots(#run.herd, false, run.kind)
  local center = Anim.center(b, foe).x - Motion.slide(b)
  local dark = style.shade * HgBattles.dusk(a)
  local r0, g0, b0, a0 = g.getColor()
  for k, m in ipairs(run.herd) do
    local at, p = slots[k], run.poses[k]
    WildHerd.pose(run.kind, k, tick, run.states[k], p)
    if not run.since then p.dx, p.dy, p.sx, p.sy, p.rot, p.bark = 0, 0, 1, 1, 0, nil end
    p.alpha, p.gone = 1, false
    if fleeing then WildHerd.flee(run.kind, k, fleeing, at[1], p) end
    if not p.gone then
      local s = style.scale
      local x = floor(center + at[1] * WIDER + p.dx + 0.5)
      local y = floor(GROUND + at[2] + p.dy - run.rise * s + 0.5)
      local image = Portrait.get(b.cart, foe.species, false, 1, m.female, false, "battle", m)
      g.setColor(dark, dark, dark, style.alpha * p.alpha)
      g.draw(image, x, y, p.rot, p.flip and -s * p.sx or s * p.sx, s * p.sy, 40, 80 - run.lift)
      if p.bark then
        local side = p.flip and 1 or -1
        local mx, my = x + side * 14, y - run.height * s * 0.55
        for _, w in ipairs(WildHerd.barkWaves(p.bark, run.waves)) do
          g.push()
          g.translate(mx + side * w[1], my + w[2])
          g.rotate(side * w[3])
          g.setColor(0.13, 0.13, 0.16, w[4])
          g.rectangle("fill", -3, -1, 6, 2)
          g.pop()
        end
      end
    end
  end
  g.setColor(r0, g0, b0, a0)
end

local function herdSafely(run, g)
  if run.broken then return end
  g.push("all")
  local ok, err = pcall(drawHerd, run, g)
  g.pop()
  if not ok then run.broken = true warn("herd battle", err) end
end

-- while a move plays: the scenery (one picture, 512 px round) with the group standing on it, so
-- it is shaken, faded and swept away with it
local function onScenery(run, g, picture)
  local dpi = picture.image:getDPIScale()
  if run.canvas and run.canvasDpi ~= dpi then run.canvas:release() run.canvas = nil end
  if not run.canvas then
    run.canvas, run.canvasDpi = love.graphics.newCanvas(512, 256, { dpiscale = dpi }), dpi
    run.canvas:setFilter("nearest", "nearest")
    run.canvas:setWrap("repeat", "repeat")
  end
  local G = love.graphics
  G.push("all")
  G.reset()
  G.setCanvas(run.canvas)
  G.clear(0, 0, 0, 0)
  G.setBlendMode("replace", "premultiplied")
  G.draw(picture.image)
  G.setBlendMode("alpha")
  herdSafely(run, G)
  G.pop()
  run.picture = run.picture or { w = 512, h = 256 }
  run.picture.image = run.canvas
  return run.picture
end

-- the group cheers its leader on once both are out: a line, the stats, the stat-up picture, a line
local function cheerFirst(run, opts)
  local b = run.battle
  if type(opts.boost) ~= "function" then return end
  b._ready = function(self)
    self._ready = nil
    local foe = run.leader
    local stats, cheer, rose = opts.boost(foe.name, { attack = foe.attack, spAtk = foe.specialAttack })
    if type(stats) ~= "table" or #stats == 0 then return self:_ready() end
    self:_display(cheer, function()
      local Rules, Anim = load(B .. "Rules"), load(B .. "Animation")
      for _, stat in ipairs(stats) do Rules.boost(foe, STATS[stat] or stat, 1) end
      local function tell() self:_display(rose, function() self:_ready() end) end
      if Anim.part(self, { user = foe, target = foe, move = {}, blows = {}, bars = {}, effect = { 12, foe } }) then
        self.phase, self.actor, self.resume, self.timer = "action", nil, tell, 1 / 30
      else
        tell()
      end
    end)
  end
end

--- Makes the wild battle `b` that was just started a herd battle: `herd` = the others
--- (WildHerd.members), `opts` as EnginePatch.startWildHerd's.
function HgBattles.herd(b, herd, opts, WildHerd)
  HgBattles.stop()
  local Portrait, Forms = load(B .. "Portrait"), load("src.core.game4.Forms")
  local foe = b.foe
  local info = Portrait.timing(b.cart, foe.species, false)
  local run = { battle = b, kind = opts.kind, rules = WildHerd, leader = foe, undo = {}, herd = {}, poses = {},
                states = {}, waves = {}, rise = info.shadowHeight or 0,
                lift = Portrait.lift(b.cart, foe.species, false, foe.female) }
  run.height = 80 - 2 * run.lift
  for i, m in ipairs(herd) do
    -- (never shiny: lib/spawn_manager.lua keeps members plain, they cannot be caught)
    run.herd[i] = { species = foe.species, level = m.level, pid = m.personality, shiny = false,
                    female = HgMons.gender(m.species, m.personality) == "F" }
    run.poses[i], run.states[i] = {}, {}
  end
  current = run
  local ok, err = pcall(function()
    wrap(run, B .. "MotionView", "battler", function(first) return function(g, battle, mon)
      -- (caught, the leader is not drawn any more: then before the player's own)
      if battle == b and (mon == b.foe or b.caughtBall and mon == b.ally) then herdSafely(run, g) end
      return first(g, battle, mon)
    end end)
    wrap(run, B .. "anim.Pictures", "scenery", function(first) return function(g, cart, held, field)
      local picture = first(g, cart, held, field)
      if not picture or run.broken then return picture end
      return onScenery(run, g, picture)
    end end)
  end)
  if not ok then HgBattles.stop() return false, err end
  if type(opts.text) == "function" then b.message = opts.text(foe.name) or b.message end
  cheerFirst(run, opts)
  return true
end

-- ------- double ----------------------------------------------------------------------

function HgBattles.double() return current ~= nil and current.kind == "double" and current or nil end

--- How many of the double's foes still stand.
function HgBattles.foes()
  local run = HgBattles.double()
  return run and #run.battle:living(2) or 0
end

-- a ball thrown at the last one, as the turn's first action: the engine's own throw (BagUse.lua),
-- whose miss goes on with this turn instead of making a new one
local function throwAt(self, id)
  local Inventory, Capture = load("src.core.game4.Inventory"), load(B .. "Capture")
  local Roster, Anim, Rules = load(B .. "Roster"), load(B .. "Animation"), load(B .. "Rules")
  self:_syncActive()
  if #self:living(2) ~= 1 or not Inventory.remove(self.player, id, 1) then return self:_advance() end
  self:_spent(id)
  local shakes = Capture.roll(self, id)
  self.ball = { id = id, shakes = shakes, start = self.time }
  local name = Rules.message(self.cart, 222, id) or "BALL"
  self:_display(self:_text(857, { self.player.name or "Trainer", name }, "Threw a " .. name .. "!"), function()
    self.ball = nil
    if shakes ~= 4 then
      return self:_display(self:_text(863 + shakes, nil, "The Pokémon escaped."), function() self:_advance() end)
    end
    self.caughtBall = id
    if self.audio and self.audio.play then self.audio:play(1129, true) end
    local spoils = self:_catchSpoils()
    if id == 14 then self.foe.hp, self.foe.status, self.foe.sleep = self.foe.maxHp, nil, nil end
    self.captured = Roster.keep(self, id)
    self:_gotcha(self:_text(867, self.foe.name, "Caught " .. self.foe.name .. "!"), spoils)
  end, 0.8 + min(3, shakes) * 0.45)
  Anim.throw(self, id, shakes)
end

local function doubleRules(b, opts, WildDouble)
  local class = getmetatable(b).__index
  b._throw = function(self, id)
    local function again() self:_choose(self.commandSlot) end
    if WildDouble.ballRule(#self:living(2)) == "refuse" then
      self:_display(opts.refuse, again)
      return true
    end
    self:_syncActive()
    local Carry, Roster, Rules = load(B .. "Carry"), load(B .. "Roster"), load(B .. "Rules")
    local refused = Carry.away(self.foe) and 47 or self.foe.volatile.substitute and 48
      or not Roster.hasSpace(self.player) and 45
    if refused then
      if self.panel then self.panel.notice = refused
      else self:_display(refused == 45 and self:_text(874) or Rules.message(self.cart, 5, refused), again) end
      return true
    end
    self.panel = nil
    self:_queueDouble({ kind = "item", slot = self.commandSlot or 1, item = id })
    return true
  end
  b._blocked = throwAt -- (the engine's turn for a ball thrown in a double: "The TRAINER blocked it!")
  b._act = function(self, move, target)
    if move then return class._act(self, move, target) end
    local function again() self:_choose(self.commandSlot) end
    if not WildDouble.canTryRun(#self:living(2)) then
      return self:_display(self:_text(794, nil, "Can't escape!"), again)
    end
    local Rules, Words = load(B .. "Rules"), load(B .. "Words")
    local held, by = Rules.trappedBy(self.ally, self:mons(2), true)
    if held then
      return self:_display(by and self:_line(Words.ability(self.cart, 39, by), by.name .. " prevents escape!")
        or self:_text(794, nil, "Can't escape!"), again)
    end
    self:_syncActive()
    local away, how = self:_escape()
    if away then return self:_finish("fled", how or self:_text(781, nil, "You slipped away safely.")) end
    self.pendingCommands = {}
    self:_display(self:_text(794, nil, "The way out was blocked!"), function() self:_resolveDoubleTurn() end)
  end
  b.intro = function(self)
    self.animated = true
    self.playerPose = { class = self.player.sprite == 97 and 1 or 0 }
    local Anim, Opening, Printer = load(B .. "Animation"), load(B .. "Opening"), load(B .. "Printer")
    self:_display(self.message, function()
      local one, two = self.allies[1], self.allies[2]
      self:_display(two and self:_text(978, { one.name, two.name }) or self:_text(979, one.name),
        function() self:_ready() end)
      Opening.send(self, self.allies)
    end)
    Anim.open(self)
    -- (the fish cries a moment after the bird)
    local a = self.anim
    if a and a.sounds then
      a.sounds[#a.sounds + 1] = { at = (a.entry or 95) + 20, kind = "cry", mon = self.foes[2], pan = Anim.side(self, self.foes[2]) }
    end
    Printer.start(self, self.anim.length + 5)
    self.timer = 67 / 30
  end
end

--- Makes the wild battle `b` that was just started (against the bird) one against both: `fish`
--- = the second's encounter, `opts.refuse` = what is said of a ball while both stand.
function HgBattles.pair(b, fish, opts, WildDouble)
  HgBattles.stop()
  local Rules, Roster, Seen = load(B .. "Rules"), load(B .. "Roster"), load("src.core.game4.dex.Seen")
  local Motion, Anim = load(B .. "MotionView"), load(B .. "Animation")
  local p, cart = b.player, b.cart
  if not (Motion and Anim) then return false, "no battle view" end
  local second = HgMons.wildFoe(fish)
  if not second then return false, "no second foe" end

  local run = { battle = b, kind = "double", undo = {} }
  current = run
  local ok, err = pcall(function()
    -- a throw's pictures are for a single's foe at x = 192: moved to where the last one stands
    local function moved(first) return function(g, battle, ...)
      local a = battle == b and (b.caughtBall or b.ball or b.anim and b.anim.kind == "capture")
      local spot = a and b.foe and Anim.center(b, b.foe)
      if not spot then return first(g, battle, ...) end
      g.push()
      g.translate(floor(spot.x - 192 + 0.5), b.foe == b.foes[2] and -8 or 0)
      local good, why = pcall(first, g, battle, ...)
      g.pop()
      if not good then error(why, 0) end
    end end
    wrap(run, B .. "MotionView", "ball", moved)
    wrap(run, B .. "MotionView", "effects", moved)
  end)
  if not ok then HgBattles.stop() return false, err end

  local item = fish.item
  if item == nil then item = HgMons.wildHeldItem(fish.species) end
  second.item = item and item ~= 0 and item or nil
  Rules.hold(cart, second, second.item)
  if tonumber(fish.hp) then second.hp = max(1, min(second.maxHp, fish.hp)) end
  Seen.see(p, second)
  local slot1 = b.active
  local slot2 = Roster.first(p, { [slot1] = true })
  b.allies = { b.ally, slot2 and Roster.mon(cart, p.party[slot2]) or nil }
  b.activeSlots, b.foes, b.enemySlots = { slot1, slot2 }, { b.foe, second }, { 1, 2 }
  b.foeParticipants = { { [slot1] = true }, { [slot1] = true } }
  if slot2 then for _, set in ipairs(b.foeParticipants) do set[slot2] = true end end
  b.participants = b.foeParticipants[1]
  b.commandSlot, b.pendingCommands = 1, {}
  b.sides[1].control, b.sides[2].control = { "player", "player" }, { "wild", "wild" }
  b.double, b.lineups = true, nil
  for _, place in ipairs(b:places()) do place.mon.side = b.sides[place.side] end
  b:lineup(1)
  b.message = b:_text(967, { b.foe.name, second.name }, "A wild " .. b.foe.name .. " and " .. second.name .. " appeared!")
  doubleRules(b, opts, WildDouble)
  return true
end

return HgBattles
