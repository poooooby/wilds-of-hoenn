-- Draws flying Pokemon (lib/sky_flyers.lua's birds and wild Pokemon arriving / leaving by
-- air) as field actors, at their height's look (lib/flight_path.lua).
--
-- Low birds (h below Config.FLYERS.sharpBelow) draw through their own renderer like any
-- wild Pokemon, so gen3-hd-sprites sizes them at window resolution. Higher ones are out
-- of focus: the current frame is rendered once per tick into a small canvas of its own
-- (`prepare`, called from the TICK, never inside the field's draw pass, where
-- gen3-hd-sprites is capturing), and that canvas is drawn blurred and hazed with a small
-- shader. The canvas is never tagged, so it takes none of gen3-hd-sprites' field layers.
-- Between sharpBelow and sharpAbove both are drawn, crossfading, so the switch never pops.
-- No shader / canvas (an old GPU): the blur is left out, the haze and fade stay.
--
-- Every sky actor is drawn after the map's upper layer (roofs, tree crowns): oamPriority
-- 1 (field_view.lua actorPriority), with a fixed subpriority, higher birds last. Birds cast
-- no ground shadow.
local V = ...
local EnginePatch = V.require("engine_patch")
local Config = V.require("config")
local FlightPath = V.require("flight_path")
local HdField = V.require("hd_field")
local PanelMarks = V.require("panel_marks")
local PerchHeight = V.require("perch_height")

local SkyDraw = {}

local CANVAS = 128              -- px, square; a sprite's tile sits at TILE_X, TILE_Y in it
local TILE_X, TILE_Y = 56, 96   -- so its feet are at (64, 112), room above for tall art
local FOOT_X, FOOT_Y = TILE_X + 8, TILE_Y + 16
SkyDraw.CANVAS, SkyDraw.FOOT_X, SkyDraw.FOOT_Y = CANVAS, FOOT_X, FOOT_Y

local shader -- nil = not tried, false = unavailable
local SHADER_SRC = [[
extern vec2 texel;
extern float radius;
extern vec3 haze;
extern float hazeAmount;
vec4 effect(vec4 color, Image tex, vec2 uv, vec2 sc) {
  vec4 sum = vec4(0.0);
  float wsum = 0.0;
  for (int i = -2; i <= 2; i++) {
    for (int j = -2; j <= 2; j++) {
      float w = exp(-float(i * i + j * j) / 4.5);
      sum += Texel(tex, uv + vec2(float(i), float(j)) * texel * radius * 0.5) * w;
      wsum += w;
    }
  }
  vec4 c = sum / wsum;               // premultiplied (a canvas), so averaging is exact
  c.rgb = mix(c.rgb, haze * c.a, hazeAmount);
  return c * color;
}
]]

local function blurShader()
  if shader ~= nil then return shader or nil end
  shader = false
  if love and love.graphics and love.graphics.newShader then
    local ok, sh = pcall(love.graphics.newShader, SHADER_SRC)
    if ok and sh then shader = sh end
  end
  return shader or nil
end

local pool = {}   -- free canvases
local canvases = setmetatable({}, { __mode = "k" }) -- bird -> its canvas

local function newCanvas()
  if not (love and love.graphics and love.graphics.newCanvas) then return nil end
  local ok, c = pcall(love.graphics.newCanvas, CANVAS, CANVAS, { dpiscale = 1 })
  if not ok then ok, c = pcall(love.graphics.newCanvas, CANVAS, CANVAS) end
  if not (ok and c) then return nil end
  pcall(c.setFilter, c, "linear", "linear")
  return c
end

