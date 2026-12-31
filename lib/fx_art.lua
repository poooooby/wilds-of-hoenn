-- The pixel art every code-drawn battle effect is made of (lib/finisher_fx.lua,
-- lib/partner_fx.lua ...): toned shapes for lib/pixel_shapes.lua -- some drawn by hand below,
-- some worked out (bursts, puffs, rings, claw marks) -- and the colours they are drawn in.
--
-- Tones: 1 dark edge (so it reads on bright grass and on snow alike), 2 mid, 3 light, 4 hot
-- core. `FxArt.RAMP[kind]` = the four colours of a type; `FxArt.SEQ` = the frames of a thing
-- that grows, breaks up or turns, in order. Everything is drawn at its own size on whole
-- pixels: a stronger effect uses a bigger drawing, never a stretched one.
local V = ...
local PixelShapes = V.require("pixel_shapes")

local FxArt = {}

-- ------------------------------------------------------------------ colours
FxArt.RAMP = {
  NORMAL = { { 0.50, 0.38, 0.20 }, { 0.97, 0.80, 0.40 }, { 1.00, 0.95, 0.70 }, { 1.00, 1.00, 1.00 } },
  FIRE = { { 0.60, 0.11, 0.05 }, { 0.96, 0.38, 0.08 }, { 1.00, 0.75, 0.20 }, { 1.00, 0.97, 0.74 } },
  WATER = { { 0.10, 0.24, 0.62 }, { 0.22, 0.54, 0.96 }, { 0.58, 0.85, 1.00 }, { 1.00, 1.00, 1.00 } },
  GRASS = { { 0.07, 0.30, 0.13 }, { 0.22, 0.64, 0.22 }, { 0.64, 0.92, 0.34 }, { 0.96, 1.00, 0.80 } },
  ELECTRIC = { { 0.60, 0.38, 0.00 }, { 0.98, 0.76, 0.08 }, { 1.00, 0.95, 0.40 }, { 1.00, 1.00, 0.92 } },
  ICE = { { 0.16, 0.40, 0.72 }, { 0.42, 0.76, 0.98 }, { 0.77, 0.95, 1.00 }, { 1.00, 1.00, 1.00 } },
  GROUND = { { 0.34, 0.21, 0.11 }, { 0.66, 0.45, 0.23 }, { 0.89, 0.72, 0.43 }, { 1.00, 0.94, 0.76 } },
  ROCK = { { 0.24, 0.20, 0.17 }, { 0.51, 0.44, 0.36 }, { 0.76, 0.68, 0.56 }, { 0.96, 0.92, 0.84 } },
  FAIRY = { { 0.66, 0.18, 0.45 }, { 0.98, 0.47, 0.74 }, { 1.00, 0.78, 0.91 }, { 1.00, 1.00, 1.00 } },
  PSYCHIC = { { 0.52, 0.08, 0.44 }, { 0.94, 0.30, 0.68 }, { 1.00, 0.66, 0.88 }, { 1.00, 0.96, 1.00 } },
  GHOST = { { 0.15, 0.07, 0.29 }, { 0.34, 0.20, 0.58 }, { 0.54, 0.38, 0.82 }, { 0.88, 0.78, 1.00 } },
  POISON = { { 0.29, 0.07, 0.39 }, { 0.62, 0.23, 0.76 }, { 0.85, 0.55, 0.96 }, { 1.00, 0.90, 1.00 } },
  BUG = { { 0.24, 0.31, 0.03 }, { 0.56, 0.72, 0.10 }, { 0.85, 0.95, 0.38 }, { 1.00, 1.00, 0.86 } },
  FLYING = { { 0.34, 0.43, 0.70 }, { 0.62, 0.75, 0.96 }, { 0.87, 0.94, 1.00 }, { 1.00, 1.00, 1.00 } },
  FIGHTING = { { 0.48, 0.09, 0.07 }, { 0.90, 0.32, 0.14 }, { 1.00, 0.74, 0.36 }, { 1.00, 1.00, 0.92 } },
  DRAGON = { { 0.15, 0.10, 0.48 }, { 0.36, 0.29, 0.92 }, { 0.55, 0.72, 1.00 }, { 0.93, 0.97, 1.00 } },
  DARK = { { 0.05, 0.03, 0.09 }, { 0.20, 0.12, 0.29 }, { 0.37, 0.25, 0.50 }, { 0.72, 0.56, 0.88 } },
  STEEL = { { 0.24, 0.28, 0.39 }, { 0.56, 0.62, 0.73 }, { 0.85, 0.90, 0.97 }, { 1.00, 1.00, 1.00 } },
  -- not types: what is left when a fire dies down, dust off the ground, a blow that did little
  EMBER = { { 0.32, 0.07, 0.07 }, { 0.68, 0.19, 0.08 }, { 0.95, 0.46, 0.12 }, { 1.00, 0.78, 0.36 } },
  SMOKE = { { 0.20, 0.18, 0.22 }, { 0.38, 0.35, 0.40 }, { 0.58, 0.55, 0.60 }, { 0.78, 0.76, 0.80 } },
  DUST = { { 0.56, 0.48, 0.37 }, { 0.80, 0.73, 0.60 }, { 0.94, 0.90, 0.80 }, { 1.00, 0.99, 0.94 } },
  GREY = { { 0.34, 0.34, 0.39 }, { 0.58, 0.58, 0.63 }, { 0.80, 0.80, 0.84 }, { 0.96, 0.96, 0.98 } },
  GOLD = { { 0.62, 0.38, 0.04 }, { 0.98, 0.72, 0.16 }, { 1.00, 0.91, 0.46 }, { 1.00, 1.00, 0.92 } },
}

