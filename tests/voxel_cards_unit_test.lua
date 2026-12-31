-- Run: lua tests/voxel_cards_unit_test.lua
-- lib/voxel_cards.lua: SuperVoxel69's 3D cards sized to our Pokemon.
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

local modules = {
  pmd_renderer = { contentSize = function(info, k) return info.w * k, info.h * k end },
}
local V = {}
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V)
  return modules[name]
end
local VoxelCards = V.require("voxel_cards")

-- sizes
local hgss = { visualWidth = function() return 64 end, headLift = function() return 60 end }
local w, h = VoxelCards.sizeOf(hgss, "up")
check(w == 64 and h == 60, "HGSS: its drawn width and tallest pose")
hgss.act = { dx = -3, dy = -5 }
w, h = VoxelCards.sizeOf(hgss, "up")
check(w == 70 and h == 65, "...plus a scene's offset (" .. w .. ", " .. h .. ")")
local pmd = { isPmd = true, info = { w = 40, h = 50 }, hdScale = function() return 1.5 end,
  headLift = function() return 62.2 end, frontReach = function(_, f) return f == "left" and 34 or nil end }
w, h = VoxelCards.sizeOf(pmd, "up")
check(w == 60 and h == 63, "PMD: content width x its size, head rounded up (" .. w .. ", " .. h .. ")")
w = VoxelCards.sizeOf(pmd, "left")
eq(w, 68, "PMD side view: twice its reach past the tile's centre when wider")
check(VoxelCards.sizeOf({ headLift = function() return nil end }) == nil, "unknown art: nil")
check(VoxelCards.sizeOf(nil) == nil, "no renderer: nil")

-- a fake SuperVoxel69: its records, its place
local list, count = {}, 0
local placed = 0
local Actors = {
  records = function() return list, count end,
  place = function() placed = placed + 1 end,
}
local finds = 0
local sv = { exports = { lib = { gen3 = function(name) return name == "Actors" and Actors or nil end } } }
local present = false
local mod = { find = function(_, id) finds = finds + 1 return present and id == "supervoxel69" and sv or nil end }
local cards = VoxelCards.new(mod)

-- not installed: nothing noted, looked for again only after RETRY frames
local actors = { { kind = "follower", x = 160, y = 96, facing = "up", renderer = hgss } }
cards:collect(actors, true)
eq(next(cards.w), nil, "no SuperVoxel69: nothing noted")
local before = finds
cards:collect(actors, true)
eq(finds, before, "...and not looked for every frame")
present = true
for _ = 1, VoxelCards.RETRY + 1 do cards:collect(actors, true) end
check(cards.actors == Actors, "found once it is there")
check(Actors._wohCards == true, "...its place is wrapped")

-- the follower's and a wild one's foot points; other actors and the player left alone
hgss.act = nil
actors[2] = { kind = "wild_mon", x = 200, y = 120, facing = "down", renderer = pmd }
actors[3] = { kind = "grass", x = 160, y = 96 }
cards:collect(actors, true)
list = {
  { wx = 168, wz = 112 },                                -- the follower's foot point
  { wx = 208, wz = 136 },                                -- the wild one's
  { wx = 400, wz = 400, kind = "player", pw = 16, ph = 32 }, -- the player elsewhere: its own size
  { wx = 400, wz = 400 },                                -- something else
  { wx = 208, wz = 136, kind = "ball", pw = 16, ph = 15 },   -- a Poke Ball: never a card
}
count = #list
Actors.place()
eq(placed, 1, "the wrapped place still runs")
check(list[1].pw == 64 and list[1].ph == 60, "the follower's card: its size")
check(list[2].pw == 60 and list[2].ph == 63, "the wild one's card: its size")
check(list[3].pw == 16 and list[3].ph == 32, "the player's own size is kept")
check(list[4].pw == nil, "an actor that is not ours keeps the default")
check(list[5].pw == 16 and list[5].ph == 15, "a Poke Ball record is left alone")
-- the partner standing ON the player (a fresh map): the shared card takes the larger size
list = { { wx = 168, wz = 112, kind = "player", pw = 16, ph = 80 } }
count = 1
Actors.place()
check(list[1].pw == 64 and list[1].ph == 80, "sharing the player's card: the larger of each (" .. list[1].pw .. "x" .. list[1].ph .. ")")

-- no 3D view: nothing noted, the records keep the default
cards:collect(actors, false)
list[1].pw, list[1].ph = nil, nil
Actors.place()
eq(list[1].pw, nil, "3D off: nothing filled")

-- a second adapter (a new boot of this mod on the same SuperVoxel69 table) does not wrap twice
local wrapped = Actors.place
local again = VoxelCards.new(mod)
again:collect(actors, true)
check(Actors.place == wrapped, "wrapped once")

-- an error in our part never stops its place
local cards2 = VoxelCards.new(mod)
cards2.actors = Actors
cards.fill = function() error("boom") end
cards:collect(actors, true)
local ok = pcall(Actors.place)
check(ok, "a failing fill is swallowed")
cards.fill = nil