--- Gives `bird`'s canvas back (it left the sky).
function SkyDraw.release(bird)
  local c = canvases[bird]
  if c then
    canvases[bird] = nil
    pool[#pool + 1] = c
  end
end

--- Does a bird at height `h` draw blurred (needs its canvas prepared)?
function SkyDraw.blurred(h)
  return (tonumber(h) or 0) > Config.FLYERS.sharpBelow
end

--- How much of the sharp sprite / the blurred canvas shows at height `h` (crossfade).
function SkyDraw.mix(h)
  local lo, hi = Config.FLYERS.sharpBelow, Config.FLYERS.sharpAbove
  h = tonumber(h) or 0
  if h <= lo then return 1, 0 end
  if h >= hi then return 0, 1 end
  local t = (h - lo) / (hi - lo)
  return 1 - t, t
end

--- Renders `bird`'s current frame into its canvas. Called from the tick. `bird` =
--- { renderer, facing, pose }. Returns true when it has a canvas to draw.
-- draws `bird`'s frame into canvas `c` (pcall'd by prepare: no closure per tick)
local function drawInto(g, c, bird)
  g.push("all")
  g.setCanvas(c)
  g.clear(0, 0, 0, 0)
  g.origin()
  g.setShader()
  g.setBlendMode("alpha", "alphamultiply")
  g.setColor(1, 1, 1, 1)
  local r = bird.renderer
  local act = r.act
  r.act = nil -- drawn plain here; height, lift and fade are applied when the canvas is drawn
  local alpha, sil = r.alpha, r.silhouette
  r.alpha = nil
  if bird.silhouette ~= nil then r.silhouette = bird.silhouette end -- a fish's shadow under water
  local okDraw = pcall(r.draw, r, TILE_X, TILE_Y, 0, 0, bird.facing or "down", bird.pose)
  r.act, r.alpha, r.silhouette = act, alpha, sil
  g.pop()
  return okDraw
end

local function unwind(g) g.setCanvas() g.pop() end

function SkyDraw.prepare(bird)
  local g = love and love.graphics
  if not (g and g.setCanvas and bird.renderer) then return false end
  local c = canvases[bird]
  if not c then
    c = table.remove(pool) or newCanvas()
    if not c then return false end
    canvases[bird] = c
  end
  local ok = pcall(drawInto, g, c, bird)
  if not ok then pcall(unwind, g) end
  return ok
end

-- ------- actors ------------------------------------------------------------

local TEXEL = { 1 / CANVAS, 1 / CANVAS }

local function sendShader(sh, look)
  sh:send("texel", TEXEL)
  sh:send("radius", look.blur / math.max(0.5, look.scale)) -- blur px as drawn
  sh:send("haze", Config.FLYERS.haze)
  sh:send("hazeAmount", look.haze)
end

