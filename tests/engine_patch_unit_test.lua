-- Run: lua tests/engine_patch_unit_test.lua
-- Exercises EnginePatch's probe/install/uninstall against FAKE
-- src.core.game3.* modules stuffed into package.loaded -- this never
-- touches a real gen1recomp checkout. tests/engine_patch_probe_test.lua
-- (luajit, inside a gen1recomp checkout) is the one that checks the real
-- engine still has the shape this file assumes.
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

-- ------- fake engine modules, one per EnginePatch target/readonly entry
local fake = {}
fake["src.core.game3.field_effects"] = {
  collectActors = function(_actors) end,
  loadSheet = function(_name, _fw, _fh, _frames) return { image = "fake_image", quadsFront = { [4] = "fake_quad" } } end,
}
local objectAtCell = {}
fake["src.core.game3.objects"] = {
  blocks = function(_tx, _ty, _except, _elev) return false end,
  at = function(tx, ty) return objectAtCell[tx .. "," .. ty] end,
}
local moveMon = {}
local badgeOwned = { SURF = true, CUT = true, ROCK_SMASH = true, STRENGTH = true }
fake["src.core.game3.field_moves"] = {
  GFX_IDS = { CUT_TREE = 95, ROCK_SMASH_ROCK = 96, PUSHABLE_BOULDER = 97 },
  hasBadge = function(_ctx, key) return badgeOwned[key] == true end,
  partyMoveUser = function(_party, key) return moveMon[key] end,
  fromMenu = function(_label, _ctx) return { ok = false, text = "original" } end,
}
local handled = { n = 0, last = nil }
fake["src.ui.game3.party_menu"] = { update = function() end, open = false, ACTIONS = {},
  handleInput = function(input) handled.n = handled.n + 1 handled.last = input end }
