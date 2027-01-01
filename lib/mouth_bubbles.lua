-- The air bubbles of a swimmer whose nose and mouth are under the water (the list:
-- lib/underwater_faces.lua; never one that is at home there, such as a Water type): now and then a small one
-- comes up where its mouth is, grows a little and pops at the surface. Both renderers draw them
-- right after their sprite, with the transform the sprite is drawn with, so they keep to its
-- face at any size. Numbers: Config.MOUTH_BUBBLES. The timing is pure (tested) and keeps no
-- state: where a bubble is follows from the clock alone.
local V = ...
local Config = V.require("config")
local HdField = V.require("hd_field")
local Faces = V.require("underwater_faces")

local MouthBubbles = {}

-- ------------------------------------------------------------------ whose mouth is under

local rows = {} -- sheet path -> its row of the list | false

--- The list's row for a sheet path, or nil: a PMD sheet, or an HGSS one of the swimming set
--- (its other sets show the whole Pokemon). A form with art of its own has a row of its own
--- or none.
function MouthBubbles.rowFor(path)
  if not path then return nil end
  local hit = rows[path]
  if hit == nil then
    hit = false
    local info = HdField.parse(path)
    if info and (info.style == "pmd" or path:find("/swimming/", 1, true)) then
      hit = Faces[info.style][tonumber(info.key) or info.key] or false
    end
    rows[path] = hit
  end
  return hit or nil
end

--- How far from its middle the bubbles come up, in art px, seen from the "front", "back" or
--- "side", standing or `moving`; nil: its mouth is above the water there.
function MouthBubbles.reach(row, view, moving)
  local i = view == "side" and 2 or 1
  local v = row[i]
  if moving and row[i + 2] ~= nil then v = row[i + 2] end
  return v or nil
end

--- Does it talk in bubbles, seen from there? It floats in place while it is spoken to: how it
--- looks swimming along does not count.
function MouthBubbles.talks(row, view)
  return row ~= nil and MouthBubbles.reach(row, view, false) ~= nil
end

--- The view a renderer showed last ("front" | "back" | "side").
function MouthBubbles.viewOf(r)
  local facing, row = r._drawnFacing, r._drawnRow -- (HGSS / PMD)
  if facing == "down" or row == 0 then return "front" end
  if facing == "up" or row == 2 then return "back" end
  return "side"
end

--- Is the Pokemon a renderer draws (its `species` and `form`, set by whoever made it) a Water
--- type, by either type? The game itself is asked, so a form and a mod's types count. Kept on
--- the renderer.
function MouthBubbles.isWaterType(r)
  local water = r._waterType
  if water == nil then
    local EnginePatch = V.require("engine_patch")
    water = r.species ~= nil and EnginePatch.isWaterType ~= nil
      and EnginePatch.isWaterType(r.species, r.form) == true
    r._waterType = water
  end
  return water
end

--- Is it at home in the water: a Water type, or one of Config.WATER_LOVERS by the sheet it is
--- drawn from (`path`, or its last one)?
function MouthBubbles.isAtHome(r, path)
  local info = HdField.parse(path or r._drawnPath)
  if info and Config.WATER_LOVERS[tonumber(info.key) or info.key] then return true end
  return MouthBubbles.isWaterType(r)
end

-- ------------------------------------------------------------------ timing

-- 0..1, always the same for the same numbers
local function chance(a, b, c)
  local v = math.sin(a * 12.9898 + b * 78.233 + c * 37.719) * 43758.5453
  return v - math.floor(v)
end

MouthBubbles.POP = 4 -- the first of the two popping frames (below)

--- Bubble `slot` of swimmer `seed` at clock `t`: nil (none right now), or how far it has
--- risen (0 under the surface .. 1 at the top), its frame, and two fixed random numbers of
--- its own, -1..1 (where it comes up) and 0..1. Pure (tested).
function MouthBubbles.at(t, slot, seed)
  local cfg = Config.MOUTH_BUBBLES
  local every = cfg.every[slot]
  if not every then return nil end
  t = t + math.floor(chance(seed, slot, 1) * every)
  local n = math.floor(t / every)
  if chance(n, slot, seed) < cfg.rest then return nil end
  local life = math.floor(cfg.lifeMin + chance(n, slot, seed + 0.5) * (cfg.lifeMax - cfg.lifeMin))
  local age = t - n * every - math.floor(chance(n, slot + 0.5, seed) * (every - life - cfg.pop))
  if age < 0 or age >= life + cfg.pop then return nil end
  local side, own = chance(n, slot + 0.25, seed) * 2 - 1, chance(n, slot + 0.75, seed)
  if age >= life then
    return 1, MouthBubbles.POP + (age - life >= cfg.pop / 2 and 1 or 0), side, own
  end
  local p = age / life
  -- a dot, then a small bubble; the bigger ones grow once more
  local frame = p < 0.3 and 1 or ((p < 0.6 or own < cfg.small) and 2 or 3)
  return p, frame, side, own
end

-- ------------------------------------------------------------------ art

