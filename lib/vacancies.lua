-- Places waiting for a new wild Pokemon. When one leaves the map (battled, caught, knocked
-- out by the partner, scared off), its replacement comes to the same patch of grass, stretch
-- of cave floor or water after Config.RESPAWN.delay ticks, so a patch the player clears fills
-- again while the map keeps its Spawn Amount. A waiting place counts as taken until then
-- (SpawnManager:refill).
--
-- It never comes right beside the player: `minDist` tiles away, or `closeDist` once a small
-- patch offered nothing for `patience` ticks. With no tile at all for `giveUp` ticks the place
-- is let go, and the refill puts a Pokemon anywhere on the map.
--
-- Knows no engine: settle() is handed what it needs.
local V = ...
local Config = V.require("config")

local Vacancies = {}
Vacancies.__index = Vacancies

function Vacancies.new() return setmetatable({ list = {} }, Vacancies) end

function Vacancies:clear()
  for i = #self.list, 1, -1 do self.list[i] = nil end
end

--- How many places of `terrain` are waiting.
function Vacancies:count(terrain)
  local n = 0
  for i = 1, #self.list do
    if self.list[i].terrain == terrain then n = n + 1 end
  end
  return n
end

--- A Pokemon of `terrain` left from (x, y) at tick `now`.
function Vacancies:add(terrain, x, y, now, rng)
  local d = Config.RESPAWN.delay
  self.list[#self.list + 1] = { terrain = terrain, x = x, y = y,
                                due = now + (rng or math.random)(d[1], d[2]), dry = 0 }
end

-- a random tile of the patch at least `dist` from the player (px, py; nil = anywhere) that
-- `free(x, y)` allows, or nil
local function pick(cells, dist, px, py, free, rng)
  local n = #cells
  local start = n > 0 and rng(1, n) or 1
  for i = 0, n - 1 do
    local c = cells[(start + i - 1) % n + 1]
    if (not px or math.max(math.abs(c.x - px), math.abs(c.y - py)) >= dist) and free(c.x, c.y) then return c end
  end
  return nil
end

--- Deals with the places of `terrain` whose time has come. `env`:
---   now             this tick
---   full()          has the map its number already? (the place is let go)
---   patch(x, y)     the tiles of the patch round (x, y): a list of { x, y }
---   free(x, y)      may a Pokemon appear there?
---   spawn(cell)     puts one there; false when none came (a Repel)
---   px, py          the player's tile, or nil
---   rng
function Vacancies:settle(terrain, env)
  local cfg, list, now = Config.RESPAWN, self.list, env.now
  local rng = env.rng or math.random
  for i = #list, 1, -1 do
    local v = list[i]
    if v.terrain == terrain and now >= v.due then
      local done = env.full()
      if not done then
        v.cells = v.cells or env.patch(v.x, v.y)
        local dist = v.dry >= cfg.patience and cfg.closeDist or cfg.minDist
        local cell = pick(v.cells, dist, env.px, env.py, env.free, rng)
        if cell then
          done = env.spawn(cell)
        else
          v.dry = v.dry + cfg.retry
          done = #v.cells == 0 or v.dry >= cfg.giveUp
        end
      end
      if done then table.remove(list, i) else v.due = now + cfg.retry end
    end
  end
end

return Vacancies
