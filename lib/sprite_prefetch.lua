-- Loading a map's Pokemon sprites AHEAD, in quiet frames.
--
-- In a release ZIP every new sprite sheet is cut out of an atlas shard, and a shard's first
-- decode costs ~3 ms (lib/sprite_atlas.lua). Done on demand, those land in whichever frame a
-- Pokemon first shows up or first starts walking: a stutter on a first visit. lib/actor_renderer.lua
-- already keeps that to one shard decode a frame; this queue does the rest of the work early.
-- On a map change it lists the species of the map's encounter tables (land, water, fishing),
-- then those of the maps joined to it (walked into without a fade), and loads one Pokemon's
-- sheets at a time -- Idle and Walk (PMDCollab, measured for its feet line too) or the one
-- sheet (HGSS) -- only after a frame that loaded nothing new, through
-- ActorRenderer.prefetchImage (which never takes a second shard decode in a frame). A Pokemon
-- whose sheets did not all fit is tried again at the next quiet frame. Normal colouring only
-- (a shiny sheet shares its shard, so it is quick to cut). Styles: the one in use at the time.
local V = ...
local Config = V.require("config")
local SpriteSource = V.require("sprite_source")
local EnginePatch = V.require("engine_patch")

local SpritePrefetch = {}
SpritePrefetch.__index = SpritePrefetch

-- the most Pokemon queued for one map change (its own first, then its neighbours')
SpritePrefetch.MAX_ITEMS = 48
-- A slow machine: a step that took longer than SLOW_STEP seconds drops the neighbours'
-- Pokemon (only a guess where the player goes next; the map's own would load anyway), and
-- every step waits about as many frames as it took in units of STEP_UNIT (a 3 ms decode on
-- a desktop: none; 12 ms on a handheld: ~5 frames), so loading ahead never crowds it.
SpritePrefetch.SLOW_STEP = 0.008
SpritePrefetch.STEP_UNIT = 0.0025

local LAND_AREAS = { "land", "grass" }
local WATER_AREAS = { "water", "fishing", "oldRod", "goodRod", "superRod" }

local function lazy(name)
  local ok, m = pcall(V.require, name)
  return ok and m or nil
end

--- `deps` (tests): tableFor(mapId), neighbours() -> { mapId }, artKey(species),
--- newRenderer(key, style, presentation), style(), enabled(), quiet(), clock().
function SpritePrefetch.new(mod, deps)
  local self = setmetatable({ mod = mod, queue = {}, head = 1, seen = {}, own = 0, wait = 0 }, SpritePrefetch)
  deps = deps or {}
  self.clock = deps.clock or function()
    return love and love.timer and love.timer.getTime and love.timer.getTime() or os.clock()
  end
  self.tableFor = deps.tableFor or EnginePatch.tableFor
  self.neighbours = deps.neighbours or function()
    return EnginePatch.neighbourMapIds and EnginePatch.neighbourMapIds() or {}
  end
  self.artKey = deps.artKey or function(species)
    local FormSource = lazy("form_source")
    return FormSource and FormSource.artKeyFor(mod, species) or nil
  end
  self.newRenderer = deps.newRenderer or function(key, style, presentation)
    local RendererFactory = lazy("renderer_factory")
    return RendererFactory and RendererFactory.new(mod, key, false, style, presentation) or nil
  end
  self.style = deps.style or function() return Config.spriteStyle(mod) end
  self.enabled = deps.enabled or function() return Config.enabled(mod) end
  self.quiet = deps.quiet or function()
    local AR = lazy("actor_renderer")
    return AR ~= nil and AR.lastFrameQuiet()
  end
  return self
end

local function slotsOf(area)
  if type(area) ~= "table" then return nil end
  local slots = area.slots or area.mons or area
  return type(slots) == "table" and slots or nil
end

function SpritePrefetch:_add(species, terrain)
  if #self.queue - self.head + 1 >= SpritePrefetch.MAX_ITEMS then return end
  local key = self.artKey(species)
  if not key then return end
  local id = tostring(key) .. "|" .. terrain
  if self.seen[id] then return end
  self.seen[id] = true
  self.queue[#self.queue + 1] = { key = key, terrain = terrain }
end

function SpritePrefetch:_addMap(mapId)
  local ok, t = pcall(self.tableFor, mapId)
  if not ok or type(t) ~= "table" then return end
  for _, set in ipairs({ { LAND_AREAS, "land" }, { WATER_AREAS, "water" } }) do
    for _, name in ipairs(set[1]) do
      local slots = slotsOf(t[name])
      if slots then
        for _, s in ipairs(slots) do
          local species = type(s) == "table" and tonumber(s.species or s[1])
          if species and species > 0 then self:_add(species, set[2]) end
        end
      end
    end
  end
end

--- A new map: drop what was queued, list this map's Pokemon and then its neighbours'.
function SpritePrefetch:onMapEntered(mapId)
  self.queue, self.head, self.seen, self.own, self.wait = {}, 1, {}, 0, 0
  if mapId == nil or not self.enabled() then return end
  self:_addMap(mapId)
  self.own = #self.queue
  local ok, ids = pcall(self.neighbours)
  if ok and type(ids) == "table" then
    for _, id in ipairs(ids) do
      if id ~= mapId then self:_addMap(id) end
    end
  end
end

--- How many Pokemon are still to load.
function SpritePrefetch:pending()
  return #self.queue - self.head + 1
end

--- Once a frame (after ActorRenderer.newFrame): after a quiet frame, load the next
--- Pokemon's sheets (as many as fit this frame; the rest next time).
function SpritePrefetch:tick()
  if self.head > #self.queue then return end
  if self.wait > 0 then self.wait = self.wait - 1 return end
  if not self.quiet() then return end
  local t0 = self.clock()
  local item = self.queue[self.head]
  local style = self.style()
  if not item.renderer or item.style ~= style then
    local presentation = item.terrain == "water" and SpriteSource.DEFAULT_WATER_PRESENTATION
      or SpriteSource.PRESENTATION_LAND
    local ok, r = pcall(self.newRenderer, item.key, style, presentation)
    item.renderer, item.style = ok and r or false, style
  end
  local r = item.renderer
  local done = true
  if r and r.prefetch then
    local ok, finished = pcall(r.prefetch, r)
    done = not ok or finished ~= false
  end
  if done then
    self.queue[self.head] = nil
    self.head = self.head + 1
  end
  local took = self.clock() - t0
  self.wait = math.floor(took / SpritePrefetch.STEP_UNIT)
  if took > SpritePrefetch.SLOW_STEP then
    for i = #self.queue, math.max(self.head, self.own + 1), -1 do self.queue[i] = nil end
  end
end

return SpritePrefetch
