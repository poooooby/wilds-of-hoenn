-- Run: lua tests/actor_renderer_unit_test.lua
-- Covers the parts of ActorRenderer that don't need love.graphics: frame
-- index selection and sheet path resolution. draw() itself needs a real
-- love context and is exercised only in game (see MANUAL_TEST.md).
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
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

local ActorRenderer = V.require("actor_renderer")

local POSE_STAND, POSE_WALK_A, POSE_WALK_B = ActorRenderer.POSE_STAND, ActorRenderer.POSE_WALK_A, ActorRenderer.POSE_WALK_B
local POSE_RUN_BASE, POSE_RUN_A, POSE_RUN_B = ActorRenderer.POSE_RUN_BASE, ActorRenderer.POSE_RUN_A, ActorRenderer.POSE_RUN_B
-- Kanto's 6-frame Poke Followers / GSC layout is gone: any frame count other
-- than 18 reads the 18-frame table, never a stale 6-frame one.
eq(ActorRenderer.frameIndexFor("down", POSE_WALK_B, 6), 4, "a leftover 6-frame count reads the 18-frame table (walkB = 4, not the old collapsed 3)")
eq(ActorRenderer.frameIndexFor("down", "not-a-real-pose", 18), 0, "an unrecognized pose falls back to stand")

-- ------- frame index, 18 frames (the only layout): the full walk-A/
-- walk-B/run-base/run-A/run-B layout from tools/generate_true_size_18frame.py.
eq(ActorRenderer.frameIndexFor("down", POSE_STAND, 18), 0, "18-frame stand down = 0")
eq(ActorRenderer.frameIndexFor("up", POSE_STAND, 18), 1, "18-frame stand up = 1")
eq(ActorRenderer.frameIndexFor("left", POSE_STAND, 18), 2, "18-frame stand left = 2")
eq(ActorRenderer.frameIndexFor("right", POSE_STAND, 18), 2, "18-frame stand right mirrors left = 2")
eq(ActorRenderer.frameIndexFor("down", POSE_WALK_A, 18), 3, "18-frame walkA down = 3")
eq(ActorRenderer.frameIndexFor("down", POSE_WALK_B, 18), 4, "18-frame walkB down = 4")
eq(ActorRenderer.frameIndexFor("up", POSE_WALK_A, 18), 5, "18-frame walkA up = 5")
eq(ActorRenderer.frameIndexFor("up", POSE_WALK_B, 18), 6, "18-frame walkB up = 6")
eq(ActorRenderer.frameIndexFor("left", POSE_WALK_A, 18), 7, "18-frame walkA left = 7")
eq(ActorRenderer.frameIndexFor("left", POSE_WALK_B, 18), 8, "18-frame walkB left = 8")
eq(ActorRenderer.frameIndexFor("down", POSE_RUN_BASE, 18), 9, "18-frame runBase down = 9")
eq(ActorRenderer.frameIndexFor("down", POSE_RUN_A, 18), 10, "18-frame runA down = 10")
eq(ActorRenderer.frameIndexFor("down", POSE_RUN_B, 18), 11, "18-frame runB down = 11")
eq(ActorRenderer.frameIndexFor("up", POSE_RUN_BASE, 18), 12, "18-frame runBase up = 12")
eq(ActorRenderer.frameIndexFor("left", POSE_RUN_BASE, 18), 15, "18-frame runBase left = 15")
eq(ActorRenderer.frameIndexFor("right", POSE_RUN_A, 18), 16, "18-frame right mirrors left for runA = 16")
eq(ActorRenderer.frameIndexFor(nil, POSE_STAND, 18), 0, "18-frame: unknown facing falls back to down")

eq(ActorRenderer.frameCountFor("followers"), 18, "a stale 'followers' style still gets the 18-frame layout")
eq(ActorRenderer.frameCountFor("pokemmo"), 18, "frameCountFor pokemmo = 18")

