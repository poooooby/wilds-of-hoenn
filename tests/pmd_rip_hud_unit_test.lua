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

-- The whole label is drawn: the canvas it is baked into keeps every row the game's font fills
-- (`ink`: the rows of its 16 px cell with something in them, measured in the games), and the
-- canvas lies inside the plate, above the bar.
local FACES = {
  { name = "Ruby / Sapphire", layout = "rs", ink = { 8, 15 } },
  { name = "Emerald / FireRed / LeafGreen", layout = "frlg", ink = { 4, 12 } },
  { name = "HeartGold / SoulSilver", layout = "hg", ds = true, ink = { 2, 13 } },
  { name = "Black / White", layout = "bw", ds = true, ink = { 0, 13 } },
}
for _, face in ipairs(FACES) do
  local pens, canvases, draws, rects = {}, {}, {}, {}
  modules = { engine_patch = { isDs = face.ds, measureText = function(w) return #w * 5 end,
                               drawText = function(_, _, y) pens[#pens + 1] = y return 0 end,
                               fontLayout = function() return face.layout end } }
  local nop = function() end
  _G.love = { graphics = setmetatable({
    newCanvas = function(w, height)
      local c = { w = w, h = height, setFilter = nop, release = nop }
      canvases[#canvases + 1] = c
      return c
    end,
    draw = function(c, x, y) draws[#draws + 1] = { c = c, x = x, y = y } end,
    rectangle = function(_, x, y, w, height) rects[#rects + 1] = { x = x, y = y, w = w, h = height } end,
  }, { __index = function() return nop end }) }
  local FaceHud = V.require("pmd_rip_hud")
  FaceHud.new():draw({ scale = 1, gameX = 0, gameY = 0, gameWidth = 256, gameHeight = 192 }, 0.42)
  _G.love = nil
  eq(#canvases, 1, face.name .. ": the label is baked once")
  eq(#draws, 1, face.name .. ": ... and drawn")
  local cut = 0
  for _, y in ipairs(pens) do
    cut = math.max(cut, -(y + face.ink[1]), y + face.ink[2] - (canvases[1].h - 1))
  end
  check(#pens == 3 and cut <= 0, face.name .. ": no row of the letters is cut off (" .. cut .. " cut)")
  local plate, at = rects[2], draws[1]
  local layout = FaceHud.layout(#"PMDsprites100%" * 5 + 6)
  check(at.y >= plate.y and at.y + at.c.h <= FaceHud.MARGIN + layout.barY, face.name .. ": the text lies between the plate's top and the bar")
  eq(rects[1].h, layout.h, face.name .. ": the plate is as tall as its layout")
end

if failures > 0 then
  io.stderr:write(("pmd_rip_hud_unit_test: %d failure(s)\n"):format(failures))
  os.exit(1)
end
print("pmd_rip_hud_unit_test: all passed")
