-- How high a perch really is in a 3D world (lib/sky_flyers.lua, lib/sky_draw.lua).
--
-- In the flat view a roof, a tree top or a sign is a picture on the ground: a bird on it is
-- drawn on its tile. A 3D pipeline builds those as solid models standing on the ground, so
-- the same bird stood inside them, out of sight. `PerchHeight.at(spot)` answers where the top
-- is in that world: { up = px above the ground there, dx, dz = px from the spot's tile to the
-- point to stand on }, or nil when the pipeline cannot say (the spot is not used then).
--
--   SuperVoxel69: read from its own modules (exports.lib, gen3/*): a building's model mesh,
--     a tree's crown card, a sign's cut-out.
--   Papermon: `exports.field.top(x, y)` (api >= 1, where it offers it) for map cell (x, y) ->
--     tiles above an actor on that cell, and tiles to move to the middle of what stands there;
--     false = nothing there, nil = not built yet. A Papermon without it: the heights recorded
--     from it for FireRed / LeafGreen's towns (lib/papermon_heights.lua), by metatile, so a
--     spot a map mod changed is not used.
--   HeartGold / SoulSilver: EnginePatch.perchTop (lib/hg_tops.lua), the same answer.
-- Everything is guarded: another layout of their internals, or an error -> nil.
local V = ...
local HdField = V.require("hd_field")
local EnginePatch = V.require("engine_patch")

local PerchHeight = {}
PerchHeight.__index = PerchHeight

PerchHeight.RETRY = 120       -- frames between looks for a pipeline mod that was not found
PerchHeight.TREE_AT = 0.8     -- how far up a tree's crown card a bird stands
PerchHeight.TREE_IN = 5       -- px toward the middle of a two-tile crown (its corners are round)
PerchHeight.SIDE = 0.8        -- tiles: a neighbour beside it this much taller cuts into the bird
PerchHeight.MAX_UP = 96       -- px: higher than this is no perch (a tower)

local floor, abs, max = math.floor, math.abs, math.max

function PerchHeight.new(mod)
  return setmetatable({ mod = mod, wait = 0 }, PerchHeight)
end

function PerchHeight:_find(id)
  local mod = self.mod
  if not (mod and type(mod.find) == "function") then return nil end
  local ok, found = pcall(mod.find, mod, id)
  return ok and type(found) == "table" and type(found.exports) == "table" and found.exports or nil
end

-- one town of lib/papermon_heights.lua: "x,y" -> { mid, up, dx, dz }, or false
local function townOf(text)
  if not text then return false end
  local out = {}
  for x, y, mid, up, dx, dz in text:gmatch("(%d+),(%d+),(%d+),(%-?%d+),(%-?%d+),(%-?%d+)") do
    out[x .. "," .. y] = { tonumber(mid), tonumber(up), tonumber(dx), tonumber(dz) }
  end
  return out
end

--- The recorded top of map cell (x, y) as Papermon's exports.field.top would answer it.
function PerchHeight:_recorded(x, y)
  local id = self.mapId -- (set by SkyFlyers:onMapEntered)
  if not id then return nil end
  if self.townId ~= id then
    self.townId = id
    self.town = townOf(V.require("papermon_heights").towns[(id:gsub("^%u%u_", "", 1))])
  end
  local t = self.town and self.town[x .. "," .. y]
  if not t or t[1] ~= EnginePatch.metatileAt(x, y) then return false end
  return t[2] / 16, t[3] / 16, t[4] / 16
end

-- the source for the pipeline drawing now: { sv = lib } | { top = fn }, or nil
function PerchHeight:_source()
  if EnginePatch.perchTop then -- (HeartGold / SoulSilver: read from the game's own models)
    self.source = self.source or { top = EnginePatch.perchTop }
    return self.source
  end
  local panels = HdField.panels()
  if self.source and self.panels == panels then return self.source end
  if self.wait > HdField.frame and self.panels == panels then return nil end
  self.panels, self.source = panels, nil
  if panels then
    local x = self:_find("papermon")
    local f = x and x.field
    if type(f) == "table" and type(f.top) == "function" and (tonumber(f.api) or 0) >= 1 then
      self.source = { top = f.top }
    elseif x then
      self.source = { top = function(cx, cy) return self:_recorded(cx, cy) end }
    end
  else
    local x = self:_find("supervoxel69")
    local lib = x and x.lib
    if type(lib) == "table" and type(lib.gen3) == "function" then self.source = { sv = lib } end
  end
  if not self.source then self.wait = HdField.frame + PerchHeight.RETRY end
  return self.source
end

-- ------- geometry (pure) ---------------------------------------------------------------

--- The height of triangle a b c ({x, y, z} each, y up) over ground point (x, z), or nil
--- outside it (or seen edge on: a wall).
function PerchHeight.triangleAt(ax, ay, az, bx, by, bz, cx, cy, cz, x, z)
  local d = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
  if abs(d) < 1e-9 then return nil end
  local u = ((bz - cz) * (x - cx) + (cx - bx) * (z - cz)) / d
  local v = ((cz - az) * (x - cx) + (ax - cx) * (z - cz)) / d
  local w = 1 - u - v
  if u < -1e-6 or v < -1e-6 or w < -1e-6 then return nil end
  return u * ay + v * by + w * cy
end

-- ------- SuperVoxel69 --------------------------------------------------------------------

local function s16(b, o)
  local lo, hi = b:byte(o + 1, o + 2)
  local v = lo + hi * 256
  return v >= 32768 and v - 65536 or v
end
local function u16(b, o)
  local lo, hi = b:byte(o + 1, o + 2)
  return lo + hi * 256
end

--- The tops of a model's mesh over the points (ox + i, oz + j): { [j * 4096 + i] = tiles }.
--- One walk over the mesh for the whole model: a town's biggest building took 1.5 ms a walk
--- without the JIT, and a spot asks about up to five cells.
function PerchHeight.meshTops(blob, mesh, q, ox, oz)
  local out = {}
  local vx, vy, vz = {}, {}, {}
  local ceil, min = math.ceil, math.min
  local function read(i)
    if vx[i] then return end
    local o = mesh.verts + i * 11
    vx[i], vy[i], vz[i] = s16(blob, o) / q, s16(blob, o + 2) / q, s16(blob, o + 4) / q
  end
  local function tri(i, j, k)
    read(i) read(j) read(k)
    local ax, bx, cx, az, bz, cz = vx[i], vx[j], vx[k], vz[i], vz[j], vz[k]
    local i0, i1 = ceil(min(ax, bx, cx) - ox - 1e-6), floor(max(ax, bx, cx) - ox + 1e-6)
    if i0 > i1 then return end
    local j0, j1 = ceil(min(az, bz, cz) - oz - 1e-6), floor(max(az, bz, cz) - oz + 1e-6)
    for n = j0, j1 do
      for m = i0, i1 do
        local h = PerchHeight.triangleAt(ax, vy[i], az, bx, vy[j], bz, cx, vy[k], cz, ox + m, oz + n)
        local key = n * 4096 + m
        if h and (not out[key] or h > out[key]) then out[key] = h end
      end
    end
  end
  for n = 0, mesh.nq - 1 do
    local o = mesh.quads + n * 8
    local a, b, c, d = u16(blob, o), u16(blob, o + 2), u16(blob, o + 4), u16(blob, o + 6)
    tri(a, b, c)
    tri(a, c, d)
  end
  for n = 0, mesh.nt - 1 do
    local o = mesh.tris + n * 6
    tri(u16(blob, o), u16(blob, o + 2), u16(blob, o + 4))
  end
  return out
end

-- the top of `mesh` over model point (x, z), from its tops (kept per mesh and offset in a tile)
function PerchHeight:_meshTop(blob, mesh, q, x, z)
  local i, j = floor(x), floor(z)
  local ox, oz = x - i, z - j
  local byOffset = self.tops[mesh]
  if not byOffset then byOffset = {} self.tops[mesh] = byOffset end
  local id = ox * 4096 + oz
  local tops = byOffset[id]
  if not tops then
    tops = PerchHeight.meshTops(blob, mesh, q, ox, oz)
    byOffset[id] = tops
  end
  return tops[j * 4096 + i]
end

-- the roof over the middle of cell (x, y): tiles above the ground, or nil
function PerchHeight:_modelTop(lib, snap, x, y)
  if not snap.models then return nil end
  local Models = lib.gen3("Models")
  if not Models.cellAt(snap.key, x, y, snap) then return nil end
  local key = snap.modelKey or snap.key
  if self.modelKey ~= key then
    self.model, self.modelKey, self.tops = Models.parse(Models.blob(key)) or false, key, {}
  end
  local M = self.model
  if not M then return nil end
  local best = nil
  for i = 1, #M.places do
    local p = M.places[i]
    local m = p.model
    local fx, fz = x + 0.5 - p.x, y + 0.5 - p.y
    if fx > 0 and fz > 0 and fx < m.w and fz < m.h and not (snap.modelSkip and snap.modelSkip[p.index]) then
      local h = self:_meshTop(M.blob, m.mesh, Models.POS_Q, fx, fz)
      if h and (not best or h > best) then best = h end
    end
  end
  return best
end

local function midAt(snap, x, y)
  if x < 0 or y < 0 or x >= snap.W or y >= snap.H then return nil end
  local m = snap.mids[(y + snap.R) * snap.w + x + snap.R]
  return m and m >= 0 and m or nil
end

--- A tree's crown card (gen3/Trees.lua): a plane leaning north from its foot. up, dx, dz (px)
--- from the middle of tile (x, y) to the point `at` of the way up it. `part`: 0 1 top row,
--- 2 3 bottom row of a two-tile tree; `foot` = its foot past the bottom row's top edge, in
--- tiles; `length` = the card's, in tiles (rise 0.766, run 0.643 of it).
function PerchHeight.crown(part, foot, length, at)
  local below = part < 2 and 1 or 0 -- (rows down to the tree's bottom row)
  local rise, run = 0.766044 * length, 0.642788 * length
  local dz = below + foot - at * run - 0.5 + 0.06 -- (just in front of the card)
  return (at * rise - 0.10) * 16, (part % 2 == 0 and 1 or -1) * PerchHeight.TREE_IN, dz * 16
end

-- the map snapshot as its tree table reads it: SuperVoxel69 sets `rse` (a Hoenn map) on it only
-- while it builds that map's mesh, not when that came out of its cache, and it remembers the
-- answer per snapshot -- so a stand-in is asked, never its own
function PerchHeight:_view(lib, snap)
  if self.viewOf ~= snap then
    self.viewOf = snap
    self.view = setmetatable({ rse = lib.gen3("Snapshot").rse() }, { __index = snap })
  end
  return self.view
end

function PerchHeight:_treeTop(lib, snap, x, y)
  local Trees = lib.gen3("Trees")
  local t = Trees.table(self:_view(lib, snap))
  local m = t and midAt(snap, x, y)
  if not m then return nil end
  local part = t.part(m)
  if part >= 0 and part <= 3 then
    local art = t.large(m)
    return PerchHeight.crown(part, art.foot, art.rowPx / 8, PerchHeight.TREE_AT)
  end
  if part == Trees.SMALL then
    local _, _, _, _, forward = t.small(m, part)
    local up, _, dz = PerchHeight.crown(2, forward, 2, PerchHeight.TREE_AT)
    return up, 0, dz
  end
  return nil
end

-- a sign standing on cell (x, y) (gen3/Signs.lua: its art stood up, one px one px)
function PerchHeight.signTop(rec)
  if type(rec) ~= "table" or rec.lump or rec.fence or rec.arm or rec.mbox or rec.head2 then return nil end
  local rows, extra = rec.rows, 0
  if rec.head then rows, extra = rec.head, 16 end
  local first, last = nil, nil
  for i = 1, 16 do
    if rows[i] and rows[i] ~= 0 then first = first or i end
    if rec.rows[i] and rec.rows[i] ~= 0 then last = i end
  end
  if not (first and last) then return nil end
  -- (its foot: Signs.emit's zOf, half tiles)
  return last + extra - first + 1, 0, floor((last - 1) / 8) * 8 + 4 - 8
end

function PerchHeight:_svAt(lib, spot)
  local Scene = lib.gen3("Scene")
  local snap, x, y = Scene.snapAt(spot.x * 16 + 8, spot.y * 16 + 8)
  if not snap then return nil, true end -- (its map is not built yet: ask again)
  local h = self:_modelTop(lib, snap, x, y)
  if h then
    -- behind something taller toward the camera (a ledge at a roof's back): out of sight
    for d = 1, 2 do
      local s = self:_modelTop(lib, snap, x, y + d)
      if s and s > h + 0.5 * d then return nil end
    end
    -- right beside something much taller (a hedge along a house): its wall cuts into the bird
    for d = -1, 1, 2 do
      local s = self:_modelTop(lib, snap, x + d, y)
      if s and s > h + PerchHeight.SIDE then return nil end
    end
    return h * 16, 0, 0
  end
  if spot.kind == "sign" then
    return PerchHeight.signTop(snap.signs and snap.signs[y * 256 + x])
  end
  local up, dx, dz = self:_treeTop(lib, snap, x, y)
  if up then
    -- a tree behind a building, or its crown under a raised walkway (Fortree): out of sight
    for row = y + floor((15 + (dz or 0)) / 16), y + 1 do
      local s = self:_modelTop(lib, snap, x, row)
      if s and s * 16 > up then return nil end
    end
  end
  return up, dx, dz
end

-- ------- asking ----------------------------------------------------------------------------

--- Is a 3D pipeline drawing the world, so a perch needs a height?
function PerchHeight.needed()
  return HdField.cards and true or false
end

--- Can the pipeline drawing now say how high a perch is?
function PerchHeight:ready()
  return self:_source() ~= nil
end

--- Where the top of `spot` is in the 3D world: { up, dx, dz } px (kept on the spot), or nil.
function PerchHeight:at(spot)
  local src = self:_source()
  if not (src and spot) then return nil end
  if spot._top ~= nil and spot._topOf == src then return spot._top or nil end
  local ok, up, dx, dz
  if src.sv then
    ok, up, dx, dz = pcall(self._svAt, self, src.sv, spot)
    if ok and up == nil and dx == true then return nil end
  else
    ok, up, dx, dz = pcall(src.top, spot.x, spot.y)
    if ok and up == nil then return nil end -- (not in the field it has built: ask again)
    if ok and tonumber(up) then
      up, dx, dz = up * 16, (tonumber(dx) or 0) * 16, (tonumber(dz) or 0) * 16
    end
  end
  local top = false
  up = ok and tonumber(up) or nil
  if up and up >= 0 and up <= PerchHeight.MAX_UP then top = { up = up, dx = dx or 0, dz = dz or 0 } end
  spot._top, spot._topOf = top, src
  return top or nil
end

--- How much of the way up on its perch a bird is (1 sitting, 0 back in the open sky).
function PerchHeight.share(bird, spot)
  local lift = spot and tonumber(spot.lift) or 0
  if lift <= 0 then return 0 end
  return max(0, math.min(1, (tonumber(bird.lift) or 0) / lift))
end

return PerchHeight