-- ------- construction + imagePath delegates to SpriteSource
local mod = {
  read = function(_, rel)
    local f = io.open(rel, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
  end,
}
local r = ActorRenderer.new(mod, 1, false)
eq(r.dex, 1, "stores dex")
eq(r.shiny, false, "stores shiny")
eq(r.silhouette, false, "silhouette defaults off")
local path = r:imagePath()
check(path ~= nil and path:find("true_size18/hgss/001-normal", 1, true) ~= nil,
  "imagePath resolves the real dex 1 normal sheet")

local rShiny = ActorRenderer.new(mod, 1, true)
local pathShiny = rShiny:imagePath()
check(pathShiny ~= nil and pathShiny:find("true_size18/hgss/001-shiny", 1, true) ~= nil,
  "imagePath resolves the real dex 1 shiny sheet")

-- ------- HGSS / PokeMMO ("pokemmo") style resolves a completely
-- different, real, on-disk sheet when passed through
local SpriteSource = V.require("sprite_source")
local rPokemmo = ActorRenderer.new(mod, 1, false, SpriteSource.STYLE_POKEMMO)
eq(rPokemmo.style, SpriteSource.STYLE_POKEMMO, "stores the requested style")
eq(rPokemmo.frameCount, 18, "pokemmo style renderer uses the 18-frame layout")
local pokemmoPath = rPokemmo:imagePath()
check(pokemmoPath ~= nil and pokemmoPath:find("true_size18/hgss", 1, true) ~= nil,
  "imagePath honours the pokemmo style")

local rDefaultStyle = ActorRenderer.new(mod, 1, false)
eq(rDefaultStyle.style, SpriteSource.STYLE_POKEMMO, "style defaults to HGSS / PokeMMO when omitted")
eq(rDefaultStyle.frameCount, 18, "the default renderer uses the 18-frame layout")

-- ------- anchorOffset: Gen 3's own native OW sprite anchor -- centered
-- horizontally in a 16px cell, feet flush with the cell's bottom edge.
-- A plain 16x16 frame is a no-op (fills the cell exactly).
local ax16, ay16 = ActorRenderer.anchorOffset(16, 16)
eq(ax16, 0, "a 16x16 frame has no horizontal anchor offset")
eq(ay16, 0, "a 16x16 frame has no vertical anchor offset")

-- A bigger HGSS-style frame (e.g. Snorlax-ish) is centered horizontally
-- and extends UPWARD from the cell's bottom (negative y offset), never
-- squashed or drawn hanging below its feet.
local ax32, ay32 = ActorRenderer.anchorOffset(32, 32)
eq(ax32, -8, "a 32-wide frame is centered 8px left of the cell")
eq(ay32, -16, "a 32-tall frame extends 16px above the cell, feet at the bottom")

-- A non-square frame (real HGSS sheets aren't always square, e.g. dex 252
-- is 25 wide x 28 tall per frame) anchors each axis independently.
local axRect, ayRect = ActorRenderer.anchorOffset(24, 18)
eq(axRect, -4, "non-square frame: horizontal anchor still centers")
eq(ayRect, -2, "non-square frame: vertical anchor still flushes feet to the bottom")

-- ------- drawOffset: the exact love.graphics.draw(image, quad, drawX,
-- drawY, 0, flipX, 1) arguments. A regression test for a real bug: the
-- mirrored (facing="right") drawX used to be `frameW - anchorX`, which
-- only matches the correct `anchorX + frameW` when frameW == CELL (16) --
-- true for every Poke Followers/GSC frame, so it went unnoticed until a
-- non-16-wide HGSS/PokeMMO frame made it snap on every left<->right turn.
--
-- A 16x16 (GSC) frame: mirroring changes nothing visible, by construction.
local dxL16, dyL16, flipL16 = ActorRenderer.drawOffset("left", 16, 16)
local dxR16, dyR16, flipR16 = ActorRenderer.drawOffset("right", 16, 16)
eq(dxL16, 0, "16x16 left drawX")
eq(dxR16, 16, "16x16 right drawX (still correct even though the old buggy formula agreed here)")
eq(dyL16, dyR16, "16x16: drawY identical regardless of facing")
eq(flipL16, 1, "left is never mirrored")
eq(flipR16, -1, "right is always mirrored")

-- A non-square, non-16-wide HGSS-style frame (dex 252 is 25x28): this is
-- exactly the shape that exposed the bug. The footprint center -- drawX
-- (or drawX - frameW for the mirrored span) -- must land on the SAME
-- point for both facings, or turning around in place visibly shifts the
-- sprite sideways (the reported "snapping").
local frameW, frameH = 25, 28
local dxL, dyL, flipL = ActorRenderer.drawOffset("left", frameW, frameH)
local dxR, dyR, flipR = ActorRenderer.drawOffset("right", frameW, frameH)
eq(flipL, 1, "non-square left is never mirrored")
eq(flipR, -1, "non-square right is always mirrored")
eq(dyL, dyR, "non-square: drawY identical regardless of facing (mirroring is horizontal only)")
local leftCenter = dxL + frameW / 2
local rightCenter = dxR - frameW / 2 -- mirrored span runs [drawX-frameW, drawX]
eq(leftCenter, rightCenter,
  "non-square: left and right footprints share the same horizontal center (no sideways snap)")
eq(leftCenter, 16 / 2, "that shared center is the tile's own center (CELL / 2)")

-- down/up are never mirrored and never go through the facing=="right" branch.
local dxDown, _, flipDown = ActorRenderer.drawOffset("down", frameW, frameH)
eq(flipDown, 1, "down is never mirrored")
eq(dxDown, ActorRenderer.anchorOffset(frameW, frameH), "down drawX is the plain anchor offset")

-- ------- behindOffset: pushes a draw position AWAY from the facing
-- direction (toward where the entity came from) -- the large-follower
-- "spacing out" mechanism (lib/follower_adapter.lua).
eq(select(2, ActorRenderer.behindOffset("down", 0)), 0, "zero pushback is always a no-op (dy)")
eq(select(1, ActorRenderer.behindOffset("down", 0)), 0, "zero pushback is always a no-op (dx)")
eq(select(1, ActorRenderer.behindOffset(nil, 10)), 0, "nil pushback amount: no-op (dx)")
local dxD, dyD = ActorRenderer.behindOffset("down", 10)
eq(dxD, 0, "facing down: push is purely vertical (dx)")
eq(dyD, -10, "facing down: pushes UP the screen (away from where 'down' walks toward)")
local dxU, dyU = ActorRenderer.behindOffset("up", 10)
eq(dxU, 0, "facing up: push is purely vertical (dx)")
eq(dyU, 10, "facing up: pushes DOWN the screen (away from where 'up' walks toward)")
local dxL2, dyL2 = ActorRenderer.behindOffset("left", 10)
eq(dxL2, 10, "facing left: pushes RIGHT (away from where 'left' walks toward)")
eq(dyL2, 0, "facing left: push is purely horizontal (dy)")
local dxR2, dyR2 = ActorRenderer.behindOffset("right", 10)
eq(dxR2, -10, "facing right: pushes LEFT (away from where 'right' walks toward)")
eq(dyR2, 0, "facing right: push is purely horizontal (dy)")

-- ------- frameWidth: the whole loaded image's width (frames stack
-- vertically), via a fake mod.assets.image so this needs no real love
-- context -- draw()'s own image-loading fallback chain tries
-- mod.assets.image FIRST.
local fakeImageMod = {
  assets = {
    image = function(_, _path) return { getDimensions = function() return 48, 864 end } end,
  },
}
local rWide = ActorRenderer.new(fakeImageMod, 1, false, SpriteSource.STYLE_POKEMMO)
eq(rWide:frameWidth(), 48, "frameWidth reads the loaded image's own width")

