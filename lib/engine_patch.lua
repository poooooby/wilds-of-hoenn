-- The ONLY module in this mod that touches src/core/game3 internals.
--
-- Gen1Recomp's game3 (FRLG/RSE) engine has no mod seam for a visible
-- overworld actor: mod.world:spawnNpc returns "not supported", ow.entities
-- is a read-only snapshot rebuilt every access, the field renderer has no
-- draw hook, and collision has no mod hook (docs/rfcs/0014 proposes one but
-- it is not implemented). This mod ships before that lands, so it reaches
-- into the engine directly via the `engine_internals` permission, declared
-- in manifest.json.
--
-- Every patch here is:
--   1. probed first: we check the exact field we are about to wrap exists
--      and is a function, with a comment pinning the engine file/line we
--      read it from. If any probe fails, EnginePatch.install() returns
--      false and nothing is touched -- the caller (main.lua) must then
--      disable visible spawns and fall fully back to vanilla.
--   2. reversible: the original function is stored and install() can be
--      called again after uninstall() (hot reload) without double-wrapping.
--   3. pcall-guarded at the call site: a Lua error inside our wrapper logs
--      once and falls through to the original behaviour rather than
--      corrupting the engine's draw/collision/tick loop.
--
-- tests/engine_patch_probe_test.lua runs this file's probes against a real
-- gen1recomp checkout (luajit) so an engine update that moves one of these
-- fields fails loudly instead of silently breaking spawns in the field.

-- HeartGold / SoulSilver run on another engine (game4): lib/engine_hg.lua answers the same
-- API there, so nothing else in lib/ has to know.
local V = ...
do
  local ok, GameVersion = pcall(require, "src.core.GameVersion")
  if ok and type(GameVersion) == "table" and type(GameVersion.generation) == "function"
    and type(V) == "table" and type(V.require) == "function" then
    local okG, generation = pcall(GameVersion.generation)
    if okG and generation == 4 then return V.require("engine_hg") end
    if okG and generation == 5 then return V.require("engine_bw") end
  end
end

local EnginePatch = {}

-- name -> { mod = "src.core.game3.xxx", field = "yyy" }. Kept as data so the
-- probe test and install() share one list and can't drift apart.
EnginePatch.TARGETS = {
  -- field_view.lua:748 FieldEffects.collectActors(actors) runs every frame
  -- right before FieldView.applyDrawOrder; any actor it appends with a
  -- `renderer` field is drawn via renderer:draw(x,y,camX,camY,facing,
  -- walkPhase,false) (field_view.lua:569).
  collectActors = { mod = "src.core.game3.field_effects", field = "collectActors" },

  -- objects.lua:989 Objects.blocks(tx, ty, exceptLocalId, elevation) is the
  -- one choke point for "is this cell occupied by something solid": it
  -- backs player movement (collision.lua:1003 entityBlocks, called from
  -- Collision.canEnter), event-NPC movement (objects.lua:1536) and trainer
  -- sight lines (trainer_sight.lua:245). Wrapping it alone makes our wild
  -- Pokemon solid to the player, to NPCs, and invisible to trainer sight
  -- checks, all at once.
  blocks = { mod = "src.core.game3.objects", field = "blocks" },

  -- field.lua:238 calls Follower.update(game) every field tick, right after
  -- Player.update. We piggyback our own per-tick spawn/behavior update here
  -- so we don't need a second hook into the tick loop.
  followerUpdate = { mod = "src.world.game3.Follower", field = "update" },

  -- src/ui/game3/message.lua:414 Message.draw() paints the dialogue frame +
  -- text into the 240x160 canvas (ui_pass.lua:132, only while a message is
  -- open); the game has no portrait slot, so lib/portrait_ui.lua draws its
  -- picture right after this returns, in the same canvas pixels.
  messageDraw = { mod = "src.ui.game3.message", field = "draw" },

  -- party_menu.lua:1399 PartyMenu.update(dt) runs every frame the party menu is
  -- open. After it runs we add the Follow / Battle / Forage rows to a freshly
  -- built overworld action list (lib/party_roles.lua); there is no mod hook for
  -- the party menu's actions.
  partyMenuUpdate = { mod = "src.ui.game3.party_menu", field = "update" },

  -- field_moves.lua:804 FieldMoves.fromMenu(label, ctx) answers a field-move row
  -- chosen in the party menu ({ ok = false, text = ... } shows the text and
  -- returns to the list). Our three role rows are registered as such rows, so
  -- this wrap answers them and lets every real field move through untouched.
  fieldMovesFromMenu = { mod = "src.core.game3.field_moves", field = "fromMenu" },

  -- field.lua:865 Field.interact(game) is the A-button handler (talk to an
  -- NPC / read a sign ...). It never looks at the follower, which is not an
  -- Objects entity, so the follower interaction menu (lib/follower_
  -- interaction.lua) runs BEFORE it: when the follower stands in the cell the
  -- player is facing the hook takes the press, otherwise the original runs.
  interact = { mod = "src.core.game3.field", field = "interact" },

  -- battle_bridge.lua:740 BattleBridge.startWild(mod, game, encounter, opts)
  -- keeps personality/ivs/roamer, unlike mod.world:startWildBattle which
  -- only takes species+level. We call it directly so the battle is the
  -- exact mon the player saw standing in the grass.
  startWild = { mod = "src.core.game3.battle_bridge", field = "startWild" },
}

-- Read-only engine calls we depend on but never wrap. Probed the same way
-- so a rename anywhere in this list is caught by the same test.
EnginePatch.READONLY = {
  rollSweetScent = { mod = "src.core.game3.encounters", field = "rollSweetScent" },
  terrainAt = { mod = "src.core.game3.encounters", field = "terrainAt" },
  ensureLoaded = { mod = "src.core.game3.encounters", field = "ensureLoaded" },
  tableFor = { mod = "src.core.game3.encounters", field = "tableFor" },
  isWater = { mod = "src.core.game3.collision", field = "isWater" },
  isGrass = { mod = "src.core.game3.collision", field = "isGrass" },
  canEnter = { mod = "src.core.game3.collision", field = "canEnter" },
  inBounds = { mod = "src.core.game3.collision", field = "inBounds" },
  national = { mod = "src.core.game3.pokemon", field = "national" },
  speciesFromNational = { mod = "src.core.game3.pokemon", field = "speciesFromNational" },
  speciesMeta = { mod = "src.core.game3.pokemon", field = "speciesMeta" },
  isShiny = { mod = "src.core.game3.pokemon", field = "isShiny" },
  gender = { mod = "src.core.game3.pokemon", field = "gender" },
  getSession = { mod = "src.core.game3.runtime", field = "getSession" },
  isCaught = { mod = "src.core.game3.dex", field = "isCaught" },
  layout = { mod = "src.core.GameVersion", field = "layout" },
  gameVersionGet = { mod = "src.core.GameVersion", field = "get" },

  -- message.lua:261 Message.isOpen() -- is a dialogue box up right now.
  isMessageOpen = { mod = "src.ui.game3.message", field = "isOpen" },
  -- message.lua:151 Message.show(text, opts) -- opts.done / opts.stay.
  showMessage = { mod = "src.ui.game3.message", field = "show" },
  -- chrome.lua:135 Chrome.dialogueWindow() -> left, top, width, height in
  -- 8px tiles: where the dialogue text window sits, so a portrait can be
  -- placed above it whatever frame style the game uses.
  dialogueWindow = { mod = "src.ui.game3.chrome", field = "dialogueWindow" },

  -- Reachability flood fill (lib/reachability.lua): the engine's own movement
  -- rules, called per step exactly as player.lua's beginStep does.
  -- collision.lua:~990 Collision.ledgeLanding(game, x, y, dir) -> landing cell
  -- of a ledge hop; :955 nextElevation(mapDef, cur, curX, curY, prevX, prevY);
  -- :914 isWalkable(x, y).
  ledgeLanding = { mod = "src.core.game3.collision", field = "ledgeLanding" },
  nextElevation = { mod = "src.core.game3.collision", field = "nextElevation" },
  isWalkable = { mod = "src.core.game3.collision", field = "isWalkable" },
  -- objects.lua:965 Objects.at(tx, ty) -> the visible event object on a cell
  -- (to tell a Cut tree / smashable rock / boulder from a plain NPC).
  objectAt = { mod = "src.core.game3.objects", field = "at" },
  -- field_moves.lua:313 partyMoveUser(party, move) / :333 hasBadge(ctx, key)
  -- -- can the player use Surf / Cut / Rock Smash / Strength right now.
  partyMoveUser = { mod = "src.core.game3.field_moves", field = "partyMoveUser" },
  hasBadge = { mod = "src.core.game3.field_moves", field = "hasBadge" },

  -- rng.lua Random32() -- the engine's own 32-bit random stream (a wild mon's
  -- personality when the encounter rules did not roll one; see randomPersonality).
  random32 = { mod = "src.core.game3.rng", field = "Random32" },
  -- safari.lua:118 Safari.isActive(session) -- is a Safari Zone visit running
  -- (its battles use balls/bait, not the normal wild battle this mod starts).
  safariIsActive = { mod = "src.core.game3.safari", field = "isActive" },

  -- choice.lua:62 Choice.multi(options, defaultIdx, cb, layout) -- the
  -- engine's own menu; cb(index0) on A, cb(127) on B.
  choiceMulti = { mod = "src.ui.game3.choice", field = "multi" },
  -- message.lua:265 Message.isWaiting() / :345 Message.closeStay() -- is the
  -- current page fully typed, and close a "stay" message.
  messageIsWaiting = { mod = "src.ui.game3.message", field = "isWaiting" },
  closeStayMessage = { mod = "src.ui.game3.message", field = "closeStay" },
  -- hud.lua:51 Hud.busy() -- a message, menu, fade, battle ... owns the screen.
  hudBusy = { mod = "src.ui.game3.hud", field = "busy" },
  -- Follower.lua:27 Follower.at(_, x, y) -> the follower npc standing still
  -- on that cell, or nil.
  followerAt = { mod = "src.world.game3.Follower", field = "at" },
  -- pokemon.lua: friendship accessors / the engine's own AdjustFriendship.
  setFriendship = { mod = "src.core.game3.pokemon", field = "setFriendship" },
  friendshipOf = { mod = "src.core.game3.pokemon", field = "friendshipOf" },
  displayName = { mod = "src.core.game3.pokemon", field = "displayName" },

  -- field_effects.lua:379 FieldEffects.loadSheet(name, fw, fh, frames) --
  -- the same cache-backed sprite-sheet loader the engine uses for its own
  -- field effects (grass, splashes, etc.), publicly exposed. We use it to
  -- draw the "grass overlapping feet" static tuft for our own wild
  -- Pokemon and the follower, the same art the engine already uses for
  -- the player and registered NPCs (see lib/grass_cover.lua) -- not a
  -- reimplementation of the sprite data, just a second caller of the same
  -- loader/cache.
  loadFieldEffectSheet = { mod = "src.core.game3.field_effects", field = "loadSheet" },

  -- audio.lua:1428 Audio.playCry(species, mode) / :1478 isCryFinished() -- the
  -- engine's own cry playback (a follower's Pet / Talk scenes).
  playCry = { mod = "src.core.game3.audio", field = "playCry" },
  cryFinished = { mod = "src.core.game3.audio", field = "isCryFinished" },
  -- field.lua:23/29 Field.lock(tag) / unlock(tag) -- tagged input locks.
  fieldLock = { mod = "src.core.game3.field", field = "lock" },
  fieldUnlock = { mod = "src.core.game3.field", field = "unlock" },
  -- player.lua:922 Player.startFieldMove(duration) -- the arms-up field-move
  -- pose (Gen 3 has no player throw pose; Play borrows this one).
  startFieldMove = { mod = "src.core.game3.player", field = "startFieldMove" },

  -- Overworld fights (lib/ow_combat.lua): the engine's own move table, damage
  -- formula, learnsets and experience maths -- nothing is reimplemented here.
  moveGet = { mod = "src.core.game3.battle.moves", field = "get" },
  damageCalc = { mod = "src.core.game3.battle.damage", field = "calc" },
  damageEnsureStats = { mod = "src.core.game3.battle.damage", field = "ensureStats" },
  movesAtLevel = { mod = "src.core.game3.pokemon", field = "movesAtLevel" },
  movePp = { mod = "src.core.game3.pokemon", field = "movePp" },
  moveName = { mod = "src.core.game3.pokemon", field = "moveName" },
  speciesTypes = { mod = "src.core.game3.pokemon", field = "types" },
  expGainFor = { mod = "src.core.game3.battle.experience", field = "gainFor" },
  expApply = { mod = "src.core.game3.battle.experience", field = "apply" },
  -- held_items.lua: what a held item does (an Exp. Share holder takes a share of a win)
  heldItemEffect = { mod = "src.core.game3.battle.held_items", field = "effectOf" },
  -- A companion that levels up cannot open the engine's learn / evolve screens
  -- mid-walk, so it asks the player to (lib/level_ready.lua): the moves it would
  -- learn at a level, whether it knows one, what it evolves into, and the three
  -- screens that do it (evolution scene, move relearner; Ruby / Sapphire's has its own).
  movesLearnedAt = { mod = "src.core.game3.pokemon", field = "movesLearnedAt" },
  knowsMove = { mod = "src.core.game3.pokemon", field = "knowsMove" },
  evolutionLevelTarget = { mod = "src.core.game3.evolution", field = "levelTarget" },
  moveLearnRelearnable = { mod = "src.core.game3.move_learn", field = "relearnableMoves" },
  evolutionSceneStart = { mod = "src.ui.game3.evolution_scene", field = "start" },
  moveRelearnerShow = { mod = "src.ui.game3.move_relearner", field = "show" },

  -- map.lua:23 Map.currentDef() -> the current map's header ({ mapType, ... }):
  -- a Forager only works on routes and in caves (see EnginePatch.forageAllowed).
  mapCurrentDef = { mod = "src.core.game3.map", field = "currentDef" },

  -- bag.lua:418 Bag.add(bag, id, qty) -> ok -- a Forager's find goes straight in.
  bagAdd = { mod = "src.core.game3.bag", field = "add" },
  -- bag.lua:375 Bag.canAdd(bag, id, qty) -> bool -- a Forager only sets out for a find
  -- that will fit (so a full bag never turns into a failed trip).
  bagCanAdd = { mod = "src.core.game3.bag", field = "canAdd" },
  -- items_data.lua: ItemsData.info(id) / fieldUseKind(id) / isHm(id) /
  -- isEvolutionStone(id) -- everything the Forager's item pool is built from.
  itemInfo = { mod = "src.core.game3.items_data", field = "info" },
  itemFieldUse = { mod = "src.core.game3.items_data", field = "fieldUseKind" },
  itemIsHm = { mod = "src.core.game3.items_data", field = "isHm" },
  itemIsTm = { mod = "src.core.game3.items_data", field = "isTm" },
  itemIsEvo = { mod = "src.core.game3.items_data", field = "isEvolutionStone" },
  -- audio.lua:973 Audio.playSe(id) and se_ids.lua's SE_SUCCESS (data).
  playSe = { mod = "src.core.game3.audio", field = "playSe" },
  seSuccess = { mod = "src.core.game3.se_ids", field = "SE_SUCCESS", kind = "data" },
  -- frlg_font.lua:1334 / :1209 -- the engine's own dialogue font (canvas pixels).
  fontDraw = { mod = "src.ui.game3.frlg_font", field = "draw" },
  fontMeasure = { mod = "src.ui.game3.frlg_font", field = "measure" },

  -- player.lua:62 -- a live boolean DATA FIELD, not a function (toggled at
  -- multiple call sites in that file as the player starts/stops running).
  -- The one exception to "every probed entry is a callable" -- see
  -- EnginePatch.probe()'s `kind` handling right below.
  playerRunning = { mod = "src.core.game3.player", field = "running", kind = "data" },
}

-- Module cache (EnginePatch.cacheModules, ON by default): inside a mod, `require`
-- goes through Gen1Recomp's loader shim (permission and generation checks) on
-- every call, and the lookups below run many times a tick -- measured ~0.74 us and
-- ~78 bytes of garbage per lookup, against ~0.03 us and none from the cache. It
-- cannot go stale: the engine drops every game3 module at session end
-- (src/core/SessionLifecycle.lua), but every boot also builds a new mod Loader
-- (src/core/Game3.lua), which runs main.lua again and loads this file afresh, so
-- each session starts with an empty cache. (A mod has no `package` table, so the
-- cache cannot check package.loaded itself.) A failed lookup is never cached.
-- cacheModules(false) turns it off and clears it.
local moduleCache, cacheModules = {}, true

function EnginePatch.cacheModules(enabled)
  cacheModules = enabled and true or false
  if not cacheModules then moduleCache = {} end
end

local function loadModule(path)
  if cacheModules then
    local cached = moduleCache[path]
    if cached then return cached end
  end
  local ok, mod = pcall(require, path)
  if not ok then return nil, mod end
  if cacheModules then moduleCache[path] = mod or nil end
  return mod
end

--- The running game's Gen 3 layout: "rse" (Ruby / Sapphire / Emerald),
--- "frlg" (FireRed / LeafGreen), or nil when it is not a Gen 3 game.
function EnginePatch.layoutName()
  local GameVersion = loadModule(EnginePatch.READONLY.layout.mod)
  if not GameVersion then return nil end
  local ok, id = pcall(GameVersion.get)
  if not ok then return nil end
  local okL, layout = pcall(GameVersion.layout, id)
  if okL and (layout == "rse" or layout == "frlg") then return layout end
  return nil
end

--- The running game's id ("firered", "emerald" ...), or nil.
function EnginePatch.gameId()
  local GameVersion = loadModule(EnginePatch.READONLY.gameVersionGet.mod)
  local ok, id = pcall(function() return GameVersion.get() end)
  return ok and id or nil
end

--- True on Ruby / Sapphire / Emerald (layout "rse").
function EnginePatch.isRse()
  return EnginePatch.layoutName() == "rse"
end

--- True on any game this mod runs on: Ruby / Sapphire / Emerald and FireRed /
--- LeafGreen. They share the game3 modules every patch here touches (the
--- encounter rules differ per layout but expose the same Encounters API --
--- see EnginePatch.rollSweetScent), so one install path serves all five.
--- main.lua calls this before EnginePatch.probe()/install().
function EnginePatch.isSupported()
  return EnginePatch.layoutName() ~= nil
end

