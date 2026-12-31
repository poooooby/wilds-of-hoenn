-- Run: lua tests/finisher_fx_unit_test.lua
-- lib/finisher_fx.lua: the Battler's knockout effects, one per type (Fairy included).
package.path = "./?.lua;./?/init.lua;" .. package.path

local failures = 0
local function check(cond, msg)
  if not cond then
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  else
    print("ok  " .. tostring(msg))
  end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

-- the Gen 3 type ids (battle/types.lua) + National Dex's Fairy (18)
local NAMES = { [0] = "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
  "MYSTERY", "FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY" }
local E = {
  typeName = function(t)
    if type(t) == "string" then return t:upper() end
    local n = NAMES[t]
    return (n and n ~= "MYSTERY") and n or "NORMAL"
  end,
}
local modules = {}
local V = {}
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  if name == "engine_patch" then modules[name] = E return E end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end
local FinisherFx = V.require("finisher_fx")
local PixelShapes = V.require("pixel_shapes")

-- every type has its own recipe
for id = 0, 18 do
  local name = NAMES[id]
  if name ~= "MYSTERY" then
    eq(FinisherFx.kindFor(id), name, "type " .. id .. " -> its own " .. name .. " finisher")
  end
end
eq(FinisherFx.kindFor(9), "NORMAL", "the ??? type (MYSTERY) reads as NORMAL")
eq(FinisherFx.kindFor("water"), "WATER", "a type NAME (the Game Boy games) works too")
eq(FinisherFx.kindFor("SOUND"), "NORMAL", "an unknown type -> NORMAL")
eq(FinisherFx.kindFor(nil), "NORMAL", "no type at all -> NORMAL")

-- the particles: pure, finite, only known shapes, over by TICKS
local everyKindDraws = true
for kind in pairs(FinisherFx.RECIPES) do
  local drew = false
  for age = 0, FinisherFx.TICKS - 1 do
    for _, p in ipairs(FinisherFx.particles(kind, age)) do
      drew = true
      if p[1] == "tone" then
        if not PixelShapes.get(p[2]) then
          check(false, kind .. " uses an unknown shape " .. tostring(p[2]))
        end
        for i = 3, 5 do
          if type(p[i]) ~= "number" or p[i] ~= p[i] or math.abs(p[i]) > 200 then
            check(false, kind .. " has a bad number at age " .. age)
          end
        end
      end
    end
  end
  if not drew then everyKindDraws = false check(false, kind .. " draws nothing") end
