-- Run: lua tests/grass_cover_unit_test.lua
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

local fakeSheet = { image = "fake_image", quadsFront = { [4] = "fake_quad" } }
fakeEngine.isGrass = function(_cx, _cy) return true end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
fakeEngine.grassSheet = function() return fakeSheet end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

local GrassCover = V.require("grass_cover")

-- ------- a grass cell with feet in the right band appends an overlay actor
local actors = {}
GrassCover.append(actors, 2, 3, 3 * 16, 3, 7) -- py exactly at the cell's own row -> feet mid-band
eq(#actors, 1, "a grass cell with feet in band appends exactly one overlay")
eq(actors[1].kind, "field_effect_wild_grass", "overlay actor has the expected kind")
eq(actors[1].i, 90007, "overlay actor's draw-order id incorporates idBase")
eq(actors[1].elevation, 3, "overlay actor carries the given elevation")

-- ------- not grass -> no overlay
fakeEngine.isGrass = function(_cx, _cy) return false end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
local actorsNoGrass = {}
GrassCover.append(actorsNoGrass, 2, 3, 3 * 16, 3, 1)
eq(#actorsNoGrass, 0, "a non-grass cell appends nothing")
fakeEngine.isGrass = function(_cx, _cy) return true end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

-- ------- feet outside the vertical band (mid-step, between cells) -> no overlay
local actorsOutOfBand = {}
GrassCover.append(actorsOutOfBand, 2, 3, 3 * 16 - 10, 3, 1) -- feet well above the band
eq(#actorsOutOfBand, 0, "feet outside the tuft's draw band append nothing")

-- ------- no sheet loaded yet (no map, or missing ROM extract) -> no overlay
fakeEngine.grassSheet = function() return nil end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
local actorsNoSheet = {}
GrassCover.append(actorsNoSheet, 2, 3, 3 * 16, 3, 1)
eq(#actorsNoSheet, 0, "no loaded sheet appends nothing, never throws")
fakeEngine.grassSheet = function() return fakeSheet end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

-- ------- a sheet missing the static frame specifically -> no overlay
fakeEngine.grassSheet = function() return { image = "fake_image", quadsFront = {} } end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)
local actorsNoFrame = {}
GrassCover.append(actorsNoFrame, 2, 3, 3 * 16, 3, 1)
eq(#actorsNoFrame, 0, "a sheet missing the static frame 4 appends nothing")
fakeEngine.grassSheet = function() return fakeSheet end
V.require("grass_cover").reset() -- (new grass: forget the old tiles)

-- ------- garbage coordinates never throw
local actorsGarbage = {}
GrassCover.append(actorsGarbage, nil, nil, nil, 3, 1)
eq(#actorsGarbage, 0, "nil coordinates append nothing, never throw")

-- ------- per frame: the same actor table, refilled; the engine asked once per tile
do
  GrassCover.reset()
  local asks = 0
  fakeEngine.isGrass = function() asks = asks + 1 return true end
  local f1, f2 = {}, {}
  GrassCover.append(f1, 2, 3, 3 * 16, 3, 9)
  GrassCover.append(f2, 2, 3, 3 * 16 + 1, 4, 9)
  check(f1[1] == f2[1], "the next frame reuses the same actor table")
  eq(f2[1].sortY, 3 * 16 + 1 + 0.5, "...refilled with this frame's position")
  eq(f2[1].elevation, 4, "...and elevation")
  eq(asks, 1, "the tile's grass is asked once, not every frame")
  local other = {}
  GrassCover.append(other, 2, 3, 3 * 16, 3, 10)
  check(other[1] ~= f1[1], "another owner gets its own actor")
  GrassCover.reset()
  GrassCover.append({}, 2, 3, 3 * 16, 3, 9)
  eq(asks, 2, "a new map asks again")
end

-- ------- gen3-hd-sprites drawing the field: the tuft comes from a tagged copy of its own,
-- so it shares the sprites' layer instead of opening a new one after each Pokemon
do
  local drawn, canvases, tagged = {}, 0, {}
  local hdActive = true
  local V2 = { path = ".", mod = { id = "wilds_of_hoenn" } }
  local mods2 = {
    engine_patch = fakeEngine,
    hd_field = {
      active = function() return hdActive end,
      tagFixed = function(_, img) tagged[#tagged + 1] = img return true end,
    },
  }
  function V2.require(name)
    if mods2[name] ~= nil then return mods2[name] end
    mods2[name] = assert(loadfile("lib/" .. name .. ".lua"))(V2)
    return mods2[name]
  end
  local quad = { getViewport = function() return 0, 72, 16, 8 end }
  local savedLove = love
  love = { graphics = {
    getColor = function() return 1, 1, 1, 1 end, setColor = function() end,
    draw = function(img, q) drawn[#drawn + 1] = { img = img, quad = q } end,
    newCanvas = function() canvases = canvases + 1 return { newImageData = function() return "data" end } end,
    push = function() end, pop = function() end, setCanvas = function() end, origin = function() end,
    setShader = function() end, clear = function() end, setBlendMode = function() end,
    newImage = function(data) return { copyOf = data } end,
  } }
  fakeEngine.isGrass = function() return true end
  fakeEngine.grassSheet = function() return { image = "engine_image", quadsFront = { [4] = quad } } end
  local GC = V2.require("grass_cover")
  local list = {}
  GC.append(list, 2, 3, 3 * 16, 3, 1)
  list[1]:draw(0, 0)
  eq(drawn[1].img, "engine_image", "hd: before its copy exists the engine's tuft is drawn")
  GC.prepare()
  eq(canvases, 1, "hd: the next tick makes the copy (one canvas)")
  eq(#tagged, 1, "hd: ...and tags it")
  list[1]:draw(0, 0)
  eq(drawn[#drawn].img and drawn[#drawn].img.copyOf, "data", "hd: then the tagged copy is drawn")
  check(type(drawn[#drawn].quad) == "number", "hd: ...whole, no quad (x straight after the image)")
  GC.prepare()
  eq(canvases, 1, "hd: made once")
  hdActive = false
  list[1]:draw(0, 0)
  eq(drawn[#drawn].img, "engine_image", "hd off: the engine's tuft again")
  love = savedLove
end

-- ------- the grass goes with whoever stands in it (GrassCover.shown)
do
  eq(GrassCover.shown(nil), 1, "no renderer: whole")
  eq(GrassCover.shown({}), 1, "just standing: whole")
  eq(GrassCover.shown({ alpha = 0.25 }), 0.25, "fading: as much as the sprite")
  eq(GrassCover.shown({ act = { sink = 0.5 } }), 1, "half sunk: still whole (it sinks into it)")
  eq(GrassCover.shown({ act = { sink = 0.75 } }), 0.5, "...then it fades over the last half")
  eq(GrassCover.shown({ act = { sink = 1 } }), 0, "...and is gone with it")
  eq(GrassCover.shown({ recall = 0.4 }), 0, "back in its ball: none")
  fakeEngine.isGrass = function() return true end
  GrassCover.reset()
  local list = {}
  GrassCover.append(list, 2, 3, 48, 3, 1, 0)
  GrassCover.appendFeet(list, 40, 64, 16, 48, 3, 0, 0)
  eq(#list, 0, "nothing is drawn at 0")
  -- a partner fighting a row above the player, its own tile a row below: sorted where it is drawn
  GrassCover.appendFeet(list, 40, 64, 16, 48, 3, 0, 0.5)
  check(#list == 1 and list[1].sortY < 64 and list[1].alpha == 0.5, "sorted on the row handed in, at its alpha")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("grass_cover_unit_test: all passed")
