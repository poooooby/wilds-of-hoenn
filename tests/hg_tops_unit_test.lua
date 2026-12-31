-- Run: lua tests/hg_tops_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local V = {}
function V.require(name)
  if name == "perch_height" then
    -- (its own test covers it: the height of a triangle over a point, or nil)
    return { triangleAt = function(ax, ay, az, bx, by, bz, cx, cy, cz, x, z)
      local d = (bz - cz) * (ax - cx) + (cx - bx) * (az - cz)
      if d == 0 then return nil end
      local u = ((bz - cz) * (x - cx) + (cx - bx) * (z - cz)) / d
      local v = ((cz - az) * (x - cx) + (ax - cx) * (z - cz)) / d
      if u < 0 or v < 0 or u + v > 1 then return nil end
      return u * ay + v * by + (1 - u - v) * cy
    end }
  end
end
local Tops = assert(loadfile("lib/hg_tops.lua"))(V)

-- a flat square (two triangles) over tiles x0..x1, z0..z1 at height h
local function quad(x0, z0, x1, z1, h)
  local a, b, c, d = x0 * 16, z0 * 16, (x1 + 1) * 16, (z1 + 1) * 16
  local v = { { a, h, b }, { c, h, b }, { c, h, d }, { a, h, b }, { c, h, d }, { a, h, d } }
  return {
    getVertexCount = function() return #v end,
    getVertexAttribute = function(_, i, attribute)
      assert(attribute == 1)
      return v[i][1], v[i][2], v[i][3]
    end,
  }
end

local function build(meshes)
  local asked = 0
  local t = Tops.new(function(mapId, x, z)
    if mapId ~= 1 then return nil end
    return "land", function() asked = asked + 1 return meshes end
  end)
  return t, function() return asked end
end
local function read(t) for _ = 1, 50 do t:tick() end end

do
  local t, asked = build({
    { mesh = quad(0, 0, 9, 9, 0), x = 0, y = 0, z = 0 },
    { mesh = quad(0, 0, 2, 1, 40), x = 48, y = 5, z = 48 }, -- tiles 3-5, 3-4 at 45
  })
  check(t:height(1, 4, 4) == nil, "not read yet: ask again")
  t:height(1, 5, 5)
  check(asked() == 1, "...queued once")
  read(t)
  check(math.abs(t:height(1, 4, 4) - 45) < 1e-6, "a roof stands where its building was placed")
  check(t:height(1, 0, 0) == 0, "the ground round it")
  check(t:height(2, 0, 0) == false, "no land there: nothing")
  check(math.abs(t:perch(1, 4, 4, 0) - 45) < 1e-6, "a bird can sit on the roof")
  check(t:perch(1, 0, 0, 0) == false, "...not on the ground")
  check(t:perch(1, 4, 4, 35) == false, "...nor on something this low")
  t:reset()
  check(t:height(1, 4, 4) == nil, "reset: read anew")
end

do
  local t = build({
    { mesh = quad(0, 0, 9, 9, 0), x = 0, y = 0, z = 0 },
    { mesh = quad(4, 4, 4, 4, 20), x = 0, y = 0, z = 0 },
    { mesh = quad(4, 5, 4, 5, 90), x = 0, y = 0, z = 0 }, -- a tower on its near side
    { mesh = quad(7, 4, 7, 4, 20), x = 0, y = 0, z = 0 },
    { mesh = quad(8, 4, 8, 4, 60), x = 0, y = 0, z = 0 }, -- a wall beside it
    { mesh = quad(1, 4, 1, 4, 50), x = 0, y = 0, z = 0 }, -- a tree: its top, then its front
    { mesh = quad(1, 5, 1, 5, 20), x = 0, y = 0, z = 0 },
  })
  t:height(1, 0, 0)
  read(t)
  check(t:perch(1, 4, 4, 0) == false, "hidden behind a tower: no")
  check(t:perch(1, 7, 4, 0) == false, "against a taller wall: no")
  check(t:perch(1, 1, 5, 0) == false, "the front of a tree: no")
  check(t:perch(1, 1, 4, 0) == 50, "...its top: yes")
end

-- a model that is turned: a quarter turn puts what was along x along z
do
  local t = build({
    { mesh = quad(0, 0, 9, 9, 0), x = 0, y = 0, z = 0 },
    { mesh = quad(-1, 0, 1, 0, 40), x = 80, y = 0, z = 80, cos = 0, sin = 1 },
  })
  t:height(1, 0, 0)
  read(t)
  -- (x -16..32, z 0..16 -> x 0..16, z -32..16)
  check(t:height(1, 5, 3) == 40 and t:height(1, 5, 5) == 40, "a turned model stands the way it is turned")
  check(t:height(1, 6, 5) == 0 and t:height(1, 4, 5) == 0, "...and not where it would unturned")
end

-- another camera sees less, or more, over what stands in front
do
  local t = build({
    { mesh = quad(4, 4, 4, 4, 20), x = 0, y = 0, z = 0 },
    { mesh = quad(4, 5, 4, 5, 40), x = 0, y = 0, z = 0 },
  })
  t:height(1, 0, 0)
  read(t)
  check(t:perch(1, 4, 4, 0) == 20, "seen from high up: over what is in front")
  t.sight = 0.5
  check(t:perch(1, 4, 4, 0) == false, "...from a lower camera: hidden")
end

-- see-through corners of a tree's picture
do
  check(Tops.solid(function() return 1 end, 4, 4, "clamp", "clamp") == nil, "a solid picture needs no looking up")
  local left = Tops.solid(function(x) return x < 2 and 1 or 0 end, 4, 4, "clamp", "repeat")
  check(left(0.2, 0.5) and not left(0.7, 0.5), "solid on its left half")
  check(not left(5, 0.5) and left(-3, 0.5), "...clamped past its edges")
  local mirror = Tops.solid(function(x) return x < 2 and 1 or 0 end, 4, 4, "mirroredrepeat", "repeat")
  check(not mirror(1.2, 9.5) and mirror(1.8, 9.5), "...or mirrored")
  local tops = {}
  Tops.raster(tops, 0, 30, 0, 64, 30, 0, 0, 30, 64, left, 0, 0, 1, 0, 0, 1)
  check(tops[0] == 30 and tops[1] == 30 and tops[2] == nil, "only where the picture shows")
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_tops_unit_test: all passed")
