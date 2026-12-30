-- Run: lua tests/hd_field_unit_test.lua
package.path = "./?.lua;./?/init.lua;" .. package.path
local failures = 0
local function check(cond, msg)
  if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. tostring(msg) .. "\n") else print("ok  " .. tostring(msg)) end
end
local function near(a, b) return math.abs(a - b) < 1e-9 end

local modules = {}
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V)
  return modules[name]
end
local HdField = V.require("hd_field")
local PMD_TABLE = V.require("PMD_scale")
local pinned = { [143] = PMD_TABLE[143], [150] = PMD_TABLE[150] }
PMD_TABLE[143], PMD_TABLE[150] = 1.0, 1.0 -- the real file is hand-tuned; these tests need a known start
local SpeciesScale = V.require("HGSS_scale")

local HGSS = "assets/wilds_generated/true_size18/hgss/%s-normal.png"
local PMD = "assets/pmd/walk/%s-normal.png"

-- no library: nothing is tagged, nothing breaks
local plainMod = { find = function() return nil end }
check(HdField.tag(plainMod, {}, HGSS:format("006")) == false, "without gen3-hd-sprites a sheet is left alone")
check(HdField.tag(nil, {}) == false, "...and without a mod table")
check(HdField.scaleOfPath(plainMod, HGSS:format("006")) == 1, "...and everything is drawn at 1")
check(HdField.active(plainMod) == false, "...the library is not active")

