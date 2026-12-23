-- Marks over a Pokemon (the shiny sparkle, "!" / "?" bubbles, z's, labels, hearts ...) where a
-- 3D pipeline stands each actor up as a panel of its own (Papermon: lib/hd_field.lua panels).
-- It packs an actor that has its own `draw` into a 16 px strip standing on the ground at the
-- actor's sortY, so a mark over a head showed at the feet, cut to a tile. Each such mark is
-- noted with its owner (`mark`: the owner's feet, its art's height as drawn there and the
-- scale the pipeline stands the owner's art up at) and `convert` (end of the collect hook)
-- hands it over the way our Pokemon go: a box standing on the owner's feet (renderer:drawSize
-- -> w, h, scale) drawn through the mark's own draw, so it stands where it is over the body.
--   body = true: the box takes the owner's scale (a sparkle over the body grows with it);
--   else a mark over the head keeps its size and is lifted by what the scale adds to the head.
local V = ...
local HdField = V.require("hd_field")

local PanelMarks = {}

PanelMarks.ROOM = 28  -- px above the head a mark may reach (a bubble, a two-line label)
PanelMarks.WIDTH = 64 -- the box's width unless the mark says (a label is wider)
PanelMarks.MAX = 128  -- Papermon's largest box

--- Notes mark actor `a` as standing over an owner whose feet are at world (`footX`, `footY`),
--- art `lift` px tall at panel scale 1, drawn there at scale `k`; `width` = the box width (nil =
--- WIDTH). A no-op unless panels are on. Returns `a`.
function PanelMarks.mark(a, footX, footY, lift, k, body, width)
  if type(a) ~= "table" or not HdField.panels() then return a end
  a._pm = HdField.frame
  a._pmX, a._pmY, a._pmLift, a._pmK = footX, footY, tonumber(lift) or 16, tonumber(k) or 1
  a._pmBody, a._pmW = body == true, width
  return a
end

--- The box (w, h, scale) and the draw lift (px) for a noted mark. Pure (tested).
function PanelMarks.box(lift, k, body, width)
  local w = math.min(PanelMarks.MAX, width or PanelMarks.WIDTH)
  if body then
    return w, math.min(PanelMarks.MAX, math.ceil(lift + PanelMarks.ROOM)), k, 0
  end
  return w, math.min(PanelMarks.MAX, math.ceil(lift * k + PanelMarks.ROOM)), 1, (k - 1) * lift
end

local function wrapOf(a)
  local w = a._pmWrap
  if w then return w end
  local proxy = {}
  w = { renderer = proxy, mark = a }
  proxy.drawSize = function()
    return w.bw, w.bh, w.bk
  end
  proxy.draw = function(_, _, _, camX, camY)
    local m = w.mark
    if m and m.draw then return m.draw(m, camX, camY + w.raise) end
  end
  a._pmWrap = w
  return w
end

--- Hands every mark noted this frame over as a panel of its own (in `actors`, in place).
function PanelMarks.convert(actors)
  if not HdField.panels() then return end
  local frame = HdField.frame
  for i = 1, #actors do
    local a = actors[i]
    if type(a) == "table" and a._pm == frame and a.draw then
      local w = wrapOf(a)
      w.mark = a
      w.bw, w.bh, w.bk, w.raise = PanelMarks.box(a._pmLift, a._pmK, a._pmBody, a._pmW)
      w.kind, w.i, w.elevation, w.oamPriority = a.kind, a.i, a.elevation, a.oamPriority
      w.x, w.y, w.sortY, w.facing = a._pmX - 8, a._pmY - 16, a.sortY, "down"
      actors[i] = w
    end
  end
end

return PanelMarks
