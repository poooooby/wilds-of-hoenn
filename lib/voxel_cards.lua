-- SuperVoxel69 compat: how big our Pokemon's 3D cards are.
--
-- SuperVoxel69 (bryanthaboi/supervoxel69, gen3/Actors.lua) captures every actor the
-- field draws into a sprite sheet slot (96 x 80, feet 8 px from its bottom) and stands
-- it up as a card. How much of the slot the card shows comes from the record's `pw` /
-- `ph`, which it fills only for the player and the engine's own NPCs (their graphics
-- id -> ow_sprites size). Anything else -- our partner, our wild Pokemon -- gets the
-- default: 32 px wide (pw 16 + 8 a side) and 56 px above the feet (ph 32 + HEADROOM 24),
-- so a big Pokemon's wings were cut off straight and its head lost.
--
-- SuperVoxel69 0.1.10+ takes cards from other mods (`exports.actors.card`, below: the
-- renderers hand their frame over at its own resolution -- no slot, no cap). For a sprite
-- that cannot go over as a card, or an older SuperVoxel69: our collectActors hook notes each
-- of our Pokemon's drawn size by its foot point (`collect`), and a wrap of its `Actors.place`
-- (called right after its capture, before the card mesh is built) puts those sizes on the
-- records at the same foot point -- its own key (x * 4, z * 4). The slot still caps
-- a card at 96 wide and 72 above the feet. Everything is guarded: no SuperVoxel69, another
-- layout of its internals, or an error -> nothing changes.
local V = ...

local VoxelCards = {}
VoxelCards.__index = VoxelCards

VoxelCards.MOD_ID = "supervoxel69"
VoxelCards.RETRY = 120 -- frames between looks for SuperVoxel69 when it is not found

local floor, ceil, abs, max = math.floor, math.ceil, math.abs, math.max

--- SuperVoxel69's record key for a foot point (gen3/Actors.lua groundPoint).
function VoxelCards.key(x, z)
  return floor(x * 4 + 0.5) * 65536 + floor(z * 4 + 0.5)
end

local PmdRenderer = nil
local function pmd()
  if PmdRenderer == nil then
    local ok, m = pcall(V.require, "pmd_renderer")
    PmdRenderer = ok and m or false
  end
  return PmdRenderer or nil
end

--- The width and the height above its feet (px, as drawn) a card must show for renderer
--- `r` facing `facing`: the art's width (a side view by how far its head reaches past the
--- tile's centre), its tallest pose, plus a scene's offset (a hop, a lunge). nil when unknown.
function VoxelCards.sizeOf(r, facing)
  if type(r) ~= "table" then return nil end
  if r.noteCardArt then r:noteCardArt() end -- (its Species Sizes growth here is capped by its art)
  local w, h
  if r.isPmd then
    local P = pmd()
    if P and P.contentSize then
      w = P.contentSize(r.info, r.hdScale and r:hdScale() or 1)
    end
    local reach = r.frontReach and r:frontReach(facing)
    if reach and w then w = max(w, 2 * reach) end
  elseif r.visualWidth then
    w = r:visualWidth()
  end
  if r.headLift then h = r:headLift() end
  if not (tonumber(w) and tonumber(h)) or w <= 0 or h <= 0 then return nil end
  local act = r.act
  if type(act) == "table" then
    w = w + 2 * abs(tonumber(act.dx) or 0)
    h = h + max(0, -(tonumber(act.dy) or 0))
  end
  return ceil(w), ceil(h)
end

function VoxelCards.new(mod)
  return setmetatable({ mod = mod, w = {}, h = {}, up = {}, sit = {}, wait = 0, actors = nil, hookWait = 0, keys = {} }, VoxelCards)
end

