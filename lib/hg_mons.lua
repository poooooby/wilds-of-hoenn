-- HeartGold / SoulSilver Pokemon as the rest of this mod knows them (lib/engine_hg.lua).
--
-- The DS engine keeps a party member as a small "record" (pid, a list of six IVs, PP by move
-- id, status words) and works the stats out when a battle needs them. Everything in lib/ was
-- written against Gen 3's party table, so each record gets ONE stand-in here that reads and
-- writes the record under Gen 3's names. The stand-in is kept as long as the record lives:
-- callers compare them by identity.
local V = ...
local HgMons = {}

local G = "src.core.game4."
local cache = {}
local function load(path)
  local hit = cache[path]
  if hit ~= nil then return hit or nil end
  local ok, m = pcall(require, path)
  cache[path] = ok and type(m) == "table" and m or false
  return cache[path] or nil
end
HgMons.load = load

-- the running game: { game, cart, player } from lib/engine_hg.lua
HgMons.host = function() return nil end
local function host()
  local game = HgMons.host()
  if game then return game, game.cart, game.player end
end


-- ------- species ------------------------------------------------------------------

local LAST = 493 -- the cartridge's own; one a mod adds (WoobleDex) has a number past 551

--- Is there such a species here: the cartridge's, or one a mod added?
function HgMons.known(species)
  species = tonumber(species)
  if not species or species < 1 then return false end
  if species <= LAST then return true end
  local Species = load(G .. "Species")
  return Species ~= nil and type(Species.known) == "function" and Species.known(species) == true
end

