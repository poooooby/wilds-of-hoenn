-- Hands the overworld sprite sheets (wild Pokemon and the follower, both styles) to
-- gen3-hd-sprites when it is installed: the field then draws them at the window's
-- resolution instead of on the game's pixel grid, so they can be any size without
-- lumpy pixels and walkers move smoothly between pixels.
--
-- A sheet's size is its species' factor (while Species Sizes is on, else 1), per style:
--   HGSS / PokeMMO  lib/HGSS_scale.lua (Wilds of Kanto Revival's table)
--   PMDCollab       lib/PMD_scale.lua
-- Both are plain dex -> size tables, edited by hand; a form key ("479-heat") sizes one form.
--
-- Without that mod, or with its Field HD option off, this does nothing and the sheets
-- are drawn exactly as before. Each sheet has its own spec table (one species, one
-- size), kept so a changed option re-sizes the sheets already loaded.
local V = ...

local HdField = {}

local function load(name)
  if V and V.require then
    local ok, value = pcall(V.require, name)
    if ok and type(value) == "table" then return value end
  end
  return nil
end
local SizeTables = { hgss = load("HGSS_scale"), pmd = load("PMD_scale") }
local SpriteSource = load("sprite_source")

HdField.speciesSizes = true  -- "Species Sizes"
local MIN_SCALE, MAX_SCALE = 0.2, 2

local specs = setmetatable({}, { __mode = "k" }) -- image -> { scale, factor, path, ... }

-- Per-frame caching. The renderers ask "is the library there, is it drawing the
-- field?" 10-30 times a frame (sizes, head heights, reflections), and every mod.find
-- builds a fresh table (Loader) plus pcalls. HdField.beginFrame() (main.lua, once per
-- field tick) advances `frame`; while it is 0 (the unit tests) nothing is cached.
HdField.frame = 0
local RECHECK_FRAMES = 60 -- a missing library is looked for again about once a second
local libCache = setmetatable({}, { __mode = "k" }) -- mod -> { ex | false, frame }
local activeCache = setmetatable({}, { __mode = "k" }) -- mod -> { on, frame }

function HdField.beginFrame()
  HdField.frame = HdField.frame + 1
end

local function findLibrary(mod)
  if not (mod and type(mod.find) == "function") then return nil end
  local ok, found = pcall(mod.find, mod, "gen3-hd-sprites")
  local ex = ok and found and found.exports
  if type(ex) ~= "table" or type(ex.tag) ~= "function" then return nil end
  return ex
end

local function library(mod)
  local frame = HdField.frame
  if frame == 0 or not mod then return findLibrary(mod) end
  local hit = libCache[mod]
  if hit and (hit[1] or frame - hit[2] < RECHECK_FRAMES) then return hit[1] or nil end
  local ex = findLibrary(mod)
  if hit then hit[1], hit[2] = ex or false, frame else libCache[mod] = { ex or false, frame } end
  return ex
end

--- Is the library's 3D Battle Scene on (battles in the overworld, WoobleView's sceneEnabled)?
function HdField.sceneOn(mod)
  local ex = library(mod)
  if not (ex and type(ex.sceneEnabled) == "function") then return false end
  local ok, on = pcall(ex.sceneEnabled)
  return ok and on == true
end

--- What a sprite sheet path is: style ("hgss" | "pmd"), art key ("479" or "479-heat"),
--- base dex number and, for PMD, the animation. nil for anything else (a portrait, an
--- unknown path). A swimming Pokemon's foam overlay (assets/pmd/foam<anim>/) reads as
--- its animation, so it is sized and pivoted exactly like the sprite it sits on.
-- path -> parsed info | false: the renderers ask for their sheet's size every frame, so a
-- path is matched once (a few hundred sheets at most); the info is shared -- read only
local parsed = {}

function HdField.parse(path)
  if type(path) ~= "string" then return nil end
  local hit = parsed[path]
  if hit ~= nil then return hit or nil end
  local info = false
  local key = path:match("/true_size18/%w+/(%d+[%w_%-]-)%-%a+%.png$")
  if key then
    info = { style = "hgss", key = key, dex = tonumber(key:match("^(%d+)")) }
  else
    local anim, pkey = path:match("^assets/pmd/(%a+)/(%d+[%w_%-]-)%-%a+%.png$")
    if anim and anim ~= "portraits" then
      local foam = anim:match("^foam(%a+)$")
      info = { style = "pmd", key = pkey, dex = tonumber(pkey:match("^(%d+)")), anim = foam or anim,
               foam = foam ~= nil or nil }
    end
  end
  parsed[path] = info
  return info or nil
