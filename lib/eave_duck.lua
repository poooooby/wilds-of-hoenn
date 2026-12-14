-- A tall follower ducking under a roof's edge.
--
-- Gen 3 draws the map's "covers characters" layer (roof edges, eaves, tree crowns) after
-- every character, which is how the player walks behind a house or a tree. Our follower is
-- drawn with the characters, so a sprite taller than its tile -- a PMDCollab Gyarados, with
-- Species Sizes off ~70 px -- standing in FRONT of a house had its head cut off by the
-- house's eave, which is behind it. Instead it ducks: lib/follower_adapter.lua eases it a
-- few px down (`nudge`) and squashes it toward its feet for the rest of the way, so its top
-- just clears the eave, and stands back up once past.
--
-- A covering tile only counts when the thing it belongs to is BEHIND the follower: down
-- from that tile its column runs through covering / solid tiles (the eave, the wall) to
-- walkable ground at or above the follower's own row -- a house it stands in front of. A
-- tree or building whose covering tiles and solid base go on south past the follower's row
-- is in front of it: there it is hidden the usual way and does not duck.
--
-- Beside and below it the rule is looser: blocks may hide whatever reaches in under them, and
-- only art that would come out again on a block's FAR side is drawn narrower (`through`,
-- `squeeze`) or shorter (`above`, `below`, `rise`), just enough to end under that block.
-- Pure (the map is asked through `covers(x, y)` / `solid(x, y)`).
local EaveDuck = {}

local CELL = 16

--- Is the structure a covering tile at (x, y) belongs to behind a follower whose feet are on
--- row `feetRow`? Walks down the column through covering / solid tiles to where it meets
--- open ground: behind when that is at or above the follower's row.
function EaveDuck.behind(x, y, feetRow, covers, solid)
  local r = y
  while r <= feetRow + 4 and (covers(x, r) or solid(x, r)) do r = r + 1 end
  return r <= feetRow
end

--- How many px of the follower's art (world px: `left`..`right`, `top` down to the feet on
--- row `feetRow`) lie under covering tiles of structures behind it: the drop that would
--- clear them all (0 = none). Tiles on the follower's own row and below never count.
function EaveDuck.overlap(left, right, top, feetRow, covers, solid)
  local c0, c1, r0 = EaveDuck.window(left, right, top)
  return EaveDuck.need(EaveDuck.lowestRow(c0, c1, r0, feetRow, covers, solid), top)
end

--- The tiles the art spans: columns c0..c1, rows from r0 down. Only these (and the feet
--- row) decide `lowestRow`, so a caller can keep its answer until one of them changes.
function EaveDuck.window(left, right, top)
  return math.floor(left / CELL), math.floor((right - 1) / CELL), math.floor(top / CELL)
end

--- The lowest row (largest y) holding a covering tile of a structure behind the follower,
--- over columns c0..c1, rows feetRow - 1 up to r0; nil = none.
function EaveDuck.lowestRow(c0, c1, r0, feetRow, covers, solid)
  local best
  for col = c0, c1 do
    for row = feetRow - 1, r0, -1 do
      if best and row <= best then break end -- cannot beat what another column found
      if covers(col, row) and EaveDuck.behind(col, row, feetRow, covers, solid) then
        best = row
        break -- the lowest one in this column decides it
      end
    end
  end
  return best
end

--- The px of art (top at world y `top`) under row `row`'s tiles: 0 when nil.
function EaveDuck.need(row, top)
  if not row then return 0 end
  return math.max(0, (row + 1) * CELL - top)
end

