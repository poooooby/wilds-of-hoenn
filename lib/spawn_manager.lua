-- Lifecycle: map enter -> place visible wild Pokemon -> per-tick behaviour
-- and refill -> map exit despawns everything. The only module that owns
-- entity state; engine_patch.lua's wraps call into this one.
local V = ...
local Config = V.require("config")
local EnginePatch = V.require("engine_patch")
local EncounterSource = V.require("encounter_source")
local Vacancies = V.require("vacancies")
local Behavior = V.require("behavior")
local Shiny = V.require("shiny")
local ActorRenderer = V.require("actor_renderer")
local PmdRenderer = V.require("pmd_renderer")
local RendererFactory = V.require("renderer_factory")
local Reachability = V.require("reachability")
local SpriteSource = V.require("sprite_source")
local FormSource = V.require("form_source")
local GrassCover = V.require("grass_cover")
local HotSprings = V.require("hot_springs")
local ModernSpawns = V.require("modern_spawns_bridge")
local SpawnFilters = V.require("spawn_filters")
local NdexBridge = V.require("ndex_bridge")
local SweetScentHearts = V.require("sweet_scent_hearts")
local ForageSparkle = V.require("forage_sparkle")
local SpawnFx = V.require("spawn_fx")
local SkyFlyers = V.require("sky_flyers")
local WaterLife = V.require("water_life")
local WildReactions = V.require("wild_reactions")
local WildEmote = V.require("wild_emote")
local ShinySparkle = V.require("shiny_sparkle")
local HdField = V.require("hd_field")
local PanelMarks = V.require("panel_marks")
local EcoProfile = V.require("eco_profile")
local Eco = V.require("eco")
local EcoWater = V.require("eco_water")
local EcoLand = V.require("eco_land") -- (also registers the land activities)
local EcoHunt = V.require("eco_hunt")
local EcoSleep = V.require("eco_sleep")   -- (each registers its activities with lib/eco.lua)
local EcoBurrow = V.require("eco_burrow")
local EcoAir = V.require("eco_air")
local EcoGlow = V.require("eco_glow")
local CellPath = V.require("cell_path")

local SpawnManager = {}
SpawnManager.__index = SpawnManager

function SpawnManager.new(mod)
  local self = setmetatable({
    mod = mod,
    source = EncounterSource.new(mod),
    vacancies = Vacancies.new(), -- places waiting for a new Pokemon
    entities = {}, -- id -> entity
    order = {}, -- stable draw/iteration order
    nextId = 1,
    mapId = nil,
    game = nil,
  }, SpawnManager)
  -- a wild Pokemon never steps where another stands or is stepping to (lib/behavior.lua)
  Behavior.occupied = function(x, y, me) return self:occupiedBy(x, y, me) ~= nil end
  return self
end

--- Is a live water spawn of profile `water` kind ("leaper" / "whale") out on this map?
function SpawnManager:hasWaterKind(kind)
  for _, e in pairs(self.entities) do
    if e.terrain == "water" and e.state == Config.STATE.AVAILABLE and e.profile and e.profile.water == kind then
      return true
    end
  end
  return false
end

--- The live wild Pokemon (other than `me`) standing on (x, y) or stepping into it, or nil.
function SpawnManager:occupiedBy(x, y, me)
  for _, o in pairs(self.entities) do
    if o ~= me and o.state ~= Config.STATE.DESPAWNED and not (o.fx and o.fx.under)
      and ((o.cellX == x and o.cellY == y) or (o.moving and o.targetX == x and o.targetY == y)
        or (o.eco and o.eco.rx == x and o.eco.ry == y)) then
      return o
    end
  end
  return nil
end

-- one scratch set per kind, refilled for each path search (a search never runs inside
-- another, and nobody moves while it runs)
local function clearSet(t)
  for k in pairs(t) do t[k] = nil end
  return t
end

