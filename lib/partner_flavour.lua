-- The partner's ability, shown while it stands with the player (pure; driven by
-- lib/follower_adapter.lua, which mirrors the state onto its renderer like a scene's):
--   Dancer            -- dances now and then (PMD Dance sheet; else turns about, hopping)
--   Truant / Comatose -- naps after a while standing still (zzz), up again when you move on
--   weather abilities -- livelier in its weather (Swift Swim in the rain ...): a brisker
--                        Idle and a happy double hop now and then
--   Natural Cure / Healer -- shakes off a status condition now and then as you walk
-- `step(env)` answers this tick's state (the shape a follower scene returns: dx, dy, facing,
-- moving, anim, animSpeed, animFallback, idleSpeed, zzz) or nil = nothing to show.
local V = ...
local Config = V.require("config")

local PartnerFlavour = {}
PartnerFlavour.__index = PartnerFlavour

PartnerFlavour.DANCER = { DANCER = true }
PartnerFlavour.NAPPER = { TRUANT = true, COMATOSE = true }
PartnerFlavour.CURER = { NATURAL_CURE = true, HEALER = true }
-- the weather each ability likes ("sun" = drought, or plain sunshine by day out of doors)
PartnerFlavour.WEATHER = {
  SWIFT_SWIM = "rain", RAIN_DISH = "rain", DRY_SKIN = "rain", HYDRATION = "rain",
  CHLOROPHYLL = "sun", SOLAR_POWER = "sun", LEAF_GUARD = "sun", FLOWER_GIFT = "sun",
  SLUSH_RUSH = "snow", ICE_BODY = "snow", SNOW_CLOAK = "snow",
  SAND_RUSH = "sand", SAND_VEIL = "sand", SAND_FORCE = "sand",
}

-- the engine's weather ids (src/core/game3/weather.lua, pokeemerald's)
local SUNNY, RAIN, SNOW, THUNDER, SAND, DROUGHT, DOWNPOUR = 2, 3, 4, 5, 8, 12, 13

--- The kind of weather the engine's id is ("rain" | "sun" | "snow" | "sand"), or nil.
--- Plain sunshine (2, most routes' everyday weather) counts as "sun" only when `sunlit`
--- (out of doors by day).
function PartnerFlavour.weatherKind(id, sunlit)
  id = tonumber(id)
  if id == RAIN or id == THUNDER or id == DOWNPOUR then return "rain" end
  if id == DROUGHT then return "sun" end
  if id == SUNNY then return sunlit and "sun" or nil end
  if id == SNOW then return "snow" end
  if id == SAND then return "sand" end
  return nil
end

--- Does `ability` like this weather kind?
function PartnerFlavour.likes(ability, kind)
  return kind ~= nil and ability ~= nil and PartnerFlavour.WEATHER[ability] == kind
end

function PartnerFlavour.new(cfg)
  return setmetatable({ cfg = cfg or Config.PARTNER_FLAVOUR, still = 0, steps = 0 }, PartnerFlavour)
end

--- Forget whatever it was doing (a new partner, a map change, a save loaded).
function PartnerFlavour:reset()
  self.still, self.mode, self.t, self.nextAt, self.ability = 0, nil, 0, nil, nil
end

local function between(rng, range)
  local lo, hi = range[1], range[2] or range[1]
  if hi <= lo then return lo end
  return lo + math.floor((rng and rng() or math.random()) * (hi - lo + 1))
end

-- a hop `t` ticks into one of `ticks`, `px` high (negative = up)
local function hop(t, ticks, px)
  if t < 0 or t >= ticks then return 0 end
  return -math.sin(t / ticks * math.pi) * px
end

--- The happy double hop, `t` ticks into it: its height (negative = up), or nil: it is over.
function PartnerFlavour.doubleHop(t, cfg)
  cfg = cfg or Config.PARTNER_FLAVOUR.weather
  if t >= cfg.hopTicks * cfg.hops then return nil end
  return hop(t % cfg.hopTicks, cfg.hopTicks, cfg.hopPx)
end

local TURN = { "down", "left", "up", "right" }

--- This tick's state. `env`: ability (its name), still (the partner and the player both
--- standing), busy (talking with it, a scene, its role away ...: nothing shows), weather
--- (PartnerFlavour.weatherKind), has(anim) (does its art have that animation), rng.
function PartnerFlavour:step(env)
  local cfg = self.cfg
  local ability = env.ability
  if ability ~= self.ability then self:reset() self.ability = ability end
  if env.busy or not env.still then
    -- (moving on: it starts over -- the first dance / hop / nap after the full wait again)
    self.still, self.mode, self.t, self.nextAt = 0, nil, 0, nil
    return nil
  end
  self.still = self.still + 1
  local has = env.has or function() return false end
  if PartnerFlavour.NAPPER[ability or ""] then
    if self.still < cfg.nap.after then return nil end
    self.mode = "nap"
    if has("sleep") then return { anim = "sleep", animSpeed = 1, zzz = "sleep" } end
    if has("nap") then return { anim = "nap", animSpeed = 1, zzz = "nap" } end
    -- no sleeping pose: it settles on its first Idle frame
    return { anim = "idle", animSpeed = 0, zzz = true }
  end
  if PartnerFlavour.DANCER[ability or ""] then
    local d = cfg.dance
    if self.mode == "dance" then
      self.t = self.t + 1
      if self.t >= d.ticks then
        self.mode, self.t = nil, 0
        self.nextAt = self.still + between(env.rng, d.every)
        return nil
      end
      if has("dance") then return { anim = "dance", animSpeed = 1 } end
      -- no Dance art: it turns about, hopping on each turn
      local k = math.floor(self.t / d.turnTicks)
      return { facing = TURN[k % #TURN + 1], dy = hop(self.t % d.turnTicks, d.turnTicks, d.hopPx) }
    end
    if self.still >= (self.nextAt or d.after) then
      self.mode, self.t = "dance", 0
      return self:_dancing(env)
    end
    return nil
  end
  local kind = PartnerFlavour.WEATHER[ability or ""]
  if kind and kind == env.weather then
    local w = cfg.weather
    local state = { idleSpeed = w.idleSpeed, dy = 0 }
    if self.mode ~= "hop" and self.still >= (self.nextAt or w.first) then
      self.mode, self.t = "hop", 0
    end
    if self.mode == "hop" then
      state.dy = PartnerFlavour.doubleHop(self.t, w) or 0
      self.t = self.t + 1
      if self.t >= w.hopTicks * w.hops then
        self.mode, self.t = nil, 0
        self.nextAt = self.still + between(env.rng, w.every)
      end
    end
    return state
  end
  return nil
end

-- (the first tick of a dance)
function PartnerFlavour:_dancing(env)
  local has = env.has or function() return false end
  if has("dance") then return { anim = "dance", animSpeed = 1 } end
  return { facing = TURN[1], dy = 0 }
end

--- A step the partner took (out of its ball). True when an ability shakes off its status
--- condition on this step (Natural Cure / Healer: every `cure.steps` steps, `cure.chance` %).
--- `hasStatus`: it has one to cure.
function PartnerFlavour:stepTaken(ability, hasStatus, rng)
  if not (ability and PartnerFlavour.CURER[ability]) or not hasStatus then
    self.steps = 0
    return false
  end
  local c = self.cfg.cure
  self.steps = self.steps + 1
  if self.steps < c.steps then return false end
  self.steps = 0
  local roll = rng and rng() or math.random()
  return roll * 100 < c.chance
end

return PartnerFlavour