-- THE CARD HOOK (SuperVoxel69 0.1.10+ exports.actors): an older one has none
check(VoxelCards.api == nil, "no exports.actors: no hook")
local cardsGot, capturing = {}, true
sv.exports.actors = {
  api = 2,
  capturing = function() return capturing end,
  card = function(s)
    cardsGot[#cardsGot + 1] = { image = s.image, x = s.x, y = s.y, ox = s.ox, oy = s.oy, scale = s.scale, flip = s.flip }
    return true
  end,
}
local hooked = VoxelCards.new(mod)
local player = { kind = "player", x = 300, y = 300 }
local mon = { renderer = {} }
local partner = { renderer = {} }
actors = {
  player,
  { kind = "wild_mon", x = 200, y = 120, facing = "down", renderer = mon.renderer },
  { kind = "follower", x = 300, y = 300, facing = "down", renderer = partner.renderer }, -- ON the player
}
hooked:collect(actors, true)
check(VoxelCards.api == sv.exports.actors, "found: the hook is on")
check(VoxelCards.ready(mon.renderer), "a wild one on its own foot point may hand a card over")
check(not VoxelCards.ready(partner.renderer), "the partner on the player's foot point may not (it would hide the player)")
capturing = false
check(not VoxelCards.ready(mon.renderer), "...only while SuperVoxel69 captures")
capturing = true
check(VoxelCards.hand("img", nil, 208, 136, 12, 30, 0.75, true), "handed over")
local got = cardsGot[#cardsGot]
check(got.image == "img" and got.x == 208 and got.y == 136 and got.ox == 12 and got.oy == 30
  and got.scale == 0.75 and got.flip == true, "...with its frame, feet, frame point, scale and flip")
check(not VoxelCards.hand("img", nil, 208, 136, 12, 0, 1, false), "a frame point at or below its top edge: not handed")
-- next frame: the partner stepped off the player
actors[3].x = 316
hooked:collect(actors, true)
check(VoxelCards.ready(partner.renderer), "the partner on its own foot point may now")
-- a stale permission (last frame's) never counts
local stamp = VoxelCards.stamp
hooked:collect({ player }, true)
check(VoxelCards.stamp == stamp + 1 and not VoxelCards.ready(mon.renderer), "not collected this frame: no card")
-- a card SuperVoxel69 refuses (or errors on): drawn the usual way
sv.exports.actors.card = function() error("boom") end
check(not VoxelCards.hand("img", nil, 0, 0, 8, 8, 1, false), "an erroring hook: not handed")
-- 3D off: no hook
hooked:collect(actors, false)
check(VoxelCards.api == nil and not VoxelCards.ready(mon.renderer), "3D off: no card")

-- birds on a perch (lib/sky_draw.lua "sky_perch"): stood up on its top after the placing
do
  sv.exports.actors = nil
  local perched = VoxelCards.new(mod)
  local bird = { visualWidth = function() return 20 end, headLift = function() return 18 end }
  perched:collect({ { kind = "sky_perch", x = 32, y = 48, svRenderer = bird, svUp = 40, svShadow = true, facing = "left" } }, true)
  local k = VoxelCards.key(40, 64)
  check(perched.w[k] == 20 and perched.h[k] == 18 and perched.up[k] == 40, "a perched bird's card: its size and height")
  local width
  local recs = { { wx = 40, wz = 64, kind = "card", gy = 7, card = {} }, { wx = 200, wz = 64, kind = "card", gy = 7, card = {} },
    { wx = 40, wz = 64, kind = "player", gy = 7 } }
  eq(perched:raise(recs, 3, function(_, _, w) width = w return 2, 1 end), 1, "one card raised")
  check(recs[1].gy == 42 and recs[1].gz == 1 and recs[1].card.shadow == true and width == 0, "...on the ground there + its height, shadow while it sits")
  check(recs[2].gy == 7 and recs[3].gy == 7, "...no other card, never the player")
  perched:collect({ { kind = "sky_perch", x = 32, y = 48, svRenderer = bird, svUp = 60, svShadow = false } }, true)
  perched:raise(recs, 1, nil)
  check(recs[1].gy == 60 and recs[1].card.shadow == false, "flying off: no shadow")
  perched:collect({}, true)
  eq(perched:raise(recs, 3, nil), 0, "gone: nothing raised")
end

-- marks drawn in code: a stand-in on their owner's feet, a little nearer, with the whole slot
do
  local cards = VoxelCards.new(mod)
  local drawn
  local mark = { kind = "follower_popup", x = 40, y = 10, footX = 40, footY = 64, sortY = 200, i = 3,
    draw = function(self, cx, cy) drawn = { self, cx, cy } end }
  local other = { kind = "ow_something", x = 1, y = 2, draw = function() end }
  local list = { mark, other }
  cards:collect(list, true)
  local w = list[1]
  check(w ~= mark and w.kind == "follower_popup" and w.x == 32 and w.y == 64 - 16 + 3, "a label stands on its owner's feet, 3 px nearer")
  local k = VoxelCards.key(40, 67)
  check(cards.w[k] == 96 and cards.h[k] == 72, "...with the whole slot")
  w.draw(w, 5, 6)
  check(drawn and drawn[1] == mark and drawn[2] == 5 and drawn[3] == 6, "...and draws itself where it was")
  check(list[2] == other, "an actor that names no feet is left alone")
  local again = { mark }
  cards:collect(again, true)
  check(again[1] == w, "the same stand-in every frame")
  local off = { mark }
  cards:collect(off, false)
  check(off[1] == mark, "3D off: the label itself")
end

if failures > 0 then
  io.stderr:write(("voxel_cards_unit_test: %d failure(s)\n"):format(failures))
  os.exit(1)
end
print("voxel_cards_unit_test: all passed")