--- Checks every target + readonly entry resolves to a function, without
--- installing anything. Used by install() and reused verbatim by the probe
--- test so the two can never check different things.
function EnginePatch.probe()
  local missing = {}
  local function check(list)
    for name, spec in pairs(list) do
      local mod, err = loadModule(spec.mod)
      if not mod then
        missing[#missing + 1] = name .. " (" .. spec.mod .. " did not load: " .. tostring(err) .. ")"
      elseif spec.kind == "data" then
        -- The one exception to "every probed entry is a callable" (see
        -- TARGETS/READONLY comments on the entries that opt into this) --
        -- a data field just needs to exist, not be a function.
        if mod[spec.field] == nil then
          missing[#missing + 1] = name .. " (" .. spec.mod .. "." .. spec.field .. " is nil, expected a data field)"
        end
      elseif type(mod[spec.field]) ~= "function" then
        missing[#missing + 1] = name .. " (" .. spec.mod .. "." .. spec.field .. " is "
          .. type(mod[spec.field]) .. ", expected function)"
      end
    end
  end
  check(EnginePatch.TARGETS)
  check(EnginePatch.READONLY)
  return #missing == 0, missing
end

-- The mod's log, kept by install() so the wraps built later (the wild double, the herd) can
-- report a failure in the mod's log file; stdout before install / without one.
local modLog = nil
local function logWarn(fmt, ...)
  if modLog and modLog.warn and pcall(modLog.warn, modLog, fmt, ...) then return end
  print(string.format(fmt, ...))
end
EnginePatch._logWarn = logWarn

local function safeCall(log, label, fn, ...)
  local ok, a, b, c = pcall(fn, ...)
  if not ok then
    log:warn("[wilds_of_hoenn] %s wrapper error (falling back to engine behaviour): %s",
      label, tostring(a))
    return nil
  end
  return a, b, c
end

--- Installs every wrap. `hooks` is a table of callbacks this mod supplies:
---   hooks.collectActors(actors)       -- append our wild-mon actors
---   hooks.blocks(tx, ty, exceptId, elevation) -> true/false
---   hooks.followerTick(game)          -- run after the real Follower.update
---   hooks.messageDraw()               -- run after Message.draw (portraits)
---   hooks.interact(game) -> true       -- run BEFORE Field.interact; true = handled
---   hooks.partyMenuUpdate(PartyMenu)   -- run after PartyMenu.update (role rows)
---   hooks.partyMenuInput(PartyMenu, input) -> true  -- run BEFORE PartyMenu.handleInput; true = consumed
---   hooks.fromMenu(label, ctx) -> res  -- first say on a party-menu field-move row
--- install() does nothing destructive until probe() has already passed;
--- main.lua is expected to call probe() first and only call install() when
--- it returns true.
function EnginePatch.install(hooks, log)
  if EnginePatch._installed then return true end
  modLog = log
  local ok, missing = EnginePatch.probe()
  if not ok then
    return false, missing
  end

  local originals = {}

  local FieldEffects = loadModule(EnginePatch.TARGETS.collectActors.mod)
  originals.collectActors = FieldEffects.collectActors
  -- field_view passes the camera (top-left, world px): handed on to the engine and to
  -- our hook, which skips wild Pokemon outside the view (EnginePatch.viewSize)
  FieldEffects.collectActors = function(actors, camX, camY, ...)
    originals.collectActors(actors, camX, camY, ...)
    if hooks.collectActors then
      safeCall(log, "collectActors", hooks.collectActors, actors, camX, camY)
    end
  end

  local Objects = loadModule(EnginePatch.TARGETS.blocks.mod)
  originals.blocks = Objects.blocks
  Objects.blocks = function(tx, ty, exceptLocalId, elevation)
    if originals.blocks(tx, ty, exceptLocalId, elevation) then return true end
    if hooks.blocks then
      local blocked = safeCall(log, "blocks", hooks.blocks, tx, ty, exceptLocalId, elevation)
      if blocked then return true end
    end
    return false
  end

  local Follower = loadModule(EnginePatch.TARGETS.followerUpdate.mod)
  originals.followerUpdate = Follower.update
  Follower.update = function(game)
    originals.followerUpdate(game)
    if hooks.followerTick then
      safeCall(log, "followerTick", hooks.followerTick, game)
    end
  end

  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  originals.messageDraw = Message.draw
  Message.draw = function(...)
    local a, b, c = originals.messageDraw(...)
    if hooks.messageDraw then safeCall(log, "messageDraw", hooks.messageDraw) end
    return a, b, c
  end

  local Field = loadModule(EnginePatch.TARGETS.interact.mod)
  originals.interact = Field.interact
  Field.interact = function(game, ...)
    if hooks.interact then
      local handled = safeCall(log, "interact", hooks.interact, game)
      if handled then return true end
    end
    return originals.interact(game, ...)
  end

  local PartyMenu = loadModule(EnginePatch.TARGETS.partyMenuUpdate.mod)
  originals.partyMenuUpdate = PartyMenu.update
  PartyMenu.update = function(...)
    local a, b, c = originals.partyMenuUpdate(...)
    if hooks.partyMenuUpdate then safeCall(log, "partyMenuUpdate", hooks.partyMenuUpdate, PartyMenu) end
    return a, b, c
  end

  -- party_menu.lua:1514 PartyMenu.handleInput(input) reads the buttons (hud.lua calls
  -- it with the frame's input). The ROLE row opens a submenu of our own, so this
  -- wrap sees A / B first and may consume them (lib/party_roles.lua onInput). Not
  -- a probed target: without it the ROLE submenu just never opens.
  originals.partyMenuInput = PartyMenu.handleInput
  if type(originals.partyMenuInput) == "function" then
    PartyMenu.handleInput = function(input, ...)
      if hooks.partyMenuInput then
        local consumed = safeCall(log, "partyMenuInput", hooks.partyMenuInput, PartyMenu, input)
        if consumed then return end
      end
      return originals.partyMenuInput(input, ...)
    end
  end

  -- field_effects.lua:1940 FieldEffects.drawBehind(camX, camY) paints what lies under
  -- the field's sprites (reflections, the Surf blob, ripples). Our wild Pokemon and the
  -- follower are not Objects, so the engine never reflects them: the hook draws their
  -- reflections FIRST, so the engine's own reflections, blob and ripples go over them.
  -- Not a probed target: without it they simply have no reflection.
  originals.drawBehind = FieldEffects.drawBehind
  if type(originals.drawBehind) == "function" then
    FieldEffects.drawBehind = function(camX, camY, ...)
      if hooks.drawBehind then safeCall(log, "drawBehind", hooks.drawBehind, camX or 0, camY or 0) end
      return originals.drawBehind(camX, camY, ...)
    end
  end

  -- field.lua:1508 Field.finishSweetScent(payload): Sweet Scent used from the party menu,
  -- once its animation is over -- the engine rolls and starts a wild battle at once. The
  -- hook runs first and returns true when it handled it (the visible spawns call wild
  -- Pokemon over instead); anything else -- or an error -- runs the engine's own.
  -- Not a probed target: without it Sweet Scent stays vanilla.
  local FieldSS = loadModule(EnginePatch.TARGETS.interact.mod)
  originals.finishSweetScent = FieldSS and FieldSS.finishSweetScent
  if type(originals.finishSweetScent) == "function" then
    FieldSS.finishSweetScent = function(payload, ...)
      if hooks.sweetScent and safeCall(log, "sweetScent", hooks.sweetScent, payload) == true then
        -- The engine keeps the field locked through Sweet Scent and releases it in its own
        -- battle / fail-message paths (gen1recomp 6ef00a7b; it used to unlock before this
        -- call), so a call we handle has to let go of it here, or the player cannot move.
        FieldSS.locked = false
        return
      end
      return originals.finishSweetScent(payload, ...)
    end
  end

  -- field.lua:2073 Field.flyTo(section, mon, info): Fly chosen from the party menu, once
  -- the region map gave a destination (RSE and FRLG both call it through the Field table).
  -- The engine passes the Pokemon that used Fly to its ShowMon cut-in only and keeps it
  -- nowhere, so the hook notes it first (lib/fly_mount.lua). Not a probed target:
  -- without it the mount falls back to the first party Pokemon that knows Fly.
  local FieldFly = loadModule(EnginePatch.TARGETS.interact.mod)
  originals.flyTo = FieldFly and FieldFly.flyTo
  if type(originals.flyTo) == "function" then
    FieldFly.flyTo = function(section, mon, ...)
      if hooks.flyStarted then safeCall(log, "flyStarted", hooks.flyStarted, mon) end
      return originals.flyTo(section, mon, ...)
    end
  end

  -- Follower.lua:83 Follower.actor(): the partner's field actor, read by the flat view and by
  -- a 3D pipeline that draws the actors itself (Papermon stands it up as a panel at its x, y).
  -- hooks.followerActor(actor) may hand back another to draw in its place (lib/
  -- follower_adapter.lua panelActor: moved back by its spacing there). Not a probed target:
  -- without it the engine's actor is used as is.
  local FollowerMod = loadModule(EnginePatch.TARGETS.followerUpdate.mod)
  originals.followerActor = FollowerMod and FollowerMod.actor
  if type(originals.followerActor) == "function" and hooks.followerActor then
    FollowerMod.actor = function(...)
      local a = originals.followerActor(...)
      if type(a) ~= "table" then return a end
      local b = safeCall(log, "followerActor", hooks.followerActor, a)
      if type(b) == "table" then return b end
      return a
    end
  end

  -- field_effects.lua:2271 FieldEffects.drawFront(camX, camY, playerPy) paints the Fly
  -- cutscene's black bird (a local draw_bird, over every actor). While our own mount
  -- stands in for it (hooks.flyMountActive), each fly_out / fly_in bird is marked
  -- `invisible` for the call -- draw_bird's own early return -- and put back right after,
  -- so the bird's motion and timing (bird_step) stay the engine's. Not a probed target:
  -- without it the black bird is drawn as always.
  originals.drawFront = FieldEffects.drawFront
  if type(originals.drawFront) == "function" then
    local hidden = {}
    FieldEffects.drawFront = function(camX, camY, ...)
      local anims = FieldEffects._anims
      local hide = hooks.flyMountActive and type(anims) == "table"
        and safeCall(log, "flyMountActive", hooks.flyMountActive) == true
      if not hide then return originals.drawFront(camX, camY, ...) end
      local n = 0
      for i = 1, #anims do
        local a = anims[i]
        local b = type(a) == "table" and (a.kind == "fly_out" or a.kind == "fly_in") and a.bird
        if type(b) == "table" and not b.invisible then
          b.invisible = true
          n = n + 1
          hidden[n] = b
        end
      end
      local ok, r1, r2 = pcall(originals.drawFront, camX, camY, ...)
      for i = 1, n do
        if hidden[i].invisible == true then hidden[i].invisible = nil end
        hidden[i] = nil
      end
      if not ok then error(r1, 0) end
      return r1, r2
    end
  end

  -- option_rows.lua Rows.group(rows, openPage): builds the game's top OPTIONS page (all
  -- five Gen 3 games). The hook returns ONE extra row (the VIVID WORLDS entry, opening a
  -- page of this mod's options); it gets `openPage`, which the engine's own
  -- `ui.options.rows` hook never hands a mod -- so a single expandable entry needs this
  -- wrap. Not a probed target: without it the options stay in the Mods menu only.
  local OptionRows = loadModule("src.ui.game3.option_rows")
  originals.optionsGroup = OptionRows and OptionRows.group
  if type(originals.optionsGroup) == "function" then
    OptionRows.group = function(rows, openPage, ...)
      local view = originals.optionsGroup(rows, openPage, ...)
      if hooks.optionsRow and type(view) == "table" and type(openPage) == "function" then
        local row = safeCall(log, "optionsRow", hooks.optionsRow, openPage)
        if type(row) == "table" then view[#view + 1] = row end
      end
      return view
    end
  end

  local FieldMoves = loadModule(EnginePatch.TARGETS.fieldMovesFromMenu.mod)
  originals.fromMenu = FieldMoves.fromMenu
  FieldMoves.fromMenu = function(label, ctx, ...)
    if hooks.fromMenu then
      local res = safeCall(log, "fromMenu", hooks.fromMenu, label, ctx)
      if res then return res end
    end
    return originals.fromMenu(label, ctx, ...)
  end

  EnginePatch._originals = originals
  EnginePatch._installed = true
  return true
end

--- Restores every wrapped function to what it was before install(). Safe to
--- call when not installed (no-op). Used by hot reload and tests.
function EnginePatch.uninstall()
  if not EnginePatch._installed then return end
  local originals = EnginePatch._originals

  local FieldEffects = loadModule(EnginePatch.TARGETS.collectActors.mod)
  if FieldEffects and originals.collectActors then
    FieldEffects.collectActors = originals.collectActors
  end
  if FieldEffects and originals.drawBehind then
    FieldEffects.drawBehind = originals.drawBehind
  end
  if FieldEffects and originals.drawFront then
    FieldEffects.drawFront = originals.drawFront
  end

  local Objects = loadModule(EnginePatch.TARGETS.blocks.mod)
  if Objects and originals.blocks then
    Objects.blocks = originals.blocks
  end

  local Follower = loadModule(EnginePatch.TARGETS.followerUpdate.mod)
  if Follower and originals.followerUpdate then
    Follower.update = originals.followerUpdate
  end
  if Follower and originals.followerActor then
    Follower.actor = originals.followerActor
  end

  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  if Message and originals.messageDraw then
    Message.draw = originals.messageDraw
  end

  local Field = loadModule(EnginePatch.TARGETS.interact.mod)
  if Field and originals.interact then
    Field.interact = originals.interact
  end
  if Field and originals.finishSweetScent then
    Field.finishSweetScent = originals.finishSweetScent
  end
  if Field and originals.flyTo then
    Field.flyTo = originals.flyTo
  end

  local OptionRows = loadModule("src.ui.game3.option_rows")
  if OptionRows and originals.optionsGroup then
    OptionRows.group = originals.optionsGroup
  end

  local PartyMenu = loadModule(EnginePatch.TARGETS.partyMenuUpdate.mod)
  if PartyMenu and originals.partyMenuInput then
    PartyMenu.handleInput = originals.partyMenuInput
  end
  if PartyMenu and originals.partyMenuUpdate then
    PartyMenu.update = originals.partyMenuUpdate
  end

  local FieldMoves = loadModule(EnginePatch.TARGETS.fieldMovesFromMenu.mod)
  if FieldMoves and originals.fromMenu then
    FieldMoves.fromMenu = originals.fromMenu
  end

  EnginePatch._originals = {}
  EnginePatch._installed = false
end

--- Message.isOpen(): true while any dialogue box is up. Never throws.
function EnginePatch.isMessageOpen()
  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  if not Message then return false end
  local ok, open = pcall(Message.isOpen)
  return ok and open == true
end

--- Message.show(text, opts): the engine's own dialogue box (typewriter text,
--- A/B handling and input capture come with it). Returns true on success.
function EnginePatch.showMessage(text, opts)
  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  if not Message then return false end
  return (pcall(Message.show, text, opts))
end

--- Chrome.dialogueWindow() as { left, top, width, height } in 8px tiles, or
--- nil when unavailable.
function EnginePatch.dialogueWindow()
  local Chrome = loadModule(EnginePatch.READONLY.dialogueWindow.mod)
  if not Chrome then return nil end
  local ok, left, top, width, height = pcall(Chrome.dialogueWindow)
  if not ok or type(left) ~= "number" or type(top) ~= "number" then return nil end
  return { left = left, top = top, width = width, height = height }
end

--- Collision.canEnter through the same "this is only a probe" flag
--- EnginePatch.canEnter sets, but keeping its REASON ("bounds" | "tile" |
--- "elevation" | "entity" | "water"). The flag matters: our own `blocks`
--- hook must not mistake a probe for the player bumping into a wild Pokemon.
function EnginePatch.canEnterWhy(game, tx, ty, opts)
  local Collision = EnginePatch.collision()
  if not Collision then return false, "unavailable" end
  EnginePatch._probingCanEnter = true
  local ok, enter, why = pcall(Collision.canEnter, game, tx, ty, opts)
  EnginePatch._probingCanEnter = false
  if not ok then return false, "error" end
  return enter == true, why
end

local badgeCtx = {} -- what hmUsable hands the engine's badge test (one table, reused)
--- Can the player use this field move (a badge key: "SURF", "CUT",
--- "ROCK_SMASH", "STRENGTH") right now: badge owned AND a party Pokemon that
--- knows the move. Fails OPEN -- anything unreadable counts as usable -- so a
--- changed engine can only make reachability more generous, never hide
--- every waterway.
function EnginePatch.hmUsable(key)
  local FieldMoves = loadModule(EnginePatch.READONLY.partyMoveUser.mod)
  if not FieldMoves then return true end
  local Space = loadModule("src.core.game3.scripting.space")
  if not (Space and Space.store) then return true end
  badgeCtx.store = Space.store
  local okB, badge = pcall(FieldMoves.hasBadge, badgeCtx, key)
  if not okB then return true end
  if not badge then return false end
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local okS, session = pcall(Runtime and Runtime.getSession)
  if not (okS and type(session) == "table" and type(session.party) == "table") then return true end
  local okM, mon = pcall(FieldMoves.partyMoveUser, session.party, key)
  if not okM then return true end
  return mon ~= nil
end

--- Where a reachability flood fill starts: the player's cell and the state
--- they are in ({ surfing, elev }), or nil without a loaded field.
function EnginePatch.reachStart()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player or type(Player.cellX) ~= "number" or type(Player.cellY) ~= "number" then
    return nil
  end
  return {
    x = Player.cellX, y = Player.cellY,
    state = { surfing = Player.surfing == true or Player.underwater == true,
              elev = Player.currentElevation },
  }
end

local REACH_DELTA = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
-- event-object graphics that are obstacles until the matching field move can
-- be used (field_moves.lua GFX_IDS name -> badge key)
local OBSTACLE_MOVE = { CUT_TREE = "CUT", ROCK_SMASH_ROCK = "ROCK_SMASH", PUSHABLE_BOULDER = "STRENGTH" }

--- The `move` function for lib/reachability.lua: where does one step from
--- (x, y) in `state` ({ surfing, elev }) take the player, per the engine's
--- own rules. Walking uses Collision.canEnter with the player's elevation,
--- a ledge becomes the hop to its landing cell (one-way), water is a wall to a
--- walker (Surf plays no part: the area limits LAND spawns only, water Pokemon spawn
--- everywhere; a player already surfing floods on through the water and its shores),
--- and an object in the way (NPC, item ball)
--- does not count as a wall -- except a Cut tree / smashable rock / boulder
--- whose move the player cannot use yet. Returns nil when the engine's
--- collision module is unavailable.
function EnginePatch.reachMover(game)
  local Collision = EnginePatch.collision()
  if not Collision then return nil end
  local obstacleGfx = {}
  local FieldMoves = loadModule(EnginePatch.READONLY.partyMoveUser.mod)
  if FieldMoves and FieldMoves.GFX_IDS then
    for name, move in pairs(OBSTACLE_MOVE) do
      local okG, id = pcall(function() return FieldMoves.GFX_IDS[name] end)
      if okG and id and not EnginePatch.hmUsable(move) then obstacleGfx[id] = true end
    end
  end
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)

  local function obstacleAt(tx, ty)
    if not (Objects and Objects.at) then return false end
    local okO, obj = pcall(Objects.at, tx, ty)
    if not (okO and type(obj) == "table") then return false end
    local def = type(obj.def) == "table" and obj.def or {}
    local gfx = obj.graphicsId or obj.gfx or def.graphicsId or def.gfx
    return gfx ~= nil and obstacleGfx[gfx] == true
  end

  local function terrainOpen(tx, ty, surfing)
    local okW, water = pcall(Collision.isWater, tx, ty)
    local okK, walkable = pcall(Collision.isWalkable, tx, ty)
    if not (okW and okK) then return false end
    if surfing then return water or walkable end
    return (not water) and walkable
  end

  local function nextElevation(state, tx, ty, fromX, fromY)
    local cur = state and state.elev
    if Collision.nextElevation then
      local okE, elev = pcall(Collision.nextElevation, Collision._mapDef, cur or 0, tx, ty, fromX, fromY)
      if okE and elev ~= nil then return elev end
    end
    return cur
  end

  -- The flood fill calls this four times per cell (a big route: ~1800 cells), so it
  -- builds nothing per call: one canEnter opts table, refilled (canEnter reads it at
  -- once), and one shared, read-only state table per (surfing, elevation) pair.
  local states = {}
  local function stateOf(surfing, elev)
    local k = (elev or -1) * 2 + (surfing and 1 or 0)
    local st = states[k]
    if not st then
      st = { surfing = surfing, elev = elev }
      states[k] = st
    end
    return st
  end
  local opts = {}

  return function(x, y, dir, state)
    local delta = REACH_DELTA[dir]
    if not delta then return nil end
    local surfing = state and state.surfing == true
    local elev = state and state.elev

    if not surfing and Collision.ledgeLanding then
      local okL, lx, ly = pcall(Collision.ledgeLanding, game, x, y, dir)
      if okL and lx then
        return lx, ly, stateOf(false, nextElevation(state, lx, ly, x, y))
      end
    end

    local tx, ty = x + delta[1], y + delta[2]
    opts.fromX, opts.fromY, opts.dir, opts.surfing, opts.elevation = x, y, dir, surfing, elev
    local ok, why = EnginePatch.canEnterWhy(game, tx, ty, opts)
    if not ok and why == "entity" and not obstacleAt(tx, ty) and terrainOpen(tx, ty, surfing) then
      ok = true
    end
    if not ok then return nil end

    local okW, water = pcall(Collision.isWater, tx, ty)
    return tx, ty, stateOf(okW and water == true, nextElevation(state, tx, ty, x, y))
  end
end

local FINGERPRINT_MOVES = { CUT = 1, ROCK_SMASH = 2, STRENGTH = 4 }

--- A number that changes whenever the reachable area could have (lib/spawn_manager.lua
--- re-measures only then): which of Cut / Rock Smash / Strength are usable, and where
--- every Cut tree, smashable rock and pushable boulder still on the map stands.
--- Arithmetic only, no garbage, cheap enough to take every second. nil when the
--- engine does not expose its object list (Objects._order / _byId) -- the caller then
--- falls back to re-measuring on a timer.
function EnginePatch.reachFingerprint()
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)
  local order, byId = Objects and Objects._order, Objects and Objects._byId
  if type(order) ~= "table" or type(byId) ~= "table" then return nil end
  local h = 0
  for move, bit in pairs(FINGERPRINT_MOVES) do
    if EnginePatch.hmUsable(move) then h = h + bit end
  end
  local FieldMoves = loadModule(EnginePatch.READONLY.partyMoveUser.mod)
  local ids = FieldMoves and FieldMoves.GFX_IDS
  if type(ids) ~= "table" then return h end
  local tree, rock, boulder = ids.CUT_TREE, ids.ROCK_SMASH_ROCK, ids.PUSHABLE_BOULDER
  for i = 1, #order do
    local eo = byId[order[i]]
    if type(eo) == "table" and eo.visible and not eo.hidden then
      local def = type(eo.def) == "table" and eo.def or nil
      local gfx = eo.graphicsId or eo.gfx or (def and (def.graphicsId or def.gfx))
      if gfx ~= nil and (gfx == tree or gfx == rock or gfx == boulder) then
        local x = tonumber(eo.moving and eo.targetX or eo.cellX) or 0
        local y = tonumber(eo.moving and eo.targetY or eo.cellY) or 0
        h = (h * 31 + i * 1009 + x * 7919 + y * 104729) % 2147483647
      end
    end
  end
  return h
end

--- Whether nothing else owns the player right now, mirroring the checks at
--- the top of Field.interact (field running and unlocked, no script, message,
--- menu, fade or battle up, the player standing still). Any engine piece that
--- is missing counts as "not blocking", except a field that is not running.
function EnginePatch.canStartInteraction()
  local Field = loadModule(EnginePatch.TARGETS.interact.mod)
  if not Field or not Field.running or Field.locked then return false end
  local Hud = loadModule(EnginePatch.READONLY.hudBusy.mod)
  if Hud then
    local ok, busy = pcall(Hud.busy)
    if not ok or busy then return false end
  end
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if Runtime and Runtime.uiBusy then
    local ok, busy = pcall(Runtime.uiBusy)
    if not ok or busy then return false end
  end
  local Space = loadModule("src.core.game3.scripting.space")
  if Space and Space.vm and Space.vm.isRunning then
    local ok, running = pcall(Space.vm.isRunning, Space.vm)
    if not ok or running then return false end
  end
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player or Player.moving or Player.boulderPush then return false end
  return true
end

--- Sweet Scent found nothing: the engine's own text, shown as field.lua:1536 does
--- (Message.show(RomText.box(payload.failText))). Fail-soft.
function EnginePatch.sweetScentFail(payload)
  if type(payload) ~= "table" or not payload.failText then return false end
  local ok = pcall(function()
    local RomText = loadModule("src.core.game3.rom_text")
    local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
    local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
    local session = Runtime and Runtime.getSession and Runtime.getSession()
    Message.show(RomText.box(payload.failText), { session = session, done = function() Message.close() end })
  end)
  return ok
end

--- Sets the wild foe's stat stage `stat` (battle/state.lua stage table: attack, defense,
--- spAtk, spDef, speed, accuracy, evasion) in the battle that is running. Used for the
--- Sweet Scent lure's evasion -1. Returns whether it was set.
function EnginePatch.setFoeStage(stat, stage)
  local ok, set = pcall(function()
    local Battle = loadModule("src.core.game3.battle")
    local st = Battle and Battle.getState and Battle.getState()
    local foe = st and st.enemy
    if not (foe and type(foe.stages) == "table" and foe.stages[stat] ~= nil) then return false end
    foe.stages[stat] = math.max(-6, math.min(6, stage))
    return true
  end)
  return ok and set == true
end

--- The roaming legendary as the engine has it RIGHT NOW (roamer.lua Roamer.instance:
--- species, level, personality, IVs, its current hp / status / sleep, roamer = true), or
--- nil when there is none or it is no longer active (caught or defeated). A visible
--- roamer must battle with this, not the copy rolled when it appeared: the battle reads
--- hp / status from the encounter (battle/init.lua), so a stale copy would heal it.
function EnginePatch.roamerNow()
  local okR, Roamer = pcall(loadModule, "src.core.game3.roamer")
  if not (okR and type(Roamer) == "table" and Roamer.instance) then return nil end
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local ok, inst = pcall(function()
    local session = Runtime and Runtime.getSession and Runtime.getSession()
    if not (session and type(session.roamer) == "table" and session.roamer.active) then return nil end
    return Roamer.instance(session)
  end)
  return ok and type(inst) == "table" and inst or nil
end

--- True while something else owns the field: a script / cutscene running (Wally's
--- catching tutorial walks the player around), the field locked (a trainer who spotted
--- the player locks it for the whole approach -- trainer_sight.lua engage), a message,
--- menu or fade (Hud.busy), a warp, or the field not running at all. No wild battle may
--- start then, and wild Pokemon must not hold up scripted movement. Unlike
--- canStartInteraction it does not care whether the player is mid-step.
function EnginePatch.fieldBusy()
  local Field = loadModule(EnginePatch.TARGETS.interact.mod)
  if not Field or not Field.running or Field.locked then return true end
  local Space = loadModule("src.core.game3.scripting.space")
  if Space and Space.vm and Space.vm.isRunning then
    local ok, running = pcall(Space.vm.isRunning, Space.vm)
    if not ok or running then return true end
  end
  local Hud = loadModule(EnginePatch.READONLY.hudBusy.mod)
  if Hud then
    local ok, busy = pcall(Hud.busy)
    if not ok or busy then return true end
  end
  local Warp = loadModule("src.core.game3.warp")
  if Warp and Warp.isBusy then
    local ok, busy = pcall(Warp.isBusy)
    if ok and busy then return true end
  end
  return false
end

--- True while a step event is queued or running (step_events.lua StepEvents.busy: an egg
--- hatching -- its "Huh?" message, the scene, the nickname prompt -- poison damage, a
--- white-out ...) or the poison flash plays. The cart rolls no wild encounter on a step
--- that set one off; a visible wild Pokemon's battle waits for it too.
function EnginePatch.stepEventsBusy()
  local StepEvents = loadModule("src.core.game3.step_events")
  if not StepEvents then return false end
  if StepEvents.busy then
    local ok, busy = pcall(StepEvents.busy)
    if not ok or busy then return true end
  end
  if StepEvents.poisonEffectActive then
    local ok, busy = pcall(StepEvents.poisonEffectActive)
    if ok and busy then return true end
  end
  return false
end

--- True while a screen of the engine's own is up over the field (the start menu, the party,
--- the bag ...: Runtime.uiBusy); false when it cannot tell.
function EnginePatch.uiBusy()
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if Runtime and Runtime.uiBusy then
    local ok, busy = pcall(Runtime.uiBusy)
    return not ok or busy == true
  end
  return false
