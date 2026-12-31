-- Static "grass overlapping feet" tuft for entities the engine doesn't
-- know about (our wild Pokemon, the follower) -- neither is a registered
-- Objects event-object, so neither is picked up by the engine's own two
-- grass-feet mechanisms in src/core/game3/field_effects.lua's
-- collectActors:
--   1) the player's own ACTIVE rustle (parting/un-parting as you walk
--      through) -- tracked in a single global slot (FieldEffects._fx),
--      genuinely a singleton keyed to one tile at a time. We do NOT
--      replicate this: calling the engine's own trigger for a wild
--      Pokemon or the follower would stomp the player's own rustle state
--      whenever both are in grass at once. This matches how the actual
--      games behave too -- only the player gets the animated rustle; NPCs
--      just show the plain tuft below.
--   2) the STATIC tuft the engine already draws over any REGISTERED NPC
--      standing in grass (same file, "Grass feet cover for NPCs" block) --
--      this one IS safely per-entity (no shared state), so this module
--      reimplements that exact geometry/visibility check for entities the
--      engine's own loop (which only walks Objects.forDraw()) never sees.
--
-- One step past the engine: its NPC cover is always the tall-grass tuft, even in
-- Ruby / Sapphire / Emerald's LONG grass (Routes 119 / 120), where the player gets the
-- `long_grass` art. Ours uses EnginePatch.grassCover(x, y), which picks long grass's
-- settled frame there, so a wild Pokemon sinks into long grass the way the player does.
--
-- Same sprite data the engine uses for its own effect
-- (EnginePatch.grassSheet() -> FieldEffects.loadSheet("tall_grass", 16,
-- 16, 5), frame 4 of 5 is the non-animated "sitting in grass" pose) --
-- not a reimplementation of the art, just a second caller of the same
-- cache-backed loader.
local V = ...
local EnginePatch = V.require("engine_patch")
local cellKey = V.require("mathx").cellKey
local HdField do
  local ok, m = pcall(V.require, "hd_field")
  HdField = ok and type(m) == "table" and m or nil
end

local GrassCover = {}

local CELL = 16
local FEET_H = 8

-- the cover for one tile: long grass's own art on Route 119 / 120 long grass
-- (EnginePatch.grassCover), else the tall-grass tuft, frame 4
local function lookUp(cx, cy)
  if EnginePatch.grassCover then return EnginePatch.grassCover(cx, cy) end
  local sheet = EnginePatch.grassSheet()
  local q = sheet and sheet.quadsFront and sheet.quadsFront[4]
  if q then return sheet, q end
  return nil
end

-- A map's tiles never change their grass, so each tile's answer is kept until the
-- next map (GrassCover.reset, lib/spawn_manager.lua onMapEntered): asking the engine
-- was a few pcalls and a closure per Pokemon in grass per frame. key -> { sheet, quad }
-- or false (no grass). A grass tile whose sheet is not loaded yet is not kept.
local tiles = {}
local NO_GRASS = false

local function coverFor(cx, cy)
  local k = cellKey(cx, cy)
  local hit = tiles[k]
  if hit ~= nil then
    if hit then return hit[1], hit[2] end
    return nil
  end
  if not EnginePatch.isGrass(cx, cy) then
    tiles[k] = NO_GRASS
    return nil
  end
  local sheet, q = lookUp(cx, cy)
  if q then tiles[k] = { sheet, q } end
  return sheet, q
end

-- One tuft actor per (owner, slot), refilled every frame: the field reads an actor only
-- in the frame it is pushed, and rewrites its draw-order fields each time. Its draw is
-- one shared function reading the actor's own fields.
local pool, pooled = {}, 0
local POOL_MAX = 512 -- a long stay on one map with churn: start over now and then

-- With gen3-hd-sprites drawing the field, the tuft is drawn from a copy of its own,
-- tagged at scale 1 (HdField.tagFixed): the library starts a new full-window layer after
-- each tagged sprite that something untagged follows, so the engine's plain tuft over every
-- wild Pokemon in grass cost a layer each -- 6 in grass + the partner = 8 full-screen blits
-- a frame (FireRed Route 2), stutters on a phone. Tagged, sprite / tuft / sprite / tuft
-- share one. Looks the same: scale 1, nearest, on the tile's own pixels.
-- engine quad -> our tagged copy (an Image) | false (could not make one)
local copies = setmetatable({}, { __mode = "k" })
local wanted = {} -- quad -> sheet: copies to make in the next tick (canvases: never mid-draw)

local function hdOn()
  return HdField ~= nil and V and V.mod ~= nil and HdField.active(V.mod)
end

local function drawTuft(a, camX, camY)
  local g = love.graphics
  local r, gg, b, al = g.getColor()
  g.setColor(1, 1, 1, a.alpha or 1)
  local copy = copies[a.quad]
  if copy and hdOn() then
    g.draw(copy, a.x - camX, a.y - camY)
  else
    if copy == nil and hdOn() then wanted[a.quad] = a.sheet end
    g.draw(a.sheet.image, a.quad, a.x - camX, a.y - camY)
  end
  g.setColor(r, gg, b, al)
end

