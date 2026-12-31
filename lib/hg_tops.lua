-- How high the roofs, trees and other solid things of a DS game's map stand (lib/engine_hg.lua,
-- lib/engine_bw.lua -> lib/perch_height.lua), so a flying Pokemon can sit on them.
--
-- The DS field is a mosaic of 32x32-tile land models with buildings placed on them, all of it
-- triangles the scene already keeps in memory. Each land the player is near is walked once, a
-- slice a tick, and the highest point over the middle of every tile is kept.
local V = ...
local triangleAt = V.require("perch_height").triangleAt

local HgTops = {}
HgTops.__index = HgTops

HgTops.SLICE = 400      -- triangles a tick
HgTops.MIN_UP = 14      -- world px over the ground: less is no perch (a flower bed, a bank)
HgTops.SIDE = 20        -- a neighbour beside it this much taller cuts into the bird
HgTops.STEEP = 17      -- this much below the tile behind it: a tree's front, not its top
HgTops.SIGHT = 1.0      -- the camera looks down at about 45 degrees: how fast its view rises

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max

--- `land(mapId, x, z)` -> a key and a list of { mesh, x, y, z } standing around that tile (world
--- px; the scene's own), or nil; one that is turned has its `cos` and `sin` too. Any mesh with
--- getVertexCount / getVertexAttribute will do. `tops.sight`: another camera's SIGHT;
--- `tops.cut`: see-through places of a picture do not count (HG / SS; Unova's crowns are fuller
--- than their pictures' middle rows, whole sheets fit them better).
function HgTops.new(land)
  return setmetatable({ land = land, tops = {}, done = {}, jobs = {} }, HgTops)
end

local function keyOf(x, z) return x + z * 65536 end

-- A tree is a picture on a flat sheet: its corners are see-through, and a bird on one would
-- hover beside the crown. `solid` = fn(u, v) for a picture with such places, kept per image;
-- false = none (or it cannot be read: the whole sheet counts).
local solids = setmetatable({}, { __mode = "k" })
local function solidOf(image)
  local known = solids[image]
  if known ~= nil then return known end
  local ok, fn = pcall(function()
    local g = love.graphics
    local w, h = image:getPixelDimensions()
    local canvas = g.newCanvas(w, h, { dpiscale = 1 })
    g.push("all")
    g.reset()
    g.setCanvas(canvas)
    g.clear(0, 0, 0, 0)
    g.setBlendMode("replace", "premultiplied")
    g.draw(image, 0, 0, 0, w / image:getWidth(), h / image:getHeight())
    g.pop()
    local data = canvas:newImageData()
    canvas:release()
    local wrapU, wrapV = image:getWrap()
    return HgTops.solid(function(x, y) return (select(4, data:getPixel(x, y))) end, w, h, wrapU, wrapV)
  end)
  solids[image] = ok and fn or false
  return solids[image]
end

local function wrapped(t, n, wrap)
  if wrap == "repeat" then t = t % 1
  elseif wrap == "mirroredrepeat" then t = t % 2 if t > 1 then t = 2 - t end end
  return max(0, min(n - 1, floor(t * n)))
end

--- fn(u, v) -> is a w x h picture solid there, `alpha(x, y)` its pixels; nil = it is all over.
--- Pure (tested).
function HgTops.solid(alpha, w, h, wrapU, wrapV)
  local rows, holes = {}, false
  for y = 0, h - 1 do
    for x = 0, w - 1 do
      local on = alpha(x, y) >= 0.5
      rows[y * w + x] = on
      holes = holes or not on
    end
  end
  if not holes then return nil end
  return function(u, v) return rows[wrapped(v, h, wrapV) * w + wrapped(u, w, wrapU)] end
end

--- One triangle's part of the map: the highest point over each tile's middle. With `solid`
--- (HgTops.solid) and the corners' picture coordinates only where it shows. Pure (tested).
function HgTops.raster(tops, ax, ay, az, bx, by, bz, cx, cy, cz, solid, au, av, bu, bv, cu, cv)
  local i0, i1 = ceil((min(ax, bx, cx) - 8) / 16), floor((max(ax, bx, cx) - 8) / 16)
  if i0 > i1 then return end
  local j0, j1 = ceil((min(az, bz, cz) - 8) / 16), floor((max(az, bz, cz) - 8) / 16)
  for j = j0, j1 do
    for i = i0, i1 do
      local h = triangleAt(ax, ay, az, bx, by, bz, cx, cy, cz, i * 16 + 8, j * 16 + 8)
      local k = keyOf(i, j)
      if h and (not tops[k] or h > tops[k]) and (not solid
          or solid(triangleAt(ax, au, az, bx, bu, bz, cx, cu, cz, i * 16 + 8, j * 16 + 8),
            triangleAt(ax, av, az, bx, bv, bz, cx, cv, cz, i * 16 + 8, j * 16 + 8))) then
        tops[k] = h
      end
    end
  end
end

--- One tick's share of the walk.
function HgTops:tick()
  local job = self.jobs[1]
  if not job then return end
  local left = HgTops.SLICE
  while left > 0 do
    local m = job.meshes[job.i]
    if not m then
      self.done[job.key] = true
      table.remove(self.jobs, 1)
      return
    end
    local mesh, x, y, z = m.mesh, m.x, m.y, m.z
    local count = job.count
    if not count then
      count = mesh:getVertexCount()
      job.count = count
      local image = self.cut and mesh.getTexture and mesh:getTexture()
      job.solid = image and solidOf(image) or nil
    end
    local solid = job.solid
    local last = min(count - 2, job.v + (left - 1) * 3)
    for v = job.v, last, 3 do
      local ax, ay, az = mesh:getVertexAttribute(v, 1)
      local bx, by, bz = mesh:getVertexAttribute(v + 1, 1)
      local cx, cy, cz = mesh:getVertexAttribute(v + 2, 1)
      if m.sin and m.sin ~= 0 then
        local c, s = m.cos, m.sin
        ax, az = ax * c + az * s, az * c - ax * s
        bx, bz = bx * c + bz * s, bz * c - bx * s
        cx, cz = cx * c + cz * s, cz * c - cx * s
      end
      if solid then
        local au, av = mesh:getVertexAttribute(v, 2)
        local bu, bv = mesh:getVertexAttribute(v + 1, 2)
        local cu, cv = mesh:getVertexAttribute(v + 2, 2)
        HgTops.raster(self.tops, ax + x, ay + y, az + z, bx + x, by + y, bz + z, cx + x, cy + y, cz + z,
          solid, au, av, bu, bv, cu, cv)
      else
        HgTops.raster(self.tops, ax + x, ay + y, az + z, bx + x, by + y, bz + z, cx + x, cy + y, cz + z)
      end
      left = left - 1
    end
    job.v = last + 3
    if job.v > count - 2 then job.i, job.v, job.count = job.i + 1, 1, nil end
    if last < 1 then left = left - 1 end
  end
end

--- Forgets everything (another map matrix, or the game was left).
function HgTops:reset()
  self.tops, self.done, self.jobs, self.asked = {}, {}, {}, nil
end

--- The highest point over tile (x, z) in world px, false = nothing there, nil = not known yet
--- (its land is queued).
function HgTops:height(mapId, x, z)
  local key, meshes = self.land(mapId, x, z)
  if not key then return false end
  if self.done[key] then return self.tops[keyOf(x, z)] or false end
  for _, job in ipairs(self.jobs) do
    if job.key == key then return nil end
  end
  self.jobs[#self.jobs + 1] = { key = key, meshes = meshes(), i = 1, v = 1 }
  return nil
end

--- Can a bird sit over tile (x, z), whose ground is at `ground`? How far up in px; false = no
--- (nothing there, or out of the camera's sight), nil = ask again.
function HgTops:perch(mapId, x, z, ground)
  local h = self:height(mapId, x, z)
  if not h then return h end
  local up = h - ground
  if up < HgTops.MIN_UP then return false end
  for d = 1, 4 do -- behind something taller toward the camera
    local s = self:height(mapId, x, z + d)
    if s == nil then return nil end
    if s and s > h + 8 + d * 16 * (self.sight or HgTops.SIGHT) then return false end
  end
  local back = self:height(mapId, x, z - 1)
  if back == nil then return nil end
  if back and back > h + HgTops.STEEP then return false end
  for d = -1, 1, 2 do
    local s = self:height(mapId, x + d, z)
    if s == nil then return nil end
    if s and s > h + HgTops.SIDE then return false end
  end
  return up
end

return HgTops
