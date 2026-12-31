-- Little touches on your partner, made of the same pixel art and motions as the Battler's
-- effects (lib/finisher_fx.lua, lib/fx_art.lua):
--
--   levelUp     rings of gold light climbing it, stars winding up round them, when a Battler
--               win levels it up
--   evolveGlow  sparkles drifting up round it, now and then, while it is ready to evolve
--   typePuff    a soft puff of its own type (flames, droplets, leaves ...) -- while you Pet /
--               Play / Talk with it, and, with the Type Aura option, slowly while it walks
--
-- Every `*Parts` function is pure (tested): parts relative to the body's centre.
local V = ...
local FinisherFx = V.require("finisher_fx")
local FxArt = V.require("fx_art")
local EnginePatch = V.require("engine_patch")

local PartnerFx = {}

PartnerFx.LEVEL_TICKS = 60
PartnerFx.EVOLVE_PERIOD = 120 -- ticks per drift of evolve sparkles
PartnerFx.PUFF_PERIOD = 45    -- ticks between puffs while you interact with it
PartnerFx.AURA_PERIOD = 200   -- ... and with the Type Aura option, while it is out

local RAMP, SEQ = FxArt.RAMP, FxArt.SEQ
-- what a `*Parts` call answers when nothing shows: shared and READ ONLY (callers only read
-- and draw parts; a frame with nothing to show builds no list)
local EMPTY = { n = 0 }

--- The partner's type kind (a FinisherFx kind): its first type, or its second when the first
--- is Normal (a Pidgey reads as Flying). nil when unknown.
function PartnerFx.kindFor(species)
  if not EnginePatch.speciesTypes then return nil end
  local a, b = EnginePatch.speciesTypes(species)
  if a == nil then return nil end
  local ka, kb = FinisherFx.kindFor(a), b and FinisherFx.kindFor(b) or nil
  if ka == "NORMAL" and kb and kb ~= "NORMAL" then return kb end
  return ka
end

local STARS = { n = 9, seq = SEQ.glint, ramp = RAMP.GOLD, life = 32, r0 = 13, r1 = 9, height = 36, stagger = 2.5, spin = 0.24 }
local POPS = { n = 5, ramp = RAMP.GOLD, life = 14, width = 14, height = 16, seed = 3, delay = 26, stagger = 5 }

--- `age` ticks into the level-up flourish.
function PartnerFx.levelUpParts(age)
  age = tonumber(age) or 0
  if age < 0 or age >= PartnerFx.LEVEL_TICKS then return EMPTY end
  local out = FinisherFx.start()
  FinisherFx.shock(out, age, RAMP.GOLD[3], 24, 20)
  -- three rings of light climbing from the feet to over the head
  for i = 0, 2 do
    local t = age - i * 7
    if t >= 0 and t < 26 then
      local p = t / 26
      FinisherFx.add(out, "hoop", 13 - 3 * p, 0, 7 - 32 * (1 - (1 - p) ^ 2), p < 0.6 and 1 or (1 - p) / 0.4,
        RAMP.GOLD[i == 1 and 4 or 3], 2, true)
    end
  end
  FinisherFx.whirl(out, age, STARS)
  FinisherFx.twinkles(out, age, POPS)
  return out
end

local DRIFT = { n = 5, seq = SEQ.glint, ramp = RAMP.GOLD, life = 44, width = 11, height = 22, seed = 5, stagger = 9, y0 = 5 }

--- `age` ticks into being ready to evolve (it repeats every EVOLVE_PERIOD).
function PartnerFx.evolveParts(age)
  local out = FinisherFx.start()
  local t = (tonumber(age) or 0) % PartnerFx.EVOLVE_PERIOD
  FinisherFx.float(out, t, DRIFT)
  if t < 26 then FinisherFx.shock(out, t, RAMP.GOLD[3], 13, 26, 0, 0.6) end
  return out
end

--- A soft puff of `kind` `age` ticks into a cycle of `period` ticks (one puff each cycle).
function PartnerFx.typePuffParts(kind, age, period)
  period = period or PartnerFx.PUFF_PERIOD
  local t = (tonumber(age) or 0) % period
  if t >= 30 then return EMPTY end
  local out = FinisherFx.start()
  local s = FinisherFx.SPARKS[kind] or FinisherFx.SPARKS.NORMAL
  local ramp = FinisherFx.ramp(kind)
  for i = 0, 2 do
    local u = t - i * 5
    if u >= 0 and u < 20 then
      local q = u / 20
      local side = (i - 1) * 7
      local shape = s.turn and s.seq[math.floor(u / 5) % #s.seq + 1] or s.seq[math.min(#s.seq, math.floor(q * #s.seq) + 1)]
      FinisherFx.add(out, "tone", shape, side + math.sin(q * 4 + i) * 2, -1 - 13 * q, q > 0.8 and 0.6 or 0.95, ramp, i == 2)
    end
  end
  return out
end

--- Two lists of parts as one (either may be nil).
function PartnerFx.join(a, b)
  if not (a and a.n > 0) then return b end
  if not (b and b.n > 0) then return a end
  local n = a.n
  for i = 1, b.n do a[n + i] = b[i] end
  a.n = n + b.n
  return a
end

local function draw(a, camX, camY)
  if not (love and love.graphics and love.graphics.rectangle) then return end
  FinisherFx.drawParts(love.graphics, a.parts, math.floor(a.x - camX), math.floor(a.y - camY))
end

--- A field actor drawing `parts` round the body whose tile top-left is world (x, y),
--- `lift` = its height (the body's centre is half of it above the ground point).
function PartnerFx.actor(parts, x, y, lift, elevation, id)
  if #parts == 0 then return nil end
  return {
    kind = "ow_partner_fx", elevation = elevation or 3, oamPriority = 1, parts = parts,
    sortY = y + 93, x = x + 8, y = y + 15 - (tonumber(lift) or 16) / 2,
    footX = x + 8, footY = y + 16, i = 90970 + (tonumber(id) or 0), draw = draw,
  }
end

return PartnerFx
