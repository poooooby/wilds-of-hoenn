# Audit TODO (read-only audit, 2026-12-11, master @ 2.2.2)

Four parallel read-only audits of `lib/`, `jobs/`, `scripts/`, `tests/`, `main.lua`, `options.lua`
(hot loops; follower / battle / transition safety; background jobs & ROM extraction; companion mods,
localization, dead code, tests). Every item below was traced in the code; "Confidence" says whether
the failing path was confirmed end to end or only the mechanism. Baseline: the standalone suite
passes 84/84; `tests/i18n_coverage_unit_test.lua` all passed; 171 keys in all four languages.

Status (2026-12-11): C1-C2 and H1-H12 FIXED in the working tree (not committed). H1 took the
"minimal alternative" (a per-search occupancy set for the chase and Battler searches; the engine's
`blocks` hook still scans, n <= ~30). H2 also fixed a real bug found by its new test: `rowTopOf`
cached a still-loading sheet as empty. M1-M25 FIXED too (not committed): M6's image cache is now
strong with an LRU cap (it was weak, so official PMD sheets were re-decoded after every GC); M18-M19 =
lib/tr.lua; M21 = lib/mathx.lua (lerp / clamp01 / smoothstep / cellKey) + EcoProfile.isLeapingFish;
M14 / M16 had no live case. Suite 85/85, probe + modkit boot pass. `AUDIT_TODO.md` is now in
`EXCLUDED_FILES` and `.modkitignore` is regenerated.

---

## Critical

### C1. BattleTrigger is never reset on save events, and a stale herd wrap adopts the NEXT wild battle
- Files: `main.lua:508-519` (reset loop omits `battleTrigger`; `BattleTrigger` has no `reset()`),
  `lib/battle_trigger.lua:66-70`, `lib/engine_patch.lua:1565-1574` (herd `State.new` wrap: adopts any
  `o.wild` battle while `w.pending`), `lib/engine_patch.lua:1123-1128, 1402-1407` (double / herd wraps
  torn down only by `done`, start failure or `_giveUp`).
- Confidence: mechanism confirmed; trigger plausible (checkpoint restore / soft reset + load during the
  ~89-tick battle transition before `State.new` ran, or during the battle).
- Impact: `pendingId`, `contact`, `holding`, `graceX/Y`, `pendingLured` survive a checkpoint restore.
  Worst case: a herd wrap still `pending` after the restore adopts a plain step encounter on the first
  step after loading (16 ticks < the 30-tick idle give-up): "A wild X group appeared!", the old group's
  members drawn behind an unrelated Pokemon, `WildHerd.boosts` +1 stat stage per member applied to it.
  Lesser: contacts / bumps ignored for up to 300 ticks after a restore.
- Fix:
  ```lua
  -- lib/battle_trigger.lua
  function BattleTrigger:reset()
    self:_hold(false)
    self.pendingId, self.pendingLured, self.pendingAge, self.pendingIdle = nil, false, nil, nil
    self.contact, self.graceX, self.graceY = nil, nil, nil
    if EnginePatch.endWildDouble then EnginePatch.endWildDouble() end
    if EnginePatch.endWildHerd then EnginePatch.endWildHerd() end
  end
  -- main.lua save-events loop (~510): pcall(function() battleTrigger:reset() end)
  -- lib/engine_patch.lua:1568 herd State.new wrap: adopt ONLY our encounter
  if wh == w and w.pending and type(o) == "table" and o.wild
      and type(o.foeParty) == "table" and o.foeParty[1]
      and o.foeParty[1].personality == enc.personality and o.foeParty[1].species == enc.species then
  -- both State.new wraps: tear down when a DIFFERENT battle is built after ours existed
  if w.st and st ~= w.st then wdTeardown() --[[ / whTeardown() ]] end
  ```

