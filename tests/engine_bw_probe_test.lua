-- Checks lib/engine_bw.lua (Black / White) against the REAL engine: every function it wraps
-- or reads must still be there. Needs no ROM. Run from inside a gen1recomp checkout:
--   luajit mods/wilds_of_hoenn/tests/engine_bw_probe_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end
local root
for _, r in ipairs({ "", "mods/wilds_of_hoenn/" }) do
  local f = io.open(r .. "lib/engine_bw.lua", "rb")
  if f then f:close() root = r break end
end
local modules = {}
local V = { path = root == "" and "." or root:sub(1, -2) }
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile(root .. "lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local GameVersion = require("src.core.GameVersion")
for _, version in ipairs({ "white", "black" }) do
  GameVersion.set(version)
  eq(GameVersion.generation(), 5, version .. " is generation 5")
end
local EnginePatch = V.require("engine_patch")
check(EnginePatch.isBw == true and EnginePatch.isDs == true, "engine_patch hands over to engine_bw")
eq(EnginePatch.layoutName(), "bw", "its layout")
local ok, missing = EnginePatch.probe()
check(ok, "probe() passes against the real engine")
for _, m in ipairs(missing or {}) do io.stderr:write("  missing: " .. tostring(m) .. "\n") end
for name, spec in pairs(EnginePatch.OPTIONAL) do
  local okM, m = pcall(require, spec.mod)
  check(okM and type(m) == "table" and type(m[spec.field]) == "function", "optional " .. name .. ": " .. spec.mod .. "." .. spec.field)
end
check(type(require("src.core.game5.field.Forest").height) == "function", "the scene's own ground height is there")
-- the group battle and the bird-and-catch double (lib/bw_battles.lua), and the roofs birds sit on
do
  local B = "src.core.game5.battle."
  for _, w in ipairs({ { B .. "Art", "background" }, { B .. "Art", "shadow" }, { B .. "Art", "sprite" },
      { B .. "Rules", "enter" }, { B .. "Formation", "configure" }, { B .. "Camera", "project" },
      { B .. "Motion", "camera" }, { B .. "Motion", "sink" } }) do
    check(type(require(w[1])[w[2]]) == "function", w[1] .. "." .. w[2] .. " is there")
  end
  local Battle = require("src.core.game5.Battle")
  for _, n in ipairs({ "msg", "useItem", "choose", "say", "label" }) do
    check(type(Battle[n]) == "function", "Battle:" .. n .. " is there")
  end
  do -- (field/Scene.lua needs a window to load)
    local f = io.open("src/core/game5/field/Scene.lua", "rb")
    local text = f and f:read("*a") or ""
    if f then f:close() end
    check(text:find("function Scene:block(index", 1, true) ~= nil, "the field scene's own land and buildings")
  end
  local Camera = require(B .. "Camera")
  local rest = Camera.project(Camera.action)
  check(rest and rest.foeW and rest.right and rest.back, "the battle camera's resting view")
  local Bw = V.require("bw_battles")
  local x, y, z = Bw.place({ 0, 0 }, rest)
  local sx, sy, unit = rest.at(x, y, z)
  check(math.abs(unit - rest.foeW) < 1e-6 * unit + 1e-6, "a member with no offset stands where the leader does")
  local lx, ly = rest.at(Bw.place({ -20, -10 }, rest))
  check(lx < sx and ly < sy, "...one to the left and behind is seen left of it and farther up")
  local r1, r2 = rest.at(Bw.place({ 32, 0 }, rest)), rest.at(Bw.place({ 56, 0 }, rest))
  check(r2 > r1 and r2 - r1 < 12, "...and the right-hand ones close up at the edge of the screen")
  check(Bw.dusk(0) == 0.25 and Bw.dusk(60) == 1, "dark as they come in, lit when they are there")
end
check(EnginePatch.isWaterType(493, 10) and not EnginePatch.isWaterType(493, 9) and not EnginePatch.isWaterType(493),
  "Arceus is a Water type with its Splash Plate")
eq(EnginePatch.playerCell(), nil, "no game running: no player")
check(EnginePatch.fieldBusy(), "...and the field is busy")
eq(EnginePatch.partyChosen({ native = { pid = 1, id = 1 } }), nil, "...and nobody to choose")

-- the same names as the other engines' files: nothing the rest of the mod calls is missing
do
  local function names(file)
    local out, f = {}, assert(io.open(root .. "lib/" .. file, "rb"))
    local text = f:read("*a")
    f:close()
    for n in text:gmatch("function EnginePatch%.([%w_]+)") do out[n] = true end
    for n in text:gmatch("\nEnginePatch%.([%w_]+) *=") do out[n] = true end
    return out
  end
  -- left out on purpose: features Black / White do without (their callers ask first)
  local without = {
    partnerPicture = true, -- (only HeartGold / SoulSilver have partner sprites of their own)
    sceneRunning = true, -- (there the partner stays out in a scene; here leadingNpc calls it in)
  }
  local hg, bw = names("engine_hg.lua"), names("engine_bw.lua")
  local gone = {}
  for n in pairs(hg) do if not (bw[n] or without[n] or n:sub(1, 1) == "_") then gone[#gone + 1] = n end end
  table.sort(gone)
  eq(table.concat(gone, " "), "", "everything engine_hg offers is here too, or left out on purpose")
end

-- what the partner on rails and the staged Fly ask of the engine
do
  local G5 = "src.core.game5."
  for path, list in pairs({ ["field.RailCamera"] = "uses offset", ["field.Rails"] = "world step", ["field.League"] = "world",
      ["field.Moves"] = "use", Services = "fly canUse user destinations", Scenes = "cover reveal timed active",
      Field = "playerPoint step" }) do
    local m = require(G5 .. path)
    for n in list:gmatch("%S+") do check(type(m[n]) == "function", path .. "." .. n) end
  end
  check(require(G5 .. "Scenes").active("waterfall"), "a timed scene over the field")
end

-- the roaming pair: what the mod reads of the engine's own list
do
  local Roamers = require("src.core.game5.field.Roamers")
  for _, n in ipairs({ "encounter", "met", "start", "finished" }) do check(type(Roamers[n]) == "function", "Roamers." .. n) end
  local f = assert(io.open("src/core/game5/field/Roamers.lua", "rb"))
  local theirs = f:read("*a"):match("local routes=(%b{})")
  f:close()
  f = assert(io.open(root .. "lib/engine_bw.lua", "rb"))
  local ours = f:read("*a"):match("STORM_ROUTES = (%b{})")
  f:close()
  eq((ours or ""):gsub("%s", ""), (theirs or "-"):gsub("%s", ""), "the storm's routes are the engine's")
  eq(EnginePatch.roamerNow(641), nil, "no game: no roamer")
end

local okI, why = EnginePatch.install({ blocks = function() end }, print)
check(okI, "install() " .. tostring(why))
local Game5 = require("src.core.Game5")
local wrapped = Game5.step
EnginePatch.uninstall()
check(Game5.step ~= wrapped, "uninstall() puts the engine's functions back")

-- the game is left and started again: the engine keeps its modules, the mod is loaded afresh
do
  local own = Game5.step
  local steps = 0
  Game5.step = function() steps = steps + 1 end
  local base = Game5.step
  EnginePatch.install({}, print)
  local first = Game5.step
  modules = {}
  local second = V.require("engine_patch")
  second.install({}, print)
  check(Game5.step ~= first, "a second copy of the mod wraps the engine itself")
  first({})
  eq(steps, 1, "...the first copy's wrap goes straight through")
  second.uninstall()
  check(Game5.step == base and Game5._vividWorldsOff == nil, "...and nothing is left behind")
  Game5.step = own
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("engine_bw_probe_test: all passed")
