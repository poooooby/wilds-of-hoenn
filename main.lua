-- Vivid Worlds, formerly Wilds of Hoenn (id: wilds_of_hoenn, kept): visible wild Pokemon for Ruby,
-- Sapphire and Emerald.
--
-- Architecture
--   lib/engine_patch.lua    - the ONLY module touching src/core/game3 (see
--                             its header for why: RSE has no mod seam yet
--                             for a visible overworld actor)
--   lib/config.lua          - option defaults/getters, options.lua loader
--   lib/sprite_source.lua   - national-dex -> walker sheet path (Wilds art)
--   lib/actor_renderer.lua  - true-color 16x96 walker sheet draw
--   lib/encounter_source.lua- per-map eligible cells + wild table presence
--   lib/shiny.lua           - Gen 3 shiny check + Boosted re-roll
--   lib/behavior.lua        - Idle/Roam movement
--   lib/spawn_manager.lua   - entity lifecycle (the mod's core state)
--   lib/vacancies.lua       - patches waiting for a new wild Pokemon
--   lib/battle_trigger.lua  - player-bump -> wild battle, same mon
--   lib/follower_adapter.lua- party follower sprite (public hook, no patch)
--   lib/portrait_ui.lua     - PMDCollab portrait drawn above dialogue messages
--   lib/follower_interaction.lua - face the follower + A: Pet/Play/Talk menu
--   lib/interaction_limiter.lua  - cooldowns, window budget, abuse lock-out for it
--   options.lua             - Mod Manager option schema
--
-- Gen 3 only: runs on Ruby / Sapphire / Emerald (layout "rse") and FireRed /
-- LeafGreen (layout "frlg") -- they share every game3 module patched here --
-- and installs nothing on any other game (EnginePatch.layoutName() == nil).
--
-- Fail-safe: if EnginePatch.probe() finds any engine touch point has moved
-- (a gen1recomp update), this mod logs exactly what and installs nothing
-- -- vanilla play is always the fallback, never a crash.

return function(mod)
  local V = { mod = mod, path = mod.path }

  local function chunkFor(rel)
    local source = mod:read(rel)
    if not source then
      error(("wilds_of_hoenn: %s is missing"):format(rel), 0)
    end
    local loadcode = loadstring or load
    local chunk, err = loadcode(source, "@" .. mod.path .. "/" .. rel)
    if not chunk then
      error(("wilds_of_hoenn: %s did not compile: %s"):format(rel, tostring(err)), 0)
    end
    return chunk
  end

  local modules = {}
  function V.require(name)
    local hit = modules[name]
    if hit ~= nil then return hit end
    local value = chunkFor("lib/" .. name .. ".lua")(V)
    modules[name] = value
    return value
  end

  local Config = V.require("config")
  local HdField = V.require("hd_field")
  local GrassCover = V.require("grass_cover")
  local PanelMarks = V.require("panel_marks")
  local SignatureFx = V.require("signature_fx")
  local FlyMount = V.require("fly_mount")
  local EnginePatch = V.require("engine_patch")
  local SpriteAtlas = V.require("sprite_atlas")
  local PmdRip = V.require("pmd_rip")
  local PmdRipHud = V.require("pmd_rip_hud")
  local PmdNotice = V.require("pmd_notice")
  local SpawnFilters = V.require("spawn_filters")
  local OptionsPage = V.require("options_page")
  local SpawnManager = V.require("spawn_manager")
  local ActorRenderer = V.require("actor_renderer")
  local SpritePrefetch = V.require("sprite_prefetch")
  local BattleTrigger = V.require("battle_trigger")
  local FollowerAdapter = V.require("follower_adapter")
  local PortraitUI = V.require("portrait_ui")
  local FollowerInteraction = V.require("follower_interaction")
  local Companion = V.require("companion")
  local LevelReady = V.require("level_ready")
  local HolderReady = V.require("holder_ready")
  local Forager = V.require("forager")
  local ForageSource = V.require("forage_source")
  local OverworldBattle = V.require("overworld_battle")
  local PartyRoles = V.require("party_roles")
  local Reflection = V.require("reflection")
  local ModernSpawns = V.require("modern_spawns_bridge")
  local Shiny = V.require("shiny")
  local SkyFlyers = V.require("sky_flyers")
  local WildDouble = V.require("wild_double")
  local WaterLife = V.require("water_life")
  local LocalScenes = V.require("local_scenes")
  local Phenomena = V.require("phenomena")

  -- the Language option (lib/i18n.lua): set before the options are defined, so their
  -- labels are already in it; a change re-labels them at once
  local I18n = V.require("i18n")
  I18n.setLanguage(Config.language(mod))
  Config.defineOptions(mod)
  -- option values are cached from here on (lib/config.lua); a change clears them first,
  -- before any other handler reads the new value. By PRIORITY, not by being registered
  -- first: the engine's Events:on re-sorts its listeners with table.sort, which is not
  -- stable, so listeners of one priority run in no set order (a switch back to the PMD
  -- style read the old style and never started the official art's rebuild)
  Config.cacheOptions(true)
  mod.events:on("mod.options_changed", function(ev)
    if ev and ev.mod == mod.id then Config.optionsChanged() end
  end, 1000)
  mod.events:on("mod.options_changed", function(ev)
    if not (ev and ev.mod == mod.id and ev.key == "language") then return end
    I18n.setLanguage(Config.language(mod))
    Config.defineOptions(mod)
  end)
  HdField.setSpeciesSizes(Config.get(mod, "species_sizes"))

  -- Pure asset I/O, no engine dependency: safe to try regardless of game
  -- version. A repo checkout or --no-atlas build has no assets/atlas/
  -- index, so this is a normal, silent false everywhere except a release
  -- ZIP built with the atlas (scripts/build-mod.py's default mode).
  local atlasOk, atlasReason = SpriteAtlas.install(mod)
  SpriteAtlas.configure({ maxShards = Config.ATLAS_MAX_SHARDS, maxImages = Config.ATLAS_MAX_IMAGES })
  mod.log:info("[wilds_of_hoenn] sprite atlas: %s", atlasOk and "installed" or tostring(atlasReason))
  -- The big JSON indexes are decoded now, while the game boots, not in the middle of
  -- play: the PMD index (1.1 MB) used to be read on the first map's first spawn
  -- (~146 ms in game), each atlas family's on its first sheet.
  do
    local t0 = os.clock()
    local families = atlasOk and SpriteAtlas.preload() or 0
    if Config.hasPmdArt(mod) then V.require("sprite_source").pmdIndex(mod) end
    -- the effects' pixel art, baked into its one shared image (every module that adds to it)
    for _, name in ipairs({ "finisher_fx", "popup_text", "wild_emote" }) do V.require(name) end
    V.require("pixel_shapes").bake()
    mod.log:info("[wilds_of_hoenn] indexes read at boot (%d atlas families): %.0f ms", families,
      (os.clock() - t0) * 1000)
  end

  mod.exports = mod.exports or {}
  mod.exports.version = "2.6.0"
  mod.exports.engineReady = false
  -- Public extension points for consumers; defaults stay unchanged.
  mod.exports.spriteAtlas = SpriteAtlas
  -- Event renderers need frame layout and pixels, without owning a cached ImageData.
  -- Return RGBA bytes, cell width/height, columns, family ("pmd" has four
  -- direction rows, "hgss" has eighteen frames). Missing art returns nil.
  mod.exports.eventSheet = function(dex, role)
    if type(dex) ~= "number" or dex < 1 or dex > 386 or dex % 1 ~= 0 then return nil end
    local source = V.require("sprite_source")
    if role == "flight" or Config.spriteStyle(mod) == "pmd" then
      local anim = role == "flight" and "fly" or "idle"
      local info = source.pmdInfo(mod, dex)
      local cell = info and info[anim]
      local path = cell and source.pmdPath(info, anim, dex, false)
      if path then
        local data
        if PmdRip.serves(path) then
          data = PmdRip.imageData(mod, path)
        else
          data = SpriteAtlas.sheetData(mod, path)
        end
        if data and data:getWidth() == cell.cw * cell.cols and data:getHeight() == cell.ch * 4 then
          return data:getString(), cell.cw, cell.ch, cell.cols, "pmd"
        end
      end
    end
    local path = source.normalPath(mod, dex)
    local data = path and SpriteAtlas.sheetData(mod, path)
    if data and data:getHeight() == data:getWidth() * 18 then
      return data:getString(), data:getWidth(), data:getWidth(), 1, "hgss"
    end
    return nil
  end
  mod.exports.enginePatch = EnginePatch
  mod.exports.hdField = HdField
  -- species swaps from other mods (version exclusives in both games ...), applied when a
  -- visible Pokemon is rolled so the one you see is the one you fight (lib/spawn_filters.lua)
  mod.exports.addSpawnFilter = SpawnFilters.add
  mod.exports.removeSpawnFilter = SpawnFilters.remove

  local layout = EnginePatch.layoutName()
  if not layout then
    mod.log:info("[wilds_of_hoenn] not a supported game (Ruby/Sapphire/Emerald/FireRed/LeafGreen/HeartGold/SoulSilver/Black/White) -- installing nothing")
    return
  end
  mod.exports.layout = layout

  local ok, missing = EnginePatch.probe()
  if not ok then
    mod.log:warn("[wilds_of_hoenn] engine probe failed, visible spawns disabled:")
    for _, m in ipairs(missing) do
      mod.log:warn("[wilds_of_hoenn]   missing: %s", m)
    end
    return
  end

  local spawnManager = SpawnManager.new(mod)
  -- a map's Pokemon sprites loaded ahead, in quiet frames (lib/sprite_prefetch.lua)
  local spritePrefetch = SpritePrefetch.new(mod)
  -- flying Pokemon in the sky; wild Flying types arrive and leave through it
  local skyFlyers = SkyFlyers.new(mod, {
    occupied = function(x, y) return spawnManager:blocksCell(x, y) end,
  })
  spawnManager.sky = skyFlyers
  -- a high bird overhead now and then comes down into the field (a real wild Pokemon)
  skyFlyers.onLand = function(b) return spawnManager:landFromSky(b) end
  -- an aggressive bird perched in town may come down at the player instead of flying off
  skyFlyers.onAttack = function(b) return spawnManager:skyAttack(b) end
  -- a sea bird up from its dive may stay on the water with its catch (a real wild Pokemon)
  skyFlyers.onSurface = function(b) return spawnManager:diverSurface(b) end
  -- fish leaping, whales surfacing (ambient)
  local waterLife = WaterLife.new(mod, {
    occupied = function(x, y) return spawnManager:blocksCell(x, y) end,
    -- real wild spawns already leaping / spouting here (Wild Ecology): no ambient copy
    spawnHas = function(kind) return Config.wildReacts(mod) and spawnManager:hasWaterKind(kind) end,
  })
  spawnManager.water = waterLife -- wild fish swim in / out under the sea
  -- little moments in a few places (Lavender's ghosts, Petalburg Woods' bugs, Fortree's Tropius)
  local localScenes = LocalScenes.new(mod)
  local battleTrigger = BattleTrigger.new(mod, spawnManager, mod.log)
  -- a wild Pokemon chasing the player catches up (lib/wild_reactions.lua): the battle
  spawnManager.onContact = function(e) battleTrigger:onChaserContact(e) end
  -- shaking grass, dust clouds, rippling water, flying shadows (lib/phenomena.lua): a rare
  -- Pokemon is met through the normal wild battle, an item goes in the Bag
  local phenomena = Phenomena.new({
    enabled = function() return not EnginePatch.isBw and Config.phenomenaOn(mod) end,
    badge = EnginePatch.hasBadge,
    mapType = EnginePatch.mapType,
    mapId = function() return spawnManager.mapId end,
    blocked = function()
      return EnginePatch.safariActive()
        or (spawnManager.mapId ~= nil and EnginePatch.isSweetScentFacility(spawnManager.mapId))
    end,
    fieldBusy = EnginePatch.fieldBusy,
    gameFree = function()
      return EnginePatch.gameFree() and not EnginePatch.uiBusy() and not EnginePatch.isMessageOpen()
    end,
    contactBusy = function() return battleTrigger:isPending() or battleTrigger.contact ~= nil end,
    playerCell = EnginePatch.playerCell,
    surfing = function()
      local s = EnginePatch.playerSurfState()
      return s ~= nil and s.surfing == true
    end,
    surfUsable = function() return EnginePatch.hmUsable("SURF") end,
    cellFree = EnginePatch.cellFree,
    waterFree = EnginePatch.waterFree,
    isGrass = EnginePatch.isGrass,
    terrainAt = EnginePatch.terrainAt,
    isWarp = EnginePatch.isWarpCell,
    bridgeAt = EnginePatch.isBridge,
    skyOpen = function() return EnginePatch.skyAllowed(spawnManager.mapId) end,
    occupied = function(x, y) return spawnManager:blocksCell(x, y) end,
    wildAt = function(x, y) return spawnManager:entityAt(x, y) ~= nil end,
    tableFor = EnginePatch.tableFor,
    known = EnginePatch.speciesForNational,
    flies = SkyFlyers.flies,
    catalog = function() return EnginePatch.itemCatalog(mod) end,
    bagCanAdd = EnginePatch.bagCanAdd,
    bagAdd = EnginePatch.bagAdd,
    itemName = function(id) return type(id) == "number" and EnginePatch.itemName(id) or nil end,
    showMessage = function(text) EnginePatch.showMessage(text) end,
    playFound = EnginePatch.playSuccess,
    startPokemon = function(spot, species, level)
      local e = spawnManager:placePhenomenon(spot.kind == "water" and "water" or "land",
        spot.x, spot.y, species, level)
      if not e then return false end
      if not battleTrigger:meet(e, spot.x, spot.y) then
        spawnManager:despawn(e.id)
        return false
      end
      return true
    end,
    startRipple = EnginePatch.startRipple,
    ripplesAt = EnginePatch.ripplesAt,
    grassRustle = EnginePatch.grassRustle,
    grassCover = EnginePatch.grassCover,
    viewSize = EnginePatch.viewSize,
    elevation = EnginePatch.playerElevation,
    log = function(...) mod.log:info(...) end,
  })
  mod.exports.phenomena = phenomena
  local companion = Companion.new(mod, { followLead = function() return Config.followLeadOn(mod) end })
  local partyRoles = PartyRoles.new(companion)
  if EnginePatch.isDs then
    mod.hooks:wrap("ui.party.submenu", function(next, game, items, mon, ctx)
      local list = next(game, items, mon, ctx)
      if not (type(ctx) == "table" and ctx.overworld) or EnginePatch.battleActive() then return list end
      return partyRoles:dsRows(list, mon)
    end)
  end
  if EnginePatch.isDs then
    -- (settings: the DS games' own OPTIONS screen has a MODS row, src/core/ds/ModSettings.lua)
    -- the game is left for the launcher: let go of the engine (it keeps its DS modules)
    mod.events:on("session.ending", function() EnginePatch.uninstall() end)
  end
  local followerAdapter = FollowerAdapter.new(mod, companion)
  -- the official PMD art (rebuilt from the player's Explorers of Sky ROM, lib/pmd_rip.lua):
  -- hidden until its cache is complete, then every sprite on the field is rebuilt with it
  if Config.hasPmdArt(mod) then
    local SpriteSource = V.require("sprite_source")
    PmdRip.init(mod, SpriteSource.pmdIndex(mod), SpriteSource.portraitIndex(mod),
      Config.spriteStyle(mod) == "pmd")
    mod.log:info("[wilds_of_hoenn] official PMD art: %s", PmdRip.status())
    -- while the PMD style is on and nothing builds, a new import is noticed without a restart
    PmdRip.watch(function() return Config.spriteStyle(mod) == "pmd" end)
    -- Re-Extract PMD left ON: switched on in the launcher (the cache is complete: rebuilt
    -- afresh now) or the game closed during one (no marker: init carries on from its parts)
    if Config.get(mod, "pmd_reextract") == true and Config.spriteStyle(mod) == "pmd" then
      PmdRip.reextract()
    end
    PmdRip.onReady(function()
      -- (also when a re-extraction hides the art: the next build is read afresh)
      V.require("actor_renderer").forgetImages(PmdRip.isOfficial)
      spawnManager:refreshSpriteStyle()
      followerAdapter:refreshArt()
      skyFlyers:clear()
      waterLife:clear()
      localScenes:clear()
    end)
  end
  -- "off" | "building" | "ready" | why it cannot build (read only; for other mods and test drivers)
  mod.exports.officialPmdArt = function() return PmdRip.status() end
  local pmdNotice
  if PmdRip.active() then
    -- the rebuild's progress bar, top right over the game on every screen (the title too: the
    -- jobs are polled from here as well, so it moves before the field runs)
    local ripHud = PmdRipHud.new()
    -- Re-Extract PMD is a button in toggle form: back to OFF once nothing builds (done,
    -- stopped, no import, or not the PMD style). Asked once per ON, so a refused write
    -- (Safe Mode) is not retried every frame.
    local reextractReset = false
    mod.events:on("mod.options_changed", function(ev)
      if ev and ev.mod == mod.id and ev.key == "pmd_reextract" then reextractReset = false end
    end)
    mod.hooks:wrap("render.hud", function(next, game, viewport)
      next(game, viewport)
      PmdRip.tick()
      if not reextractReset and Config.get(mod, "pmd_reextract") == true
          and PmdRip.status() ~= "building" then
        reextractReset = true
        EnginePatch.setModOption(game or EnginePatch.currentGame(), mod.id, "pmd_reextract", false)
      end
      pcall(ripHud.draw, ripHud, viewport, ripHud:shown(PmdRip.progress(), PmdRip.ready()))
    end)
    -- on the PMD style, when the Explorers of Sky import is missing (once per install), encrypted
    -- or not that game (once per imported file): what to import, or switch to HGSS / PokeMMO
    pmdNotice = PmdNotice.new(mod, {
      reason = function()
        if Config.spriteStyle(mod) ~= "pmd" then return nil end
        return PmdRip.problem()
      end,
      -- (the one worked out when the rebuild last looked at the import: no ROM reads; the
      -- notice asks every couple of seconds)
      identity = function() return PmdRip.lastIdentity() or PmdRip.identity(mod) end,
      free = function()
        return EnginePatch.gameFree() and not EnginePatch.uiBusy() and not EnginePatch.isMessageOpen()
      end,
      toHgss = function()
        EnginePatch.setModOption(EnginePatch.currentGame(), mod.id, "sprite_style", "pokemmo")
      end,
    })
    mod.exports.pmdNotice = pmdNotice
  end
  -- what a levelled-up companion is waiting for ("New move ready!" / "Ready to evolve!")
  local levelReady = LevelReady.new(mod, {
    movesLearnedAt = EnginePatch.movesLearnedAt, knowsMove = EnginePatch.knowsMove,
    evolutionTarget = EnginePatch.evolutionTarget,
  })
  followerAdapter.levelReady = levelReady
  local portraitUI = PortraitUI.new(mod)
  local followerInteraction = FollowerInteraction.new(mod, portraitUI, {
    isAway = function() return followerAdapter:isRecalled() end, -- shrunk into the player
    adapter = followerAdapter, -- acts the menu choices out (lib/follower_actions.lua)
    companion = companion,
    levelReady = levelReady,
  })
  -- an Exp. Share holder that levels up from the Battler's wins is not out on the field:
  -- its evolution / move screens open by themselves once the fight is over and the game is free
  local holderReady = HolderReady.new(levelReady, {
    canOpen = function()
      if not EnginePatch.gameFree() or EnginePatch.uiBusy() or EnginePatch.isMessageOpen() then return false end
      if followerInteraction:isActive() then return false end
      local b = followerAdapter.behaviors and followerAdapter.behaviors.battle
      return not b or b.mode == "idle" or b.mode == "between"
    end,
    partyMons = EnginePatch.partyMons, evolutionTarget = EnginePatch.evolutionTarget,
    startEvolution = EnginePatch.startEvolution, startMoveLearn = EnginePatch.startMoveLearn,
    screenBusy = EnginePatch.screenBusy,
  })

  followerAdapter.interaction = followerInteraction -- its mood effects while you talk (lib/mood_fx.lua)

  mod.exports.spawnManager = spawnManager
  mod.exports.skyFlyers = skyFlyers
  mod.exports.waterLife = waterLife
  mod.exports.localScenes = localScenes
  mod.exports.battleTrigger = battleTrigger
  mod.exports.followerAdapter = followerAdapter
  -- the Battler hotkey (lib/role_hotkey.lua): one button / key flips the partner between
  -- Battle and Follow in the overworld, swallowing the press only when it acts
  local RoleHotkey = V.require("role_hotkey")
  local roleHotkey = RoleHotkey.new({
    padChoice = function() return Config.rolePad(mod) end,
    keyChoice = function() return Config.roleKey(mod) end,
    free = function()
      if not EnginePatch.gameFree() then return false end
      return not (EnginePatch.uiBusy and EnginePatch.uiBusy())
    end,
    current = function()
      local party = EnginePatch.partyMons and EnginePatch.partyMons()
      if type(party) ~= "table" then return nil end
      local mon, role = companion:resolve(party)
      return mon, role
    end,
    set = function(mon, role) return companion:set(mon, role) end,
    nameOf = function(mon) return EnginePatch.displayName(mon) end,
    -- the player calls it out, in a two-line bubble over their head
    notify = function(text)
      followerAdapter:notify(V.require("popup_text").twoLines(text), { onPlayer = true })
    end,
    sound = function() EnginePatch.playSelect() end,
  })
  mod.exports.roleHotkey = roleHotkey
  mod.hooks:wrap("input.key", function(next, game, ev)
    local ok, mine = pcall(roleHotkey.onKey, roleHotkey, ev)
    if ok and mine then return true end
    return next(game, ev)
  end)
  mod.hooks:wrap("input.gamepad", function(next, game, ev)
    local ok, mine = pcall(roleHotkey.onPad, roleHotkey, ev)
    if ok and mine then return true end
    return next(game, ev)
  end)
  mod.exports.portraitUI = portraitUI
  mod.exports.followerInteraction = followerInteraction
  mod.exports.companion = companion
  mod.exports.levelReady = levelReady
  mod.exports.holderReady = holderReady

  -- Forage role: wanders on open cells near the player and bags what it finds
  local forageSource = ForageSource.new(mod)
  local forager = Forager.new({
    cellFree = EnginePatch.cellFree,
    occupied = function(x, y) return spawnManager:blocksCell(x, y) end,
    -- the find is rolled before it sets out (so a trip never comes back empty)
    -- and only bagged once it has dug it up
    rollItem = function(friendship, boost) return forageSource:roll(friendship, boost) end,
    commitItem = function(rolled) return forageSource:commit(rolled) end,
    elevation = EnginePatch.playerElevation,
    playCry = EnginePatch.playCry, -- the cry that tells the player it is foraging
    playFound = EnginePatch.playSuccess,
  })
  followerAdapter.behaviors.forage = forager
  mod.exports.forageSource = forageSource -- what it can find (tests and tools)
  mod.exports.forager = forager

  -- Battle role: charges wild overworld Pokemon near the player, real moves / PP
  local battler = OverworldBattle.new({
    combat = {
      battlerOf = EnginePatch.battlerOf, moveRow = EnginePatch.moveRow,
      moveDamage = EnginePatch.moveDamage, moveNumber = EnginePatch.moveNumber,
      expGain = EnginePatch.expGain, expApply = EnginePatch.expApply, expScale = EnginePatch.expScale,
      buildWild = EnginePatch.buildWildFighter, rng = math.random,
    },
    targets = function() return spawnManager:fightTargets() end,
    alive = function(e) return spawnManager:get(e.id) == e end,
    cellFree = EnginePatch.cellFree,
    swimFree = EnginePatch.waterFree,
    occupied = function(x, y) return spawnManager:blocksCell(x, y) end,
    occupiedSet = function() return spawnManager:blockingSet() end,
    defeat = function(id) spawnManager:despawn(id) end,
    -- its fight called off mid-way (a job change): the wild Pokemon runs off and disappears
    runAway = function(e) return spawnManager:runAway(e) end,
    chainRecord = ModernSpawns.chainRecord,
    playCry = EnginePatch.playCry,
    -- the knockout's move sound (lib/finisher_fx.lua), at the game's SFX volume
    playSe = EnginePatch.playSeNamed,
    -- a knockout can shake loose the wild Pokemon's REAL held item (the game's own roll)
    heldItem = EnginePatch.wildHeldItem, itemName = EnginePatch.itemName,
    bagAdd = EnginePatch.bagAdd, bagCanAdd = EnginePatch.bagCanAdd,
    playFound = EnginePatch.playSuccess,
    levelUp = function(mon, from, to, holder)
      levelReady:record(mon, from, to)
      if holder then holderReady:push(mon) end -- not out on the field: its screens open by themselves
    end,
    -- an Exp. Share holder takes its share of a win, as in a real battle
    partyMons = EnginePatch.partyMons, holdsExpShare = EnginePatch.holdsExpShare,
    displayName = EnginePatch.displayName,
    expFrozen = function(mon) return levelReady:pending(mon) ~= nil end,
    rng = math.random,
  })
  followerAdapter.behaviors.battle = battler
  mod.exports.battler = battler

  -- the Pokemon that carries you when you Fly, in the engine's bird's place (lib/fly_mount.lua)
  local flyMount = FlyMount.new(mod)
  mod.exports.flyMount = flyMount

  -- SuperVoxel69's 3D cards sized to our Pokemon, not its 32 x 56 px default (lib/voxel_cards.lua)
  local voxelCards = V.require("voxel_cards").new(mod)
  mod.exports.voxelCards = voxelCards

  local reflList = {} -- the drawBehind hook's reflection list, emptied and refilled each frame
  local installed = EnginePatch.install({
    collectActors = function(actors, camX, camY)
      spawnManager:collectActors(actors, camX, camY)
      skyFlyers:collectActors(actors, camX, camY)
      waterLife:collectActors(actors, camX, camY)
      localScenes:collectActors(actors, camX, camY)
      phenomena:collectActors(actors, camX, camY)
      followerAdapter:collectActors(actors)
      flyMount:collectActors(actors)
      voxelCards:collect(actors, followerAdapter.cards)
      PanelMarks.convert(actors) -- (a panel pipeline: marks over heads stand on their owners' feet)
    end,
    -- Fly: note the Pokemon chosen (Field.flyTo), and hide the engine's bird while ours flies
    -- a pipeline standing the partner up as a panel (Papermon): the panel moved back instead
    followerActor = function(a) return followerAdapter:panelActor(a) end,
    flyStarted = function(mon) flyMount:onFlyStarted(mon) end,
    flyMountOn = function() return flyMount:on() end, -- (Black / White: whether to play a flight at all)
    flyMountActive = function() return flyMount:active() end,
    flyMountDraw = function(stage) return flyMount:drawStage(stage) end, -- (HeartGold / SoulSilver)
    -- See lib/battle_trigger.lua's header: exceptLocalId == nil is the
    -- signature of the player's OWN collision check (collision.lua:1003
    -- entityBlocks -> Objects.blocks(tx, ty, nil, elevation)); every NPC
    -- movement and trainer-sight caller passes its own localId instead.
    -- BUT a roaming wild Pokemon's own candidate-step check also reaches
    -- here with exceptLocalId == nil (it goes through the exact same
    -- entityBlocks path via EnginePatch.canEnter -> real Collision.canEnter
    -- -- see lib/engine_patch.lua's canEnter comment) -- without the
    -- isProbingCanEnter() guard, a wild Pokemon merely considering a step
    -- onto the player's tile (needs no player movement at all) would start
    -- a battle on its own. Still answers "occupied" (returns true) either
    -- way, so the wild Pokemon correctly treats the player's tile as blocked.
    blocks = function(tx, ty, exceptLocalId, _elevation)
      local entity = spawnManager:entityAt(tx, ty)
      if not entity then return false end
      -- The player's OWN check: let them step onto the wild Pokemon. The
      -- battle starts once that step lands (battleTrigger:checkContact in
      -- followerTick), never from the adjacent tile. Our own roaming
      -- probe also arrives with exceptLocalId == nil but is still blocked.
      if exceptLocalId == nil and not EnginePatch.isProbingCanEnter() then
        return false
      end
      -- a cutscene / trainer approach moving its characters (exceptLocalId = theirs):
      -- a wild Pokemon in the way must never hold the script up
      if exceptLocalId ~= nil and EnginePatch.fieldBusy() then return false end
      return true
    end,
    messageDraw = function()
      portraitUI:draw()
    end,
    -- water reflections of the wild Pokemon and the follower (lib/reflection.lua),
    -- drawn just before the engine's own reflections of the player and NPCs
    drawBehind = function(camX, camY)
      local list = reflList
      for i = #list, 1, -1 do list[i] = nil end
      spawnManager:reflections(list, camX, camY)
      followerAdapter:reflections(list)
      if #list > 0 then Reflection.drawAll(list, camX, camY) end
    end,
    -- Runs BEFORE the engine's A-button handler: facing your follower and
    -- pressing A opens its Pet / Play / Talk menu instead (true = handled).
    interact = function(game)
      return followerInteraction:tryStart(game)
    end,
    -- the ROLE row in the party menu (lib/party_roles.lua)
    partyMenuUpdate = function(menu)
      partyRoles:onMenuUpdate(menu)
    end,
    -- A / B in the party menu's ROLE submenu (lib/party_roles.lua); true = consumed
    partyMenuInput = function(menu, input)
      return partyRoles:onInput(menu, input)
    end,
    fromMenu = function(label, ctx)
      return partyRoles:fromMenu(label, ctx)
    end,
    -- the VIVID WORLDS entry on the game's top OPTIONS page (lib/options_page.lua)
    optionsRow = function(openPage)
      return OptionsPage.entry(mod, openPage)
    end,
    -- Sweet Scent used in the field: with the visible spawns on, it calls wild Pokemon
    -- over (SpawnManager:sweetScent) instead of the engine's instant battle; nothing
    -- nearby -> the engine's own "nothing here" text. false -> the engine's Sweet Scent.
    sweetScent = function(payload)
      local came = spawnManager:sweetScent()
      if came == nil then return false end
      if came == 0 then EnginePatch.sweetScentFail(payload) end
      return true
    end,
    followerTick = function(game)
      EnginePatch.retryUnlocks() -- (a lock of ours the engine would not let go of yet)
      HdField.beginFrame()
      HdField.ownSizes = EnginePatch.highRes ~= nil and EnginePatch.highRes()
      GrassCover.prepare() -- (gen3-hd-sprites: the tagged tuft copies asked for by the last draw)
      -- SuperVoxel69's 3D cards (lib/voxel_cards.lua): its capture draws our sheets at their own
      -- size (gen3-hd-sprites does not grow them there), and turns any pixel half see-through or
      -- more solid -- a soft glow came out as a dark shape around the Pokemon
      local cards = EnginePatch.cardActors and EnginePatch.cardActors() or false
      HdField.cards, SignatureFx.noGlow = cards, cards
      HdField.cardHook = cards and voxelCards:hook() ~= nil or false -- (its card hook: no slot cap)
      -- the partner's ability, for what it notices among the wild ones (Frisk: held items)
      spawnManager.partnerAbility = (not followerAdapter:isRecalled() and followerAdapter.renderer)
        and followerAdapter:abilityOfMon() or nil
      ActorRenderer.newFrame() -- (a fresh sprite-loading window: one shard decode)
      PmdRip.tick()
      if pmdNotice then pmdNotice:tick() end
      spritePrefetch:tick()
      SignatureFx.tick()
      Config.tickOptions()
      spawnManager:tick(game)
      skyFlyers:tick()
      waterLife:tick()
      localScenes:tick()
      phenomena:tick()
      followerInteraction:tick(game)
      holderReady:tick()
      battleTrigger:tick()
      battleTrigger:checkContact()
      followerAdapter:tick()
      flyMount:tick()
    end,
  }, mod.log)

  if not installed then
    mod.log:warn("[wilds_of_hoenn] EnginePatch.install reported failure after a passing probe")
    return
  end

  mod.exports.engineReady = true

  mod.events:on("map.entered", function(ev)
    local ok2, err = pcall(function()
      skyFlyers:onMapEntered(ev and ev.mapId)
      waterLife:onMapEntered(ev and ev.mapId)
      localScenes:onMapEntered(ev and ev.mapId)
      phenomena:onMapEntered()
      spawnManager:onMapEntered(ev and ev.mapId, EnginePatch.currentGame())
      spritePrefetch:onMapEntered(ev and ev.mapId)
      followerAdapter:mapChanged()
    end)
    if not ok2 then
      mod.log:warn("[wilds_of_hoenn] map.entered error: %s", tostring(err))
    end
  end)

  -- The interaction limiter's saved state is per playthrough: re-read it
  -- whenever a different save/checkpoint becomes current.
  for _, eventName in ipairs({ "save.loaded", "save.created", "checkpoint.restored" }) do
    mod.events:on(eventName, function()
      pcall(function() followerInteraction:onSaveChanged() end)
      pcall(function() companion:reset() end)
      pcall(function() levelReady:reset() end)
      pcall(function() holderReady:reset() end)
      pcall(function() forageSource:reset() end)
      pcall(function() followerAdapter:resetBehaviors() end)
      pcall(function() followerAdapter:resetDisplay() end)
      pcall(function() flyMount:reset() end)
      -- a battle restored away never calls its `done`: its hold, its pending state and the
      -- wild double's / herd battle's wraps go with the old save
      pcall(function() battleTrigger:reset() end)
      pcall(function() roleHotkey:reset() end)
      if EnginePatch.preloadHeights then pcall(EnginePatch.preloadHeights) end -- (in the load, not outdoors)
    end)
  end

  -- A finished step is the contact signal (see lib/battle_trigger.lua): walking
  -- through a wild Pokemon with the direction held must still battle it.
  mod.events:on("world.stepped", function(ev)
    -- (a phenomenon first: stepping on one may place its Pokemon on this very cell)
    pcall(function() phenomena:onStep(ev and ev.x, ev and ev.y) end)
    pcall(function()
      battleTrigger:onPlayerStepped(ev and ev.x, ev and ev.y)
    end)
  end)

  -- a battle with a wild Pokemon Sweet Scent called over: its evasion starts lowered
  -- (Config.SWEET_SCENT.evasion, -1 = 75%), as the in-battle move would leave it
  mod.events:on("battle.started", function(_ev)
    pcall(function() followerAdapter:onBattleStarted() end)
    pcall(function()
      battleTrigger:onBattleStarted() -- (it really opened: lib/battle_trigger.lua _onBattleEnded)
      phenomena:onBattleStarted() -- (any battle first: the phenomenon is gone, as in Black / White)
      if battleTrigger.pendingLured then
        battleTrigger.pendingLured = false
        EnginePatch.setFoeStage("evasion", Config.SWEET_SCENT.evasion)
      end
    end)
  end)

  mod.events:on("map.exited", function(_ev)
    pcall(function() spawnManager:onMapExited() end)
    pcall(function() skyFlyers:onMapExited() end)
    pcall(function() waterLife:onMapExited() end)
    pcall(function() localScenes:onMapExited() end)
  end)

  -- Lavender Town's "Do you believe in ghosts?": her reply to a "No" (its text key) may
  -- bring a Gengar up behind the player (lib/local_scenes.lua), gone once she has finished.
  mod.hooks:wrap("script.command", function(next, _ctx, op, row)
    if op == "loadword" and type(row) == "table" and type(row.value) == "string" then
      pcall(function() localScenes:onScriptText(row.value) end)
    end
    return next()
  end)
  mod.events:on("script.ended", function(_ev)
    pcall(function() localScenes:onScriptEnded() end)
  end)

  -- a script that walks anyone is a cutscene: the companion goes into its ball until it
  -- ends (lib/follower_adapter.lua inCutscene); plain dialogue walks nobody
  mod.hooks:wrap("script.command", function(next, _ctx, op, row)
    if (op == "applymovement" or op == "applymovementat") and type(row) == "table" then
      pcall(function() followerAdapter:onScriptMovement(row.localId or row[1]) end)
    end
    return next()
  end)
  mod.events:on("script.ended", function(_ev)
    pcall(function() followerAdapter:onScriptEnded() end)
  end)

  -- Classic Encounters: suppresses the vanilla step-based land/water roll
  -- while OFF. Fishing (rollFishing) and Rock Smash (rollRocks) never run
  -- through onStep/encounter.roll, so they stay vanilla regardless.
  -- the mod's own wild double (lib/wild_double.lua): while both foes stand there is no
  -- running ("Can't escape!", as the engine has it for any double); from the last one left it
  -- goes by a wild battle's odds (speed, plus 30 a failed try), against that one
  mod.hooks:wrap("battle.run", function(next, ctx)
    if not EnginePatch.isDs and EnginePatch.wildDoubleActive and EnginePatch.wildDoubleActive() and type(ctx) == "table"
        and type(ctx.battle) == "table" and ctx.battle.double then
      local st = ctx.battle
      if not WildDouble.canTryRun(EnginePatch.wildDoubleFoes()) then
        -- (the engine counts this try toward the escape bonus all the same: noted, so it does not)
        st._wohBlockedRuns = (st._wohBlockedRuns or 0) + 1
        return false
      end
      local ok, r = pcall(ctx.rng, 0, 255)
      if not (ok and type(r) == "number") then r = math.random(0, 255) end
      return WildDouble.escapes(ctx.pSpd, ctx.eSpd, ctx.attempts, st._wohBlockedRuns, r)
    end
    return next(ctx)
  end)

  mod.hooks:wrap("encounter.roll", function(next, tableForMap, ctx)
    -- (the DS games ask here for Sweet Scent too: a move the player used, never a step)
    if type(ctx) == "table" and ctx.kind == "sweet_scent" then return next() end
    if not Config.classicEncEnabled(mod) then return nil end
    -- the step onto a phenomenon is that phenomenon's (no classic encounter on top of it)
    local okP, blocks = pcall(phenomena.blocksRoll, phenomena)
    if okP and blocks then return nil end
    return next()
  end)

  -- Shiny chains on classic step encounters: Modern Spawns (priority -100) has
  -- already counted the chain and maybe swapped in the chained species; this
  -- runs after it and makes the encounter shiny / gives it perfect stats (a Gen 3
  -- shiny is this mod's job, lib/shiny.lua). Nothing without Modern Spawns.
  mod.hooks:wrap("encounter.species", function(next, _enc, _ctx)
    local out = next()
    if type(out) ~= "table" then return out end
    local species = tonumber(out.speciesId) or EnginePatch.speciesNumber(out.species)
    local bonus = species and ModernSpawns.chainBonus(species)
    if not bonus then return out end
    -- FireRed / LeafGreen roll no personality: draw it now so it can be made shiny
    if out.personality == nil then out.personality = EnginePatch.randomPersonality() end
    local probe = { species = species, personality = out.personality, ivs = out.ivs }
    Shiny.rollForEncounter(probe, bonus)
    out.personality, out.ivs = probe.personality, probe.ivs
    return out
  end)

  -- Party follower: the engine's public seam, no patching needed.
  mod.hooks:wrap("world.follower.spawn", function(_next, _game, _world)
    return followerAdapter:shouldSpawn()
  end)

  mod.events:on("mod.options_changed", function(ev)
    if not (ev and ev.mod == mod.id) then return end
    if ev.key == "enabled" then
      local current = mod.world and mod.world:current()
      local mapId = current and current.mapId
      if ev.value == true and mapId then
        spawnManager:onMapEntered(mapId, EnginePatch.currentGame())
      elseif ev.value ~= true then
        spawnManager:onMapExited()
      end
      -- Show Wild Mons is the master switch: the sky, Water Life and Local Scenes follow it
      pcall(function() skyFlyers:onOptionChanged(mapId) end)
      pcall(function() waterLife:onOptionChanged(mapId) end)
      pcall(function() localScenes:onOptionChanged(mapId) end)
    elseif ev.key == "spawn_amount" then
      -- raised: refill tops up on the next tick; lowered: the extras go now
      pcall(function() spawnManager:trimToAmount() end)
    elseif ev.key == "flyers" then
      local current = mod.world and mod.world:current()
      pcall(function() skyFlyers:onOptionChanged(current and current.mapId) end)
    elseif ev.key == "water_life" then
      local current = mod.world and mod.world:current()
      pcall(function() waterLife:onOptionChanged(current and current.mapId) end)
    elseif ev.key == "phenomena" then
      if ev.value == false then pcall(function() phenomena:clear() end) end
    elseif ev.key == "local_scenes" then
      local current = mod.world and mod.world:current()
      pcall(function() localScenes:onOptionChanged(current and current.mapId) end)
    elseif ev.key == "wild_reacts" then
      if ev.value == false then pcall(function() spawnManager:calmReactions() end) end
    elseif ev.key == "safe_towns" then
      -- (on in a town: a charge at the player already under way is called off too)
      if ev.value ~= false then pcall(function() spawnManager:calmChases() end) end
    elseif ev.key == "species_sizes" then
      HdField.setSpeciesSizes(ev.value)
    elseif ev.key == "pmd_reextract" then
      -- ON: rebuild the official art from the ROM afresh (already building: that one goes on)
      if ev.value == true and Config.spriteStyle(mod) == "pmd" then PmdRip.reextract() end
    elseif ev.key == "sprite_style" then
      if Config.spriteStyle(mod) == "pmd" then PmdRip.start() end -- (once, when the art is missing)
      -- Re-point every already-spawned entity's renderer immediately,
      -- rather than waiting for the next map transition.
      spawnManager:refreshSpriteStyle()
      skyFlyers:clear() -- the ambient birds come back in the new style
      waterLife:clear()
      localScenes:clear()
    end
  end)

  return
end
