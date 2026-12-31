-- Run: lua tests/fx_art_unit_test.lua
-- lib/fx_art.lua + lib/pixel_shapes.lua: the effects' shared pixel art.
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

local modules = {}
local V = { path = "." }
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local PixelShapes = V.require("pixel_shapes")
local FxArt = V.require("fx_art")

-- every shape is a clean box of known tones
local n, bad = 0, nil
for name, s in pairs(PixelShapes.SHAPES) do
  n = n + 1
  local any = false
  for _, row in ipairs(s.rows) do
    if #row ~= s.w then bad = name .. ": uneven rows" end
    for _, v in ipairs(row) do
      if v > 0 then any = true end
      if v < 0 or v > 4 or v % 1 ~= 0 then bad = name .. ": tone " .. tostring(v) end
    end
  end
  if not any then bad = name .. " is empty" end
end
check(n > 60 and not bad, n .. " shapes, even rows, tones 0..4" .. (bad and " -- " .. bad or ""))

-- four colours per ramp, the hot core lighter than the edge
local badRamp
for kind, r in pairs(FxArt.RAMP) do
  if #r ~= 4 then badRamp = kind end
  for _, c in ipairs(r) do
    for i = 1, 3 do if type(c[i]) ~= "number" or c[i] < 0 or c[i] > 1 then badRamp = kind end end
  end
  local function lum(c) return c[1] * 0.3 + c[2] * 0.59 + c[3] * 0.11 end
  if not badRamp and lum(r[1]) >= lum(r[4]) then badRamp = kind .. " (edge lighter than its core)" end
end
check(not badRamp, "every ramp is four colours, dark edge to hot core" .. (badRamp and " -- " .. badRamp or ""))
for _, kind in ipairs({ "NORMAL", "FIGHTING", "FLYING", "POISON", "GROUND", "ROCK", "BUG", "GHOST", "STEEL", "FIRE",
  "WATER", "GRASS", "ELECTRIC", "PSYCHIC", "ICE", "DRAGON", "DARK", "FAIRY" }) do
  if not FxArt.RAMP[kind] then check(false, kind .. " has no ramp") end
end

-- every frame of every sequence, every ring size
local missing
for name, seq in pairs(FxArt.SEQ) do
  if #seq == 0 then missing = name end
  for _, f in ipairs(seq) do if not PixelShapes.get(f) then missing = name .. "/" .. tostring(f) end end
end
for r = 2, FxArt.RING_MAX do if not PixelShapes.get(FxArt.RING[r] or "") then missing = "ring " .. r end end
for r = 2, FxArt.HOOP_MAX do if not PixelShapes.get(FxArt.HOOP[r] or "") then missing = "hoop " .. r end end
check(not missing, "every frame and ring exists" .. (missing and " -- " .. missing or ""))

-- the random numbers: 0..1, the same every time
local ok = true
for i = 1, 50 do
  local h = FxArt.hash(i, 3)
  if h < 0 or h > 1 or h ~= FxArt.hash(i, 3) then ok = false end
end
check(ok, "hash: 0..1, repeatable")

-- baked: one image, everything drawn from it, no two boxes on the same pixels
do
  V.require("mood_fx")
  local px, images, over = {}, 0, false
  love = {
    image = { newImageData = function(w, h)
      return { setPixel = function(_, x, y)
        if x < 0 or y < 0 or x >= w or y >= h then over = true end
        local k = y * w + x
        if px[k] then over = true end
        px[k] = true
      end }
    end },
    graphics = {
      newImage = function() images = images + 1 return { setFilter = function() end } end,
      newQuad = function(x, y, w, h) return { x, y, w, h } end,
      setColor = function() end,
    },
  }
  local draws = 0
  love.graphics.draw = function() draws = draws + 1 end
  check(PixelShapes.bake() and images == 1, "all baked into one image")
  check(not over, "...no shape over another, none outside it")
  PixelShapes.drawTones(love.graphics, "burstM2", 0, 0, 1, FxArt.RAMP.FIRE)
  check(draws >= 2 and draws <= 4, "a shape is at most one draw per tone")
  check(PixelShapes.bake() and images == 1, "...and only once")
  love = nil
end

if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("fx_art_unit_test: all passed")
