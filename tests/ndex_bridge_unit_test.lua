-- Run: lua tests/ndex_bridge_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function eq(a, b, msg)
  if a == b then print("ok  " .. msg) return end
  failures = failures + 1
  io.stderr:write(string.format("FAIL: %s (got %s expected %s)\n", msg, tostring(a), tostring(b)))
end

local NATIONAL = { [730] = 666, [1444] = 666, [913] = 849, [1500] = 849, [201] = 201, [25] = 25 }
local Engine = { nationalFor = function(s) return NATIONAL[s] end,
  trainerIds = function() return { otId = 12345, otSecretId = 54321 } end,
  genderOf = function(_, p) return p % 256 < 127 and "F" or "M" end }
local V = { path = "." }
function V.require(name)
  if name == "engine_patch" then return Engine end
  return assert(loadfile("lib/" .. name .. ".lua"))(V)
end
local Bridge, Shiny = V.require("ndex_bridge"), V.require("shiny")
local function with(api) return { find = function(_, id) return id == "national_dex_gen3" and { exports = api } or nil end } end

eq(Bridge.lookOf({}, 730, 5), 730, "no WoobleDex: the species as it is")
eq(Bridge.lookOf(with({}), 730, 5), 730, "an older WoobleDex too")
eq(Bridge.shinyTries(with({})), nil, "...and no tries of ours")
local api = { lookOf = function(s, p) return s == 730 and p == 5 and 1444 or s == 913 and 1500 or s end, shinyTries = function() return 2 end }
eq(Bridge.lookOf(with(api), 730, 5), 1444, "the look its personality gives it")
eq(Bridge.lookOf(with(api), 730, 6), 730, "nothing to change: the same number")
eq(Bridge.lookOf(with(api), 730, nil), 730, "no personality: nothing asked")
eq(Bridge.lookOf(with({ lookOf = function() error("boom") end }), 730, 5), 730, "an error changes nothing")
eq(Bridge.lookOf(with({ lookOf = function() return 9999 end }), 730, 5), 730, "a number the game does not know is not used")
eq(Bridge.lookOf(with(api), 913, 5), 1500, "Toxtricity by its personality's nature")
Engine.isBw, Engine.isDs = true, true
eq(Bridge.lookOf(with(api), 913, 5), 913, "...not in Black / White, where the nature is apart")
eq(Bridge.shinyTries(with(api)), nil, "the DS games make the charm's tries themselves")
Engine.isBw, Engine.isDs = nil, nil
eq(Bridge.shinyTries(with(api)), 2, "Gen 3: the charm's tries")

local calls = 0
local function rng(answer) return function() calls = calls + 1 return answer end end
local enc = { species = 25, personality = 1234567 }
Shiny.charmTries(enc, 2, rng(2))
eq(enc.shiny, nil, "two misses") eq(calls, 2, "...are two tries") eq(enc.personality, 1234567, "...and change nobody")
Shiny.charmTries(enc, 0, rng(1)) eq(enc.shiny, nil, "no charm, no try")
Shiny.charmTries(enc, 2, rng(1))
eq(enc.shiny, true, "a hit is shiny")
local x = Shiny._xor16(Shiny._xor16(12345, 54321), Shiny._xor16(math.floor(enc.personality / 65536), enc.personality % 65536))
eq(x < 8, true, "...by its own personality") eq(enc.personality % 25, 1234567 % 25, "...with its nature")
local unown = { species = 201, personality = 77 }
Shiny.charmTries(unown, 2, rng(1)) eq(unown.personality, 77, "an Unown keeps its letter")

if failures > 0 then io.stderr:write(failures .. " failed\n") os.exit(1) end
print("ndex_bridge_unit_test: all passed")
