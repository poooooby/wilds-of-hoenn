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

check(EnginePatch.inScene({}, 0, 0) and not EnginePatch.inScene({}, 300, 0) and not EnginePatch.inScene({}, 0, -300),
  "only what can be on the screen is drawn")
check(EnginePatch.inScene({ zoom = 0.5 }, 300, 0), "...zoomed out: everything")

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("engine_hg_probe_test: all passed")
