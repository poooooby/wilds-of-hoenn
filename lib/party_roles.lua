-- A ROLE row in the party menu, opening a submenu: Follow / Forage / Fight / Back.
--
-- Pressing A on a party Pokemon opens a small action list (SUMMARY, field
-- moves, SWITCH, ITEM, CANCEL). The engine has no mod hook for that list, so:
--   * EnginePatch wraps PartyMenu.update; right after it runs, `onMenuUpdate`
--     inserts our ROLE row into a freshly built overworld list, registers our
--     rows as field-move rows, and prebuilds their texts (the engine's own text
--     lookup asserts on a label it does not know);
--   * EnginePatch wraps PartyMenu.handleInput; `onInput` sees A / B first: A on
--     ROLE swaps the action list for the role submenu, and Back (A on BACK, or
--     B) swaps the primary list back. Every other press goes to the engine;
--   * EnginePatch wraps FieldMoves.fromMenu; `fromMenu` answers FOLLOW / FORAGE /
--     FIGHT by setting the companion and returning { ok = false, text = ... },
--     which the engine shows inside the menu before returning to the list.
-- Every other row, and every other menu (battle switch, item use ...), is left
-- completely alone.
local V = ...
local EnginePatch = V.require("engine_patch")
-- this mod's translations (lib/tr.lua: English when lib/i18n.lua cannot be loaded)
local T = V.require("tr")
local I18n, tr, trc = T.I18n, T.t, T.tc

local PartyRoles = {}
PartyRoles.__index = PartyRoles

local LINES = {
  recall = "%s returned to you.",
  follow = "%s will follow you.",
  battle = "%s will battle wild Pokemon for you.",
  forage = "%s will forage for items.",
}
PartyRoles.LINES = LINES

