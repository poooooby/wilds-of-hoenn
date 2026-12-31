-- The emote over a startled / angry wild Pokemon (lib/wild_reactions.lua):
--   "!"     surprised -- the game's own exclamation bubble (the engine's
--           `exclamation_question_mark` field-effect sheet, frame 0, as over a trainer
--           who spotted the player);
--   "?"     puzzled   -- the same sheet's frame 1;
--   "anger" angry     -- a red anger mark drawn in code (Gen 3 has no anger icon).
-- It pops up with the engine bubble's own bounce (field_effects.lua: y velocity -5,
-- +1 a tick until it lands) and sits just above the Pokemon's head (renderer:headLift),
-- so no animation frame covers it. A plain field actor drawn after the map's upper
-- layer, never an image gen3-hd-sprites resizes. Without the engine sheet the "!" and
-- "?" are drawn in code too; without love.graphics (the tests) nothing is drawn.
local V = ...
local EnginePatch = V.require("engine_patch")
local PixelShapes = V.require("pixel_shapes")

local WildEmote = {}

--- The bounce `age` ticks in, px (negative = up): the engine bubble's, landing after
--- about 10 ticks and resting at 0. Pure (tested).
function WildEmote.bounce(age)
  age = math.max(0, math.floor(tonumber(age) or 0))
  local y, vy = 0, -5
  for _ = 1, age do
    if y == 0 and vy > 0 then break end
    y = y + vy
    vy = vy + 1
    if y > 0 then y = 0 end
  end
  return y
end

-- the anger mark: four curved strokes round an empty middle, a throbbing vein -- at rest and
-- swollen, the two taking turns
local function anger(arm)
  local size = arm * 2 + 5 -- two strokes, 3 px between them, a dark edge all round
  local rows = {}
  for y = 1, size do rows[y] = {} for x = 1, size do rows[y][x] = 0 end end
  local function put(x, y, tone)
    for _, my in ipairs({ y, size + 1 - y }) do
      for _, mx in ipairs({ x, size + 1 - x }) do
        for dy = -1, 1 do
          for dx = -1, 1 do if rows[my + dy][mx + dx] == 0 then rows[my + dy][mx + dx] = 1 end end
        end
        rows[my][mx] = tone
      end
    end
  end
  -- the top left stroke: down, then out to the left, its corner toward the middle
  for i = 2, arm do put(arm + 1, i, 3) put(i, arm + 1, 3) end
  put(arm + 1, arm + 1, 4)
  return rows
end
PixelShapes.defineTones("anger1", anger(3))
PixelShapes.defineTones("anger2", anger(4))
local ANGER = { { 0.42, 0.03, 0.08 }, { 0.80, 0.10, 0.14 }, { 0.96, 0.22, 0.20 }, { 1.0, 0.66, 0.56 } }
--- The mark's shape `age` ticks in. Pure.
function WildEmote.angerShape(age) return math.floor(age / 7) % 2 == 0 and "anger2" or "anger1" end
-- code-drawn fallbacks for the bubble marks (a 5 x 9 glyph, white with a dark edge)
local BANG = {
  { 2, 2, 2 }, { 2, 1, 2 }, { 2, 1, 2 }, { 2, 1, 2 }, { 2, 1, 2 }, { 2, 2, 2 }, { 0, 0, 0 }, { 2, 2, 2 }, { 2, 1, 2 }, { 2, 2, 2 },
}
local QUERY = {
  { 0, 2, 2, 2, 0 }, { 2, 1, 1, 1, 2 }, { 2, 2, 0, 1, 2 }, { 0, 0, 2, 1, 2 }, { 0, 2, 1, 2, 0 },
  { 0, 2, 1, 2, 0 }, { 0, 2, 2, 2, 0 }, { 0, 2, 1, 2, 0 }, { 0, 2, 2, 2, 0 },
}
local GLYPH_COLOURS = { [1] = { 1, 1, 1 }, [2] = { 0.16, 0.16, 0.2 } }
WildEmote.BANG, WildEmote.QUERY = BANG, QUERY

local function drawShape(g, shape, colours, x0, y0)
  for row, line in ipairs(shape) do
    for col, v in ipairs(line) do
      local c = colours[v]
      if c then
        g.setColor(c[1], c[2], c[3], 1)
        g.rectangle("fill", x0 + col - 1, y0 + row - 1, 1, 1)
      end
    end
  end
end

-- "z" glyphs of three sizes for a sleeping Pokemon (Gen 3 has no sleep emote), outlined
local ZS = { "z1", "z2", "z3" }
PixelShapes.defineTones("z1", { "11111", "14441", "11411", "14441", "11111" })
PixelShapes.defineTones("z2", { "111111", "144441", "111411", "114111", "144441", "111111" })
PixelShapes.defineTones("z3", { "1111111", "1444441", "1111411", ".11411.", "1141111", "1444441", "1111111" })
local Z_RAMP = { { 0.22, 0.26, 0.46 }, nil, nil, { 1, 1, 1 } }
WildEmote.ZS = ZS
local ZZZ_LIFE = 90 -- ticks one "z" floats before it is gone

