-- Which sprite a Pokemon's SPECIES SLOT draws: the plain national dex number
-- for a base species, "%03d-<form>" for an alternate form.
--
-- National Dex Gen 3 registers every alternate form (Wormadam-Sandy, Rotom-Heat,
-- Galarian Darumaka, Flabebe's colours ...) as a species of its own in the
-- engine, and the engine reports a form's BASE dex number for it
-- (EnginePatch.nationalFor), so the number alone cannot tell a form from its
-- base. The mod's exports (apiVersion >= 2) can: idOfSlot(slot) gives the
-- species id registered at that slot and listForms() the forms, each carrying
-- `baseSpecies` (nil on a base species) and `form` (its name, lower-cased here
-- into the art key: "WORMADAM_SANDY" is form "SANDY" of dex 413 -> "413-sandy").
-- A form is recognised by `baseSpecies`, never by comparing dex numbers (a form
-- and its base collide on purpose).
--
-- Soft integration: the mod absent, inactive, older than apiVersion 2 or
-- erroring -> the plain dex number, exactly as before.
local V = ...
local EnginePatch = V.require("engine_patch")

local FormSource = {}

local cache = {} -- [mod] = { byId = { [id] = form row } } | { absent = clock at the look }

-- An "absent" answer is looked for again after RECHECK seconds: a first ask before National
-- Dex Gen 3 published its exports (or with it switched on later) must not leave every form
-- on its base art for the whole session.
FormSource.RECHECK = 5
local function clock()
  if love and love.timer and love.timer.getTime then return love.timer.getTime() end
  return os.clock()
end

local function formsFor(mod)
  local hit = cache[mod]
  if hit ~= nil then
    if not hit.absent then return hit end
    if clock() - hit.absent < FormSource.RECHECK then return nil end
  end
  local state = false
  if mod and type(mod.find) == "function" then
    local ok, other = pcall(mod.find, mod, "national_dex_gen3")
    local api = ok and other and other.exports
    if type(api) == "table" and (tonumber(api.apiVersion) or 0) >= 2
        and type(api.idOfSlot) == "function" and type(api.listForms) == "function" then
      local okList, list = pcall(api.listForms)
      if okList and type(list) == "table" then
        local byId = {}
        for _, row in ipairs(list) do
          if type(row) == "table" and row.id and row.baseSpecies ~= nil and row.form ~= nil then
            byId[row.id] = row
          end
        end
        state = { api = api, byId = byId }
      end
    end
  end
  cache[mod] = state or { absent = clock() }
  return state or nil
end

--- "%03d-<form>" for a form's base dex + name; the name keeps its underscores
--- ("POM_POM" -> "741-pom_pom").
function FormSource.keyOf(baseDex, form)
  return string.format("%03d-%s", baseDex, tostring(form):lower())
end

-- The DS games keep their own forms as a NUMBER beside the species (`form` of a party record
-- or an encounter; 0 or nil = the first), not as a slot: [national dex] = names from 1 up, as
-- tools/form_art_map.py spells them. The numbers are the cartridges' (HeartGold's checked
-- against its own partner sprites, lib/hg_sheets.lua).
local letters = {}
for i = 1, 25 do letters[i] = string.char(97 + i) end
letters[26], letters[27] = "exclamation", "question"
local TYPES = { "fighting", "flying", "poison", "ground", "rock", "bug", "ghost", "steel",
                "fire", "water", "grass", "electric", "psychic", "ice", "dragon", "dark" }
