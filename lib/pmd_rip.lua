-- Official PMD art from the player's own Explorers of Sky ROM (the PMDCollab style).
--
-- SpriteCollab's official sheets (credited to CHUNSOFT: about 500 species' Walk, Idle ...
-- and ~1000 portrait faces) are never shipped: a release leaves them out
-- (tools/pmd_release.py) and keeps only a recipe for each (assets/pmd/index.json `rip` per
-- animation, portraits.json `rip` per species; tools/generate_pmd_sprites.py --rom). With
-- the optional import (manifest.json optional_imports "pmd_eos") a background job
-- (jobs/pmd_rip.lua) rebuilds every one of them from the ROM into this mod's private cache,
-- once per install (and again when the recipes change: `ripVersion`).
--
-- Until that cache is complete those animations and faces are HIDDEN in the indexes (moved
-- aside in place, see gate): a species whose Walk or Idle is official draws in HGSS /
-- PokeMMO art, one missing only an extra animation plays its fallback, and a portrait shows
-- its nearest community face (or none). Once complete they come back and the sprites on the
-- field are rebuilt (`onReady`).
--
-- Any region's ROM is accepted: the job checks every piece it reads against the reference
-- ROM's fingerprints (lib/pmd_rip_fingerprints.lua) and skips one that differs. Skipped
-- animations / faces are listed in SKIPPED and stay hidden (also on later boots).
--
-- Serving: lib/actor_renderer.lua loads a sheet through `image` / `imageData` when `serves`
-- says so. A cache file is palette indices packed in runs (see jobs/pmd_rip.lua): the shiny
-- sheet is the same file with its colours mapped (index.json `shinyMap` per species,
-- `rip.smap` per animation) and PMDCollab's shiny touch-ups painted over it (FIXES, per
-- sheet the pixels no colour map can say: tools/pmd_shiny_fix.py); a portrait sheet is the shipped one (official columns blank)
-- with the ROM's faces pasted in.
local V = ...
local SpriteSource = V.require("sprite_source")
local SpriteAtlas = V.require("sprite_atlas")

local PmdRip = {}

PmdRip.IMPORT = "pmd_eos"
PmdRip.JOB = "jobs/pmd_rip.lua"
PmdRip.DIR = "pmdrip"
PmdRip.MARKER = "pmdrip/done"     -- "<recipe version>\n<import identity>" once complete
PmdRip.BAD = "pmdrip/bad"         -- "<import identity>\n<problem>\n<why>": an import that cannot be used
PmdRip.SKIPPED = "pmdrip/skipped" -- one "<key>/<anim>" or "<key>#<column>" a line: not rebuilt
PmdRip.JOBS = 2               -- a mod may run two at once
PmdRip.JOB_SECONDS = 300      -- the engine's ceiling for an asset-I/O job
PmdRip.CHUNK = 40             -- species a job (a part): ~13 short jobs, each well inside its time
PmdRip.PARTS = "pmdrip/part"  -- "<part>": a part done (resumed from, see PmdRip._partText)
PmdRip.TRIES = 2              -- a part that fails is tried this often in one attempt
PmdRip.RUN_TRIES = 1200       -- tick() calls a refused job may keep being refused with none running
PmdRip.RETRY_EVERY = 30       -- tick() calls between asks for a refused job (each ask copies its work list)
PmdRip.WATCH_EVERY = 600      -- tick() calls between looks for a new import while not building
PmdRip.WATCH_HASH_EVERY = 6   -- ...each look compares the import's size; every 6th hashes it too
                              -- (three reads of a 128 MB file, slow where an antivirus scans each)
PmdRip.REFUSED_RETRIES = 5    -- a rebuild the engine never let start: tried again by the watch
-- (tick() runs from render.hud AND the field tick: twice a frame in the field, ~10 s / ~5 s)
PmdRip.RECENT = 3             -- decoded sheets kept for the art measurements after the image
-- CARRY. A job thread can have ANOTHER cache folder than the game: the engine works the folder
-- out per thread, and its worker cannot tell it runs on Android (no love.system there), so with
-- the launcher's Storage Folder set the jobs wrote ~5800 files where the game never looks --
-- the bar reached 100 % and there was no art. Each part's progress count is therefore read back
-- when its job ends; not there -> from then on the jobs hand their files back and this side
-- writes them, STORE_BUDGET seconds a tick.
PmdRip.STORE_BUDGET = 0.004
PmdRip.PROGRESS_EVERY = 10    -- calls of PmdRip.progress between reads of the jobs' progress files
PmdRip.NO_IMPORT = "no Explorers of Sky import"
-- what is wrong with an import (PmdRip.problem; lib/pmd_notice.lua tells the player)
PmdRip.ENCRYPTED = "encrypted"
PmdRip.INVALID = "invalid"
PmdRip.FIXES = "assets/pmd/shinyfix.bin" -- the shiny touch-ups (shipped; may be absent)

local byte, char, rep, concat = string.byte, string.char, string.rep, table.concat
local floor = math.floor
local HUGE = math.huge

local state -- set by init: { mod, version, sheets = {[path] = spec}, ready, jobs, ... }

local function logf(fmt, ...)
  local m = state and state.mod
  if m and m.log and m.log.info then pcall(m.log.info, m.log, "pmd rip: " .. fmt, ...) end
end

-- ------------------------------------------------------------------ gating the indexes