-- ------------------------------------------------------------------ drawn by hand
local function def(name, ...) PixelShapes.defineTones(name, { ... }) end

def("dot1", "3")
def("dot2", "34", "23")
def("dot3", ".3.", "343", ".3.")
def("dropL", "..2..", ".232.", ".242.", "23432", "24432", "13331", ".111.")
def("dropM", ".2.", "232", "243", "132", ".1.")
def("dropS", "43", "32")
def("flameL", "...1...", "..12...", "..121..", ".12221.", ".122321", "1223321", "1233431", "1234431", "1234321", ".12321.")
def("flameM", "..1..", ".12..", ".121.", "12321", "12431", "13431", ".121.")
def("flameS", ".1.", "121", "141", ".1.")
-- a leaf turning over as it falls: four views
def("leaf1", "....11", "..1331", ".13421", "13431.", "1331..", "11....")
def("leaf2", ".11111.", "1344331", ".11111.")
def("leaf3", "11....", "1331..", "13421.", ".13431", "..1331", "....11")
def("leaf4", ".1.", "141", "141", "131", "131", "121", ".1.")
def("shardL", "..1..", ".131.", ".141.", "13421", "13421", "13321", ".121.", "..1..")
def("shardM", ".1.", "131", "141", "121", ".1.")
def("shardS", "43", "32")
def("rockL", "..1111...", ".143321..", "14433221.", "133322221", "132222211", "122222211", ".12221111", "..11111..")
def("rockM", ".1111.", "143321", "133221", "122211", ".1111.")
def("rockS", ".11", "132", "121")
-- a four-pointed star opening
def("glint1", "4")
def("glint2", ".3.", "343", ".3.")
def("glint3", "..2..", "..3..", "23432", "..3..", "..2..")
def("glint4", "...2...", "...3...", "..343..", "2344432", "..343..", "...3...", "...2...")
def("glint5", ".....2.....", ".....2.....", ".....3.....", "....343....", "...34443...", "22344444322", "...34443...",
  "....343....", ".....3.....", ".....2.....", ".....2.....")
