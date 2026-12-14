-- Run: lua tests/eave_duck_unit_test.lua
-- lib/eave_duck.lua: how far a tall follower reaches under the covering tiles of a building
-- behind it (and never of one in front of it), and how that becomes a nudge and a squash.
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

local ED = assert(loadfile("lib/eave_duck.lua"))({})

-- a map from rows of characters: C covering tile (roof edge / eave / tree crown), W solid
-- (a wall, a trunk), . open ground
local function map(rows)
  local function at(x, y) local r = rows[y + 1] return r and r:sub(x + 1, x + 1) or "." end
  return function(x, y) return at(x, y) == "C" end, function(x, y) return at(x, y) == "W" end
end

-- a house: roof (covering) on rows 0-2, its wall on row 3, the path in front on row 4
local covers, solid = map({
  "CCCCCCCC",
  "CCCCCCCC",
  "CCCCCCCC",
  "WWWWWWWW",
  "........",
  "........",
})
-- a follower on row 4 (feet at y = 80), 64 px tall, 48 px wide, centred on x = 56
local feetRow = 4
check(ED.behind(2, 2, feetRow, covers, solid), "the house it stands in front of is behind it")
local need = ED.overlap(32, 80, 80 - 64, feetRow, covers, solid)
eq(need, 32, "its top reaches 32 px up into the eave (row 2's bottom is at y = 48, its top at 16)")
eq(ED.overlap(32, 80, 80 - 32, feetRow, covers, solid), 0, "a follower two tiles tall clears it")

-- the pieces a caller caches: the tile window, the lowest eave row in it, the px under it
local c0, c1, r0 = ED.window(32, 80, 16)
check(c0 == 2 and c1 == 4 and r0 == 1, "the art spans columns 2-4 from row 1 down")
eq(ED.lowestRow(c0, c1, r0, feetRow, covers, solid), 2, "the eave's lowest covering row is 2")
eq(ED.need(2, 16), 32, "32 px of art under row 2")
eq(ED.need(2, 20), 28, "the same row, the art 4 px lower: 28 px")
eq(ED.need(nil, 16), 0, "no eave: nothing")

-- a tree in front: its crown covers the follower's row and the one above, its trunk is south
local tc, ts = map({
  "........",
  "........",
  "...CC...",
  "...CC...",
  "...WW...",
  "........",
})
-- the follower behind the tree, feet on row 3
check(not ED.behind(3, 2, 3, tc, ts), "a tree whose trunk is south of it is in front")
eq(ED.overlap(32, 80, 48 - 48, 3, tc, ts), 0, "behind a tree it does not duck (it hides the usual way)")

-- split: a nudge first, then the squash, never below minScale
local cfg = { nudge = 8, minScale = 0.6 }
local dy, squash = ED.split(7, 40, cfg)
check(dy == 7 and squash == 0, "a small overlap: just a nudge")
dy, squash = ED.split(20, 60, cfg)
check(dy == 8 and math.abs(squash - 12 / 60) < 1e-9, "more: the nudge, then squashed for the rest")
dy, squash = ED.split(60, 70, cfg)
check(dy == 8 and math.abs(squash - 0.4) < 1e-9, "too much: never squashed below 60% of its height")
dy, squash = ED.split(0, 70, cfg)
check(dy == 0 and squash == 0, "nothing over it: standing tall")

