-- Run: lua tests/sky_flyers_unit_test.lua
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

math.randomseed(7)

local fake = {}
local optionStore = { sprite_style = "pokemmo" }
local mod = {
  id = "wilds_of_hoenn",
  options = { get = function(_, k) return optionStore[k] end },
  read = function() return nil end,
}
local modules = { engine_patch = fake }
local V = { path = ".", mod = mod }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end

-- species: 10 Taillow (Normal/Flying), 11 Wingull (Water/Flying), 12 Zigzagoon (Normal)
-- 13 Gyarados (Water/Flying, but it does not fly), 14 Mantine (Water/Flying, no bird)
local TYPES = { [10] = { 0, 2 }, [11] = { 11, 2 }, [12] = { 0, 0 }, [13] = { 11, 2 }, [14] = { 11, 2 } }
local NAT = { [10] = 276, [11] = 278, [12] = 263, [13] = 130, [14] = 226 }
local tables = {
  ROUTE_104 = { land = { slots = { { species = 12 }, { species = 10 }, { species = 10 } } },
                water = { slots = { { species = 11 }, { species = 13 } } } },
  ROUTE_102 = { land = { slots = { { species = 12 } } } },
  PETALBURG = nil,
}
local mapType, neighbours, weather = 3, {}, 0
local player = { x = 0, y = 0, moving = false }
fake.tableFor = function(id) return tables[id] end
fake.isFlying = function(s) local t = TYPES[s] return t and (t[1] == 2 or t[2] == 2) or false end
fake.isWaterType = function(s) local t = TYPES[s] return t and (t[1] == 11 or t[2] == 11) or false end
fake.speciesTypes = function(s) local t = TYPES[s] or { 0, 0 } return t[1], t[2] end
fake.mapType = function() return mapType end
fake.skyAllowed = function() return mapType == 1 or mapType == 2 or mapType == 3 or mapType == 6 end
fake.neighbourMapIds = function() return neighbours end
fake.weatherId = function() return weather end
fake.nationalFor = function(s) return NAT[s] end
-- Pokedex heights (dm, by internal species id): Gyarados is far too big to be a bird
local HEIGHT = { [10] = 3, [11] = 6, [12] = 4, [13] = 65, [14] = 21 }
fake.heightDm = function(s) return HEIGHT[s] end
fake.mapBounds = function() return 30, 20 end
-- a row of tree crowns along y = 2, open water for x >= 20
fake.isWall = function(_, y) return y == 2 end
fake.coversActors = function(_, y) return y == 2 end
fake.isWater = function(x) return x >= 20 end
fake.objectOn = function() return false end
fake.isWarpCell = function() return false end
fake.signCells = function() return {} end
local ripples = 0
fake.startRipple = function() ripples = ripples + 1 return true end
local cries = 0
fake.playCry = function() cries = cries + 1 return true end
fake.playerIsRunning = function() return false end
fake.viewSize = function() return 480, 320 end
fake.playerCell = function() return player end

local SkyFlyers = V.require("sky_flyers")
local FlightPath = V.require("flight_path")
local Config = V.require("config")