--- Does any covering tile (a structure behind the follower OR in front, a tree's crown) lie
--- over column `col`, rows r0 .. feetRow - 1?
function EaveDuck.covered(col, r0, feetRow, covers)
  for row = r0, feetRow - 1 do
    if covers(col, row) then return true end
  end
  return false
end

--- Where the art would come out on the FAR side of a block beside it. A block is a run of
--- covering and solid tiles (a tree's crown and trunk, a house): the art may end under its
--- covering parts or over its solid ones, but art reaching on past it onto open ground shows
--- again there, as if it went straight through. Row by row from the column over its middle
--- (`cc`) outward: the first open tile after a block that covers some of it is where that
--- would be (a block that covers nothing hides nothing: it is simply in front of it). Returns
--- the world px its art may reach to on the left and on the right (the blocks' far edges, the
--- nearest over all rows), nil = no limit on that side (nothing there, or the block goes on
--- as far as the scan does). The scan takes one column more each side than the art spans, for
--- the slide.
function EaveDuck.through(cc, c0, c1, r0, feetRow, covers, solid)
  local left, right
  for row = r0, feetRow - 1 do
    local under = false
    for col = cc - 1, c0 - 1, -1 do
      if covers(col, row) then
        under = true
      elseif under and not solid(col, row) then
        local x = (col + 1) * CELL
        if not left or x > left then left = x end
        break
      end
    end
    under = false
    for col = cc + 1, c1 + 1 do
      if covers(col, row) then
        under = true
      elseif under and not solid(col, row) then
        local x = col * CELL
        if not right or x < right then right = x end
        break
      end
    end
  end
  return left, right
end

--- The same from south to north: art that goes in under a block behind the follower, beside
--- its middle (a rock, a tree along its path), and is tall enough to show again ABOVE it. The
--- open row above the lowest such block over columns c0..c1 (the lowest of them: ducking to
--- end under that one ends under all), nil = none. `need` of it = the px of art over that
--- edge.
function EaveDuck.above(c0, c1, r0, feetRow, covers, solid)
  local best
  for col = c0, c1 do
    local r = EaveDuck.lowestRow(col, col, r0, feetRow, covers, solid)
    if r then
      while r >= r0 and (covers(col, r) or solid(col, r)) do r = r - 1 end
      if r >= r0 and (not best or r > best) then best = r end
    end
  end
  return best
end

--- And from north to south: a big one walking up is drawn reaching down past its own row
--- (`baseRow`), so its body can go in under a tree right below it and its tail show again
--- below the crown. Per column c0..c1: the first row it would show on again (down to
--- `feetRow`), or false -- written into `out` (index 1 = c0). Returns out, and whether there
--- is any.
function EaveDuck.below(c0, c1, baseRow, feetRow, covers, out)
  out = out or {}
  local any, n = false, 0
  for col = c0, c1 do
    n = n + 1
    local under, open = false, false
    for row = baseRow + 1, feetRow do
      if covers(col, row) then
        under = true
      elseif under then
        open, any = row, true
        break
      end
    end
    out[n] = open
  end
  for k = #out, n + 1, -1 do out[k] = nil end
  return out, any
end

--- How far (px) its feet must come up, its head staying where it is, so that none of its art
--- shows below those crowns (`rows` from EaveDuck.below, from column `c0`). `cx` its middle,
--- `top` / `feetY` its art's top and bottom (world px). `low` = its outline from below, per
--- px of its sheet: how far above its feet the art ends there (false = none), `ax` the px on
--- its middle, `k` the size it is drawn at -- a tail is narrow and wings end higher than the
--- feet, so most of its width never reaches a crown. No outline -> its whole width counts.
function EaveDuck.rise(rows, c0, cx, top, feetY, low, ax, k)
  local best = 0
  for i = 1, #rows do
    if rows[i] then
      local x = (c0 + i - 1) * CELL
      local bottom = feetY
      if low then
        local gap
        for px = math.max(1, math.floor((x - cx) / k + ax) + 1), math.min(#low, math.ceil((x + CELL - cx) / k + ax)) do
          if low[px] and (not gap or low[px] < gap) then gap = low[px] end
        end
        bottom = gap and feetY - gap * k or top
      end
      -- (a point part way down its body comes up by that part of what the feet do)
      local over = bottom - rows[i] * CELL
      if over > 0 then best = math.max(best, over * (feetY - top) / (bottom - top)) end
    end
  end
  return best
end

--- The outline `rise` reads: over the frames `cells` (a list of { x, y } = their top-left px
--- in a `w`-wide sheet, `cw` x `ch` each, `bytes` its RGBA), per px column how far above the
--- lowest art of them all the art ends (false = a column with none). nil for empty art.
function EaveDuck.outline(bytes, w, cw, ch, cells)
  local byte = string.byte
  local out, lowest = {}, 0
  for x = 0, cw - 1 do
    local bottom = 0
    for _, cell in ipairs(cells) do
      for y = ch - 1, bottom, -1 do
        if byte(bytes, ((cell[2] + y) * w + cell[1] + x) * 4 + 4) > 0 then bottom = y + 1 break end
      end
    end
    out[x + 1] = bottom > 0 and bottom or false
    if bottom > lowest then lowest = bottom end
  end
  if lowest == 0 then return nil end
  for x = 1, cw do out[x] = out[x] and lowest - out[x] end
  return out
end

--- Squeezing SIDEWAYS (a big Pokemon walking up a path between trees), only as far as its art
--- needs to stop showing on the far side of the blocks beside it: `left` / `right` (world px,
--- EaveDuck.through; nil = no limit). The art (`half` px each side of `cx`) is slid away from
--- the side it comes out at, then drawn narrower for the rest. `cfg` = { squeezeMin (never
--- below this share of its width), squeezeShift (px it may slide), squeezeSlack (px past a
--- block that do not count: the art's outer corners are mostly empty) }; `noLeft` / `noRight`:
--- it may not slide that way (a tree right beside it: its head would go under). Returns scale,
--- dx -- 1, 0 when it fits. Pure.
function EaveDuck.squeeze(cx, half, left, right, cfg, noLeft, noRight)
  if not half or half <= 0 then return 1, 0 end
  local lo = left and left - cfg.squeezeSlack or -math.huge
  local hi = right and right + cfg.squeezeSlack or math.huge
  local centre
  if hi - lo < 2 * half then
    centre = (lo + hi) / 2 -- (both sides: the middle between them)
  elseif cx + half > hi then
    centre = hi - half
  elseif cx - half < lo then
    centre = lo + half
  else
    return 1, 0
  end
  local dx = math.max(noLeft and 0 or -cfg.squeezeShift, math.min(noRight and 0 or cfg.squeezeShift, centre - cx))
  local h = math.min(half, cx + dx - lo, hi - cx - dx)
  return math.max(cfg.squeezeMin, h / half), dx
end

--- From the overlap and the art's height (px above its feet): the px it moves down and how
--- much it squashes (0..1, like act.sink), within `cfg` = { nudge, minScale }.
function EaveDuck.split(need, height, cfg)
  if need <= 0 or not height or height <= 0 then return 0, 0 end
  local nudge = math.min(need, cfg.nudge)
  local rest = need - nudge
  local squash = math.min(1 - cfg.minScale, rest / height)
  return nudge, math.max(0, squash)
end

return EaveDuck
