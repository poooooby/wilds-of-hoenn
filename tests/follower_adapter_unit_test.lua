-- Run: lua tests/follower_adapter_unit_test.lua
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

local fakeEngine = {}
local modules = {}
local optionStore = { follower = true }
local fakeImageWidth = 48 -- wide by default; set nil to simulate no loaded art
local mod = {
  options = { get = function(_, k) return optionStore[k] end },
  read = function(_, rel)
    local f = io.open(rel, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
  end,
  assets = {
    image = function(_, _path)
      if fakeImageWidth == nil then return nil end
      return { getDimensions = function() return fakeImageWidth, 864 end }
    end,
  },
}
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  if name == "engine_patch" then
    modules[name] = fakeEngine
    return fakeEngine
  end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

local npc = nil
fakeEngine.followerCurrent = function() return npc end
fakeEngine.leadPartySpecies = function() return 999 end
fakeEngine.nationalFor = function(id) if id == 999 then return 252 end return nil end
fakeEngine.isWater = function() return false end
fakeEngine.playerIsRunning = function() return false end
fakeEngine.isGrass = function() return false end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
-- shiny by personality (the follower asks with its own trainer ids)
local shinyPersonalities, shinyAsked = {}, {}
fakeEngine.isShiny = function(personality, otId, otSecretId)
  shinyAsked[#shinyAsked + 1] = { personality, otId, otSecretId }
  return shinyPersonalities[personality] == true
end
fakeEngine.grassSheet = function() return nil end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

local FollowerAdapter = V.require("follower_adapter")
-- these tests are about the Walk <-> Idle switch itself: no grace period (see the linger tests in pmd_renderer_unit_test.lua)
V.require("config").PMD_WALK_LINGER = 0
local fa = FollowerAdapter.new(mod)

-- ------- shouldSpawn: always (there is no Follower option; the party menu picks who is out)
eq(fa:shouldSpawn(), true, "shouldSpawn is always true")
optionStore.show_follower = false
eq(fa:shouldSpawn(), true, "...even with a stale saved Follower value")
optionStore.show_follower = true

-- ------- tick() with no follower spawned does nothing
fa:tick()
eq(fa.renderer, nil, "no renderer built when no follower is spawned")

-- ------- tick() with a follower spawned sets npc.sprite to a renderer
-- for the current party lead's national dex
npc = { sprite = nil }
fa:tick()
check(npc.sprite ~= nil, "npc.sprite is set once a follower exists")
check(fa.renderer == npc.sprite, "FollowerAdapter tracks the renderer it installed")
eq(fa.renderer.dex, 252, "renderer uses the party lead's NATIONAL dex, not the internal id")

-- ------- tick() does not rebuild the renderer every call for the same lead
local same = npc.sprite
fa:tick()
check(npc.sprite == same, "same lead species -> renderer is not rebuilt")
fa:refreshArt() -- the art behind the style changed (the official PMD art arrived)
fa:tick()
check(npc.sprite ~= same and fa.renderer.dex == 252, "refreshArt: the same lead rebuilt on the next tick")
same = npc.sprite

-- ------- a lead species change rebuilds the renderer
fakeEngine.leadPartySpecies = function() return 1 end
fakeEngine.nationalFor = function(id) if id == 1 then return 1 end if id == 999 then return 252 end return nil end
fa:tick()
check(npc.sprite ~= same, "a new lead species rebuilds the renderer")
eq(fa.renderer.dex, 1, "renderer now uses the new lead's national dex")

-- ------- a Sprite Style change rebuilds the renderer even with the same
-- lead species, and takes effect without waiting for a species change
npc = { sprite = nil }
fakeEngine.leadPartySpecies = function() return 999 end
fakeEngine.nationalFor = function(id) if id == 999 then return 252 end return nil end
-- a view of the mod with PMD art (a fake one-species index; hermetic: a dev
-- checkout may or may not have a real bake on disk)
local EARLY_INDEX = [[{"version":1,"dex":{"252":{
  "walk":{"cw":30,"ch":26,"cols":4,"durations":[6,10,6,10],"ax":15.5,"ay":19.5,"shiny":false},
  "idle":{"cw":29,"ch":31,"cols":3,"durations":[40,4,2],"ax":15.5,"ay":25.5,"shiny":false}}}}]]
local function withPmd(base)
  return setmetatable({
    read = function(self, rel)
      if rel == "assets/pmd/index.json" then return EARLY_INDEX end
      return base.read(self, rel)
    end,
  }, { __index = base })
end
optionStore.sprite_style = "pokemmo"
fa = FollowerAdapter.new(withPmd(mod))
fa:tick()
eq(fa.renderer.style, "pokemmo", "renderer starts in the HGSS / PokeMMO style")
local beforeStyleSwitch = npc.sprite
optionStore.sprite_style = "pmd"
fa:tick()
check(npc.sprite ~= beforeStyleSwitch, "a style change rebuilds the renderer, same lead species")
check(fa.renderer.isPmd == true, "renderer now uses the new (PMDCollab) style")
eq(fa.renderer.dex, 252, "dex is unchanged by a pure style switch")
optionStore.sprite_style = "pokemmo" -- back to HGSS / PokeMMO for the pose tests below
fa:tick()
check(not fa.renderer.isPmd, "switching back rebuilds the HGSS / PokeMMO renderer")

-- ------- pose: not moving -> stand, and A/B alternates per step (edge, not
-- per tick), walking vs running picked by EnginePatch.playerIsRunning()
local ActorRenderer = V.require("actor_renderer")
npc = { sprite = nil, moving = false, cellX = 0, cellY = 0 }
fa = FollowerAdapter.new(mod)
fa:tick()
eq(fa.renderer.poseOverride, ActorRenderer.POSE_STAND, "not moving -> stand pose")

npc.moving = true
fa:tick()
local firstWalkPose = fa.renderer.poseOverride
check(firstWalkPose == ActorRenderer.POSE_WALK_A or firstWalkPose == ActorRenderer.POSE_WALK_B,
  "moving, not running -> a walk pose")

fa:tick() -- still moving, SAME step (no edge) -- parity must not flip
eq(fa.renderer.poseOverride, firstWalkPose, "pose does not alternate mid-step, only on a new step")

-- the walk cycle over real steps (the engine's follower: `len - 1` ticks moving, then one
-- tick "not moving" between steps), as a run-length string: A = walkA, B = walkB, S = stand
local function cycle(len, steps, stepFrames)
  npc.moving, npc.stepFrames = false, stepFrames
  for _ = 1, 10 do fa:tick() end -- at rest: the next walk starts fresh
  local out, last, n = {}, nil, 0
  local short = { walkA = "A", walkB = "B", stand = "S", runA = "A", runB = "B" }
  for _ = 1, steps do
    for t = 1, len do
      npc.moving = t < len
      fa:tick()
      local p = short[fa.renderer.poseOverride] or "?"
      if p == last then n = n + 1 else
        if last then out[#out + 1] = last .. n end
        last, n = p, 1
      end
    end
  end
  out[#out + 1] = last .. n
  npc.moving, npc.stepFrames = false, nil
  return table.concat(out, " ")
end
local walk = cycle(16, 4, 16)
check(walk == "A8 S8 B8 S8 A8 S8 B8 S8" or walk == "B8 S8 A8 S8 B8 S8 A8 S8",
  "walking: one foot, stand, the other foot, stand, half a step each (" .. walk .. ")")
check(cycle(16, 4, 16):sub(1, 1) ~= walk:sub(1, 1), "the next walk starts on the other foot")
-- a faster step (a run mod's movement.speed): the stand frame stays in the cycle -- without it
-- a GSC sheet facing up / down shows one frame and its mirror, and a flier's wings stand still
local run = cycle(8, 4, 8)
check(run == "A4 S4 B4 S4 A4 S4 B4 S4" or run == "B4 S4 A4 S4 B4 S4 A4 S4",
  "running: the same cycle, each frame half the shorter step (" .. run .. ")")
local dash = cycle(4, 8, 4)
check(dash == "A4 S4 B4 S4 A4 S4 B4 S4" or dash == "B4 S4 A4 S4 B4 S4 A4 S4",
  "a very fast step never strobes: WALK_HOLD_MIN ticks a frame (" .. dash .. ")")

fakeEngine.playerIsRunning = function() return true end
npc.moving = false
for _ = 1, 3 do fa:tick() end
npc.moving = true
fa:tick()
local runPose = fa.renderer.poseOverride
check(runPose == ActorRenderer.POSE_RUN_A or runPose == ActorRenderer.POSE_RUN_B,
  "moving while the player is running -> a run pose")
fakeEngine.playerIsRunning = function() return false end

-- ------- presentation: follows EnginePatch.isWater(npc.cellX, npc.cellY)
eq(fa.renderer.presentation, "land", "land presentation when not over water")
fakeEngine.isWater = function() return true end
fa:tick()
eq(fa.renderer.presentation, "swimming", "water presentation defaults to swimming")
do
  -- standing in the water it bobs gently (eased in), and the bob eases away again on land
  local Config = V.require("config")
  local wasMoving = npc.moving
  npc.moving = false
  local seen = {}
  for _ = 1, Config.SWIM.bobTicks do
    fa:tick()
    local b = fa.renderer.bobDy or 0
    check(math.abs(b) <= Config.SWIM.bobAmp, "the partner's bob stays within bobAmp")
    seen[string.format("%.2f", b)] = true
  end
  local n = 0
  for _ in pairs(seen) do n = n + 1 end
  check(n > 4, "standing in the water, the partner bobs")
  fakeEngine.isWater = function() return false end
  for _ = 1, (Config.SWIM.bobEase or 20) + 2 do fa:tick() end
  eq(fa.renderer.bobDy, nil, "on land the bob has eased away")
  fakeEngine.isWater = function() return true end
  for _ = 1, Config.SWIM.bobTicks / 2 do fa:tick() end
  check(fa.bobK == 1, "back in the water, standing: bobbing fully")
  npc.moving = true
  for _ = 1, (Config.SWIM.bobEase or 20) + 2 do fa:tick() end
  eq(fa.renderer.bobDy, nil, "swimming along, it does not bob (eased away)")
  npc.moving = wasMoving
end
fakeEngine.isWater = function() return false end

-- ------- collectActors appends the "sinking into grass" overlay
-- (lib/grass_cover.lua) for the follower's CURRENT cell, standing in
-- grass, without touching the follower's own sprite (pushed separately by
-- the engine itself, not by this module -- see FollowerAdapter:collectActors).
npc.cellX, npc.cellY, npc.py, npc.elevation = 2, 3, 3 * 16, 3
fakeEngine.isGrass = function() return true end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
fakeEngine.grassSheet = function() return { image = "fake_image", quadsFront = { [4] = "fake_quad" } } end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
local followerActors = {}
fa:collectActors(followerActors)
check(#followerActors >= 1, "collectActors appends the grass overlay for the follower")
eq(followerActors[1].kind, "field_effect_wild_grass", "the appended actor is the grass overlay")
-- every tuft sits on a grass tile, snapped to the grid, however the sprite is offset
local onlyCol = 2
fakeEngine.isGrass = function(x, _y) return x == onlyCol end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
fa.renderer.pushY, fa.renderer.pushX, fa.renderer.act = -6, 5, { dy = -2 }
local movedActors = {}
fa:collectActors(movedActors)
check(#movedActors >= 1, "a sprite spaced away from its tile still gets grass")
for _, a in ipairs(movedActors) do
  eq(a.x % 16, 0, "a tuft is snapped to a tile column (x " .. a.x .. ")")
  eq(a.x / 16, onlyCol, "...and only on a grass tile")
  eq((a.y - 8) % 16, 0, "...and to a tile row")
end
fakeEngine.isGrass = function() return true end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
fa.renderer.pushY, fa.renderer.pushX, fa.renderer.act = nil, nil, nil
-- a companion inside the player has no grass around it
fa.renderer.recall = 0
local innerActors = {}
fa:collectActors(innerActors)
eq(#innerActors, 0, "a recalled companion has no grass overlay")
fa.renderer.recall = 1
fakeEngine.isGrass = function() return false end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
fakeEngine.grassSheet = function() return nil end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

-- collectActors on a hidden follower appends nothing.
npc.hidden = true
local hiddenActors = {}
fa:collectActors(hiddenActors)
eq(#hiddenActors, 0, "a hidden follower gets no grass overlay")
npc.hidden = nil

-- collectActors with no follower spawned appends nothing, never throws.
local savedNpc = npc
npc = nil
local noFollowerActors = {}
fa:collectActors(noFollowerActors)
eq(#noFollowerActors, 0, "no follower spawned -> no grass overlay, no error")
npc = savedNpc

-- ------- "spacing out" a large (True Size) follower: lib/actor_renderer.lua's
-- largePushback gets sized from the renderer's own loaded art width, gated
-- on STYLE_POKEMMO (lib/actor_renderer.lua's frameWidth/behindOffset handle
-- the actual draw-time math; this just checks FollowerAdapter computes and
-- assigns the right value each tick).
fakeImageWidth = 48 -- wider than one tile (CELL=16): (48-16)/2 = 16
optionStore.sprite_style = "pokemmo"
fa = FollowerAdapter.new(mod)
fa:tick()
eq(fa.renderer.largePushback, 16, "a wide True Size sprite gets a nonzero pushback")

-- A True Size sprite no wider than one tile gets no pushback.
fakeImageWidth = 16
optionStore.sprite_style = "pokemmo"
fa = FollowerAdapter.new(mod)
fa:tick()
eq(fa.renderer.largePushback, 0, "a one-tile-wide True Size sprite gets no pushback")

-- Turning glides: the applied offset eases toward the new facing's target
-- (a full 180-degree swing = 2 * pushback = 32px over 16 ticks) instead of
-- flipping in one tick.
fakeImageWidth = 48
optionStore.sprite_style = "pokemmo"
fa = FollowerAdapter.new(mod)
npc.facing = "down"
fa:tick()
eq(fa.renderer.pushY, -16, "first tick snaps to the facing's offset (no glide from nothing)")
npc.facing = "up"
fa:tick()
eq(fa.renderer.pushY, -14, "a turn moves the offset by one eased step, not all 32px")
for _ = 1, 15 do fa:tick() end
eq(fa.renderer.pushY, 16, "the offset reaches the new target after one step's worth of ticks")
eq(fa.renderer.pushX, 0, "the untouched axis stays put")
fakeImageWidth = 16 -- fits in one tile: nothing to push back
fa = FollowerAdapter.new(mod)
fa:tick()
check(fa.renderer.pushX == nil and fa.renderer.pushY == nil, "no pushback -> no eased offset (draw falls back)")

-- Smooth Follow off: a wide True Size sprite is spaced out the same, but snaps to its
-- place on a turn instead of gliding
fakeImageWidth = 48
optionStore.sprite_style = "pokemmo"
optionStore.smooth_follow = false
fa = FollowerAdapter.new(mod)
npc.facing = "down"
fa:tick()
eq(fa.renderer.largePushback, 16, "Smooth Follow off: a wide sprite still keeps its spacing")
local sx0, sy0 = ActorRenderer.behindOffset("down", 16)
check(fa.renderer.pushX == sx0 and fa.renderer.pushY == sy0, "...placed behind the player at once")
npc.facing = "left"
fa:tick()
local sx1, sy1 = ActorRenderer.behindOffset("left", 16)
check(fa.renderer.pushX == sx1 and fa.renderer.pushY == sy1, "...and a turn snaps it to its new place (no glide)")
npc.facing = "down"
optionStore.smooth_follow = nil

-- No art loaded yet (frameWidth nil) -> no pushback, never throws.
fakeImageWidth = nil
fa = FollowerAdapter.new(mod)
fa:tick()
eq(fa.renderer.largePushback, 0, "no loaded art -> no pushback, no error")
fakeImageWidth = 48 -- restore for safety

-- ------- a floating/flying lead flaps slowly while standing still; a ground
-- lead stays on the stand pose; moving keeps the walk pose either way
local SS = V.require("sprite_source")
local realIsFloater = SS.isFloater
SS.isFloater = function() return true end
npc = { sprite = nil, moving = false }
fa = FollowerAdapter.new(mod)
local seen = {}
for _ = 1, 100 do fa:tick() seen[fa.renderer.poseOverride] = true end
check(seen.walkA and seen.walkB and seen.stand, "idle floater cycles walkA/stand/walkB")
npc.moving = true
fa:tick()
check(fa.renderer.poseOverride == "walkA" or fa.renderer.poseOverride == "walkB", "a moving floater uses the real walk pose")
SS.isFloater = function() return false end
npc = { sprite = nil, moving = false }
fa = FollowerAdapter.new(mod)
for _ = 1, 50 do fa:tick() end
eq(fa.renderer.poseOverride, "stand", "a ground lead stays on stand while idle")
SS.isFloater = realIsFloater

-- ------- PMDCollab style: the follower's renderer animates itself (Walk
-- while stepping, Idle while standing) and skips the pose/pushback logic
local PMD_INDEX = [[{"version":1,"dex":{"252":{
  "walk":{"cw":30,"ch":26,"cols":4,"durations":[6,10,6,10],"ax":15.5,"ay":19.5,"shiny":false},
  "idle":{"cw":29,"ch":31,"cols":3,"durations":[40,4,2],"ax":15.5,"ay":25.5,"shiny":false}}}}]]
local pmdMod = {
  id = "wilds_of_hoenn", options = mod.options,
  read = function(_, rel) if rel == "assets/pmd/index.json" then return PMD_INDEX end return mod.read(_, rel) end,
}
V.mod = pmdMod
optionStore.sprite_style = "pmd"
npc = { sprite = nil, moving = false, cellX = 0, cellY = 0, facing = "down" }
fa = FollowerAdapter.new(pmdMod)
fa:tick()
check(fa.renderer and fa.renderer.isPmd, "pmd style builds a PmdRenderer for the lead")
eq(npc.sprite, fa.renderer, "and hands it to the engine's follower npc")
for _ = 1, 5 do fa:tick() end
eq(fa.renderer.anim, "idle", "a standing follower plays Idle")
-- the follower rests on Idle's first frame for the 10 s delay before the
-- loop starts, so the clock is still held at 0 here
eq(fa.renderer.clock, 0, "its Idle loop is held during the idle delay")
check(fa.renderer.idleHold > 0 and fa.renderer.idleHold < V.require("config").PMD_FOLLOWER_IDLE_DELAY,
  "and the delay counts down each tick")
for _ = 1, V.require("config").PMD_FOLLOWER_IDLE_DELAY do fa:tick() end
check(fa.renderer.clock > 0 and fa.renderer.clock < 5, "once it is over the Idle loop plays, slowly")
npc.moving = true
fa:tick()
eq(fa.renderer.anim, "walk", "a stepping follower plays Walk")
eq(fa.renderer.poseOverride, nil, "no ActorRenderer pose is pushed onto it")
-- running: the Walk plays at double pace (its steps take half the time)
fa:tick()
local walkedTick = fa.renderer.clock
fa:tick()
local walkStep = fa.renderer.clock - walkedTick
eq(fa.renderer.walkMul, 1, "walking: the Walk at its own pace")
fakeEngine.playerIsRunning = function() return true end
fa:tick()
eq(fa.renderer.walkMul, V.require("config").PMD_FOLLOWER_RUN_ANIM, "running: the Walk sped up")
local before = fa.renderer.clock
fa:tick()
eq(fa.renderer.clock - before, walkStep * 2, "...twice as many frames a tick")
npc.moving = false
fa:tick()
if (V.require("config").PMD_WALK_LINGER or 0) > 0 then
  eq(fa.renderer.walkMul, 2, "the one-tick gap between running steps keeps the run pace")
end
for _ = 1, (V.require("config").PMD_WALK_LINGER or 0) + 2 do fa:tick() end
eq(fa.renderer.anim, "idle", "stopped: Idle")
eq(fa.renderer.walkMul, 1, "standing while the run button is held: no speed-up")
fakeEngine.playerIsRunning = function() return false end
fa:tick()
eq(fa.renderer.anim, "idle", "and returns to Idle")
-- spacing: kept behind the player, eased on a turn; idle starts after a delay
npc = { sprite = nil, moving = false, cellX = 0, cellY = 0, facing = "down" }
fa = FollowerAdapter.new(pmdMod)
fa:tick()
local Cfg = V.require("config")
eq(fa.renderer.idleDelay, Cfg.PMD_FOLLOWER_IDLE_DELAY, "the follower's PMD renderer gets the idle delay")
eq(Cfg.PMD_FOLLOWER_IDLE_DELAY, 300, "the idle delay is 5 seconds of ticks")
eq(fa.renderer.idleSpeed, 0.5, "and the follower's Idle plays at 50% speed")
-- spacing: the shared rule (ActorRenderer.followerPush) by the PMD art it shows each way:
-- its height above the tile (headLift) walking up, its front reach sideways (no pixels
-- here: the art taken as centred, half the content width), Config.HGSS_FOLLOWER's `down`
-- walking down. Set so every direction pushes, to watch the glides.
local AR = V.require("actor_renderer")
local HF = Cfg.HGSS_FOLLOWER
local realHF = { down = HF.down, upOverlap = HF.upOverlap, side = HF.side }
HF.down, HF.upOverlap, HF.side = 3, -10, 2
local PR = V.require("pmd_renderer")
local cw = PR.contentSize(fa.renderer.info, fa.renderer:hdScale())
local lift = fa.renderer:headLift()
local downY = AR.followerPush("down", cw, lift, nil)
local upY = AR.followerPush("up", cw, lift, nil)
local sideX = AR.followerPush("left", cw, lift, nil)
check(downY > 0 and upY > 0 and sideX > 0, "staged: every direction pushes (" .. downY .. ", " .. upY .. ", " .. sideX .. ")")
eq(fa.renderer:frontReach("up"), nil, "front reach is a side-view measure only")
for _ = 1, 60 do fa:tick() end -- (it glides from where the earlier ticks left it)
eq(fa.renderer.pushY, -downY, "facing down: kept back (up) by the rule's `down`")
eq(fa.renderer.pushX, 0, "and not sideways")
npc.facing = "up"
fa:tick()
check(fa.renderer.pushY > -downY and fa.renderer.pushY < upY, "a turn eases the offset instead of snapping")
for _ = 1, 60 do fa:tick() end
eq(fa.renderer.pushY, upY, "settles on the new side: facing up, kept back by its height above the tile")
npc.facing = "left"
for _ = 1, 60 do fa:tick() end
eq(fa.renderer.pushX, sideX, "left / right: by how far its art reaches past the tile")
-- Smooth Follow off: the same spacing, but a turn snaps it to its new place at once (no
-- glide); back on, a turn glides again
optionStore.smooth_follow = false
fa:tick()
eq(fa.renderer.pushX, sideX, "Smooth Follow off: the PMD follower keeps its spacing")
npc.facing = "up"
fa:tick()
check(fa.renderer.pushX == 0 and fa.renderer.pushY == upY, "...and a turn snaps it straight to its new place")
optionStore.smooth_follow = nil
npc.facing = "left"
fa:tick()
check(fa.renderer.pushX > 0 and fa.renderer.pushX < sideX, "switched back on: a turn glides again")
for _ = 1, 60 do fa:tick() end
-- a render pipeline draws the world (SuperVoxel69's 3D cards): back onto its own tile,
-- eased like a turn; switched off again, the spacing comes back
fakeEngine.cardActors = function() return true end
fa:tick()
check(fa.renderer.pushX > 0 and fa.renderer.pushX < sideX, "3D cards: the spacing eases away, not snapping")
for _ = 1, 60 do fa:tick() end
check(fa.renderer.pushX == 0 and fa.renderer.pushY == 0, "3D cards: the partner stands on its own tile")
fakeEngine.cardActors = nil
for _ = 1, 60 do fa:tick() end
eq(fa.renderer.pushX, sideX, "3D cards off: the spacing is back")
-- a push of 0 facing down must not leave the follower off to the side after walking
-- sideways: its offset eases back to 0 anyway
HF.down = 0
npc.facing = "down"
for _ = 1, 60 do fa:tick() end
eq(fa.renderer.pushX, 0, "facing down with a push of 0, the sideways offset eases back to 0 (not stuck)")
eq(fa.renderer.pushY, 0, "...and so does the vertical one")
npc.facing = "right"
for _ = 1, 60 do fa:tick() end
npc.facing = "up"
for _ = 1, 60 do fa:tick() end
eq(fa.renderer.pushX, 0, "right then up: no sideways offset is left behind")
HF.down, HF.upOverlap, HF.side = realHF.down, realHF.upOverlap, realHF.side
-- the shipped rule for this small sprite: nothing walking down or up
eq(AR.followerPush("down", cw, lift, nil), 0, "shipped: no room walking down")
eq(AR.followerPush("up", cw, lift, nil), math.max(0, lift - 16 - 10), "shipped: walking up only past 10 px over the player's feet")
optionStore.sprite_style = "pokemmo"
V.mod = mod

-- ------- on a bike the follower rides in its ball, in both art styles, until the player gets off
do
  local biking = false
  local realBike, realPixel = fakeEngine.playerBiking, fakeEngine.playerPixel
  fakeEngine.playerBiking = function() return biking end
  fakeEngine.playerPixel = function() return 40, 48 end
  local T = V.require("config").PMD_RECALL_TICKS
  for _, style in ipairs({ "pmd", "pokemmo" }) do
    optionStore.sprite_style = style
    V.mod = (style == "pmd") and pmdMod or V.mod
    npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
    local fb = FollowerAdapter.new(V.mod)
    fb:tick()
    eq(fb.renderer.recall or 1, 1, style .. ": on foot it is out")
    biking = true
    fb:tick()
    check((fb.renderer.recall or 1) < 1, style .. ": getting on the bike starts the recall (not a snap)")
    check(fb.ballRun == nil and fb.renderer.recallX == 40, style .. ": ...shrinking into the player, no Poke Ball drop")
    for _ = 1, T do fb:tick() end
    eq(fb.renderer.recall, 0, style .. ": inside its ball while riding")
    check(fb:isRecalled(), style .. ": recalled (no menu, no role)")
    check(fb.surfRecall, style .. ": its role pauses while riding")
    biking = false
    for _ = 1, T + 1 do fb:tick() end
    eq(fb.renderer.recall, 1, style .. ": off the bike it comes back out")
  end
  fakeEngine.playerBiking, fakeEngine.playerPixel = realBike, realPixel
  optionStore.sprite_style = nil
end

-- ------- Fly / Teleport: in its ball from the take-off to the landing, both art styles
do
  local traveling = false
  local realTravel, realPixel = fakeEngine.playerTraveling, fakeEngine.playerPixel
  fakeEngine.playerTraveling = function() return traveling end
  fakeEngine.playerPixel = function() return 40, 48 end
  local T = V.require("config").PMD_RECALL_TICKS
  for _, style in ipairs({ "pmd", "pokemmo" }) do
    optionStore.sprite_style = style
    V.mod = (style == "pmd") and pmdMod or mod
    npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
    local ff = FollowerAdapter.new(V.mod)
    ff:tick()
    eq(ff.renderer.recall or 1, 1, style .. ": out before Fly")
    traveling = true
    for _ = 1, T do ff:tick() end
    eq(ff.renderer.recall, 0, style .. ": the bird takes off: it went into its ball")
    check(ff.surfRecall, style .. ": its role pauses while flying")
    -- the landing map: the engine makes a new follower npc on the player's cell
    npc = { sprite = nil, moving = false, cellX = 9, cellY = 9, facing = "down" }
    ff:tick()
    eq(ff.renderer.recall, 0, style .. ": still in its ball while the bird swoops down")
    traveling = false
    ff:tick()
    check(ff.renderer.recall > 0 and ff.renderer.recall < 1, style .. ": landed: it comes out (grows, not a pop)")
    for _ = 1, T do ff:tick() end
    eq(ff.renderer.recall, 1, style .. ": fully out after landing")
  end
  fakeEngine.playerTraveling, fakeEngine.playerPixel = realTravel, realPixel
  optionStore.sprite_style = nil
  V.mod = mod
end

-- ------- PMDCollab recall: no swim art, so while the player surfs the follower
-- shrinks into them and grows back out on land
do
  local surf = { surfing = false, dismounting = false }
  local water = {}
  local pixel = { 40, 48 }
  local realIsWater, realSurf, realPixel = fakeEngine.isWater, fakeEngine.playerSurfState, fakeEngine.playerPixel
  fakeEngine.isWater = function(x, y) return water[x .. "," .. y] == true end
  fakeEngine.playerSurfState = function() return surf end
  fakeEngine.playerPixel = function() return pixel[1], pixel[2] end
  local Cfg = V.require("config")
  local T = Cfg.PMD_RECALL_TICKS

  optionStore.sprite_style = "pmd"
  V.mod = pmdMod
  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  local fr = FollowerAdapter.new(pmdMod)
  fr:tick()
  eq(fr.renderer.recall, 1, "on land the follower starts fully out")
  check(not fr:isRecalled(), "...and is not recalled")
  eq(fr.renderer.recallX, 40, "the recall knows where the player is (x)")
  eq(fr.renderer.recallY, 48, "...(y)")

  -- the player hops onto the water: it shrinks in over PMD_RECALL_TICKS
  surf.surfing = true
  fr:tick()
  check(fr.renderer.recall < 1 and fr.renderer.recall > 0, "surfing starts shrinking it (not a snap)")
  for _ = 1, T do fr:tick() end
  eq(fr.renderer.recall, 0, "fully inside the player after the recall time")
  check(fr:isRecalled(), "isRecalled is true once it is inside")

  -- the player steps onto land (dismounting) but the follower still trails over the water
  surf.surfing = false
  water["3,3"] = true
  for _ = 1, T do fr:tick() end
  eq(fr.renderer.recall, 0, "it stays in while the follower itself is still over water")
  water["3,3"] = false
  water["4,3"] = true
  npc.moving, npc.targetX, npc.targetY = true, 4, 3
  fr:tick()
  eq(fr.renderer.recall, 0, "...or is still stepping onto a water tile")
  npc.moving, npc.targetX, npc.targetY = false, nil, nil
  water["4,3"] = false

  -- on land at last: it grows back out over PMD_RECALL_TICKS
  fr:tick()
  check(fr.renderer.recall > 0 and fr.renderer.recall < 1, "back on land it starts growing out (not a snap)")
  for _ = 1, T do fr:tick() end
  eq(fr.renderer.recall, 1, "fully out again after the grow time")
  check(not fr:isRecalled(), "no longer recalled")
  local before = fr.renderer.recall
  fr:tick()
  eq(fr.renderer.recall, before, "and it stays out")

  -- dismounting counts as land: the grow begins once the follower is off the water
  surf.surfing, surf.dismounting = true, true
  fr.wasRecalled = false
  fr:tick()
  eq(fr.renderer.recall, 1, "a dismount in progress does not recall it")
  surf.surfing, surf.dismounting = false, false

  -- a freshly built sprite appears in the right state, no shrink animation
  surf.surfing = true
  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  local fr2 = FollowerAdapter.new(pmdMod)
  fr2:tick()
  eq(fr2.renderer.recall, 0, "entering a map while surfing: the follower starts inside the player")
  surf.surfing = false

  -- an engine without the helpers is simply never recalled (no error)
  fakeEngine.playerSurfState, fakeEngine.playerPixel = nil, nil
  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  local fr3 = FollowerAdapter.new(pmdMod)
  check(pcall(function() fr3:tick() fr3:tick() end), "no surf helpers: ticking never errors")
  eq(fr3.renderer.recall, 1, "...and the follower stays out")

  -- the ActorRenderer styles are untouched by all of it
  optionStore.sprite_style = "pokemmo"
  fakeEngine.playerSurfState = function() return { surfing = true, dismounting = false } end
  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  local fr4 = FollowerAdapter.new(pmdMod)
  fr4:tick()
  check(not fr4.renderer.isPmd and (fr4.renderer.recall or 1) == 1 and not fr4:isRecalled(), "HGSS / PokeMMO keeps its swim art: never recalled")

  fakeEngine.isWater, fakeEngine.playerSurfState, fakeEngine.playerPixel = realIsWater, realSurf, realPixel
  optionStore.sprite_style = "pokemmo"
  V.mod = mod
end

-- ------- PMDCollab swimming: art with a baked waterline swims behind the
-- surfing player (cut off with foam) instead of shrinking into them
do
  local SWIM_INDEX = PMD_INDEX:gsub('"ay":19.5,', '"ay":19.5,"waterline":17,"bowl":3,'):gsub('"ay":25.5,', '"ay":25.5,"waterline":22,"bowl":3,')
  local swimMod = {
    id = "wilds_of_hoenn", options = mod.options,
    read = function(_, rel) if rel == "assets/pmd/index.json" then return SWIM_INDEX end return mod.read(_, rel) end,
  }
  local surf = { surfing = false, dismounting = false }
  local water = {}
  local realIsWater, realSurf, realPixel = fakeEngine.isWater, fakeEngine.playerSurfState, fakeEngine.playerPixel
  fakeEngine.isWater = function(x, y) return water[x .. "," .. y] == true end
  fakeEngine.playerSurfState = function() return surf end
  fakeEngine.playerPixel = function() return 40, 48 end
  local SS = V.require("sprite_source")
  local Cfg = V.require("config")

  optionStore.sprite_style = "pmd"
  V.mod = swimMod
  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  local fs = FollowerAdapter.new(swimMod)
  fs:tick()
  check(fs.renderer.isPmd and fs.renderer:canSwim(), "a PMD follower with a waterline can swim")
  check(not fs.renderer.swimming, "on land it is drawn whole")

  surf.surfing = true
  water["3,3"] = true
  for _ = 1, Cfg.PMD_RECALL_TICKS + 2 do fs:tick() end
  eq(fs.renderer.recall, 1, "surfing: it is NOT recalled into the player")
  check(not fs:isRecalled(), "...so the interaction menu still works")
  check(fs.renderer.swimming == true, "on a water tile it swims (cut at the waterline)")

  surf.surfing = false
  water["3,3"] = false
  fs:tick()
  check(not fs.renderer.swimming, "back on land: whole again")

  -- a true flyer (lib/pmd_water.lua) stays whole over water
  SS._setPmdWater({ [252] = true })
  surf.surfing, water["3,3"] = true, true
  fs:tick()
  check(not fs.renderer.swimming and fs.renderer.recall == 1, "a listed flyer is drawn whole over water, never recalled")
  SS._setPmdWater(nil)
  surf.surfing, water["3,3"] = false, false

  fakeEngine.isWater, fakeEngine.playerSurfState, fakeEngine.playerPixel = realIsWater, realSurf, realPixel
  optionStore.sprite_style = "pokemmo"
  V.mod = mod
end

-- ------- ripples: each pond tile the follower steps onto, never on appearing
do
  local ripples = {}
  local realAt, realStart = fakeEngine.ripplesAt, fakeEngine.startRipple
  fakeEngine.ripplesAt = function(x, y) return y == 5 end
  fakeEngine.startRipple = function(x, y) ripples[#ripples + 1] = x .. "," .. y end
  npc = { sprite = nil, moving = false, cellX = 1, cellY = 5, facing = "down" }
  local fp = FollowerAdapter.new(mod)
  fp:tick()
  eq(#ripples, 0, "appearing on pond water makes no ripple")
  npc.cellX = 2
  fp:tick()
  eq(ripples[1], "2,5", "stepping onto a pond tile ripples it")
  fp:tick()
  eq(#ripples, 1, "standing still does not")
  npc.cellY = 4
  fp:tick()
  eq(#ripples, 1, "a tile without ripples gets none")
  npc = { sprite = nil, moving = false, cellX = 7, cellY = 5, facing = "down" }
  fp:tick()
  eq(#ripples, 1, "a re-created follower (map change) is only noted")
  fakeEngine.ripplesAt, fakeEngine.startRipple = realAt, realStart
end

-- ------- the follower vanishing (map transition) clears the tracked state
npc = nil
fa:tick()
eq(fa.leadSpecies, nil, "leadSpecies cleared once the follower is gone")

-- ------- the follower is shiny when its Pokemon is (like the overworld spawns)
do
  optionStore.sprite_style = "pokemmo"
  shinyPersonalities[777] = true
  local party = {
    { species = 999, personality = 111, otId = 4321, otSecretId = 8765 },
    { species = 999, personality = 777, otId = 4321, otSecretId = 8765 },
  }
  local current = 1
  local companion = { resolve = function() return party[current], "follow" end }
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local fsh = FollowerAdapter.new(mod, companion)
  fakeEngine.partyMons = function() return party end
  fsh:tick()
  eq(fsh.renderer.shiny, false, "a normal Pokemon's follower is not shiny")
  local last = shinyAsked[#shinyAsked]
  eq(last[1], 111, "the shiny check is made on the Pokemon's own personality ...")
  eq(last[2], 4321, "... and its own trainer id")
  eq(last[3], 8765, "... and secret id")
  local before = fsh.renderer
  current = 2 -- another Pokemon of the same species, but shiny
  for _ = 1, 3 do fsh:tick() end
  check(fsh.renderer ~= before, "swapping to a shiny of the same species rebuilds the sprite")
  eq(fsh.renderer.shiny, true, "the shiny Pokemon's follower is drawn shiny")
  local sameRenderer = fsh.renderer
  fsh:tick()
  check(fsh.renderer == sameRenderer, "(and it is not rebuilt every tick)")
  current = 1
  for _ = 1, 3 do fsh:tick() end
  eq(fsh.renderer.shiny, false, "...and back to normal for a non-shiny one")
  -- a Pokemon without a personality (no data) is simply not shiny
  local bare = FollowerAdapter.new(mod, { resolve = function() return { species = 999 }, "follow" end })
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  bare:tick()
  eq(bare.renderer.shiny, false, "a Pokemon with no personality is not shiny")
  optionStore.sprite_style = "pokemmo"
end

-- ------- scenes (lib/follower_actions.lua): the adapter drives them onto the renderer
do
  local cries = {}
  local ahead = 2
  fakeEngine.playerFacing = function() return "down" end
  fakeEngine.freeCellsAhead = function(_x, _y, _dir, _max) return ahead end
  fakeEngine.playCry = function(species) cries[#cries + 1] = species return true end
  fakeEngine.cryFinished = function() return true end
  optionStore.sprite_style = "pmd"
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local fs = FollowerAdapter.new(pmdMod)
  fs:tick()

  check(fs:startAction("play") ~= nil, "startAction returns the scene")
  check(fs:actionActive(), "...and it is active")
  local actors = {}
  fs:tick()
  check(fs.renderer.act ~= nil, "a running scene hands its offset to the renderer")
  fs:collectActors(actors)
  local ball
  for _, a in ipairs(actors) do if a.kind == "follower_action_ball" then ball = a end end
  check(ball ~= nil, "the thrown ball is collected as a field actor")
  eq(npc.moving, false, "the engine's own follower state is never touched")
  eq(npc.px, 64, "...nor its position")

  local sawWalk, sawSpin, maxDy = false, {}, 0
  for _ = 1, 400 do
    fs:tick()
    if fs.renderer.anim == "walk" then sawWalk = true end
    if fs.renderer.act then
      maxDy = math.max(maxDy, fs.renderer.act.dy or 0)
      if fs.renderer.act.facing then sawSpin[fs.renderer.act.facing] = true end
    end
    if not fs:actionActive() then break end
  end
  check(sawWalk, "the PMD follower plays Walk while it runs and spins")
  eq(maxDy, 32, "it runs the free distance (2 cells) down the throw line")
  check(sawSpin.down and sawSpin.left and sawSpin.up and sawSpin.right, "it faces all four ways while spinning")
  check(not fs:actionActive(), "the scene ends by itself")
  eq(fs.renderer.act, nil, "...and the renderer's offset is cleared")
  actors = {}
  fs:collectActors(actors)
  check(#actors == 0 or actors[1].kind ~= "follower_action_ball", "no ball once the scene is over")

  -- pet: quick idle (hold skipped, sped up), then a cry
  fs:startAction("pet")
  fs.renderer.idleHold = 300
  fs:tick()
  eq(fs.renderer.idleHold, 0, "pet skips the follower's idle-delay hold")
  eq(fs.renderer.idleSpeed, V.require("config").ACTIONS.pet.idleSpeed, "...and plays Idle at the pet speed")
  for _ = 1, 400 do fs:tick() if not fs:actionActive() then break end end
  eq(#cries, 1, "pet plays the cry once")
  eq(cries[1], 999, "...with the lead's own (internal) species id")
  fs:tick()
  eq(fs.renderer.idleSpeed, V.require("config").PMD_FOLLOWER_IDLE_SPEED, "idle speed returns to normal afterwards")

  -- talk: two cries
  cries = {}
  fs:startAction("talk")
  for _ = 1, 600 do fs:tick() if not fs:actionActive() then break end end
  eq(#cries, 2, "talk plays the cry twice")

  -- cancel clears everything at once
  fs:startAction("play")
  fs:tick()
  fs:cancelAction()
  check(not fs:actionActive() and fs.renderer.act == nil, "cancelAction stops a scene and clears the offset")

  -- no follower: nothing to animate
  local keep = npc
  npc = nil
  check(fs:startAction("play") == nil, "no follower -> no scene")
  npc = keep

  -- HGSS / PokeMMO: walks in place with the A/B pose; pet bounces
  optionStore.sprite_style = "pokemmo"
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local fh = FollowerAdapter.new(mod)
  fh:tick()
  fh:startAction("play")
  local poses = {}
  for _ = 1, 120 do
    fh:tick()
    if fh.renderer.poseOverride then poses[fh.renderer.poseOverride] = true end
  end
  check(poses[V.require("actor_renderer").POSE_WALK_A] and poses[V.require("actor_renderer").POSE_WALK_B],
    "HGSS walks in place alternating the A and B poses during Play")
  fh:cancelAction()
  fh:startAction("pet")
  local bounced = {}
  for _ = 1, 40 do
    fh:tick()
    bounced[fh.renderer.poseOverride] = true
  end
  check(bounced[V.require("actor_renderer").POSE_WALK_A] or bounced[V.require("actor_renderer").POSE_WALK_B],
    "HGSS Pet bounces through the idle-flap poses")
  optionStore.sprite_style = "pokemmo"
end

-- ------- a companion with a role: the role's behaviour drives the follower
do
  fakeEngine.partyMons = function() return {} end
  fakeEngine.playerCell = function() return { x = 5, y = 5, moving = false } end
  local role = "forage"
  local companion = { resolve = function() return { species = 999 }, role end }
  local resets, last, popupOn = 0, nil, false
  local behavior = {
    step = function(_, env)
      last = env
      if not env.still then return nil end
      local s = { dx = 16, dy = 0, facing = "right", moving = true }
      if popupOn then s.popup = { text = "Found Potion!", age = 3 } end
      return s
    end,
    isBusy = function() return last ~= nil and last.still end,
    reset = function() resets = resets + 1 end,
  }
  optionStore.sprite_style = "pmd"
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local fb = FollowerAdapter.new(pmdMod, companion)
  fb.behaviors.forage = behavior
  fb:tick()
  eq(fb.role, "forage", "the companion's role is read each tick")
  eq(fb.leadSpecies, 999, "...and its species decides the sprite")
  eq(last.fx, 4, "the behaviour is told where the follower stands")
  eq(last.px, 5, "...and where the player is")
  check(last.still, "...and whether everything is standing still")
  eq(fb.renderer.act.dx, 16, "its offset reaches the renderer")
  eq(fb.renderer.act.facing, "right", "...and its facing")
  eq(fb.renderer.anim, "walk", "a moving behaviour plays Walk")
  check(fb:isBusy(), "the follower is busy while the behaviour is away")

  popupOn = true
  fb:tick()
  local actors = {}
  fb:collectActors(actors)
  local popup
  for _, a in ipairs(actors) do if a.kind == "follower_popup" then popup = a end end
  check(popup ~= nil, "a find's label becomes a field actor")
  eq(popup.x, 64 + 16 + 8, "...above the follower's offset position")
  local function liftWith(h)
    fb.renderer.headLift = function() return h end
    local acts = {}
    fb:collectActors(acts)
    for _, a in ipairs(acts) do if a.kind == "follower_popup" then return a.lift end end
  end
  eq(liftWith(30), 30 - 16 + 3, "...its tail just over the top of the head (3 px of air)")
  eq(liftWith(60), 60 - 16 + 3, "...higher over a tall Pokemon")
  eq(liftWith(12), 2, "...never down into a small one")
  fb.renderer.headLift = nil
  popupOn = false

  -- the behaviour is told whether foraging is allowed here (routes / caves only)
  fakeEngine.forageAllowed = function(set) fakeEngine.allowedAsked = set return false end
  fb:tick()
  eq(last.forageOk, false, "forageOk reaches the behaviour (false in a town / building / on water)")
  check(fakeEngine.allowedAsked and fakeEngine.allowedAsked[3] and fakeEngine.allowedAsked[4],
    "...asked with the routes-and-caves set from the config")
  fakeEngine.forageAllowed = function() return true end
  fb:tick()
  eq(last.forageOk, true, "...and true on a route")
  fakeEngine.forageAllowed = nil

  -- a map change: behaviours with a mapChanged hook keep their state, others reset
  local kept, wiped = 0, 0
  fb.behaviors.forage = { step = behavior.step, isBusy = behavior.isBusy,
    mapChanged = function() kept = kept + 1 end, reset = function() wiped = wiped + 1 end }
  fb:mapChanged()
  eq(kept, 1, "a map change calls the behaviour's mapChanged ...")
  eq(wiped, 0, "...instead of wiping it")
  fb.behaviors.forage = behavior
  local before = resets
  fb:mapChanged()
  eq(resets, before + 1, "a behaviour without one is reset")

  npc.moving = true
  fakeEngine.playerCell = function() return { x = 5, y = 5, moving = true } end
  fb:tick()
  check(not last.still, "a walking player/follower is reported as not still")
  eq(fb.renderer.act, nil, "a behaviour that returns nothing clears the offset")

  role = "follow"
  npc.moving = false
  fb:tick()
  check(resets >= 1, "changing role resets the old behaviour")
  fb:resetBehaviors()
  eq(fb.renderer.act, nil, "resetBehaviors clears the offset")

  -- a scene wins over a behaviour
  role = "forage"
  fakeEngine.playerCell = function() return { x = 5, y = 5, moving = false } end
  fb:tick()
  fakeEngine.playerFacing = function() return "down" end
  fakeEngine.freeCellsAhead = function() return 1 end
  fakeEngine.playCry = function() return true end
  fakeEngine.cryFinished = function() return true end
  fb:startAction("talk")
  fb:tick()
  check(fb:isBusy(), "a scene counts as busy too")
  fb:cancelAction()
  optionStore.sprite_style = "pokemmo"
end

-- ------- the Follower option off: in its ball all the time, both art styles
do
  local realPixel = fakeEngine.playerPixel
  fakeEngine.playerPixel = function() return 40, 48 end
  local T = V.require("config").PMD_RECALL_TICKS
  for _, style in ipairs({ "pmd", "pokemmo" }) do
    optionStore.sprite_style = style
    V.mod = (style == "pmd") and pmdMod or mod
    npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
    local fo = FollowerAdapter.new(V.mod)
    fo:tick()
    eq(fo.renderer.recall or 1, 1, style .. ": the Follower option on (default): it is out")
    optionStore.show_follower = false
    for _ = 1, T do fo:tick() end
    eq(fo.renderer.recall, 0, style .. ": option off: it goes into its ball")
    check(fo:isRecalled(), style .. ": ...recalled, so it cannot be talked to")
    check(fo.surfRecall, style .. ": ...and its job pauses (as on a bike)")
    for _ = 1, 60 do fo:tick() end
    eq(fo.renderer.recall, 0, style .. ": ...and it stays in")
    optionStore.show_follower = nil
    for _ = 1, T + 1 do fo:tick() end
    eq(fo.renderer.recall, 1, style .. ": option back on: it comes back out")
  end
  fakeEngine.playerPixel = realPixel
  optionStore.sprite_style = nil
  V.mod = mod
end

-- ------- the Follower option off: a new companion changes over unseen (no scene, no lock)
do
  optionStore.sprite_style = "pokemmo"
  local party = {
    { species = 999, personality = 111, hp = 20 },
    { species = 998, personality = 222, hp = 20 },
  }
  local saved = { personality = 111, role = "follow" }
  local comp = { resolve = function()
    for _, m in ipairs(party) do
      if m.personality == saved.personality then return m, saved.role end
    end
  end }
  local poses, locks, unlocks = 0, 0, 0
  local names = { "partyMons", "screenBusy", "canStartInteraction", "playerPose", "lockField",
    "unlockField", "playCry", "playerPixel", "playerElevation", "nationalFor" }
  local kept = {}
  for _, k in ipairs(names) do kept[k] = fakeEngine[k] end
  fakeEngine.partyMons = function() return party end
  fakeEngine.screenBusy = function() return false end
  fakeEngine.canStartInteraction = function() return true end
  fakeEngine.playerPose = function() poses = poses + 1 return true end
  fakeEngine.lockField = function() locks = locks + 1 return true end
  fakeEngine.unlockField = function() unlocks = unlocks + 1 return true end
  fakeEngine.playCry = function() return true end
  fakeEngine.playerPixel = function() return 40, 48 end
  fakeEngine.playerElevation = function() return 3 end
  fakeEngine.nationalFor = function(id) return id == 999 and 252 or (id == 998 and 255 or nil) end

  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
  optionStore.show_follower = false
  local fo = FollowerAdapter.new(mod, comp)
  fo:tick()
  eq(fo.renderer.recall, 0, "option off from the start: a fresh partner is already in its ball (no shrink)")
  saved = { personality = 222, role = "follow" } -- the party order changed
  for _ = 1, 30 do fo:tick() end
  eq(fo.renderer.dex, 255, "a new lead becomes the partner while it is off")
  eq(fo.renderer.recall, 0, "...still in its ball")
  eq(poses + locks, 0, "...with no ball scene and no field lock")
  check(not fo:isBusy(), "...nothing under way")

  -- switched off in the middle of a swap scene: the scene ends, the field is let go
  optionStore.show_follower = nil
  for _ = 1, 40 do fo:tick() end
  eq(fo.renderer.recall, 1, "option back on: the current partner comes out")
  saved = { personality = 111, role = "follow" }
  fo:tick()
  check(fo:isBusy() and locks == 1, "back on, a party change plays the swap scene again")
  optionStore.show_follower = false
  fo:tick()
  check(not fo:isBusy(), "switching the option off mid-scene ends it")
  eq(unlocks, locks, "...and releases the field")
  for _ = 1, 40 do fo:tick() end
  eq(fo.renderer.dex, 252, "...the new partner is the one in its ball")
  eq(fo.renderer.recall, 0, "...in its ball")

  optionStore.show_follower = nil
  for _, k in ipairs(names) do fakeEngine[k] = kept[k] end
end

-- ------- swapping the companion: ball scene, old goes in, new comes out
do
  optionStore.sprite_style = "pokemmo"
  V.mod = mod
  local party = {
    { species = 999, personality = 111, hp = 20 },
    { species = 998, personality = 222, hp = 20 },
  }
  local saved = { personality = 111, role = "follow" }
  local comp = { resolve = function()
    for _, m in ipairs(party) do
      if m.personality == saved.personality then return m, saved.role end
    end
  end }
  local busy, poses, locks, unlocks, cries = false, 0, 0, 0, {}
  local pixel = { 40, 48 }
  local names = { "partyMons", "screenBusy", "canStartInteraction", "playerPose", "lockField",
    "unlockField", "playCry", "playerPixel", "playerElevation", "nationalFor", "playSeNamed" }
  local kept = {}
  for _, k in ipairs(names) do kept[k] = fakeEngine[k] end
  fakeEngine.partyMons = function() return party end
  fakeEngine.screenBusy = function() return busy end
  fakeEngine.canStartInteraction = function() return not busy end
  fakeEngine.playerPose = function() poses = poses + 1 return true end
  fakeEngine.lockField = function() locks = locks + 1 return true end
  fakeEngine.unlockField = function() unlocks = unlocks + 1 return true end
  fakeEngine.playCry = function(sp) cries[#cries + 1] = sp return true end
  fakeEngine.playerPixel = function() return pixel[1], pixel[2] end
  fakeEngine.playerElevation = function() return 3 end
  fakeEngine.nationalFor = function(id) return id == 999 and 252 or (id == 998 and 255 or nil) end
  local sounds = {}
  fakeEngine.playSeNamed = function(name) sounds[#sounds + 1] = name return true end

  npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, px = 48, py = 48, facing = "down" }
  local fs = FollowerAdapter.new(mod, comp)
  fs:tick()
  eq(fs.renderer.dex, 252, "the companion is out")
  eq(fs.renderer.recall, 1, "...fully out, with no scene on a plain load")
  check(not fs:isBusy(), "nothing is happening")

  -- changed in the party menu: nothing moves until the menu is closed
  saved = { personality = 222, role = "follow" }
  busy = true
  for _ = 1, 5 do fs:tick() end
  eq(fs.renderer.dex, 252, "the old companion stays out while the menu is open")
  eq(poses, 0, "...and the player has not raised the ball yet")

  busy = false
  fs:tick()
  check(fs:isBusy(), "the swap scene begins once the menu is closed")
  eq(locks, 1, "...and holds the field")
  eq(poses, 1, "the player raises the ball")
  local ball = false
  local actors = {}
  fs:collectActors(actors)
  for _, a in ipairs(actors) do if a.kind == "follower_action_ball" then ball = true end end
  check(ball, "a ball is drawn in the player's hand")

  local sawOut, sawIn = false, false
  local runs, slid, dropAtPartner = {}, false, false
  for _ = 1, 200 do
    fs:tick()
    if fs.renderer.dex == 252 and fs.renderer.recall == 0 then sawOut = true end
    if fs.renderer.dex == 255 and fs.renderer.recall == 0 then sawIn = true end
    if fs.ballRun and runs[#runs] ~= fs.ballRun then runs[#runs + 1] = fs.ballRun end
    if fs.renderer.recall < 1 and fs.renderer.recall > 0 and fs.renderer.recallX ~= nil then slid = true end
    if fs.ballState then
      local acts = {}
      fs:collectActors(acts)
      for _, a in ipairs(acts) do
        -- not the hand's spot (player px 40 + 8 + ballX 6): on the partner's tile
        if a.kind == "follower_action_ball" and a.x ~= 40 + 8 + 6 then dropAtPartner = true end
      end
    end
    if not fs:isBusy() then break end
  end
  check(sawOut, "the old companion went all the way into its ball first")
  check(sawIn, "the new one began inside its ball")
  eq(#runs, 2, "a Poke Ball dropped twice: onto the old one, then for the new one")
  eq(runs[1] and runs[1].dir, "in", "...the first takes the old one in")
  eq(runs[2] and runs[2].dir, "out", "...the second lets the new one out")
  check(not slid, "...each grows / shrinks where it stands, never sliding into the player")
  check(dropAtPartner, "the dropped ball is drawn at the partner, not in the player's hand")
  eq(#sounds, 2, "each ball pops with a sound")
  eq(sounds[1], "SE_BALL_OPEN", "...the battle send-out's own")
  eq(fs.renderer.dex, 255, "the new companion is displayed")
  eq(fs.renderer.recall, 1, "...grown fully out")
  eq(poses, 2, "the ball went up once for each")
  eq(unlocks, 1, "the field is released")
  eq(cries[#cries], 998, "the new one cried as it came out")
  check(not fs:isBusy(), "the scene is over")

  -- it evolves (the same party mon, same personality, another species): the new art at once
  party[2].species = 999
  fs:tick()
  eq(fs.renderer.dex, 252, "an evolved companion shows its new species")
  eq(fs.disp.species, 999, "...its displayed species follows")
  check(not fs:isBusy(), "...with no ball scene")
  eq(poses, 2, "...and no ball raised")
  -- a fresh table for the same Pokemon (the engine rebuilt the party mon) after a battle too
  party[2] = { species = 998, personality = 222, hp = 20 }
  fs:tick()
  eq(fs.renderer.dex, 255, "a rebuilt party mon of another species is shown as it is")

  -- recall: the companion shrinks in and stays in
  saved = { personality = 222, role = "recall" }
  for _ = 1, 200 do fs:tick() if not fs:isBusy() and fs.renderer.recall == 0 then break end end
  eq(fs.renderer.recall, 0, "a recall leaves it inside the player")
  check(fs:isRecalled(), "isRecalled is true, so it cannot be talked to")
  for _ = 1, 30 do fs:tick() end
  eq(fs.renderer.recall, 0, "...and it stays in")

  -- sent back out: only the grow-out scene
  poses = 0
  saved = { personality = 222, role = "forage" }
  for _ = 1, 200 do fs:tick() if not fs:isBusy() and fs.renderer.recall == 1 then break end end
  eq(fs.renderer.recall, 1, "choosing a job brings it back out")
  eq(poses, 1, "...with one raise of the ball")

  -- a job change on the same Pokemon, already out: it just takes the new job, no ball
  poses = 0
  local lockedBefore = locks
  saved = { personality = 222, role = "follow" }
  busy = true -- even with the party menu still open
  fs:tick()
  busy = false
  local shrank = false
  for _ = 1, 60 do
    fs:tick()
    if fs:isBusy() and fs.swap then shrank = true end
    if (fs.renderer.recall or 1) < 1 then shrank = true end
  end
  eq(poses, 0, "changing the job of the Pokemon already out raises no ball")
  check(not shrank, "...it is never put away and sent out again")
  eq(locks, lockedBefore, "...and the field is not held")
  eq(fs.role, "follow", "...it simply has the new job")

  -- a map change drops a scene in progress, releasing the field
  saved = { personality = 111, role = "follow" }
  fs:tick()
  check(fs:isBusy(), "another swap is under way")
  fs:mapChanged()
  check(not fs:isBusy(), "a new map drops the scene")
  eq(unlocks, locks, "...and every lock was released")

  for _, k in ipairs(names) do fakeEngine[k] = kept[k] end
end

-- ------- its own touches (lib/partner_fx.lua): evolve sparkles, type puffs, Type Aura
do
  fakeEngine.speciesTypes = function() return 10, 10 end -- a Fire type
  fakeEngine.typeName = function(t) return t == 10 and "FIRE" or "NORMAL" end
  optionStore.sprite_style = "pokemmo"
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local f = FollowerAdapter.new(mod)
  f:tick()
  local function partsNow()
    local actors, out = {}, nil
    f:collectActors(actors)
    for _, a in ipairs(actors) do if a.kind == "ow_partner_fx" then out = a.parts end end
    return out
  end
  local function has(parts, shape)
    for _, p in ipairs(parts or {}) do if type(p[2]) == "string" and p[2]:find("^" .. shape) then return true end end
    return false
  end
  f.fxClock = 10
  eq(partsNow(), nil, "nothing going on: no touches (Type Aura is off by default)")
  f.readyPending = { moves = {}, evolve = true }
  check(has(partsNow(), "glint"), "ready to evolve: sparkles drift up round it")
  f.readyPending = nil
  f.withYouAge = 8
  check(has(partsNow(), "flame"), "while you Pet / Play / Talk with a Fire type: embers (whatever its mood)")
  f.withYouAge = nil
  optionStore.type_aura = true
  check(has(partsNow(), "flame"), "with Type Aura on: an ember puff now and then")
  f.fxClock = 100
  eq(partsNow(), nil, "...with long rests in between")
  optionStore.type_aura = nil
  f.renderer.recall = 0
  f.readyPending = { evolve = true }
  f.fxClock = 10
  eq(partsNow(), nil, "nothing while it is inside the player")
  fakeEngine.speciesTypes, fakeEngine.typeName = nil, nil
end

-- ------- the "waiting to learn / evolve" label over the follower's head
do
  local asked = 0
  local waiting = { moves = { 40 }, evolve = false }
  local f = FollowerAdapter.new(mod)
  eq(f:readyLabel(), nil, "no level tracker: no label")
  f.levelReady = { pending = function() asked = asked + 1 return waiting end }
  local mon1 = { personality = 1 }
  f.mon = mon1
  f:_tickReady()
  eq(f:readyLabel(), "New move ready!", "a waiting move shows its label")
  for _ = 1, 20 do f:_tickReady() end
  eq(asked, 1, "the tracker is only asked now and then, not every tick")
  waiting = { moves = {}, evolve = true }
  for _ = 1, 40 do f:_tickReady() end
  eq(f:readyLabel(), "Ready to evolve!", "...and the label follows what it says")
  f.away = true
  eq(f:readyLabel(), nil, "nothing floats while it is inside the player")
  f.away = false
  f.mon = { personality = 2 }
  f:_tickReady()
  eq(asked, 4, "a different Pokemon is asked about at once")
  waiting = nil
  f:_tickReady() f.readyClock = 0 f:_tickReady()
  eq(f:readyLabel(), nil, "nothing waiting: no label")
end

-- ------- walking out of a doorway: hidden in it, fading in as it steps out
do
  local warps = { ["5,8"] = true }
  local realWarp = fakeEngine.isWarpCell
  fakeEngine.isWarpCell = function(x, y) return warps[x .. "," .. y] == true end
  local f = FollowerAdapter.new(mod)
  -- a fresh follower on the door tile (the engine makes one on the player's cell)
  npc = { sprite = nil, moving = false, cellX = 5, cellY = 8, px = 80, py = 128, facing = "down" }
  f:tick()
  check(f:isEmerging(), "a fresh follower on a warp tile is coming out of the doorway")
  eq(npc.hidden, true, "...and is not drawn while it stands in it")
  for _ = 1, 30 do f:tick() end
  eq(npc.hidden, true, "it stays hidden while the player is walked out")
  eq(f:startAction("pet"), nil, "no scene can start while it is in the doorway")
  -- it steps out: visible again, fading in over the step
  npc.moving, npc.progress, npc.stepFrames, npc.targetX, npc.targetY = true, 4, 16, 5, 9
  f:tick()
  eq(npc.hidden, false, "stepping out it is drawn again")
  eq(f.renderer.alpha, 0.25, "...fading in with the step (4 of 16)")
  npc.progress = 12
  f:tick()
  eq(f.renderer.alpha, 0.75, "...12 of 16")
  -- out of the doorway
  npc.moving, npc.cellX, npc.cellY = false, 5, 9
  f:tick()
  check(not f:isEmerging(), "once it is out of the doorway it is done")
  eq(f.renderer.alpha, nil, "...fully visible")
  eq(npc.hidden, false, "...and not hidden")
  -- the same follower later on a warp tile (walking over a door mat) does not re-trigger
  npc.cellX, npc.cellY = 5, 8
  f:tick()
  check(not f:isEmerging(), "only a FRESH follower on a warp tile walks out (not one that walks onto one)")

  -- a fresh follower on an ordinary tile (route border, Fly, a load): drawn as always
  npc = { sprite = nil, moving = false, cellX = 20, cellY = 20, px = 320, py = 320, facing = "down" }
  f:tick()
  check(not f:isEmerging(), "a fresh follower anywhere else is drawn at once")
  check(not npc.hidden, "...not hidden")

  -- the engine's own hiding is never undone by us
  local g = FollowerAdapter.new(mod)
  npc = { sprite = nil, moving = false, cellX = 5, cellY = 8, px = 80, py = 128, facing = "down", hidden = true }
  g:tick()
  npc.moving, npc.progress, npc.stepFrames = true, 8, 16
  g:tick()
  eq(npc.hidden, true, "a follower the engine hid stays hidden (we only undo our own)")

  -- a new map mid-way restores the old follower and starts over
  local h = FollowerAdapter.new(mod)
  local old = { sprite = nil, moving = false, cellX = 5, cellY = 8, px = 80, py = 128, facing = "down" }
  npc = old
  h:tick()
  eq(old.hidden, true, "sanity: hidden in the doorway")
  npc = { sprite = nil, moving = false, cellX = 30, cellY = 30, px = 480, py = 480, facing = "down" }
  h:tick()
  eq(old.hidden, false, "a new follower: the old one is not left hidden")
  check(not h:isEmerging(), "...and the new one (not on a warp) is drawn")
  npc = nil
  h:tick()
  check(not h:isEmerging(), "no follower at all clears it")
  fakeEngine.isWarpCell = realWarp
end

print("")
-- ------- drawn over water: its own tile, or where a behaviour has moved it
do
  local realIsWater = fakeEngine.isWater
  fakeEngine.isWater = function(x, y) return x >= 5 end
  local fw = FollowerAdapter.new(mod)
  fw.renderer = { pushX = 0, pushY = 0 }
  local n = { cellX = 3, cellY = 3, px = 48, py = 48 }
  fw.sceneNow = nil
  check(not fw:_drawnOnWater(n), "standing on its own land tile: not on water")
  fw.sceneNow = { dx = 32, dy = 0 }
  check(fw:_drawnOnWater(n), "the Battler swum out two tiles onto water: on water")
  fw.sceneNow = { dx = 8, dy = 0 }
  check(not fw:_drawnOnWater(n), "half a tile out is still its own tile")
  n.cellX, n.px = 6, 96
  fw.sceneNow = nil
  check(fw:_drawnOnWater(n), "a follower on a water tile (surfing) is on water")
  fakeEngine.isWater = realIsWater
end

-- ------- into its ball for the nurse's heal machine, and while the player walks with someone
do
  local healing, leading, busy = false, false, true
  local saved = { fakeEngine.healingActive, fakeEngine.leadingNpc, fakeEngine.fieldBusy, fakeEngine.playerPixel }
  fakeEngine.healingActive = function() return healing end
  fakeEngine.leadingNpc = function() return leading end
  fakeEngine.fieldBusy = function() return busy end
  fakeEngine.playerPixel = function() return 40, 48 end
  local T = V.require("config").PMD_RECALL_TICKS
  for _, style in ipairs({ "pmd", "pokemmo" }) do
    optionStore.sprite_style = style
    V.mod = (style == "pmd") and pmdMod or V.mod
    npc = { sprite = nil, moving = false, cellX = 3, cellY = 3, facing = "down" }
    local fh = FollowerAdapter.new(V.mod)
    fh:tick()
    healing = true
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 0, style .. ": the heal machine runs: inside its ball")
    healing = false
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 1, style .. ": healed: back out")
    check(not fh:inCutscene(), style .. ": talking to someone (no one moved): it stays out")
    fh:onScriptMovement(3)
    check(fh:inCutscene(), style .. ": a script walking an NPC is a cutscene")
    fh:onScriptEnded()
    fh:onScriptMovement(0xFF)
    check(fh:inCutscene(), style .. ": ...so is one walking only the player")
    fh:onScriptMovement(3)
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 0, style .. ": during the cutscene it keeps out of the way, in its ball")
    fh:onScriptEnded()
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 1, style .. ": the script over: back out")
    fh:onScriptMovement(4)
    busy = false
    check(not fh:inCutscene(), style .. ": no script running any more (an end not heard): it lets go")
    busy = true
    leading = true
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 0, style .. ": a character following the player (Gen 2 follow): inside its ball")
    leading = false
    for _ = 1, T + 1 do fh:tick() end
    eq(fh.renderer.recall, 1, style .. ": ...and out again after")
  end
  fakeEngine.healingActive, fakeEngine.leadingNpc, fakeEngine.fieldBusy, fakeEngine.playerPixel = saved[1], saved[2], saved[3], saved[4]
  optionStore.sprite_style = nil
end

-- ------- the DS games: its job is called off when it goes, or when a scene walks people about
do
  local scene = false
  local saved = { fakeEngine.sceneRunning, fakeEngine.playerCell }
  fakeEngine.sceneRunning = function() return scene end
  fakeEngine.playerCell = function() return { x = 3, y = 3, moving = false } end
  local function job()
    local j = { target = { id = 1 }, steps = 0, off = 0, resets = 0 }
    function j:step() self.steps = self.steps + 1 return { dx = 20, dy = -6, away = self.resting } end
    function j:abandon() self.off = self.off + 1 self.target = nil end
    function j:reset() self.resets = self.resets + 1 end
    return j
  end
  local function adapter(j)
    return setmetatable({ role = "battle", lastRole = "battle", behaviors = { battle = j }, renderer = {} },
      { __index = FollowerAdapter })
  end
  local n = { cellX = 3, cellY = 3, px = 48, py = 48 }
  local j = job()
  local a = adapter(j)
  a:_tickBehavior(n)
  eq(j.steps, 1, "no scene: its job goes on")
  scene = true
  local s = a:_tickBehavior(n)
  check(j.off == 1 and j.steps == 1, "a scene starts: the fight is called off")
  check(s and s.moving and s.dx > 0 and s.dx < 20, "...and it runs back to its place")
  for _ = 1, 60 do s = a:_tickBehavior(n) end
  check(s == nil and a.homeRun == nil and j.steps == 1 and j.off == 1, "...where it waits, nothing new started")
  scene = false
  a:_tickBehavior(n)
  eq(j.steps, 2, "the scene over: its job starts again")
  scene = true
  j = job()
  j.resting = true
  a = adapter(j)
  a.away, a.actState = true, { away = true }
  a:_tickBehavior(n)
  check(a.away and j.off == 0, "resting in its ball: it stays in there")
  -- no partner on the field at all (HeartGold's own ball scenes)
  j = job()
  a = adapter(j)
  a.actState = {}
  local savedNpc = npc
  npc = nil
  a.companion = nil
  a:tick()
  npc = savedNpc
  eq(j.off, 1, "the game took it off the field: the fight is called off (a knockout pays)")
  fakeEngine.sceneRunning, fakeEngine.playerCell = saved[1], saved[2]
end

-- ------- a notice (the Battler hotkey's label): up for NOTICE_TICKS, then gone
do
  local st = setmetatable({}, { __index = FollowerAdapter })
  st:notify("Battling!")
  eq(st.notice and st.notice.text, "Battling!", "notify puts up a label")
  check(FollowerAdapter.NOTICE_TICKS > 30, "...for a moment (" .. FollowerAdapter.NOTICE_TICKS .. " ticks)")
end

-- ------- called back from the field (its job taken away mid-way): it runs home, never pops back
do
  local st = setmetatable({ homeRun = { x = 10, y = -5 } }, { __index = FollowerAdapter })
  check(st:isBusy(), "running home: busy (no Pet / Play / Talk menu yet)")
  local s = st:_tickHomeRun()
  check(s and s.moving and s.dx < 10 and s.dx > 0 and s.dy == -5, "it closes the offset a step at a time (x first)")
  eq(s.facing, "left", "...facing the way it runs")
  local n = 1
  while st.homeRun and n < 100 do s = st:_tickHomeRun() n = n + 1 end
  eq(st.homeRun, nil, "home at last")
  check(n > 4, "...after a run, not at once (" .. n .. " ticks)")
  check(not st:isBusy(), "...and free again")
end

-- ------- the doorway, driven directly: alpha while inside, clamping, leaving without a step
do
  local realWarp = fakeEngine.isWarpCell
  fakeEngine.isWarpCell = function(x, y) return x == 5 and y == 8 end
  local f = FollowerAdapter.new(mod)
  f.renderer = { alpha = nil }
  local d = { cellX = 5, cellY = 8, moving = false }
  eq(f:_tickEmerge(d), true, "emerge: a fresh npc on a warp tile is coming out")
  eq(d.hidden, true, "emerge: ...hidden by us")
  eq(f.hidByUs, true, "emerge: ...and we remember we did it")
  eq(f.renderer.alpha, 0, "emerge: ...drawn fully transparent in the doorway")
  -- a step with no stepFrames reads 16; progress past the end is clamped to 1
  d.moving, d.progress, d.stepFrames = true, 8, nil
  f:_tickEmerge(d)
  eq(d.hidden, false, "emerge: stepping out undoes our hiding")
  eq(f.hidByUs, false, "emerge: ...and forgets it")
  eq(f.renderer.alpha, 0.5, "emerge: 8 of a default 16-frame step -> half faded in")
  d.progress, d.stepFrames = 40, 16
  f:_tickEmerge(d)
  eq(f.renderer.alpha, 1, "emerge: progress past the step's end is clamped to fully visible")
  d.progress = -3
  f:_tickEmerge(d)
  eq(f.renderer.alpha, 0, "emerge: a negative progress is clamped to 0")
  -- (the step stopped back in the doorway: hidden again)
  d.moving = false
  f:_tickEmerge(d)
  eq(d.hidden, true, "emerge: standing in the doorway again it is hidden again")
  eq(f.renderer.alpha, 0, "emerge: ...transparent")
  -- off the warp tile without a moving tick (a step finished between ticks): done at once
  d.cellY = 9
  eq(f:_tickEmerge(d), false, "emerge: off the doorway's cell -> done")
  eq(d.hidden, false, "emerge: ...our hiding is undone")
  eq(f.renderer.alpha, nil, "emerge: ...alpha cleared (drawn as normal)")
  check(not f:isEmerging(), "emerge: ...not emerging")
  -- the same npc table never triggers again
  d.cellY = 8
  eq(f:_tickEmerge(d), false, "emerge: the same npc walking back onto the warp tile is not a fresh one")
  eq(d.hidden, false, "emerge: ...and is not hidden")

  -- the engine hid it itself: we never touch npc.hidden, in or out of the doorway
  local g = FollowerAdapter.new(mod)
  g.renderer = {}
  local e = { cellX = 5, cellY = 8, moving = false, hidden = true }
  g:_tickEmerge(e)
  eq(g.hidByUs, false, "emerge: an npc the engine hid is not marked as hidden by us")
  e.moving, e.progress, e.stepFrames = true, 8, 16
  g:_tickEmerge(e)
  eq(e.hidden, true, "emerge: stepping out, the engine's hiding stays")
  eq(g.renderer.alpha, 0.5, "emerge: ...the fade still follows the step")
  e.moving, e.cellY = false, 9
  g:_tickEmerge(e)
  eq(e.hidden, true, "emerge: out of the doorway, still the engine's to undo")
  check(not g:isEmerging(), "emerge: ...but the walk-out is over")

  -- no renderer yet (no art): it still hides / shows the npc and never errors
  local h = FollowerAdapter.new(mod)
  local k = { cellX = 5, cellY = 8, moving = false }
  eq(h:_tickEmerge(k), true, "emerge: with no renderer it still comes out of the doorway")
  eq(k.hidden, true, "emerge: ...hidden")
  -- a fresh npc replaces it mid-way: the old one is not left hidden
  local k2 = { cellX = 1, cellY = 1, moving = false }
  eq(h:_tickEmerge(k2), false, "emerge: a fresh npc off any warp is drawn at once")
  eq(k.hidden, false, "emerge: ...the old one we hid is shown again")
  fakeEngine.isWarpCell = realWarp
end

-- ------- ducking under an eave (lib/eave_duck.lua through _tickDuck)
do
  local Cfg = V.require("config")
  local covers, solid = {}, {}
  local asked = 0
  local realCovers, realWall = fakeEngine.coversActors, fakeEngine.isWall
  fakeEngine.coversActors = function(x, y) asked = asked + 1 return covers[x .. "," .. y] == true end
  fakeEngine.isWall = function(x, y) return solid[x .. "," .. y] == true end
  local f = FollowerAdapter.new(mod)
  local width = 16
  local r = { recall = 1, headLift = function() return 48 end, visualWidth = function() return width end }
  f.renderer = r -- (isCramped reads it)
  -- tile (5, 5): feet on row 5, art 48 px tall -> rows 3..5, column 5
  local d = { px = 80, py = 80, cellX = 5, cellY = 5 }
  -- a roof edge right above it, open ground below the eave (the house is behind it)
  covers["5,4"] = true
  f:_tickDuck(d, r)
  check(r.duck > 0 and r.duck < 0.5, "duck: an eave behind the art starts the squash, eased (" .. r.duck .. ")")
  check(r.duckDy > 0 and r.duckDy < Cfg.FOLLOWER_DUCK.nudge, "duck: ...and the nudge down, eased (" .. r.duckDy .. ")")
  for _ = 1, 60 do f:_tickDuck(d, r) end
  -- need = (4 + 1) * 16 - 48 = 32 px: 4 nudged, the rest squashed (capped at 1 - minScale)
  eq(r.duckDy, Cfg.FOLLOWER_DUCK.nudge, "duck: settles on the full nudge")
  eq(r.duck, 1 - Cfg.FOLLOWER_DUCK.minScale, "duck: ...and the deepest squash")
  eq(r.squeeze, 0, "duck: a roof behind its middle is ducked under, not squeezed")
  -- 3D cards (a render pipeline draws the world): no duck, eased back up
  f.cards = true
  for _ = 1, 60 do f:_tickDuck(d, r) end
  eq(r.duck, 0, "duck: 3D cards: no squash")
  eq(r.duckDy, 0, "duck: 3D cards: no nudge")
  f.cards = false
  for _ = 1, 60 do f:_tickDuck(d, r) end
  check(f:isCramped(), "duck: crouching under it: cramped")
  check(not f:isBlubbing(), "duck: ...not under water")
  -- the sheet it is drawn from says whether its mouth is under (lib/underwater_faces.lua)
  local SHEETS = "assets/wilds_generated/true_size18/"
  local realWater = fakeEngine.isWaterType
  fakeEngine.isWaterType = function(species) return species == 7 end
  local swim = { recall = 1, species = 1, _drawnPath = SHEETS .. "swimming/001-normal.png", _drawnFacing = "down" }
  f.renderer = swim
  check(f:isBlubbing(), "blub: an HGSS Bulbasaur swimming: its mouth is under")
  check(not f:isInItsElement(), "blub: ...and it is no Water type")
  swim.recall = 0.6
  check(not f:isBlubbing(), "blub: being called back: no")
  swim.recall, swim._drawnPath = 1, SHEETS .. "hgss/001-normal.png"
  check(not f:isBlubbing(), "blub: on land: no")
  f.renderer = { info = {}, swimming = true, species = 19, _drawnPath = "assets/pmd/idle/019-normal.png", _drawnRow = 0 }
  check(f:isBlubbing(), "blub: a PMD Rattata swimming: yes")
  f.renderer.swimming = false
  check(not f:isBlubbing(), "blub: ...the same sheet on land: no")
  -- under in one view only: as it is seen when spoken to
  local one = { recall = 1, species = 188, _drawnPath = SHEETS .. "swimming/188-normal.png" } -- Skiploom: the side
  f.renderer = one
  for facing, blubs in pairs({ down = false, up = false, left = true, right = true }) do
    one._drawnFacing = facing
    eq(f:isBlubbing(), blubs, "blub: an HGSS Skiploom facing " .. facing)
  end
  f.renderer = { info = {}, swimming = true, species = 352, _drawnPath = "assets/pmd/idle/352-normal.png" } -- Kecleon: the front
  for row, blubs in pairs({ [0] = true, [1] = false, [3] = false }) do
    f.renderer._drawnRow = row
    eq(f:isBlubbing(), blubs, "blub: a PMD Kecleon in row " .. row)
  end
  -- a Water type is at home there, on the list or not
  f.renderer = { recall = 1, species = 7, _drawnPath = SHEETS .. "swimming/001-normal.png", _drawnFacing = "down" }
  check(not f:isBlubbing() and f:isInItsElement(), "water type: swimming: never blubs, in its element")
  f.renderer._drawnPath = SHEETS .. "swimming/007-normal.png"
  check(not f:isBlubbing() and f:isInItsElement(), "water type: ...nor one that is not on the list")
  f.renderer._drawnPath = SHEETS .. "hgss/007-normal.png"
  check(not f:isInItsElement(), "water type: on land: not in its element")
  f.renderer._drawnPath = SHEETS .. "levitates/007-normal.png"
  check(not f:isInItsElement(), "water type: hovering over the water: nor there")
  f.renderer = { info = {}, swimming = true, species = 7, _drawnPath = "assets/pmd/idle/007-normal.png", _drawnRow = 1 }
  check(f:isInItsElement(), "water type: PMD, swimming: in its element")
  f.renderer.swimming = false
  check(not f:isInItsElement(), "water type: ...the same sheet on land: no")
  f.renderer = { info = {}, swimming = true, species = 974, _drawnPath = "assets/pmd/idle/974-normal.png", _drawnRow = 0 }
  check(not f:isBlubbing() and f:isInItsElement(), "water lover: Cetoddle swims like a Water type")
  fakeEngine.isWaterType = realWater
  f.renderer = nil
  check(not f:isBlubbing() and not f:isInItsElement(), "blub: nobody out: no")
  f.renderer = r
  check((f.sweatAge or 0) > 0, "duck: ...and sweating")
  -- the map is only asked again when the tiles the art spans change
  local before = asked
  covers["5,4"] = nil
  for _ = 1, 5 do f:_tickDuck(d, r) end
  eq(asked, before, "duck: the same tiles -> no new map scan")
  eq(r.duck, 1 - Cfg.FOLLOWER_DUCK.minScale, "duck: ...so the cached eave still holds")
  -- out into the open (a new tile window): eases back up
  d.px = 160
  f:_tickDuck(d, r)
  check(asked > before, "duck: a new tile window scans the map again")
  check(r.duck > 0 and r.duck < 1 - Cfg.FOLLOWER_DUCK.minScale, "duck: in the open it eases back, not snaps (" .. r.duck .. ")")
  for _ = 1, 60 do f:_tickDuck(d, r) end
  eq(r.duck, 0, "duck: standing tall again")
  eq(r.duckDy, 0, "duck: ...no nudge")
  check(not f:isCramped(), "duck: not cramped")
  eq(f.sweatAge, nil, "duck: ...no sweat")

  -- a tree IN FRONT (its covering crown and solid trunk run on past its feet row): no duck
  d.px = 80
  covers["5,4"], solid["5,5"], solid["5,6"] = true, true, true
  for _ = 1, 30 do f:_tickDuck(d, r) end
  eq(r.duck, 0, "duck: a tree in front of it hides it the usual way, no duck")
  eq(r.squeeze, 0, "duck: ...and no squeeze (it covers the middle)")
  solid["5,5"], solid["5,6"] = nil, nil

  -- recalled (shrunk into the player): no duck even under the eave
  local g = FollowerAdapter.new(mod)
  local rr = { recall = 0.5, headLift = function() return 48 end, visualWidth = function() return 16 end }
  for _ = 1, 30 do g:_tickDuck({ px = 80, py = 80 }, rr) end
  eq(rr.duck, 0, "duck: a recalled follower never ducks")
  -- a short one (no taller than its tile) never ducks
  local rs = { recall = 1, headLift = function() return 16 end, visualWidth = function() return 16 end }
  for _ = 1, 30 do g:_tickDuck({ px = 80, py = 80 }, rs) end
  eq(rs.duck, 0, "duck: art no taller than a tile never ducks")
  covers["5,4"] = nil

  -- a wide one (cx 88, columns 4..6) beside a tree on its left: ending under it, it is drawn
  -- as it is; only art that comes out on the tree's far side is slid over and squeezed
  width = 48
  local h = FollowerAdapter.new(mod)
  local rw = { recall = 1, headLift = function() return 32 end, visualWidth = function() return width end }
  covers["4,4"] = true
  for _ = 1, 60 do h:_tickDuck({ px = 80, py = 80 }, rw) end
  eq(rw.squeeze, 0, "duck: a wing that ends under a tree: full width")
  eq(rw.squeezeDx, 0, "duck: ...in its place")
  eq(rw.duck, 0, "duck: ...and not squashed")
  -- tall enough to show again above that tree: it ducks until it ends under it (64 px of art
  -- from y 32, the tree's top edge at 64: 32 px)
  local tall = { recall = 1, headLift = function() return 64 end, visualWidth = function() return 48 end }
  local hn = FollowerAdapter.new(mod)
  for _ = 1, 60 do hn:_tickDuck({ px = 80, py = 80 }, tall) end
  eq(tall.duckDy, Cfg.FOLLOWER_DUCK.nudge, "duck: out above a tree at its side: dips")
  check(math.abs(tall.duck - (32 - Cfg.FOLLOWER_DUCK.nudge) / 64) < 0.01,
    "duck: ...and squashes until it ends under it (" .. tall.duck .. ")")
  eq(tall.squeeze, 0, "duck: ...full width")
  -- walking up it is drawn reaching down past its own row (pushY): in under a tree below it
  -- and out again under the crown -> its feet come up, its head stays where it was
  covers["4,4"] = nil
  covers["5,6"] = true
  local long = { recall = 1, pushY = 32, headLift = function() return 64 end, visualWidth = function() return 16 end }
  local hs = FollowerAdapter.new(mod)
  for _ = 1, 60 do hs:_tickDuck({ px = 80, py = 80 }, long) end
  -- feet at y 128, the crown's lower edge at 112
  eq(long.duckDy, -16, "duck: down past a tree below it: its feet come up to the crown's edge")
  check(math.abs(long.duck - (16 - Cfg.FOLLOWER_DUCK.nudge) / 64) < 0.01, "duck: ...squashed, all but the nudge")
  eq(long.squeeze, 0, "duck: ...full width")
  long.pushY = 16 -- (feet at 112: it ends under the crown)
  for _ = 1, 60 do hs:_tickDuck({ px = 80, py = 80 }, long) end
  check(long.duckDy == 0 and long.duck == 0, "duck: ending under the crown: as it is")
  covers["5,6"] = nil
  covers["4,4"] = true
  width = 80 -- (48..128: 16 px past the tree's far edge, 64)
  for _ = 1, 60 do h:_tickDuck({ px = 80, py = 80 }, rw) end
  eq(rw.squeezeDx, Cfg.FOLLOWER_DUCK.squeezeShift, "duck: out on its far side: slid (capped) away from it")
  check(math.abs(rw.squeeze - (1 - 36 / 40)) < 0.01, "duck: ...and squeezed for the rest (" .. rw.squeeze .. ")")
  eq(rw.duck, 0, "duck: ...and not squashed")
  -- a tree right beside it on the other side too: it does not slide under that one
  covers["6,4"], covers["7,4"], covers["8,4"], covers["9,4"] = true, true, true, true
  local rt = { recall = 1, headLift = rw.headLift, visualWidth = rw.visualWidth }
  local ht = FollowerAdapter.new(mod)
  for _ = 1, 60 do ht:_tickDuck({ px = 80, py = 80 }, rt) end
  eq(rt.squeezeDx, 0, "duck: a tree on the other side: no slide under it")
  check(math.abs(rt.squeeze - (1 - 28 / 40)) < 0.01, "duck: ...squeezed in place (" .. rt.squeeze .. ")")
  covers["4,4"], covers["6,4"], covers["7,4"], covers["8,4"], covers["9,4"] = nil, nil, nil, nil, nil
  h.duckScan = nil -- (a real map change makes a new npc, and so a new scan)
  for _ = 1, 60 do h:_tickDuck({ px = 80, py = 80 }, rw) end
  eq(rw.squeeze, 0, "duck: past the trees: full width again (eased)")
  eq(rw.squeezeDx, 0, "duck: ...back in its place")
  width = 16

  -- no engine support (another game's engine without the readers): nothing at all
  fakeEngine.coversActors, fakeEngine.isWall = nil, nil
  local n = FollowerAdapter.new(mod)
  local rn = { recall = 1, headLift = function() return 48 end }
  n:_tickDuck({ px = 80, py = 80 }, rn)
  eq(rn.duck, 0, "duck: no coversActors in the engine -> no duck")
  fakeEngine.coversActors, fakeEngine.isWall = realCovers, realWall
end

-- ------- the partner's bob, driven directly: PMD swimming / HGSS water art
do
  local Cfg = V.require("config")
  local ease = Cfg.SWIM.bobEase or 20
  local f = FollowerAdapter.new(mod)
  local r = { isPmd = true, swimming = true }
  local d = { moving = false }
  f:_tickBob(d, r)
  check(f.bobK > 0 and f.bobK < 1, "bob: PMD swimming, standing: the bob eases in (" .. f.bobK .. ")")
  for _ = 1, ease do f:_tickBob(d, r) end
  eq(f.bobK, 1, "bob: ...fully in after bobEase ticks")
  local seen = {}
  for _ = 1, Cfg.SWIM.bobTicks do
    f:_tickBob(d, r)
    check(math.abs(r.bobDy) <= Cfg.SWIM.bobAmp + 1e-9, "bob: within bobAmp")
    seen[string.format("%.2f", r.bobDy)] = true
  end
  local n = 0
  for _ in pairs(seen) do n = n + 1 end
  check(n > 4, "bob: the PMD swimmer moves up and down")
  -- a scene moving it (a Battler swimming out): eases away
  f.sceneNow = { moving = true }
  f:_tickBob(d, r)
  check(f.bobK < 1, "bob: a moving scene eases the bob away")
  f.sceneNow = nil
  -- out of the water: eased out to nothing, clock reset
  r.swimming = false
  for _ = 1, ease + 1 do f:_tickBob(d, r) end
  eq(r.bobDy, nil, "bob: PMD on land: no bob")
  eq(f.bobClock, 0, "bob: ...its clock reset")
  -- PMD art that does not swim (a flyer drawn whole over water) never bobs
  r.swimming = nil
  f:_tickBob(d, r)
  eq(r.bobDy, nil, "bob: PMD not swimming (a flyer over water): no bob")
  -- HGSS: any water presentation counts (levitates too), land does not
  local SS = V.require("sprite_source")
  local g = FollowerAdapter.new(mod)
  local h = { presentation = SS.PRESENTATION_LEVITATES }
  for _ = 1, ease do g:_tickBob(d, h) end
  eq(g.bobK, 1, "bob: HGSS levitates art over water bobs too")
  h.presentation = SS.PRESENTATION_LAND
  for _ = 1, ease + 1 do g:_tickBob(d, h) end
  eq(h.bobDy, nil, "bob: HGSS land art: no bob")
  h.presentation = nil
  g:_tickBob(d, h)
  eq(h.bobDy, nil, "bob: no presentation yet: no bob")
end

-- ------- ripples: none while the follower is hidden or recalled (its cell is still noted)
do
  local ripples = {}
  local realAt, realStart = fakeEngine.ripplesAt, fakeEngine.startRipple
  fakeEngine.ripplesAt = function() return true end
  fakeEngine.startRipple = function(x, y) ripples[#ripples + 1] = x .. "," .. y end
  local f = FollowerAdapter.new(mod)
  f.renderer = { recall = 1 }
  local d = { cellX = 1, cellY = 1 }
  f:_tickRipple(d)
  eq(#ripples, 0, "ripple: a fresh npc is only noted")
  eq(f.rippleX .. "," .. f.rippleY, "1,1", "ripple: ...at its cell")
  d.hidden = true
  d.cellX = 2
  f:_tickRipple(d)
  eq(#ripples, 0, "ripple: a hidden follower (in a doorway) makes none")
  eq(f.rippleX, 2, "ripple: ...but its new cell is noted")
  d.hidden = false
  f:_tickRipple(d)
  eq(#ripples, 0, "ripple: shown again on the same cell: no ripple (it did not step)")
  f.renderer.recall = 0
  d.cellX = 3
  f:_tickRipple(d)
  eq(#ripples, 0, "ripple: recalled into the player: none")
  f.renderer.recall = 1
  d.cellX = 4
  f:_tickRipple(d)
  eq(ripples[1], "4,1", "ripple: out again, the next pond tile ripples")
  fakeEngine.ripplesAt = nil
  d.cellX = 5
  f:_tickRipple(d)
  eq(#ripples, 1, "ripple: no ripplesAt in the engine -> none (no error)")
  fakeEngine.ripplesAt, fakeEngine.startRipple = realAt, realStart
end

-- ------- the Poke Ball drop, driven through _tickRecall: started by a swap's `want`, played out
do
  local BallDrop = V.require("ball_drop")
  local Cfg = V.require("config")
  local pops = {}
  local realSe, realPixel = fakeEngine.playSeNamed, fakeEngine.playerPixel
  fakeEngine.playSeNamed = function(name) pops[#pops + 1] = name return true end
  fakeEngine.playerPixel = function() return 40, 48 end
  local f = FollowerAdapter.new(mod)
  local r = { recall = 1, recallPlaced = true }
  f.renderer = r
  local d = { cellX = 3, cellY = 3, moving = false }
  -- no swap scene: nothing drops
  f:_tickRecall(d, r)
  eq(f.ballRun, nil, "ball: no swap -> no ball")
  eq(r.recallX, 40, "ball: ...and a recall would slide to the player")
  -- a swap scene asks for it to go in
  f.swap, f.swapState = {}, { want = 0 }
  f:_tickRecall(d, r)
  check(f.ballRun ~= nil and f.ballRun.dir == "in", "ball: want 0 with the partner out -> a ball drops to take it in")
  check(f.ballState ~= nil, "ball: ...its state is up for collectActors")
  eq(r.recallX, nil, "ball: ...scaled where it stands (no slide to the player)")
  eq(r.recall, 1, "ball: the first tick of the fall: still out")
  local run = f.ballRun
  -- `want` flips back mid-run: the run plays out whole
  f.swapState.want = 1
  local len = BallDrop.length("in")
  for _ = 2, len do
    f:_tickRecall(d, r)
    check(f.ballRun == run, "ball: the run carries on")
  end
  eq(r.recall, 0, "ball: at its end the partner is inside")
  eq(#pops, 1, "ball: one pop sound")
  eq(pops[1], Cfg.BALL.se, "ball: ...the configured one")
  f:_tickRecall(d, r)
  eq(f.ballRun, nil, "ball: over -> the run is dropped")
  eq(f.ballState, nil, "ball: ...and nothing more is drawn")
  -- now in (recall 0) and the swap wants it out: an "out" run
  f:_tickRecall(d, r)
  check(f.ballRun ~= nil and f.ballRun.dir == "out", "ball: want 1 with the partner in -> a ball lets it out")
  for _ = 1, BallDrop.length("out") + 1 do f:_tickRecall(d, r) end
  eq(r.recall, 1, "ball: ...grown all the way out")
  eq(f.ballRun, nil, "ball: ...and the run is done")
  -- a new sprite (the art rebuilt) mid-run: that run is dropped, not played on the new one
  f.swapState.want = 0
  f:_tickRecall(d, r)
  check(f.ballRun ~= nil, "ball: another run started")
  local r2 = { recall = 1, recallPlaced = true }
  f.renderer = r2
  f.swapState.want = 1 -- (and nothing for the new one to do)
  f:_tickRecall(d, r2)
  eq(f.ballRun, nil, "ball: another renderer -> the old run is dropped")
  eq(f.ballState, nil, "ball: ...and its ball is gone")
  -- the Follower option off: no swap scene -> no ball, just the shrink into the player
  f.swapState.want = 0
  f.off = true
  f:_tickRecall(d, r2)
  eq(f.ballRun, nil, "ball: the Follower option off never drops a ball")
  check(r2.recall < 1 and r2.recallX == 40, "ball: ...it shrinks into the player instead")
  fakeEngine.playSeNamed, fakeEngine.playerPixel = realSe, realPixel
end

-- ------- its ability while it stands with you (lib/partner_flavour.lua)
do
  local Config = V.require("config")
  local real = { ab = fakeEngine.abilityName, cell = fakeEngine.playerCell, party = fakeEngine.partyMons,
    cry = fakeEngine.playCry, wid = fakeEngine.weatherId, sky = fakeEngine.skyAllowed, hour = fakeEngine.localHour,
    pix = fakeEngine.playerPixel, busy = fakeEngine.fieldBusy, clr = fakeEngine.clearStatus }
  local ability = "TRUANT"
  local mon = { species = 999, personality = 5 }
  fakeEngine.abilityName = function() return ability end
  fakeEngine.partyMons = function() return { mon } end
  local pc = { x = 4, y = 3, moving = false }
  fakeEngine.playerCell = function() return pc end
  fakeEngine.playerPixel = function() return 64, 48 end
  fakeEngine.fieldBusy = function() return false end
  optionStore.sprite_style = "pokemmo"
  npc = { sprite = nil, moving = false, cellX = 4, cellY = 4, px = 64, py = 64, facing = "down", elevation = 3 }
  local fl = FollowerAdapter.new(mod, { resolve = function() return mon, "follow" end })
  for _ = 1, Config.PARTNER_FLAVOUR.nap.after - 5 do fl:tick() end
  eq(fl.sceneNow, nil, "Truant partner: awake at first")
  for _ = 1, 10 do fl:tick() end
  check(fl.sceneNow and fl.sceneNow.zzz, "...nods off standing still")
  local actors = {}
  fl:collectActors(actors)
  local z = false
  for _, a in ipairs(actors) do if a.kind == "ow_zzz" then z = true end end
  check(z, "...with z's over its head")
  pc.moving = true
  fl:tick()
  eq(fl.sceneNow, nil, "...awake the moment the player moves on")
  eq(fl.renderer.act, nil, "...its act let go")
  pc.moving = false
  -- talking with it: no nap
  fl.interaction = { state = "menu" }
  for _ = 1, Config.PARTNER_FLAVOUR.nap.after + 10 do fl:tick() end
  eq(fl.sceneNow, nil, "talking with it: it stays awake")
  fl.interaction = nil
  -- Swift Swim in the rain: hops (act.dy) after its first wait; not in sunshine
  ability = "SWIFT_SWIM"
  mon.personality = 6 -- (another Pokemon: its ability is read again)
  fakeEngine.weatherId = function() return 3 end
  local hopped = false
  for _ = 1, Config.PARTNER_FLAVOUR.weather.first + 30 do
    fl:tick()
    if fl.renderer.act and (fl.renderer.act.dy or 0) < -1 then hopped = true end
  end
  check(hopped, "Swift Swim partner in the rain: a happy hop")
  fakeEngine.weatherId = function() return 2 end
  fakeEngine.skyAllowed = function() return false end
  fl._weatherAt = nil
  fl:tick()
  eq(fl.sceneNow, nil, "...indoors in sunshine (no rain): nothing")
  -- glad to be asked (cheer): its cry and a double hop where it stands, then still again
  do
    local said = {}
    fakeEngine.playCry = function(sp) said[#said + 1] = sp return true end
    eq(fl.renderer.species, 999, "its renderer knows who it draws")
    fl:cheer()
    eq(#said == 1 and said[1], 999, "cheer: its cry")
    local w, high, tops, last = Config.PARTNER_FLAVOUR.weather, 0, 0, 0
    for i = 1, w.hopTicks * w.hops do
      fl:tick()
      local dy = fl.renderer.act and fl.renderer.act.dy or 0
      high = math.min(high, dy)
      if last < -1 and dy > -1 then tops = tops + 1 end
      last = dy
      if (fl.sceneNow and ((fl.sceneNow.dy or 0) ~= 0)) then high = -99 end -- (it stays on its own tile's ground)
    end
    check(high < -3 and high >= -w.hopPx, "cheer: it hops (" .. high .. ")")
    eq(tops, w.hops - 1, "cheer: ...and once more")
    fl:tick()
    check(fl.renderer.act == nil and fl.sceneNow == nil and fl.cheerAge == nil, "cheer: ...then stands still")
  end
  -- Natural Cure: a step every tick; the cure on its step, its cry and "Feels better!"
  ability = "NATURAL_CURE"
  mon.personality = 7
  mon.status = "PSN"
  local cries = {}
  fakeEngine.playCry = function(sp) cries[#cries + 1] = sp return true end
  fakeEngine.clearStatus = function(m) local had = m.status ~= nil m.status = nil return had end
  fl.rng = function() return 0 end
  for i = 1, Config.PARTNER_FLAVOUR.cure.steps + 2 do
    npc.cellX = 4 + (i % 2)
    fl:tick()
  end
  eq(mon.status, nil, "Natural Cure partner: shakes off its poison as you walk")
  eq(#cries, 1, "...with its cry")
  eq(fl.notice and fl.notice.text, "Feels better!", "...and \"Feels better!\" over it")
  for k, v in pairs({ abilityName = real.ab, playerCell = real.cell, partyMons = real.party, playCry = real.cry,
      weatherId = real.wid, skyAllowed = real.sky, localHour = real.hour, playerPixel = real.pix,
      fieldBusy = real.busy, clearStatus = real.clr }) do fakeEngine[k] = v end
end

-- ------- a pipeline standing the partner up as a panel (Papermon): the panel moves back
do
  eq(FollowerAdapter.awayFacing(192, 288, 192, 272), "up", "partner south of the player: behind it is south (as facing up)")
  eq(FollowerAdapter.awayFacing(192, 256, 192, 272), "down", "...north: as facing down")
  eq(FollowerAdapter.awayFacing(176, 272, 192, 272), "right", "...west: as facing right")
  eq(FollowerAdapter.awayFacing(208, 270, 192, 272), "left", "...east (the longer axis wins)")
  eq(FollowerAdapter.awayFacing(192, 272, 192, 272), nil, "...on the player's own spot: no side")
  eq(FollowerAdapter.awayFacing(nil, 272, 192, 272), nil, "...unknown: none")

  local HdField = V.require("hd_field")
  local drawn
  local r = { pushX = 0, pushY = 10,
    draw = function(_, x, y, camX, camY) drawn = { x, y, camX, camY } end,
    drawSize = function(_, facing) return 40, 30, 0.8, facing end }
  local fake = { renderer = r }
  local a = { kind = "follower", i = -1, x = 192, y = 288, sortY = 288, elevation = 3, facing = "up",
    walkPhase = 0, renderer = r }
  eq(FollowerAdapter.panelActor(fake, a), nil, "no panels: the engine's own actor")
  HdField.cards = true
  HdField.notePanelAsk()
  local p = FollowerAdapter.panelActor(fake, a)
  check(p and p ~= a, "panels: a stand-in")
  eq(p and p.x, 192, "...x as the engine's")
  eq(p and p.y, 298, "...moved back by its push")
  eq(p and p.sortY, 298, "...sorted where it stands")
  local w, h, k = p.renderer:drawSize("up")
  check(w == 40 and h == 30 and k == 0.8, "...its draw box asked of the real renderer")
  p.renderer:draw(p.x, p.y, 1, 2, "up", 0, false)
  check(drawn and drawn[1] == 192 and drawn[2] == 288 and drawn[3] == 1 and drawn[4] == 2,
    "...drawn as if on its tile (the renderer adds the push itself: centred in the box)")
  r.act = { dx = 32, dy = -16 }
  p = FollowerAdapter.panelActor(fake, a)
  check(p and p.x == 224 and p.y == 282, "away on a job: the panel stands where it is, not on its tile")
  r.act = nil
  r.pushY = 0
  eq(FollowerAdapter.panelActor(fake, a), nil, "no push: the engine's own actor")
  r.pushY = 10
  eq(FollowerAdapter.panelActor(fake, { renderer = {}, x = 0, y = 0 }), nil, "another renderer's actor: left alone")
  HdField.cards = false
  HdField.resetPanels()
end

-- ------- another mod's battle left the partner hidden: it shows again, and only then
do
  local realNpc, realBattle = npc, fakeEngine.battleActive
  local fighting = false
  fakeEngine.battleActive = function() return fighting end
  local function fresh() return { cellX = 3, cellY = 3, px = 48, py = 48, facing = "down", moving = false } end
  local f = FollowerAdapter.new(mod)
  npc = fresh()
  f:tick()
  npc.hidden = true
  f:tick()
  eq(npc.hidden, true, "hidden with no battle: left alone")
  npc.hidden = nil
  f:tick()
  f:onBattleStarted()
  fighting, npc.hidden = true, true
  f:tick()
  eq(npc.hidden, true, "hidden for a battle's own picture: left alone while it runs")
  fighting = false
  f:tick()
  eq(npc.hidden, false, "the battle over: the partner shows again")
  npc.hidden = true
  f:tick()
  eq(npc.hidden, false, "...also when the battle's last picture hides it once more")
  for _ = 1, FollowerAdapter.AFTER_BATTLE_TICKS do f:tick() end
  npc.hidden = true
  f:tick()
  eq(npc.hidden, true, "hidden later on: left alone again")
  -- one that was hidden before the battle stays so
  npc = fresh()
  npc.hidden = true
  f:tick()
  f:onBattleStarted()
  f:tick()
  eq(npc.hidden, true, "hidden before the battle: stays hidden after it")
  npc, fakeEngine.battleActive = realNpc, realBattle
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("follower_adapter_unit_test: all passed")