end

local function lookup(tbl, info)
  if type(tbl) ~= "table" then return nil end
  local v = tbl[info.key]
  if v == nil then v = tbl[tonumber(info.key)] end
  if v == nil and info.dex then v = tbl[info.dex] end
  if type(v) == "number" and v > 0 then return v end
  return nil
end

--- The species factor of a sheet path: its style's table (HGSS_scale / PMD_scale), else
--- 1. A form is sized like its base species unless it has a form key of its own.
function HdField.speciesFactor(path)
  if not HdField.speciesSizes then return 1 end
  local info = HdField.parse(path)
  if not info then return 1 end
  return lookup(SizeTables[info.style], info) or 1
end

--- The species factor for art `key` ("479" / "479-heat" / 25) in `style` ("hgss" | "pmd"),
--- 1 with Species Sizes off. For what draws without a sheet path of its own (scene sprites,
--- the dolphins' act.scale).
function HdField.factorFor(style, key)
  if not HdField.speciesSizes or key == nil then return 1 end
  local k = tostring(key)
  return lookup(SizeTables[style], { key = k, dex = tonumber(k:match("^(%d+)")) }) or 1
end

local function scaleOf(spec)
  return math.max(MIN_SCALE, math.min(MAX_SCALE, spec.factor))
end

-- a PMD sheet stands on its baked ground point, not on the bottom centre of its cell
local function pmdPivot(mod, info)
  if not (SpriteSource and info and info.style == "pmd") then return nil end
  local ok, pmd = pcall(SpriteSource.pmdInfo, mod, tonumber(info.key) or info.key)
  local entry = ok and type(pmd) == "table" and pmd[info.anim] or nil
  if type(entry) == "table" and tonumber(entry.ax) and tonumber(entry.ay) then
    -- about the point that stands on the ground line (lib/pmd_renderer.lua groundOf): its
    -- feet, or 1 px under the shadow point -- so a resized sprite keeps its feet down
    local ay, foot = tonumber(entry.ay), tonumber(entry.foot)
    return { tonumber(entry.ax), ay + (foot and math.max(1, foot - ay) or 1) }
  end
  return nil
end

--- Tag one sheet image (from ActorRenderer.loadImage) loaded from `path`. Safe to
--- call with no library. Only sprite sheets are tagged: a portrait or any other image
--- loaded the same way is left alone.
function HdField.tag(mod, image, path, feetPivot)
  if image == nil then return false end
  if type(path) == "string" and not HdField.parse(path) then return false end
  local ex = library(mod)
  if not ex then return false end
  local info = HdField.parse(path)
  local spec = { filter = "nearest", path = path, factor = HdField.speciesFactor(path) }
  -- PMD: its ground point; an HGSS land sheet: its real feet (lib/actor_renderer.lua,
  -- the frame's empty rows under them left out)
  local pivot = pmdPivot(mod, info) or feetPivot
  if pivot then
    spec.lowPivot = pivot
  else
    spec.anchor = "feet" -- a size change keeps a Pokemon standing on its spot
  end
  spec.scale = scaleOf(spec)
  specs[image] = spec
  local ok = pcall(ex.tag, image, spec)
  return ok
end

--- Make draws of `image` through `quad` scale about (x, y) in the quad instead of the
--- sheet's ground point -- a swimming PMD sprite stands on its waterline, not its feet.
--- `scale` (optional) replaces the sheet's size for that quad: 1 for a slice that is
--- already drawn at its final size (a reflection). Needs a gen3-hd-sprites that reads
--- `quadPivots` (HdField.slicesSupported); an older one ignores it. No-op for an
--- untagged image.
function HdField.quadPivot(image, quad, x, y, scale)
  local spec = image and specs[image]
  if not (spec and quad) then return false end
  spec.quadPivots = spec.quadPivots or setmetatable({}, { __mode = "k" })
  local p = spec.quadPivots[quad]
  if not (p and p[1] == x and p[2] == y and p[3] == scale) then spec.quadPivots[quad] = { x, y, scale } end
  return true
end

--- Where the pixel (px, py) of `quad` (its own px) shows on screen when `image` was drawn
--- through it at (x, y) with scale (sx, sy) -- what gen3-hd-sprites makes of that draw:
--- the frame grown `k` times about its pivot (the quad's own pivot, else the sheet's ground
--- point, else the bottom centre of the quad for a "feet" sheet), exactly as the library
--- places it. Returns screen x, y and k (1 without the library, or for an untagged image).
--- For things that must stay on a spot of the art (lib/signature_fx.lua).
function HdField.drawnPoint(mod, image, quad, x, y, sx, sy, px, py)
  local spec = image and specs[image]
  if not (spec and HdField.active(mod)) then return x + px * sx, y + py * sy, 1 end
  local qp = spec.quadPivots and quad and spec.quadPivots[quad]
  local lpx, lpy
  if spec.anchor == "feet" and quad and not qp then
    local _, _, qw, qh = quad:getViewport()
    lpx, lpy = qw / 2, qh
  else
    local lp = qp or spec.lowPivot
    lpx, lpy = lp and lp[1] or 32, lp and lp[2] or 32
  end
  local k = (qp and qp[3]) or spec.scale or 1
  return x + (lpx + (px - lpx) * k) * sx, y + (lpy + (py - lpy) * k) * sy, k
end

--- Can `image` be drawn in slices through gen3-hd-sprites (the library is installed,
--- reads per-quad pivots and scales, and the image is tagged)? Otherwise a slice must be
--- drawn the plain way (HdField.untagged), or the library would size it twice.
function HdField.slicesSupported(mod, image)
  if not (image and specs[image]) then return false end
  local ex = library(mod)
  return ex ~= nil and type(ex.features) == "table" and ex.features.quadPivots == true
end

--- Run `fn` with `image` drawn the plain way: gen3-hd-sprites would otherwise catch
--- every draw of a tagged sheet and redraw it at window resolution about its own pivot,
--- which is wrong for a sliced, mirrored reflection (lib/reflection.lua). The tag is put
--- back right after, even when `fn` fails.
function HdField.untagged(mod, image, fn, ...)
  -- (the rest of the arguments go to `fn`: a per-frame caller needs no closure)
  local spec = image and specs[image]
  local ex = spec and library(mod)
  if not (ex and type(ex.untag) == "function") then return fn(...) end
  -- the library not drawing the field (its Field HD off, or it is inactive): a tagged
  -- image is drawn plainly anyway, so no untag / re-tag (two library calls a draw)
  if not HdField.active(mod) then return fn(...) end
  pcall(ex.untag, image)
  local ok, err = pcall(fn, ...)
  pcall(ex.tag, image, spec)
  if not ok then error(err, 0) end
end

--- Tag an image of our own that is already drawn at its final size (scale 1, never
--- re-sized by an option): it is then drawn with the tagged sprites around it instead of
--- between them. gen3-hd-sprites starts a new full-window layer after every tagged draw
--- that something untagged follows, so a grass tuft drawn plainly over each wild
--- Pokemon's feet cost one layer per Pokemon (lib/grass_cover.lua). false without the library.
function HdField.tagFixed(mod, image)
  local ex = image and library(mod)
  if not ex then return false end
  local spec = { filter = "nearest", scale = 1, factor = 1, fixed = true, anchor = "feet" }
  specs[image] = spec
  local ok = pcall(ex.tag, image, spec)
  return ok
end

local function rescale()
  for _, spec in pairs(specs) do
    if not spec.fixed then
      spec.factor = HdField.speciesFactor(spec.path)
      spec.scale = scaleOf(spec)
    end
  end
end

--- The "Species Sizes" option (on / off) -- applies to sheets already loaded too.
function HdField.setSpeciesSizes(on)
  HdField.speciesSizes = on ~= false
  rescale()
  return HdField.speciesSizes
end

local function activeNow(mod)
  local ex = library(mod)
  if not ex then return false end
  if type(ex.isActive) == "function" then
    local ok, on = pcall(ex.isActive)
    if not (ok and on) then return false end
  end
  if type(ex.enabled) == "function" then
    local ok, on = pcall(ex.enabled, "field")
    if ok and on == false then return false end
  end
  return true
end

--- Is the library there and drawing the field at full resolution right now? (Answered
--- once per frame.)
-- `HdField.cards`: a render pipeline draws the world as 3D cards (SuperVoxel69, set each tick by
-- main.lua): the library does not grow our sheets in its capture, so it counts as not drawing
-- the field (tags, drawnPoint plain) and our renderers apply the Species Sizes factor themselves
-- (HdField.scaleOfPath below), capped so the art still fits SuperVoxel69's card: 96 px wide, 72
-- above the feet (lib/voxel_cards.lua). Growth only: a sprite is never shrunk to fit.
HdField.cards = false
HdField.CARD_W, HdField.CARD_H = 96, 72
local cardArt = {} -- path -> { w, h }: its art's plain size (noted by the renderers)

--- A renderer notes the plain size of its sheet's art (px, widest facing x tallest above the
--- feet), which caps its growth in a 3D card.
function HdField.noteCardArt(path, w, h)
  if type(path) ~= "string" or not (tonumber(w) and tonumber(h)) or w <= 0 or h <= 0 then return end
  local a = cardArt[path]
  if a then a[1], a[2] = w, h else cardArt[path] = { w, h } end
end

function HdField.cardArtKnown(path)
  return path ~= nil and cardArt[path] ~= nil
end

--- The size a sheet is drawn at in a 3D card: its Species Sizes factor, a growth capped by the
--- card (no growth until its art size is noted). Pure over the noted sizes.
function HdField.cardFactor(path)
  local f = math.max(MIN_SCALE, math.min(MAX_SCALE, HdField.speciesFactor(path)))
  if f <= 1 then return f end
  local a = cardArt[path]
  if not a then return 1 end
  return math.max(1, math.min(f, HdField.CARD_W / a[1], HdField.CARD_H / a[2]))
end

local function activeCached(mod)
  local frame = HdField.frame
  if frame == 0 or not mod then return activeNow(mod) end
  local hit = activeCache[mod]
  if hit and hit[2] == frame then return hit[1] end
  local on = activeNow(mod)
  if hit then hit[1], hit[2] = on, frame else activeCache[mod] = { on, frame } end
  return on
end

function HdField.active(mod)
  if HdField.cards then return false end
  return activeCached(mod)
end

-- PANELS: a 3D pipeline that captures each actor into a box of its own size asks the renderer
-- for it (renderer:drawSize -> w, h, scale; Papermon) and stands the box up scaled by `scale`
-- in its world. There our art is drawn at its own size -- every pixel kept, nothing shrunk
-- into the 1x capture (that dropped rows and columns) -- and the Species Sizes factor goes
-- out as the scale. On while such a pipeline asked within PANEL_TICKS (a pipeline that never
-- asks -- SuperVoxel69 -- keeps the card sizing above).
HdField.PANEL_TICKS = 30
local panelAsked = nil
function HdField.notePanelAsk()
  panelAsked = HdField.frame
end
function HdField.panels()
  return HdField.cards and panelAsked ~= nil and HdField.frame - panelAsked <= HdField.PANEL_TICKS
end
function HdField.resetPanels()
  panelAsked = nil
end

--- The scale a panel pipeline stands our art up at: its Species Sizes factor (library
--- installed and on), else 1.
--- (`ownSizes`: HeartGold / SoulSilver with High Res Models on, our own pictures, no library)
HdField.ownSizes = false
function HdField.panelFactor(mod, path)
  if not (HdField.ownSizes or activeCached(mod)) then return 1 end
  return math.max(MIN_SCALE, math.min(MAX_SCALE, HdField.speciesFactor(path)))
end

-- CARD HOOK: SuperVoxel69 takes our frames as cards of their own (lib/voxel_cards.lua hand,
-- set each tick by main.lua): a card has no slot to fit, so the factor is not capped there
-- (what is measured -- marks over heads, spacing -- goes by that); a sprite it cannot take
-- (a fade, a squash, a swimmer ...) is still captured, drawn with the capped factor.
HdField.cardHook = false

--- The factor a renderer draws its sheet at in a 3D pipeline: `card` = handed over as a card.
function HdField.cardDrawFactor(mod, path, card)
  if HdField.panels() then return 1 end
  if not activeCached(mod) then return 1 end
  if card then return math.max(MIN_SCALE, math.min(MAX_SCALE, HdField.speciesFactor(path))) end
  return HdField.cardFactor(path)
end

--- How big the sheet at `path` is actually drawn (1 without the library): what a
--- caller spacing sprites out by their width has to use instead of the sheet's.
function HdField.scaleOfPath(mod, path)
  -- 3D cards: our renderers draw it at this size themselves (with the library installed and on);
  -- panels: at its own size (the pipeline scales the panel)
  if HdField.cards then
    if HdField.panels() then return 1 end
    return HdField.cardDrawFactor(mod, path, HdField.cardHook)
  end
  if not HdField.active(mod) then return 1 end
  return math.max(MIN_SCALE, math.min(MAX_SCALE, HdField.speciesFactor(path)))
end

return HdField
