-- Party follower sprite: the engine's own single-follower seam already
-- supports this with no patching. main.lua wires FOLLOWERS up via the
-- public `world.follower.spawn` hook (mod.hooks:wrap); this module only
-- answers "should one be visible right now" and keeps its sprite in sync
-- with the current party lead, reusing the same walker art as wild spawns.
--
-- Pose and presentation (walking/running A-B alternation, land/water art)
-- are computed HERE, every tick, and pushed onto the renderer via
-- `renderer.poseOverride`/`renderer.presentation` -- NOT via the draw()
-- call's own `walkPhase` argument. The engine builds that argument itself
-- fresh every frame (src/world/game3/Follower.lua's `actor()`: `walkPhase
-- = npc.moving and 1 or 0`), and its own stepFlip is hardcoded false for
-- every non-player actor (src/core/game3/field_view.lua), so neither A/B
-- alternation nor running can come from arguments the engine controls --
-- this module owns the follower's `npc` directly (EnginePatch.followerCurrent)
-- and tracks the real state itself. See lib/actor_renderer.lua's draw().
local V = ...
local Config = V.require("config")
local EnginePatch = V.require("engine_patch")
local ActorRenderer = V.require("actor_renderer")
local RendererFactory = V.require("renderer_factory")
local SpriteSource = V.require("sprite_source")
local FormSource = V.require("form_source")
local GrassCover = V.require("grass_cover")
local HotSprings = V.require("hot_springs")
local FollowerActions = V.require("follower_actions")
local EaveDuck = V.require("eave_duck")
local SweatDrop = V.require("sweat_drop")
local MoodFx = V.require("mood_fx")
local PopupText = V.require("popup_text")
-- this mod's translations (lib/tr.lua: English when lib/i18n.lua cannot be loaded)
local T = V.require("tr")
local tr = T.t
-- a module required on first use and kept (the mod loader's require builds garbage on
-- every call; these are asked for every tick)
local lazyMods = {}
local function lazy(name)
  local m = lazyMods[name]
  if m == nil then
    m = V.require(name)
    lazyMods[name] = m
  end
  return m
end

local ShinySparkle = V.require("shiny_sparkle")
local SignatureFx = V.require("signature_fx")
local MouthBubbles = V.require("mouth_bubbles")
local PartnerFx = V.require("partner_fx")
local FollowerSwap = V.require("follower_swap")
local BallDrop = V.require("ball_drop")
local PartnerFlavour = V.require("partner_flavour")
local HdField = V.require("hd_field")
local PanelMarks = V.require("panel_marks")

local FollowerAdapter = {}
FollowerAdapter.__index = FollowerAdapter

local CELL = 16
local POPUP_GAP = 3 -- px of air between the top of its head and a label's tail
FollowerAdapter.NOTICE_TICKS = 120 -- how long a notice (the Battler hotkey's call-out) stays up
-- the Gen 3 player's art reaches this high above the tile's bottom edge (a bubble over them)
local PLAYER_HEAD = 22
local SWAP_LOCK = "wilds_of_hoenn_follower_swap"
FollowerAdapter.STEP_TICKS = 16 -- logic ticks per one-tile step
FollowerAdapter.WALK_HOLD_MIN = 4 -- fewest ticks a walk-cycle frame shows (a fast step never strobes)

function FollowerAdapter.new(mod, companion)
  return setmetatable({
    mod = mod, companion = companion, role = "follow",
    behaviors = {}, -- role -> behaviour object (lib/forager.lua ...), set by main.lua
    leadSpecies = nil, style = nil, renderer = nil,
    stepParity = false, wasMoving = false,
    isFloater = false, flapClock = 0, wasRecalled = false,
    -- its ability while it stands with you (Dancer, Truant, Swift Swim in the rain ...)
    flavour = PartnerFlavour.new(),
  }, FollowerAdapter)
end

--- Start a Pet / Play / Talk scene (lib/follower_actions.lua) on the follower.
--- Returns the scene, or nil when there is no follower to animate. The scene
--- is stepped from tick() below; `actionActive()` says when it is over.
function FollowerAdapter:startAction(kind)
  local npc = EnginePatch.followerCurrent()
  if not (npc and self.renderer) or self.emerge then return nil end
  local species = self.leadSpecies
  local facing = EnginePatch.playerFacing() or npc.facing
  local ctx = {
    facing = facing,
    cellsAhead = EnginePatch.freeCellsAhead(npc.cellX, npc.cellY, facing, Config.ACTIONS.play.ballDist),
    idleTicks = FollowerAdapter.idleLoopTicks(self.renderer),
    playCry = function() EnginePatch.playCry(species) end,
    cryFinished = EnginePatch.cryFinished,
  }
  self.action = FollowerActions.new(kind, ctx)
  self.actState, self.actClock, self.cheerAge = nil, 0, nil
  return self.action
end

--- Length in ticks of the follower's Idle loop (PMD: from its art; HGSS has no
--- Idle, so one flap cycle's worth).
function FollowerAdapter.idleLoopTicks(renderer)
  local idle = renderer and renderer.info and renderer.info.idle
  if type(idle) == "table" and type(idle.durations) == "table" then
    local sum = 0
    for _, d in ipairs(idle.durations) do sum = sum + (tonumber(d) or 0) end
    if sum > 0 then return sum end
  end
  return Config.IDLE_FLAP_TICKS * 4
end

function FollowerAdapter:actionActive()
  return self.action ~= nil
end

--- Is the follower away from its place or mid-scene (so the Pet / Play / Talk
--- menu must not open on it)?
function FollowerAdapter:isBusy()
  if self.action ~= nil or self.swap ~= nil or self.homeRun ~= nil then return true end
  local b = self.behaviors and self.behaviors[self.role]
  return b ~= nil and b.isBusy ~= nil and b:isBusy() == true
end

-- What the companion is waiting for after levelling up (lib/level_ready.lua):
-- re-read every READY_REFRESH ticks (it asks the engine), shown by collectActors.
local READY_REFRESH = 30
function FollowerAdapter:_tickReady()
  local lr = self.levelReady
  if not lr then return end
  self.readyClock = (self.readyClock or 0) + 1
  if self.readyClock % READY_REFRESH == 1 or self.readyMon ~= self.mon or self.readyVersion ~= lr.version then
    self.readyMon, self.readyVersion = self.mon, lr.version
    self.readyPending = self.mon and lr:pending(self.mon) or nil
  end
end

--- The text floating over the follower's head ("New move ready!" ...), or nil.
function FollowerAdapter:readyLabel()
  if not self.levelReady or self.away or self.action or self.swap then return nil end
  local LevelReady = lazy("level_ready")
  local text = LevelReady.textFor(self.readyPending, self.readyClock)
  return text and tr(text) or nil, text == LevelReady.EVOLVE_TEXT and "evolve" or "move"
end

-- Walking out of a doorway. On a map change the engine makes a fresh follower ON
-- THE PLAYER'S CELL (src/world/game3/Follower.lua); after a door / cave / stairs exit
-- that is the doorway, and the player is walked one step out while the follower
-- stays there until their next step -- drawn on the door, over the building. So a
-- fresh follower on a warp tile (EnginePatch.isWarpCell) is hidden while it stands
-- in it and fades in (renderer.alpha 0 -> 1) over the step it takes out. A map-edge
-- connection, Fly, a fall or a save load never lands on a warp tile: no change there.
-- Returns true while it is still coming out.
function FollowerAdapter:_tickEmerge(npc)
  if npc ~= self.lastNpc then
    self:_endEmerge(self.lastNpc)
    self.lastNpc = npc
    if EnginePatch.isWarpCell and EnginePatch.isWarpCell(npc.cellX, npc.cellY) then
      self.emerge = { x = npc.cellX, y = npc.cellY }
    end
  end
  local em = self.emerge
  if not em then return false end
  if npc.cellX ~= em.x or npc.cellY ~= em.y then -- out of the doorway
    self:_endEmerge(npc)
    return false
  end
  local r = self.renderer
  if npc.moving then
    -- stepping out: visible again, fading in over the step
    if self.hidByUs then npc.hidden, self.hidByUs = false, false end
    if r then r.alpha = math.max(0, math.min(1, (tonumber(npc.progress) or 0) / math.max(1, tonumber(npc.stepFrames) or 16))) end
  else
    -- still in the doorway: not drawn (the engine's own flag; we only ever undo it
    -- if we set it)
    if not npc.hidden then npc.hidden, self.hidByUs = true, true end
    if r then r.alpha = 0 end
  end
  return true
end

function FollowerAdapter:_endEmerge(npc)
  if self.hidByUs and npc then npc.hidden = false end
  self.hidByUs, self.emerge = false, nil
  if self.renderer then self.renderer.alpha = nil end
end

--- A battle opened (main.lua's battle.started).
function FollowerAdapter:onBattleStarted() self.afterBattle = FollowerAdapter.AFTER_BATTLE_TICKS end
FollowerAdapter.AFTER_BATTLE_TICKS = 30

-- A battle drawn on the field by another mod may hide the partner's record for its own
-- picture and leave it hidden (Anime Realism does), and the engine makes a fresh one only on
-- the next map. So for the first field ticks after a battle a partner that was showing before
-- it shows again. One hidden at any other time is left alone.
function FollowerAdapter:_showAfterBattle(npc)
  local left = self.afterBattle
  if left and not (EnginePatch.battleActive and EnginePatch.battleActive()) then
    if npc.hidden and self.shownNpc == npc and not self.hidByUs then npc.hidden = false end
    self.afterBattle = left > 1 and left - 1 or nil
  end
  if not npc.hidden then self.shownNpc = npc end
end

--- Still walking out of a doorway?
function FollowerAdapter:isEmerging() return self.emerge ~= nil end

--- A new map: each behaviour drops what it was doing there (a Forager keeps its
--- timer, see lib/forager.lua's mapChanged).
function FollowerAdapter:mapChanged()
  self.away = false
  self.homeRun = nil
  if self.flavour then self.flavour:reset() end
  self._weatherAt = nil
  self:resetDisplay()
  for _, b in pairs(self.behaviors or {}) do
    if b.mapChanged then b:mapChanged() elseif b.reset then b:reset() end
  end
  if not self.action then
    self.actState = nil
    if self.renderer then self.renderer.act = nil end
  end
end

--- Forget every role behaviour's progress (save load, role change).
function FollowerAdapter:resetBehaviors()
  self.away = false
  self.homeRun = nil
  for _, b in pairs(self.behaviors or {}) do
    if b.reset then b:reset() end
  end
  if not self.action then
    self.actState = nil
    if self.renderer then self.renderer.act = nil end
  end
end

-- The companion's role behaviour for this tick (Forager ...): its state in the
-- same shape a scene returns, mirrored onto the renderer the same way. nil
-- while the role has none or it is just standing with the player.
function FollowerAdapter:_tickBehavior(npc)
  if self.action or self.swap then return nil end
  if self.role ~= self.lastRole then
    -- the job taken away mid-way: a fight is broken off like running from a battle
    -- (OverworldBattle:abandon -- the wild Pokemon runs off and disappears)
    local old = self.lastRole and self.behaviors and self.behaviors[self.lastRole]
    -- where it was out in the field: it runs back from there (never just reappears behind
    -- the player)
    local hx, hy
    if old and old.homeOffset then
      local ok, x, y = pcall(old.homeOffset, old)
      if ok then hx, hy = x, y end
    end
    if old and old.abandon then pcall(old.abandon, old) end
    self:resetBehaviors()
    self.lastRole = self.role
    if hx and hy then self.homeRun = { x = hx, y = hy } end
  end
  local b = self.behaviors and self.behaviors[self.role]
  -- called into its ball (a bike, a cutscene, the nurse, Fly, the Follower option off) while
  -- it has a wild Pokemon engaged: the skirmish is called off as for a job change
  -- (OverworldBattle:abandon). Left as it was, the wild one stood frozen mid-lunge with both
  -- health bars over it until the partner came back out.
  if self.surfRecall and b and b.target ~= nil and b.abandon then pcall(b.abandon, b) end
  -- a scene it stays out for (HeartGold: a trainer walking up): its job ends the same way, but
  -- it runs back to its place, and nothing new starts until the scene is over
  local held = not self.surfRecall and EnginePatch.sceneRunning ~= nil and EnginePatch.sceneRunning() == true
  if held and b and self.actState and not self.homeRun and not self.away then
    local x, y = self.actState.dx or 0, self.actState.dy or 0
    if b.abandon then pcall(b.abandon, b) end
    -- (a Forager keeps the walking it has counted, as on a map change)
    if b.mapChanged then b:mapChanged() elseif b.reset then b:reset() end
    if x ~= 0 or y ~= 0 then self.homeRun = { x = x, y = y } end
  end
  local state
  if self.homeRun then
    -- running back to its place first; the new job starts once it is there
    state = self:_tickHomeRun()
  elseif b and not self.surfRecall and (not held or self.away) then -- (resting in its ball: it stays there)
    local pc = EnginePatch.playerCell()
    local playerMoving = pc and pc.moving or false
    local forageOk -- nil = the engine pieces are missing: no restriction
    if EnginePatch.forageAllowed then
      forageOk = EnginePatch.forageAllowed(Config.FORAGE.allowedMapTypes)
    end
    state = b:step({
      still = not (npc.moving or false) and not playerMoving,
      fx = npc.cellX, fy = npc.cellY, px = pc and pc.x, py = pc and pc.y,
      -- where the follower is DRAWN (its tile plus the spacing the renderer adds)
      fpx = npc.px + (self.renderer and self.renderer.pushX or 0),
      fpy = npc.py + (self.renderer and self.renderer.pushY or 0),
      mon = self.mon, renderer = self.renderer,
      -- 0-255: a Forager finds sooner and rarer the fonder it is
      friendship = self.mon and EnginePatch.friendshipOf and EnginePatch.friendshipOf(self.mon) or 0,
      -- its ability's name ("PICKUP" ...): Pickup forages better (Config.FORAGE.abilityBoost)
      ability = self:abilityOfMon(),
      -- routes and caves only (EnginePatch.forageAllowed); nil without the engine pieces
      forageOk = forageOk,
    })
  end
  self.away = state ~= nil and state.away == true
  if not state then
    self.actState = nil
    if self.renderer then self.renderer.act = nil end
    return nil
  end
  self.actState = state
  self.actClock = (self.actClock or 0) + 1
  self.renderer.act = { dx = state.dx or 0, dy = state.dy or 0, facing = state.facing,
    sink = state.sink, flash = state.flash }
  return state
end

--- One tick of the run back to its place after its job was taken away mid-way (the Battler
--- called back): the offset closes at the Battler's charging speed, one axis at a time,
--- walking and facing the way it runs. nil once it is home.
function FollowerAdapter:_tickHomeRun()
  local h = self.homeRun
  local cfg = Config.OW_BATTLE
  local speed = cfg.chaseSpeed or 2.4
  local facing
  if h.x ~= 0 then
    local stepX = math.max(-speed, math.min(speed, -h.x))
    h.x = h.x + stepX
    facing = stepX > 0 and "right" or "left"
  elseif h.y ~= 0 then
    local stepY = math.max(-speed, math.min(speed, -h.y))
    h.y = h.y + stepY
    facing = stepY > 0 and "down" or "up"
  end
  if math.abs(h.x) < 1e-6 then h.x = 0 end
  if math.abs(h.y) < 1e-6 then h.y = 0 end
  if h.x == 0 and h.y == 0 and not facing then
    self.homeRun = nil
    return nil
  end
  return { dx = h.x, dy = h.y, facing = facing, moving = true, walkMul = cfg.walkMul }
end

-- The weather the partner's ability cares about (PartnerFlavour.weatherKind), read twice a
-- second: the engine's weather, plain sunshine counting only out of doors by day.
function FollowerAdapter:_weatherKind()
  local now = self.fxClock or 0
  if self._weatherAt and now - self._weatherAt < 30 and now >= self._weatherAt then return self._weather end
  self._weatherAt = now
  local id = EnginePatch.weatherId and EnginePatch.weatherId()
  local sunlit = false
  if tonumber(id) == 2 then
    local out = EnginePatch.skyAllowed and EnginePatch.skyAllowed() or false
    local hour = out and EnginePatch.localHour and tonumber(EnginePatch.localHour()) or nil
    sunlit = hour ~= nil and hour >= 6 and hour < 18
  end
  self._weather = PartnerFlavour.weatherKind(id, sunlit)
  return self._weather
end

local NO_ANIM = function() return false end

--- One tick of the partner's ability while it stands with the player (no scene, no job
--- under way): its state, mirrored onto the renderer like a scene's, or nil.
function FollowerAdapter:_tickFlavour(npc, emerging)
  local f = self.flavour
  local r = self.renderer
  if not (f and r) then return nil end
  local ability = self:abilityOfMon()
  if not ability then f:reset() return nil end
  local pc = EnginePatch.playerCell()
  local still = not (npc.moving or false) and not (pc and pc.moving)
  -- talking with it, a scene, its job, in its ball, a cutscene / message: nothing shows
  local busy = emerging or self.withYouAge ~= nil or self.action ~= nil or self.swap ~= nil
    or self.homeRun ~= nil or self.away or self.surfRecall or self.off or self:isRecalled()
    or (EnginePatch.fieldBusy and EnginePatch.fieldBusy()) or false
  if not self._hasAnim then
    self._hasAnim = function(anim)
      local rr = self.renderer
      return rr ~= nil and rr.isPmd == true and rr.info ~= nil and rr.info[anim] ~= nil
    end
  end
  local state = f:step({ ability = ability, still = still, busy = busy,
    weather = PartnerFlavour.WEATHER[ability] and self:_weatherKind() or nil,
    has = r.isPmd and self._hasAnim or NO_ANIM, rng = self.rng })
  if not state then
    self.zzzAge = nil
    return nil
  end
  self.actState = state
  local act = self._flavourAct or {}
  self._flavourAct = act
  act.dx, act.dy, act.facing, act.sink, act.flash = 0, state.dy or 0, state.facing, nil, nil
  r.act = act
  return state
end

--- Natural Cure / Healer: each step it takes out of its ball may shake off its status
--- condition (PartnerFlavour:stepTaken) -- cured, its cry and "Feels better!" over it.
function FollowerAdapter:_tickCure(npc)
  local cx, cy = npc.cellX, npc.cellY
  local moved = npc == self._cureNpc and (cx ~= self._cureX or cy ~= self._cureY)
  self._cureNpc, self._cureX, self._cureY = npc, cx, cy
  if not moved or not self.flavour or not self.mon then return end
  if self.off or self.surfRecall or self:isRecalled() then return end
  local ability = self:abilityOfMon()
  if not (ability and PartnerFlavour.CURER[ability]) then return end
  local hasStatus = lazy("mon_mood").statusOf(self.mon) ~= nil
  if self.flavour:stepTaken(ability, hasStatus, self.rng) and EnginePatch.clearStatus(self.mon) then
    if self.disp and self.disp.species then EnginePatch.playCry(self.disp.species) end
    self:notify(tr("Feels better!"), { kind = "heal" })
  end
end

--- Drop a running scene at once (the interaction was aborted).
function FollowerAdapter:cancelAction()
  self.action, self.actState = nil, nil
  if self.renderer then self.renderer.act = nil end
end

-- Steps the running scene one tick and mirrors it onto the renderer
-- (`renderer.act` = offset + facing override). Returns this tick's state, or
-- nil when no scene is running / it just ended.
function FollowerAdapter:_tickAction()
  local act = self.action
  if not act then return nil end
  local state = act:step()
  if not state then
    self:cancelAction()
    return nil
  end
  self.actState = state
  self.actClock = (self.actClock or 0) + 1
  self.renderer.act = { dx = state.dx or 0, dy = state.dy or 0, facing = state.facing }
  return state
end

--- Is the follower inside its "ball" right now (shrunk into the player while
--- they surf)? True while the recall is more than half closed.
--- The companion's ability name ("PICKUP" ...; EnginePatch.abilityName), read once per
--- Pokemon (its species + personality: an evolution or another mon reads it again).
function FollowerAdapter:abilityOfMon()
  local mon = self.mon
  if not (mon and EnginePatch.abilityName) then return nil end
  -- (compared field by field: no string built a tick)
  local c = self._abilityFor
  if not c then c = {} self._abilityFor = c end
  local slot = mon.abilityId or mon.ability or mon.abilityNum
  if c.mon ~= mon or c.species ~= mon.species or c.personality ~= mon.personality or c.slot ~= slot then
    c.mon, c.species, c.personality, c.slot = mon, mon.species, mon.personality, slot
    c.name = EnginePatch.abilityName(mon)
  end
  return c.name
end

function FollowerAdapter:isRecalled()
  local r = self.renderer
  return r ~= nil and (r.recall or 1) < 0.5
end

--- Is the follower squished under a roof's edge (crouched enough to sweat,
--- `_tickDuck`)? Its interaction then says it's cramped (lib/follower_interaction.lua).
function FollowerAdapter:isCramped()
  local r = self.renderer
  return r ~= nil and (r.duck or 0) > Config.FOLLOWER_DUCK.sweatFrom
end

-- Is it out, and drawn swimming? (PMD: the sheet it has on land, cut at the waterline.)
local function swims(r)
  if not r or (r.recall or 1) < 1 then return false end
  if r.info then return r.swimming == true end
  return r._drawnPath ~= nil and r._drawnPath:find("/swimming/", 1, true) ~= nil
end

--- Is the follower swimming with its nose and mouth under the water, the way it is seen now
--- (lib/underwater_faces.lua)? It then talks in bubbles (lib/follower_interaction.lua).
function FollowerAdapter:isBlubbing()
  local r = self.renderer
  return swims(r) and MouthBubbles.talks(MouthBubbles.rowFor(r._drawnPath), MouthBubbles.viewOf(r))
    and not MouthBubbles.isAtHome(r)
end

--- Is the follower swimming and at home there, as a Water type is (lib/follower_interaction.lua)?
function FollowerAdapter:isInItsElement()
  local r = self.renderer
  return swims(r) and MouthBubbles.isAtHome(r)
end

--- It cheers where it is: its cry and a happy double hop.
function FollowerAdapter:cheer()
  if not self.renderer then return end
  if self.leadSpecies then EnginePatch.playCry(self.leadSpecies) end
  self.cheerAge = 0
end

-- This tick's state of that hop (the shape of a scene's: nothing but the offset on the
-- renderer, so it stays on its own tile's ground), or nil.
local CHEERING = {}
function FollowerAdapter:_tickCheer()
  local age = self.cheerAge
  if not age then return nil end
  local dy = PartnerFlavour.doubleHop(age)
  self.cheerAge = dy and age + 1 or nil
  if not dy then return nil end
  self.renderer.act = { dx = 0, dy = dy }
  return CHEERING
end

--- Is the follower DRAWN over water this tick? Its own tile, or -- while a role
--- behaviour or scene moves it away from that tile (the Battler swimming out to a wild
--- Pokemon) -- the tile it is drawn on.
function FollowerAdapter:_drawnOnWater(npc)
  local cx, cy = npc.cellX, npc.cellY
  local scene = self.sceneNow
  if scene and ((scene.dx or 0) ~= 0 or (scene.dy or 0) ~= 0) and npc.px and npc.py then
    local r = self.renderer
    cx = math.floor((npc.px + ((r and r.pushX) or 0) + (scene.dx or 0) + CELL / 2) / CELL)
    cy = math.floor((npc.py + ((r and r.pushY) or 0) + (scene.dy or 0) + CELL / 2) / CELL)
  end
  return EnginePatch.isWater(cx, cy) == true
end

--- PMDCollab has no swim art of its own: on a water tile the follower is drawn
--- swimming (cut off at its baked waterline with foam, lib/pmd_renderer.lua) and
--- trails the surfing player like the HGSS swim sprites do; a true flyer
--- (lib/pmd_water.lua) is drawn whole. Only art without waterline data (an old
--- bake) falls back to the recall: while the player surfs the follower shrinks
--- into them and grows back out once they walk on land. It stays in until the
--- FOLLOWER itself is off the water too (it trails a step or two behind, so it
--- would otherwise reappear standing on a water tile).
function FollowerAdapter:_tickRecall(npc, r)
  local recalled = false
  local swims = r.isPmd and r.canSwim and r:canSwim()
  if swims then
    local onWater = self:_drawnOnWater(npc)
    r.swimming = onWater and not SpriteSource.pmdFlies(r.dex)
  elseif r.isPmd then
    -- only PMD needs it while surfing: the HGSS art has its own swim sprites
    local surf = EnginePatch.playerSurfState and EnginePatch.playerSurfState()
    recalled = surf ~= nil and surf.surfing and not surf.dismounting
    if not recalled and self.wasRecalled then
      local overWater = EnginePatch.isWater(npc.cellX, npc.cellY)
        or (npc.moving and npc.targetX ~= nil and EnginePatch.isWater(npc.targetX, npc.targetY))
      recalled = overWater == true
    end
  end
  self.wasRecalled = recalled
  -- on a bike the companion rides in its ball (any art style) until the player gets off;
  -- its role (Forage, Battle) pauses meanwhile, like while surfing
  local biking = EnginePatch.playerBiking and EnginePatch.playerBiking() or false
  if biking then recalled = true end
  -- flying (from the bird leaving its ball to the landing) or teleporting: in its ball too,
  -- coming out once the player has landed
  if EnginePatch.playerTraveling and EnginePatch.playerTraveling() then recalled = true end
  -- at the nurse's counter it goes into its ball for the heal machine, and comes back out
  if EnginePatch.healingActive and EnginePatch.healingActive() then recalled = true end
  -- a cutscene (a script moving anyone: the player, an NPC, both -- or Gen 2's `follow`),
  -- it stays out of the way inside its ball; plain dialogue moves nobody and leaves it out
  if self:inCutscene() then recalled = true end
  -- the Follower option off: in its ball all the time, its role paused like on a bike
  if self.off then recalled = true end
  self.surfRecall = recalled
  -- a Battler out of strength rests inside the player (any art style)
  if self.away then recalled = true end
  -- a recalled companion stays inside the player
  if self.role == "recall" then recalled = true end

  local want = recalled and 0 or 1
  local swapping = self.swap ~= nil and self.swapState ~= nil and not self.off
  if swapping then want = self.swapState.want end
  if self.swapFresh then
    -- the new sprite begins inside the ball, whatever it is about to do
    r.recall, r.recallPlaced, self.swapFresh = 0, true, false
  end
  if self.ballRun and self.ballRenderer ~= r then self:_endBall() end -- another sprite now
  if swapping and not self.ballRun and r.recallPlaced and r.recall == 1 - want then
    -- a swap scene (the party menu, a new lead): a Poke Ball drops onto the partner's spot
    -- and takes it in / lets it out (lib/ball_drop.lua). Everything else -- the bike, a
    -- cutscene, the nurse, a Battler resting, the Follower option -- shrinks into the player.
    self.ballRun, self.ballRenderer = BallDrop.new(want == 0 and "in" or "out"), r
  end
  if self.ballRun then
    -- the run plays out whole (under half a second) even if `want` turns back meanwhile
    local s = self.ballRun:step()
    if s then
      r.recall = s.recall
      self.ballState = s.ball
      if s.poof and EnginePatch.playSeNamed then EnginePatch.playSeNamed(Config.BALL.se) end
    else
      self:_endBall()
    end
  elseif r.recallPlaced then
    local step = 1 / math.max(1, Config.PMD_RECALL_TICKS)
    r.recall = ActorRenderer.approach(r.recall, want, step)
  else
    r.recall, r.recallPlaced = want, true -- a new sprite starts in its right state
  end
  if self.ballRun then
    -- into / out of the ball where it stands: scaled about its feet, no slide to the player
    r.recallX, r.recallY = nil, nil
  else
    local px, py = nil, nil
    if EnginePatch.playerPixel then px, py = EnginePatch.playerPixel() end
    r.recallX, r.recallY = px, py
  end
  self:_tickDuck(npc, r)
  self:_tickBob(npc, r)
end

--- Standing still in the water (the player surfing, or stopped beside a lake) the
--- partner bobs gently like the wild swimmers (Config.SWIM bobAmp / bobTicks); once it
--- moves, or out of the water, the bob eases away (`bobEase` ticks) instead of snapping.
function FollowerAdapter:_tickBob(npc, r)
  local onWater
  if r.isPmd then
    onWater = r.swimming == true
  else
    onWater = r.presentation ~= nil and r.presentation ~= SpriteSource.PRESENTATION_LAND
  end
  local scene = self.sceneNow
  local want = (onWater and not npc.moving and not (scene and scene.moving)) and 1 or 0
  local cfg = Config.SWIM
  local k = self.bobK or 0
  local rate = 1 / (cfg.bobEase or 20)
  if k < want then k = math.min(want, k + rate) elseif k > want then k = math.max(want, k - rate) end
  self.bobK = k
  if k <= 0 then
    r.bobDy = nil
    self.bobClock = 0
    return
  end
  self.bobClock = (self.bobClock or 0) + 1
  r.bobDy = math.sin(self.bobClock / cfg.bobTicks * math.pi * 2) * cfg.bobAmp * k
end

function FollowerAdapter:_endBall()
  self.ballRun, self.ballRenderer, self.ballState = nil, nil, nil
end

-- the art's width as drawn (px), for which columns of tiles it spans
local function drawnWidth(r)
  if r.isPmd then
    local PmdRenderer = lazy("pmd_renderer")
    local w = PmdRenderer.contentSize(r.info, r.hdScale and r:hdScale() or 1)
    return (w and w > 0) and w or CELL
  end
  return (r.visualWidth and r:visualWidth()) or CELL
end

--- A tall follower in front of a house ducks under the eave the map draws over characters
--- (lib/eave_duck.lua): `r.duckDy` px down, `r.duck` squashed toward its feet, eased in and
--- out. Gen 3's covering tiles only (EnginePatch.coversActors); nothing while recalled.
--- The map is only asked again when the tiles the art spans change (a new tile window, or
--- a new map: the engine makes a new npc on every map change); otherwise a few sums.
local function coversTile(x, y) return EnginePatch.coversActors(x, y) == true end
local function solidTile(x, y) return EnginePatch.isWall(x, y) == true end

function FollowerAdapter:_tickDuck(npc, r)
  local cfg = Config.FOLLOWER_DUCK
  local wantDy, wantDuck, wantSqueeze, wantDx = 0, 0, 0, 0
  if EnginePatch.coversActors and EnginePatch.isWall and (r.recall or 1) >= 1 and npc.px and npc.py
      and not self.cards then
    local height = r.headLift and r:headLift() or nil
    if height and height > CELL then
      local cx = npc.px + CELL / 2 + (r.pushX or 0)
      local half = drawnWidth(r) / 2
      local feetY = npc.py + CELL + (r.pushY or 0)
      local feetRow = math.floor((feetY - 1) / CELL)
      local top = feetY - height
      local c0, c1, r0 = EaveDuck.window(cx - half, cx + half, top)
      local cc = math.floor(cx / CELL)
      -- walking up, a big one is drawn reaching down past its own row: in under a tree below
      -- it and out again under the crown, its feet come up until it ends under that crown
      local rise = 0
      local baseRow = math.floor((npc.py + CELL - 1) / CELL)
      if feetRow > baseRow + 1 then
        local b = self.belowScan
        if not (b and b.npc == npc and b.c0 == c0 and b.c1 == c1 and b.baseRow == baseRow and b.feetRow == feetRow) then
          b = b or {}
          b.npc, b.c0, b.c1, b.baseRow, b.feetRow = npc, c0, c1, baseRow, feetRow
          b.rows, b.any = EaveDuck.below(c0, c1, baseRow, feetRow, coversTile, b.rows)
          self.belowScan = b
        end
        if b.any then
          local low, ax, k, later = nil, nil, nil, nil
          if r.upOutline then low, ax, k, later = r:upOutline() end
          if not later then rise = EaveDuck.rise(b.rows, c0, cx, top, feetY, low, ax, k) end
          if rise > 0 then feetRow = math.floor((feetY - rise - 1) / CELL) end
        end
      end
      local risen = rise > 0
      local s = self.duckScan
      if not (s and s.npc == npc and s.c0 == c0 and s.c1 == c1 and s.cc == cc and s.r0 == r0 and s.feetRow == feetRow
        and s.risen == risen) then
        s = s or {}
        s.npc, s.c0, s.c1, s.cc, s.r0, s.feetRow, s.risen = npc, c0, c1, cc, r0, feetRow, risen
        s.row = EaveDuck.lowestRow(c0, c1, r0, feetRow, coversTile, solidTile)
        -- what lies over its middle: a structure behind it (it ducks), one in front (a tree
        -- hides it the usual way), else the far edges of the blocks beside it
        s.behind = EaveDuck.lowestRow(cc, cc, r0, feetRow, coversTile, solidTile) ~= nil
        s.left, s.right, s.above = nil, nil, nil
        s.noLeft = EaveDuck.covered(cc - 1, r0, feetRow, coversTile)
        s.noRight = EaveDuck.covered(cc + 1, r0, feetRow, coversTile)
        if not s.behind and not EaveDuck.covered(cc, r0, feetRow, coversTile) then
          -- (ending under a tree below it: that tree's row counts too)
          s.left, s.right = EaveDuck.through(cc, c0, c1, r0, risen and feetRow + 1 or feetRow, coversTile, solidTile)
          s.above = EaveDuck.above(c0, c1, r0, feetRow, coversTile, solidTile)
        end
        self.duckScan = s
      end
      -- blocks at its sides (trees along a path, in front of it or behind) just hide what
      -- reaches under them; only art that would show again on a block's far side is slid over
      -- and squeezed, and art that would show again above one ducks until it ends under it.
      -- A roof right behind its middle: it ducks clear of it
      if risen then
        -- its feet come up, its head stays: up by `nudge` as it is, squashed for the rest
        wantDuck = math.min(1 - cfg.minScale, math.max(0, rise - cfg.nudge) / height)
        wantDy = -math.min(rise, cfg.nudge + wantDuck * height)
      end
      if not s.behind then
        local sc, sdx = EaveDuck.squeeze(cx, half, s.left, s.right, cfg, s.noLeft, s.noRight)
        wantSqueeze, wantDx = 1 - sc, sdx
        if not risen then
          wantDy, wantDuck = EaveDuck.split(EaveDuck.need(s.above, top), height, cfg)
        end
      else
        wantDy, wantDuck = EaveDuck.split(EaveDuck.need(s.row, top), height, cfg)
      end
    end
  end
  local k = cfg.ease
  r.duckDy = (r.duckDy or 0) + (wantDy - (r.duckDy or 0)) * k
  r.duck = (r.duck or 0) + (wantDuck - (r.duck or 0)) * k
  if math.abs(r.duckDy - wantDy) < 0.05 then r.duckDy = wantDy end
  if math.abs(r.duck - wantDuck) < 0.002 then r.duck = wantDuck end
  r.squeeze = (r.squeeze or 0) + (wantSqueeze - (r.squeeze or 0)) * k
  r.squeezeDx = (r.squeezeDx or 0) + (wantDx - (r.squeezeDx or 0)) * k
  if math.abs(r.squeeze - wantSqueeze) < 0.002 then r.squeeze = wantSqueeze end
  if math.abs(r.squeezeDx - wantDx) < 0.05 then r.squeezeDx = wantDx end
  -- crouching or squeezing through (not just dipping): a sweat drop by its head (collectActors)
  if math.max(r.duck, r.squeeze) > Config.FOLLOWER_DUCK.sweatFrom then
    self.sweatAge = (self.sweatAge or 0) + 1
  else
    self.sweatAge = nil
  end
end

--- Gen 3 cutscenes: main.lua's `script.command` wrap reports every `applymovement` target
--- (local id; 0xFF = the player). A script that moves anyone -- the player, an NPC, the
--- player walking with someone -- is a cutscene, so the companion goes into its ball until
--- the script ends (`onScriptEnded`, or the field being free again). Talking to someone
--- (text, `faceplayer`) moves nobody: it stays out.
FollowerAdapter.LOCALID_PLAYER = 0xFF

function FollowerAdapter:onScriptMovement(localId)
  if tonumber(localId) then self.cutscene = true end
end

function FollowerAdapter:onScriptEnded()
  self.cutscene = false
end

--- Is a cutscene running (or a character following the player), so the companion keeps
--- out of the way in its ball?
function FollowerAdapter:inCutscene()
  if self.cutscene then
    -- no script running any more (an end we did not hear): let go
    if EnginePatch.fieldBusy and not EnginePatch.fieldBusy() then
      self:onScriptEnded()
      return false
    end
    return true
  end
  return EnginePatch.leadingNpc ~= nil and EnginePatch.leadingNpc() == true
end

--- The callback passed to mod.hooks:wrap("world.follower.spawn", ...).
function FollowerAdapter:shouldSpawn()
  return Config.followerEnabled(self.mod)
end

-- ----------------------------------------------------------------- swapping
-- What the player sees out is `self.disp` ({ mon, role, species, key }). It
-- follows the companion (lib/companion.lua) only through a swap scene
-- (lib/follower_swap.lua): the party menu changes the companion at once, but
-- the old one keeps standing there until the menu is closed, then goes into
-- its ball and the new one comes out of another.

-- Is this party Pokemon shiny? The same real check the wild spawns use, against
-- ITS OWN trainer ids (a traded or gifted one is judged by its original trainer).
local function monShiny(mon)
  if type(mon) ~= "table" or mon.personality == nil then return false end
  return EnginePatch.isShiny(mon.personality, tonumber(mon.otId), tonumber(mon.otSecretId)) == true
end

local function dispOf(mon, role)
  local id = tostring(mon and (mon.personality or ("species" .. tostring(mon.species))))
  local form = FormSource.formOf(mon) -- (Unown's letter, Deoxys, the DS games' forms)
  return {
    mon = mon, role = role, species = mon and tonumber(mon.species) or nil,
    shiny = monShiny(mon),
    form = form,
    id = id .. ":" .. tostring(mon and mon.species) .. ":" .. tostring(form or 0),
    key = id .. ":" .. tostring(role),
  }
end

-- The same Pokemon, out in the field before and after, only its job changed (follow ->
-- battle ...): nothing to put away or send out, it just takes up the new role.
local function sameMonNewJob(disp, target, renderer)
  return disp.id == target.id and disp.role ~= "recall" and target.role ~= "recall"
    and renderer ~= nil and (renderer.recall or 1) > 0.5
end

--- May a swap scene begin now? (No menu, message or fade, and the player
--- standing still.) A field so tests can answer for the engine.
function FollowerAdapter.canSwap()
  return not EnginePatch.screenBusy() and EnginePatch.canStartInteraction()
end

--- Forget what is displayed (a save was loaded / a map was entered): the next
--- tick shows the companion as it is, with no scene.
--- Rebuilds its sprite on the next tick (the same Pokemon, no swap scene): the art behind
--- the style changed under it (the official PMD art arriving, lib/pmd_rip.lua).
function FollowerAdapter:refreshArt()
  self.style = nil
end

function FollowerAdapter:resetDisplay()
  self:_endSwap()
  self:_endBall()
  self.disp = nil
end

function FollowerAdapter:_endSwap()
  if self.swap then
    EnginePatch.unlockField(SWAP_LOCK)
    self.swap, self.swapState = nil, nil
  end
end

-- Begins the scene from the displayed companion to `target`.
function FollowerAdapter:_beginSwap(target)
  local r = self.renderer
  local hasOld = self.disp.role ~= "recall" and r ~= nil and (r.recall or 1) > 0.5
  self.swap = FollowerSwap.new({ hasOld = hasOld, hasNew = target.role ~= "recall" })
  self.swapTarget = target
  EnginePatch.lockField(SWAP_LOCK)
end

-- One tick of the scene: raises the arm, switches the displayed companion at
-- the right moment, drives the shrink / grow. Returns the state, or nil when
-- the scene is over (the target is then fully displayed).
function FollowerAdapter:_tickSwap()
  local sw = self.swap
  local s = sw:step()
  if s == nil then
    self.disp = self.swapTarget
    self:_endSwap()
    return nil
  end
  if s.pose then EnginePatch.playerPose(Config.SWAP.poseTicks) end
  if s.switch then
    self.disp = self.swapTarget
    self.swapFresh = true -- the new sprite starts inside the player
  end
  if s.cry and self.disp.species then EnginePatch.playCry(self.disp.species) end
  self.swapState = s
  return s
end

--- Called every field tick, after the engine's own Follower.update has run
--- (engine_patch's `followerTick` hook) -- keeps npc.sprite pointed at a
--- renderer for the CURRENT party lead in the CURRENT Sprite Style,
--- rebuilding it only when either actually changes (a party-menu swap or
--- an options-menu style switch, not every tick), then refreshes that
--- renderer's pose/presentation for THIS tick (cheap field writes, no
--- rebuild -- see module header).
--- A short label (the Battler hotkey's call-out), up for NOTICE_TICKS. Over the partner
--- (a scene's own label goes first; none while it is recalled), or with `opts.onPlayer`
--- over the player (shown whatever the partner is doing).
function FollowerAdapter:notify(text, opts)
  self.notice = { text = tostring(text), age = 0, left = FollowerAdapter.NOTICE_TICKS,
    onPlayer = opts and opts.onPlayer == true, kind = opts and opts.kind }
end

function FollowerAdapter:tick()
  local n = self.notice
  if n then
    n.age, n.left = n.age + 1, n.left - 1
    if n.age >= FollowerAdapter.NOTICE_TICKS then self.notice = nil end
  end
  local npc = EnginePatch.followerCurrent()
  if not npc then
    self.leadSpecies, self.style = nil, nil
    self.wasMoving = false
    self.lastNpc, self.emerge, self.hidByUs = nil, nil, false
    self:resetDisplay()
    -- (HeartGold's own ball scenes take it off the field: a fight is called off here too, and
    -- a knockout still pays)
    local b = self.behaviors and self.role and self.behaviors[self.role]
    if b and b.target ~= nil and b.abandon then pcall(b.abandon, b) end
    if self.actState then self:resetBehaviors() end
    return
  end
  self:_showAfterBattle(npc)
  -- while you Pet / Play / Talk with it: the effect matching its face (lib/mood_fx.lua)
  local moodKind = self.interaction and self.interaction.moodKind and self.interaction:moodKind() or nil
  if moodKind ~= self.moodKind then
    self.moodKind, self.moodAge = moodKind, 0
  elseif moodKind then
    self.moodAge = self.moodAge + 1
  end
  self.fxClock = (self.fxClock or 0) + 1
  -- with you (Pet / Play / Talk: its message, the menu, the scene): its type's puff runs
  local st = self.interaction and self.interaction.state
  if st == "report" or st == "menu" or st == "anim" or st == "result" then
    self.withYouAge = (self.withYouAge or -1) + 1
  else
    self.withYouAge = nil
  end
  local mon, role
  if self.companion then
    self._party = EnginePatch.partyMons(self._party or {})
    mon, role = self.companion:resolve(self._party)
  else
    local sp = EnginePatch.leadPartySpecies()
    mon, role = sp and { species = sp } or nil, "follow"
  end
  -- the same Pokemon as last tick (same table, personality, species, role): its record
  -- again instead of a new one (and a shiny check) every tick
  local last = self._lastTarget
  local target
  if last and last.mon == mon and last.role == role and mon and last.pid == mon.personality
      and last.sp == mon.species and last.form == mon.form then
    target = last.target
  else
    target = dispOf(mon, role)
    self._lastTarget = { mon = mon, role = role, pid = mon and mon.personality, sp = mon and mon.species,
                         form = mon and mon.form, target = target }
  end
  -- the Follower option off: it stays in its ball (_tickRecall), and a new companion
  -- (party order, the party menu) changes over unseen -- no swap scene, no field lock
  self.off = not Config.followerOn(self.mod)
  if not self.disp then
    self.disp = target
  elseif self.swap then
    if self.off then
      self.disp = self.swapTarget or target
      self:_endSwap()
    else
      self:_tickSwap()
    end
  elseif target.key ~= self.disp.key then
    if self.off then
      self.disp = target
    elseif sameMonNewJob(self.disp, target, self.renderer) then
      self.disp = target
    elseif not (EnginePatch.screenBusy and EnginePatch.canStartInteraction) then
      self.disp = target -- no engine to hold a scene in: just change over
    elseif FollowerAdapter.canSwap() and not self.action then
      self:_beginSwap(target)
      self:_tickSwap()
    end
  elseif target.id ~= self.disp.id then
    self.disp = target -- the same companion as another species (it evolved): shown at once, no ball
  elseif mon then
    self.disp.mon = mon -- the same companion: keep its live data
  end
  local species = self.disp.species
  self.role, self.mon = self.disp.role, self.disp.mon
  self:_tickReady()
  local style = Config.spriteStyle(self.mod)
  local shiny = self.disp.shiny == true
  local form = self.disp.form
  if species ~= self.leadSpecies or form ~= self.leadForm or style ~= self.style or shiny ~= self.leadShiny
      or npc.sprite ~= self.renderer then
    self.leadSpecies, self.leadForm, self.style, self.leadShiny = species, form, style, shiny
    local dex = species and FormSource.artKeyFor(self.mod, species, form, self.mon and self.mon.personality) or nil
    if not dex then
      self.renderer = nil
      npc.sprite = nil
    else
      self.isFloater = SpriteSource.isFloater(self.mod, dex)
      self.renderer = RendererFactory.new(self.mod, dex, shiny, style)
      self.renderer.species, self.renderer.form = species, form
      npc.sprite = self.renderer
    end
  end
  if not self.renderer then
    self.action, self.actState = nil, nil
    return
  end
  -- walking out of a doorway: hidden in it, fading in as it steps out; nothing
  -- else (a scene, a Forager trip ...) starts until it is out
  -- a render pipeline draws the world (SuperVoxel69's 3D view): every actor is an upright
  -- card on its own tile, cut to a box round its feet, so the flat view's spacing and
  -- ducking below only cut the partner off; it stands on its own tile and the 3D view
  -- decides what is in front (eased back like a turn)
  self.cards = EnginePatch.cardActors and EnginePatch.cardActors() or false
  self:_tickRipple(npc)
  local emerging = self:_tickEmerge(npc)
  local scene = nil
  if not emerging then scene = self:_tickAction() or self:_tickBehavior(npc) end
  -- standing with you, nothing else going on: glad you asked, or its ability shows
  -- (lib/partner_flavour.lua)
  if not scene then scene = self:_tickCheer() or self:_tickFlavour(npc, emerging) end
  self:_tickCure(npc)
  self.sceneNow = scene

  -- PMDCollab: the renderer animates itself from a tick clock (Walk while
  -- the follower steps, Idle while it stands) -- none of the pose, grass
  -- pushback or glide handling below applies to it.
  if self.renderer.isPmd then
    local r = self.renderer
    if r.idleDelay ~= Config.PMD_FOLLOWER_IDLE_DELAY then
      -- first tick of a new sprite: it waits the full delay before idling too
      r.idleDelay = Config.PMD_FOLLOWER_IDLE_DELAY
      if r.anim == "idle" then r.idleHold, r.restEase = r.idleDelay, 1 end
    end
    r.idleSpeed = Config.PMD_FOLLOWER_IDLE_SPEED
    local moving = npc.moving or false
    if scene then
      -- a scene drives the animation: Walk while it runs, a quick Idle for Pet
      moving = scene.moving == true
      if scene.bounce then
        r.idleHold, r.idleSpeed = 0, scene.idleSpeed or 1
      elseif scene.idleSpeed then
        r.idleSpeed = scene.idleSpeed -- (livelier, after the usual rest)
      end
    end
    -- running: the Walk at double pace, as fast as its steps -- the one-tick "not moving"
    -- gaps between chained steps included, where the Walk lingers (a scene sets its own)
    local walking = moving or r.anim == "walk"
    local runMul = (walking and EnginePatch.playerIsRunning()) and (Config.PMD_FOLLOWER_RUN_ANIM or 1) or 1
    if scene then r.walkMul = scene.walkMul or 1 else r.walkMul = runMul end
    if scene and scene.anim and (scene.anim ~= "idle" or scene.animSpeed == 0) then
      -- (Idle at speed 0: held still -- a nap with no sleeping pose)
      r:advanceAs(scene.anim, scene.animSpeed)
    else
      r:advance(moving)
    end
    -- Space it out by the art it shows the way it walks, the same rule as the HGSS
    -- style below (ActorRenderer.followerPush): none walking down (it trails above, its
    -- art rising away from the player), its height above the tile walking up (it trails
    -- below, drawn in front), sideways how far its head reaches ahead of its tile
    -- (measured: side views are seldom centred). Eased so a turn glides.
    local PmdRenderer = lazy("pmd_renderer")
    local cw = PmdRenderer.contentSize(r.info, r:hdScale())
    local push, along = self:_spacing(r, npc, function(f) return cw, r:headLift(), r:frontReach(f) end)
    local tx, ty = ActorRenderer.behindOffset(along, push)
    if not Config.smoothFollow(self.mod) then
      -- Smooth Follow off: spaced out the same, but no glide -- it snaps to its place
      -- behind the player on a turn, step for step like the original games
      r.pushX, r.pushY, r.pushPlaced = tx, ty, true
      self:_tickRecall(npc, r)
      return
    end
    -- a turn takes the same time for every sprite, which makes a big one's
    -- offset race across the screen: cap the speed so it glides instead
    -- (the speed goes by the larger of the new push and the offset it is leaving, never
    -- by the new push alone: a small sprite facing down has a push of 0, which would
    -- make the speed 0 and leave it stuck off to the side after a sideways turn)
    local travel = math.max(push, math.abs(r.pushX or 0), math.abs(r.pushY or 0))
    -- (with a floor, so it lands exactly instead of easing toward the target forever)
    local maxStep = math.min(math.max((travel * 2) / FollowerAdapter.STEP_TICKS, 0.25), Config.PMD_FOLLOWER_TURN_SPEED)
    if r.pushPlaced then
      r.pushX = ActorRenderer.approach(r.pushX, tx, maxStep)
      r.pushY = ActorRenderer.approach(r.pushY, ty, maxStep)
    else
      r.pushX, r.pushY, r.pushPlaced = tx, ty, true -- a new sprite starts in place
    end
    self:_tickRecall(npc, r)
    return
  end

  -- The walk pose (walkA / walkB, or runA / runB): the walk cycle below, on its own clock.
  local moving = npc.moving or false
  local standHalf = false -- walking, in a stand frame of the cycle
  if scene then
    -- a scene walks in place: alternate the A/B walk pose every half step
    moving = scene.moving == true
    if moving then self.stepParity = math.floor(self.actClock / (FollowerAdapter.STEP_TICKS / 2)) % 2 == 0 end
    self.wasMoving = moving
  else
    -- The walk cycle: one foot's walk frame, stand, the other foot's, stand -- each held half
    -- a step (the follower's own step length: a run mod's movement.speed or the catch-up
    -- shortens it), never under WALK_HOLD_MIN ticks, on one clock for as long as it keeps
    -- walking. Timed against a fixed 16-tick step before, a faster step (a bike, a speed mod,
    -- the catch-up) never reached its stand half: the cycle was walk, other walk, and a
    -- flier's wings blurred or stood still. The engine's follower is "not moving" for one
    -- tick between steps: that tick is still walking (no idle flap pops in).
    if moving then self.restTicks = 0 else self.restTicks = (self.restTicks or 0) + 1 end
    local walking = moving or (self.walkClock ~= nil and self.restTicks <= 1)
    if not walking then
      self.walkClock = nil
    else
      if not self.walkClock then
        self.walkClock = 0
        self.stepParity = not self.stepParity -- each walk starts on the other foot
      end
      local stepLen = tonumber(npc.stepFrames)
        or (EnginePatch.playerIsRunning() and FollowerAdapter.STEP_TICKS / 2 or FollowerAdapter.STEP_TICKS)
      local hold = math.max(FollowerAdapter.WALK_HOLD_MIN, math.floor(stepLen / 2))
      local phase = math.floor(self.walkClock / hold) % 4
      standHalf = phase % 2 == 1
      self.footA = (phase == 0) == self.stepParity
      self.walkClock = self.walkClock + 1
    end
    moving = walking
    self.wasMoving = moving
  end

  local pose = ActorRenderer.POSE_STAND
  if scene and scene.bounce then
    pose = ActorRenderer.idleFlapPose(self.actClock, scene.flapTicks or Config.IDLE_FLAP_TICKS)
  elseif moving and not standHalf then
    local a = self.stepParity
    if not scene then a = self.footA end
    if EnginePatch.playerIsRunning() then
      pose = a and ActorRenderer.POSE_RUN_A or ActorRenderer.POSE_RUN_B
    else
      pose = a and ActorRenderer.POSE_WALK_A or ActorRenderer.POSE_WALK_B
    end
  end
  -- A floating/flying lead keeps flapping slowly while standing still.
  if not moving and self.isFloater then
    self.flapClock = self.flapClock + 1
    pose = ActorRenderer.idleFlapPose(self.flapClock, Config.IDLE_FLAP_TICKS)
  end
  self.renderer.poseOverride = pose

  self.renderer.presentation = self:_drawnOnWater(npc)
    and SpriteSource.DEFAULT_WATER_PRESENTATION or SpriteSource.PRESENTATION_LAND

  -- "Spacing out" a large (True Size) follower so it doesn't visually
  -- overlap the player ahead of it -- the single-follower analog of Wilds
  -- of Kanto Revival's multi-trailer convoy spacing. Cosmetic-only, applied
  -- entirely inside ActorRenderer:draw() (largePushback/behindOffset) --
  -- this mod does NOT own the follower's movement (src/world/game3/
  -- Follower.lua does), so nudging npc.px/py/cellX/cellY here would get
  -- baked into the engine's OWN fromX/targetX bookkeeping on the next step
  -- and compound every subsequent step; never touch those fields for this.
  -- Only a sprite wider than one tile needs it: a no-op for the species
  -- whose HGSS / PokeMMO art fits in 16px.
  -- Sized by the art it shows the way it walks (ActorRenderer.followerPush): walking
  -- down it trails above the player and needs no room; walking up it trails below,
  -- drawn in front, and is kept back by its height; sideways by its width. (By the
  -- frame's width in every direction before: a big frame trailed far above the player
  -- walking down and crowded over them walking up.) Unreadable art -> the frame width.
  local pushback, along = 0, npc.facing
  if self.renderer.style == SpriteSource.STYLE_POKEMMO and (not self.cards or HdField.panels()) then
    -- (at rest its stand frame's reach: a walk frame can lunge further; "at rest" =
    -- still for a few ticks, not the one-tick pause between two steps)
    if moving then self.stillTicks = 0 else self.stillTicks = (self.stillTicks or 0) + 1 end
    local still = self.stillTicks > 8
    local aw = self.renderer:artSize(npc.facing, still)
    if aw then
      pushback, along = self:_spacing(self.renderer, npc, function(f) return self.renderer:artSize(f, still) end)
    else
      local fw = self.renderer:visualWidth()
      if fw and fw > CELL then
        pushback = (fw - CELL) / 2
      end
    end
  end
  self.renderer.largePushback = pushback

  -- Ease the applied offset toward the facing's target instead of letting it
  -- flip in one frame on a turn (the same glide Wilds of Kanto Revival gives
  -- its trailers). A full swing takes about one step (STEP_TICKS logic ticks),
  -- paced by the larger of the new push and the offset it is leaving (a push of 0
  -- facing down must still glide the old offset home). Cosmetic only, as above.
  local r = self.renderer
  local tx, ty = ActorRenderer.behindOffset(along, pushback)
  local travel = math.max(pushback, math.abs(r.pushX or 0), math.abs(r.pushY or 0))
  if travel == 0 then
    r.pushX, r.pushY = nil, nil
  elseif not Config.smoothFollow(self.mod) then
    r.pushX, r.pushY = tx, ty -- Smooth Follow off: the same spacing, no glide on a turn
  else
    local maxStep = (travel * 2) / FollowerAdapter.STEP_TICKS
    r.pushX = ActorRenderer.approach(r.pushX, tx, maxStep)
    r.pushY = ActorRenderer.approach(r.pushY, ty, maxStep)
  end
  self:_tickRecall(npc, r)
end

--- How far (px) the partner is kept back behind the player along `facing`, for art `w` x `h`
--- reaching `front` ahead of its centre: the flat rule (ActorRenderer.followerPush); none in a
--- 3D pipeline's cards (SuperVoxel69 keys a card by its tile: a push only cut the art off);
--- where the pipeline stands it up as a panel of its own (Papermon) the panel itself moves
--- (panelActor), up / down by its height there (ActorRenderer.panelPush).
--- `measure(facing)` -> w, h, front; returns the push and the facing it is behind. In a
--- panel it is kept back straight away from the player (FollowerAdapter.awayFacing), not by
--- its own facing: that turns a step late, and the depth push would shove it into the player.
function FollowerAdapter:_spacing(r, npc, measure)
  local facing = npc.facing
  if not self.cards then return ActorRenderer.followerPush(facing, measure(facing)), facing end
  if not HdField.panels() then return 0, facing end
  local ppx, ppy = EnginePatch.playerPixel()
  facing = FollowerAdapter.awayFacing(npc.px, npc.py, ppx, ppy)
  if not facing then return 0, npc.facing end
  local w, h, front = measure(facing)
  -- (by its full height, as every mark over it goes: one facing's frame can be shorter)
  h = math.max(tonumber(h) or 0, (r.headLift and r:headLift()) or 0)
  local k = r.panelFactor and r:panelFactor() or 1
  return ActorRenderer.panelPush(facing, w, h, front, k), facing
end

--- The facing whose "behind" points from the player at (`px`, `py`) to a follower at (`fx`,
--- `fy`) (ActorRenderer.behindOffset): its side of the player on the longer axis, nil when
--- they stand on one spot. Pure (tested).
function FollowerAdapter.awayFacing(fx, fy, px, py)
  if not (fx and fy and px and py) then return nil end
  local dx, dy = fx - px, fy - py
  if math.abs(dx) < 0.5 and math.abs(dy) < 0.5 then return nil end
  if math.abs(dx) > math.abs(dy) then return dx > 0 and "left" or "right" end
  return dy > 0 and "up" or "down"
end

--- The engine's follower actor (engine_patch's followerActor hook) where a pipeline stands it
--- up as a panel of its own (Papermon, lib/hd_field.lua panels): there its renderer's push
--- cannot move it (the panel is cut to a box on its tile), so the panel moves by the push
--- instead and the renderer draws as if pushed nowhere. nil = the engine's own actor.
function FollowerAdapter:panelActor(a)
  local r = self.renderer
  if not (r and a.renderer == r) then return nil end
  if not HdField.panels() then
    -- (away from its tile on a job: in front of or behind the player by where it is drawn)
    local away = r.act and tonumber(r.act.dy) or 0
    if not self.cards and math.abs(away) >= 8 then a.sortY = (a.sortY or a.y) + away return a end
    return nil
  end
  -- (away from its tile on a job or in a scene: the panel goes along, or it is cut off)
  local act = r.act
  local dx = (r.pushX or 0) + (act and act.dx or 0)
  local dy = (r.pushY or 0) + (act and act.dy or 0)
  if dx == 0 and dy == 0 then return nil end
  local p = self._panel
  if not p then
    -- (one stand-in, reused: Papermon asks for its draw box and draws, nothing else)
    local proxy = {}
    p = { renderer = proxy }
    proxy.drawSize = function(_, facing)
      local real = p.real
      if real and real.drawSize then return real:drawSize(facing) end
    end
    proxy.draw = function(_, x, y, ...)
      local real = p.real
      if real then return real:draw(x - p.dx, y - p.dy, ...) end
    end
    self._panel = p
  end
  p.real, p.dx, p.dy = r, dx, dy
  p.kind, p.i, p.sortY, p.elevation = a.kind, a.i, (a.sortY or a.y) + dy, a.elevation
  p.facing, p.walkPhase, p.x, p.y = a.facing, a.walkPhase, a.x + dx, a.y + dy
  return p
end

--- Called from the same `collectActors` hook as lib/spawn_manager.lua's
--- own (engine_patch's `collectActors` hook, main.lua) -- appends the
--- "sinking into grass" overlay (lib/grass_cover.lua) for the follower's
--- CURRENT cell, if it's standing in one right now. The follower's own
--- actor entry is pushed by the engine itself (src/world/game3/Follower.lua's
--- actor(), called directly by field_view.lua BEFORE our wrapped
--- collectActors runs) -- this only adds the extra overlay, never the
--- follower's own sprite. `idBase = 0`, distinct from every wild-mon id
--- (lib/spawn_manager.lua's ids start at 1).
--- Each tile the follower steps onto that ripples for the player (pond water, a
--- puddle) gets the engine's ripple too. A fresh follower (a map change re-creates it)
--- is only noted, so appearing on water makes no ripple.
function FollowerAdapter:_tickRipple(npc)
  local cx, cy = npc.cellX, npc.cellY
  if npc ~= self.rippleNpc then
    self.rippleNpc, self.rippleX, self.rippleY = npc, cx, cy
    return
  end
  if cx == self.rippleX and cy == self.rippleY then return end
  self.rippleX, self.rippleY = cx, cy
  if npc.hidden or self:isRecalled() then return end
  if EnginePatch.ripplesAt and EnginePatch.ripplesAt(cx, cy) then EnginePatch.startRipple(cx, cy) end
end

--- The follower's water reflection, for lib/reflection.lua (the drawBehind hook).
function FollowerAdapter:reflections(list)
  local npc = EnginePatch.followerCurrent()
  local r = self.renderer
  if not (npc and r and r.reflectionGeometry) or npc.hidden then return end
  -- one record, refilled every frame (lib/reflection.lua remembers its tile check on it)
  local rec = self._refl
  if not rec then
    rec = { geo = {}, cell = {} }
    self._refl = rec
  end
  local geo = r:reflectionGeometry(npc.px or npc.cellX * CELL, npc.py or npc.cellY * CELL,
    npc.facing, ActorRenderer.POSE_STAND, rec.geo)
  if not geo then return end
  local moving = npc.moving and npc.targetX ~= nil
  local cell = rec.cell
  cell.cx, cell.cy = moving and npc.targetX or npc.cellX, moving and npc.targetY or npc.cellY
  cell.pcx, cell.pcy = npc.cellX, npc.cellY
  list[#list + 1] = rec
end

function FollowerAdapter:collectActors(actors)
  local npc = EnginePatch.followerCurrent()
  if not npc or npc.hidden then return end
  local ball = self.actState and self.actState.ball
  if ball then
    actors[#actors + 1] = FollowerActions.ballActor(ball, npc.px, npc.py, npc.elevation)
  end
  local held = self.swapState and self.swapState.ball
  if held then
    local px, py = EnginePatch.playerPixel()
    if px then
      actors[#actors + 1] = FollowerActions.ballActor(held, px, py, EnginePatch.playerElevation())
    end
  end
  -- the Poke Ball it goes into / comes out of (lib/ball_drop.lua), under its feet where it
  -- is drawn: its tile or the glide behind the player
  local drop = self.ballState
  local r = self.renderer
  if drop and r and npc.px and npc.py then
    local pushX, pushY = r.pushX, r.pushY
    if pushX == nil or pushY == nil then pushX, pushY = ActorRenderer.behindOffset(npc.facing, r.largePushback) end
    local act = r.act
    local ox = npc.px + pushX + (act and act.dx or 0)
    local oy = npc.py + pushY + (act and act.dy or 0)
    actors[#actors + 1] = FollowerActions.ballActor(drop, ox, oy, npc.elevation)
  end
  local role = self.behaviors and self.behaviors[self.role]
  if role and role.collectActors and not self.away then role:collectActors(actors) end
  local markStart = #actors + 1 -- (the marks over it start here: PanelMarks below)
  local popup = self.actState and self.actState.popup
  local notice = self.notice
  if notice and notice.onPlayer then
    -- the player's call-out, over their own head (wherever the partner is)
    local ppx, ppy = EnginePatch.playerPixel()
    if ppx then
      local a = PopupText.actor(notice.text, ppx, ppy, EnginePatch.playerElevation(),
        PLAYER_HEAD - CELL + POPUP_GAP, 2, notice.age, notice.left, notice.kind)
      -- over the map's top layer too (a tree / roof next to the player never hides it)
      if a then
        a.oamPriority = 1
        actors[#actors + 1] = PanelMarks.mark(a, ppx + CELL / 2, ppy + CELL, PLAYER_HEAD, 1, false,
          PanelMarks.LABEL, PanelMarks.LABEL_ROOM)
      end
    end
  elseif not popup and notice and self.renderer and (self.renderer.recall or 1) >= 0.5 then
    popup = notice
  end
  local ready, readyKind
  if not popup and self.renderer and (self.renderer.recall or 1) >= 0.5 then ready, readyKind = self:readyLabel() end
  if popup or ready then
    -- over where the sprite is actually drawn: tile + spacing + the act's offset
    local r = self.renderer
    local act = r and r.act
    local state = self.actState or {}
    -- just over its head as drawn now (headLiftNow: its pose and facing now, Species Sizes
    -- included; squashed under an eave), not a fixed height
    local head = (r and (r.headLiftNow and r:headLiftNow() or r:headLift())) or CELL
    head = head * (1 - ((r and r.duck) or 0))
    local lift = math.max(2, math.floor(head - CELL + POPUP_GAP + 0.5))
    local a = PopupText.actor(popup and popup.text or ready,
      npc.px + ((r and r.pushX) or 0) + ((r and r.squeezeDx) or 0) + ((act and act.dx) or state.dx or 0),
      npc.py + ((r and r.pushY) or 0) + ((r and r.duckDy) or 0) + ((act and act.dy) or state.dy or 0),
      npc.elevation, lift, popup and 0 or 1,
      popup and popup.age or self.readyClock, popup and popup.left, readyKind or (popup and popup.kind))
    if a then actors[#actors + 1] = a end
  end
  -- a shiny partner twinkles now and then (not while recalled into the player, nor while it
  -- stands on the player's own spot -- just after a map change -- hidden behind them)
  local sr = self.renderer
  local ppx, ppy
  if EnginePatch.playerPixel then ppx, ppy = EnginePatch.playerPixel() end -- (both values: `a and f()` keeps one)
  local underPlayer = ppx ~= nil and ppy ~= nil and npc.px ~= nil and math.abs(npc.px - ppx) < 1
    and math.abs(npc.py - ppy) < 1
  if self.leadShiny and sr and npc.px and npc.py and (sr.recall or 1) >= 1 and sr.headLift and not npc.hidden
      and not underPlayer then
    self.sparkleAge = (self.sparkleAge or 0) + 1
    local act = sr.act
    local feetY = npc.py + CELL + (sr.pushY or 0) + (sr.duckDy or 0) + ((act and act.dy) or 0)
    local lift = (sr:headLift() or CELL) * (1 - (sr.duck or 0))
    local a = ShinySparkle.actor(self.sparkleAge, 0, npc.px + CELL / 2 + (sr.pushX or 0) + (sr.squeezeDx or 0) + ((act and act.dx) or 0),
      feetY - lift, lift * 0.85, ShinySparkle.bodyWidth(sr) * 0.5 * 0.8, feetY + 1, npc.elevation)
    if a then actors[#actors + 1] = a end
  end
  -- its own touches (lib/partner_fx.lua): sparkles while it is ready to evolve; a puff of its
  -- type while you Pet / Play / Talk with it, or now and then with the Type Aura option --
  -- unless it has a signature effect of its own (lib/signature_fx.lua), which stands in for
  -- that generic aura
  if sr and npc.px and npc.py and (sr.recall or 1) >= 1 and sr.headLift and not underPlayer then
    local act = sr.act
    local x = npc.px + (sr.pushX or 0) + (sr.squeezeDx or 0) + ((act and act.dx) or 0)
    local y = npc.py + (sr.pushY or 0) + (sr.duckDy or 0) + ((act and act.dy) or 0)
    local lift = (sr:headLift() or CELL) * (1 - (sr.duck or 0))
    local parts
    local pending = self.readyPending
    if pending and pending.evolve then parts = PartnerFx.evolveParts(self.fxClock or 0) end
    local species = self.disp and self.disp.species
    if species ~= self.fxSpecies then self.fxSpecies, self.fxKind = species, species and PartnerFx.kindFor(species) end
    local puff
    if self.fxKind and self.withYouAge then
      puff = PartnerFx.typePuffParts(self.fxKind, self.withYouAge, PartnerFx.PUFF_PERIOD)
    elseif self.fxKind and Config.typeAura(self.mod) and not self.action and not SignatureFx.specFor(sr.dex) then
      puff = PartnerFx.typePuffParts(self.fxKind, self.fxClock or 0, PartnerFx.AURA_PERIOD)
    end
    parts = PartnerFx.join(parts, puff)
    local a = parts and PartnerFx.actor(parts, x, y, lift, npc.elevation, 3)
    if a then actors[#actors + 1] = a end
  end
  -- crouching under a roof's edge: a sweat drop at the top corner of its (squashed) head
  -- talking with it: hearts, notes, a rain cloud ... over the top of its head
  if self.moodKind and sr and (sr.recall or 1) >= 0.5 and sr.headLift then
    local act = sr.act
    local feetY = npc.py + CELL + (sr.pushY or 0) + (sr.duckDy or 0) + ((act and act.dy) or 0)
    local top = feetY - ((sr.headLiftNow and sr:headLiftNow() or sr:headLift()) or CELL) * (1 - (sr.duck or 0))
    local x = npc.px + CELL / 2 + (sr.pushX or 0) + (sr.squeezeDx or 0) + ((act and act.dx) or 0)
    -- (headLiftNow: the head as it is drawn now)
    actors[#actors + 1] = MoodFx.actor(self.moodKind, self.moodAge or 0, x, top - Config.MARK_GAP, feetY + 1,
      math.min(1, (self.moodAge or 0) / 10))
  end
  -- napping (Truant / Comatose): z's over its head
  local zzz = self.sceneNow and self.sceneNow.zzz
  if zzz and sr and (sr.recall or 1) >= 0.5 and npc.px and npc.py then
    self.zzzAge = (self.zzzAge or 0) + 1
    local head = lazy("eco_sleep").headOf(sr, type(zzz) == "string" and zzz or nil)
    self._zzz = lazy("wild_emote").zzzActor(self.zzzAge, npc.px + (sr.pushX or 0) + (sr.squeezeDx or 0),
      npc.py + (sr.pushY or 0) + (sr.duckDy or 0), head * (1 - (sr.duck or 0)), 9990, nil, nil, nil, self._zzz)
    actors[#actors + 1] = self._zzz
  end
  if self.sweatAge and sr and (sr.recall or 1) >= 0.5 and sr.headLift then
    local height = (sr.headLiftNow and sr:headLiftNow() or sr:headLift()) or CELL
    local squashed = height * (1 - (sr.duck or 0))
    local half = drawnWidth(sr) / 2 * (1 - (sr.squeeze or 0))
    -- on the side it faces (its head), touching the top of it
    local facing = (sr.act and sr.act.facing) or npc.facing
    local side = facing == "left" and -1 or 1
    local x = npc.px + CELL / 2 + (sr.pushX or 0) + (sr.squeezeDx or 0) + side * math.floor(half * 0.35)
      - (side < 0 and 5 or 0)
    local feetY = npc.py + CELL + (sr.pushY or 0) + (sr.duckDy or 0)
    local cfg = Config.FOLLOWER_DUCK
    -- squashed down or squeezed through a gap, whichever is harder
    local strain = math.max(sr.duck or 0, (sr.squeeze or 0) * (1 - cfg.minScale) / math.max(0.01, 1 - cfg.squeezeMin))
    local fade = math.min(1, (strain - cfg.sweatFrom) / 0.08)
    -- the harder it is squashed, the more it sweats (1 .. sweatMax drops, faster)
    local intensity = (strain - cfg.sweatFrom) / math.max(0.01, (1 - cfg.minScale) - cfg.sweatFrom)
    -- the other drops on the other side of its head (toward its middle when it faces away)
    local span = side * -math.max(8, math.floor(math.min(half, 24) * 0.7))
    local drops = SweatDrop.drops(self.sweatAge, intensity, cfg.sweatMax, span)
    actors[#actors + 1] = SweatDrop.actor(drops, x, feetY - squashed + 3, feetY + 1, 1, fade)
  end
  -- a pipeline standing actors up as panels (Papermon): each mark over it stands on its feet
  -- (its panel's: the tile + its spacing, panelActor)
  if #actors >= markStart and sr and npc.px and npc.py and HdField.panels() then
    local lift = (sr.headLift and sr:headLift()) or CELL
    local k = sr.panelFactor and sr:panelFactor() or 1
    local act = sr.act
    local fx = npc.px + CELL / 2 + (sr.pushX or 0) + (act and act.dx or 0)
    local fy = npc.py + CELL + (sr.pushY or 0) + (act and act.dy or 0)
    local frame = HdField.frame
    for i = markStart, #actors do
      local a = actors[i]
      if type(a) == "table" and a._pm ~= frame then
        local kind = a.kind
        PanelMarks.mark(a, fx, fy, lift, k, kind == "ow_shiny_sparkle" or kind == "ow_partner_fx",
          kind == "follower_popup" and PanelMarks.LABEL or nil, kind == "follower_popup" and PanelMarks.LABEL_ROOM or nil)
      end
    end
  end
  -- the grass goes on the tiles under the sprite's real feet: it is spaced away
  -- from its own tile (and a scene may slide it), and a big one is wider than a tile
  local r = self.renderer
  local shown = GrassCover.shown(r) -- (0 once it is inside the player: no grass)
  local act = r and r.act
  local offX = (r and r.pushX or 0) + (r and r.squeezeDx or 0) + (act and act.dx or 0)
  local offY = (r and r.pushY or 0) + (act and act.dy or 0)
  local width, ground = CELL, CELL -- the ground point's depth in the tile
  if r and r.isPmd then
    local PmdRenderer = lazy("pmd_renderer")
    width = PmdRenderer.contentSize(r.info, r:hdScale())
    ground = PmdRenderer.groundOf(r.info and r.info.walk, PmdRenderer.scaleOf(r.info))
  elseif r and r.frameWidth then
    width = r:visualWidth() or CELL
  end
  local npx, npy = npc.px or npc.cellX * CELL, npc.py or npc.cellY * CELL
  GrassCover.appendFeet(actors, npx + CELL / 2 + offX, npy + ground + offY,
    width * 0.6, npy + (act and act.dy or 0), npc.elevation, 0, shown)
  -- Lavaridge's hot spring: the engine's water band over its lower half, as on the player
  if not npc.hidden then
    local toX = npc.moving and npc.targetX or npc.cellX
    local toY = npc.moving and npc.targetY or npc.cellY
    -- (its feet: the tile's bottom -- PMD art is raised so it never reaches below the player's)
    HotSprings.append(actors, npx + CELL / 2 + offX, npy + CELL + offY + (r and r.duckDy or 0), width,
      npc.cellX, npc.cellY, toX, toY, npy, npc.elevation, 0, r and r.alpha)
  end

end

return FollowerAdapter
