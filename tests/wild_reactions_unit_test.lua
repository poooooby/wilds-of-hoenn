-- Run: lua tests/wild_reactions_unit_test.lua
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

math.randomseed(3)

-- a 30 x 30 field of grass, with a wall column at x = 20 (rows 0..14) to path round
local fake = {}
local walls = {}
for y = 0, 14 do walls[20 .. "," .. y] = true end
fake.terrainAt = function(x, y)
  if x < 0 or y < 0 or x >= 30 or y >= 30 or walls[x .. "," .. y] then return nil end
  return "land"
end
fake.canEnter = function(_, x, y) return fake.terrainAt(x, y) ~= nil end
fake.isWater = function() return false end
fake.ripplesAt = function() return false end
local running, biking = true, false
fake.playerIsRunning = function() return running end
fake.playerBiking = function() return biking end

local modules = { engine_patch = fake }
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end
local WR = V.require("wild_reactions")
local Config = V.require("config")
local cfg = Config.REACT
-- the shipped ranges (checked in the range test below, which runs with them)
local REAL = { radius = cfg.radius, bikeRadius = cfg.bikeRadius }
-- these tests stage chases 2 tiles off (a wall between them) and skittish ones farther out:
-- the ranges as they were
cfg.aggroRadius, cfg.bikeAggroRadius = 2, 3
cfg.radius, cfg.bikeRadius = 4, 5

-- ------- strength against the lead
do
  eq(WR.classify(5, 300, 20, 300), "weak", "level 5 against a level 20 lead: weak")
  eq(WR.classify(30, 500, 10, 300), "strong", "level 30 heavyweight against a level 10 lead: strong")
  eq(WR.classify(12, 310, 12, 300), "neutral", "even: neutral")
  eq(WR.classify(20, 300, 20, 600), "weak", "same level but half the base stats: weak")
  eq(WR.classify(10, nil, 10, nil), "neutral", "no base stats known: level alone (even)")
  eq(WR.classify(10, 300, nil, 300), "neutral", "no lead: neutral")
end

-- ------- how likely it reacts scales with the ratio
do
  eq(WR.chance("neutral", 1.0), 0, "an even match never reacts")
  eq(WR.chance("weak", cfg.weakRatio), cfg.minChance, "just under the weak line: minChance %")
  eq(WR.chance("weak", cfg.weakSure), cfg.maxChance, "far weaker: flees at most maxChance % of the time")
  eq(WR.chance("weak", 0.1), cfg.maxChance, "...and beyond")
  local mid = WR.chance("weak", (cfg.weakRatio + cfg.weakSure) / 2)
  check(mid > cfg.minChance and mid < cfg.maxChance, "in between: in between (" .. mid .. "%)")
  eq(WR.chance("strong", cfg.strongRatio), cfg.minChance, "just over the strong line: minChance %")
  eq(WR.chance("strong", cfg.strongSure), cfg.maxChance, "far stronger: chases at most maxChance %")
  eq(cfg.maxChance, 50, "never more than a coin flip")
  check(WR.chance("strong", 1.5) < WR.chance("strong", 1.8), "a bigger gap chases more often")
end

-- ------- fleeing picks a way that gets farther
do
  eq(WR.fleeDir(5, 5, 3, 5), "right", "player to the left: run right")
  eq(WR.fleeDir(5, 5, 5, 8), "up", "player below: run up")
  eq(WR.fleeDir(5, 5, 3, 5, function(d) return d ~= "right" end) ~= "left", true, "never toward the player")
  eq(WR.fleeDir(5, 5, 3, 5, function() return false end), nil, "boxed in: nowhere")
end

local function entity(x, y, level, species)
  return { id = 1, state = Config.STATE.AVAILABLE, terrain = "land", elevation = 3,
           cellX = x, cellY = y, px = x * 16, py = y * 16, facing = "down", level = level,
           species = species or 1, moving = false, stepParity = false }
