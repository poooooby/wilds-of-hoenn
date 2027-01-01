-- Draws one wild Pokemon (or the follower) from a PMDCollab sheet. Same
-- actor contract as lib/actor_renderer.lua -- draw(x, y, camX, camY, facing,
-- walkPhase, stepFlip) -- but fully animated: the frame comes from an
-- animation clock walked against the per-frame durations in AnimData.xml
-- (60 Hz ticks, baked into assets/pmd/index.json by
-- tools/generate_pmd_sprites.py), not from a pose enum.
--
-- Sheets (one PNG per species per animation, "walk" and "idle"): columns =
-- animation frames, rows = DIRECTIONS in the baked order (down, right, up,
-- left -- PMD draws left itself, so nothing is mirrored). Every cell has the
-- same size and carries a transparent gutter. `ax`/`ay` is the frame's
-- ground point (PMD's shadow marker); it is placed on the tile's feet spot,
-- so differently sized sprites all stand on the tile instead of being
-- bottom- or centre-aligned by their frame.
--
-- The owner (lib/spawn_manager.lua, lib/follower_adapter.lua) calls
-- `advance(moving)` once per field tick: walking plays the Walk loop, standing
-- still plays the Idle loop, and switching restarts the loop at frame 0. A follower
-- resting on Idle's first frame is nudged onto its ground line (restLift).
local V = ...
local Config = V.require("config")
local SpriteSource = V.require("sprite_source")
local ActorRenderer = V.require("actor_renderer")
local RecallMath = V.require("recall_math")
local HdField = V.require("hd_field")
local SignatureFx = V.require("signature_fx")
local MouthBubbles = V.require("mouth_bubbles")

local PmdRenderer = {}
PmdRenderer.__index = PmdRenderer

local CELL = 16

-- The baked row order (index.json "directions").
local ROW = { down = 0, right = 1, up = 2, left = 3 }

--- Row of a facing in the baked sheets (anything unknown reads as "down").
function PmdRenderer.rowFor(facing)
  return ROW[facing] or ROW.down
end

--- Row of a facing in animation `entry`'s sheet: a one-row animation (Sleep, Eat: they have
--- no facing; index.json `rows = 1`) shows its only row whichever way it faces.
function PmdRenderer.rowIn(entry, facing)
  if type(entry) == "table" and entry.rows == 1 then return 0 end
  return ROW[facing] or ROW.down
end

--- 0-based frame column for `clock` ticks into a looping animation with the
--- given per-frame tick durations. Pure; split out for testing.
function PmdRenderer.frameAt(durations, clock)
  local total = 0
  for _, d in ipairs(durations) do total = total + d end
  if total <= 0 then return 0 end
  local t = (tonumber(clock) or 0) % total
  for i, d in ipairs(durations) do
    if t < d then return i - 1 end
    t = t - d
  end
  return 0
end

--- How far Idle's first frame is drawn RAISED (px, cell scale; negative = lowered) per
--- row, so its feet sit on the animation's ground line (`foot`) while a follower rests
--- on it: many Idle loops start on a breath that reaches lower (Charmander's, 2-3 px) or
--- higher (Sawk's, 2) than the stance the sprite is grounded by, which sat it in (or
--- over) the ground for the whole rest. Measured on the front and side rows; the back
--- row reaches lower than the front by design, so it takes the front row's value (the
--- same breath). `bottoms[row]` = frame 0's art bottom edge in that row (nil = empty).
--- nil without a foot. Pure; for testing.
function PmdRenderer.restLift(entry, bottoms)
  local foot = tonumber(entry and entry.foot)
  if not (foot and type(bottoms) == "table") then return nil end
  local out = {}
  for _, r in ipairs({ ROW.down, ROW.right, ROW.left }) do
    if bottoms[r] then out[r] = bottoms[r] - foot end
  end
  out[ROW.up] = out[ROW.down] or out[ROW.right]
  return out
end

-- [path] = restLift's table (false = unreadable)
local liftCache = {}

-- frame 0's art bottom edge per row of a baked sheet (nil when unreadable)
local function firstBottoms(mod, path, entry)
  local data, later = ActorRenderer.sheetData(mod, path)
  if not data then return nil, later end
  local w, h = data:getDimensions()
  local cw, ch = entry.cw, entry.ch
  if not (cw and ch) or cw > w then return nil end
  local bytes, byte = data:getString(), string.byte
  local out = {}
  for row = 0, math.floor(h / ch) - 1 do
    for y = ch - 1, 0, -1 do
      local base = ((row * ch + y) * w) * 4
      local hit = false
      for x = 0, cw - 1 do
        if byte(bytes, base + x * 4 + 4) > 0 then hit = true break end
      end
      if hit then out[row] = y + 1 break end
    end
  end
  return out
end

-- the sheet path of `anim` (foam = its swim band), kept per renderer: asked every draw, and
-- string.format each time was a few strings a sprite a frame
local function pathOf(self, anim, foam)
  local c = self._paths
  if not (c and c.dex == self.dex and c.shiny == self.shiny and c.info == self.info) then
    c = { dex = self.dex, shiny = self.shiny, info = self.info, sheet = {}, foam = {} }
    self._paths = c
  end
  local list = foam and c.foam or c.sheet
  local p = list[anim]
  if p == nil then
    if foam then
      p = SpriteSource.pmdFoamPath(self.info, anim, self.dex, self.shiny) or false
    else
      p = SpriteSource.pmdPath(self.info, anim, self.dex, self.shiny) or false
    end
    list[anim] = p
  end
  return p or nil
end
PmdRenderer._pathOf = pathOf

