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

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_tops_unit_test: all passed")