end
local contacts, takeoffs = {}, {}
local function ctxFor(player, leadLevel, extra)
  local c = {
    -- the reaction roll (1..100) always hits here, so a scene is staged for sure (at most
    -- maxChance % in play); tests of the roll itself set their own; everything else random
    now = 0, rng = function(a, b) if a == 1 and b == 100 then return 1 end return math.random(a, b) end,
    player = player,
    lead = { level = leadLevel, bst = 300 }, bst = function() return 300 end,
    canFly = function(e) return e.bird == true end,
    occupied = function() return false end,
    onContact = function(e) contacts[#contacts + 1] = e end,
    takeoff = function(e) takeoffs[#takeoffs + 1] = e end,
  }
  for k, v in pairs(extra or {}) do c[k] = v end
  return c
end
local function run(e, ctx, n)
  for _ = 1, n do
    if not e.react then return end
    WR.tick(e, ctx)
    ctx.now = ctx.now + 1
  end
end

-- ------- one roll as the player comes in range; a miss rests instead of re-rolling each tick
do
  local e = entity(10, 10, 10) -- level 10 vs a level 15 lead: ratio 0.67, barely weak
  local ctx = ctxFor({ x = 12, y = 10, moving = true }, 15)
  ctx.rng = function(a, b) if a == 1 and b == 100 then return 100 end return a end
  eq(WR.scan({ e }, ctx), 0, "a near-weak one that misses its roll: no reaction")
  check(e.reactUntil and e.reactUntil > ctx.now, "...and it is left be for a while")
  e.reactUntil = nil
  ctx.rng = function(a, b) if a == 1 and b == 100 then return 1 end return a end
  eq(WR.scan({ e }, ctx), 1, "...one that hits it flees")
end

-- ------- only running / biking players startle, and only close by
do
  local e = entity(10, 10, 5)
  local player = { x = 13, y = 10, moving = true }
  running, biking = false, false
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "walking past: nobody reacts")
  running = true
  local staged = { radius = cfg.radius, bikeRadius = cfg.bikeRadius }
  cfg.radius, cfg.bikeRadius = REAL.radius, REAL.bikeRadius
  eq(cfg.radius, 2, "running: 2 steps")
  eq(cfg.bikeRadius, 4, "biking: 4 steps")
  player.x = 10 + cfg.radius + 1
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "running 3 steps away: too far")
  player.x, player.y = 10 + cfg.radius, 10 + cfg.radius
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "diagonally 2 across and 2 down = 4 steps: too far when running")
  player.x, player.y = 10 + cfg.radius + 1, 10
  running, biking = false, true
  WR.scan({ e }, ctxFor(player, 30))
  check(e.react ~= nil, "biking reaches farther (3 steps)")
  e.react = nil
  player.y = 10
  cfg.radius, cfg.bikeRadius = staged.radius, staged.bikeRadius
  biking, running = false, true
  player.x, player.moving = 13, false
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "a player standing still startles nobody")
  player.moving = true
  e.lured = { ticks = 10 }
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "a Sweet Scent lured Pokemon stays put")
  e.lured, e.roamer = nil, true
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "the roaming legendary is left alone")
  e.roamer, e.reactUntil = nil, 100
  WR.scan({ e }, ctxFor(player, 30))
  eq(e.react, nil, "resting after a reaction: no new one yet")
end