--- Its National Pokedex number (a form has its base's), or nil.
function HgMons.national(species)
  species = tonumber(species)
  if not HgMons.known(species) then return nil end
  if species <= LAST then return species end
  local _, cart = host()
  local ok, dex = pcall(load(G .. "Species").national, cart, species)
  return ok and tonumber(dex) or species
end

--- The added species by National number, from `list` (the Pokedex's order, where a species comes
--- before its forms). Pure but for `national(id)` (tested).
function HgMons.byNational(list, national)
  local out = {}
  for _, id in ipairs(list) do
    local dex = national(id)
    if dex and not out[dex] then out[dex] = id end
  end
  return out
end

local byDex, byDexCart
--- The species with this National Pokedex number: the cartridge's own, or one a mod added.
function HgMons.speciesFor(dex)
  dex = tonumber(dex)
  if not dex or dex < 1 then return nil end
  if dex <= LAST then return dex end
  local Species = load(G .. "Species")
  local _, cart, player = host()
  if not (Species and type(Species.list) == "function" and cart) then return nil end
  if byDexCart ~= cart then
    local ok, map = pcall(function() return HgMons.byNational(Species.list(cart), HgMons.national) end)
    if not ok then return nil end
    if not player then return map[dex] end -- (mods may still be adding theirs)
    byDex, byDexCart = map, cart
  end
  return byDex[dex]
end

local personals = {}
--- The species' personal data (a/0/0/2): byte 1 HP, Attack, Defense, Speed, Sp. Atk, Sp. Def;
--- 7, 8 types; 13-16 held items; 17 gender ratio; 21, 22 egg groups; 23, 24 abilities.
local function personal(species)
  species = tonumber(species)
  if not HgMons.known(species) then return nil end
  local hit = personals[species]
  if hit then return hit end
  local _, cart = host()
  if not cart then return nil end
  local ok, data = pcall(cart.member, cart, "a/0/0/2", species)
  if not (ok and type(data) == "string" and #data >= 24) then return nil end
  personals[species] = data
  return data
end
HgMons.personal = personal

function HgMons.types(species)
  local d = personal(species)
  if not d then return 0, 0 end
  return d:byte(7), d:byte(8)
end

function HgMons.eggGroups(species)
  local d = personal(species)
  if not d then return nil end
  return d:byte(21), d:byte(22)
end

function HgMons.baseStatTotal(species)
  local d = personal(species)
  if not d then return nil end
  local n = 0
  for i = 1, 6 do n = n + d:byte(i) end
  return n
end

local TYPES = {
  [0] = "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
  [10] = "FIRE", [11] = "WATER", [12] = "GRASS", [13] = "ELECTRIC", [14] = "PSYCHIC",
  [15] = "ICE", [16] = "DRAGON", [17] = "DARK", [18] = "FAIRY", -- (the last one: WoobleDex's)
}
function HgMons.typeName(t)
  if type(t) == "string" then
    t = t:upper()
    return (t == "" or t == "???" or t == "MYSTERY") and "NORMAL" or t
  end
  return TYPES[tonumber(t) or 0] or "NORMAL"
end

local heights
--- Decimetres, from the Pokedex's own table (one u32 a species).
function HgMons.heightDm(species)
  species = HgMons.national(species)
  if not species then return nil end
  if species > LAST then return V.require("newer_heights")(species) end
  if not heights then
    local _, cart = host()
    if not cart then return nil end
    local ok, data = pcall(cart.member, cart, "a/2/1/4", 0)
    if not (ok and type(data) == "string") then return nil end
    heights = data
  end
  local at = species * 4
  local a, b = heights:byte(at + 1, at + 2)
  local h = a and a + b * 256 or 0
  return h > 0 and h or nil
end

function HgMons.gender(species, pid)
  local d = personal(species)
  if not d then return nil end
  local ratio = d:byte(17)
  if ratio == 255 then return "U" end
  return (ratio == 254 or (tonumber(pid) or 0) % 256 < ratio) and "F" or "M"
end

function HgMons.speciesName(species)
  local game = host()
  local ok, name = pcall(function() return game.dialogue:message(237, species) end)
  return ok and type(name) == "string" and name ~= "" and name or nil
end

-- Gen 4's ability numbers, by the names the rest of the mod uses.
local ABILITIES = {}
do
  local n = 0
  for name in ([[STENCH DRIZZLE SPEED_BOOST BATTLE_ARMOR STURDY DAMP LIMBER SAND_VEIL STATIC VOLT_ABSORB
    WATER_ABSORB OBLIVIOUS CLOUD_NINE COMPOUND_EYES INSOMNIA COLOR_CHANGE IMMUNITY FLASH_FIRE SHIELD_DUST OWN_TEMPO
    SUCTION_CUPS INTIMIDATE SHADOW_TAG ROUGH_SKIN WONDER_GUARD LEVITATE EFFECT_SPORE SYNCHRONIZE CLEAR_BODY
    NATURAL_CURE LIGHTNING_ROD SERENE_GRACE SWIFT_SWIM CHLOROPHYLL ILLUMINATE TRACE HUGE_POWER POISON_POINT
    INNER_FOCUS MAGMA_ARMOR WATER_VEIL MAGNET_PULL SOUNDPROOF RAIN_DISH SAND_STREAM PRESSURE THICK_FAT EARLY_BIRD
    FLAME_BODY RUN_AWAY KEEN_EYE HYPER_CUTTER PICKUP TRUANT HUSTLE CUTE_CHARM PLUS MINUS FORECAST STICKY_HOLD
    SHED_SKIN GUTS MARVEL_SCALE LIQUID_OOZE OVERGROW BLAZE TORRENT SWARM ROCK_HEAD DROUGHT ARENA_TRAP VITAL_SPIRIT
    WHITE_SMOKE PURE_POWER SHELL_ARMOR AIR_LOCK TANGLED_FEET MOTOR_DRIVE RIVALRY STEADFAST SNOW_CLOAK GLUTTONY
    ANGER_POINT UNBURDEN HEATPROOF SIMPLE DRY_SKIN DOWNLOAD IRON_FIST POISON_HEAL ADAPTABILITY SKILL_LINK HYDRATION
    SOLAR_POWER QUICK_FEET NORMALIZE SNIPER MAGIC_GUARD NO_GUARD STALL TECHNICIAN LEAF_GUARD KLUTZ MOLD_BREAKER
    SUPER_LUCK AFTERMATH ANTICIPATION FOREWARN UNAWARE TINTED_LENS FILTER SLOW_START SCRAPPY STORM_DRAIN ICE_BODY
    SOLID_ROCK SNOW_WARNING HONEY_GATHER FRISK RECKLESS MULTITYPE FLOWER_GIFT BAD_DREAMS]]):gmatch("%S+") do
    n = n + 1
    ABILITIES[n] = name
  end
end
HgMons.ABILITIES = ABILITIES

-- ------- IVs ----------------------------------------------------------------------

local IV_KEYS = { "hp", "atk", "def", "spe", "spa", "spd" } -- the engine's list order
function HgMons.ivsToList(ivs)
  if type(ivs) ~= "table" then return nil end
  if ivs[1] then return ivs end
  local out = {}
  for i, k in ipairs(IV_KEYS) do out[i] = math.max(0, math.min(31, math.floor(tonumber(ivs[k]) or 0))) end
  return out
end
function HgMons.ivsFromList(list)
  if type(list) ~= "table" or not list[1] then return type(list) == "table" and list or nil end
  local out = {}
  for i, k in ipairs(IV_KEYS) do out[k] = list[i] end
  return out
end

-- ------- a party record under Gen 3's names ---------------------------------------

local STATUS_OUT = { poison = "PSN", toxic = "TOX", burn = "BRN", freeze = "FRZ", paralyze = "PAR", sleep = "SLP" }
local STATUS_IN = {}
for k, v in pairs(STATUS_OUT) do STATUS_IN[v] = k end

local recordOf = setmetatable({}, { __mode = "k" }) -- stand-in -> record
local proxies = setmetatable({}, { __mode = "k" })  -- record -> stand-in

--- The engine's record behind a stand-in (or the record itself).
function HgMons.record(mon) return recordOf[mon] or mon end

local statCache = setmetatable({}, { __mode = "k" }) -- record -> { level, species, hp mon }
local function battleMon(record)
  local Roster = load(G .. "battle.Roster")
  local _, cart = host()
  if not (Roster and cart) then return nil end
  local ok, mon = pcall(Roster.mon, cart, record)
  return ok and mon or nil
end
HgMons.battleMon = battleMon

local function statsOf(record)
  local hit = statCache[record]
  if hit and hit.level == record.level and hit.species == record.species and hit.max == record.maxHp then return hit.mon end
  local mon = battleMon(record)
  if mon then statCache[record] = { level = record.level, species = record.species, max = record.maxHp, mon = mon } end
  return mon
end

local function abilityId(record)
  if (tonumber(record.ability) or 0) > 0 then return record.ability end
  local d = personal(record.species)
  if not d then return 0 end
  local a, b = d:byte(23), d:byte(24)
  return b ~= 0 and (tonumber(record.pid) or 0) % 2 == 1 and b or a
end

function HgMons.abilityName(mon)
  local record = HgMons.record(mon)
  if type(record) ~= "table" then return nil end
  return ABILITIES[abilityId(record)]
end

local movePP = {}
local function maxPP(record, id)
  local base = movePP[id]
  if not base then
    local _, cart = host()
    local ok, data = pcall(cart.member, cart, "a/0/1/1", id)
    base = ok and type(data) == "string" and data:byte(7) or 0
    movePP[id] = base
  end
  local ups = record.ppUps and tonumber(record.ppUps[tostring(id)]) or 0
  return base + math.floor(base / 5) * ups
end

local STATS = { attack = "attack", defense = "defense", speed = "speed", spe = "speed",
  spAtk = "specialAttack", spDef = "specialDefense" }

local GET = {
  -- (a record from an early save has no pid: a number that stays the same for it)
  personality = function(r)
    if r.pid then return r.pid end
    local _, _, p = host()
    return (p and p.trainerId or 0) + 1
  end,
  status = function(r) return STATUS_OUT[r.status] end,
  sleep = function(r) return r.status == "sleep" and (tonumber(r.sleep) or 1) or 0 end,
  isEgg = function(r) return r.egg and true or nil end,
  egg = function(r) return r.egg and true or nil end,
  otId = function(r) local _, _, p = host() return r.otId or p and p.trainerId or 0 end,
  otSecretId = function(r) local _, _, p = host() return r.otId and (r.otSecret or 0) or p and p.secretId or 0 end,
  friendship = function(r)
    local Roster = load(G .. "battle.Roster")
    local _, cart = host()
    local ok, v = pcall(function() return Roster.friendship(cart, r) end)
    return ok and v or 70
  end,
  abilityId = abilityId,
  exp = function(r) return r.experience end,
}

local SET = {
  personality = function(r, v) r.pid = v end,
  status = function(r, v) r.status = v and STATUS_IN[v] or nil end,
  sleep = function(r, v) r.sleep = r.status == "sleep" and (tonumber(v) or 0) > 0 and v or nil end,
}

local function ppProxy(record)
  return setmetatable({}, {
    __index = function(_, i)
      local id = record.moves and record.moves[i]
      if not id then return nil end
      local left = record.pp and record.pp[tostring(id)]
      return left == nil and maxPP(record, id) or left
    end,
    __newindex = function(_, i, v)
      local id = record.moves and record.moves[i]
      if not id then return end
      record.pp = record.pp or {}
      record.pp[tostring(id)] = math.max(0, math.min(maxPP(record, id), tonumber(v) or 0))
    end,
  })
end

function HgMons.wrap(record)
  if type(record) ~= "table" then return nil end
  local hit = proxies[record]
  if hit then return hit end
  local pp = ppProxy(record)
  local maxPp = setmetatable({}, { __index = function(_, i)
    local id = record.moves and record.moves[i]
    return id and maxPP(record, id) or nil
  end })
  local ivs
  local proxy = setmetatable({}, {
    __index = function(_, k)
      if k == "pp" then return pp elseif k == "maxPp" then return maxPp end
      if k == "ivs" then
        if not ivs or ivs._of ~= record.ivs then
          ivs = HgMons.ivsFromList(record.ivs)
          if ivs then ivs._of = record.ivs end
        end
        return ivs
      end
      local get = GET[k]
      if get then return get(record) end
      local stat = STATS[k]
      if stat then
        local mon = statsOf(record)
        return mon and mon[stat]
      end
      return record[k]
    end,
    __newindex = function(_, k, v)
      local set = SET[k]
      if set then set(record, v) else record[k] = v end
    end,
  })
  recordOf[proxy], proxies[record] = record, proxy
  return proxy
end

--- The party as stand-ins, into `out`.
function HgMons.party(out)
  if out then for i = #out, 1, -1 do out[i] = nil end else out = {} end
  local _, _, p = host()
  if not (p and type(p.party) == "table") then return out end
  for i = 1, 6 do
    if type(p.party[i]) == "table" and p.party[i].species then out[#out + 1] = HgMons.wrap(p.party[i]) end
  end
  return out
end

function HgMons.displayName(mon)
  local r = HgMons.record(mon)
  if type(r) ~= "table" then return "POKéMON" end
  if type(r.nickname) == "string" and r.nickname ~= "" then return r.nickname end
  return HgMons.speciesName(r.species) or "POKéMON"
end

function HgMons.setFriendship(mon, value)
  local r = HgMons.record(mon)
  r.friendship = math.max(0, math.min(255, math.floor(tonumber(value) or 0)))
  return r.friendship
end

-- ------- skirmishes (FIGHT, hunts) ------------------------------------------------

--- A wild Pokemon to fight on the field: a record of its own, wearing the same stand-in as a
--- party member.
function HgMons.wildFighter(species, level, pid, ivs)
  local Roster = load(G .. "battle.Roster")
  if not Roster then return nil end
  local list = HgMons.ivsToList(ivs)
  if not list then
    list = {}
    for i = 1, 6 do list[i] = math.random(0, 31) end
  end
  local record = { species = species, level = level, pid = pid or math.random(0, 0x7fffffff), ivs = list, pp = {} }
  local mon = battleMon(record)
  if not mon then return nil end
  Roster.store(record, mon)
  record.wohWild = true
  return HgMons.wrap(record)
end

--- A wild foe for a battle (a second one beside the engine's own): `enc` = { species, level,
--- personality, ivs }, built as the engine builds its own wild Pokemon (battle/Modes.lua wild).
function HgMons.wildFoe(enc)
  local game = host()
  local Rules, Stats = load(G .. "battle.Rules"), load(G .. "battle.Stats")
  if not (game and Rules and Stats and enc and enc.species) then return nil end
  local pid = tonumber(enc.personality) or math.random(0, 0x7fffffff)
  local ivs = HgMons.ivsToList(enc.ivs)
  if not ivs then
    ivs = {}
    for i = 1, 6 do ivs[i] = math.random(0, 31) end
  end
  local foe = Rules.mon(game.cart, enc.species, enc.level, nil, nil, ivs)
  local gender = HgMons.gender(enc.species, pid)
  foe.pid, foe.ivs = pid, ivs
  foe.gender, foe.female = gender == "M" and 0 or gender == "F" and 1 or 2, gender == "F"
  Stats.count(game.cart, foe, ivs, nil, pid % 25)
  if foe.secondAbility ~= 0 and pid % 2 == 1 then foe.ability = foe.secondAbility end
  return foe
end

--- What HgMons.moveDamage hits with: the engine's own battle Pokemon.
function HgMons.battlerOf(mon)
  local b = battleMon(HgMons.record(mon))
  if b then b.type1, b.type2 = HgMons.types(b.species) end
  return b
end

local moves = {}
function HgMons.move(id)
  id = tonumber(id)
  if not id or id < 1 then return nil end
  local hit = moves[id]
  if hit ~= nil then return hit or nil end
  local Rules = load(G .. "battle.Rules")
  local _, cart = host()
  if not (Rules and cart) then return nil end
  local ok, move = pcall(Rules.move, cart, id, {})
  moves[id] = ok and type(move) == "table" and move or false
  return moves[id] or nil
end

function HgMons.moveRow(id)
  local m = HgMons.move(id)
  if not m then return nil end
  return { power = m.power or 0, accuracy = m.accuracy or 0, type = m.type, pp = m.maxPP, contact = m.contact and true or false }
end

function HgMons.moveName(id)
  local game = host()
  local ok, name = pcall(function() return game.dialogue:message(750, id) end)
  return ok and name or nil
end

--- One hit by the engine's own damage rules. Moves whose power needs a real battle around them
--- (Fling, Magnitude ...) are worked out at their plain power.
function HgMons.moveDamage(user, target, id, rng, noCrit)
  local Damage, Effects = load(G .. "battle.Damage"), load(G .. "battle.Effects")
  local move = HgMons.move(id)
  if not (Damage and move and user and target) then return 0, { critical = false, effectiveness = 1 } end
  local function random(a, b)
    if b then return rng(a, b) end
    return rng(1, a)
  end
  local function hit(effect)
    local a = { user = user, target = target, move = move, opts = {}, random = random, effect = effect,
                crits = not noCrit and rng(1, 16) == 1 }
    if Damage.ready(a) == false then return nil end
    if (a.multiple or 1) <= 0 then return 0, a end
    return Damage.roll(a), a
  end
  local okE, effect = pcall(function() return Effects and Effects.of and Effects.of(move) end)
  local ok, dmg, a = pcall(hit, okE and effect or nil)
  if not ok or type(dmg) ~= "number" then ok, dmg, a = pcall(hit, nil) end
  if not (ok and type(dmg) == "number") then return 0, { critical = false, effectiveness = 1 } end
  return math.max(0, math.floor(dmg)), { critical = a.critical == true, effectiveness = a.multiple or 1 }
end

local growth = {}
function HgMons.expYield(species)
  local d = personal(species)
  return d and d:byte(10) or 0
end
function HgMons.expGain(species, level)
  return math.max(1, math.floor(HgMons.expYield(species) * (tonumber(level) or 1) / 7))
end

--- Gives `amount` EXP the engine's way: the curve's cap, then a level at a time.
function HgMons.expApply(mon, amount)
  local Roster = load(G .. "battle.Roster")
  local _, cart, p = host()
  local r = HgMons.record(mon)
  if not (Roster and cart and p) or r.egg then return nil end
  local from = r.level
  local ok, res = pcall(function()
    if from >= 100 then return { gained = 0, fromLevel = from, toLevel = from } end
    local bm = Roster.mon(cart, r)
    local curve = bm.growth
    local before = r.experience or bm.experience
    r.experience = math.min(curve.u32(400), before + math.max(0, math.floor(amount)))
    if r.wohWild then return { gained = 0, fromLevel = from, toLevel = from } end
    for _ = 1, 100 do
      if not Roster.levelUp(cart, p, r) then break end
    end
    Roster.sync(p)
    return { gained = r.experience - before, fromLevel = from, toLevel = r.level }
  end)
  return ok and res or nil
end

function HgMons.movesLearnedAt(mon, level)
  local Rules, Forms = load(G .. "battle.Rules"), load(G .. "Forms")
  local _, cart = host()
  local r = HgMons.record(mon)
  local ok, list = pcall(function()
    return Rules.learnset(cart, Forms.index(r.species, r.form), level, level - 1)
  end)
  return ok and type(list) == "table" and list or {}
end

function HgMons.knowsMove(mon, id)
  for _, m in ipairs(HgMons.record(mon).moves or {}) do if m == id then return true end end
  return false
end

function HgMons.evolutionTarget(mon)
  local Evolution = load(G .. "Evolution")
  local _, cart, p = host()
  if not (Evolution and cart and p) then return nil end
  local ok, species, method = pcall(Evolution.target, cart, p, HgMons.record(mon))
  if ok and species then return species, method end
  return nil
end

--- The engine's evolution scene (B stops it), then its own after-effects.
function HgMons.startEvolution(mon, _, done)
  local Evolution = load(G .. "Evolution")
  local game, cart, p = host()
  local species, method = HgMons.evolutionTarget(mon)
  if not (Evolution and species) then return false end
  return (pcall(Evolution.play, game, cart, p, HgMons.record(mon), species, method, { cancel = true },
    function(evolved) if done then done(evolved) end end))
end

--- The engine's Move Relearner, offering only `list`.
function HgMons.startMoveLearn(mon, list, done)
  local Relearner = load(G .. "MoveRelearner")
  local game = host()
  if not (Relearner and game and #list > 0) then return false end
  local realMoves = Relearner.moves
  Relearner.moves = function() return list end
  local ok, screen = pcall(Relearner.new, game, HgMons.record(mon), nil, function(result)
    game.menu, game.fieldPanel = nil, nil
    if done then done(result == 0) end
  end)
  Relearner.moves = realMoves
  if not ok then return false end
  game.fieldPanel, game.menu = true, screen
  return true
end

-- ------- items ---------------------------------------------------------------------

local POCKETS = { "ITEMS", "MEDICINE", "POKE_BALLS", "TM_CASE", "BERRY_POUCH", "MAIL", "BATTLE_ITEMS", "KEY_ITEMS" }
local STONES = { [80] = true, [81] = true, [82] = true, [83] = true, [84] = true, [85] = true,
  [107] = true, [108] = true, [109] = true }
local EVO_HELD = { [110] = true, [221] = true, [226] = true, [227] = true, [233] = true, [235] = true, [252] = true,
  [321] = true, [322] = true, [323] = true, [324] = true, [325] = true, [326] = true, [327] = true }

function HgMons.itemName(id)
  local Inventory = load(G .. "Inventory")
  local _, cart = host()
  local ok, name = pcall(function() return Inventory.name(cart, id) end)
  return ok and type(name) == "string" and name ~= "" and name or tostring(id)
end

--- The items other mods registered (WoobleDex's newer ones), by the game's own number for
--- each: calls `visit(number, record)` for every one past the cartridge's `last`. Shared with
--- Black / White (lib/bw_mons.lua).
function HgMons.addedItems(mod, last, visit)
  local items = mod and mod.content and mod.content.items
  if not (items and type(items.each) == "function") then return end
  pcall(function()
    local list = {}
    for _, value in items:each() do
      local number = type(value) == "table" and tonumber(value.index)
      if number and number > last then list[#list + 1] = value end
    end
    table.sort(list, function(a, b) return a.index < b.index end) -- (each() has no order)
    for _, value in ipairs(list) do pcall(visit, tonumber(value.index), value) end
  end)
end

--- An added item with a use of its own (Exp. Candies, Dynamax Candy ...): progression, never
--- a find. (Black / White's registry keeps no `effect`, so the candies are known by their id.)
function HgMons.ownUse(record)
  return record.effect ~= nil or tostring(record.id):find("^EXP_CANDY") ~= nil
end

local LAST_ITEM = 536
function HgMons.itemCatalog(mod)
  local Inventory = load(G .. "Inventory")
  local _, cart = host()
  local out = {}
  if not (Inventory and cart) then return out end
  local ItemList = load("src.core.game4.ItemList")
  -- `added`: another mod's item, with the use and pocket of the cartridge's item it is based on
  local function add(id, added)
    local pocket = Inventory.pocket(id)
    if pocket then
      local ok, row = pcall(function()
        local med = Inventory.medicine(id)
        local grow = Inventory.growth and Inventory.growth(cart, id)
        local kind = type(grow) == "table" and (grow.kind or grow[1]) or grow
        local use = "none"
        if med.revive then use = "revive" elseif med.hp then use = "heal"
        elseif med.cure or med.pp then use = "status"
        elseif kind == "candy" or id == 50 then use = "level"
        elseif kind == "train" then use = "vitamin" end
        if added and HgMons.ownUse(added) then use = "level" end -- (a use of its own: never found)
        local evo = STONES[id] or EVO_HELD[id] or added and ItemList and STONES[ItemList.base(id)] or false
        return { id = id, name = added and added.name or Inventory.name(cart, id), pocket = POCKETS[pocket],
                 price = added and tonumber(added.price) or Inventory.price(cart, id),
                 use = evo and "evo" or use, isTm = pocket == 4 and (added ~= nil or id < 420),
                 isHm = pocket == 4 and not added and id >= 420, isEvo = evo }
      end)
      if ok and type(row.name) == "string" and row.name ~= "" and not row.name:find("^%?") and row.pocket ~= "MAIL" then
        out[#out + 1] = row
      end
    end
  end
  for id = 1, LAST_ITEM do add(id) end
  HgMons.addedItems(mod, LAST_ITEM, add)
  return out
end

function HgMons.bagCanAdd(id, n)
  local Inventory = load(G .. "Inventory")
  local _, _, p = host()
  local ok, left = pcall(function() return Inventory.space(p, id) end)
  return ok and left >= (n or 1)
end

function HgMons.bagAdd(id, n)
  local Inventory = load(G .. "Inventory")
  local _, _, p = host()
  local ok, added = pcall(function() return Inventory.add(p, id, n or 1) end)
  return ok and added == true
end

--- What a wild one holds: byte pairs 13 (common) and 15 (rare), 50 % and 5 %.
function HgMons.wildHeldItem(species)
  local d = personal(species)
  if not d then return nil end
  local common, rare = d:byte(13) + d:byte(14) * 256, d:byte(15) + d:byte(16) * 256
  if common ~= 0 and common == rare then return common end
  local r = math.random(0, 99)
  if r < 50 then return common ~= 0 and common or nil end
  if r < 55 then return rare ~= 0 and rare or nil end
  return nil
end

return HgMons
