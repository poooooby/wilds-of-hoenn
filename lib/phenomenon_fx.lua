-- How a phenomenon looks (lib/phenomena.lua): drawn on its tile from the engine's own grass
-- rustle and code-drawn pixels, nothing baked.
--   grass  -- the tile's rustle (EnginePatch.grassRustle: long grass's sequence or the
--             tall_grass frames), played over and over with a short rest, over the tile's
--             own tuft (EnginePatch.grassCover) shaking 1 px each way; leaves thrown out
--   dust   -- pale puffs of dust welling up and spreading, one after another
--   water  -- thin rings spreading on the water (and the engine's own ripple on pond water,
--             started by lib/phenomena.lua)
--   shadow -- a bird's dark shape, wings beating, slowly turning on the spot
-- The part functions are pure (tested); actors are kept (one per kind) and refilled each
-- frame, drawn by one shared function per kind reading the actor's fields.
local V = ...
local Config = V.require("config")
local SpawnFx = V.require("spawn_fx")

local PhenomenonFx = {}

local function look() return Config.PHENOMENA.look end

--- One rustle and its rest, in ticks (the leaves are thrown at its start).
function PhenomenonFx.grassPeriod(frames)
  local n = 0
  for _, f in ipairs(type(frames) == "table" and frames or {}) do n = n + (f[2] or 1) end
  return n + look().grassRest
end

--- The rustle frame to show `t` ticks in, and the 1 px shake (-1 / 1): the rustle plays
--- through, rests `grassRest` ticks, again. nil frame while it rests.
function PhenomenonFx.grassFrame(frames, t)
  if type(frames) ~= "table" or #frames == 0 then return nil, 0 end
  local L = look()
  local n = 0
  for _, f in ipairs(frames) do n = n + (f[2] or 1) end
  local phase = t % (n + L.grassRest)
  local frame = SpawnFx.rustleFrame(frames, phase)
  if not frame then return nil, 0 end
  local shake = (math.floor(phase / L.grassJitter) % 2 == 0) and 1 or -1
  return frame, shake
end

-- the k-th entry of buffer `out`, reused
local function slot(out, k)
  local p = out[k]
  if not p then p = {} out[k] = p end
  return p
end

--- The dust `t` ticks in: { {dx, dy, alpha, radius}, ... } about the tile's foot point, and
--- how many. A puff every `dustEvery` ticks, each of `dustParts` soft balls welling up and out
--- for `dustLife` ticks, growing. `seed` varies them. `out` is filled (entries reused).
function PhenomenonFx.dustParts(t, seed, out)
  out = out or {}
  local L = look()
  local n = 0
  seed = math.floor(tonumber(seed) or 0)
  local puffs = math.ceil(L.dustLife / L.dustEvery)
  local newest = math.floor(t / L.dustEvery)
  for k = 0, puffs - 1 do
    local puff = newest - k
    local age = t - puff * L.dustEvery
    if puff >= 0 and age >= 0 and age < L.dustLife then
      local p01 = age / L.dustLife
      local out01 = 1 - (1 - p01) * (1 - p01) -- fast, then slowing
      for i = 1, L.dustParts do
        local h = (seed * 31 + puff * 17 + i * 13) % 97
        local side = ((i - 1) / math.max(1, L.dustParts - 1)) * 2 - 1 -- -1 .. 1 across
        local dx = side * (5 + h % 4) * out01
        local dy = -(2 + (h % 5)) * out01 - (1 - math.abs(side)) * 4 * out01
        n = n + 1
        local q = slot(out, n)
        q[1], q[2] = dx, dy
        q[3] = (p01 < 0.12 and p01 / 0.12 or 1) * (1 - p01) * L.dustAlpha
        q[4] = L.dustR[1] + (L.dustR[2] - L.dustR[1]) * out01 + (h % 3) * 0.5
      end
    end
  end
  return out, n
end