-- one bird's drawing state, kept on the bird and refilled every frame: its look, its two
-- actors and their draw functions are made once, not per frame (the field reads the
-- actors only during the frame they are pushed in)
local function stateOf(bird)
  local st = bird._skyDraw
  if st then return st end
  st = { look = {}, act = {} }
  st.sharp = {
    kind = "sky_mon", elevation = 3,
    draw = function(_, cX, cY)
      local r = st.r
      local act, alpha, sil = r.act, r.alpha, r.silhouette
      local a = st.act
      a.scale, a.dx, a.dy, a.sink, a.facing = st.look.scale, st.swayX, st.swayY - st.up, bird.sink, bird.facing
      r.act = a
      -- the layer's own transparency too (1 for a low bird; a fish's shadow is see-through)
      r.alpha = st.sharpA * (bird.alpha or 1) * st.look.alpha
      if bird.silhouette ~= nil then r.silhouette = bird.silhouette end
      r:draw(st.sx + cX, st.sy + cY, cX, cY, bird.facing or "down", bird.pose)
      r.act, r.alpha, r.silhouette = act, alpha, sil
    end,
  }
  st.far = {
    kind = "sky_mon_far", elevation = 3,
    draw = function()
      local g = love.graphics
      local c, look, alpha = st.canvas, st.look, st.farA
      local pr, pg, pb, pa = g.getColor()
      local bm, am = g.getBlendMode()
      local sh = blurShader()
      if sh then
        if pcall(sendShader, sh, look) then g.setShader(sh) else sh = nil end
      end
      g.setBlendMode("alpha", "premultiplied")
      g.setColor(alpha, alpha, alpha, alpha)
      -- the canvas's feet point on the bird's tile feet point, grown about it
      g.draw(c, st.sx + 8 + st.swayX * look.scale, st.sy + 16 + (st.swayY - st.up) * look.scale, 0,
        look.scale, look.scale, FOOT_X, FOOT_Y)
      if sh then g.setShader() end
      g.setBlendMode(bm, am)
      g.setColor(pr, pg, pb, pa)
    end,
  }
  -- a pipeline standing actors up as panels (Papermon): the bird drawn sharp on the ground point
  -- under it, `st.panelUp` px up (SkyDraw.push); the panel box takes its height
  st.panel = {
    kind = "sky_mon", elevation = 3, walkPhase = "stand",
    draw = function(_, cX, cY)
      local r = st.r
      local act, alpha, sil = r.act, r.alpha, r.silhouette
      local a = st.act
      a.scale, a.dx, a.dy, a.sink, a.facing = nil, st.swayX, st.swayY - st.panelUp, bird.sink, bird.facing
      r.act, r.alpha = a, st.panelA
      if bird.silhouette ~= nil then r.silhouette = bird.silhouette end
      r:draw(st.px, st.py, cX, cY, bird.facing or "down", bird.pose)
      r.act, r.alpha, r.silhouette = act, alpha, sil
    end,
  }
  -- SuperVoxel69's 3D cards: a bird on (or flying to / from) a perch, drawn sharp on the ground
  -- point under it; lib/voxel_cards.lua stands its card `svUp` px up, on the real roof
  st.raised = {
    kind = "sky_perch", elevation = 3,
    draw = function(_, cX, cY)
      local r = st.r
      local act, alpha, sil = r.act, r.alpha, r.silhouette
      r.act, r.alpha = nil, bird.alpha
      if bird.silhouette ~= nil then r.silhouette = bird.silhouette end
      r:draw(st.sx + cX, st.sy + cY, cX, cY, bird.facing or "down", bird.pose)
      r.act, r.alpha, r.silhouette = act, alpha, sil
    end,
  }
  bird._skyDraw = st
  return st
end

--- In a 3D world: how high the bird is over the ground there (px) and where over it (dx, dz px
--- from its flat place), for one with a perch on its way (`bird.roof`, the spot). nil = no
--- perch, or its height is not known. `heights` = SkyDraw.heights (lib/perch_height.lua).
function SkyDraw.raise(bird)
  local heights = SkyDraw.heights
  local top = bird.roof and heights and heights:at(bird.roof)
  if not top then return nil end
  local k = PerchHeight.share(bird, bird.roof)
  return k * top.up + (bird.hop or 0) + (bird.h or 0) * ((Config.PANEL_SKY or {}).height or 64), k * top.dx, k * top.dz
end

