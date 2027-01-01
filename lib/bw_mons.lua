-- Black / White Pokemon as the rest of this mod knows them (lib/engine_bw.lua): the same
-- functions as lib/hg_mons.lua, over the Gen 5 engine's own party table. A party member there
-- is one plain table ({ id, level, exp, ivs = {6}, moves = {{ id, pp }}, status = 1..6 ... });
-- each gets ONE stand-in that reads and writes it under Gen 3's names, kept as long as it lives.
local V = ...
local HgMons = V.require("hg_mons")
local load = HgMons.load
local BwMons = { load = load }

local G = "src.core.game5."

-- the running game, from lib/engine_bw.lua
BwMons.host = function() return nil end
local function data()
  local game = BwMons.host()
  return game and game.battle and game.battle.data or nil, game
end

-- ------- species ------------------------------------------------------------------

local NOTHING = {}
--- The engine's own row of a species ({ base, kind, secondary, groups, learn, exp ... }).
local function personal(species, form)
  species = tonumber(species)
  local d = data()
  local Species = load(G .. "Species")
  if not (d and species and Species and Species.known(species)) then return nil end
  local ok, row = pcall(d.personal, d, species, form)
  return ok and row or nil
end
BwMons.personal = personal

function BwMons.known(species)
  local Species = load(G .. "Species")
  return Species ~= nil and Species.known(tonumber(species)) == true
end
function BwMons.national(species)
  species = tonumber(species)
  local Species = load(G .. "Species")
  if not (species and Species and Species.known(species)) then return nil end
  local ok, dex = pcall(Species.national, species)
  return ok and dex or species
end
local byDex, byDexCart
--- The species with this National Pokedex number: the cartridge's own, or one a mod added.
function BwMons.speciesFor(dex)
  dex = tonumber(dex)
  local Species = load(G .. "Species")
  if not (dex and Species) then return nil end
  if dex >= 1 and dex <= Species.LAST then return dex end
  local game = BwMons.host()
  if not (game and byDexCart == game.cart) then
    local ok, map = pcall(function() return HgMons.byNational(Species.list(), BwMons.national) end)
    if not ok then return nil end
    if not (game and game.cart and game.player) then return map[dex] end -- (mods may still be adding theirs)
    byDex, byDexCart = map, game.cart
  end
  return byDex[dex]
end

function BwMons.types(species, form)
  local s = personal(species, form)
  if not s then return 0, 0 end
  return s.kind, s.secondary
end
function BwMons.eggGroups(species)
  local s = personal(species)
  if not s then return nil end
  return s.groups[1], s.groups[2]
end
function BwMons.baseStatTotal(species)
  local s = personal(species)
  if not s then return nil end
  local n = 0
  for i = 1, 6 do n = n + s.base[i] end
  return n
end

-- (Gen 5 has no "???" type between Steel and Fire)
local TYPES = { [0] = "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL",
  "FIRE", "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY" }
BwMons.WATER, BwMons.FLYING = 10, 2
function BwMons.typeName(t)
  if type(t) == "string" then return HgMons.typeName(t) end
  return TYPES[tonumber(t) or 0] or "NORMAL"
end