--- Leaves thrown out of shaking grass `t` ticks in: { {dx, dy, alpha, light}, ... } about
--- the tile's middle and how many. A handful each time the rustle starts (`period` ticks
--- apart), flying up and out and falling back, fading.
function PhenomenonFx.leafParts(t, seed, period, out)
  out = out or {}
  local L = look()
  local n = 0
  if not period or period <= 0 then return out, 0 end
  local age = t % period
  if age >= L.leafLife then return out, 0 end
  local burst = math.floor(t / period)
  seed = math.floor(tonumber(seed) or 0)
  local p01 = age / L.leafLife
  for i = 1, L.leaves do
    local h = (seed * 7 + burst * 23 + i * 29) % 101
    local dir = (i % 2 == 0) and 1 or -1
    local vx = dir * (0.25 + (h % 5) * 0.08)
    local vy = -(0.9 + (h % 4) * 0.12)
    n = n + 1
    local q = slot(out, n)
    q[1] = vx * age
    q[2] = vy * age + 0.5 * L.leafFall * age * age
    q[3] = p01 < 0.7 and 1 or (1 - p01) / 0.3
    q[4] = (h % 3) == 0
  end
  return out, n
end

--- The rings `t` ticks in: { {rx, ry, alpha}, ... } and how many. A ring every `ringEvery`
--- ticks, growing ringR[1] -> ringR[2] (half-width) over `ringLife`, fading.
function PhenomenonFx.ringParts(t, out)
  out = out or {}
  local L = look()
  local n = 0
  local count = math.ceil(L.ringLife / L.ringEvery)
  local newest = math.floor(t / L.ringEvery)
  for k = 0, count - 1 do
    local ring = newest - k
    local age = t - ring * L.ringEvery
    if ring >= 0 and age >= 0 and age < L.ringLife then
      local p = age / L.ringLife
      local grow = 1 - (1 - p) * (1 - p)
      local rx = L.ringR[1] + (L.ringR[2] - L.ringR[1]) * grow
      n = n + 1
      local q = slot(out, n)
      q[1], q[2], q[3] = rx, rx * SpawnFx.RING_FLAT, math.min(1, p / 0.12) * (1 - p)
    end
  end
  return out, n
end

--- The shadow `t` ticks in: its angle (radians), how far the wings are spread (0..1) and
--- a slow size pulse (~0.92..1.08).
function PhenomenonFx.shadowPose(t, seed)
  local L = look()
  local s = tonumber(seed) or 0
  local angle = (s % 628) / 100 + t * L.shadowTurn
  local flap = 0.5 + 0.5 * math.sin(t / L.flapTicks * math.pi * 2)
  local pulse = 1 + 0.08 * math.sin(t / 90 * math.pi * 2)
  return angle, flap, pulse
end

-- ------------------------------------------------------------------------ drawing

local function colorSaved(g) local r, gg, b, a = g.getColor() return r, gg, b, a end

local leafBuf = {}
local function drawGrass(a, camX, camY)
  local g = love and love.graphics
  if not g then return end
  local r, gg, b, al = colorSaved(g)
  if g.draw and a.sheet and a.quad then
    g.setColor(1, 1, 1, 1)
    -- while it rustles the tile's own tuft shakes side to side under the rustle
    if a.cover and a.coverQuad then
      g.draw(a.cover.image, a.coverQuad, math.floor(a.x - camX + a.shake), math.floor(a.y - camY))
    end
    g.draw(a.sheet.image, a.quad, math.floor(a.x - camX - a.shake), math.floor(a.y - camY))
  end
  if g.rectangle then
    local list, n = PhenomenonFx.leafParts(a.t, a.seed, a.period, leafBuf)
    local ox, oy = math.floor(a.x - camX) + 8, math.floor(a.y - camY)
    for i = 1, n do
      local p = list[i]
      if p[4] then g.setColor(0.55, 0.82, 0.38, p[3]) else g.setColor(0.2, 0.5, 0.2, p[3]) end
      g.rectangle("fill", math.floor(ox + p[1]), math.floor(oy + p[2]), 2, 1)
      g.rectangle("fill", math.floor(ox + p[1]) + 1, math.floor(oy + p[2]) - 1, 1, 1)
    end
  end
  g.setColor(r, gg, b, al)
end

