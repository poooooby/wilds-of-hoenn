-- Run: lua tests/hg_mons_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end
local V = { path = "." }
function V.require() return {} end
local HgMons = assert(loadfile("lib/hg_mons.lua"))(V)

-- the cartridge: a move's row (byte 7 = its PP)
local cart = {}
function cart:member(path, id)
  if path == "a/0/1/1" and id == 33 then return string.char(0, 0, 0, 0, 0, 0, 35, 0) end
  error("no such member")
end
local player = { trainerId = 1234, secretId = 77, party = {} }
HgMons.host = function() return { cart = cart, player = player } end

-- IVs: the engine's list <-> named
do
  local list = HgMons.ivsToList({ hp = 1, atk = 2, def = 3, spe = 4, spa = 5, spd = 40 })
  eq(table.concat(list, ","), "1,2,3,4,5,31", "named IVs -> the engine's order, never over 31")
  local named = HgMons.ivsFromList({ 1, 2, 3, 4, 5, 6 })
  check(named.hp == 1 and named.spe == 4 and named.spd == 6, "...and back")
  eq(HgMons.ivsToList(nil), nil, "none stays none")
end

-- species a mod adds (WoobleDex): a number of their own, the National one beside it
do
  local dexOf = { [565] = 501, [970] = 906, [1180] = 37, [1181] = 906 }
  local map = HgMons.byNational({ 1180, 565, 970, 1181 }, function(id) return dexOf[id] end)
  check(map[501] == 565 and map[906] == 970 and map[37] == 1180, "found by National number, a species before its forms")
  check(HgMons.known(1) and HgMons.known(493) and not HgMons.known(0) and not HgMons.known(nil), "the cartridge's own")
  check(not HgMons.known(501) and HgMons.national(501) == nil and HgMons.speciesFor(501) == nil, "none added: nothing past 493")
  check(HgMons.national(25) == 25 and HgMons.speciesFor(25) == 25, "the cartridge's own keep their number")
  local heights = assert(loadfile("lib/newer_heights.lua"))(V)
  check(heights(494) == 4 and heights(643) == 32 and heights(890) == 200 and heights(1025) == 3, "newer heights in decimetres")
  check(heights(493) == nil and heights(1026) == nil and heights(nil) == nil, "...none outside them")
  local all = true
  for dex = 494, 1025 do all = all and heights(dex) ~= nil end
  check(all, "...and one for every species")
  eq(HgMons.typeName(18), "FAIRY", "the type WoobleDex adds")
end

-- the stand-in
do
  local rec = { species = 25, level = 15, pid = 99, status = "poison", moves = { 33 }, ivs = { 9, 8, 7, 6, 5, 4 }, nickname = "ZAP" }
  local mon = HgMons.wrap(rec)
  check(HgMons.wrap(rec) == mon, "one stand-in per Pokemon (others compare them)")
  check(HgMons.record(mon) == rec and HgMons.record(rec) == rec, "the record behind it")
  check(mon.personality == 99 and mon.species == 25 and mon.level == 15, "Gen 3's names read the record")
  eq(mon.status, "PSN", "a status by its Gen 3 word")
  mon.status = nil
  eq(rec.status, nil, "...cured on the record itself")
  mon.status = "SLP"
  check(rec.status == "sleep" and mon.sleep >= 1, "...asleep")
  check(mon.ivs.hp == 9 and mon.ivs.spd == 4, "IVs by name")
  check(mon.pp[1] == 35 and mon.maxPp[1] == 35, "full PP until some is used")
  mon.pp[1] = mon.pp[1] - 1
  eq(rec.pp["33"], 34, "PP used is the engine's own")
  mon.pp[1] = -5
  eq(mon.pp[1], 0, "...never below 0")
  eq(HgMons.displayName(mon), "ZAP", "the nickname")
  check(mon.otId == 1234 and mon.otSecretId == 77, "caught by the player: the player's id")
  check(HgMons.knowsMove(mon, 33) and not HgMons.knowsMove(mon, 34), "the moves it knows")
  eq(HgMons.setFriendship(mon, 999), 255, "friendship at most 255")
end

-- one from an early save, without a personality
do
  local rec = { species = 155, level = 5 }
  eq(HgMons.wrap(rec).personality, 1235, "no personality on record: a number that stays the same")
end

-- the party
do
  player.party = { { species = 1 }, { species = 4, egg = true } }
  local out = { "old", "old", "old" }
  local list = HgMons.party(out)
  check(list == out and #list == 2, "the party into the given table")
  check(not list[1].isEgg and list[2].isEgg == true, "an egg is an egg")
  HgMons.host = function() return nil end
  eq(#HgMons.party({}), 0, "no game: nobody")
end

-- the items other mods registered: past the cartridge's last, in order, own uses told apart
do
  local records = { { id = "POTION", index = 17 }, { id = "GEM", index = 1429 }, { id = "ICE_STONE", index = 904 }, { id = "ODD" } }
  local mod = { content = { items = { each = function()
    local i = 0
    return function() i = i + 1 if records[i] then return records[i].id, records[i] end end
  end } } }
  local seen = {}
  HgMons.addedItems(mod, 536, function(n, r) seen[#seen + 1] = r.id .. n end)
  eq(table.concat(seen, " "), "ICE_STONE904 GEM1429", "added items, by number")
  HgMons.addedItems(nil, 536, function() error("none") end)
  HgMons.addedItems({}, 536, function() error("none") end)
  check(HgMons.ownUse({ id = "MINT", effect = {} }) and HgMons.ownUse({ id = "EXP_CANDY_XS" }), "a use of its own")
  check(not HgMons.ownUse({ id = "NORMAL_GEM" }), "...a held item has none")
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_mons_unit_test: all passed")