--- Per row of a baked sheet (`bytes` = its RGBA, `w` x `h`, `cw` x `ch` cells, `durations` =
--- the frames' ticks): the bottom edge that row's frames show most of the time -- the bake's
--- `foot` rule (the median of the frames' bottom edges, each weighted by how long it is held),
--- for one facing. PMD grounds a species on one `foot` for all four facings, and a big one's
--- back view reaches well below it (Lugia's Walk 14 px, Groudon's Idle 7): drawn as baked it
--- hung below the player's feet. `[row] = bottom` (cell px; nil for an empty row). Each cell
--- is scanned from its bottom up, so only its empty bottom rows are read. Pure; for testing.
function PmdRenderer.rowFeetFrom(bytes, w, h, cw, ch, durations)
  if not (cw and ch) or cw <= 0 or ch <= 0 or cw > w then return nil end
  local byte = string.byte
  local cols = math.floor(w / cw)
  if type(durations) == "table" and #durations > 0 then cols = math.min(cols, #durations) end
  local out = {}
  for row = 0, math.floor(h / ch) - 1 do
    local list, total = {}, 0
    for col = 0, cols - 1 do
      local bottom
      for y = ch - 1, 0, -1 do
        local base = ((row * ch + y) * w + col * cw) * 4
        for x = 0, cw - 1 do
          if byte(bytes, base + x * 4 + 4) > 0 then bottom = y + 1 break end
        end
        if bottom then break end
      end
      if bottom then
        local t = durations and tonumber(durations[col + 1]) or 1
        if not t or t <= 0 then t = 1 end
        list[#list + 1] = { bottom, t }
        total = total + t
      end
    end
    if #list > 0 then
      table.sort(list, function(a, b) return a[1] < b[1] end)
      local seen, lo, hi = 0, nil, nil
      for _, e in ipairs(list) do
        seen = seen + e[2]
        if not lo and seen * 2 >= total then lo = e[1] end
        if seen * 2 > total then hi = e[1] break end
      end
      out[row] = (lo + (hi or lo)) / 2
    end
  end
  return out
end

--- How far (px, as drawn) a row whose frames stand on `rowFoot` (cell px) is raised so its
--- feet are not below the player's: the anchor (ay) is placed by groundOf, and the art --
--- grown `k` times about that anchor by gen3-hd-sprites -- reaches (rowFoot - ay) * s * k
--- below it. Only ever up (a row standing higher keeps its stance). Pure; for testing.
function PmdRenderer.liftOf(entry, rowFoot, s, k)
  local ay, foot = tonumber(entry and entry.ay), tonumber(entry and entry.foot)
  rowFoot = tonumber(rowFoot)
  if not (ay and foot and rowFoot) then return 0 end
  s = s or 1
  return math.max(0, (rowFoot - ay) * s * (k or 1) - math.max(1, foot - ay) * s)
end

-- [path] = rowFeetFrom's table (false = unreadable)
local rowFeetCache = {}

--- Px (as drawn, at scale `s`) the art of `entry` (sheet `path`) is raised facing `row`, so a
--- big Pokemon's back view does not hang below the player's feet (rowFeetFrom / liftOf). Read
--- from the sheet's pixels once per sheet. 0 for a one-row animation (no facing: its own
--- foot is its row's) or when unreadable.
function PmdRenderer:rowLift(entry, path, row, s)
  if type(entry) ~= "table" or entry.rows == 1 or not path then return 0 end
  local feet = rowFeetCache[path]
  if feet == nil then
    feet = false
    local data, later = ActorRenderer.sheetData(self.mod, path)
    if later then return 0 end -- (read next frame: no shard decode left this one)
    if data then
      local w, h = data:getDimensions()
      feet = PmdRenderer.rowFeetFrom(data:getString(), w, h, entry.cw, entry.ch, entry.durations) or false
    end
    rowFeetCache[path] = feet
  end
  if not feet then return 0 end
  return PmdRenderer.liftOf(entry, feet[row], s, HdField.scaleOfPath(self.mod, path) or 1)
end

-- the sheets a Pokemon shows first: standing, then walking
local PREFETCH_ANIMS = { "idle", "walk" }

--- Loads this Pokemon's Idle and Walk sheets ahead of its first draw (and the foam band
--- when it swims), measuring each one's feet line while its pixels are at hand
--- (lib/sprite_prefetch.lua): true when done, false when the rest has to wait for a
--- later frame (ActorRenderer.prefetchImage keeps to one shard decode a frame).
function PmdRenderer:prefetch()
  for _, anim in ipairs(PREFETCH_ANIMS) do
    local entry = self.info and self.info[anim]
    local path = type(entry) == "table" and pathOf(self, anim) or nil
    if path then
      local image, later = ActorRenderer.prefetchImage(self.mod, path)
      if later then return false end
      if image and entry.rows ~= 1 and rowFeetCache[path] == nil then
        self:rowLift(entry, path, 0, 1)
        if rowFeetCache[path] == nil then return false end
      end
      if self.swimming then
        local foam = pathOf(self, anim, true)
        if foam then
          local _, laterFoam = ActorRenderer.prefetchImage(self.mod, foam)
          if laterFoam then return false end
        end
      end
    end
  end
  return true
end

--- The most any row of `anim` is raised (rowLift), at scale `s`.
function PmdRenderer:maxRowLift(anim, s)
  local entry = self.info and self.info[anim]
  if type(entry) ~= "table" or entry.rows == 1 then return 0 end
  local path = pathOf(self, anim)
  local best = 0
  for row = 0, 3 do
    local l = self:rowLift(entry, path, row, s)
    if l > best then best = l end
  end
  return best
end

--- Px (cell scale) Idle's first frame is raised facing `row` while resting, x the ease
--- (`restEase`, 1 while held, eased to 0 once the loop plays). Measured once per sheet,
--- and only for a renderer that rests (a follower): 0 otherwise.
function PmdRenderer:restOffset(row)
  local ease = tonumber(self.restEase) or 0
  if ease <= 0 or self.anim ~= "idle" then return 0 end
  local entry = self.info and self.info.idle
  if type(entry) ~= "table" then return 0 end
  local path = pathOf(self, "idle")
  if not path then return 0 end
  local lift = liftCache[path]
  if lift == nil then
    local bottoms, later = firstBottoms(self.mod, path, entry)
    if later then return 0 end -- (read next frame: no shard decode left this one)
    lift = bottoms and PmdRenderer.restLift(entry, bottoms) or false
    liftCache[path] = lift
  end
  return lift and (lift[row] or 0) * ease or 0
end

--- How far the art reaches from its anchor column (`ax`) the way a SIDE row faces, over
--- every frame of that row: `right` = past the anchor to the right, `left` = to the left.
--- `bytes` = RGBA rows of a `w`-wide sheet of `cw` x `ch` cells. nil for an empty row.
--- Pure (tested).
function PmdRenderer.sideReachFrom(bytes, w, cw, ch, row, ax, facing)
  local byte = string.byte
  local x0, x1
  for col = 0, math.floor(w / cw) - 1 do
    for y = 0, ch - 1 do
      local base = ((row * ch + y) * w + col * cw) * 4
      for x = 0, cw - 1 do
        if byte(bytes, base + x * 4 + 4) > 0 then
          if not x0 or x < x0 then x0 = x end
          if not x1 or x > x1 then x1 = x end
        end
      end
    end
  end
  if not x0 then return nil end
  if facing == "right" then return x1 + 1 - ax end
  return ax - x0
end

-- The art measurements below are asked several times a frame (headLift / headLiftNow /
-- frontReach): cached by path, then by a number, so a lookup builds no string.
local function perPath(cache, path)
  local per = cache[path]
  if not per then
    per = {}
    cache[path] = per
  end
  return per
end

-- [path][row] = reach in cell px (false = unreadable)
local reachCache = {}

--- How far (px, as drawn) the art it is showing -- Idle at rest, else Walk -- reaches
--- ahead of the tile's centre facing left or right: the head or snout a follower spaces
--- itself by (side views are seldom centred on their anchor; a walk can lean forward --
--- Lugia's reaches 31 px, its upright Idle 20). nil when the pixels cannot be read or for
--- up / down.
function PmdRenderer:frontReach(facing)
  if facing ~= "left" and facing ~= "right" then return nil end
  local anim = (self.anim == "idle" and type(self.info and self.info.idle) == "table") and "idle" or "walk"
  local entry = self.info and self.info[anim]
  if type(entry) ~= "table" or not (entry.cw and entry.ch and entry.ax) then return nil end
  local path = pathOf(self, anim)
  if not path then return nil end
  local row = PmdRenderer.rowFor(facing)
  local per = perPath(reachCache, path)
  local reach = per[row]
  if reach == nil then
    reach = false
    local data, later = ActorRenderer.sheetData(self.mod, path)
    if later then return nil end -- (read next frame: no shard decode left this one)
    if data then
      local w = data:getDimensions()
      reach = PmdRenderer.sideReachFrom(data:getString(), w, entry.cw, entry.ch, row, entry.ax, facing) or false
    end
    per[row] = reach
  end
  if not reach then return nil end
  return reach * PmdRenderer.scaleOf(self.info) * self:hdScale()
end

-- [path] = { its back view's outline from below } (false = unreadable)
local outlineCache = {}

--- The outline from below of its back view in the animation it shows (Idle at rest, else
--- Walk), the px column on its middle and the size it is drawn at: lib/eave_duck.lua `rise`.
--- nil when unreadable.
function PmdRenderer:upOutline()
  local anim = (self.anim == "idle" and type(self.info and self.info.idle) == "table") and "idle" or "walk"
  local entry = self.info and self.info[anim]
  if type(entry) ~= "table" or not (entry.cw and entry.ch and entry.ax) then return nil end
  local path = pathOf(self, anim)
  if not path then return nil end
  local low = outlineCache[path]
  if low == nil then
    local data, later = ActorRenderer.sheetData(self.mod, path)
    if later then return nil, nil, nil, true end -- (read next frame: no shard decode left this one)
    low = false
    if data then
      local w = data:getDimensions()
      local y = PmdRenderer.rowIn(entry, "up") * entry.ch
      local cells = {}
      for col = 0, math.floor(w / entry.cw) - 1 do cells[#cells + 1] = { col * entry.cw, y } end
      low = V.require("eave_duck").outline(data:getString(), w, entry.cw, entry.ch, cells) or false
    end
    outlineCache[path] = low
  end
  if not low then return nil end
  return low, entry.ax, PmdRenderer.scaleOf(self.info) * self:hdScale()
end

--- Screen position (integer pixels) of the top-left of a cell so its ground
--- point lands on the tile's feet spot: horizontal centre of the 16px tile,
--- `groundY` px below the tile's top edge. `sx, sy` = tile top-left on
--- screen. Pure; split out for testing without love.graphics.
function PmdRenderer.placement(entry, scale, groundY, sx, sy, anchorY)
  local gx, gy = sx + CELL / 2, sy + groundY
  return math.floor(gx - entry.ax * scale + 0.5), math.floor(gy - (anchorY or entry.ay) * scale + 0.5)
end

--- How far below the tile's top edge an animation's anchor (ay) is placed, at `scale`, so
--- its art stands on the ground like HGSS art and the player: the tile's bottom edge
--- (Config.PMD_FEET_Y, the player's feet) under the art's feet (the bake's `foot`: the
--- bottom edge it rests on most of the time).
--- Art that reaches below its shadow point -- a walker's front hooves -- puts that foot
--- line on the edge; anything else (feet on the shadow, or a flyer hovering above it)
--- puts the shadow point 1 px above it, so a hover is kept. Pure; for testing.
function PmdRenderer.groundOf(entry, scale)
  local feetY = Config.PMD_FEET_Y or 15
  local ay, foot = tonumber(entry and entry.ay), tonumber(entry and entry.foot)
  if not (ay and foot) then return feetY - 1 end
  return feetY - math.max(1, foot - ay) * (scale or 1)
end

--- The species' scale as drawn: global PMD_SCALE, x the baked true-size scale
--- only when Config.PMD_TRUE_SIZE is on (off by default).
function PmdRenderer.scaleOf(info)
  local species = Config.PMD_TRUE_SIZE and tonumber(info and info.scale) or 1
  return (Config.PMD_SCALE or 1) * species
end

--- Visible size in px of a Walk cell's content at the drawn scale (the cell
--- minus its baked gutter) -- used to space the follower out.
function PmdRenderer.contentSize(info, extra)
  local walk = info and info.walk
  if not walk then return 0, 0 end
  local scale = PmdRenderer.scaleOf(info) * (tonumber(extra) or 1)
  local g = 2 * (info.gutter or 2)
  return math.max(0, walk.cw - g) * scale, math.max(0, walk.ch - g) * scale
end

--- Smoothstep: eases the recall so it starts and ends gently.
PmdRenderer.ease = RecallMath.ease

--- Where a recalled follower is drawn. `recall` runs 1 (out, at its own tile
--- fx, fy) to 0 (inside the player at px, py); it slides toward the player
--- and rises `lift` px toward their body as it shrinks. Returns the tile
--- top-left (world px) and the scale multiplier. Pure; for testing.
PmdRenderer.recallBlend = RecallMath.blend

function PmdRenderer.new(mod, dex, shiny, info)
  return setmetatable({
    mod = mod, dex = dex, shiny = shiny and true or false, info = info,
    isPmd = true, silhouette = false,
    anim = "idle", clock = 0,
    idleDelay = 0, idleHold = 0, -- see advance()
    idleSpeed = 1,               -- Idle clock rate (the follower slows it)
    pushX = 0, pushY = 0,        -- cosmetic offset in px (follower spacing)
    recall = 1,                  -- 1 = out, 0 = shrunk into the player (follower, surfing)
    recallX = nil, recallY = nil, -- the player's world px the follower shrinks into
    swimming = false,            -- on water: cut off at the waterline with foam (see draw)
  }, PmdRenderer)
end

--- Tick a walking step should start at. PMD walks are four frames Base, A,
--- Base, B (durations e.g. 6, 10, 6, 10). One tile step is 16 ticks, so a
--- step plays A then Base (start = end of the first Base) or B then Base
--- (start = end of the second Base): the sprite always LANDS on a Base frame
--- (feet together) and flows straight into the Idle pose, instead of
--- freezing on a spread-feet frame and snapping when the step ends. Any
--- other frame count has no such structure and starts at 0.
function PmdRenderer.stepStart(durations, isB)
  if #durations ~= 4 then return 0 end
  if isB then return durations[1] + durations[2] + durations[3] end
  return durations[1]
end

--- A walk with one frame (no Walk upstream, a one-frame Idle standing in): the
--- step faked from that still frame. Pure: `clock` = the Walk clock, `sign` = 1 / -1
--- for the step the walk started on. Returns lift (px up), scaleY / scaleX multipliers
--- (stretched mid-step, squashed on landing) and the sway (px, + = right) of a
--- front / back view.
function PmdRenderer.fakeStep(clock, sign, cfg)
  cfg = cfg or Config.PMD_FAKE_STEP or {}
  local period = cfg.period or 16
  local n = math.floor(clock / period)
  local p = (clock - n * period) / period
  local up = math.sin(math.pi * p) -- 0 at each footfall, 1 mid-step
  local k = (cfg.stretch or 0) * (2 * up - 1)
  local side = (n % 2 == 0) and (sign or 1) or -(sign or 1)
  return (cfg.lift or 0) * up, 1 + k, 1 - k * (cfg.widen or 0), (cfg.sway or 0) * up * side
end

--- One field tick. Walk plays while `moving`, Idle otherwise. Each time a
--- step begins from standing, Walk alternates between the A step and the B
--- step (Base->A->Base, then Base->B->Base, ...); continuous walking just
--- keeps the clock running, which crosses from one step to the next on the
--- same boundary. Idle always restarts from its first frame.
function PmdRenderer:advance(moving)
  local want = moving and "walk" or "idle"
  -- A walker that is "not moving" for a tick or two between one step and the
  -- next (a follower waiting for the player's next step, a wild Pokemon chaining
  -- steps) must not drop to the Idle pose and snap back: keep walking for a few
  -- ticks after it stops.
  if moving then
    self.stoppedFor = 0
  elseif self.anim == "walk" then
    self.stoppedFor = (self.stoppedFor or 0) + 1
    if self.stoppedFor <= (Config.PMD_WALK_LINGER or 0) then want = "walk" end
  end
  if want ~= self.anim then
    self.anim = want
    -- (`idleOffset`: a group member starts its Idle loop at its own point, out of step)
    self.clock = (want == "idle") and (self.idleOffset or 0) or 0
    -- `idleDelay` (the follower sets it): after stopping, rest on the Idle
    -- loop's first frame this many ticks before the loop starts playing.
    self.idleHold = (want == "idle") and (self.idleDelay or 0) or 0
    self.restEase = self.idleHold > 0 and 1 or 0
    if want == "walk" then
      local walk = self.info and self.info.walk
      if walk and walk.durations then
        self.clock = PmdRenderer.stepStart(walk.durations, self.nextStepIsB)
      end
      self.fakeSign = self.nextStepIsB and -1 or 1
      self.nextStepIsB = not self.nextStepIsB
    end
    return
  end
  if want == "idle" and self.idleHold > 0 then
    self.idleHold = self.idleHold - 1
    self.restEase = 1
    return
  end
  -- the rest is over: ease the nudge out (while frame 0 still shows) instead of snapping
  local ease = tonumber(self.restEase) or 0
  if ease > 0 then self.restEase = math.max(0, ease - 1 / (Config.PMD_REST_EASE_TICKS or 12)) end
  local step = (want == "walk") and (Config.PMD_WALK_SPEED or 1) * (self.walkMul or 1) or (self.idleSpeed or 1)
  self.clock = self.clock + step
end

--- One field tick of a named animation ("attack", "hurt", ...) instead of
--- Walk / Idle -- the overworld fights. A species with no such sheet gets a
--- rapid Idle in its place, so every Pokemon has something to show.
--- `fallback` (default a rapid Idle): the animation shown when the species has no
--- `anim` sheet, at `speed` (flying falls back to Walk, which for most birds is a flap).
function PmdRenderer:advanceAs(anim, speed, fallback)
  local want = (self.info and self.info[anim]) and anim or nil
  local rate = speed or 1
  if not want then
    if fallback and self.info and self.info[fallback] then
      want = fallback
    else
      want, rate = "idle", rate * 3
    end
  end
  if want ~= self.anim then
    self.anim, self.clock, self.idleHold = want, 0, 0
  end
  self.restEase = 0
  self.clock = self.clock + rate
  if PmdRenderer.ONCE[want] then
    -- played once and held on its last frame; a negative `speed` plays it back to frame 0
    -- (sitting down -> getting up again)
    local total = PmdRenderer.animTicks(self.info, want)
    if self.clock >= total then self.clock = math.max(0, total - 0.001) end
    if self.clock < 0 then self.clock = 0 end
  end
end

--- Animations played once and held on their last frame (a Pokemon keeling over, sitting
--- down, looking up, leaping off), not looped.
PmdRenderer.ONCE = { faint = true, sit = true, lookup = true, leapforth = true }

--- Ticks one run of `anim` takes (the sum of its frame durations); 0 without it.
function PmdRenderer.animTicks(info, anim)
  local entry = info and info[anim]
  if type(entry) ~= "table" then return 0 end
  local total = entry._ticks
  if not total then
    total = 0
    for _, d in ipairs(entry.durations or {}) do total = total + d end
    entry._ticks = total
  end
  return total
end

--- The way a Pokemon must face for `anim` to read right: "up" for the one-row back views
--- (Sit, LookUp, most LeapForths -- index.json `facing`), nil when any facing works.
function PmdRenderer.facingOf(info, anim)
  local entry = info and info[anim]
  return type(entry) == "table" and entry.facing or nil
end

--- Holds the first frame of Idle, not playing it (a perched bird with its wings folded).
function PmdRenderer:holdIdle()
  self.anim, self.clock, self.idleHold, self.restEase = "idle", 0, 0, 0
end

--- The size gen3-hd-sprites draws this sprite at on top of its own (its Species
--- Sizes factor, lib/hd_field.lua); 1 without that mod.
function PmdRenderer:hdScale()
  local path = pathOf(self, "walk")
  if HdField.cards then self:noteCardArt() end
  return path and HdField.scaleOfPath(self.mod, path) or 1
end

--- In a 3D card (HdField.cards): notes its plain art size (its Walk cell's content at its
--- true-size scale), which caps how far its Species Sizes factor grows it there.
function PmdRenderer:noteCardArt()
  local path = pathOf(self, "walk")
  if not path or HdField.cardArtKnown(path) then return end
  HdField.noteCardArt(path, PmdRenderer.contentSize(self.info, 1))
end

--- The art's box and scale for a 3D pipeline (Papermon): see ActorRenderer.boxOf.
function PmdRenderer:drawSize(facing)
  return ActorRenderer.boxOf(self, pathOf(self, "walk"), facing)
end

--- The scale a panel pipeline stands this art up at (lib/hd_field.lua panelFactor).
function PmdRenderer:panelFactor()
  return HdField.panelFactor(self.mod, pathOf(self, "walk"))
end

--- Visible height in px of the sprite as drawn (for things floating above it).
function PmdRenderer:visualHeight()
  local _, h = PmdRenderer.contentSize(self.info, self:hdScale())
  return h
end

--- How far above the tile's bottom edge the art reaches at its highest over Walk and
--- Idle (px, as drawn, gen3-hd-sprites' size included): where things floating over it
--- (the Sweet Scent hearts) start, so no frame of either animation covers them. The
--- anchor (ay, or the waterline while swimming) sits `groundY` below the tile's top,
--- and the bake's `top` is the highest row any frame reaches. Falls back to the
--- visible height for an index without `top`.
--- `anims` (optional): the animations to measure instead of Walk and Idle (a Pokemon asleep
--- lies lower: lib/local_scenes.lua's zzz sit over its Sleep pose).
local HEAD_ANIMS = { "walk", "idle" }
function PmdRenderer:headLift(anims)
  local s = PmdRenderer.scaleOf(self.info) * self:hdScale()
  local best
  for _, anim in ipairs(anims or HEAD_ANIMS) do
    local entry = self.info and self.info[anim]
    local top = entry and tonumber(entry.top)
    if top then
      local anchor, groundY = tonumber(entry.ay), PmdRenderer.groundOf(entry, s)
      if self.swimming then
        local _, band = PmdRenderer.cropHeight(entry)
        if band then anchor, groundY = band, Config.PMD_SWIM_Y or 18 end
      end
      if anchor then
        local lift = CELL - groundY + (anchor - top) * s
        -- a raised facing (rowLift) takes its head up with it: each row's own highest point
        -- plus its own lift (the tallest row is seldom the raised one)
        if not self.swimming then
          local raised = self:_raisedHead(anim, entry, anchor, groundY, s)
          if raised then lift = raised end
        end
        if not best or lift > best then best = lift end
      end
    end
  end
  return best or self:visualHeight()
end

-- [path][col * 8 + row] = the top row of that cell's art (false = empty / unreadable;
-- a sheet has at most 8 rows)
local cellTopCache = {}

-- the top row of cell (col, row) of a baked sheet with `entry`'s cell size, read once
local function cellTopOf(mod, path, entry, col, row)
  local per = perPath(cellTopCache, path)
  local key = col * 8 + row
  local hit = per[key]
  if hit ~= nil then return hit or nil end
  per[key] = false
  local data, later = ActorRenderer.sheetData(mod, path)
  if not data then
    if later then per[key] = nil end -- (next frame: no shard decode left this one)
    return nil
  end
  local w, h = data:getDimensions()
  local cw, ch = entry.cw, entry.ch
  if not (cw and ch) or (col + 1) * cw > w or (row + 1) * ch > h then return nil end
  local bytes, byte = data:getString(), string.byte
  for y = 0, ch - 1 do
    local base = ((row * ch + y) * w + col * cw) * 4
    for x = 0, cw - 1 do
      if byte(bytes, base + x * 4 + 4) > 0 then
        per[key] = y
        return y
      end
    end
  end
  return nil
end

-- [path][row] = the median top of that row's frames (false = unreadable)
local rowTopCache = {}

-- the median of the art tops of row `row`'s frames (an idle bounce or a wing beat goes up and
-- down: the middle of it is where its head usually is)
local function rowTopOf(mod, path, entry, row)
  local per = perPath(rowTopCache, path)
  local hit = per[row]
  if hit ~= nil then return hit or nil end
  local tops, missing = {}, false
  for col = 0, #(entry.durations or { 1 }) - 1 do
    local t = cellTopOf(mod, path, entry, col, row)
    if t then
      tops[#tops + 1] = t
    elseif cellTopCache[path][col * 8 + row] == nil then
      missing = true -- (its sheet is still loading: no answer kept, asked again next time)
    end
  end
  if missing then return nil end
  if #tops == 0 then
    per[row] = false
    return nil
  end
  table.sort(tops)
  local m = tops[math.floor((#tops + 1) / 2)]
  per[row] = m
  return m
end

-- [path][row] = the highest any frame of that row reaches (false = empty / unreadable)
local rowMinCache = {}

-- the highest any frame of `row` reaches (cell px; nil = empty / unreadable). Kept once every
-- frame was read (a frame still waiting for its sheet is asked again next time).
local function rowMinTop(mod, path, entry, row)
  local per = perPath(rowMinCache, path)
  local hit = per[row]
  if hit ~= nil then return hit or nil end
  local best, missing = nil, false
  for col = 0, #(entry.durations or { 1 }) - 1 do
    local t = cellTopOf(mod, path, entry, col, row)
    if t then
      if not best or t < best then best = t end
    elseif cellTopCache[path][col * 8 + row] == nil then
      missing = true
    end
  end
  if not missing then per[row] = best or false end
  return best
end

--- headLift for `anim` when some facing is raised (rowLift): the highest of each row's own
--- reach plus its own lift. nil when no row is raised (or the pixels cannot be read): the
--- bake's `top` then stands.
function PmdRenderer:_raisedHead(anim, entry, anchor, groundY, s)
  if type(entry) ~= "table" or entry.rows == 1 then return nil end
  local base = PmdRenderer.scaleOf(self.info)
  if self:maxRowLift(anim, base) <= 0 then return nil end
  local path = pathOf(self, anim)
  local best
  for row = 0, 3 do
    local top = rowMinTop(self.mod, path, entry, row)
    if top then
      local h = CELL - groundY + (anchor - top) * s + self:rowLift(entry, path, row, base)
      if not best or h > best then best = h end
    end
  end
  return best
end

--- How high its head is now, above its tile's bottom, as drawn: the middle of where the
--- frames of the animation and facing it shows now reach (read from the pixels once) -- not
--- the tallest pose of all, as headLift, and steady while it animates (a mark over it would
--- hop with every frame). Where a mark over its head goes ("!", "?", hearts, z's, a label).
--- headLift until it has been drawn.
function PmdRenderer:headLiftNow()
  local anim, path = self._drawnAnim, self._drawnPath
  local entry = anim and self.info and self.info[anim]
  local top = type(entry) == "table" and path and rowTopOf(self.mod, path, entry, self._drawnRow or 0)
  if not top then return self:headLift() end
  local s = PmdRenderer.scaleOf(self.info) * self:hdScale()
  local anchor, groundY = tonumber(entry.ay), PmdRenderer.groundOf(entry, s)
  if self.swimming then
    local _, band = PmdRenderer.cropHeight(entry)
    if band then anchor, groundY = band, Config.PMD_SWIM_Y or 18 end
  end
  if not anchor then return self:headLift() end
  local raised = self.swimming and 0
    or self:rowLift(entry, path, self._drawnRow or 0, PmdRenderer.scaleOf(self.info))
  return CELL - groundY + (anchor - top) * s + raised
end

--- Rows of a cell drawn while swimming: `body` = the sheet's own rows down to the top
--- of the foam bowl, `band` = the band sheet's rows down to the bowl's bottom (the baked
--- waterline; everything below is under water), both clamped to the cell. nil when the
--- animation has no waterline (drawn whole). Pure; for testing.
function PmdRenderer.cropHeight(entry)
  local w = type(entry) == "table" and tonumber(entry.waterline)
  if not w then return nil end
  local band = math.max(1, math.min(entry.ch, math.floor(w)))
  local body = math.max(1, band - math.max(0, math.floor(tonumber(entry.bowl) or 0)))
  return body, band
end

--- True when this species' art can be drawn swimming (the bake gave Walk a waterline).
function PmdRenderer:canSwim()
  return PmdRenderer.cropHeight(self.info and self.info.walk) ~= nil
end

local quadCache = {} -- [path] = { [(row * cols + col) * 1024 + height] = quad }

-- a sub-rectangle of a sheet (cached per path and rectangle)
local partCache = setmetatable({}, { __mode = "k" })
local function partQuad(path, image, x, y, w, h)
  local per = partCache[image]
  if not per then per = {} partCache[image] = per end
  local key = ((x * 4096 + y) * 256 + w) * 256 + h
  local q = per[key]
  if q then return q end
  if not (love and love.graphics and love.graphics.newQuad) then return nil end
  local iw, ih = image:getDimensions()
  q = love.graphics.newQuad(x, y, w, h, iw, ih)
  per[key] = q
  return q
end

local function quadFor(path, image, entry, col, row, height)
  local perPath = quadCache[path]
  if not perPath then perPath = {} quadCache[path] = perPath end
  height = height or entry.ch
  local key = (row * entry.cols + col) * 1024 + height
  local q = perPath[key]
  if q then return q end
  if not (love and love.graphics and love.graphics.newQuad) then return nil end
  local iw, ih = image:getDimensions()
  q = love.graphics.newQuad(col * entry.cw, row * entry.ch, entry.cw, height, iw, ih)
  perPath[key] = q
  return q
end

--- The frame this sprite would draw at world (x, y), for its water reflection
--- (lib/reflection.lua): mirrored about its feet, or a swimmer's waterline, at the size
--- it is shown at (gen3-hd-sprites included). nil while it is shrunk, sinking or a
--- silhouette.
-- `out` (optional): a table to fill instead of a new one (the callers keep one per sprite)
function PmdRenderer:reflectionGeometry(x, y, facing, _walkPhase, out)
  if self.silhouette or (self.recall or 1) < 1 then return nil end
  local act = self.act
  if act and act.facing then facing = act.facing end
  if act and (tonumber(act.sink) or 0) > 0 then return nil end
  local entry = self.info[self.anim]
  if type(entry) ~= "table" then return nil end
  local path = pathOf(self, self.anim)
  local image = path and ActorRenderer.drawImage(self.mod, path)
  if not image then return nil end
  local col = PmdRenderer.frameAt(entry.durations, self.clock)
  local row = PmdRenderer.rowIn(entry, facing)
  local _, band
  if self.swimming then _, band = PmdRenderer.cropHeight(entry) end
  local anchorY = band or entry.ay
  local scale = PmdRenderer.scaleOf(self.info)
  local dx, dy
  if band then
    dx, dy = PmdRenderer.placement(entry, scale, Config.PMD_SWIM_Y or 18, x, y, band)
  else
    dx, dy = PmdRenderer.placement(entry, scale, PmdRenderer.groundOf(entry, scale), x, y)
  end
  local rest = band and 0 or (self:restOffset(row) * scale + self:rowLift(entry, path, row, scale))
  dx, dy = dx + math.floor(self.pushX + 0.5), dy + math.floor(self.pushY - rest + 0.5)
  if act then dx, dy = dx + math.floor((act.dx or 0) + 0.5), dy + math.floor((act.dy or 0) + 0.5) end
  -- gen3-hd-sprites grows it about that same point
  local px, py = dx + entry.ax * scale, dy + anchorY * scale
  local s = scale * (HdField.scaleOfPath(self.mod, path) or 1)
  local g = out or {}
  g.mod, g.image = self.mod, image
  g.qx, g.qy, g.qw, g.rows = col * entry.cw, row * entry.ch, entry.cw, anchorY
  g.left, g.mirror, g.sx, g.sy = px - entry.ax * s, py, s, s
  g.alpha = ActorRenderer.alphaOf(self)
  return g
end

function PmdRenderer:draw(x, y, camX, camY, facing, _walkPhase, _stepFlip)
  -- a follower action scene (lib/follower_actions.lua) overrides the facing
  -- and slides the sprite by a cosmetic pixel offset
  local act = self.act
  if act and act.facing then facing = act.facing end
  local anim = self.anim
  local entry = self.info[anim]
  if type(entry) ~= "table" then return end
  local path = pathOf(self, anim)
  if not path then return end
  local image = ActorRenderer.drawImage(self.mod, path)
  if not image then
    -- its sheet waits for the next frame's loading budget: the one shown last frame meanwhile
    local last = self._drawnAnim
    entry = last and last ~= anim and self.info[last]
    if type(entry) ~= "table" then return end
    anim = last
    path = pathOf(self, anim)
    image = path and ActorRenderer.cachedImage(path)
    if not image then return end
  end
  self._drawnAnim = anim
  local col = PmdRenderer.frameAt(entry.durations, self.clock)
  local row = PmdRenderer.rowIn(entry, facing)
  self._drawnPath, self._drawnRow = path, row -- (headLiftNow)
  -- swimming: the sheet cut off at the top of the foam bowl, the band sheet (the bowl
  -- and the body inside it) drawn right after with the same transform
  local crop, bandCrop
  if self.swimming then crop, bandCrop = PmdRenderer.cropHeight(entry) end
  local foamImage, foamQuad
  if crop then
    local foamPath = pathOf(self, anim, true)
    foamImage = foamPath and ActorRenderer.drawImage(self.mod, foamPath)
    foamQuad = foamImage and quadFor(foamPath, foamImage, entry, col, row, bandCrop)
    if not foamQuad then crop = bandCrop end -- no band art: a straight cut at the waterline
  end
  -- only part of it showing, standing in the trees (a Tropius's head above them,
  -- lib/local_scenes.lua): `act.clip` = the box of the cell shown ({x0, y0, x1, y1}, cell px;
  -- default the whole art, top to feet), `act.reveal` = how much of the box, top down. The
  -- box's cut edge stands on the ground point, below the art's own x anchor.
  local reveal = (not crop) and act and tonumber(act.reveal) or nil
  local part, partOx, partOy
  if reveal then
    if reveal <= 0 then return end
    local box = act.clip or { 0, tonumber(entry.top) or 0, entry.cw, tonumber(entry.ay) or entry.ch }
    local x0, y0 = math.max(0, box[1]), math.max(0, box[2])
    local x1, y1 = math.min(entry.cw, box[3]), math.min(entry.ch, box[4])
    local rows = math.max(1, math.floor(math.min(1, reveal) * (y1 - y0) + 0.5))
    part = partQuad(path, image, col * entry.cw + x0, row * entry.ch + y0, x1 - x0, rows)
    if not part then return end
    partOx, partOy = entry.ax - x0, rows
    HdField.quadPivot(image, part, partOx, partOy)
  end
  local quad = quadFor(path, image, entry, col, row, crop)
  if not quad then return end
  if crop then
    -- it stands on its waterline, and gen3-hd-sprites grows it about that point too
    HdField.quadPivot(image, quad, entry.ax, bandCrop)
    if foamQuad then HdField.quadPivot(foamImage, foamQuad, entry.ax, bandCrop) end
  end

  -- global tuning x this species' true-size scale (baked into the index)
  local scale = PmdRenderer.scaleOf(self.info)
  -- recalled into the player (surfing): shrink, slide toward them, flush red
  local tint
  local recall = self.recall
  if recall ~= nil and recall < 1 then
    if recall <= 0.02 then return end -- fully inside
    local mul
    if self.recallX and self.recallY then
      x, y, mul = PmdRenderer.recallBlend(recall, x, y, self.recallX, self.recallY, Config.PMD_RECALL_LIFT)
    else
      mul = PmdRenderer.ease(recall)
    end
    scale = scale * mul
    tint = 0.55 + 0.45 * mul
  end
  -- a flying Pokemon high up is drawn bigger (lib/sky_draw.lua), grown about its ground point
  local grow = act and tonumber(act.scale)
  if grow and grow > 0 then scale = scale * grow end
  if self._sigKey ~= self.dex then
    self._sigKey, self._sigSpec = self.dex, SignatureFx.specFor(self.dex) or false
  end
  -- a 3D card (SuperVoxel69): its Species Sizes factor, which gen3-hd-sprites does not apply
  -- there, grown about its ground point here: uncapped when handed over as a card of its own
  -- (ActorRenderer.cardReady; not a swimmer's two pieces, a faked step's stretch or a part
  -- reveal), else capped to the capture's card (lib/hd_field.lua cardFactor)
  local card = false
  if HdField.cards then
    self:noteCardArt()
    card = not crop and not part and not (anim == "walk" and #entry.durations == 1)
      and ActorRenderer.cardReady(self) and ActorRenderer.cardPlain(self, act)
    scale = scale * HdField.cardDrawFactor(self.mod, pathOf(self, "walk"), card)
  end
  local dx, dy
  if crop then
    dx, dy = PmdRenderer.placement(entry, scale, Config.PMD_SWIM_Y or 18, x - camX, y - camY, bandCrop)
  else
    dx, dy = PmdRenderer.placement(entry, scale, PmdRenderer.groundOf(entry, scale), x - camX, y - camY)
  end
  local rest = crop and 0 or self:restOffset(row) * scale -- resting: frame 0's feet on the line
  -- a big one's back view raised so its feet are not below the player's (rowLift); squashed
  -- under an eave or sinking into the ground, the lift squashes with it, toward the ground
  if not crop and not part then
    local raise = self:rowLift(entry, path, row, scale)
    if raise > 0 then
      local sink = act and tonumber(act.sink) or 0
      rest = rest + raise * (1 - (tonumber(self.duck) or 0)) * (1 - math.max(0, math.min(1, sink)))
    end
  end
  dx, dy = dx + math.floor(self.pushX + 0.5), dy + math.floor(self.pushY + (self.duckDy or 0) + (self.bobDy or 0) - rest + 0.5)
  local scaleY, scaleX = scale, scale
  -- no Walk art: a step faked from the one frame (rise, stretch, land, sway), about its feet
  if anim == "walk" and #entry.durations == 1 and not crop and not part then
    local lift, my, mx, sway = PmdRenderer.fakeStep(self.clock, self.fakeSign)
    scaleY, scaleX = scale * my, scale * mx
    dy = dy + math.floor(entry.ay * (scale - scaleY) - lift + 0.5)
    dx = dx - math.floor(entry.ax * (scaleX - scale) + 0.5)
    if facing == "down" or facing == "up" then dx = dx + math.floor(sway + 0.5) end
  end
  -- ducking under an eave (a follower, lib/eave_duck.lua): squashed toward its ground
  -- point and a little wider about its anchor
  local duck = tonumber(self.duck) or 0
  if duck > 0 and not crop then
    scaleY = scale * (1 - duck)
    dy = dy + math.floor(entry.ay * (scale - scaleY) + 0.5)
    scaleX = scale * (1 + duck * (Config.FOLLOWER_DUCK and Config.FOLLOWER_DUCK.widen or 0))
    dx = dx - math.floor(entry.ax * (scaleX - scale) + 0.5)
  end
  -- squeezing sideways through a gap (a follower, lib/eave_duck.lua squeeze): narrower about
  -- its anchor, slid toward the gap's middle
  local squeeze = tonumber(self.squeeze) or 0
  if not crop and (squeeze > 0 or (self.squeezeDx or 0) ~= 0) then
    local before = scaleX
    scaleX = scaleX * (1 - squeeze)
    dx = dx + math.floor(entry.ax * (before - scaleX) + (self.squeezeDx or 0) + 0.5)
  end
  if act then
    dx, dy = dx + math.floor((act.dx or 0) + 0.5), dy + math.floor((act.dy or 0) + 0.5)
    -- sinking into the ground: squash toward the feet (the ground point stays put)
    local sink = tonumber(act.sink) or 0
    if sink > 0 then
      if sink >= 1 then return end
      local before = scaleY
      scaleY = scaleY * (1 - sink)
      dy = dy + math.floor(entry.ay * (before - scaleY) + 0.5)
    end
    -- a hit flushes the sprite red
    local flash = tonumber(act.flash) or 0
    if flash > 0 then tint = math.min(tint or 1, 1 - 0.6 * math.min(1, flash)) end
  end
  -- fading in (a follower walking out of a doorway, lib/follower_adapter.lua)
  local alpha = ActorRenderer.alphaOf(self)
  if alpha <= 0 then return end
  -- the frame as a card: the frame point drawn on the actor's feet, at `scale` (the same spot
  -- and size as the flat draw below)
  if card and ActorRenderer.handCard(image, quad, x + 8, y + 16,
      ((x - camX) + 8 - dx) / scale, ((y - camY) + 16 - dy) / scale, scale, false) then
    return
  end
  local shade = self.shade -- a colour it is drawn through (a ghost's dusk tint, lib/local_scenes.lua)
  -- its signature effect (lib/signature_fx.lua): a glow and the particles behind it go
  -- under the sprite, with the very transform it is drawn with
  local sig = not HdField.cardHook and self._sigSpec or nil -- (none in SuperVoxel69's cards)
  -- tilted (a sea bird fighting its catch, lib/spawn_manager.lua fishFight): turned about its
  -- ground point -- its waterline when swimming -- by act.tilt radians
  local tilt = act and tonumber(act.tilt) or 0
  if tilt ~= 0 and part then tilt = 0 end
  if sig and (part or self.silhouette or shade or tilt ~= 0) then sig = nil end
  if sig then SignatureFx.drawBehind(self, sig, image, quad, dx, dy, scaleX, scaleY, camX, camY, alpha) end
  if self.silhouette then
    love.graphics.setColor(0, 0, 0, alpha)
  elseif shade then
    love.graphics.setColor(shade[1], shade[2], shade[3], alpha)
  elseif tint then
    love.graphics.setColor(1, tint, tint, alpha)
  elseif alpha < 1 then
    love.graphics.setColor(1, 1, 1, alpha)
  end
  if part then
    -- its cut edge on the ground point (moved like the whole sprite would be)
    local gx = (x - camX) + CELL / 2 + math.floor(self.pushX + 0.5) + math.floor(((act and act.dx) or 0) + 0.5)
    local gy = (y - camY) + PmdRenderer.groundOf(entry, scale) + math.floor(self.pushY + 0.5) + math.floor(((act and act.dy) or 0) + 0.5)
    love.graphics.draw(image, part, gx, gy, 0, scale, scale, partOx, partOy)
  elseif tilt ~= 0 then
    local _, _, _, qh = quad:getViewport()
    local px, py = entry.ax or CELL / 2, crop and qh or (entry.ay or qh)
    love.graphics.draw(image, quad, dx + px * scaleX, dy + py * scaleY, tilt, scaleX, scaleY, px, py)
    if foamQuad then
      love.graphics.draw(foamImage, foamQuad, dx + px * scaleX, dy + py * scaleY, tilt, scaleX, scaleY, px, py)
    end
    foamQuad = nil
  else
    love.graphics.draw(image, quad, dx, dy, 0, scaleX, scaleY)
  end
  if foamQuad then
    love.graphics.draw(foamImage, foamQuad, dx, dy, 0, scaleX, scaleY)
  end
  if self.silhouette or shade or tint or alpha < 1 then love.graphics.setColor(1, 1, 1, 1) end
  if sig then
    SignatureFx.drawFront(self, sig, sig.fx and SignatureFx.pmdPoints(self.mod, self.info, self.dex, anim, sig), col, row,
      image, quad, dx, dy, scaleX, scaleY, camX, camY, alpha, crop and bandCrop or nil)
  end
  -- its mouth under the water: its bubbles (lib/mouth_bubbles.lua), not while it dives, is
  -- tinted, tilted or called back, or plays another animation, nor in SuperVoxel69's cards
  if crop and (anim == "idle" or anim == "walk")
      and not (HdField.cardHook or self.silhouette or shade or tint or tilt ~= 0 or scaleY ~= scale) then
    MouthBubbles.draw(self, path, row == 0 and "front" or (row == 2 and "back" or "side"), row == 1 and 1 or -1,
      anim == "walk", image, quad, dx, dy, scaleX, scaleY, entry.ax, bandCrop, alpha)
  end
end

return PmdRenderer
