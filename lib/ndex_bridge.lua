-- WoobleDex (mod id national_dex_gen3): what a wild Pokemon is before its battle.
--
-- WoobleDex decides two things as a wild battle starts, which a Pokemon that already walks the
-- map must know earlier, or the battle shows another one than the map did:
--   lookOf(species, personality) -> species   the look it is born with (Vivillon's pattern ...),
--                                             a species number of its own; the same number back
--                                             where nothing changes
--   shinyTries() -> number                    Gen 3 only: the Shiny Charm's extra tries at a shiny
--                                             (0 without the charm). Made here, the battle gets
--                                             `shinyRolled` on its encounter and rolls none itself.
--                                             (On the DS games the charm is in the engine's own
--                                             identity roll, which the map's Pokemon already use.)
-- Both are looked for each time: absent mod, older version (1.27.7 has neither) or an error ->
-- the species as it is / no tries, as before.
local V = ...
local EnginePatch = V.require("engine_patch")

local NdexBridge = {}

local function exports(mod)
  if not (mod and type(mod.find) == "function") then return nil end
  local ok, other = pcall(mod.find, mod, "national_dex_gen3")
  local api = ok and other and other.exports
  return type(api) == "table" and api or nil
end

-- Black / White keep the nature apart from the personality, and Toxtricity's look goes by its
-- nature: only the engine's own roll (which has the look already) can tell.
local BY_NATURE = 849

--- The species number `species` with this personality has in battle.
function NdexBridge.lookOf(mod, species, personality)
  local api = species and personality and exports(mod)
  if not (api and type(api.lookOf) == "function") then return species end
  if EnginePatch.isBw and EnginePatch.nationalFor(species) == BY_NATURE then return species end
  local ok, look = pcall(api.lookOf, species, personality)
  look = ok and tonumber(look) or nil
  return look and EnginePatch.nationalFor(look) and look or species
end

--- The Shiny Charm's extra tries for one wild Pokemon, or nil when they are not ours to make.
function NdexBridge.shinyTries(mod)
  if EnginePatch.isDs then return nil end
  local api = exports(mod)
  if not (api and type(api.shinyTries) == "function") then return nil end
  local ok, n = pcall(api.shinyTries)
  return ok and tonumber(n) or nil
end

return NdexBridge
