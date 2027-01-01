-- Black / White (Gen1Recomp's game5 engine): the same EnginePatch API the rest of lib/ is
-- written against (lib/engine_patch.lua hands over to this file on a Gen 5 boot). The sister
-- of lib/engine_hg.lua, and drawn the same way: our actors become small pictures
-- (lib/hg_pictures.lua) that the 3D scene stands up among its own people.
--
-- A cell (x, y) is a tile of Unova's one big matrix, 16 px. Black / White have no walking
-- partner of their own: the one that follows the player is moved here (see "the partner").
-- Places the player crosses on rails (Castelia City, Skyarrow Bridge ...) have no tiles, and no
-- wild Pokemon either: only the partner comes along (see "rails").
local V = ...
local BwMons = V.require("bw_mons")
local HgPictures = V.require("hg_pictures")
local BwBattles = V.require("bw_battles")
local BwFlight = V.require("bw_flight")
local load = BwMons.load

local EnginePatch = { isBw = true, isDs = true }
local G = "src.core.game5."

EnginePatch.TARGETS = {
  step = { mod = "src.core.Game5", field = "step" },
  scene = { mod = "src.core.Game5", field = "scene" },
  walk = { mod = "src.core.Game5", field = "walk" },
  steer = { mod = "src.core.Game5", field = "steer" },
  press = { mod = "src.core.Game5", field = "press" },
  interact = { mod = "src.core.Game5", field = "interact" },
  cast = { mod = G .. "Field", field = "cast" },
  overlay = { mod = "src.mods.DSScreens", field = "draw" },
}
-- Wrapped where the engine has them; without one only that feature is left out.
EnginePatch.OPTIONAL = {
  scent = { mod = G .. "field.Moves", field = "scent" },
  moveUse = { mod = G .. "field.Moves", field = "use" },
  fly = { mod = G .. "Services", field = "fly" },
  heal = { mod = G .. "Services", field = "heal" },
}
EnginePatch.READONLY = {
  event = { mod = "src.core.Game5", field = "event" },
  say = { mod = "src.core.Game5", field = "say" },
  resume = { mod = "src.core.Game5", field = "resume" },
  printing = { mod = "src.core.Game5", field = "printing" },
  zone = { mod = G .. "Field", field = "zone" },
  mapName = { mod = G .. "Field", field = "mapName" },
  surface = { mod = G .. "Field", field = "surface" },
  water = { mod = G .. "Field", field = "water" },
  tile = { mod = G .. "Field", field = "tile" },
  ledge = { mod = G .. "Field", field = "ledge" },
  objectAt = { mod = G .. "Field", field = "objectAt" },
  pose = { mod = G .. "Field", field = "pose" },
  cell = { mod = G .. "field.Maps", field = "cell" },
  wild = { mod = G .. "Story", field = "wild" },
  identity = { mod = G .. "Identity", field = "wild" },
  sparkles = { mod = G .. "Identity", field = "sparkles" },
  canUse = { mod = G .. "Services", field = "canUse" },
  box = { mod = G .. "menu.Box", field = "open" },
  weather = { mod = G .. "field.Weather", field = "current" },
  date = { mod = G .. "Clock", field = "date" },
  season = { mod = G .. "Clock", field = "season" },
  places = { mod = G .. "menu.TownMap", field = "places" },
  grassStep = { mod = G .. "field.Effects", field = "step" },
}

local game -- the running Game5, noted by every wrapped call
BwMons.host = function() return game and game.player and game or nil end
local function player() return game and game.player end

local modLog
local warned = {}
local function warn(where, err)
  if warned[where] then return end
  warned[where] = true
  if modLog then modLog:warn("[wilds_of_hoenn] %s failed: %s", where, tostring(err)) end
end

-- What a callback of ours does (a message, a battle) must not run inside the engine's event
-- that called it: kept until the engine's step is over.
local waiting = {}
local function later(fn, ...)
  if fn then waiting[#waiting + 1] = { fn, ... } end
end
local function runWaiting()
  while waiting[1] do
    local call = table.remove(waiting, 1)
    local ok, err = pcall(call[1], call[2], call[3])
    if not ok then warn("callback", err) end
  end
end

function EnginePatch.cacheModules() end
function EnginePatch.layoutName()
  local GameVersion = load("src.core.GameVersion")
  local ok, gen = pcall(function() return GameVersion.generation() end)
  return ok and gen == 5 and "bw" or nil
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

local NOBODY = {}
local DELTA = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }

--- A map id of ours ("ZONE_317", or the zone's number) -> the engine's zone.
local function zoneOf(id)
  if not game then return nil end
  local field, n = game.field, nil
  if id == nil then
    local p = player()
    return p and field:zone(p.map)
  end
  n = tonumber(id) or type(id) == "string" and tonumber(id:match("^ZONE_(%d+)$"))
  if not n then return nil end
  local ok, z = pcall(function() local map = field:mapName(n) return map and field:zone(map) end)
  return ok and z or nil
end
local function idOf(zone) return zone and "ZONE_" .. zone.id end
local function seasonNow()
  local ok, s = pcall(load(G .. "Clock").season, game)
  return ok and s or 1
end

-- The player's own record as the engine's tile rules would read it on another tile: standing
-- there (or a step away from it), surfing or not, on the upper of two decks or not.
local function probeAt()
  local services = setmetatable({}, { __index = function(t, k)
    if k == "surf" or k == "dive" then return nil end
    local p = player()
    return p and p.services and p.services[k]
  end })
  local probe = { services = services }
  return setmetatable(probe, { __index = function(_, k)
    if k == "upper" or k == "rail" then return nil end
    local p = player()
    return p and p[k]
  end }), services
end
local probe, probeServices = probeAt()
local function standing(x, y, surfing, upper)
  probe.x, probe.y, probe.upper = x, y, upper
  local p = player()
  probeServices.surf = surfing and p and p.map or nil
  return probe
end

local onRails -- the player is on a rail

-- ------- rails --------------------------------------------------------------------
-- There a position is a rail, how far along it and which lane. The camera turns with the way, so
-- what is up on the screen is no fixed way in the world: on such a map OUR px are laid out as
-- the camera sees them, turned about the player (`turn`, set once a tick). All that asks for
-- facings, spacing or marks then works as anywhere; `stand` turns the result back.

local NO_PARTNER = { ["zone:121"] = true, ["zone:114"] = true } -- (Gyms of moving dragons and ice slides)
local function railCam()
  local p = player()
  if not p or NO_PARTNER[p.map] then return false end
  local ok, uses = pcall(load(G .. "field.RailCamera").uses, p)
  return ok and uses == true
end
-- a position's middle in the world: x, z in tiles, height in px; nil = no such place
local function worldAt(rail, x, y)
  if rail == nil then return x + 0.5, y + 0.5, 0 end
  local p = player()
  local m = p.map == "zone:137" and load(G .. "field.League") or load(G .. "field.Rails")
  local ok, wx, h, wz = pcall(m.world, game.field, p, x, y, rail)
  if ok and wx then return wx, wz, h * 16 end
  return nil
end
-- `t` of the way from one position to another, as the engine walks it
local function between(a, b, t)
  if a.rail == b.rail then
    local x, z, h = worldAt(b.rail, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    if x then return x, z, h end
  end
  local x, z, h = worldAt(b.rail, b.x, b.y)
  local u, w, v = worldAt(a.rail, a.x, a.y)
  if not (x and u) then return x or u, z or w, h or v end
  return u + (x - u) * t, w + (z - w) * t, v + (h - v) * t
end
-- the place on `rail` nearest to world x, z, looked for from distance d, lane l; nil when that is
-- off the rail
local function onRail(rail, d, l, x, z)
  for _ = 1, 4 do
    local px, pz, h = worldAt(rail, d, l)
    if not px then return nil end
    local ex, ez = x - px, z - pz
    if ex * ex + ez * ez < 0.0004 then return d, l, h end
    local s, r = 0.25, 0.25
    local ax, az = worldAt(rail, d + s, l)
    if not ax then s = -s ax, az = worldAt(rail, d + s, l) end
    local bx, bz = worldAt(rail, d, l + r)
    if not bx then r = -r bx, bz = worldAt(rail, d, l + r) end
    if not (ax and bx) then return nil end
    ax, az, bx, bz = (ax - px) / s, (az - pz) / s, (bx - px) / r, (bz - pz) / r
    local det = ax * bz - bx * az
    if math.abs(det) < 1e-6 then return nil end
    d, l = d + (ex * bz - bx * ez) / det, l + (ax * ez - ex * az) / det
  end
  return nil
end
local turn = { x = 0, z = 0, rx = 1, rz = 0 } -- the player's middle (world px) and the camera's right
-- the world <-> our px (both the middle of a picture's tile)
local function toOurs(x, z)
  local dx, dz = x - turn.x, z - turn.z
  return turn.x + dx * turn.rx + dz * turn.rz, turn.z + dz * turn.rx - dx * turn.rz
end
local function toWorld(x, z)
  local dx, dz = x - turn.x, z - turn.z
  return turn.x + dx * turn.rx - dz * turn.rz, turn.z + dx * turn.rz + dz * turn.rx
end
local function setTurn(x, z)
  local view = game.field.scene and game.field.scene.view
  turn.x, turn.z = x * 16, z * 16
  turn.rx, turn.rz = view and view.rx or 1, view and view.rz or 0
end

local tiles = {} -- [x + y * 65536] = attribute + 65536 * flags, or false
local function tileAt(x, y)
  local p = player()
  if not p or onRails or x < 0 or y < 0 then return nil end
  if tiles.map ~= p.map or tiles.season ~= p.season then tiles = { map = p.map, season = p.season } end
  local key = x + y * 65536
  local v = tiles[key]
  if v == nil then
    local ok, attr, flags = pcall(game.field.surface, game.field, standing(x, y), x, y)
    v = ok and attr and flags and attr + flags % 65536 * 65536 or false
    tiles[key] = v
  end
  if not v then return nil end
  local attr, flags = v % 65536, math.floor(v / 65536)
  local water = flags % 4 == 2 and attr ~= 64
  local wall = not water and (flags % 2 == 1 or attr >= 61 and attr <= 68)
  return attr, wall, water, flags
end

local bounds = {}
local function boundsNow()
  local p = player()
  if not p then return 0, 0, 0, 0 end
  if bounds.map == p.map then return bounds.l, bounds.t, bounds.r, bounds.b end
  local z = game.field:zone(p.map)
  local l, t, r, b
  if z then
    local Maps = load(G .. "field.Maps")
    for cy = 0, z.matrix.height - 1 do
      for cx = 0, z.matrix.width - 1 do
        local index, owner = Maps.cell(z, cx, cy, p.season, p)
        if index and owner == z.id then
          l, t = math.min(l or cx, cx), math.min(t or cy, cy)
          r, b = math.max(r or cx, cx), math.max(b or cy, cy)
        end
      end
    end
  end
  bounds = { map = p.map, l = (l or 0) * 32, t = (t or 0) * 32, r = l and (r + 1) * 32 or 0, b = t and (b + 1) * 32 or 0 }
  return bounds.l, bounds.t, bounds.r, bounds.b
end
function EnginePatch.mapBounds()
  if onRails then return 0, 0 end
  local l, t, r, b = boundsNow()
  return r - l, b - t
end
function EnginePatch.mapOrigin()
  local l, t = boundsNow()
  return l, t
end

function EnginePatch.terrainAt(x, y)
  local attr, wall, water, flags = tileAt(x, y)
  if not attr or wall or math.floor(flags / 4) % 2 == 0 then return nil end
  return water and "water" or "land"
end
function EnginePatch.isWater(x, y)
  local _, _, water = tileAt(x, y)
  return water == true
end

-- ------- perches (lib/hg_tops.lua, as in HeartGold) -------------------------------

--- Could something a bird can sit on stand here? (Whether it does, perchTop answers.)
function EnginePatch.perchable(x, y)
  local attr, wall, water = tileAt(x, y)
  return attr ~= nil and wall and not water
end

-- the scene's own models round a tile: its block of the matrix and what is built on it
local function landAt(_, x, y)
  local p, field = player(), game.field
  local cx, cy = math.floor(x / 32), math.floor(y / 32)
  local index, owner = field:cell(p, cx, cy)
  if not index then return nil end
  return index .. "/" .. cx .. "/" .. cy, function()
    local area = field:zone(field:mapName(owner)) or field:zone(p.map)
    local list = {}
    for _, model in ipairs(field.scene:block(index, area, p)) do
      -- (what turns or only shows now and then is nothing to sit on)
      if not (model.scripted or model.smoke or model.parts.model) then
        local c, s = math.cos(model.angle), math.sin(model.angle)
        for _, part in ipairs(model.parts) do
          list[#list + 1] = { mesh = part.mesh, cos = c, sin = s,
            x = cx * 512 + 256 + model.x, y = model.y, z = cy * 512 + 256 + model.z }
        end
      end
    end
    return list
  end
end

-- the height of the land under a spot, as the scene stands its people
local function groundOf(p, x, y)
  local ok, h = pcall(load(G .. "field.Forest").height, game.field, p, x, y)
  return ok and tonumber(h) or 0
end

local tops, topsMap, topsSeason
--- How high what stands on tile (x, y) is: tiles over the ground there, false = no perch, nil =
--- not known yet (asked again later). lib/perch_height.lua's `field.top`.
function EnginePatch.perchTop(x, y)
  local p, scene = player(), game and game.field and game.field.scene
  -- (the scene keeps the models of the map it last drew)
  if not (p and scene and scene.block and scene.season and scene.map == p.map) or onRails then return nil end
  if not tops then
    tops = V.require("hg_tops").new(landAt)
    tops.sight = 0.69 -- (the camera looks down at 35 degrees)
  end
  if topsMap ~= p.map or topsSeason ~= scene.season then
    topsMap, topsSeason = p.map, scene.season
    tops:reset()
  end
  local up = tops:perch(p.map, x, y, groundOf(p, x, y))
  return up and up / 16 or up
end
--- Is a point `up` world px over the ground of tile (x, y) on the screen, `margin` px inside its
--- edges? Nil: no camera to tell by.
function EnginePatch.onScreen(x, y, up, margin)
  local p = player()
  local view = p and game.field.scene and game.field.scene.view
  local sx, sy = HgPictures.screen(view, x * 16 + 8, y * 16 + 8, groundOf(p, x, y) + up)
  if not sx then return nil end
  return sx >= margin and sx <= 256 - margin and sy >= margin and sy <= 192 - margin
end
--- Has the models round the player read (a slice a tick), so the heights are there when asked.
function EnginePatch.readTops()
  local p = player()
  if not p then return end
  for dy = -10, 10, 10 do
    for dx = -8, 8, 8 do EnginePatch.perchTop(p.x + dx, p.y + dy) end
  end
end
local function tickTops()
  if tops and not pcall(tops.tick, tops) then tops:reset() end -- (a model let go of meanwhile)
end

function EnginePatch.isGrass(x, y)
  local attr, wall = tileAt(x, y)
  return attr ~= nil and not wall and (attr == 4 or attr == 6)
end
function EnginePatch.isWall(x, y)
  local attr, wall = tileAt(x, y)
  return attr == nil or wall
end
function EnginePatch.coversActors() return false end -- (the world is solid: nothing is painted over)
function EnginePatch.metatileAt(x, y) return (tileAt(x, y)) end
function EnginePatch.behaviorName() return nil end
function EnginePatch.isBridge() return false end
function EnginePatch.isHotSprings() return false end
function EnginePatch.hotSpringsSheet() return nil end
function EnginePatch.signCells() return {} end

function EnginePatch.isWarpCell(x, y)
  local z = zoneOf()
  if not z then return false end
  for i = 0, (z.warpCount or 0) - 1 do
    local w = z.warps[i]
    if w and not w.rail and x >= w.x and x < w.x + math.max(1, w.width) and y >= w.y and y < w.y + math.max(1, w.height) then
      return true
    end
  end
  return false
end

-- what the engine says stands on or fills a tile, for one already on it
local function kindOn(x, y, surfing)
  if not tileAt(x, y) then return nil end
  local ok, kind = pcall(game.field.tile, game.field, standing(x, y, surfing), x, y)
  return ok and kind or nil
end
function EnginePatch.cellFree(x, y)
  if EnginePatch.isWater(x, y) then return false end
  local kind = kindOn(x, y, false)
  return kind == "floor" or kind == "grass"
end
function EnginePatch.waterFree(x, y)
  return EnginePatch.isWater(x, y) and kindOn(x, y, true) == "floor"
end
local function objectAt(x, y)
  local ok, o = pcall(game.field.objectAt, game.field, standing(x, y), x, y)
  return ok and o and o.kind ~= "sign" and not o.passable and o or nil
end
function EnginePatch.objectOn(x, y)
  return player() ~= nil and not onRails and objectAt(x, y) ~= nil
end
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
--- One step of a wild Pokemon, by the engine's own tile rules for a walker (or a surfer).
function EnginePatch.canEnter(_, tx, ty, opts)
  local p = player()
  opts = opts or {}
  if not (p and opts.dir and opts.fromX) or not tileAt(tx, ty) then return false end
  if p.x == tx and p.y == ty then return false end
  local water = EnginePatch.isWater(tx, ty)
  local ok, kind = pcall(game.field.tile, game.field, standing(opts.fromX, opts.fromY, water), tx, ty)
  if not ok or kind ~= "floor" and kind ~= "grass" then return false end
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

function EnginePatch.hasBadge(n)
  local p = player()
  local count = 0
  for _, earned in pairs(p and p.badges or NOBODY) do if earned then count = count + 1 end end
  return count >= (n or 1)
end
local MOVES = { CUT = 15, SURF = 57, STRENGTH = 70, FLY = 19, ROCK_SMASH = 249 }
function EnginePatch.hmUsable(key)
  local p = player()
  if not (p and MOVES[key]) then return false end
  local ok, can = pcall(load(G .. "Services").canUse, p, MOVES[key])
  return ok and can == true
end
local function surfing()
  local p = player()
  return p ~= nil and p.services ~= nil and p.services.surf == p.map
end
function EnginePatch.reachStart()
  local p = player()
  if not p or onRails then return nil end
  return { x = p.x, y = p.y, state = { surfing = surfing(), elev = p.upper } }
end

-- Cut trees and Strength boulders (Services.faces); everyone else walks on or is picked up
local function obstacle(o)
  if o.script == 10004 and o.model == 108 then return "CUT" end
  if o.script == 10000 and (o.model == 8195 or o.model == 8197) then return "STRENGTH" end
  return nil
end
function EnginePatch.reachMover()
  local p = player()
  if not p or onRails then return nil end
  local field = game.field
  local states = { [true] = {}, [false] = {} }
  local function stateOf(surf, elev)
    local k = tostring(elev)
    if not states[surf][k] then states[surf][k] = { surfing = surf, elev = elev } end
    return states[surf][k]
  end
  return function(x, y, dir, state)
    local d = DELTA[dir]
    local tx, ty = x + d[1], y + d[2]
    local attr, wall, water = tileAt(tx, ty)
    if not attr then return nil end
    local from = standing(x, y, state.surfing, state.elev)
    local kind, _, upper = field:tile(from, tx, ty)
    if kind == "wall" then
      if state.surfing then return nil end
      local landing, lx, ly = field:ledge(from, tx, ty)
      if landing and lx then return lx, ly, stateOf(false, nil) end
      return nil
    end
    if type(kind) == "table" then return nil end -- (a door, or the next map)
    if kind ~= "floor" and kind ~= "grass" then
      -- somebody or something on it: only trees and boulders shut a way
      if wall or water then return nil end
      local o = objectAt(tx, ty)
      local move = o and obstacle(o)
      if not o or move and not EnginePatch.hmUsable(move) then return nil end
    end
    if water and not state.surfing then return nil end
    return tx, ty, stateOf(water, upper or nil)
  end
end
function EnginePatch.reachFingerprint()
  local p = player()
  if not p or onRails then return nil end
  local n = zoneOf() and zoneOf().id or 0
  if EnginePatch.hmUsable("CUT") then n = n + 1000 end
  if EnginePatch.hmUsable("STRENGTH") then n = n + 2000 end
  local ok, list = pcall(game.field.actors, game.field, p)
  for i, o in ipairs(ok and list or NOBODY) do
    if obstacle(o) then n = (n * 31 + i * 7 + o.x * 3 + o.y * 5 + (o.hidden and 1 or 0)) % 2147483647 end
  end
  return n
end

-- 1 town or city, 3 route and wild land, 4 cave, 8 indoors (Gen 3's numbers). The zones know
-- only "indoors"; the Town Map knows where one can fly to.
local towns
local function isTown(zone)
  if not towns then
    towns = {}
    local ok, list = pcall(load(G .. "menu.TownMap").places, game.cart)
    for _, place in ipairs(ok and list or NOBODY) do if place.fly then towns[place.zone] = true end end
  end
  return towns[zone.id] or not zone.encounter
end
function EnginePatch.mapType(id)
  local z = zoneOf(id)
  if not z then return nil end
  if z.indoor then return z.encounter and 4 or 8 end
  return isTown(z) and 1 or 3
end
function EnginePatch.skyAllowed(id)
  if onRails then return false end
  local mt = EnginePatch.mapType(id)
  return mt == 1 or mt == 3
end
local neighbours = {}
function EnginePatch.neighbourMapIds()
  local p = player()
  if not p then return {} end
  if neighbours.map == p.map then return neighbours.list end
  local out, seen = {}, {}
  pcall(function()
    local z = game.field:zone(p.map)
    seen[z.id] = true
    local Maps = load(G .. "field.Maps")
    local l, t, r, b = boundsNow()
    local function look(cx, cy)
      local index, owner = Maps.cell(z, cx, cy, p.season, p)
      if index and owner and not seen[owner] then
        seen[owner] = true
        out[#out + 1] = "ZONE_" .. owner
      end
    end
    for cx = l / 32, r / 32 - 1 do look(cx, t / 32 - 1) look(cx, b / 32) end
    for cy = t / 32, b / 32 - 1 do look(l / 32 - 1, cy) look(r / 32, cy) end
  end)
  neighbours = { map = p.map, list = out }
  return out
end

-- Black / White's weather numbers -> Gen 3's, which the rest of the mod reads
local WEATHER = { [1] = 4, [2] = 3, [3] = 8, [4] = 4, [5] = 4, [6] = 5, [7] = 5, [8] = 4, [12] = 8 }
function EnginePatch.weatherId()
  if not player() then return nil end
  local ok, id = pcall(load(G .. "field.Weather").current, game)
  return ok and (WEATHER[id] or 0) or nil
end
function EnginePatch.localHour()
  local ok, d = pcall(load(G .. "Clock").date, player())
  return ok and d and d.hour or os.date("*t").hour
end

-- ------- encounters ---------------------------------------------------------------

function EnginePatch.safariActive() return false end
function EnginePatch.isSweetScentFacility() return false end
function EnginePatch.ensureEncountersLoaded() end

-- the engine's kinds of encounter: 1 grass (and cave floors), 2 dark grass, 4 water, 6 fishing
local function slotsOf(zone, method)
  local out = {}
  local d = game.battle.data
  local ok, rows = pcall(d.wildSlots, d, zone.encounter, method, seasonNow())
  if not ok or d:rate(zone.encounter, method, seasonNow()) == 0 then return out end
  for _, s in ipairs(rows) do if s.species > 0 then out[#out + 1] = s end end
  return out
end
--- The map's wild species in this season, under Gen 3's area names.
function EnginePatch.tableFor(id)
  local ok, out = pcall(function()
    local z = zoneOf(id)
    if not (z and z.encounter) then return nil end
    local t = {}
    local land = slotsOf(z, 1)
    for _, s in ipairs(slotsOf(z, 2)) do land[#land + 1] = s end
    if #land > 0 then t.land = land end
    local water, rod = slotsOf(z, 4), slotsOf(z, 6)
    if #water > 0 then t.water = water end
    if #rod > 0 then t.superRod = rod end
    return next(t) and t or nil
  end)
  if not ok then warn("encounter table", out) return nil end
  return out
end

-- ROAMERS: Tornadus and Thundurus, each on one route at a time with its storm. Where they are is
-- a number into this list (field/Roamers.lua, overlay 10 0x021711c6), 16 = nowhere.
local STORM_ROUTES = { [0] = 319, 321, 326, 329, 331, 337, 345, 348, 355, 365, 368, 370, 374, 378, 383, 387 }
local function roamerEncounter(entry)
  local mon = entry.mon
  return { species = mon.id, level = mon.level, form = mon.form, personality = mon.pid,
           ivs = BwMons.ivsFromList(mon.ivs), roamer = true, record = mon, entry = entry }
end
--- The roaming one of `species` (any, without it) as it is now, while it is on this route.
function EnginePatch.roamerNow(species)
  local ok, enc = pcall(function()
    local p, z = player(), zoneOf()
    for _, entry in ipairs(p and z and p.services and p.services.roamers or NOBODY) do
      if entry.state == 1 and entry.mon and STORM_ROUTES[entry.at] == z.id
          and (species == nil or entry.mon.id == species) then
        return roamerEncounter(entry)
      end
    end
  end)
  return ok and enc or nil
end

local DARK = { [6] = true, [34] = true, [7] = true, [9] = true }
--- A whole encounter by the engine's own rules, without the step chance. `cell`: where it is
--- to stand (dark grass has its own, stronger Pokemon).
function EnginePatch.rollSweetScent(id, terrain, cell)
  local p = player()
  if not p then return nil end
  local ok, enc = pcall(function()
    local z = zoneOf(id)
    if not (z and z.encounter) then return nil end
    local method = terrain == "water" and 4 or 1
    if method == 1 and cell and DARK[(tileAt(cell.x, cell.y))] then method = 2 end
    local b = game.battle
    -- the engine's own rule: half of the encounters on a storm's route are the storm's
    local roamer = load(G .. "field.Roamers").encounter(game)
    if roamer then return roamerEncounter(roamer) end
    local species, level, form = b.data:wildSlot(math.random(100), z.encounter, method, seasonNow())
    if not species or species < 1 then return nil end
    local mon = load(G .. "Identity").wild(b, p, species, level, form, { dark = method == 2 })
    -- (mon.id: WoobleDex answers with the look one is born with, a species number of its own)
    return { species = mon.id or species, level = level, form = form, personality = mon.pid,
             ivs = BwMons.ivsFromList(mon.ivs), item = mon.item,
             wildTable = method == 4 and "water" or method == 2 and "darkGrass" or "grass" }
  end)
  if not ok then warn("encounter roll", enc) return nil end
  return enc
end
--- An encounter whose species another mod changed: who it is, and what it holds, is rolled anew
--- for that species. Deerling and Sawsbuck wear the season's coat.
function EnginePatch.identify(enc)
  local ok, err = pcall(function()
    local coat = (enc.species == 585 or enc.species == 586) and seasonNow() - 1 or nil
    local mon = load(G .. "Identity").wild(game.battle, player(), enc.species, enc.level, coat,
      { dark = enc.wildTable == "darkGrass" })
    enc.species = mon.id or enc.species
    enc.personality, enc.ivs, enc.item, enc.form = mon.pid, BwMons.ivsFromList(mon.ivs), mon.item, mon.form
  end)
  if not ok then warn("encounter identity", err) end
  return enc
end

function EnginePatch.randomPersonality()
  return math.random(0, 65535) * 65536 + math.random(0, 65535)
end
function EnginePatch.repelAllows(level)
  local p = player()
  if not (p and p.repelSteps) then return true end
  local lead = EnginePatch.leadPartyMon()
  return not lead or level >= lead.level
end
function EnginePatch.trainerIds()
  local p = player()
  return p and { otId = p.trainerId or 0, otSecretId = p.secretId or 0 } or nil
end
function EnginePatch.isShiny(pid, otId, otSecret)
  local ids = EnginePatch.trainerIds() or {}
  local ok, yes = pcall(function()
    return load(G .. "Identity").sparkles((otSecret or ids.otSecretId or 0) * 65536 + (otId or ids.otId or 0), pid)
  end)
  return ok and yes == true
end
function EnginePatch.isCaught(species)
  local p = player()
  return p ~= nil and type(p.caught) == "table" and p.caught[tostring(species)] == true
end

-- ------- battles ------------------------------------------------------------------

local RESULTS = { win = "win", lose = "lose", caught = "caught" }
local fighting -- from our start until the field is back
local function roaming()
  return game.background == "field" and game.mode == "field" and not game.script and not game.battleStart
    and game.player.royal == nil and not (onRails and NO_PARTNER[game.player.map]) and not game.menu.recomp
end
-- the very Pokemon of an encounter, or nil and why not
local function wildMon(enc)
  if enc.roamer then return enc.record, "the roamer is gone" end -- (the engine's own: HP, status and all)
  -- the very Pokemon on screen: its nature follows from the engine, its gender, IVs and a shiny
  -- one's sparkle from its own number
  local ivs = enc.ivs
  local mon, err = BwMons.make(enc.species, enc.level, enc.personality or EnginePatch.randomPersonality(), ivs, enc.form)
  if not mon then return nil, err or "no Pokemon" end
  local item = enc.item
  if item == nil then item = BwMons.wildHeldItem(enc.species, enc.form) end
  mon.item = item and item ~= 0 and item or nil
  if tonumber(enc.hp) then mon.hp = math.max(1, math.min(mon.maxHp, math.floor(enc.hp))) end
  if enc.status then BwMons.wrap(mon).status = enc.status end
  return mon
end

-- `prepare(battle)` (the mod's own battles) changes the battle that is about to begin
local function startBattle(enc, opts, prepare)
  local p = player()
  if not p or fighting or not roaming() or game.motion then return nil, "the field is busy" end
  local z = zoneOf()
  local mon, err = wildMon(enc)
  if not mon then return nil, err end
  if prepare then
    local made, why = prepare(game.battle)
    if not made then return nil, why or "no battle of ours" end
  end
  local water = EnginePatch.isWater(p.x, p.y)
  local method = water and 4 or DARK[(tileAt(p.x, p.y))] and 2 or 1
  local options = { mon = mon, species = enc.species, level = enc.level, form = enc.form, area = z and z.encounter,
    method = method, season = seasonNow(), cave = z and z.indoor and z.encounter and true or nil, paired = false,
    flees = enc.roamer and true or nil }
  local mine = {}
  fighting = mine
  local ok, why = pcall(game.event, game, load(G .. "Story").wild, options)
  if not ok or not game.script then
    fighting = nil
    BwBattles.stop()
    return nil, why or "no battle"
  end
  if enc.roamer then pcall(load(G .. "field.Roamers").met, game, enc.entry) end
  game.pending, game.pendingTap = nil, nil
  game.afterEvent = function()
    if fighting == mine then fighting = nil end
    BwBattles.stop()
    local result = RESULTS[game.battle.result] or "run"
    if opts and opts.done then later(opts.done, result) end
  end
  return true
end

function EnginePatch.startWild(_, enc, opts) return startBattle(enc, opts) end

--- A wild group's leader with the rest of the group on screen (see lib/wild_herd.lua).
function EnginePatch.startWildHerd(_, enc, herd, opts, WildHerd)
  return startBattle(enc, opts, function(b) return BwBattles.herd(b, herd, opts, WildHerd) end)
end
EnginePatch.endWildHerd = BwBattles.stop

--- Two wild Pokemon at once (see lib/wild_double.lua). `encs` = { first, second }.
function EnginePatch.startWildDouble(_, encs, opts, WildDouble)
  local second, err = wildMon(encs[2])
  if not second then return nil, err end
  return startBattle(encs[1], opts, function(b) return BwBattles.pair(b, second, opts, WildDouble) end)
end
function EnginePatch.wildDoubleActive() return BwBattles.double() ~= nil end
EnginePatch.wildDoubleFoes = BwBattles.foes
EnginePatch.endWildDouble = BwBattles.stop

function EnginePatch.battleActive()
  return game ~= nil and (game.mode == "battle" or game.cover ~= nil and game.cover.view == "battle")
end
function EnginePatch.battleTransitionActive() return fighting ~= nil end
function EnginePatch.setFoeStage(stat, stage)
  local b = game and game.battle
  local stages = b and b.foe and b.stages and b.stages[b.foe]
  if not stages or stat ~= "evasion" then return false end
  stages[8] = math.max(-6, math.min(6, stage))
  return true
end
function EnginePatch.wildHeldItem(species) return BwMons.wildHeldItem(species) end
local scentFailed = false
function EnginePatch.sweetScentFail() scentFailed = true return true end

-- ------- the Pokemon (lib/bw_mons.lua) --------------------------------------------

EnginePatch.nationalFor = BwMons.national
EnginePatch.speciesForNational = BwMons.speciesFor
--- The species number behind what a hook hands a mod: a number, or (mod API 3) its name.
function EnginePatch.speciesNumber(id)
  if tonumber(id) then return tonumber(id) end
  local Records = type(id) == "string" and load("src.mods.UnifiedRecords")
  if not Records then return nil end
  local ok, n = pcall(Records.nativeId, id, "species", 5, game and game.data)
  return ok and tonumber(n) or nil
end
EnginePatch.speciesTypes = BwMons.types
EnginePatch.typeName = BwMons.typeName
EnginePatch.heightDm = BwMons.heightDm
EnginePatch.baseStatTotal = BwMons.baseStatTotal
EnginePatch.eggGroups = BwMons.eggGroups
EnginePatch.genderOf = BwMons.gender
EnginePatch.abilityName = BwMons.abilityName
EnginePatch.partyMons = BwMons.party
EnginePatch.displayName = BwMons.displayName
EnginePatch.setFriendship = BwMons.setFriendship
EnginePatch.buildWildFighter = BwMons.wildFighter
EnginePatch.battlerOf = BwMons.battlerOf
EnginePatch.moveRow = BwMons.moveRow
EnginePatch.moveDamage = BwMons.moveDamage
EnginePatch.moveDisplayName = BwMons.moveName
EnginePatch.expGain = BwMons.expGain
EnginePatch.expScale = BwMons.expScale
EnginePatch.expApply = BwMons.expApply
EnginePatch.movesLearnedAt = BwMons.movesLearnedAt
EnginePatch.knowsMove = BwMons.knowsMove
EnginePatch.evolutionTarget = BwMons.evolutionTarget
EnginePatch.itemCatalog = BwMons.itemCatalog
EnginePatch.itemName = BwMons.itemName
EnginePatch.bagAdd = BwMons.bagAdd
EnginePatch.bagCanAdd = BwMons.bagCanAdd
function EnginePatch.startEvolution(mon, target, done)
  return BwMons.startEvolution(mon, target, function(...) later(done, ...) end)
end
function EnginePatch.startMoveLearn(mon, list, done)
  return BwMons.startMoveLearn(mon, list, function(...) later(done, ...) end)
end
function EnginePatch.preloadHeights() BwMons.heightDm(1) end
function EnginePatch.isFlying(s) local a, b = BwMons.types(s) return a == BwMons.FLYING or b == BwMons.FLYING end
function EnginePatch.isWaterType(s, form)
  if s == 493 and form == BwMons.WATER then return true end -- (Arceus: its form is its Plate's type)
  local a, b = BwMons.types(s, form)
  return a == BwMons.WATER or b == BwMons.WATER
end
function EnginePatch.friendshipOf(mon) return mon and mon.friendship or 70 end
function EnginePatch.holdsExpShare(mon) return type(mon) == "table" and mon.item == 216 end
function EnginePatch.moveNumber(id) return tonumber(id) end
function EnginePatch.leadPartyMon()
  local p = player()
  for _, r in ipairs(p and p.party or NOBODY) do
    if not r.egg and (r.hp or 0) > 0 then return BwMons.wrap(r) end
  end
  return nil
end
function EnginePatch.leadPartySpecies()
  local mon = EnginePatch.leadPartyMon()
  return mon and mon.species
end
function EnginePatch.clearStatus(mon)
  local r = BwMons.record(mon)
  if type(r) ~= "table" then return false end
  local had = r.status ~= nil
  r.status, r.sleepTurns = nil, nil
  return had
end
function EnginePatch.forageAllowed(types)
  local mt = EnginePatch.mapType()
  local p = player()
  if not (mt and types and types[mt]) or onRails then return false end
  return not surfing() and not p.cycling and not EnginePatch.isWater(p.x, p.y)
end

-- ------- the player ---------------------------------------------------------------

-- the engine puts the player on the tile a step ends on at once: the motion is what is left
local function motionNow()
  local m = game and game.motion
  return m and type(m.x) == "number" and type(m.y) == "number" and m.elapsed and m.duration and m or nil
end
local cellOut = {}
function EnginePatch.playerCell()
  local p = player()
  if not p then return nil end
  local m = motionNow()
  cellOut.x, cellOut.y = p.x, p.y
  if m then
    cellOut.x, cellOut.y = p.x + (m.x > 0 and 1 or m.x < 0 and -1 or 0) * math.abs(m.x),
      p.y + (m.y > 0 and 1 or m.y < 0 and -1 or 0) * math.abs(m.y)
  end
  cellOut.facing, cellOut.moving = p.dir, game.motion ~= nil
  if onRails then
    local x, z = worldAt(p.rail, p.x, p.y)
    if x then cellOut.x, cellOut.y = math.floor(x), math.floor(z) end
    cellOut.targetX, cellOut.targetY = cellOut.x, cellOut.y
    return cellOut
  end
  cellOut.targetX, cellOut.targetY = p.x, p.y
  return cellOut
end
function EnginePatch.playerPixel()
  local p = player()
  if not p then return 0, 0 end
  local m = motionNow()
  if railCam() then
    local x, z
    if m and m.from then x, z = between(m.from, p, math.min(1, m.elapsed / m.duration))
    else x, z = worldAt(p.rail, p.x, p.y) end
    if x then return x * 16 - 8, z * 16 - 8 end
  end
  if not m then return p.x * 16, p.y * 16 end
  local t = 1 - math.min(1, m.elapsed / m.duration)
  return (p.x + m.x * t) * 16, (p.y + m.y * t) * 16
end
function EnginePatch.playerFacing() local p = player() return p and p.dir or "down" end
function EnginePatch.playerElevation() return 0 end
function EnginePatch.playerIsRunning()
  local m = motionNow()
  return m ~= nil and (m.running == true or player().cycling == true)
end
local surfState = {}
function EnginePatch.playerSurfState()
  surfState.surfing, surfState.dismounting = surfing(), false
  return surfState
end
function EnginePatch.playerBiking() local p = player() return p ~= nil and p.cycling == true end
-- Fly, staged round the engine's own (lib/bw_flight.lua): { way, start, stage }
local flight
function EnginePatch.playerTraveling()
  local p = player()
  return flight ~= nil or onRails and p ~= nil and NO_PARTNER[p.map] == true
end
function EnginePatch.flyMoveId() return 19 end
function EnginePatch.flyStage() return flight and flight.stage or nil end
function EnginePatch.flyCarrying(s) return s.carrying == true end
local stageBird = { bird = {} }
function EnginePatch.flyAnims(out)
  for i = #out, 1, -1 do out[i] = nil end
  if flight and flight.stage then out[1] = stageBird end
  return #out
end
-- where everything is this tick; the scene shows the player whenever nothing carries them
local function tickFlight()
  local p, field = player(), game.field
  local view = field.scene and field.scene.view
  local ok, x, y = pcall(field.playerPoint, field, p)
  if not (ok and x) then x, y = 128, 96 end
  flight.stage = BwFlight.set(flight.stage or BwFlight.new(), flight.way, game.time - flight.start, x, y,
    0.83 * (view and view.scale or 2) / 2)
  field.unseen = flight.stage.carrying and p.map or nil
end
local function endFlight()
  if not flight then return end
  flight = nil
  if game and game.field then game.field.unseen = nil end
end
-- the player as they ride on the water: sitting, turned left
local function drawRider(s)
  local t, g = s.trainer, love.graphics
  local scene = game.field.scene
  if not t.shown or not scene then return end
  local img, flip = scene:sprite(game.player.gender == "girl" and 11 or 8, "left", 0, EnginePatch.RIDER_POSE)
  local w, h = img:getDimensions()
  g.setColor(1, 1, 1, 1)
  g.draw(img, t.x, t.y, 0, (flip and -1 or 1) * t.scale * 32 / h, t.scale * 32 / h, w / 2, h / 2)
end
EnginePatch.RIDER_POSE = 2 -- (field/Ride.lua: one picture a facing)
-- the nurse has the party until her event is over: the event that healed it
local healing
function EnginePatch.healingActive()
  if healing and not (game and game.script == healing) then healing = nil end
  return healing ~= nil
end
--- A scene of the engine's walks someone about: the partner stays in its ball until the event is
--- over. Somebody only turning round (talking to them) is no scene.
local walked -- the event that did
function EnginePatch.leadingNpc()
  local p = player()
  local event = p and game.script
  if not event then walked = nil return false end
  if walked ~= event then
    walked = nil
    local ok, pose = pcall(game.field.pose, game.field, p)
    for _, actor in ipairs(ok and pose and pose.list or {}) do
      for _, step in ipairs(actor.track or {}) do
        if step.move and step.distance ~= 0 then walked = event break end
      end
    end
  end
  return walked ~= nil
end
function EnginePatch.playerPose() return false end
function EnginePatch.liftPlayer() end
function EnginePatch.viewSize() return 256, 224 end

-- ------- the partner --------------------------------------------------------------
-- Black / White have none, so this is it: it steps onto the tile the player leaves, in the
-- time the player's own step takes, and starts on the player's tile wherever they arrive.

local npc
local trail = {} -- where the player was, on which matrix, and the way they had stepped to get there
local function matrixNow()
  local z = zoneOf()
  return z and z.matrix
end
local function samePlace(a, b) return a.rail == b.rail and a.x == b.x and a.y == b.y end
local function placeOf(a) return { rail = a.rail, x = a.x, y = a.y } end
local function cellOf(a)
  if a.rail == nil then return a.x, a.y end
  local x, z = worldAt(a.rail, a.x, a.y)
  return x and math.floor(x) or 0, z and math.floor(z) or 0
end
local function place(p)
  local x, y = cellOf(p)
  npc = { cellX = x, cellY = y, targetX = x, targetY = y, px = x * 16, py = y * 16, facing = p.dir,
    elevation = 0, hidden = false, moving = false, progress = 0, stepFrames = 16, sprite = npc and npc.sprite,
    _at = placeOf(p), _to = placeOf(p) }
end
-- more than a step and a ledge away: not walked there
local function farOff(a, b)
  if a.rail == nil and b.rail == nil then return math.abs(a.x - b.x) + math.abs(a.y - b.y) > 2 end
  local x, z = worldAt(a.rail, a.x, a.y)
  local u, w = worldAt(b.rail, b.x, b.y)
  return not (x and u) or (x - u) ^ 2 + (z - w) ^ 2 > 7
end
local function tickPartner(dt)
  local p = player()
  if not p or NO_PARTNER[p.map] and onRails then npc = nil return end
  local matrix = matrixNow()
  if not npc or trail.matrix ~= matrix or farOff(p, trail) then
    place(p)
    trail.dir = p.dir
  elseif not samePlace(p, trail) then
    -- (still on its way: it is where it was going)
    npc._at, npc._to = npc._to, placeOf(trail)
    npc.cellX, npc.cellY = cellOf(npc._at)
    npc.targetX, npc.targetY = cellOf(npc._to)
    if not samePlace(npc._at, npc._to) then
      local m = motionNow()
      npc.moving, npc._age, npc._time = true, m and m.elapsed or 0, math.max(1 / 60, m and m.duration or 16 / 60)
      npc.stepFrames = math.max(1, math.floor(npc._time * 60 + 0.5))
      if npc._at.rail or npc._to.rail then
        npc.facing = trail.dir -- (the very step the player took)
      else
        local dx, dy = npc.targetX - npc.cellX, npc.targetY - npc.cellY
        npc.facing = math.abs(dx) > math.abs(dy) and (dx > 0 and "right" or "left") or dy > 0 and "down" or "up"
      end
    end
    trail.dir = p.dir
  elseif npc.moving then
    npc._age = npc._age + dt
  end
  trail.matrix, trail.rail, trail.x, trail.y = matrix, p.rail, p.x, p.y
  local t = npc.moving and math.min(1, npc._age / npc._time) or 1
  if railCam() then
    local px, py = EnginePatch.playerPixel()
    setTurn(px / 16 + 0.5, py / 16 + 0.5)
    local x, z, h = between(npc._at, npc._to, t)
    if x then
      npc.h = h
      npc.px, npc.py = toOurs(x * 16, z * 16)
      npc.px, npc.py = npc.px - 8, npc.py - 8
    end
  else
    npc.px = (npc.cellX + (npc.targetX - npc.cellX) * t) * 16
    npc.py = (npc.cellY + (npc.targetY - npc.cellY) * t) * 16
  end
  if npc.moving then
    npc.progress = math.floor(t * npc.stepFrames)
    if t >= 1 then
      npc.moving, npc._at, npc.cellX, npc.cellY, npc.progress = false, npc._to, npc.targetX, npc.targetY, 0
    end
  end
end
--- The partner as Gen 3's follower table: one table for as long as it stays out.
function EnginePatch.followerCurrent()
  if not npc or not player() or not EnginePatch.leadPartyMon() then return nil end
  return npc
end
function EnginePatch.followerInFacingCell()
  local p, n = player(), EnginePatch.followerCurrent()
  if n and onRails then
    local ok, _, x, y, rail = pcall(game.field.step, game.field, p, p.dir)
    if ok and not n.hidden and not n.moving and x == n._to.x and y == n._to.y and rail == n._to.rail then return n end
    return nil
  end
  local d = p and DELTA[p.dir]
  if d and n and not n.hidden and n.cellX == p.x + d[1] and n.cellY == p.y + d[2] then return n end
  return nil
end

-- ------- busy, locks --------------------------------------------------------------

local locks = {}
function EnginePatch.lockField(tag) locks[tag or "default"] = true return true end
function EnginePatch.unlockField(tag) locks[tag or "default"] = nil return true end
function EnginePatch.fieldLockHeld(tag) return locks[tag or "default"] == true end
function EnginePatch.retryUnlocks() end

function EnginePatch.fieldBusy() return not player() or not roaming() or fighting ~= nil end
function EnginePatch.stepEventsBusy() return false end
function EnginePatch.gameFree()
  return not EnginePatch.fieldBusy() and not game.motion and next(locks) == nil
end
local MENUS = { menu = true, options = true, party = true, bag = true, name = true, words = true }
function EnginePatch.uiBusy()
  return game ~= nil and (MENUS[game.mode] == true or game.menu.recomp ~= nil
    or game.mode == "services" and not (game.service and game.service.box))
end
local message -- { stay, last, choice } while a message of ours is up
function EnginePatch.screenBusy()
  if not player() then return true end
  return game.background ~= "field" or fighting ~= nil or EnginePatch.uiBusy() or game.script ~= nil and message == nil
end
function EnginePatch.canStartInteraction()
  return not EnginePatch.fieldBusy() and next(locks) == nil and not game.motion
end

-- ------- messages, choices, fonts -------------------------------------------------

-- Gen 3's pen codes (0xFC, command, argument) mean nothing to this font, which has other arrows
local function plain(text)
  return (tostring(text):gsub("\252\19.", " "):gsub("\252..", ""):gsub("▶", "→"):gsub("◀", "←"))
end
-- lets go of our own message's event wherever it is
local function drop()
  if not message then return end
  message = nil
  if game.script then
    game.script, game.service, game.page = nil, nil, nil
    game:scene("field")
  end
end
local function listen(mine)
  while message == mine do
    local value = coroutine.yield()
    local pick = mine.choice
    if pick then
      mine.choice = nil
      game.service = nil
      game.mode = mine.text and "dialogue" or "field"
      later(pick, value and value - 1 or 127)
      if not mine.text then return end
    end
  end
end
local function talk(mine)
  message = mine
  local ok, err = pcall(game.event, game, function(g)
    if mine.text then
      g:say(mine.text, mine.stay)
      mine.last = true
    end
    if mine.stay then listen(mine) end
  end)
  if not ok then warn("message", err) end
  if not (ok and game.script) then message = nil return false end
  game.afterEvent = function()
    if message == mine then message = nil end
    later(mine.done)
  end
  return true
end
function EnginePatch.showMessage(text, opts)
  if not player() then return false end
  opts = opts or {}
  drop()
  if not roaming() or game.motion then return false end
  return talk({ text = plain(text), stay = opts.stay == true, done = opts.done })
end
function EnginePatch.isMessageOpen()
  return game ~= nil and (message ~= nil and message.text ~= nil or game.mode == "dialogue" or game.mode == "confirm")
end
function EnginePatch.messageOnLastPage()
  return message ~= nil and message.last == true and not message.choice and not game:printing()
end
function EnginePatch.closeStayMessage() drop() return true end
function EnginePatch.showChoice(options, default, cb)
  if not player() then return false end
  if message and message.choice then return false end
  if not message and (not roaming() or not talk({ stay = true })) then return false end
  local rows = {}
  for i, text in ipairs(options) do rows[i] = plain(text) end
  message.choice = cb or function() end
  game.service = { title = "", rows = rows, index = (default or 0) + 1, wrap = true,
    box = { y = 1, speech = true, prompt = message.text and true or nil } }
  load(G .. "menu.Box").open(game.service)
  game.mode = "services"
  return true
end
function EnginePatch.choiceActive() return message ~= nil and message.choice ~= nil end
--- The message window in 8 px tiles.
function EnginePatch.dialogueWindow() return { left = 1, top = 19, w = 30, h = 4 } end

function EnginePatch.fontLayout() return "bw" end
function EnginePatch.measureText(text)
  local ok, w = pcall(function() return game.font:width(text) end)
  return ok and w or #tostring(text) * 6
end
local WHITE_INK = { color = { 1, 1, 1 }, shadow = false }
local DARK_INK = { shadow = false }
function EnginePatch.drawText(text, x, y, opts)
  local ink = opts and opts.colorName == "WHITE" and WHITE_INK or DARK_INK
  pcall(function() game.font:draw(text, x, y, ink) end)
  return EnginePatch.measureText(text)
end

-- ------- sounds -------------------------------------------------------------------

local SOUNDS = { SE_SUPER_EFFECTIVE = 1380, SE_NOT_EFFECTIVE = 1380, SE_EFFECTIVE = 1380, SE_BALL_OPEN = 1383 }
local function effect(id)
  local ok, played = pcall(function() return game.audio:effect(id) end)
  return ok and played ~= false
end
function EnginePatch.playSeNamed(name) return effect(SOUNDS[name] or 1380) end
function EnginePatch.playSelect() return effect(1356) end
function EnginePatch.playSuccess() return (pcall(function() game.audio:fanfare(1301) end)) end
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
function EnginePatch.grassCover() return nil end -- (the scene's own grass: see rustle)
function EnginePatch.grassRustle() return nil end
function EnginePatch.fieldEffectSheet() return nil end
function EnginePatch.reflectionKind() return 0 end
function EnginePatch.reflectiveAt() return false end
function EnginePatch.reflectionWobble() return 1 end
function EnginePatch.coverReflections() end
function EnginePatch.ripplesAt() return false end
function EnginePatch.startRipple() return false end

-- ------- the party menu -----------------------------------------------------------

-- A mod's row runs once the party screen has closed, inside a callback that must not wait:
-- its line is kept and said as soon as the player is back in the field (step).
local notice
function EnginePatch.partyNotice(text) notice = text return true end
local function sayNotice()
  if notice and EnginePatch.gameFree() and EnginePatch.showMessage(notice, {}) then notice = nil end
end
--- The Pokemon a party row was chosen for (the engine hands mods a copy, with names in the
--- place of numbers and a plain copy of the record under `native`: found again by its id).
function EnginePatch.partyChosen(chosen)
  if type(chosen) ~= "table" then return nil end
  local record = type(chosen.native) == "table" and chosen.native or chosen
  local p = player()
  for _, r in ipairs(p and p.party or NOBODY) do
    if r.pid == record.pid and r.id == record.id and r.exp == record.exp then return BwMons.wrap(r) end
  end
  return nil
end

-- ------- options ------------------------------------------------------------------

function EnginePatch.setModOption(g, modId, key, value)
  local ManagerState = load("src.mods.ManagerState")
  if not (g and ManagerState and ManagerState.setOption) then return false end
  local host = { save = { options = g.host or g.options }, mods = g.mods, writeOptions = function() return g:writeOptions() end }
  local state = setmetatable({ game = host, notify = function() end }, { __index = ManagerState })
  local ok, result = pcall(ManagerState.setOption, state, modId, key, value)
  return ok and result ~= false
end

-- ------- drawing ------------------------------------------------------------------

--- Is the scene drawn finer than the DS's own pixels (the game's High Res Models option)?
function EnginePatch.highRes()
  return game ~= nil and type(game.host) == "table" and game.host.highResModels == true
end
--- Our actors are stood up in a 3D world, each as a picture of its own.
function EnginePatch.cardActors() return true end
EnginePatch.liftsActors = true -- (an actor's `rise`: world px over the ground, a bird in the air)

local pictures = HgPictures.new()
local actors = {}
local entries = {}
local partnerActor = {}
-- the scene shows its people at this share of a world pixel, one in the air a little smaller
local ON_GROUND, IN_AIR = 0.9, 0.83
local STEP = 16 -- scales are kept to sixteenths: the scene keeps a mesh for every size it is asked for

local function entryOf(i)
  local e = entries[i]
  if not e then
    e = { texture = 1, kind = "woh" .. i, id = "woh" .. i, frame = 0, pose = {} }
    e.picture = function() return e.pose end
    entries[i] = e
  end
  return e
end

--- Can an actor `dx`, `dy` px from the player be on the screen? (Zoomed out or tilted: all.)
function EnginePatch.inScene(field, dx, dy)
  if field and ((tonumber(field.zoom) or 1) ~= 1 or (tonumber(field.tilt) or 0) ~= 0 or field.extent) then return true end
  return dx > -184 and dx < 184 and dy > -168 and dy < 152
end

-- TALL GRASS: the scene draws a tuft over the feet of whoever its list of patches names, on the
-- tile they stand on. Ours are added under their own names, and taken out once they are gone.
local inGrass, seen = {}, {}
local function rustle(name, x, y, moving, time)
  local scene = game.field.scene or game.field:view()
  local state = scene and scene.grass
  if not state then return end
  if inGrass.state ~= state then inGrass = { state = state } end
  seen[name], inGrass[name] = true, true
  load(G .. "field.Effects").step(state, game.field, standing(x, y), name, x, y, time, moving)
end
local function clearGrass()
  local state = inGrass.state
  for name in pairs(inGrass) do
    if name ~= "state" and not seen[name] then
      load(G .. "field.Effects").step(state, game.field, probe, name)
      inGrass[name] = nil
    end
  end
  for name in pairs(seen) do seen[name] = nil end
end
local function covered(r)
  local act = r.act
  if (tonumber(r.recall) or 1) < 0.5 or (tonumber(r.alpha) or 1) < 0.4 then return false end
  return not (act and ((tonumber(act.sink) or 0) > 0.5 or (tonumber(act.dy) or 0) < -4))
end

local function groundAt(x, y) return groundOf(game.player, x, y) end
-- on a rail map: the height of the way at world x, z (tiles), and the place on its rail
local function wayAt(x, z)
  local p = game.player
  local best, height
  for i = 1, 2 do
    local at = i == 1 and npc and npc._to or i == 2 and p
    if at then
      local d, l, h
      if at.rail ~= nil then d, l, h = onRail(at.rail, at.x, at.y, x, z) end
      if d then return h, at.rail, d, l end
      local u, w, v = worldAt(at.rail, at.x, at.y)
      local far = u and (u - x) ^ 2 + (w - z) ^ 2
      if far and (not best or far < best) then best, height = far, v end
    end
  end
  return height or 0
end

-- One of our actors as an entry of the scene's cast; nil when it could not be drawn.
local function stand(i, a, view, rails)
  local pose, k, near, d = pictures:draw(a, view, true)
  if not pose then
    if k then warn("drawing " .. tostring(a.kind), k) end
    return nil
  end
  local e = entryOf(i)
  local x, y, lift = a.x / 16, a.y / 16, tonumber(a.rise) or 0
  local drop, base = 0, nil
  e.rail = nil
  if rails then
    x, y = toWorld(a.x + 8, a.y + 8)
    x, y = x / 16 - 0.5, y / 16 - 0.5
    local rail, along, lane
    base, rail, along, lane = wayAt(x + 0.5, y + 0.5)
    if rail and near == 0 and lift == 0 then e.rail, x, y = rail, along, lane end
  end
  if near > 0 and view then
    -- (closer to the camera, along the line it is seen on: this camera stands close enough for
    -- anything simply moved forward to grow and drift off its place)
    local nx, nz, ny, share, depth = HgPictures.toward(view, x * 16 + 8, y * 16 + 8,
      (base or groundAt(x, y)) + 2 + lift, near)
    if nx then
      x, y = (nx - 8) / 16, (nz - 8) / 16
      lift = ny - 2 - (rails and 0 or groundAt(x, y))
      if lift == 0 then lift = 0.01 end -- (no shadow of its own)
      local m = a.mark
      if k * d == 1 and a.kind ~= "wild_mon" and a.kind ~= "follower" and not (m and m._pmBody) then
        -- a mark's thin strokes stay whole: one of its pixels is one of the screen's (and it
        -- stays as far over the ground as the head it belongs to)
        k = depth / ON_GROUND
        drop = m and (m._pmLift or 0) * (m._pmK or 1) * (k - share) or 0
      else
        k = k * share
      end
    end
  elseif rails and not e.rail then
    lift = base + lift -- (off the rails the scene counts from the bottom of the world)
  end
  if lift > 0 then k = k * ON_GROUND / IN_AIR end -- (below 0 the scene uses the size on the ground)
  k = math.max(1, math.floor(k * STEP * 2 + 0.5)) / (STEP * 2)
  local out = e.pose
  out.image, out.width, out.height = pose.image, pose.width * k, pose.height * k
  out.feet = out.height - HgPictures.BELOW * d * k - math.floor(drop * 4 + 0.5) / 4
  e.x, e.y, e.dir, e.lift = x, y, a.facing or "down", lift
  e.hidden, e.alpha = false, 1
  return e
end

local function awayOf(r, axis) return r.act and tonumber(r.act[axis]) or 0 end

local function buildCast(hooks, cast, time)
  local p = player()
  local HdField = V.require("hd_field")
  if HdField.notePanelAsk then HdField.notePanelAsk() end
  V.require("panel_marks").LABEL = 224
  local px, py = EnginePatch.playerPixel()
  local vw, vh = EnginePatch.viewSize()
  local camX, camY = px + 8 - vw / 2, py + 8 - vh / 2
  pictures:begin()
  local view = game.field.scene and game.field.scene.view
  local count, rails = 0, railCam()

  -- the partner (not while it stands on the player's own spot)
  local n = EnginePatch.followerCurrent()
  local r = n and n.sprite
  if r and r.drawSize and not n.hidden and (tonumber(r.recall) or 1) > 0.02
      and (math.abs(n.px + awayOf(r, "dx") - px) > 4 or math.abs(n.py + awayOf(r, "dy") - py) > 4) then
    local a = partnerActor
    a.renderer, a.x, a.y, a.facing, a.walkPhase, a.kind = r, n.px, n.py, n.facing, 0, "follower"
    local moved = hooks.followerActor and hooks.followerActor(a) or a
    count = 1
    cast[#cast + 1] = stand(count, moved, view, rails)
    if covered(r) and not onRails then
      -- (away from its tile on a job: the grass where it is, not on the tile it left)
      local ax, ay = awayOf(r, "dx"), awayOf(r, "dy")
      if math.abs(ax) >= 8 or math.abs(ay) >= 8 then
        rustle("wohPartner", math.floor((n.px + ax) / 16 + 0.5), math.floor((n.py + ay) / 16 + 0.5), true, time)
      else
        rustle("wohPartner", n.targetX, n.targetY, n.moving, time)
      end
    end
  end

  for i = #actors, 1, -1 do actors[i] = nil end
  hooks.collectActors(actors, camX, camY)
  for i = 1, #actors do
    local a = actors[i]
    if a.x and a.y and (a.renderer or a.draw) and EnginePatch.inScene(game.field, a.x - px, a.y - py) then
      count = count + 1
      cast[#cast + 1] = stand(count, a, view, rails)
      if a.kind == "wild_mon" and a.renderer and covered(a.renderer) then
        local x, y = math.floor(a.x / 16 + 0.5), math.floor(a.y / 16 + 0.5)
        rustle("woh" .. x .. "," .. y, x, y, a.x % 16 ~= 0 or a.y % 16 ~= 0, time)
      end
    end
  end
  clearGrass()
end

-- ------- install ------------------------------------------------------------------

-- where the world goes on behind what is open
local TICKS = { field = true, dialogue = true, confirm = true, closeText = true, fanfare = true, walkscene = true }
local function worldRuns(g)
  if not (g.player and g.background == "field") then return false end
  if flight then return true end
  if g.menu.recomp then return false end
  return TICKS[g.mode] == true or g.mode == "services" and message ~= nil and message.choice ~= nil
end

function EnginePatch.install(hooks, log)
  if EnginePatch._installed then return true end
  modLog = log
  BwBattles.onError(warn)
  local ok, missing = EnginePatch.probe()
  if not ok then return false, missing end
  EnginePatch._blocks = hooks.blocks

  -- the engine keeps its DS modules when a game is left for the launcher, while every start
  -- loads this mod afresh: whatever an earlier copy of it still wraps comes off first
  local Host = load("src.core.Game5")
  if type(Host._vividWorldsOff) == "function" then pcall(Host._vividWorldsOff) end
  Host._vividWorldsOff = EnginePatch.uninstall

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

  local function adopt(self)
    if game ~= self then
      endFlight()
      game, message, fighting, npc, waiting = self, nil, nil, nil, {}
    end
  end
  wrap("scene", function(orig) return function(self, ...) -- (tells the mods which map it is)
    adopt(self)
    onRails = self.player ~= nil and self.player.rail ~= nil
    return orig(self, ...)
  end end)
  wrap("step", function(orig) return function(self, dt)
    adopt(self)
    local result = orig(self, dt)
    if not self.player or self.done then return result end
    if fighting and not self.script then fighting = nil BwBattles.stop() end -- (its event is over, however it ended)
    if message and not self.script then message = nil end
    if flight and not self.script then endFlight() end
    onRails = self.player.rail ~= nil
    if #waiting > 0 then runWaiting() end
    if notice then sayNotice() end
    if worldRuns(self) then
      if flight then tickFlight() end
      tickPartner(dt)
      tickTops()
      local okT, err = pcall(hooks.followerTick, self)
      if not okT then warn("tick", err) end
    end
    return result
  end end)
  wrap("cast", function(orig) return function(self, p, time, ...)
    local cast = orig(self, p, time, ...)
    if not (game and game.player == p and game.field == self and game.background == "field") then return cast end
    local list = {} -- (the engine keeps the one it hands out)
    for i = 1, #cast do list[i] = cast[i] end
    local count = #list
    local okC, err = pcall(buildCast, hooks, list, time)
    if not okC then
      for i = #list, count + 1, -1 do list[i] = nil end
      warn("drawing", err)
    end
    return list
  end end)
  for _, name in ipairs({ "walk", "steer" }) do
    wrap(name, function(orig) return function(self, ...)
      if next(locks) and self == game then return end
      return orig(self, ...)
    end end)
  end
  wrap("press", function(orig) return function(self, ...)
    if next(locks) and self == game and self.mode == "field" and not self.menu.recomp then return end
    return orig(self, ...)
  end end)
  wrap("interact", function(orig) return function(self, ...)
    if hooks.interact and self == game then
      local okI, used = pcall(hooks.interact, self)
      if okI and used == true then return end
      if not okI then warn("interact", used) end
    end
    return orig(self, ...)
  end end)
  -- the portrait over a message: drawn with the mods' own screens, last on the upper screen
  wrap("overlay", function(orig) return function(self, ...)
    local s = self == game and flight and flight.stage
    if s and hooks.flyMountActive and hooks.flyMountActive() then
      love.graphics.push("all")
      local okD, err = pcall(hooks.flyMountDraw, s)
      if okD then okD, err = pcall(drawRider, s) end
      love.graphics.pop()
      if not okD then warn("Fly Mount", err) end
    end
    if self == game and message and message.text and hooks.messageDraw then
      love.graphics.push("all")
      local okD, err = pcall(hooks.messageDraw)
      love.graphics.pop()
      if not okD then warn("portrait", err) end
    end
    return orig(self, ...)
  end end)
  -- Sweet Scent calls the wild Pokemon you see (lib/spawn_manager.lua sweetScent)
  wrap("scent", function(orig) return function(g, ...)
    if hooks.sweetScent and g == game and not onRails then
      scentFailed = false
      local okS, handled = pcall(hooks.sweetScent)
      if not okS then warn("Sweet Scent", handled)
      elseif handled == true then
        if scentFailed then g:say(g.text:get(263, 1, true)) end
        return
      end
    end
    return orig(g, ...)
  end end)

  wrap("heal", function(orig) return function(g, ...)
    if g == game then healing = g.script or nil end
    return orig(g, ...)
  end end)

  -- Fly from town to town is a plain fade here: with Fly Mount on, the flight is played round it
  local chosen
  wrap("moveUse", function(orig) return function(g, id, mon, ...)
    chosen = id == 19 and mon or nil
    local result, err = orig(g, id, mon, ...) -- (over once the flight is)
    chosen = nil
    return result, err
  end end)
  wrap("fly", function(orig) return function(g, id, ...)
    local Services, Scenes = load(G .. "Services"), load(G .. "Scenes")
    local function can()
      local from = g.field:zone(g.player.map)
      if not (Services.canUse(g.player, 19) and from and from.fly) then return false end
      for _, to in ipairs(Services.destinations(g)) do if to.zone == id then return true end end
      return false
    end
    local wanted = g == game and Scenes and g.script and coroutine.running() == g.script
      and hooks.flyMountOn and hooks.flyMountOn()
    if wanted then local ok, yes = pcall(can) wanted = ok and yes end
    if not wanted then return orig(g, id, ...) end
    local mon
    for _, m in ipairs(g.player.party) do if m == chosen then mon = m end end
    mon = mon or Services.user(g.player, 19)
    if hooks.flyStarted then pcall(hooks.flyStarted, mon and BwMons.wrap(mon)) end
    -- (the map it was chosen on has closed already: out of the black, into the field)
    flight = { way = "out", start = g.time }
    Scenes.reveal(g, 8)
    if mon then pcall(EnginePatch.playCry, mon.id) end
    Scenes.timed(g, "waterfall", BwFlight.OUT - 10 / 60)
    Scenes.cover(g, "field", 10)
    local landed, err = orig(g, id, ...)
    -- (the Pokemon League plays its own arrival)
    if landed and id ~= 136 and flight and g.player and g.background == "field" then
      flight.way, flight.start = "in", g.time
      g.field.unseen = g.player.map
      Scenes.reveal(g, 10)
      Scenes.timed(g, "waterfall", BwFlight.IN)
      g.mode, g.banner = "field", g.time
    else
      Scenes.reveal(g, 8)
    end
    endFlight()
    return landed, err
  end end)

  EnginePatch._installed = true
  return true
end

function EnginePatch.uninstall()
  if not EnginePatch._installed then return end
  if live then live[1] = false end
  BwBattles.stop()
  endFlight()
  for name, pair in pairs(originals) do
    local spec = EnginePatch.TARGETS[name] or EnginePatch.OPTIONAL[name]
    local m = load(spec.mod)
    if m[spec.field] == pair[2] then m[spec.field] = pair[1] end
    originals[name] = nil
  end
  local Host = load("src.core.Game5")
  if Host and Host._vividWorldsOff == EnginePatch.uninstall then Host._vividWorldsOff = nil end
  game, message, fighting, npc, onRails = nil, nil, nil, nil, nil
  locks, waiting, trail, tiles, bounds, neighbours, towns, inGrass = {}, {}, {}, {}, {}, {}, nil, {}
  EnginePatch._blocks, EnginePatch._installed = nil, nil
end

return EnginePatch