local heights = {}
--- Decimetres: the species' personal data, bytes 37 and 38.
function BwMons.heightDm(species)
  species = tonumber(species)
  if not species then return nil end
  if heights[species] then return heights[species] end
  local d = data()
  if not (d and personal(species)) then return nil end
  local ok, raw = pcall(d.cart.member, d.cart, "a/0/1/6", species)
  if not (ok and type(raw) == "string" and #raw >= 38) then return nil end
  local h = raw:byte(37) + raw:byte(38) * 256
  if h <= 0 then return nil end
  heights[species] = h
  return h
end

function BwMons.gender(species, pid)
  local s = personal(species)
  if not s then return nil end
  local ratio = s.genderRatio or 0
  if ratio == 255 then return "U" end
  return (ratio == 254 or (tonumber(pid) or 0) % 256 < ratio) and "F" or "M"
end
function BwMons.speciesName(species)
  local s = personal(species)
  return s and s.name or nil
end

local ABILITIES = {}
for i, name in ipairs(HgMons.ABILITIES) do ABILITIES[i] = name end
do
  local n = 123
  for name in ([[PICKPOCKET SHEER_FORCE CONTRARY UNNERVE DEFIANT DEFEATIST CURSED_BODY HEALER FRIEND_GUARD
    WEAK_ARMOR HEAVY_METAL LIGHT_METAL MULTISCALE TOXIC_BOOST FLARE_BOOST HARVEST TELEPATHY MOODY OVERCOAT
    POISON_TOUCH REGENERATOR BIG_PECKS SAND_RUSH WONDER_SKIN ANALYTIC ILLUSION IMPOSTER INFILTRATOR MUMMY MOXIE
    JUSTIFIED RATTLED MAGIC_BOUNCE SAP_SIPPER PRANKSTER SAND_FORCE IRON_BARBS ZEN_MODE VICTORY_STAR TURBOBLAZE
    TERAVOLT]]):gmatch("%S+") do
    n = n + 1
    ABILITIES[n] = name
  end
end
BwMons.ABILITIES = ABILITIES

-- ------- a party member under Gen 3's names ---------------------------------------

BwMons.ivsToList, BwMons.ivsFromList = HgMons.ivsToList, HgMons.ivsFromList -- (the same order)

local STATUS_OUT = { "PAR", "SLP", "FRZ", "BRN", "PSN", "TOX" }
local STATUS_IN = {}
for i, name in ipairs(STATUS_OUT) do STATUS_IN[name] = i end

local recordOf = setmetatable({}, { __mode = "k" }) -- stand-in -> the engine's
local proxies = setmetatable({}, { __mode = "k" })  -- the engine's -> stand-in

--- The engine's own table behind a stand-in (or the table itself).
function BwMons.record(mon) return recordOf[mon] or mon end

local function statOf(r, i)
  local d = data()
  local ok, v = pcall(function() return d:stat(r, i) end)
  return ok and v or nil
end

local function abilityId(r)
  if (tonumber(r.ability) or 0) > 0 then return r.ability end
  local s = personal(r.id, r.form)
  local id = s and s.abilities[r.abilitySlot or 1]
  return id and id ~= 0 and id or s and s.abilities[1] or 0
end
function BwMons.abilityName(mon)
  local r = BwMons.record(mon)
  return type(r) == "table" and ABILITIES[abilityId(r)] or nil
end

local function owner() local game = BwMons.host() return game and game.player end
local GET = {
  species = function(r) return r.id end,
  -- (a Pokemon from an early save has no pid: a number that stays the same for it)
  personality = function(r) return r.pid or (owner() and owner().trainerId or 0) + 1 end,
  status = function(r) return STATUS_OUT[r.status] end,
  sleep = function(r) return r.status == 2 and math.max(1, tonumber(r.sleepTurns) or 1) or 0 end,
  isEgg = function(r) return r.egg and true or nil end,
  egg = function(r) return r.egg and true or nil end,
  otId = function(r) return (r.otId or owner() and owner().trainerId or 0) % 65536 end,
  otSecretId = function(r)
    if r.otId and r.otId > 65535 then return math.floor(r.otId / 65536) end
    return r.otId and (r.otSecret or 0) or owner() and owner().secretId or 0
  end,
  friendship = function(r)
    local s = r.friendship == nil and personal(r.id, r.form)
    return r.friendship or s and s.friendship or 70
  end,
  abilityId = abilityId,
  attack = function(r) return statOf(r, 2) end,
  defense = function(r) return statOf(r, 3) end,
  speed = function(r) return statOf(r, 4) end,
  spe = function(r) return statOf(r, 4) end,
  spAtk = function(r) return statOf(r, 5) end,
  spDef = function(r) return statOf(r, 6) end,
}
local SET = {
  personality = function(r, v) r.pid = v end,
  species = function(r, v) r.id = v end,
  status = function(r, v)
    r.status = v and (STATUS_IN[v] or tonumber(v)) or nil
    if r.status ~= 2 then r.sleepTurns = nil end
  end,
  sleep = function(r, v) if r.status == 2 then r.sleepTurns = tonumber(v) end end,
}

local function maxPP(slot)
  local d = data()
  local ok, n = pcall(function() return d:pp(slot) end)
  return ok and n or 0
end

function BwMons.wrap(r)
  if type(r) ~= "table" then return nil end
  if recordOf[r] then return r end
  local hit = proxies[r]
  if hit then return hit end
  local ids = {} -- the move numbers, as the other games list them
  local function moves()
    for i = 1, 4 do ids[i] = r.moves and r.moves[i] and r.moves[i].id or nil end
    return ids
  end
  local pp = setmetatable({}, {
    __index = function(_, i) local m = r.moves and r.moves[i] return m and m.pp end,
    __newindex = function(_, i, v)
      local m = r.moves and r.moves[i]
      if m then m.pp = math.max(0, math.min(maxPP(m), tonumber(v) or 0)) end
    end,
  })
  local most = setmetatable({}, { __index = function(_, i) local m = r.moves and r.moves[i] return m and maxPP(m) end })
  local ivs, ivsOf
  local proxy = setmetatable({}, {
    __index = function(_, k)
      if k == "moves" then return moves() elseif k == "pp" then return pp elseif k == "maxPp" then return most end
      if k == "ivs" then
        if ivsOf ~= r.ivs then ivs, ivsOf = BwMons.ivsFromList(r.ivs), r.ivs end
        return ivs
      end
      local get = GET[k]
      if get then return get(r) end
      return r[k]
    end,
    __newindex = function(_, k, v)
      local set = SET[k]
      if set then set(r, v) else r[k] = v end
    end,
  })
  recordOf[proxy], proxies[r] = r, proxy
  return proxy
end

function BwMons.party(out)
  if out then for i = #out, 1, -1 do out[i] = nil end else out = {} end
  local p = owner()
  for _, r in ipairs(p and p.party or NOTHING) do out[#out + 1] = BwMons.wrap(r) end
  return out
end

function BwMons.displayName(mon)
  local r = BwMons.record(mon)
  if type(r) ~= "table" then return "POKéMON" end
  if type(r.nickname) == "string" and r.nickname ~= "" then return r.nickname end
  return BwMons.speciesName(r.id) or "POKéMON"
end
function BwMons.setFriendship(mon, value)
  local r = BwMons.record(mon)
  r.friendship = math.max(0, math.min(255, math.floor(tonumber(value) or 0)))
  return r.friendship
end

-- ------- wild ones ----------------------------------------------------------------

--- One of the engine's own Pokemon with this personality and these IVs (rolled when nil).
function BwMons.make(species, level, pid, ivs, form)
  local d = data()
  if not d then return nil end
  local ok, mon = pcall(d.mon, d, species, level, nil, form, pid)
  if not ok then return nil, mon end
  local Identity, p = load(G .. "Identity"), owner()
  pcall(function()
    Identity.formless(d, mon)
    Identity.shine(p, mon)
  end)
  local list = BwMons.ivsToList(ivs)
  if list then
    for i = 1, 6 do mon.ivs[i] = list[i] end
    mon.iv = mon.ivs[1]
    mon.maxHp = d:stat(mon, 1)
    mon.hp = mon.maxHp
  end
  return mon
end
function BwMons.wildFighter(species, level, pid, ivs)
  local mon = BwMons.make(species, level, pid, ivs)
  if not mon then return nil end
  mon.wohWild = true
  return BwMons.wrap(mon)
end

local CHANCES = { 50, 5, 1 }
--- What a wild one holds: 50 %, 5 % and 1 % (an item in both of the first two: always).
function BwMons.wildHeldItem(species, form)
  local s = personal(species, form)
  if not s then return nil end
  if s.items[1] ~= 0 and s.items[1] == s.items[2] then return s.items[1] end
  local roll = math.random(0, 99)
  for i, chance in ipairs(CHANCES) do
    if roll < chance then return s.items[i] ~= 0 and s.items[i] or nil end
    roll = roll - chance
  end
  return nil
end

-- ------- skirmishes (FIGHT, hunts) ------------------------------------------------

function BwMons.battlerOf(mon)
  local r = BwMons.record(mon)
  return type(r) == "table" and r or nil
end

function BwMons.move(id)
  id = tonumber(id)
  local d = data()
  if not (d and id and id >= 1) then return nil end
  local ok, move = pcall(d.move, d, id)
  return ok and move or nil
end
local contact = {}
local function touches(id)
  if contact[id] == nil then
    local d = data()
    local ok, raw = pcall(d.cart.member, d.cart, "a/0/2/1", id)
    contact[id] = ok and type(raw) == "string" and #raw >= 33 and raw:byte(33) % 2 == 1 or false
  end
  return contact[id]
end
function BwMons.moveRow(id)
  local m = BwMons.move(id)
  if not m then return nil end
  -- (a status move's power is 0, one that sets its own 1)
  return { power = m.category ~= 0 and m.power or 0, accuracy = m.accuracy > 100 and 0 or m.accuracy, type = m.kind,
           pp = m.pp, contact = touches(m.id) }
end
function BwMons.moveName(id)
  local m = BwMons.move(id)
  return m and m.name or nil
end

--- One hit by the engine's own damage rules, in a battle of the two that never opens.
function BwMons.moveDamage(user, target, id, rng, noCrit)
  local none = { critical = false, effectiveness = 1 }
  local _, game = data()
  local Rules, move = load(G .. "battle.Rules"), BwMons.move(id)
  if not (game and Rules and move and user and target) then return 0, none end
  local critical = not noCrit and rng(1, 16) == 1
  local b = setmetatable({ stages = { [user] = {}, [target] = {} }, hero = user, foe = target, format = 0,
    p = game.player, foes = { target }, participants = {}, used = {}, lanes = {}, turn = 1 }, { __index = game.battle })
  local okT, times = pcall(Rules.multiplier, b, move, target, user)
  times = okT and tonumber(times) or 1
  if times <= 0 then return 0, { critical = false, effectiveness = 0 } end
  local ok, amount = pcall(b.blow, b, user, target, move, critical)
  if not ok or type(amount) ~= "number" then
    -- (a move whose power needs a real battle round it: its plain power)
    local special = move.category == 2
    local a, d = statOf(user, special and 5 or 2) or 10, statOf(target, special and 6 or 3) or 10
    amount = (math.floor(2 * user.level / 5) + 2) * math.max(20, move.power) * a / d / 50 + 2
    amount = amount * (critical and 2 or 1) * times * rng(85, 100) / 100
  end
  return math.max(0, math.floor(amount)), { critical = critical, effectiveness = times }
end

-- Gen 5 pays by both levels (Battle.lua `reward`): the foe's worth here, then what each
-- Pokemon gets of its share by how far its own level is from the foe's.
function BwMons.expGain(species, level)
  local s = personal(species)
  return math.max(1, math.floor((s and s.yield or 0) * (tonumber(level) or 1) / 5))
end
function BwMons.expScale(mon, amount, foeLevel)
  local foe, own = tonumber(foeLevel) or 1, tonumber(mon and mon.level) or 1
  return math.floor(math.floor(amount) * ((2 * foe + 10) / (foe + own + 10)) ^ 2.5) + 1
end
--- Gives `amount` EXP the engine's way: the curve's cap, then a level at a time.
function BwMons.expApply(mon, amount)
  local d, game = data()
  local Progression = load(G .. "Progression")
  local r = BwMons.record(mon)
  if not (d and Progression) or r.egg then return nil end
  local from = r.level
  local ok, res = pcall(function()
    if from >= 100 or r.wohWild then return { gained = 0, fromLevel = from, toLevel = from } end
    local curve = d:personal(r.id, r.form).exp
    local before = r.exp or curve[from]
    local now = math.min(curve[100], before + math.max(0, math.floor(amount)))
    while r.level < 100 and now >= curve[r.level + 1] do
      if not Progression.level(d, game.player, r, true) then break end
    end
    r.exp = now -- (Progression.level puts it at the level's start)
    return { gained = now - before, fromLevel = from, toLevel = r.level }
  end)
  return ok and res or nil
end

function BwMons.movesLearnedAt(mon, level)
  local r = BwMons.record(mon)
  local s, out = personal(r.id, r.form), {}
  for _, row in ipairs(s and s.learn or NOTHING) do if row.level == level then out[#out + 1] = row.id end end
  return out
end
function BwMons.knowsMove(mon, id)
  for _, m in ipairs(BwMons.record(mon).moves or NOTHING) do if m.id == id then return true end end
  return false
end

local function found(mon)
  local d, game = data()
  local Progression = load(G .. "Progression")
  if not (d and Progression) then return nil end
  local ok, f = pcall(Progression.target, d, game.player, BwMons.record(mon), { level = true })
  return ok and f or nil
end
function BwMons.evolutionTarget(mon)
  local f = found(mon)
  if f then return f.id, f.method end
  return nil
end

-- Runs `fn(game)` as one of the engine's events, then `done(result)` once the field is back.
local function event(fn, done)
  local game = BwMons.host()
  if not game or game.script or game.mode ~= "field" then return false end
  local result
  local ok, err = pcall(game.event, game, function(g) result = fn(g) end)
  if not ok then return false, err end
  if game.script then game.afterEvent = function() if done then done(result) end end
  elseif done then done(result) end
  return true
end
BwMons.event = event

--- The engine's evolution scene (B stops it), with its moves to learn.
function BwMons.startEvolution(mon, _, done)
  local Evolution, Scenes = load(G .. "Evolution"), load(G .. "Scenes")
  local f, r = found(mon), BwMons.record(mon)
  if not (f and Evolution and Scenes) then return false end
  return (event(function(g)
    Scenes.cover(g, g.background, 16)
    Evolution.run(g, r, f)
    g:scene("field")
    Scenes.reveal(g, 16)
    return r.id == f.id
  end, done))
end
--- The engine's Move Reminder screen, offering only `list`.
function BwMons.startMoveLearn(mon, list, done)
  local Reminder = load(G .. "menu.Reminder")
  if not Reminder or #list == 0 then return false end
  return (event(function(g) return Reminder.run(g, BwMons.record(mon), list) end, done))
end

-- ------- items ---------------------------------------------------------------------

local POCKETS = { [0] = "ITEMS", "MEDICINE", "TM_CASE", "BERRY_POUCH", "KEY_ITEMS" }
local LAST_ITEM = 626
local FIRST_HM = 420
local EVO_HELD = { [110] = true, [221] = true, [226] = true, [227] = true, [233] = true, [235] = true, [252] = true,
  [321] = true, [322] = true, [323] = true, [324] = true, [325] = true, [326] = true, [327] = true, [537] = true }
local function isBall(id) return id >= 1 and id <= 16 or id >= 492 and id <= 500 or id == 576 end

function BwMons.itemName(id)
  local _, game = data()
  local ok, name = pcall(function() return game.text:get(54, id) end)
  return ok and type(name) == "string" and name ~= "" and name or tostring(id)
end

function BwMons.itemCatalog(mod)
  local Inventory = load(G .. "Inventory")
  local _, game = data()
  local out = {}
  if not (Inventory and game) then return out end
  -- `added`: another mod's item (it answers with the use of the cartridge's item it is based on)
  local function add(id, added)
    local ok, info = pcall(Inventory.info, game.cart, id)
    local name = ok and info and (added and added.name or BwMons.itemName(id))
    if name and not name:find("^%?") and name ~= "None" and not name:find("Mail$") then
      local pocket, use = POCKETS[info.pocket] or "ITEMS", "none"
      if isBall(id) then pocket = "POKE_BALLS"
      elseif info.candy then use = "level" -- (first: a Rare Candy brings a fainted one round too)
      elseif info.revive or info.reviveAll then use = "revive"
      elseif (info.hp or 0) > 0 then use = "heal"
      elseif (info.cure or 0) > 0 or (info.pp or 0) > 0 then use = "status"
      elseif info.effort or info.ppUps then use = "vitamin" end
      if added and HgMons.ownUse(added) then use = "level" end -- (a use of its own: never found)
      local evo = info.stone and true or EVO_HELD[id] or false
      out[#out + 1] = { id = id, name = name, pocket = pocket, price = added and tonumber(added.price) or info.price or 0, use = evo and "evo" or use,
        isTm = info.machine ~= nil and (added ~= nil or id < FIRST_HM), isHm = id >= FIRST_HM and id <= 425, isEvo = evo }
    end
  end
  for id = 1, LAST_ITEM do add(id) end
  HgMons.addedItems(mod, LAST_ITEM, add)
  return out
end

function BwMons.bagCanAdd(id, n)
  local Inventory, p = load(G .. "Inventory"), owner()
  local ok, count = pcall(function() return Inventory.count(p, id) end)
  if not ok then return false end
  local machine = id >= 328 and id <= 425 or id >= 618 and id <= 620
  if not machine and id > LAST_ITEM then
    local _, game = data()
    local okI, info = pcall(Inventory.info, game and game.cart, id)
    if not (okI and info) then return false end
    machine = info.machine ~= nil
  end
  return (count or 0) + (n or 1) <= (machine and 1 or 999)
end
function BwMons.bagAdd(id, n)
  local Inventory, p = load(G .. "Inventory"), owner()
  local ok, added = pcall(function() return Inventory.add(p, id, n or 1) end)
  return ok and added == true
end

return BwMons