### C2. A corrupt / missing official PMD cache sheet is re-read and re-decoded EVERY frame, starves all other sheet loads, and leaves an invisible but touchable Pokemon
- Files: `lib/pmd_rip.lua:921-952` (`imageData`: `cache.read` + `decodes = decodes + 1` on every call,
  `recentPut` only on success; `serves(path)` is true whenever the `done` marker exists),
  `lib/pmd_rip.lua:776-846` (`decodeSheet` returns nil on a cut file; a header < 11 bytes raises on
  `byte()` nil arithmetic), `lib/actor_renderer.lua:255-277` (the `ripped` branch skips every other
  source, caches nothing), `lib/actor_renderer.lua:236-246` (`decodeWaits`: the failed attempt counts
  as this frame's one decode, so every other new sheet is deferred).
- Confidence: code path confirmed; trigger plausible (the documented over-budget zombie job thread still
  writing a `.bin` when `finish()` has written the marker and the game quits; antivirus quarantine; a
  user cleaning `mod_cache`; power loss -- no write is atomic, see H10).
- Impact: per frame: one `love.filesystem.read` + partial decode for the broken sprite; `drawImage` nil
  -> `PmdRenderer:draw` shows its last frame or nothing; while it is on screen no other first-time sheet
  loads. The entity stays in `entities`: the player walks into an invisible Pokemon and a battle starts.
- Fix: remember the failure, hide the sheet, heal at the next boot:
  ```lua
  -- lib/pmd_rip.lua imageData, after the read / decode
  if not (ok and type(bytes) == "string") or not data then
    state.broken = state.broken or {}; state.broken[path] = true   -- serves()/needsDecode() answer false
    if not state.healing then
      state.healing = true
      cacheDelete(state, PmdRip.MARKER)   -- next boot: no marker -> rebuild (part notes still valid)
      logf("cache sheet %s unreadable: hidden, rebuilt at the next start", spec.file)
    end
    return nil
  end
  -- decodeSheet: `if #bytes < 11 then return nil end` at the top; decodeFaces: `< 6`.
  ```
  With `serves()` false for a broken path, also move that anim back into `_ripHidden` (`gate(true)` for
  the entry) and run the onReady listeners so the sprite rebuilds in HGSS instead of vanishing.

---

## High

### H1. Occupancy questions are O(n) scans nested inside BFS searches and the engine's per-cell `Objects.blocks` hook (O(cells x n))
- Files: `lib/spawn_manager.lua:67-76` (`occupiedBy`: `pairs(self.entities)`), `:1791-1811`
  (`entityAt` / `blocksCell`), `:325-330` (`_cellFree`, also calls `playerCell()` per cell). Callers:
  `lib/behavior.lua:74-75` (every wild `canStep`), `lib/wild_reactions.lua:263-273` (`chaseDir`:
  `CellPath.search` with `free` -> `ctx.occupied` per cell, depth leash+4 / homeSearch 24),
  `lib/overworld_battle.lua:216-223` (`_findTarget` BFS, `maxWalk` 8, every 12 ticks while idle),
  `main.lua:408-409` (`blocks` hook -> `entityAt` for EVERY engine `Objects.blocks` call: each NPC step
  and each trainer's sight-line cell per tick -- `gen1recomp/src/core/game3/trainer_sight.lua:245`,
  `objects.lua:1820`).
- Confidence: confirmed.
- Impact: n up to ~26-30 on High. A chase re-plan floods ~100 cells x n; the Battler's idle scan ~150
  cells x n every 12 ticks; a route with several trainers calls `entityAt` for each sight cell each
  tick. Likely the largest remaining CPU term of `sm.tick` with chases / the Battler active.
- Fix: a cell index on the manager, updated where cells change (`_place`, `Behavior.tryStep` /
  `_advanceMove` via callback, `_stepDive`, `_tickRider`, burrow / leap `rx/ry`, despawn):
  ```lua
  -- SpawnManager.new: self.byCell = {}   -- key -> list of entities on / stepping into / reserving
  local function key(x, y) return (y + 32768) * 65536 + (x + 32768) end
  function SpawnManager:occupiedBy(x, y, me)
    local list = self.byCell[key(x, y)]; if not list then return nil end
    for i = 1, #list do local o = list[i]
      if o ~= me and o.state ~= DESPAWNED and not (o.fx and o.fx.under) then return o end end
  end
  ```
  `entityAt` / `_cellFree` read the same index (keeping their per-entity filters). Minimal alternative:
  snapshot occupied cells into a set once before each BFS in `_findTarget` and `chaseDir`.

### H2. "Cached" art-measurement lookups rebuild a string key per call -- per-tick / per-frame garbage, hot for the follower
- Files: `lib/pmd_renderer.lua:311` (`frontReach`: `path .. "#" .. row`), `:578` (`cellTopOf`:
  `path .. "#" .. col .. "," .. row`), `:609` (`rowTopOf`), `:640-654` (`_raisedHead` recomputes
  `maxRowLift` (4 `rowLift` + `HdField.scaleOfPath`) every call), `lib/actor_renderer.lua:658`
  (`frameTopOf`). Callers per tick / frame: `lib/follower_adapter.lua:829, 499, 1062, 1084, 1097,
  1120, 1127` (`headLift` / `headLiftNow` 4-6x a frame), `lib/spawn_manager.lua:1104-1111`
  (`markLift` per emote per frame), `:569-570` (`_tickRide`), `lib/eco_glow.lua:38-41`.
- Confidence: confirmed.
- Impact: a PMD species with a raised row (~60 sheets: Lugia, Wailord, Groudon ...) -> `_raisedHead`
  -> `rowMinTop` x4 -> `cellTopOf` per frame column: ~40 string builds per `headLift`, x5 calls a tick.
- Fix: two-level tables keyed by path then number, and memoize `_raisedHead` per (anim, scale, hdScale)
  on the renderer:
  ```lua
  local cellTopCache = {}  -- [path] = { [col*8+row] = y|false }
  local function cellTopOf(mod, path, entry, col, row)
    local per = cellTopCache[path]; if not per then per = {}; cellTopCache[path] = per end
    local k = col * 8 + row
    local hit = per[k]; if hit ~= nil then return hit or nil end
    ...
  end
  -- same for rowTopCache[path][row], reachCache[path][row], frameTopCache[path][f]
  ```

### H3. BattleBridge's synchronous `fail()` calls `done("win")` -> the touched Pokemon is despawned with no battle; the double path then runs its fallbacks on a removed entity
- Files: `gen1recomp/src/core/game3/battle_bridge.lua:733-751` (`fail`: `elseif done then done("win")`
  BEFORE `startWild` returns), `lib/battle_trigger.lua:247-294, 316-325`.
- Confidence: engine path confirmed; trigger rare (BattleTransition.pick / Fade.begin refusing).
- Impact: `_onBattleEnded` despawns the entity the player just stepped on (silently vanishes, no
  battle); on the double path the leader is gone (`_leaveGroup` scattered its group) before
  `WildHerd.members` / the plain `startWild` fallback run, so a single battle starts against a despawned
  entity. `pendingLured` consumed.
- Fix: detect a `done` arriving inside the start call and treat it as a refusal:
  ```lua
  -- onPlayerBumped, around the three start attempts
  self._starting, self._failedEarly = true, false
  ...
  self._starting = nil
  if ok and self._failedEarly then ok, err = nil, "engine refused the battle (done before start)" end
  -- _onBattleEnded, first lines
  if self._starting and self.pendingId == entityId then self._failedEarly = true; return end
  ```
  Also set a grace cell on the `not ok` branch so `checkContact` does not retry (+ `log:warn`) every tick
  while the player stands there.

### H4. A Battler skirmish freezes (not abandoned) when the companion is recalled mid-fight
- Files: `lib/follower_adapter.lua:245-274` (`elseif b and not self.surfRecall` skips `b:step` without
  `abandon`), `:1038-1039` (`role:collectActors` still drawn while `not self.away`),
  `lib/overworld_battle.lua:108-121, 127-140`.
- Confidence: confirmed.
- Impact: `surfRecall` turns on for a bike mount, a cutscene, the nurse, Fly / Teleport, Follower off.
  Mid chase / fight / win the wild target keeps `e.engaged` (never wanders, not a target), its
  `renderer.act` is frozen on the last lean / flash frame, both health bars and a half-done knockout keep
  drawing while the partner is in its ball; a KO'd sinking Pokemon stays half-sunk for the whole recall.
- Fix:
  ```lua
  -- _tickBehavior, before `local state`
  if self.surfRecall and b and b.isBusy and b:isBusy() and b.abandon then pcall(b.abandon, b) end
  -- collectActors
  if role and role.collectActors and not self.away and not self.surfRecall then
  ```

### H5. A knocked-out wild Pokemon's EXP, Exp. Share split, level-up record, item drop and shiny-chain record are lost if it disappears during the sink
- Files: `lib/overworld_battle.lua:344-353` (`gone` -> release, no award), `:80-105` (`reset()` calls
  `defeat(ko.id)`, awards nothing), `:644-676` (award only at `sink >= 1`).
- Confidence: confirmed.
- Impact: the KO lands at `turn.t == windup`; the award happens ~76 ticks later. A map change in that
  window (`mapChanged` -> `reset()`), `enabled` off (`clearAll`) or anything removing the entity drops
  the award while the Pokemon is gone anyway: a knockout with no "+EXP".
- Fix: award at the knockout. Move the `sink >= 1` body (expReward / expSplit / `_giveExp` /
  `chainRecord` / popup) into `_award(env)` guarded by `self.awarded = true`; call it from
  `_startFinisher` (or keep it at `sink >= 1` and ALSO call it from the `gone` branch and `reset()` when
  `self.target.defeated and not self.awarded`). The item drop can keep its late bagging.

### H6. Herd / wild-double wraps are applied to Safari Zone battles
- Files: `lib/battle_trigger.lua:242-274` (no `EnginePatch.safariActive()` check before
  `startWildDouble` / `startWildHerd`), `gen1recomp/src/core/game3/battle_bridge.lua:589-612` (a wild
  battle becomes Safari while a visit runs).
- Confidence: code confirmed; reaching it plausible (group leaders spawn in the Safari Zone with Wild
  Reacts on; a diver with a catch needs a Safari water bird).
- Impact: herd: intro text + boost steps ("power rose", +1 stages per member) appended to a battle with no
  player send-out, members drawn behind the foe. Double: `State.new` forced `double = true` on a Safari
  battle (no FIGHT command); a ball refused by the bag wrap and `battle.run` answering "Can't escape!"
  while both stand -> possibly stuck until the visit's balls are spent (Safari RUN path not traced).
- Fix:
  ```lua
  local safari = EnginePatch.safariActive and EnginePatch.safariActive()
  if not safari and type(entity.caught) == "table" and EnginePatch.startWildDouble then ... end
  local herd = not ok and not safari and not entity.roamer and WildHerd.members(...)
  ```

### H7. `_hold(false)` can desync from the real field lock when `Field.unlock` silently no-ops (possible soft-lock)
- Files: `lib/battle_trigger.lua:104-112`, `lib/engine_patch.lua:3109-3113` (`unlockField` returns
  pcall's ok, not whether the tag was removed), `gen1recomp/src/core/game3/field.lua:29-37`
  (`Field.unlock` returns early while `_flyLanding`, `_fallWarp`, `_fieldCallback` or the Viridian
  Forest preview is active). Same hazard: `lib/follower_interaction.lua:151, 493` (`LOCK_TAG`),
  `lib/follower_adapter.lua:636` (`SWAP_LOCK`).
- Confidence: mechanism confirmed; no concrete in-game sequence found that makes the final release
  coincide with those flags.
- Impact: `holding` false but `Field._locks["wilds_of_hoenn_contact"]` stays -> `Field.locked` forever:
  no movement, no menu.
- Fix: make the release verifiable and retry:
  ```lua
  -- engine_patch.lua
  function EnginePatch.fieldLockHeld(tag)
    local Field = loadModule(EnginePatch.READONLY.fieldLock.mod)
    return Field ~= nil and type(Field._locks) == "table" and Field._locks[tag] == true
  end
  -- battle_trigger.lua _hold(false)
  if EnginePatch.unlockField then EnginePatch.unlockField(HOLD) end
  self.holding = EnginePatch.fieldLockHeld and EnginePatch.fieldLockHeld(HOLD) or false
  if self.holding then self.unlockRetry = true end
  -- tick(): if self.unlockRetry and not self.contact and not self:isPending() then self:_hold(false) end
  ```
  Same pattern for `LOCK_TAG` in `FollowerInteraction:reset` and `SWAP_LOCK` in `_endSwap`.

### H8. Battler hotkey: a lost release leaves the key "held" and swallows the next press everywhere
- Files: `lib/role_hotkey.lua:101-102` (`if self.held[id] then return true end` runs BEFORE `free()`),
  `:151-154` (`reset()` exists, never called), `gen1recomp/src/core/Input.lua:230-245, 742-770` (focus
  loss / joystick re-enumeration wipe input state with no `input.key` release event).
- Confidence: confirmed.
- Impact: Q/E or a shoulder held while the window loses focus -> `held[id]` sticks -> the next press of
  that key is swallowed with no role flip in ANY context (the bag's L/R paging, FRLG Help) until its
  release; survives a save load.
- Fix:
  ```lua
  function RoleHotkey:_press(id)
    if self.held[id] then
      if self.deps.free and self.deps.free() then return true end -- a real repeat while held
      self.held[id] = nil -- release was lost (focus): a fresh press
    end
    ...
  ```
  and `pcall(function() roleHotkey:reset() end)` in main.lua's save-events loop. (Verified clean: Q/E =
  `Input.lua` DEFAULT_BINDINGS `q = "l", e = "r"`; `lctrl`/`rctrl` also map to L/R and are never
  swallowed; `help_system.lua:155, 210` opens on either shoulder.)

### H9. Shiny chain's boosted personality keeps nature and gender but not the ability slot
- Files: `lib/shiny.lua:49-65` (`boostedPersonality`), `gen1recomp/src/core/game3/pokemon.lua:436`
  (`personality % 2` picks the second ability).
- Confidence: confirmed (code); impact minor.
- Impact: a chained shiny of a two-ability species may get the other ability than the rolled encounter
  (the engine's ability-bias roll is not honoured). Nature (`p % 25`) and gender ARE kept (rejection
  sampling, correct -- it is not "xor keeps them").
- Fix: add `and p % 2 == basePersonality % 2` to the acceptance test at `lib/shiny.lua:59`; raise the
  default `maxAttempts` 64 -> 128 (acceptance rate halves).

### H10. Non-atomic cache writes, and `finish()` deletes the part notes BEFORE writing the `done` marker
- Files: `lib/pmd_rip.lua:567` (parts deleted) then `:576-577` (SKIPPED, MARKER written); engine
  `src/mods/ImportAccess.lua` makeCache: `cache:write` = plain `love.filesystem.write` (no temp + rename,
  no fsync).
- Confidence: ordering confirmed; crash window narrow (ms) but the truncated-file case feeds C2.
- Impact: a kill between 567 and 577 loses all 13 part notes with no marker -> full rebuild next boot
  (minutes on the slow machines this feature already struggles on). Any `.bin` / `done` / `skipped` /
  `bad` / `part/<i>` can be left truncated; `parseSkipped` accepts a cut list (fewer skipped = a hidden
  sheet shown = C2).
- Fix: write the marker first, then delete the notes; reject short PMR1/PMP1 headers (see C2):
  ```lua
  pcall(cache.write, cache, PmdRip.SKIPPED, concat(skipped, "\n"))
  pcall(cache.write, cache, PmdRip.MARKER, s.version .. "\n" .. (s.identity or ""))
  for i in ipairs(s.parts) do cacheDelete(s, partFile(i)) end
  ```

### H11. A refused `job:run` costs a cache write plus a deep copy of 40 species' recipes and all 2551 fingerprint rows EVERY tick, for up to 1200 ticks
- Files: `lib/pmd_rip.lua:537` (`cache.write(file, "0")` before the run), `:538-548` (refused ->
  return; `tick()` calls `_launch` again next tick, `:649`); engine `Job.lua` `Job.run`: `plain(arg)`
  deep copy runs BEFORE the inflight / global-slot refusal.
- Confidence: confirmed.
- Impact: while another mod's jobs hold the 4 global slots, each of ~2 ticks a frame does one
  `love.filesystem.write` + a ~10k-entry table copy -> several ms a frame for up to ~10 s at title /
  first-map load, then "failed".
- Fix: write the "0" progress file only after `job:run` returned a handle; back off refused runs to every
  30 ticks (`s.refusedAt`).

### H12. The wild-double and herd ENGINE wraps, and BattleTrigger's double / chaser paths, have no unit test
- Files: `lib/engine_patch.lua` `startWildDouble` / `endWildDouble` (~`:1250-1330`), `startWildHerd` /
  `endWildHerd` (~`:1560-1630`) -- `tests/engine_patch_unit_test.lua` 0 hits (probe test checks
  existence only); `lib/battle_trigger.lua:241-262` (`entity.caught` -> double, fallback), `onChaserContact`,
  `stepEventsBusy`, `speciesLocked` -- `tests/battle_trigger_unit_test.lua` 0 hits.
- Confidence: confirmed (grep counts).
- Impact: battle code verified only by hand drivers; a regression leaves wraps installed after a battle
  (see C1).
- Fix: in `tests/engine_patch_unit_test.lua` with fake `src.core.game3.battle.*` modules: (1)
  `startWildDouble` with 2 foes -> `State.new` gets `o.double == true`, party[2] has otId; `done()`
  restores every module field (`assert(B.update == orig)`); (2) `startWildHerd` -> intro msg text
  replaced, `done()` restores; (3) `endWildDouble()` / `endWildHerd()` after a never-opening battle
  restores too; (4) a second `State.new` after ours tears down (after C1). In
  `tests/battle_trigger_unit_test.lua`: `onPlayerBumped` on `caught = {species=129}` with a fake
  `startWildDouble` returning true -> `startWild` NOT called; returning `false, "x"` -> falls through
  to `startWild` (bird alone) + a warn; `onChaserContact` while `fieldBusy` -> no battle, grace cell;
  `startWild` opts carry `wildsOfHoenn = true, speciesLocked = true`; `stepEventsBusy` -> contact held,
  lock kept.

---

## Medium

### Performance / allocation

- **M1. `WaterLife:_tickSwimmer` allocates a new bubble list per swimmer per tick**:
  `lib/water_life.lua:578-583`; `bubbleActor` (`:594-614`) table + closure per swimmer per frame
  (`:983`); `dolphinActor` (`:920-933`) per member per frame. Up to ~14 swimmers on an Underwater map,
  persisting for whole screen crossings. Fix: compact in place like `ageFx` (`n` counter, nil the tail)
  and keep one `c._bubbleActor` per creature with a shared draw reading `a.list`.
- **M2. Per-frame `or {}` temporaries and list rebuilds**: `lib/water_life.lua:951, 961, 965, 1005,
  1009` (`c.puffs or {}` etc. per creature per frame), `:966, 1010, 1017` (`splash` / `spray` build a
  fresh list per frame + `dropletActor` closure), `lib/eco_hunt.lua:363` (`ipairs({ sk.pred, sk.prey })`
  per frame during a skirmish), `lib/partner_fx.lua:38, 58, 73` (`out = {}` before the early return: with
  Type Aura on, `typePuffParts` allocates every frame even when nothing shows;
  `follower_adapter.lua:1104-1108`), `lib/eco_water.lua:92-100`. Fix: a module-level read-only
  `local EMPTY = {}` for the `or {}` loops and the `*Parts` early returns; `sk.pair` set at skirmish start.
- **M3. `V.require` inside a per-frame draw-list builder**: `lib/local_scenes.lua:631` (`leavesActor`
  -> `V.require("pmd_renderer")` every frame a Tropius shows; the loader shim allocates per call). Fix:
  `local PmdRenderer = V.require("pmd_renderer")` at module top (eco_land.lua does so without a cycle)
  or the follower_adapter `lazy()` pattern.
- **M4. Per-tick `renderer.act = { ... }` reallocations during short animations**:
  `lib/wild_reactions.lua:418` (alert hop), `lib/eco_water.lua:167` (leap step, 34-44 ticks),
  `lib/spawn_manager.lua:774` (rider mirroring a burrow, 90-240 ticks x riders), `:1368`
  (`_tickParting`), `lib/local_scenes.lua:377` (`_tickHang`, the whole hang). Fix: reuse as
  `spawn_manager.lua:1123-1130` does: `local a = r.act; if not (a and a.reactHop) then a = { reactHop = true } end; a.dy = ...; r.act = a`.
- **M5. `EnginePatch.isWarpCell` is a linear `tonumber` scan over `def.warps` per call, used per BFS
  cell**: `lib/engine_patch.lua:2582-2591`; callers `lib/behavior.lua:28` (`openGround`, every chase-path
  cell and every anyGround `canStep`), `lib/spawn_manager.lua:1998`, `lib/eco_burrow.lua:122`. Towns have
  dozens of warps; multiplies H1. Fix: a `{ [key(x,y)] = true }` set cached per `Map.currentDef()` table
  (weak-keyed), looked up by key.
- **M6. `ActorRenderer.imageCache` / `quadCache` grow without bound and defeat SpriteAtlas image
  eviction**: `lib/actor_renderer.lua:249, 280` (never evicted except `forgetImages`), `:340-353`,
  `lib/pmd_renderer.lua:695, 712-723`; `lib/sprite_atlas.lua:344-363` (`maxImages` bound frees nothing
  while ActorRenderer holds the Image strongly). Every sheet ever drawn stays in VRAM + Lua for the
  session (tens of MB over a long tour). Fix: make `imageCache` the single owner with an LRU bound (~256,
  touched in `drawImage`), `img:release()` on eviction and drop its `quadCache[path]`; or ActorRenderer
  keeps a weak-valued table for atlased paths.
- **M7. Draw functions that set colour without restoring it**: `lib/spawn_fx.lua:78` (`rustleActor`:
  `setColor(1,1,1,1)`), `lib/grass_cover.lua:78` (`drawTuft`), `lib/hot_springs.lua` water draw.
  Harmless only because the engine resets colour per actor; every other actor in the mod saves /
  restores. Fix: `local r,g,b,a = love.graphics.getColor() ... love.graphics.setColor(r,g,b,a)` as in
  `drawRings` (`spawn_fx.lua:187-193`).
- **M8. `HdField.untagged` costs two library pcalls (untag + tag) per glowing sprite per frame**:
  `lib/hd_field.lua:219-228`; callers `lib/signature_fx.lua:604` (every `glow` spec, every frame),
  `lib/reflection.lua:170` (every reflection when the library lacks `features.quadPivots`). Plausible
  (cost lives in gen3-hd-sprites). Fix: skip the untag / tag when `HdField.active(mod) == false`; ask
  the library for a per-draw bypass flag.

### Jobs / extraction / options

- **M9. A kept bad import re-hashes the ROM on the main thread every 120 ticks (notice) and every 600
  (watch)**: `lib/pmd_notice.lua:93-94, 122-131` ("done" state: `reason()` -> `seen` -> `flagFor` ->
  `deps.identity()`), `lib/pmd_rip.lua:363-382` (`identity`: `imports.info` + three `imports.read` =
  4 `validateStored` + 3 open / seek / read / close of the 128 MB file), `:589-598` (`watch`). On the
  antivirus-slowed machines each open can be tens of ms -> a periodic hitch all session. Fix: in
  `Notice:tick` "done" compute `seen` only when `reason` differs from `self.lastReason`; expose
  `PmdRip.lastIdentity()` (already known in `s.identity` / `s.triedIdentity`) for `deps.identity`; in
  `watch` compare `imports.info(...).size` first and hash only when it changed.
- **M10. A transient job refusal at boot becomes "failed" for the whole session; `watch` restarts
  only on an import change**: `lib/pmd_rip.lua:545-547` (`fail(s, "job not started")` after RUN_TRIES),
  `:589-598`, `:719-722`. Plausible (needs other mods' asset jobs to hold the 4 global slots ~10 s). The
  player gets the "failed" notice and HGSS fallbacks until a restart; Re-Extract is an unknown
  workaround. Fix: in `watch`, when the failure was a refusal (`s.refusalFailed`), call `start()` every
  WATCH_EVERY regardless of identity, capped (5 a session).
- **M11. Zombie job + reused progress slot file**: `jobs/pmd_rip.lua:880` (worker writes `arg.progress`
  after each species until it ends), `lib/pmd_rip.lua:410` (`slotFile(slot)` per SLOT not per part),
  `:537`, `:752-757` (`progress()` sums slot files, never backwards). After a budget time-out the old
  thread and the new part write the same file: the bar can show 100 % with jobs running; a leftover file
  sits in the cache. Fix: name progress files by part (`.../progress/<partIndex>`), delete per part in
  `tick()` when it lands, sum only `s.running` parts.
- **M12. Safe Towns toggled ON mid-chase does not call the chase off**: `lib/spawn_manager.lua:1899-1906`
  (`_safeTown`, read per tick via `_reactContext` `:1270`), `lib/wild_reactions.lua:208` (only `begin`
  reads `ctx.safe`); `main.lua:621-659` has no `safe_towns` branch (unlike `wild_reacts` ->
  `calmReactions`). A town charge already running continues to contact and battle -- the one thing the
  option promises not to. Fix: `elseif ev.key == "safe_towns" then if ev.value ~= false then pcall(function() spawnManager:calmReactions() end) end`
  (or a narrower `calmChasesIf(ctx.safe)` ending only "turn" / "chase", keeping flees).
- **M13. FormSource caches the WoobleDex lookup forever, including "absent"**: `lib/form_source.lua:22-47`
  (`cache[mod] = state`, `false` kept), `:69` (`_reset` has no runtime caller). If the first `artKeyFor`
  runs before national_dex_gen3 publishes `exports` (or it is enabled without a restart), every form
  draws its base art all session. (Verified: no form's `baseSpecies` is itself a form -- 199 ids / 199
  bases, 0 overlap -- so a stale list between maps cannot happen today.) Fix: stamp the negative answer
  and re-look-up after N ticks like `hd_field.lua:38 RECHECK_FRAMES`, or call `FormSource._reset()` on
  `mods.loaded` / `game.ready`.
- **M14. `Bridge.apply` can spend two Modern Spawns rolls in one pick**: `lib/modern_spawns_bridge.lua:130-141`
  (`legendaryFor` hits the roamer -> discarded -> falls through to `chainSpeciesFor` + `drawFor`); Modern
  Spawns `src/api.lua:256-262, 323-329` says "call once per pick". Odds effect negligible (a 1/1024 roll
  lost). Fix (optional): `return enc` when the legendary roll hit the roamer.

### Localization

- **M15. `tests/i18n_keys.lua` scans a fixed file list and only `tr("..."` with double quotes**:
  `tests/i18n_keys.lua:67-72`. Today every `tr` / `trc` caller IS listed, but a future `tr(` in another
  module, a single-quoted key or a key with `\"` never reaches the coverage test: English would reach
  non-English players with no failing test. Fix: glob `lib/*.lua` + `main.lua`; match
  `tr%(%s*(["'])(.-)%1`.
- **M16. `I18n.t` plain-directive fallback checks count but not type**: `lib/i18n.lua:70-76` (`#dst <= #src`
  only). A translation swapping `%s` for `%d` passes `formatOf` and errors in `string.format` at runtime
  (the coverage test's `directives()` catches it today; no live case). Fix: in `formatOf` compare
  `dst[i]:sub(-1)` with `src[i]:sub(-1)` for each unnumbered directive.
- **M17. English-order concatenation**: `lib/party_roles.lua:64-65` (`trc("party","ROLE") .. arrow`,
  `LEFT .. " " .. trc("party","BACK")`), `lib/pmd_rip_hud.lua:42` (`tr(LABEL) .. " " .. pct .. "%"`),
  `lib/config.lua:821` (`I18n.t(head) .. " " .. I18n.t(tail)`). Cosmetic, acceptable in all four
  languages today. Optional: make the HUD label a format key `"PMD sprites %d%%"`.

### Dead code / duplication

- **M18. Six unused `tr` / `trc` shims (confirmed dead, 0 references in their files)**:
  `lib/follower_adapter.lua:54` (`trc`), `lib/follower_dialogue.lua:18` (`trc`), `lib/forager.lua:43`
  (`trc`), `lib/overworld_battle.lua:37` (`trc`), `lib/role_hotkey.lua:27` (`trc`),
  `lib/options_page.lua:19` (`tr`). Fix: delete them.
- **M19. Eleven copies of the `tr` shim (and nine of `trc`)**: `local function tr(` in 11 lib files. Fix:
  one `lib/tr.lua` returning `{ t, tc }` over a guarded `V.require("i18n")`; modules do
  `local tr, trc = T.t, T.tc`.
- **M20. Gen 1/2 "gb" font branch survives in popup_text (retired feature)**: `lib/popup_text.lua:57-59`
  (`classic()` tests `fontLayout() == "gb"`), used at `:168, :192, :275, :408, :415`;
  `lib/engine_patch.lua:2752-2757` `fontLayout` only returns `"rs"` / `"frlg"`. Five dead branches and a
  `"gb:"` cache-key prefix. Also the stale `lib/voxel_sheets.lua` reference in `lib/hd_field.lua:119-120`
  (file not in the repo). Fix: delete `classic()` / `PopupText._classic` and the `if classic()` arms;
  drop the voxel_sheets lines.
- **M21. Duplicate small helpers**: `lerp` in `lib/flight_path.lua:28`, `lib/signature_fx.lua:357`,
  `lib/follower_actions.lua:88`, `lib/forager.lua:79`; `clamp01` in `lib/finisher_fx.lua:115`,
  `lib/partner_fx.lua:23`; smoothstep `lib/eco_burrow.lua:20-22` re-implements `RecallMath.ease`
  (`lib/recall_math.lua:7-10`); cell-key encoders `lib/cell_path.lua:15` (`(y+OFF)*65536+(x+OFF)`),
  `lib/reachability.lua:26`, `lib/grass_cover.lua:56`, `lib/hot_springs.lua:23` (`y*65536+x`),
  `lib/perch_spots.lua:34, 69`, `lib/local_scenes.lua:551` (`y*4096+x`); fish rule `lib/water_life.lua:74-86`
  (`isFish`, `cfg.maxFishHeightDm`) vs `lib/eco_profile.lua:75-82` (`R.fishMaxHeight`) -- two
  implementations of one rule that diverge silently on a tuning change. Fix: `lib/mathx.lua`
  (`lerp` / `clamp01` / `smoothstep`); one `CellKey.key/unkey` (cell_path's OFF-shifted form is the safe
  one for negative coords); `EcoProfile.derive` takes `isFish` from WaterLife (or the reverse).
- **M22. Error paths `print` to stdout instead of the mod log**: `lib/engine_patch.lua:1316, 1583, 1594,
  1614, 1627`, `lib/signature_fx.lua:573`. Wild-double / herd wrap failures never reach the mod's log
  file (`EnginePatch.install(hooks, log)` at `:333` gets a logger the closures do not keep). Fix: keep
  `log` in a module-local at install; `log:warn(...)` with a `print` fallback.
- **M23. `scripts/build-mod.py:44` `DIST = ROOT / "dist"` is unused** (`--out-dir` carries the path; all
  six argparse flags are used). Fix: delete the line.

### Test coverage (beyond H12)

- **M24. Untested end branches**: `lib/eco_hunt.lua` exhausted hunter flees / `escapeFrac` /
  `escapeChance` / `maxTurns` break-off (`tests/eco_hunt_unit_test.lua` only covers catch -> ko);
  `lib/overworld_battle.lua` `_mode_retreat` / `_mode_emerge` (1 hit each); `lib/spawn_manager.lua`
  `diverSurface` (0 hits: `e.skyStay` / `e.noFight` / `e.caught`, `fightTargets` exclusion);
  `lib/sky_flyers.lua` `landFromSky` / `planPounce` / `diverSurface` callbacks (0 hits);
  `lib/follower_adapter.lua` `_tickEmerge` (`npc.hidden` set / undone only when `hidByUs`, alpha ramp off
  a warp tile), `_tickDuck` wiring, `_tickBob`, `_tickRipple`, BallDrop hand-off (0 hits; the pure parts
  are tested in `eave_duck_` / `ball_drop_`). Fix: add tests -- eco_hunt: prey `hp < escapeFrac*max` +
  rng forcing escape -> sk released, both `e.eco == nil`, no despawn; `maxTurns` reached -> same.
  follower_adapter: fresh npc on `isWarpCell` -> `npc.hidden == true`; step off -> `renderer.alpha`
  rises to 1 and `npc.hidden == false`; npc already hidden by the engine -> never un-hidden.
  spawn_manager: `diverSurface(b)` places a water spawn with `caught`, `skyStay`, `noFight`;
  `fightTargets` excludes it.
- **M25. Lib modules with no `tests/<module>_unit_test.lua`**: data tables `HGSS_scale`, `PMD_scale`,
  `eco_species`, `pmd_rip_fingerprints`, `signature_species`, `fly_seats` (fine); code: `recall_math`
  (covered indirectly by pmd_renderer / ball_drop / flight_path tests) and `i18n` (covered by
  `tests/i18n_coverage_unit_test.lua` under another name). Optional: a 20-line `recall_math_unit_test.lua`.

---

## Verified clean (coverage, so nothing here needs re-auditing)

- Hot loops: `SpawnManager:tick` / `collectActors` / `reflections` / `_reactContext` / `refill`
  (pooled actors, react list, ctx closures, `_lead`); `Behavior.tick/tryStep/advanceMove`;
  `WildReactions.scan/tick`; `Eco.*`, `EcoLand`, `EcoSleep`, `EcoBurrow`, `EcoGlow`, `EcoProfile.of`,
  `EcoHunt.scan` (gated every 45 ticks); riders / pods / `spotOk`; `SkyFlyers` / `FlightPath` /
  `SkyDraw` (canvas pool, push/pop with unwind); `SpawnFx` rings / wakes pooled, `ringPixels` bounded;
  `GrassCover`, `HotSprings`, `WildEmote.zzz`, `Reflection`, `HdField.library/active`, `SignatureFx`
  (pools, shader / lineWidth / colour restored incl. `failed()`), both renderers' `draw` (`pathOf`
  cached, quads per path, `drawImage` budget alloc-free), `EnginePatch.playerCell/playerSurfState/partyMons`
  refill one table, `PopupText` bakes once, `FollowerAdapter:tick` caches.
- Battle / follower: contact lock lifecycle (every `_noteContact` has a release; `Follower.update` runs
  even while `Field.locked`; `battle.ended` / `done` fire on whiteout); wild-double wraps all check
  `wd == w` and `B._st == st`; interaction state machine aborts + `maxTicks` 900; swap / ball locks;
  emerge `hidByUs`; cutscene flag (`script.ended` fires on abort too; self-heals on `fieldBusy` false);
  homeRun; Battler `abandon` / `reset` / `fightTargets` exclusions / `owWild` HP carry (hp > 0) /
  `expSplit` / `expFrozen`; LevelReady / HolderReady; Forager; Companion / PartyRoles / Limiter;
  `clearAll` drops hunts, travellers, every entity kind; Sky / Water / Scenes exits release canvases;
  FlyMount reset; input hooks pass through while not `gameFree()` / `uiBusy()`.
- Jobs: no held file handles (engine `fsReadRange` closes on every path); short / EOF reads refused;
  sandbox globals (`bit`, `unpack`, `os.*`, `collectgarbage`, `coroutine`) present; CRC math exact;
  part-note ordering; skipped-list / identity handling on a replaced import; resume paths (closed
  mid-job, import removed / replaced, style flips, Re-Extract during a build = "busy", ON at boot);
  HUD / notice lifecycles; one official decode per frame; `forgetImages` after re-plan (art-metric
  caches not cleared but official sheets are fingerprint-identical); SpriteAtlas preload / LRU /
  `only()`; `Config.spriteStyle` fallback + `withoutPmdStyle`; `OptionsPage.visible` mirrors
  `visible_if`; Spawn Amount raise / lower; Safe Mode write retried once per ON; `enabled` off releases
  the HOLD lock on the next tick; manifest `pmd_eos` verify "mod" + `max_size` + `background`.
- Companion mods: Modern Spawns 0.21.1 (apiVersion 3) `drawFor` / `legendaryFor` / `chainSpeciesFor` /
  `chainBonus` / `chainRecord` / `profileOf` shapes match and are pcall-guarded; national_dex_gen3
  1.24.0 (apiVersion 3) `idOfSlot` / `listForms` rows match; gen3-hd-sprites 0.18.4 `tag` spec fields,
  `untag`, `isActive`, `enabled("field")`, `sceneEnabled`, `features.quadPivots` present; every HdField
  accessor degrades to 1 / false / plain draw without the library; spawn filter contract as documented;
  `encounter.species` priority correct vs Modern Spawns' -100.
- Localization: 171 / 171 keys in ja / pt / es / de, directive types, charset (frlg_font charmap; no
  kanji; `FONT_FALLBACK` needs only ã / õ), 14-char widths (kana 1.75), `I18n.upper`, no hard-coded
  English reaching `notify` / `showMessage` / `setMessage` / `say` outside `tr(`.
- Dead code: no `flyersMode` / `highBirdsOn` / `"followers"` style / old `follower` key / `isGb` /
  `gbBoot` / `tail_flame` / `HOP_SPECIES` / `engine_gb` / `lib/compat` in runtime code (two comments
  only); `_mode_*` dispatched by name; every `mod.exports.*` consumed or a documented driver seam.
- Tests: standalone suite 84 / 84 pass; `i18n_keys` 171 keys, lists send 10 / recall 10. Engine tests
  (`engine_patch_probe_test`, `modkit_boot_test`) not run in this audit.