-- CARD HAND-OVER (SuperVoxel69 0.1.10+, `exports.actors`): a renderer hands SuperVoxel69 its
-- frame at the art's own resolution with a scale, instead of being captured into a 96 x 80
-- slot at game-pixel size -- no cap, no shrink crush, never taken for the grass effect. A card
-- record shows ONLY its card: whatever else is drawn at the same foot point is lost (the
-- partner standing on the player after a map change would hide the player), so `collect`
-- allows it only to our Pokemon whose foot point no other actor shares that frame (`stamp`).
-- What a card cannot carry (fades, squashes, tints, a swimmer's foam band, particles) is
-- drawn the old way and captured.
VoxelCards.api = nil   -- the `exports.actors` table while a renderer may hand cards over
VoxelCards.stamp = 0   -- bumped by each collect; a renderer's `_svCard` equal to it = allowed

--- SuperVoxel69's card hook (`exports.actors` with card / capturing), or nil.
function VoxelCards:hook()
  if self.hooked then return self.hooked end
  if self.hookWait > 0 then
    self.hookWait = self.hookWait - 1
    return nil
  end
  local mod = self.mod
  local found = nil
  if mod and type(mod.find) == "function" then
    local ok, f = pcall(mod.find, mod, VoxelCards.MOD_ID)
    found = ok and f or nil
  end
  local api = type(found) == "table" and type(found.exports) == "table" and found.exports.actors
  if type(api) == "table" and type(api.card) == "function" and type(api.capturing) == "function"
      and (tonumber(api.api) or 0) >= 1 then
    self.hooked = api
    return api
  end
  self.hookWait = VoxelCards.RETRY
  return nil
end

--- True when renderer `r` may hand its frame over as a card right now.
function VoxelCards.ready(r)
  local api = VoxelCards.api
  if not api or r._svCard ~= VoxelCards.stamp then return false end
  local ok, on = pcall(api.capturing)
  return ok and on == true
end

local spec = {}
--- Hands a frame over: `image` / `quad`, the actor's feet (`x`, `y`: world px, the actor's
--- x + 8, y + 16), the frame point drawn there (`ox`, `oy`, frame px), `scale` (world px per
--- art px), `flip`. False = not taken: draw it the usual way.
function VoxelCards.hand(image, quad, x, y, ox, oy, scale, flip)
  local api = VoxelCards.api
  if not api or not (scale and scale > 0) or not (oy and oy > 0) then return false end
  spec.image, spec.quad, spec.x, spec.y = image, quad, x, y
  spec.ox, spec.oy, spec.scale, spec.flip = ox, oy, scale, flip and true or false
  local ok, taken = pcall(api.card, spec)
  spec.image, spec.quad = nil, nil
  return ok and taken == true
end

--- The SuperVoxel69 Actors module, or nil (not installed / not loaded / another layout).
function VoxelCards:_actors()
  local mod = self.mod
  if not (mod and type(mod.find) == "function") then return nil end
  local ok, found = pcall(mod.find, mod, VoxelCards.MOD_ID)
  local lib = ok and type(found) == "table" and type(found.exports) == "table" and found.exports.lib
  if type(lib) ~= "table" or type(lib.gen3) ~= "function" then return nil end
  local okA, A = pcall(lib.gen3, "Actors")
  if not okA or type(A) ~= "table" or type(A.place) ~= "function" or type(A.records) ~= "function" then
    return nil
  end
  return A
end

