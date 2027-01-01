-- Run: lua tests/spawn_manager_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path

local failures = 0
local function check(cond, msg)
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  else
    print("ok  " .. tostring(msg))
  end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

math.randomseed(42)

local fakeEngine = {}
local modules = {}
local optionStore = { enabled = true }
local mod = {
  id = "wilds_of_hoenn",
  options = { get = function(_, k) return optionStore[k] end },
  read = function(_, rel)
    local f = io.open(rel, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
  end,
}
local V = { path = ".", mod = mod }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  if name == "engine_patch" then
    modules[name] = fakeEngine
    return fakeEngine
  end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

-- ------- fake engine: a 6x1 land strip, Treecko (national 252, internal
-- species id 999 to prove the national-dex conversion actually runs)
local tables = { ROUTE_1 = { land = { rate = 10, slots = {} } } }
fakeEngine.isSweetScentFacility = function() return false end
fakeEngine.safariActive = function() return false end
fakeEngine.ensureEncountersLoaded = function() return true end
fakeEngine.tableFor = function(mapId) return tables[mapId] end
fakeEngine.mapBounds = function() return 6, 1 end
fakeEngine.terrainAt = function(_x, _y) return "land" end
fakeEngine.canEnter = function() return true end
fakeEngine.isWater = function() return false end
fakeEngine.isGrass = function() return false end
fakeEngine.grassSheet = function() return nil end
fakeEngine.repelAllows = function() return true end
fakeEngine.trainerIds = function() return { otId = 1, otSecretId = 2 } end
fakeEngine.isShiny = function() return false end
fakeEngine.genderOf = function() return 0 end
fakeEngine.isCaught = function() return false end
fakeEngine.nationalFor = function(speciesId) if speciesId == 999 then return 252 end return nil end
fakeEngine.rollSweetScent = function(_mapId, terrain)
  return { species = 999, level = 5, personality = 123, terrainRolled = terrain }
end

local SpawnManager = V.require("spawn_manager")
-- these tests are about the Walk <-> Idle switch itself: no grace period (see the linger tests in pmd_renderer_unit_test.lua)
V.require("config").PMD_WALK_LINGER = 0

-- ------- targetCount: the density curve (Normal unless a Spawn Amount row is given)
eq(SpawnManager._targetCount(0), 0, "0 eligible cells -> 0 target")
eq(SpawnManager._targetCount(1), 1, "a handful of cells -> the floor (1)")
eq(SpawnManager._targetCount(1000), 8, "a huge area is capped at MAX_VISIBLE (8)")
do
  local C = V.require("config")
  local L, N, H = C.SPAWN_AMOUNT.low, C.SPAWN_AMOUNT.normal, C.SPAWN_AMOUNT.high
  -- Normal is exactly the curve before the option existed: 1 + one per 20 tiles, at most 8
  for _, n in ipairs({ 1, 19, 20, 39, 40, 99, 140, 141, 1000 }) do
    local old = math.min(8, math.max(1, 1 + math.floor(n / 20)))
    eq(SpawnManager._targetCount(n, N), old, "Normal = the old curve at " .. n .. " tiles")
  end
  eq(SpawnManager._targetCount(0, H), 0, "High: no tiles -> none")
  for _, n in ipairs({ 1, 20, 60, 100, 1000 }) do
    local l, m, h = SpawnManager._targetCount(n, L), SpawnManager._targetCount(n, N), SpawnManager._targetCount(n, H)
    check(l <= m and m <= h, ("Low <= Normal <= High at %d tiles (%d, %d, %d)"):format(n, l, m, h))
  end
  eq(SpawnManager._targetCount(1000, L), 4, "Low caps at 4")
  eq(SpawnManager._targetCount(1000, H), 12, "High caps at 12")
  eq(SpawnManager._targetCount(100, L), 3, "Low: 100 tiles -> 3 (Normal 6)")
  eq(SpawnManager._targetCount(100, H), 9, "High: 100 tiles -> 9 (Normal 6)")
  local _, name = C.spawnAmount({ options = { get = function() return "bogus" end } })
  eq(name, "normal", "an unknown saved value reads as Normal")
end

-- ------- Spawn Amount in play: High fills more, lowering trims the extras at once
do
  local realBounds = fakeEngine.mapBounds
  fakeEngine.mapBounds = function() return 40, 5 end -- 200 land tiles
  optionStore.spawn_amount = "high"
  local smA = SpawnManager.new(mod)
  smA:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  eq(smA:count(), 12, "High on 200 tiles: 12 out")
  optionStore.spawn_amount = "low"
  smA:trimToAmount()
  local leaving = 0
  for _, e in pairs(smA.entities) do if e.state == "leaving" then leaving = leaving + 1 end end
  eq(leaving, 8, "lowered to Low: the 8 extra start leaving at once")
  eq(smA:_activeCountFor("land"), 4, "...and no longer count")
  for _ = 1, V.require("config").SPAWN_FX.leaveTicks + 1 do smA:tick(smA.game) end
  eq(smA:count(), 4, "once they have left: 4, and refill keeps it there")
  optionStore.spawn_amount = "normal"
  smA:tick(smA.game)
  eq(smA:count(), 8, "raised to Normal: refill tops up to 8")
  optionStore.spawn_amount = nil
  fakeEngine.mapBounds = realBounds
end

-- ------- special spawns (lib/eco_profile.lua social): now and then a pack comes clustered on
-- its leader's tile, as ONE Pokemon
do
  local EcoProfile = V.require("eco_profile")
  local Config = V.require("config")
  local realOf, realBounds, realChance = EcoProfile.of, fakeEngine.mapBounds, Config.ECO.group.chance
  fakeEngine.mapBounds = function() return 40, 5 end -- 200 land tiles: Normal wants 8
  EcoProfile.of = function() return { social = "pack", group = { 3, 3 }, diet = "predator", temper = "territorial",
    water = "swimmer", activity = "any" } end
  Config.ECO.group.chance = 100
  local realShiny = fakeEngine.isShiny
  fakeEngine.isShiny = function() return true end -- (every roll shiny: only leaders may be)
  local sm = SpawnManager.new(mod)
  sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  fakeEngine.isShiny = realShiny
  local shinyLeaders, shinyRiders = 0, 0
  for _, e in pairs(sm.entities) do
    if e.shiny then if e.rider then shinyRiders = shinyRiders + 1 else shinyLeaders = shinyLeaders + 1 end end
  end
  check(shinyLeaders > 0, "a group's leader rolls shiny as usual (" .. shinyLeaders .. ")")
  eq(shinyRiders, 0, "...its members never: they can never be battled")
  local leaders, riders, sameTile = 0, 0, true
  for _, e in pairs(sm.entities) do
    if e.group then
      if e.group.leader == e.id then leaders = leaders + 1 else
        riders = riders + 1
        local l = sm.entities[e.group.leader]
        if not (e.rider and e.cellX == l.cellX and e.cellY == l.cellY and e.species == l.species) then sameTile = false end
      end
    end
  end
  eq(sm:_activeCountFor("land"), 8, "special spawns: the Spawn Amount counts 8 Pokemon")
  eq(leaders, 8, "...8 groups")
  eq(riders, 16, "...each with 2 riders")
  check(sameTile, "...riders are the leader's species, on the leader's own tile")
  local g
  for _, e in pairs(sm.entities) do if e.group and e.group.leader == e.id then g = e.group break end end
  local leader = sm.entities[g.leader]
  eq(sm:entityAt(leader.cellX, leader.cellY), leader, "touching the tile meets the leader")
  local riderIn = false
  for _, t in ipairs(sm:fightTargets()) do if t.rider then riderIn = true end end
  check(not riderIn, "riders are never the Battler's targets")
  -- the leader moves: its riders keep their places round it, drawn offset, on its tile
  leader.fx = nil
  for _, mid in ipairs(g.members) do local m = sm.entities[mid] if m then m.fx = nil end end
  leader.cellX, leader.px = leader.cellX + 1, leader.px + 16
  local mates = {}
  for _, mid in ipairs(g.members) do if mid ~= leader.id then mates[#mates + 1] = sm.entities[mid] end end
  for _ = 1, 30 do for _, m in ipairs(mates) do sm:_tickRider(m) end end
  local placedOk = true
  local vc = Config.ECO.group.vary
  for _, m in ipairs(mates) do
    local slot = Config.ECO.group.slots[m.rider]
    if m.cellX ~= leader.cellX or math.abs(m.px - (leader.px + slot[1])) > vc.jitter + vc.mill.px then placedOk = false end
  end
  check(placedOk, "riders follow their leader to its new tile, in their places round it")
  -- each member its own: follow speed, Idle pace, Idle starting point
  local a, b = mates[1].vary, mates[2].vary
  check(a and b and (a.catchUp ~= b.catchUp or a.idleMul ~= b.idleMul or a.phase ~= b.phase),
    "pack members each follow and idle at their own pace")
  -- the leader rears up: who joins in, when, how fast
  local function fakeR()
    local r = { isPmd = true, info = { idle = {}, rearup = {}, eat = {}, hop = {},
      sit = { facing = "up", durations = { 8, 8, 8 } } } }
    function r:advanceAs(anim, speed) self.anim, self.speed = anim, speed end
    return r
  end
  for _, m in ipairs(mates) do m.renderer, m.vary = fakeR(), nil end
  leader.moving = false
  local realJoin = vc.join.pack
  vc.join.pack = 100
  leader.eco = { kind = "pose", groupAnim = "rearup" }
  sm.ticks = 1000
  local started = {}
  for t = 1, vc.joinLag[2] + 2 do
    sm.ticks = sm.ticks + 1
    for i, m in ipairs(mates) do
      sm:_tickRider(m)
      if m.riderAnim and m.renderer.anim == "rearup" and not started[i] then started[i] = t end
    end
  end
  check(started[1] and started[2], "all joining: every member rears up with its leader, after its own lag")
  local sp = mates[1].renderer.speed
  check(sp >= vc.poseSpeed[1] and sp <= vc.poseSpeed[2], "...at its own speed (" .. sp .. ")")
  vc.join.pack = 0
  leader.eco = { kind = "pose", groupAnim = "rearup" } -- a new howl, nobody joins
  for _ = 1, vc.joinLag[2] + 2 do
    sm.ticks = sm.ticks + 1
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  check(not mates[1].riderAnim and not mates[2].riderAnim, "a member that does not join just looks about")
  vc.join.pack = realJoin
  -- the leader sits down (a back view): the members sit with it, then get up when it does
  vc.join.pack = 100
  leader.eco = { kind = "pose", groupAnim = "sit" }
  for _ = 1, vc.joinLag[2] + 2 do
    sm.ticks = sm.ticks + 1
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  check(mates[1].renderer.anim == "sit" and mates[1].facing == "up", "sitting with the leader, back to the camera")
  leader.eco.unwinding = true
  sm.ticks = sm.ticks + 1
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  check(mates[1].renderer.speed < 0, "...and getting up when it does (the pose played back)")
  vc.join.pack = realJoin
  leader.eco = nil
  -- the leader standing: now and then a member does its own thing
  leader.eco = nil
  for _, m in ipairs(mates) do m.vary.asideAt = sm.ticks + 1 end
  sm.ticks = sm.ticks + 1
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  local own = 0
  for _, m in ipairs(mates) do
    local a = m.renderer.anim
    if m.riderAnim and (a == "eat" or a == "hop" or a == "sit") then own = own + 1 end
    if a == "sit" then check(m.facing == "up", "...one sitting down turns its back to the camera") end
  end
  eq(own, 2, "the leader standing: a member eats, hops or sits on its own")
  leader.moving = true
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  check(not mates[1].riderAnim and not mates[1].vary.aside, "...and stops when the pack moves off")
  -- on the move the whole pack faces the leader's way, even one catching up from below
  leader.facing = "left"
  mates[1].py, mates[2].px = leader.py + 40, leader.px + 40
  for _, m in ipairs(mates) do m.vary.face = "up" end
  sm.ticks = sm.ticks + 1
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  check(mates[1].facing == "left" and mates[2].facing == "left", "the pack moving: all face the leader's way")
  leader.moving = nil
  for _ = 1, 10 do
    sm.ticks = sm.ticks + 1
    for _, m in ipairs(mates) do m.vary.asideAt = sm.ticks sm:_tickRider(m) end
  end
  check(mates[1].facing == "left" and mates[2].facing == "left" and not mates[1].riderAnim and not mates[2].riderAnim,
    "...still, while the others catch up: no looking about, no poses of their own")
  for _ = 1, Config.ECO.group.moveSettle + 30 do
    sm.ticks = sm.ticks + 1
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  for _, m in ipairs(mates) do m.vary.face, m.vary.lookAt = "down", math.huge end
  sm.ticks = sm.ticks + 1
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  check(not mates[1].vary.onMove and mates[1].facing == "down", "...settled: each looks its own way again")
  for _, m in ipairs(mates) do m.vary.aside, m.riderAnim = nil, nil end
  -- the leader charges the player: the pack charges with it
  leader.react = { mode = "chase", t = 0 }
  for _, m in ipairs(mates) do sm:_tickRider(m) end
  check(mates[1].riderAnim and mates[1].renderer.anim == "attack" and mates[2].renderer.anim == "attack",
    "the leader charging: its pack charges with it")
  leader.react = nil
  -- the leader asleep (lib/eco_sleep.lua): the whole group sleeps, even ones that never join in
  vc.join.pack = 0
  leader.eco = { kind = "sleep", sleeping = true, groupAnim = "sleep", anim = "sleep", zzz = 0 }
  for _, m in ipairs(mates) do m.renderer.info.sleep = {} end
  for _ = 1, vc.joinLag[2] + 2 do
    sm.ticks = sm.ticks + 1
    leader.eco.zzz = leader.eco.zzz + 1
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  check(mates[1].renderer.anim == "sleep" and mates[2].renderer.anim == "sleep", "the leader asleep: its group sleeps with it")
  leader.eco.zzz = 60
  local zActors = {}
  sm:collectActors(zActors)
  local zz = 0
  for _, act in ipairs(zActors) do
    if act.kind == "ow_zzz" and (act.i == 99000 + mates[1].id or act.i == 99000 + mates[2].id) then zz = zz + 1 end
  end
  eq(zz, 2, "...z's over each of them")
  -- asleep they lie still: no shifting about, no buzzing, no turning, in a pack or a swarm
  for _, m in ipairs(mates) do function m.renderer:holdIdle() self.anim = "hold" end end
  local realSocial = g.social
  for _, social in ipairs({ "pack", "swarm" }) do
    g.social = social
    for _ = 1, 60 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m) end end
    local still, asleep = true, true
    local at = {}
    for i, m in ipairs(mates) do at[i] = { m.px, m.py, m.facing } end
    for _ = 1, 1600 do
      sm.ticks = sm.ticks + 1
      for i, m in ipairs(mates) do
        sm:_tickRider(m)
        if m.px ~= at[i][1] or m.py ~= at[i][2] or m.facing ~= at[i][3] or m.riderMoving then still = false end
        if m.renderer.anim ~= "sleep" then asleep = false end
      end
    end
    check(still, "a sleeping " .. social .. "'s members never move or turn")
    check(asleep, "...and sleep all the while")
  end
  g.social = realSocial
  -- one off its place walks there before it lies down
  mates[1].px = leader.px + 60
  sm.ticks = sm.ticks + 1
  sm:_tickRider(mates[1])
  check(mates[1].riderMoving and not mates[1].riderAnim, "one off its place walks back, not sliding asleep")
  for _ = 1, 80 do sm.ticks = sm.ticks + 1 sm:_tickRider(mates[1]) end
  eq(mates[1].renderer.anim, "sleep", "...then lies down")
  -- the leader waking: a member sleeps on for its lag, then wakes, never on its feet between
  for _, m in ipairs(mates) do m.renderer.info.wake = {} end
  leader.eco.waking, leader.eco.groupAnim = true, "wake"
  local seen, woke = true, 0
  for _ = 1, vc.joinLag[2] do
    sm.ticks = sm.ticks + 1
    for _, m in ipairs(mates) do
      sm:_tickRider(m)
      if not m.riderAnim or (m.renderer.anim ~= "sleep" and m.renderer.anim ~= "wake") then seen = false end
    end
  end
  for _, m in ipairs(mates) do if m.renderer.anim == "wake" then woke = woke + 1 end end
  check(seen and woke == 2, "the leader waking: each sleeps on, then wakes")
  -- a leader / member with no sleeping art: lying still on Idle's first frame
  leader.eco = { kind = "sleep", sleeping = true, zzz = 0 }
  for _, m in ipairs(mates) do m.renderer.info.sleep = nil end
  for _ = 1, vc.joinLag[2] + 2 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m) end end
  check(mates[1].renderer.anim == "hold" and mates[1].riderAnim, "no sleeping art: its group lies still too")
  vc.join.pack = realJoin
  -- the leader burrows (lib/eco_burrow.lua): its group goes down and up with it, a moment late
  leader.eco = nil
  for _, m in ipairs(mates) do sm:_tickRider(m) m.vary.reactLag = 4 end
  local bs = { kind = "burrow", burrowing = true, sinkTicks = 10, t = 0 }
  leader.eco = bs
  for t = 1, 12 do
    sm.ticks, bs.t = sm.ticks + 1, t
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  local sk = mates[1].renderer.act and mates[1].renderer.act.sink or 0
  check(sk > 0 and sk < 1, "the leader gone under: its group goes down after it (" .. sk .. ")")
  leader.cellX, leader.px = leader.cellX + 2, leader.px + 32 -- it comes up two tiles on
  for t = 13, 30 do
    sm.ticks, bs.t = sm.ticks + 1, t
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  eq(mates[1].renderer.act and mates[1].renderer.act.sink, 1, "...under with it")
  eq(mates[1].cellX, leader.cellX, "...over to its new place")
  bs.riseAt = 30
  for t = 31, 50 do
    sm.ticks, bs.t = sm.ticks + 1, t
    if t > 40 then leader.eco = nil end
    for _, m in ipairs(mates) do sm:_tickRider(m) end
  end
  eq(mates[1].renderer.act, nil, "...and up again beside it")
  -- the leader battled (gone): the riders scatter
  sm:despawn(leader.id)
  local scattering = 0
  for _, m in ipairs(mates) do if m.runAway and not m.rider and not m.group then scattering = scattering + 1 end end
  eq(scattering, 2, "the leader gone: its riders scatter")
  -- a SKITTISH group startled by the player: the others scurry off, the leader stays
  do
    local l2
    for _, e in pairs(sm.entities) do
      if e.group and e.group.leader == e.id and #e.group.members == 3 then l2 = e break end
    end
    local g2 = l2.group
    local others = {}
    for _, mid in ipairs(g2.members) do
      local m = sm.entities[mid]
      if mid ~= l2.id then m.fx, m.state = nil, Config.STATE.AVAILABLE others[#others + 1] = m end
    end
    eq(sm:scatterStartled(l2), 0, "a territorial pack startled: it stays together")
    l2.profile.temper = "skittish"
    others[2].shiny = true
    eq(sm:scatterStartled(l2), 1, "a skittish one: the others scurry off")
    local m1 = others[1]
    check(m1.runAway and m1.runAway.phase == "run" and m1.runAway.frames == Config.ECO.group.startled.frames
      and not m1.group and not m1.rider, "...each on its own, running, out of the group")
    check(l2.group == g2 and #g2.members == 2 and others[2].group == g2 and others[2].rider,
      "...the leader stays, and a shiny member with it")
    others[2].shiny = nil
    eq(sm:scatterStartled(l2), 1, "...without one, every other one runs")
    check(l2.group == nil, "...and the leader is left alone")
    -- the run: its lag, then steps away, then gone
    m1.runAway.wait = 2
    check(not sm:_tickRunAway(m1) and m1.runAway.wait == 1, "...after its own lag")
  end
  -- Wild Reacts off: no special spawns
  optionStore.wild_reacts = false
  local off = SpawnManager.new(mod)
  off:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local any = false
  for _, e in pairs(off.entities) do if e.group then any = true end end
  check(not any and off:count() == 8, "Wild Reacts off: no groups, 8 single Pokemon as before")
  optionStore.wild_reacts = nil
  -- the usual chance: most spawns of a pack species come alone
  Config.ECO.group.chance = realChance
  local groups, total = 0, 0
  for _ = 1, 10 do
    local s2 = SpawnManager.new(mod)
    s2:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
    for _, e in pairs(s2.entities) do
      if not e.rider then total = total + 1 if e.group then groups = groups + 1 end end
    end
  end
  check(groups > 0 and groups < total / 2, ("about 1 in 4 come as a group (%d of %d)"):format(groups, total))
  EcoProfile.of, fakeEngine.mapBounds = realOf, realBounds
end

-- ------- onMapEntered places visible wild Pokemon, converted to national dex
local sm = SpawnManager.new(mod)
sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
check(sm:count() > 0, "onMapEntered places at least one wild Pokemon")
local sampleId
for id, e in pairs(sm.entities) do
  sampleId = sampleId or id
  eq(e.dex, 252, "every entity's dex is the NATIONAL number, not the internal species id")
  eq(e.species, 999, "entity keeps the engine-internal species id for battle_trigger")
  eq(e.terrain, "land", "entity terrain matches the map (land-only in this fixture)")
  check(e.state == "available", "entity starts in the available state")
end

-- ------- floating/flying species flap while idle; ground species stay on
-- stand; a moving floater uses the walk pose
local SSrc = V.require("sprite_source")
local realIsFloater = SSrc.isFloater
SSrc.isFloater = function() return true end
local smF = SpawnManager.new(mod)
smF:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local fe
for _, e in pairs(smF.entities) do fe = e break end
check(fe and fe.floater == true, "a floater species is flagged at spawn")
fe.behavior, fe.moving = "idle", false
fe.ticksUntilAction = 1e9
local poses = {}
for _ = 1, 100 do
  smF:tick(smF.game)
  local a = {}
  smF:collectActors(a)
  for _, actor in ipairs(a) do if actor.i == fe.id then poses[actor.walkPhase] = true end end
end
check(poses.walkA and poses.walkB and poses.stand, "an idle floater cycles walkA/stand/walkB")
fe.moving, fe.stepParity = true, true
local am = {}
smF:collectActors(am)
for _, actor in ipairs(am) do if actor.i == fe.id then eq(actor.walkPhase, "walkA", "a moving floater uses the walk pose") end end
SSrc.isFloater = function() return false end
local smG = SpawnManager.new(mod)
smG:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local ge
for _, e in pairs(smG.entities) do ge = e break end
ge.behavior, ge.moving, ge.ticksUntilAction = "idle", false, 1e9
for _ = 1, 50 do smG:tick(smG.game) end
local ag = {}
smG:collectActors(ag)
for _, actor in ipairs(ag) do if actor.i == ge.id then eq(actor.walkPhase, "stand", "a ground species stays on stand") end end
SSrc.isFloater = realIsFloater

-- ------- _cellFree keeps spawns off the player's cell and the cell they are
-- stepping into
fakeEngine.playerCell = function() return { x = 2, y = 0, moving = true, targetX = 3, targetY = 0 } end
local smP = SpawnManager.new(mod)
check(not smP:_cellFree(2, 0), "no spawn on the cell the player stands on")
check(not smP:_cellFree(3, 0), "no spawn on the cell the player is stepping into")
check(smP:_cellFree(4, 0), "other cells stay free")
fakeEngine.playerCell = nil

-- ------- enabled=false spawns nothing
optionStore.enabled = false
local smOff = SpawnManager.new(mod)
smOff:onMapEntered("ROUTE_1", {})
eq(smOff:count(), 0, "Show Wild Mons off -> no spawns")
optionStore.enabled = true
-- turned off on a map that was filled: cleared, and the tick never fills it again
do
  local smMid = SpawnManager.new(mod)
  smMid:onMapEntered("ROUTE_1", {})
  check(smMid:count() > 0, "Show Wild Mons on: the map fills")
  optionStore.enabled = false
  smMid:onMapExited()
  for _ = 1, 30 do smMid:tick({}) end
  eq(smMid:count(), 0, "...turned off mid-map: gone and not refilled from the cells still loaded")
  smMid:onMapEntered("ROUTE_1", {})
  for _ = 1, 30 do smMid:tick({}) end
  eq(smMid:count(), 0, "...nor on the next map")
  optionStore.enabled = true
end

-- ------- a species the engine can't convert to a national dex is skipped,
-- not spawned with a broken sprite lookup
fakeEngine.rollSweetScent = function() return { species = 111222, level = 5, personality = 1 } end
local smBad = SpawnManager.new(mod)
smBad:onMapEntered("ROUTE_1", {})
eq(smBad:count(), 0, "an unconvertible species id never gets spawned")
fakeEngine.rollSweetScent = function(_mapId, terrain)
  return { species = 999, level = 5, personality = 123, terrainRolled = terrain }
end

-- ------- entityAt / blocksCell
sm = SpawnManager.new(mod)
sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local anyId, anyEntity
for id, e in pairs(sm.entities) do anyId, anyEntity = id, e break end
check(sm:entityAt(anyEntity.cellX, anyEntity.cellY) ~= nil, "entityAt finds the live entity on its cell")
check(sm:blocksCell(anyEntity.cellX, anyEntity.cellY), "blocksCell is true on an occupied cell")
check(not sm:blocksCell(-50, -50), "blocksCell is false off-map")

-- ------- the occupancy sets answer exactly what occupiedBy / entityAt answer, per cell
do
  local CP = V.require("cell_path")
  -- one stepping, one reserving a leap landing, one hidden under the water
  local mover, leaper, under
  for _, e in pairs(sm.entities) do
    if not mover then mover = e elseif not leaper then leaper = e elseif not under then under = e end
  end
  mover.moving, mover.targetX, mover.targetY = true, mover.cellX + 1, mover.cellY
  if leaper then leaper.eco = { rx = leaper.cellX, ry = leaper.cellY - 1 } end
  if under then under.fx = { under = true } end
  local xs, ys = {}, {}
  for _, e in pairs(sm.entities) do
    for dx = -2, 2 do for dy = -2, 2 do xs[#xs + 1] = e.cellX + dx; ys[#ys + 1] = e.cellY + dy end end
  end
  local same = true
  for _, me in ipairs({ mover, leaper or mover }) do
    local set = sm:occupiedSet(me)
    for i = 1, #xs do
      if (set[CP.key(xs[i], ys[i])] == true) ~= (sm:occupiedBy(xs[i], ys[i], me) ~= nil) then same = false end
    end
  end
  check(same, "occupiedSet(me) matches occupiedBy(x, y, me) on every cell")
  local bset = sm:blockingSet()
  same = true
  for i = 1, #xs do
    if (bset[CP.key(xs[i], ys[i])] == true) ~= sm:blocksCell(xs[i], ys[i]) then same = false end
  end
  check(same, "blockingSet matches blocksCell on every cell")
  check(sm:occupiedSet(mover) == sm:occupiedSet(mover), "the set is one reused table")
  mover.moving, mover.targetX, mover.targetY = nil, nil, nil
  if leaper then leaper.eco = nil end
  if under then under.fx = nil end
end

-- ------- markEncounterStarting removes it from entityAt (mid-battle mons
-- are not a collision target or a second trigger)
sm:markEncounterStarting(anyId)
check(sm:entityAt(anyEntity.cellX, anyEntity.cellY) == nil, "entityAt ignores an entity mid-battle")

-- ------- despawn removes it from both entities and order
sm:despawn(anyId)
check(sm.entities[anyId] == nil, "despawn removes the entity")
local stillInOrder = false
for _, id in ipairs(sm.order) do if id == anyId then stillInOrder = true end end
check(not stillInOrder, "despawn removes the id from draw order too")

-- ------- onMapExited clears everything
sm = SpawnManager.new(mod)
sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
check(sm:count() > 0, "sanity: something is spawned before exit")
sm:onMapExited()
eq(sm:count(), 0, "onMapExited clears all entities")
eq(#sm.order, 0, "onMapExited clears draw order")

-- ------- collectActors appends one actor per live entity with the shape
-- engine_patch's collectActors wrap expects
sm = SpawnManager.new(mod)
sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local actors = {}
sm:collectActors(actors)
eq(#actors, sm:count(), "one actor per live entity")
for _, a in ipairs(actors) do
  eq(a.kind, "wild_mon", "actor kind is wild_mon")
  check(type(a.x) == "number" and type(a.y) == "number", "actor has world pixel coords")
  check(a.renderer ~= nil, "actor carries a renderer")
  check(a.elevation ~= nil, "actor has an elevation for applyDrawOrder")
end

-- ------- the lead's ability: Illuminate one more wild Pokemon a terrain, Stench one fewer
do
  local smA = SpawnManager.new(mod)
  local realLead, realAb = fakeEngine.leadPartyMon, fakeEngine.abilityName
  local ab = nil
  fakeEngine.leadPartyMon = function() return { level = 10, species = 1 } end
  fakeEngine.abilityName = function() return ab end
  local row = { min = 2, max = 6, tilesPer = 10 }
  local function want(a) ab = a smA._abDeltaAt = nil return smA:_wantFor(30, row) end
  eq(want(nil), 5, "no ability: the Spawn Amount's own count")
  eq(want("ILLUMINATE"), 6, "Illuminate: one more")
  eq(want("ARENA_TRAP"), 6, "Arena Trap: one more")
  eq(want("STENCH"), 4, "Stench: one fewer")
  eq(want("WHITE_SMOKE"), 4, "White Smoke: one fewer")
  ab = "STENCH" smA._abDeltaAt = nil
  eq(smA:_wantFor(1, { min = 1, max = 1, tilesPer = 99 }), 1, "...never below 1")
  eq(smA:_wantFor(0, row), 0, "no eligible tiles: none at all")
  fakeEngine.leadPartyMon, fakeEngine.abilityName = realLead, realAb
end

-- ------- Frisk: a glint over the ones holding an item, only with a Frisk partner out
do
  local C = V.require("config")
  local held, plain
  for _, id in ipairs(sm.order) do
    local e = sm.entities[id]
    if not held then held = e elseif not plain then plain = e end
  end
  if held and not plain then -- (a second one beside it: a copy on the next cell)
    local id = held.id + 1000
    plain = {}
    for k, v in pairs(held) do plain[k] = v end
    plain.id, plain.cellX, plain.px = id, held.cellX + 1, held.px + 16
    plain.renderer = setmetatable({}, { __index = held.renderer })
    sm.entities[id] = plain
    sm.order[#sm.order + 1] = id
  end
  check(held and plain, "staged: two wild Pokemon for Frisk")
  if held and plain then
    held.heldItem, plain.heldItem = 139, nil
    held.fx, plain.fx = nil, nil
    local function glints(ability)
      sm.partnerAbility = ability
      local over = {}
      for t = 0, C.FRISK.every - 1 do
        sm.ticks = t
        local list = {}
        sm:collectActors(list)
        for _, a in ipairs(list) do
          if a.kind == "ow_forage_sparkle" then over[a.i] = true end
        end
      end
      return over
    end
    local seen = glints("FRISK")
    check(seen[90900 + held.id], "Frisk: the one holding an item glints")
    check(not seen[90900 + plain.id], "Frisk: one holding nothing does not")
    check(next(glints("PICKUP")) == nil, "another ability (or none): no glints")
    sm.partnerAbility = nil
  end
end

-- ------- refill respects _cellFree: a fully-occupied strip refuses new spawns
tables.TINY = { land = { rate = 10, slots = {} } }
fakeEngine.mapBounds = function() return 1, 1 end
fakeEngine.terrainAt = function() return "land" end
local smTiny = SpawnManager.new(mod)
smTiny:onMapEntered("TINY", { world = { player = { cellX = -1, cellY = -1 } } })
eq(smTiny:count(), 1, "a 1x1 eligible area holds exactly one wild Pokemon")
smTiny:refill("land") -- should not error or duplicate on the same cell
eq(smTiny:count(), 1, "refill never double-occupies the only cell")
fakeEngine.mapBounds = function() return 6, 1 end -- restore for safety

-- ------- collectActors also appends the "sinking into grass" overlay
-- (lib/grass_cover.lua) for an entity whose cell is grass and whose feet
-- land in the tuft's draw band -- not just the entity's own actor.
fakeEngine.isGrass = function() return true end
fakeEngine.grassSheet = function() return { image = "fake_image", quadsFront = { [4] = "fake_quad" } } end
local smGrass = SpawnManager.new(mod)
smGrass:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local grassActors = {}
smGrass:collectActors(grassActors)
local wildMonActors, grassOverlayActors = 0, 0
for _, a in ipairs(grassActors) do
  if a.kind == "wild_mon" then wildMonActors = wildMonActors + 1 end
  if a.kind == "field_effect_wild_grass" then grassOverlayActors = grassOverlayActors + 1 end
end
eq(wildMonActors, smGrass:count(), "collectActors still appends one wild_mon actor per entity")
eq(grassOverlayActors, smGrass:count(), "collectActors also appends one grass overlay per entity standing in grass")
fakeEngine.isGrass = function() return false end
fakeEngine.grassSheet = function() return nil end

-- ------- a fled Pokemon disappearing at the end of its run: into grass, or a cave's dark
do
  local sm = SpawnManager.new(mod)
  sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local e = sm.entities[sm.order[1]]
  local realGrass, realType = fakeEngine.isGrass, fakeEngine.mapType
  fakeEngine.mapType = function() return 3 end
  fakeEngine.isGrass = function() return false end
  eq(sm:fleeVanish(e), false, "on a path out in the open it stays")
  e.isFlyer = true
  fakeEngine.isGrass = function() return true end
  eq(sm:fleeVanish(e), false, "a bird never does (it flies off instead)")
  e.isFlyer = nil
  e.terrain = "water"
  eq(sm:fleeVanish(e), false, "nor a swimmer")
  e.terrain = "land"
  eq(sm:fleeVanish(e), true, "in grass it shrinks into it")
  eq(e.state, V.require("config").STATE.LEAVING, "...leaving the animated way (its tile's fx)")
  local e2 = sm.entities[sm.order[2]]
  if e2 then
    fakeEngine.isGrass = function() return false end
    fakeEngine.mapType = function() return 4 end
    eq(sm:fleeVanish(e2), true, "in a cave it fades out")
  end
  fakeEngine.isGrass, fakeEngine.mapType = realGrass, realType
end

-- ------- Sprite Style: threaded into each entity's renderer at spawn
-- time, and a live option change re-points every live entity without
-- despawning anything
-- a view of the mod with no PMD art (hermetic: a dev checkout may have a real bake on disk)
local function withoutPmd(base)
  return setmetatable({
    read = function(self, rel)
      if type(rel) == "string" and rel:find("assets/pmd/", 1, true) then return nil end
      return base.read(self, rel)
    end,
  }, { __index = base })
end
optionStore.sprite_style = "pokemmo"
local smStyle = SpawnManager.new(withoutPmd(mod))
smStyle:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local anyStyleEntity
for _, e in pairs(smStyle.entities) do anyStyleEntity = e break end
eq(anyStyleEntity.renderer.style, "pokemmo", "a new spawn uses the current Sprite Style")

-- a saved style that no longer exists ("followers" was Kanto-only) falls back
-- to the default and rebuilds cleanly -- here PMD has no art in this fake mod,
-- so the HGSS / PokeMMO renderer is what draws
optionStore.sprite_style = "followers"
smStyle:refreshSpriteStyle()
eq(anyStyleEntity.renderer.style, "pokemmo",
  "refreshSpriteStyle rebuilds an already-spawned entity's renderer on a stale style")
eq(smStyle:count(), 1, "refreshSpriteStyle never despawns anything")
optionStore.sprite_style = "pokemmo" -- restore for safety

-- ------- PMDCollab style: renderers animate from a tick clock (Walk while
-- moving, Idle while standing) and a live style switch rebuilds them
local PMD_INDEX = [[{"version":1,"dex":{"252":{
  "walk":{"cw":30,"ch":26,"cols":4,"durations":[6,10,6,10],"ax":15.5,"ay":19.5,"shiny":false},
  "idle":{"cw":29,"ch":31,"cols":3,"durations":[40,4,2],"ax":15.5,"ay":25.5,"shiny":false}}}}]]
local pmdMod = {
  id = "wilds_of_hoenn", options = mod.options,
  read = function(_, rel) if rel == "assets/pmd/index.json" then return PMD_INDEX end return mod.read(_, rel) end,
}
V.mod = pmdMod
optionStore.sprite_style = "pmd"
local smPmd = SpawnManager.new(pmdMod)
smPmd:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
local pe
for _, e in pairs(smPmd.entities) do pe = e break end
check(pe and pe.renderer.isPmd == true, "pmd style spawns PmdRenderers for species with art")
check(pe.renderer.species == pe.species and pe.species ~= nil, "a renderer knows who it draws")
pe.behavior, pe.moving, pe.ticksUntilAction = "idle", false, 1e9
pe.renderer.anim, pe.renderer.clock = "idle", 0
for _ = 1, 10 do smPmd:tick(smPmd.game) end
eq(pe.renderer.anim, "idle", "a standing PMD Pokemon plays Idle")
eq(pe.renderer.idleSpeed, 0.75, "wild Idle plays at 75% speed (25% slower)")
eq(pe.renderer.clock, 7.5, "its Idle clock advances 0.75 per field tick")
pe.fromX, pe.fromY, pe.targetX, pe.targetY = pe.cellX, pe.cellY, pe.cellX + 1, pe.cellY
pe.progress, pe.stepFrames, pe.moving = 0, 16, true
smPmd:tick(smPmd.game)
eq(pe.renderer.anim, "walk", "a stepping PMD Pokemon plays Walk")
for _ = 1, 20 do smPmd:tick(smPmd.game) end
eq(pe.renderer.anim, "idle", "and returns to Idle once the step lands")
pe.renderer.silhouette = true
optionStore.sprite_style = "pokemmo"
smPmd:refreshSpriteStyle()
check(not pe.renderer.isPmd and pe.renderer.style == "pokemmo", "switching away from pmd rebuilds an ActorRenderer")
check(pe.renderer.silhouette == true, "the rebuild keeps the silhouette")
check(pe.renderer.species == pe.species and pe.species ~= nil, "...and who it draws")
optionStore.sprite_style = "pmd"
smPmd:refreshSpriteStyle()
check(pe.renderer.isPmd == true, "switching to pmd rebuilds a PmdRenderer")
-- swimming: a water spawn is cut at its waterline, unless it is a true flyer
local SSw = V.require("sprite_source")
check(pe.renderer.swimming == (pe.terrain == "water"), "a PMD spawn swims exactly when it is on water")
pe.terrain = "water"
smPmd:refreshSpriteStyle()
check(pe.renderer.swimming == true, "a PMD water spawn is drawn swimming")
SSw._setPmdWater({ [252] = true })
smPmd:refreshSpriteStyle()
check(pe.renderer.swimming == false, "...but a listed true flyer is drawn whole")
pe.terrain = "land"
smPmd:refreshSpriteStyle()
check(pe.renderer.swimming == false, "a land spawn never swims")
SSw._setPmdWater(nil)
optionStore.sprite_style = "pokemmo"
V.mod = mod

-- ------- FireRed / LeafGreen encounters carry no personality: the spawn rolls
-- one from the engine, so the battle Pokemon is the one on screen
do
  local realRoll, realRand = fakeEngine.rollSweetScent, fakeEngine.randomPersonality
  fakeEngine.rollSweetScent = function() return { species = 999, level = 7 } end -- no personality, as FRLG
  fakeEngine.randomPersonality = function() return 424242 end
  local smFr = SpawnManager.new(mod)
  smFr:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local fe
  for _, e in pairs(smFr.entities) do fe = e break end
  check(fe ~= nil, "an encounter without a personality still spawns")
  eq(fe.personality, 424242, "...with a personality rolled from the engine")
  fakeEngine.rollSweetScent = function() return { species = 999, level = 7, personality = 77 } end
  local smRse = SpawnManager.new(mod)
  smRse:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  for _, e in pairs(smRse.entities) do fe = e break end
  eq(fe.personality, 77, "an encounter that already has one keeps it (RSE)")
  fakeEngine.randomPersonality = function() return nil end -- the engine's rng is unusable
  fakeEngine.rollSweetScent = function() return { species = 999, level = 7 } end
  local smNone = SpawnManager.new(mod)
  check(pcall(function() smNone:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } }) end),
    "an engine whose rng returns nothing never errors (the battle then rolls its own)")
  fakeEngine.rollSweetScent, fakeEngine.randomPersonality = realRoll, realRand
end

-- ------- reachable-only spawns: nothing appears where the player can't go
do
  local Config = V.require("config")
  local R_GAME = { world = { player = { cellX = -1, cellY = -1 } } }
  -- the 6-cell land strip is split by a wall: cells 0-2 are the player's side
  local wallAt = 3
  local builds = 0
  local playerAt = { x = 0, y = 0, moving = false }
  fakeEngine.reachStart = function() return { x = playerAt.x, y = playerAt.y, state = {} } end
  fakeEngine.reachMover = function()
    builds = builds + 1
    return function(x, y, dir, state)
      local d = ({ left = -1, right = 1 })[dir]
      if not d then return nil end
      local nx = x + d
      if nx < 0 or nx > 5 or nx == wallAt then return nil end
      return nx, y, state
    end
  end
  fakeEngine.playerCell = function() return playerAt end

  local smR = SpawnManager.new(mod)
  smR:onMapEntered("ROUTE_1", R_GAME)
  check(smR:count() > 0, "reachable cells still spawn")
  local allReachable = true
  for _, e in pairs(smR.entities) do if e.cellX >= wallAt then allReachable = false end end
  check(allReachable, "every spawn is on the player's side of the wall")
  local eligible = smR.source:eligibleCells("land")
  eq(#eligible, 3, "the other side of the wall is not eligible")
  check(builds == 1 and smR.reachCount == 3, "the area was measured once, 3 cells")

  -- the player ends up on the far side (a warp / ledge): re-measure and prune
  local stranded = nil
  for _, e in pairs(smR.entities) do stranded = e break end
  playerAt.x = 5
  wallAt = 4 -- the player's new pocket is cells 5 only... and 0-3 are cut off from it
  smR:tick(R_GAME)
  eq(builds, 2, "a player standing outside the reachable area triggers a re-measure")
  check(smR.entities[stranded.id] and smR.entities[stranded.id].state == "leaving",
    "spawns now out of reach start leaving")
  for _ = 1, V.require("config").SPAWN_FX.leaveTicks + 1 do smR:tick(R_GAME) end
  check(smR.entities[stranded.id] == nil, "spawns now out of reach are removed")
  for _, e in pairs(smR.entities) do check(e.cellX == 5, "what remains is on the player's new side") end

  -- a moving player is never measured mid-step
  playerAt.moving = true
  playerAt.x = 0
  local before = builds
  smR:tick(R_GAME)
  eq(builds, before, "no re-measure while the player is mid-step")
  playerAt.moving = false

  -- the slow timer picks up a changed world (Surf learned, a tree cut)
  playerAt.x, wallAt = 0, 3
  smR:_rebuildReach()
  local b2 = builds
  for _ = 1, Config.REACH_REBUILD_TICKS do smR:tick(R_GAME) end
  check(builds > b2, "without a fingerprint, the area is re-measured on a timer")

  -- with a fingerprint: re-measured only when the world changed, once it settles
  local fp = 7
  fakeEngine.reachFingerprint = function() return fp end
  smR:_rebuildReach()
  local b3 = builds
  for _ = 1, Config.REACH_REBUILD_TICKS * 3 do smR:tick(R_GAME) end
  eq(builds, b3, "nothing changed: never re-measured, however long the player stands there")
  fp = 8 -- a tree cut
  for _ = 1, Config.REACH_CHECK_TICKS + Config.REACH_SETTLE_TICKS - 1 do smR:tick(R_GAME) end
  eq(builds, b3, "a change waits for the world to settle first")
  for _ = 1, Config.REACH_CHECK_TICKS * 2 do smR:tick(R_GAME) end
  eq(builds, b3 + 1, "...then re-measures exactly once")
  -- a boulder puzzle: a push every 2 s for 20 s, then a pause
  local b4 = builds
  for push = 1, 10 do
    fp = 100 + push
    for _ = 1, 120 do smR:tick(R_GAME) end
  end
  eq(builds, b4, "no re-measure while the boulders keep moving")
  for _ = 1, Config.REACH_CHECK_TICKS + Config.REACH_SETTLE_TICKS + Config.REACH_CHECK_TICKS do smR:tick(R_GAME) end
  eq(builds, b4 + 1, "one re-measure for the whole run of pushes, after the pause")
  -- pushed out and back again: nothing to do
  local b5 = builds
  fp = 999
  for _ = 1, Config.REACH_CHECK_TICKS do smR:tick(R_GAME) end
  fp = 110
  for _ = 1, Config.REACH_SETTLE_TICKS * 3 do smR:tick(R_GAME) end
  eq(builds, b5, "a change undone before it settled costs nothing")
  fakeEngine.reachFingerprint = nil

  -- the option off: no restriction at all
  Config.REACHABLE_SPAWNS = false
  local smOff2 = SpawnManager.new(mod)
  smOff2:onMapEntered("ROUTE_1", R_GAME)
  eq(#smOff2.source:eligibleCells("land"), 6, "REACHABLE_SPAWNS off: every land cell is eligible")
  Config.REACHABLE_SPAWNS = true

  -- no engine support (or no start): fail open, never an empty map
  fakeEngine.reachStart = function() return nil end
  local smOpen = SpawnManager.new(mod)
  smOpen:onMapEntered("ROUTE_1", R_GAME)
  eq(#smOpen.source:eligibleCells("land"), 6, "no start cell: no restriction")
  fakeEngine.reachStart, fakeEngine.reachMover, fakeEngine.playerCell = nil, nil, nil
  local smNone = SpawnManager.new(mod)
  smNone:onMapEntered("ROUTE_1", R_GAME)
  eq(#smNone.source:eligibleCells("land"), 6, "an engine without the reachability functions: no restriction")
  check(pcall(function() smNone:tick(R_GAME) end), "and ticking is safe")
end

-- ------- tooling: a chosen species on a tile near the player, or a battle with it
do
  fakeEngine.mapBounds = function() return 6, 1 end
  fakeEngine.terrainAt = function() return "land" end
  fakeEngine.randomPersonality = function() return 777 end
  fakeEngine.playerCell = function() return { x = 5, y = 0, moving = false } end
  local smT = SpawnManager.new(mod)
  smT:onMapEntered("ROUTE_1", { world = { player = { cellX = 5, cellY = 0 } } })
  smT:clearAll()
  local ok, cell = smT:spawnSpecies(999, 12)
  check(ok == true and cell ~= nil, "spawnSpecies places it")
  check(cell and math.abs(cell.x - 5) <= 3 and cell.x ~= 5, "...within 3 tiles of the player, never on their tile")
  local made
  for _, e in pairs(smT.entities) do made = e end
  eq(made and made.species, 999, "it is the species asked for")
  eq(made and made.level, 12, "...at the level asked for")
  eq(made and made.dex, 252, "...drawn through the usual national dex lookup")
  eq(made and made.shiny, false, "...not shiny unless asked")

  smT:clearAll()
  ok = smT:spawnSpecies(999, 5, { shiny = true })
  for _, e in pairs(smT.entities) do made = e end
  check(ok == true and made.shiny == true, "shiny = true makes it shiny")

  smT:clearAll()
  ok = smT:spawnSpecies(999, 5, { radius = 0 })
  eq(ok, nil, "a radius with no free eligible tile reports why")
  eq(select(2, smT:spawnSpecies(nil, 5)), "no species", "no species is refused")
  fakeEngine.playerCell = nil
  eq(select(2, smT:spawnSpecies(999, 5)), "no player", "no player cell is refused")

  local started
  fakeEngine.startWild = function(game, enc, opts) started = { game = game, enc = enc } return true end
  smT.game = { g = 1 }
  eq(smT:battleSpecies(999, 20, { shiny = true }), true, "battleSpecies starts a battle")
  check(started and started.enc.species == 999 and started.enc.level == 20 and started.enc.shiny == true,
    "...with that species, level and shininess")
  fakeEngine.startWild = function() return nil, "busy" end
  local bok, why = smT:battleSpecies(999, 20)
  check(bok == nil and why == "busy", "a battle that will not start says why")
end

-- ------- Sweet Scent calls 2-3 wild Pokemon over (instead of the engine's instant battle)
do
  local C = V.require("config")
  local realBounds, realRepel, realCell = fakeEngine.mapBounds, fakeEngine.repelAllows, fakeEngine.playerCell
  fakeEngine.mapBounds = function() return 40, 9 end
  fakeEngine.playerCell = function() return { x = 20, y = 4, moving = false } end
  local smS = SpawnManager.new(mod)
  smS:onMapEntered("ROUTE_1", { world = { player = { cellX = 20, cellY = 4 } } })
  local before = smS:count()
  fakeEngine.repelAllows = function() return false end -- Sweet Scent ignores Repel
  for trial = 1, 20 do
    local came = smS:sweetScent()
    check(came == nil or (came >= C.SWEET_SCENT.min and came <= C.SWEET_SCENT.max) or trial > 1,
      "first use: 2 or 3 called over")
    if trial == 1 then
      local lured = 0
      for _, e in pairs(smS.entities) do
        if e.lured then
          lured = lured + 1
          local d = math.max(math.abs(e.cellX - 20), math.abs(e.cellY - 4))
          check(d >= 1 and d <= 4, ("lured one 1-4 tiles from the player (%d)"):format(d))
          check(e.lured.ticks == C.SWEET_SCENT.lureTicks, "lured for the full lure time")
        end
      end
      check(lured == came, "every one that came is marked lured")
      check(smS:count() == before + came, "they come on top of the ones already out")
      check(smS:_activeCountFor("land") == before, "and do not count toward the Spawn Amount target")
      local hearts = {}
      smS:collectActors(hearts)
      local n = 0
      for _, a in ipairs(hearts) do if a.kind == "ow_sweet_scent_hearts" then n = n + 1 end end
      check(n == came, "each lured one has hearts over it")
      -- they stay put while lured, then wander like any other
      local e
      for _, x in pairs(smS.entities) do if x.lured then e = x break end end
      local cx, cy = e.cellX, e.cellY
      e.behavior, e.ticksUntilAction = "roam", 0
      for _ = 1, 200 do smS:tick(smS.game) end
      check(e.cellX == cx and e.cellY == cy and e.lured, "a lured one stays put")
      e.lured.ticks = 1
      smS:tick(smS.game)
      check(e.lured == nil, "the lure wears off: a normal wanderer again")
      break
    end
  end
  fakeEngine.repelAllows = realRepel
  -- nothing eligible close by: 0 (the engine's "nothing here" text, no battle)
  fakeEngine.playerCell = function() return { x = 200, y = 200, moving = false } end
  eq(smS:sweetScent(), 0, "no spawn cell within 4 tiles: none came (fail text)")
  -- the visible spawns off: nil -> the engine's own Sweet Scent
  optionStore.enabled = false
  eq(smS:sweetScent(), nil, "Show Wild Mons off: the engine's own Sweet Scent")
  optionStore.enabled = true
  fakeEngine.mapBounds, fakeEngine.playerCell = realBounds, realCell
end

-- ------- a patch the player clears fills again (lib/vacancies.lua)
do
  local C = V.require("config")
  local realBounds, realTerrain, realCell = fakeEngine.mapBounds, fakeEngine.terrainAt, fakeEngine.playerCell
  -- two patches of 50 tiles, x 0..9 and x 30..39, and the player in the first
  fakeEngine.mapBounds = function() return 40, 5 end
  fakeEngine.terrainAt = function(x) return (x < 10 or x >= 30) and "land" or nil end
  fakeEngine.playerCell = function() return { x = 1, y = 2, moving = false } end
  optionStore.wild_reacts = false
  local sm = SpawnManager.new(mod)
  sm:onMapEntered("ROUTE_1", { world = {} })
  local function out(first)
    local n, id = 0, nil
    for eid, e in pairs(sm.entities) do if (e.cellX < 20) == first then n, id = n + 1, eid end end
    return n, id
  end
  local total = sm:count()
  eq(total, 6, "two patches of 50 tiles: 6 out")
  local beaten = 0
  while out(true) > 0 and beaten < 20 do
    local _, id = out(true)
    sm:despawn(id)
    sm:tick(sm.game)
    beaten = beaten + 1
  end
  eq(out(true), 0, "the near patch cleared (" .. beaten .. " beaten)")
  eq(out(false), total - beaten, "...none of them replaced in the far one")
  for _ = 1, C.RESPAWN.delay[2] + C.RESPAWN.retry do sm:tick(sm.game) end
  eq(out(true), beaten, "ten seconds later as many are back in it")
  eq(sm:count(), total, "...and the map has its number")
  eq(#sm.vacancies.list, 0, "...with no place left waiting")
  local _, id = out(true)
  sm:despawn(id)
  sm:onMapExited()
  eq(#sm.vacancies.list, 0, "leaving the map forgets the places")
  optionStore.wild_reacts = nil
  fakeEngine.mapBounds, fakeEngine.terrainAt, fakeEngine.playerCell = realBounds, realTerrain, realCell
end

-- ------- arriving / leaving (lib/spawn_fx.lua): rise out of the grass, surface, or fade
do
  -- ticks until the one that replaces a battled Pokemon arrives
  local function arrival(sm)
    for _ = 1, V.require("config").RESPAWN.delay[2] do
      sm:tick(sm.game)
      for _, e in pairs(sm.entities) do if e.fx and e.fx.kind == "appear" then return e end end
    end
  end
  local C = V.require("config")
  local realBounds, realGrass, realWater = fakeEngine.mapBounds, fakeEngine.isGrass, fakeEngine.isWater
  fakeEngine.mapBounds = function() return 40, 5 end
  local smF = SpawnManager.new(mod)
  smF:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local anyFx = false
  for _, e in pairs(smF.entities) do if e.fx then anyFx = true end end
  check(not anyFx and smF.filled, "the map's first fill is instant (no effect)")

  -- after a battle a Pokemon is gone at once; its replacement fades in (no grass / water here)
  local first
  for id in pairs(smF.entities) do first = id break end
  smF:despawn(first)
  check(smF.entities[first] == nil, "despawn after a battle: gone at once")
  local new = arrival(smF)
  check(new and new.fx.kind == "appear" and new.fx.mode == "fade", "its replacement arrives (fade: not grass or water)")
  check(new.renderer.alpha ~= nil and new.renderer.alpha < 0.2, "...starting nearly invisible")
  check(smF:entityAt(new.cellX, new.cellY) == new, "an arriving Pokemon can already be met")
  local found = false
  for _, t in ipairs(smF:fightTargets()) do if t == new then found = true end end
  check(not found, "but the Battler does not pick it until it has arrived")
  local cx, cy = new.cellX, new.cellY
  new.behavior, new.ticksUntilAction = "roam", 0
  for _ = 1, C.SPAWN_FX.appearTicks do smF:tick(smF.game) end
  check(new.fx == nil and new.renderer.alpha == nil, "it finishes and the renderer is left as normal")
  check(new.cellX == cx and new.cellY == cy, "no wandering off while arriving")

  -- grass: rises (sink) with the rustle drawn on its tile
  fakeEngine.isGrass = function() return true end
  local rustled = 0
  fakeEngine.grassRustle = function() rustled = rustled + 1 return { quadsFront = { [1] = 1, [2] = 2, [3] = 3, [4] = 4 } }, { { 1, 10 }, { 2, 10 }, { 3, 10 }, { 4, 10 } } end
  local g
  for id in pairs(smF.entities) do g = id break end
  smF:despawn(g)
  local ge = arrival(smF)
  check(ge and ge.fx.mode == "grass" and rustled >= 1, "in grass it rises, and the grass rustles")
  check(ge.renderer.act and ge.renderer.act.sink > 0.8, "...starting below the grass line")
  local acts = {}
  smF:collectActors(acts)
  local r = 0
  for _, a in ipairs(acts) do if a.kind == "ow_spawn_rustle" then r = r + 1 end end
  check(r == 1, "the rustle is drawn on its tile")
  for _ = 1, C.SPAWN_FX.appearTicks do smF:tick(smF.game) end
  check(ge.renderer.act == nil, "standing again: the renderer's act is cleared")

  -- water: surfaces with a ripple
  fakeEngine.isGrass = realGrass
  fakeEngine.isWater = function() return true end
  local ripples = 0
  fakeEngine.startRipple = function() ripples = ripples + 1 return true end
  local w
  for id in pairs(smF.entities) do w = id break end
  smF:despawn(w)
  local we = arrival(smF)
  check(we and we.fx.mode == "water" and we.rings ~= nil, "on water it surfaces inside growing rings")
  local wa = {}
  smF:collectActors(wa)
  local rings = 0
  for _, a in ipairs(wa) do if a.kind == "ow_spawn_rings" then rings = rings + 1 end end
  check(rings == 1, "the rings are drawn on its tile")
  for _ = 1, V.require("spawn_fx").ringsTicks() do smF:tick(smF.game) end
  check(we.rings == nil, "and are gone once all three have spread out")

  -- leaving: no longer met or counted, removed once it has sunk away
  for _ = 1, C.SPAWN_FX.appearTicks do smF:tick(smF.game) end
  local l
  for _, e in pairs(smF.entities) do l = e break end
  local before = smF:_activeCountFor("land")
  smF:despawn(l.id, { animate = true })
  check(l.state == "leaving" and l.fx.kind == "leave", "an animated despawn starts leaving")
  check(smF:entityAt(l.cellX, l.cellY) == nil, "a leaving Pokemon can no longer be met")
  check(smF:_activeCountFor("land") == before - 1, "and no longer counts")
  check(smF.entities[l.id] ~= nil, "it is still drawn while it goes")
  for _ = 1, C.SPAWN_FX.leaveTicks + 1 do smF:tick(smF.game) end
  check(smF.entities[l.id] == nil, "then it is gone")

  fakeEngine.mapBounds, fakeEngine.isGrass, fakeEngine.isWater = realBounds, realGrass, realWater
  fakeEngine.grassRustle, fakeEngine.startRipple = nil, nil
end

-- ------- the roaming legendary is one Pokemon: never more than one copy out
do
  local realRoll, realBounds = fakeEngine.rollSweetScent, fakeEngine.mapBounds
  fakeEngine.mapBounds = function() return 40, 5 end -- room for 8
  -- every roll wins the roamer (a FireRed player on Suicune's map got five of it)
  fakeEngine.rollSweetScent = function()
    return { species = 999, level = 50, personality = 77, roamer = true, hp = 40 }
  end
  local smR = SpawnManager.new(mod)
  smR:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local roamers = 0
  for _, e in pairs(smR.entities) do if e.roamer then roamers = roamers + 1 end end
  eq(roamers, 1, "every roll wins the roamer: still only one out")
  local targets = smR:fightTargets()
  eq(#targets, 0, "the companion Battler never targets the roamer")
  fakeEngine.rollSweetScent, fakeEngine.mapBounds = realRoll, realBounds
end

-- ------- the Safari Zone: wild Pokemon show, but the companion Battler never fights them
do
  fakeEngine.safariActive = function() return true end
  local smS = SpawnManager.new(mod)
  smS:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  check(smS:count() > 0, "Safari Zone: wild Pokemon spawn")
  eq(#smS:fightTargets(), 0, "...but the Battler never targets them (Safari Balls only)")
  fakeEngine.safariActive = function() return false end
end

-- ------- off-screen wild Pokemon are not drawn (each draw takes a gen3-hd-sprites layer)
do
  fakeEngine.viewSize = function() return 240, 160 end
  local smV = SpawnManager.new(mod)
  smV:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local n = smV:count()
  local all = {}
  smV:collectActors(all)
  local mons = 0
  for _, a in ipairs(all) do if a.kind == "wild_mon" then mons = mons + 1 end end
  eq(mons, n, "no camera: every wild Pokemon is drawn (older engine)")
  local seen = {}
  smV:collectActors(seen, 0, 0)
  mons = 0
  for _, a in ipairs(seen) do if a.kind == "wild_mon" then mons = mons + 1 end end
  eq(mons, n, "camera on the strip: all of them are in view")
  local far = {}
  smV:collectActors(far, 5000, 5000)
  mons = 0
  for _, a in ipairs(far) do if a.kind == "wild_mon" then mons = mons + 1 end end
  eq(mons, 0, "camera far away: none drawn")
  local I = SpawnManager._inView
  check(I({ px = 240 + 127, py = 0 }, 0, 0, 240, 160), "just inside the margin past the right edge: drawn")
  check(not I({ px = 240 + 128, py = 0 }, 0, 0, 240, 160), "at the margin: not drawn")
  check(I({ px = 0, py = -127 }, 0, 0, 240, 160), "a big sprite whose feet are just above the view: drawn")
  local refl = {}
  smV:reflections(refl, 5000, 5000)
  eq(#refl, 0, "no reflections for Pokemon out of view")
  -- a Pokemon with no water under it: its frame is not even built until it moves (or a
  -- while has passed); one record per Pokemon, refilled
  local id = smV.order[1]
  local e = smV.entities[id]
  local built = 0
  local realR = e.renderer
  e.renderer = { reflectionGeometry = function(_, _, _, _, _, out)
    built = built + 1
    out.image = "img"
    return out
  end }
  local function oneFrame()
    local l = {}
    smV:reflections(l, 0, 0)
    for _, rec in ipairs(l) do if rec == e._refl then return rec end end
  end
  local rec = oneFrame()
  check(rec ~= nil and built == 1, "first frame: its frame is built")
  rec.cell.kind = 0 -- (lib/reflection.lua found no reflective tile below it)
  check(oneFrame() == nil and built == 1, "standing still with no water below: skipped, nothing built")
  for _ = 1, 30 do oneFrame() end
  check(built == 2, "...looked at again after a while (" .. built .. ")")
  rec.cell.kind = 0
  e.cellX = e.cellX + 1
  local moved = oneFrame()
  check(moved == rec and built == 3, "it moved: built again, the same record")
  e.renderer = realR
  fakeEngine.viewSize = nil
end

print("")
-- ------- an engaged wild Pokemon caught mid-step finishes the step, then stands still
do
  local smE = SpawnManager.new(mod)
  smE:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local en
  for _, e in pairs(smE.entities) do en = e break end
  en.engaged = true
  en.fromX, en.fromY, en.targetX, en.targetY = en.cellX, en.cellY, en.cellX + 1, en.cellY
  en.progress, en.stepFrames, en.moving = 0, 4, true
  local tx = en.targetX
  for _ = 1, 6 do smE:tick(smE.game) end
  check(en.moving == false and en.cellX == tx, "it lands on the cell it was stepping into")
  local x, y = en.cellX, en.cellY
  for _ = 1, 30 do smE:tick(smE.game) end
  check(en.cellX == x and en.cellY == y and not en.moving, "...and then stands its ground")
end

-- ------- a shiny chain's bonus reaches the visible spawns (Modern Spawns)
do
  local MS = V.require("modern_spawns_bridge")
  local realBonus = MS.chainBonus
  local asked = {}
  MS.chainBonus = function(species) asked[#asked + 1] = species return { shiny = 0, perfectIvs = 6 } end
  local smC = SpawnManager.new(mod)
  smC:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local ce
  for _, e in pairs(smC.entities) do ce = e break end
  check(ce ~= nil and #asked > 0 and asked[1] == ce.species, "each spawn asks for its species' chain bonus")
  local perfect = 0
  for _, v in pairs(ce and ce.ivs or {}) do if v == 31 then perfect = perfect + 1 end end
  eq(perfect, 6, "...and carries the perfect stats into its battle")
  MS.chainBonus = function() return nil end
  local smN = SpawnManager.new(mod)
  smN:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local ne
  for _, e in pairs(smN.entities) do ne = e break end
  eq(ne and ne.ivs, nil, "no chain: IVs are left to the engine")
  MS.chainBonus = realBonus
end

-- ------- Flying types arrive and leave by air (lib/sky_flyers.lua)
do
  local C = V.require("config")
  local SkyFlyers = V.require("sky_flyers")
  fakeEngine.isFlying = function(s) return s == 999 end
  fakeEngine.isWaterType = function() return false end
  fakeEngine.skyAllowed = function() return true end
  fakeEngine.mapType = function() return 3 end
  fakeEngine.neighbourMapIds = function() return {} end
  fakeEngine.weatherId = function() return 0 end
  fakeEngine.isWall = function() return false end
  fakeEngine.coversActors = function() return false end
  fakeEngine.objectOn = function() return false end
  fakeEngine.isWarpCell = function() return false end
  fakeEngine.signCells = function() return {} end
  fakeEngine.playerIsRunning = function() return false end
  local realBounds = fakeEngine.mapBounds
  fakeEngine.mapBounds = function() return 40, 5 end
  local realPlayer = fakeEngine.playerCell
  local player = { x = 200, y = 200, moving = false } -- far away: every spawn may fly
  fakeEngine.playerCell = function() return player end

  SkyFlyers._resetFlies() -- earlier sections asked with no isFlying in the fake engine
  local smS = SpawnManager.new(mod)
  local sky = SkyFlyers.new(mod)
  smS.sky = sky
  sky:onMapEntered("ROUTE_1")
  smS:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local before = smS:count()
  local anyFx = false
  for _, e in pairs(smS.entities) do
    if e.fx then anyFx = true end
    check(e.isFlyer, "a Flying-type spawn is marked a flyer")
  end
  check(not anyFx, "the map's first fill is instant, nobody swoops")

  -- one goes: the refill's new one comes down from the sky
  local firstId = smS.order[1]
  smS:despawn(firstId, { elsewhere = true }) -- (anywhere on the map: at once)
  smS:tick(smS.game)
  eq(smS:count(), before, "the refill replaces it at once (it counts while still in the air)")
  local lander
  for _, e in pairs(smS.entities) do if e.fx and e.fx.mode == "swoop" then lander = e end end
  check(lander ~= nil and lander.fx.kind == "land", "the new Flying type swoops in instead of rising out of the grass")
  if lander then
    eq(smS:entityAt(lander.cellX, lander.cellY), nil, "in the air: it cannot be met (no contact, no block)")
    local targets = 0
    for _, t in ipairs(smS:fightTargets()) do if t == lander then targets = targets + 1 end end
    eq(targets, 0, "...nor fought by the Battler")
    local actors = {}
    smS:collectActors(actors, 0, 0)
    local skyActor = false
    for _, a in ipairs(actors) do
      if a.kind == "sky_mon" or a.kind == "sky_mon_far" then skyActor = true end
      check(a.i ~= lander.id or a.kind ~= "wild_mon", "it is not drawn as a ground actor while flying")
    end
    check(skyActor, "it is drawn as a flyer")
    for _ = 1, 400 do smS:tick(smS.game) if not lander.fx then break end end
    eq(lander.fx, nil, "it lands")
    eq(smS:entityAt(lander.cellX, lander.cellY), lander, "landed: it can be met")
    eq(lander.state, "available", "...and is an ordinary wild Pokemon")
  end

  -- leaving: a Flying type takes off instead of sinking
  local leaverId = smS.order[1]
  smS:despawn(leaverId, { animate = true })
  local leaver = smS.entities[leaverId]
  check(leaver and leaver.state == "leaving" and leaver.fx and leaver.fx.mode == "swoop" and leaver.fx.kind == "leave",
    "an animated despawn of a Flying type: it flies off")
  for _ = 1, 400 do smS:tick(smS.game) if not smS.entities[leaverId] then break end end
  eq(smS.entities[leaverId], nil, "...and is gone once out of sight")

  -- churn: after its time on the ground a flyer takes off by itself
  local stayer
  for _, e in pairs(smS.entities) do if e.state == "available" and not e.fx then stayer = e break end end
  if stayer then
    stayer.groundStay, stayer.groundAge, stayer.moving = 1, 0, false
    stayer.ticksUntilAction = 999
    smS:tick(smS.game)
    check(stayer.state == "leaving" and stayer.fx and stayer.fx.kind == "leave", "a flyer leaves after its ground stay")
  end

  -- the player walks onto its cell while it comes down: it takes straight off again
  for _ = 1, 400 do smS:tick(smS.game) end
  local victimId = smS.order[1]
  smS:despawn(victimId, { elsewhere = true })
  smS:tick(smS.game)
  local incoming
  for _, e in pairs(smS.entities) do if e.fx and e.fx.kind == "land" then incoming = e end end
  if incoming then
    player.x, player.y = incoming.cellX, incoming.cellY
    for _ = 1, 400 do smS:tick(smS.game) if incoming.state ~= "available" or not incoming.fx then break end end
    eq(incoming.state, "leaving", "landing on the player: it takes off again instead")
    check(not (incoming.fx and incoming.fx.mode == "swoop"), "...the usual way: right by the player, no swoop")
    player.x, player.y = 200, 200
  else
    check(false, "a lander came for the player test")
  end

  -- a spawn within 3 tiles of the player arrives the usual way (no swoop up close)
  do
    for _ = 1, 400 do smS:tick(smS.game) end
    local id = smS.order[1]
    local cell = smS.entities[id]
    player.x, player.y = cell.cellX + 1, cell.cellY
    smS:despawn(id, { elsewhere = true })
    -- refill picks any free cell: count what arrives near the player
    local near, swoopNear = 0, 0
    for _ = 1, 400 do
      if near >= 5 then break end -- refills pick random cells: run until a few came near
      local victim = smS.order[1]
      smS:despawn(victim, { elsewhere = true })
      smS:tick(smS.game)
      for _, e in pairs(smS.entities) do
        if e.fx and (e.fx.kind == "land" or e.fx.kind == "appear") and e.fxSeen == nil then
          e.fxSeen = true
          if math.max(math.abs(e.cellX - player.x), math.abs(e.cellY - player.y)) <= 3 then
            near = near + 1
            if e.fx.mode == "swoop" then swoopNear = swoopNear + 1 end
          end
        end
      end
    end
    check(near > 0, "some spawns came within 3 tiles of the player")
    eq(swoopNear, 0, "...and none of them swooped in")
    player.x, player.y = 200, 200
    for _ = 1, 400 do smS:tick(smS.game) end
  end

  -- Wild Ecology: a flock comes down together and takes off together
  do
    for _ = 1, 400 do smS:tick(smS.game) end
    smS:despawn(smS.order[1], { elsewhere = true })
    smS:tick(smS.game)
    local lead
    for _, e in pairs(smS.entities) do if e.fx and e.fx.kind == "land" and e.fx.mode == "swoop" then lead = e end end
    if lead then
      lead.profile = { social = "swarm", group = { 3, 3 }, diet = "neutral", temper = "skittish", water = "swimmer",
        activity = "any" }
      eq(smS:_spawnGroup(lead), 2, "a flock of three")
      local mates = {}
      for _, mid in ipairs(lead.group.members) do if mid ~= lead.id then mates[#mates + 1] = smS.entities[mid] end end
      local following = 0
      for _, m in ipairs(mates) do
        local lp, mp = lead.fx.plan.phases, m.fx and m.fx.plan and m.fx.plan.phases
        if mp and m.fx.kind == "land" and mp[#mp].to.x == lp[#lp].to.x + (m.px - lead.px) then following = following + 1 end
      end
      eq(following, 2, "...the others come down on their leader's flight, each to its place")
      for _ = 1, 600 do
        smS:tick(smS.game)
        if not lead.fx and not mates[1].fx and not mates[2].fx then break end
      end
      check(not lead.fx and not mates[1].fx and not mates[2].fx, "...all down")
      check(mates[1].rider and mates[2].rider, "...and together on the ground")
      smS:despawn(lead.id, { animate = true })
      local leaving = 0
      for _, m in ipairs(mates) do
        if m.state == "leaving" and m.fx and m.fx.kind == "leave" and m.fx.mode == "swoop" and m.fx.plan.phases[1].type == "sit" then
          leaving = leaving + 1
        end
      end
      eq(leaving, 2, "the leader takes off: the flock flies off after it, each a moment later")
      for _ = 1, 600 do
        smS:tick(smS.game)
        if not smS.entities[lead.id] and not smS.entities[mates[1].id] and not smS.entities[mates[2].id] then break end
      end
      check(not smS.entities[mates[1].id] and not smS.entities[mates[2].id], "...and all are gone")
    else
      check(false, "a lander came for the flock test")
    end
  end

  -- a high bird overhead comes down into the field: a real wild Pokemon flying down from it
  do
    sky.cam = { x = 0, y = 0 }
    local before = smS:count()
    local bird = { species = 999, entry = { species = 999, minLevel = 5, maxLevel = 7 }, x = 100, y = -40, h = 1 }
    check(smS:landFromSky(bird), "landFromSky: a bird overhead comes down")
    eq(smS:count(), before + 1, "...one more wild Pokemon")
    local landed
    for _, e in pairs(smS.entities) do
      if e.fx and e.fx.kind == "land" and e.fx.plan.phases[1].from.h == 1 then landed = e end
    end
    check(landed and landed.level >= 5 and landed.level <= 7 and landed.species == 999,
      "...at one of its table levels, flying down from where the bird was")
    check(landed and landed.fx.plan.phases[1].from.x == 100, "...its flight starts at the bird")
    check(not smS:landFromSky({ species = 999, entry = { species = 999 }, x = 1, y = 1, h = 1 }),
      "no table levels: it does not come down")
    optionStore.enabled = false
    local n0 = smS:count()
    check(not smS:landFromSky(bird), "Show Wild Mons off: a bird overhead only flies by")
    eq(smS:count(), n0, "...nothing placed")
    optionStore.enabled = true
    sky.cam = nil
    check(not smS:landFromSky(bird), "no view known: it does not come down")
    if landed then smS:despawn(landed.id) end -- (back to the Spawn Amount for what follows)
    for _ = 1, 400 do smS:tick(smS.game) end
  end

  -- an aggressive bird perched in town comes down at the player instead of flying off
  do
    local EcoProfile = V.require("eco_profile")
    local realOf, realLead, realCF = EcoProfile.of, fakeEngine.leadPartyMon, fakeEngine.cellFree
    local temper = "aggressive"
    EcoProfile.of = function() return { temper = temper, social = "solo" } end
    fakeEngine.leadPartyMon = function() return { level = 5, species = 1 } end -- weaker than the bird
    fakeEngine.cellFree = function(x, y) return x >= 0 and y >= 0 and x < 40 and y < 5 end
    local savedPlayer = { x = player.x, y = player.y }
    player.x, player.y = 20, 2
    local bird = { species = 999, entry = { species = 999, minLevel = 30, maxLevel = 30 },
                   perch = { x = 24, y = 1, lift = 6 } }
    local attacked = false
    for _ = 1, 20 do if smS:skyAttack(bird) then attacked = true break end end
    check(attacked, "skyAttack: an aggressive bird stronger than the lead comes down at the player")
    local atk
    for _, e in pairs(smS.entities) do if e.skyAttacker then atk = e end end
    check(atk and math.abs(atk.cellX - 20) + math.abs(atk.cellY - 2) == 1 and atk.level == 30,
      "...a real wild Pokemon on a cell beside them, at its table level")
    check(atk and atk.fx and atk.fx.kind == "land" and atk.fx.plan.phases[1].from.lift == 6,
      "...swooping down off its perch")
    for _ = 1, 120 do smS:tick(smS.game) if atk and not atk.fx then break end end
    check(atk and atk.react and (atk.react.mode == "turn" or atk.react.mode == "alert" or atk.react.mode == "chase"),
      "...and down, it turns on the player, angry")
    -- its attack over with no battle: it flies off again
    if atk then
      atk.react, atk.charging = nil, nil
      smS:tick(smS.game)
      check(atk.state == "leaving" and atk.fx and atk.fx.kind == "leave", "...no battle: it flies off again")
    end
    for _ = 1, 400 do smS:tick(smS.game) end
    temper = "skittish"
    check(not smS:skyAttack(bird), "a skittish bird never attacks")
    temper = "aggressive"
    fakeEngine.leadPartyMon = function() return { level = 100, species = 1 } end
    local any = false
    for _ = 1, 20 do if smS:skyAttack(bird) then any = true end end
    check(not any, "...nor an aggressive one far weaker than the lead")
    optionStore.wild_reacts = false
    fakeEngine.leadPartyMon = function() return { level = 5, species = 1 } end
    check(not smS:skyAttack(bird), "...nor any with Pokecology off")
    optionStore.wild_reacts = nil
    optionStore.enabled = false
    check(not smS:skyAttack(bird), "...nor any with Show Wild Mons off")
    optionStore.enabled = true
    -- Safe Towns (on by default): in a town or city nothing comes down at the player
    local realMT = fakeEngine.mapType
    local town = 1
    fakeEngine.mapType = function() return town end
    smS._mapTypeOf = nil
    check(smS:_safeTown(), "Safe Towns: a town is safe")
    local inTown = false
    for _ = 1, 20 do if smS:skyAttack(bird) then inTown = true end end
    check(not inTown, "...no bird swoops down at the player there")
    check(smS:_reactContext().safe == true, "...and the reactions know it (ctx.safe)")
    town, smS._mapTypeOf = 2, nil
    check(smS:_safeTown(), "...a city too")
    town, smS._mapTypeOf = 3, nil
    check(not smS:_safeTown(), "...not a route")
    town, smS._mapTypeOf = 1, nil
    optionStore.safe_towns = false
    check(not smS:_safeTown(), "the option off: a town is like anywhere")
    local offAttack = false
    for _ = 1, 20 do if smS:skyAttack(bird) then offAttack = true break end end
    check(offAttack, "...and an aggressive bird may come down at the player again")
    for _, e in pairs(smS.entities) do if e.skyAttacker then smS:despawn(e.id) end end
    optionStore.safe_towns = nil
    -- switched on mid-charge in a town: the charge stops, a flee and a hunt go on
    do
      local ids = {}
      for _, id in ipairs(smS.order) do ids[#ids + 1] = id end
      local chaser, fleer, hunter = smS.entities[ids[1]], smS.entities[ids[2]], smS.entities[ids[3]]
      if chaser and fleer and hunter then
        chaser.react, chaser.charging = { mode = "chase", t = 0 }, 30
        fleer.react = { mode = "alert", next = "flee", t = 0 }
        hunter.react = { mode = "chase", t = 0, target = fleer }
        local n = smS:calmChases()
        eq(n, 1, "Safe Towns on mid-charge: one charge called off")
        check(chaser.react == nil and chaser.charging == nil, "...the charger stops")
        check(fleer.react ~= nil, "...a fleeing one goes on")
        check(hunter.react ~= nil, "...a hunt of another Pokemon goes on")
        town, smS._mapTypeOf = 3, nil
        chaser.react = { mode = "chase", t = 0 }
        eq(smS:calmChases(), 0, "...and on a route nothing is called off")
        chaser.react, fleer.react, hunter.react = nil, nil, nil
      end
    end
    fakeEngine.mapType, smS._mapTypeOf = realMT, nil
    EcoProfile.of, fakeEngine.leadPartyMon, fakeEngine.cellFree = realOf, realLead, realCF
    player.x, player.y = savedPlayer.x, savedPlayer.y
    for _ = 1, 400 do smS:tick(smS.game) end
  end

  -- Flying Mons off: the usual rise / fade
  optionStore.flyers = false
  for _ = 1, 400 do smS:tick(smS.game) end
  local plainId = smS.order[1]
  smS:despawn(plainId, { elsewhere = true })
  smS:tick(smS.game)
  local plain
  for _, e in pairs(smS.entities) do if e.fx and e.fx.kind == "appear" then plain = e end end
  check(plain ~= nil and plain.fx.mode ~= "swoop", "Flying Mons off: it arrives the usual way")
  optionStore.flyers = nil

  -- a map change mid-flight frees everything at once
  smS:clearAll()
  eq(smS:count(), 0, "a map change clears flyers too")

  fakeEngine.isFlying = nil
  fakeEngine.mapBounds = realBounds
  fakeEngine.playerCell = realPlayer
  check(C.FLYERS.land.groundStay[1] > 0, "a flyer stays a while on the ground")
end

-- ------- a mark over a wild Pokemon's head: over its head as drawn now, not its tallest pose
do
  local C = V.require("config")
  local now = { headLiftNow = function() return 12 end, headLift = function() return 21 end }
  eq(SpawnManager.markLift(now), 12 + C.MARK_GAP, "a mark sits just over its head as drawn now")
  local old = { headLift = function() return 21 end }
  eq(SpawnManager.markLift(old), 21 + C.MARK_GAP, "...a renderer that cannot tell: over its tallest pose")
  eq(SpawnManager.markLift(nil), 20 + C.MARK_GAP, "...none: a default height")
  eq(SpawnManager.markLift({ headLiftNow = function() return 400 end }), 96, "...never sky high")
end

-- ------- a sea bird up with its catch fights to keep it: bursts of jerks, tilting both ways
do
  local C = V.require("config")
  local f = C.FLYERS.dive.fight
  local left, right, calm, maxTilt = 0, 0, 0, 0
  for age = 1, 200 do
    local dx, dy, tilt = SpawnManager.fishFight(age, 7)
    maxTilt = math.max(maxTilt, math.abs(tilt))
    if tilt > f.sway + 1e-9 then right = right + 1 elseif tilt < -f.sway - 1e-9 then left = left + 1 else calm = calm + 1 end
    check(math.abs(dx) <= f.jerk + 1e-9 and dy <= 0 and dy >= -f.hop - 1e-9, "fishFight: jerks stay small (" .. age .. ")")
  end
  check(left > 0 and right > 0, ("fishFight: it tilts both ways in its bursts (%d / %d)"):format(left, right))
  check(calm > left + right, "...and sways gently in between, most of the time")
  check(maxTilt <= f.tilt + 1e-9, "...never more than its tilt")
  local a = { SpawnManager.fishFight(5, 3) }
  local b = { SpawnManager.fishFight(5, 3) }
  check(a[1] == b[1] and a[3] == b[3], "...the same each time for the same bird and moment (pure)")
end

-- ------- Wild Reacts: a running player close by startles them; one reacting is no Battler target
do
  local realCell, realBounds = fakeEngine.playerCell, fakeEngine.mapBounds
  fakeEngine.mapBounds = function() return 40, 5 end
  local smR = SpawnManager.new(mod)
  smR:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local target
  for _, e in pairs(smR.entities) do target = target or e end
  local player = { x = target.cellX + 2, y = target.cellY, moving = true }
  fakeEngine.playerCell = function() return player end
  fakeEngine.playerIsRunning = function() return true end
  fakeEngine.leadPartyMon = function() return { level = 50, species = 1 } end -- they are all weak
  -- the wiring, not the odds (at most a coin flip in play): every roll hits here
  local REACT = V.require("config").REACT
  local odds = { REACT.minChance, REACT.maxChance }
  REACT.minChance, REACT.maxChance = 100, 100
  smR:tick(smR.game)
  check(target.react ~= nil, "running close by: it reacts")
  local isTarget = false
  for _, t in ipairs(smR:fightTargets()) do if t == target then isTarget = true end end
  check(not isTarget, "...and is no Battler target meanwhile")
  smR:calmReactions()
  eq(target.react, nil, "switching the option off calms everyone at once")
  optionStore.wild_reacts = false
  target.reactUntil = 0
  smR:tick(smR.game)
  eq(target.react, nil, "Wild Reacts off: nobody reacts")
  optionStore.wild_reacts = nil
  fakeEngine.playerCell, fakeEngine.mapBounds = realCell, realBounds
  fakeEngine.playerIsRunning, fakeEngine.leadPartyMon = nil, nil
  REACT.minChance, REACT.maxChance = odds[1], odds[2]
end

-- ------- the Battler's fight called off: a parting shot (cry + lunge), a run, gone; and a
-- knocked-out or running Pokemon can never be walked into for a fresh battle
do
  local realCell, realBounds, realCry = fakeEngine.playerCell, fakeEngine.mapBounds, fakeEngine.playCry
  fakeEngine.mapBounds = function() return 40, 5 end
  local smR = SpawnManager.new(mod)
  smR:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local target
  for _, e in pairs(smR.entities) do target = target or e end
  local player = { x = target.cellX + 2, y = target.cellY, moving = false }
  fakeEngine.playerCell = function() return player end
  local cries = {}
  fakeEngine.playCry = function(species) cries[#cries + 1] = species end

  target.defeated = true
  eq(smR:entityAt(target.cellX, target.cellY), nil, "knocked out (0 HP, sinking): no longer met there")
  local inTargets = false
  for _, t in ipairs(smR:fightTargets()) do if t == target then inTargets = true end end
  check(not inTargets, "...nor fought")
  target.defeated = nil

  target.engaged = true
  check(smR:runAway(target), "the fight broken off: it sets off")
  eq(target.engaged, false, "...let go by the Battler")
  eq(smR:entityAt(target.cellX, target.cellY), nil, "running away: not met either")
  local startX = target.cellX
  smR:tick(smR.game)
  eq(target.facing, "right", "the parting shot: it turns to face the player")
  eq(#cries, 1, "...and cries")
  check(target.renderer == nil or (target.renderer.act and target.renderer.act.runLunge), "...lunging at them")
  local leaving = false
  for _ = 1, 400 do
    smR:tick(smR.game)
    if not smR.entities[target.id] or target.state == V.require("config").STATE.LEAVING then leaving = true break end
  end
  eq(#cries, 1, "one cry only")
  check(leaving, "then it runs off and leaves")
  check(target.cellX <= startX, "...away from the player (" .. startX .. " -> " .. target.cellX .. ")")
  fakeEngine.playerCell, fakeEngine.mapBounds, fakeEngine.playCry = realCell, realBounds, realCry
end

-- ------- a chaser left out on the path (its chase cut short) goes home; with Wild Reacts
-- off it fades away instead
do
  local saved = {}
  for _, k in ipairs({ "playerCell", "mapBounds", "terrainAt", "cellFree", "fieldBusy" }) do saved[k] = fakeEngine[k] end
  fakeEngine.mapBounds = function() return 40, 5 end
  -- grass x < 20, a path beyond it
  fakeEngine.terrainAt = function(x) if x < 20 then return "land" end return nil end
  fakeEngine.cellFree = function(x, y) return x >= 0 and y >= 0 and x < 40 and y < 5 end
  local player = { x = 39, y = 4, moving = false }
  fakeEngine.playerCell = function() return player end
  local smS = SpawnManager.new(mod)
  smS:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local stray
  for _, e in pairs(smS.entities) do stray = stray or e end
  -- it chased out onto the path, then the chase was cut short (no reaction running)
  stray.cellX, stray.cellY, stray.px, stray.py = 23, 2, 23 * 16, 2 * 16
  stray.chaseHome, stray.react, stray.fx = { x = 15, y = 2 }, nil, nil
  smS:tick(smS.game)
  check(stray.react and stray.react.mode == "return", "a stray on the path is sent home")
  for _ = 1, 600 do
    if not stray.react then break end
    smS:tick(smS.game)
  end
  check(stray.cellX < 20, "...it walked back onto its grass (" .. stray.cellX .. ")")
  eq(stray.chaseHome, nil, "...and forgot the way")
  eq(smS:get(stray.id), stray, "...still there")

  -- Wild Reacts off: nothing walks it home, so it fades out (once the field is free)
  stray.cellX, stray.px, stray.chaseHome = 25, 25 * 16, { x = 15, y = 2 }
  optionStore.wild_reacts = false
  fakeEngine.fieldBusy = function() return true end
  smS:tick(smS.game)
  local STATE = V.require("config").STATE
  eq(stray.state, STATE.AVAILABLE, "Wild Reacts off, the field busy: it waits")
  fakeEngine.fieldBusy = function() return false end
  smS:tick(smS.game)
  eq(stray.state, STATE.LEAVING, "...then it fades away, never stuck on the path")
  optionStore.wild_reacts = nil
  for k, v in pairs(saved) do fakeEngine[k] = v end
end

-- ------- under the sea (a Dive map): fish swim in as a shadow; everything is drawn whole
do
  local WaterLife = V.require("water_life")
  local saved = {}
  for _, k in ipairs({ "mapType", "terrainAt", "isWater", "mapBounds", "eggGroups", "heightDm", "playerCell", "tableFor" }) do
    saved[k] = fakeEngine[k]
  end
  fakeEngine.mapType = function() return 5 end
  fakeEngine.terrainAt = function() return "water" end
  fakeEngine.isWater = function() return true end
  fakeEngine.mapBounds = function() return 40, 5 end
  fakeEngine.tableFor = function() return { water = { rate = 4, slots = {} } } end
  local fish = true
  fakeEngine.eggGroups = function() if fish then return 12, 12 end return 2, 2 end
  fakeEngine.heightDm = function() return 5 end
  local player = { x = 200, y = 200, moving = false }
  fakeEngine.playerCell = function() return player end

  local smU = SpawnManager.new(mod)
  local wl = WaterLife.new(mod)
  smU.water = wl
  wl:onMapEntered("UNDERWATER_ROUTE124")
  smU:onMapEntered("UNDERWATER_ROUTE124", { world = { player = { cellX = -1, cellY = -1 } } })
  check(smU.underwater, "a Dive map")
  local any
  for _, e in pairs(smU.entities) do any = e break end
  check(any and any.renderer.presentation ~= "swimming", "an underwater Pokemon is drawn whole, not cut at a surface")

  smU:despawn(smU.order[1], { elsewhere = true })
  smU:tick(smU.game)
  local newcomer
  for _, e in pairs(smU.entities) do if e.fx then newcomer = e end end
  check(newcomer and newcomer.fx.mode == "swim" and newcomer.fx.kind == "land", "a fish swims in under the sea")
  if newcomer then
    eq(smU:entityAt(newcomer.cellX, newcomer.cellY), nil, "...and cannot be met before it has arrived")
    for _ = 1, 400 do smU:tick(smU.game) if not newcomer.fx then break end end
    eq(newcomer.fx, nil, "it arrives")
    eq(smU:entityAt(newcomer.cellX, newcomer.cellY), newcomer, "...and can be met")
    smU:despawn(newcomer.id, { animate = true })
    check(newcomer.fx and newcomer.fx.mode == "swim" and newcomer.fx.kind == "leave", "leaving, it swims off")
  end

  fish = false
  for _ = 1, 400 do smU:tick(smU.game) end
  smU:despawn(smU.order[1], { elsewhere = true })
  smU:tick(smU.game)
  local other
  for _, e in pairs(smU.entities) do if e.fx and e.fx.kind == "appear" then other = e end end
  check(other ~= nil and other.fx.mode == "fade", "a non-fish fades in under the sea (no surface to break)")

  for k, v in pairs(saved) do fakeEngine[k] = v end
end

-- ------- swimmers: they bob, leave a wake, and now and then dive and come up elsewhere
do
  local Config = V.require("config")
  local realT, realW, realPC = fakeEngine.terrainAt, fakeEngine.isWater, fakeEngine.playerCell
  local ripples = 0
  fakeEngine.startRipple = function() ripples = ripples + 1 end
  local smW = SpawnManager.new(mod)
  smW:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local e
  for _, x in pairs(smW.entities) do e = e or x end
  for id, x in pairs(smW.entities) do if x ~= e then smW:despawn(id) end end
  fakeEngine.terrainAt = function(_x, y) return y == 0 and "water" or "land" end
  fakeEngine.isWater = function() return true end
  fakeEngine.playerCell = function() return { x = 30, y = 30 } end
  e.terrain, e.cellX, e.cellY, e.px, e.py = "water", 2, 0, 32, 0

  -- the bob
  smW.ticks = 0
  e.diveIn = 9999
  smW:_swimLife(e)
  local b0 = e.renderer.bobDy
  smW.ticks = math.floor(Config.SWIM.bobTicks / 4)
  smW:_swimLife(e)
  check(b0 ~= e.renderer.bobDy and math.abs(e.renderer.bobDy) <= Config.SWIM.bobAmp, "a swimmer bobs, within bobAmp")
  -- ...and one that stands still for another reason (lured, startled, fighting) bobs too
  e.lured = { ticks = 9999, age = 0 }
  local bobs = {}
  for t = 1, Config.SWIM.bobTicks do
    smW.ticks = smW.ticks + 1
    smW:tick()
    bobs[string.format("%.2f", e.renderer.bobDy or 0)] = true
  end
  local n = 0
  for _ in pairs(bobs) do n = n + 1 end
  check(n > 4, "a lured swimmer keeps bobbing")
  for id, x in pairs(smW.entities) do if x ~= e then smW:despawn(id) end end -- (the ticks refilled)
  check(smW:_bobsStill(e), "...at the surface, no fx")
  e.fx = {}
  check(not smW:_bobsStill(e), "...not while arriving / leaving / diving")
  e.fx, e.lured = nil, nil
  e.rideBase = {}
  check(not smW:_bobsStill(e), "...not riding on its leader's back (the leader's bob carries it)")
  e.rideBase = nil
  e.vary = { podLeap = {} }
  check(not smW:_bobsStill(e), "...not leaping out of its pod")
  e.vary = nil

  -- a wake where a step set off
  e.moving, e.progress, e.fromX, e.fromY = true, 0, 2, 0
  smW:_wakeOnStep(e)
  eq(#e.wakes, 1, "a step on the water leaves a wake ring")
  eq(e.wakes[1].x, 32, "...on the tile it left")
  for _ = 1, Config.SWIM.wake.life do smW:_ageWakes(e) end
  eq(e.wakes, nil, "...which fades away")
  smW.underwater = true
  smW:_wakeOnStep(e)
  eq(e.wakes, nil, "under the sea: no wake (no surface)")
  smW.underwater, e.moving, e.progress = nil, false, nil

  -- the player right beside it: no dive yet
  fakeEngine.playerCell = function() return { x = 3, y = 0 } end
  e.diveIn = 1
  smW:_swimLife(e)
  eq(e.fx, nil, "it does not dive with the player right there")
  fakeEngine.playerCell = function() return { x = 30, y = 30 } end

  e.diveIn = 1
  smW:_swimLife(e)
  check(e.fx and e.fx.dive and e.fx.kind == "leave", "its time comes: it dives")
  check(e.rings ~= nil and ripples > 0, "...in rings and a ripple")
  eq(#smW:fightTargets(), 0, "a diving Pokemon is no Battler target")
  for _ = 1, Config.SWIM.dive.sinkTicks do smW:_stepDive(e) end
  check(e.fx.under and e.fx.under >= Config.SWIM.dive.underMin, "sunk: it stays under a while")
  eq(e.renderer.act and e.renderer.act.sink, 1, "...out of sight")
  eq(smW:entityAt(2, 0), nil, "...and nobody bumps into it there")
  e.fx.under = 1
  smW:_stepDive(e)
  check(e.fx and e.fx.kind == "appear" and not e.fx.dive, "then it surfaces like a new arrival")
  check(e.cellX ~= 2 and math.abs(e.cellX - 2) <= Config.SWIM.dive.hop and e.cellY == 0,
    "...on open water a few tiles off (" .. e.cellX .. "," .. e.cellY .. ")")
  eq(e.px, e.cellX * 16, "...drawn there")

  -- despawned while under: gone at once, nothing to watch leave
  e.fx = { kind = "leave", mode = "water", dive = true, under = 50, t = 0, n = 1 }
  smW:despawn(e.id, { animate = true })
  eq(smW.entities[e.id], nil, "despawned while under: removed at once")

  fakeEngine.terrainAt, fakeEngine.isWater, fakeEngine.playerCell = realT, realW, realPC
  fakeEngine.startRipple = nil
end
-- ------- ghosts: now and then they fade out and in again a few tiles off
do
  local Config = V.require("config")
  local realT, realPC, realST, realTN = fakeEngine.terrainAt, fakeEngine.playerCell, fakeEngine.speciesTypes,
    fakeEngine.typeName
  fakeEngine.terrainAt = function() return "land" end
  fakeEngine.playerCell = function() return { x = 30, y = 30 } end
  fakeEngine.speciesTypes = function(sp) if sp == 92 then return 7, 3 end return 0, 0 end
  fakeEngine.typeName = function(t) return ({ [0] = "NORMAL", [3] = "POISON", [7] = "GHOST" })[t] end
  local smG = SpawnManager.new(mod)
  smG:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local e
  for _, x in pairs(smG.entities) do e = e or x end
  for id, x in pairs(smG.entities) do if x ~= e then smG:despawn(id) end end
  e.terrain, e.cellX, e.cellY, e.px, e.py, e.fx, e.group = "land", 5, 5, 80, 80, nil, nil

  check(SpawnManager._isGhost(92) and not SpawnManager._isGhost(19), "Gastly is a ghost, Rattata is not")
  e.species = 19
  e.fadeIn = 1
  smG:_ghostLife(e)
  eq(e.fx, nil, "a Pokemon that is no ghost never fades")
  e.species = 92
  fakeEngine.playerCell = function() return { x = 6, y = 5 } end
  e.fadeIn = 1
  smG:_ghostLife(e)
  eq(e.fx, nil, "not with the player right beside it")
  fakeEngine.playerCell = function() return { x = 30, y = 30 } end
  e.fadeIn = 1
  smG:_ghostLife(e)
  check(e.fx and e.fx.ghost and e.fx.dive and e.fx.kind == "leave" and e.fx.mode == "fade", "its time comes: it fades out")
  eq(#smG:fightTargets(), 0, "...no Battler target meanwhile")
  for _ = 1, Config.GHOST_FADE.fadeTicks do smG:_stepDive(e) end
  check(e.fx.under and e.fx.under >= Config.GHOST_FADE.underMin, "faded: unseen a while")
  eq(e.renderer.alpha, 0, "...out of sight")
  eq(smG:entityAt(5, 5), nil, "...and nobody bumps into it")
  e.fx.under = 1
  smG:_stepDive(e)
  check(e.fx and e.fx.kind == "appear" and e.fx.mode == "fade" and not e.fx.dive, "then it fades in again")
  check((e.cellX ~= 5 or e.cellY ~= 5) and math.abs(e.cellX - 5) <= Config.GHOST_FADE.hop
    and math.abs(e.cellY - 5) <= Config.GHOST_FADE.hop, "...a few tiles off (" .. e.cellX .. "," .. e.cellY .. ")")
  eq(e.px, e.cellX * 16, "...drawn there")
  e.fx, e.group = nil, { leader = e.id, members = { e.id } }
  e.fadeIn = 1
  smG:_ghostLife(e)
  eq(e.fx, nil, "a group's leader stays (its members ride with it)")

  fakeEngine.terrainAt, fakeEngine.playerCell, fakeEngine.speciesTypes, fakeEngine.typeName = realT, realPC, realST, realTN
end

-- ------- group spacing by art size, and a pod at rest swimming round its leader
do
  local Config = V.require("config")
  local sp = Config.ECO.group.spread
  local function pmd(cw) return { isPmd = true, info = { walk = { cw = cw, ch = 40 }, gutter = 2 } } end
  eq(SpawnManager._groupSpread(pmd(4 + sp.base)), 1, "spread: art the slots were made for sits at the slots")
  eq(SpawnManager._groupSpread(pmd(4 + sp.base * 1.5)), 1.5, "spread: art 1.5x as wide sits 1.5x as far out")
  eq(SpawnManager._groupSpread(pmd(200)), sp.max, "spread: capped")
  eq(SpawnManager._groupSpread(pmd(12)), 1, "spread: small art never closer than the slots")
  local hgss = { imagePath = function() return "never/loaded.png" end, visualWidth = function() return 48 end }
  eq(SpawnManager._groupSpread(hgss), nil, "spread: an HGSS sheet not loaded yet is not loaded for it")

  -- the ring: evenly round the leader, centred on it, turning with time
  local L = { px = 160, py = 160, profile = { water = "leaper" } }
  local g = { spin = 1 }
  local ax, ay = SpawnManager.podPlace(1, 2, 0, g, L, 1)
  local bx, by = SpawnManager.podPlace(2, 2, 0, g, L, 1)
  check(math.abs((ax + bx) / 2 - 160) < 0.01 and math.abs((ay + by) / 2 - 160) < 0.01,
    "pod: two members opposite each other round the leader")
  local cx, cy, f1 = SpawnManager.podPlace(1, 2, Config.ECO.group.pod.lapTicks / 4, g, L, 1)
  check(math.abs(cx - ax) > 1 or math.abs(cy - ay) > 1, "pod: a quarter lap on, it has swum round")
  local wx = SpawnManager.podPlace(1, 1, 0, g, L, 2)
  eq(wx - 160, Config.ECO.group.pod.ring[1] * 2, "pod: bigger art swims a wider ring")
  check(f1 == "left" or f1 == "right" or f1 == "up" or f1 == "down", "pod: it faces along the ring")

  -- a pod of three on the water: the two others swim round, taking turns to leap
  local realPC, realIW = fakeEngine.playerCell, fakeEngine.isWater
  fakeEngine.playerCell = function() return { x = 0, y = 0, moving = false } end
  fakeEngine.isWater = function() return true end
  local sm = SpawnManager.new(mod)
  local pg = { leader = 1, members = { 1, 2, 3 }, social = "pod", spread = 1 }
  local leader = { id = 1, cellX = 10, cellY = 10, px = 160, py = 160, terrain = "water", state = "available",
    profile = { water = "leaper" }, group = pg, facing = "left", renderer = {} }
  sm.entities[1] = leader
  local mates = {}
  for k = 1, 2 do
    local m = { id = k + 1, rider = k, cellX = 10, cellY = 10, px = 160, py = 160, terrain = "water",
      state = "available", profile = { water = "leaper" }, group = pg, facing = "left",
      vary = SpawnManager._riderVary(), renderer = { presentation = "swimming" } }
    sm.entities[m.id] = m
    mates[k] = m
  end
  local ctx = {}
  local leaps, both, maxR = 0, false, 0
  local was = {}
  for t = 1, 1500 do
    sm.ticks = t
    for k, m in ipairs(mates) do
      sm:_tickRider(m, ctx)
      local up = m.vary.podLeap ~= nil
      if up and not was[k] then leaps = leaps + 1 end
      was[k] = up
      if t > 200 then
        local dx = (m.px - 160) / Config.ECO.group.pod.ring[1]
        local dy = (m.py - 160) / Config.ECO.group.pod.ring[2]
        maxR = math.max(maxR, math.sqrt(dx * dx + dy * dy))
      end
    end
    if was[1] and was[2] then both = true end
  end
  check(maxR > 0.8 and maxR < 1.3, ("pod: the others swim round the leader on its ring (%.2f)"):format(maxR))
  check(leaps >= 3, ("pod: leaping kinds jump out of the ring now and then (%d)"):format(leaps))
  check(not both, "pod: they take turns, never two in the air at once")
  -- mid-leap, the leader dives: the member ends its leap (back to its swimming art) and goes too
  local m = mates[1]
  if m.vary.podLeap then sm:_endPodLeap(m) end
  m.vary.leapAt = sm.ticks
  pg.leapBusy = 0
  local guard = 0
  repeat
    sm.ticks = sm.ticks + 1
    guard = guard + 1
    sm:_tickRider(m, ctx)
  until m.vary.podLeap or guard > 600
  eq(m.renderer.presentation, "land", "pod leap: its land art while in the air")
  sm:startDive(leader)
  check(m.vary.podLeap == nil and m.renderer.presentation == "swimming" and m.fx and m.fx.dive,
    "pod leap: the leader diving ends it, and it dives too")
  -- the leader on the move: no ring, they trail in their places
  m.fx, leader.fx = nil, nil
  leader.moving = true
  local m2 = mates[2]
  if m2.vary.podLeap then sm:_endPodLeap(m2) end
  sm.ticks = sm.ticks + 1
  for _ = 1, 40 do sm:_tickRider(m2, ctx) end
  local slot = Config.ECO.group.slots[2]
  local v = m2.vary
  check(math.abs(m2.px - (160 + slot[1] + v.jx + v.mx)) < 0.5, "pod on the move: members trail in their places")
  -- Wild Reacts off (no ctx): no ring either
  leader.moving = false
  pg.stillAt = -1000
  for _ = 1, 40 do sm.ticks = sm.ticks + 1 sm:_tickRider(m2, nil) end
  check(math.abs(m2.px - (160 + slot[1] + v.jx + v.mx)) < 0.5, "no ecology: the pod just sits in its places")
  -- by the shore: a spot over land is pulled in toward the leader
  pg.spread = 2.5
  leader.moving = true
  for _ = 1, 60 do sm.ticks = sm.ticks + 1 sm:_tickRider(m2, ctx) end
  eq(math.floor((m2.px + 8) / 16), 11, "a big pod's member sits out on the next tile over open water")
  fakeEngine.isWater = function(x) return x <= 10 end
  m2.vary.okc = nil
  for _ = 1, 60 do sm.ticks = sm.ticks + 1 sm:_tickRider(m2, ctx) end
  check(math.floor((m2.px + 8) / 16) <= 10, "by the shore: a member is never drawn out over the land")
  fakeEngine.playerCell, fakeEngine.isWater = realPC, realIW
end

-- ------- a huddle a player runs right past scatters, watches, and drifts back together
do
  local Config = V.require("config")
  local realRun, realCF, realBike = fakeEngine.playerIsRunning, fakeEngine.cellFree, fakeEngine.playerBiking
  local running = false
  fakeEngine.playerIsRunning = function() return running end
  fakeEngine.playerBiking = function() return false end
  fakeEngine.cellFree = function() return true end
  local sm = SpawnManager.new(mod)
  local hg = { leader = 1, members = { 1, 2, 3 }, social = "huddle", spread = 1 }
  local leader = { id = 1, cellX = 10, cellY = 10, px = 160, py = 160, terrain = "land", state = "available",
    profile = {}, group = hg, facing = "down", renderer = {} }
  sm.entities[1] = leader
  local mates = {}
  for k = 1, 2 do
    local m = { id = k + 1, rider = k, cellX = 10, cellY = 10, px = 160, py = 160, terrain = "land",
      state = "available", profile = {}, group = hg, facing = "down", vary = SpawnManager._riderVary(),
      renderer = {} }
    m.vary.millAt = math.huge -- (no milling about in this test)
    sm.entities[m.id] = m
    mates[k] = m
  end
  local ctx = { player = { x = 12, y = 10, moving = true } }
  local function home(m)
    local slot, v = Config.ECO.group.slots[m.rider], m.vary
    return 160 + slot[1] + v.jx + v.mx, 160 + slot[2] + v.jy + v.my
  end
  local function off(m) local hx, hy = home(m) return math.sqrt((m.px - hx) ^ 2 + (m.py - hy) ^ 2) end
  sm.ticks = 0
  for _ = 1, 30 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m, ctx) end end
  check(off(mates[1]) < 0.5 and off(mates[2]) < 0.5, "huddle: a walker going by leaves it be")
  running = true
  for _ = 1, 30 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m, ctx) end end
  local hc = Config.ECO.group.huddle
  check(off(mates[1]) >= hc.dist[1] - 0.5 and off(mates[2]) >= hc.dist[1] - 0.5,
    ("huddle: a runner going by scatters it (%.1f, %.1f px)"):format(off(mates[1]), off(mates[2])))
  check(mates[1].px < home(mates[1]) + 1 and mates[2].px < home(mates[2]) + 1,
    "...away from the side the player passed on")
  check(mates[1].facing == "right" and mates[2].facing == "right", "...and they watch the way the player went")
  -- gone by: after the regroup time they drift back to their places
  ctx.player = { x = 20, y = 10, moving = false }
  hg.scatterUntil = sm.ticks
  for _ = 1, 60 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m, ctx) end end
  check(off(mates[1]) < 0.5 and off(mates[2]) < 0.5, "huddle: later it drifts back together")
  -- Wild Reacts off: no scatter
  ctx.player = { x = 12, y = 10, moving = true }
  for _ = 1, 30 do sm.ticks = sm.ticks + 1 for _, m in ipairs(mates) do sm:_tickRider(m, nil) end end
  check(off(mates[1]) < 0.5, "huddle: no ecology, no scatter")
  fakeEngine.playerIsRunning, fakeEngine.cellFree, fakeEngine.playerBiking = realRun, realCF, realBike
end

-- ------- companions of another species (profile `escort`): one Pokemon, the leader; the rest
-- ride / cling / buzz round it, and scatter when it is gone
do
  local Config = V.require("config")
  local realSFN, realPC = fakeEngine.speciesForNational, fakeEngine.playerCell
  fakeEngine.speciesForNational = function(d) if d == 978 then return 999 end return nil end
  fakeEngine.playerCell = function() return { x = 40, y = 40, moving = false } end
  local sm = SpawnManager.new(mod)
  sm.mapId = "ROUTE_1"
  local ok, lead = sm:_place("land", { x = 2, y = 0 }, { species = 999, level = 30, personality = 1 }, true)
  check(ok and lead, "a leader is out")
  lead.fx = nil
  lead.renderer = { headLift = function() return 40 end, visualWidth = function() return 48 end, bobDy = 2 }
  local esc = { dex = 978, count = { 1, 1 }, place = "ride", level = { -4, 0 } }
  eq(sm:_spawnGroup(lead, esc), 1, "a Dondozo comes with one Tatsugiri")
  local mid = lead.group.members[2]
  local t = sm.entities[mid]
  check(t and t.rider and t.group == lead.group and lead.group.escort == esc, "...a member of its group")
  check(t.level >= 26 and t.level <= 30, "...at its own level (" .. tostring(t.level) .. ")")
  local inView = 0
  for _, e in pairs(sm.entities) do if e.state == "available" and not e.rider then inView = inView + 1 end end
  eq(inView, 1, "the pair counts as one Pokemon: the leader")
  t.fx = nil
  t.renderer = { presentation = "swimming", isPmd = true, swimming = true }
  lead.facing = "left"
  sm.ticks = 10
  sm:_tickRider(t, {})
  local up = 40 * Config.ECO.group.rideAt
  check(t.px == lead.px and t.py == lead.py + 1, "riding: on its leader's tile, drawn after it")
  check(t.renderer.act and t.renderer.act.ecoRide and math.abs(t.renderer.act.dy - (-up + 2)) < 0.01,
    "...lifted up onto its back, bobbing with it")
  check(t.renderer.act.dx < 0, "...toward its head (it faces left)")
  check(t.renderer.presentation == "land" and t.renderer.swimming == false, "...drawn whole, not cut at a waterline")
  eq(t.facing, "left", "...facing its leader's way")
  lead.renderer.act = { sink = 0.6 }
  sm:_tickRider(t, {})
  eq(t.renderer.act.sink, 0.6, "its leader going under: so does it, on its back")
  lead.renderer.act = nil
  -- the leader met (battled / gone): the rider lets go and scatters
  sm:despawn(lead.id)
  check(not t.rider and not t.group, "the leader gone: it is on its own")
  check(not (t.renderer.act and t.renderer.act.ecoRide) and t.renderer.presentation == "swimming"
    and t.renderer.swimming == true, "...off its back, its own look again")
  check(t.runAway ~= nil, "...and it scatters")
  -- no such species in this game (no National Dex): no group at all
  local ok2, lone = sm:_place("land", { x = 4, y = 0 }, { species = 999, level = 30, personality = 2 }, true)
  eq(ok2 and sm:_spawnGroup(lone, { dex = 9999, count = { 1, 2 } }), 0, "a companion this game lacks: it comes alone")
  eq(lone.group, nil, "...no group")
  fakeEngine.speciesForNational, fakeEngine.playerCell = realSFN, realPC
end

-- ------- a sea bird up from its dive stays on the water with its catch (SpawnManager:diverSurface)
do
  local Config = V.require("config")
  local savedKeys = { "tableFor", "eggGroups", "heightDm", "playerCell", "repelAllows", "mapBounds", "terrainAt",
                      "isWater", "isFlying" }
  local saved = {}
  for _, k in ipairs(savedKeys) do saved[k] = fakeEngine[k] end
  local player = { x = 30, y = 30, moving = false }
  fakeEngine.playerCell = function() return player end
  fakeEngine.isFlying = nil
  local sm = SpawnManager.new(mod)
  sm:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  -- this water's tables: a fish (129, Water 2, small) and something that is not one (500)
  local fishTables = { land = { rate = 10, slots = {} },
                       water = { slots = { { species = 129, minLevel = 10, maxLevel = 15 }, { species = 500, minLevel = 20 } } } }
  fakeEngine.tableFor = function() return fishTables end
  fakeEngine.eggGroups = function(s) if s == 129 then return 12, 12 end return 1, 1 end
  fakeEngine.heightDm = function() return 9 end
  local bird = { species = 999, entry = { species = 999, minLevel = 25, maxLevel = 27 }, cellX = 2, cellY = 5 }
  local before = sm:count()
  check(sm:diverSurface(bird), "diverSurface: a sea bird up from its dive stays on the water")
  eq(sm:count(), before + 1, "...one more wild Pokemon")
  local d = sm:entityAt(2, 5)
  check(d ~= nil and d.species == 999 and d.terrain == "water", "...a real WATER spawn of its species on the diver's cell")
  check(d and d.level >= 25 and d.level <= 27, "...at one of its table levels")
  check(d and d.caught and d.caught.species == 129 and d.caught.level >= 10 and d.caught.level <= 15,
    "...carrying its catch: a fish of this water at one of its levels")
  eq(d and d.skyStay, Config.FLYERS.dive.stayTicks, "...staying `stayTicks`")
  check(d and d.noFight == true, "...and marked noFight")
  check(d and d.fx == nil and d.state == "available", "...no arrival fx: already there, available")
  local inList = false
  for _, t in ipairs(sm:fightTargets()) do if t == d then inList = true end end
  check(not inList, "fightTargets leaves it be (the partner's Battler never picks it)")
  if d then
    d.noFight = nil
    local without = false
    for _, t in ipairs(sm:fightTargets()) do if t == d then without = true end end
    check(without, "...and that is noFight's doing (without it, it would be a target)")
    d.noFight = true
  end
  -- refusals: nothing placed
  local n = sm:count()
  check(not sm:diverSurface({ species = 999, entry = bird.entry, cellX = 2, cellY = 5 }), "its cell taken: it does not stay")
  check(not sm:diverSurface({ species = 999, entry = { species = 999 }, cellX = 3, cellY = 5 }), "no table levels: it does not stay")
  check(not sm:diverSurface({ species = 999, entry = bird.entry }), "no cell known: it does not stay")
  check(not sm:diverSurface(nil), "no bird: nothing")
  optionStore.enabled = false
  check(not sm:diverSurface({ species = 999, entry = bird.entry, cellX = 3, cellY = 5 }), "Show Wild Mons off: it does not stay")
  optionStore.enabled = true
  fakeEngine.repelAllows = function() return false end
  check(not sm:diverSurface({ species = 999, entry = bird.entry, cellX = 3, cellY = 5 }), "Repel keeps it away")
  fakeEngine.repelAllows = saved.repelAllows
  fishTables.water.slots = { { species = 500, minLevel = 20 } }
  check(not sm:diverSurface({ species = 999, entry = bird.entry, cellX = 3, cellY = 5 }), "no fish in this water: it does not stay")
  eq(sm:count(), n, "...none of those placed anything")
  -- its stay: it fights to keep its catch, then flies off
  local fought = false
  if d then
    for _ = 1, Config.FLYERS.dive.stayTicks do
      sm:tick(sm.game)
      if d.renderer.act and d.renderer.act.fishFight then fought = true end
      if d.state ~= "available" then break end
    end
    check(fought, "on the water it fights to keep its catch (act.fishFight)")
    eq(d.skyStay, nil, "...its stay runs out")
    eq(d.state, "leaving", "...and it leaves")
    check(not (d.renderer.act and d.renderer.act.fishFight), "...the fight pose cleared")
  end

  -- ------- landFromSky: a sea bird comes down on the water first, else the land; a swapped-in
  -- non-flyer appears the usual way
  fakeEngine.tableFor = function() return { land = { rate = 10, slots = {} }, water = { rate = 4, slots = {} } } end
  fakeEngine.mapBounds = function() return 6, 3 end
  fakeEngine.terrainAt = function(_, y) return y == 0 and "land" or "water" end
  fakeEngine.isWater = function(_, y) return y >= 1 end
  local sm2 = SpawnManager.new(mod)
  sm2:onMapEntered("ROUTE_1", { world = { player = { cellX = -1, cellY = -1 } } })
  local planned = {}
  local canFly = true
  sm2.sky = { cam = { x = 0, y = 0 }, canFly = function() return canFly end,
              planLanding = function(_, e, from) planned[#planned + 1] = { e = e, from = from } return { kind = "land", stub = true } end }
  fakeEngine.isFlying = function(s) return s == 999 end
  V.require("sky_flyers")._resetFlies()
  local seaBird = { species = 999, entry = { species = 999, sea = true, minLevel = 8, maxLevel = 8 }, x = 50, y = -20, h = 1 }
  check(sm2:landFromSky(seaBird), "landFromSky: a sea bird comes down")
  local p1 = planned[1]
  check(p1 and p1.e.terrain == "water", "...onto the water first")
  check(p1 and p1.from.x == 50 and p1.from.y == -20 and p1.from.h == 1, "...planLanding from where the bird was")
  check(p1 and p1.e.fx and p1.e.fx.stub, "...its fx is that landing plan")
  check(p1 and p1.e.level == 8, "...at its table level")
  local landBird = { species = 999, entry = { species = 999, minLevel = 8, maxLevel = 8 }, x = 50, y = -20, h = 1 }
  check(sm2:landFromSky(landBird), "a land bird comes down")
  check(planned[2] and planned[2].e.terrain == "land", "...onto the land")
  canFly = false
  local m = sm2:count()
  check(sm2:landFromSky(landBird), "another mod swapped in a non-flyer: it still comes")
  eq(#planned, 2, "...not by air")
  local newest = sm2.entities[sm2.order[#sm2.order]]
  check(sm2:count() == m + 1 and newest and newest.fx and newest.fx.kind == "appear", "...it appears the usual way")
  canFly = true
  fakeEngine.repelAllows = function() return false end
  check(not sm2:landFromSky(landBird), "Repel keeps it up in the sky")
  fakeEngine.repelAllows = saved.repelAllows
  check(not sm2:landFromSky({ species = 999, entry = landBird.entry, h = 1 }), "a bird with no place: it stays up")

  -- ------- skyAttack: the free cell beside the player nearest its perch, swooping off it
  local EcoProfile = V.require("eco_profile")
  local realOf, realLead, realCF, realMT, realBST = EcoProfile.of, fakeEngine.leadPartyMon, fakeEngine.cellFree,
    fakeEngine.mapType, fakeEngine.baseStatTotal
  EcoProfile.of = function() return { temper = "aggressive", social = "solo" } end
  fakeEngine.leadPartyMon = function() return { level = 5, species = 1 } end
  fakeEngine.cellFree = function() return true end
  fakeEngine.mapType = function() return 3 end
  fakeEngine.isWater = function() return false end
  local pounces = {}
  sm2.sky.planPounce = function(_, e, spot) pounces[#pounces + 1] = { e = e, spot = spot } return { kind = "land", pounce = true } end
  sm2._mapTypeOf = nil
  player.x, player.y = 20, 2
  local perch = { x = 24, y = 1, lift = 6 }
  local hawk = { species = 999, entry = { species = 999, minLevel = 30, maxLevel = 30 }, perch = perch }
  local hit = false
  for _ = 1, 20 do if sm2:skyAttack(hawk) then hit = true break end end
  check(hit, "skyAttack (stub sky): an aggressive bird comes down")
  local pc = pounces[1]
  check(pc and pc.e.cellX == 21 and pc.e.cellY == 2, "...on the cell beside the player on its perch's side")
  check(pc and pc.spot == perch, "...planPounce off its own perch")
  check(pc and pc.e.skyAttacker == true and pc.e.fx and pc.e.fx.pounce, "...marked skyAttacker, its fx the pounce plan")
  check(pc and pc.e.terrain == "land", "...a land spawn")
  fakeEngine.cellFree = function() return false end
  local none = false
  for _ = 1, 20 do if sm2:skyAttack(hawk) then none = true end end
  check(not none, "no free cell beside the player: it does not attack")
  fakeEngine.cellFree = function() return true end
  check(not sm2:skyAttack({ species = 999, entry = hawk.entry }), "a bird with no perch: no attack")
  EcoProfile.of, fakeEngine.leadPartyMon, fakeEngine.cellFree, fakeEngine.mapType, fakeEngine.baseStatTotal =
    realOf, realLead, realCF, realMT, realBST
  for _, k in ipairs(savedKeys) do fakeEngine[k] = saved[k] end
  V.require("sky_flyers")._resetFlies()
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("spawn_manager_unit_test: all passed")
