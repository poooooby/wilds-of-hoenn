-- Small shared helpers: the number easing every effect uses and the one cell-key encoding
-- the cell sets and searches use. Pure, no requires.
local Mathx = {}

--- a .. b by t (t is not clamped).
function Mathx.lerp(a, b, t) return a + (b - a) * t end

--- v held to 0..1.
function Mathx.clamp01(v) return v < 0 and 0 or (v > 1 and 1 or v) end

--- Smoothstep of t held to 0..1: starts and ends gently.
function Mathx.smoothstep(t)
  t = tonumber(t) or 0
  if t < 0 then t = 0 elseif t > 1 then t = 1 end
  return t * t * (3 - 2 * t)
end

-- A cell's number key: both coordinates shifted by OFF, so a negative x or y (a cell off
-- the map's top / left edge, a connection's border) never lands on another cell's key.
local OFF = 32768
Mathx.CELL_OFF = OFF

--- The key of cell (x, y).
function Mathx.cellKey(x, y) return (y + OFF) * 65536 + (x + OFF) end

local floor = math.floor
--- The cell (x, y) of a key from cellKey.
function Mathx.cellUnkey(k)
  local yy = floor(k / 65536)
  return k - yy * 65536 - OFF, yy - OFF
end

return Mathx