-- with the library
local tagged = {}
local fieldOn = true
local lib = { exports = {
  tag = function(img, spec) tagged[#tagged + 1] = { img = img, spec = spec } end,
  isActive = function() return true end,
  enabled = function(pass) return pass ~= "field" or fieldOn end,
} }
local mod = { find = function(_, id) return id == "gen3-hd-sprites" and lib or nil end }
HdField.setSpeciesSizes(true)

local charmander, charizard, snorlaxPmd, rotom = {}, {}, {}, {}
check(HdField.tag(mod, charmander, HGSS:format("004")) and HdField.tag(mod, charizard, HGSS:format("006")),
  "sheets are tagged when the library is there")
check(tagged[1].spec ~= tagged[2].spec, "...each with its own spec (one species, one size)")
check(tagged[1].spec.anchor == "feet", "...anchored at the feet")
check(near(tagged[1].spec.scale, SpeciesScale[4]), "an HGSS sheet is sized by its species (Charmander " .. SpeciesScale[4] .. ")")
check(near(tagged[2].spec.scale, SpeciesScale[6]), "...Charizard " .. SpeciesScale[6])
check(tagged[1].spec.scale ~= tagged[2].spec.scale, "...so two species are different sizes")

HdField.tag(mod, snorlaxPmd, PMD:format("143"))
check(tagged[3].spec.scale == 1, "a PMDCollab sheet keeps its own size")

HdField.tag(mod, rotom, "assets/wilds_generated/true_size18/hgss/479-heat-normal.png")
check(near(tagged[4].spec.scale, SpeciesScale[479]), "a form is sized like its base species")
local swim = {}
HdField.tag(mod, swim, "assets/wilds_generated/true_size18/swimming/130-shiny.png")
check(near(tagged[5].spec.scale, SpeciesScale[130]), "water sheets are sized by species too")

-- Species Sizes off: every sheet is drawn at its own size
HdField.setSpeciesSizes(false)
check(tagged[1].spec.scale == 1 and tagged[2].spec.scale == 1, "Species Sizes off -> sheets already loaded go back to 1")
local late = {}
HdField.tag(mod, late, HGSS:format("143"))
check(tagged[#tagged].spec.scale == 1, "...and sheets loaded afterwards too")
HdField.setSpeciesSizes(true)
check(near(tagged[1].spec.scale, SpeciesScale[4]), "...back on again")

-- what spacing a follower by its width must use
check(near(HdField.scaleOfPath(mod, HGSS:format("006")), SpeciesScale[6]), "the drawn size of a sheet while the library draws the field")
fieldOn = false
check(HdField.scaleOfPath(mod, HGSS:format("006")) == 1, "...is 1 when the library's Field HD is off")
fieldOn = true

-- ------- the two tables are the tuning files: editing one changes that style only
do
  local HG, PM = V.require("HGSS_scale"), V.require("PMD_scale")
  HdField.setSpeciesSizes(true)
  local sheet, formSheet, pmdSheet = {}, {}, {}
  HdField.tag(mod, sheet, HGSS:format("006"))
  HdField.tag(mod, formSheet, "assets/wilds_generated/true_size18/hgss/479-heat-normal.png")
  HdField.tag(mod, pmdSheet, PMD:format("150"))
  local function specOf(img) for i = #tagged, 1, -1 do if tagged[i].img == img then return tagged[i].spec end end end
  local was6, was479 = HG[6], HG[479]
  check(near(specOf(sheet).scale, was6), "before tuning: the table's size")
  HG[6] = 0.5
  HdField.setSpeciesSizes(true) -- re-reads the tables
  check(near(specOf(sheet).scale, 0.5), "editing HGSS_scale re-sizes the sheets already loaded")
  check(near(specOf(formSheet).scale, SpeciesScale[479]), "...other species are unaffected")
  HG["479-heat"] = 0.9
  HdField.setSpeciesSizes(true)
  check(near(specOf(formSheet).scale, 0.9), "a form key tunes one form on its own")
  HG[479] = 0.7
  HdField.setSpeciesSizes(true)
  check(near(specOf(formSheet).scale, 0.9), "...and wins over its base species' tuning")
  check(near(HdField.scaleOfPath(mod, HGSS:format("479")), 0.7), "...which still sizes the base species")
  check(specOf(pmdSheet).scale == 1, "PMD sheets start at 1 (PMD_scale)")
  PM[150] = 0.85
  HdField.setSpeciesSizes(true)
  check(near(specOf(pmdSheet).scale, 0.85), "editing PMD_scale sizes a PMDCollab sheet")
  check(near(HdField.scaleOfPath(mod, PMD:format("150")), 0.85), "...and the size spacing goes by")
  check(near(specOf(sheet).scale, 0.5), "...without touching the hgss one")
  HdField.setSpeciesSizes(false)
  check(specOf(pmdSheet).scale == 1 and specOf(sheet).scale == 1, "Species Sizes off ignores both tables")
  HG[6], HG["479-heat"], HG[479], PM[150] = was6, nil, was479, 1.0
  HdField.setSpeciesSizes(true)
end

-- ------- a PMD sheet scales about its ground point; HGSS about its feet
do
  local indexJson = '{"version":1,"directions":["down","right","up","left"],"gutter":2,"dex":{"150":{"walk":{"cw":40,"ch":44,"cols":4,"ax":19.5,"ay":35.5,"durations":[4,4,4,4],"shiny":true},"idle":{"cw":40,"ch":44,"cols":4,"ax":20.5,"ay":36.5,"durations":[4,4,4,4],"shiny":true}}}}'
  local pmod = { find = mod.find, read = function(_, rel) if rel == "assets/pmd/index.json" then return indexJson end end }
  local walk, idle, hgss, portrait = {}, {}, {}, {}
  HdField.tag(pmod, walk, PMD:format("150"))
  HdField.tag(pmod, idle, "assets/pmd/idle/150-shiny.png")
  HdField.tag(pmod, hgss, HGSS:format("150"))
  local function specOf(img) for i = #tagged, 1, -1 do if tagged[i].img == img then return tagged[i].spec end end end
  check(specOf(walk).lowPivot and specOf(walk).lowPivot[1] == 19.5 and specOf(walk).lowPivot[2] == 36.5, "a PMD walk sheet pivots on the point it stands on: 1 px under its ground point")
  check(specOf(idle).lowPivot and specOf(idle).lowPivot[2] == 37.5, "...each animation on its own")
  check(specOf(walk).anchor == nil, "...not on the bottom of its cell")
  -- drawnPoint: a spot of the art where the library really draws it (lib/signature_fx.lua)
  do
    local spec = specOf(walk)
    local keep = spec.scale
    spec.scale = 1.5
    local x, y, k = HdField.drawnPoint(pmod, walk, nil, 100, 50, 1, 1, 19.5, 36.5)
    check(near(x, 119.5) and near(y, 86.5) and k == 1.5, "drawnPoint: the pivot stays where the low-res draw put it")
    x, y = HdField.drawnPoint(pmod, walk, nil, 100, 50, 1, 1, 9.5, 16.5)
    check(near(x, 104.5) and near(y, 56.5), "...any other spot moves k times as far from it")
    x = HdField.drawnPoint(pmod, walk, nil, 100, 50, 2, 1, 9.5, 16.5)
    check(near(x, 109), "...in the draw's own scale too (a squash, a recall)")
    local q = {}
    HdField.quadPivot(walk, q, 19.5, 30)
    x, y = HdField.drawnPoint(pmod, walk, q, 100, 50, 1, 1, 9.5, 16.5)
    check(near(y, 59.75), "...about a quad's own pivot (a swimmer's waterline)")
    fieldOn = false
    x, y, k = HdField.drawnPoint(pmod, walk, nil, 100, 50, 1, 1, 9.5, 16.5)
    check(near(x, 109.5) and near(y, 66.5) and k == 1, "...and exactly the low-res spot with Field HD off")
    fieldOn = true
    x, y, k = HdField.drawnPoint(pmod, {}, nil, 100, 50, 2, 2, 9.5, 16.5)
    check(near(x, 119) and near(y, 83) and k == 1, "...or for an image it never tagged")
    spec.scale = keep
  end
  local footJson = '{"version":1,"directions":["down","right","up","left"],"gutter":2,"dex":{"78":{"walk":{"cw":40,"ch":44,"cols":4,"ax":19.5,"ay":35.5,"foot":39.5,"durations":[4],"shiny":true},"idle":{"cw":40,"ch":44,"cols":1,"ax":19.5,"ay":35.5,"foot":39.5,"durations":[4],"shiny":true}}}}'
  local fmod = { find = mod.find, read = function(_, rel) if rel == "assets/pmd/index.json" then return footJson end end }
  local hooves = {}
  HdField.tag(fmod, hooves, PMD:format("078"))
  check(specOf(hooves) and specOf(hooves).lowPivot and specOf(hooves).lowPivot[2] == 39.5,
    "art reaching below its shadow (a walker's hooves) pivots on its foot line")
  check(specOf(hgss).anchor == "feet" and specOf(hgss).lowPivot == nil, "an HGSS sheet still scales about its feet")
  check(HdField.tag(pmod, portrait, "assets/pmd/portraits/150-normal.png") == false and specOf(portrait) == nil,
    "a portrait sheet is never tagged")
  check(HdField.tag(pmod, {}, "assets/atlas/whatever.png") == false, "...nor any other image")
  local info = HdField.parse("assets/wilds_generated/true_size18/levitates/718-10-shiny.png")
  check(info and info.style == "hgss" and info.key == "718-10" and info.dex == 718, "a numeric form name parses")
  info = HdField.parse("assets/pmd/attack/741-pom_pom-normal.png")
  check(info and info.style == "pmd" and info.key == "741-pom_pom" and info.anim == "attack", "a PMD form sheet parses")
  info = HdField.parse("assets/pmd/foamwalk/150-normal.png")
  check(info and info.style == "pmd" and info.anim == "walk" and info.foam and info.dex == 150,
    "a foam overlay parses as its animation")
  local foam = {}
  HdField.tag(pmod, foam, "assets/pmd/foamwalk/150-normal.png")
  check(specOf(foam) and specOf(foam).lowPivot and specOf(foam).lowPivot[1] == 19.5 and specOf(foam).lowPivot[2] == 36.5,
    "...so it pivots on its sprite's ground point")
  check(specOf(foam).scale == specOf(walk).scale, "...and is drawn at the sprite's size")
  -- a swimming draw's own quad pivots on the waterline; the rest keep the ground point
  local swimQuad = {}
  check(HdField.quadPivot(walk, swimQuad, 19.5, 30), "a quad of a tagged sheet gets its own pivot")
  local qp = specOf(walk).quadPivots[swimQuad]
  check(qp and qp[1] == 19.5 and qp[2] == 30, "...stored on the sheet's spec, where the library reads it")
  check(specOf(walk).lowPivot[2] == 36.5, "...and the sheet's own pivot is unchanged")
  check(HdField.quadPivot({}, swimQuad, 1, 2) == false, "an untagged image is left alone")
end

-- Zygarde Complete's sheet is baked at Zygarde 50's size, so it takes the base species' factor
do
  local was = HdField.speciesSizes
  HdField.setSpeciesSizes(true)
  check(near(HdField.speciesFactor("assets/wilds_generated/true_size18/hgss/718-complete-normal.png"), SpeciesScale[718]),
    "Zygarde Complete is sized like Zygarde 50 (its art is baked to match)")
  check(near(HdField.speciesFactor("assets/wilds_generated/true_size18/swimming/718-complete-shiny.png"), SpeciesScale[718]),
    "...swimming too")
  HdField.setSpeciesSizes(was)
end

-- the table itself
local n, lo, hi = 0, 9, 0
for dex = 1, 1025 do
  local s = SpeciesScale[dex]
  if type(s) ~= "number" then check(false, "species " .. dex .. " has a size") end
  if type(s) == "number" then n = n + 1 lo, hi = math.min(lo, s), math.max(hi, s) end
end
check(n == 1025, "all 1025 species have a size")
check(lo >= 0.5 - 1e-9 and hi <= 2 + 1e-9, "sizes stay within 0.5x to 2x, the scale tool's limits (" .. lo .. " to " .. hi .. ")")

PMD_TABLE[143], PMD_TABLE[150] = pinned[143], pinned[150]

-- once the field ticks (HdField.beginFrame), the library is looked up once per frame,
-- a missing one about once a second, and "is it drawing the field" asked once per frame
do
  local finds, asks = 0, 0
  local present = true
  local cl = { exports = {
    tag = function() end,
    isActive = function() asks = asks + 1 return true end,
  } }
  local cmod = { find = function() finds = finds + 1 return present and cl or nil end }
  HdField.beginFrame()
  for _ = 1, 5 do HdField.active(cmod) end
  check(finds == 1 and asks == 1, "one frame: one lookup, one ask (" .. finds .. ", " .. asks .. ")")
  HdField.beginFrame()
  HdField.active(cmod)
  check(finds == 1 and asks == 2, "next frame: the library is kept, the ask is fresh")
  present = false
  local missing = { find = function() finds = finds + 1 return nil end }
  finds = 0
  for _ = 1, 30 do HdField.beginFrame() HdField.active(missing) end
  check(finds == 1, "a missing library is not looked for every frame (" .. finds .. ")")
  for _ = 1, 40 do HdField.beginFrame() HdField.active(missing) end
  check(finds == 2, "...but again after about a second (" .. finds .. ")")
  HdField.frame = 0
end

-- 3D cards (SuperVoxel69): the library does not grow our sheets in its capture -> plain sizes
fieldOn = true
check(HdField.active(mod) == true, "3D cards: (the library drawing the field before)")
HdField.cards = true
check(HdField.active(mod) == false, "3D cards: counted as not drawing the field (no tags, plain points)")
-- ...but our renderers apply its Species Sizes factor themselves, capped to the card (96 x 72)
local TABLE = V.require("HGSS_scale")
local saved = { TABLE[249], TABLE[25], TABLE[19] }
TABLE[249], TABLE[25], TABLE[19] = 1.5, 1.2, 0.8
local lugia, pika, rat = HGSS:format("249"), HGSS:format("025"), HGSS:format("019")
check(HdField.scaleOfPath(mod, lugia) == 1, "3D cards: no growth before its art size is known")
HdField.noteCardArt(lugia, 60, 50)
check(near(HdField.scaleOfPath(mod, lugia), 72 / 50), "3D cards: grown, capped by the card's height (72 / 50)")
HdField.noteCardArt(lugia, 80, 40)
check(near(HdField.scaleOfPath(mod, lugia), 96 / 80), "3D cards: ...or its width (96 / 80)")
HdField.noteCardArt(pika, 20, 20)
check(near(HdField.scaleOfPath(mod, pika), 1.2), "3D cards: a small one gets its whole factor")
HdField.noteCardArt(lugia, 120, 90)
check(HdField.scaleOfPath(mod, lugia) == 1, "3D cards: art already past the card is never shrunk to fit")
check(near(HdField.scaleOfPath(mod, rat), 0.8), "3D cards: a factor below 1 applies as is")
fieldOn = false
check(HdField.scaleOfPath(mod, pika) == 1, "3D cards: the library's Field HD off -> no sizes, as in 2D")
fieldOn = true
-- panels (Papermon asks renderer:drawSize): drawn at its own size, the factor goes to the panel
check(not HdField.panels(), "panels: off until a pipeline asks for a box")
HdField.notePanelAsk()
check(HdField.panels(), "panels: on once asked")
check(HdField.scaleOfPath(mod, rat) == 1 and HdField.scaleOfPath(mod, lugia) == 1,
  "panels: every sheet drawn at its own size (no pixels lost to a shrink)")
check(near(HdField.panelFactor(mod, rat), 0.8) and near(HdField.panelFactor(mod, lugia), 1.5),
  "panels: the whole Species Sizes factor is the panel's scale (no card cap)")
fieldOn = false
check(HdField.panelFactor(mod, rat) == 1, "panels: the library's Field HD off -> scale 1")
HdField.ownSizes = true
check(near(HdField.panelFactor(mod, rat), 0.8), "...but the DS scene (High Res Models) needs no library")
HdField.ownSizes = false
fieldOn = true
HdField.frame = HdField.PANEL_TICKS + 1
check(not HdField.panels(), "panels: off again once no pipeline asked for a while")
check(near(HdField.scaleOfPath(mod, rat), 0.8), "...back to card sizing (SuperVoxel69)")
HdField.frame = 0
HdField.resetPanels()
-- SuperVoxel69's card hook: a frame handed over as a card has no slot to fit -> uncapped
HdField.noteCardArt(lugia, 60, 50)
check(near(HdField.cardDrawFactor(mod, lugia, false), 72 / 50), "card hook: a captured sprite keeps the cap")
check(near(HdField.cardDrawFactor(mod, lugia, true), 1.5), "card hook: a card gets its whole factor")
check(near(HdField.cardDrawFactor(mod, rat, true), 0.8), "card hook: a shrink applies as is (no crush: its own pixels)")
HdField.cardHook = true
check(near(HdField.scaleOfPath(mod, lugia), 1.5), "card hook: measured at the card's size (marks over its head)")
fieldOn = false
check(HdField.cardDrawFactor(mod, lugia, true) == 1, "card hook: the library's Field HD off -> 1")
fieldOn = true
HdField.cardHook = false
check(near(HdField.scaleOfPath(mod, lugia), 72 / 50), "no card hook: capped again")
HdField.cards = false
check(near(HdField.scaleOfPath(mod, lugia), 1.5), "2D: the library's own factor, no card cap")
TABLE[249], TABLE[25], TABLE[19] = saved[1], saved[2], saved[3]

-- an image of our own at its final size (lib/grass_cover.lua's tuft): tagged at 1, never re-sized
do
  local tuft = {}
  local n0 = #tagged
  check(HdField.tagFixed(mod, tuft) == true, "tagFixed: tagged with the library there")
  local spec = tagged[n0 + 1] and tagged[n0 + 1].spec
  check(spec and spec.scale == 1 and spec.filter == "nearest", "tagFixed: scale 1, nearest")
  HdField.setSpeciesSizes(false)
  HdField.setSpeciesSizes(true)
  check(spec and spec.scale == 1, "tagFixed: an option change leaves it at 1")
  check(HdField.tagFixed(plainMod, {}) == false, "tagFixed: without the library -> false")
end

if failures > 0 then io.stderr:write(failures .. " failure(s)\n") os.exit(1) end
print("hd_field_unit_test: all passed")