-- ------- squeezing sideways: only when the art would come out on a block's far side
do
  local CFG = { squeezeMin = 0.5, squeezeShift = 8, squeezeSlack = 4 }
  -- a path (columns 4-5) between two single trees (2-3 and 6-7), open ground past them
  local cv, sd = map({
    "..CC..CC..",
    "..CC..CC..",
    "..WW..WW..",
    "..........",
  })
  local function limits(cc, c0, c1, feet) return ED.through(cc, c0, c1, 0, feet, cv, sd) end
  local l, r = limits(4, 1, 8, 3)
  eq(l, 32, "through: the left tree's far edge")
  eq(r, 128, "through: the right tree's far edge")
  -- the scan looks one column past the art; art that ends under a tree has no more to fear
  l, r = limits(4, 3, 5, 3)
  eq(l, nil, "through: the tree goes on as far as the scan does: no limit")
  eq(r, nil, "through: ...on the right too")
  check(ED.covered(3, 0, 3, cv) and not ED.covered(4, 0, 3, cv), "covered: the tree's column, not the path")

  -- ending under the trees: drawn as it is
  local scale, dx = ED.squeeze(72, 40, 32, 128, CFG)
  check(scale == 1 and dx == 0, "ends under the trees beside it: drawn as it is")
  -- up to the slack past one: still drawn as it is
  scale, dx = ED.squeeze(72, 44, 32, 128, CFG)
  check(scale == 1 and dx == 0, "a few px past the block do not count")
  -- out on the far side of the left one only: slid away from it first
  scale, dx = ED.squeeze(72, 48, 32, nil, CFG)
  check(scale == 1 and dx == 4, "out on one far side: slid over, not squeezed (" .. scale .. ", " .. dx .. ")")
  scale, dx = ED.squeeze(72, 60, 32, nil, CFG)
  eq(dx, 8, "further out: slid as far as it may")
  check(math.abs(scale - 52 / 60) < 1e-9, "...and squeezed for the rest only (" .. scale .. ")")
  -- mirrored
  scale, dx = ED.squeeze(88, 60, nil, 128, CFG)
  check(dx == -8 and math.abs(scale - 52 / 60) < 1e-9, "the right side works the same")
  -- a tree right beside it on the other side: it may not slide under that one
  scale, dx = ED.squeeze(88, 60, nil, 128, CFG, true, true)
  check(dx == 0 and math.abs(scale - 44 / 60) < 1e-9, "no slide toward a tree right beside it: squeezed in place")
  -- out on both sides: the middle between them
  scale, dx = ED.squeeze(80, 60, 32, 128, CFG)
  check(dx == 0 and math.abs(scale - 52 / 60) < 1e-9, "out on both sides: squeezed to the blocks' far edges")
  -- never below squeezeMin
  scale = ED.squeeze(80, 200, 32, 128, CFG)
  eq(scale, 0.5, "never narrower than squeezeMin")
  scale, dx = ED.squeeze(80, 200, nil, nil, CFG)
  check(scale == 1 and dx == 0, "nothing at its sides: drawn as it is")

  -- a forest: crowns and trunks in turn, all one block -> over a trunk is not its far side
  local cv2, sd2 = map({
    ".CWCW..",
    ".CCCC..",
    ".......",
  })
  l, r = ED.through(0, 0, 6, 0, 2, cv2, sd2)
  eq(r, 80, "through: a trunk inside the forest is not its far side, the open ground past it is")
  l, r = ED.through(0, 0, 3, 0, 2, cv2, sd2)
  eq(r, nil, "through: ...nothing while the art ends inside the forest")
  -- a block that covers nothing (a fence, a rock) hides nothing: the art is in front of it
  local cv3, sd3 = map({ ".WW..", "....." })
  l, r = ED.through(0, 0, 4, 0, 1, cv3, sd3)
  eq(r, nil, "through: a block that covers nothing is no limit")

  -- south to north: a rock behind it on column 2 (row 1 covers, row 2 solid), open above it
  local cv4, sd4 = map({ ".....", "..C..", "..W..", "....." })
  eq(ED.above(1, 2, 0, 3, cv4, sd4), 0, "above: tall enough to show over the rock: the open row above it")
  eq(ED.need(0, 4), 12, "above: ...the px of art over the rock's edge")
  eq(ED.above(1, 2, 1, 3, cv4, sd4), nil, "above: ending under it: nothing")
  eq(ED.above(0, 1, 0, 3, cv4, sd4), nil, "above: a rock it does not reach: nothing")
  local cv5, sd5 = map({ ".....", "..C..", "..W..", "..W..", "..W.." })
  eq(ED.above(1, 2, 0, 3, cv5, sd5), nil, "above: a tree in front of it hides it the usual way")

  -- north to south: it stands on row 0 and is drawn down to row 3, past a tree's crown (row 1)
  local cv6 = map({ ".....", "..C..", "..W..", "....." })
  local rows, any = ED.below(1, 3, 0, 3, cv6)
  check(any and not rows[1] and rows[2] == 2 and not rows[3], "below: its tail would show again on the row under the crown")
  rows, any = ED.below(1, 3, 0, 1, cv6, rows)
  check(not any and #rows == 3 and not rows[2], "below: ending under the crown: nothing")
  rows, any = ED.below(0, 1, 0, 3, cv6, rows)
  check(not any and #rows == 2, "below: a tree it does not reach: nothing")
  rows, any = ED.below(1, 3, 1, 3, cv6)
  check(not any, "below: a crown on its own row is beside it, not below")

  -- how far its feet come up: 64 px of art from y 0 to 64 (its middle on x 40), that crown's
  -- lower edge at 32
  rows = ED.below(1, 3, 0, 3, cv6)
  eq(ED.rise(rows, 1, 40, 0, 64), 32, "rise: no outline: its whole width counts")
  -- an outline 48 px wide: only a narrow tail (its middle 8 px) reaches down, the rest ends 40
  -- px up
  local low = {}
  for x = 1, 48 do low[x] = (x > 20 and x <= 28) and 0 or 40 end
  eq(ED.rise(rows, 1, 40, 0, 64, low, 24, 1), 32, "rise: the tail is over that column: it comes up")
  eq(ED.rise({ 2, false, 2 }, 1, 40, 0, 64, low, 24, 1), 0, "rise: only columns where its art ends higher: nothing")
  -- art ending half way down (y 48 of 64) over it: 16 px past the edge, and it moves by 3/4
  for x = 1, 48 do low[x] = 16 end
  check(math.abs(ED.rise(rows, 1, 40, 0, 64, low, 24, 1) - 16 * 64 / 48) < 1e-9, "rise: part way down its body")
  for x = 1, 48 do low[x] = false end
  eq(ED.rise(rows, 1, 40, 0, 64, low, 24, 1), 0, "rise: no art over it: nothing")

  -- reading that outline from a sheet: two 3 x 3 cells side by side
  local O, E = string.char(255, 255, 255, 255), string.char(0, 0, 0, 0)
  local px = { "O..", "...", "OO.", ".O.", "...", ".O." }
  local bytes = (table.concat(px):gsub(".", function(ch) return ch == "O" and O or E end))
  low = ED.outline(bytes, 6, 3, 3, { { 0, 0 }, { 3, 0 } })
  check(low and low[1] == 1 and low[2] == 0 and low[3] == false, "outline: per column, over every cell")
  eq(ED.outline(E:rep(18), 6, 3, 3, { { 0, 0 } }), nil, "outline: empty art")
end

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("eave_duck_unit_test: all passed")