def("starL", "....1....", "...141...", ".1114111.", "133444331", ".1344431.", "..13331..", ".1331331.", ".121.121.", "..1...1..")
def("starM", "...1...", ".11411.", "1344431", ".13431.", ".12121.", "..1.1..")
def("heartL", ".11.11.", "1431331", "1333321", ".13321.", "..121..", "...1...")
def("heartS", ".1.1.", "14321", ".121.", "..1..")
def("bubbleL", "..222..", ".2...2.", "2.4...2", "2.....2", "2.....3", ".2...3.", "..223..")
def("bubbleM", ".222.", "2.4.2", "2...2", "2...3", ".223.")
def("bubbleS", ".2.", "2.3", ".2.")
def("bubblePop", "3..2..3", ".2...2.", ".......", "2.....2", ".......", ".2...2.", "3..2..3")
def("sludgeL", ".111.", "13421", "13221", "12221", ".111.")
def("sludgeM", ".1.", "131", "121", ".1.")
def("feather1", ".....111", "...11341", ".1134431", "1344321.", ".12211..")
def("feather2", "..11111.", "11344431", "13344321", ".112211.")
-- a little bug, wings up and down
def("mite1", "44.44", ".4.4.", ".131.", "11211", ".111.")
def("mite2", ".....", ".....", "44344", "11211", ".111.")
def("ghost", "....11111....", "..112222211..", ".12222222221.", ".12222222221.", "1244222224421", "1224422244221",
  "1222422242221", "1222222222221", "1224242424221", "1222424242221", "1222222222221", ".12212221221.", "..1..111..1..")
def("wispL", "...11..", "..131..", ".1321..", ".13321.", "1334321", "1344321", ".13321.", "..111..")
def("wispS", ".1.", "131", "141", ".1.")
def("clip1", "..1", ".13", "132", "21.")

-- ------------------------------------------------------------------ worked out
-- a steady "random" number 0..1 (the same one every time)
local function hash(i, salt)
  local v = math.sin(i * 12.9898 + (salt or 0) * 78.233) * 43758.5453
  return v - math.floor(v)
end
FxArt.hash = hash

local SEQ = {}
FxArt.SEQ = SEQ

local function grid(w, h, fn)
  local rows = {}
  for y = 1, h do
    local r = {}
    for x = 1, w do r[x] = fn(x, y) or 0 end
    rows[y] = r
  end
  return rows
end

-- the burst a blow makes: a spiky star that flares, opens in the middle and breaks up
local function burstFrame(R, f, spikes, seed)
  local grow = ({ 0.55, 1, 1.1, 1.14, 1.16 })[f]
  local hollow = ({ 0, 0, 0.34, 0.62, 0.82 })[f]
  local reach = math.ceil(R * 1.2)
  local w = reach * 2 + 1
  return grid(w, w, function(x, y)
    local dx, dy = x - reach - 1, (y - reach - 1) * 1.15
    local d = math.sqrt(dx * dx + dy * dy)
    local a = (math.atan2 or math.atan)(dy, dx) / (math.pi * 2) + 1
    local s = (a * spikes) % spikes
    local i = math.floor(s)
    local long = (i % 2 == 0 and 1 or 0.66) * (0.82 + 0.3 * hash(i, seed))
    local point = (1 - math.abs(2 * (s - i) - 1)) ^ 1.7
    local edge = R * grow * (0.40 + (long - 0.40) * point)
    local hole = edge * hollow
    if d > edge or d < hole then return 0 end
    local rel = (d - hole) / math.max(0.01, edge - hole)
    if f == 1 then return rel < 0.7 and 4 or 3 end
    if f == 2 then return rel < 0.42 and 4 or rel < 0.66 and 3 or rel < 0.88 and 2 or 1 end
    if f == 3 then return rel < 0.3 and 4 or rel < 0.6 and 3 or rel < 0.86 and 2 or 1 end
    if f == 4 then return rel < 0.5 and 3 or rel < 0.85 and 2 or 1 end
    return hash(x * 7 + y * 31, seed) < 0.5 and (rel < 0.5 and 3 or 2) or 0
  end)
end
for _, s in ipairs({ { "S", 7, 9 }, { "M", 11, 11 }, { "L", 16, 13 }, { "XL", 21, 15 } }) do
  local list = {}
  for f = 1, 5 do
    local name = "burst" .. s[1] .. f
    PixelShapes.defineTones(name, burstFrame(s[2], f, s[3], s[2]))
    list[f] = name
  end
  SEQ["burst" .. s[1]] = list
end

