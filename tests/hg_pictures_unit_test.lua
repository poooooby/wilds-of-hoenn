-- Run: lua tests/hg_pictures_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end
local Pictures = assert(loadfile("lib/hg_pictures.lua"))({})

-- the box
do
  local function box(w, h, k) return Pictures.box({ drawSize = function() return w, h, k end }, "down") end
  local w, h, k = box(20, 20, 0.8)
  check(w == 48 and h == 48 and k == 0.8, "a small sprite: the smallest box, its own scale")
  w, h = box(61, 70, 1)
  check(w == 62 and h == 70, "an odd width is made even (its middle a whole pixel)")
  w, h, k = box(900, 900, 90)
  check(w == 224 and h == 128 and k == 4, "never past the largest box")
  w, h, k = Pictures.box({ drawSize = function() error("x") end })
  check(w == 48 and h == 48 and k == 1, "a renderer that fails: the plain box")
end

-- tufts of grass at the feet
check(Pictures.tufts(20) == 1 and Pictures.tufts(32) == 1 and Pictures.tufts(38) == 2 and Pictures.tufts(500) == 2
  and Pictures.tufts(nil) == 1, "wide ones stand behind several tufts of grass")

-- the feet: the scene lowers a picture by (height - feet) world units, seen from above
do
  local view = { sin = 0.75, cos = 0.66 }
  local h = 80
  local drop = h - Pictures.feetOf(h, 1, view, 0)
  check(math.abs(drop * view.cos - Pictures.BELOW) < 1e-9, "the rows under the feet: lowered by just that much on screen")
  -- standing `near` closer moves it down the screen by near * sin: raised by the same
  local near = 14
  local raised = Pictures.feetOf(h, 1, view, near) - Pictures.feetOf(h, 1, view, 0)
  check(math.abs(raised * view.cos - near * view.sin) < 1e-9, "closer to the camera, seen in the same spot")
  check(Pictures.feetOf(h, 1, view, Pictures.NEAR) >= h, "...so nothing of it is under the ground")
  eq(Pictures.feetOf(h, 1, nil), h - Pictures.BELOW, "no camera yet: no slant")
end

-- how much closer
eq(Pictures.near({ kind = "wild_mon", renderer = { presentation = "land" } }), 0, "on land: in its place (the grass covers its feet)")
eq(Pictures.near({ kind = "follower", renderer = { swimming = true } }), Pictures.NEAR, "swimming (PMD): its foam is over the water")
eq(Pictures.near({ kind = "wild_mon", renderer = { presentation = "swimming" } }), Pictures.NEAR, "swimming (HGSS) too")
eq(Pictures.near({ kind = "ow_ripple" }), Pictures.NEAR, "a mark: a little closer")
eq(Pictures.near({ kind = "sky_mon" }), Pictures.NEAR_TOP, "a bird in the air: over trees and hills")
eq(Pictures.near({ kind = "follower_popup", oamPriority = 1 }), Pictures.NEAR_TOP, "a label: over everything")

-- the distance
do
  local view = { x = 100, y = 16, z = 200, ground = 16, sin = 0.75, cos = 0.66, inv = 0.0015, rx = 1, rz = 0 }
  eq(Pictures.depth(nil, 0, 0), 1, "no camera yet: size 1")
  check(Pictures.depth(view, 100, 100) > 1, "farther up the screen: farther")
  check(Pictures.depth(view, 100, 300) < 1, "farther down: closer")
  check(Pictures.depth(view, 100, 200, 40) < Pictures.depth(view, 100, 200), "higher up is closer to a camera above")
  eq(Pictures.depth(view, 100, 1e6), 1, "behind the camera: nothing strange")
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_pictures_unit_test: all passed")