local DUST = { 0.95, 0.91, 0.82 }
local dustBuf = {}
local function drawDust(a, camX, camY)
  local g = love and love.graphics
  if not (g and g.circle) then return end
  local list, n = PhenomenonFx.dustParts(a.t, a.seed, dustBuf)
  local r, gg, b, al = colorSaved(g)
  local ox, oy = math.floor(a.x - camX), math.floor(a.y - camY)
  for i = 1, n do
    local p = list[i]
    g.setColor(DUST[1] * 0.8, DUST[2] * 0.76, DUST[3] * 0.7, p[3] * 0.8) -- (a darker rim under it)
    g.circle("fill", ox + p[1], oy + p[2] + 1, p[4])
  end
  for i = 1, n do
    local p = list[i]
    g.setColor(DUST[1], DUST[2], DUST[3], p[3])
    g.circle("fill", ox + p[1], oy + p[2], p[4])
  end
  g.setColor(r, gg, b, al)
end

local ringBuf = {}
local function drawRings(a, camX, camY)
  local g = love and love.graphics
  if not (g and g.rectangle) then return end
  local list, n = PhenomenonFx.ringParts(a.t, ringBuf)
  local r, gg, b, al = colorSaved(g)
  local ox, oy = math.floor(a.x - camX), math.floor(a.y - camY)
  for i = 1, n do
    local q = list[i]
    g.setColor(0.88, 0.96, 1.0, q[3])
    local px = SpawnFx.ringPixels(q[1], q[2])
    for k = 1, #px do g.rectangle("fill", ox + px[k][1], oy + px[k][2], 1, 1) end
  end
  g.setColor(r, gg, b, al)
end

local function drawShadow(a, camX, camY)
  local g = love and love.graphics
  if not (g and g.ellipse and g.push) then return end
  local angle, flap, pulse = PhenomenonFx.shadowPose(a.t, a.seed)
  local r, gg, b, al = colorSaved(g)
  g.push()
  g.translate(math.floor(a.x - camX), math.floor(a.y - camY))
  g.rotate(angle)
  g.scale(pulse, pulse)
  g.setColor(0, 0, 0, look().shadowAlpha)
  g.ellipse("fill", 0, 0, 2.5, 5)                    -- body, head forward (up)
  local span, depth = 5 + 2 * flap, 1.6 + 0.8 * (1 - flap)
  g.ellipse("fill", -span * 0.6, 0.5, span * 0.6, depth) -- wings
  g.ellipse("fill", span * 0.6, 0.5, span * 0.6, depth)
  g.polygon("fill", -1.5, 4, 1.5, 4, 0, 7)           -- tail
  g.pop()
  g.setColor(r, gg, b, al)
end

local DRAW = { grass = drawGrass, dust = drawDust, water = drawRings, shadow = drawShadow }
local kept = {}

--- Appends the actor for `spot` (lib/phenomena.lua: kind, x, y, age, seed, elevation,
--- sheet / frames for grass) to `actors`. The actor is kept and
--- refilled (the field reads it only in the frame it is pushed).
function PhenomenonFx.collect(spot, actors)
  local draw = spot and DRAW[spot.kind]
  if not draw then return end
  local a = kept[spot.kind]
  if not a then
    a = { kind = "ow_phenomenon", draw = draw }
    kept[spot.kind] = a
  end
  local gx, gy, t = spot.x * 16, spot.y * 16, spot.age or 0
  a.elevation, a.i, a.t, a.seed = spot.elevation or 3, 93000, t, spot.seed or 0
  if spot.kind == "grass" then
    local frame, shake = PhenomenonFx.grassFrame(spot.frames, t)
    local quad = frame and spot.sheet and spot.sheet.quadsFront and spot.sheet.quadsFront[frame] or nil
    a.sheet, a.quad, a.shake = spot.sheet, quad, shake
    a.cover, a.coverQuad = spot.cover, spot.coverQuad
    a.period = PhenomenonFx.grassPeriod(spot.frames)
    a.x, a.y, a.sortY = gx, gy + 8, gy + 0.6 -- (the engine's grass rustle: the tile's lower half)
  elseif spot.kind == "dust" then
    a.x, a.y, a.sortY = gx + 8, gy + 13, gy - 0.5
  elseif spot.kind == "water" then
    a.x, a.y, a.sortY = gx + 8, gy + 12, gy - 0.4
  else
    a.x, a.y, a.sortY = gx + 8, gy + 9, gy - 0.5
  end
  actors[#actors + 1] = a
end

return PhenomenonFx