local CELL = 7
-- 1 = its rim, 2 = inside (seen through), 3 = the glint, 4 = a drop
MouthBubbles.SHAPES = {
  { ".......", ".......", ".......", "..34...", "..44...", ".......", "......." },
  { ".......", ".......", "..11...", ".1321..", ".1221..", "..11...", "......." },
  { ".......", "..111..", ".13221.", ".12221.", ".12221.", "..111..", "......." },
  { ".......", "..1.1..", ".4...4.", ".......", ".4...4.", "..1.1..", "......." },
  { "...4...", ".......", ".......", "4.....4", ".......", ".......", ".4...4." },
}
local COLOURS = {
  ["1"] = { 0.20, 0.40, 0.80, 1 }, ["2"] = { 0.72, 0.90, 1, 0.7 },
  ["3"] = { 1, 1, 1, 1 }, ["4"] = { 0.78, 0.92, 1, 1 },
}

local image, quads -- the frames side by side, made once (false: no image support)

local function art()
  if image == nil then
    image = false
    local g = love and love.graphics
    if not (g and g.newImage and g.newQuad and love.image and love.image.newImageData) then return false end
    local shapes = MouthBubbles.SHAPES
    local data = love.image.newImageData(CELL * #shapes, CELL)
    local cells = {}
    for i, shape in ipairs(shapes) do
      for y, line in ipairs(shape) do
        for x = 1, CELL do
          local c = COLOURS[line:sub(x, x)]
          if c then data:setPixel((i - 1) * CELL + x - 1, y - 1, c[1], c[2], c[3], c[4]) end
        end
      end
      cells[i] = g.newQuad((i - 1) * CELL, 0, CELL, CELL, CELL * #shapes, CELL)
    end
    local img = g.newImage(data)
    img:setFilter("nearest", "nearest")
    HdField.tagFixed(V.mod, img) -- drawn with the sprites around it, not between them
    image, quads = img, cells
  end
  return image
end

-- ------------------------------------------------------------------ drawing

local SignatureFx
local seeds = 0

local function draw(r, path, view, lead, moving, sheet, quad, x, y, sx, sy, midX, lineY, alpha)
  local row = MouthBubbles.rowFor(path)
  local reach = row and MouthBubbles.reach(row, view, moving)
  if not reach or MouthBubbles.isAtHome(r, path) or not art() then return end
  SignatureFx = SignatureFx or V.require("signature_fx")
  if not r._bubbleSeed then
    seeds = seeds + 1
    r._bubbleSeed = seeds
  end
  local cfg = Config.MOUTH_BUBBLES
  local hd = HdField.active(r.mod)
  local g = love.graphics
  local tinted = false
  for slot = 1, #cfg.every do
    local p, frame, side, own = MouthBubbles.at(SignatureFx.clock, slot, r._bubbleSeed)
    if p then
      -- the spot on its art, and how many px past it (in front of its face, or beside its
      -- head when that hides it)
      local px, past = midX, 0
      if view == "side" then
        px, past = midX + lead * reach, lead * (cfg.gap + own * cfg.spread)
      elseif view == "back" then
        local way = side < 0 and -1 or 1
        px, past = midX + way * reach, way * (cfg.gap + own * cfg.spread)
      else
        px = midX + side * math.min(cfg.frontMax, reach * cfg.front)
      end
      local wx, wy, k = HdField.drawnPoint(r.mod, sheet, quad, x, y, sx, sy, px, lineY)
      local s = k * math.abs(sx)
      if not hd then s = math.floor(s + 0.5) end
      s = math.max(1, math.min(cfg.maxScale, s))
      local sway = frame < MouthBubbles.POP and math.sin((p + own) * 2 * math.pi) * cfg.sway or 0
      wx = wx + (past * (sx < 0 and -1 or 1) + math.floor(sway + 0.5)) * s
      wy = wy + (cfg.below - math.floor(p * (cfg.below + cfg.above) + 0.5)) * s
      wx, wy = wx - CELL / 2 * s, wy - CELL / 2 * s
      if not hd then wx, wy = math.floor(wx + 0.5), math.floor(wy + 0.5) end
      if not tinted then
        g.setColor(1, 1, 1, cfg.alpha * (alpha or 1))
        tinted = true
      end
      g.draw(image, quads[frame], wx, wy, 0, s, s)
    end
  end
  if tinted then g.setColor(1, 1, 1, 1) end
end

local off = false -- it failed once: none any more

--- Called by a renderer right after its sprite: the sheet's `path`, the `view` of it ("front"
--- | "back" | "side"; `lead` = the way its face points in the sheet's own px, -1 left, 1
--- right), `moving`, the draw's image, quad, position and scale, and in the quad's px the
--- middle of its body and the row of its water line.
function MouthBubbles.draw(r, ...)
  if off or not (love and love.graphics) then return end
  local ok, err = pcall(draw, r, ...)
  if not ok then
    off = true
    local log = r.mod and r.mod.log
    if log and log.warn then log:warn("[wilds_of_hoenn] bubbles off: " .. tostring(err)) end
  end
end

return MouthBubbles