local followerNpc = nil
local engineFollowerActor = { kind = "follower", x = 1, y = 2 }
local originalFollowerActor = function() return engineFollowerActor end
fake["src.world.game3.Follower"] = {
  actor = originalFollowerActor,
  update = function(_game) end,
  current = function() return nil end,
  at = function(_, x, y) if followerNpc and followerNpc.cellX == x and followerNpc.cellY == y then return followerNpc end end,
}
local fieldState = { running = true, locked = false }
local originalInteract = function(_game) return "original" end
fieldState.interact = originalInteract
local fieldLocks = {}
fieldState.lock = function(tag) fieldLocks[tag] = true end
fieldState.unlock = function(tag) fieldLocks[tag] = nil end
local originalFinishSweetScent = function(_payload) return "engine sweet scent" end
fieldState.finishSweetScent = originalFinishSweetScent
fake["src.core.game3.field"] = fieldState
local cryLog, cryDone = {}, false
local currentMapType = 3
local currentWarps = { { x = 5, y = 8, destMap = "PETALBURG_CITY" }, { x = "12", y = "3" } }
fake["src.core.game3.map"] = { currentDef = function() if currentMapType == "none" then return nil end return { mapType = currentMapType, warps = currentWarps } end }
local seLog = {}
fake["src.core.game3.audio"] = {
  playCry = function(species, mode) cryLog[#cryLog + 1] = { species, mode } return true end,
  isCryFinished = function() return cryDone end,
  playSe = function(id) seLog[#seLog + 1] = id return true end,
}
fake["src.core.game3.se_ids"] = { SE_SUCCESS = 25 }
local bagLog, bagFull = {}, false
fake["src.core.game3.bag"] = {
  add = function(bag, id, qty)
    if bagFull then return false, 0 end
    bagLog[#bagLog + 1] = { bag = bag, id = id, qty = qty }
    return true, qty
  end,
  canAdd = function(bag, id, qty) return not bagFull and bag ~= nil and id ~= nil end,
}
local ITEM_INFO = {
  [4] = { name = "POKé BALL", pocket = "POKE_BALLS", price = 200 },
  [13] = { name = "POTION", pocket = "ITEMS", price = 300 },
  [20] = { name = "????????", pocket = "ITEMS", price = 0 },
  [346] = { name = "HM08", pocket = "TM_CASE", price = 0 },
}
fake["src.core.game3.items_data"] = {
  info = function(id) return ITEM_INFO[id] end,
  fieldUseKind = function(id) return id == 13 and "heal" or "none" end,
  isHm = function(id) return id == 346 end,
  isTm = function(id) return id == 346 end,
  isEvolutionStone = function() return false end,
}
local fontLog = {}
fake["src.ui.game3.frlg_font"] = {
  measure = function(text) return #text * 6 end,
  draw = function(text, x, y, opts) fontLog[#fontLog + 1] = { text, x, y, opts } end,
  COLOR = { NORMAL = { fg = "dark" }, WHITE = { fg = "light" } },
}
local hudBusy = false
fake["src.ui.game3.hud"] = { busy = function() return hudBusy end }
local choiceState = { active = false }
choiceState.multi = function(options, default, cb, layout)
  choiceState.active = true
  choiceState.last = { options = options, default = default, cb = cb, layout = layout }
end
fake["src.ui.game3.choice"] = choiceState
fake["src.core.game3.battle_bridge"] = {
  startWild = function(_mod, _game, _enc, _opts) return true end,
}
fake["src.core.game3.encounters"] = {
  rollSweetScent = function(_mapId, _terrain) return nil end,
  terrainAt = function(_x, _y) return nil end,
  ensureLoaded = function() return true end,
  tableFor = function(_mapId) return nil end,
  rules = function() return {} end,
  _h = { wild_level_allowed_by_repel = function(_level) return true end },
}
fake["src.core.game3.collision"] = {
  isWater = function() return false end,
  isGrass = function() return false end,
  canEnter = function() return true end,
  inBounds = function() return true end,
  ledgeLanding = function() return nil end,
  nextElevation = function() return 3 end,
  isWalkable = function() return true end,
  _widthCells = 10, _heightCells = 10,
}
fake["src.core.game3.pokemon"] = {
  FRIENDSHIP_EVENT_MASSAGE = 6,
  displayName = function(mon) return mon.nickname or "TREECKO" end,
  friendshipOf = function(mon) return mon.friendship or 0 end,
  setFriendship = function(mon, v) v = math.max(0, math.min(255, v)) mon.friendship = v return v end,
  adjustFriendship = function(mon, event) if event == 6 then mon.friendship = (mon.friendship or 0) + 3 return true end return false end,
  national = function(id) return id end,
  speciesFromNational = function(nat) return nat end,
  speciesMeta = function() return {} end,
  isShiny = function(_mon) return false end,
  gender = function() return 0 end,
  movesLearnedAt = function(species, level) if level == 7 then return { 40, 41 } end return {} end,
  knowsMove = function(mon, id) for _, m in ipairs(mon.moves or {}) do if m == id then return true end end return false end,
  movesAtLevel = function(species, level)
    if species == 0 then return {} end
    return { 33, 45 }, { 35, 40 }, { 35, 40 }
  end,
  movePp = function(id) return id == 33 and 35 or 40 end,
  moveName = function(id) return "MOVE" .. tostring(id) end,
  types = function(species) return { 12, species == 99 and 3 or 0 } end,
}
local damageCalls = {}
fake["src.core.game3.battle.damage"] = {
  ensureStats = function(mon, level)
    mon.maxHp = 10 + level mon.attack = 20 mon.defense = 20 mon.spAtk = 20 mon.spDef = 20 mon.speed = 20
    return mon
  end,
  calc = function(attacker, defender, moveId, opts)
    damageCalls[#damageCalls + 1] = { attacker, defender, moveId, opts }
    if moveId == 999 then error("boom") end
    return 7, { effectiveness = 1 }
  end,
}
fake["src.core.game3.battle.moves"] = {
  get = function(id)
    if id == 404 then error("no such move") end
    if id == 55 then return { power = 40, accuracy = 100, type = 11, pp = 25, flags = 18 } end
    return { power = 40, accuracy = 100, type = 0, pp = 35, flags = 19 }
  end,
}
local startedEvolution, evolutionOpen, relearnerOpen = nil, false, false
fake["src.core.game3.evolution"] = {
  levelTarget = function(mon) return mon.evolvesTo end,
}
fake["src.ui.game3.evolution_scene"] = {
  start = function(mon, target, opts) evolutionOpen = true startedEvolution = { mon, target, opts } end,
  isOpen = function() return evolutionOpen end,
}
local relearnerShown
fake["src.core.game3.move_learn"] = {
  relearnableMoves = function() return { 1, 2, 3, 4, 5 } end,
}
fake["src.ui.game3.move_relearner"] = {
  show = function(mon, opts)
    relearnerOpen = true
    relearnerShown = { mon = mon, opts = opts, list = require("src.core.game3.move_learn").relearnableMoves(mon) }
  end,
  isOpen = function() return relearnerOpen end,
}
fake["src.ui.game3.rse.move_relearner"] = fake["src.ui.game3.move_relearner"]
local expApplied = {}
fake["src.core.game3.battle.held_items"] = {
  effectOf = function(item) return item == 182 and 25 or 0 end, HOLD = { EXP_SHARE = 25 },
}
fake["src.core.game3.battle.experience"] = {
  gainFor = function(species, level) return level * 3 end,
  apply = function(mon, amount) expApplied[#expApplied + 1] = { mon, amount } return { gained = amount, fromLevel = 5, toLevel = 6 } end,
}
fake["src.core.game3.runtime"] = {
  getSession = function() return { trainerId = 1234, secretId = 5678, party = {}, bag = { "bag" } } end,
}
fake["src.core.game3.dex"] = { isCaught = function() return false end }
local safariOn = false
fake["src.core.game3.safari"] = { isActive = function() return safariOn end }
local rngNext = 987654321
fake["src.core.game3.rng"] = { Random32 = function() return rngNext end }
local messageIsOpen = false
fake["src.ui.game3.message"] = {
  draw = function() end,
  isOpen = function() return messageIsOpen end,
  show = function(_text, opts) fake["src.ui.game3.message"]._shown = opts return true end,
  isWaiting = function() return fake["src.ui.game3.message"]._waiting == true end,
  closeStay = function() fake["src.ui.game3.message"]._closed = true return true end,
}
fake["src.ui.game3.chrome"] = { dialogueWindow = function() return 2, 15, 26, 4 end }
fake["src.core.GameVersion"] = {
  layout = function() return "rse" end,
  get = function() return "emerald" end,
}
-- player.lua:62 -- a live boolean DATA FIELD, not a function. The one
-- `kind = "data"` probe target; see EnginePatch.probe()'s handling of it.
local poseTicks
fake["src.core.game3.player"] = { running = false, moving = false, cellX = 5, cellY = 5, facing = "down",
  startFieldMove = function(ticks) poseTicks = ticks end }

local realRequire = require
_G.require = function(name)
  if fake[name] ~= nil then return fake[name] end
  return realRequire(name)
end

local EnginePatch = assert(loadfile("lib/engine_patch.lua"))(nil)
-- These tests swap fake engine modules mid-run (the real engine never does within a
-- session), so the module cache is off here; its own test is at the end of the file.
EnginePatch.cacheModules(false)

-- ------- probe passes against the full fake set
local ok, missing = EnginePatch.probe()
check(ok, "probe passes against a complete fake engine")
eq(#missing, 0, "no missing targets reported")

-- ------- the layout: RSE and FRLG are both supported
check(EnginePatch.isRse(), "isRse true for the fake emerald/rse version")
eq(EnginePatch.layoutName(), "rse", "layoutName rse")
check(EnginePatch.isSupported(), "isSupported on rse")
do
  local gv = fake["src.core.GameVersion"]
  local was = gv.layout
  gv.layout = function() return "frlg" end
  eq(EnginePatch.layoutName(), "frlg", "layoutName frlg")
  check(EnginePatch.isSupported() and not EnginePatch.isRse(), "FireRed / LeafGreen are supported, and are not RSE")
  gv.layout = function() return "gen2" end
  check(EnginePatch.layoutName() == nil and not EnginePatch.isSupported(), "a non-Gen-3 layout is not supported")
  gv.layout = was
end

-- ------- follower scenes: cry, field lock, player pose, ball landing
check(EnginePatch.playCry(277), "playCry returns true")
eq(cryLog[1][1], 277, "playCry passes the internal species id")
eq(cryLog[1][2], 0, "...in the normal cry mode")
check(not EnginePatch.cryFinished(), "cryFinished false while the cry plays")
cryDone = true
check(EnginePatch.cryFinished(), "cryFinished true once it ends")
EnginePatch.lockField("t")
check(fieldLocks.t, "lockField takes the tagged lock")
EnginePatch.unlockField("t")
check(not fieldLocks.t, "unlockField releases it")
EnginePatch.playerPose(24)
eq(poseTicks, 24, "playerPose starts the field-move pose")
eq(EnginePatch.playerFacing(), "down", "playerFacing reads the player")
check(not EnginePatch.screenBusy(), "screen not busy on a running, idle field")
hudBusy = true
check(EnginePatch.screenBusy(), "a busy HUD counts as a busy screen")
hudBusy = false
fieldLocks.t = true
check(not EnginePatch.screenBusy(), "our own field lock is NOT a busy screen")
fieldLocks.t = nil

eq(EnginePatch.freeCellsAhead(5, 5, "down", 3), 3, "open ground: the whole throw distance is free")
eq(EnginePatch.freeCellsAhead(5, 5, "down", 2), 2, "capped at the requested maximum")
objectAtCell["5,7"] = { id = 1 }
eq(EnginePatch.freeCellsAhead(5, 5, "down", 3), 1, "something standing on a cell ends the free run")
objectAtCell["5,7"] = nil
eq(EnginePatch.freeCellsAhead(5, 5, "sideways", 3), 0, "an unknown direction has no free cells")

-- ------- FRLG rolls no personality: the engine's own random stream supplies it
eq(EnginePatch.randomPersonality(), 987654321, "randomPersonality draws from the engine's Random32")
rngNext = nil
check(EnginePatch.randomPersonality() == nil, "...and is nil when the engine returns nothing usable")
rngNext = 5

-- ------- Safari Zone detection
check(not EnginePatch.safariActive(), "safariActive false normally")
safariOn = true
check(EnginePatch.safariActive(), "safariActive true during a Safari Zone visit")
safariOn = false

-- ------- install/uninstall wraps and restores exactly the TARGETS
local originalBlocks = fake["src.core.game3.objects"].blocks
local calls = { collectActors = 0, blocks = 0, followerTick = 0, messageDraw = 0, interact = 0 }
local originalMessageDraw = fake["src.ui.game3.message"].draw
local originalPartyUpdate = fake["src.ui.game3.party_menu"].update
local originalPartyInput = fake["src.ui.game3.party_menu"].handleInput
local originalFromMenu = fake["src.core.game3.field_moves"].fromMenu
local partyCalls, fromMenuAnswer = 0, nil
local installed = EnginePatch.install({
  collectActors = function(_actors) calls.collectActors = calls.collectActors + 1 end,
  blocks = function(_tx, _ty, _except, _elev) calls.blocks = calls.blocks + 1 return true end,
  followerTick = function(_game) calls.followerTick = calls.followerTick + 1 end,
  messageDraw = function() calls.messageDraw = calls.messageDraw + 1 end,
  interact = function() calls.interact = calls.interact + 1 return calls.takeInteract == true end,
  partyMenuUpdate = function(menu) partyCalls = partyCalls + 1 calls.menuArg = menu end,
  partyMenuInput = function(menu, input) calls.inputArg = input return calls.takeInput end,
  fromMenu = function(label, _ctx) calls.fromMenuLabel = label return fromMenuAnswer end,
  sweetScent = function(payload) calls.sweetScent = payload return calls.takeSweetScent end,
  followerActor = function(a) calls.followerActorArg = a return calls.followerActorAnswer end,
}, { warn = function() end, info = function() end })
check(installed, "install succeeds against the fake engine")

-- Follower.actor: the hook may hand another actor back (a panel pipeline: moved back)
eq(fake["src.world.game3.Follower"].actor(), engineFollowerActor, "Follower.actor: the engine's own when the hook declines")
eq(calls.followerActorArg, engineFollowerActor, "...the hook was shown it")
local standIn = { kind = "follower", x = 1, y = 12 }
calls.followerActorAnswer = standIn
eq(fake["src.world.game3.Follower"].actor(), standIn, "...the hook's stand-in when it hands one back")
calls.followerActorAnswer = nil

fake["src.core.game3.field_effects"].collectActors({})
eq(calls.collectActors, 1, "collectActors hook ran after the wrap")

local blocked = fake["src.core.game3.objects"].blocks(1, 2, nil, 3)
check(blocked == true, "blocks wrap returns true when our hook says blocked")
eq(calls.blocks, 1, "blocks hook ran")

fake["src.world.game3.Follower"].update({})
eq(calls.followerTick, 1, "followerTick hook ran after the real update")

fake["src.ui.game3.message"].draw()
eq(calls.messageDraw, 1, "messageDraw hook ran after Message.draw")

-- Message wrappers: isMessageOpen / showMessage / dialogueWindow
eq(EnginePatch.isMessageOpen(), false, "isMessageOpen false while no message is up")
messageIsOpen = true
eq(EnginePatch.isMessageOpen(), true, "isMessageOpen true while a message is up")
messageIsOpen = false
check(EnginePatch.showMessage("hi", { stay = true }), "showMessage returns true on success")
eq(fake["src.ui.game3.message"]._shown.stay, true, "showMessage passes opts to Message.show")
local win = EnginePatch.dialogueWindow()
check(win and win.left == 2 and win.top == 15 and win.width == 26 and win.height == 4, "dialogueWindow reads Chrome.dialogueWindow")

-- Field.interact hook: runs first, true = handled and the original is skipped
eq(fake["src.core.game3.field"].interact({}), "original", "interact falls through when the hook declines")
eq(calls.interact, 1, "the interact hook ran before the original")
calls.takeInteract = true
eq(fake["src.core.game3.field"].interact({}), true, "interact returns true when the hook takes the press")
calls.takeInteract = nil

-- Field.finishSweetScent hook: true = Wilds called Pokemon over, the engine's battle is skipped
local ssPayload = { failText = "Text_FailSweetScent" }
eq(fake["src.core.game3.field"].finishSweetScent(ssPayload), "engine sweet scent",
  "Sweet Scent: the engine's own runs when the hook declines")
eq(calls.sweetScent, ssPayload, "...and the hook got the payload first")
calls.takeSweetScent = true
fake["src.core.game3.field"].locked = true
eq(fake["src.core.game3.field"].finishSweetScent(ssPayload), nil, "the hook handled it: no engine battle")
eq(fake["src.core.game3.field"].locked, false, "...and the field lock the engine kept through it is released")
calls.takeSweetScent = nil

-- party menu seam: the update hook runs after the original, with the menu module
fake["src.ui.game3.party_menu"].update(1 / 60)
eq(partyCalls, 1, "the partyMenuUpdate hook ran after PartyMenu.update")
eq(calls.menuArg, fake["src.ui.game3.party_menu"], "...and received the party menu module")
eq(EnginePatch.partyMenu(), fake["src.ui.game3.party_menu"], "partyMenu() hands the module out")

-- party menu input seam: the hook sees the buttons first and may consume them
local pm = fake["src.ui.game3.party_menu"]
pm.handleInput("frame1")
eq(calls.inputArg, "frame1", "the partyMenuInput hook saw the input")
eq(handled.n, 1, "...and the engine's handleInput still ran when the hook declined")
calls.takeInput = true
pm.handleInput("frame2")
eq(handled.n, 1, "a consumed press never reaches the engine's handleInput")
calls.takeInput = nil

-- FieldMoves.fromMenu: our answer wins, anything else reaches the real function
local passed = fake["src.core.game3.field_moves"].fromMenu("CUT", {})
eq(passed.text, "original", "a label the hook declines reaches the original fromMenu")
fromMenuAnswer = { ok = false, text = "ours" }
eq(fake["src.core.game3.field_moves"].fromMenu("BATTLE", {}).text, "ours", "an answer from the hook replaces the original")
eq(calls.fromMenuLabel, "BATTLE", "the label is passed to the hook")
fromMenuAnswer = nil

-- Overworld fights: wild fighter, battlers, damage, EXP
do
  local wild = EnginePatch.buildWildFighter(252, 7, 12345)
  check(wild ~= nil, "a wild fighter is built from species + level")
  eq(wild.hp, wild.maxHp, "...at full health")
  eq(wild.personality, 12345, "...keeping the personality it was given")
  eq(#wild.moves, 2, "...with its learnset moves")
  eq(wild.pp[1], 35, "...and their PP")
  check(wild.maxHp > 0 and wild.attack == 20, "...and stats from the engine")
  eq(EnginePatch.buildWildFighter(0, 7), nil, "a species with no moves builds nothing")
  local b = EnginePatch.battlerOf({ species = 99, level = 12 })
  eq(b.type1, 12, "a battler carries its species' types")
  eq(b.type2, 3, "...both of them")
  eq(b.level, 12, "...and its level")
  local row = EnginePatch.moveRow(33)
  eq(row.power, 40, "moveRow reads power")
  eq(row.accuracy, 100, "...and accuracy")
  eq(row.contact, true, "...and whether it makes contact (flag bit 0: Tackle)")
  eq(EnginePatch.moveRow(55).contact, false, "...a ranged move does not (Water Gun)")

  -- a wild Pokemon's held item, the game's own roll
  local enc, mons = fake["src.core.game3.encounters"], fake["src.core.game3.pokemon"]
  local realRules, realMeta = enc.rules, mons.speciesMeta
  local asked
  enc.rules = function() return { wildHeldItem = function(sp) asked = sp return sp == 1 and 139 or 0 end } end
  eq(EnginePatch.wildHeldItem(1), 139, "RSE: the encounter rules' own wildHeldItem answers")
  eq(asked, 1, "...asked about that species")
  eq(EnginePatch.wildHeldItem(2), nil, "...0 = holds nothing")
  enc.rules = function() return {} end
  mons.speciesMeta = function(sp) return sp == 1 and { itemCommon = 139, itemRare = 0 } or {} end
  local got = {}
  for _ = 1, 400 do got[EnginePatch.wildHeldItem(1) or 0] = true end
  check(got[139] and got[0], "FRLG: the species' common item about half the time, else nothing")
  eq(EnginePatch.wildHeldItem(2), nil, "...a species with no held items never has one")
  enc.rules, mons.speciesMeta = realRules, realMeta
  eq(EnginePatch.wildHeldItem(nil), nil, "no species: nothing")
  eq(EnginePatch.itemName(13), "POTION", "itemName: the game's own name")
  eq(EnginePatch.itemName(999), nil, "...nil for an unknown item")
  eq(EnginePatch.moveRow(404), nil, "an unknown move is nil, never an error")
  eq(EnginePatch.moveNumber({ id = 55 }), 55, "moves may be tables")
  local dmg, info = EnginePatch.moveDamage(b, b, 33, function() return 1 end, true)
  eq(dmg, 7, "moveDamage returns the engine's damage")
  eq(info.effectiveness, 1, "...and its info")
  eq(damageCalls[#damageCalls][4].noCrit, true, "...passing the options through")
  eq(EnginePatch.moveDamage(b, b, 999, nil), nil, "a damage error is nil, never thrown")
  eq(EnginePatch.moveDisplayName(33), "MOVE33", "move names come from the engine")
  eq(EnginePatch.expGain(252, 7), 21, "EXP value comes from the engine")
  local result = EnginePatch.expApply({ level = 5 }, 12)
  eq(result.toLevel, 6, "expApply returns the engine's result")
  eq(expApplied[1][2], 12, "...for the amount given")
  eq(EnginePatch.holdsExpShare({ item = 182 }), true, "an Exp. Share holder is seen (held_items effectOf)")
  eq(EnginePatch.holdsExpShare({ heldItem = 182 }), true, "...under either field name")
  eq(EnginePatch.holdsExpShare({ item = 13 }), false, "another item is not one")
  eq(EnginePatch.holdsExpShare(nil), false, "no Pokemon: false, never thrown")
end

-- Forager: only on routes and in caves
do
  local allowed = { [3] = true, [4] = true }
  currentMapType = 3
  eq(EnginePatch.mapType(), 3, "mapType reads the current map's type")
  check(EnginePatch.forageAllowed(allowed), "a route is allowed")
  currentMapType = 4
  check(EnginePatch.forageAllowed(allowed), "a cave (underground) is allowed")
  for _, mt in ipairs({ 1, 2, 5, 6, 8, 9 }) do
    currentMapType = mt
    check(not EnginePatch.forageAllowed(allowed), "map type " .. mt .. " (town / city / water / building ...) is not")
  end
  currentMapType = "none"
  eq(EnginePatch.mapType(), nil, "no map: type unknown")
  check(not EnginePatch.forageAllowed(allowed), "an unknown map type is not allowed")
  currentMapType = 3
  check(not EnginePatch.forageAllowed(nil), "no allowed set: nothing is")
  safariOn = true
  check(not EnginePatch.forageAllowed(allowed), "never in the Safari Zone")
  safariOn = false
  local player = fake["src.core.game3.player"]
  player.surfing = true
  check(not EnginePatch.forageAllowed(allowed), "never while surfing")
  player.surfing = nil
  check(EnginePatch.forageAllowed(allowed), "...and allowed again on land")
end

-- warp tiles: where a follower walks out of a doorway
check(EnginePatch.isWarpCell(5, 8), "isWarpCell: a door listed in the map's warps")
check(EnginePatch.isWarpCell(12, 3), "...even when the map data has the numbers as strings")
check(not EnginePatch.isWarpCell(5, 9), "...not the tile in front of it")
check(not EnginePatch.isWarpCell(nil, 8), "...not without a cell")
do
  local was = currentWarps
  currentWarps = nil
  check(not EnginePatch.isWarpCell(5, 8), "...not on a map without warps")
  currentWarps = was
end

-- Forager helpers: bag, item catalog, sound, font, open cells
check(EnginePatch.bagAdd(13, 1), "bagAdd puts an item in the session bag")
eq(bagLog[1].id, 13, "...with the id it was given")
bagFull = true
check(not EnginePatch.bagAdd(13, 1), "a full bag reports false")
check(not EnginePatch.bagCanAdd(13, 1), "bagCanAdd: a full bag has no room")
bagFull = false
check(EnginePatch.bagCanAdd(13, 1), "bagCanAdd: an item that fits")
eq(#bagLog, 1, "...and asking adds nothing")
local catalog = EnginePatch.itemCatalog({ content = { items = { each = function()
  local list = { { "DAWN_STONE", { id = "DAWN_STONE", name = "Dawn Stone", index = 900, price = 0, fieldUse = "evo" } },
                 { "POTION", { id = "POTION", name = "Potion", index = 13 } },
                 -- (mod API 3: the engine's own fields sit under `native`)
                 { "DUSK_STONE", { id = "DUSK_STONE", name = "Dusk Stone", index = 901, native = { fieldUse = "evo" } } },
                 { "OLD_KEY", { id = "OLD_KEY", name = "OLD KEY", index = 1701, pocket = "ITEMS", native = { importance = 1 } } },
                 { "HONEY", { id = "HONEY", name = "HONEY", index = 1505, price = 300, pocket = "ITEMS" } },
                 { "ADAMANT_MINT", { id = "ADAMANT_MINT", name = "ADAMANT MINT", index = 1610, price = 1000,
                                     pocket = "ITEMS", effect = "ADAMANT_MINT" } },
                 { "MEGA_RING", { id = "MEGA_RING", name = "MEGA RING", index = 1700, price = 0,
                                  pocket = "KEY_ITEMS", importance = 1 } },
                 { "HEAL_BALL", { id = "HEAL_BALL", name = "HEAL BALL", index = 1600, price = 300, pocket = "POKE_BALLS" } },
                 { "TM51", { id = "TM51", name = "TM51", index = 1100, price = 3000, pocket = "TM_CASE" } } }
  local i = 0
  return function() i = i + 1 if list[i] then return list[i][1], list[i][2] end end
end } } })
local byName = {}
for _, e in ipairs(catalog) do byName[e.name] = e end
check(byName["POKé BALL"] ~= nil and byName["POTION"] ~= nil, "the catalog lists the game's own items")
check(byName["????????"] == nil, "...skipping placeholder names")
eq(byName["POTION"].use, "heal", "...with their use kind")
check(byName["HM08"] and byName["HM08"].isHm, "...flagging HMs")
check(byName["Dusk Stone"] and byName["Dusk Stone"].isEvo, "a portable row's native use is read (API 3)")
eq(byName["OLD KEY"] and byName["OLD KEY"].pocket, "KEY_ITEMS", "...and its native importance")
check(byName["Dawn Stone"] and byName["Dawn Stone"].extra, "an item another mod registered (index 900+) is added as extra")
check(byName["Dawn Stone"].use == "evo", "...as an evolution item")
check(byName["HONEY"] and not byName["HONEY"].extra and byName["HONEY"].pocket == "ITEMS" and byName["HONEY"].use == "none",
  "a registered held item (Honey) is an ordinary item, not an evolution one")
eq(byName["ADAMANT MINT"] and byName["ADAMANT MINT"].use, "level", "a registered item with a Bag use of its own (a Mint): never found")
eq(byName["MEGA RING"] and byName["MEGA RING"].pocket, "KEY_ITEMS", "a registered key item stays a key item")
eq(byName["HEAL BALL"] and byName["HEAL BALL"].pocket, "POKE_BALLS", "a registered ball is a ball")
check(byName["TM51"] and byName["TM51"].isTm, "a registered TM is a TM")
do
  local FI = assert(loadfile("lib/forage_items.lua"))()
  eq(FI.weightOf(byName["ADAMANT MINT"]), 0, "...so the Forager never finds a Mint")
  eq(FI.weightOf(byName["MEGA RING"]), 0, "...nor the Mega Ring")
  check(FI.weightOf(byName["HONEY"]) > 0, "...but can find Honey")
end
check(EnginePatch.playSuccess(), "playSuccess plays SE_SUCCESS")
eq(seLog[1], 25, "...the right id")
eq(EnginePatch.measureText("abc"), 18, "measureText reads the engine font")
eq(EnginePatch.drawText("abc", 3, 4), 18, "drawText returns the width")
eq(fontLog[1][2], 3, "...and draws at the given point")
eq(fontLog[1][4].colors.fg, "dark", "...in the dark NORMAL colours by default (a light plate)")
EnginePatch.drawText("abc", 3, 4, { small = true, colorName = "WHITE" })
eq(fontLog[2][4].colors.fg, "light", "...or a colour set of the font's own picked by name")
eq(fontLog[2][4].colorName, nil, "...the name itself not handed on")
check(EnginePatch.cellFree(1, 1), "an open cell is free")
objectAtCell["1,1"] = { id = 1 }
check(not EnginePatch.cellFree(1, 1), "a cell with something on it is not")
objectAtCell["1,1"] = nil

-- party helpers
check(#EnginePatch.partyMons() >= 0, "partyMons returns a list")
eq(EnginePatch.battleActive(), false, "battleActive false with no battle module loaded")

-- canStartInteraction mirrors Field.interact's own gating
check(EnginePatch.canStartInteraction(), "idle field: an interaction may start")
hudBusy = true
check(not EnginePatch.canStartInteraction(), "a busy HUD (message/menu/battle) blocks it")
hudBusy = false
fieldState.locked = true
check(not EnginePatch.canStartInteraction(), "a locked field blocks it")
fieldState.locked = false
fake["src.core.game3.player"].moving = true
check(not EnginePatch.canStartInteraction(), "a moving player blocks it")
fake["src.core.game3.player"].moving = false
fieldState.running = false
check(not EnginePatch.canStartInteraction(), "a field that is not running blocks it")
fieldState.running = true

-- the follower must be in the FACING cell, standing still
followerNpc = { cellX = 5, cellY = 6 }
check(EnginePatch.followerInFacingCell() == followerNpc, "facing down at the follower below finds it")
fake["src.core.game3.player"].facing = "up"
check(EnginePatch.followerInFacingCell() == nil, "facing the other way finds nothing")
fake["src.core.game3.player"].facing = "down"
followerNpc.hidden = true
check(EnginePatch.followerInFacingCell() == nil, "a hidden follower is not interactable")
followerNpc = nil

-- messageOnLastPage: waiting AND on the last page (page fields are private)
local msg = fake["src.ui.game3.message"]
msg._waiting = false
check(not EnginePatch.messageOnLastPage(), "still typing -> not on the last page yet")
msg._waiting, msg._pages, msg._page = true, { "a", "b" }, 1
check(not EnginePatch.messageOnLastPage(), "waiting on page 1 of 2 -> not the last page")
msg._page = 2
check(EnginePatch.messageOnLastPage(), "waiting on the last page -> yes")
msg._pages, msg._page = nil, nil
check(EnginePatch.messageOnLastPage(), "unreadable page fields: a waiting message counts as done")
msg._waiting = false
check(EnginePatch.closeStayMessage(), "closeStayMessage calls Message.closeStay")
eq(msg._closed, true, "...and it ran")

-- choice + message + friendship wrappers
check(EnginePatch.showChoice({ "A", "B" }, 0, function() end, { top = 3 }), "showChoice opens Choice.multi")
eq(choiceState.last.layout.top, 3, "and passes the layout through")
check(EnginePatch.choiceActive(), "choiceActive reads Choice.active")
choiceState.active = false
check(not EnginePatch.choiceActive(), "...and its absence")
local mon = { nickname = "BLAZE", friendship = 100 }
eq(EnginePatch.displayName(mon), "BLAZE", "displayName delegates to Pokemon.displayName")
eq(EnginePatch.friendshipOf(mon), 100, "friendshipOf delegates")
eq(EnginePatch.setFriendship(mon, 300), 255, "setFriendship clamps through the engine")
mon.friendship = 100
local sick = { status = "PSN", sleep = 0 }
check(EnginePatch.clearStatus(sick), "clearStatus reports it cured something")
check(sick.status == nil and sick.sleep == 0, "...clearing the status and the sleep counter like the engine's medicine")
local asleep = { status = nil, sleep = 3 }
check(EnginePatch.clearStatus(asleep) and asleep.sleep == 0, "a sleeping Pokemon is woken")
check(not EnginePatch.clearStatus({ hp = 5 }), "nothing to cure: false")
check(not EnginePatch.clearStatus(nil), "no Pokemon: false")

-- A second install() call while already installed is a no-op, not a
-- double-wrap (idempotent on hot reload).
local installedAgain = EnginePatch.install({
  collectActors = function() calls.collectActors = calls.collectActors + 100 end,
}, { warn = function() end, info = function() end })
check(installedAgain, "install() returns true when already installed")
fake["src.core.game3.field_effects"].collectActors({})
eq(calls.collectActors, 2, "second install() did not double-wrap collectActors")

EnginePatch.uninstall()
check(fake["src.world.game3.Follower"].actor == originalFollowerActor, "uninstall puts Follower.actor back")
eq(fake["src.core.game3.objects"].blocks, originalBlocks, "uninstall restores the original blocks function")
eq(fake["src.ui.game3.message"].draw, originalMessageDraw, "uninstall restores the original Message.draw")
eq(fake["src.core.game3.field"].interact, originalInteract, "uninstall restores the original Field.interact")
eq(fake["src.core.game3.field"].finishSweetScent, originalFinishSweetScent, "uninstall restores Field.finishSweetScent")
eq(fake["src.ui.game3.party_menu"].update, originalPartyUpdate, "uninstall restores PartyMenu.update")
eq(fake["src.ui.game3.party_menu"].handleInput, originalPartyInput, "uninstall restores PartyMenu.handleInput")
eq(fake["src.core.game3.field_moves"].fromMenu, originalFromMenu, "uninstall restores FieldMoves.fromMenu")

local blockedAfterUninstall = fake["src.core.game3.objects"].blocks(1, 2, nil, 3)
check(blockedAfterUninstall == false, "blocks is back to vanilla (always false) after uninstall")

-- ------- probe fails loudly when a target goes missing (simulates an
-- engine update that renamed/removed a field this mod depends on)
local savedBlocks = fake["src.core.game3.objects"].blocks
fake["src.core.game3.objects"].blocks = nil
local ok2, missing2 = EnginePatch.probe()
check(not ok2, "probe fails when objects.blocks is missing")
local sawBlocks = false
for _, m in ipairs(missing2) do
  if m:find("blocks", 1, true) then sawBlocks = true end
end
check(sawBlocks, "the failure list names the missing target")

local installedAfterBreak, missing3 = EnginePatch.install({}, { warn = function() end, info = function() end })
check(not installedAfterBreak, "install() refuses when probe() fails")
check(type(missing3) == "table" and #missing3 > 0, "install() hands back the missing list")

fake["src.core.game3.objects"].blocks = savedBlocks

-- ------- read-only accessors
eq(EnginePatch.nationalFor(252), 252, "nationalFor delegates to pokemon.national")
eq(EnginePatch.speciesForNational(252), 252, "speciesForNational delegates to pokemon.speciesFromNational")
local w, h = EnginePatch.mapBounds()
eq(w, 10, "mapBounds width from Collision._widthCells")
eq(h, 10, "mapBounds height from Collision._heightCells")

local ids = EnginePatch.trainerIds()
check(ids ~= nil and ids.otId == 1234 and ids.otSecretId == 5678, "trainerIds reads the live session")

-- ------- grassSheet delegates to the engine's own FieldEffects.loadSheet,
-- the same cache-backed loader/art the player's and registered NPCs'
-- grass-feet effect already uses (lib/grass_cover.lua's whole reason for
-- existing).
local sheet = EnginePatch.grassSheet()
check(sheet ~= nil and sheet.quadsFront ~= nil, "grassSheet reads the live FieldEffects.loadSheet result")
eq(sheet.quadsFront[4], "fake_quad", "grassSheet returns the real sheet, not a copy")

-- ------- playerIsRunning reads the live data field directly, and probe()
-- treats a `kind = "data"` entry as present-but-not-a-function rather than
-- rejecting it (the one exception -- see EnginePatch.probe()).
eq(EnginePatch.playerIsRunning(), false, "playerIsRunning reads Player.running (false)")
fake["src.core.game3.player"].running = true
eq(EnginePatch.playerIsRunning(), true, "playerIsRunning reads Player.running (true)")
fake["src.core.game3.player"].running = false

fake["src.core.game3.player"] = nil
local ok3, missing3b = EnginePatch.probe()
check(not ok3, "probe fails when the data-field module itself fails to load")
local sawPlayerRunning = false
for _, m in ipairs(missing3b) do
  if m:find("playerRunning", 1, true) then sawPlayerRunning = true end
end
check(sawPlayerRunning, "the failure list names the missing data-field target")
fake["src.core.game3.player"] = { running = false }

-- ------- regression: EnginePatch.canEnter() (our OWN roaming wild
-- Pokemon's candidate-step probe) must not look like a real player bump
-- to a `blocks` hook written the way main.lua's actually is -- a
-- standing-still player got thrown into battle because a roaming wild
-- Pokemon merely checking whether it could step onto the player's own
-- tile went through the exact same exceptLocalId == nil path a real bump
-- does (collision.lua's entityBlocks always passes nil, regardless of
-- caller). EnginePatch.isProbingCanEnter() is how a `blocks` hook written
-- like main.lua's own tells the two apart. Runs in its own install/
-- uninstall pair so it doesn't disturb the lifecycle test above.
check(not EnginePatch.isProbingCanEnter(), "isProbingCanEnter starts false")

local bumpCount = 0
local mainLuaStyleHook = function(_tx, _ty, exceptLocalId, _elev)
  if exceptLocalId == nil and not EnginePatch.isProbingCanEnter() then
    bumpCount = bumpCount + 1
  end
  return true
end
EnginePatch.install({ blocks = mainLuaStyleHook }, { warn = function() end, info = function() end })

-- collision.lua's own canEnter always resolves occupancy through
-- Objects.blocks(tx, ty, nil, elevation) -- reproduced here the same way,
-- since that's the exact call shape that caused the bug.
fake["src.core.game3.collision"].canEnter = function(_game, tx, ty, _opts)
  if fake["src.core.game3.objects"].blocks(tx, ty, nil, 3) then return false end
  return true
end

EnginePatch.canEnter(nil, 5, 5, {})
eq(bumpCount, 0, "a wild Pokemon's own canEnter probe never counts as a player bump")

mainLuaStyleHook(5, 5, nil, 3) -- a REAL player movement check, not through EnginePatch.canEnter
eq(bumpCount, 1, "a genuine player-originated blocks call (not via canEnter) still counts as a bump")

check(not EnginePatch.isProbingCanEnter(), "the probing flag is cleared again after canEnter returns")
EnginePatch.uninstall()

-- ------- level-up helpers: what a leveled companion is waiting to do
do
  local m = { species = 277, moves = { 33 }, evolvesTo = nil }
  check(#EnginePatch.movesLearnedAt(m, 7) == 2 and EnginePatch.movesLearnedAt(m, 7)[1] == 40, "movesLearnedAt: the moves learned at a level")
  check(#EnginePatch.movesLearnedAt(m, 8) == 0, "...none at another level")
  check(#EnginePatch.movesLearnedAt(nil, 7) == 0, "...and nothing for no Pokemon")
  check(EnginePatch.knowsMove(m, 33) and not EnginePatch.knowsMove(m, 40), "knowsMove")
  check(EnginePatch.evolutionTarget(m) == nil, "no evolution target when the engine finds none")
  m.evolvesTo = 278
  check(EnginePatch.evolutionTarget(m) == 278, "evolutionTarget is the engine's level-up target")

  check(EnginePatch.startEvolution(m, 278, function() end) == true, "startEvolution opens the engine scene")
  check(startedEvolution[2] == 278 and startedEvolution[3].canStop == true, "...to the target, and the player may stop it")
  check(startedEvolution[3].bag and startedEvolution[3].bag[1] == "bag", "...with the session's bag")
  local done = 0
  startedEvolution[3].onDone()
  check(startedEvolution ~= nil, "(onDone callable)")
  evolutionOpen = false
  local realStart = fake["src.ui.game3.evolution_scene"].start
  fake["src.ui.game3.evolution_scene"].start = function() end
  check(EnginePatch.startEvolution(m, 278) == false, "a scene that does not open reports false")
  fake["src.ui.game3.evolution_scene"].start = realStart
  evolutionOpen = false

  local learned
  local okLearn = EnginePatch.startMoveLearn(m, { 40, 41, 33 }, function(l) learned = l end)
  check(okLearn == true, "startMoveLearn opens the relearner")
  check(#relearnerShown.list == 2 and relearnerShown.list[1] == 40 and relearnerShown.list[2] == 41,
    "...listing only the skipped moves the mon does not know")
  relearnerOpen = false
  relearnerShown.opts.onDone(true)
  check(learned == true, "onDone reports whether a move was learned")
  local ml = require("src.core.game3.move_learn")
  check(#ml.relearnableMoves(m) == 5, "...and the engine's own list is restored afterwards")
  check(EnginePatch.startMoveLearn(m, {}, nil) == false, "no moves: nothing opens")
  relearnerOpen = false
end

_G.require = realRequire

-- ------- reachability: canEnterWhy keeps the probe flag and the reason
_G.require = function(name)
  if fake[name] ~= nil then return fake[name] end
  return realRequire(name)
end
local col = fake["src.core.game3.collision"]
local realCanEnter, realIsWater, realIsWalkable, realLedge = col.canEnter, col.isWater, col.isWalkable, col.ledgeLanding
local flagSeenInside
local GRID = {} -- "x,y" -> "tile" | "water" | "entity" | nil (open floor)
local WATER = {}
col.canEnter = function(_game, tx, ty, opts)
  flagSeenInside = EnginePatch.isProbingCanEnter()
  local k = GRID[tx .. "," .. ty]
  if k == "water" and opts.surfing then return true end
  if k then return false, k end
  return true
end
col.isWater = function(x, y) return WATER[x .. "," .. y] == true or GRID[x .. "," .. y] == "water" end
col.isWalkable = function(x, y) return GRID[x .. "," .. y] ~= "tile" end

local ok, why = EnginePatch.canEnterWhy({}, 1, 1, {})
check(ok and flagSeenInside == true, "canEnterWhy sets the probing flag around Collision.canEnter")
eq(EnginePatch.isProbingCanEnter(), false, "...and clears it afterwards")
GRID["1,2"] = "tile"
ok, why = EnginePatch.canEnterWhy({}, 1, 2, {})
check(not ok and why == "tile", "the engine's reason comes through")

-- ------- hmUsable: badge AND a party Pokemon that knows the move, fail-open
package.loaded["src.core.game3.scripting.space"] = { store = {} }
moveMon.SURF = { name = "LAPRAS" }
check(EnginePatch.hmUsable("SURF"), "badge + a Surf user -> usable")
badgeOwned.SURF = false
check(not EnginePatch.hmUsable("SURF"), "no badge -> not usable")
badgeOwned.SURF = true
moveMon.SURF = nil
check(not EnginePatch.hmUsable("SURF"), "badge but nobody knows the move -> not usable")
package.loaded["src.core.game3.scripting.space"] = nil
check(EnginePatch.hmUsable("SURF"), "an unreadable flag store fails open (usable)")
package.loaded["src.core.game3.scripting.space"] = { store = {} }

-- ------- reachMover: the engine's rules per step
fake["src.core.game3.player"] = { running = false, moving = false, cellX = 5, cellY = 5, facing = "down", currentElevation = 3 }
local start = EnginePatch.reachStart()
check(start and start.x == 5 and start.y == 5 and type(start.state) == "table", "reachStart reads the player's cell and state")
fake["src.core.game3.player"].surfing = true
check(EnginePatch.reachStart().state.surfing == true, "...including whether they are surfing")
fake["src.core.game3.player"].surfing = nil

-- the player's surf state and pixel position (the PMD follower recall reads them)
local st0 = EnginePatch.playerSurfState()
check(st0.surfing == false and st0.dismounting == false, "playerSurfState: on land")
fake["src.core.game3.player"].surfing = true
check(EnginePatch.playerSurfState().surfing == true, "playerSurfState: surfing")
fake["src.core.game3.player"].surfing, fake["src.core.game3.player"].surfHopping = false, true
check(EnginePatch.playerSurfState().surfing == true, "playerSurfState: the hop onto the water counts as surfing")
fake["src.core.game3.player"].surfHopping, fake["src.core.game3.player"].dismounting = false, true
local stD = EnginePatch.playerSurfState()
check(stD.dismounting == true, "playerSurfState: reports the dismount")
fake["src.core.game3.player"].dismounting = nil
fake["src.core.game3.player"].px, fake["src.core.game3.player"].py = 83, 41
local ppx, ppy = EnginePatch.playerPixel()
check(ppx == 83 and ppy == 41, "playerPixel reads the player's world pixel position")
fake["src.core.game3.player"].px, fake["src.core.game3.player"].py = nil, nil
check(EnginePatch.playerPixel() == nil, "playerPixel is nil without a position")

moveMon.SURF = { name = "LAPRAS" }
moveMon.CUT = { name = "FARFETCHD" }
badgeOwned.CUT = true
local move = EnginePatch.reachMover({})
local nx, ny, st = move(5, 5, "right", { surfing = false, elev = 3 })
check(nx == 6 and ny == 5 and st.surfing == false, "open floor: the step lands one cell over, still walking")
GRID["7,5"] = "tile"
check(move(6, 5, "right", { surfing = false, elev = 3 }) == nil, "a wall blocks")
GRID["5,6"] = "water"
check(move(5, 5, "down", { surfing = false, elev = 3 }) == nil,
  "water is a wall to a walker, even with Surf usable (the area limits land spawns only)")
nx, ny, st = move(5, 6, "up", { surfing = true, elev = 3 })
check(nx == 5 and ny == 5 and st.surfing == false, "surfing onto the shore dismounts")

-- an object in the way: an NPC is not a wall, a Cut tree is until Cut is usable
GRID["4,5"] = "entity"
check(move(5, 5, "left", { surfing = false, elev = 3 }) ~= nil, "an NPC / item ball standing in the way does not cut the area off")
objectAtCell["4,5"] = { def = { graphicsId = 95 } } -- a Cut tree
check(move(5, 5, "left", { surfing = false, elev = 3 }) ~= nil, "a Cut tree is open when Cut is usable")
moveMon.CUT = nil
local noCut = EnginePatch.reachMover({})
check(noCut(5, 5, "left", { surfing = false, elev = 3 }) == nil, "...and a wall when it is not")
objectAtCell["4,5"] = { graphicsId = 96 } -- a smashable rock, graphicsId on the object itself
badgeOwned.ROCK_SMASH = false
check(EnginePatch.reachMover({})(5, 5, "left", { surfing = false, elev = 3 }) == nil, "a rock blocks without Rock Smash")
badgeOwned.ROCK_SMASH = true
objectAtCell["4,5"] = nil
badgeOwned.CUT = true
moveMon.CUT = { name = "FARFETCHD" }

-- an object standing on a tile that is itself a wall stays a wall
GRID["4,5"] = "entity"
col.isWalkable = function(x, y) return not (x == 4 and y == 5) end
check(EnginePatch.reachMover({})(5, 5, "left", { surfing = false, elev = 3 }) == nil, "an object on an impassable tile does not open it")
col.isWalkable = function(x, y) return GRID[x .. "," .. y] ~= "tile" end

-- ledges: the hop to the landing cell, walking only
col.ledgeLanding = function(_game, x, y, dir) if dir == "down" and x == 3 and y == 3 then return 3, 5 end end
nx, ny, st = EnginePatch.reachMover({})(3, 3, "down", { surfing = false, elev = 3 })
check(nx == 3 and ny == 5 and st.surfing == false, "a ledge hops to its landing cell")
check(EnginePatch.reachMover({})(3, 3, "down", { surfing = true, elev = 3 }) ~= nil, "(a surfer takes the plain step instead)")
col.canEnter, col.isWater, col.isWalkable, col.ledgeLanding = realCanEnter, realIsWater, realIsWalkable, realLedge
package.loaded["src.core.game3.scripting.space"] = nil
_G.require = realRequire

-- ------- reachFingerprint: moves usable + where the trees / rocks / boulders stand
do
  _G.require = function(name)
    if fake[name] ~= nil then return fake[name] end
    return realRequire(name)
  end
  package.loaded["src.core.game3.scripting.space"] = { store = {} }
  local objs = fake["src.core.game3.objects"]
  check(EnginePatch.reachFingerprint() == nil, "no object list in the engine -> nil (the caller uses a timer)")
  local boulder = { visible = true, graphicsId = 97, cellX = 4, cellY = 4 }
  local npc = { visible = true, graphicsId = 5, cellX = 2, cellY = 2 }
  objs._order, objs._byId = { 1, 2 }, { [1] = boulder, [2] = npc }
  moveMon.STRENGTH = nil
  local a = EnginePatch.reachFingerprint()
  check(type(a) == "number", "a number with the object list")
  npc.cellX = 3
  eq(EnginePatch.reachFingerprint(), a, "an NPC walking about changes nothing")
  boulder.cellX = 5
  local b = EnginePatch.reachFingerprint()
  check(b ~= a, "a pushed boulder changes it")
  boulder.cellX = 4
  eq(EnginePatch.reachFingerprint(), a, "...and pushing it back restores it")
  boulder.hidden = true
  check(EnginePatch.reachFingerprint() ~= a, "a smashed rock / cut tree (hidden) changes it")
  boulder.hidden = nil
  moveMon.STRENGTH = { name = "MACHOP" }
  check(EnginePatch.reachFingerprint() ~= a, "Strength becoming usable changes it")
  moveMon.STRENGTH = nil
  -- (one session, as the engine keeps one; the collector stopped, so the count is all that was made)
  local runtime = fake["src.core.game3.runtime"]
  local realSession = runtime.getSession
  local session = realSession()
  runtime.getSession = function() return session end
  for _ = 1, 1000 do EnginePatch.reachFingerprint() end
  collectgarbage()
  collectgarbage("stop")
  local before = collectgarbage("count")
  for _ = 1, 1000 do EnginePatch.reachFingerprint() end
  local made = collectgarbage("count") - before
  collectgarbage("restart")
  check(made < 16, string.format("taking it makes (almost) no garbage (%.1f KB in 1000)", made))
  runtime.getSession = realSession
  objs._order, objs._byId = nil, nil
  package.loaded["src.core.game3.scripting.space"] = nil
  _G.require = realRequire
end

-- ------- module cache (on by default): one require per module per mod load
do
  local name = "src.core.water_cache_probe"
  local requires, failNext = 0, true
  local mod = { isWater = function() return true end }
  _G.require = function(n)
    if n == name then
      requires = requires + 1
      if failNext then failNext = false; error("not there yet") end
      return mod
    end
    if fake[n] ~= nil then return fake[n] end
    return realRequire(n)
  end
  local EP = assert(loadfile("lib/engine_patch.lua"))(nil) -- a fresh load, as every game boot does
  EP.READONLY.isWater.mod = name
  check(EP.isWater(1, 1) == false, "a failed lookup answers nil")
  EP.isWater(1, 1); EP.isWater(1, 1); EP.isWater(1, 1)
  eq(requires, 2, "cache on (default): the failure was not cached, then one require is reused")
  EP.cacheModules(false)
  EP.isWater(1, 1); EP.isWater(1, 1)
  eq(requires, 4, "cache off: required on every lookup")
  local EP2 = assert(loadfile("lib/engine_patch.lua"))(nil)
  EP2.READONLY.isWater.mod = name
  EP2.isWater(1, 1)
  eq(requires, 5, "a new load of the mod (the next session) starts with an empty cache")
  _G.require = realRequire
end

-- ------- the sky (lib/sky_flyers.lua): types, open sky, perches, neighbours
do
  local overBlob
  do
    -- tileset_native.lua's layout: 12-byte header (bytes 7-8 = metatile count), two bytes
    -- per metatile, then 256 bytes per atlas slot. Slot 0 empty, slot 1 has a pixel.
    local midCount = 2
    local header = string.char(0, 0, 0, 0, 0, 0, midCount % 256, math.floor(midCount / 256), 0, 0, 0, 0)
    local mids = string.rep("\0", midCount * 2)
    local slot0 = string.rep("\0", 256)
    local slot1 = string.rep("\0", 100) .. "\5" .. string.rep("\0", 155)
    overBlob = header .. mids .. slot0 .. slot1
  end
  local layouts = { [0] = { [0] = 10, [1] = 11 } } -- y -> x -> mid
  local def = { mapType = 3, cave = 0, bgEvents = {
    { type = "sign", x = 4, y = 6 }, { type = "hidden_item", x = 1, y = 1 }, { type = "sign", x = "?" },
  } }
  local skyFake = {
    ["src.core.game3.map"] = {
      currentDef = function() return def end,
      worldMidAt = function(x, y) local row = layouts[y] return row and row[x] or 0, "PAIR" end,
      neighborList = { { mapId = "ROUTE_102" }, { map = "ROUTE_104" } },
    },
    ["src.core.game3.tileset_native"] = {
      get = function(pair) if pair == "PAIR" then return { layered = true, overBlob = overBlob, cols = 8 } end end,
      slotFor = function(_ts, mid) if mid == 11 then return 1 end return 0 end,
    },
    ["src.core.game3.pokemon"] = {
      types = function(s) if s == 1 then return { 0, 2 } elseif s == 2 then return { 11, 2 } end return { 0, 0 } end,
    },
    ["src.core.game3.field_weather"] = { getWeather = function() return 3 end },
  }
  _G.require = function(n)
    if skyFake[n] ~= nil then return skyFake[n] end
    if fake[n] ~= nil then return fake[n] end
    return realRequire(n)
  end
  local EP = assert(loadfile("lib/engine_patch.lua"))(nil)
  EP.cacheModules(false)
  check(EP.isFlying(1), "Normal/Flying is a flyer")
  check(EP.isFlying(2) and EP.isWaterType(2), "Water/Flying: a flyer and a sea bird")
  check(not EP.isFlying(3), "a ground species is not")
  check(EP.skyAllowed("R"), "a route under open sky")
  def.mapType = 8
  check(not EP.skyAllowed("R"), "indoors: no sky")
  def.mapType, def.cave = 3, 1
  check(not EP.skyAllowed("R"), "a map flagged a cave: no sky")
  def.cave = 0
  def.mapType = 2
  check(EP.skyAllowed("R"), "a city: sky")
  def.mapType = 5
  check(not EP.skyAllowed("R"), "underwater: no sky")
  def.mapType = 3
  eq(EP.coversActors(1, 0), true, "a metatile whose upper layer has pixels covers actors (tree crown / roof)")
  eq(EP.coversActors(0, 0), false, "an empty upper layer does not")
  local signs = EP.signCells()
  eq(#signs, 1, "signposts: only well-formed 'sign' events")
  eq(signs[1] and signs[1].x, 4, "...at their cell")
  local n = EP.neighbourMapIds()
  check(#n == 2 and n[1] == "ROUTE_102" and n[2] == "ROUTE_104", "the maps joined to this one")
  eq(EP.weatherId(), 3, "the current weather")
  _G.require = realRequire
end

-- ------- playSeNamed: a sound by name through the engine's own Audio.playSe (which applies
-- the options menu's SFX volume itself)
do
  local asked
  local Audio = { playSe = function(name, opts) asked = { name, opts } return true end }
  _G.require = function(n)
    if n == "src.core.game3.audio" then return Audio end
    return realRequire(n)
  end
  eq(EnginePatch.playSeNamed("SE_M_ROCK_THROW"), true, "playSeNamed plays through Audio.playSe")
  eq(asked and asked[1], "SE_M_ROCK_THROW", "...by name (the engine resolves it for the running game)")
  eq(EnginePatch.playSeNamed(nil), false, "no name: nothing")
  Audio.playSe = function() error("boom") end
  eq(EnginePatch.playSeNamed("SE_M_BITE"), false, "an engine error is false, never thrown")
  _G.require = realRequire
end

-- ------- typeName: a type's name from its id; Fairy once National Dex registers it
do
  local Types = { ID = { NORMAL = 0, FIRE = 10, WATER = 11, MYSTERY = 9 } }
  _G.require = function(n)
    if n == "src.core.game3.battle.types" then return Types end
    return realRequire(n)
  end
  eq(EnginePatch.typeName(11), "WATER", "typeName: id 11 -> WATER")
  eq(EnginePatch.typeName(9), "NORMAL", "...the ??? type reads as NORMAL")
  eq(EnginePatch.typeName(18), "NORMAL", "...an id the game does not know (no Fairy yet) -> NORMAL")
  Types.ID.FAIRY = 18 -- National Dex Gen 3 adds it at runtime
  eq(EnginePatch.typeName(18), "FAIRY", "...Fairy once National Dex Gen 3 registers it")
  eq(EnginePatch.typeName("fire"), "FIRE", "a type name passes through (the Game Boy games)")
  eq(EnginePatch.typeName(nil), "NORMAL", "no type -> NORMAL")
  _G.require = realRequire
end

-- ------- the mod's own wild double / herd battle: their wraps go on for ONE battle and
-- every one comes off again (done, endWild*, another battle built after ours)
do
  local battleFakes = {}
  local function snapshot(mods)
    local s = {}
    for name, t in pairs(mods) do
      s[name] = {}
      for k, v in pairs(t) do if type(v) == "function" then s[name][k] = v end end -- (the wrapped ones)
    end
    return s
  end
  local function restored(mods, before)
    for name, t in pairs(mods) do
      for k, v in pairs(before[name]) do
        if t[k] ~= v then return false, name .. "." .. k end
      end
    end
    return true
  end
  local alive = { [1] = true, [3] = true }
  local shown, origUse = {}, 0
  local bridgeCalls, engineStart = 0, nil
  local B = { update = function() end, _st = nil, _phase = "command" }
  local S = {
    new = function(o) return { opts = o, enemy = { mon = (o.foeParty or {})[1] }, double = o.double } end,
    isAlive = function(_st, id) return alive[id] == true end,
    battler = function(st, id) return { id = id } end,
    displayName = function() return "ZIGZAGOON" end,
  }
  local I = { _steps = {}, begin = function() return true end, update = function() end,
              introText = function() return "Wild ZIGZAGOON appeared!" end }
  local A = { present = function() return {} end, drawParticles = function() end, preloadPack = function() return {} end }
  local U = { push = function() end, pushTimed = function() end, pushGated = function() end,
              sidePic = function() end, battlerSpriteCenter = function() return 0, 0 end }
  local G = { battleUse = function() origUse = origUse + 1 end, show = function() end,
              showMessage = function(t) shown[#shown + 1] = t end }
  local C = { isBall = function(id) return id == 4 end, tryCatch = function() return false, 0 end,
              playerSecretId = function() return 99 end }
  local CS = { begin = function() end, update = function() return false end, result = function() return nil end }
  local T = { get = function(id) return "text " .. tostring(id) end }
  local P = setmetatable({ picSpecies = function(s) return s end }, { __index = fake["src.core.game3.pokemon"] })
  local Bridge = {
    -- like the engine: builds the battle's state through State.new, then the intro
    startWild = function(_mod, _game, foe, o)
      bridgeCalls = bridgeCalls + 1
      if engineStart then return engineStart(foe, o) end
      local st = S.new({ wild = true, foeParty = foe.party or { foe } })
      B._st = st
      I.begin(st)
      return true
    end,
  }
  battleFakes["src.core.game3.battle_bridge"] = Bridge
  battleFakes["src.core.game3.battle"] = B
  battleFakes["src.core.game3.battle.state"] = S
  battleFakes["src.core.game3.battle.intro_seq"] = I
  battleFakes["src.core.game3.battle.anim"] = A
  battleFakes["src.core.game3.battle.ui"] = U
  battleFakes["src.ui.game3.bag_menu"] = G
  battleFakes["src.core.game3.battle.catching"] = C
  battleFakes["src.core.game3.battle.catch_seq"] = CS
  battleFakes["src.core.game3.battle.battle_text"] = T
  battleFakes["src.core.game3.pokemon"] = P
  local mods = { battle = B, state = S, intro = I, anim = A, ui = U, bag = G, catching = C,
                 catchseq = CS, text = T, bridge = Bridge }
  _G.require = function(name)
    if battleFakes[name] ~= nil then return battleFakes[name] end
    if fake[name] ~= nil then return fake[name] end
    return realRequire(name)
  end

  local patched = 0
  local dblHelper = {
    patchIntroSteps = function() patched = patched + 1 end,
    ballRule = function(foes) return foes >= 2 and "refuse" or "allow" end,
    BLOCKED_BALL_TEXT = {},
    lastFoe = function() return 1 end,
  }
  check(EnginePatch.wildDoubleSupported(), "wild double: the fake engine has every piece")

  -- (1) a double: battler 3 built, the player's ids on the second foe, a ball refused
  local before = snapshot(mods)
  local result
  local a = EnginePatch.startWildDouble({}, { { species = 1, level = 5, personality = 11 },
    { species = 2, level = 6, personality = 22, item = 0 } },
    { done = function(r) result = r end, refuse = "TWO!" }, dblHelper)
  check(a == true, "wild double: started")
  local st = B._st
  check(st and st.double == true, "...State.new built it as a double")
  local second = st and st.opts.foeParty[2]
  check(second and second.otId == 1234 and second.otSecretId == 99, "...the second foe carries the player's ids")
  eq(patched, 1, "...the intro steps were patched for two foes")
  check(EnginePatch.wildDoubleActive(), "...it is active")
  check(S.new ~= before.state.new and G.battleUse ~= before.bag.battleUse, "...its wraps are on")
  G.battleUse(4)
  eq(shown[1], "TWO!", "a ball at two foes: our line")
  eq(origUse, 0, "...and the bag's own use never ran (no ball spent)")
  G.battleUse(13)
  eq(origUse, 1, "any other item goes through")
  -- a battle that ended without its done: endWildDouble puts everything back
  local opts = nil
  engineStart = function(_foe, o) opts = o return true end -- (from here: the bridge's opts kept)
  EnginePatch.endWildDouble()
  check(restored(mods, before), "endWildDouble puts every field back")
  check(not EnginePatch.wildDoubleActive(), "...and it is no longer active")

  -- (2) done(result) restores, then calls the caller's done
  a = EnginePatch.startWildDouble({}, { { species = 1, level = 5 }, { species = 2, level = 6, item = 0 } },
    { done = function(r) result = r end }, dblHelper)
  check(a == true and type(opts) == "table" and opts.wildsOfHoenn and opts.speciesLocked,
    "wild double: the bridge gets our done + the wildsOfHoenn / speciesLocked flags")
  opts.done("caught")
  eq(result, "caught", "...done reaches the caller")
  local okR, field = restored(mods, before)
  check(okR, "...and every wrapped field is put back" .. (field and (" (" .. field .. ")") or ""))

  -- (3) a battle that never opened, then ANOTHER battle: our wraps come off before it
  engineStart = function() return true end -- (accepted, but no State.new: still pending)
  a = EnginePatch.startWildDouble({}, { { species = 1, level = 5 }, { species = 2, level = 6, item = 0 } },
    {}, dblHelper)
  check(a == true and EnginePatch.wildDoubleActive(), "wild double: pending")
  local other = S.new({ wild = true, foeParty = { { species = 3 } } })
  check(other.double ~= true, "...a one-foe wild battle is left single")
  EnginePatch.endWildDouble()
  engineStart = nil
  a = EnginePatch.startWildDouble({}, { { species = 1, level = 5 }, { species = 2, level = 6, item = 0 } },
    {}, dblHelper)
  check(B._st and B._st.double, "wild double: started again")
  S.new({ wild = true, foeParty = { { species = 9 } } }) -- (the next battle: ours ended unseen)
  check(not EnginePatch.wildDoubleActive(), "a second State.new after ours tears the wraps down")
  check(restored(mods, before), "...every field back")

  -- (4) the engine refuses: nothing left installed
  engineStart = function() return nil, "refused" end
  local r1, why = EnginePatch.startWildDouble({}, { { species = 1, level = 5 }, { species = 2, level = 6, item = 0 } },
    {}, dblHelper)
  check(r1 == nil and why == "refused", "a refused double reports why")
  check(not EnginePatch.wildDoubleActive() and restored(mods, before), "...and leaves nothing installed")
  engineStart = nil

  -- (5) herd: only OUR leader's battle is taken; done / a later battle restore
  local herdText = {}
  local herdHelper = {
    MAX = 5,
    slots = function() return {} end,
    patchIntroText = function(_steps, old, new) herdText[#herdText + 1] = { old, new } end,
    addBoostSteps = function() return nil end,
    applyBoosts = function() end,
  }
  mods.pokemon = P
  before = snapshot(mods)
  check(EnginePatch.wildHerdSupported(), "herd: the fake engine has every piece")
  engineStart = function(_foe, o) opts = o return true end -- (opens later)
  a = EnginePatch.startWildHerd({}, { species = 263, level = 4, personality = 77 },
    { { species = 263, personality = 1 }, { species = 263, personality = 2 } },
    { text = function(name) return "A wild " .. name .. " group appeared!" end }, herdHelper)
  check(a == true and EnginePatch.wildHerdActive(), "herd: started, pending")
  -- someone else's wild battle first (another personality): not ours
  local stOther = S.new({ wild = true, foeParty = { { species = 263, personality = 5 } } })
  I.begin(stOther)
  eq(#herdText, 0, "herd: another wild battle is not taken as the herd's")
  local stOurs = S.new({ wild = true, foeParty = { { species = 263, personality = 77 } } })
  B._st = stOurs
  I.begin(stOurs)
  eq(#herdText, 1, "...our leader's battle is (its intro line replaced)")
  eq(herdText[1] and herdText[1][2], "A wild ZIGZAGOON group appeared!", "...with the group's line")
  opts.done("win")
  check(not EnginePatch.wildHerdActive(), "herd: done takes it down")
  okR, field = restored(mods, before)
  check(okR, "...every field back" .. (field and (" (" .. field .. ")") or ""))
  a = EnginePatch.startWildHerd({}, { species = 263, level = 4, personality = 77 },
    { { species = 263, personality = 1 } }, {}, herdHelper)
  stOurs = S.new({ wild = true, foeParty = { { species = 263, personality = 77 } } })
  S.new({ wild = true, foeParty = { { species = 10 } } }) -- (the next battle)
  check(not EnginePatch.wildHerdActive() and restored(mods, before), "herd: a later battle tears it down")
  a = EnginePatch.startWildHerd({}, { species = 263, level = 4, personality = 77 },
    { { species = 263, personality = 1 } }, {}, herdHelper)
  EnginePatch.endWildHerd()
  check(not EnginePatch.wildHerdActive() and restored(mods, before), "herd: endWildHerd puts every field back")
  engineStart = nil
  B._st = nil
  _G.require = realRequire
end

eq(EnginePatch.speciesNumber(25), 25, "speciesNumber: a number stays")

print("")
if failures > 0 then
  io.stderr:write(failures .. " failure(s)\n")
  os.exit(1)
end
print("engine_patch_unit_test: all passed")
