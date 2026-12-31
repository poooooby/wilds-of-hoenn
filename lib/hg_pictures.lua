-- Our actors as pictures HeartGold's 3D scene can stand up (lib/engine_hg.lua).
--
-- The DS field draws every character as one upright picture. Each of our actors is drawn into
-- a small canvas with its feet at a known row, and handed to the scene as a cast entry.
local V = ...
local HgPictures = {}
HgPictures.__index = HgPictures

local MIN_W, MAX_W, MIN_H, MAX_H = 48, 224, 48, 128
HgPictures.BELOW = 8         -- rows kept under the feet, for art that hangs lower
HgPictures.MARK_SPRITE = 396 -- a field sprite with neither shadow nor reflection
HgPictures.MON_SPRITE = 1    -- any ordinary one: the scene gives it a shadow

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- The picture's size in pixels (even, so its middle is a whole pixel) and its scale.
function HgPictures.box(renderer, facing)
  local w, h, k = MIN_W, MIN_H, 1
  if renderer and renderer.drawSize then
    local ok, rw, rh, rk = pcall(renderer.drawSize, renderer, facing)
    if ok then w, h, k = tonumber(rw) or w, tonumber(rh) or h, tonumber(rk) or 1 end
  end
  w = clamp(math.ceil(w), MIN_W, MAX_W)
  h = clamp(math.ceil(h), MIN_H, MAX_H)
  return w + w % 2, h, clamp(k, 0.25, 4)
end

-- Drawing into an empty canvas leaves soft pixels already multiplied by their alpha; the
-- scene multiplies again, which would put a dark rim round them.
local STRAIGHT = [[
vec4 effect(vec4 color, Image tex, vec2 tc, vec2 sc) {
  vec4 p = Texel(tex, tc);
  if (p.a > 0.0) p.rgb /= p.a;
  return p;
}]]

function HgPictures.new()
  return setmetatable({ pool = {}, scratch = {}, used = 0 }, HgPictures)
end

function HgPictures:begin() self.used = 0 end

local function canvas(w, h)
  local c = love.graphics.newCanvas(w, h, { dpiscale = 1 })
  c:setFilter("nearest", "nearest")
  return c
end

-- One slot a picture: its canvas is only remade when the size changes.
function HgPictures:_slot(w, h)
  self.used = self.used + 1
  local s = self.pool[self.used]
  if not s then
    s = { pose = {} }
    self.pool[self.used] = s
  end
  if s.w ~= w or s.h ~= h then
    if s.canvas then s.canvas:release() end
    s.canvas, s.w, s.h = canvas(w, h), w, h
  end
  return s
end

--- Where the scene must put the feet: it lowers a picture by what hangs under them in the
--- world's own units, which the camera (looking down: `view`.sin / .cos) and the picture's
--- scale do not share. `near` = world px the picture stands closer to the camera than its
--- place, raised to be seen in the same spot. Pure (tested).
function HgPictures.feetOf(height, k, view, near)
  local cos, sin = view and view.cos or 1, view and view.sin or 0
  if cos < 0.2 then cos, sin = 1, 0 end
  return height + ((near or 0) * sin - HgPictures.BELOW * k) / cos
end

--- How many tufts of grass (16 px each) stand in front of the feet of art `w` px
--- wide (never more than two: past that it is wings, not feet). Pure (tested).
function HgPictures.tufts(w)
  return math.max(1, math.min(2, math.ceil(((tonumber(w) or 16) - 16) / 16)))
end

HgPictures.NEAR = 14     -- enough that what hangs under the feet is not under the ground
HgPictures.NEAR_TOP = 64 -- over the trees and hills in front too

--- How much closer to the camera an actor's picture stands: the scene hides whatever part
--- of a picture is under the ground or behind the land. One on dry land stays in its place
--- (the grass covers its feet); swimmers and marks come forward, and what the other games
--- draw over the map's top layer (labels, birds in the air) furthest. Pure (tested).
function HgPictures.near(a)
  if a.onRoof then return HgPictures.NEAR end -- (on a perch: a taller house in front does hide it)
  if a.oamPriority == 1 or (a.kind and tostring(a.kind):find("sky", 1, true)) then return HgPictures.NEAR_TOP end
  if a.kind == "wild_mon" or a.kind == "follower" then
    local r = a.renderer
    local wet = r and (r.swimming or (r.presentation and r.presentation ~= "land"))
    return wet and HgPictures.NEAR or 0
  end
  return HgPictures.NEAR
end