local function makeCopy(sheet, quad)
  local g = love and love.graphics
  if not (g and g.newCanvas and g.newImage and HdField and HdField.tagFixed) then return nil end
  local ok, img = pcall(function()
    local _, _, w, h = quad:getViewport()
    local c = g.newCanvas(w, h, { dpiscale = 1 })
    g.push("all")
    g.setCanvas(c)
    g.origin()
    g.setShader()
    g.clear(0, 0, 0, 0)
    g.setColor(1, 1, 1, 1)
    g.setBlendMode("replace", "premultiplied") -- (the texels as they are, alpha too)
    g.draw(sheet.image, quad, 0, 0)
    g.pop()
    local data = c:newImageData()
    if c.release then c:release() end
    local im = g.newImage(data)
    if im.setFilter then im:setFilter("nearest", "nearest") end
    return im
  end)
  if not (ok and img) then return nil end
  if not HdField.tagFixed(V.mod, img) then return nil end
  return img
end

--- Make the tagged tuft copies the draws asked for (main.lua followerTick: outside the
--- field's draw, where a canvas may be switched). Nothing to do most ticks.
function GrassCover.prepare()
  if next(wanted) == nil then return end
  for quad, sheet in pairs(wanted) do
    wanted[quad] = nil
    copies[quad] = makeCopy(sheet, quad) or false
  end
end

local function tuft(key)
  local a = pool[key]
  if not a then
    if pooled >= POOL_MAX then pool, pooled = {}, 0 end
    a = { kind = "field_effect_wild_grass", draw = drawTuft }
    pool[key] = a
    pooled = pooled + 1
  end
  return a
end

--- How much of its grass a sprite still has at its feet, 0..1: a tuft goes with whoever stands
--- in it -- it fades with a fading one, over the last half of a sinking one, and as the partner
--- goes back into its ball. (It used to stay whole to the end and then be gone at once.) Pure.
function GrassCover.shown(r)
  if not r then return 1 end
  local a = tonumber(r.alpha) or 1
  local sink = r.act and tonumber(r.act.sink)
  if sink then a = a * math.min(1, (1 - sink) * 2) end
  local out = tonumber(r.recall)
  if out then a = a * math.min(1, out * 2 - 1) end
  return math.max(0, math.min(1, a))
end

--- A new map: forget the tiles and the actors.
function GrassCover.reset()
  tiles, pool, pooled = {}, {}, 0
end

--- Appends a grass-tuft overlay actor to `actors` if (cellX, cellY) is a
--- grass tile AND the entity's feet (derived from `py`, its world-pixel Y)
--- currently fall within the tuft's draw band -- the same two conditions
--- the engine's own NPC-grass-cover block checks. No-ops silently if the
--- tile isn't grass, the entity's feet aren't in the band, or the sheet
--- isn't loaded yet (no map, or missing ROM extract) -- the overlay is
--- purely cosmetic, never required for anything else to work.
---
--- `idBase` must be a stable, caller-distinct integer (keeps draw-order
--- subpriority deterministic across frames and collision-free against
--- other callers -- lib/spawn_manager.lua uses each entity's own id,
--- lib/follower_adapter.lua uses a fixed 0, which no wild-mon id is).
function GrassCover.append(actors, cellX, cellY, py, elevation, idBase, alpha)
  if alpha and alpha <= 0 then return end
  if type(cellX) ~= "number" or type(cellY) ~= "number" or type(py) ~= "number" then return end
  local feetY = py + CELL
  local grassTop = cellY * CELL
  local grassBot = grassTop + CELL
  if feetY < grassTop + FEET_H or feetY > grassBot + 2 then return end
  local sheet, qStatic = coverFor(cellX, cellY)
  if not qStatic then return end

  local id = tonumber(idBase) or 0
  local a = tuft(id * 4)
  a.elevation, a.sortY = elevation or 3, py + 0.5
  a.x, a.y, a.i = cellX * CELL, cellY * CELL + (CELL - FEET_H), 90000 + id
  a.sheet, a.quad, a.alpha = sheet, qStatic, alpha
  actors[#actors + 1] = a
end

--- The same tuft for a sprite drawn away from its own tile (the follower trails
--- the player by its own overhang): it goes on the grass TILES under the sprite's
--- real feet -- `fx` the feet's centre x, `fy` their y (world px), `width` the
--- width of the feet -- one tuft per grass tile they touch, in front of the body's
--- lower edge. Every tuft stays snapped to its tile, never between tiles, so
--- the grass is where the grass is and the sprite is covered only by grass it
--- stands in. `py` = the row it is sorted on: where it is DRAWN, or grass it stands in behind the
--- player lies over the player. `alpha`: GrassCover.shown. For a sprite on its own tile this is exactly GrassCover.append.
function GrassCover.appendFeet(actors, fx, fy, width, py, elevation, idBase, alpha)
  if alpha and alpha <= 0 then return end
  if type(fx) ~= "number" or type(fy) ~= "number" or type(py) ~= "number" then return end
  local row = math.floor((fy - FEET_H) / CELL)
  if fy < row * CELL + FEET_H or fy > row * CELL + CELL + 2 then return end
  local half = math.max(1, (tonumber(width) or CELL) / 2)
  local first = math.floor((fx - half) / CELL)
  local last = math.floor((fx + half - 1) / CELL)
  local id = tonumber(idBase) or 0
  for col = first, math.min(last, first + 2) do
    local sheet, qStatic = coverFor(col, row)
    if qStatic then
      local a = tuft(id * 4 + 1 + (col - first))
      a.elevation, a.sortY = elevation or 3, py + 0.5
      a.x, a.y, a.i = col * CELL, row * CELL + (CELL - FEET_H), 90000 + id
      a.sheet, a.quad, a.alpha = sheet, qStatic, alpha
      actors[#actors + 1] = a
    end
  end
end

return GrassCover
