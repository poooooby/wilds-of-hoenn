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
-- It has no API for this, so: our collectActors hook notes each of our Pokemon's drawn
-- size by its foot point (`collect`), and a wrap of its `Actors.place` (called right after
-- its capture, before the card mesh is built) puts those sizes on the records at the same
-- foot point -- its own key (x * 4, z * 4). The slot still caps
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
  return setmetatable({ mod = mod, w = {}, h = {}, wait = 0, actors = nil }, VoxelCards)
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
    A.place = function(...)
      local okL, list, count = pcall(A.records)
      if okL and type(list) == "table" then pcall(cards.fill, cards, list, count) end
      return place(...)
    end
    A._wohCards = true
  end
  self.actors = A
  return true
end

--- From the collectActors hook, after our actors are in: notes each of our Pokemon's size
--- by its foot point (actor x + 8, y + 16, as the field's billboard pass hands it on).
--- `on` = a render pipeline draws the world now (EnginePatch.cardActors).
function VoxelCards:collect(actors, on)
  local ws, hs = self.w, self.h
  for k in pairs(ws) do ws[k] = nil end
  for k in pairs(hs) do hs[k] = nil end
  if not on or type(actors) ~= "table" or not self:install() then return end
  for i = 1, #actors do
    local a = actors[i]
    local kind = a.kind
    if (kind == "wild_mon" or kind == "follower") and a.renderer and a.x and a.y then
      local ok, w, h = pcall(VoxelCards.sizeOf, a.renderer, a.facing)
      if ok and w then
        local k = VoxelCards.key(a.x + 8, a.y + 16)
        ws[k], hs[k] = w, h
      end
    end
  end
end

return VoxelCards