local PLATES = {} -- (Gen 4 counts its ??? type, 9; Gen 5 does not)
for i, name in ipairs(TYPES) do PLATES[i <= 8 and i or i + 1] = name end
local SEASONS = { "summer", "autumn", "winter" }
local NATIVE = {
  [172] = { "spiky_eared" },
  [201] = letters,
  [386] = { "attack", "defense", "speed" },
  [412] = { "sandy", "trash" }, [413] = { "sandy", "trash" },
  [422] = { "east" }, [423] = { "east" },
  [479] = { "heat", "wash", "frost", "fan", "mow" },
  [487] = { "origin" },
  [492] = { "sky" },
  [550] = { "blue_striped" },
  [585] = SEASONS, [586] = SEASONS,
  [649] = { "douse", "shock", "burn", "chill" },
}
local function namesOf(dex)
  if dex == 493 then return EnginePatch.isBw and TYPES or PLATES end
  return NATIVE[dex]
end

--- The name of a DS game's form number, or nil (the first form, or none we know).
function FormSource.nativeForm(dex, form)
  form = tonumber(form)
  if not form or form < 1 then return nil end
  -- numbers of older Black / White saves (the engine's Data.formIndex)
  if (dex == 585 or dex == 586) and (form == 4 or form == 6) or dex == 550 and form == 2 then form = form / 2 end
  local names = namesOf(dex)
  return names and names[form] or nil
end

-- Gen 3 keeps no form number: an Unown's letter comes from its personality
-- (GetUnownLetterByPersonality, src/core/game3/pokemon.lua unownLetter), and a player's own
-- Deoxys has the form of the game it is in. A wild Deoxys battles in its Normal picture
-- (HandleLoadSpecialPokePic_DontHandleDeoxys), so it walks the map as that.
local DEOXYS = { firered = 1, leafgreen = 2, emerald = 3 }

--- An Unown's letter (0 = A ... 25 = Z, 26 = !, 27 = ?) by its Gen 3 personality. Pure.
function FormSource.unownLetter(personality)
  local p = (tonumber(personality) or 0) % 4294967296
  local function bits(shift) return math.floor(p / 2 ^ shift) % 4 end
  return (bits(24) * 64 + bits(16) * 16 + bits(8) * 4 + bits(0)) % 28
end

--- The form number of a party Pokemon: its own on the DS games, else what Gen 3 makes of it.
function FormSource.formOf(mon)
  if type(mon) ~= "table" then return nil end
  if EnginePatch.isDs then return tonumber(mon.form) end
  local dex = EnginePatch.nationalFor and EnginePatch.nationalFor(tonumber(mon.species or mon.speciesId))
  if dex == 201 then return FormSource.unownLetter(mon.personality) end
  if dex == 386 then return EnginePatch.gameId and DEOXYS[EnginePatch.gameId()] or nil end
  return nil
end

--- The number of a form's name, or nil.
function FormSource.numberOf(dex, name)
  for n, s in pairs(namesOf(dex) or {}) do
    if s == name then return n end
  end
  return nil
end

--- The art key for an engine species id (slot): a form key when the slot is a
--- registered alternate form, else the national dex number. nil when the engine
--- has no dex number for the slot (egg placeholder ...). `form`: its form number (formOf;
--- a slot that is a form itself comes first: the number means nothing for it);
--- `personality`: HeartGold / SoulSilver draw the women of a few species apart ("025-female").
function FormSource.artKeyFor(mod, slot, form, personality)
  local dex = EnginePatch.nationalFor(slot)
  if not dex then return nil end
  local state = formsFor(mod)
  if state then
    local okId, id = pcall(state.api.idOfSlot, slot)
    local row = okId and id and state.byId[id] or nil
    if row then return FormSource.keyOf(tonumber(row.baseDex or row.dex) or dex, row.form) end
  end
  if not EnginePatch.isDs and dex == 201 and personality then form = FormSource.unownLetter(personality) end
  local name = FormSource.nativeForm(dex, form)
  if name then return FormSource.keyOf(dex, name) end
  if EnginePatch.isHg and personality and V.require("hg_sheets").WOMEN[dex]
      and EnginePatch.genderOf(slot, personality) == "F" then
    return FormSource.keyOf(dex, "female")
  end
  return dex
end

function FormSource._reset() cache = {} end

return FormSource
