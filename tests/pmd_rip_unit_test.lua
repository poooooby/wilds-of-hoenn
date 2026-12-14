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

do -- blockReader: the same bytes as direct reads, from whole blocks, never past the end
  local data = {}
  for i = 1, 1000 do data[i] = string.char((i * 37) % 256) end
  data = table.concat(data)
  local calls, past = 0, false
  local function raw(off, len)
    calls = calls + 1
    if off + len > #data then past = true end
    return data:sub(off + 1, off + len)
  end
  local read = Rip.blockReader(raw, #data, 64, 3)
  local same = true
  local seed = 7
  for _ = 1, 400 do
    seed = (seed * 1103515245 + 12345) % 2147483648
    local off = seed % 990
    local len = 1 + math.floor(seed / 7) % math.min(150, #data - off)
    if read(off, len) ~= data:sub(off + 1, off + len) then same = false end
  end
  check(same, "blockReader: 400 random reads, the same bytes (one block, spanning, longer than two)")
  check(not past, "blockReader: never asks past the file's end")
  eq(read(990, 10), data:sub(991, 1000), "blockReader: the file's last bytes")
  eq(read(5, 0), "", "blockReader: an empty read")
  calls = 0
  local fresh = Rip.blockReader(raw, #data, 64, 3)
  for off = 0, 63, 4 do fresh(off, 4) end
  eq(calls, 1, "blockReader: sixteen reads inside one block -> one read of the file")
  fresh(200, 300)
  eq(calls, 2, "blockReader: a read longer than two blocks goes straight through")
  check(Rip.blockReader(raw, nil) == raw, "blockReader: unknown size -> the plain reads")
  -- the cache keeps the LAST `keep` blocks, long past the first evictions
  calls = 0
  local walk = Rip.blockReader(raw, #data, 10, 3)
  for b = 0, 99 do walk(b * 10, 1) end -- 100 blocks, one after the other
  eq(calls, 100, "blockReader: a walk through the file reads each block once")
  for b = 97, 99 do walk(b * 10, 1) end
  eq(calls, 100, "blockReader: the last three blocks are still kept")
  walk(0, 1)
  eq(calls, 101, "blockReader: the first block was let go")
  walk(960, 1)
  eq(calls, 102, "blockReader: ...and the fourth-last too (only `keep` are held)")
end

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

PmdRip.CHUNK = 1 -- one species a part: the two test species make two parts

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
  eq(#runs, 2, "start: two parts, two jobs at once")
  eq(runs[1].script, "jobs/pmd_rip.lua", "start: the job script")
  check(runs[1].opts.assetIO == true, "start: with asset I/O")
  eq(#runs[1].arg.items + #runs[2].arg.items, 2, "start: the species split between them")
  eq(PmdRip.status(), "building", "status: building")
  check(PmdRip.importPresent(mod), "importPresent: the import is there")
  -- progress: each job writes its count of sheets + faces done to its slot's file
  local p1, p2 = runs[1].arg.progress, runs[2].arg.progress
  check(p1 and p2 and p1 ~= p2, "start: each part has its own progress file")
  eq(written[p1], nil, "start: no progress file written before a job writes one (cleared as each part ends)")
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
  check(written["pmdrip/part/1"] == nil and written["pmdrip/part/2"] == nil, "tick: the part notes are removed")
  eq(PmdRip.progress(), nil, "progress: nil once ready")
  eq(fired, 1, "tick: onReady ran once")
  check(index.dex["1"].walk ~= nil, "tick: official art back in the index")
  check(PmdRip.serves("assets/pmd/walk/001-normal.png"), "serves official sheets once ready")
  check(not PmdRip.serves("assets/pmd/eat/001-normal.png"), "never a community sheet")
end

-- a fake job engine: run -> handle; results[n] = what poll answers for the n-th job (nil = pending)
local function jobEngine(opts)
  opts = opts or {}
  local e = { written = {}, runs = {}, results = {}, refuse = 0, info = opts.info or { size = 1 } }
  e.mod = {
    cache = { read = function(_, p) return e.written[p] end,
              write = function(_, p, b) e.written[p] = b return true end,
              delete = function(_, p) e.written[p] = nil return true end },
    imports = { info = function() return e.info end },
    job = {
      available = function() return true end,
      run = function(_, script, arg)
        if e.refuse > 0 then
          e.refuse = e.refuse - 1
          return nil, "too many jobs in flight"
        end
        e.runs[#e.runs + 1] = arg
        return { n = #e.runs }
      end,
      poll = function(_, h) return e.results[h.n] or { status = "pending" } end,
      release = function() end,
    },
    log = { info = function() end },
  }
  return e
end
local function ok(sheets, faces, skipped)
  return { status = "ok", result = { sheets = sheets, faces = faces, errors = {}, skipped = skipped or {}, code = "C2SE" } }
end

do -- more parts than job slots: queued, each part noted as it finishes
  local oldJobs = PmdRip.JOBS
  PmdRip.JOBS = 1
  local index, pindex = indexes()
  local e = jobEngine()
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  eq(#e.runs, 1, "queue: one slot, one job running")
  local firstKey = e.runs[1].items[1].key
  e.results[1] = ok(2, 1, { firstKey .. "/idle" })
  PmdRip.tick()
  eq(#e.runs, 2, "queue: the next part starts when a slot frees")
  check(e.written["pmdrip/part/1"] ~= nil, "queue: the finished part is noted")
  local r = PmdRip._parsePart(e.written["pmdrip/part/1"], "abc-def", "1:00000000", PmdRip._state().parts[1].sig)
  check(r and r.sheets == 2 and r.faces == 1 and r.skipped[1] == firstKey .. "/idle" and r.code == "C2SE",
    "queue: the note holds the part's result")
  check(PmdRip._parsePart(e.written["pmdrip/part/1"], "other", "1:00000000", PmdRip._state().parts[1].sig) == nil,
    "part note: another recipe version -> not used")
  check(PmdRip._parsePart(e.written["pmdrip/part/1"], "abc-def", "2:00000000", PmdRip._state().parts[1].sig) == nil,
    "part note: another import -> not used")
  check(e.runs[1].progress ~= e.runs[2].progress, "queue: the next part in the slot has its own progress file")
  -- the first part's job still writing after it was let go (past its time budget): its count
  -- never lands on the part now running in that slot
  e.written[e.runs[1].progress] = "999"
  for _ = 1, PmdRip.PROGRESS_EVERY do PmdRip.progress() end
  local st = PmdRip._state()
  eq(PmdRip.progress(), st.parts[1].work / st.work, "queue: progress counts the finished part (a stray count ignored)")
  e.results[2] = ok(1, 0)
  PmdRip.tick()
  check(PmdRip.ready(), "queue: all parts done -> ready")
  eq(e.written["pmdrip/skipped"], firstKey .. "/idle", "queue: skips gathered over the parts")
  PmdRip.JOBS = oldJobs
end

do -- a part that fails is tried again; failing twice stops the attempt, the rest resumes later
  local index, pindex = indexes()
  local e = jobEngine()
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.results[1] = ok(3, 1)
  e.results[2] = { status = "error", err = "job exceeded its 300s budget" }
  PmdRip.tick()
  eq(#e.runs, 3, "retry: the failed part runs again")
  eq(e.runs[3].items[1].key, e.runs[2].items[1].key, "retry: the same part")
  eq(PmdRip.status(), "building", "retry: still building")
  e.results[3] = { status = "error", err = "job exceeded its 300s budget" }
  PmdRip.tick()
  eq(PmdRip.status(), "job failed: job exceeded its 300s budget", "retry: failing twice stops it")
  eq(PmdRip.problem(), "failed", "problem: failed (the player is told)")
  eq(PmdRip.progress(), nil, "failed: no progress bar")
  check(e.written["pmdrip/part/1"] ~= nil, "failed: the finished part stays noted")
  check(e.written["pmdrip/progress/1"] == nil and e.written["pmdrip/progress/2"] == nil, "failed: progress files removed")
  -- the next boot carries on with only the part left
  index, pindex = indexes()
  e.runs, e.results = {}, {}
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  eq(#e.runs, 1, "resume: only the unfinished part runs")
  e.results[1] = ok(1, 0)
  PmdRip.tick()
  check(PmdRip.ready(), "resume: ready")
  eq(PmdRip.skippedCount(), 0, "resume: nothing skipped")
  -- in the same session: start() again after a failure tries again (the style switched back on)
  index, pindex = indexes()
  e.runs, e.results, e.written = {}, {}, {}
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.results[1] = { status = "error", err = "x" }
  e.results[2] = { status = "error", err = "x" }
  PmdRip.tick()
  e.results[3] = { status = "error", err = "x" }
  e.results[4] = { status = "error", err = "x" }
  PmdRip.tick()
  eq(PmdRip.problem(), "failed", "same session: failed")
  check(PmdRip.start(), "same session: start() tries again")
  eq(PmdRip.status(), "building", "same session: building again")
end

do -- a job the engine will not start yet (other mods' jobs): asked again, never a failure at once
  local index, pindex = indexes()
  local e = jobEngine()
  e.refuse = 3
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  eq(#e.runs, 0, "refused: nothing running yet")
  eq(PmdRip.status(), "building", "refused: still building (waiting for a slot)")
  PmdRip.tick()
  eq(e.refuse, 2, "refused: not asked again at once (each ask copies the work list)")
  for _ = 1, PmdRip.RETRY_EVERY * 3 do PmdRip.tick() end
  eq(#e.runs, 2, "refused: started once the engine lets it")
  -- refused for good: gives up after RUN_TRIES with nothing running
  index, pindex = indexes()
  e = jobEngine()
  e.refuse = math.huge
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  for _ = 1, PmdRip.RUN_TRIES + PmdRip.RETRY_EVERY + 1 do PmdRip.tick() end
  check(tostring(PmdRip.status()):find("^job not started") ~= nil, "refused for good: given up (" .. tostring(PmdRip.status()) .. ")")
  eq(PmdRip.problem(), "failed", "refused for good: the player is told")
end

do -- no import at first: a new import is noticed while the PMD style is on
  local index, pindex = indexes()
  local e = jobEngine({ info = nil })
  e.info = nil
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  eq(PmdRip.problem(), "missing", "watch: no import")
  local wanted = false
  PmdRip.watch(function() return wanted end)
  e.info = { size = 1 }
  for _ = 1, PmdRip.WATCH_EVERY do PmdRip.tick() end
  eq(#e.runs, 0, "watch: not while the art is not wanted (the HGSS style)")
  wanted = true
  for _ = 1, PmdRip.WATCH_EVERY do PmdRip.tick() end
  eq(PmdRip.status(), "building", "watch: the import found -> building")
  -- a failed rebuild of the same file is not retried by the watch (only a new import, a restart
  -- or the style switched on)
  e.results[1] = { status = "error", err = "x" }
  e.results[2] = { status = "error", err = "x" }
  PmdRip.tick()
  e.results[3] = { status = "error", err = "x" }
  e.results[4] = { status = "error", err = "x" }
  PmdRip.tick()
  eq(PmdRip.problem(), "failed", "watch: failed")
  local n = #e.runs
  for _ = 1, PmdRip.WATCH_EVERY * 2 do PmdRip.tick() end
  eq(#e.runs, n, "watch: the same file is not retried on its own")
  e.info = { size = 2 }
  for _ = 1, PmdRip.WATCH_EVERY do PmdRip.tick() end
  check(#e.runs > n, "watch: another file -> tried again")
end

do -- the watch looks at the import's size every time, reads it (hash) only now and then
  local index, pindex = indexes()
  local e = jobEngine({ info = { size = 8 } })
  local content, reads = "A", 0
  e.mod.imports.read = function(_, _, _, len) reads = reads + 1 return content:rep(len) end
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  PmdRip.watch(function() return true end)
  for i = 1, 4 do e.results[i] = { status = "error", err = "x" } end
  PmdRip.tick()
  PmdRip.tick()
  eq(PmdRip.problem(), "failed", "size watch: failed")
  local n = #e.runs
  reads = 0
  content = "B" -- another file of the same size
  for _ = 1, PmdRip.WATCH_EVERY * (PmdRip.WATCH_HASH_EVERY - 1) do PmdRip.tick() end
  eq(reads, 0, "size watch: the same size -> the file is not read")
  eq(#e.runs, n, "...and nothing started yet")
  for _ = 1, PmdRip.WATCH_EVERY do PmdRip.tick() end
  check(reads > 0 and #e.runs > n, "...the occasional hash finds the new file -> tried again")
end

do -- a rebuild the engine never let start: the watch tries again, a few times
  local index, pindex = indexes()
  local e = jobEngine()
  e.refuse = math.huge
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  PmdRip.watch(function() return true end)
  for _ = 1, PmdRip.RUN_TRIES + PmdRip.RETRY_EVERY + 1 do PmdRip.tick() end
  eq(PmdRip.problem(), "failed", "refused: failed")
  e.refuse = 0
  for _ = 1, PmdRip.WATCH_EVERY do PmdRip.tick() end
  eq(PmdRip.status(), "building", "refused: the watch starts it again once the engine has room")
end

do -- one part finds the import unusable: the others are let go, the file remembered
  local index, pindex = indexes()
  local e = jobEngine({ info = { size = 9 } })
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.results[1] = { status = "ok", result = { problem = "invalid", why = "not EoS", sheets = 0, faces = 0 } }
  PmdRip.tick()
  eq(PmdRip.problem(), "invalid", "problem part: invalid")
  eq(e.written["pmdrip/bad"], "9:00000000\ninvalid\nnot EoS", "problem part: remembered for this import")
  eq(PmdRip.progress(), nil, "problem part: nothing running")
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

do -- Re-Extract PMD: the cache forgotten, the art hidden again (skipped ones too), rebuilt afresh
  PmdRip._reset()
  eq(select(2, PmdRip.reextract()), "off", "reextract: nothing set up -> off")
  local index, pindex = indexes()
  local e = jobEngine()
  PmdRip.init(e.mod, index, pindex)
  local heard = 0
  PmdRip.onReady(function() heard = heard + 1 end)
  local okR, why = PmdRip.reextract()
  check(not okR and why == "busy", "reextract: a rebuild already running goes on")
  e.results[1], e.results[2] = ok(1, 1, { "1/idle", "1#2" }), ok(1, 0)
  PmdRip.tick()
  eq(pindex.dex["1"].emotions[3], "", "reextract: the skipped face blank")
  check(PmdRip.ready() and heard == 1, "reextract: the first build done (listeners once)")
  check(index.dex["1"].idle == nil and not PmdRip.serves("assets/pmd/idle/001-normal.png"),
    "reextract: the skipped idle hidden, not served")
  e.written["pmdrip/bad"] = "x\ninvalid\nwhy"
  -- the import removed since the build: the finished art is kept, nothing forgotten
  local keptInfo = e.info
  e.info = nil
  local okM, whyM = PmdRip.reextract()
  check(not okM and whyM == "missing", "reextract: no import -> refused")
  check(PmdRip.ready() and e.written["pmdrip/done"] ~= nil and heard == 1, "reextract: ...the art stays, nothing forgotten")
  e.info = keptInfo
  check(PmdRip.reextract(), "reextract: started")
  eq(heard, 2, "reextract: listeners told the art went away")
  check(not PmdRip.ready(), "reextract: not ready while rebuilding")
  check(e.written["pmdrip/done"] == nil and e.written["pmdrip/skipped"] == nil and e.written["pmdrip/bad"] == nil,
    "reextract: marker, skipped list and bad note forgotten")
  check(index.dex["1"].walk == nil and index.dex["1"].idle == nil, "reextract: walk and idle hidden")
  check(index.dex["1"]._ripHidden.idle ~= nil and index.dex["1"]._ripHidden.walk ~= nil,
    "reextract: the earlier skipped idle kept aside with the rest")
  check(index.dex["1"].eat ~= nil, "reextract: community art untouched")
  eq(pindex.dex["1"].emotions[1], "", "reextract: official faces masked")
  check(not PmdRip.serves("assets/pmd/walk/001-normal.png"), "reextract: nothing served meanwhile")
  check(PmdRip.isOfficial("assets/pmd/idle/001-normal.png"), "reextract: the dropped idle planned again")
  eq(#e.runs, 4, "reextract: every part run again")
  e.results[3], e.results[4] = ok(2, 1), ok(1, 0)
  PmdRip.tick()
  check(PmdRip.ready() and heard == 3, "reextract: done -> ready, listeners")
  check(index.dex["1"].idle ~= nil and PmdRip.serves("assets/pmd/idle/001-normal.png"),
    "reextract: the idle matched this time -> shown and served")
  eq(e.written["pmdrip/skipped"], "", "reextract: nothing skipped now")
  eq(pindex.dex["1"].emotions[3], "Sad", "reextract: the face skipped before is back")
  eq(pindex.dex["1"].emotions[1], "Normal", "reextract: the other face back")
  PmdRip._reset()
end

do -- a development bake (no recipes): nothing to do
  PmdRip._reset()
  local index = { dex = { ["1"] = { walk = {}, idle = {} } } }
  check(not PmdRip.init({}, index, nil), "no ripVersion: off")
  eq(PmdRip.status(), "off", "status: off")
end

do -- the finished rebuild: the marker is written BEFORE the part notes go (a crash between
  -- the two used to lose every note with no marker: a full rebuild at the next boot)
  local index, pindex = indexes()
  local e = jobEngine()
  local ops = {}
  local write, delete = e.mod.cache.write, e.mod.cache.delete
  e.mod.cache.write = function(c, p, b) ops[#ops + 1] = "w:" .. p return write(c, p, b) end
  e.mod.cache.delete = function(c, p) ops[#ops + 1] = "d:" .. p return delete(c, p) end
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.results[1], e.results[2] = ok(1, 0), ok(1, 1)
  PmdRip.tick()
  check(PmdRip.ready(), "staged: rebuilt")
  local marker, firstNote
  for i, op in ipairs(ops) do
    if op == "w:pmdrip/done" then marker = i end
    if not firstNote and op:find("^d:pmdrip/part/") then firstNote = i end
  end
  check(marker and firstNote and marker < firstNote, "finish: the marker first, then the part notes go")
end

do -- a cache file unreadable once complete (cut by a crash, removed): hidden, healed next start
  local index, pindex = indexes()
  local e = jobEngine()
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.results[1], e.results[2] = ok(1, 0), ok(1, 1)
  PmdRip.tick()
  check(PmdRip.ready(), "staged: rebuilt")
  local fired = 0
  PmdRip.onReady(function() fired = fired + 1 end)
  local path = "assets/pmd/walk/001-normal.png"
  check(PmdRip.serves(path), "staged: the walk served")
  e.written["pmdrip/s/walk/1.bin"] = "PMR1" -- cut short inside its header
  eq(PmdRip.imageData(e.mod, path), nil, "a cut cache file: no image")
  local before = PmdRip.decodeCount()
  check(not PmdRip.serves(path), "...not served any more")
  check(not PmdRip.serves("assets/pmd/walk/001-shiny.png"), "...nor its shiny (the same file)")
  eq(index.dex["1"].walk, nil, "...its animation hidden again (the sprite falls back)")
  check(index.dex["1"]._ripHidden and index.dex["1"]._ripHidden.walk ~= nil, "...kept aside")
  eq(e.written["pmdrip/done"], nil, "...the marker gone: rebuilt at the next start")
  eq(PmdRip.imageData(e.mod, path), nil, "asked again: still nothing")
  eq(PmdRip.decodeCount(), before, "...and nothing decoded for it again (it no longer takes the frame's one decode)")
  check(PmdRip.serves("assets/pmd/idle/001-normal.png"), "the other sheets still served")
  eq(fired, 0, "the field is not rebuilt inside the draw that found it")
  PmdRip.tick()
  eq(fired, 1, "...but on the next tick, once")
  PmdRip.tick()
  eq(fired, 1, "...only once")
  -- a missing faces file: the official faces hidden
  e.written["pmdrip/p/1.bin"] = nil
  eq(PmdRip.imageData(e.mod, "assets/pmd/portraits/001-normal.png"), nil, "a missing faces file: no sheet")
  eq(pindex.dex["1"].emotions[1], "", "...its official faces masked")
  eq(pindex.dex["1"].emotions[2], "Happy", "...a community face kept")
  check(PmdRip.decodeSheet("PMR1\1\0\1\0\9\0", nil, nil) == nil, "decodeSheet: a header cut in its palette -> nil, no error")
  check(PmdRip.decodeFaces("PMP1\1\0") == nil, "decodeFaces: a cut face -> nil, no error")
end

do -- the jobs write to another folder than the game reads: their files are handed back instead
  local oldJobs, oldBudget = PmdRip.JOBS, PmdRip.STORE_BUDGET
  PmdRip.JOBS, PmdRip.STORE_BUDGET = 1, -1 -- (one part at a time, one file a tick)
  local index, pindex = indexes()
  local e = jobEngine()
  e.mod.cache.exists = function(_, p) return e.written[p] ~= nil end
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  check(not e.runs[1].carry, "split: the first part writes for itself")
  local function count(arg)
    local n = 0
    for _, it in ipairs(arg.items) do n = n + #it.sheets + #it.faces end
    return n
  end
  e.results[1] = ok(2, 1)
  e.results[1].result.done = count(e.runs[1]) -- its progress file is not where the game looks
  PmdRip.tick()
  eq(#e.runs, 2, "split: the part runs again")
  eq(e.runs[2].items[1].key, e.runs[1].items[1].key, "split: the same part")
  check(e.runs[2].carry == true, "split: ...handing its files back")
  eq(e.written["pmdrip/part/1"], nil, "split: the lost part is not noted as done")
  eq(PmdRip.progress(), 0, "split: nor counted")
  local function carried(arg)
    local r, files = ok(1, 0), {}
    for _, it in ipairs(arg.items) do
      for _, sh in ipairs(it.sheets) do
        files[#files + 1] = { "pmdrip/s/" .. sh.anim .. "/" .. it.key .. ".bin", "bytes " .. sh.anim }
      end
      if #it.faces > 0 then files[#files + 1] = { "pmdrip/p/" .. it.key .. ".bin", "faces" } end
    end
    r.result.files, r.result.done = files, count(arg)
    return r, files
  end
  local r2, files2 = carried(e.runs[2])
  local n2 = #files2
  check(n2 >= 2, "split: files to write (" .. n2 .. ")")
  local first = files2[1]
  e.results[2] = r2
  PmdRip.tick()
  eq(e.written[first[1]], nil, "split: taken over, written from the next tick on")
  PmdRip.tick()
  eq(e.written[first[1]], "bytes " .. first[2]:sub(7), "split: one file written a tick (the budget)")
  eq(#e.runs, 2, "split: no other part while this one's files are held")
  eq(e.written["pmdrip/part/1"], nil, "split: not noted before they are all written")
  for _ = 1, PmdRip.PROGRESS_EVERY do PmdRip.progress() end
  local st = PmdRip._state()
  check(math.abs(PmdRip.progress() - st.parts[1].work / n2 / st.work) < 1e-9, "split: the bar moves with the files written")
  for _ = 2, n2 do PmdRip.tick() end
  check(e.written["pmdrip/part/1"] ~= nil, "split: all written -> the part is noted")
  eq(#e.runs, 3, "split: the next part starts")
  check(e.runs[3].carry == true, "split: handing back from the start")
  local r3, files3 = carried(e.runs[3])
  local n3 = #files3
  e.results[3] = r3
  for _ = 0, n3 do PmdRip.tick() end
  check(PmdRip.ready(), "split: ready")
  check(e.written["pmdrip/s/walk/1.bin"] ~= nil and e.written["pmdrip/p/1.bin"] ~= nil, "split: the art is where the game reads it")

  -- a write the game cannot do: the part is tried again, then the attempt fails (told)
  index, pindex = indexes()
  e = jobEngine()
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  e.mod.cache.write = function() return nil, "disk full" end
  for i = 1, 2 do
    e.results[i] = carried(e.runs[i])
    PmdRip.tick()
    PmdRip.tick()
    PmdRip.tick()
  end
  -- (two parts, one slot: the second part failed once by now, the first is asked again)
  for i = 3, 4 do
    if e.runs[i] then e.results[i] = carried(e.runs[i]) end
    PmdRip.tick()
    PmdRip.tick()
  end
  eq(PmdRip.problem(), "failed", "split: files that cannot be written -> failed (" .. tostring(PmdRip.status()) .. ")")
  PmdRip.JOBS, PmdRip.STORE_BUDGET = oldJobs, oldBudget
end

do -- a progress count the game can read back: nothing handed over
  local index, pindex = indexes()
  local e = jobEngine()
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  for i = 1, 2 do
    e.results[i] = ok(1, 0)
    e.results[i].result.done = 3
    e.written[e.runs[i].progress] = "3"
  end
  PmdRip.tick()
  check(PmdRip.ready(), "one folder: ready at once")
  eq(#e.runs, 2, "one folder: no part run twice")
end

do -- marked complete but the files are elsewhere (2.2.2 left such caches): rebuilt at boot
  local index, pindex = indexes()
  local e = jobEngine()
  e.written["pmdrip/done"] = "abc-def\n1:00000000"
  e.mod.cache.exists = function(_, p) return e.written[p] ~= nil end
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  eq(PmdRip.status(), "building", "empty cache marked complete: rebuilt")
  eq(e.written["pmdrip/done"], nil, "empty cache: the marker goes")
  check(index.dex["1"].walk == nil, "empty cache: the art hidden meanwhile (HGSS, not invisible)")
  -- all done, yet not one file can be read back: never ready
  e.results[1], e.results[2] = ok(1, 0), ok(1, 0)
  PmdRip.tick()
  eq(PmdRip.problem(), "failed", "nothing readable after the rebuild: failed, not ready")
  eq(e.written["pmdrip/done"], nil, "...and not marked complete")
  eq(e.written["pmdrip/part/1"], nil, "...nor resumed from")
  -- one file there is enough (a single lost one is found when it is drawn)
  index, pindex = indexes()
  e.written = { ["pmdrip/done"] = "abc-def\n1:00000000" }
  e.mod.cache.exists = function(_, p) return p:find("479-heat", 1, true) ~= nil end
  PmdRip._reset()
  PmdRip.init(e.mod, index, pindex)
  check(PmdRip.ready(), "a cache with its files: ready")
  -- a part note from before 2.2.4 (maybe about files in another folder) is not resumed from
  eq(PmdRip._parsePart("v\nid\nsig\n3 1 C2SE decrypted", "v", "id", "sig"), nil, "an old part note: not used")
end

PmdRip._reset()
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("all pmd_rip tests passed")