-- the panel way (SkyDraw.push while HdField.panels()): one sharp sprite, no blur / haze canvas
local function pushPanel(actors, bird, st, look, id)
  local r = bird.renderer
  local alpha = look.alpha * (bird.alpha or 1)
  if not r or alpha <= 0.01 then return end
  local cfg = Config.PANEL_SKY or {}
  local room = cfg.room or 8
  local artH = (r.headLift and r:headLift()) or 24
  local up = (bird.lift or 0) + (bird.hop or 0)
  if not bird.layers then up = up + (bird.h or 0) * (cfg.height or 64) end -- (a swimmer: depth, not height)
  local k = r.panelFactor and r:panelFactor() or 1
  local onRoof, dx, dz = SkyDraw.raise(bird)
  if onRoof then up = onRoof / k end -- (the box is stood up at scale k)
  dx, dz = dx or 0, dz or 0
  local rise = nil
  if EnginePatch.liftsActors then rise, up = up * k, 0 end -- (HeartGold: stood up at its real height)
  up = math.max(0, math.min(up, PanelMarks.MAX - room - artH))
  st.px, st.py = bird.x + dx, bird.y + dz
  st.r, st.panelUp, st.panelA = r, up, alpha
  st.swayX, st.swayY = bird.swayX or 0, bird.swayY or 0
  local a = st.panel
  a.x, a.y, a.sortY, a.i, a.facing = st.px, st.py, st.py, 93500 + id, bird.facing or "down"
  a.rise, a.onRoof = rise, onRoof ~= nil
  actors[#actors + 1] = a
  local w = math.ceil(((r.visualWidth and r:visualWidth()) or 32) + 16)
  PanelMarks.mark(a, st.px + 8, st.py + 16, artH + up, k, true, math.max(48, w), room)
end

--- Appends the actors for one bird: `bird` = { id, renderer, x, y (world px of its
--- ground point's tile), h, lift (px up: a perch), hop (px up), sink, facing, pose,
--- alpha (extra fade), silhouette (true / false: drawn as a dark shape or not, whatever
--- the renderer's own setting; nil = its own), layers (a swimmer's depth layers) }.
--- (camX, camY, vw, vh) = the view. Nothing when it is hidden.
function SkyDraw.push(actors, bird, camX, camY, vw, vh)
  if bird.hidden then return end
  local st = stateOf(bird)
  local look = FlightPath.look(bird.h, bird.layers, st.look) -- (a swimmer brings its own depth layers)
  local id = tonumber(bird.id) or 0
  if HdField.panels() then return pushPanel(actors, bird, st, look, id) end
  local sharp, soft = SkyDraw.mix(bird.h)
  local sub = math.max(0, 40 - math.floor(look.parallax * 20)) -- higher birds draw later
  -- where it is seen: perspective about the view's centre (FlightPath.toScreen), as a
  -- world point the renderer can be handed with the real camera
  local sx, sy = FlightPath.toScreen(bird.x, bird.y, look.parallax, camX or 0, camY or 0, vw, vh)
  st.sx, st.sy = sx, sy
  st.up = (bird.lift or 0) + (bird.hop or 0)
  st.swayX, st.swayY = bird.swayX or 0, bird.swayY or 0 -- a swimming fish's wiggle
  local wx, wy = sx + (camX or 0), sy + (camY or 0)
  if HdField.cards and bird.renderer then
    local up, dx, dz = SkyDraw.raise(bird)
    if up then
      if (bird.alpha or 1) <= 0.01 then return end
      st.sx, st.sy, st.r = sx + dx, sy + dz, bird.renderer
      local a = st.raised
      a.x, a.y, a.sortY, a.i, a.facing = wx + dx, wy + dz, wy + dz, 93500 + id, bird.facing or "down"
      a.fixedPriority, a.priority, a.subpriority = true, 1, sub
      a.svRenderer, a.svUp, a.svShadow = bird.renderer, up, bird.sitting == true
      actors[#actors + 1] = a
      return
    end
  end
  if sharp > 0 then
    st.r, st.sharpA = bird.renderer, sharp
    local a = st.sharp
    a.x, a.y, a.sortY, a.i = wx, wy, wy, 93500 + id
    a.fixedPriority, a.priority, a.subpriority = true, 1, sub
    actors[#actors + 1] = a
  end
  local c = soft > 0 and canvases[bird]
  if c then
    st.canvas, st.farA = c, soft * look.alpha * (bird.alpha or 1)
    local a = st.far
    a.x, a.y, a.sortY, a.i = wx, wy, wy, 94000 + id
    a.fixedPriority, a.priority, a.subpriority = true, 1, math.max(0, sub - 1)
    actors[#actors + 1] = a
  end
end

return SkyDraw