-- a round cloud of dust / smoke / fire: lit from the top left, dark underneath; `gone` = how
-- much of it has broken up
local function puffRows(r, gone, seed)
  local w = r * 2 + 1
  local balls = { { 0, 0, r * 0.78 } }
  for k = 0, 5 do
    local a = k / 6 * math.pi * 2 + seed
    balls[#balls + 1] = { math.cos(a) * r * 0.56, math.sin(a) * r * 0.52, r * (0.40 + 0.12 * hash(k, seed)) }
  end
  local function inside(x, y)
    for _, b in ipairs(balls) do
      local dx, dy = x - b[1], y - b[2]
      if dx * dx + dy * dy <= b[3] * b[3] then return true end
    end
    return false
  end
  return grid(w, w, function(px, py)
    local x, y = px - r - 1, py - r - 1
    if not inside(x, y) then return 0 end
    if gone > 0 then
      -- it opens from the middle, and its rim crumbles
      local d = math.sqrt(x * x + y * y) / r
      if d < gone or hash(px * 13 + py * 57, seed) < gone * 0.45 then return 0 end
    end
    if not inside(x, y + 1) then return 1 end
    if not (inside(x - 1, y) and inside(x + 1, y) and inside(x, y - 1)) then return y > r * 0.3 and 1 or 2 end
    -- each ball of it lit from above, the nearest one's light counting
    local lit = 9
    for _, b in ipairs(balls) do
      local dx, dy = x - b[1] + b[3] * 0.25, y - b[2] + b[3] * 0.45
      lit = math.min(lit, math.sqrt(dx * dx + dy * dy) / b[3] + (b[2] / r + 1) * 0.16)
    end
    return lit < 0.40 and 4 or lit < 0.82 and 3 or 2
  end)
end
for r = 1, 8 do PixelShapes.defineTones("puff" .. r, puffRows(r, 0, r)) end
for _, p in ipairs({ { 4, 0.35 }, { 5, 0.4 }, { 6, 0.4 }, { 7, 0.4 }, { 8, 0.42 }, { 6, 0.66, "b" }, { 7, 0.66, "b" }, { 8, 0.66, "b" } }) do
  PixelShapes.defineTones("wisped" .. p[1] .. (p[3] or ""), puffRows(p[1], p[2], p[1]))
end
SEQ.puffS = { "puff2", "puff3", "puff4", "wisped4" }
SEQ.puffM = { "puff3", "puff5", "puff6", "wisped6", "wisped6b" }
SEQ.puffL = { "puff4", "puff6", "puff8", "wisped8", "wisped8b" }
SEQ.fade = { "puff4", "puff3", "puff2", "puff1" }

-- a glowing ball
for r = 1, 6 do
  PixelShapes.defineTones("orb" .. r, grid(r * 2 + 1, r * 2 + 1, function(px, py)
    local x, y = px - r - 1, py - r - 1
    local d = math.sqrt(x * x + y * y) / (r + 0.35)
    return d > 1 and 0 or d > 0.84 and 1 or d > 0.62 and 2 or d > 0.38 and 3 or 4
  end))
end

-- rings: "ring" = lying on the ground (half as tall), "hoop" = upright; one tone, one pixel
-- wide ("2": two)
local RING_MAX, HOOP_MAX = 34, 30
FxArt.RING_MAX, FxArt.HOOP_MAX = RING_MAX, HOOP_MAX
FxArt.RING, FxArt.RING2, FxArt.HOOP = {}, {}, {} -- radius -> shape name
local function ringRows(r, ry, thick)
  local function within(x, y, k) return (x / (r + 0.5 - k)) ^ 2 + (y / (ry + 0.5 - k)) ^ 2 <= 1 end
  local function edge(x, y, k)
    return within(x, y, k) and not (within(x - 1, y, k) and within(x + 1, y, k) and within(x, y - 1, k) and within(x, y + 1, k))
  end
  return grid(r * 2 + 1, ry * 2 + 1, function(px, py)
    local x, y = px - r - 1, py - ry - 1
    if edge(x, y, 0) or (thick > 1 and r > 3 and ry > 2 and edge(x, y, 1)) then return 3 end
    return 0
  end)
end
for r = 2, RING_MAX do
  local ry = math.floor(r * 0.5 + 0.5)
  FxArt.RING[r] = "ring" .. r
  PixelShapes.defineTones(FxArt.RING[r], ringRows(r, ry, 1))
  if r <= 24 then
    FxArt.RING2[r] = "ring2_" .. r
    PixelShapes.defineTones(FxArt.RING2[r], ringRows(r, ry, 2))
  end
end
for r = 2, HOOP_MAX do
  FxArt.HOOP[r] = "hoop" .. r
  PixelShapes.defineTones(FxArt.HOOP[r], ringRows(r, math.floor(r * 0.9 + 0.5), r <= 16 and 2 or 1))
end

-- a stain on the ground
for r = 4, 10 do
  local ry = math.floor(r * 0.42 + 0.5)
  PixelShapes.defineTones("stain" .. r, grid(r * 2 + 1, ry * 2 + 1, function(px, py)
    local x, y = (px - r - 1) / (r + 0.4), (py - ry - 1) / (ry + 0.4)
    local d = x * x + y * y
    return d > 1 and 0 or d > 0.55 and 2 or 1
  end))
end

-- a claw mark / wind blade: a crescent sweeping round, then thinning from its tail
local function slashFrame(R, thick, f)
  local from, to = ({ 0, 0, 0, 0.34, 0.68 })[f], ({ 0.36, 0.78, 1, 1, 1 })[f]
  local thin = ({ 1, 1, 1, 0.7, 0.4 })[f]
  local w, h = R + 1, R * 2 + 1
  local cx, cy = -R * 0.04, R + 1
  return grid(w, h, function(x, y)
    local dx, dy = x - cx, y - cy
    local d = math.sqrt(dx * dx + dy * dy)
    -- along the blade: 0 at its top end, 1 at its bottom one
    local u = ((math.atan2 or math.atan)(dy, dx) + 1.15) / 2.3
    if u < from or u > to then return 0 end
    local t = thick * thin * math.sin(math.pi * math.max(0, math.min(1, u))) ^ 0.7
    local rel = (R * 0.98 - d) / math.max(0.01, t)
    if rel < 0 or rel > 1 or t < 0.6 then return 0 end
    return rel < 0.22 and 1 or rel < 0.42 and 2 or rel < 0.62 and 3 or 4
  end)
end
for _, s in ipairs({ { "M", 11, 4 }, { "L", 16, 5.5 } }) do
  local list = {}
  for f = 1, 5 do
    local name = "slash" .. s[1] .. f
    PixelShapes.defineTones(name, slashFrame(s[2], s[3], f))
    list[f] = name
  end
  SEQ["slash" .. s[1]] = list
end

-- an ice spike standing on the ground, three heights
for i, h in ipairs({ 6, 11, 17 }) do
  local w = ({ 5, 7, 9 })[i]
  PixelShapes.defineTones("spike" .. i, grid(w, h, function(x, y)
    local half = (w / 2) * math.min(1, (y - 0.4) / (h * 0.8))
    local c = (w + 1) / 2
    local d = x - c
    if math.abs(d) > half then return 0 end
    if math.abs(d) > half - 1 or y == h then return 1 end
    return d < -0.5 and 3 or d < 0.6 and 4 or 2
  end))
end

SEQ.drop = { "dropL", "dropM", "dropM", "dropS" }
SEQ.flame = { "flameM", "flameL", "flameM", "flameS", "dot2" }
SEQ.ember = { "dot3", "dot2", "dot2", "dot1" }
SEQ.leaf = { "leaf1", "leaf2", "leaf3", "leaf4" }
SEQ.shard = { "shardL", "shardM", "shardM", "shardS" }
SEQ.rock = { "rockL", "rockM", "rockM", "rockS" }
SEQ.pebble = { "rockM", "rockS", "rockS" }
SEQ.glint = { "glint2", "glint3", "glint4", "glint3", "glint2", "glint1" }
SEQ.star = { "starL", "starL", "starM", "glint2" }
SEQ.starS = { "starM", "starM", "glint3", "glint2" }
SEQ.heart = { "heartS", "heartL", "heartL", "heartL", "heartS" }
SEQ.bubble = { "bubbleS", "bubbleM", "bubbleL", "bubbleL", "bubblePop" }
SEQ.sludge = { "sludgeL", "sludgeL", "sludgeM", "dot2" }
SEQ.feather = { "feather1", "feather2" }
SEQ.mite = { "mite1", "mite2" }
SEQ.wisp = { "wispS", "wispL", "wispL", "wispS", "dot2" }

return FxArt
