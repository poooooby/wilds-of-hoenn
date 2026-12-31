-- The hearts over a wild Pokemon that Sweet Scent called over (SpawnManager:sweetScent).
--
-- Three small hearts, one after another, rise from just above the Pokemon's head with a
-- little side to side sway, fading in and out, for as long as it stays lured; the whole
-- effect fades away over its last second. The same pixel heart as the other effects
-- (lib/fx_art.lua), growing as it comes up: a plain field actor, not an image sheet, so
-- gen3-hd-sprites never spends a layer on it. Without love.graphics (the standalone tests)
-- it draws nothing.
local V = ...
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")

local SweetScentHearts = {}

SweetScentHearts.COUNT = 3     -- hearts in the air at once
SweetScentHearts.RISE_TICKS = 72 -- one heart's life (1.2 s at 60 ticks/s)
SweetScentHearts.RISE_PX = 12  -- how far it climbs
SweetScentHearts.SWAY_PX = 2   -- side to side
SweetScentHearts.FADE_OUT = 60 -- the effect's last ticks of the lure: fading away

--- Heart `i` (1..COUNT) `age` ticks into the lure, with `left` ticks of it to go:
--- { dx, dy, alpha } (dy negative = up, from the start point), or nil before it first
--- appears. Pure (tested).
function SweetScentHearts.state(age, i, left)
  age = math.max(0, tonumber(age) or 0)
  local n, life = SweetScentHearts.COUNT, SweetScentHearts.RISE_TICKS
  local t = age - (i - 1) * (life / n) -- staggered starts
  if t < 0 then return nil end
  local p = (t % life) / life -- 0 -> 1 over one rise
  local alpha = math.min(1, p / 0.2) * math.min(1, (1 - p) / 0.3)
  if left ~= nil then alpha = alpha * math.max(0, math.min(1, left / SweetScentHearts.FADE_OUT)) end
  local side = (i % 2 == 0) and -1 or 1
  return {
    dx = side * (2 + (i - 1)) + SweetScentHearts.SWAY_PX * math.sin(p * math.pi * 2),
    dy = -SweetScentHearts.RISE_PX * p,
    alpha = alpha,
  }
end

--- Which heart shows at `p` (0..1) of a rise: small, then whole. Pure.
function SweetScentHearts.shape(p) return p < 0.18 and "heartS" or "heartL" end

local function draw(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  local g = love.graphics
  local r, gg, b, al = g.getColor()
  for i = 1, SweetScentHearts.COUNT do
    local s = SweetScentHearts.state(a.age, i, a.left)
    if s and s.alpha > 0.01 then
      local name = SweetScentHearts.shape(-s.dy / SweetScentHearts.RISE_PX)
      local w, h = PixelShapes.size(name)
      PixelShapes.drawTones(g, name, math.floor(a.x + s.dx - w / 2 - camX), math.floor(a.y + s.dy - h - camY),
        s.alpha, FxArt.RAMP.FAIRY)
    end
  end
  g.setColor(r, gg, b, al)
end

--- The hearts as one field actor over a Pokemon standing on the tile whose top-left is
--- (wx, wy), its head `lift` px above the tile's ground line.
function SweetScentHearts.actor(wx, wy, lift, age, left, elevation, id)
  return {
    kind = "ow_sweet_scent_hearts",
    elevation = elevation or 3,
    sortY = wy + 17, -- in front of the Pokemon it floats over
    x = wx + 8, y = wy + 16 - (lift or 20), footX = wx + 8, footY = wy + 16,
    i = 91200 + (tonumber(id) or 0),
    age = age, left = left, draw = draw,
  }
end

return SweetScentHearts
