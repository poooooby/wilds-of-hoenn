-- HeartGold / SoulSilver: the game's own partner sprites as this mod's HGSS land sheets.
--
-- The cartridge draws every species up to #493 behind the player, with its forms, the women
-- of twelve species and shiny colours, so in those two games the HGSS / PokeMMO style shows
-- that art, read from the player's own cartridge; ours fills in the rest (newer species,
-- swimming art). It is served under the path of the sheet it stands in for
-- (true_size18/hgss/<key>-<normal|shiny>.png), so everything that goes by the path -- sizes,
-- feet, signature effects -- works as with ours: it is the same art at the same size.
--
-- The engine (src/core/game4/Actors.lua) hands out single pictures, two poses a direction;
-- `compose` stacks them in the 18-frame layout of tools/generate_true_size_18frame.py. That
-- bake reads the two poses as stand / walk A / run B = the first, walk B / run A = the second.
-- `right` is `left` mirrored, as everywhere.
local V = ...
local EnginePatch = V.require("engine_patch")

local HgSheets = {}

HgSheets.LAST = 493
HgSheets.RECENT = 4 -- sheets whose pixels are kept (a new sheet is asked for several times)

-- the species whose women the cartridge draws apart (game4/Forms.lua `women`)
HgSheets.WOMEN = {}
for _, dex in ipairs({ 3, 25, 154, 202, 208, 214, 415, 443, 444, 445, 449, 450 }) do HgSheets.WOMEN[dex] = true end

-- { direction, pose } of each of the 18 frames
local LAYOUT = {
  { "down", 0 }, { "up", 0 }, { "left", 0 },
  { "down", 0 }, { "down", 1 }, { "up", 0 }, { "up", 1 }, { "left", 0 }, { "left", 1 },
  { "down", 1 }, { "down", 1 }, { "down", 0 },
  { "up", 1 }, { "up", 1 }, { "up", 0 },
  { "left", 1 }, { "left", 1 }, { "left", 0 },
}
HgSheets.LAYOUT = LAYOUT

local parsed = {} -- [path] = { dex, form name | nil, shiny } | false
local function parse(path)
  local hit = parsed[path]
  if hit == nil then
    hit = false
    local key, variant = tostring(path):match("/true_size18/hgss/(.-)%-(%a+)%.png$")
    local dex, form = (key or ""):match("^(%d+)%-?(.*)$")
    dex = tonumber(dex)
    if dex and dex >= 1 and dex <= HgSheets.LAST and (variant == "normal" or variant == "shiny") then
      hit = { dex = dex, form = form ~= "" and form or nil, shiny = variant == "shiny" }
    end
    parsed[path] = hit
  end
  return hit or nil
end

--- The form number (and gender, 1 = a woman) the cartridge keeps `form` under, or nil: it
--- has no such picture. Pure.
function HgSheets.number(dex, form)
  if not form then return 0, 0 end
  if form == "female" then
    if HgSheets.WOMEN[dex] then return 0, 1 end
    return nil
  end
  local FormSource = V.require("form_source")
  local n = FormSource.numberOf(dex, form)
  if n then return n, 0 end
  return nil
end

--- Does the cartridge draw the sheet at `path`?
function HgSheets.serves(path)
  if not EnginePatch.isHg then return false end
  local p = parse(path)
  if not p then return false end
  if p.served == nil then
    local n, gender = HgSheets.number(p.dex, p.form)
    p.number, p.gender, p.served = n, gender, n ~= nil
  end
  return p.served
end

--- The pixels of 18 pictures (each `w` x `h`, RGBA strings from `frame(direction, pose)`)
--- stacked top to bottom: pixels, w, 18 h. nil when one is missing or of another size. Pure.
function HgSheets.compose(frame)
  local parts, w, h = {}, nil, nil
  for i, at in ipairs(LAYOUT) do
    local pose = frame(at[1], at[2])
    if not (pose and pose.rgba) then return nil end
    w, h = w or pose.width, h or pose.height
    if pose.width ~= w or pose.height ~= h then return nil end
    parts[i] = pose.rgba
  end
  return table.concat(parts), w, h * #LAYOUT
end

local recent, order = {}, {}

--- The sheet's pixels (love ImageData, shared: read only) or nil.
function HgSheets.imageData(path)
  if not HgSheets.serves(path) then return nil end
  if recent[path] then return recent[path] end
  local p = parse(path)
  local ok, data = pcall(function()
    local pixels, w, h = HgSheets.compose(function(dir, pose)
      return EnginePatch.partnerPicture(p.dex, p.number, p.gender, dir, pose, p.shiny)
    end)
    return pixels and love.image.newImageData(w, h, "rgba8", pixels) or nil
  end)
  if not (ok and data) then
    p.served = false -- (ours is drawn instead)
    return nil
  end
  recent[path], order[#order + 1] = data, path
  if #order > HgSheets.RECENT then recent[table.remove(order, 1)] = nil end
  return data
end

--- A woman's sheet the cartridge could not give (nobody else has it): her species' own, or
--- nil. Asked after the picture failed.
function HgSheets.standIn(path)
  if HgSheets.serves(path) then return nil end
  local base, n = tostring(path):gsub("%-female%-(%a+%.png)$", "-%1")
  return n > 0 and base or nil
end

--- The sheet as an Image, or nil.
function HgSheets.image(path)
  local data = HgSheets.imageData(path)
  if not data then return nil end
  local ok, image = pcall(love.graphics.newImage, data)
  return ok and image or nil
end

function HgSheets._reset() parsed, recent, order = {}, {}, {} end

return HgSheets
