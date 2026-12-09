-- Run: lua tests/pmd_rip_unit_test.lua
-- The official PMD art rebuilt from the player's ROM: jobs/pmd_rip.lua (the background job's
-- pure parts) and lib/pmd_rip.lua (planning, gating, decoding its cache files). The ROM
-- itself is checked against the Python bake by tools/check_pmd_rip.py (needs the ROM).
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
local function eq(a, b, msg)
  check(a == b, string.format("%s (got %s expected %s)", msg, tostring(a), tostring(b)))
end

local modules = { engine_patch = {} }
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

local Rip = assert(loadfile("jobs/pmd_rip.lua"))("module")
local PmdRip = V.require("pmd_rip")

-- ------------------------------------------------------------------ the job's pure parts

eq(Rip.pyround(0.5), 0, "pyround: half to even (0.5 -> 0)")
eq(Rip.pyround(1.5), 2, "pyround: 1.5 -> 2")
eq(Rip.pyround(4.5), 4, "pyround: 4.5 -> 4")
eq(Rip.pyround(2.25), 2, "pyround: 2.25 -> 2")
eq(Rip.pyround(2.75), 3, "pyround: 2.75 -> 3")

do -- runs: every shape survives the round trip
  local cases = {
    { 0, 0, 0, 0 }, { 5 }, { 1, 2, 3, 4, 5 }, { 7, 7, 1, 2, 2, 2, 3 },
  }
  local long = {}
  for i = 1, 700 do long[i] = (i % 300 < 150) and 0 or (i % 7) end
  cases[#cases + 1] = long
  local lits = {}
  for i = 1, 300 do lits[i] = i % 251 end
  cases[#cases + 1] = lits
  for n, px in ipairs(cases) do
    local packed = Rip.packRuns(px, #px)
    local back = Rip.unpackRuns(packed, #px)
    local same = #back == #px
    for i = 1, #px do same = same and back[i] == px[i] end
    check(same, "packRuns / unpackRuns round trip, case " .. n)
  end
  local empty = {}
  for i = 1, 4000 do empty[i] = 0 end
  check(#Rip.packRuns(empty, #empty) <= 64, "long transparent stretches pack small")
end

do -- PX: literals, a pattern and a back-reference (built by hand)
  -- header: "PKDPX", u16 length, 9 flag nibbles (flag k = the nibble that means pattern k),
  -- u32 size, data at 0x14
  local flags = { 15, 14, 13, 12, 11, 10, 9, 8, 7 } -- hi nibble 15 = pattern k 0 (lo x4)
  local data = {
    0xE0,             -- control: 3 literals, then the rest are not
    0x11, 0x22, 0x33,
    0xF5,             -- pattern k = 0, lo 5 -> 0x55 0x55
    0x0F, 0xFB,       -- back-reference: hi 0 -> 3 bytes from n - 0x1000 + 0xFFB = 0 (the start)
  }
  local b = { string.byte("PKDPX", 1, 5) }
  local total = 0x14 + #data
  b[6], b[7] = total % 256, math.floor(total / 256)
  for k = 1, 9 do b[7 + k] = flags[k] end
  for k = 17, 20 do b[k] = 0 end
  for _, v in ipairs(data) do b[#b + 1] = v end
  local out = Rip.unpx(b)
  check(out[1] == 0x11 and out[2] == 0x22 and out[3] == 0x33, "PX literals")
  check(out[4] == 0x55 and out[5] == 0x55, "PX pattern nibble (k = 0): four copies of lo")
  check(out[6] == 0x11 and out[7] == 0x22 and out[8] == 0x33 and out[9] == nil, "PX back-reference")
end

do -- the foam band: bowl rows of a 1-row sheet (one 20 x 10 cell, a block body)
  local W, H = 20, 10
  local px = {}
  for y = 0, H - 1 do for x = 0, W - 1 do px[y * W + x + 1] = (x >= 4 and x <= 15) and 3 or 0 end end
  local entry = { cw = 20, ch = 10, cols = 1, waterline = 8, bowl = 2 }
  local band = Rip.band(px, W, H, entry, 1, 9)
  -- rows 6 and 7: row 6 = edge foam (width 12 -> edge 1) + body, row 7 all foam, inset round(1 * 1.5) = 2
  eq(band[6 * W + 4 + 1], 9, "band: the bowl's top row starts with foam")
  eq(band[6 * W + 5 + 1], 3, "band: inside it the body")
  eq(band[6 * W + 15 + 1], 9, "band: and ends with foam")
  eq(band[7 * W + 5 + 1], 0, "band: the last row is inset (round(1.5) = 2)")
  eq(band[7 * W + 6 + 1], 9, "band: the last row is all foam")
  eq(band[5 * W + 8 + 1], 0, "band: nothing above the bowl")
end

-- ------------------------------------------------------------------ fingerprints (any region)

local function le32(v) return string.char(v % 256, math.floor(v / 256) % 256, math.floor(v / 65536) % 256,
  math.floor(v / 16777216) % 256) end

do
  local t = Rip.bytesOf("123456789")
  eq(Rip.fingerprint(t), "cbf43926:9", "fingerprint: the CRC-32 check value + size")
  eq(Rip.fingerprint({}, 0), "00000000:0", "fingerprint: an empty piece")
  local r = setmetatable({ fp = { a = "cbf43926:9" } }, { __index = Rip })
  eq(r:verify("a", t), nil, "verify: the reference bytes pass")
  t[1] = 0x30
  eq(r:verify("a", t), Rip.DIFFERS, "verify: one byte off -> differs")
  eq(r:verify("b", t), Rip.NO_FP, "verify: no fingerprint -> skipped")
  eq(setmetatable({}, { __index = Rip }):verify("a", t), nil, "verify: no fingerprints at all -> not checked")
end

-- a tiny NDS image: header with the game code, a file system holding one file "a"
local function tinyRom(code)
  local fnt = le32(8) .. string.char(0, 0, 1, 0) .. string.char(1) .. "a" .. string.char(0)
  local fat = le32(0x300) .. le32(0x304)
  local head = ("\0"):rep(12) .. code
  head = head .. ("\0"):rep(0x40 - #head) .. le32(0x200) .. le32(#fnt) .. le32(0x280) .. le32(#fat)
  head = head .. ("\0"):rep(0x15C - #head) .. string.char(0x56, 0xCF) -- the logo CRC
  local crc = Rip.crc16(Rip.bytesOf(head), 1, 0x15E)
  head = head .. string.char(crc % 256, math.floor(crc / 256))
  head = head .. ("\0"):rep(0x200 - #head)
  local img = head .. fnt .. ("\0"):rep(0x80 - #fnt) .. fat .. ("\0"):rep(0x80 - #fat) .. "DATA"
  return function(off, len) return img:sub(off + 1, off + len) end
end

do
  eq(Rip.inspect(tinyRom("C2SE")), "ok", "inspect: USA (C2SE)")
  eq(Rip.inspect(tinyRom("C2SP")), "ok", "inspect: Europe (C2SP) too")
  local rom = Rip._openFs(tinyRom("C2SP"), nil, "C2SP")
  check(rom and rom.fileRange("a") == 0x300 and rom.code == "C2SP", "openFs: reads the file system")
  local kind, why = Rip.inspect(tinyRom("YFTE"))
  check(kind == "invalid" and why:find("YFTE"), "inspect: another DS game -> invalid (" .. tostring(why) .. ")")
  local none, problem, pwhy = Rip.openRom(tinyRom("C2SE"))
  check(none == nil and problem == "invalid" and pwhy:find("missing"),
    "openRom: Explorers of Sky's code without its sprite files -> invalid")
  -- a damaged header (its CRC no longer fits) over plain data: not a DS ROM
  local good = tinyRom("C2SE")
  local function poke(off, len)
    local str = good(off, len)
    if off == 0 and len >= 0x20 then str = str:sub(1, 0x1F) .. "X" .. str:sub(0x21) end
    return str
  end
  eq(Rip.inspect(poke), "invalid", "inspect: header CRC wrong, plain data -> invalid")
  -- random bytes (an encrypted image): no header, 8 bits a byte
  local seed, parts = 12345, {}
  for i = 1, 70000 do
    seed = (seed * 1103515245 + 12345) % 2147483648
    parts[i] = string.char(math.floor(seed / 65536) % 256)
  end
  local rnd = table.concat(parts)
  local rk, rwhy = Rip.inspect(function(off, len) return rnd:sub(off + 1, off + len) end)
  eq(rk, "encrypted", "inspect: random data -> encrypted (" .. tostring(rwhy) .. ")")
  -- an archive holding the ROM, and a tiny file
  local zip = "PK\3\4" .. rnd:sub(1, 1000)
  local zk, zwhy = Rip.inspect(function(off, len) return zip:sub(off + 1, off + len) end)
  check(zk == "invalid" and zwhy:find("zip"), "inspect: a .zip -> invalid (" .. tostring(zwhy) .. ")")
  eq(Rip.inspect(function() return "abc" end), "invalid", "inspect: too small -> invalid")
  check(Rip.entropy(("a"):rep(100)) == 0, "entropy: one byte value -> 0 bits")
  eq(Rip.secureArea(function() return "\255\222\255\231\255\222\255\231" end), "decrypted", "secure area: decrypted magic")
  eq(Rip.secureArea(function() return "12345678" end), "encrypted", "secure area: anything else -> encrypted (logged only)")
end

-- a ROM stand-in with ready-made packs / kaomado over one byte string
local function packRom(entries, fp, kaoBytes)
  local data, tabs = {}, {}
  for _, name in ipairs(Rip.GROUP_ORDER) do
    local body = entries[name] or ""
    tabs[name] = { off = #table.concat(data), count = 1, tab = Rip.bytesOf(le32(0) .. le32(#body)) }
    data[#data + 1] = body
  end
  local kaoOff = #table.concat(data)
  data[#data + 1] = kaoBytes or ""
  local img = table.concat(data)
  return setmetatable({ read = function(off, len) return img:sub(off + 1, off + len) end,
    packs = tabs, wans = {}, bad = {}, fp = fp,
    _kao = kaoBytes and { off = kaoOff, len = #kaoBytes } }, { __index = Rip })
end

do
  local fp = { ["m_attack:0"] = "00000000:0", ["m_ground:0"] = "00000000:0", ["monster:0"] = "00000000:0" }
  local w, why = packRom({}, fp):groupWan(0, 0)
  check(w == nil and why == "no group", "groupWan: all empty, as the reference -> no group")
  w, why = packRom({ m_ground = "XYZ" }, fp):groupWan(0, 0)
  check(w == nil and why == Rip.DIFFERS, "groupWan: an entry unlike the reference stops it (differs)")
  local rom = packRom({}, { ["m_attack:0"] = "00000000:0" })
  w, why = rom:groupWan(0, 0)
  eq(why, Rip.NO_FP, "groupWan: an entry with no fingerprint stops it")
  local _, msg = rom:sheetFor({ s = 0, g = 0, fw = 8, fh = 8 }, {})
  eq(msg, Rip.NO_FP, "sheetFor: hands the reason on")
  -- a portrait record unlike the reference's
  local kao = ("\0"):rep(160) .. le32(0) -- block 1 emotion 0 -> slot at 160
  kao = kao:sub(1, 160) .. le32(200) .. kao:sub(165)
  kao = kao .. ("\0"):rep(200 - #kao) .. ("\1"):rep(48) .. "AT4PX" .. string.char(0x12, 0) .. ("\0"):rep(11)
  local pr = packRom({}, { ["k:1:0"] = "deadbeef:66" }, kao)
  local pal, pwhy = pr:portrait(1, 0)
  check(pal == nil and pwhy == Rip.DIFFERS, "portrait: a record unlike the reference -> differs")
  pal, pwhy = pr:portrait(1, 1)
  check(pal == nil and pwhy == Rip.NO_FP, "portrait: none there and none recorded -> skipped")
  -- bakeItem lists what it skipped
  local skipped = {}
  local wrote = {}
  local s, f = pr:bakeItem({ key = "7", sheets = { { anim = "walk", rip = { s = 0, g = 0, fw = 8, fh = 8 }, entry = {} } },
    faces = { { col = 0, b = 1, e = 0 } } }, function(p) wrote[#wrote + 1] = p end, "d", skipped)
  check(s == 0 and f == 0 and #wrote == 0, "bakeItem: nothing written from pieces that differ")
  eq(table.concat(skipped, ","), "7/walk,7#0", "bakeItem: the skipped sheet and face")
end

-- ------------------------------------------------------------------ cache file <-> runtime

do
  local W, H = 6, 2
  local px = { 0, 1, 1, 2, 0, 0,
               3, 3, 3, 3, 0, 4 }
  local palette = { [0] = { 9, 9, 9 }, { 10, 20, 30 }, { 40, 50, 60 }, { 70, 80, 90 }, { 232, 232, 248 } }
  local file = Rip.sheetFile(px, W, H, palette, 4)
  local w, h, rgba = PmdRip.decodeSheet(file)
  eq(w, 6, "decodeSheet: width")
  eq(h, 2, "decodeSheet: height")
  eq(#rgba, W * H * 4, "decodeSheet: rgba size")
  eq(rgba:sub(1, 4), "\0\0\0\0", "decodeSheet: index 0 is transparent (whatever colour 0 is)")
  eq(rgba:sub(5, 8), string.char(10, 20, 30, 255), "decodeSheet: an opaque colour")
  -- shiny: (10, 20, 30) -> (1, 2, 3); the foam colour is never mapped
  local cmap = PmdRip._mapOf({ 10, 20, 30, 1, 2, 3, 232, 232, 248, 0, 0, 0 }, {})
  local _, _, shiny = PmdRip.decodeSheet(file, cmap)
  eq(shiny:sub(5, 8), string.char(1, 2, 3, 255), "decodeSheet: a shiny colour through the map")
  eq(shiny:sub(13, 16), string.char(40, 50, 60, 255), "decodeSheet: an unmapped colour stays")
  eq(shiny:sub(45, 48), string.char(232, 232, 248, 255), "decodeSheet: foam keeps its colour")
  check(PmdRip.decodeSheet("nope") == nil, "decodeSheet: not a sheet file -> nil")
  check(PmdRip.decodeSheet(file:sub(1, #file - 1)) == nil, "decodeSheet: a cut file -> nil")

  -- shiny touch-ups: bytes written by tools/pmd_shiny_fix.py (walk/7: pixels 0, 2, 3, 7, 8,
  -- 11; idle/7: pixel 300)
  local bin = "\80\83\70\49\2\0\6\105\100\108\101\47\55\36\0\0\0\9\0\0\0\6\119\97\108\107\47\55\45\0\0\0"
    .. "\31\0\0\0\1\0\1\2\3\172\2\1\0\5\0\5\5\5\7\7\7\8\8\8\6\6\6\1\1\1\0\1\0\1\2\1\2\3\2\3\3\2\1\4"
  local tbl = PmdRip.parseFixTable(bin)
  check(tbl and tbl["walk/7"] and tbl["idle/7"], "parseFixTable: both sheets")
  check(PmdRip.parseFixTable("nope") == nil, "parseFixTable: not a fix file -> nil")
  local idle = PmdRip.decodeFixes(bin, tbl["idle/7"][1], tbl["idle/7"][2])
  eq(idle.n, 1, "decodeFixes: one pixel")
  eq(idle.pos[1], 300, "decodeFixes: a two-byte gap")
  eq(idle.col[1], string.char(1, 2, 3, 255), "decodeFixes: its colour")
  local fix = PmdRip.decodeFixes(bin, tbl["walk/7"][1], tbl["walk/7"][2])
  eq(table.concat(fix.pos, ","), "0,2,3,7,8,11", "decodeFixes: runs and gaps")
  local _, _, fixed = PmdRip.decodeSheet(file, cmap, fix)
  local function at(s, k) return s:sub(k * 4 + 1, k * 4 + 4) end
  eq(at(fixed, 0), "\0\0\0\0", "fix: never paints a blank pixel")
  eq(at(fixed, 1), string.char(1, 2, 3, 255), "fix: other pixels keep the map's colour")
  eq(at(fixed, 2), string.char(7, 7, 7, 255), "fix: a touched pixel (literal run)")
  eq(at(fixed, 3), string.char(8, 8, 8, 255), "fix: the next one")
  eq(at(fixed, 6), string.char(70, 80, 90, 255), "fix: before a touched pair")
  eq(at(fixed, 7), string.char(6, 6, 6, 255), "fix: inside a run")
  eq(at(fixed, 8), string.char(6, 6, 6, 255), "fix: inside a run, next")
  eq(at(fixed, 9), string.char(70, 80, 90, 255), "fix: the run goes on")
  eq(at(fixed, 11), string.char(232, 232, 248, 255), "fix: never paints the foam")
  eq(#fixed, W * H * 4, "fix: size kept")
  -- a long run split by touch-ups (first, middle pair, last pixel)
  local long = {}
  for k = 1, 20 do long[k] = 1 end
  local runFile = Rip.sheetFile(long, 20, 1, palette, nil)
  local c = string.char(9, 8, 7, 255)
  local _, _, split = PmdRip.decodeSheet(runFile, nil, { pos = { 0, 5, 6, 19 }, col = { c, c, c, c }, n = 4 })
  local o = string.char(10, 20, 30, 255)
  eq(split, c .. o:rep(4) .. c .. c .. o:rep(12) .. c, "fix: a run split at its touch-ups")
  local _, _, plain = PmdRip.decodeSheet(runFile)
  eq(plain, o:rep(20), "fix: none -> the plain run")
end

do -- faces
  local pal = {}
  for i = 0, 15 do pal[i] = { i, i * 2, i * 3 } end
  local px = {}
  for i = 1, 1600 do px[i] = i % 16 end
  local file = Rip.facesFile({ { col = 3, pal = pal, px = px } })
  local faces = PmdRip.decodeFaces(file)
  eq(#faces, 1, "decodeFaces: one face")
  eq(faces[1].col, 3, "decodeFaces: its column")
  eq(#faces[1].rgba, 6400, "decodeFaces: 40 x 40 RGBA")
  eq(faces[1].rgba:sub(1, 4), string.char(1, 2, 3, 255), "decodeFaces: opaque, palette colour of index 1")
end

-- ------------------------------------------------------------------ planning and gating

local function indexes()
  local index = { ripVersion = "abc", dex = {
    ["1"] = { shinyMap = { 1, 1, 1, 2, 2, 2 },
      walk = { cw = 10, ch = 10, cols = 2, waterline = 8, bowl = 2, rip = { s = 0, g = 0, fw = 8, fh = 8, box = { 0, 0, 6, 6 } } },
      idle = { cw = 10, ch = 10, cols = 1, rip = { s = 0, g = 7, fw = 8, fh = 8, box = { 0, 0, 6, 6 } } },
      eat = { cw = 10, ch = 10, cols = 1 } },              -- community art: shipped, never hidden
    ["2"] = { walk = { cw = 10, ch = 10, cols = 1 }, idle = { cw = 10, ch = 10, cols = 1 } },
    ["479-heat"] = { walk = { cw = 10, ch = 10, cols = 1 },
      hop = { cw = 10, ch = 10, cols = 1, rip = { s = 9, g = 10, fw = 8, fh = 8, box = { 0, 0, 6, 6 } } },
      idle = { cw = 10, ch = 10, cols = 1 } },
  } }
  local pindex = { ripVersion = "def", dex = {
    ["1"] = { emotions = { "Normal", "Happy", "Sad" }, rip = { b = 1, e = { 0, -1, { 5, 5 } } } },
    ["2"] = { emotions = { "Normal" } },
  } }
  return index, pindex
end

do
  local index, pindex = indexes()
  local sheets, items = PmdRip.plan(index, pindex)
  eq(#items, 2, "plan: species with official art (1, 479-heat)")
  check(sheets["assets/pmd/walk/001-normal.png"] ~= nil, "plan: an official walk sheet is served")
  check(sheets["assets/pmd/walk/001-shiny.png"].shiny, "plan: its shiny too")
  check(sheets["assets/pmd/foamwalk/001-normal.png"].foam, "plan: its foam band (it has a waterline)")
  check(sheets["assets/pmd/foamidle/001-normal.png"] == nil, "plan: no band without a waterline")
  check(sheets["assets/pmd/eat/001-normal.png"] == nil, "plan: community art is not served")
  check(sheets["assets/pmd/hop/479-heat-normal.png"] ~= nil, "plan: a form's key is kept as it is")
  check(sheets["assets/pmd/portraits/001-normal.png"].portrait, "plan: a portrait sheet with official faces")
  local one = items[1].key == "1" and items[1] or items[2]
  eq(#one.faces, 2, "plan: two official faces")
  eq(one.faces[2].b, 5, "plan: a face from another block")
  eq(one.faces[1].b, 1, "plan: a face from the main block")
  eq(#one.sheets, 2, "plan: two official sheets for the job")
end

do -- boot without a ready cache: everything official hidden, no import -> stays hidden
  local index, pindex = indexes()
  local written = {}
  local mod = {
    cache = { read = function() return nil end, write = function(_, p, b) written[p] = b return true end },
    imports = { info = function() return nil, "missing" end },
    job = { available = function() return true end },
    log = { info = function() end },
  }
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(index.dex["1"].walk == nil and index.dex["1"].idle == nil, "gate: official walk / idle hidden")
  check(index.dex["1"].eat ~= nil, "gate: community art stays")
  check(index.dex["479-heat"].hop == nil and index.dex["479-heat"].walk ~= nil, "gate: a form's official hop hidden")
  eq(pindex.dex["1"].emotions[1], "", "gate: an official face column is blanked out")
  eq(pindex.dex["1"].emotions[2], "Happy", "gate: a community face stays (same column)")
  eq(#pindex.dex["1"].emotions, 3, "gate: columns keep their places")
  eq(PmdRip.status(), "no Explorers of Sky import", "status: no import")
  check(not PmdRip.serves("assets/pmd/walk/001-normal.png"), "serves nothing until ready")
  index.dex["479-heat"].grounded = true -- SpriteSource.groundPmd ran while its hop was hidden
  PmdRip._gate(false)
  check(index.dex["1"].walk ~= nil and pindex.dex["1"].emotions[1] == "Normal", "ungate: all back")
  check(index.dex["479-heat"].hop ~= nil and index.dex["479-heat"].grounded == nil,
    "ungate: grounded again next time (the restored hop too)")
end

do -- jobs: started with the import, finished -> marker, ready, listeners, ungated
  local index, pindex = indexes()
  local written, runs, polls = {}, {}, 0
  local mod = {
    cache = { read = function(_, p) return written[p] end, write = function(_, p, b) written[p] = b return true end,
              delete = function(_, p) written[p] = nil return true end },
    imports = { info = function() return { size = 1 } end },
    job = {
      available = function() return true end,
      run = function(_, script, arg, opts)
        runs[#runs + 1] = { script = script, arg = arg, opts = opts }
        return { n = #runs }
      end,
      poll = function(_, h)
        polls = polls + 1
        if polls <= 2 then return { status = "pending" } end
        return { status = "ok", result = { sheets = 3, faces = 1, errors = {} } }
      end,
      release = function() end,
    },
    log = { info = function() end },
  }
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  eq(#runs, 2, "start: two jobs")
  eq(runs[1].script, "jobs/pmd_rip.lua", "start: the job script")
  check(runs[1].opts.assetIO == true, "start: with asset I/O")
  eq(#runs[1].arg.items + #runs[2].arg.items, 2, "start: the species split between them")
  eq(PmdRip.status(), "building", "status: building")
  check(PmdRip.importPresent(mod), "importPresent: the import is there")
  -- progress: each job writes its count of sheets + faces done to its own file
  local p1, p2 = runs[1].arg.progress, runs[2].arg.progress
  check(p1 and p2 and p1 ~= p2, "start: each job has its own progress file")
  eq(written[p1], "0", "start: progress files reset (not a last run's)")
  local total = 0
  for _, r in ipairs(runs) do for _, it in ipairs(r.arg.items) do total = total + #it.sheets + #it.faces end end
  check(total > 0, "start: there is work to count (" .. total .. ")")
  eq(PmdRip.progress(), 0, "progress: 0 at the start")
  written[p1] = tostring(total - 1)
  for _ = 1, PmdRip.PROGRESS_EVERY do PmdRip.progress() end
  eq(PmdRip.progress(), (total - 1) / total, "progress: the jobs' counts over all the work")
  written[p1] = "0"
  for _ = 1, PmdRip.PROGRESS_EVERY do PmdRip.progress() end
  eq(PmdRip.progress(), (total - 1) / total, "progress: never goes backwards")
  local fired = 0
  PmdRip.onReady(function() fired = fired + 1 end)
  PmdRip.tick()
  check(not PmdRip.ready(), "tick: still pending")
  PmdRip.tick()
  check(PmdRip.ready(), "tick: done")
  eq(written["pmdrip/done"], "abc-def\n1:00000000", "tick: the marker holds the recipe version + the import")
  check(written[p1] == nil and written[p2] == nil, "tick: the progress files are removed")
  eq(PmdRip.progress(), nil, "progress: nil once ready")
  eq(fired, 1, "tick: onReady ran once")
  check(index.dex["1"].walk ~= nil, "tick: official art back in the index")
  check(PmdRip.serves("assets/pmd/walk/001-normal.png"), "serves official sheets once ready")
  check(not PmdRip.serves("assets/pmd/eat/001-normal.png"), "never a community sheet")
end

do -- a ready cache from an earlier run: nothing hidden, no job
  local index, pindex = indexes()
  local runs = 0
  local mod = {
    cache = { read = function(_, p) return p == "pmdrip/done" and "abc-def" or nil end },
    imports = { info = function() return {} end },
    job = { available = function() return true end, run = function() runs = runs + 1 return {} end },
    log = { info = function() end },
  }
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(PmdRip.ready() and runs == 0, "a matching marker: ready at once, no job")
  check(index.dex["1"].walk ~= nil, "a matching marker: nothing hidden")
  -- an old marker (other recipes): rebuilt
  index, pindex = indexes()
  mod.cache.read = function() return "old-version" end
  mod.cache.write = function() return true end
  mod.job.poll = function() return { status = "pending" } end
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(not PmdRip.ready() and runs == 2, "another version's marker: rebuilt")
  -- not the PMD style: hidden, built later
  index, pindex = indexes()
  runs = 0
  PmdRip._reset()
  PmdRip.init(mod, index, pindex, false)
  eq(runs, 0, "not the PMD style: no job yet")
  PmdRip.start()
  eq(runs, 2, "start() later: the jobs")
end

do -- pieces the ROM did not match: kept hidden now and on the next boot
  local index, pindex = indexes()
  local written, runs = {}, {}
  local mod = {
    cache = { read = function(_, p) return written[p] end, write = function(_, p, b) written[p] = b return true end,
              delete = function(_, p) written[p] = nil return true end },
    imports = { info = function() return {} end },
    job = {
      available = function() return true end,
      run = function(_, script, arg) runs[#runs + 1] = arg return { n = #runs } end,
      poll = function(_, h)
        local skipped = h.n == 1 and { "1/idle", "1#2" } or {}
        return { status = "ok", result = { sheets = 1, faces = 1, errors = {}, skipped = skipped, code = "C2SP" } }
      end,
      release = function() end,
    },
    log = { info = function() end },
  }
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(type(runs[1].fp) == "table" and runs[1].fp["monster:1"], "start: the jobs get the fingerprints")
  PmdRip.tick()
  check(PmdRip.ready(), "skips: still ready")
  eq(written["pmdrip/skipped"], "1#2\n1/idle", "skips: listed in the cache")
  eq(PmdRip.skippedCount(), 2, "skips: counted")
  check(index.dex["1"].walk ~= nil and index.dex["1"].idle == nil, "skips: the matched walk back, the idle hidden")
  check(PmdRip.serves("assets/pmd/walk/001-normal.png"), "skips: the walk served")
  check(not PmdRip.serves("assets/pmd/idle/001-normal.png"), "skips: the idle not served")
  eq(pindex.dex["1"].emotions[1], "Normal", "skips: a matched face back")
  eq(pindex.dex["1"].emotions[3], "", "skips: a skipped face column stays blank")
  check(PmdRip.serves("assets/pmd/portraits/001-normal.png"), "skips: a portrait with some faces still served")
  -- the next boot reads the list
  index, pindex = indexes()
  runs = {}
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(PmdRip.ready() and #runs == 0, "next boot: ready, no job")
  check(index.dex["1"].walk ~= nil and index.dex["1"].idle == nil, "next boot: the skipped idle still hidden")
  eq(pindex.dex["1"].emotions[3], "", "next boot: the skipped face still blank")
  check(not PmdRip.serves("assets/pmd/idle/001-normal.png"), "next boot: the idle not served")
  -- every official face skipped: no faces file, so the portrait is not served
  written["pmdrip/skipped"] = "1#0\n1#2"
  index, pindex = indexes()
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  check(not PmdRip.serves("assets/pmd/portraits/001-normal.png"), "all faces skipped: the portrait not served")
  eq(pindex.dex["1"].emotions[2], "Happy", "all faces skipped: community faces still there")
end

do -- an import that cannot be used: told apart, remembered until it is replaced
  local function setup(result, info)
    local index, pindex = indexes()
    local written, runs = {}, 0
    local mod = {
      cache = { read = function(_, p) return written[p] end, write = function(_, p, b) written[p] = b return true end,
                delete = function(_, p) written[p] = nil return true end },
      imports = { info = function() return info end },
      job = {
        available = function() return true end,
        run = function() runs = runs + 1 return { n = runs } end,
        poll = function() return { status = "ok", result = result } end,
        release = function() end,
      },
      log = { info = function() end },
    }
    PmdRip._reset()
    PmdRip.init(mod, index, pindex)
    return mod, written, function() return runs end, index, pindex
  end
  local info = { size = 100, modtime = 7 }
  local mod, written, runs, index, pindex = setup({ problem = "encrypted", why = "random", sheets = 0, faces = 0 }, info)
  eq(PmdRip.problem(), "wait", "problem: wait while the jobs run")
  PmdRip.tick()
  eq(PmdRip.problem(), "encrypted", "problem: encrypted")
  check(not PmdRip.ready(), "encrypted: not ready")
  eq(written["pmdrip/done"], nil, "encrypted: no marker")
  eq(written["pmdrip/bad"], "100:00000000\nencrypted\nrandom", "encrypted: remembered for this import")
  check(index.dex["1"].walk == nil, "encrypted: official art stays hidden")
  -- the next boot, same file: not read again
  index, pindex = indexes()
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  eq(runs(), 2, "same file next boot: no new job")
  eq(PmdRip.problem(), "encrypted", "same file next boot: still encrypted")
  -- replaced (another file): read again
  info.size = 101
  index, pindex = indexes()
  PmdRip._reset()
  PmdRip.init(mod, index, pindex)
  eq(runs(), 4, "replaced: read again")
  -- an Explorers of Sky header, but every piece differs: invalid
  setup({ sheets = 0, faces = 0, skipped = { "1/walk", "1/idle", "1#0" }, errors = {} }, { size = 5, modtime = 1 })
  PmdRip.tick()
  eq(PmdRip.problem(), "invalid", "nothing matched: invalid")
  -- a fine rebuild clears an old bad note and marks the cache with the import
  local _, w2 = setup({ sheets = 3, faces = 1, skipped = {}, errors = {} }, { size = 5, modtime = 2 })
  w2["pmdrip/bad"] = "5:1\ninvalid\nx"
  PmdRip.tick()
  check(PmdRip.ready() and PmdRip.problem() == nil, "rebuilt: ready, no problem")
  eq(w2["pmdrip/bad"], nil, "rebuilt: the bad note is gone")
  eq(w2["pmdrip/done"], "abc-def\n5:00000000", "rebuilt: the marker names the import")
  -- that cache with the same import: ready; with another import: rebuilt; import removed: ready
  local readyRuns = 0
  local function boot(i)
    local idx, pidx = indexes()
    local m = { cache = { read = function(_, p) return w2[p] end, write = function() return true end },
                imports = { info = function() return i end },
                job = { available = function() return true end, run = function() readyRuns = readyRuns + 1 return {} end,
                        poll = function() return { status = "pending" } end },
                log = { info = function() end } }
    PmdRip._reset()
    PmdRip.init(m, idx, pidx)
    return PmdRip.ready()
  end
  check(boot({ size = 5, modtime = 2 }) and readyRuns == 0, "marker: same import -> ready")
  check(boot(nil) and readyRuns == 0, "marker: import removed after the rebuild -> still ready")
  check(not boot({ size = 6 }) and readyRuns == 2, "marker: another import -> rebuilt")
  -- the identity reads the file: same size, other bytes -> another identity
  local function idOf(bytes)
    return PmdRip.identity({ imports = { info = function() return { size = #bytes } end,
      read = function(_, _, off, len) return bytes:sub(off + 1, off + len) end } })
  end
  local a1, a2 = ("x"):rep(9000), ("x"):rep(4600) .. "y" .. ("x"):rep(4399)
  check(idOf(a1) == idOf(a1), "identity: the same bytes -> the same")
  check(idOf(a1) ~= idOf(a2), "identity: one byte in the middle changed -> another")
  check(idOf("C2SE" .. a1) ~= idOf("C2SP" .. a1), "identity: USA and Europe told apart (the header)")
  -- missing
  local _, _, _, _, _ = setup(nil, nil)
  eq(PmdRip.problem(), "missing", "problem: no import -> missing")
end

do -- a development bake (no recipes): nothing to do
  PmdRip._reset()
  local index = { dex = { ["1"] = { walk = {}, idle = {} } } }
  check(not PmdRip.init({}, index, nil), "no ripVersion: off")
  eq(PmdRip.status(), "off", "status: off")
end

PmdRip._reset()
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("all pmd_rip tests passed")