--- The "z"s floating up from a sleeper `age` ticks after it fell asleep, a new one every
--- `every` ticks, each growing (small, medium, large in turn) as it drifts up and to the
--- right and fades: { {dx, dy, size 1..3, alpha}, ... } from the point over its head, and
--- how many. Pure (tested). `out` (optional): a list to fill instead of a new one -- its
--- entries are reused and only the first `n` count (the draw fills one scratch list, so a
--- sleeper costs no tables per frame).
function WildEmote.zzz(age, every, out)
  every = every or 40
  out = out or {}
  local n = 0
  age = math.max(0, math.floor(tonumber(age) or 0))
  local first = math.max(0, math.floor((age - ZZZ_LIFE) / every) + 1)
  for k = first, math.floor(age / every) do
    local t = age - k * every
    if t >= 0 and t < ZZZ_LIFE then
      local p = t / ZZZ_LIFE
      local size = math.min(3, 1 + math.floor(p * 3))
      local alpha = p < 0.15 and p / 0.15 or (p > 0.7 and (1 - p) / 0.3 or 1)
      n = n + 1
      local z = out[n]
      if not z then z = {} out[n] = z end
      z[1], z[2], z[3], z[4] = math.floor(p * 10 + math.sin(t / 9) * 1.5 + 0.5), -math.floor(p * 18 + 0.5), size, alpha
    end
  end
  return out, n
end

local zzzScratch = {} -- filled and drawn at once by each zzz actor's draw

-- one draw for every zzz actor, reading its own fields (no closure per actor per frame)
local function drawZzz(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  local g = love.graphics
  local r, gg, b, al0 = g.getColor()
  local list, n = WildEmote.zzz(a.zAge, a.zEvery, zzzScratch)
  local x0, y0, mul = a.x, a.y, a.zAlpha or 1
  for k = 1, n do
    local z = list[k]
    local _, h = PixelShapes.size(ZS[z[3]])
    PixelShapes.drawTones(g, ZS[z[3]], math.floor(x0 + z[1] - camX) - 1, math.floor(y0 + z[2] - camY) - h + 1,
      z[4] * mul, Z_RAMP)
  end
  g.setColor(r, gg, b, al0)
end

--- The zzz over a sleeper on the tile whose top-left is (wx, wy), its head `lift` px above
--- the tile's ground line, as a field actor (`over`: drawn after the map's upper layer, a
--- sleeper on a tree top).
--- `out` (optional): a table to fill in place and return -- the sleeper's own, kept
--- between frames (a sleeper shows z's all night).
function WildEmote.zzzActor(age, wx, wy, lift, id, over, every, alphaMul, out)
  out = out or {}
  out.kind, out.elevation, out.oamPriority, out.sortY = "ow_zzz", 3, over and 1 or nil, wy + 18
  out.x, out.y, out.i = wx + 10, wy + 16 - (lift or 16) - 2, 99000 + (tonumber(id) or 0)
  out.footX, out.footY = wx + 8, wy + 16
  out.zAge, out.zEvery, out.zAlpha, out.draw = age, every, alphaMul, drawZzz
  return out
end

local sheet -- the engine's bubble sheet (false: not available)
local function bubbleSheet()
  if sheet == nil then
    sheet = EnginePatch.fieldEffectSheet and EnginePatch.fieldEffectSheet("exclamation_question_mark", 16, 16, 2)
      or false
  end
  return sheet or nil
end

--- The emote `kind` ("!" | "?" | "anger") `age` ticks after it appeared, as a field actor
--- over a Pokemon standing on the tile whose top-left is (wx, wy), its head `lift` px above
--- the tile's ground line.
function WildEmote.actor(kind, age, wx, wy, lift, elevation, id)
  local cx = wx + 8
  local base = wy + 16 - (lift or 20) -- the emote's bottom edge
  local bob = WildEmote.bounce(age)
  return {
    kind = "ow_wild_emote", emote = kind,
    elevation = elevation or 3,
    oamPriority = 1, -- over roofs and tree crowns too, like the engine's own bubble
    sortY = wy + 18,
    x = cx, y = base + bob, footX = cx, footY = wy + 16,
    i = 91800 + (tonumber(id) or 0),
    draw = function(_, camX, camY)
      if not (love and love.graphics and love.graphics.rectangle) then return end
      local g = love.graphics
      local r, gg, b, a = g.getColor()
      local bx, by = math.floor(cx - camX), math.floor(base + bob - camY)
      if kind == "anger" then
        local name = WildEmote.angerShape(age)
        local w, h = PixelShapes.size(name)
        PixelShapes.drawTones(g, name, bx - math.floor(w / 2), by - math.floor((11 + h) / 2), 1, ANGER)
      else
        local s = bubbleSheet()
        local q = s and s.quads and s.quads[kind == "?" and 1 or 0]
        if q and s.image then
          g.setColor(1, 1, 1, 1)
          g.draw(s.image, q, bx - 8, by - 16)
        else
          local shape = kind == "?" and QUERY or BANG
          drawShape(g, shape, GLYPH_COLOURS, bx - math.floor(#shape[1] / 2), by - #shape)
        end
      end
      g.setColor(r, gg, b, a)
    end,
  }
end

return WildEmote