local rNoArt = ActorRenderer.new({}, 999999, false, SpriteSource.STYLE_POKEMMO)
eq(rNoArt:frameWidth(), nil, "frameWidth is nil when no art resolves for this dex")

-- ------- idleFlapPose: walkA, stand, walkB, stand, each held N ticks
eq(ActorRenderer.idleFlapPose(0, 20), "walkA", "idle flap starts on walkA")
eq(ActorRenderer.idleFlapPose(19, 20), "walkA", "idle flap holds a pose for the full tick count")
eq(ActorRenderer.idleFlapPose(20, 20), "stand", "then stands")
eq(ActorRenderer.idleFlapPose(40, 20), "walkB", "then walkB")
eq(ActorRenderer.idleFlapPose(60, 20), "stand", "then stands again")
eq(ActorRenderer.idleFlapPose(80, 20), "walkA", "and wraps")
eq(ActorRenderer.idleFlapPose(nil, 20), "walkA", "nil clock is safe")

-- ------- approach: eased, never overshoots
eq(ActorRenderer.approach(nil, 7, 2), 7, "approach from nothing snaps to target")
eq(ActorRenderer.approach(0, 10, 2), 2, "approach steps toward a far target")
eq(ActorRenderer.approach(0, -10, 2), -2, "approach steps negatively")
eq(ActorRenderer.approach(9, 10, 2), 10, "approach never overshoots")