--- Puts the noted sizes on the records at our Pokemon's foot points. A record it matched
--- itself keeps the larger size: everything drawn at one foot point shares one slot, and the
--- partner stands ON the player after a map change until their first step (the engine makes
--- it on the player's cell) -- in the player's 16 x 31 card it was cut off. Not a Poke Ball
--- record (drawn as a 3D ball, no card). Pure over its list.
function VoxelCards:fill(list, count)
  local ws, hs = self.w, self.h
  if next(ws) == nil then return 0 end
  local n = 0
  for i = 1, count or 0 do
    local r = list[i]
    if type(r) == "table" and r.kind ~= "ball" and r.wx and r.wz then
      local k = VoxelCards.key(r.wx, r.wz)
      local w = ws[k]
      if w then
        local h = hs[k]
        r.pw = (tonumber(r.pw) and r.pw > w) and r.pw or w
        r.ph = (tonumber(r.ph) and r.ph > h) and r.ph or h
        n = n + 1
      end
    end
  end
  return n
end

--- Stands the cards of birds on a perch (kind "sky_perch", lib/sky_draw.lua) up on its real
--- top, after SuperVoxel69 has placed everything on the ground: `placeAt` = its own ground
--- height at a point, asked without a width, so a model there does not push the card aside.
--- A shadow only under one that sits. Pure over its list.
function VoxelCards:raise(list, count, placeAt)
  local ups = self.up
  if next(ups) == nil then return 0 end
  local n = 0
  for i = 1, count or 0 do
    local r = list[i]
    if type(r) == "table" and r.wx and r.wz and r.kind ~= "player" and r.kind ~= "npc" then
      local k = VoxelCards.key(r.wx, r.wz)
      local up = ups[k]
      if up then
        local gy, gz = 0, 0
        if placeAt then gy, gz = placeAt(r.wx, r.wz - 1, 0) end
        r.gy, r.gz = (gy or 0) + up, gz or 0
        if r.card then r.card.shadow = self.sit[k] == true end
        n = n + 1
      end
    end
  end
  return n
end

--- Wraps Actors.place once (a new boot loads a new SuperVoxel69, so a new table).
function VoxelCards:install()
  if self.actors then return true end
  if self.wait > 0 then
    self.wait = self.wait - 1
    return false
  end
  local A = self:_actors()
  if not A then
    self.wait = VoxelCards.RETRY
    return false
  end
  if not A._wohCards then
    local place = A.place
    local cards = self
    A.place = function(placeAt, ...)
      local okL, list, count = pcall(A.records)
      okL = okL and type(list) == "table"
      if okL then pcall(cards.fill, cards, list, count) end
      local out = place(placeAt, ...)
      if okL then pcall(cards.raise, cards, list, count, placeAt) end
      return out
    end
    A._wohCards = true
  end
  self.actors = A
  return true
end

-- A label, a health bar, an emote, a battle effect: an actor with its own `draw` centred on x. Captured as
-- it is, its slot sits 8 px to the right of it and shows 32 px of it, so a label lost both its
-- ends. Such an actor names the feet it belongs to (`footX`, `footY`) and goes over as a stand-in
-- on them, a little nearer than its owner -- a foot point of its own: an owner handed over as a
-- card shows nothing else there -- with the whole slot.
VoxelCards.NEARER = { follower_popup = 3, ow_health_bar = 2, ow_wild_emote = 2 }
local function drawMark(w, camX, camY) return w.mark.draw(w.mark, camX, camY) end

--- Puts those stand-ins in the list (in place) and notes their size. Pure over its list.
function VoxelCards:marks(actors)
  for i = 1, #actors do
    local a = actors[i]
    if type(a) == "table" and a.footX and a.draw then
      local w = a._svWrap
      if not w then w = { draw = drawMark } a._svWrap = w end
      w.mark, w.kind, w.i, w.elevation, w.oamPriority, w.sortY = a, a.kind, a.i, a.elevation, a.oamPriority, a.sortY
      w.x, w.y = a.footX - 8, a.footY - 16 + (VoxelCards.NEARER[a.kind] or 1)
      actors[i] = w
      local k = VoxelCards.key(w.x + 8, w.y + 16)
      self.w[k], self.h[k] = 96, 72
    end
  end
end

--- From the collectActors hook, after our actors are in: notes each of our Pokemon's size
--- by its foot point (actor x + 8, y + 16, as the field's billboard pass hands it on).
--- `on` = a render pipeline draws the world now (EnginePatch.cardActors).
function VoxelCards:collect(actors, on)
  local ws, hs = self.w, self.h
  for k in pairs(ws) do ws[k] = nil end
  for k in pairs(hs) do hs[k] = nil end
  local ups, sits = self.up, self.sit
  for k in pairs(ups) do ups[k] = nil end
  VoxelCards.stamp = VoxelCards.stamp + 1
  VoxelCards.api = on and self:hook() or nil
  if not on or type(actors) ~= "table" then return end
  if VoxelCards.api then self:_allowCards(actors) end
  if not self:install() then return end
  self:marks(actors)
  for i = 1, #actors do
    local a = actors[i]
    local r = VoxelCards.rendererOf(a)
    if r and a.x and a.y then
      local k = VoxelCards.key(a.x + 8, a.y + 16)
      local ok, w, h = pcall(VoxelCards.sizeOf, r, a.facing)
      if ok and w then ws[k], hs[k] = w, h end
      if a.svUp then ups[k], sits[k] = a.svUp, a.svShadow end
    end
  end
end

--- The renderer of an actor of ours that gets a card, or nil (a bird on a perch draws itself
--- through its own `draw` and names its renderer).
function VoxelCards.rendererOf(a)
  local kind = a.kind
  if kind == "wild_mon" or kind == "follower" then return a.renderer end
  if kind == "sky_perch" then return a.svRenderer end
  return nil
end

--- Allows a card this frame to each of our Pokemon whose foot point is its own.
function VoxelCards:_allowCards(actors)
  local keys = self.keys
  for k in pairs(keys) do keys[k] = nil end
  for i = 1, #actors do
    local a = actors[i]
    local x, y = tonumber(a.x), tonumber(a.y)
    if x and y then
      local k = VoxelCards.key(x + 8, y + 16)
      keys[k] = (keys[k] or 0) + 1
    end
  end
  local stamp = VoxelCards.stamp
  for i = 1, #actors do
    local a = actors[i]
    local r = VoxelCards.rendererOf(a)
    if type(r) == "table" and a.x and a.y
        and keys[VoxelCards.key(a.x + 8, a.y + 16)] == 1 then
      r._svCard = stamp
    end
  end
end

return VoxelCards
