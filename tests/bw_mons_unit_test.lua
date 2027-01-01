-- Run: lua tests/bw_mons_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end
local V = { path = "." }
local HgMons = assert(loadfile("lib/hg_mons.lua"))({ path = ".", require = function() return {} end })
function V.require(name) return name == "hg_mons" and HgMons or {} end
local BwMons = assert(loadfile("lib/bw_mons.lua"))(V)

local player = { trainerId = 1234, secretId = 77, party = {} }
local data = { pp = function(_, m) return m.id == 33 and 35 or 20 end }
BwMons.host = function() return { player = player, battle = { data = data } } end

eq(BwMons.typeName(9), "FIRE", "Gen 5 has no ??? type: 9 is Fire")
eq(BwMons.typeName(17), "FAIRY", "one a mod adds")
eq(BwMons.typeName(99), "NORMAL", "unknown: Normal")

do
  local rec = { id = 498, level = 15, pid = 99, exp = 100, hp = 20, maxHp = 40, moves = { { id = 33, pp = 34 } },
    ivs = { 9, 8, 7, 6, 5, 4 }, nickname = "ZAP", friendship = 70 }
  local mon = BwMons.wrap(rec)
  check(BwMons.wrap(rec) == mon and BwMons.wrap(mon) == mon, "one stand-in per Pokemon")
  check(BwMons.record(mon) == rec and BwMons.record(rec) == rec, "the record behind it")
  check(mon.personality == 99 and mon.species == 498 and mon.level == 15 and mon.hp == 20, "Gen 3's names read the record")
  mon.hp = 7
  eq(rec.hp, 7, "...and write it")
  eq(mon.moves[1], 33, "moves by number")
  check(mon.pp[1] == 34 and mon.maxPp[1] == 35, "PP left and the most")
  mon.pp[1] = -4
  eq(rec.moves[1].pp, 0, "...on the record, never below 0")
  mon.pp[1] = 99
  eq(rec.moves[1].pp, 35, "...nor over the most")
  check(mon.ivs.hp == 9 and mon.ivs.spd == 4, "IVs by name")
  eq(BwMons.displayName(mon), "ZAP", "the nickname")
  eq(BwMons.setFriendship(mon, 999), 255, "friendship at most 255")
  check(BwMons.knowsMove(mon, 33) and not BwMons.knowsMove(mon, 34), "the moves it knows")
  rec.pid = nil
  eq(mon.personality, 1235, "no personality on record: a number that stays the same")
end
eq(BwMons.wrap(nil), nil, "nothing: nothing")

-- its types, of the form it is (Rotom: Electric / Ghost, washing Electric / Water)
do
  package.loaded["src.core.game5.Species"] = { known = function(id) return id == 479 end }
  data.personal = function(_, id, form) return { kind = 12, secondary = form == 2 and BwMons.WATER or 7 } end
  local a, b = BwMons.types(479)
  check(a == 12 and b == 7, "the first form's types")
  a, b = BwMons.types(479, 2)
  check(a == 12 and b == BwMons.WATER, "another form's own")
  a, b = BwMons.types(1)
  check(a == 0 and b == 0, "an unknown species: none")
  package.loaded["src.core.game5.Species"] = nil
end

-- Gen 5's EXP: a share counts for less the further its Pokemon is above the foe
eq(BwMons.expScale({ level = 20 }, 100, 20), 101, "the same level: the share (+1, as the game adds)")
check(BwMons.expScale({ level = 5 }, 100, 20) > 200, "far below the foe: much more")
check(BwMons.expScale({ level = 60 }, 100, 5) < 10, "far above it: next to nothing")

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("bw_mons_unit_test: all passed")
