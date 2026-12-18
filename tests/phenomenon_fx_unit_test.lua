-- Run: lua tests/phenomenon_fx_unit_test.lua
-- How a phenomenon looks (lib/phenomenon_fx.lua): the grass rustle loops with a rest,
-- dust puffs well up and fade, rings grow and fade, the shadow turns, and the actors are
-- kept (no new table a frame).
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

local modules = {}
local V = { path = "." }
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local Config = V.require("config")
local Fx = V.require("phenomenon_fx")
local L = Config.PHENOMENA.look

-- grass: frames 1, 2 (4 ticks each), then a rest, again
local frames = { { 1, 4 }, { 2, 4 } }
check(Fx.grassFrame(frames, 0) == 1 and Fx.grassFrame(frames, 5) == 2, "the rustle plays")
check(Fx.grassFrame(frames, 9) == nil, "then rests")
check(Fx.grassFrame(frames, 8 + L.grassRest) == 1, "then again")
local _, a = Fx.grassFrame(frames, 0)
local _, b = Fx.grassFrame(frames, L.grassJitter)
check(a ~= b and math.abs(a) == 1, "a 1 px shake")
check(Fx.grassFrame(nil, 3) == nil, "no frames: nothing")

-- leaves: thrown at each rustle, up and out, then gone
local period = Fx.grassPeriod(frames)
check(period == 8 + L.grassRest, "a rustle and its rest")
local lv, ln = Fx.leafParts(4, 1, period, {})
check(ln == L.leaves and lv[1][2] < 0, "leaves fly up")
local left, right = false, false
for i = 1, ln do if lv[i][1] < 0 then left = true elseif lv[i][1] > 0 then right = true end end
check(left and right, "to both sides")
local _, gone = Fx.leafParts(L.leafLife + 1, 1, period, {})
check(L.leafLife >= period or gone == 0, "then gone until the next rustle")

-- dust
local out = {}
local list, n = Fx.dustParts(3, 7, out)
check(list == out and n == L.dustParts, "one puff to begin with, into the buffer")
local _, n2 = Fx.dustParts(L.dustEvery + 3, 7, out)
check(n2 == 2 * L.dustParts, "a second puff follows")
local rising = true
for t = 1, 20 do
  local l = Fx.dustParts(t, 7, {})
  if l[1][2] > 0 then rising = false end
end
check(rising, "puffs rise")
local l, ln = Fx.dustParts(L.dustLife - 1, 7, {})
check(l[ln][3] < 0.1, "and fade (the oldest puff)")

-- rings
local r1 = Fx.ringParts(2, {})
local r2 = Fx.ringParts(20, {})
check(r2[1][1] > r1[1][1], "rings grow")
local _, rn = Fx.ringParts(L.ringEvery + 1, {})
check(rn == 2, "one ring after another")

-- shadow
local ang1, flap1 = Fx.shadowPose(0, 5)
local ang2, flap2 = Fx.shadowPose(10, 5)
check(ang2 > ang1 and flap1 ~= flap2, "the shadow turns and beats its wings")

-- actors kept
local spot = { kind = "dust", x = 4, y = 6, age = 3, seed = 2 }
local actors = {}
Fx.collect(spot, actors)
local first = actors[1]
actors = {}
spot.age = 4
Fx.collect(spot, actors)
check(actors[1] == first and first.t == 4, "the same actor, refilled")
check(first.sortY == 6 * 16 - 0.5, "drawn on the ground, under the sprites there")
actors = {}
Fx.collect({ kind = "grass", x = 1, y = 1, age = 9, sheet = { quadsFront = { "q1", "q2" } }, frames = frames }, actors)
check(#actors == 1 and actors[1].quad == nil, "grass resting: no rustle frame")
actors = {}
Fx.collect({ kind = "grass", x = 1, y = 1, age = 0, sheet = { quadsFront = { "q1", "q2" } }, frames = frames }, actors)
check(#actors == 1 and actors[1].quad == "q1", "grass: the rustle frame")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("phenomenon_fx_unit_test: all passed")
