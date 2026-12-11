-- A message for a player on the PMDCollab style whose official PMD sprites cannot come from
-- their Explorers of Sky ROM (lib/pmd_rip.lua), one text per reason:
--   "missing"   no import: the sprites now need their own ROM, imported in the launcher
--               (Vivid Worlds > Imported files). Once per install.
--   "encrypted" the imported file has no DS header and reads as encrypted: import a decrypted
--               .nds instead. Once per imported file.
--   "invalid"   the imported file is not an Explorers of Sky ROM (another game, a GBA / 3DS
--               file, an archive, nothing matching): import a USA or European .nds. Once per
--               imported file.
--   "failed"    the rebuild stopped (a job failed or ran out of time): it carries on from
--               where it stopped at the next start. Once per session.
-- Until then those Pokemon use HGSS art; each ends in a choice: keep the PMD style as it is,
-- or switch Sprite Style to HGSS / PokeMMO.
--
-- The flags live in mod.cache (no save or checkpoint rewinds them) and are set once the last
-- page is up (taken down before that, it comes back); it opens the first time the field is
-- free after boot (and the rebuild has answered); once answered it looks again every RECHECK
-- ticks, so a reason that comes up later (a rebuild that fails mid-session) is told too. Driven from main.lua's follower tick, like the
-- partner's menu: the engine's choice callback runs inside the HUD's input handling, so it
-- only records the pick and the next tick acts on it.
local V = ...
local EnginePatch = V.require("engine_patch")

local I18n
do
  local okI, mod = pcall(V.require, "i18n")
  if okI and type(mod) == "table" then I18n = mod end
end
local function tr(english)
  if I18n then return I18n.t(english) end
  return english
end
local function trc(context, english)
  if I18n then return I18n.tc(context, english) end
  return english
end

local Notice = {}
Notice.__index = Notice

Notice.FLAG = "notice/pmd_import"  -- mod.cache: written once the "missing" message has been shown
Notice.BAD_FLAG = "notice/pmd_bad" -- mod.cache: "<reason>\n<import identity>" of the last bad-import message
Notice.SETTLE = 60                 -- free field ticks before it opens (after a load's fade)
Notice.RECHECK = 120               -- ticks between looks for a new reason once answered
-- one message box each (two lines), shown one after another
Notice.LAST = "Until then, those POKéMON use HGSS\nart. Switch to HGSS sprites only?"
Notice.TEXTS = {
  missing = {
    "Vivid Worlds: some PMD sprites now\nneed your own Explorers of Sky ROM.",
    "Import it in the launcher: select\nVivid Worlds, then Imported files.",
    Notice.LAST,
  },
  encrypted = {
    "Vivid Worlds: the ROM you imported\nis encrypted and cannot be read.",
    "PMD sprites need a decrypted .nds:\nreplace it under Imported files.",
    Notice.LAST,
  },
  invalid = {
    "Vivid Worlds: the file you imported\nis not an Explorers of Sky ROM.",
    "Import a USA or European .nds copy\nunder Imported files (not a .zip).",
    Notice.LAST,
  },
  failed = {
    "Vivid Worlds: building the PMD\nsprites from your ROM stopped.",
    "It carries on where it left off\nthe next time you start the game.",
    Notice.LAST,
  },
}
Notice.PAGES = Notice.TEXTS.missing
Notice.KEEP = "KEEP PMD"
Notice.HGSS = "HGSS ONLY"
local LAYOUT = { top = 3, maxRight = 29 } -- as the partner's menu: clear of the dialogue box
local PAGE_BREAK = string.char(12)        -- the engine's page break (TextIR.splitPages)

--- deps: reason() -> "missing" | "encrypted" | "invalid" | "failed" (tell the player), "wait" (ask again
--- later: still building) or nil (nothing to tell: ready, the HGSS style ...); identity() ->
--- the imported file's identity (a bad-import message is shown once per file); free() -> the
--- field is free for a message; toHgss() -> switch Sprite Style.
function Notice.new(mod, deps)
  return setmetatable({ mod = mod, deps = deps or {}, state = "wait", settle = 0 }, Notice)
end

--- The whole text for a reason, its pages joined (translated).
function Notice.text(reason)
  local pages = {}
  for i, p in ipairs(Notice.TEXTS[reason or "missing"] or Notice.PAGES) do pages[i] = tr(p) end
  return table.concat(pages, PAGE_BREAK)
end

-- what the flag holds once this reason's message has been read
function Notice:flagFor(reason)
  if reason == "missing" then return Notice.FLAG, "1" end
  local id = self.deps.identity and self.deps.identity()
  return Notice.BAD_FLAG, reason .. "\n" .. tostring(id)
end

function Notice:seen(reason)
  if reason == "failed" then return self.failedShown == true end -- once per session
  local cache = self.mod and self.mod.cache
  if not (cache and cache.read) then return false end
  local file, value = self:flagFor(reason)
  local ok, v = pcall(cache.read, cache, file)
  if not (ok and type(v) == "string" and v ~= "") then return false end
  return reason == "missing" or v == value
end

function Notice:markSeen(reason)
  if reason == "failed" then
    self.failedShown = true
    return
  end
  local cache = self.mod and self.mod.cache
  local file, value = self:flagFor(reason or "missing")
  if cache and cache.write then pcall(cache.write, cache, file, value) end
end

function Notice:onChoice(index)
  self.picked = index
end

--- Once per follower tick.
function Notice:tick()
  local st, deps = self.state, self.deps
  if st == "done" then
    self.recheck = (self.recheck or 0) + 1
    if self.recheck < Notice.RECHECK then return end
    self.recheck = 0
    local reason = deps.reason and deps.reason()
    if Notice.TEXTS[reason] and not self:seen(reason) then self.state, self.settle = "wait", 0 end
    return
  end
  if st == "wait" then
    if not (deps.free and deps.free()) then
      self.settle = 0
      return
    end
    self.settle = self.settle + 1
    if self.settle < Notice.SETTLE then return end
    -- asked when it would open (it reads the import's state); "wait" = the rebuild has not
    -- answered yet, asked again next tick
    local reason = deps.reason and deps.reason()
    if reason == "wait" then return end
    if not Notice.TEXTS[reason] or self:seen(reason) then
      self.state = "done" -- nothing to tell (imported, the HGSS style ...) or told before
      return
    end
    if EnginePatch.showMessage(Notice.text(reason), { stay = true }) then
      self.state, self.reason = "message", reason
    end
  elseif st == "message" then
    if not EnginePatch.isMessageOpen() then
      -- taken down before it was read (a warp, a cutscene): shown again once the field is free
      self.state, self.settle = "wait", 0
    elseif EnginePatch.messageOnLastPage() then
      self:markSeen(self.reason) -- read to its end: not again
      local labels = { trc("notice", Notice.KEEP), trc("notice", Notice.HGSS) }
      if EnginePatch.showChoice(labels, 0, function(index) self:onChoice(index) end, LAYOUT) then
        self.state, self.picked = "choice", nil
      else
        EnginePatch.closeStayMessage()
        self.state = "done"
      end
    end
  elseif st == "choice" then
    if self.picked ~= nil then
      EnginePatch.closeStayMessage()
      if self.picked == 1 and deps.toHgss then pcall(deps.toHgss) end
      self.state = "done"
    elseif not EnginePatch.choiceActive() then
      EnginePatch.closeStayMessage() -- a battle / warp took the screen
      self.state = "done"
    end
  end
end

return Notice
