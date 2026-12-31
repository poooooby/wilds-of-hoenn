-- Fly Mount in Black / White: the engine only fades from town to town, so the flight itself is
-- staged here (lib/engine_bw.lua plays it round the engine's own Fly). A Pokemon swoops in,
-- the player gets on, it carries them off; it brings them down where they land and leaves.
--
-- A stage is what lib/fly_mount.lua draws on (its drawStage, shared with HeartGold): a `flyer`
-- and the `trainer` it carries, in px of the DS's 256 x 192 screen.
local BwFlight = {}

BwFlight.OUT = 1.9     -- seconds: swooping in, off with the player
BwFlight.IN = 1.7      -- bringing them down, leaving
local MEET, HOLD = 0.75, 0.9 -- (out) it is there / it takes off
local DOWN, LET_GO = 0.95, 1.1 -- (in) it is down / it leaves
local SIDE, TOP = 170, 150   -- how far off the player it starts and ends (off the screen)

local function clamp(v) return math.max(0, math.min(1, v)) end

--- Where it is `t` seconds into the flight "out" or "in", from the player's middle: dx, dy (DS
--- px), its size (1 = as in the field), whether it carries the player. Pure (tested).
function BwFlight.at(way, t)
  if way == "out" then
    if t < MEET then
      local far = 1 - clamp(t / MEET)
      return SIDE * far, -TOP * far * far, 1 + 0.35 * far, false
    end
    local u = clamp((t - HOLD) / (BwFlight.OUT - HOLD))
    local dip = t < HOLD and math.sin((t - MEET) / (HOLD - MEET) * math.pi) * 3 or 0
    return -SIDE * u * u, dip - TOP * u * u * (2 - u), 1 + 0.35 * u, true
  end
  if t < DOWN then
    local far = 1 - clamp(t / DOWN)
    return SIDE * far, -TOP * far * far, 1 + 0.35 * far, true
  end
  local u = clamp((t - LET_GO) / (BwFlight.IN - LET_GO))
  return -SIDE * u * u, -TOP * u * u * (2 - u), 1 + 0.35 * u, false
end

function BwFlight.new() return { flyer = { shown = true }, trainer = { drop = 6 } } end

--- Sets stage `s` for that moment: the player's middle at x, y, `size` = screen px a world px.
function BwFlight.set(s, way, t, x, y, size)
  local dx, dy, grow, carrying = BwFlight.at(way, t)
  local f, r = s.flyer, s.trainer
  f.x, f.y, f.scale = x + dx * math.max(1, size), y + dy * math.max(1, size), size * grow
  r.x, r.y, r.scale, r.shown = f.x, f.y, f.scale, carrying
  s.carrying = carrying
  return s
end

return BwFlight
