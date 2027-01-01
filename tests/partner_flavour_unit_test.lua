-- Run: lua tests/partner_flavour_unit_test.lua
-- lib/partner_flavour.lua: the partner's ability while it stands with the player.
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

local CFG = {
  dance = { after = 100, every = { 200, 200 }, ticks = 40, turnTicks = 10, hopPx = 3 },
  nap = { after = 50 },
  weather = { idleSpeed = 1.4, first = 20, every = { 60, 60 }, hops = 2, hopTicks = 6, hopPx = 4 },
  cure = { steps = 4, chance = 30 },
}
local V = { require = function(name)
  if name == "config" then return { PARTNER_FLAVOUR = CFG } end
  error("unexpected require " .. name)
end }
local PF = assert(loadfile("lib/partner_flavour.lua"))(V)

-- weather kinds
eq(PF.weatherKind(3), "rain", "rain") eq(PF.weatherKind(5), "rain", "a thunderstorm is rain")
eq(PF.weatherKind(13), "rain", "a downpour is rain") eq(PF.weatherKind(12), "sun", "drought is sun")
eq(PF.weatherKind(2, true), "sun", "plain sunshine out of doors by day is sun")
eq(PF.weatherKind(2, false), nil, "...not at night / indoors")
eq(PF.weatherKind(4), "snow", "snow") eq(PF.weatherKind(8), "sand", "a sandstorm")
eq(PF.weatherKind(0), nil, "no weather") eq(PF.weatherKind(nil), nil, "unknown weather")