end
check(everyKindDraws, "every finisher draws")
-- nothing falls away from the Pokemon: every part stays within ~a tile below it (a strong
-- gravity once dropped Rock's rocks 50 px down, off the bottom of the view)
for kind in pairs(FinisherFx.RECIPES) do
  local low = -math.huge
  for age = 0, FinisherFx.TICKS - 1 do
    for _, p in ipairs(FinisherFx.particles(kind, age)) do
      if p[1] == "tone" and p[4] > low then low = p[4] end
    end
  end
  check(low <= 20, kind .. ": no part falls more than 20 px below the Pokemon (" .. math.floor(low) .. ")")
end
eq(#FinisherFx.particles("WATER", FinisherFx.TICKS), 0, "after TICKS: nothing")
local a1 = FinisherFx.particles("FIRE", 10)
local a2 = FinisherFx.particles("FIRE", 10)
check(#a1 == #a2 and a1[1][3] == a2[1][3], "particles are pure (same age, same parts)")
do
  -- a list handed back in is refilled: no new tables while a fight draws
  local list, n1 = FinisherFx.particles("WATER", 12)
  local first = list[1]
  local again, n2 = FinisherFx.particles("WATER", 30, 1, list)
  check(again == list and list[1] == first, "a list handed in is refilled, its parts reused")
  check(n1 ~= n2 and list.n == n2, "...`n` counts the parts that are live")
end

-- every finisher has its battle move sound
local soundsOk = true
for kind, r in pairs(FinisherFx.RECIPES) do
  if type(r.se) ~= "string" or not r.se:find("^SE_M_") then soundsOk = false check(false, kind .. " has no move sound") end
end
check(soundsOk, "every finisher has an engine move sound (SE_M_*)")
eq(FinisherFx.soundFor("WATER"), "SE_M_WATERFALL", "Water sounds like Waterfall")
eq(FinisherFx.soundFor("FAIRY"), "SE_M_CHARM", "Fairy sounds like Charm")
eq(FinisherFx.soundFor("SOUND"), FinisherFx.soundFor("NORMAL"), "an unknown kind sounds like NORMAL")

-- the look of a few
check(FinisherFx.recipe("GHOST").fade == true, "a Ghost knockout fades the Pokemon away")
check(FinisherFx.recipe("ICE").shade ~= nil, "an Ice knockout tints it icy")

-- ------- every hit: a small spark of the move's type, sized by how well it landed
eq(FinisherFx.powerFor(2), "super", "2x: super effective")
eq(FinisherFx.powerFor(4), "super", "4x too")
eq(FinisherFx.powerFor(1), "normal", "1x: normal")
eq(FinisherFx.powerFor(0.5), "weak", "0.5x: not very effective")
eq(FinisherFx.powerFor(0), "immune", "0x: no effect")
eq(FinisherFx.powerFor(nil), "normal", "unknown: normal")
eq(FinisherFx.hitSound(2), "SE_SUPER_EFFECTIVE", "the real battle's sounds: super effective")
eq(FinisherFx.hitSound(1), "SE_EFFECTIVE", "...normal")
eq(FinisherFx.hitSound(0.25), "SE_NOT_EFFECTIVE", "...not very effective")
eq(FinisherFx.hitSound(0), nil, "...and none for no effect")
local function count(parts, what)
  local n = 0
  for _, p in ipairs(parts) do if p[1] == what then n = n + 1 end end
  return n
end
local sparksOk = true
for kind in pairs(FinisherFx.RECIPES) do
  check(FinisherFx.SPARKS[kind] ~= nil, kind .. " has its own hit spark")
  for _, power in ipairs({ "super", "normal", "weak", "immune" }) do
    local drew = false
    for age = 0, FinisherFx.HIT_TICKS - 1 do
      for _, p in ipairs(FinisherFx.hitParticles(kind, age, power, age % 2 == 0)) do
        drew = true
        if p[1] == "tone" then
          if not PixelShapes.get(p[2]) then sparksOk = false check(false, kind .. " spark: unknown shape " .. p[2]) end
          if math.abs(p[3]) > 40 or math.abs(p[4]) > 30 then sparksOk = false check(false, kind .. " spark flies too far") end
        end
      end
    end
    if not drew then sparksOk = false check(false, kind .. " " .. power .. " hit draws nothing") end
  end
end
check(sparksOk, "every type's spark draws at every power, small and near the Pokemon")
local function shapesAt(kind, power, crit)
  local n = 0
  for age = 0, FinisherFx.HIT_TICKS - 1 do n = n + count(FinisherFx.hitParticles(kind, age, power, crit), "tone") end
  return n
end
check(shapesAt("WATER", "super") > shapesAt("WATER", "normal"), "a super-effective hit throws more")
check(shapesAt("WATER", "normal") > shapesAt("WATER", "weak"), "...a not-very-effective one fewer")
local FxArt = V.require("fx_art")
local function rampsOf(power)
  local seen = {}
  for age = 0, FinisherFx.HIT_TICKS - 1 do
    for _, p in ipairs(FinisherFx.hitParticles("FIRE", age, power)) do if p[1] == "tone" then seen[p[6]] = true end end
  end
  return seen
end
check(rampsOf("normal")[FxArt.RAMP.FIRE], "a Fire hit is in Fire's colours")
local weak, immune = rampsOf("weak"), rampsOf("immune")
check(weak[FxArt.RAMP.GREY] and not weak[FxArt.RAMP.FIRE], "a weak one greyed out")
check(immune[FxArt.RAMP.GREY] and not immune[FxArt.RAMP.FIRE], "no effect: a grey puff, none of the type")
check(rampsOf("super")[FxArt.RAMP.FIRE], "a super-effective one keeps them")
check(count(FinisherFx.hitParticles("WATER", 4, "normal", true), "streak") > 0
  and count(FinisherFx.hitParticles("WATER", 4, "normal"), "streak") == 0, "a critical hit shoots out lines of light")
eq(FinisherFx.recoil(-1), 0, "no knock before the blow")
check(FinisherFx.recoil(1) == 4 and FinisherFx.recoil(1, true) == 6, "a blow knocks it back, a heavy one farther")
check(FinisherFx.recoil(6) < FinisherFx.recoil(2) and FinisherFx.recoil(12) == 0, "...and it comes back to its place")
eq(#FinisherFx.hitParticles("WATER", FinisherFx.HIT_TICKS, "super"), 0, "a spark is over after HIT_TICKS")
check(FinisherFx.hitActor("WATER", 3, 0, 0, "super", true).kind == "ow_hit_spark", "the spark is a field actor")
eq(FinisherFx.hitActor("WATER", FinisherFx.HIT_TICKS, 0, 0, "super"), nil, "...gone when it is over")

-- ------- marks left on the ground
do
  for _, kind in ipairs({ "FIRE", "WATER", "GROUND", "ROCK", "ICE", "GRASS" }) do
    check(FinisherFx.leavesMark(kind), kind .. " leaves a mark")
    local parts = FinisherFx.markParts(kind, 40)
    local ok = #parts > 0
    for _, p in ipairs(parts) do
      if p[1] == "tone" and not PixelShapes.get(p[2]) then ok = false end
    end
    check(ok, "...drawn from known parts")
  end
  check(not FinisherFx.leavesMark("PSYCHIC"), "a Psychic knockout leaves none")
  eq(#FinisherFx.markParts("PSYCHIC", 40), 0, "...so nothing is drawn")
  local function alphaOf(age)
    local p = FinisherFx.markParts("WATER", age)[1]
    return p and p[5] or 0
  end
  check(alphaOf(2) < alphaOf(40), "a mark appears quickly")
  check(alphaOf(FinisherFx.MARK_TICKS - 10) < alphaOf(100), "...and fades out at the end")
  eq(#FinisherFx.markParts("WATER", FinisherFx.MARK_TICKS), 0, "...gone after MARK_TICKS")
  local a = FinisherFx.markActor("FIRE", 10, 32, 48, 3, 1)
  check(a and a.kind == "ow_ko_mark" and a.sortY < 48, "a mark sorts under the sprites on its tile")
  eq(FinisherFx.markActor("PSYCHIC", 10, 32, 48), nil, "no actor for a kind without a mark")
end

-- ------- the attacker: gathering particles, a projectile or a lunge trail, a glow
do
  local W = 10
  local okMove = true
  for kind in pairs(FinisherFx.RECIPES) do
    for _, contact in ipairs({ true, false }) do
      for t = 0, W do
        for _, p in ipairs(FinisherFx.moveParticles(kind, contact, t, W, 16, 0, 7)) do
          if p[1] == "tone" and not PixelShapes.get(p[2]) then okMove = false check(false, kind .. ": unknown shape " .. p[2]) end
          for i = 3, 5 do
            if p[1] == "tone" and (type(p[i]) ~= "number" or p[i] ~= p[i]) then okMove = false check(false, kind .. ": bad number") end
          end
        end
      end
    end
  end
  check(okMove, "every type's move effect uses known shapes and finite numbers, contact or not")
  local function far(contact, t)
    local best = 0
    for _, p in ipairs(FinisherFx.moveParticles("WATER", contact, t, W, 16, 0, 7)) do
      if p[1] == "tone" and p[3] > best then best = p[3] end
    end
    return best
  end
  check(far(false, W) >= 15, "a ranged move's projectile reaches the target as the blow lands")
  local glow
  for _, p in ipairs(FinisherFx.moveParticles("WATER", false, 2, W, 16, 0, 7)) do
    if p[1] == "tone" and p[2]:find("^orb") then glow = p end
  end
  check(glow and glow[3] < 9, "...and gathers in front of the attacker first")
  check(far(true, W) <= 8, "a contact move throws nothing across: only its trail, behind the lunge")
  local function kinds(kind, contact, t)
    local dust, own, streaks = false, false, 0
    for _, p in ipairs(FinisherFx.moveParticles(kind, contact, t, W, 16, 0, 7)) do
      if p[1] == "streak" then streaks = streaks + 1 end
      if p[1] == "tone" and p[6] == FxArt.RAMP.DUST then dust = true end
      if p[1] == "tone" and p[6] == FxArt.RAMP[kind] then own = true end
    end
    return dust, own, streaks
  end
  local dust, own, streaks = kinds("FIRE", true, 8)
  check(dust and streaks == 3 and not own, "a contact move is a dash: speed lines and dust, nothing gathered")
  dust, own, streaks = kinds("FIRE", false, 3)
  check(own and not dust and streaks == 0, "a ranged one gathers its type's glow")
  eq(#FinisherFx.moveParticles("WATER", false, W + 1, W, 16, 0, 7), 0, "nothing after the blow")
  local ring = false
  for _, p in ipairs(FinisherFx.moveParticles("PSYCHIC", false, W, W, 16, 0, 7)) do
    if p[1] == "hoop" and p[3] > 10 then ring = true end
  end
  check(ring, "a Psychic projectile is a ring flying over")
  eq(FinisherFx.auraShade("FIRE", 0, W), nil, "no glow before the wind-up begins")
  local mid, peak = FinisherFx.auraShade("FIRE", 5, W), FinisherFx.auraShade("FIRE", W, W)
  check(mid and peak and peak[3] < mid[3] and mid[3] < 1, "the attacker glows warmer toward the blow (Fire)")
  eq(FinisherFx.auraShade("FIRE", W + 7, W), nil, "...and is back to normal just after it")
  check(FinisherFx.moveActor("WATER", false, 3, W, 0, 0, 16, 0, 7).kind == "ow_move_fx", "it is a field actor")
  eq(FinisherFx.moveActor("WATER", false, W + 1, W, 0, 0, 16, 0, 7), nil, "...gone after the blow")
end

-- ------- size: the battle effects draw at Config.OW_BATTLE.fxScale
do
  local OW = V.require("config").OW_BATTLE
  eq(FinisherFx.scale(), OW.fxScale, "the effects' size is the config's fxScale")
  check(OW.fxScale > 1, "...bigger than the first cut (the slower turns leave room)")
  local was = OW.fxScale
  OW.fxScale = 0
  eq(FinisherFx.scale(), 1, "a bad size falls back to 1")
  OW.fxScale = was
  -- the projectile still lands on the target at any size: moveActor hands the travel in
  -- divided by the size, and the draw multiplies every offset back by it
  local k, W = FinisherFx.scale(), 10
  local tip
  for _, p in ipairs(FinisherFx.moveParticles("FIRE", false, W, W, 16 / k, 0, 7 / k)) do
    if p[1] == "tone" and p[5] == 1 then tip = p end
  end
  check(tip and math.abs(tip[3] * k - 16) < 1e-9, "a projectile drawn at size " .. k .. " lands on the target")
end

-- the actor: built, drawn headless without trouble, gone after TICKS
local a = FinisherFx.actor("WATER", 5, 32, 48, 3, 0)
check(a and a.kind == "ow_finisher_fx" and a.oamPriority == 1, "the actor is a plain field actor over the map")
eq(FinisherFx.actor("WATER", FinisherFx.TICKS, 0, 0), nil, "no actor once it is over")
local calls = 0
local function drawn(actor) actor.draw(actor, 0, 0) end
love = { graphics = setmetatable({ getColor = function() return 1, 1, 1, 1 end }, {
  __index = function() return function() calls = calls + 1 end end }) }
for kind in pairs(FinisherFx.RECIPES) do
  local ok, err = pcall(function()
    drawn(FinisherFx.actor(kind, 6, 32, 48))
    drawn(FinisherFx.hitActor(kind, 4, 32, 48, "weak", true))
    drawn(FinisherFx.moveActor(kind, false, 6, 10, 32, 48, 16, 0, 7))
    drawn(FinisherFx.moveActor(kind, true, 6, 10, 32, 48, 16, 0, 7))
    local m = FinisherFx.markActor(kind, 30, 32, 48)
    if m then drawn(m) end
  end)
  if not ok then check(false, kind .. " draw errors: " .. tostring(err)) end
end
check(calls > 0, "every finisher draws (pixel by pixel without image support)")
love = nil

-- ------- size by the attacker's level (Config.OW_BATTLE.fxScaleByLevel)
do
  local function near(a, b) return math.abs(a - b) < 1e-9 end
  for _, pt in ipairs({ { 1, 1.15 }, { 15, 1.35 }, { 30, 1.5 }, { 50, 1.75 }, { 75, 2.0 }, { 100, 2.2 } }) do
    check(near(FinisherFx.scale(pt[1]), pt[2]), ("Lv %d: %.2fx (got %.3f)"):format(pt[1], pt[2], FinisherFx.scale(pt[1])))
  end
  check(near(FinisherFx.scale(40), 1.625), "between the points: a straight line (Lv 40 -> 1.625x)")
  check(FinisherFx.scale(20) < FinisherFx.scale(60) and FinisherFx.scale(60) < FinisherFx.scale(90), "higher level, bigger effects")
  eq(FinisherFx.scale(0), 1.15, "below Lv 1: held at the first point")
  eq(FinisherFx.scale(120), 2.2, "past Lv 100 (a modded level cap): held at the last")
  eq(FinisherFx.scale(nil), V.require("config").OW_BATTLE.fxScale, "no level known: the plain fxScale")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("finisher_fx_unit_test: all passed")
