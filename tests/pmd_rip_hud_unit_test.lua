-- Run: lua tests/pmd_rip_hud_unit_test.lua
-- The rebuild's progress bar (lib/pmd_rip_hud.lua): its label, layout, fill and when it shows.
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

local modules = { engine_patch = { measureText = function(w) return #w * 5 end, drawText = function() return 0 end,
                                   fontLayout = function() return "rs" end } }
local V = {}
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end
local Hud = V.require("pmd_rip_hud")

eq(Hud.text(0), "PMD sprites 0%", "text: 0%")
eq(Hud.text(0.426), "PMD sprites 42%", "text: rounds down (never 100% early)")
eq(Hud.text(0.999), "PMD sprites 99%", "text: 99.9% is 99%")
eq(Hud.text(1), "PMD sprites 100%", "text: 100%")
eq(Hud.text(1.4), "PMD sprites 100%", "text: clamped")

local L = Hud.layout(30)
eq(L.w, Hud.MIN_W, "layout: a short text keeps the least width")
L = Hud.layout(90)
eq(L.w, 90 + Hud.PAD * 2 + 2, "layout: a long text widens the plate")
eq(L.barW, L.w - 2 * L.barX, "layout: the bar spans the inside")
check(L.barY + Hud.BAR_H + Hud.PAD + 1 == L.h, "layout: the bar sits at the bottom, inside the padding")
check(L.textY + Hud.TEXT_H <= L.barY, "layout: the text sits above the bar")

eq(Hud.fillWidth(0, 60), 0, "fill: empty")
eq(Hud.fillWidth(0.5, 60), 30, "fill: half")
eq(Hud.fillWidth(1, 60), 60, "fill: full")
eq(Hud.fillWidth(-1, 60), 0, "fill: clamped low")

local h = Hud.new()
eq(h:shown(nil, false), nil, "shown: nothing before a rebuild")
eq(h:shown(0.3, false), 0.3, "shown: the progress while it runs")
eq(h:shown(nil, true), 1, "shown: 100% once ready ...")
for _ = 2, Hud.LINGER do h:shown(nil, true) end
eq(h:shown(nil, true), nil, "shown: ... for LINGER frames, then gone")
local cached = Hud.new()
eq(cached:shown(nil, true), nil, "shown: a cache ready at boot never shows the bar")

if failures > 0 then
  io.stderr:write(("pmd_rip_hud_unit_test: %d failure(s)\n"):format(failures))
  os.exit(1)
end
print("pmd_rip_hud_unit_test: all passed")
