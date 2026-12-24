-- Run: lua tests/options_page_unit_test.lua
-- lib/options_page.lua: the VIVID WORLDS entry on the game's OPTIONS page and its rows.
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

local sets = {}
local fakeEngine = {
  currentGame = function() return nil end,
  setModOption = function(game, modId, key, value) sets[#sets + 1] = { game, modId, key, value } return true end,
}
local V = {}
V.require = function(name)
  if name == "tr" then return assert(loadfile("lib/tr.lua"))(V) end -- (English: no i18n here)
  assert(name == "engine_patch")
  return fakeEngine
end
local OptionsPage = assert(loadfile("lib/options_page.lua"))(V)

local stored = {}
local mod = { id = "wilds_of_hoenn", options = { get = function(_, k) return stored[k] end } }
local schema = {
  { key = "enabled", type = "toggle", label = "Show Wild Mons", default = true },
  { key = "spawn_amount", type = "choice", label = "Spawn Amount", default = "normal",
    choices = { { "LOW", "low" }, { "NORMAL", "normal" }, { "HIGH", "high" } } },
  { key = "odd", type = "slider", label = "Odd" },
}
local game = { mods = { optionSchemas = { wilds_of_hoenn = schema } } }
local ctx = { game = game }

-- the entry opens a page of the schema's rows
local opened
local entry = OptionsPage.entry(mod, function(title, rows) opened = { title, rows } end)
eq(entry.label, "VIVID WORLDS", "one entry on the top page")
eq(entry.value(), "", "...with no value of its own")
entry.activate(ctx)
eq(opened[1], "VIVID WORLDS", "activating it opens the page")
local rows = opened[2]
eq(#rows, 2, "toggle + choice rows; a kind the page cannot show is left out")
eq(rows[1].label, "SHOW WILD MONS", "labels upper-cased, in the schema's order")

-- toggle: default shown, a step stores the flip through the Mod Manager's setter
eq(rows[1].value(), "ON", "a toggle at its default")
rows[1].step(ctx)
eq(sets[1][1], game, "set on the running game")
eq(sets[1][2], "wilds_of_hoenn", "...for this mod")
eq(sets[1][3], "enabled", "...the row's key")
eq(sets[1][4], false, "...flipped")
stored.enabled = false
eq(rows[1].value(), "OFF", "shows the stored value")

-- choice: cycles both ways, wrapping
eq(rows[2].value(), "NORMAL", "a choice at its default")
rows[2].step(ctx, 1)
eq(sets[2][4], "high", "right: the next choice")
stored.spawn_amount = "high"
rows[2].step(ctx, 1)
eq(sets[3][4], "low", "past the end: wraps to the first")
stored.spawn_amount = "low"
rows[2].step(ctx, -1)
eq(sets[4][4], "high", "left from the first: wraps to the last")
stored.spawn_amount = "gone"
eq(rows[2].value(), "NORMAL", "an unknown stored value shows the default")

-- a toggle saved from when it was a choice (Flying Mons Full / Ambient / Off)
stored.enabled = "ambient"
eq(rows[1].value(), "ON", "a word left from a choice shows ON")
rows[1].step(ctx)
eq(sets[5][4], false, "...a step turns it OFF")
stored.enabled = "off"
eq(rows[1].value(), "OFF", "...its old Off shows OFF")

-- visible_if, read as the Mod Manager reads it (when the page opens)
do
  local s2 = {
    { key = "sprite_style", type = "choice", label = "Sprite Style", default = "pmd",
      choices = { { "HGSS", "pokemmo" }, { "PMD", "pmd" } } },
    { key = "pmd_reextract", type = "toggle", label = "Re-Extract PMD", default = false,
      visible_if = { key = "sprite_style", equals = "pmd" } },
    { key = "other", type = "toggle", label = "Other", default = false,
      visible_if = { key = "sprite_style", not_equals = "pmd" } },
    { key = "broken", type = "toggle", label = "Broken", default = false, visible_if = "pmd" },
  }
  local g2 = { mods = { optionSchemas = { wilds_of_hoenn = s2 } } }
  local saved = stored.sprite_style
  stored.sprite_style = nil
  local r = OptionsPage.rows(mod, g2)
  eq(#r, 2, "visible_if: the default PMD style shows Re-Extract, hides the not_equals row and a malformed one")
  eq(r[2].label, "RE-EXTRACT PMD", "visible_if: the Re-Extract row")
  stored.sprite_style = "pokemmo"
  r = OptionsPage.rows(mod, g2)
  eq(#r, 2, "visible_if: HGSS hides Re-Extract, shows the other")
  eq(r[2].label, "OTHER", "visible_if: the not_equals row")
  stored.sprite_style = saved
end

-- the open page follows a change at once: Show Wild Mons off hides the rows it switches off
do
  local s3 = {
    { key = "enabled", type = "toggle", label = "Show Wild Mons", default = true },
    { key = "flyers", type = "toggle", label = "Flying Mons", default = true,
      visible_if = { key = "enabled", equals = true } },
    { key = "show_follower", type = "toggle", label = "Follower", default = true },
  }
  local g3 = { mods = { optionSchemas = { wilds_of_hoenn = s3 } } }
  local saved = stored.enabled
  stored.enabled = nil
  local r = OptionsPage.rows(mod, g3, function(_, key, value) stored[key] = value return true end)
  eq(#r, 3, "Show Wild Mons on: its dependent row shows")
  r[1].step({ game = g3 })
  eq(#r, 2, "...turned off: the same list drops it at once")
  eq(r[2].label, "FOLLOWER", "...the rows after it move up")
  r[1].step({ game = g3 })
  eq(#r, 3, "...on again: it is back")
  eq(r[2].label, "FLYING MONS", "...in its place")
  local n = #r
  r[3].step({ game = g3 })
  eq(#r, n, "a row nothing depends on changes nothing else")
  stored.enabled = saved
end

-- no schema (no game): an empty page, no error
eq(#OptionsPage.rows(mod, nil), 0, "no game: no rows")

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("options_page_unit_test: all passed")
