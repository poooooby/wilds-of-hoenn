-- Run: lua tests/recall_math_unit_test.lua
-- lib/recall_math.lua (the recall shrink both renderers share) and lib/mathx.lua (the shared
-- easing and the one cell key).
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
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end
local function near(a, b, msg) check(math.abs(a - b) < 1e-9, string.format("%s (got %s expected %s)", msg, a, b)) end

local V = {}
V.require = function(n) return assert(loadfile("lib/" .. n .. ".lua"))(V) end
local Mathx = V.require("mathx")
local RecallMath = V.require("recall_math")

-- ------- mathx
eq(Mathx.lerp(2, 10, 0.25), 4, "lerp a quarter of the way")
eq(Mathx.lerp(2, 10, 1.5), 14, "lerp is not clamped")
eq(Mathx.clamp01(-1), 0, "clamp01 below")
eq(Mathx.clamp01(2), 1, "clamp01 above")
eq(Mathx.clamp01(0.3), 0.3, "clamp01 inside")
eq(Mathx.smoothstep(0), 0, "smoothstep 0")
eq(Mathx.smoothstep(1), 1, "smoothstep 1")
eq(Mathx.smoothstep(0.5), 0.5, "smoothstep is symmetric about the middle")
check(Mathx.smoothstep(0.25) < 0.25, "...slow at the start")
eq(Mathx.smoothstep(-3), 0, "smoothstep holds t below 0")
eq(Mathx.smoothstep(7), 1, "...and above 1")
eq(Mathx.smoothstep(nil), 0, "...and a non-number is 0")
for _, c in ipairs({ { 0, 0 }, { 5, 7 }, { -1, 0 }, { 0, -1 }, { -300, 1200 }, { 1023, -7 } }) do
  local x, y = Mathx.cellUnkey(Mathx.cellKey(c[1], c[2]))
  check(x == c[1] and y == c[2], string.format("cell (%d, %d) round-trips", c[1], c[2]))
end
local seen, clash = {}, false
for y = -3, 3 do for x = -3, 3 do
  local k = Mathx.cellKey(x, y)
  if seen[k] then clash = true end
  seen[k] = true
end end
check(not clash, "no two cells round the origin share a key")

-- ------- recall_math
near(RecallMath.ease(0.3), Mathx.smoothstep(0.3), "ease is the shared smoothstep")
local x, y, e = RecallMath.blend(1, 100, 50, 10, 20, 8)
check(x == 100 and y == 50 and e == 1, "recall 1: at its own tile, no lift")
x, y, e = RecallMath.blend(0, 100, 50, 10, 20, 8)
check(x == 10 and y == 12 and e == 0, "recall 0: on the player, lifted")
x, y, e = RecallMath.blend(0.5, 100, 50, 10, 20)
check(x == 55 and y == 35 and e == 0.5, "halfway: halfway there, no lift given -> none")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("recall_math_unit_test: all passed")