-- Moves every official animation / face aside (hide = true) or back (hide = false), in the
-- index tables SpriteSource serves (so renderers already holding an entry see it too).
-- `keep` (when showing): { ["<key>/<anim>"] = true, ["<key>#<column>"] = true } left hidden.
local function gate(hide, keep)
  keep = keep or {}
  local index = state.index
  if index then
    for key, entry in pairs(index.dex) do
      if hide then
        local moved
        for anim, a in pairs(entry) do
          if type(a) == "table" and a.rip then
            moved = moved or {}
            moved[anim] = a
          end
        end
        if moved then
          for anim in pairs(moved) do entry[anim] = nil end
          -- (merged: a re-extraction hides again what a skipped list already kept hidden)
          for anim, a in pairs(entry._ripHidden or {}) do moved[anim] = a end
          entry._ripHidden = moved
        end
      elseif entry._ripHidden then
        local left
        for anim, a in pairs(entry._ripHidden) do
          if keep[key .. "/" .. anim] then
            left = left or {}
            left[anim] = a
          else
            entry[anim] = a
          end
        end
        entry._ripHidden = left
        entry.grounded = nil -- SpriteSource.groundPmd stands the restored ones too (it skips the done)
      end
    end
  end
  local pindex = state.pindex
  if pindex then
    for key, entry in pairs(pindex.dex) do
      local rip = entry.rip
      if rip and type(rip.e) == "table" then
        if hide and not entry._ripEmotions then
          -- the names as shipped (a face a skipped list left blank is "" in `emotions`)
          local names = entry._ripNames or entry.emotions
          entry._ripNames = names
          local masked = {}
          for i, name in ipairs(names) do
            masked[i] = (rip.e[i] ~= nil and rip.e[i] ~= -1) and "" or name -- a column kept, unmatched
          end
          entry._ripEmotions, entry.emotions = names, masked
        elseif not hide and entry._ripEmotions then
          local shown = entry._ripEmotions
          for i, name in ipairs(entry.emotions) do
            if name == "" and not keep[key .. "#" .. (i - 1)] then entry.emotions[i] = shown[i] end
          end
          entry._ripEmotions = nil
        end
      end
    end
  end
  state.hidden = hide
end

-- The skipped list (job results / the SKIPPED file) -> a set; and the sheets no longer served.
local function skipSet(list)
  local set = {}
  for _, k in ipairs(list or {}) do set[k] = true end
  return set
end

