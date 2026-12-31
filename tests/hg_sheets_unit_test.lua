-- Run: lua tests/hg_sheets_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function eq(a, b, msg)
  if a ~= b then
    failures = failures + 1
    io.stderr:write(("FAIL: %s (got %s expected %s)\n"):format(msg, tostring(a), tostring(b)))
  else print("ok  " .. msg) end
end

local Engine = { isHg = true, isDs = true, nationalFor = function(s) return s end,
                 genderOf = function(_, pid) return pid == 1 and "F" or "M" end }
local V, mods = { path = "." }, {}
function V.require(name)
  if name == "engine_patch" then return Engine end
  if mods[name] == nil then mods[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return mods[name]
end
local MOD = {}
local HgSheets, FormSource = V.require("hg_sheets"), V.require("form_source")
local function path(key, v) return "assets/wilds_generated/true_size18/hgss/" .. key .. "-" .. (v or "normal") .. ".png" end

eq(HgSheets.serves(path("025")), true, "a species the cartridge has")
eq(HgSheets.serves(path("025", "shiny")), true, "...shiny too")
eq(HgSheets.serves(path("494")), false, "a newer one is ours")
eq(HgSheets.serves(path("201-question")), true, "an Unown letter")
eq(HgSheets.serves(path("172-spiky_eared")), true, "the Pichu we have no HGSS sheet of")
eq(HgSheets.serves(path("037-alola")), false, "a regional form is ours")
eq(HgSheets.serves(path("493-fairy")), false, "...and a type Gen 4 does not know")
eq(HgSheets.serves(path("025-female")), true, "a woman drawn apart")
eq(HgSheets.serves(path("026-female")), false, "...one that is not")
eq(HgSheets.serves("assets/wilds_generated/true_size18/swimming/025-normal.png"), false, "swimming art is ours")
eq(HgSheets.serves("assets/pmd/walk/025-normal.png"), false, "PMD art is not touched")
Engine.isHg = false
eq(HgSheets.serves(path("025")), false, "no other game")
Engine.isHg = true

eq(HgSheets.number(493, "fire"), 10, "Arceus counts Gen 4's ??? type")
eq(#HgSheets.LAYOUT, 18, "18 frames")
local asked = {}
local px, w, h = HgSheets.compose(function(d, p) asked[#asked + 1] = d .. p return { width = 1, height = 1, rgba = ("%-3s"):format(d:sub(1, 3)) .. p } end)
eq(#px, 18 * 4, "every frame is there") eq(w, 1, "its width") eq(h, 18, "stacked")
eq(asked[1] .. asked[2] .. asked[3], "down0up0left0", "standing")
eq(asked[4] .. asked[5], "down0down1", "two strides")
eq(HgSheets.compose(function() return nil end), nil, "a missing picture: no sheet")
local n = 0
eq(HgSheets.compose(function() n = n + 1 return { width = n, height = 1, rgba = "" } end), nil, "pictures of two sizes: no sheet")

-- the forms' numbers (lib/form_source.lua)
eq(FormSource.artKeyFor(MOD, 201, 1), "201-b", "Unown B")
eq(FormSource.artKeyFor(MOD, 201, 0), 201, "Unown A is the plain sheet")
eq(FormSource.artKeyFor(MOD, 479, 3), "479-frost", "Rotom")
eq(FormSource.artKeyFor(MOD, 493, 9), 493, "Arceus' ??? type draws the plain one")
eq(FormSource.artKeyFor(MOD, 25, 7), 25, "a species without forms")
eq(FormSource.artKeyFor(MOD, 25, nil, 1), "025-female", "a woman in HeartGold")
eq(FormSource.artKeyFor(MOD, 25, nil, 2), 25, "a man")
eq(FormSource.artKeyFor(MOD, 26, nil, 1), 26, "a species drawn alike")
Engine.isHg, Engine.isBw = nil, true
eq(FormSource.artKeyFor(MOD, 25, nil, 1), 25, "only there")
eq(FormSource.artKeyFor(MOD, 493, 9), "493-fire", "Black / White count no ??? type")
eq(FormSource.artKeyFor(MOD, 585, 2), "585-autumn", "Deerling")
eq(FormSource.artKeyFor(MOD, 585, 6), "585-winter", "...an older save's number")
eq(FormSource.artKeyFor(MOD, 550, 1), "550-blue_striped", "Basculin")
eq(FormSource.artKeyFor(MOD, 550, 2), "550-blue_striped", "...an older save's")
Engine.isBw, Engine.isDs = nil, nil
-- Gen 3: no form numbers. Unown's letter is its personality's, a player's Deoxys the game's
eq(FormSource.artKeyFor(MOD, 201), 201, "Gen 3, nothing known of it: Unown A")
eq(FormSource.unownLetter(0x01020301), (64 + 32 + 12 + 1) % 28, "a letter from two bits of each byte")
eq(FormSource.artKeyFor(MOD, 201, nil, 0x00000001), "201-b", "...B")
eq(FormSource.artKeyFor(MOD, 201, nil, 0x00010203), "201-question", "...?")
eq(FormSource.artKeyFor(MOD, 386, nil, 5), 386, "a wild Deoxys is the Normal one, as in its battle")
eq(FormSource.formOf({ species = 201, personality = 2 }), 2, "a partner's letter")
for id, key in pairs({ firered = "386-attack", leafgreen = "386-defense", emerald = "386-speed" }) do
  Engine.gameId = function() return id end
  eq(FormSource.artKeyFor(MOD, 386, FormSource.formOf({ species = 386, form = 1 })), key, "your Deoxys in " .. id)
end
Engine.gameId = function() return "ruby" end
eq(FormSource.artKeyFor(MOD, 386, FormSource.formOf({ species = 386 })), 386, "...Normal in Ruby")
Engine.gameId = nil

-- every form name has a row in the art map
local map = assert(io.open("tools/form_art_map.py")):read("*a")
Engine.isDs = true
for _, dex in ipairs({ 172, 201, 386, 412, 413, 422, 423, 479, 487, 492, 493, 550, 585, 586, 649 }) do
  local missing
  for i = 1, 30 do
    local name = FormSource.nativeForm(dex, i)
    if name and not map:find(("(%d, %q,"):format(dex, name), 1, true) then missing = name end
  end
  eq(missing, nil, dex .. ": its forms are in tools/form_art_map.py")
end

-- a woman's picture the cartridge cannot give: her species' own sheet
do
  local dir = "assets/wilds_generated/true_size18/hgss/"
  Engine.isHg, Engine.isDs = true, true
  HgSheets._reset()
  eq(HgSheets.standIn(dir .. "025-female-shiny.png"), nil, "the cartridge has her: no stand-in")
  Engine.isHg = false
  HgSheets._reset()
  eq(HgSheets.standIn(dir .. "025-female-shiny.png"), dir .. "025-shiny.png", "it has not: the plain sheet")
  eq(HgSheets.standIn(dir .. "025-shiny.png"), nil, "a plain sheet needs none")
end

if failures > 0 then os.exit(1) end
print("hg_sheets_unit_test: all passed")
