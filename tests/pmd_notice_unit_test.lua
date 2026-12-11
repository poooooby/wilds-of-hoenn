-- Run: lua tests/pmd_notice_unit_test.lua
-- The "import Explorers of Sky" messages (lib/pmd_notice.lua): when they open, their pages,
-- the choice and what each answer does; missing once per install, a bad import once per file.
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

local E = { open = false, lastPage = false, choice = nil, shown = nil, closed = 0 }
local engine = {
  showMessage = function(text, opts) E.shown, E.opts, E.open = text, opts, true return true end,
  isMessageOpen = function() return E.open end,
  messageOnLastPage = function() return E.lastPage end,
  showChoice = function(labels, def, cb) E.choice = { labels = labels, cb = cb } return true end,
  choiceActive = function() return E.choice ~= nil end,
  closeStayMessage = function() E.open = false E.closed = E.closed + 1 return true end,
}
local modules = { engine_patch = engine }
local V = {}
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local value = assert(loadfile("lib/" .. name .. ".lua"))(V)
  modules[name] = value
  return value
end
local Notice = V.require("pmd_notice")

local function newMod()
  local files = {}
  return { cache = { read = function(_, p) return files[p] end, write = function(_, p, b) files[p] = b return true end } },
    files
end

do -- shown once the field has been free a moment; KEEP PMD closes it, nothing switched
  local mod, files = newMod()
  local free, needed, switched = false, 0, 0
  local n = Notice.new(mod, { reason = function() needed = needed + 1 return "missing" end,
                              free = function() return free end, toHgss = function() switched = switched + 1 end })
  n:tick()
  eq(n.state, "wait", "waits while the field is busy")
  eq(needed, 0, "reason() not asked while it waits (it reads the import)")
  free = true
  for _ = 1, Notice.SETTLE - 1 do n:tick() end
  eq(E.shown, nil, "not before the field has settled")
  n:tick()
  check(E.shown ~= nil and E.opts.stay == true, "then the message opens (a stay message)")
  eq(needed, 1, "reason() asked once, as it opens")
  eq(select(2, E.shown:gsub(string.char(12), "")), #Notice.PAGES - 1, "one page per part")
  check(E.shown:find("Imported files", 1, true) ~= nil, "it says where to import")
  eq(files[Notice.FLAG], nil, "not marked before it has been read")
  n:tick()
  eq(E.choice, nil, "no choice before its last page")
  E.lastPage = true
  n:tick()
  check(files[Notice.FLAG] ~= nil, "marked as seen once its last page is up")
  check(E.choice and #E.choice.labels == 2 and E.choice.labels[1] == "KEEP PMD" and E.choice.labels[2] == "HGSS ONLY",
    "the choice: KEEP PMD / HGSS ONLY")
  E.choice.cb(0)
  E.choice = nil
  n:tick()
  eq(n.state, "done", "KEEP PMD: done")
  eq(switched, 0, "KEEP PMD: the style is left alone")
  check(not E.open, "the message is closed")
end

do -- HGSS ONLY switches the Sprite Style
  E.shown, E.lastPage, E.choice = nil, true, nil
  local mod = newMod()
  local switched = 0
  local n = Notice.new(mod, { reason = function() return "missing" end, free = function() return true end,
                              toHgss = function() switched = switched + 1 end })
  for _ = 1, Notice.SETTLE + 1 do n:tick() end
  check(E.choice ~= nil, "the choice is up")
  E.choice.cb(1)
  E.choice = nil
  n:tick()
  eq(switched, 1, "HGSS ONLY: switched to HGSS / PokeMMO")
  eq(n.state, "done", "HGSS ONLY: done")
  E.choice = nil
  local bmod = newMod()
  local b = Notice.new(bmod, { reason = function() return "missing" end, free = function() return true end,
                               toHgss = function() switched = switched + 1 end })
  for _ = 1, Notice.SETTLE + 1 do b:tick() end
  E.choice.cb(127) -- B
  E.choice = nil
  b:tick()
  eq(switched, 1, "B: the same as KEEP PMD")
end

do -- seen before, or nothing to tell: never shown
  E.shown, E.choice, E.lastPage = nil, nil, false
  local mod, files = newMod()
  files[Notice.FLAG] = "1"
  local n = Notice.new(mod, { reason = function() return "missing" end, free = function() return true end })
  for _ = 1, Notice.SETTLE + 2 do n:tick() end
  eq(E.shown, nil, "seen before (another session): not shown again")
  eq(n.state, "done", "seen before: done")
  local mod2, files2 = newMod()
  local m = Notice.new(mod2, { reason = function() return nil end, free = function() return true end })
  for _ = 1, Notice.SETTLE + 2 do m:tick() end
  eq(E.shown, nil, "imported / HGSS style: not shown")
  eq(files2[Notice.FLAG], nil, "... and not marked, so a later boot without the import still tells")
end

do -- a message closed under it before it was read (a warp, a cutscene): shown again later
  E.shown, E.choice, E.lastPage = nil, nil, false
  local mod, files = newMod()
  local n = Notice.new(mod, { reason = function() return "missing" end, free = function() return true end })
  for _ = 1, Notice.SETTLE do n:tick() end
  check(E.shown ~= nil, "shown")
  E.open, E.shown = false, nil
  n:tick()
  eq(n.state, "wait", "taken down unread: back to waiting")
  eq(E.choice, nil, "no choice left open")
  eq(files[Notice.FLAG], nil, "not marked")
  for _ = 1, Notice.SETTLE do n:tick() end
  check(E.shown ~= nil, "shown again once the field has been free a moment")
end

do -- a bad import: its own text, once per imported file; "wait" holds it until the rebuild answers
  E.shown, E.choice, E.lastPage, E.open = nil, nil, false, false
  local mod, files = newMod()
  local reason, id = "wait", "100:1"
  local n = Notice.new(mod, { reason = function() return reason end, identity = function() return id end,
                              free = function() return true end })
  for _ = 1, Notice.SETTLE + 5 do n:tick() end
  eq(E.shown, nil, "wait: nothing while the rebuild runs")
  eq(n.state, "wait", "wait: still waiting")
  reason = "encrypted"
  n:tick()
  check(E.shown and E.shown:find("encrypted", 1, true), "encrypted: its own text")
  check(not E.shown:find("Explorers of Sky ROM.", 1, true), "encrypted: not the invalid text")
  E.lastPage = true
  n:tick()
  eq(files[Notice.BAD_FLAG], "encrypted\n100:1", "encrypted: marked for this file")
  eq(files[Notice.FLAG], nil, "encrypted: the missing flag untouched")
  E.choice.cb(0) E.choice = nil n:tick()
  -- the same file next boot: not again; another file: told again; another reason: told again
  E.shown, E.lastPage = nil, false
  local again = Notice.new(mod, { reason = function() return reason end, identity = function() return id end,
                                  free = function() return true end })
  for _ = 1, Notice.SETTLE + 1 do again:tick() end
  eq(E.shown, nil, "same encrypted file: not told twice")
  id = "100:2"
  local other = Notice.new(mod, { reason = function() return reason end, identity = function() return id end,
                                  free = function() return true end })
  for _ = 1, Notice.SETTLE do other:tick() end
  check(E.shown ~= nil, "a newly imported (still encrypted) file: told again")
  E.open, E.shown, E.choice = false, nil, nil
  reason = "invalid"
  local inv = Notice.new(mod, { reason = function() return reason end, identity = function() return id end,
                                free = function() return true end })
  for _ = 1, Notice.SETTLE do inv:tick() end
  check(E.shown and E.shown:find("not an Explorers of Sky ROM", 1, true), "invalid: its own text")
  check(not E.shown:find("encrypted", 1, true), "invalid: not the encrypted text")
  eq(select(2, E.shown:gsub(string.char(12), "")), 2, "invalid: three pages")
  check(Notice.text("encrypted") ~= Notice.text("invalid") and Notice.text("invalid") ~= Notice.text("missing"),
    "three different messages")
end

do -- a reason that comes up after it answered (a rebuild failing mid-session): told then,
   -- "failed" once a session (nothing written), told again in a new session
  E.open, E.shown, E.choice, E.lastPage = false, nil, nil, false
  local mod, files = newMod()
  local reason = nil
  local n = Notice.new(mod, { reason = function() return reason end, free = function() return true end })
  for _ = 1, Notice.SETTLE do n:tick() end
  eq(n.state, "done", "later reason: done while there is nothing to tell")
  reason = "failed"
  for _ = 1, Notice.RECHECK - 1 do n:tick() end
  eq(n.state, "done", "later reason: looked for only every RECHECK ticks")
  n:tick()
  eq(n.state, "wait", "later reason: found, it waits to open")
  for _ = 1, Notice.SETTLE do n:tick() end
  check(E.shown and E.shown:find("stopped", 1, true) and E.shown:find("carries on", 1, true), "failed: its own text")
  E.lastPage = true
  n:tick()
  E.choice.cb(0) E.choice = nil n:tick()
  eq(n.state, "done", "failed: answered")
  local wrote = 0
  for _ in pairs(files) do wrote = wrote + 1 end
  eq(wrote, 0, "failed: nothing kept in the cache (once a session)")
  E.shown = nil
  for _ = 1, Notice.RECHECK * 3 + Notice.SETTLE do n:tick() end
  eq(E.shown, nil, "failed: not twice in one session")
  local nextSession = Notice.new(mod, { reason = function() return reason end, free = function() return true end })
  for _ = 1, Notice.SETTLE do nextSession:tick() end
  check(E.shown ~= nil, "failed: told again in a new session")
end

if failures > 0 then
  io.stderr:write(("pmd_notice_unit_test: %d failure(s)\n"):format(failures))
  os.exit(1)
end
print("pmd_notice_unit_test: all passed")
