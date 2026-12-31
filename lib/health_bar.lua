-- The small health bar floating over a fighter in an overworld skirmish.
--
-- A field actor (same shape as lib/grass_cover.lua's): sorted in front of the sprites,
-- scrolling with the camera, on whole pixels. A dark capsule round three rows -- light, base,
-- shade -- over an empty track. The colour follows the usual thresholds (green, yellow under
-- half, red under a fifth; a red one pulses). It opens from its middle as the fight starts, and
-- what a blow took stays lit for a moment, then drains away after it (`HealthBar.track`).
local HealthBar = {}

local WIDTH = 18

local function rgb(r, g, b) return { r / 255, g / 255, b / 255 } end
local OUTLINE = rgb(24, 26, 38)
local EMPTY = { light = rgb(70, 74, 92), base = rgb(56, 60, 78), dark = rgb(44, 48, 64) }
local GREEN = { light = rgb(160, 255, 150), base = rgb(48, 224, 88), dark = rgb(16, 156, 72) }
local YELLOW = { light = rgb(255, 244, 150), base = rgb(250, 204, 48), dark = rgb(204, 140, 16) }
local RED = { light = rgb(255, 160, 136), base = rgb(244, 80, 56), dark = rgb(176, 40, 48) }
local LOST = { light = rgb(255, 255, 255), base = rgb(255, 236, 214), dark = rgb(240, 204, 184) }

HealthBar.WIDTH = WIDTH
HealthBar.HEIGHT = 5     -- with its outline
HealthBar.ALPHA = 0.95
HealthBar.OPEN = 8       -- ticks it takes to open
HealthBar.HOLD = 14      -- ticks the lost part stays lit ...
HealthBar.DRAIN = 0.02   -- ... then this much of the bar drains away a tick

--- Fill ratio -> the bar's { light, base, dark } colours.
function HealthBar.paletteFor(ratio)
  if ratio <= 0.2 then return RED end
  if ratio <= 0.5 then return YELLOW end
  return GREEN
end

--- Fill ratio -> r, g, b of the middle row.
function HealthBar.colorFor(ratio)
  local c = HealthBar.paletteFor(ratio).base
  return c[1], c[2], c[3]
end

--- Pixels of fill for `ratio` (a living fighter always shows at least 1).
function HealthBar.fillWidth(ratio, alive)
  ratio = math.max(0, math.min(1, tonumber(ratio) or 0))
  local w = math.floor(WIDTH * ratio + 0.5)
  if alive and w < 1 then w = 1 end
  return w
end

--- One tick of a bar's own state `s` ({} at first), over a fighter at `hp` of `maxHp`: its
--- `age`, and `trail` = the share still lit behind the fill. Returns `s`. Pure but for `s`.
function HealthBar.track(s, hp, maxHp)
  local ratio = math.max(0, math.min(1, (tonumber(hp) or 0) / math.max(1, tonumber(maxHp) or 1)))
  s.age = (s.age or -1) + 1
  if not s.trail or ratio >= s.trail then
    s.trail, s.ratio, s.hold = ratio, ratio, 0
    return s
  end
  if ratio ~= s.ratio then s.ratio, s.hold = ratio, HealthBar.HOLD end
  if s.hold > 0 then s.hold = s.hold - 1 else s.trail = math.max(ratio, s.trail - HealthBar.DRAIN) end
  return s
end

-- `a`..`b` of a bar at (x, y): the three rows
local function band(g, x, y, a, b, c, bright, alpha)
  if b <= a then return end
  for row = 0, 2 do
    local col = row == 0 and c.light or row == 1 and c.base or c.dark
    g.setColor(math.min(1, col[1] * bright), math.min(1, col[2] * bright), math.min(1, col[3] * bright), alpha)
    g.rectangle("fill", x + a, y + row, b - a, 1)
  end
end

local function clampTo(v, from, to) return math.max(from, math.min(to, v)) end

local function draw(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  local g = love.graphics
  local x = math.floor(a.x - camX - WIDTH / 2)
  local y = math.floor(a.y - camY)
  local alpha = HealthBar.ALPHA * (a.fade or 1)
  -- opening: from the middle out
  local half = WIDTH / 2
  local open = a.age and math.min(1, (a.age + 1) / HealthBar.OPEN) or 1
  local from = math.floor(half * (1 - open))
  local to = WIDTH - from
  g.setColor(OUTLINE[1], OUTLINE[2], OUTLINE[3], alpha)
  g.rectangle("fill", x + from, y - 1, to - from, 1)
  g.rectangle("fill", x + from, y + 3, to - from, 1)
  g.rectangle("fill", x + from - 1, y, 1, 3)
  g.rectangle("fill", x + to, y, 1, 3)
  local ratio = a.ratio
  local w = HealthBar.fillWidth(ratio, a.hp > 0)
  local lost = math.max(w, HealthBar.fillWidth(a.trail or ratio, false))
  local bright = 1
  if ratio <= 0.2 and a.hp > 0 and a.age then bright = 1 + 0.22 * math.sin(a.age * 0.22) end
  band(g, x, y, clampTo(0, from, to), clampTo(w, from, to), HealthBar.paletteFor(ratio), bright, alpha)
  band(g, x, y, clampTo(w, from, to), clampTo(lost, from, to), LOST, 1, alpha)
  band(g, x, y, clampTo(lost, from, to), clampTo(WIDTH, from, to), EMPTY, 1, alpha)
  g.setColor(1, 1, 1, 1)
end

local pool = {} -- one actor per bar, refilled each frame

--- The bar as a field actor over the tile whose top-left is (wx, wy) in world px; `lift` px
--- above the tile's ground line (the sprite's height). `state` (optional) = HealthBar.track's:
--- the opening, the lost part, the pulse; `fade` = its alpha (1).
function HealthBar.actor(wx, wy, hp, maxHp, lift, elevation, id, state, fade)
  maxHp = tonumber(maxHp) or 1
  if maxHp < 1 then maxHp = 1 end
  hp = tonumber(hp) or 0
  id = tonumber(id) or 0
  local a = pool[id]
  if not a then a = { kind = "ow_health_bar", draw = draw } pool[id] = a end
  a.elevation, a.sortY, a.i = elevation or 3, wy + 80, 90700 + id
  a.x, a.y = wx + 8, wy + 12 - (lift or 16)
  a.footX, a.footY = wx + 8, wy + 16
  a.hp, a.ratio = hp, math.max(0, math.min(1, hp / maxHp))
  a.trail, a.age, a.fade = state and state.trail, state and state.age, fade
  return a
end

return HealthBar
