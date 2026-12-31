-- Run: lua tests/health_bar_unit_test.lua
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

local HealthBar = assert(loadfile("lib/health_bar.lua"))()
local BARE_V = {} BARE_V.require = function(n) return assert(loadfile("lib/" .. n .. ".lua"))(BARE_V) end
local RecallMath = assert(loadfile("lib/recall_math.lua"))(BARE_V)

-- ------- fill width
eq(HealthBar.fillWidth(1, true), 18, "a full bar is 18 px")
eq(HealthBar.fillWidth(0.5, true), 9, "half is 9")
eq(HealthBar.fillWidth(0.01, true), 1, "a living fighter always shows a sliver")
eq(HealthBar.fillWidth(0, false), 0, "a defeated one shows none")
eq(HealthBar.fillWidth(2, true), 18, "over-full clamps")
eq(HealthBar.fillWidth(-1, false), 0, "negative clamps")
eq(HealthBar.fillWidth("x", true), 1, "garbage reads as empty (but alive)")

-- ------- colours
local function color(r) return { HealthBar.colorFor(r) } end
check(color(1)[2] > color(1)[1], "healthy is green")
check(color(0.4)[1] > 0.9 and color(0.4)[2] > 0.7, "under half is yellow")
check(color(0.1)[1] > 0.8 and color(0.1)[2] < 0.4, "under a fifth is red")

-- ------- the actor
local a = HealthBar.actor(64, 48, 15, 30, 20, 3, 2)
eq(a.kind, "ow_health_bar", "it is a field actor of its own kind")
eq(a.x, 72, "centred over the tile")
eq(a.y, 48 + 12 - 20, "`lift` px above the ground line")
check(a.sortY > 48, "sorts in front of the sprites")
eq(a.i, 90702, "own id")
check(pcall(a.draw, a, 0, 0), "drawing without love.graphics is harmless")

-- every pixel drawn exactly once, all at the bar's alpha (translucent rects must not overlap)
local function paint(actor)
  local px, alphas, n = {}, {}, 0
  local saved = love
  love = { graphics = {
    setColor = function(_, _, _, al) alphas[#alphas + 1] = al end,
    rectangle = function(_, x, y, w, h)
      n = n + 1
      for yy = y, y + h - 1 do for xx = x, x + w - 1 do
        local k = xx .. "," .. yy
        px[k] = (px[k] or 0) + 1
      end end
    end,
  } }
  actor.draw(actor, 0, 0)
  love = saved
  return px, alphas, n
end
local px, alphas = paint(a)
local cells, twice = 0, 0
for _, c in pairs(px) do cells = cells + 1 if c > 1 then twice = twice + 1 end end
eq(cells, 20 * 5 - 4, "the bar covers its outline box (20 x 5, the corners off)")
eq(twice, 0, "no pixel is drawn twice (would darken: it is a little see-through)")
local allAlpha = true
for i = 1, #alphas - 1 do if alphas[i] ~= HealthBar.ALPHA then allAlpha = false end end
check(allAlpha, "everything is drawn at the bar's one alpha")
eq(alphas[#alphas], 1, "the colour is reset afterwards")
local empty = HealthBar.actor(0, 0, 0, 30, 20)
local epx = paint(empty)
cells, twice = 0, 0
for _, c in pairs(epx) do cells = cells + 1 if c > 1 then twice = twice + 1 end end
check(cells == 96 and twice == 0, "a defeated fighter: the empty band fills the bar, once")
local p = HealthBar.paletteFor(1)
check(p.light[1] > p.base[1] and p.base[2] > p.dark[2], "lit from above: light, base, shade")

-- ------- opening, and the share a blow took
do
  local s = HealthBar.track({}, 30, 30)
  eq(s.age, 0, "a bar's own clock starts at 0")
  local b = HealthBar.actor(0, 0, 30, 30, 20, 3, 5, s)
  local n = 0
  for _ in pairs((paint(b))) do n = n + 1 end
  check(n < 40, "it opens from its middle")
  for _ = 1, HealthBar.OPEN do HealthBar.track(s, 30, 30) end
  n = 0
  for _ in pairs((paint(HealthBar.actor(0, 0, 30, 30, 20, 3, 5, s)))) do n = n + 1 end
  eq(n, 96, "...to its whole width")
  HealthBar.track(s, 15, 30)
  eq(s.trail, 1, "a blow: what it took stays lit")
  for _ = 1, HealthBar.HOLD do HealthBar.track(s, 15, 30) end
  check(s.trail < 1 and s.trail > 0.5, "...then drains away")
  for _ = 1, 60 do HealthBar.track(s, 15, 30) end
  eq(s.trail, 0.5, "...down to what is left")
  HealthBar.track(s, 24, 30)
  eq(s.trail, 0.8, "healed: the bar goes up at once")
  check(HealthBar.actor(0, 0, 1, 2, 20, 3, 9) == HealthBar.actor(8, 8, 2, 2, 20, 3, 9), "one actor per bar, refilled each frame")
end

-- ------- recall maths (shared by both renderers)
eq(RecallMath.ease(0), 0, "ease(0)")
eq(RecallMath.ease(1), 1, "ease(1)")
eq(RecallMath.ease(0.5), 0.5, "ease(0.5)")
eq(RecallMath.ease(-3), 0, "ease clamps low")
eq(RecallMath.ease(9), 1, "ease clamps high")
local x, y, mul = RecallMath.blend(1, 100, 80, 140, 60, 8)
check(x == 100 and y == 80 and mul == 1, "recall 1: where it stands")
x, y, mul = RecallMath.blend(0, 100, 80, 140, 60, 8)
check(x == 140 and y == 60 - 8 and mul == 0, "recall 0: inside the player, lifted")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("health_bar_unit_test: all passed")
