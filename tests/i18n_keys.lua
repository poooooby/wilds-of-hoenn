-- Every English text this mod translates (lib/i18n.lua), collected from the code itself
-- so the language files can be checked against it (tests/i18n_coverage_unit_test.lua) and
-- dumped for translating (lua tests/i18n_keys.lua). Returns { keys = { [key] = kind },
-- lists = { send = {...}, recall = {...} } }; a key is the English, or "<context>|<English>".
package.path = "./?.lua;./?/init.lua;" .. package.path

local keys, lists = {}, {}
local function add(key, kind) keys[key] = kind or keys[key] or "text" end

-- options.lua: labels ("option"), choice labels ("choice"; not the Language row's), and
-- descriptions (Sprite Style's in two parts, as Config.translateSchema splits it)
local schema = assert(loadfile("options.lua"))()
for _, row in ipairs(schema) do
  add("option|" .. row.label, "option label")
  if row.choices and row.key ~= "language" then
    for _, c in ipairs(row.choices) do add("choice|" .. c[1], "choice label") end
  end
  local d = row.description
  local head, tail = d:match("^(.-)%s+(PMDCollab uses.*)$")
  if head then add(head, "description") add(tail, "description") else add(d, "description") end
end

-- Show Wild Mons' description on the DS games (Config.defineOptions)
add(assert(io.open("lib/config.lua", "rb")):read("*a"):match('DS_ENABLED_TEXT = "(.-)"'), "description")

-- the dialogue tables (every string in them that is a line)
local function bareV() local V = {} V.require = function(n) return assert(loadfile("lib/" .. n .. ".lua"))(V) end return V end -- (lib/tr.lua and what it loads)
local Dialogue = assert(loadfile("lib/follower_dialogue.lua"))(bareV())
local function walk(t)
  for _, v in pairs(t) do
    if type(v) == "string" and v:find("{name}") then add(v, "dialogue")
    elseif type(v) == "table" then walk(v) end
  end
end
for _, t in pairs(Dialogue) do if type(t) == "table" then walk(t) end end

-- a V that loads the real lib files over a stub engine
local stub = setmetatable({}, { __index = function() return function() end end })
local V = { mod = nil }
local loaded = {}
function V.require(name)
  if name == "engine_patch" then return stub end
  if loaded[name] == nil then loaded[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return loaded[name]
end

-- the partner's menu rows ("menu"), the party menu's ("party"), the role lines
local FI = V.require("follower_interaction")
for _, rows in pairs(FI.MENUS) do for _, r in ipairs(rows) do add("menu|" .. r[1], "menu row") end end
add("menu|Evolve", "menu row") add("menu|Learn Move", "menu row")
for _, l in ipairs({ "ROLE", "BACK", "FOLLOW", "FORAGE", "FIGHT" }) do add("party|" .. l, "party row (80 px box)") end
local PartyRoles = V.require("party_roles")
for _, line in pairs(PartyRoles.LINES) do add(line, "message (%s = name)") end
local LevelReady = V.require("level_ready")
add(LevelReady.MOVE_TEXT, "label over the partner") add(LevelReady.EVOLVE_TEXT, "label over the partner")
local WildHerd = V.require("wild_herd")
add(WildHerd.TEXT, "battle message (%s = the leader's name)")
add(WildHerd.CHEER_TEXT, "battle message (%s = the leader's name)")
add(WildHerd.ROSE_TEXT, "battle message (%s = the leader's name)")
add("toggle|ON", "options page value") add("toggle|OFF", "options page value")
local PmdRipHud = V.require("pmd_rip_hud")
add(PmdRipHud.LABEL, "progress bar label")
local PmdNotice = V.require("pmd_notice")
for _, pages in pairs(PmdNotice.TEXTS) do
  for _, page in ipairs(pages) do add(page, "dialogue") end
end
add("notice|" .. PmdNotice.KEEP, "choice label") add("notice|" .. PmdNotice.HGSS, "choice label")

-- literal tr("...") / trc("ctx", "...") calls in EVERY lib/*.lua and main.lua (a new caller
-- needs no list here), either quote, escapes read as Lua reads them
local ESC = { n = "\n", t = "\t", ["\\"] = "\\", ['"'] = '"', ["'"] = "'" }
-- the Lua string literal starting at src[i] (a quote): its text and the index after it
local function literal(src, i)
  local q = src:sub(i, i)
  if q ~= '"' and q ~= "'" then return nil end
  local out, j = {}, i + 1
  while j <= #src do
    local c = src:sub(j, j)
    if c == q then return table.concat(out), j + 1 end
    if c == "\\" then
      local n = src:sub(j + 1, j + 1)
      out[#out + 1] = ESC[n] or n
      j = j + 2
    else
      out[#out + 1] = c
      j = j + 1
    end
  end
  return nil
end
local function luaFiles()
  local files, cmd = { "main.lua" }, nil
  if package.config:sub(1, 1) == "\\" then cmd = 'dir /b "lib\\*.lua"' else cmd = "ls lib" end
  local p = assert(io.popen(cmd))
  for line in p:lines() do
    local name = line:gsub("%s+$", "")
    if name:match("%.lua$") then files[#files + 1] = "lib/" .. name end
  end
  p:close()
  return files
end
local scanned = luaFiles()
assert(#scanned > 40, "i18n_keys: could not list lib/ (" .. #scanned .. " files)")
for _, path in ipairs(scanned) do
  local src = assert(io.open(path, "rb")):read("*a")
  local at = 1
  while true do
    local s, e, name = src:find("[^%w_%.:](trc?)%(%s*", at)
    if not s then break end
    at = e + 1
    local a, after = literal(src, e + 1)
    if a then
      if name == "tr" then
        add(a, "text")
      else
        local b = literal(src, (src:find("[^%s,]", after) or after))
        if b then add(a .. "|" .. b, "text") end
      end
    end
  end
end
add("Lv.%d!", "level-up label")
add("%s Lv.%d!", "Exp. Share holder level-up label")

local RoleHotkey = V.require("role_hotkey")
lists.send, lists.recall = RoleHotkey.SEND, RoleHotkey.RECALL

local out = { keys = keys, lists = lists }

-- run directly: print every key (sorted) for translating
if arg and arg[0] and arg[0]:find("i18n_keys") then
  local sorted = {}
  for k, kind in pairs(keys) do sorted[#sorted + 1] = { k, kind } end
  table.sort(sorted, function(a, b) return a[1] < b[1] end)
  for _, e in ipairs(sorted) do print(("[%s] %q"):format(e[2], e[1])) end
  print(("-- %d keys; lists: send %d, recall %d"):format(#sorted, #lists.send, #lists.recall))
end
return out