end

--- Is the game free for a wild battle to start right now: nothing owns the field
--- (fieldBusy: a script, a lock, a message, a choice, a menu, a fade, a warp), no step
--- event queued or running (stepEventsBusy: an egg hatching ...), no battle already on.
function EnginePatch.gameFree()
  if EnginePatch.fieldBusy() or EnginePatch.stepEventsBusy() then return false end
  return not EnginePatch.battleActive()
end

--- True while the field is not running normally on its own: a battle, a menu,
--- a message or a fade owns the screen. (Our own Field.lock does NOT count --
--- that is what a follower scene holds.) Used to drop a scene that something
--- else interrupted.
function EnginePatch.screenBusy()
  local Field = loadModule(EnginePatch.TARGETS.interact.mod)
  if not Field or not Field.running then return true end
  local Hud = loadModule(EnginePatch.READONLY.hudBusy.mod)
  if Hud then
    local ok, busy = pcall(Hud.busy)
    if not ok or busy then return true end
  end
  return false
end

local FACING_DELTA = { up = { 0, -1 }, down = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }

--- The follower npc when it stands still on the cell the player is facing,
--- else nil.
function EnginePatch.followerInFacingCell()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  local Follower = loadModule(EnginePatch.READONLY.followerAt.mod)
  if not (Player and Follower and Follower.at) then return nil end
  local d = FACING_DELTA[Player.facing]
  if not d or type(Player.cellX) ~= "number" or type(Player.cellY) ~= "number" then return nil end
  local ok, npc = pcall(Follower.at, nil, Player.cellX + d[1], Player.cellY + d[2])
  if ok and type(npc) == "table" and not npc.hidden then return npc end
  return nil
end

--- Choice.multi(options, defaultIdx, cb, layout). Returns true on success.
function EnginePatch.showChoice(options, defaultIdx, cb, layout)
  local Choice = loadModule(EnginePatch.READONLY.choiceMulti.mod)
  if not Choice then return false end
  return (pcall(Choice.multi, options, defaultIdx, cb, layout))
end

--- Is the engine's choice menu up (Choice.active is a live data field).
function EnginePatch.choiceActive()
  local Choice = loadModule(EnginePatch.READONLY.choiceMulti.mod)
  return Choice ~= nil and Choice.active == true
end

--- True once the open message has typed out its LAST page and is waiting for
--- the player (a menu can open under it now). The page fields are private to
--- message.lua; when they cannot be read, a waiting message counts as done.
function EnginePatch.messageOnLastPage()
  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  if not Message then return false end
  local ok, waiting = pcall(Message.isWaiting)
  if not (ok and waiting) then return false end
  local pages, page = Message._pages, Message._page
  if type(pages) == "table" and type(page) == "number" then return page >= #pages end
  return true
end

--- Closes a "stay" message (one opened with opts.stay), if one is up.
function EnginePatch.closeStayMessage()
  local Message = loadModule(EnginePatch.TARGETS.messageDraw.mod)
  if not Message then return false end
  local ok, closed = pcall(Message.closeStay)
  return ok and closed == true
end

local function pokemonFn(name)
  local Pokemon = EnginePatch.pokemon()
  return Pokemon and Pokemon[name], Pokemon
end

--- The mon's display name (nickname, else species name). Never nil.
function EnginePatch.displayName(mon)
  local fn = pokemonFn("displayName")
  if fn then
    local ok, name = pcall(fn, mon)
    if ok and type(name) == "string" and name ~= "" then return name end
  end
  return "POKeMON"
end

function EnginePatch.friendshipOf(mon)
  local fn = pokemonFn("friendshipOf")
  if fn then
    local ok, v = pcall(fn, mon)
    if ok and tonumber(v) then return tonumber(v) end
  end
  return tonumber(mon and (mon.friendship or mon.happiness)) or 0
end

--- Sets the mon's friendship (clamped to 0..255 by the engine). Returns the
--- new value.
function EnginePatch.setFriendship(mon, value)
  local fn = pokemonFn("setFriendship")
  if not fn then return EnginePatch.friendshipOf(mon) end
  local ok, v = pcall(fn, mon, value)
  return ok and tonumber(v) or EnginePatch.friendshipOf(mon)
end


--- Cures the Pokemon's status condition the way the engine's own medicine does
--- (item_use.lua clearStatus: status and the sleep counter back to nothing).
--- Returns true when there was something to cure.
function EnginePatch.clearStatus(mon)
  if type(mon) ~= "table" then return false end
  local had = mon.status ~= nil and mon.status ~= 0 and mon.status ~= "" or (tonumber(mon.sleep) or 0) > 0
  mon.status = nil
  mon.sleep = 0
  return had
end

--- BattleBridge.startWild is called directly, not wrapped -- we never need
--- to intercept other callers of it, only to call it ourselves with a full
--- encounter record (species, level, personality, ivs, roamer).
function EnginePatch.startWild(game, encounter, opts)
  local BattleBridge = loadModule(EnginePatch.TARGETS.startWild.mod)
  if not BattleBridge then return nil, "battle_bridge unavailable" end
  return BattleBridge.startWild(nil, game, encounter, opts)
end

-- ------- the mod's own wild double battle ------------------------------------------
-- Gen1Recomp forces every wild battle single (battle_bridge.lua:475, battle/init.lua:606).
-- For the length of ONE battle the functions below are wrapped (all module-table fields,
-- called through their tables), then put back in the battle's `done`:
--   battle/state.lua:307 State.new -- `double` forced on, so foe.party[2] becomes battler 3
--   battle/intro_seq.lua:636 IntroSeq.begin -- the wild intro's steps given ids for both foes
--     (and the player's second Pokemon); battler 3 starts dark and off screen like battler 1
--   IntroSeq.update -- battler 3 follows battler 1's slide-in / undarken
--   ui/game3/bag_menu.lua:285 BagMenu.battleUse / BagMenu.show (its onBattleUse) -- a Poke
--     Ball refused (our line, nothing used) while both foes stand; with one left it is noted
--   battle/catching.lua Catching.isBall -- the double's own turn step for that ball (init.lua
--     D.useBag, file-local: it uses the ball up and says the trainer blocked it) is recognised;
--   battle/battle_text.lua BattleText.get -- ...its three lines silenced;
--   Battle.update -- ...and once that step is over, the ball is thrown at the foe left: the
--     game's own catch (Catching.tryCatch + CatchSeq, the singles path's), phase "catching"
--   battle/catch_seq.lua CatchSeq.update -- a miss puts st.enemy back (the catch scene reads
--     st.enemy, so a ball at battler 3 has it stand in for the moment)
-- Both player Pokemon stay out to the end. Running: main.lua's battle.run hook.
local WD_MODS = {
  bridge = "src.core.game3.battle_bridge", battle = "src.core.game3.battle",
  state = "src.core.game3.battle.state", intro = "src.core.game3.battle.intro_seq",
  anim = "src.core.game3.battle.anim", ui = "src.core.game3.battle.ui",
  bag = "src.ui.game3.bag_menu", catching = "src.core.game3.battle.catching",
  catchseq = "src.core.game3.battle.catch_seq", text = "src.core.game3.battle.battle_text",
}
local wd = nil -- the special double running now: { st, pending, helper, refuse, orig, follow }

local function wdModules()
  local m = {}
  for k, path in pairs(WD_MODS) do
    m[k] = loadModule(path)
    if type(m[k]) ~= "table" then return nil end
  end
  return m
end

--- Can this engine run the mod's own wild double (every piece EnginePatch.startWildDouble
--- wraps or reads is there)?
function EnginePatch.wildDoubleSupported()
  local m = wdModules()
  if not m then return false end
  local need = {
    { m.bridge, "startWild" }, { m.battle, "update" }, { m.state, "new" }, { m.state, "isAlive" },
    { m.state, "battler" }, { m.intro, "begin" }, { m.intro, "update" }, { m.anim, "present" },
    { m.ui, "push" }, { m.ui, "pushTimed" }, { m.ui, "pushGated" },
    { m.bag, "battleUse" }, { m.bag, "show" }, { m.bag, "showMessage" },
    { m.catching, "isBall" }, { m.catching, "tryCatch" }, { m.catching, "playerSecretId" },
    { m.catchseq, "begin" }, { m.catchseq, "update" }, { m.catchseq, "result" }, { m.text, "get" },
  }
  for _, n in ipairs(need) do
    if type(n[1][n[2]]) ~= "function" then return false end
  end
  return true
end

--- Is the mod's own wild double running?
function EnginePatch.wildDoubleActive()
  return wd ~= nil
end

--- How many foes still stand in the mod's own wild double (nil when none is running, or
--- before its battle has opened).
function EnginePatch.wildDoubleFoes()
  local w = wd
  if not (w and w.st) then return nil end
  local S = loadModule(WD_MODS.state)
  if not S then return nil end
  return (S.isAlive(w.st, 1) and 1 or 0) + (S.isAlive(w.st, 3) and 1 or 0)
end

local function wdTeardown()
  local w = wd
  if not w then return end
  wd = nil
  for _, o in ipairs(w.orig) do o.t[o.k] = o.f end
end

