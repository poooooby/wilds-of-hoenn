-- Run: lua tests/pmd_renderer_unit_test.lua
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

local modules = {}
local V = { path = ".", mod = {} }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end
local PmdRenderer = V.require("pmd_renderer")
local Config = V.require("config")
-- these tests are about the Walk <-> Idle switch itself: no grace period (see the linger tests in pmd_renderer_unit_test.lua)
local REAL_LINGER = Config.PMD_WALK_LINGER
Config.PMD_WALK_LINGER = 0

-- ------- rowFor: baked row order is down, right, up, left
eq(PmdRenderer.rowFor("down"), 0, "down is row 0")
eq(PmdRenderer.rowFor("right"), 1, "right is row 1")
eq(PmdRenderer.rowFor("up"), 2, "up is row 2")
eq(PmdRenderer.rowFor("left"), 3, "left is row 3")
eq(PmdRenderer.rowFor(nil), 0, "unknown facing reads as down")

-- ------- frameAt: walks the per-frame tick durations, then loops
local walk = { 6, 10, 6, 10 } -- Treecko Walk
eq(PmdRenderer.frameAt(walk, 0), 0, "tick 0 is frame 0")
eq(PmdRenderer.frameAt(walk, 5), 0, "last tick of frame 0")
eq(PmdRenderer.frameAt(walk, 6), 1, "first tick of frame 1")
eq(PmdRenderer.frameAt(walk, 15), 1, "last tick of frame 1")
eq(PmdRenderer.frameAt(walk, 16), 2, "frame 2 starts at 16")
eq(PmdRenderer.frameAt(walk, 22), 3, "frame 3 starts at 22")
eq(PmdRenderer.frameAt(walk, 31), 3, "last tick of the loop")
eq(PmdRenderer.frameAt(walk, 32), 0, "the loop wraps")
eq(PmdRenderer.frameAt(walk, 32 * 7 + 7), 1, "and keeps wrapping")
eq(PmdRenderer.frameAt({ 40, 4, 2 }, 41), 1, "idle: a long hold then quick frames")
eq(PmdRenderer.frameAt({}, 10), 0, "no durations is frame 0, never an error")
eq(PmdRenderer.frameAt(walk, nil), 0, "nil clock is frame 0")

-- ------- placement: ground point onto the tile's feet spot
local entry = { ax = 15.5, ay = 19.5 }
local x, y = PmdRenderer.placement(entry, 1, 12, 100, 50)
eq(x, math.floor(108 - 15.5 + 0.5), "ground point sits on the tile's horizontal centre")
eq(y, math.floor(62 - 19.5 + 0.5), "ground point sits groundY below the tile top")
local x2 = PmdRenderer.placement(entry, 2, 12, 100, 50)
eq(x2, math.floor(108 - 31 + 0.5), "scale moves the anchor with the art")

-- ------- stepStart: Base, A, Base, B -- a step lands on a Base frame
local W = { 6, 10, 6, 10 }
eq(PmdRenderer.stepStart(W, false), 6, "an A step starts at the A frame")
eq(PmdRenderer.stepStart(W, true), 22, "a B step starts at the B frame")
eq(PmdRenderer.frameAt(W, PmdRenderer.stepStart(W, false)), 1, "A step begins on frame 1 (A)")
eq(PmdRenderer.frameAt(W, PmdRenderer.stepStart(W, true)), 3, "B step begins on frame 3 (B)")
eq(PmdRenderer.stepStart({ 8, 10, 8, 10 }, true), 26, "Charizard's walk: B step at 26")
eq(PmdRenderer.stepStart({ 5, 5, 5 }, true), 0, "a non-4-frame loop has no steps")

