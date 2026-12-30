-- Run: lua tests/perch_height_unit_test.lua
-- lib/perch_height.lua: how high a roof, a tree or a sign is in a 3D world.
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function near(a, b, msg)
  check(type(a) == "number" and math.abs(a - b) < 1e-3, ("%s (got %s expected %s)"):format(msg, tostring(a), tostring(b)))
end

local mids = {}
local modules = {
  engine_patch = { metatileAt = function(x, y) return mids[x .. "," .. y] end },
  papermon_heights = { towns = { SOME_TOWN = "2,3,20,38,9,26 4,3,21,40,-8,0" } },
}
local V = {}
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V)
  return modules[name]
end
local PerchHeight = V.require("perch_height")
local HdField = V.require("hd_field")

-- ------- geometry
near(PerchHeight.triangleAt(0, 1, 0, 2, 3, 0, 0, 1, 2, 1, 0), 2, "a sloping triangle, half way along")
check(PerchHeight.triangleAt(0, 1, 0, 2, 3, 0, 0, 1, 2, 2, 2) == nil, "outside it: nothing")
check(PerchHeight.triangleAt(0, 0, 0, 1, 0, 0, 1, 5, 0, 0.5, 0) == nil, "a wall, seen from above: nothing")

local up, dx, dz = PerchHeight.crown(2, 0.5, 2, 0.8)
check(up > 15 and up < 25 and dx == 5 and dz < 0, "a crown's left half: up, toward its middle, north of its foot")
local up2, dx2, dz2 = PerchHeight.crown(1, 0.5, 2, 0.8)
near(up2, up, "its top row: the same card, as high")
near(dz2, dz + 16, "...a tile further to its foot")
check(dx2 == -5, "...the right half toward the middle too")

local rows = {}
for i = 3, 14 do rows[i] = 1 end
near(PerchHeight.signTop({ rows = rows }), 12, "a sign: as high as its art")
near((PerchHeight.signTop({ rows = rows, head = { [10] = 1 } })), 21, "...with a head on the tile above")
check(PerchHeight.signTop({ rows = rows, fence = true }) == nil, "a fence is no perch")
check(PerchHeight.signTop(nil) == nil, "no sign: nothing")

-- ------- a packed mesh the way SuperVoxel69 stores one
local function s16(v) v = v % 65536 return string.char(v % 256, math.floor(v / 256)) end
local Q = 512
local function flat(h, w, d) -- one flat quad
  local b = ""
  for _, p in ipairs({ { 0, 0 }, { w, 0 }, { w, d }, { 0, d } }) do
    b = b .. s16(p[1] * Q) .. s16(h * Q) .. s16(p[2] * Q) .. ("\0"):rep(5)
  end
  return b
