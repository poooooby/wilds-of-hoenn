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
-- px over the head for a label: two lines of the DS games' taller face need more
PanelMarks.LABEL_ROOM = V.require("engine_patch").isDs and 44 or 36
-- an effect round a body (a hit's burst, a ring on the ground) reaches below its feet: its box
-- stands this much farther down
PanelMarks.UNDER = 12
PanelMarks.LABEL = 128 -- a label's box (HeartGold's own pictures may be wider: lib/engine_hg.lua)

--- Notes mark actor `a` as standing over an owner whose feet are at world (`footX`, `footY`),
--- art `lift` px tall at panel scale 1, drawn there at scale `k`; `width` = the box width (nil =
--- WIDTH). A no-op unless panels are on. Returns `a`.
--- Are panels on (a pipeline asking our actors for their boxes this frame)?
function PanelMarks.on() return HdField.panels() end

--- `room` = px the box reaches over `lift` (nil = ROOM).
function PanelMarks.mark(a, footX, footY, lift, k, body, width, room)
  if type(a) ~= "table" or not HdField.panels() then return a end
  a._pm = HdField.frame
  a._pmX, a._pmY, a._pmLift, a._pmK = footX, footY, tonumber(lift) or 16, tonumber(k) or 1
  a._pmBody, a._pmW, a._pmRoom = body == true, width, room
  return a
end

--- Notes every actor from index `from` on that has its own `draw` (and is not noted yet this
--- frame) as drawn over the body of an owner at (`footX`, `footY`): sprites drawn in code (a
--- bird in the air, a leaping fish, a Lavender ghost), their splashes and sparkles. No-op
--- unless panels are on.
function PanelMarks.markAll(actors, from, footX, footY, lift, k, width, room)
  if not HdField.panels() then return end
  local frame = HdField.frame
  for i = from or 1, #actors do
    local a = actors[i]
    if type(a) == "table" and a.draw and a._pm ~= frame then
      PanelMarks.mark(a, footX, footY, lift, k, true, width, room)
    end
  end
end

--- The box (w, h, scale) and the draw lift (px) for a noted mark. Pure (tested).
function PanelMarks.box(lift, k, body, width, room)
  local w = math.min(math.max(PanelMarks.MAX, PanelMarks.LABEL), width or PanelMarks.WIDTH)
  room = room or PanelMarks.ROOM
  if body then
    return w, math.min(PanelMarks.MAX, math.ceil(lift + room)), k, 0
  end
  return w, math.min(PanelMarks.MAX, math.ceil(lift * k + room)), 1, (k - 1) * lift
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
      w.bw, w.bh, w.bk, w.raise = PanelMarks.box(a._pmLift, a._pmK, a._pmBody, a._pmW, a._pmRoom)
      w.kind, w.i, w.elevation, w.oamPriority = a.kind, a.i, a.elevation, a.oamPriority
      w.x, w.y, w.sortY, w.facing = a._pmX - 8, a._pmY - 16, a.sortY, "down"
      w.rise, w.onRoof = a.rise, a.onRoof -- (HeartGold: a bird in the air, lib/sky_draw.lua)
      actors[i] = w
    end
  end
end

return PanelMarks
