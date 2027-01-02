-- Run: lua tests/event_sheet_unit_test.lua
-- mod.exports.eventSheet (lib/event_sheet.lua): which sheet each role and sprite style gets.
package.path = "./?.lua;./?/init.lua;" .. package.path

local failures = 0
local function check(cond, msg)
  if cond then print("ok  " .. tostring(msg)) else
    failures = failures + 1
    io.stderr:write("FAIL: " .. tostring(msg) .. "\n")
  end
end

local V = { path = "." }
local modules = {}
function V.require(name)
  if modules[name] == nil then modules[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return modules[name]
end
local EventSheet = V.require("event_sheet")

local function picture(w, h, name)
  return { getWidth = function() return w end, getHeight = function() return h end, getString = function() return name end }
end
-- 18: a flying sheet; 6: none; 25: no PMD art; 200: no art at all
local cell = { cw = 32, ch = 40, cols = 6 }
local index = { [18] = { idle = cell, walk = cell, fly = cell }, [6] = { idle = cell, walk = cell } }
local style, served, broken = "pmd", {}, nil
local sheet = EventSheet.new({}, {
  style = function() return style end,
  source = {
    pmdInfo = function(_, dex) return index[dex] end,
    pmdPath = function(info, anim, dex) return info[anim] and ("pmd/" .. anim .. "/" .. dex) or nil end,
    normalPath = function(_, dex) return dex ~= 200 and ("hgss/" .. dex) or nil end,
  },
  rip = {
    serves = function(path) return path:find("^pmd/fly") ~= nil end,
    imageData = function(_, path) served[#served + 1] = path return picture(192, 160, path) end,
  },
  atlas = { sheetData = function(_, path)
    if path == broken then return nil end
    return path:find("^pmd/") and picture(192, 160, path) or picture(32, 576, path)
  end },
})

local function name(dex, role) return (sheet(dex, role)) end
check(name(18, "flight") == "pmd/fly/18", "flight: the flying sheet")
check(served[1] == "pmd/fly/18", "one made from the player's ROM is read from there")
check(name(6, "flight") == "pmd/walk/6", "no flying sheet: its walk, in the same style")
check(name(6) == "pmd/idle/6", "any other role: standing")
check(name(25, "flight") == "hgss/25" and name(25) == "hgss/25", "no Mystery Dungeon art: HeartGold's")
check(name(200) == nil, "no art: nothing")
local _, w, h, cols, family = sheet(6, "flight")
check(w == 32 and h == 40 and cols == 6 and family == "pmd", "its cells")
_, w, h, cols, family = sheet(25)
check(w == 32 and h == 32 and cols == 1 and family == "hgss", "HeartGold's cells")
broken = "pmd/walk/6"
check(name(6, "flight") == "hgss/6", "a sheet that can't be read: the next one")
broken, style = nil, "pokemmo"
check(name(18, "flight") == "pmd/fly/18", "the other sprite style: still on the wing where there's a sheet")
check(name(6, "flight") == "hgss/6", "and its own art where there's none")
check(name(18) == "hgss/18", "standing: its own art")
for _, odd in ipairs({ 0, -1, 387, 2.5, "6", false }) do check(sheet(odd, "flight") == nil, "not a species: " .. tostring(odd)) end
check(sheet(nil) == nil, "nor nothing")

if failures > 0 then error(failures .. " failures") end
print("event sheet: all ok")
