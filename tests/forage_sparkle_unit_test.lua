-- Run: lua tests/forage_sparkle_unit_test.lua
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

local V = { path = "." }
local modules = {}
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local ForageSparkle = V.require("forage_sparkle")
local PixelShapes = V.require("pixel_shapes")

-- the twinkle: fades in, then opens and closes forever
eq((ForageSparkle.glint(0)), 0, "it fades in from nothing")
eq((ForageSparkle.glint(10)), 1, "...and is there a moment later")
local stars, motes, known = {}, 0, true
for age = 20, 20 + ForageSparkle.PERIOD * 2 do
  local alpha, star, mote, dx, dy = ForageSparkle.glint(age)
  stars[star] = true
  if not PixelShapes.get(star) or (mote and not PixelShapes.get(mote)) or alpha ~= 1 then known = false end
  if mote then motes = motes + 1 if math.abs(dx) > 6 or dy > -3 or dy < -12 then known = false end end
end
check(stars.glint1 and stars.glint3 and stars.glint5, "its star opens and closes")
check(motes > 0 and known, "...a little spark drifting up beside it, now and then")
eq((ForageSparkle.glint(100000)), 1, "it never ends on its own (the Forager takes it away)")
eq((ForageSparkle.glint(-5)), 0, "a negative age is treated as new")

-- the field actor
local a = ForageSparkle.actor(160, 320, 30, 3, 1)
eq(a.kind, "ow_forage_sparkle", "an actor of its own kind")
eq(a.elevation, 3, "...at the elevation it is given")
check(a.sortY < 320 + 16, "...sorted as part of the ground (under a sprite standing there)")
check(type(a.draw) == "function", "...that can be drawn")
check(pcall(a.draw, a, 0, 0), "drawing without love.graphics does nothing and does not fail")
-- every find looks the same: nothing about the item reaches the glint
eq(ForageSparkle.actor(0, 0, 30, 3, 1).draw ~= nil, true, "the glint takes no item, so it cannot give a find away")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("forage_sparkle_unit_test: all passed")