end
local function meshOf(h, w, d)
  local verts = flat(h, w, d)
  return verts .. s16(0) .. s16(1) .. s16(2) .. s16(3), { verts = 0, quads = #verts, nq = 1, tris = 0, nt = 0 }
end
local blob, mesh = meshOf(2.5, 3, 2)
local tops = PerchHeight.meshTops(blob, mesh, Q, 0.5, 0.5)
near(tops[1 * 4096 + 1], 2.5, "a flat roof's height")
check(tops[0 * 4096 + 3] == nil and tops[2 * 4096 + 1] == nil, "past its edge: nothing")

do -- one walk over a mesh answers as asking each triangle about each point does
  local seed = 7
  local function rnd(n) seed = (seed * 16807) % 2147483647 return seed % n end
  local verts, tris, pts = {}, {}, {}
  for i = 0, 119 do
    local x, y, z = rnd(17) / 2, rnd(65) / 8, rnd(17) / 2
    pts[i] = { x, y, z }
    verts[#verts + 1] = s16(x * Q) .. s16(y * Q) .. s16(z * Q) .. ("\0"):rep(5)
    tris[#tris + 1] = s16(i)
  end
  local v = table.concat(verts)
  local m = { verts = 0, quads = #v, nq = 0, tris = #v, nt = 40 }
  local all = PerchHeight.meshTops(v .. table.concat(tris), m, Q, 0.5, 0.5)
  local same, some = true, 0
  for j = 0, 8 do
    for i = 0, 8 do
      local best
      for t = 0, 39 do
        local a, b, c = pts[t * 3], pts[t * 3 + 1], pts[t * 3 + 2]
        local h = PerchHeight.triangleAt(a[1], a[2], a[3], b[1], b[2], b[3], c[1], c[2], c[3], i + 0.5, j + 0.5)
        if h and (not best or h > best) then best = h end
      end
      local got = all[j * 4096 + i]
      if best then some = some + 1 end
      if (got == nil) ~= (best == nil) or (got and math.abs(got - best) > 1e-9) then same = false end
    end
  end
  check(same and some > 10, "a whole mesh's tops match every triangle asked in turn (" .. some .. " points)")
end

-- ------- SuperVoxel69: a house 3 x 2 at (4, 4), a low ledge right behind it, a tree, a sign
local places = {
  { x = 4, y = 4, index = 1, model = { w = 3, h = 2, mesh = mesh } },
}
local blob2 = blob
local lowMesh
do
  local b, m = meshOf(0.5, 3, 1)
  lowMesh = { verts = #blob2, quads = #blob2 + m.quads, nq = 1, tris = 0, nt = 0 }
  blob2 = blob2 .. b
  places[2] = { x = 4, y = 3, index = 2, model = { w = 3, h = 1, mesh = lowMesh } }
end
local snap = { W = 20, H = 20, R = 0, w = 20, key = "k", models = true, mids = {}, signs = {} }
for i = 0, 399 do snap.mids[i] = -1 end
snap.mids[10 * 20 + 10] = 7
snap.signs[12 * 256 + 3] = { rows = rows }
local built = false
local asked
local gen3 = {
  Scene = { snapAt = function(wx, wz) if built then return snap, math.floor(wx / 16), math.floor(wz / 16) end end },
  Models = {
    POS_Q = Q, blob = function() return blob2 end,
    parse = function(b) return { blob = b, places = places } end,
    cellAt = function(_, x, y) return x >= 4 and x < 7 and y >= 3 and y < 6 end,
  },
  Snapshot = { rse = function() return true end },
  Trees = {
    SMALL = 4,
    table = function(s)
      asked = s
      if s.rse ~= true then return nil end
      return { part = function(m) return m == 7 and 2 or -1 end, large = function() return { foot = 0.5, rowPx = 16 } end }
    end,
  },
}
local present = { supervoxel69 = { exports = { lib = { gen3 = function(n) return gen3[n] end } } } }
local mod = { find = function(_, id) return present[id] end }

check(not PerchHeight.needed(), "the flat view needs no height")
HdField.cards = true
check(PerchHeight.needed(), "a 3D pipeline does")
local heights = PerchHeight.new(mod)
check(heights:ready(), "SuperVoxel69 can say")
local roof = { x = 5, y = 4, kind = "canopy", lift = 6 }
check(heights:at(roof) == nil and roof._top == nil, "its map not built yet: unknown, asked again")
built = true
near(heights:at(roof).up, 40, "then the roof's height in px")
check(heights:at(roof) == roof._top, "kept on the spot")
check(heights:at({ x = 5, y = 3, kind = "canopy" }) == nil, "a ledge behind the taller roof: out of sight, no perch")
local tree = heights:at({ x = 10, y = 10, kind = "canopy" })
check(tree and tree.up > 15 and tree.dx == 5, "a Hoenn tree, though the snapshot is not marked as one")
check(asked ~= snap and snap.rse == nil, "...asked through a stand-in, the snapshot itself untouched")
near(heights:at({ x = 3, y = 12, kind = "sign" }).up, 12, "a sign")
snap.mids[6 * 20 + 5], snap.mids[3 * 20 + 8] = 7, 7
check(heights:at({ x = 5, y = 6, kind = "canopy" }) == nil, "a crown leaning in under something taller: no perch")
check(heights:at({ x = 8, y = 3, kind = "canopy" }) ~= nil, "...beside it: fine")
check(heights:at({ x = 15, y = 15, kind = "canopy" }) == nil, "nothing there: no perch")
gen3.Scene.snapAt = function() error("changed") end
check(heights:at({ x = 1, y = 1, kind = "canopy" }) == nil, "an error inside: no perch")

-- ------- Papermon's export (HdField.panels() while a pipeline asks for boxes)
HdField.notePanelAsk()
check(HdField.panels(), "panels on")
local panels = PerchHeight.new(mod)
check(not panels:ready(), "a pipeline that cannot say: no perching")
present.papermon = { exports = {} }
panels = PerchHeight.new(mod)
panels.mapId = "FR_SOME_TOWN"
mids["2,3"], mids["4,3"] = 20, 99
check(panels:ready(), "Papermon without the export: the recorded heights")
local rec = panels:at({ x = 2, y = 3, kind = "canopy" })
check(rec and rec.up == 38 and rec.dx == 9 and rec.dz == 26, "...a recorded spot")
check(panels:at({ x = 4, y = 3, kind = "canopy" }) == nil, "...another metatile there now (a map mod): no perch")
check(panels:at({ x = 9, y = 9, kind = "canopy" }) == nil, "...not recorded: no perch")
panels.mapId = "LG_SOME_TOWN"
check(panels:at({ x = 2, y = 3, kind = "canopy" }) ~= nil, "...LeafGreen's towns are the same")
panels.mapId = "FR_ELSEWHERE"
check(panels:at({ x = 2, y = 3, kind = "canopy" }) == nil, "...a town without a record: no perch")
local tops = { ["2,3"] = { 1.5, 0.5, -0.25 }, ["4,4"] = { false } }
present.papermon = { exports = { field = { api = 1, top = function(x, y)
  local t = tops[x .. "," .. y]
  if t then return t[1], t[2], t[3] end
end } } }
panels = PerchHeight.new(mod)
check(panels:ready(), "with it: perching")
local t = panels:at({ x = 2, y = 3, kind = "canopy" })
check(t and t.up == 24 and t.dx == 8 and t.dz == -4, "tiles -> px")
check(panels:at({ x = 4, y = 4, kind = "canopy" }) == nil, "false: nothing stands there")
local later = { x = 9, y = 9, kind = "canopy" }
check(panels:at(later) == nil and later._top == nil, "nil: not built yet, asked again")
present.papermon.exports.field.api = 0
panels = PerchHeight.new(mod)
panels.mapId = "FR_SOME_TOWN"
check(panels:ready() and panels:at({ x = 2, y = 3, kind = "canopy" }).up == 38, "an older api: the recorded heights")

-- ------- how far up a bird is
near(PerchHeight.share({ lift = 6 }, { lift = 6 }), 1, "sitting: all the way up")
near(PerchHeight.share({ lift = 3 }, { lift = 6 }), 0.5, "taking off: on its way")
near(PerchHeight.share({}, { lift = 6 }), 0, "back in the sky")

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("perch_height_unit_test: all passed")