local function run(f, env, n)
  local last, seen = nil, {}
  for _ = 1, n do
    last = f:step(env)
    if last then seen[#seen + 1] = last end
  end
  return last, seen
end
local function has(list) return function(a) return list[a] == true end end

-- an ability with no flavour: nothing
do
  local f = PF.new(CFG)
  local _, seen = run(f, { ability = "OVERGROW", still = true }, 300)
  eq(#seen, 0, "Overgrow: nothing")
  local _, none = run(f, { ability = nil, still = true }, 50)
  eq(#none, 0, "no ability known: nothing")
end

-- Truant: naps after `after` still, in its Sleep pose with z's; up again when you move
do
  local f = PF.new(CFG)
  local last = run(f, { ability = "TRUANT", still = true, has = has({ sleep = true }) }, 49)
  eq(last, nil, "not yet asleep before nap.after")
  last = f:step({ ability = "TRUANT", still = true, has = has({ sleep = true }) })
  check(last and last.anim == "sleep" and last.zzz == "sleep", "Truant: asleep (Sleep pose, z's)")
  eq(f:step({ ability = "TRUANT", still = false }), nil, "the player moves on: awake")
  eq(f:step({ ability = "TRUANT", still = true, has = has({ sleep = true }) }), nil, "...and the wait starts over")
  local g = PF.new(CFG)
  local s = run(g, { ability = "COMATOSE", still = true, has = has({ nap = true }) }, 60)
  check(s and s.anim == "nap", "Comatose: the nap pose when it has no Sleep")
  local h = PF.new(CFG)
  s = run(h, { ability = "TRUANT", still = true }, 60)
  check(s and s.anim == "idle" and s.animSpeed == 0 and s.zzz == true, "no sleeping pose (HGSS): held still, z's")
  local b = PF.new(CFG)
  local _, none = run(b, { ability = "TRUANT", still = true, busy = true }, 200)
  eq(#none, 0, "busy (talking with it, a cutscene): never naps")
end

-- Dancer: the first dance after `after`, `ticks` long, then every `every`
do
  local f = PF.new(CFG)
  local env = { ability = "DANCER", still = true, has = has({ dance = true }) }
  local _, seen = run(f, env, 99)
  eq(#seen, 0, "no dance before dance.after")
  local s = f:step(env)
  check(s and s.anim == "dance", "Dancer: dances (its Dance sheet)")
  local _, during = run(f, env, 39)
  eq(#during, 39, "...for dance.ticks")
  eq(f:step(env), nil, "...then stops")
  local _, between = run(f, env, 199)
  eq(#between, 0, "...until dance.every later")
  check(f:step(env) ~= nil, "...when it dances again")
  -- no Dance art: turns about, hopping
  local g = PF.new(CFG)
  local _, turns = run(g, { ability = "DANCER", still = true }, 140)
  local facings, hopped = {}, false
  check(#turns > 0 and turns[1].anim == nil, "no Dance art: no animation asked for")
  for _, t in ipairs(turns) do if t.facing then facings[t.facing] = true end if (t.dy or 0) < -1 then hopped = true end end
  check(facings.down and facings.left and facings.up and facings.right, "...turns through every facing")
  check(hopped, "...hopping")
  -- moving cuts it short
  local m = PF.new(CFG)
  run(m, env, 110)
  eq(m:step({ ability = "DANCER", still = false }), nil, "moving on ends the dance")
end

-- the double hop on its own
do
  local w = { hopTicks = 10, hops = 2, hopPx = 4 }
  eq(PF.doubleHop(0, w), 0, "double hop: from the ground")
  check(math.abs(PF.doubleHop(5, w) + 4) < 1e-9 and math.abs(PF.doubleHop(15, w) + 4) < 1e-9, "...up twice")
  check(math.abs(PF.doubleHop(10, w)) < 1e-9, "...down in between")
  eq(PF.doubleHop(20, w), nil, "...then over")
end

-- weather: livelier Idle at once in its weather, a double hop after `first`, then every `every`
do
  local f = PF.new(CFG)
  local env = { ability = "SWIFT_SWIM", still = true, weather = "rain" }
  local s = f:step(env)
  check(s and s.idleSpeed == 1.4 and s.dy == 0, "Swift Swim in the rain: a livelier Idle")
  local _, seen = run(f, env, 40)
  local hops, up = 0, false
  for _, t in ipairs(seen) do
    if (t.dy or 0) < -0.5 and not up then hops, up = hops + 1, true elseif (t.dy or 0) >= -0.5 then up = false end
  end
  eq(hops, 2, "...and a double hop")
  eq(f:step({ ability = "SWIFT_SWIM", still = true, weather = "sun" }), nil, "not in another weather")
  eq(PF.new(CFG):step({ ability = "CHLOROPHYLL", still = true, weather = "rain" }), nil, "Chlorophyll: not in rain")
  check(PF.new(CFG):step({ ability = "CHLOROPHYLL", still = true, weather = "sun" }) ~= nil, "...in sun")
  check(PF.new(CFG):step({ ability = "SAND_VEIL", still = true, weather = "sand" }) ~= nil, "Sand Veil in a sandstorm")
  check(PF.new(CFG):step({ ability = "ICE_BODY", still = true, weather = "snow" }) ~= nil, "Ice Body in snow")
  eq(PF.new(CFG):step({ ability = "SWIFT_SWIM", still = false, weather = "rain" }), nil, "walking: nothing")
end

-- a new partner (another ability) starts over
do
  local f = PF.new(CFG)
  run(f, { ability = "TRUANT", still = true }, 60)
  eq(f:step({ ability = "DANCER", still = true }), nil, "another ability: its own wait from the start")
end

-- Natural Cure / Healer: every cure.steps steps with a status, cure.chance %
do
  local f = PF.new(CFG)
  local function steps(ability, status, roll, n)
    local cured = 0
    for _ = 1, n do if f:stepTaken(ability, status, function() return roll end) then cured = cured + 1 end end
    return cured
  end
  eq(steps("NATURAL_CURE", true, 0.1, 4), 1, "Natural Cure: a roll under 30 % on the 4th step cures")
  eq(steps("NATURAL_CURE", true, 0.1, 3), 0, "...not before")
  f.steps = 0
  eq(steps("HEALER", true, 0.5, 8), 0, "Healer: a missed roll cures nothing")
  eq(steps("HEALER", false, 0.1, 8), 0, "no status: nothing")
  eq(steps("OVERGROW", true, 0.1, 8), 0, "another ability: nothing")
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("partner_flavour_unit_test: all passed")