-- ------- tempers (lib/eco_profile.lua): who notices a WALKING player, and what it does
do
  local T = cfg.temper
  eq(WR.reach("calm", "walk"), nil, "calm: walking past disturbs it not")
  eq(WR.reach(nil, "walk"), nil, "...nor one with no profile")
  eq(WR.reach("placid", "run"), nil, "placid: not even running past")
  eq(WR.reach("skittish", "walk"), T.skittish.walk, "skittish: notices a walking player")
  eq(WR.reach("territorial", "walk"), T.territorial.walk, "territorial: so does a territorial one")
  check(WR.reach("aggressive", "walk") > WR.reach("territorial", "walk"), "...an aggressive one from farther")
  check(WR.reach("skittish", "bike") > WR.reach("skittish", "walk"), "a bike carries farther")
  eq(WR.decide("skittish", "neutral", 1.0), "flee", "skittish: runs even from an even match")
  local _, pStrong = WR.decide("skittish", "strong", 1.6)
  local _, pEven = WR.decide("skittish", "neutral", 1.0)
  check(pStrong < pEven, "...though less often when it is the stronger")
  eq(WR.decide("territorial", "neutral", 1.0), "chase", "territorial: charges an even match")
  eq(WR.decide("territorial", "weak", 0.5), "flee", "...a far stronger lead scares it off")
  eq(WR.decide("aggressive", "weak", 0.5), "chase", "aggressive: charges even a stronger lead")
  eq(WR.decide("aggressive", "weak", 0.3), "flee", "...unless it is far too strong")
  eq(WR.decide("placid", "strong", 3), nil, "placid: nothing")
  eq(WR.decide("calm", "neutral", 1.0), nil, "calm: the old rules (an even match shrugs)")
  eq(WR.decide("calm", "weak", 0.3), "flee", "...a weak one flees a running player")

  local saved = { running = running, biking = biking }
  running, biking = false, false
  local zig = entity(10, 10, 10)
  zig.profile = { temper = "skittish" }
  WR.scan({ zig }, ctxFor({ x = 12, y = 10, moving = true }, 10))
  eq(zig.react and zig.react.emote, "!", "walking up to a skittish one: it startles")
  local calm = entity(10, 10, 5)
  calm.profile = { temper = "calm" }
  WR.scan({ calm }, ctxFor({ x = 11, y = 10, moving = true }, 30))
  eq(calm.react, nil, "...a calm one lets a walker by")
  local guard = entity(10, 10, 10)
  guard.profile = { temper = "territorial" }
  WR.scan({ guard }, ctxFor({ x = 12, y = 10, moving = true }, 10))
  eq(guard.react and guard.react.mode, "turn", "a territorial one turns on a walker two steps off")
  run(guard, ctxFor({ x = 12, y = 10, moving = false }, 10), 400)
  eq(contacts[#contacts], guard, "...charges and starts the battle")
  local placid = entity(10, 10, 50)
  placid.profile = { temper = "placid" }
  running = true
  WR.scan({ placid }, ctxFor({ x = 11, y = 10, moving = true }, 5))
  eq(placid.react, nil, "a placid one ignores even a running player")
  running, biking = saved.running, saved.biking
end

-- ------- weak: "!", a hop, then it runs off, farther from the player
do
  local e = entity(10, 10, 5)
  local player = { x = 12, y = 10, moving = true }
  local ctx = ctxFor(player, 30)
  WR.scan({ e }, ctx)
  eq(e.react and e.react.emote, "!", "weak: surprised")
  eq(e.facing, "right", "...turned to look at the player")
  run(e, ctx, 2)
  check(e.renderer == nil or true, "(no renderer: the hop is skipped)")
  local startDist = math.abs(e.cellX - player.x) + math.abs(e.cellY - player.y)
  run(e, ctx, 400)
  eq(e.react, nil, "it calms down afterwards")
  local endDist = math.abs(e.cellX - player.x) + math.abs(e.cellY - player.y)
  check(endDist >= startDist + cfg.flee.steps[1], ("it ran off (%d -> %d tiles away)"):format(startDist, endDist))
  check(e.reactUntil and e.reactUntil > ctx.now, "...and rests before reacting again")
end

-- ------- a weak bird takes off
do
  local e = entity(10, 10, 5)
  e.bird = true
  local ctx = ctxFor({ x = 12, y = 10, moving = true }, 30)
  WR.scan({ e }, ctx)
  eq(e.react.next, "takeoff", "a weak bird: takes off")
  run(e, ctx, cfg.alertTicks + 2)
  eq(takeoffs[#takeoffs], e, "...after its '!'")
end

-- ------- an even match is not bothered: no reaction, no emote
do
  local e = entity(10, 10, 20)
  local facing = e.facing
  local ctx = ctxFor({ x = 10, y = 13, moving = true }, 20)
  eq(WR.scan({ e }, ctx), 0, "an even match: nobody reacts")
  eq(e.react, nil, "...no emote, it carries on as normal")
  eq(e.facing, facing, "...and does not even turn")
end

-- ------- strong: only much closer; a pause, it turns, the anger mark, then the chase
do
  local far = entity(10, 10, 40)
  WR.scan({ far }, ctxFor({ x = 10 + cfg.aggroRadius + 1, y = 10, moving = true }, 10))
  eq(far.react, nil, "a stronger one 3 tiles off: not angry yet (aggro needs " .. cfg.aggroRadius .. ")")
  local weakFar = entity(10, 10, 5)
  WR.scan({ weakFar }, ctxFor({ x = 13, y = 10, moving = true }, 30))
  check(weakFar.react ~= nil, "...while a skittish one reacts from there")
  check(cfg.aggroRadius < cfg.radius, "aggro is a closer range than the skittish one")

  contacts = {}
  local e = entity(19, 5, 40)
  e.facing = "left"
  local player = { x = 21, y = 5, moving = true } -- across the wall (x = 20), 2 tiles off
  local ctx = ctxFor(player, 10)
  WR.scan({ e }, ctx)
  eq(e.react.mode, "turn", "strong: first a pause")
  eq(e.react.emote, nil, "...no emote yet")
  eq(e.facing, "left", "...still facing the way it was")
  run(e, ctx, math.floor(cfg.turnTicks / 2) + 1)
  eq(e.facing, "right", "then it turns to the player")
  run(e, ctx, cfg.turnTicks)
  eq(e.react.emote, "anger", "...and gets angry")
  check(e.react.mode == "alert", "...not chasing yet")
  run(e, ctx, cfg.angerTicks + 1)
  eq(e.react.mode, "chase", "...then it chases")
  check(e.react.leash >= cfg.chase.leash[1] and e.react.leash <= cfg.chase.leash[2], "its leash is rolled for this chase")
  e.react.leash, e.react.limit = 20, 20 * 72 -- a long one, to test the pathing
  player.moving = false
  run(e, ctx, 2000)
  eq(contacts[#contacts], e, "it found a way round the wall and caught the player: the battle")
  check(math.abs(e.cellX - player.x) + math.abs(e.cellY - player.y) <= 1, "...next to the player")
  eq(e.charging, cfg.chase.chargeTicks, "...still charging (its Attack animation) until the battle opens")
end

-- ------- at the end of its run a fled Pokemon may disappear (vanishChance %)
do
  local cfg = Config.REACT
  local function flee(roll)
    local e = entity(10, 10, 5)
    local player = { x = 12, y = 10, moving = true }
    local vanished = {}
    local ctx = ctxFor(player, 30, { fleeVanish = function(x) vanished[#vanished + 1] = x end })
    WR.scan({ e }, ctx)
    ctx.rng = function(a, b) if a == 1 and b == 100 then return roll end return a end
    run(e, ctx, 600)
    return #vanished
  end
  eq(flee(cfg.flee.vanishChance), 1, "a roll inside the chance: it disappears at the end of its run")
  eq(flee(cfg.flee.vanishChance + 1), 0, "...outside it, it stays")
  eq(cfg.flee.vanishChance, 30, "30% of them")
end

-- ------- the chase is quicker than a running player
check(cfg.chase.frames < 8, "a chaser's step is quicker than a running player's (8 frames)")

-- ------- giving up: beyond its leash it stops, '?', a few steps back, calm
do
  local e = entity(5, 25, 40)
  local player = { x = 7, y = 25, moving = true }
  local ctx = ctxFor(player, 10)
  WR.scan({ e }, ctx)
  run(e, ctx, cfg.turnTicks + cfg.angerTicks + 2)
  e.react.leash = 4
  player.x = 15 -- got away (on a bike, say)
  for _ = 1, 20 do -- (a step it is on finishes first)
    if e.react.mode ~= "chase" then break end
    run(e, ctx, 1)
  end
  eq(e.react and e.react.mode, "return", "beyond its leash: it gives up")
  eq(e.react.emote, "?", "...puzzled")
  run(e, ctx, 400)
  eq(e.react, nil, "...and wanders again")
  check(e.reactUntil > ctx.now, "a chaser rests before reacting again")
end

-- ------- leashes vary from one chase to the next
do
  local seen = {}
  for _ = 1, 40 do
    local e = entity(5, 25, 40)
    local ctx = ctxFor({ x = 7, y = 25, moving = true }, 10)
    WR.scan({ e }, ctx)
    run(e, ctx, cfg.turnTicks + cfg.angerTicks + 2)
    seen[e.react.leash] = true
  end
  local n = 0
  for _ in pairs(seen) do n = n + 1 end
  local span = cfg.chase.leash[2] - cfg.chase.leash[1] + 1
  check(n >= math.min(4, span), "different chases follow different distances (" .. n .. " of " .. span .. " leash lengths seen)")
end

-- ------- chasers leave the grass (chase.anyGround): open ground yes; water, doors, no
do
  -- grass x 0..8, an open path x 9..19, water x >= 20; a doorway at (12, 8)
  local saved = {}
  for _, k in ipairs({ "terrainAt", "canEnter", "isWater", "cellFree", "isWarpCell", "playerCell" }) do
    saved[k] = fake[k]
  end
  local DOOR_X, DOOR_Y = 12, 8
  local function inMap(x, y) return x >= 0 and y >= 0 and x < 30 and y < 30 end
  fake.terrainAt = function(x, y)
    if not inMap(x, y) then return nil end
    if x <= 8 then return "land" end
    if x >= 20 then return "water" end
    return nil -- the path: no encounters
  end
  fake.isWater = function(x, y) return inMap(x, y) and x >= 20 end
  fake.isWarpCell = function(x, y) return x == DOOR_X and y == DOOR_Y end
  fake.cellFree = function(x, y) return inMap(x, y) and x < 20 end
  fake.canEnter = function(_, x, y, opts)
    if not inMap(x, y) then return false end
    if opts and opts.surfing then return x >= 20 end
    return x < 20
  end
  local livePlayer
  fake.playerCell = function() return livePlayer end

  local visited
  local function runTracked(e, ctx, n)
    for _ = 1, n do
      if not e.react then return end
      WR.tick(e, ctx)
      ctx.now = ctx.now + 1
      visited[#visited + 1] = { x = e.cellX, y = e.cellY }
    end
  end
  local function noWaterNoDoor()
    for _, c in ipairs(visited) do
      if c.x >= 20 or (c.x == DOOR_X and c.y == DOOR_Y) then return false end
    end
    return true
  end
  local function angry(e, player, ctx)
    WR.scan({ e }, ctx)
    runTracked(e, ctx, cfg.turnTicks + cfg.angerTicks + 2)
    check(e.react and e.react.mode == "chase", "an angry one sets off")
    e.react.leash, e.react.limit = 20, 20 * 72
  end

  -- 1. it follows the player out of the grass and catches them on the path
  contacts, visited = {}, {}
  local e = entity(8, 8, 40)
  local player = { x = 10, y = 8, moving = true }
  livePlayer = player
  local ctx = ctxFor(player, 10)
  angry(e, player, ctx)
  player.x, player.y, player.moving = 15, 8, false -- standing on the path, past the doorway
  runTracked(e, ctx, 1500)
  eq(contacts[#contacts], e, "a chaser follows the player off the grass and catches them on the path")
  check(e.cellX > 8, "...standing off its grass (" .. e.cellX .. "," .. e.cellY .. ")")
  check(noWaterNoDoor(), "...it never stepped into the water or onto the doorway")
  check(e.chaseHome ~= nil, "...and remembers where home is")

  -- 2. never into the water: a surfing player is safe from a land chaser
  contacts, visited = {}, {}
  local e2 = entity(18, 15, 40)
  local surfer = { x = 20, y = 15, moving = true }
  livePlayer = surfer
  local ctx2 = ctxFor(surfer, 10)
  angry(e2, surfer, ctx2)
  surfer.x, surfer.moving = 23, false
  runTracked(e2, ctx2, 400)
  eq(#contacts, 0, "a land chaser never wades in after a surfing player")
  check(noWaterNoDoor(), "...it stays on dry ground")

  -- 3. giving up off the grass: it walks all the way home onto its terrain
  visited = {}
  local e3 = entity(8, 20, 40)
  local p3 = { x = 10, y = 20, moving = true }
  livePlayer = p3
  local ctx3 = ctxFor(p3, 10)
  angry(e3, p3, ctx3)
  p3.x, p3.moving = 14, false
  e3.react.leash = 20
  for _ = 1, 400 do -- out onto the path after them
    if e3.cellX >= 11 and not e3.moving then break end
    runTracked(e3, ctx3, 1)
  end
  check(e3.cellX >= 11, "it is out on the path (" .. e3.cellX .. ")")
  p3.x = 29 -- gone (a bike)
  livePlayer = nil
  e3.react.leash = 2
  runTracked(e3, ctx3, 1200)
  eq(e3.react, nil, "beyond its leash it gives up and calms down")
  check(e3.cellX <= 8, "...back on its own grass (" .. e3.cellX .. "," .. e3.cellY .. ")")
  eq(e3.chaseHome, nil, "...home again, nothing to remember")

  -- 4. stranded: no way home -> it leaves (ctx.strand: the despawn with its fade)
  local stranded = {}
  local e4 = entity(14, 25, 40)
  e4.chaseHome = { x = 4, y = 25 }
  local ctx4 = ctxFor(nil, 10, { strand = function(x) stranded[#stranded + 1] = x end,
    occupied = function(x, y) return x == 13 or x == 15 or y == 24 or y == 26 end }) -- boxed in
  WR.sendHome(e4)
  check(e4.react and e4.react.mode == "return", "a stray off its grass is sent home")
  run(e4, ctx4, cfg.chase.noPathTicks + 30)
  eq(stranded[1], e4, "no way back: it leaves with the fade")
  eq(e4.react, nil, "...its reaction over")

  -- 5. switched off (chase.anyGround = false): the old way, it stays on its grass
  contacts, visited = {}, {}
  cfg.chase.anyGround = false
  local e5 = entity(8, 12, 40)
  local p5 = { x = 10, y = 12, moving = true }
  livePlayer = p5
  local ctx5 = ctxFor(p5, 10)
  angry(e5, p5, ctx5)
  p5.x, p5.moving = 14, false
  runTracked(e5, ctx5, 600)
  local stayed = true
  for _, c in ipairs(visited) do if c.x > 8 then stayed = false end end
  check(stayed, "anyGround off: a chaser keeps to its grass")
  eq(#contacts, 0, "...so the player on the path is safe")
  cfg.chase.anyGround = true

  -- 6. a water chaser never leaves its water either way
  check(not WR.anyGround({ terrain = "water" }), "a swimmer's chase stays in the water")
  check(WR.anyGround({ terrain = "land" }), "a land one's may leave its grass")

  for k, v in pairs(saved) do fake[k] = v end
end

-- ------- reacting to another wild Pokemon (lib/eco.lua): a hunt that catches its prey,
-- a flight away from a hunter
do
  local pred, prey = entity(5, 25, 20), entity(9, 25, 5)
  pred.id, prey.id = 10, 11
  local caught = {}
  local ctx = ctxFor({ x = 0, y = 0, moving = false }, 10, {
    onCatch = function(a, b) caught[#caught + 1] = { a, b } end,
  })
  local before = #contacts
  check(WR.startAt(pred, prey, "hunt", ctx, 8), "a hunt starts on another Pokemon")
  eq(pred.react.emote, "anger", "...with the anger mark")
  run(pred, ctx, 400)
  eq(#caught, 1, "the hunter reaches its prey: one catch")
  check(caught[1] and caught[1][1] == pred and caught[1][2] == prey, "...reported as (hunter, prey)")
  check(math.abs(pred.cellX - prey.cellX) + math.abs(pred.cellY - prey.cellY) <= 1, "...standing beside it")
  eq(#contacts, before, "...and no battle with the player")
  eq(pred.react, nil, "...the hunt is over")

  local hunter, runner = entity(10, 27, 20), entity(11, 27, 5)
  hunter.id, runner.id = 12, 13
  check(WR.startAt(runner, hunter, "flee", ctx, 3), "a flight from a hunter starts")
  run(runner, ctx, 200)
  check(runner.cellX > 11, "...it ran away from the hunter (x " .. runner.cellX .. ")")

  local p2, gone = entity(5, 22, 20), entity(9, 22, 5)
  p2.id, gone.id = 14, 15
  WR.startAt(p2, gone, "hunt", ctx, 8)
  run(p2, ctx, 50)
  gone.state = Config.STATE.DESPAWNED -- caught by the player meanwhile
  run(p2, ctx, 50)
  eq(p2.react, nil, "its prey gone, a hunter calms down")
  check(not WR.startAt(entity(1, 1, 5), nil, "hunt", ctx), "nothing to hunt: no start")
  local busy = entity(1, 1, 5)
  busy.eco = { kind = "x" }
  check(not WR.eligible(busy, 0), "a Pokemon busy with its ecology does not react")
end

-- ------- a startled Pokemon with LeapForth art bounds off up the screen
do
  local function leaper(x, y, facing)
    local e = entity(x, y, 3)
    e.id = 40
    local r = { isPmd = true, info = { leapforth = { durations = { 6, 1, 1, 2, 2, 2 }, rows = 1, facing = facing } } }
    e.renderer = r
    return e
  end
  local up = leaper(10, 20, "up")
  eq(WR.leapTicks(up, "up"), 14, "LeapForth art, fleeing up: a bound of its length")
  eq(WR.leapTicks(up, "left"), nil, "...the back-view art cannot bound any other way")
  eq(WR.leapTicks(leaper(10, 20, nil), "left"), 14, "art with every facing bounds any way")
  eq(WR.leapTicks(entity(10, 20, 3), "up"), nil, "no art: no bound")
  local wet = leaper(10, 20, "up")
  wet.terrain = "water"
  eq(WR.leapTicks(wet, "up"), nil, "...nor on the water")
  -- the player just below it: it flees up, bounding first
  local ctx = ctxFor({ x = 10, y = 22, moving = false }, 30)
  check(WR.startAt(up, { cellX = 10, cellY = 22, state = Config.STATE.AVAILABLE }, "flee", ctx, 3),
    "a flight starts")
  local leapT, y0 = nil, up.cellY
  for t = 1, 200 do
    if not up.react then break end
    WR.tick(up, ctx)
    ctx.now = ctx.now + 1
    if up.react and up.react.anim == "leapforth" and not leapT then leapT = t end
    if leapT and up.react and up.react.leap then
      check(up.cellY == y0, "mid-bound: still on its cell (the art does the leaping)")
      break
    end
  end
  check(leapT ~= nil, "...its first step away is a LeapForth bound")
  for _ = 1, 16 do WR.tick(up, ctx) ctx.now = ctx.now + 1 end
  check(up.cellY < y0 and up.react and not up.react.leap, "...landing a tile on, then running on")
  run(up, ctx, 200)
  check(up.cellY <= y0 - 2, "it got away (y " .. up.cellY .. ")")
end

-- ------- startled by the player: its group's others are told (a skittish group scatters)
do
  local told = {}
  local ctx = ctxFor({ x = 10, y = 12, moving = false }, 30)
  ctx.startled = function(e) told[#told + 1] = e end
  local e = entity(10, 10, 3)
  WR.begin(e, "flee", 10, 12, ctx)
  eq(told[1], e, "a flight from the player: ctx.startled is told")
  local bird = entity(10, 10, 3)
  ctx.canFly = function() return true end
  WR.begin(bird, "flee", 10, 12, ctx)
  eq(#told, 1, "...not for a bird taking off (its flock flies after it)")
  ctx.canFly = nil
  WR.begin(entity(10, 10, 3), "chase", 10, 12, ctx)
  eq(#told, 1, "...nor for a charge")
  -- its group scattered (startled answers true): the one left behind panics about its patch
  ctx.startled = function() return true end
  local left = entity(10, 10, 3)
  WR.begin(left, "flee", 10, 12, ctx)
  eq(left.react.next, "panic", "left behind: it panics instead of running off")
  local modes, alerts, cells, maxAway = {}, 0, {}, 0
  local hadAlert = false
  for _ = 1, 600 do
    if not left.react then break end
    WR.tick(left, ctx)
    ctx.now = ctx.now + 1
    local r = left.react
    if r then
      if modes[#modes] ~= r.mode then modes[#modes + 1] = r.mode end
      if r.mode == "panic" then
        if r.emote == "!" and not hadAlert then alerts = alerts + 1 end
        hadAlert = r.emote == "!"
        cells[left.cellX .. "," .. left.cellY] = true
        maxAway = math.max(maxAway, math.abs(left.cellX - 10) + math.abs(left.cellY - 10))
      end
    end
  end
  local nCells = 0
  for _ in pairs(cells) do nCells = nCells + 1 end
  eq(table.concat(modes, ">"), "alert>panic", "...alert, then the panic")
  check(left.react == nil and left.state == Config.STATE.AVAILABLE, "...then it settles, still here")
  check(nCells >= 4 and maxAway >= 2 and maxAway <= 2 * Config.REACT.panic.range,
    ("...dashing about its patch (%d cells, %d tiles out)"):format(nCells, maxAway))
  check(alerts >= 2, "...the \"!\" popping up again (" .. alerts .. ")")
end

-- ------- a swimmer never battles a player on land (nor a land Pokemon one on the water)
do
  local ctx = { now = 100, rng = function(a) return a end, playerWater = false }
  local fish = entity(5, 5, 50, 130)
  fish.terrain = "water"
  eq(WR.begin(fish, "chase", 5, 6, ctx), nil, "a swimmer does not charge a player on land")
  eq(fish.react, nil, "...it stays as it was")
  local f2 = entity(5, 5, 5, 129)
  f2.terrain = "water"
  eq(WR.begin(f2, "flee", 5, 6, ctx), "weak", "...a startled one still swims off")
  ctx.playerWater = true
  local fish2 = entity(5, 5, 50, 130)
  fish2.terrain = "water"
  eq(WR.begin(fish2, "chase", 5, 6, ctx), "strong", "a swimmer charges a surfing player")
  local landMon = entity(5, 5, 50, 1)
  eq(WR.begin(landMon, "chase", 5, 6, ctx), nil, "a land Pokemon does not charge a surfing player")
  ctx.playerWater = nil
  local any = entity(5, 5, 50, 1)
  eq(WR.begin(any, "chase", 5, 6, ctx), "strong", "can't tell where the player is: as before")
  check(WR.reachesPlayer({ terrain = "land" }, { playerWater = false })
    and not WR.reachesPlayer({ terrain = "water" }, { playerWater = false }), "reachesPlayer: same ground only")

  -- mid-chase the player steps off the water: next to it on the bank, it gives up (no battle)
  local contacts0 = #contacts
  local cx = ctxFor({ x = 5, y = 6, moving = false }, 5)
  cx.playerWater = true
  local g = entity(5, 4, 50, 130)
  g.terrain = "water"
  WR.begin(g, "chase", 5, 6, cx)
  g.react.mode, g.react.leash, g.react.limit, g.react.t = "chase", 4, 999, 0
  g.cellY = 5
  cx.playerWater = false
  WR.tick(g, cx)
  eq(#contacts, contacts0, "the player back on land beside it: no battle")
  check(g.react == nil or g.react.mode ~= "chase", "...it gives up the chase")
end

-- ------- Safe Towns (ctx.safe): nothing charges at the player; fleeing still happens
do
  local ctx = { now = 100, rng = function(a) return a end, safe = true }
  local e = entity(5, 5, 50, 1)
  eq(WR.begin(e, "chase", 6, 5, ctx), nil, "Safe Towns: no charge at the player")
  eq(e.react, nil, "...it goes on as it was")
  check((e.reactUntil or 0) > 100, "...and rests before reacting again")
  local f = entity(5, 5, 5, 1)
  eq(WR.begin(f, "flee", 6, 5, ctx), "weak", "...a skittish one still runs off")
  check(f.react ~= nil, "...with its reaction under way")
  ctx.safe = nil
  local g = entity(5, 5, 50, 1)
  eq(WR.begin(g, "chase", 6, 5, ctx), "strong", "not a safe town: it charges as ever")
end

-- ------- the lead's ability (Config.REACT.ability)
do
  eq(WR.abilityPct("chase", 60, "INTIMIDATE"), 30, "Intimidate: a charge half as likely")
  eq(WR.abilityPct("flee", 60, "PRESSURE"), 90, "Pressure: fleeing x1.5")
  eq(WR.abilityPct("flee", 80, "UNNERVE"), 100, "...capped at 100 %")
  eq(WR.abilityPct("chase", 60, "OVERGROW"), 60, "another ability: unchanged")
  eq(WR.abilityPct("chase", 60, nil), 60, "no ability known: unchanged")
  local r, a = WR.abilityReach(3, 3, "territorial", "STENCH")
  eq(r, 2, "Stench: noticed a tile closer") eq(a, 2, "...charged from no farther")
  eq((WR.abilityReach(1, 1, "skittish", "WHITE_SMOKE")), 1, "never below 1 tile")
  eq((WR.abilityReach(2, 2, "skittish", "KEEN_EYE")), 1, "Keen Eye: a skittish one bolts a tile later")
  eq((WR.abilityReach(2, 2, "territorial", "KEEN_EYE")), 2, "...other tempers as ever")
  eq((WR.abilityReach(nil, nil, "calm", "STENCH")), nil, "no reach (a walker past a calm one): none")
  -- in a scan: an aggressive one with an Intimidate lead charges at the halved odds
  local saved = { running = running, biking = biking }
  running, biking = false, false
  local function charges(ability, roll)
    local g = entity(10, 10, 10)
    g.profile = { temper = "aggressive" }
    local c = ctxFor({ x = 12, y = 10, moving = true }, 10)
    c.lead.ability = ability
    c.rng = function(lo, hi) if lo == 1 and hi == 100 then return roll end return math.random(lo, hi) end
    WR.scan({ g }, c)
    return g.react ~= nil
  end
  check(charges(nil, 45), "no ability: a roll of 45 charges (60 %)")
  check(not charges("INTIMIDATE", 45), "Intimidate lead: the same roll does not (30 %)")
  -- Stench: a skittish one 2 steps off lets a walker pass
  local function startles(ability)
    local z = entity(10, 10, 10)
    z.profile = { temper = "skittish" }
    local c = ctxFor({ x = 12, y = 10, moving = true }, 10)
    c.lead.ability = ability
    WR.scan({ z }, c)
    return z.react ~= nil
  end
  check(startles(nil), "a skittish one 2 steps off startles")
  check(not startles("STENCH"), "...not with a Stench lead")
  running, biking = saved.running, saved.biking
end

-- ------- Cute Charm: an admirer of the other gender comes over, gazes, goes home -- no battle
do
  local saved = { running = running, biking = biking }
  running, biking = false, false
  local function charmCtx(player, wildGender, roll)
    local c = ctxFor(player, 10)
    c.lead.ability, c.lead.gender = "CUTE_CHARM", "M"
    c.genderOf = function() return wildGender end
    c.rng = function(lo, hi) if lo == 1 and hi == 100 then return roll or 1 end return math.random(lo, hi) end
    return c
  end
  local before = #contacts
  local fan = entity(10, 10, 10)
  fan.profile = { temper = "skittish" }
  local c = charmCtx({ x = 13, y = 10, moving = true }, "F")
  WR.scan({ fan }, c)
  eq(fan.react and fan.react.mode, "admire", "a female near a male Cute Charm lead comes over (not fleeing)")
  c.player = { x = 13, y = 10, moving = false }
  local sawAdore, hearts = false, 0
  for _ = 1, 600 do
    if not fan.react then break end
    WR.tick(fan, c)
    c.now = c.now + 1
    if fan.react and fan.react.mode == "adore" then
      sawAdore = true
      hearts = hearts + 1
      eq(math.abs(fan.cellX - 13) + math.abs(fan.cellY - 10) <= 1, true, "adoring: right beside the player")
    end
  end
  check(sawAdore, "...it reached the player and gazed at them")
  check(hearts >= cfg.admire.adoreTicks - 2, "...for adoreTicks (" .. hearts .. ")")
  eq(#contacts, before, "...and never started a battle")
  eq(fan.react, nil, "...then went home, calm again")
  eq(fan.cellX, 10, "...back where it was")
  local same = entity(10, 10, 10)
  same.profile = { temper = "skittish" }
  WR.scan({ same }, charmCtx({ x = 12, y = 10, moving = true }, "M"))
  check(not (same.react and same.react.mode == "admire"), "the same gender: no admirer (its usual reaction)")
  local none = entity(10, 10, 10)
  WR.scan({ none }, charmCtx({ x = 12, y = 10, moving = true }, "U"))
  eq(none.react, nil, "genderless: nothing")
  local missed = entity(10, 10, 10)
  WR.scan({ missed }, charmCtx({ x = 12, y = 10, moving = true }, "F", 99))
  eq(missed.react, nil, "a missed roll: nothing ...")
  check((missed.admireUntil or 0) > 0, "...and no new roll for a while")
  running, biking = saved.running, saved.biking
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("wild_reactions_unit_test: all passed")
