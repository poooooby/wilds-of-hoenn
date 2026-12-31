-- The mod's own two wild battles in Black / White, the sister of lib/hg_battles.lua (the rules
-- they share are in lib/wild_herd.lua and lib/wild_double.lua):
--
--   herd    the leader of a group is fought, the rest of it stands behind it: placed in the
--           battle's own 3D scene and drawn right after its scenery, so whatever the engine
--           shows of the leader comes over them
--   double  a sea bird and the fish it caught, both at once: the engine's own wild double,
--           with the second foe we picked -- and no ball or escape while both still stand
--
-- The battle object lives as long as the game: what is changed on it for one battle, and the
-- few engine functions wrapped, are put back by BwBattles.stop.
local V = ...
local BwMons = V.require("bw_mons")
local load = BwMons.load
local B = "src.core.game5.battle."

local BwBattles = {}

local current -- { battle, kind, undo = {} } while one runs
local floor, max, min = math.floor, math.max, math.min

local warn = function() end
function BwBattles.onError(fn) warn = fn end

local function wrap(run, name, field, make)
  local m = load(B .. name)
  local first = m and m[field]
  if type(first) ~= "function" then error("the engine has no " .. B .. name .. "." .. field, 0) end
  local ours = make(first)
  local mine = function(...)
    if current == run then return ours(...) end
    return first(...)
  end
  m[field] = mine
  run.undo[#run.undo + 1] = function() if m[field] == mine then m[field] = first end end
end

-- a method of this one battle, over its class's own
local function override(run, name, make)
  local b = run.battle
  local first, own = b[name], rawget(b, name)
  if type(first) ~= "function" then error("the battle has no " .. name, 0) end
  local mine = make(first)
  b[name] = mine
  run.undo[#run.undo + 1] = function() if rawget(b, name) == mine then b[name] = own end end
end

--- Takes down whatever this module set up (also when a battle never opened).
function BwBattles.stop()
  local run = current
  current = nil
  if not run then return end
  for i = #run.undo, 1, -1 do run.undo[i]() end
end

local function begin(run, setup)
  BwBattles.stop()
  current = run
  local ok, err = pcall(setup)
  if not ok then BwBattles.stop() return false, err end
  return true
end

-- ------- herd ------------------------------------------------------------------------

-- the engine's own stat numbers (HP is 1), by Gen 3's names
local STATS = { attack = 2, defense = 3, speed = 4, spAtk = 5, spDef = 6 }
BwBattles.STATS = STATS

local FOE_X, FOE_Y, FOE_Z = 1229 / 4096, 1638 / 4096, -10 -- where a single's foe stands (Camera.lua)
BwBattles.WIDER = 1.35 -- WildHerd's places are px for Gen 3's smaller pictures
BwBattles.RIGHT = 32   -- ...but this screen ends soon on the leader's right: farther ones close up
BwBattles.DEEP = 1.5   -- how far back one px up is, against the slant of the ground

--- Where the member at `slot` ({ dx, dy } px from the leader, dy < 0 = farther back) stands in
--- the battle's world, seen by `cam` (Camera.project of the resting view). Pure (tested).
function BwBattles.place(slot, cam)
  local unit = cam.foeW -- px for one step of the world where the leader stands
  local dx = slot[1]
  if dx > BwBattles.RIGHT then dx = BwBattles.RIGHT + (dx - BwBattles.RIGHT) * 0.15 end
  local across = dx * BwBattles.WIDER / unit
  local back = -slot[2] * BwBattles.DEEP / (unit * max(0.1, cam.back.y))
  local r = cam.right
  -- (away from the camera, along the ground: at a right angle to `right`)
  return FOE_X + across * r.x + back * r.z, FOE_Y, FOE_Z + across * r.z - back * r.x
end

--- How dark (0 .. 1) a wild Pokemon still is `t` ticks into its entrance (Motion.actor). Pure.
function BwBattles.dusk(t) return 0.25 + 0.75 * max(0, min(1, (t - 31) / 12)) end

local function drawHerd(run, art, b, camera)
  local g, WildHerd = love.graphics, run.rules
  local Camera, Motion = load(B .. "Camera"), load(B .. "Motion")
  local foe, e = b.foe, b.effect
  local tick = floor(b.elapsed * 60 + 1e-6)
  local entering = e and e.wild
  if not entering and not run.since then run.since = b.age end
  if not run.gone and (b.caught or b.fallen and b.fallen[foe]
      or e and e.kind == "faint" and e.target == foe and tick >= Motion.sink(e) * 60) then
    run.gone = b.age
  end
  local clock = run.since and floor((b.age - run.since) * 60) or 0
  local fleeing = run.gone and floor((b.age - run.gone) * 60)

  local style = WildHerd.styleOf(run.kind)
  local slots = WildHerd.slots(#run.herd, false, run.kind)
  if not run.places then
    local rest = Camera.project(Camera.action)
    run.places = {}
    for k, slot in ipairs(slots) do run.places[k] = { BwBattles.place(slot, rest) } end
  end
  -- as big against the leader as in every other game, wherever the camera is
  local lead = camera == Motion.camera(b, true) and 1 / camera.foeW or 4543 / 65536
  local dark = style.shade * (entering and BwBattles.dusk(tick) or 1)
  for k, m in ipairs(run.herd) do
    local p, w = run.poses[k], run.places[k]
    WildHerd.pose(run.kind, k, clock, run.states[k], p)
    if not run.since then p.dx, p.dy, p.sx, p.sy, p.rot, p.bark = 0, 0, 1, 1, 0, nil end
    p.alpha, p.gone = 1, false
    if fleeing then WildHerd.flee(run.kind, k, fleeing, slots[k][1], p) end
    local x, ground, unit = camera.at(w[1], w[2], w[3])
    if not p.gone and unit > 0 then
      local s = unit * lead * style.scale * BwBattles.WIDER
      local px = unit / run.unit -- (the poses' own px, at the resting view)
      local y = ground + p.dy * px
      x = x + p.dx * px
      local alpha, time = style.alpha * p.alpha, b.age + k * 0.37
      if run.kind ~= "swim" and s > 0.05 then
        g.setColor(0, 0, 0, 0.5 * alpha)
        art:shadow(m, x, ground, s, time, false, nil, p.flip and -p.sx or p.sx, p.sy, unit)
      end
      g.push()
      g.translate(x, y)
      g.rotate(p.rot)
      g.scale(p.flip and -p.sx or p.sx, p.sy)
      g.setColor(dark, dark, dark, alpha)
      art:sprite(m, 0, 0, s, time, false, true, nil, nil, nil, "battle")
      if p.bark then
        local side, high = -1, 26 * s
        for _, line in ipairs(WildHerd.barkWaves(p.bark, run.waves)) do
          g.push()
          g.translate(side * (14 * s + line[1] * px), line[2] * px - high)
          g.rotate(side * line[3])
          g.setColor(0.13, 0.13, 0.16, line[4])
          g.rectangle("fill", -3, -1, 6, 2)
          g.pop()
        end
      end
      g.pop()
    end
  end
end

local function herdSafely(run, art, b, camera)
  if run.broken then return end
  love.graphics.push("all")
  local ok, err = pcall(drawHerd, run, art, b, camera)
  love.graphics.pop()
  if not ok then run.broken = true warn("herd battle", err) end
end

-- the group cheers its leader on once both are out: a line, the stats, the stat-up picture, a line
local function cheerOn(run, b, opts)
  if type(opts.boost) ~= "function" then return end
  local foe = b.foe
  local function stat(i) return b.data:stat(foe, i) end
  local ok, stats, cheer, rose = pcall(opts.boost, b:label(foe), { attack = stat(2), spAtk = stat(5) })
  if not ok or type(stats) ~= "table" or #stats == 0 then return end
  b:say(cheer)
  local stages = b.stages[foe]
  for _, name in ipairs(stats) do
    local i = STATS[name]
    if i then stages[i] = min(6, (stages[i] or 0) + 1) end
  end
  b:say(rose, { kind = "status", target = foe, up = true, changed = true })
end

--- Has the wild battle that is about to start on `b` be a herd battle: `herd` = the others
--- (WildHerd.members), `opts` as EnginePatch.startWildHerd's.
function BwBattles.herd(b, herd, opts, WildHerd)
  local run = { battle = b, kind = opts.kind, rules = WildHerd, undo = {}, herd = {}, poses = {}, states = {}, waves = {} }
  return begin(run, function()
    local Camera = load(B .. "Camera")
    run.unit = Camera.project(Camera.action).foeW
    for i, m in ipairs(herd) do
      -- (never shiny: lib/spawn_manager.lua keeps members plain, they cannot be caught)
      run.herd[i] = { id = m.species, form = m.form, level = m.level, pid = m.personality, shiny = false,
        gender = BwMons.gender(m.species, m.personality) == "F" and 1 or 0 }
      run.poses[i], run.states[i] = {}, {}
    end
    wrap(run, "Art", "background", function(first) return function(art, battle, time, camera, ...)
      first(art, battle, time, camera, ...)
      if battle == b and b.kind == "wild" and b.foe then herdSafely(run, art, b, camera) end
    end end)
    if type(opts.text) == "function" then
      override(run, "msg", function(first) return function(self, bank, id, ...)
        if bank == 15 and id == 1 and not run.told then -- "A wild X appeared!"
          run.told = true
          return opts.text((...))
        end
        return first(self, bank, id, ...)
      end end)
    end
    -- the player's own is out: the last thing before the first turn
    wrap(run, "Rules", "enter", function(first) return function(battle, mon, ...)
      local result = first(battle, mon, ...)
      if battle == b and mon == b.hero and not run.cheered then
        run.cheered = true
        cheerOn(run, b, opts)
      end
      return result
    end end)
  end)
end

-- ------- double ----------------------------------------------------------------------

function BwBattles.double() return current ~= nil and current.kind == "double" and current or nil end

--- How many of the double's foes still stand.
function BwBattles.foes()
  local run = BwBattles.double()
  local n = 0
  for _, mon in ipairs(run and run.battle.foes or {}) do if mon.hp > 0 then n = n + 1 end end
  return n
end

--- Has the wild battle that is about to start on `b` be one against two: `second` = the other
--- foe (BwMons.make), `opts.refuse` = what is said of a ball while both stand.
function BwBattles.pair(b, second, opts, WildDouble)
  local run = { battle = b, kind = "double", undo = {} }
  return begin(run, function()
    -- (the engine wants two fit Pokemon on the player's side for a wild pair; one will do)
    wrap(run, "Formation", "configure", function(first) return function(battle, ...)
      first(battle, ...)
      if battle == b and b.kind == "wild" then b.foes[2], b.format = second, 1 end
    end end)
    override(run, "useItem", function(first) return function(self, item, mon, go, move)
      return first(self, item, mon, function(id)
        if not id and WildDouble.ballRule(BwBattles.foes()) == "refuse" then -- (a ball)
          self:say(opts.refuse)
          return nil
        end
        return go(id)
      end, move)
    end end)
    override(run, "choose", function(first) return function(self, mode, ...)
      while true do
        local answer = first(self, mode, ...)
        -- (the second one's RUN is BACK)
        if mode ~= "commands" or answer ~= 4 or self.canBack or WildDouble.canTryRun(BwBattles.foes()) then return answer end
        self:say(self:msg(15, 73)) -- "Can't escape!"
      end
    end end)
  end)
end

return BwBattles
