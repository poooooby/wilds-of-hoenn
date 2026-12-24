-- Run: lua tests/panel_marks_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

local modules = {}
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V)
  return modules[name]
end
local HdField = V.require("hd_field")
local PanelMarks = V.require("panel_marks")

-- the box: over the body it takes the owner's scale; over the head it keeps its size and is
-- lifted by what the scale adds to the head
do
  local w, h, k, raise = PanelMarks.box(30, 0.8, true)
  check(w == PanelMarks.WIDTH and h == 30 + PanelMarks.ROOM and k == 0.8 and raise == 0,
    "a body mark: the owner's height + room, at the owner's scale, not lifted")
  w, h, k, raise = PanelMarks.box(30, 1.5, false, 96)
  check(w == 96 and h == math.ceil(45 + PanelMarks.ROOM) and k == 1 and raise == 15,
    "a head mark: its height as drawn + room, scale 1, lifted by the head's growth")
  w, h = PanelMarks.box(200, 1, false, 500)
  check(w == PanelMarks.MAX and h == PanelMarks.MAX, "...never past the pipeline's largest box")
end

-- no panels: marks and the list are left alone
local function mark(kind)
  local m = { kind = kind, x = 100, y = 50, sortY = 81, elevation = 3, i = 5 }
  m.draw = function(self, camX, camY) self.drawnAt = { camX, camY } end
  return m
end
do
  local m = mark("ow_wild_emote")
  local list = { m }
  check(PanelMarks.mark(m, 108, 96, 30, 1.2) == m and m._pm == nil, "no panels: not noted")
  PanelMarks.convert(list)
  check(list[1] == m, "...nor handed over")
end

-- panels: a noted mark is handed over as a box on its owner's feet, drawn through its own draw
HdField.cards = true
HdField.notePanelAsk()
do
  local emote, sparkle, other = mark("ow_wild_emote"), mark("ow_shiny_sparkle"), mark("ow_spawn_rustle")
  PanelMarks.mark(emote, 108, 96, 30, 1.2)
  PanelMarks.mark(sparkle, 108, 96, 30, 1.2, true)
  local list = { other, emote, sparkle }
  PanelMarks.convert(list)
  check(list[1] == other, "an unnoted actor (a ground effect) stays")
  local w = list[2]
  check(w ~= emote and w.renderer and w.draw == nil, "a noted mark: a renderer, no draw of its own")
  check(w.x == 100 and w.y == 80, "...standing on the owner's feet (x + 8, y + 16 = the feet)")
  eq(w.sortY, 81, "...sorted where the mark was")
  local bw, bh, k = w.renderer:drawSize("down")
  check(bw == PanelMarks.WIDTH and bh == math.ceil(36 + PanelMarks.ROOM) and k == 1, "...a head mark's box")
  w.renderer:draw(w.x, w.y, 7, 9, "down", 0, false)
  check(emote.drawnAt and emote.drawnAt[1] == 7 and math.abs(emote.drawnAt[2] - 15) < 1e-9,
    "...drawn by its own draw, lifted by the head's growth (30 x 0.2)")
  local _, _, ks = list[3].renderer:drawSize("down")
  eq(ks, 1.2, "a body mark: the owner's scale")
  -- next frame: the same pooled actor, not noted again -> left as it is
  HdField.frame = HdField.frame + 1
  HdField.notePanelAsk()
  local again = { emote }
  PanelMarks.convert(again)
  check(again[1] == emote, "a mark noted on an earlier frame only: not handed over")
  PanelMarks.mark(emote, 108, 96, 30, 1.2)
  PanelMarks.convert(again)
  check(again[1] == w, "...noted again: the same stand-in, reused")
end
-- markAll: every drawn-in-code actor from an index on, over its owner's body; a noted one or a
-- renderer actor (the pipeline stands it up itself) left alone; `room` sizes the box
do
  HdField.frame = HdField.frame + 1
  HdField.notePanelAsk()
  check(PanelMarks.on(), "on() while panels are")
  local before, noted, sprite, splash = mark("x"), mark("ow_wild_emote"), mark("ow_water_life"), mark("ow_water_droplets")
  local wild = { kind = "wild_mon", renderer = {} }
  PanelMarks.mark(noted, 1, 2, 10, 1)
  local list = { before, noted, sprite, wild, splash }
  PanelMarks.markAll(list, 2, 40, 64, 50, 1.5, 80, 8)
  check(before._pm == nil, "markAll: before the index, untouched")
  check(noted._pmX == 1 and not noted._pmBody, "...a mark already noted keeps its owner")
  check(sprite._pm == HdField.frame and sprite._pmBody and sprite._pmX == 40 and sprite._pmY == 64, "...a sprite drawn in code: a body mark on the feet")
  check(wild._pm == nil, "...a renderer actor: left to the pipeline")
  check(splash._pmW == 80 and splash._pmRoom == 8, "...width and room passed on")
  local _, h = PanelMarks.box(50, 1.5, true, 80, 8)
  eq(h, 58, "box: the room asked for")
end
HdField.cards = false
HdField.resetPanels()
check(not PanelMarks.on(), "on() false without panels")

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("panel_marks_unit_test: all passed")
