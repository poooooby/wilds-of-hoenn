-- The glint on the ground where a Forager has sniffed something out (and over a Pokemon the
-- partner's Frisk sees holding an item, lib/spawn_manager.lua).
--
-- It appears when the Pokemon perks up and stays until it has dug the find up, so the
-- player sees where it is running to. It is the same gold star for every find -- opening,
-- closing, a spark drifting up beside it -- what it was is only revealed when the Pokemon
-- digs it up. Drawn from the effects' shared pixel art (lib/fx_art.lua); without
-- love.graphics (the standalone tests) it draws nothing.
local V = ...
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")
local ForageSparkle = {}

ForageSparkle.PERIOD = 40 -- ticks per twinkle

local OPEN = { "glint1", "glint2", "glint3", "glint4", "glint5", "glint5", "glint4", "glint3", "glint2", "glint1" }
local MOTE = { "glint1", "glint2", "glint2", "glint1" }

--- The glint `age` ticks after it appeared: its alpha, its star's shape, and the little spark
--- beside it: shape, dx, dy (nil while there is none). It never ends on its own. Pure.
function ForageSparkle.glint(age)
  age = math.max(0, tonumber(age) or 0)
  local phase = (age % ForageSparkle.PERIOD) / ForageSparkle.PERIOD
  local alpha = math.min(1, age / 10)
  local star = OPEN[math.floor(phase * #OPEN) + 1]
  local q = (phase + 0.5) % 1 -- half a twinkle behind the star
  if age < ForageSparkle.PERIOD / 2 or q >= 0.7 then return alpha, star end
  local side = math.floor((age + ForageSparkle.PERIOD / 2) / ForageSparkle.PERIOD) % 2 == 0 and 5 or -5
  return alpha, star, MOTE[math.min(#MOTE, math.floor(q / 0.7 * #MOTE) + 1)], side, -3 - math.floor(q / 0.7 * 8)
end

local function put(g, name, cx, cy, alpha)
  local w, h = PixelShapes.size(name)
  PixelShapes.drawTones(g, name, cx - math.floor(w / 2), cy - math.floor(h / 2), alpha, FxArt.RAMP.GOLD)
end

local function draw(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  local g = love.graphics
  local r, gg, b, al = g.getColor()
  local alpha, star, mote, dx, dy = ForageSparkle.glint(a.age)
  local sx, sy = math.floor(a.x - camX), math.floor(a.y - camY)
  put(g, star, sx, sy, alpha)
  if mote then put(g, mote, sx + dx, sy + dy, alpha) end
  g.setColor(r, gg, b, al)
end

--- The glint as a field actor on the tile whose top-left is (wx, wy).
function ForageSparkle.actor(wx, wy, age, elevation, id)
  return {
    kind = "ow_forage_sparkle",
    elevation = elevation or 3,
    sortY = wy + 2, -- sits on the ground: drawn under a sprite standing on the tile
    x = wx + 8, y = wy + 10, footX = wx + 8, footY = wy + 16,
    i = 90900 + (tonumber(id) or 0),
    age = age, draw = draw,
  }
end

return ForageSparkle
