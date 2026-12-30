-- Phenomena (the Phenomena option): Black / White's shaking grass, dust clouds, rippling
-- water and flying Pokemon's shadows, with Pokemon of every generation.
--
-- Black / White's rules (Config.PHENOMENA): every `every` steps a `chance` % roll puts ONE
-- on a free cell the player can reach, `minDist`..`radius` tiles away and in view -- only
-- after the first Badge, on routes, caves and sea routes, never while the field is busy and
-- never within `cooldown` ticks of the last. Which kind goes by the cells on offer: grass
-- -> shaking grass, a cave floor -> a dust cloud, water while the player can Surf -> rippling
-- water, a bridge (else open ground on a route under open sky) -> a shadow. It stays until
-- the player steps on it, a battle starts (any: lib/phenomena.lua onBattleStarted), the map
-- changes or the option goes off. Repel does not stop it. What it holds is rolled when it
-- appears: a rare Pokemon (lib/phenomenon_species.lua, at the map's highest level for that
-- terrain + `levelBonus`) or an item (dust clouds: Gems / evolution stones, shadows:
-- Feathers, rippling water: sea treasures).
--
-- Stepping on it (main.lua's world.stepped, before the visible spawns' own contact; a
-- standing player is caught by `tick`): a Pokemon is placed hidden on that tile and met
-- through the normal wild battle (deps.startPokemon -> SpawnManager:placePhenomenon +
-- BattleTrigger:meet: its shiny roll, held item, the wait for a free game ...); an item is
-- bagged once the game is free, with the game's jingle and a message. A full Bag: the
-- spot's Pokemon instead, if its kind has any, else a message and nothing taken. The step
-- onto it rolls no classic encounter (main.lua's encounter.roll asks `blocksRoll`).
--
-- Everything the game is asked goes through `deps` (main.lua), so the rules are tested
-- without an engine (tests/phenomena_unit_test.lua).
local V = ...
local Config = V.require("config")
local CellPath = V.require("cell_path")
local Species = V.require("phenomenon_species")
local PhenomenonFx = V.require("phenomenon_fx")
local T = V.require("tr")
local tr = T.t

local Phenomena = {}
Phenomena.__index = Phenomena

Phenomena.FOUND_TEXT = "You found one %s!"
Phenomena.FULL_TEXT = "There was one %s, but your BAG is full."

-- an item name as the lists write it: upper case, letters and digits only
local function norm(s)
  return (tostring(s or ""):upper():gsub("[^%w]", ""))
end
Phenomena.norm = norm

-- the encounter areas each kind's level is read from
Phenomena.AREAS = {
  land = { "land", "grass" },
  water = { "water", "fishing", "superRod", "goodRod", "oldRod" },
}

--- The highest level in table `t`'s `areas` (the first area that has any), or nil.
function Phenomena.maxLevel(t, areas)
  if type(t) ~= "table" then return nil end
  for _, area in ipairs(areas) do
    local a = t[area]
    local slots = type(a) == "table" and (a.slots or a.mons or a) or nil
    local best
    if type(slots) == "table" then
      for _, s in ipairs(slots) do
        if type(s) == "table" then
          local hi = tonumber(s.maxLevel or s.level or s[3]) or tonumber(s.minLevel or s[2])
          if hi and (not best or hi > best) then best = hi end
        end
      end
    end
    if best then return best end
  end
  return nil
end

--- A phenomenon Pokemon's level: the map's highest + `levelBonus`, within minLevel..maxLevel.
function Phenomena.levelFor(top, cfg, rng)
  if not top then return nil end
  local lv = top + rng(cfg.levelBonus[1], cfg.levelBonus[2])
  return math.max(cfg.minLevel, math.min(cfg.maxLevel, lv))
end

--- The Pokemon `list` (lib/phenomenon_species.lua) can give at `level`: { {species, dex, w}, ... }.
--- `known(dex)` = the game's species id or nil (a species the game lacks is left out);
--- `flies(species)` (optional) must say yes too.
function Phenomena.speciesPool(list, level, known, flies, tiers)
  local pool = {}
  if not (list and level) then return pool end
  for _, entry in ipairs(list) do
    local dex, tier, lv = entry[1], entry[2], entry[3] or 1
    if lv <= level then
      local sp = known(dex)
      if sp and sp ~= 0 and (not flies or flies(sp)) then
        pool[#pool + 1] = { species = sp, dex = dex, w = tiers[tier] or 1 }
      end
    end
  end
  return pool
end

--- One of `list` (entries with weight `w`), or nil when it is empty.
function Phenomena.pickWeighted(list, rng)
  local total = 0
  for _, e in ipairs(list) do total = total + e.w end
  if total <= 0 then return nil end
  local r = rng(1, total)
  for _, e in ipairs(list) do
    r = r - e.w
    if r <= 0 then return e end
  end
  return list[#list]
end

--- The game's items by name (`norm`ed name and string id): catalog = EnginePatch.itemCatalog.
--- Key items are left out.
function Phenomena.itemIndex(catalog)
  local index = {}
  for _, e in ipairs(catalog or {}) do
    if type(e) == "table" and e.pocket ~= "KEY_ITEMS" then
      local n = norm(e.name)
      if n ~= "" and index[n] == nil then index[n] = e end
      if type(e.id) == "string" then
        local k = norm(e.id)
        if index[k] == nil then index[k] = e end
      end
    end
  end
  return index
end

-- the items of a Config list found in `index`: { {id, name, w}, ... }
local function resolve(list, index)
  local out = {}
  for _, entry in ipairs(list or {}) do
    local found
    for i = 1, #entry do
      if i ~= 2 then
        found = index[norm(entry[i])]
        if found then break end
      end
    end
    if found then out[#out + 1] = { id = found.id, name = found.name, w = entry[2] or 1 } end
  end
  return out
end

--- What a kind can hold in this game: { pokemon = %, groups = { {share, items}, ... } }.
--- A group with none of its items takes its `fallback`; with none of those either, it
--- is dropped (its share goes to the rest).
function Phenomena.contentTable(kindCfg, index)
  local out = { pokemon = kindCfg.pokemon or 0, groups = {} }
  for _, g in ipairs(kindCfg.groups or {}) do
    local items = resolve(g.list, index)
    if #items == 0 and g.fallback then items = resolve(g.fallback, index) end
    if #items > 0 then out.groups[#out.groups + 1] = { share = g.share, items = items } end
  end
  return out
end

--- Rolls what a phenomenon holds: { kind = "pokemon" } or { kind = "item", id, name }, or
--- nil when it can hold nothing (no Pokemon for it here and no items).
function Phenomena.rollContent(tbl, hasPokemon, rng)
  local pokemon = hasPokemon and tbl.pokemon or 0
  local total = pokemon
  for _, g in ipairs(tbl.groups) do total = total + g.share end
  if total <= 0 then return nil end
  local r = rng(1, total)
  if r <= pokemon then return { kind = "pokemon" } end
  r = r - pokemon
  for _, g in ipairs(tbl.groups) do
    if r <= g.share then
      local it = Phenomena.pickWeighted(g.items, rng)
      return it and { kind = "item", id = it.id, name = it.name } or nil
    end
    r = r - g.share
  end
  return nil
end

--- Which kind, by weight among those on offer (`avail[kind]` = its weight, 0 / nil = none).
function Phenomena.pickKind(avail, rng)
  local list = {}
  for _, k in ipairs({ "grass", "dust", "water", "shadow" }) do
    local w = avail[k]
    if w and w > 0 then list[#list + 1] = { kind = k, w = w } end
  end
  local e = Phenomena.pickWeighted(list, rng)
  return e and e.kind or nil
end

-- --------------------------------------------------------------------------------- state

--- `deps` (main.lua; every one may be missing in a test, see the calls): enabled, badge(n),
--- mapType, mapId, blocked, fieldBusy, gameFree, contactBusy, playerCell, surfing,
--- surfUsable, cellFree, waterFree, isGrass, terrainAt, isWarp, bridgeAt, skyOpen, occupied,
--- wildAt,
--- tableFor, known, flies, catalog, bagCanAdd, bagAdd, itemName, startPokemon(spot, species,
--- level), showMessage, playFound, startRipple, ripplesAt, grassRustle, grassCover, viewSize,
--- elevation, rng, log.
function Phenomena.new(deps, cfg)
  return setmetatable({
    deps = deps or {},
    cfg = cfg or Config.PHENOMENA,
    steps = 0, ticks = 0,
    spot = nil,       -- the phenomenon out now
    pending = nil,    -- an item stepped on, waiting for a free game: { item | full }
    endedAt = nil,    -- the tick the last one went
    consumed = nil,   -- { x, y, at }: the cell just stepped on (no classic roll there)
  }, Phenomena)
end

local function call(f, ...) if f then return f(...) end end

function Phenomena:_rng(a, b) return (self.deps.rng or math.random)(a, b) end

--- May a phenomenon appear here now? (option, Badge 1, map type, Safari / facility)
function Phenomena:allowed()
  local d = self.deps
  if d.enabled and not d.enabled() then return false end
  local mt = call(d.mapType)
  if not (mt and self.cfg.mapTypes[mt]) then return false end
  if call(d.blocked) then return false end
  return call(d.badge, 1) == true
end

--- Forget the one out now (a new map, a battle, the option off).
function Phenomena:clear()
  if self.spot then self.endedAt = self.ticks end
  self.spot = nil
end

function Phenomena:onMapEntered() self:clear() end
function Phenomena:onBattleStarted() self:clear() end

--- main.lua's encounter.roll: no classic step encounter on the step onto a phenomenon.
function Phenomena:blocksRoll()
  local p = call(self.deps.playerCell)
  if not p then return false end
  local function at(c)
    return (c.x == p.x and c.y == p.y) or (p.moving and c.x == p.targetX and c.y == p.targetY)
  end
  if self.spot and at(self.spot) then return true end
  local c = self.consumed
  return c ~= nil and self.ticks - c.at <= 2 and at(c)
end

--- world.stepped: a step FINISHED on (x, y). Onto the phenomenon: it is met. Otherwise one
--- more step toward the next roll.
function Phenomena:onStep(x, y)
  x, y = tonumber(x), tonumber(y)
  if not (x and y) then return end
  local s = self.spot
  if s and s.x == x and s.y == y then
    self:_touch()
    return
  end
  self.steps = self.steps + 1
  if self.steps < self.cfg.every then return end
  self.steps = 0
  if s or self.pending then return end
  if self.endedAt and self.ticks - self.endedAt < self.cfg.cooldown then return end
  if call(self.deps.fieldBusy) then return end
  if self:_rng(1, 100) > self.cfg.chance then return end
  if not self:allowed() then return end
  self:spawn()
end

-- the tile box in view (from the camera collectActors last saw), or nil when not known yet
function Phenomena:_view()
  if not self.camX then return nil end
  local vw, vh = 240, 160
  if self.deps.viewSize then vw, vh = self.deps.viewSize() end
  -- (a tile in from each edge, so it is seen whole)
  return math.ceil(self.camX / 16) + 1, math.ceil(self.camY / 16) + 1,
    math.floor((self.camX + vw) / 16) - 2, math.floor((self.camY + vh) / 16) - 2
end

--- The cells each kind could go on now, around the player: { grass, dust, water, bridge,
--- open } lists of { x, y }. Reachable = a walk (or, with Surf, a swim) from the player
--- within `search` steps; `minDist`..`radius` away; in view; not a warp; nothing on it.
function Phenomena:candidates(p)
  local d, cfg = self.deps, self.cfg
  local out = { grass = {}, dust = {}, water = {}, bridge = {}, open = {} }
  local surfing = call(d.surfing) == true
  local swim = surfing or call(d.surfUsable) == true
  local r = cfg.radius
  local res = CellPath.search(p.x, p.y, {
    free = function(x, y)
      return call(d.cellFree, x, y) == true or (swim and call(d.waterFree, x, y) == true)
    end,
    within = function(x, y) return math.max(math.abs(x - p.x), math.abs(y - p.y)) <= r end,
    maxDepth = cfg.search,
  })
  local mt = call(d.mapType)
  local cave = mt == 4
  local sky = not cave and call(d.skyOpen) == true
  local x0, y0, x1, y1 = self:_view()
  for _, c in ipairs(res.order) do
    local x, y = c[1], c[2]
    local dist = math.max(math.abs(x - p.x), math.abs(y - p.y))
    if dist >= cfg.minDist and dist <= r
        and (not x0 or (x >= x0 and x <= x1 and y >= y0 and y <= y1))
        and not call(d.isWarp, x, y) and not call(d.occupied, x, y) then
      local terrain = call(d.terrainAt, x, y)
      local cell = { x = x, y = y }
      if call(d.waterFree, x, y) then
        if swim and terrain == "water" then out.water[#out.water + 1] = cell end
      elseif call(d.isGrass, x, y) then
        if terrain == "land" then out.grass[#out.grass + 1] = cell end
      elseif cave then
        if terrain == "land" then out.dust[#out.dust + 1] = cell end
      elseif sky then
        if call(d.bridgeAt, x, y) then
          out.bridge[#out.bridge + 1] = cell
        elseif call(d.cellFree, x, y) then
          out.open[#out.open + 1] = cell
        end
      end
    end
  end
  return out
end

-- the item index (the catalog never changes once the game has booted: built once)
function Phenomena:_index()
  if not self.index then
    local cat = call(self.deps.catalog) or {}
    local index = Phenomena.itemIndex(cat)
    if #cat == 0 then return index end -- (not ready yet: asked again next time)
    self.index = index
  end
  return self.index
end

-- level, Pokemon and contents for `kind` on this map: { level, pool, tbl } or nil
function Phenomena:_offer(kind)
  local d, cfg = self.deps, self.cfg
  local t = call(d.tableFor, call(d.mapId))
  local areas = kind == "water" and Phenomena.AREAS.water or Phenomena.AREAS.land
  local top = Phenomena.maxLevel(t, areas)
  if not top and kind == "shadow" then top = Phenomena.maxLevel(t, Phenomena.AREAS.water) end
  local level = Phenomena.levelFor(top, cfg, function(a, b) return self:_rng(a, b) end)
  if not level then return nil end
  local known = d.known or function() return nil end
  local pool = Phenomena.speciesPool(Species[kind], level, known, kind == "shadow" and d.flies or nil, cfg.tiers)
  local tbl = Phenomena.contentTable(cfg.content[kind], self:_index())
  local any = #pool > 0 or #tbl.groups > 0
  return any and { level = level, pool = pool, tbl = tbl } or nil
end

--- Puts a phenomenon near the player (the roll said so). False when none fits here.
function Phenomena:spawn()
  local d, cfg = self.deps, self.cfg
  local p = call(d.playerCell)
  if not p then return false end
  local cells = self:candidates(p)
  local rng = function(a, b) return self:_rng(a, b) end
  local avail, offers = {}, {}
  local shadowCells = #cells.bridge > 0 and cells.bridge or cells.open
  local listOf = { grass = cells.grass, dust = cells.dust, water = cells.water, shadow = shadowCells }
  for kind, list in pairs(listOf) do
    if #list > 0 then
      local offer = self:_offer(kind)
      if offer then
        offers[kind] = offer
        avail[kind] = kind == "shadow" and (#cells.bridge > 0 and cfg.weights.bridge or cfg.weights.open)
          or cfg.weights[kind]
      end
    end
  end
  local kind = Phenomena.pickKind(avail, rng)
  if not kind then return false end
  local offer, list = offers[kind], listOf[kind]
  local cell = list[rng(1, #list)]
  local content = Phenomena.rollContent(offer.tbl, #offer.pool > 0, rng)
  if not content then return false end
  local spot = {
    kind = kind, x = cell.x, y = cell.y, level = offer.level, content = content,
    age = 0, seed = rng(1, 9999), elevation = call(d.elevation) or 3,
  }
  if #offer.pool > 0 then
    -- its Pokemon (also the one a full Bag gives instead of the item)
    local pick = Phenomena.pickWeighted(offer.pool, rng)
    spot.species, spot.dex = pick.species, pick.dex
  end
  if kind == "grass" then
    spot.sheet, spot.frames = call(d.grassRustle, cell.x, cell.y)
    spot.cover, spot.coverQuad = call(d.grassCover, cell.x, cell.y)
  end
  if kind == "water" then spot.ripples = call(d.ripplesAt, cell.x, cell.y) == true end
  self.spot = spot
  if d.log then
    pcall(d.log, ("[wilds_of_hoenn] phenomenon: %s at %d,%d (%s)"):format(kind, cell.x, cell.y,
      content.kind == "item" and tostring(content.name) or ("#" .. tostring(spot.dex) .. " Lv" .. spot.level)))
  end
  return true
end

-- the player stepped on / stands on it: what it holds
function Phenomena:_touch()
  local d, s = self.deps, self.spot
  if not s then return end
  -- something else owns the field (a trainer spotted them, a cutscene ...) or a battle is
  -- on its way: not now (`tick` meets it once they stand on it and the game is free)
  if call(d.fieldBusy) or call(d.contactBusy) then return end
  -- a wild Pokemon of the visible spawns stands there: that one is met (its battle ends this)
  if call(d.wildAt, s.x, s.y) then return end
  self.spot = nil
  self.endedAt = self.ticks
  self.consumed = { x = s.x, y = s.y, at = self.ticks }
  local c = s.content
  if c.kind == "item" then
    if call(d.bagCanAdd, c.id, 1) then
      self.pending = { item = c }
      return
    end
    if not s.species then
      self.pending = { full = c }
      return
    end
  end
  if s.species then call(d.startPokemon, s, s.species, s.level) end
end

-- the item's name as the game shows it
function Phenomena:_name(c)
  return call(self.deps.itemName, c.id) or c.name or "?"
end

--- Every field tick: ages the one out (its look), bags a found item once the game is free,
--- meets a phenomenon a STANDING player is on (no step came), and drops it when it may no
--- longer be here.
function Phenomena:tick()
  local d = self.deps
  self.ticks = self.ticks + 1
  local pend = self.pending
  if pend and call(d.gameFree) then
    self.pending = nil
    if pend.item then
      local c = pend.item
      if call(d.bagAdd, c.id, 1) then
        call(d.playFound)
        call(d.showMessage, tr("You found one %s!", self:_name(c)))
      else
        call(d.showMessage, tr("There was one %s, but your BAG is full.", self:_name(c)))
      end
    elseif pend.full then
      call(d.showMessage, tr("There was one %s, but your BAG is full.", self:_name(pend.full)))
    end
  end
  local s = self.spot
  if not s then return end
  if not self:allowed() then
    self:clear()
    return
  end
  s.age = s.age + 1
  -- (grass without a rustle sheet: the DS games shake the tile themselves)
  if (s.ripples or s.kind == "grass" and not s.sheet) and s.age % self.cfg.look.rippleEvery == 1 then
    call(d.startRipple, s.x, s.y)
  end
  local p = call(d.playerCell)
  if p and not p.moving and p.x == s.x and p.y == s.y and call(d.gameFree) then self:_touch() end
end

--- Its look, through the field's actors (and the camera, for "in view").
function Phenomena:collectActors(actors, camX, camY)
  if camX ~= nil then self.camX, self.camY = camX, camY end
  if self.spot then PhenomenonFx.collect(self.spot, actors) end
end

return Phenomena
