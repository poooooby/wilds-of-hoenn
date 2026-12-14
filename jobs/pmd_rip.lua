-- Official PMD art from the player's own Explorers of Sky ROM: the in-game half.
--
-- A background job (mod.job:run with assetIO, see lib/pmd_rip.lua): it reads the player's
-- imported ROM through job.imports and writes this mod's private cache (job.cache). Nothing
-- here may `require` anything (a job cannot), so the whole ROM reader lives in this file.
--
-- tools/eos_rom.py is the build-time twin and tools/generate_pmd_sprites.py --rom writes the
-- recipes this job follows (index.json `rip` per animation, portraits.json `rip` per
-- species): every official sheet is rebuilt here exactly as the bake made it, byte for byte
-- (tests/pmd_rip_unit_test.lua against the baked sheets).
--
-- Formats (little-endian), from public CC0 notes (ppmdu, pmd_wan) and checked against the
-- official sheets:
--   NDS: FNT offset / size at 0x40 / 0x44, FAT at 0x48 / 0x4C.
--   Pack (MONSTER/*.bin): u32 0, u32 count, count x (u32 offset, u32 length).
--   PKDPX / AT4PX: "PKDPX"|"AT4PX", u16 container length, 9 flag nibbles, data at 0x14 / 0x12.
--   SIR0 + WAN: see wanOf. Portraits (FONT/kaomado.kao): 160-byte blocks of 40 s32 slots
--   (slot 2e = emotion e); a record = 16 x RGB + AT4PX 40x40 4bpp tiles.
--
-- Cache files it writes (all under the `dir` it is given):
--   s/<anim>/<key>.bin, s/foam<anim>/<key>.bin -- one sheet: "PMR1", u16 w, u16 h, u16 colours,
--     colours x RGB, u16 foam colour index + 1 (0 = none), then the pixels as palette indices
--     (0 = transparent) packed by `packRuns`.
--   p/<key>.bin -- official portrait faces: "PMP1", u8 count, per face u8 column, 16 x RGB,
--     1600 index bytes (40 x 40, opaque).
--
-- Which ROM: any region of Explorers of Sky (game code C2S?: USA C2SE, Europe C2SP ...). It is
-- not trusted by its MD5 (manifest.json `verify: "mod"`): every piece read -- a MONSTER pack
-- entry, a kaomado portrait record -- is compared (CRC-32 + size) with the reference ROM's
-- fingerprint (lib/pmd_rip_fingerprints.lua, handed in as arg.fp; tools/pmd_rip_fingerprints.py).
-- A piece that differs, or has none recorded, is skipped: that animation / face is left out and
-- reported in the result's `skipped`, so lib/pmd_rip.lua keeps it hidden.
--
-- What the import IS comes first (Rip.inspect): "ok" = a real DS header (logo + header CRC)
-- with Explorers of Sky's game code; "encrypted" = no DS header and the data reads as random
-- (an encrypted or scrambled image); "invalid" = anything else (another game, a GBA / 3DS file,
-- an archive). Not usable -> the result carries `problem` + `why` and nothing is read. (A DS
-- dump's encrypted SECURE AREA, 0x4000-0x7FFF, is fine: nothing here reads it.)
--
-- Usage: `return Rip.run(arg)`; called with "module" it returns Rip (the tests).

local floor = math.floor
local byte, char, concat = string.byte, string.char, table.concat
local unpack = unpack or table.unpack

local Rip = {}

Rip.GAME_PREFIX = "C2S" -- Explorers of Sky, any region
Rip.DIFFERS = "fingerprint: differs"
Rip.NO_FP = "fingerprint: none recorded"
Rip.LOGO_CRC = 0xCF56     -- every DS header's Nintendo logo CRC (at 0x15C)
Rip.ENTROPY_SAMPLE = 65536 -- bytes looked at when the header is not a DS one
Rip.ENTROPY_RANDOM = 7.6  -- bits a byte from which that sample reads as encrypted
Rip.GUTTER = 2
Rip.CENTRE_Y = -4
Rip.FOAM = { 232, 232, 248 }
Rip.GROUP_ORDER = { "m_attack", "m_ground", "monster" }
-- The import is read in BLOCKS bytes at a time and the last KEEP blocks kept: the engine opens,
-- checks and closes the file for every read (ImportAccess), so ~4700 small reads became ~4700
-- opens of a 128 MB file -- slow enough on some PCs (an antivirus scanning each open, a synced
-- folder) to hold a job at 0 % until it timed out. Blocks: a few hundred opens in all.
Rip.BLOCK = 256 * 1024
Rip.KEEP = 24 -- 6 MiB a job

--- A read(offset, length) that serves `raw` reads (same signature) from whole blocks, never
--- past `size` (the file's size; unknown -> `raw` itself, as the engine refuses a read past
--- the end). A read longer than two blocks goes straight through.
function Rip.blockReader(raw, size, block, keep)
  if not size then return raw end
  block, keep = block or Rip.BLOCK, keep or Rip.KEEP
  -- `order` is a queue with its own head / tail: `#order` is undefined once its front is nil
  local blocks, order, head, tail = {}, {}, 1, 0
  local function get(b)
    local s = blocks[b]
    if s then return s end
    local off = b * block
    local len = block
    if off + len > size then len = size - off end
    if len <= 0 then return "" end
    s = raw(off, len)
    blocks[b] = s
    tail = tail + 1
    order[tail] = b
    if tail - head + 1 > keep then
      blocks[order[head]] = nil
      order[head] = nil
      head = head + 1
    end
    return s
  end
  return function(off, len)
    if len <= 0 then return "" end
    if len > block * 2 then return raw(off, len) end
    local first, last = floor(off / block), floor((off + len - 1) / block)
    if first == last then
      local from = off - first * block
      return get(first):sub(from + 1, from + len)
    end
    local parts = {}
    for b = first, last do
      local s = get(b)
      local from = b == first and off - b * block or 0
      local to = b == last and off + len - 1 - b * block or block - 1
      parts[#parts + 1] = s:sub(from + 1, to + 1)
    end
    return concat(parts)
  end
end
-- (shape, size) -> width, height of a GBA/DS OAM piece
local OAM = {
  [0] = { [0] = { 8, 8 }, { 16, 16 }, { 32, 32 }, { 64, 64 } },
  [1] = { [0] = { 16, 8 }, { 32, 8 }, { 32, 16 }, { 64, 32 } },
  [2] = { [0] = { 8, 16 }, { 8, 32 }, { 16, 32 }, { 32, 64 } },
}
-- The four facings an output sheet keeps: rows of PMD's 8 (Down, DownRight, Right, ...)
Rip.SOURCE_ROWS = { 0, 2, 4, 6 }

-- ------------------------------------------------------------------ bytes

-- t = a table of byte values (1-based); o = a 0-based offset
local function u16(t, o) return t[o + 1] + t[o + 2] * 256 end
local function s16(t, o)
  local v = t[o + 1] + t[o + 2] * 256
  return v >= 32768 and v - 65536 or v
end
local function u32(t, o) return t[o + 1] + t[o + 2] * 256 + t[o + 3] * 65536 + t[o + 4] * 16777216 end
local function s32(t, o)
  local v = u32(t, o)
  return v >= 2147483648 and v - 4294967296 or v
end
Rip.u16, Rip.s16, Rip.u32, Rip.s32 = u16, s16, u32, s32

local function bytesOf(s)
  local t, n = {}, #s
  local i = 1
  while i <= n do
    local j = math.min(n, i + 4095)
    local part = { byte(s, i, j) }
    for k = 1, #part do t[i + k - 1] = part[k] end
    i = j + 1
  end
  return t
end
Rip.bytesOf = bytesOf

-- ------------------------------------------------------------------ CRC-32

-- the bit library (LuaJIT, the job's runtime) or Lua 5.3+ operators (plain-Lua tests)
local bxor, band, rshift
if bit then
  bxor, band, rshift = bit.bxor, bit.band, bit.rshift
else
  local ops = load and load([[return function(a, b) return (a ~ b) & 0xFFFFFFFF end,
    function(a, b) return a & b end, function(a, n) return (a & 0xFFFFFFFF) >> n end]])
  bxor, band, rshift = ops()
end
local CRC_TABLE = {}
for i = 0, 255 do
  local c = i
  for _ = 1, 8 do
    if band(c, 1) == 1 then c = bxor(0xEDB88320, rshift(c, 1)) else c = rshift(c, 1) end
  end
  CRC_TABLE[i] = c
end

--- "crc:size" of bytes t[1..n] (crc as 8 lower-case hex digits), as the fingerprint file writes it.
function Rip.fingerprint(t, n)
  n = n or #t
  local c = 0xFFFFFFFF
  for i = 1, n do
    c = bxor(CRC_TABLE[band(bxor(c, t[i]), 0xFF)], rshift(c, 8))
  end
  c = bxor(c, 0xFFFFFFFF) % 4294967296
  return ("%08x:%d"):format(c, n)
end

--- CRC-16 (poly 0xA001, init 0xFFFF) of t[from..to] (1-based), as the DS header uses.
function Rip.crc16(t, from, to)
  local c = 0xFFFF
  for i = from, to do
    c = bxor(c, t[i])
    for _ = 1, 8 do
      if band(c, 1) == 1 then c = bxor(rshift(c, 1), 0xA001) else c = rshift(c, 1) end
    end
  end
  return c % 65536
end

--- Bits of information a byte in `s` (Shannon entropy, 0..8).
function Rip.entropy(s)
  local counts, n = {}, #s
  if n == 0 then return 0 end
  for i = 1, n do
    local b = byte(s, i)
    counts[b] = (counts[b] or 0) + 1
  end
  local h, ln2 = 0, math.log(2)
  for _, k in pairs(counts) do
    local p = k / n
    h = h - p * math.log(p) / ln2
  end
  return h
end

local ARCHIVES = { { "PK\3\4", "a .zip archive" }, { "7z\188\175\39\28", "a .7z archive" },
                   { "Rar!", "a .rar archive" }, { "\31\139", "a .gz archive" } }

--- What the import is: "ok" | "encrypted" | "invalid", a detail, its game code (when a DS header).
function Rip.inspect(read)
  local okH, head = pcall(read, 0, 0x200)
  if not okH or type(head) ~= "string" or #head < 0x200 then return "invalid", "too small for a DS ROM" end
  for _, a in ipairs(ARCHIVES) do
    if head:sub(1, #a[1]) == a[1] then return "invalid", a[2] .. ", not the .nds inside it" end
  end
  local h = bytesOf(head)
  if u16(h, 0x15C) ~= Rip.LOGO_CRC or Rip.crc16(h, 1, 0x15E) ~= u16(h, 0x15E) then
    local okS, sample = pcall(read, 0, Rip.ENTROPY_SAMPLE)
    local bits = okS and type(sample) == "string" and Rip.entropy(sample) or 0
    if bits >= Rip.ENTROPY_RANDOM then
      return "encrypted", ("no DS header; the data reads as encrypted (%.2f bits a byte)"):format(bits)
    end
    return "invalid", ("not a DS ROM (no DS header, %.2f bits a byte)"):format(bits)
  end
  local code = head:sub(13, 16)
  if code:sub(1, 3) ~= Rip.GAME_PREFIX then
    return "invalid", "another DS game (game code " .. code .. ")", code
  end
  return "ok", nil, code
end

--- The secure area's state (logged only: it is never read): "decrypted" | "encrypted" | "blank".
function Rip.secureArea(read)
  local ok, s = pcall(read, 0x4000, 8)
  if not ok or type(s) ~= "string" or #s < 8 then return "blank" end
  if s == "\255\222\255\231\255\222\255\231" then return "decrypted" end
  if s == ("\0"):rep(8) or s == ("\255"):rep(8) then return "blank" end
  return "encrypted"
end

--- Is a piece fine to use? nil = yes (or no fingerprints to check against), else why not.
function Rip:verify(key, t, n)
  local fp = self.fp
  if not fp then return nil end
  local want = fp[key]
  if not want then return Rip.NO_FP end
  if Rip.fingerprint(t, n) ~= want then return Rip.DIFFERS end
  return nil
end

local function stringOf(t, n)
  local parts, i = {}, 1
  n = n or #t
  while i <= n do
    local j = math.min(n, i + 4095)
    parts[#parts + 1] = char(unpack(t, i, j))
    i = j + 1
  end
  return concat(parts)
end
Rip.stringOf = stringOf

-- ------------------------------------------------------------------ PX compression

--- PKDPX / AT4PX data -> a byte table (anything else is returned as it is).
function Rip.unpx(b)
  local tag = stringOf({ b[1], b[2], b[3], b[4], b[5] })
  local start
  if tag == "PKDPX" then start = 0x14 elseif tag == "AT4PX" then start = 0x12 else return b end
  local finish = u16(b, 5)
  local flags = {}
  for k = 0, 8 do flags[b[8 + k]] = flags[b[8 + k]] or k end
  local out, n = {}, 0
  local i = start
  while i < finish do
    local ctrl = b[i + 1]
    i = i + 1
    for bitN = 7, 0, -1 do
      if i >= finish then break end
      if floor(ctrl / 2 ^ bitN) % 2 == 1 then
        n = n + 1
        out[n] = b[i + 1]
        i = i + 1
      else
        local v = b[i + 1]
        i = i + 1
        local hi, lo = floor(v / 16), v % 16
        local k = flags[hi]
        if k ~= nil then
          local q = { lo, lo, lo, lo }
          if k ~= 0 then
            local base = (k == 1) and lo + 1 or (k == 5) and lo - 1 or lo
            q = { base, base, base, base }
            if k <= 4 then q[k] = q[k] - 1 else q[k - 4] = q[k - 4] + 1 end
          end
          for m = 1, 4 do q[m] = q[m] % 16 end
          out[n + 1] = q[1] * 16 + q[2]
          out[n + 2] = q[3] * 16 + q[4]
          n = n + 2
        else
          local at = n - 0x1000 + (lo * 256 + b[i + 1])
          i = i + 1
          for j = 0, hi + 2 do
            out[n + 1] = out[at + j + 1]
            n = n + 1
          end
        end
      end
    end
  end
  return out
end

-- ------------------------------------------------------------------ the ROM

--- A ROM over `read(offset, length) -> string` (the import, or a file in the tests); `fp` =
--- the fingerprints every piece is checked against (nil: nothing is checked).
--- -> rom; or nil, problem ("encrypted" | "invalid"), why.
function Rip.openRom(read, fp)
  local kind, why, code = Rip.inspect(read)
  if kind ~= "ok" then return nil, kind, why end
  local ok, rom = pcall(Rip._openFs, read, fp, code)
  if not ok then return nil, "invalid", "its file system cannot be read (" .. tostring(rom) .. ")" end
  if not (rom.fileRange("MONSTER/monster.bin") and rom.fileRange("FONT/kaomado.kao")) then
    return nil, "invalid", "Explorers of Sky's sprite files are missing"
  end
  return rom
end

function Rip._openFs(read, fp, code)
  local head = bytesOf(read(0, 0x200))
  local fntOff, fntLen, fatOff, fatLen = u32(head, 0x40), u32(head, 0x44), u32(head, 0x48), u32(head, 0x4C)
  local fnt, fat = bytesOf(read(fntOff, fntLen)), bytesOf(read(fatOff, fatLen))
  local files = {}
  local function walk(dirId, path)
    local base = (dirId % 0x1000) * 8
    local p, fid = u32(fnt, base), u16(fnt, base + 4)
    while true do
      local t = fnt[p + 1]
      p = p + 1
      if t == 0 then break end
      local len = t % 128
      local name = char(unpack(fnt, p + 1, p + len))
      p = p + len
      if t >= 128 then
        walk(u16(fnt, p), path .. name .. "/")
        p = p + 2
      else
        files[path .. name] = fid
        fid = fid + 1
      end
    end
  end
  walk(0xF000, "")
  local rom = { read = read, files = files, fat = fat, wans = {}, packs = {}, fp = fp, code = code,
                bad = {} } -- bad[pieceKey] = why it was not used
  function rom.fileRange(path)
    local fid = files[path]
    if not fid then return nil end
    local a, z = u32(fat, 8 * fid), u32(fat, 8 * fid + 4)
    return a, z - a
  end
  return setmetatable(rom, { __index = Rip })
end

function Rip:pack(name)
  local p = self.packs[name]
  if p then return p end
  local off, len = self.fileRange("MONSTER/" .. name .. ".bin")
  if not off then return nil end
  local head = bytesOf(self.read(off, 8))
  local count = u32(head, 4)
  local tab = bytesOf(self.read(off + 8, 8 * count))
  p = { off = off, len = len, count = count, tab = tab }
  self.packs[name] = p
  return p
end

--- The decoded WAN of one pack entry, or false (empty entry / no images / not the reference
--- bytes: then self.bad[key] says why).
function Rip:wan(packName, sprite)
  local key = packName .. ":" .. sprite
  local hit = self.wans[key]
  if hit ~= nil then return hit end
  local p = self:pack(packName)
  local w = false
  if p and sprite >= 0 and sprite < p.count then
    local o, n = u32(p.tab, 8 * sprite), u32(p.tab, 8 * sprite + 4)
    local raw = n > 0 and bytesOf(self.read(p.off + o, n)) or {}
    local why = self:verify(key, raw, n)
    if why then
      self.bad[key] = why
    elseif n > 0 then
      w = Rip.wanOf(Rip.unpx(raw))
      if #w.images == 0 then w = false end
    end
  elseif self.fp then
    self.bad[key] = self.fp[key] and Rip.DIFFERS or Rip.NO_FP -- the reference has this entry
  end
  self.wans[key] = w
  return w
end

function Rip:forget()
  self.wans = {}
end

--- The first pack's WAN (m_attack > m_ground > monster) with that group; nil, why. A pack
--- entry looked at on the way that is not the reference's stops it: it might hold the group.
function Rip:groupWan(sprite, group)
  for _, name in ipairs(Rip.GROUP_ORDER) do
    local w = self:wan(name, sprite)
    local why = self.bad[name .. ":" .. sprite]
    if why then return nil, why end
    if w and w.groups[group] then return w end
  end
  return nil, "no group"
end

-- ------------------------------------------------------------------ WAN

--- A WAN file (SIR0 container; every pointer is a file offset) -> {palette, images, frames, groups}.
function Rip.wanOf(b)
  local sub = u32(b, 4)
  local animInfo, imgInfo = u32(b, sub), u32(b, sub + 4)
  local imgtab, palinfo = u32(b, imgInfo), u32(b, imgInfo + 4)
  local nimg = u16(b, imgInfo + 14)
  local paldata = u32(b, palinfo)
  local w = { palette = {}, images = {}, frames = {}, groups = {}, rendered = {} }
  for k = 0, floor((palinfo - paldata) / 4) - 1 do
    local o = paldata + 4 * k
    w.palette[k] = { b[o + 1], b[o + 2], b[o + 3] }
  end
  for k = 0, nimg - 1 do
    local p, px, n = u32(b, imgtab + 4 * k), {}, 0
    while true do
      local at, len = u32(b, p), u16(b, p + 4)
      p = p + 12
      if at == 0 and len == 0 then break end
      for j = 0, len - 1 do
        local v = at == 0 and 0 or b[at + j + 1]
        px[n + 1], px[n + 2] = v % 16, floor(v / 16) -- low nibble = left pixel
        n = n + 2
      end
    end
    w.images[k] = px
  end
  local mfTab, offTab = u32(b, animInfo), u32(b, animInfo + 4)
  local grpTab, ngrp = u32(b, animInfo + 8), u16(b, animInfo + 12)
  for f = 0, floor((offTab - mfTab) / 4) - 1 do
    local p, pieces = u32(b, mfTab + 4 * f), {}
    while true do
      local a1 = u16(b, p + 6)
      pieces[#pieces + 1] = { s16(b, p), u16(b, p + 4), a1, u16(b, p + 8) }
      p = p + 10
      if floor(a1 / 2048) % 2 == 1 then break end
    end
    w.frames[f] = pieces
  end
  for g = 0, ngrp - 1 do
    local gp, gl = u32(b, grpTab + 8 * g), u16(b, grpTab + 8 * g + 4)
    if gp ~= 0 and gl ~= 0 then
      local seqs, last = {}, nil
      for k = 0, gl - 1 do
        local sp = u32(b, gp + 4 * k)
        if k == 0 or sp ~= last then -- a direction-less group: one row
          local seq, q = {}, sp
          while b[q + 1] ~= 0 do
            seq[#seq + 1] = { u16(b, q + 2), s16(b, q + 4), s16(b, q + 6) } -- frame, offset x, y
            q = q + 12
          end
          seqs[#seqs + 1] = seq
        end
        last = sp
      end
      w.groups[g] = seqs
    end
  end
  return w
end

--- Meta-frame fi -> x0, y0, w, h, pixels (w * h, 0 = transparent) in sprite space.
function Rip.render(w, fi)
  local hit = w.rendered[fi]
  if hit then return hit[1], hit[2], hit[3], hit[4], hit[5] end
  local resolved = {}
  for i, pc in ipairs(w.frames[fi] or {}) do
    local idx = pc[1]
    if idx == -1 then -- the image of the earlier piece with the same tile number
      for j = i - 1, 1, -1 do
        if resolved[j][4] % 1024 == pc[4] % 1024 then idx = resolved[j][1] break end
      end
    end
    resolved[i] = { idx, pc[2], pc[3], pc[4] }
  end
  local parts = {}
  local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
  for i, r in ipairs(resolved) do
    local a0, a1, a2 = r[2], r[3], r[4]
    local size = OAM[floor(a0 / 16384)][floor(a1 / 16384)]
    local pw, ph = size[1], size[2]
    local x, y = a1 % 512 - 256, a0 % 1024 - 512
    parts[i] = { x, y, pw, ph, w.images[r[1]], floor(a1 / 4096) % 2 == 1, floor(a1 / 8192) % 2 == 1,
                 floor(a2 / 4096) * 16 }
    x0, y0 = math.min(x0, x), math.min(y0, y)
    x1, y1 = math.max(x1, x + pw), math.max(y1, y + ph)
  end
  local out
  if #parts == 0 then
    out = { 0, 0, 0, 0, {} }
  else
    local cw, ch = x1 - x0, y1 - y0
    local canvas = {}
    for k = 1, cw * ch do canvas[k] = 0 end
    for i = #parts, 1, -1 do -- the first piece ends up on top
      local x, y, pw, ph, img, hf, vf, pal = unpack(parts[i])
      local tw = pw / 8
      for py = 0, ph - 1 do
        local sy = vf and (ph - 1 - py) or py
        local rowBase = floor(sy / 8) * tw * 64 + (sy % 8) * 8
        local dst = (y - y0 + py) * cw + (x - x0)
        for px = 0, pw - 1 do
          local sx = hf and (pw - 1 - px) or px
          local v = img[rowBase + floor(sx / 8) * 64 + sx % 8 + 1] or 0
          if v > 0 then canvas[dst + px + 1] = v + pal end
        end
      end
    end
    out = { x0, y0, cw, ch, canvas }
  end
  w.rendered[fi] = out
  return out[1], out[2], out[3], out[4], out[5]
end

--- One animation group laid out SpriteCollab's way: cells fw x fh (the recipe's), one row per
--- direction sequence, a frame per column. -> pixels, width, height, rows, cols; nil when the
--- ROM has no such group.
function Rip:groupSheet(sprite, group, fw, fh)
  local w, why = self:groupWan(sprite, group)
  if not w then return nil, why end
  local seqs = w.groups[group]
  local cols = 0
  for _, s in ipairs(seqs) do cols = math.max(cols, #s) end
  local W, H = fw * cols, fh * #seqs
  local sheet = {}
  for k = 1, W * H do sheet[k] = 0 end
  local left, top = -fw / 2, Rip.CENTRE_Y - fh / 2
  for r, seq in ipairs(seqs) do
    for c, fr in ipairs(seq) do
      local x0, y0, pw, ph, px = Rip.render(w, fr[1])
      local bx, by = (c - 1) * fw + x0 + fr[2] - left, (r - 1) * fh + y0 + fr[3] - top
      for py = math.max(0, -by), math.min(ph, H - by) - 1 do
        local src, dst = py * pw, (by + py) * W + bx
        for qx = math.max(0, -bx), math.min(pw, W - bx) - 1 do
          local v = px[src + qx + 1]
          if v > 0 then sheet[dst + qx + 1] = v end
        end
      end
    end
  end
  return sheet, W, H, #seqs, cols, w.palette
end

-- ------------------------------------------------------------------ the bake's transforms

--- Python's round() (half to even), as tools/generate_pmd_sprites.py rounds.
function Rip.pyround(v)
  local f = floor(v)
  local d = v - f
  if d > 0.5 then return f + 1 end
  if d < 0.5 then return f end
  return (f % 2 == 0) and f or f + 1
end

--- A recipe (index.json `rip`) + the index entry -> the baked sheet's pixels, width, height,
--- palette (0-based {r, g, b}); nil, why.
function Rip:sheetFor(recipe, entry)
  local fw, fh = recipe.fw, recipe.fh
  local src, W, _, rows, cols, palette = self:groupSheet(recipe.s, recipe.g, fw, fh)
  if not src then return nil, W or "no group" end
  if rows ~= 1 and rows ~= 8 then return nil, "rows " .. rows end
  local oneRow = rows == 1 -- the group has no facings: its one row serves them all
  local one = oneRow        -- the OUTPUT has one row (also a recipe's `row`)
  local function at(row, col, x, y) -- a source cell's pixel (row / col 0-based)
    local r = oneRow and 0 or row
    return src[(r * fh + y) * W + col * fw + x + 1]
  end
  local get = at
  if recipe.row and not one then
    local shift, row = recipe.shift, recipe.row
    get = function(_, col, x, y)
      if shift then
        x, y = x - shift[2 * col + 1], y - shift[2 * col + 2]
        if x < 0 or y < 0 or x >= fw or y >= fh then return 0 end
      end
      return at(row, col, x, y)
    end
    one = true
  end
  local picks = recipe.pick
  local n = picks and #picks or cols
  local box = recipe.box
  local bx0, by0, bx1, by1 = box[1], box[2], box[3], box[4]
  local g = Rip.GUTTER
  local cw, ch = bx1 - bx0 + 2 * g, by1 - by0 + 2 * g
  local outRows = one and 1 or 4
  if cw ~= entry.cw or ch ~= entry.ch or n ~= entry.cols then
    return nil, ("cell %dx%d x%d, index %sx%s x%s"):format(cw, ch, n, tostring(entry.cw),
      tostring(entry.ch), tostring(entry.cols))
  end
  local OW, OH = cw * n, ch * outRows
  local out = {}
  for k = 1, OW * OH do out[k] = 0 end
  for r = 0, outRows - 1 do
    local srow = Rip.SOURCE_ROWS[r + 1]
    for oc = 0, n - 1 do
      local col = picks and picks[oc + 1] or oc
      for y = by0, by1 - 1 do
        local dst = (r * ch + g + y - by0) * OW + oc * cw + g - bx0
        for x = bx0, bx1 - 1 do
          local v = get(srow, col, x, y)
          if v and v % 16 ~= 0 then out[dst + x + 1] = v end
        end
      end
    end
  end
  return out, OW, OH, palette, outRows
end

--- The foam band of a sheet (tools/generate_pmd_sprites.py band_sheet): pixels with `foam`
--- for the foam colour.
function Rip.band(px, W, H, entry, rows, foam)
  local cw, ch, w, depth = entry.cw, entry.ch, entry.waterline, entry.bowl
  local out = {}
  for k = 1, W * H do out[k] = 0 end
  local top = w - depth
  for r = 0, rows - 1 do
    for c = 0, entry.cols - 1 do
      local x0, y0 = c * cw, r * ch
      local left, right
      for y = math.max(0, top - 1), top do
        for x = 0, cw - 1 do
          if px[(y0 + y) * W + x0 + x + 1] ~= 0 then
            left = (left == nil or x < left) and x or left
            right = (right == nil or x > right) and x or right
          end
        end
      end
      if left then
        local width = right - left + 1
        local step = math.min(2.0, width / 8.0)
        local edge = width >= 14 and 2 or 1
        for k = 0, depth - 1 do
          local inset = Rip.pyround(k * step)
          local lo, hi = left + inset, right - inset
          if lo > hi then break end
          local base = (y0 + top + k) * W + x0
          for x = lo, hi do
            if k == depth - 1 or x < lo + edge or x > hi - edge then
              out[base + x + 1] = foam
            elseif px[base + x + 1] ~= 0 then
              out[base + x + 1] = px[base + x + 1]
            end
          end
        end
      end
    end
  end
  return out
end

-- ------------------------------------------------------------------ packing

--- Pixels (palette indices 0..255) -> a run-packed string: a control byte c < 128 = c + 1
--- literal bytes follow; c >= 128 = the next byte repeated c - 126 times (2..129).
function Rip.packRuns(px, n)
  local out, o = {}, 0
  local i = 1
  while i <= n do
    local v = px[i]
    local j = i + 1
    while j <= n and j - i < 129 and px[j] == v do j = j + 1 end
    if j - i >= 2 then
      out[o + 1], out[o + 2] = 126 + (j - i), v
      o = o + 2
      i = j
    else
      -- literals until a run of 2+ starts, or 128 of them
      local e = i
      while e < n and e - i + 1 < 128 do
        local nx = e + 1
        if nx < n and px[nx] == px[nx + 1] then break end
        e = nx
      end
      out[o + 1] = e - i
      o = o + 1
      for k = i, e do
        o = o + 1
        out[o] = px[k]
      end
      i = e + 1
    end
  end
  return stringOf(out, o)
end

--- The packed string -> a pixel table of n entries (lib/pmd_rip.lua has the fast twin).
function Rip.unpackRuns(s, n)
  local b = bytesOf(s)
  local out, o, i = {}, 0, 1
  while o < n and i <= #b do
    local c = b[i]
    if c < 128 then
      for k = 1, c + 1 do out[o + k] = b[i + k] end
      o, i = o + c + 1, i + c + 2
    else
      local v = b[i + 1]
      for k = 1, c - 126 do out[o + k] = v end
      o, i = o + c - 126, i + 2
    end
  end
  return out
end

local function le16(v) return char(v % 256, floor(v / 256) % 256) end

--- A sheet's cache file (see the header).
function Rip.sheetFile(px, W, H, palette, foamIndex)
  local ncol = 0
  for k in pairs(palette) do if k + 1 > ncol then ncol = k + 1 end end
  local pal = {}
  for k = 0, ncol - 1 do
    local c = palette[k] or { 0, 0, 0 }
    pal[#pal + 1] = char(c[1], c[2], c[3])
  end
  return "PMR1" .. le16(W) .. le16(H) .. le16(ncol) .. concat(pal) .. le16(foamIndex and foamIndex + 1 or 0)
    .. Rip.packRuns(px, W * H)
end

-- ------------------------------------------------------------------ portraits

function Rip:kao()
  if self._kao then return self._kao end
  local off, len = self.fileRange("FONT/kaomado.kao")
  if not off then return nil end
  self._kao = { off = off, len = len }
  return self._kao
end

--- One portrait: palette (16 x {r, g, b}, 0-based), 1600 indices; nil, why when there is none
--- (or it is not the reference ROM's).
function Rip:portrait(block, emotion)
  local k = self:kao()
  if not k then return nil, "no kaomado" end
  local key = "k:" .. block .. ":" .. emotion
  local v = s32(bytesOf(self.read(k.off + block * 160 + emotion * 8, 4)), 0)
  if v <= 0 or v + 48 + 0x12 > k.len then
    if self.fp then return nil, self.fp[key] and Rip.DIFFERS or Rip.NO_FP end
    return nil, "none in the ROM"
  end
  local head = bytesOf(self.read(k.off + v, 48 + 0x12))
  local clen = u16(head, 48 + 5)
  if v + 48 + clen > k.len then return nil, Rip.DIFFERS end
  local rec = bytesOf(self.read(k.off + v, 48 + clen))
  local why = self:verify(key, rec, 48 + clen)
  if why then return nil, why end
  local pal = {}
  for i = 0, 15 do pal[i] = { rec[3 * i + 1], rec[3 * i + 2], rec[3 * i + 3] } end
  local data = {}
  for i = 1, clen do data[i] = rec[48 + i] end
  local raw = Rip.unpx(data)
  local px = {}
  for t = 0, 24 do -- 5 x 5 tiles of 8 x 8, row-major
    local tx, ty = t % 5, floor(t / 5)
    for p = 0, 63 do
      local v = raw[t * 32 + floor(p / 2) + 1] or 0
      local nib = (p % 2 == 0) and v % 16 or floor(v / 16)
      px[(ty * 8 + floor(p / 8)) * 40 + tx * 8 + p % 8 + 1] = nib
    end
  end
  return pal, px
end

function Rip.facesFile(faces)
  local parts = { "PMP1", char(#faces) }
  for _, f in ipairs(faces) do
    parts[#parts + 1] = char(f.col)
    for i = 0, 15 do
      local c = f.pal[i]
      parts[#parts + 1] = char(c[1], c[2], c[3])
    end
    parts[#parts + 1] = stringOf(f.px, 1600)
  end
  return concat(parts)
end

-- ------------------------------------------------------------------ the job

--- One species: its sheets and faces into the cache. -> sheets written, faces written, errors.
function Rip:bakeItem(item, write, dir, skipped)
  local sheets, faces, errs = 0, 0, {}
  for _, sh in ipairs(item.sheets or {}) do
    local ok, px, W, H, palette, rows = pcall(self.sheetFor, self, sh.rip, sh.entry)
    if not ok then px, W = nil, "bad data (" .. tostring(px) .. ")" end
    if not px then
      errs[#errs + 1] = item.key .. " " .. sh.anim .. ": " .. tostring(W)
      if skipped then skipped[#skipped + 1] = item.key .. "/" .. sh.anim end
    else
      write(dir .. "/s/" .. sh.anim .. "/" .. item.key .. ".bin", Rip.sheetFile(px, W, H, palette))
      sheets = sheets + 1
      if sh.entry.waterline and sh.entry.bowl then
        local foam = 0
        for k in pairs(palette) do if k + 1 > foam then foam = k + 1 end end
        local pal = {}
        for k, c in pairs(palette) do pal[k] = c end
        pal[foam] = Rip.FOAM
        local band = Rip.band(px, W, H, sh.entry, rows, foam)
        write(dir .. "/s/foam" .. sh.anim .. "/" .. item.key .. ".bin", Rip.sheetFile(band, W, H, pal, foam))
        sheets = sheets + 1
      end
    end
  end
  if item.faces and #item.faces > 0 then
    local list = {}
    for _, f in ipairs(item.faces) do
      local ok, pal, px = pcall(self.portrait, self, f.b, f.e)
      if not ok then pal, px = nil, "bad data (" .. tostring(pal) .. ")" end
      if pal then
        list[#list + 1] = { col = f.col, pal = pal, px = px }
      else
        errs[#errs + 1] = item.key .. " face " .. f.col .. ": " .. tostring(px)
        if skipped then skipped[#skipped + 1] = item.key .. "#" .. f.col end
      end
    end
    if #list > 0 then
      write(dir .. "/p/" .. item.key .. ".bin", Rip.facesFile(list))
      faces = faces + #list
    end
  end
  self:forget()
  return sheets, faces, errs
end

--- arg = { import = <import id>, dir = <cache dir>, fp = <fingerprints, see the header>,
--- items = { {key, sheets = { {anim, rip, entry} }, faces = { {col, b, e} } } },
--- progress = <cache file>, carry = <true: the files are handed back, not written here> }
--- -> { sheets, faces, errors (the first 50), skipped = { "<key>/<anim>" | "<key>#<column>" },
---      code = the ROM's game code, secure = its secure area's state, done = the count last
---      written to `progress`, files = { {path, bytes} } with `carry` } or, for an import that is
---      not a usable Explorers of Sky ROM, { problem = "encrypted" | "invalid", why }.
function Rip.run(arg)
  local api = job -- luacheck: ignore (the job's asset-I/O facade)
  if not (api and api.imports and api.cache) then error("no asset I/O") end
  local id = arg.import
  local function raw(off, len)
    local s, err = api.imports:read(id, off, len)
    if not s then error("import read failed: " .. tostring(err), 0) end
    return s
  end
  local okInfo, info = pcall(api.imports.info, api.imports, id)
  local read = Rip.blockReader(raw, okInfo and type(info) == "table" and tonumber(info.size) or nil)
  local rom, problem, why = Rip.openRom(read, arg.fp)
  if not rom then
    -- told apart for the player (lib/pmd_notice.lua), not a job failure
    return { sheets = 0, faces = 0, errors = {}, skipped = {}, problem = problem, why = why }
  end
  -- (this thread's cache can be another folder than the game's: see lib/pmd_rip.lua CARRY)
  local files = arg.carry and {} or nil
  local function write(path, bytes)
    if files then
      files[#files + 1] = { path, bytes }
      return
    end
    local ok, err = api.cache:write(path, bytes)
    if not ok then error("cache write failed: " .. tostring(err), 0) end
  end
  local result = { sheets = 0, faces = 0, errors = {}, skipped = {}, code = rom.code,
                   secure = Rip.secureArea(read) }
  -- progress for the main thread's bar (lib/pmd_rip.lua): sheets + faces done so far, in a
  -- tiny cache file after each species (a job can only hand data back when it ends)
  local done = 0
  for _, item in ipairs(arg.items or {}) do
    local s, f, errs = rom:bakeItem(item, write, arg.dir, result.skipped)
    result.sheets, result.faces = result.sheets + s, result.faces + f
    for _, e in ipairs(errs) do
      if #result.errors < 50 then result.errors[#result.errors + 1] = e end
    end
    done = done + #(item.sheets or {}) + #(item.faces or {})
    if arg.progress then pcall(api.cache.write, api.cache, arg.progress, tostring(done)) end
  end
  result.done, result.files = done, files
  return result
end

local arg = ...
if arg == "module" then return Rip end
return Rip.run(arg)