-- The rows' own labels carry the arrows, because Ruby / Sapphire / Emerald draw
-- the action list straight from the labels (rs/party_menu_data.lua's
-- drawActions), while FireRed / LeafGreen draw prebuilt texts: with the arrow in
-- the label both show it. The arrows are the font's glyphs (UTF-8), the right one
-- placed by the font's CLEARTO pen code at a fixed pixel in the action box.
local RIGHT = "\226\150\182"
local LEFT = "\226\151\128"
local ARROW_X = 46 -- px from the label's left edge (the box is 80px wide)
-- The rows' labels in the Language option's language (the "party" context: the action
-- box is 80 px wide and ROLE's arrow sits at ARROW_X). The engine knows a row only by its
-- label, so every check here goes through the same set, rebuilt when the language changes.
local labelSet
function PartyRoles.labels()
  local lang = I18n and I18n.language() or "en"
  if labelSet and labelSet.lang == lang then return labelSet end
  local set = {
    lang = lang,
    ROLE = trc("party", "ROLE") .. string.char(0xFC, 0x13, ARROW_X) .. RIGHT,
    BACK = LEFT .. " " .. trc("party", "BACK"),
    follow = trc("party", "FOLLOW"), forage = trc("party", "FORAGE"), battle = trc("party", "FIGHT"),
  }
  set.roleOf = { [set.follow] = "follow", [set.forage] = "forage", [set.battle] = "battle" }
  set.own = { [set.ROLE] = true, [set.BACK] = true, [set.follow] = true, [set.forage] = true, [set.battle] = true }
  set.rows = { set.ROLE, set.follow, set.forage, set.battle, set.BACK }
  labelSet = set
  return set
end
-- the English ones (tests, and the labels when no translation applies)
PartyRoles.ROLE = "ROLE" .. string.char(0xFC, 0x13, ARROW_X) .. RIGHT
PartyRoles.BACK = LEFT .. " BACK"

function PartyRoles.new(companion)
  return setmetatable({ companion = companion, primary = nil, sub = nil }, PartyRoles)
end

local function indexOf(list, label)
  for i, v in ipairs(list) do
    if v == label then return i end
  end
  return nil
end

-- the engine's own text lookup would assert on our labels: build a text for every
-- row (ours show their own, the engine's rows keep the engine's text)
local function setTexts(menu, list)
  local own = PartyRoles.labels().own
  local texts = {}
  for i, act in ipairs(list) do
    if own[act] then
      texts[i] = act
    else
      local ok, text = pcall(menu._cursorOptionText, act)
      texts[i] = ok and text or tostring(act)
    end
  end
  menu._actionTexts = { list = list, texts = texts }
end

--- Run after every PartyMenu.update.
function PartyRoles:onMenuUpdate(menu)
  if not (menu and menu.open and menu.mode == "action") then return end
  local list = menu.ACTIONS
  if type(list) ~= "table" or list == self.primary or list == self.sub then return end
  -- only the overworld list: it has SUMMARY, CANCEL and ITEM (or MAIL when the
  -- Pokemon holds mail); a battle's lists and an egg's never have an ITEM row.
  -- (Ruby / Sapphire / Emerald put the field moves BEFORE SUMMARY, FireRed /
  -- LeafGreen after it, so the position of SUMMARY is not checked.)
  if not indexOf(list, "SUMMARY") or not indexOf(list, "CANCEL") then return end
  if not (indexOf(list, "ITEM") or indexOf(list, "MAIL")) then return end
  if EnginePatch.battleActive() then return end
  local mon = menu._party and menu._party[menu.cursor]
  if type(mon) ~= "table" or mon.isEgg or mon.egg then return end

  local L = PartyRoles.labels()
  local at = indexOf(list, "SWITCH") or indexOf(list, "ITEM") or indexOf(list, "MAIL") or indexOf(list, "CANCEL")
  table.insert(list, at, L.ROLE)
  self.primary, self.sub = list, nil

  menu._fieldMoveNames = menu._fieldMoveNames or {}
  for _, label in ipairs(L.rows) do menu._fieldMoveNames[label] = true end

  -- Ruby / Sapphire / Emerald draw each row through `actionText(action, fields)`
  -- every frame, which asserts that an action is a native one or listed in
  -- `fields.index`. Hand the menu a view of its field-move data that also knows
  -- our rows (everything else passes straight through to the real data).
  local fields = menu._fieldMoveData
  if type(fields) == "table" and type(fields.index) == "table" then
    local index = setmetatable({}, { __index = fields.index })
    for _, label in ipairs(L.rows) do index[label] = true end
    menu._fieldMoveData = setmetatable({ index = index }, { __index = fields })
  end

  setTexts(menu, list)
end

-- Swap the action list for the role submenu / back for the primary list.
function PartyRoles:openSub(menu)
  local L = PartyRoles.labels()
  self.sub = { L.follow, L.forage, L.battle, L.BACK }
  menu.ACTIONS = self.sub
  menu.actionCursor = 1
  setTexts(menu, self.sub)
end

function PartyRoles:closeSub(menu)
  menu.ACTIONS = self.primary
  menu.actionCursor = indexOf(self.primary, PartyRoles.labels().ROLE) or 1
  setTexts(menu, self.primary)
  self.sub = nil
end

--- Run BEFORE PartyMenu.handleInput. Returns true when the press was ours (the
--- engine must not also act on it): A on ROLE opens the submenu; A on BACK or B
--- in the submenu goes back. Everything else -- moving the cursor, A on FOLLOW /
--- FORAGE / FIGHT -- is the engine's own.
function PartyRoles:onInput(menu, input)
  if not (menu and menu.open and menu.mode == "action" and input and input.wasPressed) then return false end
  local list = menu.ACTIONS
  if list ~= self.primary and list ~= self.sub then return false end
  local act = list[menu.actionCursor]
  local L = PartyRoles.labels()
  local a, b = input:wasPressed("a"), input:wasPressed("b")
  if list == self.primary then
    if a and act == L.ROLE then
      self:openSub(menu)
      EnginePatch.playSelect()
      return true
    end
    return false
  end
  if b or (a and act == L.BACK) then
    self:closeSub(menu)
    EnginePatch.playSelect()
    return true
  end
  return false
end

--- FieldMoves.fromMenu's first look: a result table for our rows, else nil.
function PartyRoles:fromMenu(label, ctx)
  local role = PartyRoles.labels().roleOf[label]
  if not role then return nil end
  local mon = ctx and ctx.mon
  if not mon or not self.companion:set(mon, role) then
    return { ok = false, text = tr("Nothing happened.") }
  end
  return { ok = false, text = tr(LINES[role], EnginePatch.displayName(mon)) }
end

--- HeartGold / SoulSilver: the DS party menu takes rows from its own mod hook
--- (ui.party.submenu), each with an `onSelect`; ours go in before CANCEL.
function PartyRoles:dsRows(items, record)
  if type(items) ~= "table" or type(record) ~= "table" or record.egg then return items end
  local labels, out = PartyRoles.labels(), {}
  local function add(role)
    out[#out + 1] = { label = labels[role], onSelect = function(chosen)
      local mon = EnginePatch.partyChosen(chosen)
      local done = self.companion:set(mon, role)
      EnginePatch.partyNotice(done and tr(LINES[role], EnginePatch.displayName(mon)) or tr("Nothing happened."))
    end }
  end
  local added = false
  for _, item in ipairs(items) do
    if item.action == "CANCEL" and not added then
      added = true
      add("follow") add("forage") add("battle")
    end
    out[#out + 1] = item
  end
  if not added then add("follow") add("forage") add("battle") end
  return out
end

return PartyRoles
