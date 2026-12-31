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

-- where a point of the world is on the screen
do
  local view = { x = 100, y = 0, z = 200, sin = 0.6, cos = 0.8, inv = 0.002, scale = 2 }
  local x, y = Pictures.screen(view, 100, 200, 0)
  check(x == 128 and y == 96, "what the camera looks at: the middle")
  local _, up = Pictures.screen(view, 100, 200, 50)
  check(up < 96, "a roof is seen higher up than its tile")
  local x2, y2 = Pictures.screen(view, 150, 260, 0)
  check(x2 > 128 and y2 > 96, "nearer and to the right: lower, to the right")
  check(Pictures.screen(nil, 0, 0, 0) == nil and Pictures.screen(view, 100, 900, 0) == nil, "no camera, or behind it: nowhere")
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

-- closer along the line of sight: the same place on the screen
do
  local view = { x = 100, y = 16, z = 200, sin = math.sin(0.6), cos = math.cos(0.6), inv = 0.0052, rx = 0.8, rz = 0.6 }
  local function seen(x, z, y)
    local dx, dz = x - view.x, z - view.z
    local side, along, up = dx * view.rx + dz * view.rz, -dx * view.rz + dz * view.rx, y - view.y
    local q = 1 - (up * view.sin + along * view.cos) * view.inv
    return side / q, (along * view.sin - up * view.cos) / q, q
  end
  for _, p in ipairs({ { 40, 120, 16 }, { 190, 250, 40 }, { 100, 200, 16 } }) do
    local x, z, y, k = Pictures.toward(view, p[1], p[2], p[3], 64)
    local ax, ay, aq = seen(p[1], p[2], p[3])
    local bx, by, bq = seen(x, z, y)
    check(math.abs(ax - bx) < 1e-6 and math.abs(ay - by) < 1e-6, "seen in the very same place")
    check(math.abs(aq - bq - 64 * view.inv) < 1e-9 and math.abs(k - bq / aq) < 1e-9, "...64 px closer, drawn that much smaller")
  end
  eq(Pictures.toward(nil, 0, 0, 0, 14), nil, "no camera yet: nothing")
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_pictures_unit_test: all passed")
