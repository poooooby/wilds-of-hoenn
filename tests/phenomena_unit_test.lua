-- Run: lua tests/phenomena_unit_test.lua
-- Phenomena (lib/phenomena.lua): Black / White's rules -- the step roll, Badge 1, the
-- kinds by the cells on offer, levels and species lists (the Gen 1-3 fallback), the item
-- tables (missing items handed on), stepping on one (a Pokemon's battle, an item in the
-- Bag, a full Bag), and gone on a battle / a new map / the option off. A fake world, no engine.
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

local modules = {}
local V = { path = "." }
function V.require(name)
  if name == "i18n" then error("no i18n in this test") end
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local Config = V.require("config")
local Phenomena = V.require("phenomena")
local Species = V.require("phenomenon_species")
local cfg = Config.PHENOMENA

-- ------------------------------------------------------------------ pure helpers

check(Phenomena.norm("Fire Gem") == "FIREGEM" and Phenomena.norm("DEEPSEATOOTH") == "DEEPSEATOOTH",
  "names are compared upper case, letters and digits only")

local tbl = {
  land = { slots = { { species = 1, minLevel = 3, maxLevel = 5 }, { species = 2, minLevel = 4, maxLevel = 9 } } },
  water = { { species = 3, level = 20 } },
  superRod = { mons = { { 4, 30, 35 } } },
}
check(Phenomena.maxLevel(tbl, Phenomena.AREAS.land) == 9, "land level: the highest max level")
check(Phenomena.maxLevel(tbl, Phenomena.AREAS.water) == 20, "water level: the Surf table first")
check(Phenomena.maxLevel({ superRod = tbl.superRod }, Phenomena.AREAS.water) == 35, "no Surf table: a rod's")
check(Phenomena.maxLevel({}, Phenomena.AREAS.land) == nil, "no table: no level")
check(Phenomena.levelFor(9, cfg, function(a) return a end) == 9 + cfg.levelBonus[1], "level = top + bonus")
check(Phenomena.levelFor(99, cfg, function(_, b) return b end) == cfg.maxLevel, "never past the level cap")

