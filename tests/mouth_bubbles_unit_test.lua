-- Run: lua tests/mouth_bubbles_unit_test.lua
-- lib/mouth_bubbles.lua + lib/underwater_faces.lua: who blows bubbles while it swims, when
-- they rise and pop, where they are drawn, and the lines it says there, or a Water type at
-- home there (lib/follower_dialogue.lua).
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

local warned = {}
local mod = { log = { warn = function(_, text) warned[#warned + 1] = text end } }
-- the game's types: species 7 is a Water type, 128 in its form 3
local typesAsked = 0
local engine = { isWaterType = function(species, form)
  typesAsked = typesAsked + 1
  return species == 7 or (species == 128 and form == 3)
end }
local loaded = { signature_fx = { clock = 0 }, engine_patch = engine }
local V = { mod = mod }
function V.require(name)
  if loaded[name] == nil then loaded[name] = assert(loadfile("lib/" .. name .. ".lua"))(V) end
  return loaded[name]
end
local Config = V.require("config")
local Faces = V.require("underwater_faces")
local MouthBubbles = V.require("mouth_bubbles")
local Clock = loaded.signature_fx
local cfg = Config.MOUTH_BUBBLES

-- ------- the list
local function hgss(set, key) return "assets/wilds_generated/true_size18/" .. set .. "/" .. key .. "-normal.png" end
local function pmd(anim, key) return "assets/pmd/" .. anim .. "/" .. key .. "-shiny.png" end
do
  local bad = {}
  for style, list in pairs(Faces) do
    for key, row in pairs(list) do
      local form = type(key) == "string" and key:match("^%d%d%d%d?%-[%w_%-]+$")
      local dex = type(key) == "number" and key >= 1 and key <= 1025 and key % 1 == 0
      local good = (form or dex) and (row[1] or row[2] or row[3] or row[4]) and true or false
      for i = 1, 4 do
        local v = row[i]
        if v ~= nil and v ~= false and not (type(v) == "number" and v >= 1 and v <= 40) then good = false end
      end
      if row[1] == nil or row[2] == nil or (row[3] == nil) ~= (row[4] == nil) then good = false end
      if style == "hgss" and row[3] ~= nil then good = false end
      if not good then bad[#bad + 1] = style .. " " .. tostring(key) end
    end
  end
  eq(table.concat(bad, ", "), "", "the list: every row is a dex number or form with its reaches in px")
end
check(MouthBubbles.rowFor(hgss("swimming", "001")) ~= nil, "HGSS: Bulbasaur's nose and mouth are under")
check(MouthBubbles.rowFor(pmd("idle", "001")) ~= nil, "PMD: Bulbasaur's as well")
check(MouthBubbles.rowFor(hgss("swimming", "026")) == nil and MouthBubbles.rowFor(pmd("idle", "026")) == nil,
  "Raichu's are not, in either style")
eq(MouthBubbles.rowFor(hgss("hgss", "001")), nil, "HGSS: the land sheet shows all of it: no bubbles")
eq(MouthBubbles.rowFor(hgss("levitates", "001")), nil, "...nor the levitating one")
check(MouthBubbles.rowFor(hgss("swimming", "118")) == nil and MouthBubbles.rowFor(pmd("idle", "118")) == nil,
  "a fish is at home there: Goldeen is not on the list")
check(MouthBubbles.rowFor(pmd("walk", "019-alola")) == Faces.pmd["019-alola"], "a form with a row of its own")
check(Faces.pmd[19] ~= nil and MouthBubbles.rowFor(pmd("idle", "019-totem")) == nil, "a form without one is not its base species")
eq(MouthBubbles.rowFor(nil), nil, "no sheet: no row")
eq(MouthBubbles.rowFor("assets/pmd/portraits/001/Happy.png"), nil, "a portrait: no row")

-- who has its mouth above the water, by view (south = from the front; none named: all round)
local ABOVE = {
  hgss = "7, 8, 25, 26, 133, 172, 173, 188 south, 245 side, 262 side, 265, 274 south, 281, 285, 288, 302 south,"
    .. "324 side, 311, 312, 315, 405 side, 408, 417, 427, 432, 440, 484, 494, 507 side, 508 side, 547, 572, 573,"
    .. "610 side, 644, 653, 667 side, 672 side, 744 side, 745 side, 757 side, 766 side, 819, 857, 862 side,"
    .. "927 side, 958",
  pmd = "20, 020-alola, 76, 165, 214, 231 side, 237 south, 261 side, 262 side, 287 side, 288, 309 side, 310 side,"
    .. "322 side, 352 side, 357, 424 south, 509, 570, 571-hisui, 653 side, 664, 667 side, 672 side, 696 side, 704,"
    .. "705 side, 734 side, 745 side, 745-dusk side, 832, 835, 844 side, 848, 850 side, 878, 879, 901 side, 926,"
    .. "957, 959, 984, 987, 1020 side",
}
for style, text in pairs(ABOVE) do
  local wrong, n = {}, 0
  for entry in text:gmatch("[^,]+") do
    local key, view = entry:match("^%s*([%w%-]+)%s*(%a*)")
    n = n + 1
    local art = key:find("-", 1, true) and key or ("%03d"):format(tonumber(key))
    local row = MouthBubbles.rowFor(style == "hgss" and hgss("swimming", art) or pmd("idle", art))
    local function under(v) return row ~= nil and (MouthBubbles.reach(row, v, false) or MouthBubbles.reach(row, v, true)) ~= nil end
    local front, side = under("front"), under("side")
    local good
    if view == "side" then good = front and not side and not MouthBubbles.talks(row, "side")
    elseif view == "south" then good = side and not front and not MouthBubbles.talks(row, "front")
    else good = row == nil end
    if not good then wrong[#wrong + 1] = key .. " " .. view end
  end
  check(n == (style == "hgss" and 47 or 44), style .. ": " .. n .. " of them")
  eq(table.concat(wrong, ", "), "", style .. ": no bubbles and no blub where the mouth is above the water, the other view as it was")
end
check(MouthBubbles.rowFor(pmd("idle", "570-hisui")) ~= nil, "Hisuian Zorua's is under (the other Zorua's is not)")

local still, moving = { 8, false }, { false, false, 6, 8 }
eq(MouthBubbles.reach(still, "front", false), 8, "seen from the front: its first number")
eq(MouthBubbles.reach(still, "back", true), 8, "...from behind and swimming along the same")
eq(MouthBubbles.reach(still, "side", false), nil, "its mouth shows from the side: none there")
eq(MouthBubbles.reach(moving, "side", false), nil, "under only while swimming along: none while it floats")
eq(MouthBubbles.reach(moving, "side", true), 8, "...but then")
check(MouthBubbles.talks(still, "front") and MouthBubbles.talks(still, "back"), "its mouth under, seen from there: it talks in bubbles")
check(not MouthBubbles.talks(still, "side"), "...but not seen from the side, where its mouth shows")
check(not MouthBubbles.talks(moving, "front") and not MouthBubbles.talks(moving, "side"), "under only while swimming along: no")
check(not MouthBubbles.talks(nil, "front"), "not on the list: no")
for _, v in ipairs({ { "down", 0, "front" }, { "up", 2, "back" }, { "left", 3, "side" }, { "right", 1, "side" } }) do
  eq(MouthBubbles.viewOf({ _drawnFacing = v[1] }), v[3], "HGSS facing " .. v[1] .. ": the " .. v[3])
  eq(MouthBubbles.viewOf({ _drawnRow = v[2] }), v[3], "PMD row " .. v[2] .. ": the " .. v[3])
end

-- ------- Water types
do
  local r = { species = 7 }
  eq(MouthBubbles.isWaterType(r), true, "the game says it is a Water type")
  local before = typesAsked
  for _ = 1, 50 do MouthBubbles.isWaterType(r) end
  eq(typesAsked, before, "...asked once a renderer")
  eq(MouthBubbles.isWaterType({ species = 128 }), false, "not a Water type")
  eq(MouthBubbles.isWaterType({ species = 128, form = 3 }), true, "...but a form of it")
  eq(MouthBubbles.isWaterType({}), false, "nobody in particular: no")
  -- at home there without being one: by the sheet it is drawn from
  for _, key in ipairs({ "079-galar", "298", "974", "975", "980" }) do
    check(MouthBubbles.isAtHome({ species = 1 }, "assets/pmd/idle/" .. key .. "-normal.png"), "PMD " .. key .. " loves the water")
  end
  check(MouthBubbles.isAtHome({ species = 1, _drawnPath = "assets/wilds_generated/true_size18/swimming/298-normal.png" }), "HGSS Azurill too")
  check(MouthBubbles.isAtHome({ species = 7 }, "assets/pmd/idle/007-normal.png"), "and any Water type")
  check(not MouthBubbles.isAtHome({ species = 1 }, "assets/pmd/idle/001-normal.png"), "but not Bulbasaur")
  check(not MouthBubbles.isAtHome({ species = 1 }), "nor one that isn't drawn yet")
end

-- ------- the timing
do
  local ticks = 60 * 60 * 10 -- ten minutes
  local total, most, back, blown, unfinished = 0, 0, 0, {}, 0
  local last, starts = {}, {}
  for t = 0, ticks do
    local now = 0
    for slot = 1, #cfg.every do
      local p, frame, side, own = MouthBubbles.at(t, slot, 3)
      if p then
        now = now + 1
        if not (p >= 0 and p <= 1 and side >= -1 and side <= 1 and own >= 0 and own <= 1 and MouthBubbles.SHAPES[frame]) then
          back = back + 1
        end
        if last[slot] and p < last[slot][1] then back = back + 1 end
        if not last[slot] then
          blown[slot] = (blown[slot] or 0) + 1
          starts[#starts + 1] = t
        end
        last[slot] = last[slot] or {}
        last[slot][1], last[slot][2] = p, frame
      elseif last[slot] then
        if last[slot][2] ~= MouthBubbles.POP + 1 then unfinished = unfinished + 1 end
        last[slot] = nil
      end
    end
    total, most = total + now, math.max(most, now)
  end
  local mean = total / ticks
  check(mean > 0.4 and mean < 1.5, ("calm: about one bubble at a time (%.2f)"):format(mean))
  check(most <= #cfg.every, "never more than its slots (" .. most .. ")")
  eq(back, 0, "a bubble only ever rises")
  eq(unfinished, 0, "...and always pops at the end")
  check(blown[1] > blown[2] and blown[2] > blown[3] and blown[3] > 100, "each slot on a beat of its own")
  local gaps, kinds = {}, 0
  for i = 2, #starts do
    local gap = starts[i] - starts[i - 1]
    if not gaps[gap] then gaps[gap], kinds = true, kinds + 1 end
  end
  check(kinds > 60, "irregular: " .. kinds .. " different gaps between two bubbles")
  eq(MouthBubbles.at(10, #cfg.every + 1, 3), nil, "no such slot: nothing")
  local same, other = true, false
  for t = 0, 600 do
    if MouthBubbles.at(t, 1, 3) ~= MouthBubbles.at(t, 1, 3) then same = false end
    if MouthBubbles.at(t, 1, 3) ~= MouthBubbles.at(t, 1, 4) then other = true end
  end
  check(same and other, "the same swimmer the same, two swimmers not in step")
end

-- ------- the drawing
local draws, colours = 0, 0
local lastX, lastY, lastS, lastA = {}, {}, {}, 1
local quad = { getViewport = function() return 0, 0, 36, 21 end }
love = {
  image = { newImageData = function() return { setPixel = function() end } end },
  graphics = {
    newImage = function() return { setFilter = function() end } end,
    newQuad = function() return quad end,
    setColor = function(_, _, _, a) colours, lastA = colours + 1, a end,
    draw = function(_, _, x, y, _, s)
      draws = draws + 1
      lastX[draws], lastY[draws], lastS[draws] = x + 3.5 * s, y + 3.5 * s, s
    end,
  },
}
local sheet = {}
local LINE, MID = 119, 118 -- where the middle of the water line shows on screen
-- every bubble of `n` ticks: how many, and the box of their middles about that spot
local function film(view, lead, sx, n, path, scale, species, form)
  local r = { mod = mod, _bubbleSeed = 5, species = species or 1, form = form }
  local k = scale or 1
  draws = 0
  for t = 1, n do
    Clock.clock = t
    MouthBubbles.draw(r, path or hgss("swimming", "001"), view, lead, false, sheet, quad,
      MID - 18 * sx * k, LINE - 19 * k, sx * k, k, 18, 19, 1)
  end
  local x0, x1, y0, y1 = 1e9, -1e9, 1e9, -1e9
  for i = 1, draws do
    x0, x1 = math.min(x0, lastX[i] - MID), math.max(x1, lastX[i] - MID)
    y0, y1 = math.min(y0, lastY[i] - LINE), math.max(y1, lastY[i] - LINE)
  end
  return draws, x0, x1, y0, y1
end
do
  local n, x0, x1, y0, y1 = film("front", -1, 1, 6000)
  check(n > 1000, "from the front: bubbles (" .. n .. " draws)")
  check(x0 < -2 and x1 > 2 and x0 >= -6 and x1 <= 6, ("...in front of its face, left and right of the middle (%g..%g)"):format(x0, x1))
  check(y1 <= cfg.below + 1 and y1 > 1, "...from just under the water line (" .. y1 .. ")")
  check(y0 >= -cfg.above - 1 and y0 < 0, "...to just above it (" .. y0 .. ")")
  eq(lastA, 1, "...the colour given back")
  local reach = Faces.hgss[1][2]
  local _, lx0, lx1 = film("side", -1, 1, 6000)
  check(lx1 < -reach and lx0 >= -reach - cfg.gap - cfg.spread - 2, ("facing left: in front of its face (%g..%g)"):format(lx0, lx1))
  local _, rx0, rx1 = film("side", -1, -1, 6000)
  check(rx0 > reach and rx1 <= reach + cfg.gap + cfg.spread + 2, ("the mirrored sheet, facing right: on the other side (%g..%g)"):format(rx0, rx1))
  local _, ux0, ux1 = film("back", -1, 1, 6000)
  check(ux0 < -8 and ux1 > 8, "from behind: beside its head, on both sides")
  check(ux0 >= -Faces.hgss[1][1] - cfg.gap - cfg.spread - 2, "...close to it")
  eq((film("front", -1, 1, 600, hgss("hgss", "001"))), 0, "on land: none")
  eq((film("front", -1, 1, 600, nil, nil, 7)), 0, "a Water type: none, listed or not")
  eq((film("front", -1, 1, 600, pmd("idle", "128-paldea_aqua_breed"), nil, 128, 3)), 0, "...by its form")
  check((film("front", -1, 1, 600, pmd("idle", "128"), nil, 128)) > 0, "...which the others of its kind are not")
  eq((film("side", -1, 1, 600, hgss("swimming", "262"))), 0, "one view above the water: none there")
  check((film("front", -1, 1, 600, hgss("swimming", "262"))) > 0, "...but in the other")
  local before = typesAsked
  film("front", -1, 1, 600, hgss("swimming", "026"))
  eq(typesAsked, before, "not on the list: its types are never asked for")
  film("front", -1, 1, 600, nil, 5)
  eq(lastS[1], cfg.maxScale, "a huge one: its bubbles stay small")
  film("front", -1, 1, 600, nil, 0.5)
  eq(lastS[1], 1, "a tiny one: never below one px a px")
end
-- no garbage while it swims
do
  local r = { mod = mod, species = 1 }
  local path = hgss("swimming", "001")
  if jit then jit.off() end
  Clock.clock = 1
  MouthBubbles.draw(r, path, "front", -1, false, sheet, quad, 100, 100, 1, 1, 18, 19, 1)
  collectgarbage() collectgarbage("stop")
  local before = collectgarbage("count")
  for t = 2, 3000 do
    draws = 0
    Clock.clock = t
    MouthBubbles.draw(r, path, "front", -1, false, sheet, quad, 100, 100, 1, 1, 18, 19, 1)
  end
  local grown = collectgarbage("count") - before
  collectgarbage("restart")
  if jit then jit.on() end
  check(grown < 2, ("3000 frames leave nothing to clean up (%.2f KB)"):format(grown))
end
-- a failure turns them off, and says so once
do
  love.graphics.draw = function() error("no such thing") end
  local r = { mod = mod }
  for t = 1, 600 do
    Clock.clock = t
    MouthBubbles.draw(r, hgss("swimming", "001"), "front", -1, false, sheet, quad, 100, 100, 1, 1, 18, 19, 1)
  end
  eq(#warned, 1, "a failing draw: logged once, the game goes on")
end

-- ------- the lines
do
  local Dialogue = V.require("follower_dialogue")
  check(Dialogue.underwater(1, "BULBASAUR"):find("^“...” blub blub “..”\nBULBASAUR "), "the first: ... blub blub ..")
  local seen, twice = {}, 0
  for _, set in ipairs({ { "under water", Dialogue.UNDERWATER, Dialogue.underwater, 12, 16 },
      { "a Water type at home", Dialogue.ELEMENT, Dialogue.element, 8, 10 } }) do
    local what, lines, say, least, most = set[1], set[2], set[3], set[4], set[5]
    check(#lines >= least and #lines <= most, what .. ": " .. #lines .. " lines")
    eq(say(#lines + 1, "RAICHU"), say(1, "RAICHU"), "...after the last the first again")
    eq(say(nil, "RAICHU"), say(1, "RAICHU"), "...no turn: the first")
    local bad = {}
    for i, line in ipairs(lines) do
      if seen[line] then twice = twice + 1 end
      seen[line] = true
      local said = say(i, "WWWWWWWWWW")
      local _, breaks = said:gsub("\n", "")
      if breaks ~= 1 or not said:find("WWWWWWWWWW", 1, true) or said:find("{", 1, true) then bad[#bad + 1] = i end
      for part in (said .. "\n"):gmatch("(.-)\n") do
        local _, letters = part:gsub("[^\128-\191]", "")
        if letters > 32 then bad[#bad + 1] = i .. " (" .. letters .. ")" end
      end
    end
    eq(table.concat(bad, ", "), "", "...each names it and fits the two-line box")
  end
  eq(twice, 0, "no line twice")
  for _, line in ipairs(Dialogue.ELEMENT) do
    if line:lower():find("blub") then twice = twice + 1 end
  end
  eq(twice, 0, "a Water type never says blub")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("mouth_bubbles_unit_test: all passed")
