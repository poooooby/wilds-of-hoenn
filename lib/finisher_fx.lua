-- The look of a Battler's skirmish (lib/overworld_battle.lua, lib/eco_hunt.lua), matching the
-- TYPE of the move -- one look per type, Fairy included (type 18, which National Dex Gen 3
-- adds):
--   the move     power gathers in front of the attacker and flies over as a ball of it (a
--                rock is lobbed, lightning arcs across, wind and claws cross as a blade); a
--                move that makes contact is a dash with speed lines and dust at its feet;
--   the hit      a burst in the type's colours and a spray of it, sized by how well it landed;
--   the knockout a small show of its own: a fireball burning down to smoke, a splash falling
--                back to the ground, spikes of ice that shatter, a whirl of leaves ...;
--   the ground   a scorch, a puddle, rubble ... where the Pokemon stood, for a while.
--
-- Drawn in code from one kit of pixel art (lib/fx_art.lua: shapes in four tones, coloured by
-- the type's ramp) on whole pixels, as untagged field actors out of one shared image -- a
-- single batch, and gen3-hd-sprites spends no layer on it. A higher-level Pokemon's effects
-- reach farther and use bigger drawings (`FinisherFx.scale`); nothing is stretched.
--
-- `particles`, `hitParticles`, `moveParticles` and `markParts` are pure (tested): they answer
-- a list of parts and how many there are, relative to the body's centre (dy negative = up).
-- Given a list as `out` they refill it, so a fight draws without making garbage.
--   { "tone", shape, x, y, alpha, ramp, flip }        centred on (x, y)
--   { "hoop", radius, x, y, alpha, colour, width, flat }  a ring; flat = lying on the ground
--   { "streak", x1, y1, x2, y2, alpha, ramp }         a line, its head at (x2, y2) the brightest
--   { "bolt", x1, y1, x2, y2, alpha, ramp, seed }     a jagged line of lightning
local V = ...
local EnginePatch = V.require("engine_patch")
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")
local Config = V.require("config")
local HdField = V.require("hd_field")
V.require("mood_fx") -- registers its shapes with the shared image

local FinisherFx = {}

FinisherFx.TICKS = 56 -- the whole effect (the defeated Pokemon holds Config.OW_BATTLE.winPause
                      -- ticks, past the effect's peak, before it goes down)

local RAMP, SEQ, hash = FxArt.RAMP, FxArt.SEQ, FxArt.hash
local clamp01 = V.require("mathx").clamp01
local sin, cos, floor, max, min, pi = math.sin, math.cos, math.floor, math.max, math.min, math.pi

local FLOOR = 7 -- the ground under the body's centre: what falls lands (and bounces) here

-- ------------------------------------------------------------------ parts (pure)
-- `out.n` counts the parts; the entries are reused when `out` is

local function add(out, a, b, c, d, e, f, g, h)
  local n = out.n + 1
  out.n = n
  local p = out[n]
  if not p then p = {} out[n] = p end
  p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8] = a, b, c, d, e, f, g, h
  return p
end

local function start(out)
  out = out or {}
  out.n = 0
  return out
end

local function frameOf(seq, p) return seq[min(#seq, floor(p * #seq) + 1)] end

-- the burst of a blow landing: `size` "S" | "M" | "L" | "XL"
local BURST_AT = { 2, 5, 8, 11, 14 }
local function burst(out, age, ramp, size, x, y, delay)
  local t = age - (delay or 0)
  if t < 0 then return end
  for f = 1, 5 do
    if t < BURST_AT[f] then return add(out, "tone", SEQ["burst" .. size][f], x or 0, y or 0, 1, ramp) end
  end
end

-- a ring running out along the ground from the feet
local function shock(out, age, colour, maxR, life, delay, alpha)
  local t = age - (delay or 0)
  if t < 0 or t >= life then return end
  local p = t / life
  add(out, "hoop", 4 + (maxR - 4) * (1 - (1 - p) ^ 2), 0, FLOOR, (alpha or 0.9) * (p < 0.6 and 1 or (1 - p) / 0.4),
    colour, p < 0.4 and 2 or 1, true)
end

-- Things flung from (0, y0): `s` = { n, seq, ramp, life, speed = {lo, hi} px a tick at first,
-- from (px out it sets off at, 5), drag, gravity, angle (the middle, 0 = right, -pi/2 = up), spread, flat (y squash), delay,
-- stagger, seed, y0, bounce (hop where it lands), splash
-- (gone where it lands), turn (the frames repeat: a leaf turning over) }
local function spray(out, age, s, more)
  local n = s.n + (more or 0)
  for i = 1, n do
    local t = age - (s.delay or 0) - (s.stagger or 0) * (i - 1)
    local life = s.life * (0.75 + 0.4 * hash(i, s.seed))
    if t >= 0 and t < life then
      local a = (s.angle or 0) + ((i - 0.5) / n - 0.5 + (hash(i, s.seed + 1) - 0.5) / n * 1.4) * (s.spread or pi * 2)
      local v = s.speed[1] + (s.speed[2] - s.speed[1]) * hash(i, s.seed + 2)
      local c = s.drag or 0.06
      local d = (s.from or 5) + v * (1 - math.exp(-c * t)) / c
      local x = cos(a) * d
      local y = (s.y0 or 0) + sin(a) * d * (s.flat or 0.8) + 0.5 * (s.gravity or 0) * t * t
      -- each lands on a spot of its own, a little nearer or farther
      local ground = FLOOR - 4 + 10 * hash(i, s.seed + 3)
      local landed = (s.gravity or 0) > 0 and y > ground
      if landed then
        -- a hop off the ground, then it lies there (a drop is gone)
        y = s.bounce and ground - math.abs(sin((y - ground) * 0.22)) * max(0, 5 - (y - ground) * 0.25) or ground
      end
      if not (landed and s.splash) then
        local p = t / life
        local seq = s.seq
        local shape = s.turn and seq[floor(t / s.turn + i) % #seq + 1] or frameOf(seq, p)
        add(out, "tone", shape, x, y, p > 0.88 and 0.6 or 1, s.ramp, i % 2 == 0)
      end
    end
  end
end

-- `n` clouds rolling out (and up by `rise` px) as they grow and break up; `ramps`: the colours
-- one after another over a cloud's life (a fireball cooling to smoke)
local function clouds(out, age, s)
  for i = 1, s.n do
    local t = age - (s.delay or 0) - (s.stagger or 0) * (i - 1)
    local life = s.life * (0.8 + 0.35 * hash(i, s.seed))
    if t >= 0 and t < life then
      local p = t / life
      local a = (i - 0.5) / s.n * pi * 2 + hash(i, s.seed + 1) * 0.9
      local d = (s.from or 0) + s.reach * (0.65 + 0.5 * hash(i, s.seed + 2)) * (1 - (1 - p) ^ 2.4)
      local r = s.ramps and s.ramps[min(#s.ramps, floor(p * #s.ramps) + 1)] or s.ramp
      add(out, "tone", frameOf(s.seq, p), cos(a) * d, (s.y0 or 0) + sin(a) * d * (s.flat or 0.7) - (s.rise or 0) * p,
        s.alpha or 1, r, i % 2 == 0)
    end
  end
end

-- `n` things winding round the body as they rise from the feet to over the head, widening
local function whirl(out, age, s)
  for i = 1, s.n do
    local t = age - (s.delay or 0) - (s.stagger or 2) * (i - 1)
    if t >= 0 and t < s.life then
      local p = t / s.life
      local a = (i - 1) * (s.step or 2.4) + t * (s.spin or 0.26)
      local r = (s.r0 or 5) + ((s.r1 or 16) - (s.r0 or 5)) * p
      local seq = s.seq
      local shape = s.turn and seq[floor(t / s.turn + i) % #seq + 1] or frameOf(seq, p)
      add(out, "tone", shape, cos(a) * r, FLOOR - 1 - (s.height or 30) * p + sin(a) * r * 0.35, p > 0.9 and 0.6 or 1,
        s.ramp, cos(a) < 0)
    end
  end
end

-- `n` things floating up out of the body, swaying
local function float(out, age, s)
  for i = 1, s.n do
    local t = age - (s.delay or 0) - (s.stagger or 4) * (i - 1)
    if t >= 0 and t < s.life then
      local p = t / s.life
      local x = (hash(i, s.seed) - 0.5) * 2 * s.width
      add(out, "tone", frameOf(s.seq, p), x + sin(p * 6 + i * 2) * 2, (s.y0 or 2) - s.height * (0.8 + 0.4 * hash(i, s.seed + 1)) * p,
        p > 0.9 and 0.6 or 1, s.ramp)
    end
  end
end

-- little four-pointed stars opening and closing here and there
local function twinkles(out, age, s)
  for i = 1, s.n do
    local t = age - (s.delay or 0) - (s.stagger or 4) * (i - 1)
    if t >= 0 and t < s.life then
      add(out, "tone", frameOf(SEQ.glint, t / s.life), (hash(i, s.seed) - 0.5) * 2 * s.width,
        -4 + (hash(i, s.seed + 1) - 0.5) * 2 * s.height, 1, s.ramp)
    end
  end
end

-- a claw mark (or a blade of wind) sweeping across
local SLASH_AT = { 2, 4, 7, 10, 13 }
local function slash(out, age, ramp, size, x, y, delay, flip)
  local t = age - (delay or 0)
  if t < 0 then return end
  for f = 1, 5 do
    if t < SLASH_AT[f] then return add(out, "tone", SEQ["slash" .. size][f], x, y, 1, ramp, flip) end
  end
end

-- lightning from (x1, y1) to (x2, y2), a new path every few ticks, blinking
local function bolt(out, age, ramp, x1, y1, x2, y2, life, delay, seed)
  local t = age - (delay or 0)
  if t < 0 or t >= life or t % 5 == 4 then return end
  add(out, "bolt", x1, y1, x2, y2, t > life * 0.7 and 0.6 or 1, ramp, (seed or 1) + floor(t / 3) * 7)
end

--- The motions, for the other effect modules (lib/partner_fx.lua): each adds its parts to a list
--- opened with `FinisherFx.start`.
FinisherFx.start, FinisherFx.add = start, add
FinisherFx.burst, FinisherFx.shock, FinisherFx.whirl, FinisherFx.float, FinisherFx.twinkles = burst, shock, whirl, float, twinkles

-- ------------------------------------------------------------------ knockouts
-- shade = {r, g, b} on the defeated Pokemon; fade = it fades, not sinks; se = the engine's own
-- move sound (an SE_* name, played through the game's SFX volume); `big` = the size of the
-- main burst for the attacker's level
local WHITE = { 1, 1, 1 }
local PHANTOM = { { 0.24, 0.12, 0.42 }, { 0.66, 0.52, 0.94 }, WHITE, WHITE }

local RECIPES = {
  WATER = {
    se = "SE_M_WATERFALL",
    particles = function(out, age, big)
      -- a splash thrown up, falling back to the ground
      burst(out, age, RAMP.WATER, big)
      shock(out, age, RAMP.WATER[3], 28, 24)
      shock(out, age, RAMP.WATER[3], 22, 24, 9, 0.7)
      clouds(out, age, { n = 6, seq = SEQ.puffM, ramp = RAMP.WATER, life = 20, reach = 13, seed = 3, y0 = 4, flat = 0.4 })
      spray(out, age, { n = 16, seq = SEQ.drop, ramp = RAMP.WATER, life = 34, speed = { 1.6, 3.0 }, drag = 0.03,
        gravity = 0.16, angle = -pi / 2, spread = 2.5, flat = 1, seed = 5, delay = 1, splash = true })
    end,
  },
  FIRE = {
    se = "SE_M_FLAME_WHEEL",
    shade = { 1.0, 0.62, 0.45 },
    particles = function(out, age, big)
      -- a fireball cooling to smoke, embers going up from it
      burst(out, age, RAMP.FIRE, big)
      shock(out, age, RAMP.FIRE[3], 24, 18)
      clouds(out, age, { n = 8, seq = SEQ.puffL, life = 36, reach = 13, seed = 2, rise = 14, delay = 2,
        ramps = { RAMP.FIRE, RAMP.FIRE, RAMP.EMBER, RAMP.SMOKE, RAMP.SMOKE } })
      float(out, age, { n = 5, seq = SEQ.flame, ramp = RAMP.FIRE, life = 26, width = 11, height = 16, seed = 4, delay = 5, y0 = 5 })
      spray(out, age, { n = 10, seq = SEQ.ember, ramp = RAMP.FIRE, life = 42, speed = { 0.9, 2.0 }, drag = 0.05,
        gravity = -0.012, angle = -pi / 2, spread = 4.4, seed = 6, delay = 3 })
    end,
  },
  GRASS = {
    se = "SE_M_PETAL_DANCE",
    particles = function(out, age, big)
      -- a whirl of leaves
      burst(out, age, RAMP.GRASS, big)
      slash(out, age, RAMP.GRASS, "L", 2, -2, 2)
      slash(out, age, RAMP.GRASS, "L", -2, -2, 6, true)
      whirl(out, age, { n = 11, seq = SEQ.leaf, ramp = RAMP.GRASS, life = 34, turn = 4, r0 = 7, r1 = 21, height = 30, stagger = 1.6 })
      spray(out, age, { n = 7, seq = SEQ.leaf, ramp = RAMP.GRASS, life = 44, speed = { 1.0, 1.9 }, drag = 0.09,
        gravity = 0.012, turn = 6, seed = 8 })
    end,
  },
  ELECTRIC = {
    se = "SE_M_THUNDERBOLT",
    shade = { 1.0, 1.0, 0.55 },
    particles = function(out, age, big)
      -- lightning from the sky, then it crackles along the ground
      bolt(out, age, RAMP.ELECTRIC, 3, -52, 0, 4, 15, 0, 1)
      bolt(out, age, RAMP.ELECTRIC, -9, -50, -1, 4, 11, 6, 5)
      bolt(out, age, RAMP.ELECTRIC, 11, -48, 2, 4, 9, 12, 9)
      burst(out, age, RAMP.ELECTRIC, big, 0, 1)
      burst(out, age, RAMP.ELECTRIC, "M", 0, 3, 9)
      shock(out, age, RAMP.ELECTRIC[3], 26, 16)
      for i = 0, 3 do
        local a = i * pi / 2 + 0.6
        local d = 8 + (age - 8) * 0.5
        bolt(out, age, RAMP.ELECTRIC, cos(a) * d, 4 + sin(a) * d * 0.5, cos(a) * (d + 11), 4 + sin(a) * (d + 11) * 0.5, 20, 8 + i * 2, 20 + i)
      end
      spray(out, age, { n = 9, seq = SEQ.ember, ramp = RAMP.ELECTRIC, life = 26, speed = { 1.4, 2.8 }, drag = 0.1, seed = 3, gravity = 0.05, bounce = true })
    end,
  },
  ICE = {
    se = "SE_M_ICY_WIND",
    shade = { 0.62, 0.84, 1.0 },
    particles = function(out, age, big)
      -- ice shoots up out of the ground round it, stands, and shatters
      burst(out, age, RAMP.ICE, big)
      shock(out, age, RAMP.ICE[3], 24, 20)
      for i = 1, 6 do
        local t = age - (i % 3) * 2
        if t >= 0 and age < 27 then
          local a = (i - 0.5) / 6 * pi * 2 + 0.3
          local tall = i % 2 == 0 and 3 or 2
          local f = min(tall, 1 + floor(t / 2))
          local name = "spike" .. f
          local _, h = PixelShapes.size(name)
          add(out, "tone", name, cos(a) * 14, 7 + sin(a) * 5 - h / 2, 1, RAMP.ICE, i > 3)
        end
      end
      spray(out, age, { n = 14, seq = SEQ.shard, ramp = RAMP.ICE, life = 24, speed = { 1.0, 2.3 }, drag = 0.05,
        gravity = 0.13, angle = -pi / 2, spread = 4.2, seed = 9, delay = 27, bounce = true })
      twinkles(out, age, { n = 7, ramp = RAMP.ICE, life = 16, width = 20, height = 14, seed = 12, delay = 12, stagger = 5 })
    end,
  },
  GROUND = {
    se = "SE_M_EARTHQUAKE",
    particles = function(out, age, big)
      -- the ground heaves: a wall of dust runs out, clods come down
      burst(out, age, RAMP.GROUND, big, 0, 3)
      shock(out, age, RAMP.GROUND[1], 32, 22)
      shock(out, age, RAMP.GROUND[2], 26, 24, 8, 0.8)
      clouds(out, age, { n = 12, seq = SEQ.puffM, ramp = RAMP.GROUND, life = 30, reach = 24, from = 3, seed = 7, y0 = 6, flat = 0.45, rise = 3 })
      spray(out, age, { n = 11, seq = SEQ.pebble, ramp = RAMP.GROUND, life = 40, speed = { 1.5, 2.9 }, drag = 0.03,
        gravity = 0.17, angle = -pi / 2, spread = 2.3, flat = 1, seed = 11, bounce = true })
    end,
  },
  ROCK = {
    se = "SE_M_ROCK_THROW",
    particles = function(out, age, big)
      -- boulders come down on it one after another and burst
      burst(out, age, RAMP.ROCK, big)
      shock(out, age, RAMP.ROCK[2], 24, 18)
      for i = 0, 3 do
        local x = ({ -8, 7, -1, 12 })[i + 1]
        local t = age - i * 5
        if t >= 0 and t < 7 then
          add(out, "tone", "rockL", x, -40 + (44 * (t / 7) ^ 1.6), 1, RAMP.ROCK, i % 2 == 0)
        elseif t >= 7 then
          local u = t - 7
          if u < 14 then add(out, "tone", frameOf(SEQ.puffM, u / 14), x, 5 - u * 0.2, 1, RAMP.DUST) end
          for k = 1, 3 do
            local a = -pi / 2 + (k - 2) * 0.8 + (hash(k, i) - 0.5) * 0.5
            local v = 1.3 + hash(k, i + 4)
            local y = 4 + sin(a) * v * u + 0.09 * u * u
            if u < 22 then
              add(out, "tone", u < 9 and "rockM" or "rockS", x + cos(a) * v * min(u, 16), min(FLOOR, y), u > 18 and 0.6 or 1, RAMP.ROCK, k == 2)
            end
          end
        end
      end
    end,
  },
  FAIRY = {
    se = "SE_M_CHARM",
    shade = { 1.0, 0.82, 0.94 },
    particles = function(out, age, big)
      -- a burst of pink light, hearts and stars floating off it
      burst(out, age, RAMP.FAIRY, big)
      shock(out, age, RAMP.FAIRY[2], 24, 22)
      whirl(out, age, { n = 8, seq = SEQ.glint, ramp = RAMP.GOLD, life = 28, r0 = 9, r1 = 19, height = 26, stagger = 2, spin = 0.2 })
      float(out, age, { n = 6, seq = SEQ.heart, ramp = RAMP.FAIRY, life = 32, width = 14, height = 24, seed = 5, delay = 4, stagger = 3 })
      twinkles(out, age, { n = 8, ramp = RAMP.FAIRY, life = 14, width = 20, height = 16, seed = 14, delay = 3, stagger = 4 })
    end,
  },
  PSYCHIC = {
    se = "SE_M_PSYBEAM",
    shade = { 1.0, 0.72, 0.94 },
    particles = function(out, age, big)
      -- the air closes in on it, then rings of force roll out
      for i = 0, 1 do
        local t = age - i * 4
        if t >= 0 and t < 9 then add(out, "hoop", 22 - 19 * (t / 9), 0, -2, 0.55 + 0.45 * t / 9, RAMP.PSYCHIC[2], 2, false) end
      end
      burst(out, age, RAMP.PSYCHIC, big, 0, -2, 9)
      for i = 0, 2 do
        local t = age - 11 - i * 7
        if t >= 0 and t < 22 then
          local p = t / 22
          add(out, "hoop", 5 + 19 * (1 - (1 - p) ^ 2), 0, -2, p < 0.6 and 1 or (1 - p) / 0.4,
            RAMP.PSYCHIC[i == 1 and 3 or 2], 2, false)
        end
      end
      for i = 1, 5 do
        local t = age - 10
        if t >= 0 and t < 34 then
          local p = t / 34
          local a = i / 5 * pi * 2 + t * 0.16
          local r = 6 + 17 * sin(p * pi * 0.6)
          add(out, "tone", frameOf({ "orb2", "orb3", "orb3", "orb2", "dot2" }, p), cos(a) * r, -2 + sin(a) * r * 0.7, 1, RAMP.PSYCHIC)
        end
      end
    end,
  },
  GHOST = {
    se = "SE_M_NIGHTMARE",
    shade = { 0.62, 0.46, 0.82 }, fade = true,
    particles = function(out, age, big)
      -- shadows well up round it; something grins out of them
      burst(out, age, RAMP.GHOST, big)
      clouds(out, age, { n = 9, seq = SEQ.puffL, ramp = RAMP.GHOST, life = 34, reach = 16, seed = 6, rise = 10, stagger = 1 })
      whirl(out, age, { n = 7, seq = SEQ.wisp, ramp = RAMP.GHOST, life = 34, r0 = 16, r1 = 9, height = 30, stagger = 3, spin = 0.17, delay = 4 })
      local t = age - 10
      if t >= 0 and t < 36 then
        add(out, "tone", "ghost", sin(t * 0.18) * 3, -14 - t * 0.35, min(1, t / 6, (36 - t) / 10), PHANTOM)
      end
    end,
  },
  POISON = {
    se = "SE_M_TOXIC",
    shade = { 0.86, 0.62, 1.0 },
    particles = function(out, age, big)
      -- sludge splatters, fumes bubble up out of it
      burst(out, age, RAMP.POISON, big)
      clouds(out, age, { n = 7, seq = SEQ.puffM, ramp = RAMP.POISON, life = 30, reach = 15, seed = 13, rise = 8 })
      spray(out, age, { n = 12, seq = SEQ.sludge, ramp = RAMP.POISON, life = 34, speed = { 1.3, 2.5 }, drag = 0.04,
        gravity = 0.14, angle = -pi / 2, spread = 3.0, flat = 1, seed = 4 })
      float(out, age, { n = 8, seq = SEQ.bubble, ramp = RAMP.POISON, life = 26, width = 15, height = 22, seed = 7, delay = 6, stagger = 3 })
    end,
  },
  BUG = {
    se = "SE_M_STRING_SHOT",
    particles = function(out, age, big)
      -- two quick cuts, and a swarm boils out
      slash(out, age, RAMP.BUG, "L", 2, -2, 0)
      slash(out, age, RAMP.BUG, "L", -2, -2, 5, true)
      burst(out, age, RAMP.BUG, big, 0, 0, 3)
      whirl(out, age, { n = 12, seq = SEQ.mite, ramp = RAMP.BUG, life = 38, turn = 2, r0 = 5, r1 = 23, height = 26, stagger = 1, spin = 0.21, step = 1.9, delay = 5 })
      spray(out, age, { n = 8, seq = SEQ.ember, ramp = RAMP.BUG, life = 22, speed = { 1.2, 2.3 }, drag = 0.09, seed = 15, delay = 3 })
    end,
  },
  FLYING = {
    se = "SE_M_WING_ATTACK",
    particles = function(out, age, big)
      -- blades of wind cross it, feathers drift down after
      burst(out, age, RAMP.FLYING, big)
      slash(out, age, RAMP.FLYING, "L", 6, -4, 0)
      slash(out, age, RAMP.FLYING, "L", -6, -2, 4, true)
      slash(out, age, RAMP.FLYING, "L", 9, 0, 9)
      shock(out, age, WHITE, 28, 20, 2, 0.7)
      whirl(out, age, { n = 8, seq = SEQ.puffS, ramp = RAMP.FLYING, life = 22, r0 = 8, r1 = 22, height = 14, stagger = 2, spin = 0.3 })
      for i = 1, 6 do
        local t = age - 5 - i * 2
        local life = 38
        if t >= 0 and t < life then
          local p = t / life
          local a = i / 6 * pi * 2
          local d = 17 * (1 - (1 - min(1, p * 2.4)) ^ 2)
          add(out, "tone", SEQ.feather[floor(t / 8 + i) % 2 + 1], cos(a) * d + sin(t * 0.16 + i) * 4,
            -14 + sin(a) * d * 0.5 + 18 * p, p > 0.88 and 0.6 or 1, RAMP.FLYING, floor(t / 8 + i) % 4 > 1)
        end
      end
    end,
  },
  FIGHTING = {
    se = "SE_M_BRICK_BREAK",
    particles = function(out, age, big)
      -- a flurry: three blows, the last the hardest
      burst(out, age, RAMP.FIGHTING, "M", -7, -7)
      burst(out, age, RAMP.FIGHTING, "M", 7, -2, 5)
      burst(out, age, RAMP.FIGHTING, big, 0, -2, 10)
      shock(out, age, RAMP.FIGHTING[3], 28, 18, 10)
      for i = 1, 8 do
        local t = age - 10
        if t >= 0 and t < 11 then
          local a = (i - 0.5) / 8 * pi * 2
          local r0, r1 = 12 + t * 2.2, 18 + t * 2.4
          add(out, "streak", cos(a) * r0, -2 + sin(a) * r0 * 0.8, cos(a) * r1, -2 + sin(a) * r1 * 0.8, 1, RAMP.FIGHTING)
        end
      end
      spray(out, age, { n = 7, seq = SEQ.star, ramp = RAMP.NORMAL, life = 30, speed = { 1.4, 2.4 }, drag = 0.06,
        gravity = 0.07, seed = 2, delay = 10, bounce = true })
    end,
  },
  DRAGON = {
    se = "SE_M_DRAGON_RAGE",
    shade = { 0.72, 0.68, 1.0 },
    particles = function(out, age, big)
      -- a twister of blue fire climbs round it
      burst(out, age, RAMP.DRAGON, big)
      shock(out, age, RAMP.DRAGON[3], 28, 22)
      clouds(out, age, { n = 7, seq = SEQ.puffL, ramp = RAMP.DRAGON, life = 24, reach = 11, seed = 8, rise = 6 })
      whirl(out, age, { n = 9, seq = SEQ.flame, ramp = RAMP.DRAGON, life = 30, r0 = 14, r1 = 8, height = 36, stagger = 2.4, spin = 0.32, step = pi, delay = 2 })
      whirl(out, age, { n = 9, seq = SEQ.ember, ramp = RAMP.DRAGON, life = 30, r0 = 18, r1 = 13, height = 34, stagger = 2.4, spin = 0.32, step = pi + 0.5, delay = 5 })
    end,
  },
  DARK = {
    se = "SE_M_BITE",
    shade = { 0.48, 0.40, 0.58 },
    particles = function(out, age, big)
      -- darkness closes over it, three claws tear through
      for i = 1, 8 do
        local t = age - 14 - i % 3
        if t < 0 and age >= i % 3 then
          local p = (age - i % 3) / 14
          local a = i / 8 * pi * 2 + p * 1.4
          local r = 22 * (1 - p * p)
          add(out, "tone", frameOf(SEQ.fade, p), cos(a) * r, -2 + sin(a) * r * 0.7, 1, RAMP.DARK)
        end
      end
      for i = 0, 2 do slash(out, age, RAMP.DARK, "L", -7 + i * 7, -5 + i * 3, 2 + i * 3, true) end
      burst(out, age, RAMP.DARK, big, 0, 0, 14)
      clouds(out, age, { n = 8, seq = SEQ.puffL, ramp = RAMP.DARK, life = 32, reach = 17, seed = 5, rise = 5, delay = 15 })
      spray(out, age, { n = 7, seq = SEQ.ember, ramp = RAMP.DARK, life = 26, speed = { 1.0, 2.0 }, drag = 0.07, seed = 9, delay = 14, gravity = -0.01 })
    end,
  },
  STEEL = {
    se = "SE_M_VICEGRIP",
    shade = { 0.86, 0.90, 1.0 },
    particles = function(out, age, big)
      -- a gleam, and sparks showering off it
      burst(out, age, RAMP.STEEL, big)
      local t = age - 6
      if t >= 0 and t < 16 then
        add(out, "tone", ({ "glint3", "glint4", "glint5", "glint5", "glint5", "glint4", "glint3" })[floor(t / 16 * 7) + 1], 6, -9, 1, RAMP.STEEL)
      end
      for i = 0, 1 do
        local u = age - 1 - i * 8
        if u >= 0 and u < 18 then
          add(out, "hoop", 5 + 18 * (1 - (1 - u / 18) ^ 2), 0, -2, u < 11 and 1 or (18 - u) / 7, RAMP.STEEL[i == 0 and 4 or 2], 2, false)
        end
      end
      for i = 1, 14 do
        local u = age - 1 - (i % 4) * 3
        local a = -pi / 2 + (hash(i, 3) - 0.5) * 3.6
        local v = 1.7 + 1.5 * hash(i, 4)
        if u >= 0 and u < 24 then
          local function at(w) return cos(a) * v * w, -2 + sin(a) * v * w + 0.075 * w * w end
          local x1, y1 = at(max(0, u - 2.4))
          local x2, y2 = at(u)
          if y2 < FLOOR + 2 then add(out, "streak", x1, y1, x2, y2, 1, i % 3 == 0 and RAMP.STEEL or RAMP.GOLD) end
        end
      end
    end,
  },
  NORMAL = {
    se = "SE_M_TAKE_DOWN",
    particles = function(out, age, big)
      -- one solid thump: stars and dust
      burst(out, age, RAMP.NORMAL, big)
      shock(out, age, RAMP.NORMAL[3], 28, 20)
      clouds(out, age, { n = 9, seq = SEQ.puffM, ramp = RAMP.DUST, life = 28, reach = 19, from = 3, seed = 10, y0 = 6, flat = 0.4, rise = 2 })
      spray(out, age, { n = 7, seq = SEQ.starS, ramp = RAMP.NORMAL, life = 34, speed = { 1.6, 2.7 }, drag = 0.05,
        gravity = 0.08, angle = -pi / 2, spread = 4.4, seed = 1, bounce = true })
    end,
  },
}
FinisherFx.RECIPES = RECIPES

--- The recipe name for a type name / id ("WATER", 11, "FAIRY", 18 ...): unknown -> NORMAL.
function FinisherFx.kindFor(t)
  local name = EnginePatch.typeName and EnginePatch.typeName(t) or (type(t) == "string" and t:upper())
  return (name and RECIPES[name]) and name or "NORMAL"
end

function FinisherFx.recipe(kind) return RECIPES[kind] or RECIPES.NORMAL end

--- The colours of `kind` (lib/fx_art.lua: dark edge, mid, light, hot core).
function FinisherFx.ramp(kind) return RECIPES[kind] and RAMP[kind] or RAMP.NORMAL end

--- The sound effect for `kind` (an SE_* name; NORMAL's for an unknown kind).
function FinisherFx.soundFor(kind) return FinisherFx.recipe(kind).se end

-- the main burst for an effect drawn at size `k` (FinisherFx.scale)
local function burstSize(k) return (k or 1) >= 1.7 and "XL" or (k or 1) >= 1.25 and "L" or "M" end

--- The parts `age` ticks into `kind`'s knockout, drawn at size `k`. Pure.
function FinisherFx.particles(kind, age, k, out)
  out = start(out)
  age = max(0, floor(tonumber(age) or 0))
  if age < FinisherFx.TICKS then FinisherFx.recipe(kind).particles(out, age, burstSize(k)) end
  return out, out.n
end

-- ------------------------------------------------------------------ every hit
-- An ordinary blow: a burst in its move's colours and a small spray of it, sized by how well
-- it landed, as the real battle's hit sound picks: super effective bigger, with a ring along
-- the ground; not very effective small and grey; no effect just a puff of dust. A critical hit
-- is a second, white-hot burst behind the first and lines shooting out.
FinisherFx.HIT_TICKS = 20

-- per type: what is thrown off (`seq`), how it moves ("spray" out, "float" up, "slash": claw
-- marks instead, "bolt", "hoop") and what flies over when the move does not make contact
-- ("orb" | "lob" | "bolt" | "blade" | "hoop")
local SPARKS = {
  WATER = { seq = SEQ.drop, gravity = 0.10 },
  FIRE = { seq = SEQ.flame, gravity = -0.03 },
  GRASS = { seq = SEQ.leaf, turn = 3, fly = "blade" },
  ELECTRIC = { seq = SEQ.ember, move = "bolt", fly = "bolt" },
  ICE = { seq = SEQ.shard, gravity = 0.06 },
  GROUND = { seq = SEQ.pebble, gravity = 0.12, fly = "lob" },
  ROCK = { seq = SEQ.pebble, gravity = 0.12, fly = "lob" },
  FAIRY = { seq = SEQ.glint },
  PSYCHIC = { seq = SEQ.ember, move = "hoop", fly = "hoop" },
  GHOST = { seq = SEQ.wisp, move = "float" },
  POISON = { seq = SEQ.bubble, move = "float" },
  BUG = { seq = SEQ.ember, move = "slash" },
  FLYING = { seq = SEQ.feather, turn = 4, move = "slash", fly = "blade" },
  FIGHTING = { seq = SEQ.starS },
  DRAGON = { seq = SEQ.flame, gravity = -0.03 },
  DARK = { seq = SEQ.ember, move = "slash", fly = "blade" },
  STEEL = { seq = SEQ.glint },
  NORMAL = { seq = SEQ.starS },
}
FinisherFx.SPARKS = SPARKS

-- how a blow landed -> { pieces, speed, burst }
local POWER = {
  super = { 9, 1.25, "L" },
  normal = { 6, 1.0, "M" },
  weak = { 3, 0.6, "S" },
}

--- "super" | "normal" | "weak" | "immune" for an effectiveness multiplier (the engine's own
--- cut-offs, battle/anim_seq.lua effectiveness_se).
function FinisherFx.powerFor(eff)
  eff = tonumber(eff) or 1
  if eff == 0 then return "immune" end
  if eff >= 2 then return "super" end
  if eff < 1 then return "weak" end
  return "normal"
end

--- The engine's hit sound for an effectiveness multiplier, as the real battle plays it
--- (nil: a move with no effect plays none).
function FinisherFx.hitSound(eff)
  local p = FinisherFx.powerFor(eff)
  if p == "immune" then return nil end
  if p == "super" then return "SE_SUPER_EFFECTIVE" end
  if p == "weak" then return "SE_NOT_EFFECTIVE" end
  return "SE_EFFECTIVE"
end

local hitSpray = { speed = {} } -- (refilled per call: the draw makes no garbage)

--- The parts `age` ticks into an ordinary hit of `kind`, landed with `power`
--- (FinisherFx.powerFor), `crit` = a critical hit; `seed` varies the spray. Pure.
function FinisherFx.hitParticles(kind, age, power, crit, seed, out)
  out = start(out)
  age = max(0, floor(tonumber(age) or 0))
  if age >= FinisherFx.HIT_TICKS then return out, 0 end
  local s = SPARKS[kind] or SPARKS.NORMAL
  seed = tonumber(seed) or 1
  local h = hitSpray
  h.seq, h.ramp, h.n, h.life, h.turn, h.gravity, h.seed = SEQ.puffS, RAMP.GREY, 3, 16, nil, nil, seed
  h.speed[1], h.speed[2], h.drag, h.bounce = 0.4, 0.8, 0.08, false
  if power == "immune" then
    spray(out, age, h)
    return out, out.n
  end
  local pw = POWER[power] or POWER.normal
  local weak = power == "weak"
  local ramp = weak and RAMP.GREY or RAMP[kind] or RAMP.NORMAL
  if crit then
    -- behind it all: a white-hot flare and lines shooting out
    burst(out, age, RAMP.GOLD, "XL", 0, 0, 1)
    if age >= 2 and age < 12 then
      for i = 1, 6 do
        local a = (i - 0.5) / 6 * pi * 2 + 0.2
        local r0, r1 = 10 + age * 2, 17 + age * 2.2
        add(out, "streak", cos(a) * r0, sin(a) * r0 * 0.8, cos(a) * r1, sin(a) * r1 * 0.8, 1, RAMP.GOLD)
      end
    end
  end
  if power == "super" then shock(out, age, ramp[3], 22, 16, 1) end
  local move = not weak and s.move or nil
  if move == "slash" then
    slash(out, age, ramp, power == "super" and "L" or "M", 2, -2, 0)
    if power == "super" or crit then slash(out, age, ramp, "L", -3, 0, 4, true) end
  elseif move == "hoop" then
    for i = 0, power == "super" and 1 or 0 do
      local t = age - 2 - i * 5
      if t >= 0 and t < 13 then
        add(out, "hoop", 4 + (6 + pw[1]) * (1 - (1 - t / 13) ^ 2), 0, -1, t < 8 and 1 or (13 - t) / 5, ramp[2], 2, false)
      end
    end
  elseif move == "bolt" then
    for i = 1, power == "super" and 4 or 3 do
      local a = i * 2.2 + seed
      bolt(out, age, ramp, cos(a) * 3, sin(a) * 2, cos(a) * 15, sin(a) * 11, 13, i, seed * 9 + i * 13)
    end
  end
  burst(out, age, ramp, pw[3], 0, 0)
  h.ramp, h.n, h.seq, h.turn, h.gravity = ramp, pw[1], s.seq, s.turn, s.gravity
  h.life, h.drag = FinisherFx.HIT_TICKS - 3, 0.07
  h.speed[1], h.speed[2] = 0.8 * pw[2], 1.7 * pw[2]
  if move == "float" then h.gravity, h.speed[2] = -0.05, 1.2 * pw[2] end
  if move == "slash" or move == "hoop" or move == "bolt" then h.n = max(2, h.n - 3) end
  spray(out, age, h)
  return out, out.n
end

--- How far (px) a blow knocks the one it lands on away, `t` ticks after it: out at once, then
--- back; `heavy` = super effective or critical. Pure.
function FinisherFx.recoil(t, heavy)
  t = tonumber(t) or -1
  if t < 0 or t >= 12 then return 0 end
  local reach = heavy and 6 or 4
  if t < 2 then return reach * (t + 1) / 2 end
  return reach * (1 - (t - 1) / 11) ^ 2
end

-- ------------------------------------------------------------------ marks on the ground
-- Some knockouts leave a mark where the Pokemon stood, under the sprites, fading over
-- MARK_TICKS: a scorch, a puddle, a small crater, frost, rubble, a few leaves. Cosmetic
-- and never on water. Parts are centred on the tile's ground point.
FinisherFx.MARK_TICKS = 300
local MARK_FADE = 90 -- the last ticks fade it out

local SCORCH = { { 0.08, 0.06, 0.05 }, { 0.22, 0.15, 0.10 } }
local PUDDLE = { { 0.30, 0.56, 0.94 }, { 0.46, 0.72, 1.0 } }
local PIT = { { 0.30, 0.22, 0.13 }, { 0.50, 0.38, 0.23 } }
local FROST = { { 0.92, 0.98, 1.0 }, { 0.74, 0.90, 1.0 } }
local CUT = { { 0.24, 0.42, 0.10 }, { 0.62, 0.78, 0.28 }, { 0.90, 0.96, 0.58 } } -- pale: green vanishes on grass

local MARKS = {
  FIRE = function(out, a, age)
    add(out, "tone", "stain9", 0, 0, 0.6 * a, SCORCH)
    -- embers still glowing in it, for a while
    if age < 150 and age % 30 < 20 then
      add(out, "tone", "dot2", -4, -1, a * 0.9, RAMP.FIRE)
      add(out, "tone", "dot1", 5, 1, a * 0.9, RAMP.FIRE)
    end
    if age < 110 then
      local p = (age % 55) / 55
      add(out, "tone", frameOf(SEQ.puffS, p), 1 + sin(p * 5) * 2, -3 - 11 * p, 0.55 * a, RAMP.SMOKE)
    end
  end,
  WATER = function(out, a, age)
    add(out, "tone", "stain10", 0, 0, 0.55 * a, PUDDLE)
    add(out, "tone", "dot2", -4, -1, a * 0.9, RAMP.WATER)
    if age < 120 then
      local p = (age % 40) / 40
      add(out, "hoop", 2 + 6 * p, 1, 0, (1 - p) * a, RAMP.WATER[4], 1, true)
    end
  end,
  GROUND = function(out, a)
    add(out, "tone", "stain8", 0, 0, 0.7 * a, PIT)
    add(out, "tone", "rockS", -8, 0, a, RAMP.GROUND)
    add(out, "tone", "rockS", 8, -1, a, RAMP.GROUND, true)
    add(out, "tone", "dot2", 4, 3, a, RAMP.GROUND)
  end,
  ROCK = function(out, a)
    add(out, "tone", "rockM", -5, 0, a, RAMP.ROCK)
    add(out, "tone", "rockS", 4, 1, a, RAMP.ROCK, true)
    add(out, "tone", "rockS", 1, -2, a, RAMP.ROCK)
  end,
  ICE = function(out, a, age)
    add(out, "tone", "stain9", 0, 0, 0.6 * a, FROST)
    add(out, "tone", "spike1", -5, -3, a, RAMP.ICE)
    add(out, "tone", "shardS", 5, 0, a, RAMP.ICE)
    local t = age % 60
    if t < 14 then add(out, "tone", frameOf(SEQ.glint, t / 14), age % 120 < 60 and 4 or -3, -3, a, RAMP.ICE) end
  end,
  GRASS = function(out, a)
    add(out, "tone", "clip1", -5, 0, a, CUT)
    add(out, "tone", "clip1", 4, 1, a, CUT, true)
    add(out, "tone", "clip1", 0, -2, a, CUT)
    add(out, "tone", "leaf2", 1, 2, a, CUT)
  end,
}
FinisherFx.MARKS = MARKS

--- Does a `kind` knockout leave a mark?
function FinisherFx.leavesMark(kind) return MARKS[kind] ~= nil end

--- The mark's parts `age` ticks after the knockout (none for a kind without one, or once it
--- has faded). Pure.
function FinisherFx.markParts(kind, age, out)
  out = start(out)
  age = tonumber(age) or 0
  local f = MARKS[kind]
  if f and age >= 0 and age < FinisherFx.MARK_TICKS then
    f(out, min(1, age / 8, (FinisherFx.MARK_TICKS - age) / MARK_FADE), age)
  end
  return out, out.n
end

-- ------------------------------------------------------------------ the attacker
--- The parts `t` ticks into a turn whose blow lands at `windup`, relative to the attacker's
--- centre; (dx, dy) = from it to the target's (px), `lunge` = how far it leans in. A move that
--- does not make contact (the move row's own flag) gathers power in front of it, then sends it
--- over, landing as the blow does; a contact move is a dash. Pure.
function FinisherFx.moveParticles(kind, contact, t, windup, dx, dy, lunge, out)
  out = start(out)
  t, windup = tonumber(t) or 0, max(1, tonumber(windup) or 1)
  dx, dy = tonumber(dx) or 0, tonumber(dy) or 0
  if t < 0 or t > windup then return out, 0 end
  local s = SPARKS[kind] or SPARKS.NORMAL
  local ramp = RAMP[kind] or RAMP.NORMAL
  local p = t / windup
  local len = math.sqrt(dx * dx + dy * dy)
  local ux, uy = len > 0 and dx / len or 0, len > 0 and dy / len or 0
  if contact then
    if len == 0 then return out, 0 end
    local lean = (tonumber(lunge) or 7) * p
    -- speed lines beside the body, and dust kicked up where it set off
    for i = -1, 1 do
      local side = i * 6
      local bx, by = ux * (lean - 9) - uy * side, uy * (lean - 9) * 0.8 + ux * side - 1
      local l = 5 + 5 * p - math.abs(i) * 2
      if p > 0.35 then add(out, "streak", bx - ux * l, by - uy * l, bx, by, 1, ramp) end
    end
    for i = 0, 2 do
      local u = t - 2 - i * 4
      if u >= 0 and u < 12 then
        add(out, "tone", frameOf(SEQ.puffS, u / 12), -ux * (3 + u * 0.7) - uy * (i - 1) * 4,
          6 - uy * (3 + u * 0.5) + ux * (i - 1) * 2 - u * 0.15, 1, RAMP.DUST)
      end
    end
    return out, out.n
  end
  -- gathering: motes drawn in to a glow in front of it, growing
  local gx, gy = ux * 7, uy * 7 - 3
  local g = p / 0.4
  if p < 0.55 then
    for i = 1, 6 do
      local q = clamp01(p / 0.55 * 1.3 - i * 0.05)
      if q > 0 and q < 1 then
        local a = i * pi / 3 + q * 1.6
        local r = 15 * (1 - q)
        add(out, "tone", q < 0.6 and "dot3" or "dot2", gx + cos(a) * r, gy + sin(a) * r * 0.8, 1, ramp)
      end
    end
  end
  local fly = s.fly or "orb"
  if p < 0.4 then
    add(out, "tone", g < 0.35 and "orb1" or g < 0.7 and "orb2" or "orb3", gx, gy, 1, ramp)
    return out, out.n
  end
  if len == 0 then return out, out.n end
  -- over to the target
  local q = clamp01((p - 0.4) / 0.6)
  local arc = fly == "lob" and 15 or 3
  local function at(w) return gx + (dx - gx) * w, gy + (dy - gy) * w - arc * sin(pi * w) end
  local x, y = at(q)
  if fly == "bolt" then
    add(out, "bolt", gx, gy, x, y, 1, ramp, floor(t / 2) * 11 + 3)
    add(out, "tone", "orb2", x, y, 1, ramp)
  elseif fly == "hoop" then
    for i = 0, 2 do
      local w = q - i * 0.17
      if w > 0 then local hx, hy = at(w) add(out, "hoop", 6 - i, hx, hy, 1 - i * 0.25, ramp[2 + i % 2], 2, false) end
    end
  elseif fly == "blade" then
    add(out, "tone", "slashM2", x, y, 1, ramp, ux < 0)
  else
    local lob = fly == "lob"
    for i = 1, 3 do
      local w = q - i * 0.13
      if w > 0 then
        local bx, by = at(w)
        add(out, "tone", lob and SEQ.fade[i + 1] or frameOf(s.seq, i / 4), bx, by, 1, lob and RAMP.DUST or ramp)
      end
    end
    add(out, "tone", lob and "rockL" or (t % 4 < 2 and "orb4" or "orb3"), x, y, 1, ramp, lob and t % 6 < 3)
  end
  return out, out.n
end

--- The attacker's tint at `t` of a turn whose blow lands at `windup`: toward its type's
--- colour over the wind-up, back to none just after. nil when untinted.
function FinisherFx.auraShade(kind, t, windup)
  t, windup = tonumber(t) or 0, max(1, tonumber(windup) or 1)
  local k
  if t <= windup then k = t / windup else k = 1 - (t - windup) / 6 end
  if k <= 0 then return nil end
  local a, b = FinisherFx.ramp(kind)[2], FinisherFx.ramp(kind)[3]
  local m = 0.45 * min(1, k)
  return { 1 + ((a[1] + b[1]) / 2 - 1) * m, 1 + ((a[2] + b[2]) / 2 - 1) * m, 1 + ((a[3] + b[3]) / 2 - 1) * m }
end

-- ------------------------------------------------------------------ drawing
-- a line of whole pixels from its tail (x1, y1) to its head, which is the brightest
local function drawStreak(g, x1, y1, x2, y2, alpha, ramp)
  local n = max(math.abs(x2 - x1), math.abs(y2 - y1))
  if n < 1 then n = 1 end
  for i = 0, n do
    local q = i / n
    local x, y = floor(x1 + (x2 - x1) * q + 0.5), floor(y1 + (y2 - y1) * q + 0.5)
    PixelShapes.rect(g, x, y, 1, 1, ramp[q < 0.35 and 2 or q < 0.75 and 3 or 4], alpha)
  end
end

-- jagged: the way there in short legs, each knocked sideways; a dark edge, the colour, a hot core
local function drawBolt(g, x1, y1, x2, y2, alpha, ramp, seed)
  local dx, dy = x2 - x1, y2 - y1
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 2 then return end
  local legs = max(2, floor(len / 7 + 0.5))
  local nx, ny = -dy / len, dx / len
  local steep = math.abs(dy) > math.abs(dx)
  for pass = 1, 3 do
    local w = pass == 1 and 4 or pass == 2 and 2 or 1
    local c = ramp[pass == 1 and 1 or pass == 2 and 3 or 4]
    local off = pass == 1 and -1 or 0
    local px, py = x1, y1
    for i = 1, legs do
      local q = i / legs
      local side = i == legs and 0 or ((i % 2) * 2 - 1) * (1.5 + 3 * hash(i, seed))
      local qx, qy = x1 + dx * q + nx * side, y1 + dy * q + ny * side
      local n = max(1, floor(steep and math.abs(qy - py) or math.abs(qx - px)))
      for k = 0, n do
        local x, y = floor(px + (qx - px) * k / n + 0.5) , floor(py + (qy - py) * k / n + 0.5)
        if steep then PixelShapes.rect(g, x + off, y, w, 1, c, alpha) else PixelShapes.rect(g, x, y + off, 1, w, c, alpha) end
      end
      px, py = qx, qy
    end
  end
end

local ringRamp = {} -- (one tone: refilled per ring)

-- `k` = the size factor: every offset (and a ring's size) grows by it about (cx, cy); the
-- drawings keep their own pixels.
local function drawPart(g, p, cx, cy, k)
  local kind = p[1]
  if kind == "tone" then
    local w, h = PixelShapes.size(p[2])
    PixelShapes.drawTones(g, p[2], floor(cx + p[3] * k - w / 2 + 0.5), floor(cy + p[4] * k - h / 2 + 0.5), p[5], p[6], p[7])
  elseif kind == "hoop" then
    local flat = p[8]
    local r = floor(p[2] * k + 0.5)
    r = max(2, min(flat and FxArt.RING_MAX or FxArt.HOOP_MAX, r))
    local name
    if flat then name = (p[7] == 2 and r <= 24) and FxArt.RING2[r] or FxArt.RING[r] else name = FxArt.HOOP[r] end
    ringRamp[3] = p[6]
    local w, h = PixelShapes.size(name)
    PixelShapes.drawTones(g, name, floor(cx + p[3] * k - w / 2 + 0.5), floor(cy + p[4] * (flat and 1 or k) - h / 2 + 0.5), p[5], ringRamp)
  elseif kind == "streak" then
    drawStreak(g, cx + p[2] * k, cy + p[3] * k, cx + p[4] * k, cy + p[5] * k, p[6], p[7])
  elseif kind == "bolt" then
    drawBolt(g, cx + p[2] * k, cy + p[3] * k, cx + p[4] * k, cy + p[5] * k, p[6], p[7], p[8])
  end
end

--- Draws the first `n` (all) of a list of parts centred on screen (cx, cy), at size `k` (1), the
--- colour put back after. For the other effect modules too.
function FinisherFx.drawParts(g, parts, cx, cy, k, n)
  local r, gg, b, a = g.getColor()
  for i = 1, n or parts.n or #parts do drawPart(g, parts[i], cx, cy, k or 1) end
  g.setColor(r, gg, b, a)
end

--- How strong the battle effects (move, hit, knockout) look for a Pokemon of `level`:
--- Config.OW_BATTLE.fxScaleByLevel (straight lines between its points, held at the ends),
--- else -- no level, no table -- Config.OW_BATTLE.fxScale. Pure.
function FinisherFx.scale(level)
  local cfg = Config.OW_BATTLE or {}
  local knots, lv = cfg.fxScaleByLevel, tonumber(level)
  if lv and type(knots) == "table" and #knots > 0 then
    if lv <= knots[1][1] then return knots[1][2] end
    for i = 2, #knots do
      local a, b = knots[i - 1], knots[i]
      if lv <= b[1] then return a[2] + (b[2] - a[2]) * (lv - a[1]) / (b[1] - a[1]) end
    end
    return knots[#knots][2]
  end
  local k = tonumber(cfg.fxScale)
  return (k and k > 0) and k or 1
end

-- One actor per effect on the field, kept and refilled each frame; its draw works the parts
-- out into one list they all share.
local pool = {}
local scratch = {}
local function actorOf(kind, i, x, y, sortY, elevation, priority, draw)
  local key = kind .. i
  local a = pool[key]
  if not a then a = {} pool[key] = a end
  a.kind, a.i, a.elevation, a.oamPriority = kind, i, elevation or 3, priority
  a.sortY, a.x, a.y, a.draw = sortY, x, y, draw
  a.footX, a.footY = x, y + 8 -- (lib/voxel_cards.lua)
  return a
end

local function canDraw() return love and love.graphics and love.graphics.rectangle end

local function drawKo(a, camX, camY)
  if not canDraw() then return end
  local k = FinisherFx.scale(a.level)
  local parts, n = FinisherFx.particles(a.fx, a.age, k, scratch)
  FinisherFx.drawParts(love.graphics, parts, floor(a.x - camX), floor(a.y - camY), k / 1.35, n)
end

local function drawHit(a, camX, camY)
  if not canDraw() then return end
  local parts, n = FinisherFx.hitParticles(a.fx, a.age, a.power, a.crit, a.seed, scratch)
  FinisherFx.drawParts(love.graphics, parts, floor(a.x - camX), floor(a.y - camY), FinisherFx.scale(a.level) / 1.35, n)
end

local function drawMove(a, camX, camY)
  if not canDraw() then return end
  local parts, n = FinisherFx.moveParticles(a.fx, a.contact, a.age, a.windup, a.dx, a.dy, a.lunge, scratch)
  FinisherFx.drawParts(love.graphics, parts, floor(a.x - camX), floor(a.y - camY), 1, n)
end

local function drawMark(a, camX, camY)
  if not canDraw() then return end
  local parts, n = FinisherFx.markParts(a.fx, a.age, scratch)
  FinisherFx.drawParts(love.graphics, parts, floor(a.x - camX), floor(a.y - camY), 1, n)
end

--- A knockout as one field actor: the tile whose top-left is world (x, y), `age` ticks in, by a
--- Pokemon of `level`.
function FinisherFx.actor(kind, age, x, y, elevation, id, level)
  if (tonumber(age) or 0) >= FinisherFx.TICKS then return nil end
  local a = actorOf("ow_finisher_fx", 90900 + (tonumber(id) or 0), x + 8, y + 8, y + 96, elevation, 1, drawKo)
  a.fx, a.age, a.level = kind, age, level
  return a
end

--- An ordinary hit as one field actor (see FinisherFx.hitParticles).
function FinisherFx.hitActor(kind, age, x, y, power, crit, elevation, id, level, seed)
  if (tonumber(age) or 0) >= FinisherFx.HIT_TICKS then return nil end
  local a = actorOf("ow_hit_spark", 90950 + (tonumber(id) or 0), x + 8, y + 8, y + 95, elevation, 1, drawHit)
  a.fx, a.age, a.power, a.crit, a.level, a.seed = kind, age, power, crit, level, seed
  return a
end

--- The move's effects as one field actor round the attacker's tile (world x, y).
function FinisherFx.moveActor(kind, contact, t, windup, x, y, dx, dy, lunge, elevation, id, level)
  if (tonumber(t) or 0) > (tonumber(windup) or 0) then return nil end
  local a = actorOf("ow_move_fx", 90980 + (tonumber(id) or 0), x + 8, y + 8, y + 94, elevation, 1, drawMove)
  a.fx, a.contact, a.age, a.windup, a.dx, a.dy, a.lunge, a.level = kind, contact, t, windup, dx, dy, lunge, level
  return a
end

--- A knockout's mark on the ground as a field actor, under the sprites on its tile (world x, y).
function FinisherFx.markActor(kind, age, x, y, elevation, id)
  if not MARKS[kind] or (tonumber(age) or 0) >= FinisherFx.MARK_TICKS then return nil end
  -- a pipeline that stands everything up as solid cards (SuperVoxel69) cannot lay it flat
  if HdField.cards and not HdField.panels() then return nil end
  local a = actorOf("ow_ko_mark", 90990 + (tonumber(id) or 0), x + 8, y + 13, y - 0.5, elevation, nil, drawMark)
  a.fx, a.age = kind, age
  return a
end

return FinisherFx
