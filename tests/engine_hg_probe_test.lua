-- Checks lib/engine_hg.lua (HeartGold / SoulSilver) against the REAL engine: every function it
-- wraps or reads must still be there. Needs no ROM. Run from inside a gen1recomp checkout:
--   luajit mods/wilds_of_hoenn/tests/engine_hg_probe_test.lua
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
  local f = io.open(r .. "lib/engine_hg.lua", "rb")
  if f then f:close() root = r break end
end
local modules = {}
local V = { path = root == "" and "." or root:sub(1, -2) }
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile(root .. "lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local GameVersion = require("src.core.GameVersion")
GameVersion.set("heartgold")
eq(GameVersion.generation(), 4, "HeartGold is generation 4")
local EnginePatch = V.require("engine_patch")
check(EnginePatch.isHg == true, "engine_patch hands over to engine_hg on a DS game")
local ok, missing = EnginePatch.probe()
check(ok, "probe() passes against the real engine")
for _, m in ipairs(missing or {}) do io.stderr:write("  missing: " .. tostring(m) .. "\n") end
eq(EnginePatch.playerCell(), nil, "no game running: no player")
check(EnginePatch.fieldBusy(), "...and the field is busy")

local okI, why = EnginePatch.install({ blocks = function() end }, print)
check(okI, "install() " .. tostring(why))
local Game4 = require("src.core.Game4")
local wrapped = Game4.step
EnginePatch.uninstall()
check(Game4.step ~= wrapped, "uninstall() puts the engine's functions back")

-- the game is left and started again: the engine keeps its modules, the mod is loaded afresh
do
  local own = Game4.step
  local steps = 0
  Game4.step = function() steps = steps + 1 end
  local base = Game4.step
  EnginePatch.install({}, print)
  local first = Game4.step
  modules = {}
  local second = V.require("engine_patch")
  second.install({}, print)
  check(Game4.step ~= first, "a second copy of the mod wraps the engine itself")
  first({})
  eq(steps, 1, "...the first copy's wrap goes straight through")
  second.uninstall()
  check(Game4.step == base and Game4._vividWorldsOff == nil, "...and nothing is left behind")
  EnginePatch.install({}, print)
  local other = function() end
  Game4.step = other
  EnginePatch.uninstall()
  check(Game4.step == other, "another mod's later wrap is left alone")
  Game4.step = own
end
eq(EnginePatch.speciesNumber(16), 16, "a species number stays")
eq(EnginePatch.speciesNumber("NOT_A_POKEMON"), nil, "an unknown name: nothing")
-- what lib/hg_tops.lua's caller reads of the scene
local Scene = require("src.core.game4.Scene")
check(type(Scene.land) == "function" and type(Scene.height) == "function", "Scene.land / Scene.height exist")
check(type(require("src.core.game4.World").renderCell) == "function", "World.renderCell exists")
check(type(require("src.core.ds.ModSettings").row) == "function", "the DS OPTIONS screen lists mod settings (no page of ours)")

-- the tufts engine_hg puts at the feet of one standing off its tile: drawn once, then dropped
do
  local grass = require("src.core.game4.field.Grass").new({}, { tile = function() return 2 end })
  grass.frame = function() return "pose" end
  grass.tiles[1] = { map = 1, x = 4.4, z = 5, kind = 2, occupied = true, wohTuft = true }
  local seen = 0
  for _ = 1, 2 do grass:each(1, 0, function(x) if x == 4.4 then seen = seen + 1 end end) end
  check(seen == 1 and #grass.tiles == 0, "a tuft of ours lasts one frame")
  check(grass:cover(1, { x = 4.4, z = 5, followFrom = { x = 4, z = 5 } }) and #grass.tiles == 0,
    "...and followFrom keeps the shadow off the grass without one of the engine's")
end

check(EnginePatch.inScene({}, 0, 0) and not EnginePatch.inScene({}, 300, 0) and not EnginePatch.inScene({}, 0, -300),
  "only what can be on the screen is drawn")
check(EnginePatch.inScene({ zoom = 0.5 }, 300, 0), "...zoomed out: everything")

-- the optional wraps (Sweet Scent, Fly Mount): the engine still has each
for name, spec in pairs(EnginePatch.OPTIONAL) do
  local okM, m = pcall(require, spec.mod)
  check(okM and type(m) == "table" and type(m[spec.field]) == "function", "optional " .. name .. ": " .. spec.mod .. "." .. spec.field)
end
-- the cartridge's own partner sprites (lib/hg_sheets.lua) and Unown's letters
do
  local Actors = require("src.core.game4.Actors")
  check(type(Actors.follower) == "function" and type(Actors.frame) == "function", "Actors.follower / :frame: the partner sprites")
  check(type(require("src.core.game4.Unown").wild) == "function", "Unown.wild: the letters of the ruins")
end
-- what lib/hg_battles.lua bends into the group battle and the two-on-one
do
  local B = "src.core.game4.battle."
  for path, names in pairs({
    ["MotionView"] = "battler ball effects slide", ["anim.Pictures"] = "scenery",
    ["Portrait"] = "timing lift get", ["Animation"] = "center fallen part throw open side", ["Opening"] = "send",
    ["Printer"] = "start", ["Capture"] = "roll", ["Carry"] = "away", ["Roster"] = "first mon keep hasSpace",
    ["Rules"] = "boost hold message trappedBy mon", ["Stats"] = "count", ["Words"] = "ability",
    ["Encounter"] = "_ready _display _text _line _choose _act _throw _blocked _queueDouble _resolveDoubleTurn _escape "
      .. "_finish _advance _syncActive _spent _catchSpoils _gotcha intro lineup living places mons",
  }) do
    local m = require(B .. path)
    for name in names:gmatch("%S+") do
      if type(m[name]) ~= "function" then check(false, B .. path .. "." .. name .. " is there") end
    end
  end
  check(type(require("src.core.game4.dex.Seen").see) == "function", "the battle pieces are all there")
end

-- every sign our translations are written with is in its font
do
  local Font = require("src.core.game4.Font")
  for _, lang in ipairs({ "ja", "es", "pt", "de" }) do
    local missing = {}
    local function look(v)
      if type(v) == "table" then for _, x in pairs(v) do look(x) end return end
      if type(v) ~= "string" then return end
      for ch in EnginePatch._known(v):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        -- ({ } hold a value's place, | parts an authored line)
        if not Font.knows(ch) and not ch:find("[\n{}|]") then missing[#missing + 1] = ch end
      end
    end
    look(V.require("lang/" .. lang))
    eq(table.concat(missing, " "), "", lang .. ": every sign is in the DS font")
  end
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("engine_hg_probe_test: all passed")
