-- Run: lua tests/vacancies_unit_test.lua
-- Places waiting for a new wild Pokemon (lib/vacancies.lua): when, where, and when it gives up.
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
math.randomseed(7)

local modules = {}
local V = {}
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local Vacancies, cfg = V.require("vacancies"), V.require("config").RESPAWN
check(cfg.delay[1] > 0 and cfg.delay[1] <= cfg.delay[2] and cfg.delay[2] <= 600, "a new one within ten seconds")
check(cfg.closeDist >= 2 and cfg.closeDist < cfg.minDist, "never on the player's tile or right beside it")
check(cfg.patience < cfg.giveUp, "it comes closer before it gives the patch up")

-- a strip of grass, x = 0 .. n - 1 on row 0
local function strip(n)
  local t = {}
  for x = 0, n - 1 do t[#t + 1] = { x = x, y = 0 } end
  return t
end
local function env(cells, px, over)
  local e = { now = 0, px = px, py = px and 0, spawned = {}, asked = 0 }
  e.full = function() return false end
  e.patch = function() e.asked = e.asked + 1 return cells end
  e.free = function() return true end
  e.spawn = function(c) e.spawned[#e.spawned + 1] = c return true end
  for k, v in pairs(over or {}) do e[k] = v end
  return e
end
-- runs until the place is settled, at most `ticks`; returns the tick
local function run(v, e, ticks)
  for t = 0, ticks do
    e.now = t
    v:settle("land", e)
    if v:count("land") == 0 then return t end
  end
end

do -- it waits, then one comes in its patch, away from the player
  for _ = 1, 50 do
    local v, e = Vacancies.new(), env(strip(12), 3)
    v:add("land", 3, 0, 0)
    eq(v:count("land"), 1, "one place waiting")
    eq(v:count("water"), 0, "...not in the water")
    local t = run(v, e, 5000)
    if not (t and t >= cfg.delay[1] and t <= cfg.delay[2] and #e.spawned == 1
      and math.abs(e.spawned[1].x - 3) >= cfg.minDist) then
      check(false, "a new one after the delay, minDist away (tick " .. tostring(t) .. ")")
    end
  end
  print("ok  a new one comes after the delay, minDist tiles from the player")
end

do -- a small patch with the player in it: closer after a while, never beside them
  local v, e = Vacancies.new(), env(strip(5), 2)
  v:add("land", 2, 0, 0)
  local t = run(v, e, 5000)
  check(t and t >= cfg.delay[1] + cfg.patience, "a small patch: it waits for the player to step away")
  eq(math.abs(e.spawned[1].x - 2), cfg.closeDist, "...then comes closeDist away")
  eq(e.asked, 1, "the patch is read once")
  -- the player walks off: at once
  v, e = Vacancies.new(), env(strip(5), 2)
  v:add("land", 2, 0, 0)
  for now = 0, cfg.delay[2] do e.now = now v:settle("land", e) end
  eq(#e.spawned, 0, "...nothing while they stand there")
  e.px = 40
  for now = cfg.delay[2] + 1, cfg.delay[2] + cfg.retry do e.now = now v:settle("land", e) end
  eq(#e.spawned, 1, "...and one soon after they left")
end

do -- no room at all: let go, so the refill can put it elsewhere
  local v, e = Vacancies.new(), env(strip(2), 0)
  v:add("land", 0, 0, 0)
  local t = run(v, e, 9000)
  check(t and #e.spawned == 0 and t <= cfg.delay[2] + cfg.giveUp, "a patch the player fills is given up")
  v, e = Vacancies.new(), env({}, 0)
  v:add("land", 0, 0, 0)
  t = run(v, e, 9000)
  check(t and t <= cfg.delay[2], "a patch that is gone (out of reach) is given up at once")
end

do -- a Repel keeps it waiting in its own patch, however long
  local on = true
  local v, e = Vacancies.new(), env(strip(12), nil)
  e.spawn = function(c) if on then return false end e.spawned[#e.spawned + 1] = c return true end
  v:add("land", 3, 0, 0)
  eq(run(v, e, cfg.giveUp * 3), nil, "a Repel: the place keeps waiting")
  on = false
  e.now = cfg.giveUp * 3 + cfg.retry
  v:settle("land", e)
  eq(#e.spawned, 1, "...and is filled when it wears off")
end

do -- the map has its number: nothing more comes
  local v, e = Vacancies.new(), env(strip(12), nil, { full = function() return true end })
  v:add("land", 3, 0, 0)
  v:add("water", 3, 0, 0)
  local t = run(v, e, 5000)
  check(t and #e.spawned == 0, "a full map: the place is let go")
  eq(v:count("water"), 1, "the other terrain's places are left alone")
  v:clear()
  eq(v:count("water"), 0, "cleared with the map")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("vacancies_unit_test: all passed")