-- ------- which species: the Flying types of the map, sea birds marked
do
  local pool = SkyFlyers.poolFor("ROUTE_104")
  local by = {}
  for _, e in ipairs(pool) do by[e.species] = e end
  check(by[10] and by[11] and not by[12], "only Flying types (Taillow, Wingull; not Zigzagoon)")
  check(not by[13], "never a Flying type that does not fly (Gyarados)")
  check(not SkyFlyers.flies(13) and SkyFlyers.flies(10), "flies(): Taillow yes, Gyarados no")
  do -- the flyer audit: Charizard is no bird, Dragonite (its Special0 glide) is
    local savedNat, savedFly = fake.nationalFor, fake.isFlying
    fake.nationalFor = function(s) if s == 20 then return 6 elseif s == 21 then return 149 end return savedNat(s) end
    fake.isFlying = function(s) return s == 20 or s == 21 or savedFly(s) end
    check(not SkyFlyers.flies(20), "flies(): never Charizard (ruled out by the audit)")
    check(SkyFlyers.flies(21), "flies(): Dragonite does")
    fake.nationalFor, fake.isFlying = savedNat, savedFly
  end
  eq(by[10].weight, 2, "weighted by how many slots it has")
  check(by[11].sea and not by[10].sea, "Wingull is a sea bird (water slot, Water type), Taillow is not")
  mapType, neighbours = 1, { "ROUTE_104" }
  local town = SkyFlyers.poolFor("PETALBURG")
  check(#town == 2, "a town (no table) takes the Flying types of the routes joined to it")
  mapType, neighbours = 3, { "ROUTE_104" }
  check(#SkyFlyers.poolFor("ROUTE_102") == 2, "a route without flyers borrows its neighbours'")
  neighbours = {}
end

-- ------- open sky only
do
  local sky = SkyFlyers.new(mod)
  mapType = 8
  sky:onMapEntered("HOUSE")
  check(not sky.allowed, "no birds indoors")
  mapType = 3
  sky:onMapEntered("ROUTE_104")
  check(sky.allowed, "a route: birds")
  eq(sky.perches, nil, "...but no perching in the wild")
  mapType, neighbours = 1, { "ROUTE_104" }
  sky:onMapEntered("TOWN")
  check(sky.perches and sky.perches:count() > 0, "a town: roofs, trees and signs to perch on")
  mapType, neighbours = 3, {}
  optionStore.flyers = false
  sky:onOptionChanged("ROUTE_104")
  check(not sky.allowed and sky:count() == 0, "Flying Mons off: none")
  optionStore.flyers = nil
end

-- ------- in play: passers, perchers and divers come, birds never pile up
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local actors = {}
  sky:collectActors(actors, 0, 0) -- the camera: the view is (0, 0) .. (480, 320) = 30 x 20 cells
  player.x, player.y = 0, 19
  local seen, maxAt = {}, 0
  for _ = 1, 60 * 120 do
    sky:tick()
    for _, b in ipairs(sky.birds) do seen[b.kind] = true end
    maxAt = math.max(maxAt, sky:count("passer"))
  end
  check(seen.passer, "birds pass overhead")
  check(not seen.perch, "no ambient perching on a route")
  check(seen.dive, "sea birds dive")
  check(maxAt <= Config.FLYERS.passer.max, "never more passers than the cap")
  check(ripples > 0, "a dive splashes (engine ripple)")
  actors = {}
  sky:collectActors(actors, 0, 0)
  for _, a in ipairs(actors) do
    if a.kind == "sky_mon" or a.kind == "sky_mon_far" then
      check(a.priority == 1, "a bird is drawn above roofs and tree crowns") break
    end
  end
  sky:onMapExited()
  eq(sky:count(), 0, "leaving the map clears the sky")
end

-- ------- in a town birds come to perch; a perched bird flies off when the player walks up
do
  local sky = SkyFlyers.new(mod)
  mapType, neighbours = 1, { "ROUTE_104" }
  sky:onMapEntered("TOWN")
  sky:collectActors({}, 0, 0)
  player.x, player.y = 0, 19
  local bird
  for _ = 1, 60 * 60 do
    sky:tick()
    for _, b in ipairs(sky.birds) do if b.kind == "perch" and b.sitting then bird = b end end
    if bird then break end
  end
  check(bird ~= nil, "a bird settles on a perch")
  if bird then
    local spot = bird.perch
    check(sky.taken[spot] == bird, "...and holds that perch")
    eq(bird.pose, "stand", "...wings folded (its standing art, no flapping)")
    player.x, player.y = spot.x, spot.y + 1
    sky:tick() sky:tick()
    check(not bird.sitting, "the player comes close: it takes off")
    check(sky.taken[spot] == nil, "...and frees the perch")
  end
  -- an aggressive one may come down at the player instead (SpawnManager:skyAttack)
  local asked = 0
  sky.onAttack = function() asked = asked + 1 return true end
  player.x, player.y = 0, 19
  local b2
  for _ = 1, 60 * 60 do
    sky:tick()
    for _, b in ipairs(sky.birds) do if b.kind == "perch" and b.sitting then b2 = b end end
    if b2 then break end
  end
  if b2 then
    local spot = b2.perch
    player.x, player.y = spot.x, spot.y + 1
    sky:tick()
    eq(asked, 1, "the player comes close: asked once whether it attacks")
    local still = false
    for _, b in ipairs(sky.birds) do if b == b2 then still = true end end
    check(not still and sky.taken[spot] == nil, "...it does: the ambient bird is gone, its perch free")
    -- one that does not attack flies off as before, asked only once
    sky.onAttack = function() asked = asked + 1 return false end
    player.x, player.y = 0, 19
    local b3
    for _ = 1, 60 * 60 do
      sky:tick()
      for _, b in ipairs(sky.birds) do if b.kind == "perch" and b.sitting then b3 = b end end
      if b3 then break end
    end
    if b3 then
      player.x, player.y = b3.perch.x, b3.perch.y + 1
      sky:tick() sky:tick() sky:tick()
      check(asked == 2 and not b3.sitting, "...it does not: it takes off, asked only once")
    end
  else
    check(false, "a second bird perched")
  end
  sky.onAttack = nil
  player.x, player.y = 0, 19
  mapType, neighbours = 3, {}
end

-- ------- a wild Flying-type Pokemon arriving by air
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local renderer = V.require("renderer_factory").new(mod, 276, false, "pokemmo", "land")
  local e = { id = 5, cellX = 4, cellY = 8, dex = 276, renderer = renderer, isFlyer = true }
  check(sky:canFly(e), "a Flying type may arrive by air")
  check(not sky:canFly({ isFlyer = true, roamer = true }), "never the roaming legendary")
  check(not sky:canFly({ isFlyer = false }), "never a ground species")
  local fx = sky:planArrival(e)
  eq(fx.kind, "land", "an arrival")
  local first = FlightPath.current(fx.plan)
  check(first.type == "fly" and first.from.h >= 0.55, "it starts mid or high up")
  local ticks = 0
  while not sky:stepFlight(fx) do ticks = ticks + 1 if ticks > 2000 then break end end
  check(ticks < 2000, "it lands")
  check(math.abs(fx.view.x - 64) < 1e-6 and math.abs(fx.view.y - 128) < 1e-6, "...on its own cell")
  eq(fx.view.h, 0, "...on the ground")
  SkyFlyers.restore(fx.view)
  eq(renderer.presentation, "land", "its ground art is back")

  -- a water spawn (Wingull on the sea) flies in with its standing art, not its swimming one
  local swimR = V.require("renderer_factory").new(mod, 278, false, "pokemmo", "swimming")
  local we = { id = 6, cellX = 4, cellY = 8, dex = 278, renderer = swimR, isFlyer = true, terrain = "water" }
  local wfx = sky:planArrival(we)
  local flying
  for _ = 1, 2000 do
    if sky:stepFlight(wfx) then break end
    if wfx.view.h > 0.3 and swimR.presentation ~= "land" then flying = flying or swimR.presentation end
  end
  check(flying == nil, "a bird off the water flies with its land art, never a waterline-cut sheet (" .. tostring(flying) .. ")")
  SkyFlyers.restore(wfx.view)
  eq(swimR.presentation, "swimming", "...and swims again once it is down")

  -- by way of a perch: forced -- never in the wild, only where there are town perches
  local saved = Config.FLYERS.land.perchChance
  Config.FLYERS.land.perchChance = 1
  local e2 = { id = 6, cellX = 5, cellY = 4, dex = 276, renderer = renderer, isFlyer = true }
  local wild = sky:planArrival(e2)
  eq(#wild.plan.phases, 1, "on a route it swoops straight onto its own (reachable) cell")
  mapType, neighbours = 1, { "ROUTE_104" }
  sky:onMapEntered("TOWN")
  mapType, neighbours = 3, {}
  local fx2 = sky:planArrival(e2)
  local types = {}
  for _, ph in ipairs(fx2.plan.phases) do types[#types + 1] = ph.type end
  eq(table.concat(types, ","), "fly,sit,hop", "a perch near its cell: fly to it, sit, hop down")
  local perch = fx2.view.perch
  check(perch and sky.taken[perch] == e2, "...holding the perch meanwhile")
  local n = 0
  while not sky:stepFlight(fx2) do n = n + 1 if n > 5000 then break end end
  check(perch and sky.taken[perch] == nil, "...and freeing it once down")
  Config.FLYERS.land.perchChance = saved

  local dep = sky:planDeparture(e)
  eq(dep.kind, "leave", "a departure")
  local last = dep.plan.phases[#dep.plan.phases]
  check(last.to.h >= 0.55 and last.fadeOut, "it climbs away mid or high, fading at the end")
end

-- ------- Wild Ecology: a sea bird fishing, a flock flying together
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local swimR = V.require("renderer_factory").new(mod, 278, false, "pokemmo", "swimming")
  local e = { id = 7, cellX = 22, cellY = 8, dex = 278, renderer = swimR, isFlyer = true, terrain = "water" }
  local fx = sky:planFishing(e, 25, 9)
  eq(fx.kind, "land", "fishing: it comes down on the water at the end")
  local types = {}
  for _, ph in ipairs(fx.plan.phases) do types[#types + 1] = ph.type end
  eq(table.concat(types, ","), "fly,fly,sink,under,rise", "...up, a plunge, under, up again")
  local first = fx.plan.phases[1]
  check(first.from.x == 22 * 16 and first.from.h == 0 and first.to.h > 0, "...taking off from where it sat")
  local splashes, highest, hidden = 0, 0, false
  for _ = 1, 2000 do
    if sky:stepFlight(fx) then break end
    local ev = fx.plan._s and fx.plan._s.events
    if ev and ev[1] == "splash" then splashes = splashes + 1 end
    highest = math.max(highest, fx.view.h or 0)
    if fx.view.hidden then hidden = true end
  end
  eq(splashes, 2, "...a splash going in and one coming out")
  check(highest > 0.1 and highest <= Config.ECO.fish.h + 1e-6, "...a low climb, not off into the sky")
  check(hidden, "...out of sight a moment under the water")
  check(math.abs(fx.view.x - 25 * 16) < 1e-6 and math.abs(fx.view.y - 9 * 16) < 1e-6, "...up where it went in")
  SkyFlyers.restore(fx.view)
  eq(swimR.presentation, "swimming", "...swimming again")

  -- a flock: each member follows the leader's flight at its own place, a little behind
  local renderer = V.require("renderer_factory").new(mod, 276, false, "pokemmo", "land")
  local lead = { id = 8, cellX = 4, cellY = 8, px = 64, py = 128, dex = 276, renderer = renderer, isFlyer = true }
  local arr = sky:planArrival(lead)
  local m = { id = 9, cellX = 4, cellY = 8, px = 57, py = 125, dex = 276, renderer = renderer, isFlyer = true }
  local fol = sky:planFollow(arr, m, -7, -3, 10)
  eq(fol.kind, "land", "a member comes down with its leader")
  local lp, mp = arr.plan.phases[#arr.plan.phases], fol.plan.phases[#fol.plan.phases]
  check(mp.to.x == lp.to.x - 7 and mp.to.y == lp.to.y - 3, "...onto its own place in the flock")
  eq(fol.plan.phases[1].n, arr.plan.phases[1].n + 10, "...a moment behind it")
  check(fol.plan.phases[1] ~= arr.plan.phases[1] and fol.plan.phases[1].from ~= arr.plan.phases[1].from,
    "...on its own copy of the path")
  local dep = sky:planDeparture(lead)
  local fdep = sky:planFollow(dep, m, -7, -3, 12)
  eq(fdep.kind, "leave", "a member takes off after its leader")
  eq(fdep.plan.phases[1].type, "sit", "...sitting a moment first")
  eq(fdep.plan.phases[1].n, 12, "...for its lag")
  check(fdep.plan.phases[2].from.x == dep.plan.phases[1].from.x - 7, "...then off from its own place")
  sky:onMapExited()
end

-- ------- overhead passers: rare, one at a time, across the TOP of the screen on an arc
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local cam = { x = 160, y = 320 }
  sky:collectActors({}, cam.x, cam.y)
  player.x, player.y = 25, 35
  local vw, vh = fake.viewSize()
  local band = Config.FLYERS.passer.band * vh
  local worst, maxN, passers, straight = -1e9, 0, 0, false
  local seenIds = {}
  for t = 1, 60 * 240 do
    sky.timers.perch, sky.timers.dive = 99999, 99999
    sky:tick()
    -- the view scrolls a little now and then (the player walking)
    if t % 40 == 0 then cam.x = cam.x + 16 end
    local actors = {}
    sky:collectActors(actors, cam.x, cam.y)
    local n = 0
    for _, b in ipairs(sky.birds) do
      if b.kind == "passer" then
        n = n + 1
        if not seenIds[b.id] then
          seenIds[b.id] = true
          passers = passers + 1
          if (b.plan.phases[1].curve or 0) == 0 then straight = true end
        end
        local p = FlightPath.look(b.h).parallax
        local _, sy = FlightPath.toScreen(b.x, b.y, p, cam.x, cam.y, vw, vh)
        worst = math.max(worst, sy + 16) -- its feet
      end
    end
    maxN = math.max(maxN, n)
  end
  check(passers >= 2 and passers <= 9, "4 minutes: a few passers, not a flock (" .. passers .. ")")
  eq(maxN, 1, "never more than one overhead at a time")
  check(worst <= band + 0.5, ("their feet stay in the top band of the screen (lowest %.0f, band %.0f)"):format(worst, band))
  check(not straight, "never a straight line: always an arc")
end

-- ------- a passer moves in perspective with the view: not held in the top band
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 160, 320)
  sky.timers.perch, sky.timers.dive = 99999, 99999
  local passer
  for _ = 1, 60 * 120 do
    sky:tick()
    sky:collectActors({}, 160, 320)
    for _, b in ipairs(sky.birds) do if b.kind == "passer" then passer = b end end
    if passer then break end
  end
  check(passer ~= nil, "a passer came by")
  if passer then
    local vw, vh = fake.viewSize()
    local p = FlightPath.look(passer.h).parallax
    local function screenY(camY)
      sky:collectActors({}, 160, camY)
      local _, sy = FlightPath.toScreen(passer.x, passer.y, p, 160, camY, vw, vh)
      return sy + 16
    end
    local still = screenY(320)
    local walkedUp = screenY(320 - 64)
    check(math.abs((walkedUp - still) - 64 * p) < 0.5, ("walking up 4 tiles moves it down the screen at its parallax (%.1f px)"):format(walkedUp - still))
    check(walkedUp > Config.FLYERS.passer.band * vh, "...past the top band (no longer held in it)")
    local walkedDown = screenY(320 + 64)
    check(walkedDown < still - 64 * p + 0.5, "walking down carries it up and off the top")
  end
end

-- ------- Flying Mons: birds high and lower overhead; Off takes them all away; old saves
do
  local function run(minutes)
    local sky = SkyFlyers.new(mod)
    sky:onMapEntered("ROUTE_104")
    sky:collectActors({}, 160, 320)
    local high, low = 0, 0
    local seen = {}
    for _ = 1, 60 * 60 * minutes do
      sky.timers.perch, sky.timers.dive = 99999, 99999
      sky:tick()
      sky:collectActors({}, 160, 320)
      for _, b in ipairs(sky.birds) do
        if b.kind == "passer" and not seen[b.id] then
          seen[b.id] = true
          if b.high then high = high + 1 else low = low + 1 end
        end
      end
    end
    return high, low, sky
  end
  optionStore.flyers = true
  local highOn, low, sky = run(8)
  check(highOn > 0, "On: some fly high overhead (" .. highOn .. ")")
  check(low > 0, "...and lower ones too (" .. low .. ")")
  optionStore.flyers = false
  sky:onOptionChanged("ROUTE_104")
  eq(sky:count(), 0, "Off: every bird goes")
  optionStore.flyers = true
  sky:onOptionChanged("ROUTE_104")
  check(sky.allowed, "On again: the sky opens on this map")
  -- a save from when it was Full / Ambient / Off
  for _, c in ipairs({ { "full", true }, { "ambient", true }, { "off", false }, { true, true }, { false, false }, { nil, true } }) do
    optionStore.flyers = c[1]
    eq(Config.flyersOn(mod), c[2], "a saved " .. tostring(c[1]) .. " reads as " .. (c[2] and "On" or "Off"))
  end
  optionStore.flyers = nil
end

-- ------- swoops stay clear of the player
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 0, 0)
  player.x, player.y = 15, 10 -- the middle of the 30 x 20 view
  local worst = math.huge
  for k = 1, 40 do
    local cx, cy = (k % 2 == 0) and 4 or 26, 2 + (k % 16)
    local e = { id = 100 + k, cellX = cx, cellY = cy, dex = 276, isFlyer = true,
                renderer = V.require("renderer_factory").new(mod, 276, false, "pokemmo", "land") }
    for _, fx in ipairs({ sky:planArrival(e), sky:planDeparture(e) }) do
      local ph = fx.plan.phases[1]
      local a, b = ph.from, ph.to
      worst = math.min(worst, SkyFlyers._closestTo(a, b, ph.curve, player.x * 16, player.y * 16))
      local sx, sy = FlightPath.toScreen(fx.kind == "land" and a.x or b.x, fx.kind == "land" and a.y or b.y,
        FlightPath.look(fx.kind == "land" and a.h or b.h).parallax, 0, 0, 480, 320)
      check(sx < 0 or sx > 480 or sy < 0 or sy > 320, "a swoop starts / ends off screen") if not (sx < 0 or sx > 480 or sy < 0 or sy > 320) then break end
      check(ph.curve ~= 0, "...on an arc")
    end
  end
  check(worst >= 4 * 16 - 1, ("no swoop path comes within 3 tiles of the player (closest %d px)"):format(math.floor(worst)))
  check(not sky:clearOfPlayer(17, 12) and sky:clearOfPlayer(19, 10), "clearOfPlayer: 3 tiles is too close, 4 is not")
  player.x, player.y = 0, 19
end

-- ------- only real birds dive into the sea
do
  local saved = tables.ROUTE_104.water.slots
  tables.ROUTE_104.water.slots = { { species = 11 }, { species = 14 } }
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local inPool, divers = {}, {}
  for _, e in ipairs(sky.pool) do inPool[e.species] = true end
  for _, e in ipairs(sky.seaPool) do divers[e.species] = true end
  check(inPool[14], "Mantine flies by (a Flying type of the sea)")
  check(divers[11], "Wingull, a real bird, dives")
  check(not divers[14], "...Mantine, no bird, never does")
  check(SkyFlyers.isRealBird(10) and not SkyFlyers.isRealBird(14), "Taillow is a real bird, Mantine is not")
  sky:onMapExited()
  tables.ROUTE_104.water.slots = saved
end

-- ------- the high passer bobs as it goes; a lower one does not
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 0, 0)
  local high, low
  for _ = 1, 400 do
    sky.birds = {}
    sky:_spawnPasser()
    local b = sky.birds[1]
    if b and b.high then high = high or b elseif b then low = low or b end
    if high and low then break end
  end
  local hph, lph = high and high.plan.phases[1], low and low.plan.phases[1]
  check(hph and hph.bob and hph.bob[1] >= Config.FLYERS.passer.bob[1], "the high passer bobs")
  check(lph and lph.bob == nil, "a lower passer flies its arc smoothly")
  sky:onMapExited()
end

-- ------- a high passer comes down into the field half the time (a real wild Pokemon)
do
  local saved = tables.ROUTE_104.land.slots
  tables.ROUTE_104.land.slots = { { species = 10, minLevel = 4, maxLevel = 6 }, { species = 10, minLevel = 7, maxLevel = 8 } }
  local pool = SkyFlyers.poolFor("ROUTE_104")
  local taillow
  for _, e in ipairs(pool) do if e.species == 10 then taillow = e end end
  check(taillow and taillow.minLevel == 4 and taillow.maxLevel == 8, "the pool keeps a species' table levels (4-8)")
  local lv = SkyFlyers.levelFor(taillow)
  check(lv >= 4 and lv <= 8, "...a bird coming down is met at one of them (" .. lv .. ")")
  eq(SkyFlyers.levelFor({ species = 10 }), nil, "...no levels known: none")
  optionStore.flyers = "full"
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 160, 320)
  local landers, highs = 0, 0
  for _ = 1, 400 do
    sky.birds = {}
    sky:_spawnPasser()
    local b = sky.birds[1]
    if b and b.high and b.entry.minLevel then -- (Wingull's water slot here has no levels: it never comes down)
      highs = highs + 1
      if b.lander then landers = landers + 1 end
    end
  end
  local share = landers / math.max(1, highs)
  check(share > 0.35 and share < 0.65, ("about half the high passers come down (%d of %d)"):format(landers, highs))
  -- one that comes down: handed over once it is on screen and well on its way
  local got
  sky.onLand = function(b) got = b return true end
  local lander
  for _ = 1, 400 do
    sky.birds = {}
    sky:_spawnPasser()
    if sky.birds[1] and sky.birds[1].lander then lander = sky.birds[1] break end
  end
  sky.timers.passer, sky.timers.perch, sky.timers.dive = 99999, 99999, 99999
  for _ = 1, 600 do
    if got then break end
    sky:collectActors({}, 160, 320)
    sky:tick()
  end
  check(got == lander and got.age >= got.landAt, "it is handed over once well across the view")
  check(#sky.birds == 0, "...and the ambient bird is gone")
  -- the field cannot take it: it flies on
  sky.onLand = function() return false end
  for _ = 1, 400 do
    sky.birds = {}
    sky:_spawnPasser()
    if sky.birds[1] and sky.birds[1].lander then break end
  end
  for _ = 1, 200 do sky:collectActors({}, 160, 320) sky:tick() end
  local b = sky.birds[1]
  check(b == nil or not b.lander, "...no cell for it: it flies on overhead")
  -- the landing: one flight from where the bird was down onto the cell
  local e = { id = 77, cellX = 12, cellY = 10 }
  local fx = sky:planLanding(e, { x = 200, y = 40, h = 1 })
  local ph = fx.plan.phases[1]
  check(fx.kind == "land" and fx.mode == "swoop" and #fx.plan.phases == 1, "planLanding: one swoop that lands")
  check(ph.from.x == 200 and ph.from.h == 1 and ph.to.x == 192 and ph.to.y == 160 and ph.to.h == 0,
    "...from the bird's place high up down onto its cell")
  sky:onMapExited()
  tables.ROUTE_104.land.slots = saved
end

-- ------- a passer crossing the view is "over" the field (wild Pokemon look up at it)
do
  local sky = setmetatable({ birds = {} }, { __index = SkyFlyers })
  eq(sky:passerOver(), nil, "no birds: nothing overhead")
  local b = { kind = "passer", id = 3, onScreen = false }
  sky.birds[1] = b
  eq(sky:passerOver(), nil, "a passer not in view yet: nothing")
  b.onScreen = true
  eq(sky:passerOver(), b, "...once it is in view: that bird")
  sky.birds[1] = { kind = "percher", onScreen = true }
  eq(sky:passerOver(), nil, "a percher is not flying over")
end

-- ------- a sea bird that stays: handed over (onSurface) once up from its dive, its take-off next
do
  local savedSlots, savedStay = tables.ROUTE_104.water.slots, Config.FLYERS.dive.stayChance
  tables.ROUTE_104.water.slots = { { species = 11, minLevel = 10, maxLevel = 12 } }
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 0, 0)
  player.x, player.y = 0, 19
  local function newDiver(chance)
    Config.FLYERS.dive.stayChance = chance
    sky.birds = {}
    for _ = 1, 50 do if sky:_spawnDiver() then break end end
    sky.timers.passer, sky.timers.perch, sky.timers.dive = 99999, 99999, 99999
    return sky.birds[1]
  end
  local calls, seen, answer = 0, nil, true
  sky.onSurface = function(b)
    calls = calls + 1
    local ph = FlightPath.current(b.plan)
    seen = { b = b, lazy = ph and ph.lazy, type = ph and ph.type, t = b.plan.t }
    return answer
  end
  local d = newDiver(100)
  check(d and d.stays == true and d.cellX >= 21, "stayChance 100: a diver with table levels may stay")
  local splashed = ripples
  for _ = 1, 3000 do sky:tick() if calls > 0 then break end end
  eq(calls, 1, "onSurface: handed over once it is up from its dive")
  check(seen and seen.b == d and seen.lazy and seen.type == "fly" and seen.t == 0,
    "...just as its (lazy) take-off is next")
  check(ripples - splashed >= 2, "...after the splash going in and the one coming up")
  eq(#sky.birds, 0, "...it stays (a real wild Pokemon now): the ambient bird is gone")
  -- the field cannot take it: it takes off as usual, asked only once
  answer = false
  calls = 0
  local d2 = newDiver(100)
  local lifted = false
  for _ = 1, 3000 do
    sky:tick()
    local still = false
    for _, b in ipairs(sky.birds) do if b == d2 then still = true end end
    if calls > 0 and still and (d2.h or 0) > 0.05 then lifted = true end
    if not still then break end
  end
  eq(calls, 1, "refused: asked only once")
  check(lifted and d2.stays == nil, "...and it flies off again")
  -- one that does not stay is never handed over
  answer = true
  calls = 0
  local d3 = newDiver(0)
  check(d3 and not d3.stays, "stayChance 0: it never stays")
  for _ = 1, 3000 do sky:tick() if #sky.birds == 0 then break end end
  eq(calls, 0, "...never handed over")
  -- nor one whose species has no table levels
  tables.ROUTE_104.water.slots = { { species = 11 } }
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 0, 0)
  local d4 = newDiver(100)
  check(d4 and not d4.stays, "no table levels: it never stays (nothing to meet)")
  sky.onSurface = nil
  sky:onMapExited()
  tables.ROUTE_104.water.slots, Config.FLYERS.dive.stayChance = savedSlots, savedStay
end

-- ------- a high passer is handed over (onLand) at `landAt` of its ticks, only on screen
do
  local saved = tables.ROUTE_104.land.slots
  tables.ROUTE_104.land.slots = { { species = 10, minLevel = 4, maxLevel = 6 } }
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  sky:collectActors({}, 160, 320)
  local function newLander()
    for _ = 1, 400 do
      sky.birds = {}
      sky:_spawnPasser()
      if sky.birds[1] and sky.birds[1].lander then break end
    end
    sky.timers.passer, sky.timers.perch, sky.timers.dive = 99999, 99999, 99999
    return sky.birds[1]
  end
  local calls, at = 0, nil
  sky.onLand = function(b) calls = calls + 1 at = b.age return true end
  -- on screen all along (collectActors not run: onScreen held): handed over exactly at landAt
  local b = newLander()
  check(b and b.lander and b.landAt > 0 and b.landAt == math.floor(b.plan.phases[1].n * Config.FLYERS.passer.landAt),
    "a lander comes down `landAt` of its way across")
  b.onScreen = true
  for _ = 1, b.landAt - 1 do sky:tick() end
  eq(calls, 0, "...not before landAt")
  sky:tick()
  eq(calls, 1, "...handed over at landAt")
  eq(at, b.landAt, "...exactly then")
  -- off screen past landAt: it waits until it shows
  calls = 0
  local b2 = newLander()
  b2.onScreen = false
  for _ = 1, b2.landAt + 5 do sky:tick() end
  eq(calls, 0, "off screen: not handed over, even past landAt")
  check(b2.lander, "...still meaning to come down")
  b2.onScreen = true
  sky:tick()
  eq(calls, 1, "...handed over once it is on screen")
  eq(at, b2.landAt + 6, "...then, not earlier")
  -- a passer that is not a lander is never handed over
  calls = 0
  local b3 = newLander()
  b3.lander = nil
  b3.onScreen = true
  for _ = 1, b3.plan.phases[1].n do sky:tick() end
  eq(calls, 0, "a passer not coming down: never handed over")
  sky.onLand = nil
  sky:onMapExited()
  tables.ROUTE_104.land.slots = saved
end

-- ------- a perched bird is asked (onAttack) only once the player comes close, and only once
do
  local sky = SkyFlyers.new(mod)
  mapType, neighbours = 1, { "ROUTE_104" }
  sky:onMapEntered("TOWN")
  sky:collectActors({}, 0, 0)
  player.x, player.y = 0, 19
  local asked = 0
  sky.onAttack = function() asked = asked + 1 return false end
  local bird
  for _ = 1, 60 * 60 do
    sky:tick()
    for _, b in ipairs(sky.birds) do if b.kind == "perch" and b.sitting then bird = b end end
    if bird then break end
  end
  check(bird ~= nil, "a bird perched (for onAttack)")
  if bird then
    sky.timers.passer, sky.timers.perch, sky.timers.dive = 99999, 99999, 99999
    for _ = 1, 60 do sky:tick() end
    eq(asked, 0, "the player far off: it is never asked")
    check(not bird.attackTried and bird.sitting, "...and sits on")
    player.x, player.y = bird.perch.x, bird.perch.y + 1
    sky:tick()
    eq(asked, 1, "the player close: asked")
    check(bird.attackTried == true, "...noted (attackTried)")
    for _ = 1, 30 do sky:tick() end
    eq(asked, 1, "...and never asked again")
  end
  sky.onAttack = nil
  sky:onMapExited()
  player.x, player.y = 0, 19
  mapType, neighbours = 3, {}
end

-- ------- the plans handed to a real wild Pokemon: a pounce off a perch, a landing from the sky
do
  local sky = SkyFlyers.new(mod)
  sky:onMapEntered("ROUTE_104")
  local RF = V.require("renderer_factory")
  local e = { id = 90, cellX = 10, cellY = 5, dex = 276, isFlyer = true,
              renderer = RF.new(mod, 276, false, "pokemmo", "land") }
  local spot = { x = 12, y = 3, lift = 6 }
  local fx = sky:planPounce(e, spot)
  check(fx.kind == "land" and fx.mode == "swoop" and fx.view ~= nil and #fx.plan.phases == 1,
    "planPounce: one swoop that lands (kind land, a view to draw)")
  local ph = fx.plan.phases[1]
  check(ph.type == "fly" and ph.from.x == 192 and ph.from.y == 48 and ph.from.lift == 6 and ph.from.h == 0,
    "...off the perch, from its lift")
  check(ph.to.x == 160 and ph.to.y == 80 and ph.to.h == 0, "...onto its cell, low all the way")
  eq(ph.n, Config.FLYERS.perch.pounceTicks + 2 * 4, "...pounceTicks + 4 a tile")
  eq(math.abs(ph.curve), 6, "...on a small bow")
  local ticks = 0
  while not sky:stepFlight(fx) do ticks = ticks + 1 if ticks > 500 then break end end
  check(ticks <= ph.n + 1, "...over in its ticks (" .. ticks .. ")")
  check(math.abs(fx.view.x - 160) < 1e-6 and math.abs(fx.view.y - 80) < 1e-6 and fx.view.h == 0,
    "...down on its cell")
  SkyFlyers.restore(fx.view)

  -- planLanding: lands on its cell within landTicks, bowed away from the player
  player.x, player.y = 15, 6
  local cfg = Config.FLYERS.passer
  local e2 = { id = 91, cellX = 12, cellY = 10, dex = 276, isFlyer = true,
               renderer = RF.new(mod, 276, false, "pokemmo", "land") }
  local away = true
  for _ = 1, 20 do
    local f = sky:planLanding(e2, { x = 200, y = 40, h = 1 })
    local p = f.plan.phases[1]
    local mine = SkyFlyers._closestTo(p.from, p.to, p.curve, 240, 96)
    local other = SkyFlyers._closestTo(p.from, p.to, -p.curve, 240, 96)
    if mine < other then away = false end
  end
  check(away, "planLanding: its bow bends away from the player")
  local lf = sky:planLanding(e2, { x = 200, y = 40, h = 1 })
  local n = lf.plan.phases[1].n
  check(n >= cfg.landTicks[1] and n <= cfg.landTicks[2], "...over landTicks (" .. n .. ")")
  local t2, lowest = 0, 1
  while not sky:stepFlight(lf) do
    t2 = t2 + 1
    lowest = math.min(lowest, lf.view.h or 1)
    if t2 > 500 then break end
  end
  check(t2 <= n + 1, "...over in its ticks")
  check(math.abs(lf.view.x - 192) < 1e-6 and math.abs(lf.view.y - 160) < 1e-6 and lf.view.h == 0,
    "...down on its cell, on the ground")
  SkyFlyers.restore(lf.view)
  player.x, player.y = 0, 19
  sky:onMapExited()
end

-- panels (Papermon): its roofs and trees are solid models standing on the ground, so no perching
do
  local HdField = V.require("hd_field")
  local sky = SkyFlyers.new(mod)
  sky.perches = { pick = function() return nil end }
  check(sky:_perches() == sky.perches, "the flat view: the town's perch spots")
  HdField.cards = true
  HdField.notePanelAsk()
  eq(sky:_perches(), nil, "panels, heights unknown: none")
  eq(sky:_spawnPercher(), false, "...so no bird perches")
  -- a pipeline that can say how high the tops are: perching, on the spots it knows
  local known, other = { x = 3, y = 3, lift = 6 }, { x = 5, y = 3, lift = 6 }
  local able = SkyFlyers.new(mod, { heights = { ready = function() return true end,
    at = function(_, s) return s == known and { up = 40, dx = 0, dz = 0 } or nil end } })
  able.perches = sky.perches
  check(able:_perches() == able.perches, "heights known: the perch spots")
  check(able:_standable(known) and not able:_standable(other), "...only those with a known top")
  sky.cam = { x = 0, y = 0 }
  sky.pool = { { species = 1, weight = 1 } }
  eq(sky:_spawnPasser(), false, "...and none passes high over the field (only swoopers)")
  sky.birds = { { kind = "passer", onScreen = true, x = 0, y = 0, h = 1 } }
  local acts = {}
  sky:collectActors(acts, 0, 0)
  eq(#acts, 0, "...one already out is not drawn")
  eq(sky:passerOver(), nil, "...nor looked up at")
  HdField.cards = false
  HdField.resetPanels()
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("sky_flyers_unit_test: all passed")
