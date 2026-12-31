-- HeartGold / SoulSilver (Gen1Recomp's game4 engine): the same EnginePatch API the rest of
-- lib/ is written against (lib/engine_patch.lua hands over to this file on a Gen 4 boot).
--
-- A cell (x, y) here is the DS's (x, z) on its map matrix, a tile is 16 px. The world is 3D:
-- our actors are drawn into small pictures (lib/hg_pictures.lua) that the scene stands up
-- itself, which is the "panels" way of drawing the rest of the mod already knows.
local V = ...
local HgMons = V.require("hg_mons")
local HgPictures = V.require("hg_pictures")
local HgBattles = V.require("hg_battles")
local load = HgMons.load

local EnginePatch = { isHg = true, isDs = true }
local G = "src.core.game4."

EnginePatch.TARGETS = {
  step = { mod = "src.core.Game4", field = "step" },
  place = { mod = "src.core.Game4", field = "place" },
  cast = { mod = "src.core.Game4", field = "cast" },
  walk = { mod = "src.core.Game4", field = "walk" },
  action = { mod = "src.core.Game4", field = "action" },
  advance = { mod = "src.core.Game4", field = "advance" },
  talk = { mod = "src.core.Game4", field = "talk" },
  barred = { mod = G .. "World", field = "barred" },
  hudDraw = { mod = G .. "Hud", field = "draw" },
}
-- Wrapped where the engine has them; without one only that feature is left out.
EnginePatch.OPTIONAL = {
  scent = { mod = G .. "field.SweetScent", field = "encounter" },
  flyStart = { mod = G .. "field.Fly", field = "start" },
  uiCell = { mod = G .. "UiArt", field = "cell" },
  showDraw = { mod = G .. "field.Show", field = "draw" },
}
EnginePatch.READONLY = {
  say = { mod = "src.core.Game4", field = "say" },
  startBattle = { mod = "src.core.Game4", field = "startBattle" },
  roaming = { mod = "src.core.Game4", field = "roaming" },
  followerVisible = { mod = "src.core.Game4", field = "followerVisible" },
  tile = { mod = G .. "World", field = "tile" },
  cell = { mod = G .. "World", field = "cell" },
  bounds = { mod = G .. "World", field = "bounds" },
  height = { mod = G .. "World", field = "height" },
  canStand = { mod = G .. "World", field = "canStand" },
  warps = { mod = G .. "World", field = "warps" },
  wildRoll = { mod = G .. "battle.Wild", field = "roll" },
  wildTable = { mod = G .. "battle.Wild", field = "table" },
  wildEligible = { mod = G .. "battle.Wild", field = "eligible" },
  shinyIdentity = { mod = G .. "battle.Shiny", field = "identity" },
  shinyCheck = { mod = G .. "battle.Shiny", field = "check" },
  rosterMon = { mod = G .. "battle.Roster", field = "mon" },
  followerSprite = { mod = G .. "Actors", field = "follower" },
  mapId = { mod = "src.mods.gen4.Ids", field = "map" },
}

local game -- the running Game4, noted by every wrapped call
HgMons.host = function() return game and game.player and game or nil end
local function player() return game and game.player end

local modLog
local warned = {}
local function warn(where, err)
  if warned[where] then return end
  warned[where] = true
  if modLog then modLog:warn("[wilds_of_hoenn] %s failed: %s", where, tostring(err)) end
end

function EnginePatch.cacheModules() end
function EnginePatch.layoutName()
  local GameVersion = load("src.core.GameVersion")
  local ok, gen = pcall(function() return GameVersion.generation() end)
  return ok and gen == 4 and "hg" or nil
end
function EnginePatch.isRse() return false end
function EnginePatch.isSupported() return EnginePatch.layoutName() ~= nil end
function EnginePatch.currentGame() return game end

function EnginePatch.probe()
  local missing = {}
  for _, list in ipairs({ EnginePatch.TARGETS, EnginePatch.READONLY }) do
    for name, spec in pairs(list) do
      local m = load(spec.mod)
      if not m then missing[#missing + 1] = name .. " (" .. spec.mod .. " did not load)"
      elseif type(m[spec.field]) ~= "function" then
        missing[#missing + 1] = name .. " (" .. spec.mod .. "." .. spec.field .. " is not a function)"
      end
    end
  end
  return #missing == 0, missing
end

-- ------- maps and tiles -----------------------------------------------------------

local function maps() return load(G .. "Maps") end
local function mapNumber(id)
  if type(id) == "number" then return id end
  local Ids = load("src.mods.gen4.Ids")
  if id == nil then local p = player() return p and p.map end
  return Ids and Ids.mapNumber(id)
end
local function mapRow(id)
  local n, M = mapNumber(id), maps()
  return n and M and M[n] or nil, n
end

-- the tile's kind (0-255) and whether it is a wall; nil off the current map
local function tileAt(x, y)
  local p = player()
  if not p then return nil end
  local w = game.world
  local cell = w:cell(p.map, x, y)
  if not cell or cell.map ~= p.map then return nil end
  local attr = w:tile(p.map, x, y)
  if not attr then return nil end
  return attr % 256, attr >= 0x8000, attr
end

local function waterKind(kind)
  local World = load(G .. "World")
  return kind ~= nil and World.water ~= nil and World.water[kind] == true
end

function EnginePatch.mapBounds()
  local p = player()
  if not p then return 0, 0 end
  local ok, l, t, r, b = pcall(game.world.bounds, game.world, p.map)
  if not (ok and l) then return 0, 0 end
  return r - l, b - t
end
--- The current map's first cell: an outdoor map is a piece of the region's one big matrix.
function EnginePatch.mapOrigin()
  local p = player()
  if not p then return 0, 0 end
  local ok, l, t = pcall(game.world.bounds, game.world, p.map)
  if not (ok and l) then return 0, 0 end
  return l, t
end

function EnginePatch.terrainAt(x, y)
  local kind, wall, attr = tileAt(x, y)
  if not kind or wall then return nil end
  local Wild = load(G .. "battle.Wild")
  if Wild.eligible(attr, true) then return "water" end
  if Wild.eligible(attr, false) then return "land" end
  return nil
end
function EnginePatch.isWater(x, y)
  local kind, wall = tileAt(x, y)
  return kind ~= nil and not wall and waterKind(kind)
end
function EnginePatch.isGrass(x, y)
  local kind, wall = tileAt(x, y)
  return not wall and (kind == 2 or kind == 3)
end
function EnginePatch.isWall(x, y)
  local kind, wall = tileAt(x, y)
  return kind == nil or wall
end
function EnginePatch.coversActors() return false end -- (the world is solid: nothing is painted over)

-- ------- perches (lib/hg_tops.lua) ------------------------------------------------

--- Could something a bird can sit on stand here? (Whether it does, perchTop answers.)
function EnginePatch.perchable(x, y)
  local kind, wall = tileAt(x, y)
  return kind ~= nil and wall and not waterKind(kind)
end

-- the scene's own models round a tile: its land and what is built on it
local function landAt(mapId, x, z)
  local cell = game.world:renderCell(mapId, x, z)
  if not cell then return nil end
  return cell.model .. "/" .. cell.area .. "/" .. cell.cx .. "/" .. cell.cz, function()
    local land = game.scene:land(cell)
    local ox, oy, oz = cell.cx * 512 + 256, (cell.altitude or 0) * 8, cell.cz * 512 + 256
    local list = {}
    local function add(parts, px, py, pz)
      if not parts or parts.billboard then return end
      for _, part in ipairs(parts) do
        if part.mesh then list[#list + 1] = { mesh = part.mesh, x = px, y = py, z = pz } end
      end
    end
    add(land.parts, ox, oy, oz)
    for _, prop in ipairs(land.props) do -- (a wind turbine turns: nothing to sit on)
      if not prop.parts.turbine then add(prop.parts, ox + prop.x, oy + prop.y, oz + prop.z) end
    end
    return list
  end
end

local tops, topsMatrix
--- How high what stands on tile (x, y) is: tiles over the ground there, false = no perch, nil =
--- not known yet (asked again later). lib/perch_height.lua's `field.top`.
function EnginePatch.perchTop(x, y)
  local p = player()
  if not (p and game.scene and game.scene.land) then return nil end
  if not tops then
    tops = V.require("hg_tops").new(landAt)
    tops.cut = true
  end
  local row = load(G .. "Maps").all[p.map]
  local matrix = row and row.matrix
  if topsMatrix ~= matrix then topsMatrix = matrix tops:reset() end
  local up = tops:perch(p.map, x, y, game.scene:height(p.map, x, y, p.y))
  return up and up / 16 or up
end
--- Is a point `up` world px over the ground of tile (x, y) on the screen, `margin` px inside its
--- edges? Nil: no camera to tell by.
function EnginePatch.onScreen(x, y, up, margin)
  local p = player()
  local view = p and game.scene and game.scene.view
  local sx, sy = HgPictures.screen(view, x * 16 + 8, y * 16 + 8, game.scene:height(p.map, x, y, p.y) + up)
  if not sx then return nil end
  return sx >= margin and sx <= 256 - margin and sy >= margin and sy <= 192 - margin
end
--- Has the models round the player read (a slice a tick), so the heights are there when asked.
function EnginePatch.readTops()
  local p = player()
  if not p then return end
  for dy = -10, 10, 10 do
    for dx = -8, 8, 8 do EnginePatch.perchTop(p.x + dx, p.z + dy) end
  end
end
local function tickTops()
  if tops and not pcall(tops.tick, tops) then tops:reset() end -- (a model let go of meanwhile)
end

function EnginePatch.metatileAt(x, y) return (tileAt(x, y)) end
function EnginePatch.behaviorName() return nil end
function EnginePatch.isBridge(x, y) return (tileAt(x, y)) == 115 end
function EnginePatch.isHotSprings() return false end
function EnginePatch.hotSpringsSheet() return nil end
function EnginePatch.signCells() return {} end

local warpCells = {}
function EnginePatch.isWarpCell(x, y)
  local p = player()
  if not p then return false end
  if warpCells.map ~= p.map then
    warpCells = { map = p.map }
    local ok, list = pcall(game.world.warps, game.world, p.map)
    for _, w in ipairs(ok and list or {}) do warpCells[w.x + w.z * 65536] = true end
  end
  return warpCells[x + y * 65536] == true
end

local SURF = { travel = "surf" }
function EnginePatch.cellFree(x, y)
  local p = player()
  if not p or EnginePatch.isWater(x, y) then return false end
  local ok, free = pcall(game.world.canStand, game.world, p.map, x, y, p.liftUp)
  return ok and free == true
end
function EnginePatch.waterFree(x, y)
  local p = player()
  if not p then return false end
  local ok, free = pcall(game.world.canStand, game.world, p.map, x, y, nil, SURF)
  return ok and free == true
end
function EnginePatch.objectOn(x, y)
  local p = player()
  if not p then return false end
  local w = game.world
  local state = EnginePatch.isWater(x, y) and SURF or nil
  local ok, hit = pcall(function()
    return w:canStand(p.map, x, y, p.liftUp, state, true) and not w:canStand(p.map, x, y, p.liftUp, state)
  end)
  return ok and hit == true
end

local DELTA = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
function EnginePatch.freeCellsAhead(cx, cy, dir, max)
  local d, n = DELTA[dir], 0
  if not d then return 0 end
  for i = 1, max or 3 do
    if not EnginePatch.cellFree(cx + d[1] * i, cy + d[2] * i) then break end
    n = n + 1
  end
  return n
end

local originals = {} -- name -> { the engine's function, ours }
local live -- { true } while installed
local probing = false
function EnginePatch.isProbingCanEnter() return probing end
local mover = {}
--- One step of a wild Pokemon: edges, cliffs and people as the engine's own walkers see them.
function EnginePatch.canEnter(_, tx, ty, opts)
  local p = player()
  opts = opts or {}
  if not (p and opts.dir and opts.fromX) then return false end
  mover.x, mover.z, mover.floor = opts.fromX, opts.fromY, nil
  local World = load(G .. "World")
  local ok, barred = pcall(originals.barred and originals.barred[1] or World.barred, game.world, p.map, mover, opts.dir)
  if not ok or barred then return false end
  if p.x == tx and p.z == ty then return false end
  local free = EnginePatch.isWater(tx, ty) and EnginePatch.waterFree or EnginePatch.cellFree
  if not free(tx, ty) then return false end
  if EnginePatch._blocks then
    probing = true
    local okB, hit = pcall(EnginePatch._blocks, tx, ty, nil)
    probing = false
    if okB and hit then return false end
  end
  return true
end
function EnginePatch.canEnterWhy(g, tx, ty, opts) return EnginePatch.canEnter(g, tx, ty, opts) end

-- ------- where the player can get to ----------------------------------------------

local MOVES = { CUT = { 15, 1 }, SURF = { 57, 3 }, STRENGTH = { 70, 2 }, ROCK_SMASH = { 249, 0 }, FLY = { 19, 4 } }
function EnginePatch.hasBadge(n)
  local p = player()
  return p ~= nil and type(p.badgeSet) == "table" and p.badgeSet[tostring((n or 1) - 1)] ~= nil
    and p.badgeSet[tostring((n or 1) - 1)] ~= false
end
function EnginePatch.hmUsable(key)
  local m = MOVES[key]
  local p = player()
  if not (m and p) then return false end
  if not EnginePatch.hasBadge(m[2] + 1) then return false end
  for _, r in ipairs(p.party or {}) do
    if not r.egg then for _, id in ipairs(r.moves or {}) do if id == m[1] then return true end end end
  end
  return false
end

function EnginePatch.reachStart()
  local p = player()
  if not p then return nil end
  return { x = p.x, y = p.z, state = { surfing = p.travel == "surf", elev = p.y } }
end

local LEDGE = { [56] = "right", [57] = "left", [58] = "up", [59] = "down" }
local OBSTACLE = { [84] = "STRENGTH", [85] = "ROCK_SMASH", [86] = "CUT" }
local NOBODY = {}
function EnginePatch.reachMover()
  local p = player()
  if not p then return nil end
  local world, map = game.world, p.map
  local barred = originals.barred and originals.barred[1] or load(G .. "World").barred
  -- people and item balls move or are picked up: only trees, rocks and boulders shut a way
  local empty = setmetatable({ allObjects = function() return NOBODY end }, { __index = world })
  local shut = {}
  for _, o in ipairs(world:allObjects(map) or NOBODY) do
    local move = OBSTACLE[o.sprite]
    if move and not o.hidden and not EnginePatch.hmUsable(move) and EnginePatch.objectOn(o.x, o.z) then
      shut[o.x + o.z * 65536] = true
    end
  end
  local states = { [true] = {}, [false] = {} }
  local function stateOf(surfing, elev)
    local set, k = states[surfing], elev or "none"
    if not set[k] then set[k] = { surfing = surfing, elev = elev } end
    return set[k]
  end
  local at = {}
  return function(x, y, dir, state)
    local d = DELTA[dir]
    local tx, ty = x + d[1], y + d[2]
    local kind, wall = tileAt(tx, ty)
    if not kind then return nil end
    if LEDGE[kind] == dir and not state.surfing then
      tx, ty = tx + d[1], ty + d[2]
      kind, wall = tileAt(tx, ty)
      if not kind or wall or waterKind(kind) then return nil end
      return tx, ty, stateOf(false, world:height(map, tx, ty, state.elev))
    end
    if wall or shut[tx + ty * 65536] then return nil end
    at.x, at.z, at.floor = x, y, state.elev
    local no, floor = barred(empty, map, at, dir)
    if no then return nil end
    local water = waterKind(kind)
    if water and not state.surfing then return nil end
    return tx, ty, stateOf(water, floor)
  end
end

function EnginePatch.reachFingerprint()
  local p = player()
  if not p then return nil end
  local n = p.map
  for i, key in ipairs({ "CUT", "ROCK_SMASH", "STRENGTH" }) do
    if EnginePatch.hmUsable(key) then n = n + 1000 * 2 ^ i end
  end
  for i, o in ipairs(game.world:allObjects(p.map) or NOBODY) do
    if OBSTACLE[o.sprite] then n = (n * 31 + i * 7 + o.x * 3 + o.z * 5 + (o.hidden and 1 or 0)) % 2147483647 end
  end
  return n
end

function EnginePatch.mapType(id)
  local row = mapRow(id)
  if not row then return nil end
  if row.kind == 1 then return 1 elseif row.kind == 2 then return 3 elseif row.kind == 3 then return 4 end
  return 8
end
function EnginePatch.skyAllowed(id)
  local mt = EnginePatch.mapType(id)
  return mt == 1 or mt == 3
end
local neighbours = {}
function EnginePatch.neighbourMapIds()
  local p = player()
  if not p then return {} end
  if neighbours.map == p.map then return neighbours.list end
  local out, seen = {}, { [p.map] = true }
  local Ids = load("src.mods.gen4.Ids")
  pcall(function()
    local w = game.world
    local l, t, r, b = w:bounds(p.map)
    local function look(x, y)
      local cell = w:cell(p.map, x, y)
      if cell and not seen[cell.map] then
        seen[cell.map] = true
        out[#out + 1] = Ids.map(cell.map)
      end
    end
    for x = l, r - 1, 32 do look(x, t - 1) look(x, b) end
    for y = t, b - 1, 32 do look(l - 1, y) look(r, y) end
  end)
  neighbours = { map = p.map, list = out }
  return out
end

-- the DS's weather numbers -> Gen 3's, which the rest of the mod reads
local WEATHER = { [1] = 3, [2] = 5, [3] = 13, [4] = 4, [5] = 4, [6] = 4, [7] = 8 }
function EnginePatch.weatherId()
  local p = player()
  if not p then return nil end
  local ok, id = pcall(game.world.weather, game.world, p.map)
  return ok and (WEATHER[id] or 0) or nil
end
function EnginePatch.localHour() return os.date("*t").hour end

-- ------- encounters ---------------------------------------------------------------

local function zoneActive(path)
  local p = player()
  local m = load(path)
  local ok, on = pcall(function() return m.active(p) end)
  return ok and on == true
end
local function inSafari() return zoneActive(G .. "safari.Zone") end
local function inContest() return zoneActive(G .. "field.BugContest") end
--- Safari Zone or Bug-Catching Contest: battles without the party's own fight.
function EnginePatch.safariActive() return inSafari() or inContest() end
function EnginePatch.isSweetScentFacility() return false end
function EnginePatch.ensureEncountersLoaded() end

local banks = {}
local function bankOf(id)
  local row, n = mapRow(id)
  if not (row and row.land) then return nil end
  local Wild, Swarm = load(G .. "battle.Wild"), load(G .. "field.Swarm")
  banks[row.land] = banks[row.land] or Wild.table(game.cart, row.land)
  local r = banks[row.land]
  if Swarm and Swarm.table then
    local ok, t = pcall(Swarm.table, game.cart, player(), n, r)
    if ok and t then r = t end
  end
  return r
end

local function periodNow()
  local hour = EnginePatch.localHour()
  return (hour < 4 or hour >= 20) and 2 or hour < 10 and 0 or 1
end

-- the Safari Zone's and the contest's own lists, which the map's table knows nothing of
local SAFARI_KINDS = { [0] = "land", "water", "oldRod", "goodRod", "superRod" }
local function safariTable(p)
  local Zone = load(G .. "safari.Zone")
  local set, own = Zone.places(p)
  if not set then return nil end
  local state, period, t = Zone.state(game.cart, p), periodNow(), {}
  for how = 0, 4 do
    local list, seen = {}, {}
    for _, place in ipairs(set) do
      for _, s in ipairs(Zone.encounters(game.cart, state, place, how, period, own)) do
        local had = seen[s.species]
        if had then
          had.minLevel, had.maxLevel = math.min(had.minLevel, s.level), math.max(had.maxLevel, s.level)
        elseif s.species > 0 then
          had = { species = s.species, minLevel = s.level, maxLevel = s.level }
          seen[s.species], list[#list + 1] = had, had
        end
      end
    end
    if #list > 0 then t[SAFARI_KINDS[how]] = list end
  end
  return t
end
local function contestTable(p)
  local t = { land = {} }
  for i, bug in ipairs(load(G .. "field.BugContest").encounters(game.cart, p.contest)) do
    t.land[i] = { species = bug.species, minLevel = bug.low, maxLevel = bug.high }
  end
  return t
end

--- The map's wild species right now (time of day, swarms), under Gen 3's area names.
function EnginePatch.tableFor(id)
  local p = player()
  if not p then return nil end
  local ok, out = pcall(function()
    if mapNumber(id) == p.map then
      if inContest() then return contestTable(p) end
      if inSafari() then return safariTable(p) end
    end
    local r = bankOf(id)
    if not r then return nil end
    local Wild = load(G .. "battle.Wild")
    local hour, t = EnginePatch.localHour(), {}
    if r.u8(0) > 0 then
      local period = periodNow()
      t.land = {}
      for i = 0, 11 do
        local sp, lv = r.u16(20 + period * 24 + i * 2), r.u8(8 + i)
        if sp > 0 then t.land[#t.land + 1] = { species = sp, minLevel = lv, maxLevel = lv } end
      end
    end
    if r.u8(1) > 0 then
      t.water = {}
      for i = 0, 4 do
        local at = 100 + i * 4
        local a, b, sp = r.u8(at), r.u8(at + 1), r.u16(at + 2)
        if sp > 0 then t.water[#t.water + 1] = { species = sp, minLevel = math.min(a, b), maxLevel = math.max(a, b) } end
      end
    end
    for rod, key in ipairs({ "oldRod", "goodRod", "superRod" }) do
      local list = {}
      for _, s in ipairs(Wild.pool(r, hour, rod)) do if s.species > 0 then list[#list + 1] = s end end
      if #list > 0 then t[key] = list end
    end
    return next(t) and t or nil
  end)
  if not ok then warn("encounter table", out) return nil end
  return out
end

--- A whole encounter by the engine's own rules (ability, radio, swarm, roamers), without the
--- step chance: the first two rolls of Wild.roll are only "does anything appear". `cell`:
--- where it is to stand (the Safari Zone's six areas each have their own Pokemon).
function EnginePatch.rollSweetScent(id, terrain, cell)
  local p = player()
  if not p then return nil end
  local ok, enc = pcall(function()
    local Wild, Roamer = load(G .. "battle.Wild"), load(G .. "field.Roamer")
    local Unown, Shiny = load(G .. "Unown"), load(G .. "battle.Shiny")
    if not Unown.stirs(p) then return nil end
    local r = bankOf(id)
    if not r then return nil end
    local lead = Wild.lead(game) or { ability = 0 }
    lead.level = 0 -- (a strong lead scaring the weak ones off is the step roll's business)
    local calls = 0
    local function random(a, b)
      calls = calls + 1
      if calls <= 2 then return 1 end
      if b then return math.random(a, b) end
      return math.random(a)
    end
    local surf = terrain == "water"
    local contest, safari = inContest(), inSafari() and p or nil
    if safari and cell then safari = setmetatable({ x = cell.x, z = cell.y }, { __index = p }) end
    local species, level, roamer, roamerId = Wild.roll(game.cart, r, random, EnginePatch.localHour(), {
      surf = surf or nil, lead = lead, radio = Wild.radio(game), weather = game.world:weather(p.map),
      roamers = not (p.flags and p.flags["2401"]) and Roamer.atMap(p, p.map) or nil,
      contest = contest and p or nil, safari = safari,
    })
    if not species then return nil end
    if roamer then
      return { species = species, level = level, personality = roamer.pid, ivs = HgMons.ivsFromList(roamer.ivs),
               roamer = true, record = roamer, roamerId = roamerId }
    end
    -- (both make up to four for one with a perfect IV)
    local who = (contest or safari) and load(G .. "field.BugContest").identity(game.cart, species, nil, p)
      or Shiny.identity(game.cart, p, species, nil, true)
    local form
    if species == Unown.species then form = Unown.wild(game).form() end -- (its letter, by the engine's rules)
    return { species = species, level = level, form = form, personality = who.pid, ivs = HgMons.ivsFromList(who.ivs),
             wildKind = contest and "contest" or safari and "safari" or nil }
  end)
  if not ok then warn("encounter roll", enc) return nil end
  return enc
end
--- An encounter whose species another mod changed: who it is is rolled anew for that species.
function EnginePatch.identify(enc)
  local ok, err = pcall(function()
    local Unown = load(G .. "Unown")
    local who = load(G .. "battle.Shiny").identity(game.cart, player(), enc.species, nil, true)
    enc.personality, enc.ivs, enc.item = who.pid, HgMons.ivsFromList(who.ivs), nil
    enc.form = enc.species == Unown.species and Unown.wild(game).form() or nil
  end)
  if not ok then warn("encounter identity", err) end
  return enc
end

--- The roaming legendary on this map as it is now: `species` picks one, since Raikou and
--- Entei can share a Route.
function EnginePatch.roamerNow(species)
  local p = player()
  local Roamer = load(G .. "field.Roamer")
  local ok, list = pcall(function() return Roamer.atMap(p, p.map) end)
  local hit
  for _, r in ipairs(ok and list or NOBODY) do
    if not hit and (species == nil or r.record.species == species) then hit = r end
  end
  if not hit then return nil end
  local r = hit.record
  return { species = r.species, level = r.level, personality = r.pid, ivs = HgMons.ivsFromList(r.ivs),
           roamer = true, record = r, roamerId = hit.id }
end

function EnginePatch.randomPersonality()
  return math.random(0, 65535) * 65536 + math.random(0, 65535)
end
function EnginePatch.repelAllows(level)
  local p = player()
  if not p or (p.repel or 0) <= 0 then return true end
  local lead = EnginePatch.leadPartyMon()
  return not lead or level >= lead.level
end
function EnginePatch.trainerIds()
  local p = player()
  return p and { otId = p.trainerId or 0, otSecretId = p.secretId or 0 } or nil
end
function EnginePatch.isShiny(pid, otId, otSecret)
  local ids = EnginePatch.trainerIds() or {}
  local Shiny = load(G .. "battle.Shiny")
  local ok, yes = pcall(function()
    return Shiny.check((otSecret or ids.otSecretId or 0) * 65536 + (otId or ids.otId or 0), pid)
  end)
  return ok and yes == true
end
function EnginePatch.isCaught(species)
  local p = player()
  return p ~= nil and type(p.caught) == "table" and p.caught[tostring(species)] == true
end

-- ------- battles ------------------------------------------------------------------

local RESULTS = { won = "win", lost = "lose", caught = "caught" }
local GENDERS = { M = 0, F = 1, U = 2 }
function EnginePatch.startWild(_, enc, opts)
  local p = player()
  if not p or game.battle or not game:roaming() then return nil, "the field is busy" end
  local Shiny, Contest = load(G .. "battle.Shiny"), load(G .. "field.BugContest")
  local how
  if not enc.roamer then
    -- (one that flew in, dived or hid in a phenomenon was never rolled by the engine: no IVs yet,
    -- but it is still the Pokemon on screen -- its nature, its gender, a shiny one shiny)
    local ivs = HgMons.ivsToList(enc.ivs)
    if not ivs then
      ivs = {}
      for i = 1, 6 do ivs[i] = math.random(0, 31) end
    end
    how = { id = { pid = enc.personality, ivs = ivs,
                   gender = GENDERS[HgMons.gender(enc.species, enc.personality)] or 2 } }
    if not how.id.pid then how = nil end
    if how and enc.form then
      how.form = enc.form
    elseif how and enc.species == 201 then
      local ok, w = pcall(function() return load(G .. "Unown").wild(game) end)
      how.form = ok and w and w.form or nil
    end
  end
  -- the Safari Zone and the contest make their foe themselves: it is still this one
  local shinyId, contestId = Shiny.identity, Contest and Contest.identity
  local id = how and how.id
  if id and EnginePatch.safariActive() then
    Shiny.identity = function() return id end
    if contestId then Contest.identity = function() return id end end
  end
  local ok, err = pcall(game.startBattle, game, enc.species, enc.level, nil,
    enc.roamer and enc.record or nil, enc.roamer and enc.roamerId or nil, how)
  Shiny.identity = shinyId
  if contestId then Contest.identity = contestId end
  local b = game.battle
  if not ok or not b then return nil, err or "no battle" end
  game.buffer = nil
  local foe = b.foe
  if foe and not enc.roamer then
    if tonumber(enc.hp) then foe.hp = math.max(1, math.min(foe.maxHp, enc.hp)) end
    if enc.item ~= nil then
      local item = enc.item ~= 0 and enc.item or nil
      foe.item = item
      pcall(function() load(G .. "battle.Rules").hold(game.cart, foe, item) end)
    end
  end
  local done, onEnd = opts and opts.done, b.onEnd
  if done then
    b.onEnd = function(result, ...)
      if onEnd then onEnd(result, ...) end
      done(RESULTS[result] or "run")
    end
  end
  return true
end

-- the mod's own wild battles (lib/hg_battles.lua): a plain one, changed before it is first drawn
local function startOwn(enc, opts, change)
  local ended = false
  local ok, err = EnginePatch.startWild(nil, enc, { done = function(result)
    ended = true
    HgBattles.stop()
    if opts.done then opts.done(result) end
  end })
  if not ok then return nil, err end
  if ended then return true end
  local okC, made, why = pcall(change, game.battle)
  if not okC or not made then
    -- (the battle is on all the same: against the one foe alone)
    HgBattles.stop()
    warn("battle", okC and why or made)
  end
  return true
end

--- A wild group's leader with the rest of the group on screen (see lib/wild_herd.lua).
function EnginePatch.startWildHerd(_, enc, herd, opts, WildHerd)
  return startOwn(enc, opts, function(b) return HgBattles.herd(b, herd, opts, WildHerd) end)
end
EnginePatch.endWildHerd = HgBattles.stop

--- Two wild Pokemon at once (see lib/wild_double.lua). `encs` = { first, second }.
function EnginePatch.startWildDouble(_, encs, opts, WildDouble)
  return startOwn(encs[1], opts, function(b) return HgBattles.pair(b, encs[2], opts, WildDouble) end)
end
function EnginePatch.wildDoubleActive() return HgBattles.double() ~= nil end
EnginePatch.wildDoubleFoes = HgBattles.foes
EnginePatch.endWildDouble = HgBattles.stop

function EnginePatch.battleActive() return game ~= nil and game.battle ~= nil end
function EnginePatch.battleTransitionActive() return game ~= nil and game.battle ~= nil end
function EnginePatch.setFoeStage(stat, stage)
  local foe = game and game.battle and game.battle.foe
  if not (foe and type(foe.stages) == "table") then return false end
  foe.stages[stat] = math.max(-6, math.min(6, stage))
  return true
end
function EnginePatch.wildHeldItem(species) return HgMons.wildHeldItem(species) end
local scentFailed = false -- (nobody was near enough: the engine says so itself)
function EnginePatch.sweetScentFail() scentFailed = true return true end

-- ------- the Pokemon (lib/hg_mons.lua) --------------------------------------------

--- One picture of a partner the cartridge draws: { width, height, rgba }, or nil. `pose` 0 / 1.
function EnginePatch.partnerPicture(dex, form, gender, dir, pose, shiny)
  local Actors = load(G .. "Actors")
  local actors = game and game.scene and game.scene.actors
  if not (Actors and actors) then return nil end
  return actors:frame(Actors.follower(dex, form, gender), dir, pose, nil, shiny)
end

EnginePatch.nationalFor = HgMons.national
EnginePatch.speciesForNational = HgMons.speciesFor

--- The species number behind what a hook hands a mod: a number, or (mod API 3) its name
--- ("PIDGEY"). nil when unknown.
function EnginePatch.speciesNumber(id)
  if tonumber(id) then return tonumber(id) end
  local Records = type(id) == "string" and load("src.mods.UnifiedRecords")
  if not Records then return nil end
  local ok, n = pcall(Records.nativeId, id, "species", 4, game and game.data)
  return ok and tonumber(n) or nil
end
EnginePatch.speciesTypes = HgMons.types
EnginePatch.typeName = HgMons.typeName
EnginePatch.heightDm = HgMons.heightDm
EnginePatch.baseStatTotal = HgMons.baseStatTotal
EnginePatch.eggGroups = HgMons.eggGroups
EnginePatch.genderOf = HgMons.gender
EnginePatch.abilityName = HgMons.abilityName
EnginePatch.partyMons = HgMons.party
EnginePatch.displayName = HgMons.displayName
EnginePatch.setFriendship = HgMons.setFriendship
EnginePatch.buildWildFighter = HgMons.wildFighter
EnginePatch.battlerOf = HgMons.battlerOf
EnginePatch.moveRow = HgMons.moveRow
EnginePatch.moveDamage = HgMons.moveDamage
EnginePatch.moveDisplayName = HgMons.moveName
EnginePatch.expGain = HgMons.expGain
EnginePatch.expApply = HgMons.expApply
EnginePatch.movesLearnedAt = HgMons.movesLearnedAt
EnginePatch.knowsMove = HgMons.knowsMove
EnginePatch.evolutionTarget = HgMons.evolutionTarget
EnginePatch.startEvolution = HgMons.startEvolution
EnginePatch.startMoveLearn = HgMons.startMoveLearn
EnginePatch.itemCatalog = HgMons.itemCatalog
EnginePatch.itemName = HgMons.itemName
EnginePatch.bagAdd = HgMons.bagAdd
EnginePatch.bagCanAdd = HgMons.bagCanAdd
function EnginePatch.preloadHeights() HgMons.heightDm(1) end
function EnginePatch.isFlying(s) local a, b = HgMons.types(s) return a == 2 or b == 2 end
function EnginePatch.isWaterType(s) local a, b = HgMons.types(s) return a == 11 or b == 11 end
function EnginePatch.friendshipOf(mon) return mon and mon.friendship or 70 end
function EnginePatch.holdsExpShare(mon) return type(mon) == "table" and mon.item == 216 end
function EnginePatch.moveNumber(id) return tonumber(id) end
function EnginePatch.leadPartyMon()
  local p = player()
  for _, r in ipairs(p and p.party or NOBODY) do
    if r.species and not r.egg and (r.hp == nil or r.hp > 0) then return HgMons.wrap(r) end
  end
  return nil
end
function EnginePatch.leadPartySpecies()
  local mon = EnginePatch.leadPartyMon()
  return mon and mon.species
end
function EnginePatch.clearStatus(mon)
  local r = HgMons.record(mon)
  if type(r) ~= "table" then return false end
  local had = r.status ~= nil
  r.status, r.sleep = nil, nil
  return had
end
function EnginePatch.forageAllowed(types)
  local mt = EnginePatch.mapType()
  local p = player()
  if not (mt and types and types[mt]) or EnginePatch.safariActive() then return false end
  return not p.travel and not EnginePatch.isWater(p.x, p.z)
end

-- ------- the player and the partner -----------------------------------------------

-- a plain step (not a warp, stairs or a scene moving them)
local function stepping()
  local m = game and game.motion
  return m and m.dest and m.elapsed and not m.position and not m.update and m or nil
end

local cellOut = {}
function EnginePatch.playerCell()
  local p = player()
  if not p then return nil end
  local m = game.motion
  local d = m and m.dest
  cellOut.x, cellOut.y, cellOut.facing, cellOut.moving = p.x, p.z, p.dir, m ~= nil
  cellOut.targetX, cellOut.targetY = d and d.x or p.x, d and d.z or p.z
  return cellOut
end
function EnginePatch.playerPixel()
  local p = player()
  if not p then return 0, 0 end
  local m = stepping()
  if not m then return p.x * 16, p.z * 16 end
  local t = math.min(1, m.elapsed / m.duration)
  return (p.x + (m.dest.x - p.x) * t) * 16, (p.z + (m.dest.z - p.z) * t) * 16
end
function EnginePatch.playerFacing() local p = player() return p and p.dir or "down" end
function EnginePatch.playerElevation() return 0 end
function EnginePatch.playerIsRunning()
  local m = stepping()
  return m ~= nil and (m.ticks or 8) <= 4
end
local surfState = {}
function EnginePatch.playerSurfState()
  local p = player()
  surfState.surfing, surfState.dismounting = p ~= nil and p.travel == "surf", false
  return surfState
end
function EnginePatch.playerBiking() return false end -- (its own ball scene puts the partner away)

-- Fly (field/Fly.lua, field/CutIn.lua): the engine's cutscene moves a bird (`flyer`) and the
-- player's picture (`trainer`) over the screen; lib/fly_mount.lua draws a Pokemon for the bird.
local flight -- the running Fly's Show
local stageBird = { bird = {} }
function EnginePatch.flyMoveId() return 19 end
function EnginePatch.playerTraveling()
  if flight and (flight.done or not game or game.motion ~= flight) then flight = nil end
  return flight ~= nil
end
--- The cutscene's stage while there is a bird to draw, or nil.
function EnginePatch.flyStage()
  local s = EnginePatch.playerTraveling() and flight.pictures and flight.pictures[1]
  return s and s.flyer and s.trainer and s.flyer.shown and s or nil
end
--- Whether it carries the player: the trainer's two riding poses.
function EnginePatch.flyCarrying(s)
  local move = s.trainer.move
  return s.trainer.shown ~= false and (move == 2 or move == 3)
end
function EnginePatch.flyAnims(out)
  for i = #out, 1, -1 do out[i] = nil end
  if EnginePatch.flyStage() then out[1] = stageBird end
  return #out
end
function EnginePatch.healingActive() return false end -- (the nurse's own script calls it in)
function EnginePatch.leadingNpc() return false end
-- The engine's scenes know the partner and place it themselves, so it stays out; but one that
-- walks people about (a trainer coming up) ends whatever it was doing for its job.
local walked -- the event that did
function EnginePatch.sceneRunning()
  local events = game and game.events
  local event = events and events.thread
  if not event then walked = nil return false end
  if events.tracks then walked = event end
  return walked == event
end
function EnginePatch.playerPose() return false end
function EnginePatch.liftPlayer() end
function EnginePatch.viewSize() return 288, 240 end

local npc
--- The partner as Gen 3's follower table: one table for as long as it stays out.
function EnginePatch.followerCurrent()
  local p = player()
  local f = game and game.follower
  if not (p and f and game:followerVisible()) then npc = nil return nil end
  if not npc or npc._map ~= p.map and math.abs(npc.cellX - f.x) + math.abs(npc.cellY - f.z) > 2 then
    npc = { cellX = f.x, cellY = f.z, elevation = 0, hidden = false, sprite = npc and npc.sprite }
  end
  npc._map = p.map
  npc.cellX, npc.cellY = f.x, f.z
  local m = stepping()
  local moving = m ~= nil and (f.x ~= p.x or f.z ~= p.z)
  local t = moving and math.min(1, m.elapsed / m.duration) or 0
  npc.moving = moving
  npc.targetX, npc.targetY = moving and p.x or f.x, moving and p.z or f.z
  npc.stepFrames = moving and math.max(1, math.floor(m.duration * 60 + 0.5)) or 16
  npc.progress = moving and math.floor(t * npc.stepFrames) or 0
  npc.px, npc.py = (f.x + (npc.targetX - f.x) * t) * 16, (f.z + (npc.targetY - f.z) * t) * 16
  local dir = f.facing or f.dir
  if moving then
    local dx, dy = p.x - f.x, p.z - f.z
    dir = dx > 0 and "right" or dx < 0 and "left" or dy > 0 and "down" or "up"
  end
  npc.facing = dir or "down"
  return npc
end
function EnginePatch.followerInFacingCell()
  local p, n = player(), EnginePatch.followerCurrent()
  local d = p and DELTA[p.dir]
  if d and n and not n.hidden and n.cellX == p.x + d[1] and n.cellY == p.z + d[2] then return n end
  return nil
end

-- ------- busy, locks --------------------------------------------------------------

local locks = {}
function EnginePatch.lockField(tag) locks[tag or "default"] = true return true end
function EnginePatch.unlockField(tag) locks[tag or "default"] = nil return true end
function EnginePatch.fieldLockHeld(tag) return locks[tag or "default"] == true end
function EnginePatch.retryUnlocks() end

function EnginePatch.fieldBusy()
  if not player() then return true end
  if not game:roaming() then return true end
  return game.motion ~= nil and game.motion.update ~= nil
end
function EnginePatch.stepEventsBusy() return false end
function EnginePatch.gameFree()
  return not EnginePatch.fieldBusy() and not game.battle and not game.motion and next(locks) == nil
end
function EnginePatch.uiBusy()
  return game ~= nil and (game.menu ~= nil or game.pc ~= nil or game.namingScreen ~= nil or game.list ~= nil)
end
function EnginePatch.screenBusy()
  return not player() or game.battle ~= nil or game.menu ~= nil or game.pc ~= nil or game.fade ~= nil
    or game.namingScreen ~= nil or game.title ~= nil or game.events.thread ~= nil
end
function EnginePatch.canStartInteraction()
  return not EnginePatch.fieldBusy() and next(locks) == nil and not game.motion
end

-- ------- messages, choices, fonts -------------------------------------------------

local message -- { stay } while a message of ours is up
-- Gen 3's pen codes (0xFC, command, argument) mean nothing to the DS font, which has other arrows
-- and only some of the full-width signs Japanese is written with (the rest came out as "?")
local SIGNS = { ["！"] = "!", ["？"] = "?", ["："] = ":", ["「"] = "“", ["」"] = "”" }
local function known(text)
  if not text:find("[\227\239]") then return text end
  return (text:gsub("[\227\239][\128-\191][\128-\191]", SIGNS))
end
EnginePatch._known = known -- (tests/engine_hg_probe_test.lua)
local function dsText(text)
  return known((tostring(text):gsub("\252\19.", " "):gsub("\252..", ""):gsub("▶", "→"):gsub("◀", "←")))
end
function EnginePatch.showMessage(text, opts)
  if not player() then return false end
  opts = opts or {}
  text = dsText(text):gsub("\f", "\r") -- (the DS's page break)
  local mine = { stay = opts.stay == true }
  local ok = pcall(game.say, game, text, function()
    if message == mine then message = nil end
    if opts.done then opts.done() end
  end)
  message = ok and mine or nil
  return ok
end
function EnginePatch.isMessageOpen() return game ~= nil and game.dialog ~= nil end
function EnginePatch.messageOnLastPage()
  return game ~= nil and game.dialog ~= nil and #(game.pages or NOBODY) == 0 and not game:isPrinting()
end
function EnginePatch.closeStayMessage()
  if message and game.dialog then
    game.dialog, game.pages, game.after, game.prompt = nil, nil, nil, nil
  end
  message = nil
  return true
end
function EnginePatch.showChoice(options, default, cb)
  if not player() or game.list then return false end
  local items, width = {}, 72
  local font = game.hud.regular
  for i, text in ipairs(options) do
    text = dsText(text)
    items[i] = { text = text, value = i - 1 }
    width = math.max(width, math.ceil(font:width(text) / 8) * 8 + 16)
  end
  game.list = { items = items, cursor = (default or 0) + 1, question = game.dialog,
    left = 248 - width, top = 136 - 16 * math.min(#items, 8),
    done = function(value) if cb then cb(value == 0xfffe and 127 or value) end end }
  return true
end
function EnginePatch.choiceActive() return game ~= nil and game.list ~= nil end
--- The message window in 8 px tiles.
function EnginePatch.dialogueWindow() return { left = 2, top = 19, w = 27, h = 4 } end

function EnginePatch.fontLayout() return "hg" end
function EnginePatch.measureText(text)
  local ok, w = pcall(function() return game.hud.regular:width(known(text)) end)
  return ok and w or #tostring(text) * 6
end
local WHITE_INK = { color = { 1, 1, 1 }, shadow = false }
local DARK_INK = { shadow = false }
function EnginePatch.drawText(text, x, y, opts)
  local ink = opts and opts.colorName == "WHITE" and WHITE_INK or DARK_INK
  pcall(function() game.hud.regular:draw(known(text), x, y, ink) end)
  return EnginePatch.measureText(text)
end

-- ------- sounds -------------------------------------------------------------------

local SOUNDS = { SE_SUPER_EFFECTIVE = 1788, SE_NOT_EFFECTIVE = 1789, SE_EFFECTIVE = 1790, SE_BALL_OPEN = 1798 }
local function effect(id)
  local ok, played = pcall(function() return game.audio:effect(id) end)
  return ok and played ~= false
end
function EnginePatch.playSeNamed(name) return effect(SOUNDS[name] or 1790) end
function EnginePatch.playSelect() return effect(1500) end
function EnginePatch.playSuccess() return effect(1804) end
function EnginePatch.playCry(species)
  local ok, played = pcall(function() return game.audio:cry(species) end)
  return ok and played ~= false
end
function EnginePatch.cryFinished()
  local ok, on = pcall(function() return game.audio:cryPlaying() end)
  return not (ok and on)
end

-- ------- ground effects: the engine's own -----------------------------------------

function EnginePatch.grassSheet() return nil end
function EnginePatch.grassCover() return nil end -- (the scene's own grass stands in front of feet)
function EnginePatch.grassRustle() return nil end
function EnginePatch.fieldEffectSheet() return nil end
function EnginePatch.reflectionKind() return 0 end
function EnginePatch.reflectiveAt() return false end
function EnginePatch.reflectionWobble() return 1 end
function EnginePatch.coverReflections() end
function EnginePatch.ripplesAt(x, y)
  local kind, wall = tileAt(x, y)
  if not kind or wall then return false end
  if npc and npc.cellX == x and npc.cellY == y then return false end -- (the engine does the partner's)
  return kind == 2 or kind == 3 or kind == 22 or kind == 29 or waterKind(kind)
end
local spot = {}
function EnginePatch.startRipple(x, y)
  local p = player()
  if not p then return false end
  return (pcall(function()
    local kind = tileAt(x, y)
    spot.map, spot.x, spot.z = p.map, x, y
    if kind == 2 or kind == 3 then return game.scene.grass:step(spot, game.time) end
    local list = game.scene.ground.list
    list[#list + 1] = { map = p.map, x = x * 16 + 8, y = game.world:height(p.map, x, y, p.y) - 8, z = y * 16 + 9,
      start = game.time, life = 9, archive = "a/1/0/3", model = 0x1d, clips = { 0x86 }, tag = "rings" .. #list }
  end))
end

-- ------- the party menu -----------------------------------------------------------

local function partyScreen()
  local Party = load(G .. "Party")
  local menu = game and game.menu
  for _, m in ipairs({ menu or false, menu and menu.panel or false, menu and menu.party or false }) do
    if m and getmetatable(m) == Party then return m end
  end
  return nil
end
--- Shows `text` over the open party screen (its own notice window).
function EnginePatch.partyNotice(text)
  local screen = partyScreen()
  if screen then screen.notice = text end
  return screen ~= nil
end
--- The Pokemon chosen on the open party screen (the hook itself hands out a copy for mods,
--- with names in the place of numbers).
function EnginePatch.partyChosen()
  local screen, p = partyScreen(), player()
  local record = screen and p and p.party and p.party[screen.cursor]
  return record and HgMons.wrap(record) or nil
end

-- ------- options ------------------------------------------------------------------

function EnginePatch.setModOption(g, modId, key, value)
  local ManagerState = load("src.mods.ManagerState")
  if not (g and ManagerState and ManagerState.setOption) then return false end
  -- (the DS game keeps its options beside the save: its `save` is a function)
  local host = { save = { options = g.options }, mods = g.mods, writeOptions = function() return g:writeOptions() end }
  local state = setmetatable({ game = host, notify = function() end }, { __index = ManagerState })
  local ok, result = pcall(ManagerState.setOption, state, modId, key, value)
  return ok and result ~= false
end

-- ------- drawing ------------------------------------------------------------------

--- Is the scene drawn finer than the DS's own pixels (the game's High Res Models option)? Only
--- then are there enough of them to show a species smaller than its art (Species Sizes).
function EnginePatch.highRes()
  return game ~= nil and type(game.options) == "table" and game.options.highResModels == true
end

--- Our actors are stood up in a 3D world, each as a picture of its own.
function EnginePatch.cardActors() return true end
EnginePatch.liftsActors = true -- (an actor's `rise`: world px over the ground, a bird in the air)

local pictures = HgPictures.new()
local actors = {}
local entries = {}
local monSprite
local partnerActor = {}

local function entryOf(i)
  local e = entries[i]
  if not e then
    e = {}
    e.picture = function() return e.pose end
    entries[i] = e
  end
  return e
end

-- The land's height at a cell (the scene looks it up where a picture stands, and ours may
-- stand a little in front of its place).
local function groundAt(p, x, z)
  local ok, y = pcall(game.scene.height, game.scene, p.map, x, z, p.y)
  return ok and y or p.y
end

--- Can an actor `dx`, `dy` px from the player be on the screen? Each one costs two canvases a
--- frame, so those that cannot are left out. (Zoomed out or tilted, the scene shows more: all.)
function EnginePatch.inScene(scene, dx, dy)
  if scene and ((tonumber(scene.zoom) or 1) ~= 1 or (tonumber(scene.tilt) or 0) ~= 0) then return true end
  return dx > -200 and dx < 200 and dy > -176 and dy < 176
end

-- TALL GRASS stands in front of the feet of whoever is on its tile, but the scene only does that
-- for someone exactly on a tile: the partner standing a little off it (its spacing) and the
-- members of a group beside their leader stood on top of the grass. Whoever rests off its tile
-- gets tufts of its own at its feet (tiles of the scene's own list, for one frame); one on the
-- move takes its tile's, as the game's own do. Wide ones get several side by side.
local function clearTufts()
  local tiles = game.scene and game.scene.grass and game.scene.grass.tiles
  for i = tiles and #tiles or 0, 1, -1 do
    if tiles[i].wohTuft then table.remove(tiles, i) end
  end
end

local function coverFeet(e, a, r)
  local tiles = game.scene and game.scene.grass and game.scene.grass.tiles
  if not tiles or e.y or not r then return end
  local act = r.act
  if (tonumber(r.recall) or 1) < 0.5 or (tonumber(r.alpha) or 1) < 0.4 then return end
  if act and ((tonumber(act.sink) or 0) > 0.5 or (tonumber(act.dy) or 0) < -4) then return end
  local p = player()
  if a._gAt ~= game.time then
    a._gMoving, a._gAt = a._gx ~= a.x or a._gy ~= a.y, game.time
    a._gx, a._gy = a.x, a.y
  end
  local cell = a._gCell or {}
  a._gCell = cell
  cell.map, cell.x, cell.z = p.map, math.floor(e.x + 0.5), math.floor(e.z + 0.5)
  if e.target then return end -- (the engine's own step)
  if a._gMoving then e.target = cell return end
  local okW, w, _, k = pcall(r.drawSize, r, a.facing)
  local n = HgPictures.tufts(okW and w and w * (k or 1))
  local centred = e.x % 1 == 0 and e.z % 1 == 0
  if centred and n == 1 then return end
  e.followFrom = cell -- (no shadow on the grass)
  for i = 1, n do
    local x = e.x + (i - (n + 1) / 2)
    -- (a tuft is a tile wide: one reaching over the patch's edge stood in front of whoever is
    -- beside the grass -- the player next to a partner fighting in it. Kept inside the patch.)
    local left, right = math.floor(x), math.ceil(x)
    local kind, other = tileAt(left, cell.z), tileAt(right, cell.z)
    if kind ~= 2 and kind ~= 3 then kind, x = other, right
    elseif other ~= 2 and other ~= 3 then x = left end
    if kind == 2 or kind == 3 then
      tiles[#tiles + 1] = { map = p.map, x = x, z = e.z, kind = kind, occupied = true, wohTuft = true }
    end
  end
end

local function buildCast(hooks, cast)
  local p = player()
  clearTufts()
  local HdField = V.require("hd_field")
  if HdField.notePanelAsk then HdField.notePanelAsk() end
  V.require("panel_marks").LABEL = 224
  local px, py = EnginePatch.playerPixel()
  local vw, vh = EnginePatch.viewSize()
  local camX, camY = px + 8 - vw / 2, py + 8 - vh / 2
  if not monSprite then
    local ok, id = pcall(load(G .. "Actors").follower, 16, 0, 0)
    monSprite = ok and id or HgPictures.MON_SPRITE
  end
  pictures:begin()
  local view = game.scene and game.scene.view

  -- the partner: our art in the engine's place for it
  local c = cast[2]
  local n = c and EnginePatch.followerCurrent()
  local r = n and n.sprite
  if r then
    if n.hidden or (tonumber(r.recall) or 1) <= 0.02 then
      c.hidden = true
    elseif not c.hidden then
      local a = partnerActor
      a.renderer, a.x, a.y, a.facing, a.walkPhase, a.kind = r, n.px, n.py, c.dir or n.facing, 0, "follower"
      local moved = hooks.followerActor and hooks.followerActor(a) or a
      local pose, k, near = pictures:draw(moved, view)
      if pose then
        c.picture = function() return pose end
        c.x, c.z = c.x + (moved.x - n.px) / 16, c.z + (moved.y - n.py) / 16
        if near > 0 then
          c.y = c.y or groundAt(p, c.x, c.z)
          c.z = c.z + near / 16
        end
        c.scale, c.white, c.large = (c.scale or 1) * k, nil, nil
        coverFeet(c, moved, r)
      end
    end
  end

  for i = #actors, 1, -1 do actors[i] = nil end
  hooks.collectActors(actors, camX, camY)
  for i = 1, #actors do
    local a = actors[i]
    if a.x and a.y and (a.renderer or a.draw) and EnginePatch.inScene(game.scene, a.x - px, a.y - py) then
      local pose, k, near = pictures:draw(a, view)
      if pose then
        local e = entryOf(i)
        e.pose, e.scale, e.alpha = pose, k, nil
        e.x, e.z, e.floor, e.dir = a.x / 16, a.y / 16, p.y, a.facing or "down"
        local rise = tonumber(a.rise) or 0
        e.y = (near > 0 or rise > 0) and groundAt(p, e.x, e.z) + rise or nil
        e.z = e.z + near / 16
        e.sprite = a.kind == "wild_mon" and monSprite or HgPictures.MARK_SPRITE
        e.frame, e.map = 0, p.map
        e.target, e.followFrom = nil, nil
        if a.kind == "wild_mon" then coverFeet(e, a, a.renderer) end
        cast[#cast + 1] = e
      elseif k then
        warn("drawing " .. tostring(a.kind), k)
      end
    end
  end
end

-- ------- install ------------------------------------------------------------------

-- Sweet Scent called wild Pokemon over by itself: the engine's "nothing here" line (event 2018)
-- is not said once.
local NOTHING_CAME = 2018
local function hushNothing()
  local events = game.events
  events.begin = function(self, id, ...)
    events.begin = nil -- (back to the class's own)
    if id == NOTHING_CAME then return end
    return self:begin(id, ...)
  end
end

local function wrapOptional(hooks, wrap)
  -- in place of its instant battle (lib/spawn_manager.lua sweetScent)
  wrap("scent", function(orig) return function(self, ...)
    if hooks.sweetScent and self == game then
      scentFailed = false
      local okS, handled = pcall(hooks.sweetScent)
      if not okS then warn("Sweet Scent", handled)
      elseif handled == true then
        if not scentFailed then hushNothing() end
        return nil
      end
    end
    return orig(self, ...)
  end end)
  wrap("flyStart", function(orig) return function(self, slot, ...)
    local mon = self.player and self.player.party[slot]
    if hooks.flyStarted and mon then pcall(hooks.flyStarted, HgMons.wrap(mon)) end
    local task = orig(self, slot, ...)
    flight = self.motion
    return task
  end end)
  -- the bird is one cell of the flight's pictures, drawn where the engine keeps it between
  -- the banner, the player and the streaks: ours is drawn from that very call
  wrap("uiCell", function(orig) return function(cart, path, tilesId, cellsId, index, ...)
    local cell = orig(cart, path, tilesId, cellsId, index, ...)
    if path ~= "a/0/9/3" or tilesId ~= 11 or cellsId ~= 12 then return cell end
    return function(x, y)
      local s = EnginePatch.flyStage()
      if live and live[1] and s and s.rider ~= "lance" and hooks.flyMountActive and hooks.flyMountActive() then
        local g, f = love.graphics, s.flyer
        g.push("all")
        g.scale(1 / f.scale)
        g.translate(-math.floor(f.x), -math.floor(f.y))
        local okD, drawn = pcall(hooks.flyMountDraw, s)
        g.pop()
        if okD and drawn then return end
        if not okD then warn("Fly Mount", drawn) end
      end
      return cell(x, y)
    end
  end end)
  -- carrying the player it is under them (they sit on it), and it does not turn like the bird
  wrap("showDraw", function(orig) return function(self, ...)
    local s = self == flight and hooks.flyMountActive and hooks.flyMountActive() and EnginePatch.flyStage()
    if not s then return orig(self, ...) end
    local f = s.flyer
    local behind, turn = f.behind, f.turn
    f.behind, f.turn = behind or EnginePatch.flyCarrying(s), 0
    local okD, err = pcall(orig, self, ...)
    f.behind, f.turn = behind, turn
    if not okD then error(err, 0) end
  end end)
end

function EnginePatch.install(hooks, log)
  if EnginePatch._installed then return true end
  modLog = log
  local ok, missing = EnginePatch.probe()
  if not ok then return false, missing end
  EnginePatch._blocks = hooks.blocks

  -- the engine keeps its DS modules when a game is left for the launcher, while every start
  -- loads this mod afresh: whatever an earlier copy of it still wraps comes off first
  local Host = load("src.core.Game4")
  if type(Host._vividWorldsOff) == "function" then pcall(Host._vividWorldsOff) end
  Host._vividWorldsOff = EnginePatch.uninstall

  HgBattles.onError(warn)
  local on = { true }
  live = on
  local function wrap(name, make)
    local spec = EnginePatch.TARGETS[name] or EnginePatch.OPTIONAL[name]
    local m = load(spec.mod)
    if not m or type(m[spec.field]) ~= "function" then return end
    local orig = m[spec.field]
    local ours = make(orig)
    -- (`on` off: straight through, for a copy another mod still holds on to)
    local fn = function(...)
      if on[1] then return ours(...) end
      return orig(...)
    end
    originals[name] = { orig, fn }
    m[spec.field] = fn
  end

  wrap("place", function(orig) return function(self, ...)
    game, message = self, nil
    return orig(self, ...)
  end end)
  wrap("step", function(orig) return function(self, dt)
    game = self
    local result = orig(self, dt)
    if self.player and self.events and self.world and not (self.title or self.battle or self.menu
        or self.pc or self.namingScreen) then
      local okT, err = pcall(hooks.followerTick, self)
      tickTops()
      if not okT then warn("tick", err) end
    end
    return result
  end end)
  wrap("cast", function(orig) return function(self, ...)
    game = self
    local cast = orig(self, ...)
    if not self.title and not self.battle then
      local count = #cast
      local okC, err = pcall(buildCast, hooks, cast)
      if not okC then
        for i = #cast, count + 1, -1 do cast[i] = nil end
        warn("drawing", err)
      end
    end
    return cast
  end end)
  wrap("walk", function(orig) return function(self, dir, coasting, how)
    if not how and next(locks) then return end
    return orig(self, dir, coasting, how)
  end end)
  wrap("action", function(orig) return function(self, key)
    if next(locks) and self.player and self:roaming() then return end
    return orig(self, key)
  end end)
  wrap("advance", function(orig) return function(self, key)
    if message and message.stay and self.dialog and #(self.pages or NOBODY) == 0 and not self:isPrinting() then return end
    return orig(self, key)
  end end)
  wrap("talk", function(orig) return function(self, ...)
    game = self
    if hooks.interact then
      local okI, used = pcall(hooks.interact, self)
      if okI and used == true then return end
      if not okI then warn("interact", used) end
    end
    return orig(self, ...)
  end end)
  -- people who walk by themselves go round the wild Pokemon
  wrap("barred", function(orig) return function(self, mapId, obj, dir, ...)
    local no, floor = orig(self, mapId, obj, dir, ...)
    local p = player()
    if not no and p and p.map == mapId and self == game.world then
      local d = DELTA[dir]
      local okB, hit = pcall(hooks.blocks, obj.x + d[1], obj.z + d[2], obj.id or -1)
      if okB and hit then return true, floor end
    end
    return no, floor
  end end)
  wrap("hudDraw", function(orig) return function(self, g, ...)
    local result = orig(self, g, ...)
    if hooks.messageDraw and g.dialog and not g.menu and not g.choice then
      love.graphics.push("all")
      local okD, err = pcall(hooks.messageDraw)
      love.graphics.pop()
      if not okD then warn("portrait", err) end
    end
    return result
  end end)

  wrapOptional(hooks, wrap)

  EnginePatch._installed = true
  return true
end

function EnginePatch.uninstall()
  if not EnginePatch._installed then return end
  if live then live[1] = false end
  for name, pair in pairs(originals) do
    local spec = EnginePatch.TARGETS[name] or EnginePatch.OPTIONAL[name]
    local m = load(spec.mod)
    if m[spec.field] == pair[2] then m[spec.field] = pair[1] end
    originals[name] = nil
  end
  local Host = load("src.core.Game4")
  if Host and Host._vividWorldsOff == EnginePatch.uninstall then Host._vividWorldsOff = nil end
  if tops then tops:reset() end
  HgBattles.stop()
  game, flight = nil, nil
  locks, message, npc = {}, nil, nil
  EnginePatch._blocks, EnginePatch._installed = nil, nil
end

return EnginePatch
