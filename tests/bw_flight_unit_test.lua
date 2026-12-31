-- lib/bw_flight.lua: the staged flight of Fly Mount in Black / White. Run: lua tests/bw_flight_unit_test.lua
local BwFlight = assert(loadfile("lib/bw_flight.lua"))()
local function near(a, b) return math.abs(a - b) < 1e-6 end

-- out: comes in from off the screen alone, is at the player's side when it takes them, leaves with them
local x, y, _, with = BwFlight.at("out", 0)
assert(x >= 128 and y <= -96 and not with, "starts off the screen, alone")
x, y, _, with = BwFlight.at("out", 0.75)
assert(near(x, 0) and near(y, 0) and with, "takes the player where they stand")
x, y, _, with = BwFlight.at("out", BwFlight.OUT)
assert(x <= -128 and y <= -96 and with, "gone with them")
-- in: the other way round
x, y, _, with = BwFlight.at("in", 0)
assert(x >= 128 and with, "arrives carrying")
x, y, _, with = BwFlight.at("in", 0.95)
assert(near(x, 0) and near(y, 0) and not with, "puts them down where they stand")
x = BwFlight.at("in", BwFlight.IN)
assert(x <= -128, "and is gone")
-- never jumps
for _, way in ipairs({ "out", "in" }) do
  local px, py = BwFlight.at(way, 0)
  for i = 1, 60 * BwFlight[way:upper()] do
    local cx, cy = BwFlight.at(way, i / 60)
    assert(math.abs(cx - px) < 12 and math.abs(cy - py) < 12, way .. " is smooth at " .. i)
    px, py = cx, cy
  end
end
-- the stage: sizes with the camera, the rider only while carried
local s = BwFlight.set(BwFlight.new(), "out", 0.75, 128, 90, 1.5)
assert(s.carrying and s.trainer.shown and near(s.flyer.x, 128) and near(s.flyer.scale, 1.5))
BwFlight.set(s, "out", 0.1, 128, 90, 1.5)
assert(not s.trainer.shown and s.flyer.x > 128)
print("bw_flight_unit_test: ok")
