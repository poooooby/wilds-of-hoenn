-- A small floating label in the overworld ("Found Potion!", a battle's "+EXP", a call-out).
--
-- It is a field actor (the same shape lib/grass_cover.lua appends), so it sorts with everything
-- else and scrolls with the camera. The text is drawn with the engine's own dialogue font
-- (through EnginePatch, the only engine touchpoint); without the font it quietly draws nothing.
--
-- Three looks (`PopupText.styleFor`):
--   speech  somebody talking (the player's call-outs, anything without a kind): a white rounded
--           bubble, dark outline, a little tail pointing down at the speaker.
--   notice  something to know: a dark chip with a little picture and a line in its colour --
--           `kind` (PopupText.KINDS) "exp", "found", "move", "evolve", "heal", "up".
--   level   "Lv.12!": no plate -- outlined rainbow letters that drop in one by one, then rise
--           and fall in a wave, the colours running along the word.
-- A label hops up as it appears and fades as it goes (`PopupText.motion`).
--
-- Plates and letters are painted ONCE into tiny offscreen canvases (1 canvas pixel = 1
-- game pixel) drawn like any sprite, so they land exactly the same at every window size,
-- density and scaling on every platform. (The engine's small font draws each 8px glyph in
-- the bottom half of a 16px cell and leaves stray grey pixels in the empty top half: the
-- canvas edge clips those natively. A scissor rectangle was tried for that and drifted on
-- Android, where the window is scaled differently from the game canvas.) Rainbow letters are
-- baked in the font's white and tinted per frame. If no canvas can be made, everything is
-- drawn directly instead.
local V = ...
local EnginePatch = V.require("engine_patch")
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")

local PopupText = {}

local PAD = 2
local FONT = { small = true } -- the engine's small dialogue face, dark
local FONT_WHITE = { small = true, colorName = "WHITE" } -- ... white (rainbow letters, tinted)
-- the rows a line of text takes, an empty one or two above it (the DS games have one face, about as tall again: down to
-- the tail of a "p" is fifteen)
local PLATE_H = EnginePatch.isDs and 15 or 10
local TAIL_H = 3
-- a rounded body: how far each of its top (and, mirrored, bottom) rows is set in
local OUTER = { 2, 1 }
local INNER = { 1 }
local SPEECH = { fill = { 1, 1, 1 }, line = { 0.16, 0.17, 0.24 }, shade = { 0.84, 0.87, 0.94 }, font = FONT }
local NOTICE = { fill = { 0.17, 0.19, 0.29 }, line = { 0.07, 0.08, 0.13 }, shade = { 0.30, 0.34, 0.48 }, font = FONT_WHITE }
local DARK = { 0.13, 0.10, 0.22 } -- round the level-up letters
local ICON_GAP = 2

-- the little pictures (7 px wide, toned: lib/fx_art.lua's colours)
PixelShapes.defineTones("iconExp", { "...1...", "..131..", ".13431.", "1334331", "1113111", "..131..", "..111.." })
PixelShapes.defineTones("iconDisc", { "..111..", ".13431.", "1341331", "1311131", "1331341", ".13331.", "..111.." })
PixelShapes.define("iconBall", { { 0, 0, 1, 1, 1, 0, 0 }, { 0, 1, 2, 3, 2, 1, 0 }, { 1, 2, 3, 2, 2, 2, 1 }, { 1, 1, 1, 4, 1, 1, 1 },
  { 1, 4, 4, 1, 4, 5, 1 }, { 0, 1, 4, 4, 5, 1, 0 }, { 0, 0, 1, 1, 1, 0, 0 } },
  { { 0.06, 0.05, 0.09 }, { 0.92, 0.25, 0.22 }, { 1, 0.62, 0.55 }, { 1, 1, 1 }, { 0.74, 0.78, 0.88 } })
--- A notice's look by its kind: the picture, its colours, the line under the words.
PopupText.KINDS = {
  exp = { icon = "iconExp", ramp = FxArt.RAMP.WATER, line = { 0.32, 0.66, 1.0 } },
  found = { icon = "iconBall", line = { 1.0, 0.76, 0.24 } },
  move = { icon = "iconDisc", ramp = FxArt.RAMP.ELECTRIC, line = { 1.0, 0.86, 0.30 } },
  evolve = { icon = "glint4", ramp = FxArt.RAMP.GOLD, line = { 1.0, 0.66, 0.86 } },
  heal = { icon = "heartL", ramp = FxArt.RAMP.FAIRY, line = { 1.0, 0.56, 0.76 } },
  up = { icon = "iconExp", ramp = FxArt.RAMP.GRASS, line = { 0.50, 0.90, 0.36 } },
}

--- "level" | "notice" | "speech" for a label's text and kind (a level-up's own label is
--- always "level"). Pure.
function PopupText.styleFor(text, kind)
  text = tostring(text or "")
  if text:find("^Lv") then return "level" end
  -- the level-up label in the Language option's language ("Nv.12!" in Spanish ...): its
  -- text before the number
  local okI, I18n = false, nil
  if type(V) == "table" and V.require then okI, I18n = pcall(V.require, "i18n") end
  if okI and type(I18n) == "table" then
    local prefix = I18n.format("Lv.%d!"):match("^(.-)%%")
    if prefix and prefix ~= "" and text:sub(1, #prefix) == prefix then return "level" end
  end
  return PopupText.KINDS[kind] and "notice" or "speech"
end

-- The small face draws its glyphs lower in a 16px cell than the pen position says,
-- so the pen has to sit this much above where the text should appear. Ruby /
-- Sapphire / Emerald put the 8px glyphs in the BOTTOM half of the cell; FireRed /
-- LeafGreen's small sheet (latin_small_fg.rgba) has them on cell rows 4-10 (11
-- with the shadow), so the RSE drop pushed the text up out of the plate and cut
-- off its top. A drop of 4 puts that row 4 on the plate's second pixel row.
local SMALL_FACE_DROP = { rs = 8, frlg = 4, hg = 1, bw = 1 }

-- an unknown layout (no engine font yet) keeps the Ruby / Sapphire / Emerald drop
local function faceDrop()
  local layout = EnginePatch.fontLayout and EnginePatch.fontLayout()
  if layout == nil or layout == "rs" then return SMALL_FACE_DROP.rs end
  return SMALL_FACE_DROP[layout] or SMALL_FACE_DROP.frlg
end
PopupText._faceDrop = faceDrop
-- The small face's space character draws a stray glyph, so words are drawn one
-- at a time with a plain gap between them instead.
local WORD_GAP = 3
local CACHE_MAX = 64

-- kana stand taller than the letters (their marks are on top): so much more room above a line
local KANA_ROOM = 2
local function roomFor(text) return text:find("[\227-\239]") and KANA_ROOM or 0 end

-- a further line's height: the 8 px glyphs plus a 1 px gap (a two-line bubble)
local LINE_H = EnginePatch.isDs and 13 or 9

--- Splits `text` into its lines (at "\n"). Pure (tested).
function PopupText.lines(text)
  local out = {}
  for line in (tostring(text) .. "\n"):gmatch("(.-)\n") do out[#out + 1] = line end
  return out
end

--- Breaks `text` into two lines at the space nearest its middle (a long call-out stays a
--- compact bubble); one word stays one line. Pure (tested).
function PopupText.twoLines(text)
  text = tostring(text)
  if text:find("\n", 1, true) then return text end
  local mid, best = #text / 2, nil
  for i = 1, #text do
    if text:sub(i, i) == " " and (not best or math.abs(i - mid) < math.abs(best - mid)) then best = i end
  end
  if not best then return text end
  return text:sub(1, best - 1) .. "\n" .. text:sub(best + 1)
end

--- Splits `text` at spaces. Pure (tested).
function PopupText.words(text)
  local out = {}
  for w in tostring(text):gmatch("%S+") do out[#out + 1] = w end
  return out
end

-- word widths, the total text width, and the summed raw widths (0 = no font)
local function measure(words)
  local widths, width, measured = {}, 0, 0
  for i, word in ipairs(words) do
    widths[i] = EnginePatch.measureText(word, FONT)
    measured = measured + widths[i]
    width = width + widths[i] + (i > 1 and WORD_GAP or 0)
  end
  return widths, width, measured
end

-- ------------------------------------------------------------------ motion (pure)

local function hsv(h, s, v)
  local i = math.floor(h * 6) % 6
  local f = h * 6 - math.floor(h * 6)
  local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
  if i == 0 then return v, t, p elseif i == 1 then return q, v, p elseif i == 2 then return p, v, t
  elseif i == 3 then return p, q, v elseif i == 4 then return t, p, v end
  return v, p, q
end

--- The level-up letters `age` ticks in: per character { ch, dy, r, g, b, alpha } -- each drops
--- in after the one before it, then rises and falls in turn, a hue running along the word.
--- Spaces are left out (`gap` = true on the letter after one). Pure.
function PopupText.rainbowLetters(text, age)
  local out = {}
  age = tonumber(age) or 0
  local chars = {}
  for ch in tostring(text):gmatch("[%z\1-\127\192-\255][\128-\191]*") do chars[#chars + 1] = ch end
  local n = #chars
  local gap = false
  for i, ch in ipairs(chars) do
    if ch == " " then
      gap = true
    else
      local r, g, b = hsv((age / 120 + (i - 1) / math.max(1, n)) % 1, 0.55, 1)
      local t = age - (i - 1) * 2
      local settle = math.max(0, math.min(1, t / 9))
      local dy = -math.sin(age / 14 + (i - 1) * 0.7) * 2 * settle - 11 * (1 - settle) ^ 2 * math.abs(math.cos(settle * 5))
      out[#out + 1] = { ch = ch, dy = dy, r = r, g = g, b = b, gap = gap, alpha = math.max(0, math.min(1, (t + 1) / 3)) }
      gap = false
    end
  end
  return out
end

local IN, OUT = 9, 10 -- ticks it takes to appear / go
--- How a label moves: its shift (px, positive = lower) and alpha `age` ticks in, with `left`
--- ticks still to show (nil = no end in sight). Pure.
function PopupText.motion(age, left)
  age = tonumber(age) or IN
  local dy, alpha = 0, 1
  if age < IN then
    -- up from below, a pixel or two too far, and back
    local p = age / IN
    dy = math.floor(7 * (1 - p) ^ 2 - 3 * math.sin(p * math.pi) * p + 0.5)
    alpha = math.min(1, (age + 1) / 4)
  end
  if left and left < OUT then
    alpha = alpha * math.max(0, left) / OUT
    dy = dy - math.floor(3 * (1 - math.max(0, left) / OUT) + 0.5)
  end
  return dy, alpha
end

-- ------------------------------------------------------------------ painting

-- The plate's size round `n` lines of text `width` px wide at most, with room for a picture
-- `icon` px wide and `tall` px more above each line (kana): its canvas (cw, ch), the text's pen from the canvas's top-left (tx, ty) and
-- where the canvas sits from the label's anchor point (the tail's tip): ax (half its width),
-- ay (its height).
local function geometry(width, icon, n, tall)
  tall = tall or 0
  local lead = icon and icon > 0 and icon + ICON_GAP or 0
  local cw = width + lead + PAD * 2 + 2
  local ch = PLATE_H + 2 + tall + ((n or 1) - 1) * (LINE_H + tall) + TAIL_H
  return { cw = cw, ch = ch, tx = 1 + PAD + lead, ty = 2, ax = math.floor(cw / 2), ay = ch, body = ch - TAIL_H, tall = tall }
end
PopupText._geometry = geometry

local function inset(list, y, h) return list[y + 1] or list[h - y] or 0 end

-- a rounded rect, row by row (opaque colours: each row one rectangle)
local function roundRect(g, x, y, w, h, insets)
  for row = 0, h - 1 do
    local s = inset(insets, row, h)
    if w - s * 2 > 0 then g.rectangle("fill", x + s, y + row, w - s * 2, 1) end
  end
end

-- Paints a plate of `geo` with its canvas top-left at (x, y): the body, its tail, a notice's
-- picture and line.
local function paintPlate(x, y, geo, look, kind)
  local g = love.graphics
  local w, h = geo.cw, geo.body
  g.setColor(look.line[1], look.line[2], look.line[3], 1)
  roundRect(g, x, y, w, h, OUTER)
  g.setColor(look.fill[1], look.fill[2], look.fill[3], 1)
  roundRect(g, x + 1, y + 1, w - 2, h - 2, INNER)
  -- a lit top edge on the dark chip, a shaded bottom one on the white bubble; a notice's
  -- colour runs along its bottom
  local c = look.shade
  g.setColor(c[1], c[2], c[3], 1)
  if kind then g.rectangle("fill", x + 2, y + 1, w - 4, 1) else g.rectangle("fill", x + 2, y + h - 2, w - 4, 1) end
  local tail = look.fill
  if kind then
    g.setColor(kind.line[1], kind.line[2], kind.line[3], 1)
    g.rectangle("fill", x + 2, y + h - 2, w - 4, 1)
    tail = kind.line
  end
  -- the tail: an opening in the bottom edge, then 5 / 3 / 1 px down to its tip
  local mid = x + math.floor(w / 2)
  g.setColor(tail[1], tail[2], tail[3], 1)
  g.rectangle("fill", mid - 1, y + h - 1, 3, 2)
  g.rectangle("fill", mid, y + h + 1, 1, 1)
  g.setColor(look.line[1], look.line[2], look.line[3], 1)
  g.rectangle("fill", mid - 2, y + h, 1, 1)
  g.rectangle("fill", mid + 2, y + h, 1, 1)
  g.rectangle("fill", mid - 1, y + h + 1, 1, 1)
  g.rectangle("fill", mid + 1, y + h + 1, 1, 1)
  g.rectangle("fill", mid, y + h + 2, 1, 1)
  if kind then
    local _, ih = PixelShapes.size(kind.icon)
    local ix, iy = x + 1 + PAD, y + math.floor((h - ih) / 2)
    if kind.ramp then PixelShapes.drawTones(g, kind.icon, ix, iy, 1, kind.ramp) else PixelShapes.draw(g, kind.icon, ix, iy, 1) end
  end
  g.setColor(1, 1, 1, 1)
end

local cache, cached = {}, 0

local function dropCache()
  for _, item in pairs(cache) do
    if item.canvas and item.canvas.release then pcall(item.canvas.release, item.canvas) end
  end
  cache, cached = {}, 0
end
PopupText._dropCache = dropCache

-- A canvas `w` x `h` with `paint()` drawn into it, or nil when canvases are unavailable.
local function bakeCanvas(w, h, paint)
  local g = love.graphics
  if not (g.newCanvas and g.setCanvas and g.push and g.pop and g.clear) then return nil end
  local ok, canvas = pcall(g.newCanvas, w, h, { dpiscale = 1 })
  if not (ok and canvas) then
    ok, canvas = pcall(g.newCanvas, w, h) -- older LOVE has no settings table
  end
  if not (ok and canvas) then return nil end
  if canvas.setFilter then canvas:setFilter("nearest", "nearest") end
  g.push("all") -- saves the target, transform, colour, shader, scissor and blend mode
  local painted = pcall(function()
    g.setCanvas(canvas)
    g.origin()
    if g.setScissor then g.setScissor() end
    if g.setShader then g.setShader() end
    g.setBlendMode("alpha")
    g.clear(0, 0, 0, 0)
    paint()
  end)
  g.pop()
  if not painted then return nil end
  return canvas
end

local function cached_(key, make)
  local hit = cache[key]
  if hit then return hit end
  if cached >= CACHE_MAX then dropCache() end
  local canvas = make()
  if canvas then
    cache[key] = { canvas = canvas }
    cached = cached + 1
    return cache[key]
  end
  return nil
end

-- one line of words in its own canvas (the font's stray top-half pixels would otherwise land on
-- the line above), then painted onto the plate
local function lineFor(row, font)
  return cached_((font == FONT_WHITE and "lw:" or "ln:") .. row.line, function()
    local tall = roomFor(row.line)
    return bakeCanvas(row.width, PLATE_H + tall, function()
      local penX = 0
      for i, word in ipairs(row.words) do
        EnginePatch.drawText(word, penX, 2 + tall - faceDrop(), font)
        penX = penX + row.widths[i] + WORD_GAP
      end
    end)
  end)
end

-- a whole label (plate, picture, words) with its canvas top-left at (x, y)
local function paintLabel(x, y, geo, look, kind, rows, width)
  paintPlate(x, y, geo, look, kind)
  local g = love.graphics
  for i, r in ipairs(rows) do
    if r.width > 0 then
      local lx = x + geo.tx + (kind and 0 or math.floor((width - r.width) / 2)) -- speech is centred
      -- (a line without kana among some that have them stands on the same foot)
      local tall = geo.tall
      local ly = y + (i - 1) * (LINE_H + tall) + tall - roomFor(r.line)
      local img = lineFor(r, look.font)
      if img then
        g.setColor(1, 1, 1, 1)
        g.draw(img.canvas, lx, ly)
      else
        local penX = lx
        for k, word in ipairs(r.words) do
          EnginePatch.drawText(word, penX, ly + 2 + roomFor(r.line) - faceDrop(), look.font)
          penX = penX + r.widths[k] + WORD_GAP
        end
      end
    end
  end
  g.setColor(1, 1, 1, 1)
end

local layouts, laidOut = {}, 0 -- label -> its measured rows (words never change; few labels)
local function layoutOf(text, kindName)
  local key = (kindName or "") .. ":" .. text
  local l = layouts[key]
  if l then return l end
  local rows, width, measured = {}, 0, 0
  for i, line in ipairs(PopupText.lines(text)) do
    local words = PopupText.words(line)
    local widths, w, m = measure(words)
    rows[i] = { line = line, words = words, widths = widths, width = w }
    width, measured = math.max(width, w), measured + m
  end
  if measured <= 0 then return nil end -- no engine font (yet): draw nothing
  local kind = PopupText.KINDS[kindName]
  l = { key = key, plateKey = "plate:" .. key, rows = rows, width = width, kind = kind, look = kind and NOTICE or SPEECH,
    geo = geometry(width, kind and (PixelShapes.size(kind.icon)) or 0, #rows, roomFor(text)) }
  if laidOut >= CACHE_MAX then layouts, laidOut = {}, 0 end
  layouts[key], laidOut = l, laidOut + 1
  return l
end

-- A label with its tail's tip at screen (sx, sy).
local function drawPlate(text, kindName, sx, sy, alpha)
  local l = layoutOf(text, kindName)
  if not l then return end
  local g, geo = love.graphics, l.geo
  local px, py = sx - geo.ax, sy - geo.ay
  local plate = cache[l.plateKey] or cached_(l.plateKey, function()
    -- (its lines first: one canvas cannot be painted from inside another's painting)
    for _, r in ipairs(l.rows) do if r.width > 0 then lineFor(r, l.look.font) end end
    PixelShapes.bake()
    return bakeCanvas(geo.cw, geo.ch, function() paintLabel(0, 0, geo, l.look, l.kind, l.rows, l.width) end)
  end)
  if plate then
    g.setColor(1, 1, 1, alpha)
    g.draw(plate.canvas, px, py)
  else
    paintLabel(px, py, geo, l.look, l.kind, l.rows, l.width)
  end
  g.setColor(1, 1, 1, 1)
end

-- one character in the font's white, for tinting, and the same one grown by a pixel all round:
-- the dark edge behind it
local GLYPH, EDGE = {}, {} -- char -> its key in the cache
local function glyphFor(ch, w)
  local key = GLYPH[ch]
  if not key then key = "ch:" .. ch GLYPH[ch] = key end
  if cache[key] then return cache[key] end
  return cached_(key, function()
    return bakeCanvas(w, PLATE_H, function()
      EnginePatch.drawText(ch, 0, 1 - faceDrop(), FONT_WHITE)
    end)
  end)
end
local function edgeFor(ch, w, glyph)
  local key = EDGE[ch]
  if not key then key = "ed:" .. ch EDGE[ch] = key end
  if cache[key] then return cache[key] end
  return cached_(key, function()
    return bakeCanvas(w + 2, PLATE_H + 2, function()
      local g = love.graphics
      g.setColor(DARK[1], DARK[2], DARK[3], 1)
      for dx = 0, 2 do for dy = 0, 2 do if dx ~= 1 or dy ~= 1 then g.draw(glyph.canvas, dx, dy) end end end
    end)
  end)
end

-- The level-up word centred over (sx, sy) (its bottom), `age` ticks in.
local function drawLevel(text, sx, sy, age, alpha)
  local g = love.graphics
  local letters = PopupText.rainbowLetters(text, age)
  local total = 0
  for _, l in ipairs(letters) do
    l.w = EnginePatch.measureText(l.ch, FONT)
    total = total + l.w + (l.gap and WORD_GAP or 0)
  end
  if total <= 0 then return end
  local left, top = sx - math.floor(total / 2), sy - PLATE_H
  -- all the edges first, so no letter's edge covers its neighbour
  for pass = 1, 2 do
    local x = left
    for _, l in ipairs(letters) do
      if l.gap then x = x + WORD_GAP end
      local y = top + math.floor(l.dy + 0.5)
      local glyph = glyphFor(l.ch, l.w)
      if glyph and pass == 1 then
        local edge = edgeFor(l.ch, l.w, glyph)
        if edge then
          g.setColor(1, 1, 1, l.alpha * alpha)
          g.draw(edge.canvas, x - 1, y - 1)
        end
      elseif glyph then
        g.setColor(l.r, l.g, l.b, l.alpha * alpha)
        g.draw(glyph.canvas, x, y)
      elseif pass == 2 then
        EnginePatch.drawText(l.ch, x, y + 1 - faceDrop(), { small = true,
          colors = { fg = { l.r, l.g, l.b, 1 }, shadow = { l.r * 0.45, l.g * 0.45, l.b * 0.45, 1 }, bg = { 0, 0, 0, 0 } } })
      end
      x = x + l.w
    end
  end
  g.setColor(1, 1, 1, 1)
end

local function draw(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  local dy, alpha = PopupText.motion(a.age, a.left)
  local sx, sy = math.floor(a.x - camX), math.floor(a.y - camY - a.lift)
  if a.style == "level" then
    -- (its letters drop in by themselves; only its going is the label's)
    drawLevel(a.text, sx, sy, a.age or 0, a.left and a.left < OUT and alpha or 1)
  else
    drawPlate(a.text, a.labelKind, sx, sy + dy, alpha)
  end
end

--- A field actor for `text` standing over the tile pixel (ox, oy) (the tile's top-left), `lift`
--- px above its top (the tail's tip / the word's bottom); `age` = ticks it has been showing
--- (nil: it neither hops up nor moves), `left` = ticks still to go (nil: no end known),
--- `kind` = a notice's (PopupText.KINDS; nil = speech).
function PopupText.actor(text, ox, oy, elevation, lift, id, age, left, kind)
  if type(text) ~= "string" or text == "" then return nil end
  return {
    kind = "follower_popup",
    elevation = elevation or 3,
    sortY = oy + 64, -- always in front of the sprites around it
    x = ox + 8, y = oy, footX = ox + 8, footY = oy + 16,
    i = 90600 + (tonumber(id) or 0),
    style = PopupText.styleFor(text, kind), lift = lift or 18,
    text = text, age = tonumber(age), left = tonumber(left), labelKind = kind, draw = draw,
  }
end

return PopupText
