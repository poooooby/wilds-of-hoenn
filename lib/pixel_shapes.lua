-- Little code-drawn pixel shapes (hearts, flames, droplets, bursts ...), all baked once into
-- ONE small nearest-filtered image and drawn from it like sprites -- so everything an effect
-- draws goes out in a single batch -- or pixel by pixel when images are unavailable. None is
-- tagged, so gen3-hd-sprites never spends a layer on them.
--
-- Two kinds:
--   coloured  rows of colour numbers with the shape's own palette (lib/mood_fx.lua: a heart,
--             a rain cloud): `define`, `draw`;
--   toned     rows of TONES, 1 dark edge, 2 mid, 3 light, 4 hot core, coloured when drawn by a
--             ramp of four colours (lib/fx_art.lua: the same burst in Fire's or Water's
--             colours): `defineTones`, `drawTones`.
local PixelShapes = {}

-- name -> { rows, colours | tones = true, w, h, layers = { {tone, quad, ox, oy}, ... } }; 0 = clear
local SHAPES = {}
PixelShapes.SHAPES = SHAPES

local ATLAS_W = 512
local atlas        -- the image (false: no image support)
local dirty = true -- a shape was (re)defined since the bake
local pixel        -- quad of one white pixel (streaks, bolts)

--- Registers (or replaces) a coloured shape.
function PixelShapes.define(name, rows, colours)
  SHAPES[name] = { rows = rows, colours = colours, w = #rows[1], h = #rows }
  dirty = true
end

--- Registers every entry of a { name = { rows, colours } } table.
function PixelShapes.defineAll(list)
  for name, s in pairs(list) do PixelShapes.define(name, s.rows, s.colours) end
end

--- Registers a toned shape: rows of numbers 0..4, or strings ("." or "0" = clear).
function PixelShapes.defineTones(name, rows)
  local out = {}
  for y, line in ipairs(rows) do
    if type(line) == "string" then
      local r = {}
      for x = 1, #line do r[x] = tonumber(line:sub(x, x)) or 0 end
      line = r
    end
    out[y] = line
  end
  SHAPES[name] = { rows = out, tones = true, w = #out[1], h = #out }
  dirty = true
end

function PixelShapes.get(name) return SHAPES[name] end

--- Width, height in pixels (0, 0 for an unknown shape).
function PixelShapes.size(name)
  local s = SHAPES[name]
  if not s then return 0, 0 end
  return s.w, s.h
end

-- the boxes to bake: a coloured shape whole, a toned one a (cropped) layer per tone it uses
local function boxesOf(list, name, s)
  s.layers = {}
  if not s.tones then
    list[#list + 1] = { s = s, tone = nil, x = 0, y = 0, w = s.w, h = s.h, name = name .. " " }
    return
  end
  local x0, y0, x1, y1 = {}, {}, {}, {}
  for y, line in ipairs(s.rows) do
    for x, v in ipairs(line) do
      if v > 0 then
        if not x0[v] then x0[v], y0[v], x1[v], y1[v] = x, y, x, y end
        if x < x0[v] then x0[v] = x end
        if x > x1[v] then x1[v] = x end
        if y > y1[v] then y1[v] = y end
      end
    end
  end
  for t = 1, 4 do
    if x0[t] then
      list[#list + 1] = { s = s, tone = t, x = x0[t] - 1, y = y0[t] - 1, w = x1[t] - x0[t] + 1,
        h = y1[t] - y0[t] + 1, name = name .. " " .. t }
    end
  end
end

--- Bakes every shape into the one image (done by the first draw; main.lua asks for it at boot,
--- so no fight pays for it). True when there is an image to draw from.
function PixelShapes.bake()
  if atlas == false then return false end
  if atlas and not dirty then return true end
  if not (love and love.image and love.image.newImageData and love.graphics and love.graphics.newImage
      and love.graphics.newQuad) then
    return false
  end
  local ok, img = pcall(function()
    local list = {}
    for name, s in pairs(SHAPES) do boxesOf(list, name, s) end
    -- tallest first, in shelves (a gap of 1 px round each)
    table.sort(list, function(a, b) if a.h ~= b.h then return a.h > b.h end return a.name < b.name end)
    local x, y, shelf = 3, 0, 1
    for _, b in ipairs(list) do
      if x + b.w + 1 > ATLAS_W then x, y, shelf = 0, y + shelf + 1, 0 end
      b.ax, b.ay = x, y
      x, shelf = x + b.w + 1, math.max(shelf, b.h)
    end
    local H = 1
    while H < y + shelf + 1 do H = H * 2 end
    local data = love.image.newImageData(ATLAS_W, H)
    data:setPixel(0, 0, 1, 1, 1, 1)
    for _, b in ipairs(list) do
      local s = b.s
      for row = 1, b.h do
        local line = s.rows[b.y + row]
        for col = 1, b.w do
          local v = line[b.x + col]
          if b.tone then
            if v == b.tone then data:setPixel(b.ax + col - 1, b.ay + row - 1, 1, 1, 1, 1) end
          else
            local c = s.colours[v]
            if c then data:setPixel(b.ax + col - 1, b.ay + row - 1, c[1], c[2], c[3], 1) end
          end
        end
      end
    end
    local im = love.graphics.newImage(data)
    im:setFilter("nearest", "nearest")
    pixel = love.graphics.newQuad(0, 0, 1, 1, ATLAS_W, H)
    for _, b in ipairs(list) do
      b.s.layers[#b.s.layers + 1] = { b.tone, love.graphics.newQuad(b.ax, b.ay, b.w, b.h, ATLAS_W, H), b.x, b.y, b.w }
    end
    PixelShapes.atlasHeight = H
    return im
  end)
  dirty = false
  atlas = ok and img or false
  return atlas ~= false
end

--- Draws coloured shape `name` with its top-left at (x0, y0). `tint` {r, g, b} multiplies its
--- colours (nil = as defined); `scale` enlarges it about its top-left (pixel art, nearest).
function PixelShapes.draw(g, name, x0, y0, alpha, tint, scale)
  local s = SHAPES[name]
  if not s or s.tones or (alpha or 1) <= 0 then return end
  local tr, tg, tb = 1, 1, 1
  if tint then tr, tg, tb = tint[1], tint[2], tint[3] end
  scale = scale or 1
  if PixelShapes.bake() then
    g.setColor(tr, tg, tb, alpha or 1)
    g.draw(atlas, s.layers[1][2], x0, y0, 0, scale, scale)
    return
  end
  for row, line in ipairs(s.rows) do
    for col, v in ipairs(line) do
      local c = s.colours[v]
      if c then
        g.setColor(c[1] * tr, c[2] * tg, c[3] * tb, alpha or 1)
        g.rectangle("fill", x0 + (col - 1) * scale, y0 + (row - 1) * scale, scale, scale)
      end
    end
  end
end

--- Draws toned shape `name` with its top-left at (x0, y0) in the colours of `ramp` (tone 1 ..
--- 4 -> {r, g, b}); `flip` mirrors it left to right.
function PixelShapes.drawTones(g, name, x0, y0, alpha, ramp, flip)
  local s = SHAPES[name]
  alpha = alpha or 1
  if not (s and s.tones and ramp) or alpha <= 0 then return end
  if PixelShapes.bake() then
    for i = 1, #s.layers do
      local l = s.layers[i]
      local c = ramp[l[1]]
      if c then
        g.setColor(c[1], c[2], c[3], alpha)
        if flip then g.draw(atlas, l[2], x0 + s.w - l[3], y0 + l[4], 0, -1, 1)
        else g.draw(atlas, l[2], x0 + l[3], y0 + l[4]) end
      end
    end
    return
  end
  for row, line in ipairs(s.rows) do
    for col, v in ipairs(line) do
      local c = v > 0 and ramp[v]
      if c then
        g.setColor(c[1], c[2], c[3], alpha)
        g.rectangle("fill", flip and x0 + s.w - col or x0 + col - 1, y0 + row - 1, 1, 1)
      end
    end
  end
end

--- A `w` x `h` block of whole pixels in colour `c`, out of the same image.
function PixelShapes.rect(g, x, y, w, h, c, alpha)
  g.setColor(c[1], c[2], c[3], alpha or 1)
  if PixelShapes.bake() then g.draw(atlas, pixel, x, y, 0, w, h) else g.rectangle("fill", x, y, w, h) end
end

return PixelShapes
