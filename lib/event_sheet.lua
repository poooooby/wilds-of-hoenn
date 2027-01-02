-- A Pokemon's overworld frames as plain pixels, for a mod that draws field events itself:
-- mod.exports.eventSheet(dex, role) -> bytes (RGBA), cell width, cell height, columns,
-- family ("pmd": four rows, one a direction; "hgss": eighteen frames, one over another),
-- or nil with no art. role "flight": on the wing, as the Fly Mount is.
--
-- Mystery Dungeon art comes first in flight, and for the rest with that sprite style on.
-- About fifty flyers have no flying sheet of their own (Charizard, Articuno, Rayquaza):
-- in the Mystery Dungeon style they fly on their walk, as on the map.
local V = ...
local Config = V.require("config")

local EventSheet = {}
local IDLE, NONE, FLY, FLYERS = { "idle" }, {}, { "fly" }, { "fly", "walk" }

-- deps (all optional, for the tests): source (lib/sprite_source), atlas (lib/sprite_atlas),
-- rip (lib/pmd_rip), style()
function EventSheet.new(mod, deps)
  deps = deps or {}
  local function source() return deps.source or V.require("sprite_source") end
  local function read(path)
    local rip = deps.rip or V.require("pmd_rip")
    if rip.serves(path) then return rip.imageData(mod, path) end
    return (deps.atlas or V.require("sprite_atlas")).sheetData(mod, path)
  end
  return function(dex, role)
    if type(dex) ~= "number" or dex < 1 or dex > 386 or dex % 1 ~= 0 then return nil end
    local from = source()
    local style = deps.style and deps.style() or Config.spriteStyle(mod)
    local wanted = style == "pmd" and IDLE or NONE
    if role == "flight" then wanted = style == "pmd" and FLYERS or FLY end
    local info = wanted ~= NONE and from.pmdInfo(mod, dex) or nil
    for _, anim in ipairs(wanted) do
      local cell = info and info[anim]
      local path = cell and from.pmdPath(info, anim, dex, false)
      local data = path and read(path)
      if data and data:getWidth() == cell.cw * cell.cols and data:getHeight() == cell.ch * 4 then
        return data:getString(), cell.cw, cell.ch, cell.cols, "pmd"
      end
    end
    local path = from.normalPath(mod, dex)
    local data = path and (deps.atlas or V.require("sprite_atlas")).sheetData(mod, path)
    if data and data:getHeight() == data:getWidth() * 18 then
      return data:getString(), data:getWidth(), data:getWidth(), 1, "hgss"
    end
    return nil
  end
end

return EventSheet