-- the game knows Gen 1-3 only (no WoobleDex): the fallback
local gen3 = function(dex) return dex <= 386 and dex + 1000 or nil end
local all = function(dex) return dex + 1000 end
local pool = Phenomena.speciesPool(Species.grass, 50, gen3, nil, cfg.tiers)
local onlyGen3 = #pool > 0
for _, p in ipairs(pool) do if p.dex > 386 then onlyGen3 = false end end
check(onlyGen3, "without National Dex species only Gen 1-3 entries are left (" .. #pool .. ")")
local full = Phenomena.speciesPool(Species.grass, 50, all, nil, cfg.tiers)
check(#full > #pool, "with them, the whole list (" .. #full .. ")")
local low = Phenomena.speciesPool(Species.grass, 5, all, nil, cfg.tiers)
local noEvolved = true
for _, p in ipairs(low) do if p.dex == 549 or p.dex == 128 then noEvolved = false end end
check(noEvolved, "an entry waits for its level (Lilligant / Tauros not at Lv 5)")
local fliesOdd = function(sp) return sp % 2 == 0 end
local birds = Phenomena.speciesPool(Species.shadow, 60, all, fliesOdd, cfg.tiers)
local allFly = #birds > 0
for _, p in ipairs(birds) do if p.species % 2 ~= 0 then allFly = false end end
check(allFly, "shadows: only species that fly")
local w = {}
for _, p in ipairs(full) do w[p.w] = true end
check(w[cfg.tiers.c] and w[cfg.tiers.u] and w[cfg.tiers.r], "weighted by tier")

-- item tables
local catalogFull = {
  { id = 300, name = "HARD STONE" }, { id = 301, name = "STARDUST" }, { id = 302, name = "STAR PIECE" },
  { id = 303, name = "NUGGET" }, { id = 304, name = "FIRE STONE" }, { id = 305, name = "HEART SCALE" },
  { id = 306, name = "PEARL" }, { id = 999, name = "SECRET KEY", pocket = "KEY_ITEMS" },
  { id = "FIRE_GEM", name = "FIRE GEM" }, { id = "WATER_GEM", name = "WATER GEM" },
  { id = "HEALTH_FEATHER", name = "HEALTH FEATHER" },
}
local catalogCart = {}
for _, e in ipairs(catalogFull) do if type(e.id) == "number" then catalogCart[#catalogCart + 1] = e end end
local idxFull, idxCart = Phenomena.itemIndex(catalogFull), Phenomena.itemIndex(catalogCart)
check(idxFull.FIREGEM and idxFull.FIREGEM.id == "FIRE_GEM", "registry items found by name")
check(idxFull.SECRETKEY == nil, "key items never")

local dustFull = Phenomena.contentTable(cfg.content.dust, idxFull)
local gemNames = {}
for _, it in ipairs(dustFull.groups[1].items) do gemNames[it.name] = true end
check(gemNames["FIRE GEM"] and not gemNames["HARD STONE"], "dust with WoobleDex: Gems")
local dustCart = Phenomena.contentTable(cfg.content.dust, idxCart)
local fb = {}
for _, it in ipairs(dustCart.groups[1].items) do fb[it.name] = true end
check(fb["HARD STONE"] and fb.STARDUST and fb.NUGGET, "dust without it: the cave treasures instead")
check(dustCart.groups[2] and dustCart.groups[2].items[1].name == "FIRE STONE", "stones: those the game has")
local shadowCart = Phenomena.contentTable(cfg.content.shadow, idxCart)
check(#shadowCart.groups == 0, "shadows without Feathers: no item group")
local shadowFull = Phenomena.contentTable(cfg.content.shadow, idxFull)
check(#shadowFull.groups == 1 and shadowFull.groups[1].items[1].id == "HEALTH_FEATHER", "shadows: a Feather")
check(Phenomena.contentTable(cfg.content.grass, idxFull).pokemon == 100, "shaking grass: Pokemon only")

-- the shares: dust 40 / 50 / 10, shadows Pokemon only without Feathers
local function share(content, hasPokemon, n)
  local counts = { pokemon = 0, item = 0 }
  local seed = 12345
  local rng = function(a, b)
    seed = (seed * 1103515245 + 12345) % 2147483648
    return a + seed % (b - a + 1)
  end
  for _ = 1, n do
    local c = Phenomena.rollContent(content, hasPokemon, rng)
    counts[c.kind] = counts[c.kind] + 1
  end
  return counts
end
local c = share(dustFull, true, 20000)
check(math.abs(c.pokemon / 20000 - 0.40) < 0.02, ("dust: ~40%% Pokemon (%.3f)"):format(c.pokemon / 20000))
c = share(shadowCart, true, 2000)
check(c.pokemon == 2000, "shadows without Feathers: always a Pokemon")
c = share(dustFull, false, 2000)
check(c.item == 2000, "no Pokemon here: always an item")
check(Phenomena.rollContent(shadowCart, false, math.random) == nil, "nothing at all: nothing")
check(Phenomena.pickKind({ grass = 0, water = 5 }, function(a) return a end) == "water", "a kind with cells")
check(Phenomena.pickKind({}, math.random) == nil, "no cells: no kind")

-- ------------------------------------------------------------------ the fake world

-- a 21x21 route: grass in x >= 10, water in y <= 7, a bridge at (5, 8), a warp at (3, 7)
local function newWorld(opt)
  opt = opt or {}
  local W = {
    player = { x = 5, y = 10, moving = false, facing = "up" },
    badge = opt.badge ~= false, mapType = opt.mapType or 3, busy = false, free = true,
    surf = opt.surf, msgs = {}, bag = {}, bagFull = opt.bagFull, started = {}, ripples = 0,
    rolls = opt.rolls, catalog = opt.catalog or catalogFull, known = opt.known or all,
  }
  local function inMap(x, y) return x >= 0 and y >= 0 and x <= 20 and y <= 20 end
  local function water(x, y) return inMap(x, y) and y <= 7 end
  local deps = {
    enabled = function() return W.enabled ~= false end,
    badge = function() return W.badge end,
    mapType = function() return W.mapType end,
    mapId = function() return "ROUTE" end,
    blocked = function() return W.blocked end,
    fieldBusy = function() return W.busy end,
    gameFree = function() return W.free end,
    contactBusy = function() return false end,
    playerCell = function() return W.player end,
    surfing = function() return false end,
    surfUsable = function() return W.surf == true end,
    cellFree = function(x, y) return inMap(x, y) and not water(x, y) end,
    waterFree = water,
    isGrass = function(x, y) return inMap(x, y) and x >= 10 and not water(x, y) end,
    terrainAt = function(x, y)
      if water(x, y) then return "water" end
      if x >= 10 or W.mapType == 4 then return "land" end
      return nil
    end,
    isWarp = function(x, y) return x == 3 and y == 7 end,
    bridgeAt = function(x, y) return x == 5 and y == 8 end,
    skyOpen = function() return W.mapType ~= 4 end,
    occupied = function(x, y) return W.occ and W.occ[x .. "," .. y] end,
    wildAt = function() return false end,
    tableFor = function()
      return { land = { { species = 1, minLevel = 20, maxLevel = 22 } }, water = { { species = 2, level = 30 } } }
    end,
    known = function(dex) return W.known(dex) end,
    flies = function() return true end,
    catalog = function() return W.catalog end,
    bagCanAdd = function() return not W.bagFull end,
    bagAdd = function(id) W.bag[#W.bag + 1] = id return true end,
    itemName = function() return nil end,
    showMessage = function(t) W.msgs[#W.msgs + 1] = t end,
    playFound = function() W.jingle = true end,
    startPokemon = function(spot, species, level)
      W.started[#W.started + 1] = { spot = spot, species = species, level = level }
      return true
    end,
    startRipple = function() W.ripples = W.ripples + 1 end,
    ripplesAt = function() return true end,
    grassRustle = function() return { image = {}, quadsFront = { 1, 2, 3 } }, { { 1, 4 }, { 2, 4 } } end,
    viewSize = function() return 240, 160 end,
    elevation = function() return 3 end,
    rng = function(a, b)
      if W.rolls and #W.rolls > 0 then return table.remove(W.rolls, 1) end
      return math.random(a, b)
    end,
  }
  local P = Phenomena.new(deps)
  P:collectActors({}, 5 * 16 - 112, 10 * 16 - 72) -- (the camera: the player in the middle)
  return W, P
end

local function walk(P, W, n)
  for _ = 1, n do
    W.player.y = W.player.y -- (steps in place: only the count matters)
    P:onStep(W.player.x + 100, W.player.y)
    P:tick()
  end
end

-- the roll: every `every` steps, a chance
local W, P = newWorld({ rolls = { 100 } })
walk(P, W, cfg.every)
check(P.spot == nil, "a failed roll: nothing")
W, P = newWorld()
W.badge = false
P.deps.rng = function(a) return a end
walk(P, W, cfg.every * 3)
check(P.spot == nil, "no Badge: never")
W, P = newWorld({ mapType = 1 })
P.deps.rng = function(a) return a end
walk(P, W, cfg.every * 3)
check(P.spot == nil, "a town: never")
W, P = newWorld()
W.blocked = true
P.deps.rng = function(a) return a end
walk(P, W, cfg.every * 3)
check(P.spot == nil, "the Safari Zone / a battle facility: never")
W, P = newWorld()
P.deps.rng = function(a) return a end
walk(P, W, cfg.every - 1)
check(P.spot == nil, "not before the step count")
walk(P, W, 1)
check(P.spot ~= nil, "the roll hits: one appears")
local s = P.spot
local d = math.max(math.abs(s.x - 5), math.abs(s.y - 10))
check(d >= cfg.minDist and d <= cfg.radius, ("within %d..%d tiles (%d)"):format(cfg.minDist, cfg.radius, d))
check(not (s.x == 3 and s.y == 7), "never on a warp")
check(s.level >= 22 + cfg.levelBonus[1] and s.level <= 22 + cfg.levelBonus[2], "Lv: the map's highest + bonus")

-- kinds: grass on grass, shadow on the bridge, no water without Surf
local seen = {}
for i = 1, 300 do
  W, P = newWorld()
  P:spawn()
  if P.spot then
    seen[P.spot.kind] = true
    local k, sx, sy = P.spot.kind, P.spot.x, P.spot.y
    if k == "grass" and sx < 10 then seen.badGrass = true end
    if k == "water" then seen.badWater = true end
    if k == "shadow" and not (sx == 5 and sy == 8) then seen.badShadow = true end
  end
end
check(seen.grass and seen.shadow, "grass and shadows on this route")
check(not seen.badGrass, "shaking grass only in grass")
check(not seen.badShadow, "a bridge in reach: shadows on it")
check(not seen.badWater and not seen.dust, "no water without Surf, no dust outside a cave")
seen = {}
for i = 1, 200 do
  W, P = newWorld({ surf = true })
  P:spawn()
  if P.spot then seen[P.spot.kind] = true end
end
check(seen.water, "Surf usable: rippling water too")
seen = {}
for i = 1, 100 do
  W, P = newWorld({ mapType = 4 })
  P:spawn()
  if P.spot then seen[P.spot.kind] = true end
end
check(seen.dust, "a cave: dust clouds")
check(not seen.shadow, "no shadows in a cave")

-- one at a time, cooldown
W, P = newWorld()
P.deps.rng = function(a) return a end
walk(P, W, cfg.every)
local first = P.spot
walk(P, W, cfg.every)
check(P.spot == first, "one at a time")
P:onBattleStarted()
check(P.spot == nil, "a battle first: gone")
walk(P, W, cfg.every)
check(P.spot == nil, "then a cooldown")
for _ = 1, cfg.cooldown do P:tick() end
walk(P, W, cfg.every)
check(P.spot ~= nil, "after it, another")
P:onMapEntered()
check(P.spot == nil, "a new map: gone")
for _ = 1, cfg.cooldown do P:tick() end
walk(P, W, cfg.every)
check(P.spot ~= nil, "(one out again)")
W.enabled = false
P:tick()
check(P.spot == nil, "option off: gone")

-- stepping on it: a Pokemon
local function spotWith(content, opt)
  W, P = newWorld(opt)
  P.spot = { kind = "grass", x = 12, y = 10, level = 25, age = 0, seed = 1, content = content,
             species = 1077, dex = 77 }
  return W, P
end
W, P = spotWith({ kind = "pokemon" })
P:onStep(12, 10)
check(#W.started == 1 and W.started[1].species == 1077 and W.started[1].level == 25, "a Pokemon: its battle")
check(P.spot == nil, "used up")
W.player.x, W.player.y, W.player.moving = 12, 10, false
check(P:blocksRoll(), "no classic encounter on that step")
for _ = 1, 4 do P:tick() end
check(not P:blocksRoll(), "only that step")

-- busy field: not now; standing on it once free: met
W, P = spotWith({ kind = "pokemon" })
W.busy = true
P:onStep(12, 10)
check(#W.started == 0 and P.spot, "a busy field: not yet")
W.busy = false
W.player.x, W.player.y = 12, 10
P:tick()
check(#W.started == 1, "standing on it once free: met")

-- an item
W, P = spotWith({ kind = "item", id = "FIRE_GEM", name = "FIRE GEM" })
P:onStep(12, 10)
check(#W.started == 0 and P.spot == nil, "an item: no battle")
W.free = false
P:tick()
check(#W.bag == 0, "bagged only once the game is free")
W.free = true
P:tick()
check(W.bag[1] == "FIRE_GEM" and W.jingle and W.msgs[1] == "You found one FIRE GEM!", "into the Bag, jingle, message")

-- a full Bag: its Pokemon instead, else a message
W, P = spotWith({ kind = "item", id = "FIRE_GEM", name = "FIRE GEM" }, { bagFull = true })
P:onStep(12, 10)
check(#W.started == 1, "full Bag: the Pokemon instead")
W, P = spotWith({ kind = "item", id = "FIRE_GEM", name = "FIRE GEM" }, { bagFull = true })
P.spot.species = nil
P:onStep(12, 10)
P:tick()
check(#W.started == 0 and #W.bag == 0 and W.msgs[1] == "There was one FIRE GEM, but your BAG is full.",
  "full Bag and no Pokemon: a message, nothing taken")

-- the look: ripples started on water, actors drawn
W, P = spotWith({ kind = "pokemon" })
P.spot.kind, P.spot.ripples = "water", true
for _ = 1, cfg.look.rippleEvery * 2 do P:tick() end
check(W.ripples == 2, "the engine's ripple now and then on pond water")
local actors = {}
P:collectActors(actors, 0, 0)
check(#actors == 1 and actors[1].kind == "ow_phenomenon", "drawn as one actor")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("phenomena_unit_test: all passed")