local function wdWrap(w, t, k, make)
  local f = t[k]
  w.orig[#w.orig + 1] = { t = t, k = k, f = f }
  t[k] = make(f)
end

-- the ball the player threw at the last foe: its double turn step is over (the ball used up,
-- its lines silenced), so it flies now -- the game's own catch, as a wild single throws it
local function wdThrow(m, w)
  local c = w.catchNext
  w.catchNext, w.mute = nil, 0
  local st, S, B = w.st, m.state, m.battle
  local tid = w.helper.lastFoe({ [1] = S.isAlive(st, 1), [3] = S.isAlive(st, 3) })
  if not tid then return end
  local target = S.battler(st, tid)
  if tid ~= 1 then
    -- (the catch scene's text and the stored Pokemon read st.enemy: battler 3 stands in for it;
    -- battler 1 is down, so nothing is drawn twice)
    w.alias = st.enemy
    st.enemy = target
  end
  local session
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if Runtime and Runtime.getSession then
    local ok, s2 = pcall(Runtime.getSession)
    if ok then session = s2 end
  end
  local ad = B._adapter
  local rng = (ad and ad.rng and ad:rng()) or st.rng
  local caught, shakes = m.catching.tryCatch(c.itemId, target, st, session, rng)
  local Ui = m.ui
  m.catchseq.begin(st, c.itemId, caught, shakes, {
    -- (battle/init.lua catch_push)
    pushMsg = function(text, wait, o)
      if o then Ui.pushGated(text, o.gate, o.pause) elseif wait then Ui.pushTimed(text, wait) else Ui.push(text) end
    end,
    headless = false, session = session, target = tid,
  })
  B._phase = "catching"
end

--- Starts the mod's own wild double: `encs` = two wild encounters ({species, level,
--- personality, ivs, ...}, as for EnginePatch.startWild), `opts` = { done(result), refuse =
--- the bag's line for a Poke Ball thrown at two }, `helper` = lib/wild_double.lua. Returns
--- what BattleBridge.startWild returns, or nil, reason (nothing installed then).
function EnginePatch.startWildDouble(game, encs, opts, helper)
  opts = opts or {}
  if wd then return nil, "a double is already running" end
  if type(encs) ~= "table" or #encs < 2 or not helper then return nil, "two encounters needed" end
  if not EnginePatch.wildDoubleSupported() then return nil, "unsupported engine" end
  local m = wdModules()
  local ids = EnginePatch.trainerIds()
  local session
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if Runtime and Runtime.getSession then
    local ok, s = pcall(Runtime.getSession)
    if ok then session = s end
  end
  local party = {}
  for i, enc in ipairs(encs) do
    local e = {}
    for k, v in pairs(enc) do e[k] = v end
    if i > 1 then
      -- the engine stamps the player's ids and rolls the held item for the first foe only
      if ids then
        e.otId = ids.otId
        local okS, sid = pcall(m.catching.playerSecretId, session)
        e.otSecretId = okS and sid or ids.otSecretId
      end
      if e.item == nil and EnginePatch.layoutName() == "rse" then e.item = EnginePatch.wildHeldItem(e.species) end
    end
    party[i] = e
  end
  -- (no species on the container: the engine takes foe.party[1] as battler 1 then)
  local foe = { party = party, level = party[1].level }
  local w = { pending = true, helper = helper, refuse = opts.refuse, orig = {} }
  wd = w
  local B, S, I, A, G, C = m.battle, m.state, m.intro, m.anim, m.bag, m.catching
  wdWrap(w, S, "new", function(orig)
    return function(o, ...)
      if wd == w and w.pending and type(o) == "table" and o.wild and type(o.foeParty) == "table"
          and #o.foeParty >= 2 then
        w.pending = false
        o.double = true
        local st = orig(o, ...)
        w.st = st
        return st
      end
      local st = orig(o, ...)
      -- another battle built after ours (ours ended without its `done`: a soft reset, a
      -- checkpoint restored mid-battle): our wraps come off before they touch it
      if wd == w and w.st and st ~= w.st then wdTeardown() end
      return st
    end
  end)
  wdWrap(w, I, "begin", function(orig)
    return function(st, ...)
      local r = orig(st, ...)
      if wd == w and r and st ~= nil and st == w.st and st.double then
        pcall(function()
          local foeIds, plIds = {}, { 0 }
          for _, id in ipairs({ 1, 3 }) do if S.isAlive(st, id) then foeIds[#foeIds + 1] = id end end
          if S.isAlive(st, 2) then plIds[2] = 2 end
          helper.patchIntroSteps(I._steps, foeIds, plIds)
          local p3 = A.present(3)
          if p3 then p3.visible, p3.ox, p3.darken = true, -240, 10 / 16 end
          w.follow = true
        end)
      end
      return r
    end
  end)
  wdWrap(w, I, "update", function(orig)
    return function(...)
      local r = orig(...)
      if wd == w and w.follow then
        -- battler 3 slides in and lights up with battler 1 (the wild intro moves only that one)
        local p1, p3 = A.present(1), A.present(3)
        if p1 and p3 then
          p3.ox, p3.darken = p1.ox, p1.darken
          if (p1.ox or 0) == 0 and (p1.darken or 0) == 0 then w.follow = false end
        else
          w.follow = false
        end
      end
      return r
    end
  end)
  wdWrap(w, G, "battleUse", function(orig)
    return function(itemId, ...)
      local st = w.st
      if wd == w and st and B._st == st and st.double and C.isBall(itemId)
          and S.isAlive(st, 1) and S.isAlive(st, 3) then
        G.showMessage(w.refuse or "There are two POKéMON! There's no clear shot!")
        return
      end
      return orig(itemId, ...)
    end
  end)
  -- (another mod's bag screen may hand the battle its pick without BagMenu.battleUse: the
  -- battle's own callback, ui.lua open_battle_bag's onBattleUse, refuses it too -- the
  -- battle message box says it and the command menu comes back, as Ui.refuseItems does)
  wdWrap(w, G, "show", function(orig)
    return function(bag, sopts, ...)
      local st = w.st
      if wd == w and st and B._st == st and type(sopts) == "table" and type(sopts.onBattleUse) == "function" then
        local cb = sopts.onBattleUse
        sopts.onBattleUse = function(itemId, ...)
          if wd == w and st.double and itemId ~= nil and C.isBall(itemId) then
            local foes = (S.isAlive(st, 1) and 1 or 0) + (S.isAlive(st, 3) and 1 or 0)
            if helper.ballRule(foes) == "refuse" then
              local Ui = m.ui
              Ui._selCmd, Ui._selReturn, Ui._mode = nil, "menu", "selmsg"
              Ui.push(w.refuse or "There are two POKéMON! There's no clear shot!")
              return
            end
            w.armed = itemId -- (one foe left: this ball is thrown at it, in its turn)
          end
          return cb(itemId, ...)
        end
      end
      return orig(bag, sopts, ...)
    end
  end)
  local CS, T = m.catchseq, m.text
  wdWrap(w, C, "isBall", function(orig)
    return function(id, ...)
      local r = orig(id, ...)
      if r and wd == w and w.armed ~= nil and id == w.armed and w.st and B._st == w.st and B._phase == "actions" then
        -- the double's turn step for our ball (D.useBag): it uses the ball up; its lines go
        -- quiet, and the ball is thrown once the step is over (Battle.update below)
        w.armed, w.catchNext, w.mute = nil, { itemId = id }, 3
      end
      return r
    end
  end)
  wdWrap(w, T, "get", function(orig)
    return function(id, ...)
      if wd == w and (w.mute or 0) > 0 and helper.BLOCKED_BALL_TEXT[id] then
        w.mute = w.mute - 1
        return ""
      end
      return orig(id, ...)
    end
  end)
  wdWrap(w, B, "update", function(orig)
    return function(...)
      local st = w.st
      if wd == w and st and B._st == st and w.catchNext and B._phase == "actions" then
        local ok, err = pcall(wdThrow, m, w)
        if not ok then logWarn("[wilds_of_hoenn] wild double: %s", tostring(err)) end
      end
      return orig(...)
    end
  end)
  wdWrap(w, CS, "update", function(orig)
    return function(...)
      local done = orig(...)
      if done and wd == w and w.alias and CS.result() ~= "catch" then
        w.st.enemy, w.alias = w.alias, nil -- (missed: battler 1 back in its place)
      end
      return done
    end
  end)
  local userDone = opts.done
  local o = {
    done = function(result)
      if wd == w then wdTeardown() end
      if userDone then return userDone(result) end
    end,
    wildsOfHoenn = true, speciesLocked = true,
  }
  local ok, a, b = pcall(m.bridge.startWild, nil, game, foe, o)
  if not ok or not a then
    if wd == w then wdTeardown() end
    return nil, ok and b or a
  end
  return a, b
end

--- Takes the special double's wraps off (a battle that ended without its `done`).
function EnginePatch.endWildDouble()
  wdTeardown()
end

-- ------- the mod's own herd battle -----------------------------------------------------
-- A wild group's leader is fought in a plain wild single; the rest of its group stands behind
-- it, watching (lib/wild_herd.lua). For the length of ONE battle (put back in its `done`):
--   battle/state.lua State.new -- its state noted (our wild battle's, not another one)
--   battle/intro_seq.lua IntroSeq.begin -- "Wild X appeared!" becomes the group's line; the
--     group's boost is added to the intro's end (cheer, a wait, "power rose")
--   battle/intro_seq.lua IntroSeq.update -- the leader's stat stages go up, one per member, as
--     the intro reaches that point, and the stat-up animation (Anim.launchGeneral) plays on it
--   battle/anim.lua Anim.drawParticles -- the singles draw (battle/ui.lua Ui.draw) calls it for
--     z 0..99 just before it draws the foe: the others are drawn there, behind it, sliding in
--     and lighting up with it (its presentation's ox / darken), with the engine's own front
--     pics (Ui.sidePic: a sprite mod's art too) on their feet line (Ui.battlerSpriteCenter)
local WH_MODS = {
  bridge = "src.core.game3.battle_bridge", battle = "src.core.game3.battle",
  state = "src.core.game3.battle.state", intro = "src.core.game3.battle.intro_seq",
  anim = "src.core.game3.battle.anim", ui = "src.core.game3.battle.ui",
  pokemon = "src.core.game3.pokemon",
}
local wh = nil -- the herd battle running now: { st, pending, herd, orig }

local function whModules()
  local m = {}
  for k, path in pairs(WH_MODS) do
    m[k] = loadModule(path)
    if type(m[k]) ~= "table" then return nil end
  end
  return m
end

--- Can this engine run the mod's own herd battle (every piece EnginePatch.startWildHerd wraps
--- or reads is there)?
function EnginePatch.wildHerdSupported()
  local m = whModules()
  if not m then return false end
  local need = {
    { m.bridge, "startWild" }, { m.state, "new" }, { m.state, "displayName" }, { m.intro, "begin" }, { m.intro, "update" },
    { m.intro, "introText" }, { m.anim, "present" }, { m.anim, "drawParticles" },
    { m.ui, "sidePic" }, { m.ui, "battlerSpriteCenter" }, { m.pokemon, "picSpecies" },
    { m.anim, "preloadPack" },
  }
  for _, n in ipairs(need) do
    if type(n[1][n[2]]) ~= "function" then return false end
  end
  return true
end

--- Is the mod's own herd battle running?
function EnginePatch.wildHerdActive()
  return wh ~= nil
end

local function whTeardown()
  local w = wh
  if not w then return end
  wh = nil
  for _, o in ipairs(w.orig) do o.t[o.k] = o.f end
end

-- the others, drawn behind the leader where the singles draw puts it (battle/ui.lua
-- draw_mon_sprite's ENEMY_MON = anim.lua Anim.ENEMY_MON), at its slide / darkness
-- Growl / Roar's sound waves (the battle's NOISE_LINE sheet: 32x32 frames, frame 3 the
-- level wave), or false
local function whWaves(m, w)
  if w.waves == nil then
    w.waves = false
    local okP, pack = pcall(m.anim.preloadPack)
    local t = okP and type(pack) == "table" and pack.tags and pack.tags.NOISE_LINE
    local img = t and t.image
    if img then
      local iw, ih = img:getDimensions()
      if iw >= 32 and ih >= 128 then
        w.waves = { image = img, quad = love.graphics.newQuad(0, 96, 32, 32, iw, ih) }
      end
    end
  end
  return w.waves or nil
end

-- the leader caught? (battle/catch_seq.lua: CatchSeq.begin notes the battle in `_st`; the
-- "capture_success" step stores the Pokemon and sets `_catchResult`, as the ball clicks shut
-- and "Gotcha!" plays)
local function whCaught(w)
  local CS = loadModule("src.core.game3.battle.catch_seq")
  if type(CS) ~= "table" or CS._st ~= w.st or not CS._caught then return false end
  local ok, res = pcall(function() return CS.catchResult and CS.catchResult() end)
  return ok and res ~= nil
end

-- the leader knocked out? (its HP at 0 -- battle/state.lua State.isFainted -- and its faint
-- shown: Anim.faintMon sinks it, p.oy growing, then hides it)
local function whFainted(m, w, p)
  local st = w.st
  if not (st and p and type(m.state.isFainted) == "function") then return false end
  local ok, down = pcall(m.state.isFainted, st.enemy)
  return ok and down == true and (p.visible == false or (tonumber(p.oy) or 0) > 0)
end

-- the stat-up animation on the leader (battle/anim.lua Anim.launchGeneral "STATS_CHANGE",
-- launched the way the intro's own general step does, with the stats' argument)
local function whBoostAnim(A, st, stats, helper)
  local Sec = loadModule("src.core.game3.battle.effects.secondary")
  local Ctx = loadModule("src.core.game3.battle.anim_ctx")
  if not (type(Sec) == "table" and type(Ctx) == "table" and Ctx.build and A.launchGeneral) then return end
  local arg = helper.boostAnimArg(stats, Sec.STAT_ANIM, Sec.statAnimArg)
  if not arg then return end
  local b = st.enemy
  local sp = b and (b.species or (b.mon and b.mon.species))
  A.launchGeneral("STATS_CHANGE", {
    attackerSide = "enemy", targetSide = "enemy", isReversed = true,
    attackerSpecies = sp, targetSpecies = sp, animArg = arg,
    ctx = Ctx.build("enemy", "enemy", { animArg = arg }),
  })
end

local function whDraw(m, w)
  local g = love and love.graphics
  if not g then return end
  local A, U = m.anim, m.ui
  local p = A.present("enemy")
  local ox = (p and tonumber(p.ox)) or 0
  local darken = (p and tonumber(p.darken)) or 0
  -- they come alive once they are in (slid in, lit up), each to its own rhythm
  local cheering = ox == 0 and darken == 0
  if cheering then w.clock = (w.clock or 0) + 1 end
  -- the leader caught or knocked out: they flee the screen (WildHerd.flee), counted from then on
  if w.fleeAge then
    w.fleeAge = w.fleeAge + 1
  elseif w.helper.flee and (whCaught(w) or whFainted(m, w, p)) then
    w.fleeAge = 0
  end
  local base = A.ENEMY_MON or { x = 176, y = 40 }
  local helper = w.helper
  local style = helper.styleOf and helper.styleOf(w.kind) or helper
  local scale = style.scale or helper.SCALE or 0.75
  local shade = (style.shade or 1) * (1 - darken * (1 - 8 / 255))
  local alpha = style.alpha or 1
  local okC, compact = pcall(w.compact or function() return false end)
  for i, slot in ipairs((okC and compact) and w.slotsCompact or w.slots) do
    local h = w.herd[i]
    if h then
      if h.entry == nil then
        local picSp = m.pokemon.picSpecies(h.species, h.personality)
        h.entry = U.sidePic(false, true, picSp, 0, false, h.personality, nil) or false
      end
      local img = h.entry and h.entry.image
      local pose = h.pose or {}
      h.pose, h.state = pose, h.state or {}
      if helper.pose then
        helper.pose(w.kind, i, w.clock or 0, h.state, pose)
      else
        pose.dx, pose.dy, pose.sx, pose.sy, pose.rot, pose.flip, pose.bark = 0, 0, 1, 1, 0, helper.FLIP, nil
        if cheering and helper.cheer then pose.dy, pose.sx, pose.sy, pose.bark = helper.cheer(w.clock, i) end
      end
      pose.alpha, pose.gone = 1, false
      if w.fleeAge then helper.flee(w.kind, i, w.fleeAge, slot[1] < 0 and -1 or 1, pose) end
      if img and not pose.gone then
        -- (the spot moves each frame with a widescreen / fitted battle: asked every frame)
        local cx, cy = U.battlerSpriteCenter("enemy", h.species, base, 0, false)
        -- on its own feet line (its species' centre where the leader stands), moved to its
        -- place; scaled about its feet (the pic's bottom middle)
        local x = cx + slot[1] + ox + pose.dx
        local y = cy + slot[2] + 32 + pose.dy
        local a = alpha * (pose.alpha or 1)
        local dir = pose.flip and 1 or -1 -- (front pics face left; flipped = facing right)
        g.setColor(shade, shade, shade, a)
        g.draw(img, x, y, pose.rot or 0, -dir * scale * pose.sx, scale * pose.sy, 32, 64)
        local wv = pose.bark and helper.barkWaves and whWaves(m, w)
        if wv then
          -- its bark: the waves from its mouth (the pic's middle, toward the side it faces)
          local mx = x + dir * 16 * scale
          local my = y - 34 * scale
          w.waveList = helper.barkWaves(pose.bark, w.waveList)
          for _, l in ipairs(w.waveList) do
            g.setColor(1, 1, 1, l[4] * a)
            g.draw(wv.image, wv.quad, mx + dir * l[1], my + l[2], dir * l[3], 0.45 * dir, 0.45, 16, 16)
          end
        end
      end
    end
  end
  g.setColor(1, 1, 1, 1)
end

--- Starts the mod's own herd battle: `enc` = the leader's wild encounter (as for
--- EnginePatch.startWild, fought as a plain wild single), `herd` = the others ({ species,
--- personality }, WildHerd.members), `opts` = { done(result), text = function(name) -> the
--- intro's line, compact = function() -> true for the compact places (a 3D battle scene),
--- boost = function(name, mon) -> the leader's stats to raise (+1 each), the cheer line, the
--- risen line (WildHerd.boosts; nil = no boost),
--- kind = the group's kind (WildHerd.kindOf; nil = "land") },
--- `helper` = lib/wild_herd.lua. Returns what BattleBridge.startWild returns,
--- or nil, reason (nothing installed then).
function EnginePatch.startWildHerd(game, enc, herd, opts, helper)
  opts = opts or {}
  if wh then return nil, "a herd battle is already running" end
  if type(enc) ~= "table" or type(herd) ~= "table" or #herd < 1 or not helper then
    return nil, "a leader and its group needed"
  end
  if not EnginePatch.wildHerdSupported() then return nil, "unsupported engine" end
  local m = whModules()
  local list = {}
  for i = 1, math.min(#herd, (helper.MAX or 5) - 1) do
    list[i] = { species = herd[i].species, personality = herd[i].personality }
  end
  -- (drawn farthest first: the slot list's order; the herd's i-th Pokemon takes slot i;
  -- `opts.compact()` true -> the compact places, for a 3D battle scene)
  -- `opts.kind` (WildHerd.kindOf: land / float / bird / swim) picks where they stand and how
  -- they move
  local kind = opts.kind or "land"
  local w = { pending = true, herd = list, kind = kind, slots = helper.slots(#list, false, kind),
              slotsCompact = helper.slots(#list, true, kind), compact = opts.compact, helper = helper,
              orig = {} }
  wh = w
  local B, S, I, A = m.battle, m.state, m.intro, m.anim
  -- only OUR leader's battle is taken (its personality, else its species): a wrap left over
  -- by a battle that never opened must never claim the next wild battle as a herd's
  local function ours(o)
    local fm = o.foeMon or (type(o.foeParty) == "table" and o.foeParty[1]) or nil
    if type(fm) ~= "table" then return false end
    if enc.personality ~= nil then return fm.personality == enc.personality end
    return fm.species == enc.species
  end
  wdWrap(w, S, "new", function(orig)
    return function(o, ...)
      local st = orig(o, ...)
      if wh == w and w.pending and type(o) == "table" and o.wild and ours(o) then
        w.pending = false
        w.st = st
      elseif wh == w and w.st and st ~= w.st then
        whTeardown() -- (another battle after ours, which ended without its `done`)
      end
      return st
    end
  end)
  wdWrap(w, I, "begin", function(orig)
    return function(st, ...)
      local r = orig(st, ...)
      if wh == w and r and st ~= nil and st == w.st and not st.double and type(opts.text) == "function" then
        local ok, err = pcall(function()
          local old = I.introText(st)
          helper.patchIntroText(I._steps, old, opts.text(S.displayName(st.enemy)))
        end)
        if not ok then logWarn("[wilds_of_hoenn] herd intro: %s", tostring(err)) end
      end
      -- the group lends its leader strength, shown at the intro's end (WildHerd.addBoostSteps);
      -- its stat stages go up as the stat-up animation plays (the IntroSeq.update wrap below)
      if wh == w and r and st ~= nil and st == w.st and not st.double and type(opts.boost) == "function"
          and not w.boostSteps then
        local ok, err = pcall(function()
          local stats, cheer, rose = opts.boost(S.displayName(st.enemy), st.enemy.mon)
          local at = stats and #stats > 0 and helper.addBoostSteps(I._steps, cheer, rose)
          if at then w.boostSteps, w.boostAt, w.boostStats = I._steps, at, stats end
        end)
        if not ok then logWarn("[wilds_of_hoenn] herd boost: %s", tostring(err)) end
      end
      return r
    end
  end)
  wdWrap(w, I, "update", function(orig)
    return function(...)
      local a, b = orig(...)
      -- the boost lands as the intro reaches its wait step (WildHerd.addBoostSteps): the
      -- stat-up animation launched on the leader there (the intro holds while it runs), its
      -- stages up -- or, the intro over without getting there, just the stages; once
      local st = w.st
      if wh == w and w.boostStats and st and B._st == st then
        local there = I._steps == w.boostSteps and (tonumber(I._i) or 0) >= w.boostAt
        if there or I._steps ~= w.boostSteps then
          local stats = w.boostStats
          w.boostStats = nil
          pcall(helper.applyBoosts, st.enemy and st.enemy.stages, stats)
          if there and not A._headless then
            local ok, err = pcall(whBoostAnim, A, st, stats, helper)
            if not ok then logWarn("[wilds_of_hoenn] herd boost anim: %s", tostring(err)) end
          end
        end
      end
      return a, b
    end
  end)
  wdWrap(w, A, "drawParticles", function(orig)
    return function(minZ, maxZ, ...)
      local st = w.st
      if wh == w and st and B._st == st and not st.double and minZ == 0 and maxZ == 99 and not A._headless then
        local ok, err = pcall(whDraw, m, w)
        if not ok then
          logWarn("[wilds_of_hoenn] herd draw: %s", tostring(err))
          w.slots, w.slotsCompact = {}, {} -- (drawn no more this battle; the battle goes on)
        end
      end
      return orig(minZ, maxZ, ...)
    end
  end)
  local userDone = opts.done
  local o = {
    done = function(result)
      if wh == w then whTeardown() end
      if userDone then return userDone(result) end
    end,
    wildsOfHoenn = true, speciesLocked = true,
  }
  local ok, a, b = pcall(m.bridge.startWild, nil, game, enc, o)
  if not ok or not a then
    if wh == w then whTeardown() end
    return nil, ok and b or a
  end
  return a, b
end

--- Takes the herd battle's wraps off (a battle that ended without its `done`).
function EnginePatch.endWildHerd()
  whTeardown()
end

--- Thin read-only accessors so the rest of this mod never calls `require`
--- directly -- every engine touch point is listed above and visible in one
--- file.
function EnginePatch.encounters()
  return loadModule(EnginePatch.READONLY.rollSweetScent.mod)
end

function EnginePatch.collision()
  return loadModule(EnginePatch.READONLY.isWater.mod)
end

function EnginePatch.pokemon()
  return loadModule(EnginePatch.READONLY.national.mod)
end

--- The current map's cell bounds, read off Collision's own internal grid
--- state (collision.lua:30, set on every map load) the same way the
--- engine's own Encounters.encounterTypeAt reads Collision._mapDef. Not a
--- public accessor -- there isn't one -- so this is proxied by the
--- `inBounds` probe above rather than probed directly: both are "Collision
--- still tracks per-map bounds the shape we expect" checks. Returns 0, 0
--- with no map loaded (matches the fields' own reset default).
function EnginePatch.mapBounds()
  local Collision = loadModule(EnginePatch.READONLY.isWater.mod)
  if not Collision then return 0, 0 end
  return tonumber(Collision._widthCells) or 0, tonumber(Collision._heightCells) or 0
end

--- Engine-internal species id -> national dex number (e.g. internal 277 ->
--- national 252, Treecko). pokemon.lua:293. Returns nil for an id the
--- current game doesn't know (egg placeholder, SPECIES_NONE).
function EnginePatch.nationalFor(speciesId)
  local Pokemon = EnginePatch.pokemon()
  if not Pokemon then return nil end
  local ok, nat = pcall(Pokemon.national, speciesId)
  if ok and type(nat) == "number" and nat > 0 then return nat end
  return nil
end

--- National dex number -> engine-internal species id. pokemon.lua:281.
function EnginePatch.speciesForNational(nat)
  local Pokemon = EnginePatch.pokemon()
  if not Pokemon then return nil end
  local ok, id = pcall(Pokemon.speciesFromNational, nat)
  if ok and type(id) == "number" and id > 0 then return id end
  return nil
end

--- The engine's species number for an id as mod API 3 hands it over in hooks and events:
--- a name ("PIDGEY", a registered "AUDINO" or form id), or a number already. Registered
--- records first: a form shares its display name with its base species. nil = unknown.
function EnginePatch.speciesNumber(id)
  if tonumber(id) then return tonumber(id) end
  local Pokemon = type(id) == "string" and EnginePatch.pokemon() or nil
  if not Pokemon then return nil end
  local game = EnginePatch.currentGame()
  local data = game and type(game.data) == "table" and game.data.gen3Pokemon or nil
  local records = type(data) == "table" and data.modRecords or Pokemon.modRecords
  local row = type(records) == "table" and records[id] or nil
  if type(row) == "table" and tonumber(row.index) then return tonumber(row.index) end
  if type(Pokemon.speciesFromName) ~= "function" then return nil end
  local ok, n = pcall(Pokemon.speciesFromName, id)
  return ok and tonumber(n) or nil
end

--- The live save's { trainerId = publicId, secretId = secretId }, or nil
--- with no session (no save loaded, or between field sessions).
function EnginePatch.trainerIds()
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local ok, session = pcall(Runtime and Runtime.getSession)
  if not (ok and type(session) == "table") then return nil end
  return { otId = tonumber(session.trainerId) or 0, otSecretId = tonumber(session.secretId) or 0 }
end

--- pokemon.lua:1397 Pokemon.isShiny({personality, otId, otSecretId}).
--- `otId`/`otSecretId` default to the live save's trainer when omitted, so
--- a wild encounter's shiny-ness always matches the player who would catch
--- it, exactly like the real game.
function EnginePatch.isShiny(personality, otId, otSecretId)
  local Pokemon = EnginePatch.pokemon()
  if not Pokemon then return false end
  if otId == nil or otSecretId == nil then
    local ids = EnginePatch.trainerIds()
    otId = otId or (ids and ids.otId) or 0
    otSecretId = otSecretId or (ids and ids.otSecretId) or 0
  end
  local ok, shiny = pcall(Pokemon.isShiny, { personality = personality, otId = otId, otSecretId = otSecretId })
  return ok and shiny == true
end

--- pokemon.lua:396 Pokemon.gender(species, personality) -> MON_MALE (0x00) |
--- MON_FEMALE (0xFE) | MON_GENDERLESS (0xFF).
function EnginePatch.genderOf(species, personality)
  local Pokemon = EnginePatch.pokemon()
  if not Pokemon then return nil end
  local ok, g = pcall(Pokemon.gender, species, personality)
  if ok then return g end
  return nil
end

--- encounters.lua:170 terrainAt(cx, cy) -> "land" | "water" | nil. The
--- authoritative per-cell encounter classification: ROM metatile encounter
--- type, falling back to Collision.isWater/isGrass. Never reimplemented.
function EnginePatch.terrainAt(cx, cy)
  local Encounters = EnginePatch.encounters()
  if not Encounters then return nil end
  local ok, t = pcall(Encounters.terrainAt, cx, cy)
  return ok and t or nil
end

function EnginePatch.isWater(cx, cy)
  local Collision = EnginePatch.collision()
  if not Collision then return false end
  local ok, w = pcall(Collision.isWater, cx, cy)
  return ok and w == true
end

function EnginePatch.isGrass(cx, cy)
  local Collision = EnginePatch.collision()
  if not Collision then return false end
  local ok, g = pcall(Collision.isGrass, cx, cy)
  return ok and g == true
end

--- field_effects.lua:379 FieldEffects.loadSheet("tall_grass", 16, 16, 5) --
--- the static feet-tuft sheet (frame 4 of 5 is the non-animated "sitting
--- in grass" pose; frames 0-3 are the player-only rustle sequence, see
--- lib/grass_cover.lua). Memoized by the engine itself, so calling this
--- every frame is cheap. Returns nil before the field-effects cache is
--- installed (no map loaded yet) or if the ROM extract is missing it.
function EnginePatch.grassSheet()
  local FieldEffects = loadModule(EnginePatch.READONLY.loadFieldEffectSheet.mod)
  if not FieldEffects then return nil end
  local ok, sheet = pcall(FieldEffects.loadSheet, "tall_grass", 16, 16, 5)
  if ok then return sheet end
  return nil
end

--- Is (cx, cy) a hot spring tile (Lavaridge Town's spa: MB_HOT_SPRINGS)? The engine's own
--- test (collision.lua Collision.isHotSprings on the tile's behaviour); false when a piece is
--- missing.
--- Has the player got Badge `n` (1-8)? The game's own badge flag (scripting/flags.lua
--- badgeInfo "FLAG_BADGE0n_GET", per game: FRLG 0x820+, RSE 0x867+) read from the live flag
--- store. nil when it cannot tell (callers treat that as no Badge: Phenomena never appear).
function EnginePatch.hasBadge(n)
  local Flags = loadModule("src.core.game3.scripting.flags")
  local Space = loadModule("src.core.game3.scripting.space")
  if not (Flags and Flags.badgeInfo and Flags.getFlag and Space and Space.store) then return nil end
  local ok, has = pcall(function()
    local info = Flags.badgeInfo(("FLAG_BADGE0%d_GET"):format(n))
    if not (info and info.flag) then return nil end
    return Flags.getFlag(Space.store, nil, info.flag) == true
  end)
  if not ok then return nil end
  return has
end

--- The metatile behaviour name of a cell ("BRIDGE_OVER_OCEAN", "TALL_GRASS" ... without
--- "MB_"; mb.lua nameOf), or nil.
function EnginePatch.behaviorName(cx, cy)
  local Collision = EnginePatch.collision()
  local MB = loadModule("src.core.game3.mb")
  if not (Collision and Collision.behavior and MB and MB.nameOf) then return nil end
  local ok, name = pcall(function() return MB.nameOf(Collision.behavior(cx, cy)) end)
  return ok and type(name) == "string" and name or nil
end

--- Is the cell a bridge (the Gen 3 bridge behaviours: over the ocean / a pond, Fortree's
--- rope bridges, the bike bridges)?
function EnginePatch.isBridge(cx, cy)
  local name = EnginePatch.behaviorName(cx, cy)
  if not name then return false end
  name = name:gsub("^MB_", "")
  return name:find("BRIDGE", 1, true) ~= nil and name ~= "UNUSED_BRIDGE"
end

function EnginePatch.isHotSprings(cx, cy)
  local Collision = EnginePatch.collision()
  if not (Collision and Collision.behavior and Collision.isHotSprings) then return false end
  local ok, hot = pcall(function() return Collision.isHotSprings(Collision.behavior(cx, cy)) end)
  return ok and hot == true
end

--- The hot spring water the engine draws over an object standing in the spa
--- (field_effects.lua: load_sheet("hot_springs_water", 16, 16, 1), frame 0 -- a light blue
--- band over the bottom of the tile): `sheet, quad`, or nil before it can load.
function EnginePatch.hotSpringsSheet()
  local sheet = EnginePatch.fieldEffectSheet("hot_springs_water", 16, 16, 1)
  local q = sheet and sheet.quads and sheet.quads[0]
  if q then return sheet, q end
  return nil
end

--- The grass that covers a standing Pokemon's feet on (cx, cy): `sheet, quad`. Ruby /
--- Sapphire / Emerald's LONG grass (Routes 119 and 120: FxRse.B.longGrass on the tile's
--- behaviour) is the engine's `long_grass` sheet at the frame its animation settles on
--- (the last "frame" command of its manifest sequence -- what the player shows standing
--- in it, field_effects.lua grass_sheet_for / step); everything else the `tall_grass`
--- tuft, frame 4 (the engine's own NPC cover). The engine's NPC cover always uses the
--- tall tuft, so this is where we go past it. nil when no sheet is loaded.
local longGrassFrame -- cached: the settled frame of long_grass (false = none)
function EnginePatch.grassCover(cx, cy)
  local FieldEffects = loadModule(EnginePatch.READONLY.loadFieldEffectSheet.mod)
  if not FieldEffects then return nil end
  local ok, long = pcall(function()
    local R = FieldEffects.rse and FieldEffects.rse()
    local Collision = EnginePatch.collision()
    local beh = Collision and Collision.behavior and Collision.behavior(cx, cy)
    return beh ~= nil and R and R.B and R.B.longGrass and R.B.longGrass(beh) == true
  end)
  if ok and long then
    if longGrassFrame == nil then
      longGrassFrame = false
      pcall(function()
        local o = FieldEffects.manifestObject and FieldEffects.manifestObject("long_grass")
        for _, cmd in ipairs(o and o.anims and o.anims[1] or {}) do
          if cmd[1] == "frame" then longGrassFrame = tonumber(cmd[2]) or longGrassFrame end
        end
      end)
    end
    local okS, sheet = pcall(FieldEffects.loadSheet, "long_grass")
    local q = okS and sheet and sheet.quadsFront and longGrassFrame and sheet.quadsFront[longGrassFrame]
    if q then return sheet, q end
  end
  local sheet = EnginePatch.grassSheet()
  local q = sheet and sheet.quadsFront and sheet.quadsFront[4]
  if q then return sheet, q end
  return nil
end

--- The grass on (cx, cy) rustling once, as the player's step makes it: `sheet, frames`
--- with frames = { {frame, ticks}, ... }. RSE long grass: the `long_grass` sheet's own
--- manifest sequence (field_effects.lua grass_sheet_for); other grass: the `tall_grass`
--- rustle frames 1-4, 10 ticks each (field_effects.lua RUSTLE / FRAME_DUR). nil when no
--- sheet is loaded. Used for a wild Pokemon rising out of the grass (lib/spawn_fx.lua).
function EnginePatch.grassRustle(cx, cy)
  local FieldEffects = loadModule(EnginePatch.READONLY.loadFieldEffectSheet.mod)
  if not FieldEffects then return nil end
  local okL, long = pcall(function()
    local R = FieldEffects.rse and FieldEffects.rse()
    local Collision = EnginePatch.collision()
    local beh = Collision and Collision.behavior and Collision.behavior(cx, cy)
    return beh ~= nil and R and R.B and R.B.longGrass and R.B.longGrass(beh) == true
  end)
  if okL and long then
    local frames = {}
    pcall(function()
      local o = FieldEffects.manifestObject and FieldEffects.manifestObject("long_grass")
      for _, cmd in ipairs(o and o.anims and o.anims[1] or {}) do
        if cmd[1] == "frame" then frames[#frames + 1] = { tonumber(cmd[2]) or 0, math.max(1, tonumber(cmd[3]) or 1) } end
      end
    end)
    local okS, sheet = pcall(FieldEffects.loadSheet, "long_grass")
    if okS and sheet and #frames > 0 then return sheet, frames end
  end
  local sheet = EnginePatch.grassSheet()
  if not (sheet and sheet.quadsFront) then return nil end
  return sheet, { { 1, 10 }, { 2, 10 }, { 3, 10 }, { 4, 10 } }
end

-- ------------------------------------------------------------------ water
-- Reflections and ripples, the engine's own rules (all fail soft: nil/false/0 when a
-- piece is missing). RSE: field_effects_rse.lua (FieldEffects.rse()); FRLG:
-- field_effects.lua's frlg* helpers.

local function fieldFx()
  local FieldEffects = loadModule(EnginePatch.TARGETS.collectActors.mod)
  if not FieldEffects then return nil, nil end
  local rse = nil
  if type(FieldEffects.rse) == "function" then
    local ok, R = pcall(FieldEffects.rse)
    if ok and type(R) == "table" then rse = R end
  end
  return FieldEffects, rse
end

local function worldBehavior(tx, ty)
  local Collision = EnginePatch.collision()
  if not Collision then return nil end
  local fn = Collision.worldBehavior or Collision.behavior
  if type(fn) ~= "function" then return nil end
  local ok, b = pcall(fn, tx, ty)
  return ok and b or nil
end

--- Does something standing at (cx, cy) (stepping from (pcx, pcy)), w x h px, cast a
--- reflection? 0 = no, 1 = ice / FRLG (plain), 2 = RSE water (wobbles).
--- field_effects_rse.lua:615 FxRse.reflectionType / field_effects.lua:88.
function EnginePatch.reflectionKind(cx, cy, pcx, pcy, w, h)
  local FieldEffects, R = fieldFx()
  if R and type(R.reflectionType) == "function" then
    local ok, t = pcall(R.reflectionType, cx, cy, pcx, pcy, w, h)
    return ok and tonumber(t) or 0
  end
  if FieldEffects and type(FieldEffects.frlgReflectionType) == "function" then
    local ok, t = pcall(FieldEffects.frlgReflectionType, cx, cy, pcx, pcy, w, h, worldBehavior)
    return (ok and t) and 1 or 0
  end
  return 0
end

--- Is the tile at (tx, ty) one a reflection shows on?
function EnginePatch.reflectiveAt(tx, ty)
  local b = worldBehavior(tx, ty)
  if b == nil then return false end
  local FieldEffects, R = fieldFx()
  if R and type(R.B) == "table" and type(R.B.reflective) == "function" then
    local ok, yes = pcall(R.B.reflective, b)
    return ok and yes == true
  end
  if FieldEffects and type(FieldEffects.isFrlgReflective) == "function" then
    local ok, yes = pcall(FieldEffects.isFrlgReflective, b)
    return ok and yes == true
  end
  return false
end

--- The water wobble this frame (field_effects_rse.lua:364): the reflection's width is
--- multiplied by 256 / this. nil when there is none (FRLG).
function EnginePatch.reflectionWobble()
  local _, R = fieldFx()
  if not (R and type(R.reflectionScale) == "function") then return nil end
  local ok, pa = pcall(R.reflectionScale)
  return ok and tonumber(pa) or nil
end

--- Redraw the map's upper layer over a world rect, so reflections sit under bridges,
--- rocks and shore tiles like the engine's own (field_effects_rse.lua:821).
function EnginePatch.coverReflections(left, top, w, h, camX, camY)
  local _, R = fieldFx()
  if not (R and type(R.coverWorldRect) == "function") then return false end
  return pcall(R.coverWorldRect, left, top, w, h, camX, camY)
end

local RIPPLE_NAMES = { "POND_WATER", "PUDDLE" }
local rippleIds = nil

--- Does a step onto (cx, cy) leave a ripple? The player's rule: pond water and puddles
--- (field_effects.lua:1439), plus Sootopolis' deep water in RSE (field_effects_rse.lua:503).
function EnginePatch.ripplesAt(cx, cy)
  local b = worldBehavior(cx, cy)
  if b == nil then return false end
  local _, R = fieldFx()
  if R and type(R.B) == "table" and type(R.B.ripples) == "function" then
    local ok, yes = pcall(R.B.ripples, b)
    return ok and yes == true
  end
  if rippleIds == nil then
    rippleIds = {}
    local ok, MB = pcall(require, "src.core.game3.mb")
    if ok and type(MB) == "table" and type(MB.id) == "function" then
      for _, n in ipairs(RIPPLE_NAMES) do
        local okId, id = pcall(MB.id, n)
        if okId and id ~= nil then rippleIds[id] = true end
      end
    end
  end
  return rippleIds[b] == true
end

--- field_effects.lua:1488 FieldEffects.startRipple(cx, cy): the ring the player leaves
--- on pond water, drawn and timed by the engine.
function EnginePatch.startRipple(cx, cy)
  local FieldEffects = fieldFx()
  if not (FieldEffects and type(FieldEffects.startRipple) == "function") then return false end
  return pcall(FieldEffects.startRipple, cx, cy)
end

--- Any field-effect sheet by name through the same cache-backed loader the engine
--- uses (field_effects.lua:379): { image, quads[0..], fw, fh, frames } or nil.
function EnginePatch.fieldEffectSheet(name, fw, fh, frames)
  local FieldEffects = loadModule(EnginePatch.READONLY.loadFieldEffectSheet.mod)
  if not FieldEffects then return nil end
  local ok, sheet = pcall(FieldEffects.loadSheet, name, fw, fh, frames)
  if ok then return sheet end
  return nil
end

--- collision.lua:1035 canEnter(game, tx, ty, opts). Read-only here: our
--- wild Pokemon use this to decide their OWN steps, the same rules the
--- player follows (ledges, elevation, water/land dismount).
---
--- collision.lua's canEnter ALWAYS resolves occupancy through its own
--- internal entityBlocks(), which ALWAYS calls Objects.blocks(tx, ty, nil,
--- elevation) -- passing nil for exceptLocalId no matter who the caller
--- is (confirmed directly in the engine source; there is no "the player's
--- own movement passes nil, everyone else passes their id" distinction
--- for THIS path, only for direct callers of Objects.blocks itself). The
--- `blocks` wrap (main.lua) uses `exceptLocalId == nil` as its "this is a
--- real player bump" signal -- so without this flag, a ROAMING wild
--- Pokemon merely CONSIDERING a step onto the player's own tile (a normal
--- part of Behavior.tick, requiring no player movement at all) would
--- trigger a battle through the exact same nil-exceptLocalId path a real
--- bump does. `EnginePatch.isProbingCanEnter()` lets that wrap tell the
--- two apart and skip the battle side effect for our own internal probe,
--- while still answering "occupied" correctly so the wild Pokemon
--- doesn't actually path onto the player.
EnginePatch._probingCanEnter = false
function EnginePatch.isProbingCanEnter()
  return EnginePatch._probingCanEnter == true
end

function EnginePatch.canEnter(game, tx, ty, opts)
  local Collision = EnginePatch.collision()
  if not Collision then return false end
  EnginePatch._probingCanEnter = true
  local ok, enter = pcall(Collision.canEnter, game, tx, ty, opts)
  EnginePatch._probingCanEnter = false
  return ok and enter == true
end

--- encounters.lua:314 tableFor(mapId) -> the map's { land, water, rocks }
--- areas, already resolved through Altering Cave variants (pick_variant).
function EnginePatch.tableFor(mapId)
  local Encounters = EnginePatch.encounters()
  if not Encounters then return nil end
  local ok, t = pcall(Encounters.tableFor, mapId)
  if ok then return t end
  return nil
end

function EnginePatch.ensureEncountersLoaded()
  local Encounters = EnginePatch.encounters()
  if not Encounters then return false end
  local ok, loaded = pcall(Encounters.ensureLoaded)
  return ok and loaded == true
end

--- encounter_rules/rse.lua:494 rollSweetScent(mapId, terrain): a full
--- encounter (species, level, personality, ivs, roamer) with ability bias,
--- Synchronize/Cute Charm, outbreaks and roamers all applied, but WITHOUT
--- the per-step encounter-rate gate -- exactly what a visible spawn needs
--- (it is generated once, not re-rolled every tile). `terrain` is "land" or
--- "water".
function EnginePatch.rollSweetScent(mapId, terrain)
  local Encounters = EnginePatch.encounters()
  if not Encounters then return nil end
  local ok, enc = pcall(Encounters.rollSweetScent, mapId, terrain)
  if ok then return enc end
  return nil
end

--- A random 32-bit personality from the engine's own stream, for an encounter
--- whose rules did not roll one. FireRed / LeafGreen's rollSweetScent returns
--- only { species, level, item }; the engine itself then draws
--- `Rng.Random32()` when it builds the battle mon (battle/init.lua
--- foe_mon_from), so rolling it here first -- and handing it to startWild --
--- makes the Pokemon you saw (shiny, nature, gender) the one you fight. nil
--- when the engine's rng is unavailable.
function EnginePatch.randomPersonality()
  local Rng = loadModule(EnginePatch.READONLY.random32.mod)
  if not Rng then return nil end
  local ok, value = pcall(Rng.Random32)
  if ok and type(value) == "number" then return value end
  return nil
end

--- True during a Safari Zone visit (RSE and FRLG both have one): wild battles
--- there are special (balls, bait, no fighting) and belong to the engine, so
--- this mod spawns nothing on those maps.
function EnginePatch.safariActive()
  local Safari = loadModule(EnginePatch.READONLY.safariIsActive.mod)
  if not Safari then return false end
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local okS, session = pcall(Runtime and Runtime.getSession)
  local ok, active = pcall(Safari.isActive, okS and session or nil)
  return ok and active == true
end

--- encounter_rules/rse.lua:478 sweetScentFacility(mapId): true on Battle
--- Pike / Battle Pyramid maps, where wild generation is special-cased and
--- this mod does not add visible spawns (see docs/ARCHITECTURE.md).
function EnginePatch.isSweetScentFacility(mapId)
  local Encounters = EnginePatch.encounters()
  if not (Encounters and Encounters.rules) then return false end
  local ok, rules = pcall(Encounters.rules)
  if not ok then return false end
  local f = rules and rules.sweetScentFacility
  if type(f) ~= "function" then return false end
  local okF, result = pcall(f, mapId)
  return okF and result == true
end

--- encounters.lua's internal H.wild_level_allowed_by_repel(level): false
--- when a Repel is active and `level` is below the lead party mon's level
--- (pokefirered/src/wild_encounter.c:601). Honoured the same way the
--- vanilla step roll does, without reimplementing the Repel rule.
function EnginePatch.repelAllows(level)
  local Encounters = EnginePatch.encounters()
  local h = Encounters and Encounters._h
  if not (h and h.wild_level_allowed_by_repel) then return true end
  local ok, allowed = pcall(h.wild_level_allowed_by_repel, level)
  if ok then return allowed ~= false end
  return true
end

--- The first healthy, non-egg party member's engine-internal species id, or
--- nil with no session/party/eligible mon. Mirrors the same "lead" scan
--- Encounters._h.wild_level_allowed_by_repel does over session.party --
--- read-only data access, not a function call, so it is covered by the
--- `getSession` probe above rather than its own entry.
function EnginePatch.leadPartyMon()
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local ok, session = pcall(Runtime and Runtime.getSession)
  if not (ok and type(session) == "table" and type(session.party) == "table") then
    return nil
  end
  for i = 1, 6 do
    local mon = session.party[i]
    if type(mon) == "table" and (tonumber(mon.hp) or tonumber(mon.currentHp) or 1) > 0
        and not mon.isEgg and not mon.egg then
      return mon
    end
  end
  return nil
end

-- ---------------------------------------------------------------- overworld fights

local function moveNumber(m)
  if type(m) == "table" then m = m.id or m.move or m.moveId or m.num or m[1] end
  return tonumber(m)
end
EnginePatch.moveNumber = moveNumber

--- A wild Pokemon built for an overworld fight: stats, moves and PP from the
--- engine's own learnset at its level, hp full. Returns the mon table, or nil.
-- `ivs` (optional): the wild Pokemon's own IVs (a spawn that carries them -- a shiny
-- chain's perfect ones), so its stats are the ones a real battle with it would have
function EnginePatch.buildWildFighter(species, level, personality, ivs)
  local Pokemon = loadModule(EnginePatch.READONLY.movesAtLevel.mod)
  local Damage = loadModule(EnginePatch.READONLY.damageEnsureStats.mod)
  if not (Pokemon and Damage) then return nil end
  local ok, mon = pcall(function()
    local moves, pp, maxPp = Pokemon.movesAtLevel(species, level)
    if not moves or #moves == 0 then return nil end
    local rnd = EnginePatch.randomPersonality() or 0
    local own
    if type(ivs) == "table" then
      own = {}
      for k, v in pairs(ivs) do own[k] = v end
    end
    local m = {
      species = species, level = level, personality = personality or rnd,
      ivs = own or { hp = rnd % 32, atk = math.floor(rnd / 32) % 32, def = math.floor(rnd / 1024) % 32,
              spe = math.floor(rnd / 32768) % 32, spa = math.floor(rnd / 1048576) % 32,
              spd = math.floor(rnd / 33554432) % 32 },
      moves = moves, pp = pp, maxPp = maxPp,
    }
    Damage.ensureStats(m, level)
    if not m.maxHp or m.maxHp <= 0 then return nil end
    m.hp = m.maxHp
    return m
  end)
  if ok then return mon end
  return nil
end

--- The battler shape the damage formula wants: the mon plus its types.
function EnginePatch.battlerOf(mon)
  local Pokemon = loadModule(EnginePatch.READONLY.speciesTypes.mod)
  local t1, t2 = 0, 0
  if Pokemon and Pokemon.types then
    local ok, types = pcall(Pokemon.types, mon.species)
    if ok and type(types) == "table" then t1, t2 = types[1] or 0, types[2] or 0 end
  end
  return { mon = mon, type1 = t1, type2 = t2, level = mon.level }
end

--- { power, accuracy, type, pp } for a move id, or nil.
function EnginePatch.moveRow(moveId)
  local Moves = loadModule(EnginePatch.READONLY.moveGet.mod)
  local id = moveNumber(moveId)
  if not (Moves and id) then return nil end
  local ok, row = pcall(Moves.get, id)
  if not ok or type(row) ~= "table" then return nil end
  -- contact: the move row's FLAG_MAKES_CONTACT (bit 0, as battle/abilities.lua reads it)
  return { power = tonumber(row.power) or 0, accuracy = tonumber(row.accuracy) or 0,
           type = tonumber(row.type) or 0, pp = tonumber(row.pp) or 0,
           contact = (tonumber(row.flags) or 0) % 2 == 1 }
end

--- The engine's damage formula between two battlers; `rng(lo, hi)` picks the
--- rolls. Returns damage, info (nil, nil on any trouble).
function EnginePatch.moveDamage(attacker, defender, moveId, rng, noCrit)
  local Damage = loadModule(EnginePatch.READONLY.damageCalc.mod)
  local id = moveNumber(moveId)
  if not (Damage and id) then return nil end
  local ok, dmg, info = pcall(Damage.calc, attacker, defender, id, { rng = rng, noCrit = noCrit })
  if not ok then return nil end
  return tonumber(dmg), info
end

function EnginePatch.moveDisplayName(moveId)
  local Pokemon = loadModule(EnginePatch.READONLY.moveName.mod)
  if not Pokemon then return tostring(moveId) end
  local ok, name = pcall(Pokemon.moveName, moveNumber(moveId))
  return ok and name or tostring(moveId)
end

--- EXP the engine says a wild `species` at `level` is worth (one participant).
function EnginePatch.expGain(species, level)
  local Experience = loadModule(EnginePatch.READONLY.expGainFor.mod)
  if not Experience then return 0 end
  local ok, n = pcall(Experience.gainFor, species, level, {})
  return ok and tonumber(n) or 0
end

--- Gives `amount` EXP to a party mon (levels it up, recalculates stats).
--- Returns the engine's result table ({ gained, fromLevel, toLevel, ...}) or nil.
function EnginePatch.expApply(mon, amount)
  local Experience = loadModule(EnginePatch.READONLY.expApply.mod)
  if not Experience then return nil end
  local ok, result = pcall(Experience.apply, mon, amount)
  if ok and type(result) == "table" then return result end
  return nil
end

--- Does `mon` hold an Exp. Share? (held_items.lua effectOf == HOLD.EXP_SHARE, the check the
--- engine's own battles make in Experience.awardFoe.) false on anything unreadable.
function EnginePatch.holdsExpShare(mon)
  if type(mon) ~= "table" then return false end
  local HeldItems = loadModule(EnginePatch.READONLY.heldItemEffect.mod)
  local hold = HeldItems and type(HeldItems.HOLD) == "table" and HeldItems.HOLD.EXP_SHARE
  if not (hold and HeldItems.effectOf) then return false end
  local ok, effect = pcall(HeldItems.effectOf, mon.item or mon.heldItem)
  return ok and effect == hold
end

--- Moves `mon`'s species learns at exactly `level` (engine learnset), as ids.
function EnginePatch.movesLearnedAt(mon, level)
  local Pokemon = loadModule(EnginePatch.READONLY.movesLearnedAt.mod)
  if not (Pokemon and type(mon) == "table") then return {} end
  local species = tonumber(mon.species or mon.speciesId)
  local ok, list = pcall(Pokemon.movesLearnedAt, species, level)
  return (ok and type(list) == "table") and list or {}
end

--- Does `mon` already know `moveId`?
function EnginePatch.knowsMove(mon, moveId)
  local Pokemon = loadModule(EnginePatch.READONLY.knowsMove.mod)
  if not Pokemon then return false end
  local ok, knows = pcall(Pokemon.knowsMove, mon, moveId)
  return ok and knows == true
end

--- What `mon` evolves into at its current level (a level-up evolution), or nil.
function EnginePatch.evolutionTarget(mon)
  local Evolution = loadModule(EnginePatch.READONLY.evolutionLevelTarget.mod)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if not (Evolution and type(mon) == "table") then return nil end
  local okS, session = pcall(Runtime and Runtime.getSession)
  local ok, target = pcall(Evolution.levelTarget, mon, okS and session or nil)
  if ok and target and target ~= 0 then return target end
  return nil
end

--- Opens the engine's evolution scene for `mon` -> `target` (the player may stop
--- it, as after a battle). `onDone` runs once, when the scene closes. Returns
--- false (and never calls `onDone`) when the scene could not open.
function EnginePatch.startEvolution(mon, target, onDone)
  local Scene = loadModule(EnginePatch.READONLY.evolutionSceneStart.mod)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if not (Scene and Scene.start) then return false end
  local okS, session = pcall(Runtime and Runtime.getSession)
  session = okS and session or nil
  local okAudio, Audio = pcall(require, "src.core.game3.audio")
  local ok = pcall(Scene.start, mon, target, {
    canStop = true, session = session, bag = type(session) == "table" and session.bag or nil,
    savedSong = okAudio and Audio and Audio._mapSong or nil,
    onDone = function() if onDone then onDone() end end,
  })
  return ok and Scene.isOpen and Scene.isOpen() == true
end

--- Opens the engine's move relearner for `mon`, listing only `moveIds` (the moves
--- a companion skipped, not everything it could ever relearn). Picks Ruby /
--- Sapphire's own screen on those games. `onDone(learned)` runs once when it
--- closes. Returns false (and never calls `onDone`) when it could not open.
function EnginePatch.startMoveLearn(mon, moveIds, onDone)
  local MoveLearn = loadModule(EnginePatch.READONLY.moveLearnRelearnable.mod)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  if not (MoveLearn and type(moveIds) == "table" and #moveIds > 0) then return false end
  local okS, session = pcall(Runtime and Runtime.getSession)
  session = okS and session or nil
  local version = type(session) == "table" and session.version or nil
  local screen = "src.ui.game3.move_relearner"
  if version == "ruby" or version == "sapphire" then
    screen = "src.ui.game3.rs.move_relearner"
  elseif EnginePatch.layoutName() == "rse" then
    screen = "src.ui.game3.rse.move_relearner"
  end
  local okUi, Relearner = pcall(require, screen)
  if not (okUi and type(Relearner) == "table" and Relearner.show) then return false end
  -- the screen asks MoveLearn for its list, again after each declined move: answer
  -- with the skipped moves only (the ones the mon does not know yet) while it is open
  local original = MoveLearn.relearnableMoves
  local function only(m)
    local out = {}
    for _, id in ipairs(moveIds) do
      if not EnginePatch.knowsMove(m, id) then out[#out + 1] = id end
    end
    return out
  end
  MoveLearn.relearnableMoves = only
  local function restore()
    if MoveLearn.relearnableMoves == only then MoveLearn.relearnableMoves = original end
  end
  local okShow = pcall(Relearner.show, mon, {
    session = session,
    onDone = function(learned)
      restore()
      if onDone then onDone(learned == true) end
    end,
  })
  -- Ruby / Sapphire's screen is a skin on the shared RSE one, which holds the open flag
  local isOpen = Relearner.isOpen
  if not isOpen then
    local okBase, Base = pcall(require, "src.ui.game3.rse.move_relearner")
    isOpen = okBase and type(Base) == "table" and Base.isOpen or nil
  end
  if not (okShow and isOpen and isOpen()) then restore() return false end
  return true
end

--- The current map's type id (include/constants/map_types.h: 1 town, 2 city,
--- 3 route, 4 underground, 5 underwater, 6 ocean route, 8 indoor, 9 secret
--- base), or nil when unknown.
function EnginePatch.mapType()
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  if not Map then return nil end
  local ok, def = pcall(Map.currentDef)
  if not (ok and type(def) == "table") then return nil end
  return tonumber(def.mapType)
end

-- ------- flying Pokemon in the sky (lib/sky_flyers.lua) ----------------------
-- None of these are probed: each fails soft (no answer -> no birds / no perch), so an
-- engine change can only switch the sky off, never the mod.

local TYPE_FLYING, TYPE_WATER = 2, 11 -- battle/types.lua

--- pokemon.lua:303 Pokemon.types(species) -> its two type ids (0, 0 when unknown).
function EnginePatch.speciesTypes(species)
  local Pokemon = loadModule(EnginePatch.READONLY.speciesTypes.mod)
  if not (Pokemon and Pokemon.types) then return 0, 0 end
  local ok, t = pcall(Pokemon.types, species)
  if not (ok and type(t) == "table") then return 0, 0 end
  return tonumber(t[1]) or 0, tonumber(t[2]) or 0
end

--- A party Pokemon's ability as the battle engine names it ("PICKUP", "HONEY_GATHER"), or
--- nil. As WoobleDex (National Dex Gen 3) decides it: an Ability Patch (its hidden ability,
--- `extra.national_dex_gen3.hiddenAbility`) is the stored id; else the species' pair
--- (Pokemon.abilities, which WoobleDex rewrites) at `abilityNum` (an Ability Capsule), else
--- personality % 2, an empty second slot -> the first; no pair -> the stored id. The name is
--- battle/adapter.lua's ABILITY_BY_ID (WoobleDex adds its ids 78+ there): the display name
--- (Pokemon.abilityName) is cut to 12 letters and translated, so never keyed on.
function EnginePatch.abilityName(mon)
  if type(mon) ~= "table" or mon.isEgg or mon.egg then return nil end
  local Pokemon = loadModule(EnginePatch.READONLY.speciesTypes.mod)
  local Adapter = loadModule("src.core.game3.battle.adapter")
  local names = Adapter and Adapter.ABILITY_BY_ID
  if type(names) ~= "table" then return nil end
  local stored = tonumber(mon.abilityId) or tonumber(mon.ability)
  local extra = type(mon.extra) == "table" and mon.extra.national_dex_gen3
  local id
  if type(extra) == "table" and extra.hiddenAbility == true and stored then
    id = stored
  elseif Pokemon and Pokemon.abilities then
    local species = mon.species
    if Pokemon.speciesOf then
      local ok, sp = pcall(Pokemon.speciesOf, mon)
      if ok and sp then species = sp end
    end
    local ok, pair = pcall(Pokemon.abilities, species)
    if ok and type(pair) == "table" then
      local slot = tonumber(mon.abilityNum) or ((tonumber(mon.personality) or 0) % 2)
      id = tonumber(pair[slot + 1]) or 0
      if id == 0 then id = tonumber(pair[1]) or 0 end
    end
  end
  if not id or id == 0 then id = stored end
  local name = id and names[id]
  return type(name) == "string" and name or nil
end

--- A type's NAME ("WATER", "FAIRY") from its id (battle/types.lua Types.ID: Fairy is 18,
--- registered there by National Dex Gen 3 when it is installed) or from a name (upper-
--- cased as is). Unknown ids and MYSTERY (the ??? type) read as "NORMAL". The reverse map
--- is rebuilt whenever Types.ID grows (Nat Dex adds Fairy after this mod has loaded).
local typeNames, typeNamesSize = nil, -1
function EnginePatch.typeName(t)
  if type(t) == "string" then
    local name = t:upper()
    return (name == "MYSTERY" or name == "???" or name == "") and "NORMAL" or name
  end
  local id = tonumber(t)
  if not id then return "NORMAL" end
  local Types = loadModule("src.core.game3.battle.types")
  local ID = Types and type(Types.ID) == "table" and Types.ID or nil
  if ID then
    local n = 0
    for _ in pairs(ID) do n = n + 1 end
    if n ~= typeNamesSize then
      typeNames, typeNamesSize = {}, n
      for name, num in pairs(ID) do typeNames[num] = name end
    end
  end
  local name = typeNames and typeNames[id]
  if not name or name == "MYSTERY" then return "NORMAL" end
  return name
end

--- pokedex_data.lua: a species' Pokedex height in decimetres, by the engine's INTERNAL
--- species id (the entries are keyed by it: 304 = Taillow); nil when the Pokedex has no
--- entry for it.
function EnginePatch.heightDm(species)
  species = tonumber(species)
  if not species or species <= 0 then return nil end
  local Dex = loadModule("src.core.game3.pokedex_data")
  if not (Dex and Dex.init) then return nil end
  local ok = pcall(Dex.init)
  local raw = ok and type(Dex._entries) == "table" and Dex._entries[species]
  local h = type(raw) == "table" and tonumber(raw.height)
  return (h and h > 0) and h or nil
end

--- Loads the Pokedex the heights come from now (main.lua, as a save loads): its first load
--- parses every entry (~0.2 s without the JIT) and otherwise came with the first bird asked
--- about -- for a save made indoors, a hitch on stepping out of the door.
function EnginePatch.preloadHeights()
  EnginePatch.heightDm(1)
end

--- pokemon.lua:313 Pokemon.stats(species): the species' base-stat total (hp + atk + def
--- + spe + spa + spd), or nil when unknown.
-- (kept per species: asked every tick for the lead and per Wild Reacts check; a species' base
-- stats never change. Unknown answers are not kept -- the stat table may not be loaded yet)
local bstCache = {}
function EnginePatch.baseStatTotal(species)
  local hit = species ~= nil and bstCache[species]
  if hit then return hit end
  local Pokemon = loadModule(EnginePatch.READONLY.speciesTypes.mod)
  if not (Pokemon and Pokemon.stats) then return nil end
  local ok, st = pcall(Pokemon.stats, species)
  if not (ok and type(st) == "table") then return nil end
  local sum = 0
  for _, v in pairs(st) do
    if type(v) == "number" then sum = sum + v end
  end
  if sum <= 0 then return nil end
  if species ~= nil then bstCache[species] = sum end
  return sum
end

--- pokemon.lua Pokemon.speciesMeta(species): its two egg groups (Gen 3 numbering: 2 Water 1,
--- 9 Water 3, 12 Water 2 -- the fish -- 14 Dragon ...), or nil when unknown.
function EnginePatch.eggGroups(species)
  local Pokemon = loadModule(EnginePatch.READONLY.speciesMeta.mod)
  if not (Pokemon and Pokemon.speciesMeta) then return nil end
  local ok, m = pcall(Pokemon.speciesMeta, species)
  if not (ok and type(m) == "table") then return nil end
  return tonumber(m.eggGroup1), tonumber(m.eggGroup2)
end

local flyingCache = {}
--- Is the species Flying-type (either type)? Cached per species.
function EnginePatch.isFlying(species)
  species = tonumber(species)
  if not species then return false end
  local hit = flyingCache[species]
  if hit == nil then
    local a, b = EnginePatch.speciesTypes(species)
    hit = a == TYPE_FLYING or b == TYPE_FLYING
    -- 0 / 0 is also what an engine that has not loaded its type table yet answers: only a
    -- real answer is kept
    if a ~= 0 or b ~= 0 then flyingCache[species] = hit end
  end
  return hit
end

--- Is the species Water-type (either type)? (A sea bird dives for food; a swimmer breathes
--- there.) A form is a species of its own here; lib/engine_bw.lua takes its number as well.
function EnginePatch.isWaterType(species)
  local a, b = EnginePatch.speciesTypes(species)
  return a == TYPE_WATER or b == TYPE_WATER
end

local function currentDef()
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  if not (Map and Map.currentDef) then return nil end
  local ok, def = pcall(Map.currentDef)
  return ok and type(def) == "table" and def or nil
end

--- Is there open sky over this map: a town, city, route or ocean route (map_types.h 1,
--- 2, 3, 6) that is not flagged a cave, nor a Battle Pike / Pyramid floor. False when
--- unknown: no birds indoors, underground, under water.
function EnginePatch.skyAllowed(mapId)
  local def = currentDef()
  local mt = def and tonumber(def.mapType)
  if not (mt == 1 or mt == 2 or mt == 3 or mt == 6) then return false end
  local cave = def.cave
  if cave == true or (tonumber(cave) or 0) ~= 0 then return false end
  if mapId ~= nil and EnginePatch.isSweetScentFacility(mapId) then return false end
  return true
end

--- The ids of the maps joined to this one (map.lua:36 Map.neighborList, filled on every
--- map load from the header's connections). Empty when unknown.
function EnginePatch.neighbourMapIds()
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  local out = {}
  if not (Map and type(Map.neighborList) == "table") then return out end
  for _, n in ipairs(Map.neighborList) do
    local id = type(n) == "table" and (n.mapId or n.map)
    if id ~= nil then out[#out + 1] = id end
  end
  return out
end

--- The current weather id (weather.lua: 3 rain, 5 thunderstorm, 6 / 9 fog, 8 sandstorm,
--- 13 downpour ...), or nil.
function EnginePatch.weatherId()
  local FieldWeather = loadModule("src.core.game3.field_weather")
  if not (FieldWeather and FieldWeather.getWeather) then return nil end
  local ok, id = pcall(FieldWeather.getWeather)
  return ok and tonumber(id) or nil
end

-- (pair .. ":" .. mid) -> true / false: does that metatile draw anything over actors.
-- Cached, because the tileset's over-layer bytes are dropped when it leaves memory.
local coverCache = {}
local function metatileCovers(ts, mid)
  local NativeTileset = loadModule("src.core.game3.tileset_native")
  if not (NativeTileset and NativeTileset.slotFor) then return nil end
  local okS, slot = pcall(NativeTileset.slotFor, ts, mid)
  if not okS or type(slot) ~= "number" then return nil end
  -- tileset_native.lua scan_slot: a 12-byte header, two bytes per metatile, then 256
  -- palette-index bytes (16 x 16 pixels) per atlas slot; 0 = transparent
  local blob = ts.overBlob
  if type(blob) == "string" and #blob > 12 then
    local midCount = blob:byte(7) + blob:byte(8) * 256
    local base = 13 + midCount * 2 + slot * 256
    if base + 255 > #blob then return false end
    for i = base, base + 255 do
      if blob:byte(i) ~= 0 then return true end
    end
    return false
  end
  local data = ts.overImageData -- the same pixels as an image (blob already trimmed)
  if data and data.getPixel and ts.cols then
    local sx, sy = (slot % ts.cols) * 16, math.floor(slot / ts.cols) * 16
    for y = sy, sy + 15 do
      for x = sx, sx + 15 do
        local ok, _, _, _, a = pcall(data.getPixel, data, x, y)
        if ok and a and a > 0 then return true end
      end
    end
    return false
  end
  return nil
end

--- Does the map's own metatile at (x, y) draw over actors -- a tree canopy, a roof (the
--- upper map layer, field_view.lua drawNativeOverTiles)? Map tiles only: objects (a Cut
--- tree) are not part of it. nil when it cannot be told.
function EnginePatch.coversActors(x, y)
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  local NativeTileset = loadModule("src.core.game3.tileset_native")
  if not (Map and Map.worldMidAt and NativeTileset and NativeTileset.get) then return nil end
  local def = currentDef()
  if not def then return nil end
  local okM, mid, pair = pcall(Map.worldMidAt, x, y, def)
  if not (okM and mid and pair) then return nil end
  local key = tostring(pair) .. ":" .. tostring(mid)
  local hit = coverCache[key]
  if hit ~= nil then return hit end
  local okT, ts = pcall(NativeTileset.get, pair)
  if not (okT and type(ts) == "table") then return nil end
  if not ts.layered then coverCache[key] = false return false end
  local covers = metatileCovers(ts, mid)
  if covers ~= nil then coverCache[key] = covers end
  return covers
end

--- The metatile id drawn on (x, y) of the current map, or nil.
function EnginePatch.metatileAt(x, y)
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  local def = currentDef()
  if not (Map and Map.worldMidAt and def) then return nil end
  local ok, mid = pcall(Map.worldMidAt, x, y, def)
  return ok and tonumber(mid) or nil
end

--- Is (x, y) an object's cell (an NPC, an item ball, a Cut tree, a boulder)?
function EnginePatch.objectOn(x, y)
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)
  if not (Objects and Objects.at) then return false end
  local ok, obj = pcall(Objects.at, x, y)
  return ok and obj ~= nil
end

--- The current map's signposts: { {x, y}, ... } from its background events
--- (scripting/space.lua:200 def.bgEvents, type "sign"). Outdoors these are signs; the
--- caller only asks outdoors. Empty when unknown.
function EnginePatch.signCells()
  local def = currentDef()
  local out = {}
  local list = def and def.bgEvents
  if type(list) ~= "table" then return out end
  for _, ev in ipairs(list) do
    if type(ev) == "table" and ev.type == "sign" and tonumber(ev.x) and tonumber(ev.y) then
      out[#out + 1] = { x = tonumber(ev.x), y = tonumber(ev.y) }
    end
  end
  return out
end

--- Is (x, y) a cell nothing can walk onto (a wall, a tree trunk, a roof)?
function EnginePatch.isWall(x, y)
  local Collision = EnginePatch.collision()
  if not (Collision and Collision.isWalkable) then return false end
  local ok, walkable = pcall(Collision.isWalkable, x, y)
  return ok and walkable == false
end

--- Is (x, y) one of the current map's warp tiles -- a door, a cave mouth, stairs,
--- a ladder, an escalator (map.lua's def.warps, the same list warping reads)?
--- False with no map loaded. The follower uses it to walk out of a doorway
--- instead of appearing on it (lib/follower_adapter.lua).
-- a map's warp list as a set of cell keys, built once per list (path searches ask about
-- every cell they visit, and a town has dozens of warps); weak: gone with its map
local warpSets = setmetatable({}, { __mode = "k" })
local function warpKey(x, y) return (y + 32768) * 65536 + (x + 32768) end
local function warpSetOf(warps)
  local set = warpSets[warps]
  if not set then
    set = {}
    for _, w in ipairs(warps) do
      local wx = type(w) == "table" and tonumber(w.x)
      local wy = type(w) == "table" and tonumber(w.y)
      if wx and wy then set[warpKey(wx, wy)] = true end
    end
    warpSets[warps] = set
  end
  return set
end

function EnginePatch.isWarpCell(x, y)
  local Map = loadModule(EnginePatch.READONLY.mapCurrentDef.mod)
  x, y = tonumber(x), tonumber(y)
  if not (Map and Map.currentDef) or not (x and y) then return false end
  local ok, def = pcall(Map.currentDef)
  if not (ok and type(def) == "table" and type(def.warps) == "table") then return false end
  return warpSetOf(def.warps)[warpKey(x, y)] == true
end

--- May a Forager work here and now: the map's type is one of `allowedTypes`
--- (a set, e.g. { [3] = true, [4] = true } = routes and caves), it is not a
--- Safari Zone visit, and the player is neither surfing nor standing in water.
--- An unknown map type counts as NOT allowed.
function EnginePatch.forageAllowed(allowedTypes)
  local mt = EnginePatch.mapType()
  if not (mt and allowedTypes and allowedTypes[mt]) then return false end
  if EnginePatch.safariActive() then return false end
  local surf = EnginePatch.playerSurfState()
  if surf.surfing or surf.dismounting then return false end
  local cell = EnginePatch.playerCell()
  if cell and EnginePatch.isWater(cell.x, cell.y) then return false end
  return true
end

--- Puts `qty` of item `id` into the player's bag. False when the bag is full or
--- the id is unknown (nothing is added).
function EnginePatch.bagAdd(id, qty)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local Bag = loadModule(EnginePatch.READONLY.bagAdd.mod)
  local okS, session = pcall(Runtime and Runtime.getSession)
  if not (Bag and okS and type(session) == "table" and session.bag) then return false end
  local ok, added = pcall(Bag.add, session.bag, id, qty or 1)
  return ok and added == true
end

--- The item a wild `species` holds, rolled the game's own way: Ruby / Sapphire / Emerald ask
--- the encounter rules' `wildHeldItem` (pokeemerald CreateWildMon: 45% none, 50% the
--- species' common item, 5% its rare one, Compound Eyes 20 / 60 / 20); FireRed / LeafGreen
--- roll it the way battle/init.lua does when it builds a wild battle (50% common, 5% rare,
--- from speciesMeta). nil = holds nothing (or anything unreadable).
local heldPin = nil -- EnginePatch.pinWildHeldItem: { rules, orig, wrap }

local function encounterRules()
  local Encounters = EnginePatch.encounters()
  local okR, rules = pcall(function() return Encounters and Encounters.rules and Encounters.rules() end)
  return okR and type(rules) == "table" and rules or nil
end

--- Pins the item the next wild battle's foe holds (Ruby / Sapphire / Emerald: battle/init.lua
--- :599 rolls the wild foe's item through the encounter rules' `wildHeldItem` while it builds
--- the battle, on top of the encounter's own `item`). The NEXT call of that roll answers
--- `item` (0 = none) once and puts the rules back; this mod's own rolls (wildHeldItem below)
--- never use the pin. So a spawn's held item, rolled when it appeared (lib/spawn_manager.lua
--- `heldItem`, what Frisk shows), is the one the battle gives it. FireRed / LeafGreen take the
--- encounter's `item` as given and have no such roll (nothing pinned, false). Returns true when
--- pinned; `unpinWildHeldItem` (battle started / given up) takes a pin no roll used back.
function EnginePatch.pinWildHeldItem(item)
  EnginePatch.unpinWildHeldItem()
  local rules = encounterRules()
  if not (rules and type(rules.wildHeldItem) == "function") then return false end
  local pin = { rules = rules, orig = rules.wildHeldItem }
  pin.wrap = function(...)
    if heldPin == pin then
      EnginePatch.unpinWildHeldItem()
      return tonumber(item) or 0
    end
    return pin.orig(...)
  end
  rules.wildHeldItem = pin.wrap
  heldPin = pin
  return true
end

function EnginePatch.unpinWildHeldItem()
  local pin = heldPin
  heldPin = nil
  if pin and pin.rules.wildHeldItem == pin.wrap then pin.rules.wildHeldItem = pin.orig end
end

function EnginePatch.wildHeldItem(species)
  species = tonumber(species)
  if not species then return nil end
  local rules = encounterRules()
  local roll = rules and ((heldPin and heldPin.rules == rules and heldPin.orig) or rules.wildHeldItem)
  if type(roll) == "function" then
    local ok, item = pcall(roll, species)
    item = ok and tonumber(item) or nil
    return (item and item ~= 0) and item or nil
  end
  local Pokemon = loadModule(EnginePatch.READONLY.speciesMeta.mod)
  local ok, meta = pcall(Pokemon and Pokemon.speciesMeta, species)
  if not (ok and type(meta) == "table") then return nil end
  local common, rare = tonumber(meta.itemCommon) or 0, tonumber(meta.itemRare) or 0
  local r = math.random(0, 99)
  local item
  if common ~= 0 and rare ~= 0 then
    if r < 50 then item = common elseif r < 55 then item = rare end
  elseif common ~= 0 then
    if r < 50 then item = common end
  elseif rare ~= 0 then
    if r < 5 then item = rare end
  end
  return item
end

--- An item's name as the game shows it ("ORAN BERRY"), or nil.
function EnginePatch.itemName(id)
  local ItemsData = loadModule(EnginePatch.READONLY.itemInfo.mod)
  local ok, info = pcall(ItemsData and ItemsData.info, tonumber(id))
  if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then return info.name end
  return nil
end

--- Would `qty` of item `id` fit in the player's bag right now? False with no
--- session / bag or an unknown id. Nothing is added.
function EnginePatch.bagCanAdd(id, qty)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local Bag = loadModule(EnginePatch.READONLY.bagCanAdd.mod)
  local okS, session = pcall(Runtime and Runtime.getSession)
  if not (Bag and Bag.canAdd and okS and type(session) == "table" and session.bag) then return false end
  local ok, fits = pcall(Bag.canAdd, session.bag, id, qty or 1)
  return ok and fits == true
end

--- Every item the Forager may consider (see lib/forage_items.lua): the game's
--- own items by number, plus every item another mod registered with an index
--- from 900 up (WoobleDex: evolution items, held items, balls, TMs, key items ...),
--- each as its registry record says: `fieldUse == "evo"` = an evolution item (`extra`,
--- the evolution-style find); a record with a Bag use of its own (`effect`: Mints, Ability
--- Patch, EXP Candies, Tera Shards, form items) = a progression item, never found (`use`
--- "level"); else its own pocket (KEY_ITEMS never found, POKE_BALLS / TM_CASE their rules)
--- and price. Until 2026-12-17 every such item counted as an evolution item (a Mega Ring
--- or an Ability Patch could be dug up).
function EnginePatch.itemCatalog(mod)
  local ItemsData = loadModule(EnginePatch.READONLY.itemInfo.mod)
  local out = {}
  if not ItemsData then return out end
  local seen = {}
  for num = 1, 400 do
    local okI, info = pcall(ItemsData.info, num)
    if okI and type(info) == "table" and type(info.name) == "string"
        and info.name ~= "" and not info.name:find("^%?") then
      local okU, use = pcall(ItemsData.fieldUseKind, num)
      local okH, hm = pcall(ItemsData.isHm, num)
      local okT, tm = pcall(ItemsData.isTm, num)
      local okE, evo = pcall(ItemsData.isEvolutionStone, num)
      out[#out + 1] = {
        id = num, name = info.name, pocket = info.pocket, price = info.price,
        use = okU and use or "none", isHm = okH and hm == true,
        isTm = okT and tm == true, isEvo = okE and evo == true,
      }
      seen[num] = true
    end
  end
  local items = mod and mod.content and mod.content.items
  if items and type(items.each) == "function" then
    pcall(function()
      for id, value in items:each() do
        local index = type(value) == "table" and tonumber(value.index) or nil
        if index and index >= 900 and not seen[id] then
          seen[id] = true
          -- mod API 3 hands out portable records: what only Gen 3 has sits under `native`
          local own = type(value.native) == "table" and value.native or value
          local pocket = type(value.pocket) == "string" and value.pocket or "ITEMS"
          if (tonumber(own.importance or value.importance) or 0) > 0 then pocket = "KEY_ITEMS" end
          local evo = (own.fieldUse or value.fieldUse) == "evo"
          out[#out + 1] = {
            id = value.id or id, name = value.name or tostring(id), pocket = pocket,
            price = tonumber(value.price) or 0,
            use = evo and "evo" or (value.effect ~= nil and "level") or "none",
            extra = evo or nil, isEvo = evo, isTm = pocket == "TM_CASE",
          }
        end
      end
    end)
  end
  return out
end

--- A sound effect by its SE_* name (only SE_SUCCESS is probed). No-op when absent.
function EnginePatch.playSuccess()
  local Audio = loadModule(EnginePatch.READONLY.playSe.mod)
  local Ids = loadModule(EnginePatch.READONLY.seSuccess.mod)
  if not (Audio and Audio.playSe and Ids and Ids.SE_SUCCESS) then return false end
  return (pcall(Audio.playSe, Ids.SE_SUCCESS))
end

--- The menu cursor's click (SE_SELECT). No-op when the audio pieces are absent.
function EnginePatch.playSelect()
  local Audio = loadModule(EnginePatch.READONLY.playSe.mod)
  local Ids = loadModule("src.core.game3.se_ids")
  if not (Audio and Audio.playSe and Ids and Ids.resolve) then return false end
  return (pcall(function() Audio.playSe(Ids.resolve("SE_SELECT")) end))
end

--- A sound effect by its SE_* name ("SE_M_ROCK_THROW"), through the engine's own player:
--- Audio.playSe resolves the name for the running game (se_ids.lua, selected per game at
--- boot -- FireRed and Emerald number them differently) and scales it by the options
--- menu's SFX VOL (Audio._sfxVolume), so the game's slider -- muted included -- applies.
--- False when the audio pieces or the sound are absent.
function EnginePatch.playSeNamed(name, opts)
  local Audio = loadModule(EnginePatch.READONLY.playSe.mod)
  if not (Audio and Audio.playSe and type(name) == "string") then return false end
  local ok, played = pcall(Audio.playSe, name, opts)
  return ok and played ~= false
end

--- Width in px of `text` in the engine's dialogue font (0 when unavailable).
function EnginePatch.measureText(text, opts)
  local Font = loadModule(EnginePatch.READONLY.fontMeasure.mod)
  if not (Font and Font.measure) then return 0 end
  local ok, w = pcall(Font.measure, text, opts)
  return ok and tonumber(w) or 0
end

--- Which game layout the dialogue font is set up for: "rs" (Ruby / Sapphire /
--- Emerald) or "frlg" (FireRed / LeafGreen), nil without the font module. Its
--- small face sits in a different place in its cell on each. Only the Ruby /
--- Sapphire / Emerald profile hands the font a spec (with nativeLayout = "rs");
--- FireRed / LeafGreen have none, so `_spec` is nil there -- that is NOT "unknown".
function EnginePatch.fontLayout()
  local Font = loadModule(EnginePatch.READONLY.fontMeasure.mod)
  if not Font then return nil end
  local spec = Font.sync and Font.sync() or Font._spec
  return (type(spec) == "table" and spec.nativeLayout == "rs") and "rs" or "frlg"
end

--- Draws `text` in the engine's dialogue font at canvas pixel (x, y); returns the
--- text's width (0 when the font is unavailable).
function EnginePatch.drawText(text, x, y, opts)
  local Font = loadModule(EnginePatch.READONLY.fontDraw.mod)
  if not (Font and Font.draw and Font.measure) then return 0 end
  local ok, w = pcall(Font.measure, text, opts)
  local width = ok and tonumber(w) or 0
  -- the engine's default text colour is white (made for its dark message frames):
  -- unless the caller picked one, use the dark "normal" colours so it reads on a light plate;
  -- `colorName` picks one of the font's own colour sets by name ("WHITE" on a dark plate)
  if not (opts and (opts.colors or opts.color)) and Font.COLOR and Font.COLOR.NORMAL then
    local copy = {}
    for k, v in pairs(opts or {}) do copy[k] = v end
    copy.colors = (copy.colorName and Font.COLOR[copy.colorName]) or Font.COLOR.NORMAL
    copy.colorName = nil
    opts = copy
  end
  pcall(Font.draw, text, x, y, opts)
  return width
end

--- Can a creature stand on this cell: dry, walkable, nothing on it.
function EnginePatch.cellFree(cx, cy)
  local Collision = EnginePatch.collision()
  if not (Collision and Collision.isWalkable) then return false end
  local okK, walkable = pcall(Collision.isWalkable, cx, cy)
  if not (okK and walkable) then return false end
  local okW, water = pcall(Collision.isWater, cx, cy)
  if okW and water then return false end
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)
  if Objects and Objects.at then
    local okO, obj = pcall(Objects.at, cx, cy)
    if okO and obj then return false end
  end
  return true
end

--- A water cell a swimming creature can be in: water, inside the map, nothing (an
--- object, a rock) on it. The Battler swims out to water spawns through these
--- (lib/overworld_battle.lua); cellFree keeps everything else on land.
function EnginePatch.waterFree(cx, cy)
  local Collision = EnginePatch.collision()
  if not Collision then return false end
  local okW, water = pcall(Collision.isWater, cx, cy)
  if not (okW and water) then return false end
  if type(Collision.inBounds) == "function" then
    local okB, inside = pcall(Collision.inBounds, cx, cy)
    if okB and not inside then return false end
  end
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)
  if Objects and Objects.at then
    local okO, obj = pcall(Objects.at, cx, cy)
    if okO and obj then return false end
  end
  return true
end

--- The party menu module (the role rows edit its ACTIONS list).
function EnginePatch.partyMenu()
  return loadModule(EnginePatch.TARGETS.partyMenuUpdate.mod)
end

--- The party as a plain list (slot order), or {} without a session.
function EnginePatch.partyMons(out)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local ok, session = pcall(Runtime and Runtime.getSession)
  -- (`out`: filled in place, for a caller asking every tick; it reads it at once)
  if out then
    for i = #out, 1, -1 do out[i] = nil end
  else
    out = {}
  end
  if not (ok and type(session) == "table" and type(session.party) == "table") then return out end
  for i = 1, 6 do
    if type(session.party[i]) == "table" then out[#out + 1] = session.party[i] end
  end
  return out
end

--- True while a battle owns the screen (the party menu's switch rows differ).
function EnginePatch.battleActive()
  local Battle = loadModule("src.core.game3.battle")
  if not (Battle and Battle.isActive) then return false end
  local ok, active = pcall(Battle.isActive)
  return ok and active == true
end

--- Is the battle transition (the swirl / flash before a battle opens) playing? nil when
--- this engine cannot say (no BattleTransition module): callers fall back to a time limit.
--- battle_transition.lua isActive; BattleBridge.start plays it, then Battle.start.
function EnginePatch.battleTransitionActive()
  local BT = loadModule("src.core.game3.battle_transition")
  if not (BT and BT.isActive) then return nil end
  local ok, active = pcall(BT.isActive)
  if not ok then return nil end
  return active == true
end

function EnginePatch.leadPartySpecies()
  local mon = EnginePatch.leadPartyMon()
  return mon and tonumber(mon.species) or nil
end

--- src/world/game3/Follower.lua's current npc record (nil when no
--- follower is spawned -- e.g. the option is off or mid-map-transition).
--- `npc.sprite` is a renderer, read by Follower.actor() at draw time; see
--- lib/follower_adapter.lua's followerTick.
function EnginePatch.followerCurrent()
  local Follower = loadModule(EnginePatch.TARGETS.followerUpdate.mod)
  if not (Follower and Follower.current) then return nil end
  local ok, npc = pcall(Follower.current)
  if ok then return npc end
  return nil
end

--- The player's surf state: { surfing, dismounting } -- `surfing` is true from
--- the hop onto the water until the dismount onto land begins (player.lua
--- Player.surfHopping / surfing / dismounting). Both false without a player.
local surfState = { surfing = false, dismounting = false }
function EnginePatch.playerSurfState()
  -- (one table, refilled: the follower asks every tick; callers read it at once, never keep it)
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  surfState.surfing = Player ~= nil and (Player.surfing == true or Player.surfHopping == true)
  surfState.dismounting = Player ~= nil and Player.dismounting == true
  return surfState
end

--- Is the player riding a bike (player.lua Player.biking, either bike)? The follower
--- goes into its ball until they get off (lib/follower_adapter.lua).
function EnginePatch.playerBiking()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  return Player ~= nil and Player.biking == true
end

--- Is the player flying or teleporting away / in? (field_effects.lua: the Fly bird leaving
--- its ball through the fly-off, the landing swoop, Teleport; `Player.flyRide`, the hidden
--- player between them, field.lua `Field._flyLanding`.) The partner rides in its ball.
local TRAVEL_ANIMS = { fly_out = true, fly_in = true, teleport_out = true, teleport_in = true }
function EnginePatch.playerTraveling()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if Player and (Player.flyRide == true or Player.visible == false) then return true end
  local Field = loadModule("src.core.game3.field")
  if Field and Field._flyLanding == true then return true end
  local FieldEffects = loadModule("src.core.game3.field_effects")
  local anims = FieldEffects and FieldEffects._anims
  if type(anims) == "table" then
    for i = 1, #anims do
      local a = anims[i]
      if type(a) == "table" and TRAVEL_ANIMS[a.kind] then return true end
    end
  end
  return false
end

--- The Fly cutscene's live animations (field_effects.lua startFlyOut / startFlyIn): fills
--- `out` with each fly_out / fly_in entry ({ kind, bird = { x, x2, y, y2, cb, attached,
--- aff = { scale, rot }, invisible, done } }; GBA screen px, the player's spot at (120, 72))
--- and returns how many. The entries are the engine's own: read them, never change them.
function EnginePatch.flyAnims(out)
  local n = 0
  local FieldEffects = loadModule("src.core.game3.field_effects")
  local anims = FieldEffects and FieldEffects._anims
  if type(anims) == "table" then
    for i = 1, #anims do
      local a = anims[i]
      if type(a) == "table" and (a.kind == "fly_out" or a.kind == "fly_in") and type(a.bird) == "table" then
        n = n + 1
        out[n] = a
      end
    end
  end
  for i = #out, n + 1, -1 do out[i] = nil end
  return n
end

--- The player's sprite offset (player.lua spriteXOffset / spriteYOffset: riding the Fly
--- bird, field_effects.lua bird_attach_player) and elevation.
function EnginePatch.playerRide()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player then return 0, 0, 3 end
  return tonumber(Player.spriteXOffset) or 0, tonumber(Player.spriteYOffset) or 0, tonumber(Player.elevation) or 3
end

--- Lift the player over everything (field_view.lua actorPriority: Player.oamPriority 1 =
--- the over-actors pass, over roofs and trees; fixedPriority + subpriority 1 = after every
--- other actor there) while riding the Fly Mount, as the engine's own bird drew over all --
--- `on` false puts back what this set (only if nothing else changed it meanwhile). The
--- engine's Teleport / Dig effects use the same fields (field_effects.lua).
local lifted
function EnginePatch.liftPlayer(on)
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player then return false end
  if on then
    if not lifted then
      lifted = { oam = Player.oamPriority, fixed = Player.fixedPriority, sub = Player.subpriority }
    end
    Player.oamPriority, Player.fixedPriority, Player.subpriority = 1, true, 1
    return true
  end
  if lifted then
    if Player.oamPriority == 1 then Player.oamPriority = lifted.oam end
    if Player.fixedPriority == true then Player.fixedPriority = lifted.fixed end
    if Player.subpriority == 1 then Player.subpriority = lifted.sub end
    lifted = nil
  end
  return true
end

--- The move number of FLY (field_moves.lua MOVES.FLY; 19 in every Gen 3 game).
function EnginePatch.flyMoveId()
  local FieldMoves = loadModule(EnginePatch.TARGETS.fieldMovesFromMenu.mod)
  local id = FieldMoves and type(FieldMoves.MOVES) == "table" and tonumber(FieldMoves.MOVES.FLY)
  return id or 19
end

--- Sets one of a mod's options exactly as the Mod Manager does: its own
--- ManagerState:setOption (src/mods/ManagerState.lua -- save.options.modOptions, the
--- loader's table, the options file, `mod.options_changed`; refused in Safe Mode), run on
--- a stand-in state carrying only `game`. True when it ran. Mods can read options
--- (mod.options:get) but have no setter of their own.
function EnginePatch.setModOption(game, modId, key, value)
  local ManagerState = loadModule("src.mods.ManagerState")
  if not (type(game) == "table" and ManagerState and type(ManagerState.setOption) == "function") then
    return false
  end
  local state = setmetatable({ game = game, notify = function() end }, { __index = ManagerState })
  local ok, result = pcall(ManagerState.setOption, state, modId, key, value)
  return ok and result ~= false
end

--- The running game (Runtime._game), or nil.
function EnginePatch.currentGame()
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local game = Runtime and (Runtime._game or (type(Runtime.getGame) == "function" and Runtime.getGame()))
  return type(game) == "table" and game or nil
end

--- The player's world pixel position (tile top-left, interpolated mid-step),
--- or nil without a player.
function EnginePatch.playerPixel()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player or type(Player.px) ~= "number" or type(Player.py) ~= "number" then return nil end
  return Player.px, Player.py
end

--- player.lua:62 Player.running -- true while the player is actively
--- running (held Run button / Running Shoes engaged). Read directly, not
--- wrapped -- see the `playerRunning` READONLY entry's `kind = "data"`.
--- Used by lib/follower_adapter.lua to pick walk vs run frames for the
--- follower (wild Pokemon never run).
function EnginePatch.playerIsRunning()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player then return false end
  return Player.running == true
end

--- The field view's size in world px (field_view.lua sets FieldView._viewW/_viewH each
--- frame: the canvas it draws), or the GBA screen (240 x 160) when it is not known.
--- Used with the camera that collectActors receives to skip off-screen wild Pokemon.
function EnginePatch.viewSize()
  local ok, FieldView = pcall(loadModule, "src.core.game3.field_view")
  local w = ok and type(FieldView) == "table" and tonumber(FieldView._viewW)
  local h = ok and type(FieldView) == "table" and tonumber(FieldView._viewH)
  return w or 240, h or 160
end

--- The player's cell as { x, y, moving, targetX, targetY }, or nil when the
--- Player module is unavailable. player.lua only updates cellX/cellY when a
--- step FINISHES (finishStep), so `x, y` is where the player is standing
--- right now; while `moving` the cell being stepped into is target*.
-- ONE table, refilled on every call: it is asked ~30 places a tick (each wild step
-- checks it), and a fresh table each time was a good part of the per-tick garbage.
-- Callers read it right away and never keep or change it.
local playerCellOut = {}
function EnginePatch.playerCell()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  if not Player or type(Player.cellX) ~= "number" or type(Player.cellY) ~= "number" then
    return nil
  end
  local c = playerCellOut
  c.x, c.y, c.moving = Player.cellX, Player.cellY, Player.moving == true
  c.targetX, c.targetY = Player.targetX, Player.targetY
  c.facing = type(Player.facing) == "string" and Player.facing or nil -- player.lua:66
  return c
end

--- Whether the player's Pokedex has `speciesId` (engine-internal id) seen
--- as caught/owned. dex.lua:242. Returns false with no session/dex.
function EnginePatch.isCaught(speciesId)
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local Dex = loadModule(EnginePatch.READONLY.isCaught.mod)
  if not (Runtime and Dex) then return false end
  local ok, session = pcall(Runtime.getSession)
  if not (ok and type(session) == "table" and session.dex) then return false end
  local okC, caught = pcall(Dex.isCaught, session.dex, speciesId)
  return okC and caught == true
end

--- Plays the species' cry through the engine's own audio (internal species
--- id, as the field-move "show mon" scene passes it). False when unavailable.
function EnginePatch.playCry(speciesId)
  local Audio = loadModule(EnginePatch.READONLY.playCry.mod)
  if not (Audio and Audio.playCry) then return false end
  return (pcall(Audio.playCry, speciesId, 0))
end

--- Has the last cry finished? True when it cannot be told (no audio), so a
--- caller never waits on a cry that will not end.
function EnginePatch.cryFinished()
  local Audio = loadModule(EnginePatch.READONLY.cryFinished.mod)
  if not (Audio and Audio.isCryFinished) then return true end
  local ok, done = pcall(Audio.isCryFinished)
  return not ok or done == true
end

--- Is the nurse's heal machine running (pokecenter_heal.lua PokecenterHeal.isActive: the
--- Poke Balls on the tray, the jingle)? The follower goes into its ball meanwhile.
--- The hour of the day, 0-23: the game's own clock where it keeps one (Ruby / Sapphire /
--- Emerald: rtc.lua calcLocalTime, as the day / night evolutions read it), else the
--- computer's (FireRed / LeafGreen have no clock). nil when neither can be read.
function EnginePatch.localHour()
  local Rtc = loadModule("src.core.game3.rtc")
  local Runtime = loadModule(EnginePatch.READONLY.getSession.mod)
  local okS, session = pcall(Runtime and Runtime.getSession)
  if Rtc and Rtc.enabled and Rtc.calcLocalTime and okS and session then
    local okE, on = pcall(Rtc.enabled, session)
    if okE and on then
      local okT, t = pcall(Rtc.calcLocalTime, session)
      local h = okT and type(t) == "table" and tonumber(t.hours)
      if h then return math.floor(h) % 24 end
    end
  end
  local okD, d = pcall(os.date, "*t")
  return okD and type(d) == "table" and tonumber(d.hour) or nil
end

--- True while a render pipeline draws the world (SuperVoxel69's 3D view ...): the engine
--- then draws every actor as an upright card around its own tile (display.lua
--- drawClaimedField -> FieldView billboard pass; SuperVoxel69 cuts each card to a fixed
--- box round the actor's feet), so the follower's flat-view spacing / ducking only cut it.
--- False when unknown (no Pipelines module, an older engine).
function EnginePatch.cardActors()
  local Pipelines = loadModule("src.render.Pipelines")
  if not (Pipelines and Pipelines.worldPipeline) then return false end
  local ok, id = pcall(Pipelines.worldPipeline)
  return ok and id ~= nil
end

function EnginePatch.healingActive()
  local Heal = loadModule("src.core.game3.pokecenter_heal")
  if not (Heal and Heal.isActive) then return false end
  local ok, on = pcall(Heal.isActive)
  return ok and on == true
end

--- Tagged field input lock (Field.lock / unlock). No-ops without the field.
-- Field.unlock silently does nothing while a Fly landing, a fall warp, a field callback (a
-- door / Teleport warp) or the forest map preview runs (field.lua Field.unlock). A tag of ours
-- let go then would stay locked for good (no moving, no menu): such a tag is noted and let go
-- again every tick (EnginePatch.retryUnlocks, from the follower tick) until it is gone.
local unlockPending = {}

function EnginePatch.lockField(tag)
  if tag ~= nil then unlockPending[tag] = nil end
  local Field = loadModule(EnginePatch.READONLY.fieldLock.mod)
  if not (Field and Field.lock) then return false end
  return (pcall(Field.lock, tag))
end

--- Is the field lock `tag` still held?
function EnginePatch.fieldLockHeld(tag)
  local Field = loadModule(EnginePatch.READONLY.fieldLock.mod)
  local locks = Field and rawget(Field, "_locks")
  return type(locks) == "table" and locks[tag or "default"] ~= nil
end

function EnginePatch.unlockField(tag)
  local Field = loadModule(EnginePatch.READONLY.fieldUnlock.mod)
  if not (Field and Field.unlock) then return false end
  local ok = pcall(Field.unlock, tag)
  if tag ~= nil then
    unlockPending[tag] = EnginePatch.fieldLockHeld(tag) or nil
  end
  return ok
end

--- Lets go again of every tag whose unlock the engine ignored (see unlockField). Cheap
--- when there is none.
function EnginePatch.retryUnlocks()
  if next(unlockPending) == nil then return end
  for tag in pairs(unlockPending) do
    EnginePatch.unlockField(tag)
  end
end

--- The arms-up field-move pose for `ticks` ticks (also holds the player still).
function EnginePatch.playerPose(ticks)
  local Player = loadModule(EnginePatch.READONLY.startFieldMove.mod)
  if not (Player and Player.startFieldMove) then return false end
  return (pcall(Player.startFieldMove, ticks))
end

--- The player's elevation layer (what an actor drawn with them must match).
function EnginePatch.playerElevation()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  return Player and tonumber(Player.elevation) or 3
end

--- The player's facing ("up" | "down" | "left" | "right"), or nil.
function EnginePatch.playerFacing()
  local Player = loadModule(EnginePatch.READONLY.playerRunning.mod)
  local f = Player and Player.facing
  if f == "up" or f == "down" or f == "left" or f == "right" then return f end
  return nil
end

--- How many cells in a row, starting NEXT to (cx, cy) and heading `dir`, are
--- dry walkable ground with nothing standing on them -- capped at `max`. A
--- thrown ball lands that far out (see lib/follower_actions.lua).
function EnginePatch.freeCellsAhead(cx, cy, dir, max)
  local d = FACING_DELTA[dir]
  local Collision = EnginePatch.collision()
  if not (d and Collision and Collision.isWalkable) then return 0 end
  local Objects = loadModule(EnginePatch.READONLY.objectAt.mod)
  local n = 0
  for i = 1, max or 3 do
    local tx, ty = cx + d[1] * i, cy + d[2] * i
    local okK, walkable = pcall(Collision.isWalkable, tx, ty)
    local okW, water = pcall(Collision.isWater, tx, ty)
    if not (okK and walkable) or (okW and water) then break end
    if Objects and Objects.at then
      local okO, obj = pcall(Objects.at, tx, ty)
      if okO and obj then break end
    end
    n = n + 1
  end
  return n
end

return EnginePatch
