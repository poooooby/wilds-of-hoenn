-- Run: lua tests/sprite_prefetch_unit_test.lua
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

local modules = { engine_patch = {} }
local V = { path = "." }
function V.require(name)
  if modules[name] ~= nil then return modules[name] end
  local chunk = assert(loadfile("lib/" .. name .. ".lua"))
  local value = chunk(V)
  modules[name] = value
  return value
end

local SpritePrefetch = V.require("sprite_prefetch")
local SpriteSource = V.require("sprite_source")

-- two maps joined: 1 (grass 10, 11, 10 again; water 20; Old Rod 21) and 2 (grass 11, 30)
local tables = {
  [1] = { land = { slots = { { species = 10 }, { species = 11 }, { species = 10 } } },
    water = { slots = { { species = 20 } } }, oldRod = { { 21, 5, 10 } } },
  [2] = { grass = { mons = { { species = 11 }, { species = 30 } } } },
}
local quiet, style, now = true, "pmd", 0
local built, loads = {}, {}
local stepsLeft = {} -- [key] = prefetch calls that answer "not yet" first
local function fresh(deps)
  deps = deps or {}
  return SpritePrefetch.new({}, {
    tableFor = function(id) return tables[id] end,
    neighbours = deps.neighbours or function() return { 2, 1 } end,
    artKey = function(species) return species end,
    style = function() return style end,
    enabled = deps.enabled or function() return true end,
    quiet = function() return quiet end,
    clock = function() return now end,
    newRenderer = function(key, st, presentation)
      built[#built + 1] = { key = key, style = st, presentation = presentation }
      return { prefetch = function()
        now = now + (deps.cost or 0.001)
        loads[#loads + 1] = key
        if (stepsLeft[key] or 0) > 0 then stepsLeft[key] = stepsLeft[key] - 1 return false end
        return true
      end }
    end,
  })
end

-- ------- what gets queued: the map's own Pokemon first, then its neighbours'
local p = fresh()
p:onMapEntered(1)
eq(p:pending(), 5, "map 1: 10, 11, 20, 21 + neighbour map 2's 30 (11 once; the map itself not twice)")
local order = {}
for i = p.head, #p.queue do order[#order + 1] = p.queue[i].key .. p.queue[i].terrain end
eq(table.concat(order, " "), "10land 11land 20water 21water 30land", "...its own first, land, water, rods, then the neighbour's")

-- ------- one Pokemon a quiet frame
built, loads = {}, {}
p:tick()
eq(#loads, 1, "a quiet frame: one Pokemon's sheets")
eq(built[1].presentation, SpriteSource.PRESENTATION_LAND, "...a land Pokemon in its land art")
quiet = false
p:tick()
eq(#loads, 1, "a busy frame (something else loaded): nothing")
quiet = true
p:tick() p:tick()
eq(built[3].presentation, SpriteSource.DEFAULT_WATER_PRESENTATION, "a water Pokemon in its swimming art")
eq(built[3].style, "pmd", "...in the style in use")

-- ------- a Pokemon whose sheets did not all fit is asked again
p = fresh()
p:onMapEntered(1)
stepsLeft[10] = 1
built, loads = {}, {}
p:tick()
eq(p:pending(), 5, "not done yet: it stays first in line")
p:tick()
eq(p:pending(), 4, "...done the next time")
eq(#built, 1, "...the same renderer both times")
style = "pokemmo"
stepsLeft[11] = 1
p:tick()
style = "pmd"
p:tick()
eq(#built, 3, "the style changed in between: a renderer in the new style")
eq(built[3].style, "pmd", "...this one")

-- ------- a new map drops what was left; no Pokemon off
p:onMapEntered(2)
eq(p:pending(), 5, "map 2: its own 11, 30, then neighbour map 1's 10, 20, 21 (a fresh list each map)")
p = fresh({ enabled = function() return false end })
p:onMapEntered(1)
eq(p:pending(), 0, "Show Wild Mons off: nothing queued")
p = fresh()
p:onMapEntered(nil)
eq(p:pending(), 0, "no map: nothing")

-- ------- a slow machine: waits between steps and leaves the neighbours out
p = fresh({ cost = 0.012 })
p:onMapEntered(1)
loads = {}
p:tick()
eq(p:pending(), 3, "a 12 ms step: the neighbour's Pokemon dropped (the map's own stay)")
eq(p.wait, 4, "...and the next steps wait 4 frames")
for _ = 1, 4 do p:tick() end
eq(#loads, 1, "...nothing loads while it waits")
p:tick()
eq(#loads, 2, "...then the next one")
p = fresh({ cost = 0.003 })
p:onMapEntered(1)
p:tick()
eq(p:pending(), 4, "a 3 ms step (a desktop decode): nothing dropped")
eq(p.wait, 1, "...one frame's wait")

-- ------- the cap
local many = { land = { slots = {} } }
for i = 1, 200 do many.land.slots[i] = { species = 1000 + i } end
tables[3] = many
p = fresh({ neighbours = function() return {} end })
p:onMapEntered(3)
eq(p:pending(), SpritePrefetch.MAX_ITEMS, "never more than MAX_ITEMS queued")

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("sprite_prefetch_unit_test: all passed")
