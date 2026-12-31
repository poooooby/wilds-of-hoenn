-- The twinkle on a shiny Pokemon in the overworld (a wild spawn, lib/spawn_manager.lua, or
-- the partner, lib/follower_adapter.lua).
--
-- Every PERIOD ticks a short burst: COUNT little four-point stars pop on its body one after
-- another, grow, shrink and fade -- the shiny sparkle of the later games, small and quick.
-- Each Pokemon is offset by its id, so a few shinies on screen never twinkle in step.
-- Drawn from the effects' shared pixel art (lib/fx_art.lua) as a plain field actor, so
-- gen3-hd-sprites never spends a layer on it.
-- `ShinySparkle.burst` is pure (tested).
local V = ...
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")
local ShinySparkle = {}

ShinySparkle.PERIOD = 180 -- ticks between bursts (3 s)
ShinySparkle.COUNT = 3    -- stars in a burst
ShinySparkle.STAGGER = 6  -- ticks between one star and the next
ShinySparkle.LIFE = 18    -- one star's life

-- a star opening and closing: in 6 frames of 3 ticks
ShinySparkle.FRAMES = { "glint2", "glint4", "glint5", "glint4", "glint3", "glint2" }

-- where on the body the stars of a burst land: { x as a share of half the width (-1..1),
-- y as a share of the height down from the top (0..1) }, a few sets taken in turn
local SPOTS = {
  { { -0.5, 0.30 }, { 0.45, 0.15 }, { 0.05, 0.60 } },
  { { 0.40, 0.45 }, { -0.35, 0.10 }, { -0.05, 0.70 } },
  { { 0.10, 0.20 }, { -0.55, 0.55 }, { 0.50, 0.65 } },
}

--- The stars to draw `age` ticks into the Pokemon's life (`id` sets its own rhythm):
--- { {shape, sx, sy, alpha}, ... } with sx -1..1 across the body, sy 0..1 down it.
function ShinySparkle.burst(age, id)
  age = math.max(0, math.floor(tonumber(age) or 0))
  local offset = ((tonumber(id) or 0) * 53) % ShinySparkle.PERIOD
  local t = (age + offset) % ShinySparkle.PERIOD
  local n = math.floor((age + offset) / ShinySparkle.PERIOD)
  local spots = SPOTS[(n % #SPOTS) + 1]
  local out = {}
  for i = 1, ShinySparkle.COUNT do
    local u = t - (i - 1) * ShinySparkle.STAGGER
    if u >= 0 and u < ShinySparkle.LIFE then
      local p = u / ShinySparkle.LIFE
      local shape = ShinySparkle.FRAMES[math.floor(p * #ShinySparkle.FRAMES) + 1]
      local alpha = math.min(1, (1 - p) / 0.2)
      local s = spots[i]
      out[#out + 1] = { shape, s[1], s[2], alpha }
    end
  end
  return out
end

--- How wide a renderer's art is drawn (px): HGSS visualWidth, PMD its content size.
local pmdRenderer -- lib/pmd_renderer.lua, required on first use (false: none)
function ShinySparkle.bodyWidth(r)
  if not r then return 16 end
  if r.visualWidth then
    local ok, w = pcall(r.visualWidth, r)
    if ok and tonumber(w) and w > 0 then return w end
  end
  if r.isPmd and r.info then
    if pmdRenderer == nil then
      local okP, m = pcall(V.require, "pmd_renderer")
      pmdRenderer = okP and m or false
    end
    local PmdRenderer = pmdRenderer or nil
    if PmdRenderer and PmdRenderer.contentSize then
      local w = PmdRenderer.contentSize(r.info, r.hdScale and r:hdScale() or 1)
      if tonumber(w) and w > 0 then return w end
    end
  end
  return 16
end

--- The twinkle as one field actor over a body centred on world x `cx`, from `top` (world
--- y of its head) `height` px down, `halfWidth` px either side; in front of it (sortY).
--- nil while no star of the burst is showing.
function ShinySparkle.actor(age, id, cx, top, height, halfWidth, sortY, elevation)
  local stars = ShinySparkle.burst(age, id)
  if #stars == 0 then return nil end
  return {
    kind = "ow_shiny_sparkle", elevation = elevation or 3, sortY = sortY, x = cx, y = top,
    footX = cx, footY = top + height,
    i = 99700 + (tonumber(id) or 0) % 1000,
    draw = function(_, camX, camY)
      if not (love and love.graphics and love.graphics.rectangle) then return end
      local g = love.graphics
      local r, gg, b, a = g.getColor()
      for _, s in ipairs(stars) do
        local w, h = PixelShapes.size(s[1])
        PixelShapes.drawTones(g, s[1], math.floor(cx + s[2] * halfWidth - camX) - math.floor(w / 2),
          math.floor(top + s[3] * height - camY) - math.floor(h / 2), s[4], FxArt.RAMP.GOLD)
      end
      g.setColor(r, gg, b, a)
    end,
  }
end

return ShinySparkle
