-- Run: lua tests/hg_battles_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

-- a small stand-in for the engine's battle modules
local B = "src.core.game4.battle."
local thrown, bag, shakes, boosted = 0, 3, 4, {}
local motion = { battler = function() end, ball = function() end, effects = function() end, slide = function() return 0 end }
local pictures = { scenery = function() return nil end }
local fakes = {
  [B .. "MotionView"] = motion, [B .. "anim.Pictures"] = pictures,
  [B .. "Portrait"] = { timing = function() return { shadowHeight = 0 } end, lift = function() return 8 end },
  ["src.core.game4.Forms"] = {}, ["src.core.game4.dex.Seen"] = { see = function() end },
  [B .. "Animation"] = { throw = function() thrown = thrown + 1 end, part = function() return false end,
                         fallen = function() return false end },
  [B .. "Rules"] = { boost = function(mon, stat, n) boosted[#boosted + 1] = stat mon.stages[stat] = n end,
                     hold = function() end, message = function() return "BALL" end, trappedBy = function() end },
  [B .. "Roster"] = { first = function(p, taken) for i in ipairs(p.party) do if not (taken and taken[i]) then return i end end end,
                      mon = function(_, r) return { name = r.name, hp = 10 } end, hasSpace = function() return true end,
                      keep = function() return "kept" end },
  [B .. "Carry"] = { away = function() return false end }, [B .. "Words"] = {},
  [B .. "Capture"] = { roll = function() return shakes end },
  ["src.core.game4.Inventory"] = { remove = function() if bag < 1 then return false end bag = bag - 1 return true end },
}
local modules = { hg_mons = {
  load = function(path) return fakes[path] end,
  gender = function() return "F" end, wildHeldItem = function() return nil end,
  wildFoe = function(enc) return { name = "MAGIKARP", species = enc.species, hp = 9, maxHp = 9, volatile = {}, stages = {} } end,
} }
local V = { path = "." }
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local HgBattles, WildHerd, WildDouble = V.require("hg_battles"), V.require("wild_herd"), V.require("wild_double")

local Class = {}
Class.__index = Class
function Class:_ready() self.said[#self.said + 1] = "ready" end
function Class:_display(text, after) self.said[#self.said + 1] = text if after then after() end end
function Class:_text(id) return tostring(id) end
function Class:_choose(slot) self.said[#self.said + 1] = "choose " .. tostring(slot) end
function Class:_queueDouble(cmd) self.queued = cmd end
function Class:_resolveDoubleTurn() self.said[#self.said + 1] = "turn" end
function Class:_advance() self.said[#self.said + 1] = "advance" end
function Class:_escape() return self.away end
function Class:_finish(result) self.result = result end
function Class:_syncActive() end
function Class:_spent() end
function Class:_catchSpoils() return {} end
function Class:_gotcha() self.result = "caught" end
function Class:_act(move) self.used = move end
function Class:lineup() self.lineups = { {} } end
function Class:mons(side) local out = {} for _, l in ipairs(self:living(side)) do out[#out + 1] = l.mon end return out end
function Class:places(side)
  local out = {}
  for s, list in ipairs({ self.allies or { self.ally }, self.foes or { self.foe } }) do
    if not side or side == s then for i, m in ipairs(list) do out[#out + 1] = { side = s, slot = i, mon = m } end end
  end
  return out
end
function Class:living(side)
  local out = {}
  for _, l in ipairs(self:places(side)) do if l.mon.hp > 0 then out[#out + 1] = l end end
  return out
end
local function battle(party)
  return setmetatable({ said = {}, cart = {}, player = { party = party or { { name = "A" }, { name = "B" } } }, active = 1,
    ally = { name = "A", hp = 20 }, foe = { name = "WINGULL", species = 278, hp = 12, maxHp = 12, attack = 9,
    specialAttack = 5, stages = {}, volatile = {} }, sides = { { control = { "player" } }, { control = { "wild" } } } }, Class)
end

-- the herd: the line, the stats under the DS's names, once
do
  local battler, scenery = motion.battler, pictures.scenery
  local b = battle()
  local opts = { kind = "land", text = function(n) return n .. " group" end, boost = function(name, mon)
    eq(mon.attack, 9, "the leader's stats reach the boost")
    return WildHerd.boosts(4, mon), name .. " cheer", name .. " rose"
  end }
  local herd = { { species = 278, level = 5, personality = 1 }, { species = 278, level = 5, personality = 2 } }
  check(HgBattles.herd(b, herd, opts, WildHerd), "a herd battle is made of a plain one")
  eq(b.message, "WINGULL group", "its first line")
  check(motion.battler ~= battler and pictures.scenery ~= scenery, "the drawing is wrapped")
  b:_ready()
  eq(table.concat(b.said, ","), "WINGULL cheer,WINGULL rose,ready", "cheer, rose, then the engine goes on")
  eq(table.concat(boosted, ","), "attack,defense,specialDefense,speed", "Gen 3's stat names become the DS's")
  b:_ready()
  eq(#b.said, 4, "only once")
  eq(HgBattles.double(), nil, "it is no double")
  HgBattles.stop()
  check(motion.battler == battler and pictures.scenery == scenery, "all put back at the end")
end

-- how dark the group is while it comes in
eq(HgBattles.dusk(nil), 1, "no entrance: lit")
eq(HgBattles.dusk({ kind = "entrance", entry = 95, frame = 10 }), 0.5, "coming in: half dark")
eq(HgBattles.dusk({ kind = "entrance", entry = 95, frame = 95 }), 1, "arrived: lit")

-- the double
do
  local ball = motion.ball
  local b = battle()
  check(HgBattles.pair(b, { species = 129, level = 8 }, { refuse = "NO SHOT" }, WildDouble), "a double is made of a plain battle")
  check(b.double and #b.foes == 2 and #b.allies == 2 and b.activeSlots[2] == 2, "two a side")
  check(b.foeParticipants[2][1] and b.foeParticipants[2][2], "both of the party share in both")
  check(b.foes[2].side == b.sides[2] and b.allies[2].side == b.sides[1], "everyone knows their side")
  eq(HgBattles.foes(), 2, "two foes stand")
  b.said = {}
  check(b:_throw(4), "a ball at two is taken note of")
  eq(table.concat(b.said, ","), "NO SHOT,choose 1", "...but refused")
  eq(bag, 3, "...and not spent")
  b.said = {}
  b:_act()
  eq(table.concat(b.said, ","), "794,choose 1", "no running from two, and no turn lost")
  b:_act("tackle")
  eq(b.used, "tackle", "a move is the engine's business")

  b.foe, b.foes[1].hp = b.foes[2], 0
  b:_throw(4)
  check(b.queued and b.queued.kind == "item" and b.queued.item == 4 and bag == 3, "at the last one: thrown in the turn")
  b.said, shakes = {}, 2
  b:_blocked(4)
  eq(thrown, 1, "the throw is seen")
  eq(table.concat(b.said, ","), "857,865,advance", "a miss goes on with the turn")
  shakes = 4
  b:_blocked(4)
  check(b.result == "caught" and b.captured == "kept" and bag == 1, "caught")
  b.said, b.away = {}, false
  b:_act()
  eq(table.concat(b.said, ","), "794,turn", "a failed run costs the turn")
  b.away = true
  b:_act()
  eq(b.result, "fled", "a run from the last one")
  HgBattles.stop()
  check(motion.ball == ball and HgBattles.foes() == 0, "all put back at the end")

  local one = battle({ { name = "A" } })
  HgBattles.pair(one, { species = 129, level = 8 }, {}, WildDouble)
  eq(#one.allies, 1, "a party of one stands alone")
  HgBattles.stop()
end

-- the engine without a piece of it: the plain battle, nothing left wrapped
do
  local battler, scenery = motion.battler, pictures.scenery
  pictures.scenery = nil
  local made = HgBattles.herd(battle(), { { species = 278 } }, { kind = "land" }, WildHerd)
  check(made == false and motion.battler == battler, "a missing piece: refused, nothing left behind")
  pictures.scenery = scenery
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hg_battles_unit_test: all passed")
