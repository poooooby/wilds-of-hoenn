-- The official PMD art's rebuild (lib/pmd_rip.lua) as a small progress bar in the top right
-- corner of the game: "PMD sprites 42%" over a bar, on the same dark chip as the mod's
-- notices (lib/popup_text.lua), in the game's small font (the DS games: their usual one, which
-- is taller). Drawn from main.lua's `render.hud` wrap (window space, every screen: the title
-- too), so it scales with the game picture. It stays a moment at 100% once the art is ready,
-- then goes.
local V = ...
local EnginePatch = V.require("engine_patch")
local PopupText = V.require("popup_text")

-- this mod's translations (lib/tr.lua: English when lib/i18n.lua cannot be loaded)
local T = V.require("tr")
local tr = T.t

local Hud = {}
Hud.__index = Hud

Hud.LABEL = "PMD sprites %d%%" -- (one key with the number: a language puts it where it goes)
Hud.MARGIN = 4      -- game px from the picture's top and right edges
Hud.PAD = 3         -- inside the plate
-- the rows the text takes: the small face's 8 px glyphs with an empty row above and the shadow
-- of a "p"'s tail below, or the DS fonts' 14 (the marks over kana down to a "p"'s tail)
Hud.TEXT_H = EnginePatch.isDs and 14 or 10
Hud.TEXT_Y = EnginePatch.isDs and 2 or 3 -- their top in the plate
Hud.BAR_H = 4
Hud.GAP = 2         -- text to bar
Hud.MIN_W = 64      -- the plate's least width (the bar stays readable with a short label)
Hud.LINGER = 90     -- frames shown at 100% after the art is ready

local FONT = { small = true, colorName = "WHITE" } -- like the notices over the partner
local WORD_GAP = 3            -- the small face's space draws a stray glyph: words one by one
local LINE = { 0.07, 0.08, 0.13 }
local FILL = { 0.17, 0.19, 0.29 }
local LIT = { 0.30, 0.34, 0.48 }
local TRACK = { 0.09, 0.10, 0.16 }
-- the bar, light / base / shade from the top
local BAR = { { 0.72, 1.0, 0.66 }, { 0.36, 0.86, 0.44 }, { 0.36, 0.86, 0.44 }, { 0.16, 0.62, 0.36 } }

--- The label for a fraction 0..1 ("PMD sprites 42%"). Pure.
function Hud.text(fraction)
  local pct = math.floor(math.max(0, math.min(1, fraction or 0)) * 100 + 1e-9)
  return tr(Hud.LABEL, pct)
end

--- The plate's size for a text `textW` px wide, and where the text / bar go in it. Pure.
function Hud.layout(textW)
  local w = math.max(Hud.MIN_W, textW + Hud.PAD * 2 + 2)
  local barX, barY = 1 + Hud.PAD, Hud.TEXT_Y + Hud.TEXT_H + Hud.GAP
  local h = barY + Hud.BAR_H + Hud.PAD + 1
  return { w = w, h = h, textX = 1 + Hud.PAD, textY = Hud.TEXT_Y,
           barX = barX, barY = barY, barW = w - 2 * barX }
end

--- Width of the bar's filled part for `fraction` of a `barW` bar. Pure.
function Hud.fillWidth(fraction, barW)
  return math.floor(math.max(0, math.min(1, fraction or 0)) * barW + 0.5)
end

function Hud.new()
  return setmetatable({ lingered = nil, text = nil, canvas = nil, textW = 0 }, Hud)
end

-- a text's width in the small face (words drawn one by one, WORD_GAP apart)
local function measure(words, widths)
  local width = 0
  for i, word in ipairs(words) do
    local w = EnginePatch.measureText(word, FONT)
    if widths then widths[i] = w end
    width = width + w + (i > 1 and WORD_GAP or 0)
  end
  return width
end

-- the text baked into a 1:1 canvas (its edge clips the small face's stray top-half pixels,
-- as PopupText does); one kept, rebaked when the text changes
local function bake(self, text)
  if self.text == text then return end
  if self.canvas and self.canvas.release then pcall(self.canvas.release, self.canvas) end
  self.text, self.canvas, self.textW = text, nil, 0
  local words = PopupText.words(text)
  local widths = {}
  local width = measure(words, widths)
  self.textW = width
  local g = love.graphics
  if width <= 0 or not (g.newCanvas and g.setCanvas) then return end
  local ok, canvas = pcall(g.newCanvas, width, Hud.TEXT_H, { dpiscale = 1 })
  if not (ok and canvas) then return end
  if canvas.setFilter then canvas:setFilter("nearest", "nearest") end
  local drop = PopupText._faceDrop and PopupText._faceDrop() or 8
  g.push("all")
  local painted = pcall(function()
    g.setCanvas(canvas)
    g.origin()
    if g.setScissor then g.setScissor() end
    if g.setShader then g.setShader() end
    g.setBlendMode("alpha")
    g.clear(0, 0, 0, 0)
    local penX = 0
    for i, word in ipairs(words) do
      EnginePatch.drawText(word, penX, 1 - drop, FONT)
      penX = penX + widths[i] + WORD_GAP
    end
  end)
  g.pop()
  if painted then self.canvas = canvas end
end

--- The fraction to show this frame: the rebuild's progress, 1 for LINGER frames after it
--- finished, else nil (nothing drawn). `progress` = PmdRip.progress(), `ready` = PmdRip.ready().
function Hud:shown(progress, ready)
  if progress then
    self.lingered = 0
    return progress
  end
  if ready and self.lingered and self.lingered < Hud.LINGER then
    self.lingered = self.lingered + 1
    return 1
  end
  return nil
end

--- Draws it for `fraction` (0..1) over the game picture of `viewport` (render.hud's).
function Hud:draw(viewport, fraction)
  if not (fraction and viewport and viewport.scale) then return end
  local g = love.graphics
  bake(self, Hud.text(fraction))
  -- sized for "100%" from the start, so the plate never shifts as the digits change
  self.fullW = self.fullW or measure(PopupText.words(Hud.text(1)))
  local L = Hud.layout(math.max(self.textW, self.fullW))
  local s = viewport.scale
  local gw = (viewport.gameWidth or 0) / s
  g.push("all")
  g.origin()
  g.translate(math.floor((viewport.gameX or 0) + 0.5), math.floor((viewport.gameY or 0) + 0.5))
  g.scale(s, s)
  local x, y = math.floor(gw - Hud.MARGIN - L.w), Hud.MARGIN
  -- the plate: a dark outline round a slate body, its corners rounded off, its top edge lit
  g.setColor(LINE[1], LINE[2], LINE[3], 1)
  g.rectangle("fill", x + 1, y, L.w - 2, L.h)
  g.rectangle("fill", x, y + 1, L.w, L.h - 2)
  g.setColor(FILL[1], FILL[2], FILL[3], 1)
  g.rectangle("fill", x + 1, y + 1, L.w - 2, L.h - 2)
  g.setColor(LIT[1], LIT[2], LIT[3], 1)
  g.rectangle("fill", x + 2, y + 1, L.w - 4, 1)
  if self.canvas then
    g.setColor(1, 1, 1, 1)
    g.draw(self.canvas, x + L.textX, y + L.textY)
  end
  g.setColor(TRACK[1], TRACK[2], TRACK[3], 1)
  g.rectangle("fill", x + L.barX, y + L.barY, L.barW, Hud.BAR_H)
  local fw = Hud.fillWidth(fraction, L.barW)
  if fw > 0 then
    for row, c in ipairs(BAR) do
      g.setColor(c[1], c[2], c[3], 1)
      g.rectangle("fill", x + L.barX, y + L.barY + row - 1, fw, 1)
    end
  end
  g.pop()
end

return Hud