local function framesOf(r, ticks)
  local seen, order = {}, {}
  for _ = 1, ticks do
    local f = PmdRenderer.frameAt(W, r.clock)
    if not seen[f] then seen[f] = true order[#order + 1] = f end
    r:advance(true)
  end
  return order
end

-- ------- advance: walk while moving, idle while standing
local r = PmdRenderer.new({}, 252, false, { walk = { cols = 4, durations = W }, idle = { cols = 3 } })
eq(r.anim, "idle", "starts on the Idle loop")
r:advance(false) r:advance(false)
eq(r.clock, 2, "idle clock counts ticks")

-- step 1 = A then Base, step 2 = B then Base, step 3 = A again; each one
-- ends on the Base frame so it flows into Idle without a snap
r:advance(true)
eq(r.anim, "walk", "moving switches to Walk")
local o = framesOf(r, 16)
eq(table.concat(o, ","), "1,2", "step 1 plays A then Base")
eq(PmdRenderer.frameAt(W, r.clock), 3, "...and continuing straight on would be the B step")
r:advance(false)
eq(r.anim, "idle", "stopping returns to Idle")
eq(r.clock, 0, "and restarts it")
r:advance(true)
o = framesOf(r, 16)
eq(table.concat(o, ","), "3,0", "step 2 plays B then Base")
r:advance(false)
r:advance(true)
o = framesOf(r, 16)
eq(table.concat(o, ","), "1,2", "step 3 is an A step again")

-- continuous walking (no stop between steps) alternates by itself
r:advance(false)
r:advance(true)
o = framesOf(r, 32)
local seq = table.concat(o, ",")
check(seq == "1,2,3,0" or seq == "3,0,1,2", "two unbroken steps alternate A/B, each landing on Base (" .. seq .. ")")

Config.PMD_WALK_SPEED = 2
r:advance(false) r:advance(true)
local before = r.clock
r:advance(true)
eq(r.clock, before + 2, "PMD_WALK_SPEED scales only the walk clock")
Config.PMD_WALK_SPEED = 1

-- ------- true-size scale: global PMD_SCALE x the species' baked scale
eq(PmdRenderer.scaleOf({ scale = 1.5 }), 1, "baked species scale is ignored by default")
Config.PMD_TRUE_SIZE = true
eq(PmdRenderer.scaleOf({ scale = 1.5 }), 1.5, "species scale is used")
eq(PmdRenderer.scaleOf({}), 1, "no baked scale reads as 1")
Config.PMD_SCALE = 2
eq(PmdRenderer.scaleOf({ scale = 1.25 }), 2.5, "global PMD_SCALE multiplies it")
Config.PMD_SCALE = 1
local cw, ch = PmdRenderer.contentSize({ gutter = 2, scale = 1.5, walk = { cw = 34, ch = 28 } })
eq(cw, 45, "content width = (cell - gutters) x scale")
eq(ch, 36, "content height likewise")
eq(select(1, PmdRenderer.contentSize(nil)), 0, "no info -> 0")
Config.PMD_TRUE_SIZE = false

-- ------- idleDelay: rest on Idle's first frame before the loop plays
local f = PmdRenderer.new({}, 252, false, { walk = { cols = 4, durations = W }, idle = { cols = 3 } })
f.idleDelay = 3
f:advance(true)
f:advance(false)
eq(f.anim, "idle", "stopped -> Idle")
for _ = 1, 3 do f:advance(false) end
eq(f.clock, 0, "the clock holds at 0 for the delay")
f:advance(false)
eq(f.clock, 1, "then the Idle loop starts")
f:advance(true) f:advance(false)
for _ = 1, 2 do f:advance(false) end
eq(f.clock, 0, "the delay applies again after the next stop")
-- idleSpeed slows only the Idle loop (the follower uses 0.25 = 75% slower)
local slow = PmdRenderer.new({}, 252, false, { walk = { cols = 4, durations = W }, idle = { cols = 3 } })
slow.idleSpeed = 0.25
for _ = 1, 8 do slow:advance(false) end
eq(slow.clock, 2, "8 ticks at 0.25x advance the Idle loop by 2")
eq(PmdRenderer.frameAt({ 40, 4, 2 }, slow.clock), 0, "fractional clocks still resolve to a frame")
slow:advance(true)
slow:advance(true)
eq(slow.clock, PmdRenderer.stepStart(W, false) + 1, "Walk is not slowed (A step start + 1 tick)")
local noDelay = PmdRenderer.new({}, 252, false, { walk = { cols = 4, durations = W }, idle = { cols = 3 } })
noDelay:advance(true) noDelay:advance(false) noDelay:advance(false)
eq(noDelay.clock, 1, "no idleDelay (wild Pokemon): the loop starts at once")

-- ------- resting: Idle's first frame nudged onto the ground line while a follower holds it
-- (Charmander's first frame is a breath 2-3 px under its stance; Sawk's sits 2 px over it)
local lift = PmdRenderer.restLift({ foot = 25.5 }, { [0] = 27, [1] = 28, [2] = 29, [3] = 28 })
eq(lift[0], 1.5, "Charmander facing down: raised 1.5 px")
eq(lift[1], 2.5, "...facing right: 2.5 px")
eq(lift[3], 2.5, "...facing left: 2.5 px")
eq(lift[2], 1.5, "...facing up: the front's value (a back view reaches lower by design)")
eq(PmdRenderer.restLift({ foot = 33 }, { [0] = 29, [1] = 31, [2] = 29, [3] = 31 })[1], -2,
  "Sawk's first frame stands 2 px high: lowered")
eq(PmdRenderer.restLift({}, { [0] = 27 }), nil, "no foot: no nudge")
eq(PmdRenderer.restLift({ foot = 20 }, nil), nil, "unreadable pixels: no nudge")
local rs = PmdRenderer.new({}, 4, false, { walk = { cols = 4, durations = W }, idle = { cols = 4, durations = { 12, 8, 8, 8 } } })
rs.idleDelay = 3
rs:advance(true) rs:advance(false)
eq(rs.restEase, 1, "stopping with a delay: the nudge is on")
for _ = 1, 3 do rs:advance(false) end
eq(rs.restEase, 1, "...for the whole hold")
eq(rs.clock, 0, "...on the first frame")
rs:advance(false)
check(rs.restEase < 1 and rs.restEase > 0, "the loop starts: the nudge eases out")
for _ = 1, 20 do rs:advance(false) end
eq(rs.restEase, 0, "...and is gone")
rs:advance(true)
eq(rs.restEase, 0, "walking: no nudge")
local wild = PmdRenderer.new({}, 4, false, { walk = { cols = 4, durations = W }, idle = { cols = 4, durations = { 12, 8, 8, 8 } } })
wild:advance(true) wild:advance(false)
eq(wild.restEase, 0, "no idleDelay (a wild Pokemon): its Idle plays as drawn")
eq(wild:restOffset(1), 0, "...no nudge, and its sheet is never scanned")
rs.restEase = 1
eq(rs:restOffset(1), 0, "no pixels to read (no love): no nudge")

-- ------- a big one's back view raised so its feet are not below the player's (rowLift)
do
  -- a 2-frame sheet of 4 x 6 cells, 2 rows: row 0 art ends at y 3 / 4, row 1 at 6 / 6
  local w, h, cw, ch = 8, 12, 4, 6
  local px = {}
  for i = 1, w * h do px[i] = "    " end
  local function dot(x, y) px[y * w + x + 1] = "­­­­" end
  dot(1, 2) -- row 0 frame 0: bottom 3
  dot(5, 3) -- row 0 frame 1: bottom 4
  dot(1, 11) -- row 1 frame 0: bottom 6
  dot(6, 10) dot(6, 11) -- row 1 frame 1: bottom 6
  local feet = PmdRenderer.rowFeetFrom(table.concat(px), w, h, cw, ch, { 30, 10 })
  eq(feet[0], 3, "a row's feet: the bottom it shows most of the time (frame 0 is held 30 of 40 ticks)")
  eq(feet[1], 6, "...per row")
  local even = PmdRenderer.rowFeetFrom(table.concat(px), w, h, cw, ch, { 10, 10 })
  eq(even[0], 3.5, "...held as long: between the two")

  -- Lugia's Walk: ay 52.5, foot 51 (front rows); its back view stands on 65
  local lugia = { ay = 52.5, foot = 51 }
  eq(PmdRenderer.liftOf(lugia, 51, 1, 1), 0, "a row on the species' foot: not moved")
  eq(PmdRenderer.liftOf(lugia, 65, 1, 1), 11.5, "the back view 14 px lower: raised to the player's feet line")
  eq(PmdRenderer.liftOf(lugia, 65, 2, 1), 23, "...at the drawn scale")
  -- Groudon's Walk: ay 47.5, foot 53 -- its art reaches 5.5 below the anchor; grown x1.25 about it
  local groudon = { ay = 47.5, foot = 53 }
  eq(PmdRenderer.liftOf(groudon, 53, 1, 1), 0, "art standing on its foot: not moved")
  check(math.abs(PmdRenderer.liftOf(groudon, 53, 1, 1.25) - 1.375) < 1e-9,
    "...grown by gen3-hd-sprites about its anchor: raised by what reaches below")
  -- flyers and floaters keep their hover: never lowered
  local flyer = { ay = 40, foot = 30 } -- art 10 px above its shadow point
  eq(PmdRenderer.liftOf(flyer, 30, 1, 1), 0, "a flyer above its shadow: not lowered")
  eq(PmdRenderer.liftOf(flyer, 25, 1, 1.5), 0, "...any row, any size")
  eq(PmdRenderer.liftOf(flyer, 44, 1, 1), 3, "...only a row reaching below the feet line is raised")
  eq(PmdRenderer.liftOf({}, 60, 1, 1), 0, "no anchor / foot: not moved")
  local one = PmdRenderer.new({}, 4, false, { walk = { cols = 4, durations = W }, sleep = { rows = 1, cols = 1 } })
  eq(one:rowLift(one.info.sleep, "x.png", 0, 1), 0, "a one-row animation (no facing): not moved")
end

-- ------- recall: the follower shrinking into the player while they surf
eq(PmdRenderer.ease(0), 0, "ease(0) = 0")
eq(PmdRenderer.ease(1), 1, "ease(1) = 1")
eq(PmdRenderer.ease(0.5), 0.5, "ease(0.5) = 0.5 (smoothstep is symmetric)")
check(PmdRenderer.ease(0.25) < 0.25 and PmdRenderer.ease(0.75) > 0.75, "ease starts and ends gently")
eq(PmdRenderer.ease(-3), 0, "ease clamps below 0")
eq(PmdRenderer.ease(7), 1, "ease clamps above 1")
do
  -- follower tile at (100, 80), player tile at (140, 60), lift 8
  local x, y, mul = PmdRenderer.recallBlend(1, 100, 80, 140, 60, 8)
  check(x == 100 and y == 80 and mul == 1, "recall 1: drawn exactly where the follower is, full size")
  x, y, mul = PmdRenderer.recallBlend(0, 100, 80, 140, 60, 8)
  check(x == 140 and y == 60 - 8 and mul == 0, "recall 0: inside the player (raised toward their body), size 0")
  x, y, mul = PmdRenderer.recallBlend(0.5, 100, 80, 140, 60, 8)
  check(x == 120 and y == 70 - 4 and mul == 0.5, "recall 0.5: halfway across, half size, half the lift")
  local x2 = PmdRenderer.recallBlend(0.25, 100, 80, 140, 60, 8)
  check(x2 > 120 and x2 < 140, "a quarter recalled is closer to the player than halfway")
end
local rr = PmdRenderer.new({}, 252, false, { walk = { cols = 4, durations = W }, idle = { cols = 3 } })
eq(rr.recall, 1, "a new renderer is fully out")
rr.recall = 0
check(pcall(function() rr:draw(0, 0, 0, 0, "down", "stand", false) end), "drawing while fully recalled never throws")

-- ------- a follower action scene: its facing and offset reach the draw call
do
  local drawn = {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy) return { qx = qx, qy = qy } end,
    draw = function(_img, quad, dx, dy) drawn[#drawn + 1] = { quad = quad, x = dx, y = dy } end,
    setColor = function() end,
  } }
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 120, 104 end } end } }
  local info = { gutter = 2,
    walk = { cols = 4, cw = 30, ch = 26, durations = W, ax = 15.5, ay = 19.5 },
    idle = { cols = 3, cw = 29, ch = 31, durations = { 40, 4, 2 }, ax = 15.5, ay = 25.5 } }
  local ar = PmdRenderer.new(fakeMod, 4321, false, info)
  ar:draw(100, 50, 0, 0, "down", "stand", false)
  local base = drawn[#drawn]
  check(base ~= nil, "a normal draw reaches love.graphics.draw")
  eq(base.quad.qy, 0, "facing down uses row 0")
  ar.act = { dx = 16, dy = -8, facing = "left" }
  ar:draw(100, 50, 0, 0, "down", "stand", false)
  local moved = drawn[#drawn]
  eq(moved.quad.qy, 3 * 31, "an action's facing replaces the engine's (left = row 3)")
  eq(moved.x, base.x + 16, "an action's x offset moves the sprite")
  eq(moved.y, base.y - 8, "an action's y offset moves the sprite")
  ar.act = nil
  ar:draw(100, 50, 0, 0, "down", "stand", false)
  eq(drawn[#drawn].x, base.x, "clearing the action restores the normal draw")
  love = savedLove
end

-- ------- overworld fights: named animations, sinking, flashing
do
  local info = { gutter = 2,
    walk = { cols = 4, cw = 30, ch = 26, durations = W, ax = 15.5, ay = 19.5 },
    idle = { cols = 3, cw = 29, ch = 31, durations = { 40, 4, 2 }, ax = 15.5, ay = 25.5 },
    attack = { cols = 5, cw = 40, ch = 40, durations = { 2, 2, 2, 2, 2 }, ax = 20, ay = 30 } }
  local r = PmdRenderer.new({}, 4321, false, info)
  r:advanceAs("attack", 2)
  eq(r.anim, "attack", "advanceAs switches to the named animation")
  eq(r.clock, 2, "...and runs its clock at the given rate")
  r:advanceAs("attack", 2)
  eq(r.clock, 4, "...continuing")
  r:advanceAs("hurt", 2)
  eq(r.anim, "idle", "a species without that sheet shows Idle instead")
  eq(r.clock, 6, "...at triple the rate, so it still reads as action")
  r:advance(true)
  eq(r.anim, "walk", "ordinary advance still works afterwards")
  r.walkMul = 2
  local before = r.clock
  r:advance(true)
  eq(r.clock, before + 2, "walkMul speeds up the Walk clock (the charge)")
  local h = r:visualHeight()
  eq(h, (26 - 4) * 1, "visualHeight is the sprite's content height")

  -- sinking and flashing reach the draw call
  local drawn = {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy) return { qx = qx, qy = qy } end,
    draw = function(_i, _q, dx, dy, _r, sx, sy) drawn[#drawn + 1] = { x = dx, y = dy, sx = sx, sy = sy, color = drawn.cur } end,
    setColor = function(...) drawn.cur = { ... } end,
  } }
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 200, 200 end } end } }
  local pr = PmdRenderer.new(fakeMod, 4321, false, info)
  pr:draw(100, 50, 0, 0, "down", "stand", false)
  local base = drawn[#drawn]
  pr.act = { sink = 0.5 }
  pr:draw(100, 50, 0, 0, "down", "stand", false)
  local sunk = drawn[#drawn]
  eq(sunk.sx, base.sx, "sinking keeps the width")
  eq(sunk.sy, base.sy * 0.5, "...and squashes the height")
  check(sunk.y > base.y, "...toward the feet (the ground point stays put)")
  check(math.abs((sunk.y + 25.5 * sunk.sy) - (base.y + 25.5 * base.sy)) <= 0.5, "the ground point stays put (to the pixel)")
  local count = #drawn
  pr.act = { sink = 1 }
  pr:draw(100, 50, 0, 0, "down", "stand", false)
  eq(#drawn, count, "fully sunk draws nothing")
  pr.act = { flash = 1 }
  pr:draw(100, 50, 0, 0, "down", "stand", false)
  check(drawn[#drawn].color and drawn[#drawn].color[2] < 1, "a flash tints the sprite red")
  pr.act = nil
  love = savedLove
end

-- ------- SuperVoxel69's card hook: a plain frame goes over as a card, at the flat draw's spot
do
  local drawn, got = {}, {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy) return { qx = qx, qy = qy } end,
    draw = function(_i, _q, dx, dy, _r, sx, sy) drawn[#drawn + 1] = { x = dx, y = dy, sx = sx, sy = sy } end,
    setColor = function() end,
  } }
  local Hd = V.require("hd_field")
  local VC = V.require("voxel_cards")
  local info = { gutter = 2,
    walk = { cols = 4, cw = 30, ch = 26, durations = W, ax = 15.5, ay = 19.5 },
    idle = { cols = 3, cw = 29, ch = 31, durations = { 40, 4, 2 }, ax = 15.5, ay = 25.5 } }
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 200, 200 end } end } }
  local pr = PmdRenderer.new(fakeMod, 4321, false, info)
  Hd.cards = true
  local function asCard(act)
    pr.act = act
    Hd.cardHook = true
    VC.api = { capturing = function() return true end, card = function(s)
      got[#got + 1] = { x = s.x, y = s.y, ox = s.ox, oy = s.oy, scale = s.scale, flip = s.flip }
      return true
    end }
    pr._svCard = VC.stamp
    local n = #drawn
    pr:draw(100, 50, 20, 10, "down", "stand", false)
    local card = got[#got]
    got[#got] = nil
    Hd.cardHook, VC.api = false, nil
    return card, #drawn - n
  end
  pr.act = { dx = 3, dy = -5 }
  pr:draw(100, 50, 20, 10, "down", "stand", false)
  local f = drawn[#drawn]
  local c, draws = asCard({ dx = 3, dy = -5 })
  check(c ~= nil and draws == 0, "card hook (PMD): a plain frame is handed over, nothing drawn")
  check(c.x == 108 and c.y == 66 and c.flip == false, "...on the actor's feet, never mirrored (PMD has every facing)")
  check(math.abs(f.x + c.ox * c.scale - 88) < 1e-9 and math.abs(f.y + c.oy * c.scale - 56) < 1e-9,
    "...the frame point under its feet is the flat draw's")
  eq(c.scale, f.sx, "...at the flat draw's scale")
  c, draws = asCard({ sink = 0.5 })
  check(c == nil and draws == 1, "card hook (PMD): squashed -> drawn the usual way")
  info.walk.waterline, info.idle.waterline, info.idle.bowl = 20, 20, 3
  pr.swimming = true
  c, draws = asCard(nil)
  check(c == nil and draws >= 1, "card hook (PMD): swimming (body + foam band, two pieces) -> drawn the usual way")
  pr.swimming = false
  pr.act = nil
  Hd.cards = false
  love = savedLove
end

-- ------- the grace period: one-tick gaps between steps do not flick to Idle
do
  Config.PMD_WALK_LINGER = REAL_LINGER
  check(REAL_LINGER and REAL_LINGER > 0, "the real default has a walk grace period (" .. tostring(REAL_LINGER) .. " ticks)")
  local info = { walk = { cols = 4, durations = W }, idle = { cols = 3, durations = { 40, 4, 2 } } }
  local r = PmdRenderer.new({}, 252, false, info)
  for _ = 1, 5 do r:advance(true) end
  eq(r.anim, "walk", "walking")
  local clock = r.clock
  r:advance(false) -- a one-tick gap between steps
  eq(r.anim, "walk", "a single tick of 'not moving' stays on the Walk animation")
  r:advance(true)
  eq(r.anim, "walk", "...and the walk carries on")
  check(r.clock > clock, "...with its clock still running (no restart from frame 0)")
  -- a real stop: after the grace period it goes to Idle
  for _ = 1, REAL_LINGER do r:advance(false) end
  eq(r.anim, "walk", "still walking for the grace period")
  r:advance(false)
  eq(r.anim, "idle", "then it settles into Idle")
  -- a gap that comes right back never touches the idle pose
  local r2 = PmdRenderer.new({}, 252, false, info)
  local sawIdle = false
  for i = 1, 200 do
    r2:advance(i % 17 ~= 0) -- moving, with a 1-tick gap every 17 ticks
    if r2.anim == "idle" then sawIdle = true end
  end
  check(not sawIdle, "a long walk with a gap every step never shows the Idle pose")
  Config.PMD_WALK_LINGER = 0
end

-- ------- swimming: the quad is cut at the baked waterline
do
  local body, band = PmdRenderer.cropHeight({ ch = 26, waterline = 17, bowl = 3 })
  eq(body, 14, "the sheet is cut at the top of the foam bowl")
  eq(band, 17, "...and the band sheet at its bottom, the waterline")
  body, band = PmdRenderer.cropHeight({ ch = 26, waterline = 40, bowl = 3 })
  eq(band, 26, "...never past the cell")
  body, band = PmdRenderer.cropHeight({ ch = 26, waterline = 0, bowl = 3 })
  check(body == 1 and band == 1, "...nor empty")
  body, band = PmdRenderer.cropHeight({ ch = 26, waterline = 17 })
  check(body == 17 and band == 17, "no bowl depth: a straight cut")
  -- a swimmer stands on its waterline: row 17 of the cell lands on the swim spot
  local _, sy = PmdRenderer.placement({ ax = 15.5, ay = 19.5 }, 1, 14, 0, 0, 17)
  eq(sy, 14 - 17, "the waterline (not the feet) sits on the swim spot")
  local _, gy = PmdRenderer.placement({ ax = 15.5, ay = 19.5 }, 1, 12, 0, 0)
  eq(gy, math.floor(12 - 19.5 + 0.5), "on land the feet still do")
end
eq(PmdRenderer.cropHeight({ ch = 26 }), nil, "no waterline: drawn whole")
eq(PmdRenderer.cropHeight(nil), nil, "...nor without an entry")
check(PmdRenderer.new(V.mod, 7, false, { walk = { ch = 26, waterline = 17 }, idle = {} }):canSwim(), "art with a waterline can swim")
check(not PmdRenderer.new(V.mod, 7, false, { walk = { ch = 26 }, idle = {} }):canSwim(), "an old bake without one cannot")
check(PmdRenderer.new(V.mod, 7, false, { walk = {}, idle = {} }).swimming == false, "a new sprite is not swimming")

-- ------- draw is a no-op (never an error) without art or love
check(pcall(function() r:draw(0, 0, 0, 0, "down", "stand", false) end), "draw without art/love never throws")

-- ------- headLift: just above the highest point the art reaches over Walk and Idle
do
  local Cfg = V.require("config")
  local info = {
    walk = { cols = 4, cw = 40, ch = 44, ax = 20, ay = 33.5, top = 2, waterline = 30, bowl = 3 },
    idle = { cols = 3, cw = 34, ch = 41, ax = 17, ay = 34.5, top = 2, waterline = 29, bowl = 3 },
  }
  local h = PmdRenderer.new({}, 128, false, info)
  h.hdScale = function() return 1 end
  local s = PmdRenderer.scaleOf(info)
  local want = 16 - PmdRenderer.groundOf(info.idle, s) + (34.5 - 2) * s -- idle reaches higher above its anchor
  check(math.abs(h:headLift() - want) < 1e-9, ("headLift = ground offset + (ay - top) x scale, the higher of walk / idle (%.2f)"):format(h:headLift()))
  check(h:headLift() < h:visualHeight() + 16, "lower than the old full-cell lift")
  h.hdScale = function() return 1.5 end
  check(h:headLift() > want, "gen3-hd-sprites' bigger size lifts it with the art")
  h.hdScale = function() return 1 end
  h.swimming = true
  local swimWant = 16 - (Cfg.PMD_SWIM_Y or 18) + (30 - 2) * s -- walk: waterline 30 is the anchor
  check(math.abs(h:headLift() - swimWant) < 1e-9, "swimming: measured from the waterline anchor")
  local old = PmdRenderer.new({}, 128, false, { walk = { cols = 4, cw = 40, ch = 44, ax = 20, ay = 33.5 } })
  old.hdScale = function() return 1 end
  check(old:headLift() == old:visualHeight(), "an index without `top` falls back to the visible height")
end

-- ------- standing on the ground: the feet where the player's are (PMD_FEET_Y 15)
check(Config.PMD_FEET_Y == 15, "the feet line is the player's: 1 px above the tile's bottom")
check(PmdRenderer.groundOf({ ay = 30, foot = 31 }, 1) == 14, "feet just under the shadow point: shadow 1 px above the feet line")
check(PmdRenderer.groundOf({ ay = 30, foot = 34 }, 1) == 11, "hooves 4 px below the shadow: that foot line on the feet line")
check(PmdRenderer.groundOf({ ay = 30, foot = 34 }, 0.5) == 13, "...at the size it is drawn")
check(PmdRenderer.groundOf({ ay = 30, foot = 22 }, 1) == 14, "a flyer hovering over its shadow keeps the hover")
check(PmdRenderer.groundOf({ ay = 30 }, 1) == 14, "an old bake without `foot`: shadow 1 px above the feet line")

-- ------- how far a side view reaches ahead of its anchor (follower spacing)
do
  -- two 6 x 2 cells side by side, 4 rows (down / right / up / left); anchor column 2
  local W, CW, CH = 12, 6, 2
  local px = {}
  for i = 1, W * CH * 4 do px[i] = "\0\0\0\0" end
  local function set(row, col, x, y) px[(row * CH + y) * W + col * CW + x + 1] = "\255\255\255\255" end
  set(1, 0, 1, 0) set(1, 1, 5, 1) -- right row: art from x 1 (frame 0) to x 5 (frame 1)
  set(3, 0, 0, 1) set(3, 0, 3, 0) -- left row: x 0..3
  local bytes = table.concat(px)
  eq(PmdRenderer.sideReachFrom(bytes, W, CW, CH, 1, 2, "right"), 4, "facing right: from the anchor to the art's right edge, over every frame")
  eq(PmdRenderer.sideReachFrom(bytes, W, CW, CH, 3, 2, "left"), 2, "facing left: from the anchor to its left edge")
  eq(PmdRenderer.sideReachFrom(bytes, W, CW, CH, 2, 2, "left"), nil, "an empty row: nothing to measure")
end

-- ------- sheet paths kept per renderer (asked every draw)
do
  local info = { walk = { cols = 4, durations = W, shiny = true }, idle = { cols = 3 } }
  local pr = PmdRenderer.new({}, 252, true, info)
  local p1 = PmdRenderer._pathOf(pr, "walk")
  eq(p1, "assets/pmd/walk/252-shiny.png", "the walk sheet's path")
  check(PmdRenderer._pathOf(pr, "walk") == p1 and pr._paths.sheet.walk == p1, "...kept, not built again")
  eq(PmdRenderer._pathOf(pr, "idle"), "assets/pmd/idle/252-normal.png", "an animation with no shiny sheet reads the normal one")
  eq(PmdRenderer._pathOf(pr, "hop"), nil, "an animation the bake has not: none")
  eq(PmdRenderer._pathOf(pr, "walk", true), nil, "no waterline: no swim band")
  pr.dex = 253
  eq(PmdRenderer._pathOf(pr, "walk"), "assets/pmd/walk/253-shiny.png", "a changed species is looked up again")
  pr.shiny = false
  eq(PmdRenderer._pathOf(pr, "walk"), "assets/pmd/walk/253-normal.png", "...and a changed shiny flag")
end

print("")
-- ------- poses played once: held on their last frame, played back to frame 0
do
  local info = { idle = { durations = { 10, 10 } }, sit = { durations = { 8, 8, 8 }, rows = 1, facing = "up" } }
  local pr = PmdRenderer.new({}, 263, false, info)
  eq(PmdRenderer.animTicks(info, "sit"), 24, "a pose's length: its frames' durations")
  eq(PmdRenderer.animTicks(info, "faint"), 0, "...none without the sheet")
  eq(PmdRenderer.facingOf(info, "sit"), "up", "a back-view pose wants the Pokemon facing up")
  eq(PmdRenderer.facingOf(info, "idle"), nil, "...any other, any way")
  for _ = 1, 100 do pr:advanceAs("sit", 1) end
  eq(PmdRenderer.frameAt(info.sit.durations, pr.clock), 2, "sat down: held on its last frame, not looped")
  for _ = 1, 10 do pr:advanceAs("sit", -1) end
  eq(PmdRenderer.frameAt(info.sit.durations, pr.clock), 1, "played back: getting up")
  for _ = 1, 100 do pr:advanceAs("sit", -1) end
  eq(pr.clock, 0, "...and back on its first frame, no further")
  for _ = 1, 25 do pr:advanceAs("idle", 1) end
  check(pr.clock > 20, "a looping animation still loops")
end

-- ------- fakeStep: a one-frame walk rises, stretches, lands squashed and sways side to side
do
  local cfg = { period = 16, lift = 2, stretch = 0.05, widen = 0.6, sway = 1 }
  local lift, my, mx, sway = PmdRenderer.fakeStep(0, 1, cfg)
  eq(lift, 0, "a footfall: on the ground")
  check(my < 1 and mx > 1, "...squashed and wider on landing")
  lift, my, mx, sway = PmdRenderer.fakeStep(8, 1, cfg)
  check(math.abs(lift - 2) < 1e-9, "mid-step: up by the lift")
  check(my > 1 and mx < 1, "...stretched and narrower")
  check(sway > 0.99, "...swayed to the starting side")
  local _, _, _, sway2 = PmdRenderer.fakeStep(24, 1, cfg)
  check(sway2 < -0.99, "the next step sways to the other side")
  local _, _, _, sway3 = PmdRenderer.fakeStep(8, -1, cfg)
  check(sway3 < -0.99, "a B step starts on the other side")
  local l16 = PmdRenderer.fakeStep(16, 1, cfg)
  check(math.abs(l16) < 1e-9, "one step = one period: back on the ground")
  -- advance() sets the side each time a walk starts, alternating
  local pr = PmdRenderer.new({}, 1020, false, { walk = { durations = { 10 } }, idle = { durations = { 80 } } })
  pr:advance(true)
  local first = pr.fakeSign
  for _ = 1, 20 do pr:advance(false) end
  pr:advance(true)
  check(first and pr.fakeSign == -first, "each walk from standing starts on the other foot")
end

-- ------- headLiftNow: art tops read per row and cached by path / number; a sheet still
-- loading ("later") is asked again, never remembered as empty
do
  local ActorRenderer = V.require("actor_renderer")
  local realSheetData = ActorRenderer.sheetData
  -- 3 frames x 4 rows of 4x4 cells; row 0's art tops are 1, 2, 3 (median 2), row 2's 0;
  -- every cell's art reaches the cell's bottom (same feet line on every row)
  local cw, ch, cols, rows = 4, 4, 3, 4
  local w, h = cw * cols, ch * rows
  local px = {}
  for i = 1, w * h * 4 do px[i] = 0 end
  local tops = { [0] = { 1, 2, 3 }, [1] = { 1, 1, 1 }, [2] = { 0, 0, 0 }, [3] = { 1, 1, 1 } }
  for row = 0, rows - 1 do
    for col = 0, cols - 1 do
      for y = tops[row][col + 1], ch - 1 do
        local i = ((row * ch + y) * w + col * cw + 1) * 4
        px[i] = 255
      end
    end
  end
  local chars = {}
  for i = 1, #px do chars[i] = string.char(px[i]) end
  local bytes = table.concat(chars)
  local data = { getDimensions = function() return w, h end, getString = function() return bytes end }
  local loading = true
  ActorRenderer.sheetData = function()
    if loading then return nil, "later" end
    return data
  end
  local info = { walk = { cw = cw, ch = ch, ax = 2, ay = 3, durations = { 1, 1, 1 } } }
  local r = PmdRenderer.new({}, 252, false, info)
  r._drawnAnim, r._drawnPath, r._drawnRow = "walk", "test/headnow-a.png", 0
  r.headLift = function() return "fallback" end
  eq(r:headLiftNow(), "fallback", "a sheet still loading: headLift for now")
  loading = false
  local row0 = r:headLiftNow()
  check(type(row0) == "number", "...and read once it has loaded (not kept as empty)")
  r._drawnRow = 2
  local row2 = r:headLiftNow()
  eq(row2 - row0, 2, "each row its own median top (2 vs 0: the head 2 px higher)")
  r._drawnRow = 0
  eq(r:headLiftNow(), row0, "the cached answer is the same")
  ActorRenderer.sheetData = realSheetData
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("pmd_renderer_unit_test: all passed")