--- How much farther than the point the camera looks at a spot is (1 = there; its pictures
--- are drawn 1/this the size). Pure (tested). `view` = Scene.view; x, z = world px; `rise` =
--- how far above the ground its foot is put.
function HgPictures.depth(view, x, z, rise)
  if not (view and view.inv and view.sin and view.cos and view.x and view.z) then return 1 end
  local dx, dz = x - view.x, z - view.z
  dz = dx * -(view.rz or 0) + dz * (view.rx or 1) + 6.5 -- (the scene's own nudge to people)
  local dy = (view.ground or view.y or 0) - (view.y or 0) + (rise or 0)
  local q = 1 - view.inv * (dz * view.cos + dy * view.sin)
  return q > 0.25 and q < 4 and q or 1
end

--- The spot `by` world px closer to the camera that is seen in the very same place as the
--- point x, z on the ground, y above it (all world px): its x, z, y and how much smaller a
--- picture must be there to look the same. Nil without a camera. Pure (tested).
function HgPictures.toward(view, x, z, y, by)
  if not (view and view.inv and view.sin and view.cos and view.x and view.y and view.z) then return nil end
  local s, c, rx, rz = view.sin, view.cos, view.rx or 1, view.rz or 0
  local dx, dz, up = x - view.x, z - view.z, y - view.y
  local side, along = dx * rx + dz * rz, -dx * rz + dz * rx
  local down, depth = along * s - up * c, up * s + along * c
  local q = 1 - depth * view.inv
  if q < 0.2 then return nil end
  local near = math.max(0.25 * q, q - by * view.inv)
  local k = near / q
  side, down, depth = side * k, down * k, (1 - near) / view.inv
  along, up = down * s + depth * c, depth * s - down * c
  return view.x + side * rx - along * rz, view.z + side * rz + along * rx, view.y + up, k, near
end

--- Where the point x, z on the ground, y above it (world px) is seen on the DS's 256 x 192
--- screen. Nil without a camera, or behind it. Pure (tested).
function HgPictures.screen(view, x, z, y)
  if not (view and view.inv and view.sin and view.cos and view.x and view.y and view.z) then return nil end
  local s, c, rx, rz = view.sin, view.cos, view.rx or 1, view.rz or 0
  local dx, dz, up = x - view.x, z - view.z, y - view.y
  local side, along = dx * rx + dz * rz, -dx * rz + dz * rx
  local q = 1 - (up * s + along * c) * view.inv
  if q < 0.2 then return nil end
  local k = (view.scale or 2) / 2 / q
  return 128 + side * k, 96 + (along * s - up * c) * k
end

--- Draws one actor; `view` = the camera (Scene.view). Returns the scene's pose, scale and how
--- much closer it stands (see near), or nil when it could not be drawn. The scene picks single pixels, so anything not shown at
--- its own size loses some: a mark at size 1 is scaled back up for its distance (a label's
--- thin strokes stay whole), a resized picture is drawn twice as big and shown at half (its
--- share of a canvas pixel is the 4th answer). `plain`: a scene with pixels enough to need none
--- of the first.
function HgPictures:draw(a, view, plain)
  local g = love.graphics
  local w, artH, k = HgPictures.box(a.renderer, a.facing)
  local d = k == 1 and 1 or 2
  local worldW, worldH = w, artH + HgPictures.BELOW
  local h = worldH * d
  w = w * d
  local key = w * 1000 + h
  local scratch = self.scratch[key]
  if not scratch then
    scratch = canvas(w, h)
    self.scratch[key] = scratch
  end
  if self.shader == nil then
    local ok, sh = pcall(g.newShader, STRAIGHT)
    self.shader = ok and sh or false
  end
  local slot = self:_slot(w, h)
  local camX, camY = a.x - (worldW / 2 - 8), a.y - (artH - 16)
  g.push("all")
  g.reset()
  g.setCanvas(scratch)
  g.clear(0, 0, 0, 0)
  g.scale(d, d)
  local ok, err
  if a.renderer then
    ok, err = pcall(a.renderer.draw, a.renderer, a.x, a.y, camX, camY, a.facing, a.walkPhase or 0, false)
  else
    ok, err = pcall(a.draw, a, camX, camY)
  end
  -- (an actor that failed may have left its own transform or canvas behind)
  g.reset()
  g.setCanvas(slot.canvas)
  g.clear(0, 0, 0, 0)
  g.setBlendMode("replace", "premultiplied")
  if self.shader then g.setShader(self.shader) end
  g.draw(scratch, 0, 0)
  g.pop()
  if not ok then return nil, err end
  local near = HgPictures.near(a)
  if k == 1 and not plain and a.kind ~= "wild_mon" and a.kind ~= "follower" then
    k = HgPictures.depth(view, a.x + 8, a.y + 8 + near, HgPictures.feetOf(0, 1, view, near))
  end
  local pose = slot.pose
  pose.image, pose.width, pose.height, pose.feet = slot.canvas, w, h, HgPictures.feetOf(h, k, view, near)
  return pose, k / d, near, d
end

return HgPictures