-- ------- largePushback defaults to 0 (no visual change) until a caller
-- (lib/follower_adapter.lua) sets it.
eq(rDefaultStyle.largePushback, 0, "largePushback defaults to 0")

-- ------- a follower action scene: its facing and offset reach the draw call
do
  local drawn = {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy, qw, qh) return { getViewport = function() return qx, qy, qw, qh end, qy = qy } end,
    draw = function(_img, quad, dx, dy, _r, sx) drawn[#drawn + 1] = { quad = quad, x = dx, y = dy, sx = sx } end,
    setColor = function() end,
  } }
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 18, 18 * 18 end } end } }
  local ar = ActorRenderer.new(fakeMod, 4321, false, "pokemmo", "land")
  ar.pushX, ar.pushY = 0, 0
  ar.imagePath = function() return "actor_renderer_test_sheet.png" end -- hermetic: no art needed
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  local base = drawn[#drawn]
  check(base ~= nil, "a normal draw reaches love.graphics.draw")
  ar.act = { dx = 16, dy = -8, facing = "up" }
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  local moved = drawn[#drawn]
  check(moved.quad.qy ~= base.quad.qy, "an action's facing replaces the engine's (a different frame row)")
  eq(moved.x, base.x + 16, "an action's x offset moves the sprite")
  eq(moved.y, base.y - 8, "an action's y offset moves the sprite")
  ar.act = nil
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  eq(drawn[#drawn].x, base.x, "clearing the action restores the normal draw")
  love = savedLove
end

-- ------- a Battler out of strength shrinks into the player; a defeated mon sinks
do
  local drawn = {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy, qw, qh) return { getViewport = function() return qx, qy, qw, qh end, qy = qy } end,
    draw = function(_img, _q, dx, dy, _r, sx, sy, ox, oy) drawn[#drawn + 1] = { x = dx, y = dy, sx = sx, sy = sy, ox = ox, oy = oy, color = drawn.cur } end,
    setColor = function(...) drawn.cur = { ... } end,
  } }
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 18, 18 * 18 end } end } }
  local ar = ActorRenderer.new(fakeMod, 4321, false, "pokemmo", "land")
  ar.pushX, ar.pushY = 0, 0
  ar.imagePath = function() return "actor_renderer_test_sheet.png" end
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  local base = drawn[#drawn]
  eq(base.sx, 1, "a normal draw is unscaled")

  ar.act = { sink = 0.5 }
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  local sunk = drawn[#drawn]
  eq(sunk.sy, 0.5, "sinking squashes the height")
  eq(sunk.sx, 1, "...not the width")
  eq(sunk.y, base.y + 18, "...about the feet (bottom of the frame stays put)")

  ar.act = nil
  ar.recall = 0.5
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  local half = drawn[#drawn]
  check(half.sx < 1 and half.sx > 0, "a half-recalled Pokemon is smaller")
  check(drawn[#drawn].color and drawn[#drawn].color[2] < 1, "...and flushed red")
  local n = #drawn
  ar.recall = 0
  ar:draw(100, 50, 0, 0, "down", POSE_STAND, false)
  eq(#drawn, n, "fully recalled draws nothing")

  ar.recall = nil
  ar:draw(100, 50, 0, 0, "right", POSE_STAND, false)
  local right = drawn[#drawn]
  eq(right.sx, -1, "facing right still mirrors")
  eq(ActorRenderer.new(fakeMod, 1, false, "pokemmo", "land").frameHeight == nil, false, "frameHeight exists")
  eq(ar:frameHeight(), 18, "frameHeight is the frame's height")
  love = savedLove
end

-- ------- SuperVoxel69's card hook: a plain frame goes over as a card, at the flat draw's spot
do
  local drawn, got = {}, {}
  local savedLove = love
  love = { graphics = {
    newQuad = function(qx, qy, qw, qh) return { getViewport = function() return qx, qy, qw, qh end, qy = qy } end,
    draw = function(_img, _q, dx, dy, _r, sx, sy) drawn[#drawn + 1] = { x = dx, y = dy, sx = sx, sy = sy } end,
    setColor = function() end,
  } }
  local Hd = V.require("hd_field")
  local VC = V.require("voxel_cards")
  local fakeMod = { assets = { image = function() return { getDimensions = function() return 18, 18 * 18 end } end } }
  local ar = ActorRenderer.new(fakeMod, 4321, false, "pokemmo", "land")
  ar.pushX, ar.pushY = 0, 0
  ar.imagePath = function() return "actor_renderer_test_sheet.png" end
  Hd.cards = true
  local function flat(facing, act)
    ar.act = act
    Hd.cardHook = false
    ar:draw(100, 50, 20, 10, facing, POSE_STAND, false)
    return drawn[#drawn]
  end
  local function asCard(facing, act)
    ar.act = act
    Hd.cardHook = true
    VC.api = { capturing = function() return true end, card = function(s)
      got[#got + 1] = { x = s.x, y = s.y, ox = s.ox, oy = s.oy, scale = s.scale, flip = s.flip }
      return true
    end }
    ar._svCard = VC.stamp
    local n = #drawn
    ar:draw(100, 50, 20, 10, facing, POSE_STAND, false)
    local card = got[#got]
    got[#got] = nil
    Hd.cardHook, VC.api = false, nil
    return card, #drawn - n
  end
  local f = flat("down")
  local c, draws = asCard("down")
  check(c ~= nil and draws == 0, "card hook: a plain frame is handed over, nothing drawn")
  eq(c.x, 108, "...its feet: the actor's x + 8")
  eq(c.y, 66, "...and y + 16")
  check(c.scale == 1 and c.flip == false, "...at its size, not mirrored")
  -- frame point (ox, oy) on the feet = where the flat draw put that pixel
  eq(f.x + c.ox, 108 - 20, "...the frame point under its feet is the flat draw's (x)")
  eq(f.y + c.oy, 66 - 10, "...(y)")
  f = flat("right", { dy = -6 })
  c = asCard("right", { dy = -6 })
  check(c.flip == true, "facing right: mirrored")
  eq(f.x - c.ox, 108 - 20, "mirrored: the same pixel on the feet as the flat draw")
  eq(f.y + c.oy, 66 - 10, "...lifted by a hop like the flat draw")
  ar._sigKey, ar._sigSpec = ar.dex, { fx = { { kind = "spark" } } }
  c, draws = asCard("down")
  check(c ~= nil and draws == 0, "a species with signature particles goes over as a card too (no particles in SV69)")
  ar._sigKey, ar._sigSpec = nil, nil
  c, draws = asCard("down", { sink = 0.5 })
  check(c == nil and draws == 1, "squashed (sinking): drawn the usual way, captured")
  ar.recall = 0.5
  c, draws = asCard("down")
  check(c == nil and draws == 1, "shrinking into the player: drawn the usual way")
  ar.recall = nil
  ar.act = nil
  Hd.cards = false
  love = savedLove
end

-- ------- visualWidth: the width a sprite is DRAWN at (spacing a follower goes by this)
do
  local Hd = V.require("hd_field")
  local SS = V.require("HGSS_scale")
  local libMod = { find = function(_, id)
    if id == "gen3-hd-sprites" then return { exports = { tag = function() end, isActive = function() return true end } } end
  end }
  local r = setmetatable({ mod = libMod }, ActorRenderer)
  r.imagePath = function() return "assets/wilds_generated/true_size18/hgss/006-normal.png" end
  r.frameWidth = function() return 40 end
  Hd.setSpeciesSizes(true)
  check(math.abs(r:visualWidth() - 40 * SS[6]) < 1e-9, "visualWidth = the sheet's width x its species size")
  Hd.setSpeciesSizes(false)
  eq(r:visualWidth(), 40, "...the sheet's own width with Species Sizes off")
  Hd.setSpeciesSizes(true)
  r.mod = { find = function() return nil end }
  eq(r:visualWidth(), 40, "...and the sheet's own width without gen3-hd-sprites")
  r.imagePath = function() return nil end
  r.frameWidth = function() return nil end
  eq(r:visualWidth(), nil, "...nil with no art installed")
end

-- ------- alphaOf: the opacity a renderer draws at (a follower fading out of a doorway)
eq(ActorRenderer.alphaOf({}), 1, "no alpha: fully opaque")
eq(ActorRenderer.alphaOf({ alpha = 0.5 }), 0.5, "an alpha is used")
eq(ActorRenderer.alphaOf({ alpha = 2 }), 1, "...clamped to 1")
eq(ActorRenderer.alphaOf({ alpha = -1 }), 0, "...and to 0")
eq(ActorRenderer.alphaOf(nil), 1, "no renderer: opaque")

-- ------- swimmers sit lower in the water (same look as PMDCollab's)
do
  local Cfg = V.require("config")
  eq(ActorRenderer.swimDropFor("assets/wilds_generated/true_size18/swimming/007-normal.png"), Cfg.SWIM_DROP,
    "a swimming sheet is drawn SWIM_DROP px lower")
  eq(Cfg.SWIM_DROP, 4, "...4 px")
  eq(ActorRenderer.swimDropFor("assets/wilds_generated/true_size18/levitates/041-normal.png"), 0, "levitating art keeps its place")
  eq(ActorRenderer.swimDropFor("assets/wilds_generated/true_size18/hgss/007-normal.png"), 0, "land art too")
  eq(ActorRenderer.swimDropFor(nil), 0, "no path: no drop")
end

-- ------- feet on the ground: an HGSS land sheet's empty rows under the feet are measured
-- (artBottomPadOf, needs the image's pixels); the water packs keep their fixed pad
check(ActorRenderer.isLandSheet("assets/wilds_generated/true_size18/hgss/077-normal.png"), "the HGSS land pack is a land sheet")
check(not ActorRenderer.isLandSheet("assets/wilds_generated/true_size18/swimming/131-normal.png"), "...the swimming pack is not")
check(not ActorRenderer.isLandSheet("assets/pmd/walk/077-normal.png"), "...nor PMDCollab art")
local swimPath = "assets/wilds_generated/true_size18/swimming/131-normal.png"
check(ActorRenderer.feetPadFor(nil, swimPath, 18) == SpriteSource.bottomPadFor(swimPath) and SpriteSource.bottomPadFor(swimPath) > 0,
  "a swimming sheet keeps its fixed waterline pad")
check(ActorRenderer.feetPadFor(nil, "nowhere/true_size18/hgss/999-normal.png", 18) == 0,
  "a land sheet whose pixels cannot be read: no pad (drawn as before)")

-- ------- follower spacing by the art it shows each way (not the frame)
do
  -- a 4 px wide, 18-frame sheet of 4 px frames: facing down = 2 px wide x 3 tall,
  -- up = 4 x 1, left = 1 x 2; every other pixel transparent
  local W, FH, N = 4, 4, 18
  local px = {}
  for i = 1, W * FH * N do px[i] = "\0\0\0\0" end
  local function set(frame, x, y) px[(frame * FH + y) * W + x + 1] = "\255\255\255\255" end
  set(0, 1, 1) set(0, 2, 3)          -- down stand: x 1..2, y 1..3
  set(3, 1, 2)                       -- down walk A: inside that box
  set(1, 0, 3) set(1, 3, 3)          -- up stand: x 0..3, one row
  set(2, 2, 2) set(7, 2, 3)          -- left stand + walk A: x 2, y 2..3
  local boxes = ActorRenderer.artBoxesFrom(table.concat(px), W, FH * N, N)
  check(boxes.down.w == 2 and boxes.down.h == 3, "facing down: the union of its frames' art (2 x 3)")
  check(boxes.up.w == 4 and boxes.up.h == 1, "facing up: its own art (4 x 1)")
  check(boxes.left.w == 1 and boxes.left.h == 2, "facing left: stand and walk together (1 x 2)")
  eq(boxes.left.front, 0, "...its art 2 px in from the left edge of a 4 px frame: no reach ahead of the centre")
  eq(boxes.up.front, 2, "an art from edge to edge reaches half the frame")
  eq(boxes.left.standFront, 0, "...its stand frame alone: the same")
  set(8, 0, 2) -- walk B lunges forward, to x 0
  local lunge = ActorRenderer.artBoxesFrom(table.concat(px), W, FH * N, N)
  eq(lunge.left.front, 2, "a walk frame lunging ahead: the reach over every frame grows")
  eq(lunge.left.standFront, 0, "...but at rest (stand frame) it does not")
  check(boxes.right == boxes.left, "right is left mirrored")

  local cfg = { down = 0, upOverlap = 10, side = 0 }
  eq(ActorRenderer.followerPush("down", 57, 57, nil, cfg), 0, "walking down (trailing above): no room needed, however big")
  eq(ActorRenderer.followerPush("up", 57, 57, nil, cfg), 31, "walking up: a 57 px tall one is kept back until its top is 10 px above the player's feet")
  eq(ActorRenderer.followerPush("up", 18, 18, nil, cfg), 0, "...a small one stays one tile behind")
  eq(ActorRenderer.followerPush("left", 48, 30, nil, cfg), 16, "sideways, centred art: its overhang past the tile")
  eq(ActorRenderer.followerPush("left", 48, 30, 30, cfg), 22, "...a head reaching 30 px ahead: kept back by that")
  eq(ActorRenderer.followerPush("left", 48, 30, 10, cfg), 2, "...a short front (the bulk behind it): barely")
  eq(ActorRenderer.followerPush("right", 14, 30, nil, cfg), 0, "...none for one that fits the tile")
  local real = V.require("config").HGSS_FOLLOWER
  check(real and real.down == 0 and real.upOverlap == 10, "the shipped spacing: 0 down, up to 10 px over the player's legs")

  -- standing up as a panel (Papermon): up / down kept back by its height at the panel's scale
  local pcfg = { depth = 1.5, max = 32 }
  eq(ActorRenderer.panelPush("up", 20, 27, nil, 0.84, pcfg), (27 * 0.84 - 16) * 1.5, "panel, walking up: by its height there")
  eq(ActorRenderer.panelPush("down", 20, 27, nil, 0.84, pcfg), (27 * 0.84 - 16) * 1.5, "...walking down the same (behind it, its head over the player)")
  eq(ActorRenderer.panelPush("up", 20, 14, nil, 1, pcfg), 0, "...a small one stays one tile behind")
  eq(ActorRenderer.panelPush("down", 60, 90, nil, 1.2, pcfg), 32, "...a giant one at most `max`")
  eq(ActorRenderer.panelPush("left", 48, 30, 30, 2, pcfg), ActorRenderer.followerPush("left", 48, 30, 30),
    "...sideways the flat rule")
end

-- ------- the per-frame loading budget (drawImage): new sheets stop once a frame spent it
do
  local win = { at = -math.huge, spent = 0 }
  check(ActorRenderer.loadAllowed(win, 10.000, 0.004, 0.014), "the first sheet of a frame always loads")
  win.spent = 0.009 -- it took 9 ms
  check(not ActorRenderer.loadAllowed(win, 10.009, 0.004, 0.014), "...the next one in that frame waits")
  check(not ActorRenderer.loadAllowed(win, 10.013, 0.004, 0.014), "...still the same frame")
  check(ActorRenderer.loadAllowed(win, 10.025, 0.004, 0.014), "...and loads in the next frame")
  eq(win.spent, 0, "...a new window starts with nothing spent")
  win.spent = 0.001
  check(ActorRenderer.loadAllowed(win, 10.026, 0.004, 0.014), "small sheets keep loading while the budget lasts")
  eq(ActorRenderer.drawImage({}, "assets/pmd/walk/999-normal.png"), nil, "no love context: nothing to draw, no error")
end

-- ------- one atlas shard decode a frame (a release ZIP: every sheet from the atlas)
do
  local SpriteAtlas = V.require("sprite_atlas")
  local saved = {}
  for _, k in ipairs({ "only", "has", "needsDecode", "decodeCount", "image", "sheetData" }) do saved[k] = SpriteAtlas[k] end
  local shardOf = { A = 1, A2 = 1, B = 2, C = 3 }
  local decodedShard, count = {}, 0
  local function decode(rel)
    local s = shardOf[rel:match("/(%w+)%-normal")]
    if not decodedShard[s] then decodedShard[s] = true count = count + 1 end
    return { getDimensions = function() return 16, 16 end, getString = function() return "" end }
  end
  SpriteAtlas.only = function() return true end
  SpriteAtlas.has = function() return true end
  SpriteAtlas.decodeCount = function() return count end
  SpriteAtlas.needsDecode = function(rel) return not decodedShard[shardOf[rel:match("/(%w+)%-normal")]] end
  SpriteAtlas.image = function(_, rel) return decode(rel) end
  SpriteAtlas.sheetData = function(_, rel) return decode(rel) end
  local now = 50
  local savedLove = love
  love = { timer = { getTime = function() return now end },
    image = { newImageData = function() error("no per-file sheets") end } }
  local mod = {}
  local function path(n) return "assets/pmd/walk/" .. n .. "-normal.png" end

  ActorRenderer.newFrame()
  check(ActorRenderer.drawImage(mod, path("A")) ~= nil, "a frame's first new shard decodes")
  eq(ActorRenderer.drawImage(mod, path("B")), nil, "...a second shard decode in that frame waits")
  check(ActorRenderer.drawImage(mod, path("A2")) ~= nil, "...a sheet of the shard already decoded still loads")
  local data, later = ActorRenderer.sheetData(mod, path("C"))
  check(data == nil and later == "later", "...and so does a measurement that would decode: nil, \"later\"")
  check(ActorRenderer.sheetData(mod, path("A")) ~= nil, "...a measurement of a decoded shard's sheet reads at once")
  now = now + 0.001
  ActorRenderer.newFrame()
  check(not ActorRenderer.lastFrameQuiet(), "a frame that decoded (and put loads off) was not quiet")
  check(ActorRenderer.drawImage(mod, path("B")) ~= nil, "the next frame: the waiting sheet loads")
  ActorRenderer.newFrame()
  ActorRenderer.newFrame()
  check(ActorRenderer.lastFrameQuiet(), "a frame that loaded nothing new was quiet")
  check(ActorRenderer.prefetchImage(mod, path("C")) ~= nil, "loading ahead: the frame's one decode")
  local img, why = ActorRenderer.prefetchImage(mod, path("C"))
  check(img ~= nil, "...(cached now)")
  shardOf.D = 4
  img, why = ActorRenderer.prefetchImage(mod, path("D"))
  check(img == nil and why == "later", "loading ahead never takes a second decode: nil, \"later\"")
  ActorRenderer.newFrame()
  check(not ActorRenderer.lastFrameQuiet(), "a frame that decoded ahead was not quiet either")
  ActorRenderer.newFrame()
  check(ActorRenderer.lastFrameQuiet(), "...but a load AHEAD put off does not count as a draw waiting")

  for k, f in pairs(saved) do SpriteAtlas[k] = f end
  love = savedLove
end

-- ------- the sheet cache owns what it loaded: kept across garbage collections, the least
-- recently used let go past MAX_IMAGES, never a sheet asked for this frame
do
  local loads = 0
  local m = { assets = { image = function() loads = loads + 1 return { getDimensions = function() return 18, 18 * 18 end } end } }
  local realMax = ActorRenderer.MAX_IMAGES
  ActorRenderer.forgetImages(function() return true end) -- (the earlier tests' sheets)
  eq(ActorRenderer.imageCount(), 0, "forgetImages empties the count too")
  ActorRenderer.MAX_IMAGES = 2
  ActorRenderer.newFrame()
  ActorRenderer.loadImage(m, "lru/a.png")
  ActorRenderer.newFrame()
  ActorRenderer.loadImage(m, "lru/b.png")
  collectgarbage("collect")
  ActorRenderer.newFrame() -- (a later frame than b's, so the two never tie)
  ActorRenderer.loadImage(m, "lru/a.png")
  eq(loads, 2, "loaded sheets survive a garbage collection (no reload)")
  ActorRenderer.newFrame()
  ActorRenderer.loadImage(m, "lru/c.png") -- one over the cap: b is the least recently used
  check(ActorRenderer.cachedImage("lru/a.png") ~= nil, "...the one used again is kept")
  check(ActorRenderer.cachedImage("lru/b.png") == nil, "...the least recently used one is let go")
  ActorRenderer.loadImage(m, "lru/d.png")
  ActorRenderer.loadImage(m, "lru/e.png")
  check(ActorRenderer.cachedImage("lru/c.png") and ActorRenderer.cachedImage("lru/d.png")
    and ActorRenderer.cachedImage("lru/e.png"), "...but never one asked for this frame")
  ActorRenderer.forgetImages(function(p) return p:sub(1, 4) == "lru/" end)
  ActorRenderer.MAX_IMAGES = realMax
end

-- drawSize: the art box a 3D pipeline (Papermon) captures it into, as VoxelCards.sizeOf
do
  local fake = setmetatable({ visualWidth = function() return 64 end, headLift = function() return 60 end },
    { __index = ActorRenderer })
  local w, h, k = fake:drawSize("up")
  check(w == 64 and h == 60, "drawSize: drawn width and tallest pose (" .. tostring(w) .. ", " .. tostring(h) .. ")")
  eq(k, 1, "drawSize: panel scale 1 without the HD library (Species Sizes off)")
  local unread = setmetatable({ visualWidth = function() return 64 end, headLift = function() return nil end },
    { __index = ActorRenderer })
  check(unread:drawSize("up") == nil, "drawSize: nil while the art is unread")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("actor_renderer_unit_test: all passed")