local function parseSkipped(text)
  local list = {}
  for line in tostring(text or ""):gmatch("[^\n]+") do list[#list + 1] = line end
  return list
end
PmdRip._parseSkipped = parseSkipped

local function dropSkipped(set)
  for path, spec in pairs(state.sheets) do
    if not spec.portrait and set[spec.key .. "/" .. spec.anim] then state.sheets[path] = nil end
  end
  -- a portrait none of whose official faces were rebuilt has no faces file
  for _, it in ipairs(state.items) do
    if #it.faces > 0 then
      local any = false
      for _, f in ipairs(it.faces) do
        if not set[it.key .. "#" .. f.col] then any = true end
      end
      if not any then
        for path, spec in pairs(state.sheets) do
          if spec.portrait and spec.key == it.key then state.sheets[path] = nil end
        end
      end
    end
  end
end

-- ------------------------------------------------------------------ colour maps

local function mapOf(list, into)
  if type(list) ~= "table" then return into end
  into = into or {}
  for i = 1, #list - 5, 6 do
    into[list[i] * 65536 + list[i + 1] * 256 + list[i + 2]] = { list[i + 3], list[i + 4], list[i + 5] }
  end
  return into
end
PmdRip._mapOf = mapOf

-- ------------------------------------------------------------------ shiny touch-ups

local function u16(s, i) return byte(s, i) + byte(s, i + 1) * 256 end
local function u32(s, i) return u16(s, i) + u16(s, i + 2) * 65536 end
local function leb(s, i)
  local n, mul = 0, 1
  while true do
    local c = byte(s, i)
    if not c then return nil, i end
    i = i + 1
    if c < 128 then return n + c * mul, i end
    n, mul = n + (c - 128) * mul, mul * 128
  end
end

--- The fix file's bytes -> { [name] = {offset, length} } (nil when not one).
function PmdRip.parseFixTable(bytes)
  if type(bytes) ~= "string" or bytes:sub(1, 4) ~= "PSF1" then return nil end
  local out, i = {}, 7
  for _ = 1, u16(bytes, 5) do
    local n = byte(bytes, i)
    if not n then return nil end
    local name = bytes:sub(i + 1, i + n)
    out[name] = { u32(bytes, i + 1 + n), u32(bytes, i + 5 + n) }
    i = i + 1 + n + 8
  end
  return out
end

--- One sheet's touch-ups: { pos = {pixel index (0-based), ...} ascending, col = {rgba, ...} }.
function PmdRip.decodeFixes(bytes, offset, length)
  if type(bytes) ~= "string" then return nil end
  local o, last = offset + 1, offset + length
  local ncol = u16(bytes, o)
  local wide = ncol > 256
  local cols = {}
  for k = 0, ncol - 1 do
    local p = o + 2 + 3 * k
    cols[k] = char(byte(bytes, p), byte(bytes, p + 1), byte(bytes, p + 2), 255)
  end
  local pos, col, n, at = {}, {}, 0, 0
  local i = o + 2 + 3 * ncol
  while i <= last do
    local gap, run
    gap, i = leb(bytes, i)
    run, i = leb(bytes, i)
    if not (gap and run) then return nil end
    at = at + gap
    for _ = 1, run do
      local c
      if wide then c, i = u16(bytes, i), i + 2 else c, i = byte(bytes, i), i + 1 end
      n = n + 1
      pos[n], col[n] = at, cols[c]
      at = at + 1
    end
  end
  return { pos = pos, col = col, n = n }
end

-- the touch-ups of "<anim>/<key>", or nil (the file is read once, on the first shiny)
local function fixesFor(mod, anim, key)
  if state.fixTable == nil then
    local DataFile = V.require("data_file")
    local bytes = DataFile.read(mod, PmdRip.FIXES)
    state.fixBytes = bytes
    state.fixTable = PmdRip.parseFixTable(bytes) or false
  end
  local at = state.fixTable and state.fixTable[anim .. "/" .. key]
  if not at then return nil end
  local ok, fx = pcall(PmdRip.decodeFixes, state.fixBytes, at[1], at[2])
  return ok and fx or nil
end

-- ------------------------------------------------------------------ the sheets it serves

local function addSheets(sheets, key, entry, list)
  local stem = SpriteSource.keyName(tonumber(key) or key)
  for anim, a in pairs(entry) do
    if type(a) == "table" and a.rip and anim ~= "_ripHidden" then
      local spec = { key = key, anim = anim, file = PmdRip.DIR .. "/s/" .. anim .. "/" .. key .. ".bin",
                     entry = a, species = entry }
      sheets[("assets/pmd/%s/%s-normal.png"):format(anim, stem)] = spec
      sheets[("assets/pmd/%s/%s-shiny.png"):format(anim, stem)] = setmetatable({ shiny = true }, { __index = spec })
      list[#list + 1] = { anim = anim, rip = a.rip,
                          entry = { cw = a.cw, ch = a.ch, cols = a.cols, waterline = a.waterline, bowl = a.bowl } }
      if tonumber(a.waterline) and tonumber(a.bowl) then
        local foam = { key = key, anim = anim, foam = true, entry = a, species = entry,
                       file = PmdRip.DIR .. "/s/foam" .. anim .. "/" .. key .. ".bin" }
        sheets[("assets/pmd/foam%s/%s-normal.png"):format(anim, stem)] = foam
        sheets[("assets/pmd/foam%s/%s-shiny.png"):format(anim, stem)] = setmetatable({ shiny = true }, { __index = foam })
      end
    end
  end
end

--- The job's work list and the sheets served, from the indexes.
function PmdRip.plan(index, pindex)
  local sheets, items, byKey = {}, {}, {}
  local function item(key)
    local it = byKey[key]
    if not it then
      it = { key = key, sheets = {}, faces = {} }
      byKey[key] = it
      items[#items + 1] = it
    end
    return it
  end
  for key, entry in pairs(index and index.dex or {}) do
    local list = {}
    local all = {}
    for k, v in pairs(entry) do all[k] = v end
    for k, v in pairs(entry._ripHidden or {}) do all[k] = v end
    addSheets(sheets, key, all, list)
    if #list > 0 then item(key).sheets = list end
  end
  for key, entry in pairs(pindex and pindex.dex or {}) do
    local rip = entry.rip
    if type(rip) == "table" and type(rip.e) == "table" then
      local faces = {}
      for i, e in ipairs(rip.e) do
        if type(e) == "table" then faces[#faces + 1] = { col = i - 1, b = e[1], e = e[2] }
        elseif e ~= -1 then faces[#faces + 1] = { col = i - 1, b = rip.b, e = e } end
      end
      if #faces > 0 then
        item(key).faces = faces
        local stem = SpriteSource.keyName(tonumber(key) or key)
        local spec = { key = key, portrait = true, file = PmdRip.DIR .. "/p/" .. key .. ".bin" }
        sheets[("assets/pmd/portraits/%s-normal.png"):format(stem)] = spec
        sheets[("assets/pmd/portraits/%s-shiny.png"):format(stem)] = spec
      end
    end
  end
  table.sort(items, function(a, b) return a.key < b.key end)
  return sheets, items
end

-- ------------------------------------------------------------------ boot

-- Are the rebuilt files where the game reads them? Looks at one sheet of a few species, first
-- to last (`set` = the skipped ones, which have no file): false only when none of them is there
-- (a single lost file is brokenSheet's).
local function cacheHolds(set)
  local cache, items = state.mod and state.mod.cache, state.items
  if not (cache and cache.exists) then return true end
  local looked = false
  for _, at in ipairs({ 1, floor(#items / 2) + 1, #items }) do
    local it = items[at]
    for _, sheet in ipairs(it and it.sheets or {}) do
      if not set[it.key .. "/" .. sheet.anim] then
        local ok, there = pcall(cache.exists, cache, PmdRip.DIR .. "/s/" .. sheet.anim .. "/" .. it.key .. ".bin")
        if ok and there then return true end
        looked = looked or ok
        break
      end
    end
  end
  return not looked
end

--- Sets up from the indexes (main.lua, at boot, after they are read). Nothing to do without
--- recipes (a development bake) or without PMD art. The cache is rebuilt now when `build`
--- (the PMDCollab style is chosen), else on the first PmdRip.start().
function PmdRip.init(mod, index, pindex, build)
  state = nil
  if not (index and index.ripVersion) then return false, "no recipes" end
  local version = tostring(index.ripVersion) .. "-" .. tostring(pindex and pindex.ripVersion or "")
  state = { mod = mod, index = index, pindex = pindex, version = version, ready = false,
            decodes = 0, recent = {}, recentOrder = {}, listeners = {} }
  state.sheets, state.items = PmdRip.plan(index, pindex)
  local cache = mod and mod.cache
  local okRead, done = false, nil
  if cache and cache.read then okRead, done = pcall(cache.read, cache, PmdRip.MARKER) end
  local doneVersion, doneId = PmdRip._parseMarker(done)
  local nowId = PmdRip.identity(mod)
  -- complete for these recipes; and from this very import, unless it has been removed since
  -- (the art stays: the ROM copy is not needed any more) or cannot be told apart
  if okRead and doneVersion == version and (nowId == nil or doneId == nil or doneId == nowId) then
    local okSkip, text = pcall(cache.read, cache, PmdRip.SKIPPED)
    local skipped = parseSkipped(okSkip and text or "")
    local set = skipSet(skipped)
    if cacheHolds(set) then
      state.ready = true
      if #skipped > 0 then
        gate(true)
        gate(false, set)
        dropSkipped(set)
      end
      state.skipped = #skipped
      logf("cache ready (%d species, %d pieces skipped)", #state.items, #skipped)
      return true
    end
    -- marked complete, but written to a folder the game does not read (CARRY), or removed
    if cache.delete then pcall(cache.delete, cache, PmdRip.MARKER) end
    logf("the cache is marked complete but its files are not there: rebuilding")
  end
  gate(true)
  if build ~= false then PmdRip.start() end
  return true
end

function PmdRip._parseMarker(text)
  if type(text) ~= "string" then return nil end
  local version, id = text:match("^([^\n]*)\n?(.*)$")
  return version, (id ~= nil and id ~= "") and id or nil
end

PmdRip.ID_SAMPLE = 4096 -- bytes hashed at the middle and the end (plus the 512-byte header)

--- The import's size in bytes (nil without one): one info call, no reads.
function PmdRip.importSize(mod)
  mod = mod or (state and state.mod)
  local imports = mod and mod.imports
  if not (imports and imports.info) then return nil end
  local ok, info = pcall(imports.info, imports, PmdRip.IMPORT)
  return ok and type(info) == "table" and tonumber(info.size) or nil
end

--- The identity last worked out (at the last start: no reads), or nil.
function PmdRip.lastIdentity()
  local s = state
  return s and (s.identity or s.triedIdentity) or nil
end

--- The import's identity: its size and a hash of three samples (header, middle, end), so
--- importing another file changes it (the engine reports no hash or date for an import the
--- mod verifies). nil without an import.
function PmdRip.identity(mod)
  mod = mod or (state and state.mod)
  local imports = mod and mod.imports
  if not (imports and imports.info) then return nil end
  local ok, info = pcall(imports.info, imports, PmdRip.IMPORT)
  if not (ok and type(info) == "table" and tonumber(info.size)) then return nil end
  local size = tonumber(info.size)
  local h = 0
  local function mix(off, len)
    if not imports.read or off < 0 or len <= 0 or off + len > size then return end
    local okR, data = pcall(imports.read, imports, PmdRip.IMPORT, off, len)
    if not (okR and type(data) == "string") then return end
    for i = 1, #data do h = (h * 31 + byte(data, i)) % 4294967296 end
  end
  local n = PmdRip.ID_SAMPLE
  mix(0, math.min(512, size))
  mix(floor(size / 2), math.min(n, size - floor(size / 2)))
  mix(math.max(0, size - n), math.min(n, size))
  return ("%d:%08x"):format(size, h)
end

local function setProblem(s, problem, why)
  s.problem, s.problemWhy = problem, why
  s.failed = ("%s import: %s"):format(problem, tostring(why))
  logf("%s: official art hidden", s.failed)
end

-- The work in PARTS of CHUNK species (in key order, so the same parts every boot). Each part
-- is one short job; two run at once. A part that finished is noted in the cache (partFile), so
-- a rebuild that stops (the game closed, a job failed) carries on from there next time.
local function makeParts(items)
  local parts = {}
  local n = math.max(1, floor(PmdRip.CHUNK))
  for i = 1, #items, n do
    local p = { items = {}, work = 0 }
    for j = i, math.min(#items, i + n - 1) do
      local it = items[j]
      p.items[#p.items + 1] = it
      p.work = p.work + #it.sheets + #it.faces
    end
    p.sig = ("%s..%s#%d/%d"):format(p.items[1].key, p.items[#p.items].key, #p.items, p.work)
    parts[#parts + 1] = p
  end
  return parts
end

local function partFile(i) return PmdRip.PARTS .. "/" .. i end
-- a part's progress file (sheets + faces done, written by its job). By PART, not job slot: a
-- job past its time budget keeps running after release, and with slot files it wrote its count
-- into the file of whatever part ran in that slot next (the bar showed 100 % too early)
local function progressFile(part) return PmdRip.DIR .. "/progress/" .. part end
-- (the old per-slot names, removed when the work ends: a cache from before)
local function legacySlotFile(slot) return PmdRip.DIR .. "/progress" .. slot end

-- "<version>\n<import identity>\n<part signature>\n<sheets> <faces> <code> <secure> seen\n<skipped>..."
-- ("seen" = its files were found where the game reads them: notes from before 2.2.4 lack it,
-- and may be about files in another folder, so they are not resumed from)
function PmdRip._partText(version, identity, sig, r)
  local lines = { version, identity or "", sig,
    ("%d %d %s %s seen"):format(r.sheets or 0, r.faces or 0, tostring(r.code or "-"), tostring(r.secure or "-")) }
  for _, k in ipairs(r.skipped or {}) do lines[#lines + 1] = k end
  return concat(lines, "\n")
end

function PmdRip._parsePart(text, version, identity, sig)
  if type(text) ~= "string" then return nil end
  local lines = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  if lines[1] ~= version or lines[2] ~= (identity or "") or lines[3] ~= sig then return nil end
  local sheets, faces, code, secure = (lines[4] or ""):match("^(%d+) (%d+) (%S+) (%S+) seen$")
  if not sheets then return nil end
  local r = { sheets = tonumber(sheets), faces = tonumber(faces), skipped = {},
              code = code ~= "-" and code or nil, secure = secure ~= "-" and secure or nil }
  for i = 5, #lines do if lines[i] ~= "" then r.skipped[#r.skipped + 1] = lines[i] end end
  return r
end

local function cacheDelete(s, file)
  local cache = s.mod.cache
  if cache and cache.delete then pcall(cache.delete, cache, file) end
end

local function deleteProgress(s)
  for i = 1, #(s.parts or {}) do cacheDelete(s, progressFile(i)) end
  for slot = 1, PmdRip.JOBS do cacheDelete(s, legacySlotFile(slot)) end
end

-- the running jobs are let go (a LÖVE thread cannot be stopped: one still running finishes on
-- its own and its result is dropped) and the progress files removed
local function stopJobs(s)
  local job = s.mod.job
  for _, r in pairs(s.running or {}) do
    if job and job.release and r.handle then pcall(job.release, job, r.handle) end
  end
  deleteProgress(s)
  s.running = nil
end

local function addResult(s, r)
  local t = s.totals
  t.sheets, t.faces = t.sheets + (r.sheets or 0), t.faces + (r.faces or 0)
  for _, k in ipairs(r.skipped or {}) do t.skipped[#t.skipped + 1] = k end
  t.code = t.code or r.code
  t.secure = t.secure or r.secure
end

--- The import is there and the job can run: start rebuilding the cache (or carry on from the
--- parts done before). Also the retry: a rebuild that failed, found no import or an unusable
--- one is looked at afresh (the same unusable file stays refused without being read again).
function PmdRip.start()
  local s = state
  if not s or s.ready or s.running then return false end
  s.failed, s.problem, s.problemWhy, s.jobFailed = nil, nil, nil, nil
  local mod = s.mod
  local id = PmdRip.identity(mod)
  s.triedIdentity, s.triedSize, s.watchAt, s.watchLooks, s.refusalFailed = id, PmdRip.importSize(mod), 0, 0, nil
  local imports, job = mod and mod.imports, mod and mod.job
  if not (imports and job and job.available and job:available()) then
    s.failed = "background jobs unavailable"
    logf("%s: official art hidden", s.failed)
    return false
  end
  if not PmdRip.importPresent(mod) then
    s.failed = PmdRip.NO_IMPORT
    logf("%s: official art hidden", s.failed)
    return false
  end
  -- this same file was found unusable before: not read again until it is replaced
  if id and mod.cache and mod.cache.read then
    local okB, bad = pcall(mod.cache.read, mod.cache, PmdRip.BAD)
    local badId, problem, why = tostring(okB and bad or ""):match("^([^\n]*)\n([^\n]*)\n?(.*)$")
    if badId == id and (problem == PmdRip.ENCRYPTED or problem == PmdRip.INVALID) then
      setProblem(s, problem, why)
      return false
    end
  end
  s.identity = id
  s.parts = s.parts or makeParts(s.items)
  s.queue, s.tries, s.running = {}, {}, {}
  s.totals = { sheets = 0, faces = 0, skipped = {} }
  s.work, s.doneWork, s.done, s.progressCalls, s.refused = 0, 0, 0, 0, 0
  s.fp = PmdRip.fingerprints()
  local cache, resumed = mod.cache, 0
  for i, p in ipairs(s.parts) do
    s.work = s.work + p.work
    local okP, text = false, nil
    if cache and cache.read then okP, text = pcall(cache.read, cache, partFile(i)) end
    local r = okP and PmdRip._parsePart(text, s.version, id, p.sig)
    if r then
      addResult(s, r)
      s.doneWork = s.doneWork + p.work
      resumed = resumed + 1
    else
      s.queue[#s.queue + 1] = i
    end
  end
  s.done = s.doneWork
  s.startedAt = os.clock()
  if resumed > 0 then
    logf("carrying on the rebuild: %d of %d parts done before", resumed, #s.parts)
  else
    logf("rebuilding the official art from the ROM (%d species in %d parts, %d jobs at a time)",
      #s.items, #s.parts, PmdRip.JOBS)
  end
  PmdRip._launch()
  return s.running ~= nil
end

-- give up for this session (the parts done so far are kept for the next attempt)
local function fail(s, why)
  stopJobs(s)
  s.failed, s.jobFailed = why, true
  logf("%s: official art hidden until the next attempt", why)
end

--- Starts parts in the free job slots.
function PmdRip._launch()
  local s = state
  if not (s and s.running) then return end
  local job = s.mod.job
  -- refused a moment ago: asked again only every RETRY_EVERY ticks (the engine copies the whole
  -- work list -- 40 species' recipes and every fingerprint -- before it says no)
  if s.retryAt and (s.ticks or 0) < s.retryAt then return end
  s.retryAt = nil
  for slot = 1, PmdRip.JOBS do
    if #s.queue == 0 then break end
    if not s.running[slot] then
      local i = s.queue[1]
      local file = progressFile(i)
      cacheDelete(s, file) -- (a count left by an earlier run of this part: started afresh)
      local handle, why = job:run(PmdRip.JOB,
        { import = PmdRip.IMPORT, dir = PmdRip.DIR, items = s.parts[i].items, progress = file, fp = s.fp,
          carry = s.carry },
        { assetIO = true, maxSeconds = PmdRip.JOB_SECONDS })
      if not handle then
        -- refused (other mods' jobs fill the engine's slots ...): tried again a little later
        s.refused = s.refused + 1
        s.refusedSince = s.refusedSince or (s.ticks or 0)
        s.retryAt = (s.ticks or 0) + PmdRip.RETRY_EVERY
        if s.refused == 1 then logf("job not started yet (%s): trying again", tostring(why)) end
        if next(s.running) == nil and (s.ticks or 0) - s.refusedSince > PmdRip.RUN_TRIES then
          fail(s, "job not started: " .. tostring(why))
          s.refusalFailed = true -- (not the import's fault: the watch tries again)
        end
        return
      end
      s.refused, s.refusedSince = 0, nil
      table.remove(s.queue, 1)
      s.running[slot] = { part = i, handle = handle, carry = s.carry }
    end
  end
end

local function finish(s)
  local t, cache = s.totals, s.mod.cache
  s.running = nil
  deleteProgress(s)
  local problem, problemWhy = s.partProblem, s.partProblemWhy
  if not problem and t.sheets + t.faces == 0 and #t.skipped > 0 then
    -- an Explorers of Sky header, but not one piece is the reference ROM's
    problem, problemWhy = PmdRip.INVALID, ("none of its %d pieces match Explorers of Sky (game code %s)")
      :format(#t.skipped, tostring(t.code))
  end
  if problem then
    for i in ipairs(s.parts) do cacheDelete(s, partFile(i)) end
    if s.identity then pcall(cache.write, cache, PmdRip.BAD, s.identity .. "\n" .. problem .. "\n" .. tostring(problemWhy)) end
    setProblem(s, problem, problemWhy)
    return
  end
  cacheDelete(s, PmdRip.BAD)
  local skipped = t.skipped
  if not cacheHolds(skipSet(skipped)) then
    -- (never "ready" with nothing to show for it)
    for i in ipairs(s.parts) do cacheDelete(s, partFile(i)) end
    s.running = {}
    fail(s, "the rebuilt files cannot be read back")
    return
  end
  table.sort(skipped)
  pcall(cache.write, cache, PmdRip.SKIPPED, concat(skipped, "\n"))
  pcall(cache.write, cache, PmdRip.MARKER, s.version .. "\n" .. (s.identity or ""))
  -- the part notes only once the marker is down: the game closed in between loses nothing
  -- (it used to delete them first -- a full rebuild at the next boot)
  for i in ipairs(s.parts) do cacheDelete(s, partFile(i)) end
  s.ready = true
  local set = skipSet(skipped)
  gate(false, set)
  dropSkipped(set)
  s.skipped = #skipped
  logf("official art rebuilt from %s (secure area %s): %d sheets, %d faces, %d pieces skipped (%.1f s of main-thread clock)",
    tostring(t.code), tostring(t.secure), t.sheets, t.faces, #skipped, os.clock() - (s.startedAt or os.clock()))
  for _, fn in ipairs(s.listeners) do pcall(fn) end
end

-- not building: a new import (or one put back) is noticed while the art is wanted
local function watch(s)
  s.watchAt = (s.watchAt or 0) + 1
  if s.watchAt < PmdRip.WATCH_EVERY then return end
  s.watchAt = 0
  if not (s.wanted and s.wanted()) then return end
  -- refused by the engine (other mods' jobs held every slot): tried again, a few times
  if s.refusalFailed and (s.refusedRetries or 0) < PmdRip.REFUSED_RETRIES then
    s.refusedRetries = (s.refusedRetries or 0) + 1
    logf("the rebuild never got to start: trying again (%d of %d)", s.refusedRetries, PmdRip.REFUSED_RETRIES)
    PmdRip.start()
    return
  end
  -- another file imported? Its size first (cheap); the hash of its samples only now and then
  s.watchLooks = (s.watchLooks or 0) + 1
  local changed = PmdRip.importSize(s.mod) ~= s.triedSize
  if not changed and s.watchLooks >= PmdRip.WATCH_HASH_EVERY then
    s.watchLooks = 0
    changed = PmdRip.identity(s.mod) ~= s.triedIdentity
  end
  if changed then
    logf("the Explorers of Sky import changed: trying again")
    PmdRip.start()
  end
end

-- A part's job is done and its files are in the cache: counted and noted.
local function partDone(s, i, out)
  addResult(s, out)
  s.doneWork = s.doneWork + s.parts[i].work
  local cache = s.mod.cache
  if cache and cache.write then
    pcall(cache.write, cache, partFile(i), PmdRip._partText(s.version, s.identity, s.parts[i].sig, out))
  end
end

-- A part did not work out: once more after the others, then the attempt is over (true).
local function partFailed(s, i, why)
  s.tries[i] = (s.tries[i] or 0) + 1
  logf("part %d of %d failed (%s)", i, #s.parts, tostring(why))
  if s.tries[i] >= PmdRip.TRIES then
    fail(s, "job failed: " .. tostring(why))
    return true
  end
  s.queue[#s.queue + 1] = i
  return false
end

local function now()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

-- Writes some of the files a job handed back (r.files, from r.at on) until the time `till`, at
-- least one. -> "more" | "done" | nil, why
local function store(s, r, till)
  local cache = s.mod.cache
  repeat
    local f = r.files[r.at]
    if not f then return "done" end
    local ok, wrote, err = pcall(cache.write, cache, f[1], f[2])
    if not (ok and wrote) then return nil, "cache write failed: " .. tostring(ok and err or wrote) end
    r.files[r.at] = false -- (its bytes let go)
    r.at = r.at + 1
  until now() >= till
  return r.files[r.at] and "more" or "done"
end

--- Polls the jobs (main.lua, every tick). Each part done is noted in the cache; all done ->
--- the cache is marked complete, the official art shows up, and `onReady` listeners run.
function PmdRip.tick()
  local s = state
  if not s then return end
  if s.healPending then
    -- a cache sheet found broken (PmdRip.imageData): the sprites on the field rebuilt
    -- without it, here and not inside the draw that found it
    s.healPending = nil
    for _, fn in ipairs(s.listeners) do pcall(fn) end
  end
  if s.ready then return end
  s.ticks = (s.ticks or 0) + 1
  if not s.running then
    if s.failed then watch(s) end
    return
  end
  local job, cache = s.mod.job, s.mod.cache
  local till = now() + PmdRip.STORE_BUDGET
  local slots = {} -- (a copy: a slot can change hands inside the loop)
  for slot, r in pairs(s.running) do slots[slot] = r end
  for slot, r in pairs(slots) do
    local ok, res, status
    if r.files then
      status = "pending"
      local how, why = store(s, r, till)
      if how ~= "more" then
        s.running[slot] = nil
        if how == "done" then
          partDone(s, r.part, r.out)
        elseif partFailed(s, r.part, why) then
          return
        end
      end
    else
      ok, res = pcall(job.poll, job, r.handle)
      status = ok and res and res.status or "error"
    end
    if status ~= "pending" then
      pcall(job.release, job, r.handle)
      s.running[slot] = nil
      local seen -- the count the job left in its progress file, as the game reads it
      if cache and cache.read then
        local okS, text = pcall(cache.read, cache, progressFile(r.part))
        seen = okS and tonumber(text) or nil
      end
      cacheDelete(s, progressFile(r.part)) -- (its count is in doneWork now, or redone: not counted twice)
      if status == "ok" and type(res.result) == "table" then
        local out = res.result
        for _, e in ipairs(out.errors or {}) do logf("note: %s", e) end
        if out.problem then
          -- the import itself cannot be used: nothing more to try with it
          s.partProblem, s.partProblemWhy = out.problem, out.why
          s.queue = {}
          stopJobs(s)
          s.running = {}
          break
        end
        if type(out.files) == "table" then
          -- handed back (CARRY): the slot is kept while they are written, so at most JOBS
          -- parts' files are held at a time
          s.running[slot] = { part = r.part, files = out.files, at = 1, total = math.max(1, #out.files), out = out }
        elseif not r.carry and out.done and seen ~= out.done then
          if not s.carry then
            logf("the jobs' cache is not the game's folder: their files are handed over instead")
          end
          s.carry = true
          table.insert(s.queue, 1, r.part) -- (not a failure: again, handed back)
        else
          partDone(s, r.part, out)
        end
      elseif partFailed(s, r.part, ok and res and res.err or res) then
        return
      end
    end
  end
  if #s.queue == 0 and next(s.running) == nil then
    finish(s)
    return
  end
  PmdRip._launch()
end

--- The player's "Re-Extract PMD" option: forget the rebuilt cache and every note about it
--- (complete, skipped, unusable, parts done) and rebuild from the import afresh, the official
--- art hidden meanwhile like the first time (the `onReady` listeners run, so the sprites on the
--- field change back). true = started; false, why ("off" | "busy" | PmdRip.status()).
function PmdRip.reextract()
  local s = state
  if not s then return false, "off" end
  if s.running then return false, "busy" end
  -- nothing to rebuild from: the finished art (its import removed since) is kept
  local job = s.mod and s.mod.job
  if not (s.mod and s.mod.imports and job and job.available and job:available()) then return false, "jobs" end
  if not PmdRip.importPresent(s.mod) then return false, "missing" end
  cacheDelete(s, PmdRip.MARKER)
  cacheDelete(s, PmdRip.SKIPPED)
  cacheDelete(s, PmdRip.BAD)
  s.parts = s.parts or makeParts(s.items)
  for i in ipairs(s.parts) do cacheDelete(s, partFile(i)) end
  local wasShown = s.ready
  s.ready, s.skipped = false, 0
  s.problem, s.problemWhy, s.partProblem, s.partProblemWhy = nil, nil, nil, nil
  gate(true)
  -- the sheets a skipped list dropped are served again once rebuilt
  s.sheets = PmdRip.plan(s.index, s.pindex)
  s.recent, s.recentOrder = {}, {}
  logf("re-extracting the official art from the ROM (asked for)")
  if wasShown then
    for _, fn in ipairs(s.listeners) do pcall(fn) end
  end
  local started = PmdRip.start()
  return started, (not started) and PmdRip.status() or nil
end

--- Is `path` an official sheet (served from the cache once it is complete)?
function PmdRip.isOfficial(path)
  return state ~= nil and state.sheets[path] ~= nil
end

--- fn() -> is the official art wanted now (the PMDCollab style)? While it is and nothing is
--- building, a new import is noticed without a restart (see watch).
function PmdRip.watch(fn)
  if state then state.wanted = fn end
end

--- The reference ROM's fingerprints (lib/pmd_rip_fingerprints.lua) for the jobs, or nil (then
--- nothing is checked: a development checkout without the file).
function PmdRip.fingerprints()
  local ok, data = pcall(V.require, "pmd_rip_fingerprints")
  if not (ok and type(data) == "table" and type(data.rows) == "table") then
    logf("no fingerprints: the ROM's pieces are not checked")
    return nil
  end
  local idx, pidx = state and state.index, state and state.pindex
  if idx and data.ripVersion ~= tostring(idx.ripVersion)
    or pidx and pidx.ripVersion and data.portraitsVersion ~= tostring(pidx.ripVersion) then
    logf("fingerprints are for other recipes: pieces without one are skipped")
  end
  return data.rows
end

--- What keeps the official art away, for the player: "missing" (no import), "encrypted" /
--- "invalid" (the import cannot be used), "failed" (the rebuild stopped: it carries on at the
--- next attempt), "wait" (still building, or not started yet), or nil
--- (ready, or nothing a player can fix: no recipes, no background jobs).
function PmdRip.problem()
  local s = state
  if not s or s.ready then return nil end
  if s.problem then return s.problem end
  if s.failed == PmdRip.NO_IMPORT then return "missing" end
  if s.jobFailed then return "failed" end
  if s.failed then return nil end
  return "wait"
end

--- How many animations / faces the last rebuild left out (their ROM pieces differed).
function PmdRip.skippedCount() return state and state.skipped or 0 end

--- fn() runs once the official art becomes available mid-session (and when a re-extraction
--- hides it again).
function PmdRip.onReady(fn)
  if state then state.listeners[#state.listeners + 1] = fn end
end

--- Is the Explorers of Sky ROM imported (the launcher's Imported files for this mod)?
function PmdRip.importPresent(mod)
  mod = mod or (state and state.mod)
  local imports = mod and mod.imports
  if not (imports and imports.info) then return false end
  local ok, info = pcall(imports.info, imports, PmdRip.IMPORT)
  return ok and info ~= nil
end

--- How far the rebuild is, 0..1, while it runs (nil otherwise). Reads the jobs' progress
--- files every PROGRESS_EVERY calls (once a frame from the HUD: a few reads a second).
function PmdRip.progress()
  local s = state
  if not (s and s.running) then return nil end
  if s.work <= 0 then return 0 end
  s.progressCalls = s.progressCalls + 1
  if s.progressCalls % PmdRip.PROGRESS_EVERY == 1 then
    local cache, done = s.mod.cache, s.doneWork
    for _, r in pairs(s.running) do
      local ok, text = false, nil
      if r.files then
        done = done + (r.at - 1) / r.total * s.parts[r.part].work -- (handed back: what is written)
      else
        if cache and cache.read then ok, text = pcall(cache.read, cache, progressFile(r.part)) end
        done = done + (ok and tonumber(text) or 0)
      end
    end
    if done > s.done then s.done = done end -- never backwards
  end
  return math.min(1, s.done / s.work)
end

function PmdRip.ready() return state ~= nil and state.ready end
function PmdRip.active() return state ~= nil end
function PmdRip.status()
  if not state then return "off" end
  if state.ready then return "ready" end
  if state.running then return "building" end
  return state.failed or "waiting"
end

-- ------------------------------------------------------------------ decoding

--- A cache sheet's bytes -> width, height, RGBA string (shiny colours through `cmap`, then
--- `fix`'s pixels -- decodeFixes -- wherever the sheet draws its art: never a blank pixel nor
--- a foam band's foam).
function PmdRip.decodeSheet(bytes, cmap, fix)
  if type(bytes) ~= "string" or #bytes < 12 or bytes:sub(1, 4) ~= "PMR1" then return nil end
  local w = byte(bytes, 5) + byte(bytes, 6) * 256
  local h = byte(bytes, 7) + byte(bytes, 8) * 256
  local ncol = byte(bytes, 9) + byte(bytes, 10) * 256
  local o = 11
  if #bytes < o + 3 * ncol + 1 then return nil end -- (a file cut inside its palette)
  local foam = byte(bytes, o + 3 * ncol) + byte(bytes, o + 3 * ncol + 1) * 256 - 1
  local pal = { [0] = "\0\0\0\0" }
  for k = 1, ncol - 1 do
    local p = o + 3 * k
    local r, g, b = byte(bytes, p, p + 2)
    if cmap and k ~= foam then
      local m = cmap[r * 65536 + g * 256 + b]
      if m then r, g, b = m[1], m[2], m[3] end
    end
    pal[k] = char(r, g, b, 255)
  end
  local parts, n = {}, 0
  local i, last = o + 3 * ncol + 2, #bytes
  local total, want = 0, w * h
  local fpos, fcol = fix and fix.pos, fix and fix.col
  local fi, fnext = 1, fpos and fpos[1] or HUGE
  while i <= last and total < want do
    local c = byte(bytes, i)
    if c < 128 then
      if i + c + 1 > last then return nil end -- a cut file
      local at = total
      for k = i + 1, i + c + 1 do
        local idx = byte(bytes, k)
        n = n + 1
        if at == fnext then
          parts[n] = (idx ~= 0 and idx ~= foam) and fcol[fi] or pal[idx] or pal[0]
          fi = fi + 1
          fnext = fpos[fi] or HUGE
        else
          parts[n] = pal[idx] or pal[0]
        end
        at = at + 1
      end
      total, i = total + c + 1, i + c + 2
    else
      if i + 1 > last then return nil end
      local idx = byte(bytes, i + 1)
      local px = pal[idx] or pal[0]
      local left, at = c - 126, total
      while fnext < at do -- (fixes ascend: never) a stale one
        fi = fi + 1
        fnext = fpos[fi] or HUGE
      end
      while fnext < at + left do
        local before = fnext - at
        if before > 0 then
          n = n + 1
          parts[n] = rep(px, before)
        end
        n = n + 1
        parts[n] = (idx ~= 0 and idx ~= foam) and fcol[fi] or px
        fi = fi + 1
        fnext = fpos[fi] or HUGE
        left, at = left - before - 1, at + before + 1
      end
      if left > 0 then
        n = n + 1
        parts[n] = rep(px, left)
      end
      total, i = total + c - 126, i + 2
    end
  end
  if total ~= want then return nil end
  return w, h, concat(parts)
end

--- The faces file -> { {col, rgba (40 x 40 string)} }.
function PmdRip.decodeFaces(bytes)
  if type(bytes) ~= "string" or #bytes < 5 or bytes:sub(1, 4) ~= "PMP1" then return nil end
  local out = {}
  local o = 6
  for _ = 1, byte(bytes, 5) do
    if #bytes < o + 49 + 1599 then return nil end -- a cut file
    local col = byte(bytes, o)
    local pal = {}
    for k = 0, 15 do
      local p = o + 1 + 3 * k
      pal[k] = char(byte(bytes, p), byte(bytes, p + 1), byte(bytes, p + 2), 255)
    end
    local px = {}
    local base = o + 49
    for k = 0, 1599 do px[k + 1] = pal[byte(bytes, base + k)] end
    out[#out + 1] = { col = col, rgba = concat(px) }
    o = base + 1600
  end
  return out
end

local function newImageData(w, h, rgba)
  if not (love and love.image and love.image.newImageData) then return nil end
  local ok, d = pcall(love.image.newImageData, w, h, "rgba8", rgba)
  return ok and d or nil
end

local function recentGet(path)
  return state.recent[path]
end

local function recentPut(path, data)
  local order = state.recentOrder
  if not state.recent[path] then order[#order + 1] = path end
  state.recent[path] = data
  while #order > PmdRip.RECENT do
    state.recent[table.remove(order, 1)] = nil
  end
end

-- the shipped portrait sheet (official columns blank in a release), as a fresh copy
local function basePortrait(mod, path)
  local d
  if SpriteAtlas.has(path) then
    local ok, a = pcall(SpriteAtlas.sheetData, mod, path)
    if ok and a then d = a end
  end
  if not d and love and love.image and love.image.newImageData then
    local full = mod and mod.assets and type(mod.assets.path) == "function"
      and select(2, pcall(mod.assets.path, mod.assets, path)) or path
    local ok, f = pcall(love.image.newImageData, full)
    if ok then d = f end
  end
  if not d then return nil end
  local ok, copy = pcall(d.clone, d)
  return ok and copy or nil
end

-- A cache file that cannot be read or decoded (cut short by a crash, removed or quarantined
-- since): its sheets are not served any more and its animation / faces are hidden again, so
-- the sprite falls back as it did before the rebuild -- instead of being asked (and failing,
-- and taking the frame's one decode) every frame, an invisible Pokemon that could still be
-- walked into. The marker goes: the next start rebuilds the cache.
local function brokenSheet(spec)
  local file = spec.file
  state.broken = state.broken or {}
  if state.broken[file] then return end
  state.broken[file] = true
  for p, sp in pairs(state.sheets) do
    if sp.file == file then state.sheets[p] = nil end
  end
  local key = spec.key
  if spec.portrait then
    local entry = state.pindex and state.pindex.dex[key]
    local rip = entry and entry.rip
    if rip and type(rip.e) == "table" and type(entry.emotions) == "table" then
      entry._ripNames = entry._ripNames or entry.emotions
      local masked = {}
      for i, name in ipairs(entry.emotions) do
        masked[i] = (rip.e[i] ~= nil and rip.e[i] ~= -1) and "" or name
      end
      entry.emotions = masked
    end
  else
    local entry = state.index and state.index.dex[key]
    local a = entry and entry[spec.anim]
    if type(a) == "table" and a.rip then
      entry[spec.anim] = nil
      entry._ripHidden = entry._ripHidden or {}
      entry._ripHidden[spec.anim] = a
    end
  end
  if not state.healing then
    state.healing = true
    cacheDelete(state, PmdRip.MARKER)
    logf("cache file %s is unreadable: its art is hidden, the cache is rebuilt at the next start", file)
  end
  state.healPending = true
end

--- Is `path` an official sheet this module serves now (the cache complete)?
function PmdRip.serves(path)
  return state ~= nil and state.ready and state.sheets[path] ~= nil
end

--- Would getting `path` now decode a cache file? (lib/actor_renderer.lua: one a frame)
function PmdRip.needsDecode(path)
  return PmdRip.serves(path) and recentGet(path) == nil
end

function PmdRip.decodeCount()
  return state and state.decodes or 0
end

--- The sheet's pixels (love ImageData, shared: read only) or nil.
function PmdRip.imageData(mod, path)
  if not PmdRip.serves(path) then return nil end
  local hit = recentGet(path)
  if hit then return hit end
  local spec = state.sheets[path]
  local cache = (mod or state.mod).cache
  local ok, bytes = pcall(cache.read, cache, spec.file)
  if not (ok and type(bytes) == "string") then
    brokenSheet(spec)
    return nil
  end
  state.decodes = state.decodes + 1
  local data
  if spec.portrait then
    local faces = PmdRip.decodeFaces(bytes)
    if not faces then
      brokenSheet(spec)
      return nil
    end
    data = basePortrait(mod or state.mod, path)
    if data then
      for _, f in ipairs(faces) do
        local face = newImageData(40, 40, f.rgba)
        if face then pcall(data.paste, data, face, f.col * 40, 0, 0, 0, 40, 40) end
      end
    end
  else
    local cmap, fix
    if spec.shiny then
      cmap = mapOf(spec.species and spec.species.shinyMap, {})
      cmap = mapOf(spec.entry.rip and spec.entry.rip.smap, cmap)
      fix = fixesFor(mod or state.mod, spec.anim, spec.key)
    end
    local okD, w, h, rgba = pcall(PmdRip.decodeSheet, bytes, cmap, fix)
    if not (okD and w) then
      brokenSheet(spec)
      return nil
    end
    data = newImageData(w, h, rgba)
  end
  if data then recentPut(path, data) end
  return data
end

--- The sheet as a love Image, or nil.
function PmdRip.image(mod, path)
  local d = PmdRip.imageData(mod, path)
  if not (d and love and love.graphics and love.graphics.newImage) then return nil end
  local ok, img = pcall(love.graphics.newImage, d)
  return ok and img or nil
end

function PmdRip._reset() state = nil end
function PmdRip._state() return state end
PmdRip._gate = function(hide) gate(hide) end

return PmdRip