--- The cells occupiedBy would answer for (any `x, y` but `me`'s), as a set keyed by
--- CellPath.key -- built once before a path search instead of scanning every Pokemon for
--- every cell it visits. The set is reused: read it during that search only.
function SpawnManager:occupiedSet(me)
  local set = clearSet(self._occSet or {})
  self._occSet = set
  local key = CellPath.key
  for _, o in pairs(self.entities) do
    if o ~= me and o.state ~= Config.STATE.DESPAWNED and not (o.fx and o.fx.under) then
      if o.cellX then set[key(o.cellX, o.cellY)] = true end
      if o.moving and o.targetX then set[key(o.targetX, o.targetY)] = true end
      if o.eco and o.eco.rx then set[key(o.eco.rx, o.eco.ry)] = true end
    end
  end
  return set
end

-- Is `e` coming or going by air (lib/sky_flyers.lua, mode "swoop") or swimming under the
-- sea (lib/water_life.lua, mode "swim")? Either way it is not on its tile yet / any more.
local function travelling(e)
  return e.fx ~= nil and (e.fx.mode == "swoop" or e.fx.mode == "swim")
end
SpawnManager._travelling = travelling

-- the module that moves a travelling entity: the sky for a swoop, Water Life for a swim
function SpawnManager:_traveller(fx)
  if fx and fx.mode == "swim" then return self.water end
  return self.sky
end

function SpawnManager:clearAll()
  self.hunt = nil
  -- a flight / swim cut short gives back its perch and canvas
  for _, e in pairs(self.entities) do
    if travelling(e) then
      local h = self:_traveller(e.fx)
      if h then h:endFlight(e.fx) end
    end
  end
  self.entities = {}
  self.order = {}
  self.vacancies:clear()
  self.filled = false -- the map's first fill is instant; spawns after it arrive (lib/spawn_fx.lua)
end

--- Measures what the player can reach from where they stand (see
--- lib/reachability.lua) and restricts spawning to it. Fails OPEN: without
--- the engine pieces or a start cell, no restriction is applied and the map
--- behaves exactly as before.
function SpawnManager:_rebuildReach()
  self.reach, self.reachCount, self.reachAge = nil, nil, 0
  -- what the area depends on, as measured now (see _checkReach)
  self.reachFp = EnginePatch.reachFingerprint and EnginePatch.reachFingerprint() or nil
  self.reachFpPending = nil
  if Config.REACHABLE_SPAWNS and EnginePatch.reachStart and EnginePatch.reachMover then
    local start = EnginePatch.reachStart()
    local move = start and EnginePatch.reachMover(self.game)
    if start and move then
      local t0 = os.clock()
      local set, count = Reachability.build({
        startX = start.x, startY = start.y, startState = start.state, move = move,
      })
      self.reach, self.reachCount = set, count
      local log = self.mod and self.mod.log
      if log and set then
        pcall(log.info, log, "[wilds_of_hoenn] reachable area on %s: %d cells (%.0f ms)",
          tostring(self.mapId), count or 0, (os.clock() - t0) * 1000)
      end
    end
  end
  self.source:setReachable(self.reach)
end

--- Despawns every wild Pokemon standing outside the reachable area.
function SpawnManager:_pruneUnreachable()
  if not self.reach then return end
  local doomed = {}
  for id, e in pairs(self.entities) do
    if e.state == Config.STATE.AVAILABLE and not e.engaged
      and not self.source:canStay(e.cellX, e.cellY, e.terrain) then
      doomed[#doomed + 1] = id
    end
  end
  for _, id in ipairs(doomed) do self:despawn(id, { animate = true, elsewhere = true }) end
end

--- Whether the reachable area should be re-measured now, from what it depends on
--- (EnginePatch.reachFingerprint: Cut / Rock Smash / Strength usable, where the
--- trees, rocks and boulders are). Checked every REACH_CHECK_TICKS; a change is only
--- acted on once nothing has changed for REACH_SETTLE_TICKS, so a boulder puzzle's run
--- of pushes costs one re-measure when the player pauses, not one per push. Without a
--- fingerprint (an engine that hides its object list) it falls back to a plain timer.
function SpawnManager:_reachStale()
  local age = self.reachAge
  if self.reachFp == nil then return age >= Config.REACH_REBUILD_TICKS end
  if age % Config.REACH_CHECK_TICKS ~= 0 then return false end
  local fp = EnginePatch.reachFingerprint()
  if fp == nil then return age >= Config.REACH_REBUILD_TICKS end
  local pending = self.reachFpPending
  if fp == self.reachFp then
    self.reachFpPending = nil -- changed and changed back (a boulder pushed out and in)
    return false
  end
  if not pending or pending.fp ~= fp then
    self.reachFpPending = { fp = fp, since = age } -- (re)start the settle wait
    return false
  end
  return age - pending.since >= Config.REACH_SETTLE_TICKS
end

--- Once per tick: keep the reachable area current. Re-measures when the
--- player stands outside it (they warped, hopped a ledge, were carried
--- somewhere new) and when what it depends on changed and settled (a tree cut,
--- a rock smashed, boulders pushed: _reachStale), and drops spawns that are no
--- longer reachable.
function SpawnManager:_checkReach()
  if not Config.REACHABLE_SPAWNS or not self.source:isEligible() then return end
  self.reachAge = (self.reachAge or 0) + 1
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if p and p.moving then return end
  local outside = self.reach and p and not Reachability.has(self.reach, p.x, p.y)
  if outside or (not self.reach and self.reachAge >= 60) or (self.reach and self:_reachStale()) then
    self:_rebuildReach()
    self:_pruneUnreachable()
  end
end

function SpawnManager:onMapEntered(mapId, game)
  self:clearAll()
  GrassCover.reset() -- (its per-tile answers belong to the old map)
  HotSprings.reset() -- (the follower's hot spring water: the same)
  SpawnFx.reset()
  self.mapId = mapId
  self._safariAt = nil -- (a Safari visit begins or ends with a map change: asked afresh)
  self.game = game
  -- a Dive map: its wild Pokemon are drawn whole (not cut at a surface they are far below)
  self.underwater = EnginePatch.mapType ~= nil and EnginePatch.mapType() == 5
  self.reach, self.reachCount, self.reachAge = nil, nil, 0
  if not Config.enabled(self.mod) then return end
  self.source:loadMap(mapId)
  if not self.source:isEligible() then return end
  self:_rebuildReach()
  self:refill("land")
  self:refill("water")
  self.filled = true
end

function SpawnManager:onMapExited()
  self:clearAll()
end

--- How many Pokemon one terrain keeps out: `row.min` plus one per `row.tilesPer` eligible
--- tiles, at most `row.max` (row = a Config.SPAWN_AMOUNT level; Normal when omitted).
local function targetCount(eligibleCount, row)
  if eligibleCount <= 0 then return 0 end
  row = row or Config.SPAWN_AMOUNT.normal
  local n = row.min + math.floor(eligibleCount / row.tilesPer)
  if n > row.max then n = row.max end
  if n < row.min then n = row.min end
  return n
end
SpawnManager._targetCount = targetCount

--- After the Spawn Amount option is lowered: despawns the Pokemon past the new target,
--- farthest from the player first (never one in a battle or a skirmish).
function SpawnManager:trimToAmount()
  local row = Config.spawnAmount(self.mod)
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  for _, terrain in ipairs({ "land", "water" }) do
    local want = self:_wantFor(self.source:eligibleCount(terrain), row)
    local list = {}
    for id, e in pairs(self.entities) do
      if e.terrain == terrain and e.state == Config.STATE.AVAILABLE and not e.engaged and not e.lured
        and not e.react and not (e.group and e.group.leader ~= e.id) then
        local d = p and math.max(math.abs(e.cellX - p.x), math.abs(e.cellY - p.y)) or 0
        list[#list + 1] = { id = id, d = d }
      end
    end
    local extra = self:_activeCountFor(terrain) - want
    table.sort(list, function(a, b) if a.d ~= b.d then return a.d > b.d end return a.id < b.id end)
    for i = 1, math.min(extra, #list) do
      local e = self.entities[list[i].id]
      local g = e and e.group
      if g then
        local mates = {}
        for _, mid in ipairs(g.members) do if mid ~= e.id then mates[#mates + 1] = mid end end
        for _, mid in ipairs(mates) do self:despawn(mid, { animate = true, elsewhere = true }) end
      end
      self:despawn(list[i].id, { animate = true, elsewhere = true })
    end
  end
end

--- How many of one terrain count toward the Spawn Amount target: Pokemon that Sweet
--- Scent called over come on top of it while they are lured.
function SpawnManager:_activeCountFor(terrain)
  local n = 0
  for _, e in pairs(self.entities) do
    -- a group (lib/eco_profile.lua social) counts once: only its leader
    if e.terrain == terrain and not e.lured and e.state ~= Config.STATE.LEAVING
      and not (e.group and e.group.leader ~= e.id) then
      n = n + 1
    end
  end
  return n
end

-- the facing that looks from (x, y) toward (tx, ty)
local function faceToward(x, y, tx, ty)
  local dx, dy = tx - x, ty - y
  if math.abs(dx) > math.abs(dy) then return dx < 0 and "left" or "right" end
  return dy < 0 and "up" or "down"
end

--- Sweet Scent used in the field (engine_patch's `sweetScent` hook, in place of the
--- engine's instant wild battle): calls Config.SWEET_SCENT.min..max wild Pokemon to free
--- spawn cells minDist..maxDist tiles from the player, rolled the way the engine's Sweet
--- Scent rolls (no Repel check, as the engine's has none), lured -- staying put, facing
--- the player, hearts over them -- for lureTicks. Returns how many came, or nil when the
--- visible spawns are not in charge here (option off, no encounters on this map): the
--- engine's own Sweet Scent then runs.
function SpawnManager:sweetScent()
  if not Config.enabled(self.mod) or not self.source:isEligible() then return nil end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if not p then return nil end
  local cfg = Config.SWEET_SCENT
  local cells = {}
  for _, terrain in ipairs({ "land", "water" }) do
    for _, c in ipairs(self.source:eligibleCells(terrain)) do
      local d = math.max(math.abs(c.x - p.x), math.abs(c.y - p.y))
      if d >= cfg.minDist and d <= cfg.maxDist and self:_cellFree(c.x, c.y) then
        cells[#cells + 1] = { x = c.x, y = c.y, terrain = terrain }
      end
    end
  end
  for i = #cells, 2, -1 do -- shuffle
    local j = math.random(1, i)
    cells[i], cells[j] = cells[j], cells[i]
  end
  local want, came = math.random(cfg.min, cfg.max), 0
  for _, c in ipairs(cells) do
    if came >= want then break end
    if self:_cellFree(c.x, c.y) then
      local enc = EnginePatch.rollSweetScent(self.mapId, c.terrain, c)
      if enc and not (enc.roamer and self:_roamerOut(enc.species)) then
        if enc.personality == nil then enc.personality = EnginePatch.randomPersonality() end
        enc = self:_swapSpecies(c.terrain, enc, true)
        local id = self.nextId
        if self:_place(c.terrain, c, enc) then
          local e = self.entities[id]
          if e then
            e.lured = { ticks = cfg.lureTicks, age = 0 }
            e.moving = false
            e.facing = faceToward(c.x, c.y, p.x, p.y)
          end
          came = came + 1
        end
      end
    end
  end
  return came
end

function SpawnManager:_cellFree(x, y)
  for _, e in pairs(self.entities) do
    if e.cellX == x and e.cellY == y then return false end
    if e.moving and e.targetX == x and e.targetY == y then return false end
    if e.eco and e.eco.rx == x and e.eco.ry == y then return false end -- a leap's landing
  end
  -- A spawn on the player's tile would start a battle at once now that
  -- contact means "standing on it" -- keep the cell they stand on, and the
  -- one they are stepping into, clear.
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if p then
    if p.x == x and p.y == y then return false end
    if p.moving and p.targetX == x and p.targetY == y then return false end
  end
  local player = self.game and self.game.world and self.game.world.player
  if player and player.cellX == x and player.cellY == y then return false end
  return true
end

function SpawnManager:_silhouetteFor(speciesId)
  local mode = Config.silhouetteMode(self.mod)
  if mode == "off" then return false end
  if mode == "all" then return true end
  return not EnginePatch.isCaught(speciesId) -- "undiscovered"
end

function SpawnManager:_spawnOne(terrain, cell)
  if not self:_cellFree(cell.x, cell.y) then return false end
  local enc = EnginePatch.rollSweetScent(self.mapId, terrain, cell)
  if not enc then return false end
  -- The roaming legendary (Suicune / Entei / Raikou, Latias / Latios) is ONE Pokemon:
  -- the roll returns it on every encounter it wins on the roamer's map (roamer.lua,
  -- 1 in encounterOdds), so without this a busy map filled up with copies of it.
  if enc.roamer and self:_roamerOut(enc.species) then return false end
  -- FireRed / LeafGreen's rules roll no personality: draw it now so the sprite
  -- (shiny, gender) and the battle Pokemon are the same one
  if enc.personality == nil then enc.personality = EnginePatch.randomPersonality() end
  enc = self:_swapSpecies(terrain, enc, false)
  if not EnginePatch.repelAllows(enc.level) then return false end
  local ok, e = self:_place(terrain, cell, enc)
  -- now and then (Config.ECO.group.chance %) a pack / school species comes as a group:
  -- a special spawn, clustered on its leader's tile and counting as one Pokemon
  if ok and e and not e.roamer and Config.wildReacts(self.mod) then
    local esc = e.profile and e.profile.escort
    if esc and math.random(1, 100) <= (esc.chance or 100) and self:_spawnGroup(e, esc) > 0 then
      -- (it came with its companions of another kind: Dondozo and Tatsugiri ...)
    elseif math.random(1, 100) <= Config.ECO.group.chance then
      self:_spawnGroup(e)
    end
  end
  return ok
end

--- A special spawn (lib/eco_profile.lua social): `leader` comes with others of its kind --
--- group[1]..group[2] in all, each a fresh Pokemon of its species at about its level -- all
--- on the leader's own tile, drawn clustered round it (`Config.ECO.group.slots`). The members
--- are RIDERS: they go where the leader goes and are never met, fought or startled on their
--- own; touching the tile battles the leader, and when it goes the others scatter. The whole
--- group counts once toward the Spawn Amount.
function SpawnManager:_spawnGroup(leader, escort)
  local prof = leader.profile
  if not prof then return 0 end
  if not escort and prof.social == "solo" then return 0 end
  local slots = Config.ECO.group.slots
  -- `escort` (profile `escort`): its companions are another species (Tatsugiri on a Dondozo,
  -- Remoraid on a Mantine, Combee round their Vespiquen); still one Pokemon: the leader
  local species, levelBy = leader.species, { -2, 1 }
  local count = prof.group
  if escort then
    species = EnginePatch.speciesForNational and EnginePatch.speciesForNational(escort.dex)
    if not species or species == 0 then return 0 end -- (not in this game: no National Dex)
    count, levelBy = escort.count, escort.level or levelBy
  end
  local want = math.min(#slots, math.random(count[1], count[2]) - (escort and 0 or 1))
  if want <= 0 then return 0 end
  local g = { leader = leader.id, members = { leader.id },
              social = escort and (escort.social or "escort") or prof.social, escort = escort }
  leader.group = g
  -- a group on the move has a leader that goes somewhere; a huddle mostly stays put
  local social = escort and prof.social or g.social
  leader.behavior = (social == "huddle" or social == "herd") and Behavior.IDLE or Behavior.ROAM
  local here = { x = leader.cellX, y = leader.cellY }
  local placed = 0
  for _ = 1, want do
    local level = math.max(2, (tonumber(leader.level) or 5) + math.random(levelBy[1], levelBy[2]))
    if EnginePatch.repelAllows(level) then
      local enc = { species = species, level = level, shiny = false, form = not escort and leader.form or nil,
        personality = EnginePatch.randomPersonality and EnginePatch.randomPersonality()
          or math.random(0, 0x7fffffff) }
      -- (never shiny: a member is never battled -- touching the group meets its leader -- so a
      -- shiny one could never be caught)
      local ok, m = self:_place(leader.terrain, here, enc, true)
      if ok and m then
        placed = placed + 1
        m.group, m.rider = g, placed
        m.vary = SpawnManager._riderVary(math.random)
        g.members[#g.members + 1] = m.id
        m.facing = leader.facing
        m.behavior = Behavior.IDLE
        local slot = (escort and escort.slots and escort.slots[placed]) or slots[placed]
        m.px, m.py = leader.px + slot[1], leader.py + slot[2]
        -- a flock comes down together: each one on its leader's flight, a moment behind it
        if travelling(leader) and leader.fx.kind == "land" and leader.fx.mode == "swoop" and self.sky then
          if travelling(m) then self.sky:endFlight(m.fx) end
          local lag = Config.ECO.flock.lag
          m.fx = self.sky:planFollow(leader.fx, m, slot[1], slot[2], math.random(lag[1], lag[2]) * placed)
        end
      end
    end
  end
  if placed == 0 then leader.group = nil end
  return placed
end

-- `e` leaves its group (it left, fainted, was caught ...): with its leader gone the others
-- scatter. `flight`: the leader's take-off (fx) -- a flock flies off after it.
function SpawnManager:_leaveGroup(e, flight)
  local g = e.group
  if not g then return end
  e.group = nil
  for i = #g.members, 1, -1 do
    if g.members[i] == e.id then table.remove(g.members, i) end
  end
  if g.leader == e.id then
    -- the group was one Pokemon: with its leader gone (battled, knocked out, left) the
    -- others scatter -- a few steps away from the player, then they disappear
    g.leader = nil
    local mates = {}
    for _, mid in ipairs(g.members) do mates[#mates + 1] = mid end
    g.members = {}
    for _, mid in ipairs(mates) do
      local m = self.entities[mid]
      self:_endPodLeap(m)
      local flyer = m and m.state == Config.STATE.AVAILABLE and not m.fx and self.sky and self.sky:canFly(m)
      if m and flyer and flight then
        -- a flock takes off together, each one a moment after the one before
        m.group, m.rider, m.riderMoving = nil, nil, nil
        m.state = Config.STATE.LEAVING
        m.lured, m.react = nil, nil
        Eco.abort(m, self)
        if m.renderer and m.renderer.act and m.renderer.act.ecoBurrow then m.renderer.act = nil end
        local lag = Config.ECO.flock.lag
        m.fx = self.sky:planFollow(flight, m, m.px - e.cellX * 16, m.py - e.cellY * 16,
          math.random(lag[1], lag[2]) * (#mates > 1 and math.random(1, #mates) or 1))
      elseif m then
        m.group, m.rider, m.riderMoving = nil, nil, nil
        SpawnManager._endRide(m)
        m.px, m.py = m.cellX * 16, m.cellY * 16
        if flyer then
          -- the leader was met (or left on foot): the flock scatters into the air
          self:despawn(mid, { animate = true, fly = true })
        elseif m.state == Config.STATE.AVAILABLE and not m.fx then
          -- each after its own lag, over any open ground (out of its grass too: it fades
          -- there; in the grass it sinks into it)
          local cfg = Config.ECO.group.leaderGone
          Eco.abort(m, self)
          m.lured, m.react, m.riderAnim = nil, nil, nil
          if m.renderer and m.renderer.act and (m.renderer.act.ecoBurrow or m.renderer.act.ecoSchool) then
            m.renderer.act = nil
          end
          m.runAway = { steps = math.random(cfg.steps[1], cfg.steps[2]), blocked = 0, phase = "run", t = 0,
                        wait = math.random(cfg.lag[1], cfg.lag[2]), frames = cfg.frames, anyGround = true }
        elseif m.state == Config.STATE.AVAILABLE then
          self:despawn(mid, { animate = true })
        end
      end
    end
  end
end

--- A skittish group's leader was startled by the player (it flees): the others scurry off
--- on their own -- each after its own lag, a few steps away from the player, then gone (the
--- tile's leave fx) -- leaving the leader alone. A shiny member would stay with it (members
--- are never rolled shiny today; kept should that change). Not an escort's companions (another
--- species) or a pod. Returns how many ran.
function SpawnManager:scatterStartled(leader)
  local g = leader and leader.group
  if not g or g.leader ~= leader.id or g.escort or g.social == "pod" then return 0 end
  if not (leader.profile and leader.profile.temper == "skittish") then return 0 end
  local cfg = Config.ECO.group.startled
  local kept, ran = { leader.id }, 0
  for _, mid in ipairs(g.members) do
    local m = mid ~= leader.id and self.entities[mid]
    if m and m.shiny then
      kept[#kept + 1] = mid
    elseif m then
      ran = ran + 1
      self:_endPodLeap(m)
      Eco.abort(m, self)
      m.group, m.rider, m.riderMoving, m.riderAnim = nil, nil, nil, nil
      SpawnManager._endRide(m)
      if m.renderer and m.renderer.act and (m.renderer.act.ecoBurrow or m.renderer.act.ecoSchool) then
        m.renderer.act = nil
      end
      m.px, m.py = m.cellX * 16, m.cellY * 16
      m.lured, m.react = nil, nil
      if m.state == Config.STATE.AVAILABLE and not m.fx then
        m.runAway = { steps = math.random(cfg.steps[1], cfg.steps[2]), blocked = 0, phase = "run", t = 0,
                      wait = math.random(cfg.lag[1], cfg.lag[2]), frames = cfg.frames, anyGround = true }
      elseif m.state == Config.STATE.AVAILABLE then
        self:despawn(mid, { animate = true })
      end
    end
  end
  g.members = kept
  if #kept == 1 then leader.group = nil end
  return ran
end

local FACINGS = { "down", "up", "left", "right" }

--- A rider's place on its leader's back: px across from the leader's tile (toward the way it
--- faces by `reach`) and px up from its tile's bottom (`at` of the leader's `lift`). Pure.
function SpawnManager.ridePlace(facing, lift, reach, at)
  local up = lift * (at or Config.ECO.group.rideAt)
  if facing == "left" then return -reach, up end
  if facing == "right" then return reach, up end
  return 0, up
end

--- Lets go of its ride: its own presentation back, no lift (scattering, or its leader gone).
function SpawnManager._endRide(m)
  if not m then return end
  local r = m.renderer
  if r and m.rideBase then
    r.presentation = m.rideBase.presentation
    if r.isPmd then r.swimming = m.rideBase.swimming end
  end
  if r and r.act and r.act.ecoRide then r.act = nil end
  m.rideBase = nil
end

--- One tick of a member riding on its leader: kept on the leader's tile, drawn up on its back
--- (whole, not cut at a waterline), bobbing and going under with it, facing its way.
function SpawnManager:_tickRide(e, l)
  local r, lr = e.renderer, l.renderer
  if r and not e.rideBase then
    e.rideBase = { presentation = r.presentation, swimming = r.swimming }
    r.presentation = SpriteSource.PRESENTATION_LAND
    if r.isPmd then r.swimming = false end
  end
  local lift = (lr and lr.headLift and lr:headLift()) or 24
  local reach = ((lr and lr.frontReach and lr:frontReach(l.facing))
    or ((lr and lr.visualWidth and lr:visualWidth()) or 32) * 0.35) * Config.ECO.group.rideReach
  local dx, up = SpawnManager.ridePlace(l.facing, lift, reach)
  local sunk = lr and lr.act and lr.act.sink or 0
  e.px, e.py = l.px, l.py + 1 -- (drawn after the leader: on top of it)
  e.facing = l.facing
  e.cellX, e.cellY = l.cellX, l.cellY
  e.riderMoving = l.moving or false
  e.stepParity = l.stepParity
  if r then
    local act = (r.act and r.act.ecoRide) and r.act or { ecoRide = true }
    act.dx, act.dy = dx, -up + (lr and lr.bobDy or 0)
    act.sink = sunk > 0 and sunk or nil -- (it goes under with its leader)
    r.act = act
  end
  e.riderAnim = nil
end

--- A group member's own ways (Config.ECO.group.vary), so no two move or pose in step: its
--- follow speed, Idle pace and starting point, its own spot by its slot. Timers start unset.
function SpawnManager._riderVary(rng)
  rng = rng or math.random
  local c = Config.ECO.group.vary
  local function fr(r) return r[1] + (r[2] - r[1]) * rng(0, 1000) / 1000 end
  local lag = Config.REACT.temper.memberLag
  return { catchUp = fr(c.catchUp), idleMul = fr(c.idleSpeed), phase = rng(0, 60),
           jx = rng(-c.jitter, c.jitter), jy = rng(-c.jitter, c.jitter), mx = 0, my = 0,
           reactLag = rng(lag[1], lag[2]) }
end

local function due(v, key, now, range, rng)
  if not v[key] then v[key] = now + rng(range[1], range[2]) return false end
  if now < v[key] then return false end
  v[key] = now + rng(range[1], range[2])
  return true
end

-- what animation a standing member plays this tick (nil = its own Idle / Walk): the leader's
-- pose when it joins in (after its lag, at its own speed), else now and then one of its own
local function riderPose(e, l, g, v, now, rng)
  local c = Config.ECO.group.vary
  -- the leader charging the player: the whole pack charges with it
  if (l.react and l.react.mode == "chase") or l.charging then
    v.aside = nil
    return "attack", 1, "walk"
  end
  local asleep = l.eco and l.eco.sleeping and not l.eco.waking
  local ga = l.eco and (l.eco.groupAnim or (asleep and "hold")) or nil
  if ga then
    v.aside = nil
    if v.gaEco ~= l.eco then
      -- the leader starts something: this one joins in, or just looks about
      v.gaEco, v.ga, v.before = l.eco, ga, nil
      v.joins = l.eco.sleeping or rng(1, 100) <= (c.join[g.social] or 100) -- (a group sleeps together)
      v.joinAt, v.poseSpeed = now + rng(c.joinLag[1], c.joinLag[2]),
        c.poseSpeed[1] + (c.poseSpeed[2] - c.poseSpeed[1]) * rng(0, 1000) / 1000
      if not v.joins then v.face = FACINGS[rng(1, 4)] end
    elseif v.ga ~= ga then
      v.before, v.ga = v.ga, ga -- the same pose going on (a nap waking): with a short lag of its own
      v.joinAt = now + rng(0, math.floor(c.joinLag[2] / 2))
    end
    -- (one still walking to its place gets there first: no sliding along in a pose)
    if v.joins and now >= v.joinAt and not e.riderMoving then
      local r = e.renderer
      if asleep then
        v.asleep = true
        -- its own sleeping pose; without one it lies still
        return EcoSleep.animFor(e) or "hold", v.poseSpeed
      end
      if ga == "nap" then v.asleep = true end
      -- a back-view pose (Sit, LookUp) turns it away from the camera too
      local f = r and r.isPmd and PmdRenderer.facingOf(r.info, ga)
      if f then e.facing = f end
      -- the leader getting up again / looking back down: so does it
      return ga, l.eco.unwinding and -v.poseSpeed or v.poseSpeed
    end
    if v.joins and v.before and not e.riderMoving then
      -- (the leader waking: this one sleeps on for its lag, not up on its feet in between)
      v.asleep = true
      return v.before == "nap" and "nap" or EcoSleep.animFor(e) or "hold", v.poseSpeed
    end
    return nil
  end
  v.gaEco, v.ga = nil, nil
  if e.terrain == "water" or v.onMove or e.riderMoving then v.aside = nil return nil end
  local a = v.aside
  if a then
    a.t = a.t + 1
    local p = a.anim == "nap" and EnginePatch.playerCell and EnginePatch.playerCell()
    local near = p and math.max(math.abs(p.x - e.cellX), math.abs(p.y - e.cellY)) <= Config.ECO.land.nap.wakeRadius + 1
    if a.t > a.n or near then
      if a.anim == "nap" and EcoLand._hasAnim(e, "wake") then
        v.aside = { anim = "wake", n = Config.ECO.land.nap.wakeTicks, t = 0 }
      elseif PmdRenderer.ONCE[a.anim] and not a.back then
        -- (sat down: it gets up again, the pose played back)
        a.back, a.t, a.n = true, 0, PmdRenderer.animTicks(e.renderer.info, a.anim)
      else
        v.aside = nil
        return nil
      end
    end
    return v.aside.anim, v.aside.back and -1 or 1
  end
  local list = c.aside.anims[g.social]
  if list and due(v, "asideAt", now, c.aside.every, rng) then
    local anim = list[rng(1, #list)]
    if EcoLand._hasAnim(e, anim) then
      v.aside = { anim = anim, n = rng(c.aside.ticks[1], c.aside.ticks[2]), t = 0 }
      e.facing = PmdRenderer.facingOf(e.renderer.info, anim) or e.facing
      return anim, 1
    end
  end
  return nil
end

--- How far apart `r`'s group sits (Config.ECO.group.spread): its art's drawn width over the
--- width the slots were made for, 1 .. max. nil until the width can be read without loading
--- anything (an HGSS sheet not drawn yet).
function SpawnManager._groupSpread(r)
  if not r then return nil end
  local w
  if r.isPmd then
    w = PmdRenderer.contentSize(r.info, r.hdScale and r:hdScale() or 1)
  elseif r.imagePath and r.visualWidth then
    local path = r:imagePath()
    if path and ActorRenderer.cachedImage(path) then w = r:visualWidth() end
  end
  if not w or w <= 0 then return nil end
  local c = Config.ECO.group.spread
  return math.max(1, math.min(c.max, w / c.base))
end

--- Pod member `k` of `n` swimming round leader `l` at tick `now` (pure but for `g.spin`,
--- rolled once): its px place and the way it faces along the ring.
function SpawnManager.podPlace(k, n, now, g, l, spread)
  local pc = Config.ECO.group.pod
  if not g.spin then g.spin = math.random(0, 1) == 0 and -1 or 1 end
  local lap = pc.lapTicks * ((l.profile and l.profile.water == "whale") and pc.whaleLap or 1)
  local w = g.spin * math.pi * 2 / lap
  local a = (k - 1) / math.max(1, n, k) * math.pi * 2 + w * now
  local rx, ry = pc.ring[1] * (spread or 1), pc.ring[2] * (spread or 1)
  local vx, vy = -math.sin(a) * rx * w, math.cos(a) * ry * w
  local facing
  if math.abs(vx) >= math.abs(vy) then facing = vx > 0 and "right" or "left"
  else facing = vy > 0 and "down" or "up" end
  return l.px + math.cos(a) * rx, l.py + math.sin(a) * ry, facing
end

-- Is a group member's spot (px) on ground it belongs on: water for a swimmer, open ground
-- for a walker? Its own tile always is. Asked again only when the spot's tile changes.
local function spotOk(e, v, x, y)
  local tx, ty = math.floor((x + 8) / 16), math.floor((y + 8) / 16)
  if tx == e.cellX and ty == e.cellY then return true end
  -- the answers kept per tile round the leader's current one (a handful of tiles)
  local c = v.okc
  if not c or c.x ~= e.cellX or c.y ~= e.cellY then
    c = c or {}
    for k in pairs(c) do c[k] = nil end
    c.x, c.y = e.cellX, e.cellY
    v.okc = c
  end
  local key = (tx - e.cellX + 8) * 32 + (ty - e.cellY + 8)
  local ok = c[key]
  if ok == nil then
    ok = true
    if e.terrain == "water" then
      if EnginePatch.isWater then ok = EnginePatch.isWater(tx, ty) and true or false end
    elseif EnginePatch.cellFree then
      ok = EnginePatch.cellFree(tx, ty) and true or false
    end
    c[key] = ok
  end
  return ok
end
SpawnManager._spotOk = spotOk

--- Ends a pod member's leap at once (it dives, its leader left): back to its swimming art.
function SpawnManager:_endPodLeap(m)
  local lp = m and m.vary and m.vary.podLeap
  if not lp then return end
  m.vary.podLeap = nil
  m.riderAnim = nil
  EcoWater.backToWater(m, lp)
end

--- A rider's tick: it keeps its place in the cluster round its leader (eased at its own
--- speed, so they trail a step or a leap one by one), on the leader's tile, bobbing in the
--- water. `riderMoving` drives its walk / swim animation while it catches up. Standing, each
--- shifts about, looks its own way and plays its own Idle; the leader's poses it joins or not
--- (riderPose).
function SpawnManager:_tickRider(e, ctx)
  local g = e.group
  local l = g and g.leader and self.entities[g.leader]
  if not l then return end
  local gcfg = Config.ECO.group
  local c = gcfg.vary
  local v = e.vary
  if not v then v = SpawnManager._riderVary() e.vary = v end
  local rng, now = math.random, self.ticks or 0
  local land = e.terrain ~= "water"
  -- the leader asleep or holding a pose (or this one doing its own): it keeps to its spot
  local leaderRests = land and not l.moving and l.eco and (l.eco.sleeping or l.eco.groupAnim) and true or false
  local rests = leaderRests or v.aside ~= nil
  local wasAsleep = v.asleep
  v.asleep = nil -- (set again by riderPose below)
  -- the group on the move (and a moment after, while the others catch up): all face the
  -- leader's way, nobody does its own thing; only a group standing still looks about
  if l.moving then g.movedAt = now end
  v.onMove = l.moving or (g.movedAt ~= nil and now - g.movedAt < gcfg.moveSettle)
  -- its leader burrowing (lib/eco_burrow.lua): down and up with it, a moment late, and
  -- under the ground over to its new place
  local ls = l.eco and l.eco.burrowing and l.eco or nil
  if ls and not (v.burrow and v.burrow.s == ls) then v.burrow = { s = ls, t0 = now - ls.t } end
  local bt
  if v.burrow then
    local b = v.burrow
    bt = now - b.t0 - (v.reactLag or 0)
    local rising = b.s.riseAt and bt < b.s.riseAt + b.s.sinkTicks
    if (b.s.riseAt and not rising) or (l.eco ~= b.s and not rising) then
      v.burrow, bt = nil, nil
      if e.renderer and e.renderer.act and e.renderer.act.ecoBurrow then e.renderer.act = nil end
    elseif e.renderer then
      local a = e.renderer.act -- (refilled while it lasts: no table a tick)
      if not (a and a.ecoBurrow) then a = { ecoBurrow = true } end
      a.sink = math.min(1, EcoBurrow.sinkAt(b.s, bt))
      e.renderer.act = a
    end
    if bt and bt < b.s.sinkTicks then
      e.cellX, e.cellY = l.cellX, l.cellY -- (still going down where it stood)
      e.riderMoving = false
      return
    end
  end
  -- bigger art sits further apart (measured once the leader's art is at hand)
  if not g.spread then g.spread = SpawnManager._groupSpread(l.renderer) end
  local spread = g.spread or 1
  -- now and then a land member shifts about its place (a swarm buzzes instead)
  if land and g.social ~= "swarm" and not l.moving and due(v, "millAt", now, c.mill.every, rng)
    and not rests then
    v.mx, v.my = rng(-c.mill.px, c.mill.px), rng(-c.mill.px, c.mill.px)
  end
  local esc = g.escort
  if esc and esc.place == "ride" then
    -- riding on its leader (Tatsugiri on Dondozo): on its back, a little toward its head
    return self:_tickRide(e, l)
  end
  local slot = (esc and esc.slots and esc.slots[e.rider]) or gcfg.slots[e.rider] or gcfg.slots[1]
  local jig = (esc and esc.place == "cling") and 0 or 1 -- (one clinging on sits tight)
  local tx = l.px + (slot[1] + (v.jx + v.mx) * jig) * spread
  local ty = l.py + (slot[2] + (v.jy + v.my) * jig) * spread
  -- a pod at rest swims round its leader (and its leaping kinds take turns jumping)
  local ringFacing
  if l.moving or l.fx then g.stillAt = now end
  if g.social == "pod" and ctx and not land and now - (g.stillAt or 0) >= gcfg.pod.settle and not e.fx
    and self:_atSurface(e) and not (l.eco and l.eco.kind == "leap") then
    tx, ty, ringFacing = SpawnManager.podPlace(e.rider, #g.members - 1, now, g, l, spread)
    if e.profile and e.profile.water == "leaper" and not v.podLeap and not l.eco
      and (g.leapBusy or 0) <= now and due(v, "leapAt", now, gcfg.pod.leapEvery, rng) then
      local pc = gcfg.pod
      local lp = { t = 0, n = rng(pc.leapTicks[1], pc.leapTicks[2]) }
      v.podLeap = lp
      g.leapBusy = now + lp.n + pc.leapGap
      EcoWater.toAir(e, lp)
      EcoWater.splashAt(e, e.px, e.py)
    end
  end
  -- a huddle a player runs / bikes right past scatters a little way, then drifts back together
  local scattered = false
  if g.social == "huddle" and land then
    local hc = gcfg.huddle
    local p = ctx and ctx.player
    if p and p.moving and now >= (g.scatterUntil or 0) and not l.react
      and math.max(math.abs(p.x - l.cellX), math.abs(p.y - l.cellY)) <= hc.radius
      and ((EnginePatch.playerIsRunning and EnginePatch.playerIsRunning())
        or (EnginePatch.playerBiking and EnginePatch.playerBiking())) then
      g.scatterAt, g.scatterUntil = now, now + rng(hc.regroup[1], hc.regroup[2])
      g.scatterX, g.scatterY = p.x * 16, p.y * 16
    end
    if g.scatterUntil and now < g.scatterUntil then
      if v.scatAt ~= g.scatterAt then
        -- away from where the player went by, each a little off straight away
        local ax, ay = tx - g.scatterX, ty - g.scatterY
        local len = math.sqrt(ax * ax + ay * ay)
        if len < 1 then ax, ay, len = slot[1], slot[2], math.sqrt(slot[1] ^ 2 + slot[2] ^ 2) end
        local turn = (rng(0, 1000) / 1000 * 2 - 1) * hc.angle
        local ca, sa = math.cos(turn), math.sin(turn)
        ax, ay = (ax * ca - ay * sa) / len, (ax * sa + ay * ca) / len
        local dist = rng(hc.dist[1], hc.dist[2]) * spread
        v.scatAt, v.sx, v.sy = g.scatterAt, ax * dist, ay * dist
      end
      tx, ty = tx + v.sx, ty + v.sy
      scattered = true
    end
  end
  -- never drawn out over the shore / into a tree: pulled in toward the leader instead
  if not spotOk(e, v, tx, ty) then
    tx, ty = l.px + (tx - l.px) * 0.5, l.py + (ty - l.py) * 0.5
    if not spotOk(e, v, tx, ty) then tx, ty = l.px, l.py end
  end
  if g.social == "swarm" and not leaderRests then
    -- a swarm's members never sit still (but asleep): each buzzes round its place
    local ph = (now + e.rider * 13) / gcfg.swarmWobbleTicks * math.pi * 2
    tx, ty = tx + math.cos(ph) * gcfg.swarmWobble, ty + math.sin(ph * 1.3) * gcfg.swarmWobble * 0.6
  end
  local dx, dy = tx - e.px, ty - e.py
  local d = math.sqrt(dx * dx + dy * dy)
  local speed = v.catchUp or gcfg.catchUp
  if scattered then speed = gcfg.huddle.dartSpeed end -- (it scurries off)
  if esc and esc.place == "cling" then speed = gcfg.escortCling end -- (it keeps right with it)
  if d <= speed then
    e.px, e.py = tx, ty
  else
    e.px, e.py = e.px + dx / d * speed, e.py + dy / d * speed
  end
  e.riderMoving = d > 0.5
  if ringFacing then
    e.riderMoving, e.facing = true, ringFacing -- (swimming its lap)
  elseif v.onMove and not scattered then
    v.face = nil
    e.facing = l.facing or e.facing -- (on the move together: the leader's way)
  elseif e.riderMoving and math.abs(dx) + math.abs(dy) > 2 then
    if math.abs(dx) > math.abs(dy) then e.facing = dx > 0 and "right" or "left"
    else e.facing = dy > 0 and "down" or "up" end
  elseif scattered then
    -- out of the way, it keeps an eye on where the player went by
    local wx, wy = g.scatterX - e.px, g.scatterY - e.py
    if math.abs(wx) > math.abs(wy) then e.facing = wx > 0 and "right" or "left"
    else e.facing = wy > 0 and "down" or "up" end
  elseif not e.riderMoving and not (wasAsleep and leaderRests) and not (v.aside and v.aside.anim == "nap") then
    -- standing about: it looks its own way now and then, else the leader's
    if due(v, "lookAt", now, c.look.every, rng) then
      v.face = rng(1, 3) == 1 and nil or FACINGS[rng(1, 4)]
    end
    e.facing = v.face or l.facing or e.facing
  end
  e.stepParity = not l.stepParity
  e.cellX, e.cellY = l.cellX, l.cellY
  local r = e.renderer
  if v.podLeap then
    -- out of the water in an arc and back in, still going round with the others
    local lp, pc = v.podLeap, gcfg.pod
    lp.t = lp.t + 1
    local p = math.min(1, lp.t / lp.n)
    local sink = 0
    if p < 0.15 then sink = 1 - p / 0.15 elseif p > 0.85 then sink = (p - 0.85) / 0.15 end
    if r then
      local act = (r.act and r.act.ecoLeap) and r.act or { ecoLeap = true }
      act.dy = -math.sin(math.pi * p) * ((r.isPmd and pc.pmdHeight or pc.height) * spread)
      act.sink = math.min(0.95, sink)
      r.act = act
      if r.isPmd and r.advanceAs then r:advanceAs("hop", 1, "idle") end
    end
    if lp.t >= lp.n then
      EcoWater.splashAt(e, e.px, e.py)
      self:_endPodLeap(e)
    else
      e.riderAnim = r and r.isPmd or nil
      return
    end
  end
  if e.terrain == "water" then self:_swimLife(e, true) end
  if r and r.isPmd then
    r.idleSpeed = Config.PMD_WILD_IDLE_SPEED * v.idleMul
    r.idleOffset = v.phase
  end
  local anim, aspeed, fallback
  if not scattered then anim, aspeed, fallback = riderPose(e, l, g, v, now, rng) end
  if anim == "hold" and r and r.isPmd and r.holdIdle then
    r:holdIdle()
    e.riderAnim = true
  elseif anim and r and r.isPmd and r.advanceAs then
    r:advanceAs(anim, aspeed, fallback or "idle")
    e.riderAnim = true
  else
    e.riderAnim = nil
  end
end

--- The encounter the engine rolled, with the species other mods give it.
function SpawnManager:_swapSpecies(terrain, enc, lured)
  local rolled = enc.species
  -- Modern Spawns' species for the slot the engine rolled (no-op without it)
  enc = ModernSpawns.apply(self.mapId, terrain, enc)
  -- other mods' species swaps (lib/spawn_filters.lua): see what you fight
  enc = SpawnFilters.apply(self.mapId, terrain, enc, lured)
  -- (the DS games roll a Pokemon whole: its form, item and gender were the other species')
  if enc.species ~= rolled and not enc.roamer and EnginePatch.identify then enc = EnginePatch.identify(enc) end
  return enc
end

--- Whether the roaming legendary is already out on this map (live, or its battle starting).
--- `species`: that one (Raikou and Entei can share a Route in HeartGold / SoulSilver).
function SpawnManager:_roamerOut(species)
  for _, e in pairs(self.entities) do
    if e.roamer and (species == nil or e.species == species) and e.state ~= Config.STATE.DESPAWNED then return true end
  end
  return false
end

-- Puts an already rolled encounter on `cell` as a visible wild Pokemon.
-- `keepShiny` skips the shiny roll (the encounter's own `shiny` stands).
function SpawnManager:_place(terrain, cell, enc, keepShiny, noFx)
  local dex = FormSource.artKeyFor(self.mod, enc.species, enc.form, enc.personality)
  if not dex then return false end
  -- the engine's own shiny, plus a shiny chain's bonus (Modern Spawns) and the Shiny Charm's
  -- tries (WoobleDex); never a bonus for the roamer, whose personality is the engine's saved one
  local shinyRolled
  if not keepShiny then
    enc = Shiny.rollForEncounter(enc, not enc.roamer and ModernSpawns.chainBonus(enc.species) or nil)
    local tries = not enc.roamer and NdexBridge.shinyTries(self.mod)
    if tries then
      Shiny.charmTries(enc, tries)
      shinyRolled = true -- (the battle makes none of its own: BattleTrigger)
    end
  end
  -- the look its personality gives it (a species number of its own), as its battle will show it
  if not enc.roamer then enc.species = NdexBridge.lookOf(self.mod, enc.species, enc.personality) end
  -- (a shiny made now is another personality: another letter for an Unown)
  dex = FormSource.artKeyFor(self.mod, enc.species, enc.form, enc.personality) or dex

  local id = self.nextId
  self.nextId = id + 1

  local presentation = (terrain == "water" and not self.underwater) and SpriteSource.DEFAULT_WATER_PRESENTATION
    or SpriteSource.PRESENTATION_LAND
  local renderer = RendererFactory.new(self.mod, dex, enc.shiny, Config.spriteStyle(self.mod), presentation)
  -- PMDCollab: start each Pokemon at its own point in the Idle loop so a
  -- group of them doesn't breathe in unison.
  if renderer.isPmd then
    renderer.clock = math.random(0, 239)
    renderer.idleSpeed = Config.PMD_WILD_IDLE_SPEED
  end
  renderer.silhouette = self:_silhouetteFor(enc.species)
  renderer.species, renderer.form = enc.species, enc.form

  local facings = { "up", "down", "left", "right" }
  self.entities[id] = {
    id = id,
    species = enc.species, dex = dex, level = enc.level,
    personality = enc.personality, ivs = enc.ivs, roamer = enc.roamer,
    moves = enc.moves, shiny = enc.shiny, form = enc.form, shinyRolled = shinyRolled,
    terrain = terrain, elevation = 3,
    cellX = cell.x, cellY = cell.y, px = cell.x * 16, py = cell.y * 16,
    spawnX = cell.x, spawnY = cell.y, -- where it appeared
    facing = facings[math.random(1, 4)],
    behavior = Behavior.pick(),
    ticksUntilAction = math.random(0, 60),
    moving = false, stepParity = false,
    floater = SpriteSource.isFloater(self.mod, dex),
    flapClock = math.random(0, 4 * Config.IDLE_FLAP_TICKS),
    renderer = renderer,
    state = Config.STATE.AVAILABLE,
    -- a Flying type may come and go by air (lib/sky_flyers.lua), and after a while on
    -- the ground it takes off by itself (groundStay ticks)
    isFlyer = SkyFlyers.flies(enc.species),
    groundAge = 0,
    -- how it lives in the wild (lib/eco_profile.lua; lib/eco.lua acts it out)
    profile = EcoProfile.of(enc.species),
  }
  local e = self.entities[id]
  -- its held item, rolled the game's way once as it appears (the roamer keeps the engine's):
  -- Frisk shows it, the Battler's knockout can shake it loose, and a battle gives it to the
  -- foe (BattleTrigger: the encounter's `item`, pinned on Ruby / Sapphire / Emerald)
  if not enc.roamer then
    e.heldItem = tonumber(enc.item) or (EnginePatch.wildHeldItem and EnginePatch.wildHeldItem(enc.species)) or nil
    if e.heldItem == 0 then e.heldItem = nil end
    e.heldRolled = true
  end
  -- one passing for a tree (Sudowoodo) never wanders off, even before it is asked to stand
  -- still (lib/eco_land.lua "mimic")
  if e.profile and e.profile.mimic then e.behavior = "idle" end
  if e.isFlyer then
    local stay = Config.FLYERS.land.groundStay
    e.groundStay = math.random(stay[1], stay[2])
  end
  self.order[#self.order + 1] = id
  -- after the map's first fill, a new Pokemon rises out of the grass / surfaces / fades
  -- in -- or, a Flying type with the sky open, swoops down onto its cell
  if self.filled and not noFx then
    if self.sky and self.sky:canFly(e) and self.sky:clearOfPlayer(e.cellX, e.cellY) then
      e.fx = self.sky:planArrival(e)
    elseif self.underwater and self.water and self.water:canSwim(e) then
      -- under the sea a fish swims in as a shadow and takes shape (lib/water_life.lua)
      e.fx = self.water:planArrival(e)
    else
      self:_startFx(e, "appear")
    end
  end
  return true, e
end

-- ------- birds coming down out of the sky -----------------------------------------

-- a free cell of `terrain` for a bird coming down: inside the view (else just past its edges,
-- `Config.FLYERS.passer.landMargin` tiles) and at least `landClear` tiles from the player
function SpawnManager:_skyCell(terrain)
  local sky = self.sky
  local cam = sky and sky.cam
  if not cam then return nil end
  local cfg = Config.FLYERS.passer
  local vw, vh = 240, 160
  if EnginePatch.viewSize then vw, vh = EnginePatch.viewSize() end
  local x0, y0 = math.floor(cam.x / 16), math.floor(cam.y / 16)
  local x1, y1 = math.floor((cam.x + vw - 1) / 16), math.floor((cam.y + vh - 1) / 16)
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  local px, py = p and p.x, p and p.y
  local inView, near = {}, {}
  local m = cfg.landMargin
  for _, c in ipairs(self.source:eligibleCells(terrain)) do
    if c.x >= x0 - m and c.x <= x1 + m and c.y >= y0 - m and c.y <= y1 + m and self:_cellFree(c.x, c.y)
      and not (px and math.max(math.abs(c.x - px), math.abs(c.y - py)) < cfg.landClear) then
      if c.x >= x0 and c.x <= x1 and c.y >= y0 and c.y <= y1 then inView[#inView + 1] = c else near[#near + 1] = c end
    end
  end
  local list = #inView > 0 and inView or near
  if #list == 0 then return nil end
  return list[math.random(1, #list)]
end

--- An ambient bird high overhead (lib/sky_flyers.lua `b`: its species, its pool entry's
--- levels, where it is now) comes down into the field: a real wild Pokemon of that species
--- at one of its table levels, flying down from where the bird was onto a free cell in view
--- (its own water for a sea bird, else the grass). True when it came down.
function SpawnManager:landFromSky(b)
  local sky = self.sky
  if not (sky and b and b.species and b.x and self.mapId) then return false end
  if not Config.enabled(self.mod) then return false end -- (Show Wild Mons off: it only flies by)
  local entry = b.entry or {}
  local order = entry.sea and { "water", "land" } or { "land" }
  local terrain, cell
  for _, t in ipairs(order) do
    cell = self:_skyCell(t)
    if cell then terrain = t break end
  end
  if not cell then return false end
  local level = SkyFlyers.levelFor(entry, math.random)
  if not level or not EnginePatch.repelAllows(level) then return false end
  local enc = self:encounterFor(b.species, level)
  enc = SpawnFilters.apply(self.mapId, terrain, enc, false)
  local ok, e = self:_place(terrain, cell, enc, false, true)
  if not (ok and e) then return false end
  if not (e.isFlyer and sky:canFly(e)) then
    -- (another mod swapped in something that does not fly: it appears the usual way)
    self:_startFx(e, "appear")
    return true
  end
  e.fx = sky:planLanding(e, { x = b.x, y = b.y, h = b.h })
  return true
end

--- An ambient bird perched in town (lib/sky_flyers.lua `b`) the player comes close to: an
--- AGGRESSIVE one (its temper, lib/eco_profile.lua) may swoop down at them instead of
--- flying off -- WildReactions.decide by its strength against the lead, one roll -- as a
--- real wild Pokemon on a free cell beside them, angry, charging: the battle on contact.
--- Pokecology (Wild Reacts) must be on. True when it attacks.
function SpawnManager:skyAttack(b)
  local sky = self.sky
  if not (sky and b and b.species and b.perch and self.mapId) then return false end
  if not Config.enabled(self.mod) then return false end -- (Show Wild Mons off: it flies off)
  if self:_safeTown() then return false end -- Safe Towns: it flies off, as a calm one does
  local prof = EcoProfile.of(b.species)
  if not (prof and prof.temper == "aggressive") then return false end
  local ctx = self:_reactContext()
  local p = ctx and ctx.player
  if not (p and ctx.lead) then return false end
  local level = SkyFlyers.levelFor(b.entry, math.random)
  if not level or not EnginePatch.repelAllows(level) then return false end
  local cls, ratio = WildReactions.classify(level, ctx.bst and ctx.bst(b.species), ctx.lead.level, ctx.lead.bst)
  local what, pct = WildReactions.decide("aggressive", cls, ratio)
  if what ~= "chase" or math.random(1, 100) > (pct or 0) then return false end
  -- a free open cell beside the player, the perch's side first
  local best, bd
  for _, d in ipairs(Behavior.DIRS or { "up", "down", "left", "right" }) do
    local dd = Behavior.DELTA[d]
    local x, y = p.x + dd[1], p.y + dd[2]
    if EnginePatch.cellFree(x, y) and Behavior._openGround(x, y) and self:_cellFree(x, y) then
      local dist = (x - b.perch.x) ^ 2 + (y - b.perch.y) ^ 2
      if not bd or dist < bd then best, bd = { x = x, y = y }, dist end
    end
  end
  if not best then return false end
  local enc = SpawnFilters.apply(self.mapId, "land", self:encounterFor(b.species, level), false)
  local ok, e = self:_place("land", best, enc, false, true)
  if not (ok and e) then return false end
  e.skyAttacker = true
  e.fx = sky:planPounce(e, b.perch)
  if EnginePatch.playCry then pcall(EnginePatch.playCry, e.species) end
  return true
end

--- How high a mark over a wild Pokemon's head goes ("!", "?", the anger mark, hearts): just
--- over its head as it is drawn now (renderer:headLiftNow -- its pose and facing now, steady
--- while it animates -- not the tallest pose its art has: a bird's raised wings put marks far
--- above it), `Config.MARK_GAP` px of air between; clamped to 10..96.
function SpawnManager.markLift(r)
  local lift = r and ((r.headLiftNow and r:headLiftNow()) or (r.headLift and r:headLift())
    or (r.visualHeight and r:visualHeight()) or (r.frameHeight and r:frameHeight())) or 20
  return math.max(10, math.min(96, (tonumber(lift) or 20) + Config.MARK_GAP))
end

--- A sea bird fighting to keep the fish in its beak (`age` ticks into its stay, `seed` its
--- id): (dx, dy, tilt) for its renderer's `act` -- now and then a burst of quick jerks, tilting
--- one way and the other, a little hop up at the start; a slow sway in between. Pure.
function SpawnManager.fishFight(age, seed)
  local cfg = Config.FLYERS.dive.fight
  seed = math.floor(tonumber(seed) or 0)
  local period = cfg.every[1] + (seed * 7) % (cfg.every[2] - cfg.every[1] + 1)
  local t = (age + seed * 13) % period
  if t < cfg.burst then
    local k = 1 - t / cfg.burst                                  -- strongest at its start
    local s = (math.floor(t / cfg.flip) % 2 == 0) and 1 or -1    -- one way, then the other
    return s * cfg.jerk * k, -cfg.hop * k, s * cfg.tilt * k
  end
  return 0, 0, math.sin((age + seed * 5) / cfg.swayTicks) * cfg.sway
end

-- a fish of this map's water (its Surf / fishing tables, lib/water_life.lua WaterLife.isFish)
-- at one of its levels, as an encounter: what a diving sea bird comes up with; or nil
function SpawnManager:_caughtFish()
  local t = EnginePatch.tableFor and EnginePatch.tableFor(self.mapId)
  if type(t) ~= "table" then return nil end
  local slots = {}
  for _, area in ipairs({ "water", "fishing", "oldRod", "goodRod", "superRod" }) do
    local a = t[area]
    local list = type(a) == "table" and (a.slots or a.mons or a) or nil
    if type(list) == "table" then
      for _, sl in ipairs(list) do
        local sp = type(sl) == "table" and tonumber(sl.species or sl[1])
        if sp and sp > 0 and WaterLife.isFish(sp) then slots[#slots + 1] = sl end
      end
    end
  end
  if #slots == 0 then return nil end
  local sl = slots[math.random(1, #slots)]
  local lo = tonumber(sl.minLevel or sl.level or sl[2]) or 5
  local hi = tonumber(sl.maxLevel or sl.level or sl[3]) or lo
  if lo > hi then lo, hi = hi, lo end
  return self:encounterFor(tonumber(sl.species or sl[1]), math.random(lo, hi))
end

--- An ambient sea bird (lib/sky_flyers.lua `b`) up from its dive that stays on the water a
--- moment (Config.FLYERS.dive.stayChance): a real wild Pokemon on its cell for `stayTicks`,
--- with the fish it caught (`e.caught`, a fish of this water at one of its levels). Surfing
--- onto it then battles both at once (lib/battle_trigger.lua, the mod's own wild double).
--- After its stay it flies off. True when it stays.
function SpawnManager:diverSurface(b)
  if not (b and b.species and b.cellX and self.mapId) then return false end
  if not Config.enabled(self.mod) then return false end -- (Show Wild Mons off: it takes off again)
  if not self:_cellFree(b.cellX, b.cellY) then return false end
  local level = SkyFlyers.levelFor(b.entry, math.random)
  if not level or not EnginePatch.repelAllows(level) then return false end
  local fish = self:_caughtFish()
  if not fish then return false end
  local enc = SpawnFilters.apply(self.mapId, "water", self:encounterFor(b.species, level), false)
  local ok, e = self:_place("water", { x = b.cellX, y = b.cellY }, enc, false, true)
  if not (ok and e) then return false end
  e.caught = fish
  e.skyStay = Config.FLYERS.dive.stayTicks
  e.noFight = true -- (the partner's Battler leaves it be)
  return true
end

-- ------- tooling: a chosen species instead of a rolled one -------------------
-- For developer tools (a separate mod calls these through mod.exports): they
-- reproduce a problem spawn on demand. Nothing in the game calls them.

--- An encounter for engine species id `species` at `level` with a fresh
--- personality; `opts.shiny` makes it genuinely shiny (same nature and gender).
--- A phenomenon's Pokemon (lib/phenomena.lua): placed on the cell the player just stepped
--- onto, never drawn (`e.phenomenon`: collectActors / reflections skip it), standing still
--- and left alone by everything (engaged, noFight, no take-off) until BattleTrigger:meet
--- battles it -- so it gets the visible spawns' shiny roll (+ a shiny chain's bonus), held
--- item, spawn filters and battle-end despawn. Returns the entity, or nil.
function SpawnManager:placePhenomenon(terrain, x, y, species, level)
  if not (self.mapId and tonumber(species) and tonumber(level)) then return nil end
  local enc = SpawnFilters.apply(self.mapId, terrain, self:encounterFor(species, level), false)
  local ok, e = self:_place(terrain, { x = x, y = y }, enc, false, true)
  if not (ok and e) then return nil end
  e.phenomenon, e.noFight, e.engaged = true, true, true
  e.behavior, e.isFlyer, e.groundStay = "idle", false, nil
  return e
end

function SpawnManager:encounterFor(species, level, opts)
  opts = opts or {}
  local enc = { species = tonumber(species), level = tonumber(level) or 10,
                personality = EnginePatch.randomPersonality(), shiny = false }
  if opts.shiny then
    local ids = EnginePatch.trainerIds() or { otId = 0, otSecretId = 0 }
    if not EnginePatch.isShiny(enc.personality, ids.otId, ids.otSecretId) then
      local p = Shiny.boostedPersonality(enc.personality, ids.otId, ids.otSecretId,
        function(x) return EnginePatch.genderOf(enc.species, x) end)
      if p then enc.personality = p end
    end
    enc.shiny = true
  end
  return enc
end

--- Spawns `species` on a free eligible tile within `opts.radius` (default 3)
--- of the player: a land tile, else a water tile (`opts.terrain` forces one).
--- Returns true, cell -- or nil, reason.
function SpawnManager:spawnSpecies(species, level, opts)
  opts = opts or {}
  if not tonumber(species) then return nil, "no species" end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if not p then return nil, "no player" end
  local radius = tonumber(opts.radius) or 3
  local order = opts.terrain and { opts.terrain } or { "land", "water" }
  for _, terrain in ipairs(order) do
    local near = {}
    for _, c in ipairs(self.source:eligibleCells(terrain)) do
      if math.max(math.abs(c.x - p.x), math.abs(c.y - p.y)) <= radius and self:_cellFree(c.x, c.y) then
        near[#near + 1] = c
      end
    end
    if #near > 0 then
      local cell = near[math.random(1, #near)]
      local enc = self:encounterFor(species, level, opts)
      if self:_place(terrain, cell, enc, true) then return true, cell end
      return nil, "could not place it"
    end
  end
  return nil, "no valid tile within " .. radius .. " tiles"
end

--- Starts a wild battle against `species` at `level` right now.
--- Returns true, or nil, reason.
function SpawnManager:battleSpecies(species, level, opts)
  if not tonumber(species) then return nil, "no species" end
  local enc = self:encounterFor(species, level, opts)
  local ok, err = EnginePatch.startWild(self.game, enc, {})
  if not ok then return nil, tostring(err or "the battle did not start") end
  return true
end

--- Notes where `e`, leaving now, is to be replaced: where it stands, where it set out from
--- while it chases, or where it appeared when that is no ground of its own. Not for a group's
--- member while its leader is there: the group counts once.
function SpawnManager:_noteVacancy(e)
  if e.group and e.group.leader ~= e.id then return end
  local home = (e.react and e.react.home) or e.chaseHome
  local x, y = home and home.x or e.cellX, home and home.y or e.cellY
  if not self.source:isCell(x, y, e.terrain) then x, y = e.spawnX, e.spawnY end
  if x and y then self.vacancies:add(e.terrain, x, y, self.ticks or 0) end
end

--- Puts new Pokemon in the patches whose wait is over (Vacancies:settle). Builds nothing
--- while no place is waiting.
function SpawnManager:_fillVacancies(terrain, want)
  if #self.vacancies.list == 0 then return end
  local env = self._vacancyEnv
  if not env then
    env = {
      full = function() return self:_activeCountFor(env.terrain) >= env.want end,
      patch = function(x, y) return self.source:patch(x, y, env.terrain, Config.RESPAWN.radius) end,
      free = function(x, y) return self.source:isCell(x, y, env.terrain) and self:_cellFree(x, y) end,
      spawn = function(cell) return self:_spawnOne(env.terrain, cell) and true or false end,
    }
    self._vacancyEnv = env
  end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  env.terrain, env.want, env.now = terrain, want, self.ticks or 0
  env.px, env.py = p and p.x, p and p.y
  self.vacancies:settle(terrain, env)
end

--- The lead's ability's say in how many wild Pokemon are out (Config.SPAWN_AMOUNT_ABILITY:
--- Illuminate / Arena Trap one more, Stench / White Smoke one fewer, per terrain), read
--- again every 60 ticks.
function SpawnManager:_abilityDelta()
  local now = self.ticks or 0
  if self._abDeltaAt and now - self._abDeltaAt < 60 and now >= self._abDeltaAt then return self._abDelta or 0 end
  self._abDeltaAt = now
  local lead = EnginePatch.leadPartyMon and EnginePatch.leadPartyMon()
  local ab = lead and EnginePatch.abilityName and EnginePatch.abilityName(lead)
  self._abDelta = ab and Config.SPAWN_AMOUNT_ABILITY[ab] or 0
  return self._abDelta
end

--- The number of wild Pokemon a terrain with `count` eligible tiles keeps out now: the Spawn
--- Amount option's, plus or minus the lead's ability (never below 1).
function SpawnManager:_wantFor(count, row)
  local want = targetCount(count, row)
  if want <= 0 then return want end
  return math.max(1, want + self:_abilityDelta())
end

--- Tops `terrain` up to its target count. Runs every tick, so it copies nothing: the
--- usual full map returns after a count, and a spawn picks a cell straight from the
--- source's filtered list.
--- A Pokemon that left is replaced in its own patch (lib/vacancies.lua); what is missing
--- beyond that (the map's first fill, a raised Spawn Amount) comes anywhere on the map.
function SpawnManager:refill(terrain)
  -- (Show Wild Mons off: none, even on a map whose cells are still loaded from before)
  if not Config.enabled(self.mod) then return end
  local count = self.source:eligibleCount(terrain)
  if count == 0 then return end
  local want = self:_wantFor(count, (Config.spawnAmount(self.mod)))
  self:_fillVacancies(terrain, want)
  local have = self:_activeCountFor(terrain) + self.vacancies:count(terrain)
  if have >= want then return end
  local attempts = 0
  local maxAttempts = (want - have) * 8 + 8
  while have < want and attempts < maxAttempts do
    attempts = attempts + 1
    local cell = self.source:randomCell(terrain)
    if cell and self:_spawnOne(terrain, cell) then have = have + 1 end
  end
end

--- Advances every live entity one tick (engine_patch's `followerTick` hook,
--- piggybacked on Follower.update so this mod needs no extra tick seam).
--- What lib/wild_reactions.lua needs this tick (the player, the lead's strength, ways to
--- take off / start a battle / tell an occupied cell), or nil when nobody may react now:
--- the option off, the field busy (a cutscene, a trainer, a message), a battle, Safari.
function SpawnManager:_reactContext()
  if not Config.wildReacts(self.mod) then return nil end
  if EnginePatch.fieldBusy and EnginePatch.fieldBusy() then return nil end
  if EnginePatch.battleActive and EnginePatch.battleActive() then return nil end
  -- (a Safari visit starts / ends with a map change: asked again on entry and twice a second)
  local now = self.ticks or 0
  if self._safariAt == nil or now - self._safariAt >= 30 or now < self._safariAt then
    self._safari = EnginePatch.safariActive and EnginePatch.safariActive() or false
    self._safariAt = now
  end
  if self._safari then return nil end
  local lead = EnginePatch.leadPartyMon and EnginePatch.leadPartyMon()
  local bst = EnginePatch.baseStatTotal
  local ctx = self._reactCtx or {}
  self._reactCtx = ctx
  ctx.now, ctx.game, ctx.rng = self.ticks, self.game, math.random
  ctx.safe = self:_safeTown() -- Safe Towns: no charging at the player here
  ctx.player = EnginePatch.playerCell and EnginePatch.playerCell()
  -- is the player on the water (surfing, or diving under the sea)? A swimmer only charges a
  -- player out on the water, a land Pokemon only one on land (WildReactions.reachesPlayer)
  local surf = EnginePatch.playerSurfState and EnginePatch.playerSurfState()
  if self.underwater then
    ctx.playerWater = true
  elseif surf then
    ctx.playerWater = surf.surfing == true
  else
    ctx.playerWater = nil -- (cannot tell: no limit)
  end
  if lead then -- (one table kept: this runs every tick)
    local l = ctx._lead or {}
    ctx._lead = l
    l.level, l.bst = tonumber(lead.level), bst and bst(tonumber(lead.species or lead.speciesId)) or nil
    -- its ability and gender (Intimidate, Cute Charm ...: Config.REACT.ability / admire),
    -- read again only when the lead changes
    local sp, pers = lead.species or lead.speciesId, lead.personality
    local slot = lead.abilityId or lead.ability or lead.abilityNum
    if l.mon ~= lead or l.sp ~= sp or l.pers ~= pers or l.slot ~= slot then
      l.mon, l.sp, l.pers, l.slot = lead, sp, pers, slot
      l.ability = EnginePatch.abilityName and EnginePatch.abilityName(lead) or nil
      l.gender = EnginePatch.genderOf and EnginePatch.genderOf(tonumber(sp), pers) or "U"
    end
    ctx.lead = l
  else
    ctx.lead = nil
  end
  ctx.bst = bst
  -- a wild one's gender (Cute Charm), read once per Pokemon
  ctx.genderOf = ctx.genderOf or function(e)
    if e.gender == nil then
      e.gender = EnginePatch.genderOf and EnginePatch.genderOf(e.species, e.personality) or "U"
    end
    return e.gender
  end
  ctx.canFly = ctx.canFly or function(e)
    return self.sky ~= nil and self.sky:canFly(e)
  end
  ctx.occupied = ctx.occupied or function(x, y, me) return self:occupiedBy(x, y, me) ~= nil end
  ctx.occupiedSet = ctx.occupiedSet or function(me) return self:occupiedSet(me) end
  ctx.takeoff = ctx.takeoff or function(e) self:despawn(e.id, { animate = true, fly = true }) end
  ctx.fleeVanish = ctx.fleeVanish or function(e) self:fleeVanish(e) end
  ctx.startled = ctx.startled or function(e) return self:scatterStartled(e) > 0 end
  -- a chaser stuck off its grass with no way home leaves (its tile's leave fx: a fade)
  ctx.strand = ctx.strand or function(e) self:despawn(e.id, { animate = true }) end
  ctx.onContact = ctx.onContact or function(e) if self.onContact then self.onContact(e) end end
  -- day or night (lib/eco_sleep.lua; nil = the hour is unknown: nobody sleeps)
  ctx.night = self:_night()
  -- a startled burrower ducks underground (lib/eco_burrow.lua)
  ctx.burrow = ctx.burrow or function(e, px, py) return EcoBurrow.duck(e, self, self._reactCtx, px, py) end
  -- a hunter caught up with its prey: they fight (lib/eco_hunt.lua)
  ctx.onCatch = ctx.onCatch or function(pred, prey)
    self.hunt = self.hunt or {}
    EcoHunt.catch(pred, prey, self._reactCtx, self, self.hunt)
  end
  return ctx
end

--- Is it night (Config.ECO.sleep.night)? The hour is read every `hourEvery` ticks (the
--- game's clock, else the computer's: EnginePatch.localHour); nil when it cannot be read.
function SpawnManager:_night()
  local cfg = Config.ECO.sleep
  local now = self.ticks or 0
  if not self.hourAt or now >= self.hourAt then
    self.hourAt = now + cfg.hourEvery
    self.hour = EnginePatch.localHour and EnginePatch.localHour() or nil
  end
  if self.hour == nil then return nil end
  return EcoSleep.isNight(self.hour, cfg)
end

--- A fled Pokemon at the end of its run, chosen to disappear (Config.REACT.flee
--- vanishChance): in grass it shrinks into it with a rustle, in a cave it fades out (the
--- leaving fx of its tile, lib/spawn_fx.lua). Anywhere else -- a path, the water -- or a
--- bird, it stays. Returns true when it went.
function SpawnManager:fleeVanish(e)
  if not e or e.isFlyer or e.state ~= Config.STATE.AVAILABLE or e.terrain == "water" then return false end
  local grass = EnginePatch.isGrass and EnginePatch.isGrass(e.cellX, e.cellY)
  local cave = EnginePatch.mapType and EnginePatch.mapType() == 4
  if not (grass or cave) then return false end
  self:despawn(e.id, { animate = true })
  return true
end

--- The Battler's fight with `e` was called off mid-way (its job changed): like a wild
--- Pokemon fleeing a battle it runs a few steps away from the player (Config.REACT.flee),
--- then leaves the usual way (into the grass, under the water, a fade). Meanwhile it is
--- not met, fought or startled. Returns true when it set off.
function SpawnManager:runAway(e)
  if not e or self.entities[e.id] ~= e or e.state ~= Config.STATE.AVAILABLE then return false end
  e.engaged, e.owPose, e.react, e.lured, e.charging = false, nil, nil, nil, nil
  local steps = Config.REACT.flee.steps
  e.runAway = { steps = math.random(steps[1], steps[2]), blocked = 0, phase = "parting", t = 0 }
  return true
end

local LUNGE = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }

-- the parting shot: faces the player, cries, one lunge toward them (pure offset, eased
-- out and back); true once it is over
function SpawnManager:_tickParting(e, p)
  local ra, cfg = e.runAway, Config.RUN_AWAY
  if ra.t == 0 then
    if p then
      local dx, dy = p.x - e.cellX, p.y - e.cellY
      if math.abs(dx) >= math.abs(dy) and dx ~= 0 then e.facing = dx > 0 and "right" or "left"
      elseif dy ~= 0 then e.facing = dy > 0 and "down" or "up" end
    end
    if EnginePatch.playCry then pcall(EnginePatch.playCry, e.species) end
  end
  ra.t = ra.t + 1
  local k = ra.t / cfg.partTicks
  local d = LUNGE[e.facing] or LUNGE.down
  local reach = math.sin(math.pi * math.min(1, k)) * cfg.lungePx
  if e.renderer then
    local a = e.renderer.act -- (refilled while it lasts: no table a tick)
    if not (a and a.runLunge) then a = { runLunge = true } end
    a.dx, a.dy = d[1] * reach, d[2] * reach
    e.renderer.act = a
  end
  if k < 1 then return false end
  if e.renderer and e.renderer.act and e.renderer.act.runLunge then e.renderer.act = nil end
  ra.phase = "run"
  return true
end

local WIDE_STEP = { anyGround = true }

-- one tick of a run-away: true when it is done (it then leaves)
function SpawnManager:_tickRunAway(e)
  local ra = e.runAway
  if e.moving then
    Behavior._advanceMove(e)
    return false
  end
  if ra.phase == "parting" then
    self:_tickParting(e, EnginePatch.playerCell and EnginePatch.playerCell())
    return false
  end
  if ra.wait and ra.wait > 0 then ra.wait = ra.wait - 1 return false end -- (a startled member's lag)
  if ra.steps <= 0 or ra.blocked > 20 then return true end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if not p then return true end
  -- (a startled group member scurries off over any open ground, not just its own grass:
  -- with the others round it, a patch's edge left it no way out)
  local wide = ra.anyGround and e.terrain ~= "water"
  local dir = WildReactions.fleeDir(e.cellX, e.cellY, p.x, p.y, function(d)
    local dd = Behavior.DELTA[d]
    if wide then return Behavior._canStep(e, self.game, e.cellX + dd[1], e.cellY + dd[2], true) end
    return not self:blocksCell(e.cellX + dd[1], e.cellY + dd[2])
  end)
  if dir and Behavior.tryStep(e, self.game, dir, ra.frames or Config.REACT.flee.frames, wide and WIDE_STEP or nil) then
    ra.steps = ra.steps - 1
  else
    ra.blocked = ra.blocked + 1
  end
  return false
end

--- The option was switched off: everyone reacting calms down at once.
function SpawnManager:calmReactions()
  for _, e in pairs(self.entities) do
    if e.react then WildReactions.finish(e, self.ticks, 0) end
    Eco.abort(e, self) -- and nobody carries on with its ecology (lib/eco.lua)
  end
end

--- Safe Towns switched on while in a town: a charge at the player already under way stops
--- there (it was started before the option, which only refuses NEW ones); fleeing goes on,
--- and a hunt of another Pokemon is not about the player.
function SpawnManager:calmChases()
  if not self:_safeTown() then return 0 end
  local n = 0
  for _, e in pairs(self.entities) do
    local r = e.react
    if r and not r.target and (r.mode == "turn" or r.mode == "chase" or r.next == "chase") then
      WildReactions.finish(e, self.ticks, nil)
      e.charging = nil
      n = n + 1
    end
  end
  return n
end

local EMPTY = {} -- (read only: an empty list to loop over)
function SpawnManager:tick(game)
  self.game = game or self.game
  self.ticks = (self.ticks or 0) + 1
  self:_checkReach()
  -- a player running / biking close by startles them (lib/wild_reactions.lua)
  local reactCtx = self:_reactContext()
  if reactCtx then
    local list = self._reactList or {}
    self._reactList = list
    for i = #list, 1, -1 do list[i] = nil end
    for _, id in ipairs(self.order) do list[#list + 1] = self.entities[id] end
    WildReactions.scan(list, reactCtx)
    -- now and then a hunter goes after its prey (lib/eco_hunt.lua)
    self.hunt = self.hunt or {}
    EcoHunt.tick(self.hunt, reactCtx)
    EcoHunt.scan(list, reactCtx, self.hunt)
  elseif self.hunt and self.hunt.active and not self.hunt.active.sk then
    EcoHunt.finish(self.hunt, { now = self.ticks })
  end
  local gone
  -- lights at night (lib/eco_glow.lua): Wild Reacts' ecology, by the game's clock
  local lights = Config.wildReacts(self.mod) and self:_night() == true
  self._lightsOn = lights
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    if e and e.profile and e.profile.glow then EcoGlow.tick(e, lights) end
    if e and e.rings then -- they outlast the rise, so they keep their own clock
      e.rings.age = e.rings.age + 1
      if e.rings.age >= SpawnFx.ringsTicks() then e.rings = nil end
    end
    if e and e.wakes then self:_ageWakes(e) end
    if e and e.ecoFx then EcoWater.ageFx(e) end
    -- the roaming legendary goes on to another route now and then: so does the one on screen
    if e and e.roamer and not e.fx and e.state == Config.STATE.AVAILABLE and self.ticks % 60 == 0
        and EnginePatch.roamerNow and not EnginePatch.roamerNow(e.species) then
      gone = gone or {}
      gone[#gone + 1] = { leave = id }
    end
    -- an ecology activity ends the moment the Battler engages it or its battle starts
    if e and e.eco and (e.engaged or e.state ~= Config.STATE.AVAILABLE) then Eco.abort(e, self) end
    if e and e.rustle then -- a landing / take-off's rustle, on its own clock too
      e.rustle.age = e.rustle.age + 1
      if not SpawnFx.rustleFrame(e.rustle.frames, e.rustle.age) then e.rustle = nil end
    end
    -- an `engaged` Pokemon is in a skirmish with the player's Battler
    -- (lib/overworld_battle.lua): it stands its ground and that module animates it
    if e and travelling(e) then
      -- arriving / leaving by air (lib/sky_flyers.lua) or swimming (lib/water_life.lua)
      if e.moving then Behavior._advanceMove(e) end
      local h = self:_traveller(e.fx)
      local done = not h or h:stepFlight(e.fx)
      if not done then EcoAir.onFlightEvents(e) end -- a fishing bird hitting the water
      if done and e.fx.kind == "leave" then
        gone = gone or {}
        gone[#gone + 1] = id
      elseif done then
        self:_touchDown(e)
      end
    elseif e and e.fx and e.fx.dive then
      -- diving (Config.SWIM.dive): sinking, under, then surfacing somewhere near
      if e.moving then Behavior._advanceMove(e) end
      if e.renderer and e.renderer.advance then e.renderer:advance(e.moving) end
      self:_stepDive(e)
    elseif e and e.fx then
      -- arriving / leaving (lib/spawn_fx.lua): it finishes a step it was on, nothing else
      if e.moving then Behavior._advanceMove(e) end
      if e.renderer and e.renderer.advance then e.renderer:advance(e.moving) end
      local done = SpawnFx.step(e.fx)
      if done and e.fx.kind == "leave" then
        gone = gone or {}
        gone[#gone + 1] = id -- removed after the loop (despawn reshapes self.order)
      elseif done then
        e.fx = nil
        self:_applyFx(e)
      else
        self:_applyFx(e)
      end
    elseif e and e.state == Config.STATE.AVAILABLE and not e.engaged then
      if e.floater and not e.moving then e.flapClock = e.flapClock + 1 end
      local lure = e.lured
      if lure then
        -- called over by Sweet Scent: it stays put (finishing a step it was on), hearts over
        -- it, until the lure wears off; then it wanders like any other
        lure.ticks, lure.age = lure.ticks - 1, lure.age + 1
        if e.moving then Behavior._advanceMove(e) end
        if lure.ticks <= 0 then e.lured = nil end
      elseif e.skyStay then
        -- a sea bird up from its dive with a fish (SpawnManager:diverSurface): it sits on the
        -- water a moment (bobbing), fighting to keep its catch -- jerking and tilting, an
        -- anger mark over its head (collectActors) -- then flies off
        e.react = nil
        e.skyStay = e.skyStay - 1
        e.fishAge = (e.fishAge or 0) + 1
        local r = e.renderer
        if r then
          local dx, dy, tilt = SpawnManager.fishFight(e.fishAge, e.id)
          local a = r.act
          if not (a and a.fishFight) then a = { fishFight = true } r.act = a end
          a.dx, a.dy, a.tilt = dx, dy, tilt
        end
        if e.skyStay <= 0 then
          e.skyStay = nil
          if r and r.act and r.act.fishFight then r.act = nil end
          self:despawn(e.id, { animate = true, fly = true })
        end
      elseif e.runAway then
        -- its fight with the Battler was called off: it runs off, then disappears
        if self:_tickRunAway(e) then
          gone = gone or {}
          gone[#gone + 1] = { leave = id }
        end
      elseif e.react then
        -- startled / angry: fleeing, chasing, looking (lib/wild_reactions.lua); reacting
        -- carries on through a busy field only as far as finishing a step
        if reactCtx then
          WildReactions.tick(e, reactCtx)
        elseif e.moving then
          Behavior._advanceMove(e)
        else
          WildReactions.finish(e, self.ticks, Config.REACT.cooldown)
        end
      elseif e.skyAttacker and not e.charging and not e.moving then
        -- a town bird that came down at the player (SpawnManager:skyAttack): its attack over
        -- without a battle, it flies off again (there is no grass here to go home to)
        if not (EnginePatch.fieldBusy and EnginePatch.fieldBusy()) then
          self:despawn(e.id, { animate = true, fly = true })
        end
      elseif e.chaseHome and not e.moving and Behavior.offTerrain(e) then
        -- a chaser left out on open ground (its chase cut short): home it goes, quietly;
        -- with Wild Reacts switched off it fades away instead (once the field is free)
        if reactCtx then
          WildReactions.sendHome(e)
        elseif not (EnginePatch.fieldBusy and EnginePatch.fieldBusy())
            and not (EnginePatch.battleActive and EnginePatch.battleActive()) then
          e.chaseHome = nil
          self:despawn(e.id, { animate = true })
        end
      elseif e.rider then
        -- part of a special spawn's cluster: it goes where its leader goes
        self:_tickRider(e, reactCtx)
      elseif e.eco then
        -- doing what its kind does (lib/eco.lua); with Wild Reacts off / a busy field it stops
        if reactCtx then
          Eco.step(e, reactCtx, self)
        elseif e.eco.sleeping and Config.wildReacts(self.mod) then
          -- (a sleeper sleeps on through a message box or a cutscene)
        else
          Eco.abort(e, self)
          if e.moving then Behavior._advanceMove(e) end
        end
      else
        if e.chaseHome and not Behavior.offTerrain(e) then e.chaseHome = nil end
        -- a drifter floats along slowly (lib/eco_water.lua); everyone else swims as usual
        e.swimCfg = (reactCtx and e.profile and e.profile.water == "drifter") and Config.ECO.water.drift or nil
        Behavior.tick(e, self.game)
        self:_swimLife(e, reactCtx ~= nil)
        self:_ghostLife(e)
        if reactCtx and not e.fx then Eco.consider(e, reactCtx, self) end
      end
      self:_wakeOnStep(e)
      local r = e.renderer
      if r and r.isPmd and e.runAway and e.runAway.phase == "parting" then
        r:advanceAs("attack", 1, "walk") -- its parting shot at the player before it runs
      elseif r and r.isPmd and ((e.react and e.react.mode == "chase") or e.charging) then
        -- an angry one charges at the player with its Attack animation (Walk without one),
        -- on until its battle opens; giving up it walks home again
        r:advanceAs("attack", 1, "walk")
        if e.charging and not (e.react and e.react.mode == "chase") then
          -- (held while its battle is starting; counted down while it is still out there)
          if e.state == Config.STATE.AVAILABLE then
            e.charging = e.charging > 1 and e.charging - 1 or nil
          end
        end
      elseif r and r.isPmd and e.react and e.react.anim then
        r:advanceAs(e.react.anim, 1) -- a startled bound away (LeapForth)
      elseif r and r.advance and not e.eco and not e.riderAnim then
        -- (an ecology activity drives its own animation: a leap's Hop, a whale's RearUp)
        e.charging = nil
        r:advance(e.moving or e.riderMoving)
      end
      -- a Flying type that has been on the ground a while takes off (a fresh spawn,
      -- maybe another one swooping in, takes its place)
      if e.groundStay and not lure and not e.react and not e.rider and not e.eco then
        e.groundAge = e.groundAge + 1
        if e.groundAge >= e.groundStay and not e.moving and self.sky and self.sky:canFly(e)
          and self.sky:clearOfPlayer(e.cellX, e.cellY) then
          gone = gone or {}
          gone[#gone + 1] = { takeoff = id }
        end
      end
    elseif e and e.engaged and e.moving then
      -- caught mid-step: it finishes the step (the Battler planned for the cell it
      -- lands on), then stands its ground
      Behavior._advanceMove(e)
    end
    -- every water Pokemon at the surface bobs, whatever it is busy with (a wanderer's
    -- _swimLife already did; the same phase, so calling it twice changes nothing)
    if e and e.terrain == "water" and self:_bobsStill(e) then self:_bobAt(e, reactCtx ~= nil) end
  end
  for _, id in ipairs(gone or EMPTY) do
    if type(id) == "table" then
      -- (a bird that takes off by itself moves on: the next one comes anywhere on the map)
      self:despawn(id.takeoff or id.leave, { animate = true, elsewhere = id.takeoff ~= nil })
    else
      self:despawn(id)
    end
  end
  self:refill("land")
  self:refill("water")
end

--- Appends one actor per live entity (engine_patch's `collectActors` hook).
local function poseOf(e)
  local pose = ActorRenderer.POSE_STAND
  if e.moving or e.riderMoving then
    pose = e.stepParity and ActorRenderer.POSE_WALK_A or ActorRenderer.POSE_WALK_B
  elseif e.floater and not ((e.eco and e.eco.sleeping and not e.eco.waking) or (e.rider and e.vary and e.vary.asleep)) then
    -- (hovering in place; asleep it holds still)
    pose = ActorRenderer.idleFlapPose(e.flapClock, Config.IDLE_FLAP_TICKS)
  end
  if e.owPose then pose = e.owPose end -- set by the Battler's skirmish
  return pose
end

--- Is the entity close enough to the view to be drawn? (camX, camY) = the view's
--- top-left in world px; no camera = draw everything (an older engine). The margin
--- covers the biggest sprites, which reach well past their 16 px tile. Drawing only
--- these matters with gen3-hd-sprites: every tagged draw takes one of its field
--- layers (12 by default), and off-screen ones used them up.
local CULL_MARGIN = 128
local function inView(e, camX, camY, vw, vh)
  if camX == nil or camY == nil then return true end
  return e.px > camX - CULL_MARGIN and e.px < camX + vw + CULL_MARGIN
    and e.py > camY - CULL_MARGIN and e.py < camY + vh + CULL_MARGIN
end
SpawnManager._inView = inView

--- Every live wild Pokemon's water reflection, for lib/reflection.lua (the
--- drawBehind hook). Off-screen ones are skipped when the camera is given.
-- How often (frames) a sprite with no water under it re-checks anyway while it stands
-- on the same tiles (its art can change size: another animation, Species Sizes).
local REFLECT_RECHECK = 30

--- Appends each visible wild Pokemon's reflection record ({ geo, cell }, kept on the
--- entity and refilled: lib/reflection.lua). One standing on the same tiles as last
--- frame with no reflective tile below (Reflection.kindOf said 0) is skipped without
--- building its frame at all -- most of them, on most maps.
function SpawnManager:reflections(list, camX, camY)
  local vw, vh = 240, 160
  if camX ~= nil and EnginePatch.viewSize then vw, vh = EnginePatch.viewSize() end
  local frame = (self._reflFrame or 0) + 1
  self._reflFrame = frame
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    local r = e and e.state ~= Config.STATE.DESPAWNED and not travelling(e)
      and not e.phenomenon and inView(e, camX, camY, vw, vh) and e.renderer
    if r and r.reflectionGeometry then
      local rec = e._refl
      if not rec then
        rec = { geo = {}, cell = {}, at = 0 }
        e._refl = rec
      end
      local moving = e.moving and e.targetX ~= nil
      local cell = rec.cell
      local cx, cy = moving and e.targetX or e.cellX, moving and e.targetY or e.cellY
      local same = cell.cx == cx and cell.cy == cy and cell.pcx == e.cellX and cell.pcy == e.cellY
      if not (same and cell.kind == 0 and frame - rec.at < REFLECT_RECHECK) then
        cell.cx, cell.cy, cell.pcx, cell.pcy = cx, cy, e.cellX, e.cellY
        local geo = r:reflectionGeometry(e.px, e.py, e.facing, poseOf(e), rec.geo)
        if geo then
          rec.at = frame
          list[#list + 1] = rec
        end
      end
    end
  end
end

function SpawnManager:collectActors(actors, camX, camY)
  local vw, vh = 240, 160
  if self.hunt then EcoHunt.collectActors(self.hunt, actors) end
  if camX ~= nil and EnginePatch.viewSize then vw, vh = EnginePatch.viewSize() end
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    if e and travelling(e) then
      -- in the air / under the water: drawn by lib/sky_draw.lua (sized and blurred by depth)
      local h = self:_traveller(e.fx)
      if h then h:pushFlight(e.fx, actors, camX, camY) end
      local fxStart = #actors + 1
      if e.ecoFx then EcoWater.collectFx(e, actors) end -- a fishing bird's splash
      if e.rings then
        local a = SpawnFx.ringsActor(e.rings.age, e.cellX * 16, e.cellY * 16, e.py, e.elevation, id)
        if a then actors[#actors + 1] = a end
      end
      if e.rustle then
        local a = SpawnFx.rustleActor(e.rustle.sheet, e.rustle.frames, e.rustle.age,
          e.cellX * 16, e.cellY * 16, e.py, e.elevation, id)
        if a then actors[#actors + 1] = a end
      end
      -- (a pipeline standing actors up as panels -- Papermon -- stands them on its cell)
      PanelMarks.markAll(actors, fxStart, e.cellX * 16 + 8, e.cellY * 16 + 16, 24, 1, 64)
    elseif e and e.state ~= Config.STATE.DESPAWNED and not e.phenomenon and inView(e, camX, camY, vw, vh) then
      if e.wakes then -- no `or {}`: that built an empty table per visible entity per frame
        for k, w in ipairs(e.wakes) do
          local a = SpawnFx.wakeActor(w.age, Config.SWIM.wake, w.x, w.y, e.elevation, id, k)
          if a then actors[#actors + 1] = a end
        end
      end
      -- its actor: one table per Pokemon, refilled each frame (the field reads it only in
      -- the frame it is pushed, and rewrites its draw-order fields every time)
      local a = e._actor
      if not a then
        a = { kind = "wild_mon", i = id }
        e._actor = a
      end
      a.x, a.y, a.sortY, a.elevation = e.px, e.py, e.py, e.elevation
      a.facing, a.walkPhase, a.renderer = e.facing, poseOf(e), e.renderer
      actors[#actors + 1] = a
      -- "Sinking into grass" overlay -- see lib/grass_cover.lua. A water
      -- spawn's cell is never grass, so this is a no-op for those without
      -- needing its own terrain check here.
      GrassCover.append(actors, e.cellX, e.cellY, e.py, e.elevation, id, GrassCover.shown(e.renderer))
      local fxStart = #actors + 1 -- (its effects drawn in code: panels below)
      if e.ecoFx then EcoWater.collectFx(e, actors) end
      if e.eco and e.eco.shadow then EcoWater.collectSchool(e, actors) end -- a school's big shape
      if e.eco and e.eco.fish then EcoAir.collectCatch(e, actors) end      -- a catch in a bird's beak
      if self._lightsOn and e.profile and e.profile.glow then EcoGlow.collect(e, actors, self.ticks) end
      if e.rings then
        local a = SpawnFx.ringsActor(e.rings.age, e.cellX * 16, e.cellY * 16, e.py, e.elevation, id)
        if a then actors[#actors + 1] = a end
      end
      if e.fx and e.fx.rustle then
        local a = SpawnFx.rustleActor(e.fx.rustle.sheet, e.fx.rustle.frames, e.fx.t,
          e.cellX * 16, e.cellY * 16, e.py, e.elevation, id)
        if a then
          if e.fx.kind == "leave" then a.alpha = GrassCover.shown(e.renderer) end
          actors[#actors + 1] = a
        end
      end
      if e.rustle then
        local a = SpawnFx.rustleActor(e.rustle.sheet, e.rustle.frames, e.rustle.age,
          e.cellX * 16, e.cellY * 16, e.py, e.elevation, id)
        if a then actors[#actors + 1] = a end
      end
      local markStart = #actors + 1 -- (the marks over it start here: PanelMarks below)
      -- its "!" / anger mark; a group member shows its leader's a moment after it
      local emote, emoteAge = e.react and e.react.emote, e.react and e.react.emoteAge
      if not emote and e.rider and e.group and e.vary then
        local l = self.entities[e.group.leader]
        local lr = l and l.react
        if lr and lr.emote and (lr.emoteAge or 0) >= e.vary.reactLag then
          emote, emoteAge = lr.emote, lr.emoteAge - e.vary.reactLag
        end
      end
      if not emote and e.caught and e.skyStay then
        -- fighting to keep its catch: the anger mark, popping up again and again
        emote, emoteAge = "anger", (e.fishAge or 0) % Config.FLYERS.dive.fight.markEvery
      end
      if emote then
        -- right over its head as it is drawn now (SpawnManager.markLift)
        actors[#actors + 1] = WildEmote.actor(emote, emoteAge or 0, e.px, e.py,
          SpawnManager.markLift(e.renderer), e.elevation, id)
      end
      -- asleep: "z"s float up (a group member's a moment after its leader's)
      local sleep, zage = e.eco, e.eco and e.eco.zzz
      if not (sleep and sleep.sleeping) and e.rider and e.group then
        local l = self.entities[e.group.leader]
        sleep = e.vary and e.vary.asleep and l and l.eco or nil -- (once it lies down itself)
        zage = sleep and sleep.zzz and sleep.zzz - ((e.vary and e.vary.reactLag) or 8)
      end
      if sleep and sleep.sleeping and not sleep.waking and zage and zage >= 0 then
        e._zzz = WildEmote.zzzActor(zage, e.px, e.py, EcoSleep.headOf(e.renderer, sleep.anim), id,
          false, Config.ECO.sleep.zzzEvery, nil, e._zzz)
        actors[#actors + 1] = e._zzz
      end
      -- a shiny one twinkles now and then (not as a silhouette, nor while it arrives / leaves)
      if e.shiny and not e.fx and e.renderer and not e.renderer.silhouette then
        local r = e.renderer
        local lift = (r.headLift and r:headLift()) or 20
        local a = ShinySparkle.actor(self.ticks or 0, id, e.px + 8, e.py + 16 - lift, lift * 0.85,
          ShinySparkle.bodyWidth(r) * 0.5 * 0.8, e.py + 1, e.elevation)
        if a then actors[#actors + 1] = a end
      end
      -- Frisk: the partner out with that ability sees what it holds -- a glint over its head
      -- now and then (Config.FRISK), only on the Pokemon really holding something (the item
      -- it was rolled as it appeared, the one its battle gives it)
      if e.heldItem and self.partnerAbility == "FRISK" and not e.fx and not e.rider
          and e.state == Config.STATE.AVAILABLE and e.renderer and not e.renderer.silhouette then
        local fr = Config.FRISK
        local age = ((self.ticks or 0) + id * 37) % fr.every
        if age < fr.show then
          local a = ForageSparkle.actor(e.px, e.py + 2 - SpawnManager.markLift(e.renderer) - fr.gap, age,
            e.elevation, id)
          a.sortY, a.oamPriority = e.py + 1, 1 -- over its head, over roofs like the other marks
          actors[#actors + 1] = a
        end
      end
      -- Cute Charm: an admirer coming over / gazing at the player (lib/wild_reactions.lua)
      local rm = e.react and e.react.mode
      if rm == "admire" or rm == "adore" then
        actors[#actors + 1] = SweetScentHearts.actor(e.px, e.py, SpawnManager.markLift(e.renderer),
          e.react.t, nil, e.elevation, id)
      end
      if e.lured then
        -- right over its head as it is drawn now (SpawnManager.markLift)
        actors[#actors + 1] = SweetScentHearts.actor(e.px, e.py, SpawnManager.markLift(e.renderer),
          e.lured.age, e.lured.ticks, e.elevation, id)
      end
      -- a pipeline standing actors up as panels (Papermon): each mark over it stands on its feet
      if #actors >= fxStart and HdField.panels() and e.renderer then
        local r = e.renderer
        local lift = (r.headLift and r:headLift()) or 20
        local k = r.panelFactor and r:panelFactor() or 1
        -- its splashes, glow, a catch in its beak, a school's shape: over its body
        for i = fxStart, markStart - 1 do
          PanelMarks.mark(actors[i], e.px + 8, e.py + 16, lift + 16, k, true, 96)
        end
        for i = markStart, #actors do
          local a = actors[i]
          PanelMarks.mark(a, e.px + 8, e.py + 16, lift, k, a.kind == "ow_shiny_sparkle")
        end
      end
    end
  end
end

--- The live wild Pokemon standing on (tx, ty), or nil. Entities mid-battle
--- (ENCOUNTER_STARTING) don't count -- they're being removed.
function SpawnManager:entityAt(tx, ty)
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    -- one still in the air (arriving by sky) is not there yet
    -- nor one knocked out by the Battler (0 HP, sinking away) or running off from it
    if e and e.state == Config.STATE.AVAILABLE and e.cellX == tx and e.cellY == ty
      and not travelling(e) and not (e.fx and e.fx.under) and not e.defeated and not e.runAway
      and not e.rider and Eco.touchable(e) then
      return e
    end
  end
  return nil
end

--- The cells entityAt would answer for, as a set keyed by CellPath.key (the Battler's
--- target search: built once per search). Reused: read it during that search only.
function SpawnManager:blockingSet()
  local set = clearSet(self._blockSet or {})
  self._blockSet = set
  local key = CellPath.key
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    -- (entityAt's own test)
    if e and e.state == Config.STATE.AVAILABLE and e.cellX
      and not travelling(e) and not (e.fx and e.fx.under) and not e.defeated and not e.runAway
      and not e.rider and Eco.touchable(e) then
      set[key(e.cellX, e.cellY)] = true
    end
  end
  return set
end

--- engine_patch's `blocks` hook: true when something we spawned occupies
--- (tx, ty). Elevation is intentionally ignored here, matching how
--- Objects.blocks treats a visible, non-passable object -- a wild Pokemon
--- always blocks regardless of the mover's elevation.
function SpawnManager:blocksCell(tx, ty)
  return self:entityAt(tx, ty) ~= nil
end

--- Wild Pokemon a Battler may pick a fight with: live, not already in a
--- skirmish, and not one it already failed to build a fighter for.
function SpawnManager:fightTargets()
  local out = {}
  -- the Safari Zone's Pokemon are caught with Safari Balls, never fought: the Battler leaves them be
  if EnginePatch.safariActive and EnginePatch.safariActive() then return out end
  for _, id in ipairs(self.order) do
    local e = self.entities[id]
    -- never the roaming legendary: it is met only in a real battle, which keeps its saved state
    -- nor one fleeing / chasing / looking at the player (lib/wild_reactions.lua)
    if e and e.state == Config.STATE.AVAILABLE and not e.engaged and not e.noFight and not e.roamer and not e.fx
      and not e.react and not e.runAway and not e.defeated and not e.eco and not e.rider then
      out[#out + 1] = e
    end
  end
  return out
end

--- The entity with this id (nil once it is gone).
function SpawnManager:get(id)
  return self.entities[id]
end

function SpawnManager:markEncounterStarting(id)
  local e = self.entities[id]
  if e then e.state = Config.STATE.ENCOUNTER_STARTING end
end

-- ---------------------------------------------------------------- swimmers (Config.SWIM)

-- a water spawn at the surface (not under the sea, where they swim as shadows)
function SpawnManager:_atSurface(e)
  return e.terrain == "water" and not self.underwater
end

--- Its gentle rise and fall at the surface (Config.SWIM bobAmp / bobTicks; a drifter's
--- bigger, slower one with Wild Reacts on). Pure of the tick: the same phase whoever calls it.
function SpawnManager:_bobAt(e, eco)
  local r = e.renderer
  if not r then return end
  local bob = (eco and e.profile and e.profile.water == "drifter") and Config.ECO.water.drift or Config.SWIM
  local phase = ((self.ticks or 0) + e.id * 37) / bob.bobTicks * math.pi * 2
  r.bobDy = math.sin(phase) * bob.bobAmp
end

--- Does a water Pokemon bob this tick though nothing else moves it (lured by Sweet
--- Scent, startled / chasing, fighting the Battler, a whale lying at the surface ...)?
--- Not under the sea, not arriving / leaving / diving (`e.fx`), not mid-leap
--- (`eco.untouchable`), not riding on its leader's back (`rideBase`: the leader's bob
--- carries it) or leaping out of its pod (`vary.podLeap`).
function SpawnManager:_bobsStill(e)
  return e.terrain == "water" and not e.fx and not e.rideBase
    and not (e.vary and e.vary.podLeap)
    and not (e.eco and e.eco.untouchable) and self:_atSurface(e)
end

--- Per tick for a swimmer left to itself: its bob, and now and then a dive.
function SpawnManager:_swimLife(e, eco)
  if not self:_atSurface(e) then return end
  local cfg = Config.SWIM
  -- Wild Ecology (`eco`: Wild Reacts on): its kind's own way in the water (lib/eco_water.lua)
  local kind = eco and e.profile and e.profile.water
  self:_bobAt(e, eco)
  -- a whale only goes under after blowing its spout (the "spout" activity), and a group
  -- member only with its leader (startDive takes the group down together)
  if kind == "whale" then return end
  if eco and e.group and e.group.leader ~= e.id then return end
  local d = cfg.dive
  if not e.diveIn then
    local every = kind == "diver" and Config.ECO.water.diveEvery or { d.min, d.max }
    e.diveIn = math.random(every[1], every[2])
  end
  e.diveIn = e.diveIn - 1
  if e.diveIn > 0 or e.moving or e.roamer or e.isFlyer or e.lured or e.react or e.engaged or e.charging then
    return
  end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if p and math.max(math.abs(p.x - e.cellX), math.abs(p.y - e.cellY)) <= d.clearRadius then
    e.diveIn = 120 -- the player is right there: later
    return
  end
  self:startDive(e)
end

--- Is this a town or city (map type 1 / 2, read once a map) with the Safe Towns option on?
--- Nothing comes at the player there (WildReactions.begin's `ctx.safe`, skyAttack).
function SpawnManager:_safeTown()
  if not Config.safeTowns(self.mod) then return false end
  if self._mapTypeOf ~= self.mapId then
    self._mapTypeOf = self.mapId
    self._mapType = EnginePatch.mapType and EnginePatch.mapType() or nil
  end
  return self._mapType == 1 or self._mapType == 2
end

-- is `species` a Ghost type (either type)? Cached per species; unknown -> false.
local ghostCache = {}
local function isGhost(species)
  local hit = ghostCache[species]
  if hit ~= nil then return hit end
  local ghost = false
  if species and EnginePatch.speciesTypes and EnginePatch.typeName then
    local ok, t1, t2 = pcall(EnginePatch.speciesTypes, species)
    if ok then
      ghost = EnginePatch.typeName(t1 or 0) == "GHOST" or (t2 ~= nil and EnginePatch.typeName(t2) == "GHOST")
    end
  end
  ghostCache[species] = ghost
  return ghost
end
SpawnManager._isGhost = isGhost

--- Per tick for a Ghost-type on land left to itself: now and then it fades out and in
--- again somewhere near (Config.GHOST_FADE), as a swimmer dives.
function SpawnManager:_ghostLife(e)
  if e.terrain == "water" or e.group or e.rider or not isGhost(e.species) then return end
  local d = Config.GHOST_FADE
  if not e.fadeIn then e.fadeIn = math.random(d.min, d.max) end
  e.fadeIn = e.fadeIn - 1
  if e.fadeIn > 0 or e.fx or e.moving or e.roamer or e.isFlyer or e.lured or e.react or e.engaged
      or e.charging or e.eco or e.runAway or e.defeated then
    return
  end
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if p and math.max(math.abs(p.x - e.cellX), math.abs(p.y - e.cellY)) <= d.clearRadius then
    e.fadeIn = 120 -- the player is right there: later
    return
  end
  self:startGhostFade(e)
end

--- `e` (a Ghost-type) fades out where it stands, stays unseen a while and fades in again a
--- few tiles away (`_stepDive`, the same steps as a swimmer's dive).
function SpawnManager:startGhostFade(e)
  e.fadeIn = nil
  e.fx = SpawnFx.new("leave", "fade", Config.GHOST_FADE.fadeTicks)
  e.fx.dive, e.fx.ghost = true, true
  self:_applyFx(e)
end

--- `e` goes under (Config.SWIM.dive): it sinks with rings and a ripple, stays down a while,
--- and surfaces a few tiles away (`_stepDive`). A whale sounding after its spout too.
function SpawnManager:startDive(e)
  e.diveIn = nil
  e.fx = SpawnFx.new("leave", "water", Config.SWIM.dive.sinkTicks)
  e.fx.dive = true
  e.rings = { age = 0 }
  if EnginePatch.startRipple then EnginePatch.startRipple(e.cellX, e.cellY) end
  if e.renderer then e.renderer.bobDy = 0 end
  self:_applyFx(e)
  -- a school / pod goes under together with its leader, and comes up beside it
  local g = e.group
  -- (one riding on it goes down on its back, mirrored by _tickRide: no dive of its own)
  if g and g.leader == e.id and not (g.escort and g.escort.place == "ride") then
    for _, mid in ipairs(g.members) do
      local m = self.entities[mid]
      if m and m ~= e and m.state == Config.STATE.AVAILABLE and not m.fx and not m.engaged and not m.react
        and not m.eco and not m.lured and m.terrain == "water" then
        if m.moving then m.moving = false m.cellX, m.cellY = m.targetX or m.cellX, m.targetY or m.cellY end
        if not m.rider then m.px, m.py = m.cellX * 16, m.cellY * 16 end
        self:_endPodLeap(m)
        self:startDive(m)
      end
    end
  end
end

--- One tick of a dive: sinking (the leave effect), under (hidden, `fx.under` ticks), then
--- up again 1..hop tiles away on open water nobody stands on (or where it went down),
--- surfacing in rings like a new arrival.
function SpawnManager:_stepDive(e)
  local fx, d = e.fx, Config.SWIM.dive
  if fx.ghost then d = Config.GHOST_FADE end
  if fx.under then
    fx.under = fx.under - 1
    if fx.under > 0 then return end
    if fx.ghost then
      -- a ghost fades in again on a free cell of its own ground the player can reach
      -- (or where it was)
      local spots = {}
      for dy = -d.hop, d.hop do
        for dx = -d.hop, d.hop do
          local x, y = e.cellX + dx, e.cellY + dy
          if (dx ~= 0 or dy ~= 0) and EnginePatch.terrainAt(x, y) == e.terrain and self:_cellFree(x, y)
            and not (self.source and self.source.canStay and not self.source:canStay(x, y, e.terrain))
            and not (EnginePatch.isWarpCell and EnginePatch.isWarpCell(x, y)) then
            spots[#spots + 1] = { x = x, y = y }
          end
        end
      end
      if #spots > 0 then
        local c = spots[math.random(1, #spots)]
        e.cellX, e.cellY, e.px, e.py = c.x, c.y, c.x * 16, c.y * 16
      end
      e.facing = ({ "up", "down", "left", "right" })[math.random(1, 4)]
      e.fx = SpawnFx.new("appear", "fade", d.fadeTicks)
      self:_applyFx(e)
      return
    end
    -- a group member comes up beside its leader, once the leader has
    local g = e.group
    local leader = g and g.leader ~= e.id and self.entities[g.leader] or nil
    if leader and leader.state ~= Config.STATE.AVAILABLE then leader = nil end
    if leader and leader.fx and leader.fx.dive then fx.under = 10 return end
    local cx, cy, hop = e.cellX, e.cellY, d.hop
    if leader then cx, cy, hop = leader.cellX, leader.cellY, 2 end
    if leader and e.rider then
      -- a rider comes up in its place in the cluster
      local slot = Config.ECO.group.slots[e.rider] or Config.ECO.group.slots[1]
      e.cellX, e.cellY = leader.cellX, leader.cellY
      e.px, e.py = leader.px + slot[1], leader.py + slot[2]
      e.facing = leader.facing
      e.swim, e.wakes = nil, nil
      e.fx = SpawnFx.new("appear", "water", (Config.SPAWN_FX or {}).appearTicks)
      e.rings = { age = 0 }
      self:_applyFx(e)
      return
    end
    local spots = {}
    for dy = -hop, hop do
      for dx = -hop, hop do
        local x, y = cx + dx, cy + dy
        if (dx ~= 0 or dy ~= 0) and EnginePatch.terrainAt(x, y) == "water"
          and (not EnginePatch.isWater or EnginePatch.isWater(x, y + 1)) and self:_cellFree(x, y) then
          spots[#spots + 1] = { x = x, y = y }
        end
      end
    end
    if #spots > 0 then
      local c = spots[math.random(1, #spots)]
      e.cellX, e.cellY, e.px, e.py = c.x, c.y, c.x * 16, c.y * 16
    end
    -- a leader up again calls its group up after it (they surface a moment later)
    if g and g.leader == e.id then
      for _, mid in ipairs(g.members) do
        local m = self.entities[mid]
        if m and m ~= e and m.fx and m.fx.dive and m.fx.under then m.fx.under = math.random(6, 24) end
      end
    end
    e.facing = ({ "up", "down", "left", "right" })[math.random(1, 4)]
    e.swim = nil
    e.wakes = nil
    e.fx = SpawnFx.new("appear", "water", (Config.SPAWN_FX or {}).appearTicks)
    e.rings = { age = 0 }
    if EnginePatch.startRipple then EnginePatch.startRipple(e.cellX, e.cellY) end
    self:_applyFx(e)
    return
  end
  local done = SpawnFx.step(fx)
  self:_applyFx(e)
  if done then fx.under = math.random(d.underMin, d.underMax) end -- stays sunk (act.sink 1)
end

--- A step just began on the water: a small ring where it set off.
function SpawnManager:_wakeOnStep(e)
  if not (e.moving and e.progress == 0 and self:_atSurface(e)) then return end
  if SpawnFx.flatHidden() then -- (panels: the game's ripple, laid flat on the water by the pipeline)
    if EnginePatch.startRipple then EnginePatch.startRipple(e.fromX, e.fromY) end
    return
  end
  e.wakes = e.wakes or {}
  if #e.wakes >= 4 then table.remove(e.wakes, 1) end
  e.wakes[#e.wakes + 1] = { x = e.fromX * 16, y = e.fromY * 16, age = 0 }
end

function SpawnManager:_ageWakes(e)
  local life = Config.SWIM.wake.life
  for i = #e.wakes, 1, -1 do
    local w = e.wakes[i]
    w.age = w.age + 1
    if w.age >= life then table.remove(e.wakes, i) end
  end
  if #e.wakes == 0 then e.wakes = nil end
end

--- How a Pokemon on this tile arrives / leaves: "water", "grass" or "fade".
function SpawnManager:_fxMode(e)
  if self.underwater then return "fade" end -- no surface to break, no grass, under the sea
  if e.terrain == "water" or (EnginePatch.isWater and EnginePatch.isWater(e.cellX, e.cellY)) then return "water" end
  if EnginePatch.isGrass and EnginePatch.isGrass(e.cellX, e.cellY) then return "grass" end
  return "fade"
end

--- Starts entity `e` arriving ("appear") or leaving ("leave"): the renderer shows the first
--- frame of it at once; grass rustles, water ripples (lib/spawn_fx.lua).
function SpawnManager:_startFx(e, kind)
  if not e then return end
  local cfg = Config.SPAWN_FX or {}
  local mode = self:_fxMode(e)
  -- (stood up in a 3D world -- Papermon, the DS games -- its blades hide a Pokemon sinking into
  -- them: it seemed to be gone at once. There it fades, and the grass still rustles.)
  local fades = mode == "grass" and (EnginePatch.isDs == true or SpawnFx.flatHidden())
  local fx = SpawnFx.new(kind, fades and "fade" or mode, kind == "leave" and cfg.leaveTicks or cfg.appearTicks)
  if mode == "grass" and EnginePatch.grassRustle then
    local sheet, frames = EnginePatch.grassRustle(e.cellX, e.cellY)
    if sheet then fx.rustle = { sheet = sheet, frames = frames } end
  elseif mode == "water" then
    e.rings = { age = 0 } -- three rings growing outward (SpawnFx.ringsActor), on their own clock
  end
  e.fx = fx
  self:_applyFx(e)
end

-- the effect's current look on the renderer (sink / alpha), or cleared when it is over
function SpawnManager:_applyFx(e)
  local r = e.renderer
  if not r then return end
  if not e.fx then
    if r.act and r.act.spawnFx then r.act = nil end
    r.alpha = nil
    return
  end
  local v = SpawnFx.visual(e.fx, self._fxVisual)
  self._fxVisual = v
  if v.sink then
    -- (its own act from last tick refilled -- cleared first, so nothing else written onto
    -- it lingers -- instead of a new one every tick)
    local a = r.act
    if a and a.spawnFx then
      for k in pairs(a) do a[k] = nil end
    else
      a = {}
    end
    a.sink, a.spawnFx = v.sink, true
    r.act = a
  end
  r.alpha = v.alpha
end

--- The splash / rustle where a Flying type touches down or lifts off: water ripples (and
--- the rings), grass rustles once.
function SpawnManager:_liftEffects(e)
  local mode = self:_fxMode(e)
  if mode == "water" then
    if EnginePatch.startRipple then EnginePatch.startRipple(e.cellX, e.cellY) end
    e.rings = { age = 0 }
  elseif mode == "grass" and EnginePatch.grassRustle then
    local sheet, frames = EnginePatch.grassRustle(e.cellX, e.cellY)
    if sheet then e.rustle = { sheet = sheet, frames = frames, age = 0 } end
  end
end

--- A Flying type arriving by air has landed on its cell: its ground look back, a
--- splash or a rustle, and from now on it is met and fought like any other. Should the
--- player have walked onto its cell meanwhile, it takes straight off again.
function SpawnManager:_touchDown(e)
  local fx = e.fx
  e.fx = nil
  local h = fx and self:_traveller(fx)
  if fx and fx.view then
    if h and h.restore then h.restore(fx.view) else SkyFlyers.restore(fx.view) end
  end
  e.groundAge = 0
  self:_liftEffects(e)
  local p = EnginePatch.playerCell and EnginePatch.playerCell()
  if p and ((p.x == e.cellX and p.y == e.cellY) or (p.moving and p.targetX == e.cellX and p.targetY == e.cellY)) then
    self:despawn(e.id, { animate = true })
  elseif e.skyAttacker then
    -- down beside the player off its perch: angry, charging (the battle on contact)
    local ctx = self:_reactContext()
    if ctx and p then WildReactions.begin(e, "chase", p.x, p.y, ctx) end
  elseif fx and fx.fishing and e.profile and e.profile.catch and not e.eco then
    -- up from its plunge with a fish in its beak (Cramorant)
    local s = EcoAir.catchState(e, self)
    if s then Eco.start(e, "catch", s) end
  end
end

--- Removes a wild Pokemon. `opts.animate`: it sinks back into the grass / water or fades
--- out first (state LEAVING: drawn, but no longer met, counted or fought), then goes.
--- Without it -- after a battle, on a map change -- it is gone at once. Its replacement
--- comes to the same patch (lib/vacancies.lua); `opts.elsewhere`: anywhere on the map.
function SpawnManager:despawn(id, opts)
  local e = self.entities[id]
  if not e then return end
  -- (one already on its way out was noted as it set off)
  if e.state ~= Config.STATE.LEAVING and not (opts and opts.elsewhere) then self:_noteVacancy(e) end
  Eco.abort(e, self)
  if opts and opts.animate and e.fx and e.fx.dive and e.fx.under then
    opts = nil -- under the water already: nothing to see leave
  end
  if opts and opts.animate and e.state == Config.STATE.AVAILABLE then
    if travelling(e) then
      -- still arriving: it turns round and leaves
      local h = self:_traveller(e.fx)
      if h then h:endFlight(e.fx) end
      if e.fx.view then
        if h and h.restore then h.restore(e.fx.view) else SkyFlyers.restore(e.fx.view) end
      end
      e.fx = nil
    end
    e.state = Config.STATE.LEAVING
    e.lured, e.react = nil, nil
    -- (`opts.fly`: a startled bird takes off even right by the player, flying away from them)
    if self.underwater and self.water and self.water:canSwim(e) and not e.engaged then
      -- under the sea a fish fades back to a shadow and swims off
      e.fx = self.water:planDeparture(e)
    elseif self.sky and self.sky:canFly(e) and not e.engaged
      and (opts.fly or self.sky:clearOfPlayer(e.cellX, e.cellY)) then
      -- a Flying type takes off from its cell and flies away
      self:_liftEffects(e)
      e.fx = self.sky:planDeparture(e)
    else
      self:_startFx(e, "leave")
    end
    -- (a flock flies off after its leader)
    self:_leaveGroup(e, travelling(e) and e.fx.kind == "leave" and e.fx.mode == "swoop" and e.fx or nil)
    return
  end
  self:_leaveGroup(e)
  if travelling(e) then
    local h = self:_traveller(e.fx)
    if h then h:endFlight(e.fx) end
  end
  self.entities[id] = nil
  for i = #self.order, 1, -1 do
    if self.order[i] == id then
      table.remove(self.order, i)
      break
    end
  end
end

--- Re-points every live entity's renderer at the current Sprite Style
--- option without respawning anything -- a mid-game style switch takes
--- effect on the very next frame. Each renderer is rebuilt through
--- RendererFactory (the PMDCollab style is a different renderer class, so a
--- switch to or from it can't be a field flip), keeping the entity's
--- species, shininess, terrain art and silhouette. Rebuilding is cheap: the
--- image and quad caches are keyed by path, not by renderer.
function SpawnManager:refreshSpriteStyle()
  local style = Config.spriteStyle(self.mod)
  for _, e in pairs(self.entities) do
    if e.renderer then
      local presentation = (e.terrain == "water" and not self.underwater) and SpriteSource.DEFAULT_WATER_PRESENTATION
        or SpriteSource.PRESENTATION_LAND
      local fresh = RendererFactory.new(self.mod, e.dex, e.shiny, style, presentation)
      fresh.silhouette = e.renderer.silhouette
      fresh.species, fresh.form = e.species, e.form
      if fresh.isPmd then
        fresh.clock = math.random(0, 239)
        fresh.idleSpeed = Config.PMD_WILD_IDLE_SPEED
      end
      e.renderer = fresh
    end
  end
end

function SpawnManager:count()
  local n = 0
  for _ in pairs(self.entities) do n = n + 1 end
  return n
end

return SpawnManager
