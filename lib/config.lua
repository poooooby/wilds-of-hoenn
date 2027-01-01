-- Tunables and option helpers for wilds_of_hoenn.
local V = ...

local Config = {}

Config.DEFAULTS = {
  language = "en",
  enabled = true,
  sprite_style = "pmd",
  pmd_reextract = false,
  classic_enc = true,
  wild_silhouettes = "off",
  species_sizes = true,
  spawn_amount = "normal",
  flyers = true,
  smooth_follow = true,
  show_follower = true,
  follow_lead = true,
  portraits = true,
  wild_reacts = true,
  safe_towns = true,
  water_life = true,
  phenomena = true,
  local_scenes = true,
  type_aura = false,
  fly_mount = false,
  role_pad = "off",
  role_key = "off",
}

Config.STATE = {
  AVAILABLE = "available",
  ENCOUNTER_STARTING = "encounter_starting",
  DESPAWNED = "despawned",
  -- on its way out (SpawnManager:despawn with animate): still drawn, sinking back
  -- into the grass / fading, but no longer met, counted or fought
  LEAVING = "leaving",
}

-- How wild Pokemon arrive and leave (lib/spawn_fx.lua): rising out of the grass with a
-- rustle, surfacing with a ripple on water, a fade anywhere else; the same reversed when
-- one leaves. Ticks at 60 per second.
Config.SPAWN_FX = { appearTicks = 26, leaveTicks = 22 }

-- Water spawns as live swimmers (lib/behavior.lua swim, lib/spawn_manager.lua):
--   runs   every one swims (none just float): a heading held for runMin..runMax tiles at
--          stepFrames a tile (16 = walking pace), a pause of pauseMin..pauseMax ticks between
--          runs; a blocked heading tries the other directions (turning back last)
--   bob    a gentle rise and fall at the surface, bobAmp px, one cycle every bobTicks -- every
--          one at the surface, whatever it is doing; the partner too while it stands in water
--   wake   a small ring left on each tile it swims off (r0 -> r1 px, life ticks)
--   dive   every diveMin..diveMax ticks (when more than clearRadius tiles from the player)
--          it sinks (sinkTicks), stays under underMin..underMax ticks, and surfaces in
--          rings 1..hop tiles away (the arrival effect); nobody can touch it while under
Config.SWIM = {
  stepFrames = 22, runMin = 2, runMax = 5, pauseMin = 180, pauseMax = 360,
  bobAmp = 1, bobTicks = 96,
  bobEase = 20, -- the partner's bob fades in / out over this many ticks (standing / moving)
  wake = { life = 28, r0 = 3, r1 = 10 },
  dive = { min = 600, max = 2700, sinkTicks = 22, underMin = 60, underMax = 180, hop = 3, clearRadius = 2 },
}

-- A wild Ghost-type on land (lib/spawn_manager.lua _ghostLife) now and then fades out where
-- it stands, stays unseen a while (passing through: nobody meets it, nothing fights it) and
-- fades in again on a free cell of its own ground within `hop` tiles -- the way a swimmer
-- dives. Every `min..max` ticks, not with the player within `clearRadius` tiles; `fadeTicks`
-- to fade out, `underMin..underMax` unseen. Not a group (its members ride with it).
Config.GHOST_FADE = { min = 600, max = 2400, fadeTicks = 30, underMin = 90, underMax = 240, hop = 3,
                      clearRadius = 2 }

-- Density, per terrain (land and water each): MIN_VISIBLE plus one more Pokemon for
-- every TILES_PER_ADDITIONAL eligible tiles, at most MAX_VISIBLE. These are the
-- Normal values of the Spawn Amount option; SPAWN_AMOUNT holds Low and High.
Config.MIN_VISIBLE = 1
Config.MAX_VISIBLE = 8
Config.TILES_PER_ADDITIONAL = 20
Config.SPAWN_AMOUNT = {
  low = { min = 1, max = 4, tilesPer = 40 },     -- about half
  normal = { min = Config.MIN_VISIBLE, max = Config.MAX_VISIBLE, tilesPer = Config.TILES_PER_ADDITIONAL },
  high = { min = 2, max = 12, tilesPer = 13 },   -- about one and a half times
}

-- Where a wild Pokemon that left is replaced (lib/vacancies.lua): in the same patch -- the
-- tiles of its terrain that touch, at most `radius` from where it stood -- `delay` ticks later
-- (60 per second), at least `minDist` tiles from the player. Ticks in steps of `retry`: a patch
-- with no such tile for `patience` takes one `closeDist` away, and after `giveUp` the new one
-- may come anywhere on the map.
Config.RESPAWN = { delay = { 300, 600 }, radius = 12, minDist = 4, closeDist = 2,
                   retry = 30, patience = 300, giveUp = 2400 }

-- The partner's ability while it stands with you (lib/partner_flavour.lua), in ticks.
Config.PARTNER_FLAVOUR = {
  -- Dancer: the first dance `after` standing still, then every `every`; `ticks` long (the
  -- PMD Dance sheet loops; without one it turns about every `turnTicks`, hopping `hopPx`)
  dance = { after = 480, every = { 1200, 2400 }, ticks = 150, turnTicks = 18, hopPx = 3 },
  -- Truant / Comatose: nods off `after` standing still, up the moment you move on
  nap = { after = 1200 },
  -- an ability in its weather: Idle at `idleSpeed`; `hops` hops of `hopTicks` / `hopPx`,
  -- the first `first` standing still, then every `every`
  weather = { idleSpeed = 1.4, first = 120, every = { 360, 600 }, hops = 2, hopTicks = 12, hopPx = 4 },
  -- Natural Cure / Healer: every `steps` steps it has a status condition, `chance` % to shake it off
  cure = { steps = 128, chance = 30 },
}

-- The LEAD Pokemon's ability: this many more (or fewer) wild Pokemon per terrain than the
-- Spawn Amount says (never below 1) -- the cart's encounter-rate abilities, made visible.
Config.SPAWN_AMOUNT_ABILITY = { ILLUMINATE = 1, ARENA_TRAP = 1, STENCH = -1, WHITE_SMOKE = -1 }

-- Sweet Scent used in the field while Show Wild Mons is on: instead of the engine's
-- instant wild battle, `min`..`max` wild Pokemon are called to free spawn cells
-- `minDist`..`maxDist` tiles from the player (the greater of the x / y distances). They
-- stay put, with rising hearts, for `lureTicks` (60 per second), then wander as usual;
-- a battle with one starts with the foe's evasion at `evasion` stages (-1 = 75%, like the
-- in-battle move). They come on top of the Spawn Amount target.
Config.SWEET_SCENT = { min = 2, max = 3, minDist = 1, maxDist = 4, lureTicks = 3600, evasion = -1 }

-- Flying Pokemon in the sky (lib/sky_flyers.lua, lib/flight_path.lua, lib/sky_draw.lua),
-- 60 Hz ticks / px. The camera looks straight down, so a bird higher up is CLOSER to it:
-- bigger (`scale`), sliding faster across the ground (`parallax`, about the view's
-- centre) and out of focus (`blur`, px of the drawn sprite), hazed toward the sky and
-- see-through. `h` 0 = low (landing, perched), 0.5 = mid, 1 = high; between, interpolated.
-- px of air between a Pokemon's head (as drawn now: renderer:headLiftNow) and a mark over it
-- ("!", "?", anger, hearts, z's, the partner's labels and moods)
Config.MARK_GAP = 1

Config.FLYERS = {
  layers = {
    { h = 0,   scale = 1.0, parallax = 1.0,  blur = 0,   alpha = 1.0,  haze = 0 },
    { h = 0.5, scale = 1.4, parallax = 1.25, blur = 1.0, alpha = 0.95, haze = 0.12 },
    { h = 1,   scale = 2.0, parallax = 1.6,  blur = 2.5, alpha = 0.85, haze = 0.25 },
  },
  sharpBelow = 0.15, sharpAbove = 0.25, -- low birds draw sharp (gen3-hd-sprites sized); crossfade between
  haze = { 0.86, 0.93, 1.0 },           -- the sky colour far birds fade toward
  flapTicks = 6,                        -- HGSS wing beat (walkA / walkB)
  -- the occasional bird overhead: one at a time, every 30-70 s, crossing the TOP of the screen
  -- (its feet within the top `band` of the view) on a gentle arc of `arc` px, never straight
  -- (the high one bobs up and down as it goes, `bob` px either way, a beat every `bobTicks`).
  -- It starts in the band, then moves in perspective as the view scrolls (not held there).
  passer = { every = { 1800, 4200 }, max = 1, maxHigh = 1, ticks = { 300, 480 }, highTicks = { 240, 360 },
             band = 0.22, arc = { 6, 16 }, bob = { 2, 4 }, bobTicks = { 40, 56 },
             -- a high one comes down into the field `landChance` % of the time, a real wild
             -- Pokemon of that species at one of its table levels, once `landAt` of its way
             -- across (and on screen), flying down for `landTicks` onto a free cell in view
             -- (else up to `landMargin` tiles past its edges) at least `landClear` tiles from the player
             landChance = 50, landAt = 0.4, landTicks = { 70, 100 }, landMargin = 3, landClear = 2 },
  -- a swoop (landing, perching, diving, leaving) starts / ends off screen, mid or high up
  -- (startH, in hundredths), from any side, curving so its path never comes within
  -- `clearRadius` tiles of the player; a wild Pokemon that close arrives / leaves the usual way
  swoop = { startH = { 55, 100 }, clearRadius = 3, arc = { 10, 28 } },
  perch = { every = { 600, 1500 }, max = 2, stay = { 600, 2400 }, fidget = { 180, 480 },
            flyTicks = { 80, 110 }, scatter = 2, scatterRunning = 3, cryChance = 0.2,
            -- an AGGRESSIVE one (lib/eco_profile.lua temper) the player comes near may swoop
            -- down at them instead (Pokecology on; WildReactions.decide by strength, one roll)
            -- -- a real wild Pokemon beside them, over `pounceTicks` + 4 a tile -- and attack
            pounceTicks = 24 },
  -- a sea bird diving for fish; `stayChance` % come up and stay on the water `stayTicks`
  -- with the fish they caught: real wild Pokemon then (surf onto it: both at once)
  dive = { every = { 900, 2400 }, under = { 120, 300 }, flyTicks = { 70, 90 }, sinkTicks = 14,
           stayChance = 30, stayTicks = 180,
           -- ...fighting to keep its catch: a burst of jerks every `every` ticks, `burst` long,
           -- flipping side every `flip` ticks, `jerk` px across, a `hop` px up, `tilt` radians;
           -- in between a slow `sway` (radians, over `swayTicks`); its anger mark pops up again
           -- every `markEvery` ticks
           fight = { every = { 34, 52 }, burst = 14, flip = 2, jerk = 2, hop = 1.5, tilt = 0.3,
                     sway = 0.06, swayTicks = 9, markEvery = 50 } },
  -- a wild Flying-type Pokemon arriving / leaving by air instead of rising out of the grass
  land = { flyTicks = { 80, 100 }, perchChance = 0.4, perchRange = 4, sit = { 180, 480 }, hopTicks = 22,
           groundStay = { 2700, 7200 } },
  hopHeight = 3, hopTicks = 12,         -- a perched bird's little hop
  perchLift = { canopy = 6, sign = 10 },
  stormSlowdown = 2,                    -- rain / sandstorm: everything comes this many times less often
  -- which Flying types are birds (lib/sky_flyers.lua SkyFlyers.flies): none taller than
  -- maxBirdHeightDm in the Pokedex (decimetres: Gyarados 65, Rayquaza 70), and none of
  -- `notBirds` (national dex): the flightless Doduo, Dodrio, Delibird, and those the flyer
  -- audit ruled out (no art that reads as flying; tools/generate_pmd_sprites.py FLY_SOURCE
  -- holds what the others fly with), and Tropius (357: a big long-necked walker, not a bird
  -- overhead -- it walks the Fortree treetops instead)
  notBirds = {
    [6] = true, [36] = true, [84] = true, [85] = true, [163] = true, [178] = true, [225] = true,
    [587] = true, [629] = true, [641] = true, [642] = true, [645] = true, [732] = true,
    [733] = true, [905] = true, [993] = true, [357] = true,
  },
  maxBirdHeightDm = 30,
  -- the real birds (national dex): only these dive into the sea (a Water / sea Flying type
  -- that is no bird -- Mantine, Gyarados, a Flying bug -- never does)
  realBirds = {
    [16] = true, [17] = true, [18] = true, [21] = true, [22] = true, [83] = true, [144] = true,
    [145] = true, [146] = true, [164] = true, [177] = true, [198] = true, [227] = true, [250] = true,
    [276] = true, [277] = true, [278] = true, [279] = true, [333] = true, [334] = true, [396] = true,
    [397] = true, [398] = true, [430] = true, [441] = true, [519] = true, [520] = true, [521] = true,
    [566] = true, [567] = true, [580] = true, [581] = true, [627] = true, [628] = true, [630] = true,
    [661] = true, [662] = true, [663] = true, [731] = true, [741] = true, [821] = true, [822] = true,
    [823] = true, [845] = true, [865] = true, [931] = true, [940] = true, [941] = true, [962] = true,
    [973] = true,
  },
  maxAmbientWidth = 56,                 -- px: bigger art stays out of the ambient sky (it would cover the view)
}

-- Wild Pokemon reacting to a player who runs or bikes close by (the Wild Reacts option,
-- lib/wild_reactions.lua). 60 Hz ticks; distances in steps (tiles across + tiles up / down,
-- so a diagonal counts as the steps it takes). Strength is level x base-stat total against the lead Pokemon's: under
-- `weakRatio` it is startled ("!") and flees (a bird takes off), over `strongRatio` it gets
-- angry and chases; an even match in between is not bothered.
-- Wild Ecology (lib/eco.lua, lib/eco_profile.lua): what wild Pokemon do on their own, by
-- how their kind lives. Part of the Wild Reacts option. Ticks.
Config.ECO = {
  chooseEvery = 60,   -- each Pokemon is asked whether to start something this often
  -- the water (lib/eco_water.lua), by the profile's `water`
  water = {
    clearRadius = 2,                                  -- nothing starts this close to the player
    -- a fish leaps out in an arc (Water Life's look), landing a tile on or back where it went in
    leap = { every = { 360, 900 }, ticks = { 34, 44 }, height = 18, pmdHeight = 8 },
    -- a whale lies at the surface, blows a spout or two, then sounds (dives)
    whale = { every = { 600, 1500 }, stay = { 150, 300 }, sprays = { 1, 2 }, sprayTicks = 48, rearTicks = 40 },
    -- a school gathering into one big dark shape under the water (profile `schoolForm`: Wishiwashi)
    school = { every = { 1500, 3000 }, sinkTicks = 22, under = { 300, 480 }, fadeTicks = 40, alpha = 0.4,
               ring = { 18, 6 }, lapTicks = 360, cryRadius = 8, hgssScale = 3 },
    diveEvery = { 300, 900 },                         -- a diver goes under this often (Config.SWIM.dive otherwise)
    -- a drifter (Tentacool, Staryu ...) floats: slow steps, long rests, a deeper bob
    drift = { stepFrames = 40, runMin = 1, runMax = 2, pauseMin = 300, pauseMax = 600, bobAmp = 2, bobTicks = 150 },
  },
  -- special spawns: `chance` % of a pack / school species' spawns come as a group (lib/
  -- eco_profile.lua social), every member on the leader's tile at these px offsets round
  -- it (at most #slots besides the leader), easing after it `catchUp` px a tick
  group = { chance = 25, slots = { { -7, -3 }, { 7, -2 }, { -3, 5 } }, catchUp = 1.6,
            -- companions of another species (profile `escort`): a rider sits `rideAt` of its leader's
            -- height up its back, `rideReach` of the way to its head; one clinging on keeps up at
            -- `escortCling` px a tick
            rideAt = 0.62, rideReach = 0.45, escortCling = 3,
            -- the group moving, and `moveSettle` ticks after its leader stops (the others still
            -- catching up): every member faces the leader's way and plays no pose of its own
            moveSettle = 40,
            swarmWobble = 3, swarmWobbleTicks = 40,          -- a swarm's riders buzz round their places
            -- the slots / jitter / mill / pod ring are for art `base` px wide; bigger art spreads
            -- them out (width / base, at most `max`), so four Tauros do not sit in one heap; a
            -- member's spot is pulled in toward its leader when it would be off its own terrain
            -- (a pod by the shore, a herd by a tree)
            spread = { base = 20, max = 2.5 },
            -- a pod at rest (Finizen, Wailmer, Mantine, Lapras, Seel): the others swim round
            -- their leader on a ring (px half-axes, x the spread), one lap every `lapTicks`
            -- (a whale's x `whaleLap`), and leaping kinds take turns jumping out of it
            pod = { ring = { 14, 5 }, lapTicks = 300, whaleLap = 1.6, settle = 30, -- (still ticks first)
                    leapEvery = { 240, 600 }, leapTicks = { 30, 38 }, leapGap = 20,
                    height = 14, pmdHeight = 8 },
            -- a huddle a player runs / bikes past within `radius` tiles scatters: each member
            -- scurries `dist` px (x the spread) away at `dartSpeed`, `angle` rad off straight
            -- away, watches from there, and drifts back after `regroup` ticks
            huddle = { radius = 2, dist = { 14, 24 }, dartSpeed = 3, angle = 0.7, regroup = { 300, 600 } },
            -- a SKITTISH group startled by the player (its leader flees, lib/wild_reactions.lua
            -- begin): the others scurry off on their own, each after its own `lag` ticks,
            -- `steps` tiles away from the player at `frames` a step, and disappear (into the
            -- grass, a fade); only the leader stays -- and a shiny member, should one exist.
            -- Not an escort (another species), not a flock (it takes off after its leader).
            startled = { steps = { 2, 4 }, frames = 6, lag = { 0, 10 } },
            -- ...and when the leader is gone (battled, caught, knocked out, left), the same,
            -- each after its own lag (a herd battle's watchers: as the field comes back) --
            -- vanishing into the grass, or out of it and fading
            leaderGone = { steps = { 2, 4 }, frames = 6, lag = { 6, 36 } },
            -- each member its own: no two move or pose in step (SpawnManager._riderVary)
            vary = {
              catchUp = { 1.1, 2.1 },     -- px a tick it follows at (the leader walks 16 px in 16)
              idleSpeed = { 0.8, 1.25 },  -- x PMD_WILD_IDLE_SPEED
              jitter = 2,                 -- px off its slot, its own spot in the cluster
              mill = { every = { 240, 720 }, px = 4 },     -- a land member shifts about its place
              look = { every = { 120, 420 } },             -- standing, it looks another way
              -- % of members joining the leader's pose (the rest look about), after a lag,
              -- at their own speed
              join = { pack = 65, herd = 75, huddle = 90 },
              joinLag = { 0, 36 },
              poseSpeed = { 0.8, 1.2 },
              -- now and then, while the leader stands, a member does its own thing
              aside = { every = { 600, 1500 }, ticks = { 60, 140 },
                        anims = { pack = { "eat", "hop", "sit" }, herd = { "eat", "sit" },
                                  huddle = { "nap", "sit" } } },
            } },
  -- on land (lib/eco_land.lua), by the group's `social` (a lone Pokemon: soloGraze)
  land = {
    clearRadius = 2,                                        -- nothing starts this close to the player
    trot = { every = { 240, 600 }, steps = { 2, 4 }, frames = 12 },   -- a pack's burst at a trot
    howl = { every = { 1800, 3600 }, ticks = 60, cryRadius = 8 },     -- a pack rears up (RearUp), crying when near
    graze = { every = { 300, 700 }, ticks = { 180, 420 } },          -- a herd stops to eat (Eat)
    drift = { every = { 200, 500 }, steps = { 1, 2 }, frames = 24 },  -- ... and drifts on slowly
    buzz = { every = { 90, 240 }, steps = { 1, 3 }, frames = 10 },   -- a swarm darts about
    nap = { every = { 900, 2400 }, ticks = { 600, 1500 }, wakeRadius = 1, wakeTicks = 40 }, -- a huddle naps (EventSleep, Wake)
    soloGraze = { every = { 1200, 2400 } },                 -- a lone grazer with Eat art stops to eat
    -- sits down a while, its back to the camera (Sit), getting up when the player comes close
    sit = { every = { 1800, 3600 }, ticks = { 240, 480 }, rouseRadius = 1 },
    -- a bird flying over: those with LookUp art look up at it (each once per bird)
    lookUp = { chance = 60, ticks = { 50, 110 } },
  },
  -- a Pokemon passing for something else (lib/eco_land.lua "mimic": Sudowoodo, Bonsly): found out
  -- by a player within `radius` tiles (`runRadius` running / biking), it bolts `bolt` steps
  mimic = { radius = 2, runRadius = 3, bolt = { 3, 5 } },
  -- lights at night (lib/eco_glow.lua, profile `glow`): radius px of the core, a breath every `pulseTicks`;
  -- a firefly's trail drops a point every `trailEvery` ticks while it moves (up to `trailMax`), each fading
  -- over `trailTicks`; under the water the light is `underAlpha` as strong and `underGrow` as wide
  glow = { radius = 1.5, pulseTicks = 90, trailEvery = 3, trailMax = 12, trailTicks = 40, underAlpha = 0.6,
           underGrow = 1.6 },
  -- predators and prey (lib/eco_hunt.lua): one hunt at a time per map
  hunt = {
    scanEvery = 45,             -- ticks between looks for a hunter with prey near it
    chance = 10,                -- % a found hunter / prey pair starts a hunt (a rivalry: rivalChance)
    rivalChance = 80,
    radius = 4,                 -- prey within this many tiles of the hunter
    minPlayerDist = 3,          -- never right beside the player ...
    maxPlayerDist = 9,          -- ... but where they can see it
    sizeRatio = 1.3,            -- a hunter is this much stronger (level x base stats) than its prey
    leash = 7,                  -- tiles a hunter chases before it gives up
    preyFlee = { 3, 5 },        -- steps a fleeing prey runs
    cooldown = { 1800, 3600 },  -- ticks between hunts
    missCooldown = 0,
    faceTicks = 20,             -- caught: they square up ...
    attackSpeed = 1.6,
    maxTurns = 8,               -- ... fight at most this many turns (then the prey gets away)
    escapeFrac = 0.35,          -- a prey hurt below this share of its HP ...
    escapeChance = 40,          -- ... breaks away this % of its turns
    winPause = 30, sinkTicks = 40,  -- a fainted prey's cry, then it sinks away
  },
  -- asleep by day or by night (lib/eco_sleep.lua), by the profile's `activity`. Night is
  -- hours night[1]..night[2] of the game's clock (Ruby / Sapphire / Emerald) or the
  -- computer's (FireRed / LeafGreen keep none), read every `hourEvery` ticks. `chance` % of
  -- them sleep: a day Pokemon at night, a night one by day, any other at night. A walker
  -- right beside it (`wake` tiles; running / biking farther) wakes it: a territorial or
  -- aggressive one angry, a skittish one running; it stays up `awake` ticks.
  sleep = { night = { 20, 6 }, hourEvery = 600,
            chance = { dayAtNight = 70, nightByDay = 50, anyAtNight = 20 },
            wake = { walk = 1, run = 3, bike = 4 }, wakeTicks = 40, awake = { 1800, 3600 },
            zzzEvery = 44 },
  -- a burrower (Diglett, Sandshrew, Trapinch ...: lib/eco_burrow.lua) sinks into the ground
  -- in a puff of dust and pops up `hop` tiles away; startled, it ducks under instead of running
  burrow = { every = { 600, 1500 }, sinkTicks = 22, under = { 90, 240 }, hop = { 2, 4 },
             fleeHop = { 3, 5 }, clearRadius = 2, dustEvery = 4 },
  -- a sea bird resting on the water (lib/eco_air.lua) flies up and plunges for a fish a few
  -- tiles off, coming up where it went in; `h` = how high it climbs (lib/flight_path.lua)
  fish = { every = { 900, 2100 }, range = { 2, 4 }, climb = { 34, 46 }, h = 0.14, circle = { 20, 34 },
           plunge = { 14, 20 }, sinkTicks = 12, under = { 40, 90 }, clearRadius = 3,
           -- a bird with a profile `catch` (Cramorant: Arrokuda) comes up with that Pokemon in its
           -- beak, holds it `hold` ticks (drawn `scale` of its size, wriggling), then gulps it down
           catch = { hold = { 150, 240 }, gulpTicks = 18, scale = 0.55, beak = 0.78 } },
  -- a flock lands and takes off together, each bird a few ticks after the one before
  flock = { lag = { 3, 18 } },
}

Config.REACT = {
  radius = 2, bikeRadius = 4,     -- how close the running / biking player has to come
  aggroRadius = 1, bikeAggroRadius = 2, -- ...for a stronger one to get angry: right beside it
  weakRatio = 0.7, strongRatio = 1.3,
  -- how likely it reacts at all, by how far past its threshold the ratio is: `minChance` %
  -- just past it (close to the lead's strength), rising evenly to `maxChance` % at
  -- `weakSure` (fleeing) / `strongSure` (chasing). One roll as the player comes in range;
  -- a miss rests `missCooldown` ticks
  minChance = 10, maxChance = 50, weakSure = 0.4, strongSure = 2.0, missCooldown = 300,
  alertTicks = 24,                -- "!" before fleeing / taking off
  turnTicks = 22,                 -- a stronger one's pause before it turns to the player
  angerTicks = 36,                -- then the anger mark, then the chase
  emoteTicks = 50,                -- how long an emote stays up
  hopTicks = 12, hopPx = 3,       -- a startled little hop
  -- running pace; at the end of its run, `vanishChance` % of them disappear -- in grass
  -- shrinking into it with a rustle, in a cave fading out (lib/spawn_manager.lua fleeVanish)
  flee = { steps = { 1, 3 }, frames = 8, vanishChance = 30 },
  -- the leader a startled skittish group leaves behind (Config.ECO.group.startled), and any
  -- member that stays with it: after the "!" it dashes about its own patch in a fright for
  -- `ticks`, within `range` tiles of where it was startled, at `frames` a step, mostly keeping its heading (`keepHeading` %), never toward the
  -- player while it has another way, stopping short now and then (`pauseChance` % after a
  -- step, `pause` ticks), the "!" popping up again every `alertEvery` ticks; then it settles
  panic = { ticks = { 180, 300 }, range = 3, frames = 7, keepHeading = 60, pauseChance = 25, pause = { 4, 16 },
            alertEvery = { 70, 110 } },
  chase = { frames = 7,           -- a touch faster than a running player (8)
            leash = { 2, 4 },     -- tiles it follows before giving up: rolled every chase
            -- PMDCollab: it charges with its Attack animation while it chases and on until
            -- its battle opens; no battle within `chargeTicks` of catching up -> it calms down
            chargeTicks = 90,
            secondsPerTile = 1.2, -- the matching time limit (leash x this)
            noPathTicks = 60, returnSteps = { 2, 4 },
            -- a land chaser follows the player off its own grass onto any open ground
            -- (never water or a doorway); afterwards it walks home onto its terrain,
            -- planning up to `homeSearch` cells, or leaves with the fade if it can't
            anyGround = true, homeSearch = 24 },
  cooldown = 600, chaseCooldown = 900, -- before the same Pokemon reacts again
  -- Wild Ecology tempers (lib/eco_profile.lua `temper`): how far a species notices the player
  -- WALKING / running / biking past (tiles, Manhattan) and the % it reacts at least. "calm"
  -- (and no profile) keeps the rules above: only running or biking, by strength; "placid"
  -- never reacts. Strength still counts: a much stronger lead (`fleeBelow` x its strength)
  -- scares off even an aggressive one.
  temper = {
    skittish = { walk = 2, run = 3, bike = 5, chance = 60 },          -- runs from anyone
    territorial = { walk = 2, run = 3, bike = 4, chance = 35, fleeBelow = 0.7 },
    aggressive = { walk = 3, run = 4, bike = 5, chance = 60, fleeBelow = 0.4 },
    -- a group's members join its leader's "!" / anger mark one by one
    memberLag = { 4, 16 },
  },
  -- the LEAD Pokemon's ability (like the cart's own field abilities; lib/engine_patch.lua
  -- abilityName): `chase` / `flee` x the % a reaction of that kind starts (capped at 100),
  -- `reach` + the tiles a Pokemon notices the player from (min 1; `skittishOnly`: only
  -- skittish ones). Intimidate & co. put them off charging and send the weak running; Stench
  -- & co. and Keen Eye let the player come closer.
  ability = {
    INTIMIDATE = { chase = 0.5, flee = 1.5 },
    PRESSURE = { chase = 0.5, flee = 1.5 },
    UNNERVE = { chase = 0.5, flee = 1.5 },
    STENCH = { reach = -1 },
    WHITE_SMOKE = { reach = -1 },
    QUICK_FEET = { reach = -1 },
    INFILTRATOR = { reach = -1 },
    KEEN_EYE = { reach = -1, skittishOnly = true },
  },
  -- Cute Charm on the lead: a wild Pokemon of the other gender within `radius` tiles of the
  -- moving player rolls `chance` % (a miss rests `missCooldown`) and comes over instead --
  -- walking up (`frames` a step, within `leash` tiles) to stop beside the player, hearts over
  -- its head, gazing at them `adoreTicks`; then it goes home. No battle unless walked into.
  admire = { ability = "CUTE_CHARM", radius = 3, chance = 30, missCooldown = 600, frames = 12,
             leash = 5, adoreTicks = 180, cooldown = 1800 },
}

-- A wild Pokemon whose fight with the Battler is broken off (its job changed: lib/
-- spawn_manager.lua runAway): a parting shot first -- it faces the player, cries and lunges
-- `lungePx` toward them once over `partTicks` (PMD: its Attack animation) -- then runs
-- Config.REACT.flee's steps away and disappears.
Config.RUN_AWAY = { partTicks = 30, lungePx = 6 }

-- Phenomena (the Phenomena option, lib/phenomena.lua): Black / White's shaking grass, dust
-- clouds, rippling water and flying Pokemon's shadows. Every `every` steps a `chance` %
-- roll (Black / White's own numbers are not known; these are ours) puts one on a free
-- reachable cell `minDist`..`radius` tiles from the player (Chebyshev, in view) -- one at a
-- time, never within `cooldown` ticks of the last, only after the first Badge, on routes /
-- caves / sea routes (`mapTypes`). Stepping on it: a rare Pokemon (lib/phenomenon_species.lua,
-- at the map's highest level + `levelBonus`) or an item. Repel does not stop it; a battle
-- first or a new map makes it vanish.
--   weights   -- which kind, by the cells on offer (a shadow off a bridge: `open`)
--   tiers     -- species weights by tier
--   content   -- each kind's odds: `pokemon` % against item `groups` ({share, list,
--                fallback}); an item is found by its name (upper case, letters and digits
--                only; then any aliases) in the game's catalog, cart items + WoobleDex's.
--                A group with nothing found takes its `fallback`, else its share goes to
--                the rest. Dust clouds and shadows are Black / White's 40/50/10 and 20/80;
--                rippling water also turns up Hoenn's sea treasures (30 %).
--   look      -- lib/phenomenon_fx.lua (ticks / px)
local GEMS = {}
for _, t in ipairs({ "NORMAL", "FIRE", "WATER", "ELECTRIC", "GRASS", "ICE", "FIGHTING", "POISON", "GROUND",
                     "FLYING", "PSYCHIC", "BUG", "ROCK", "GHOST", "DRAGON", "DARK", "STEEL", "FAIRY" }) do
  GEMS[#GEMS + 1] = { t .. "GEM", 1 }
end
Config.PHENOMENA = {
  every = 20, chance = 10, cooldown = 600,
  radius = 5, minDist = 2, search = 12,
  mapTypes = { [3] = true, [4] = true, [6] = true }, -- route, underground, ocean route
  weights = { grass = 10, dust = 10, water = 8, bridge = 6, open = 3 },
  tiers = { c = 6, u = 3, r = 1 },
  levelBonus = { 2, 5 }, minLevel = 2, maxLevel = 100,
  content = {
    grass = { pokemon = 100 },
    dust = {
      pokemon = 40,
      groups = {
        -- a Gem (WoobleDex) -- without it, the cart's cave treasures
        { share = 50, list = GEMS,
          fallback = { { "HARDSTONE", 4 }, { "STARDUST", 4 }, { "STARPIECE", 2 }, { "NUGGET", 1 } } },
        -- an evolution stone (Dawn / Dusk / Shiny / Ice / Oval Stone: WoobleDex)
        { share = 10, list = {
          { "FIRESTONE", 1 }, { "WATERSTONE", 1 }, { "THUNDERSTONE", 1 }, { "LEAFSTONE", 1 },
          { "MOONSTONE", 1 }, { "SUNSTONE", 1 }, { "EVERSTONE", 1 }, { "DAWNSTONE", 1 },
          { "DUSKSTONE", 1 }, { "SHINYSTONE", 1 }, { "ICESTONE", 1 }, { "OVALSTONE", 1 } } },
      },
    },
    water = {
      pokemon = 70,
      groups = {
        { share = 30, list = {
          { "HEARTSCALE", 30 }, { "PEARL", 25 }, { "SHOALSALT", 12 }, { "SHOALSHELL", 12 },
          { "BIGPEARL", 8 }, { "STARDUST", 5 }, { "STARPIECE", 4 }, { "REDSHARD", 2 },
          { "BLUESHARD", 2 }, { "YELLOWSHARD", 2 }, { "GREENSHARD", 2 }, { "DEEPSEATOOTH", 1 },
          { "DEEPSEASCALE", 1 } } },
      },
    },
    shadow = {
      pokemon = 20,
      groups = {
        -- a stat Feather (WoobleDex; the Pretty Wing's 10 % is a Feather too) -- without
        -- WoobleDex the shadow is always a Pokemon
        { share = 80, list = {
          { "HEALTHFEATHER", 1, "HEALTHWING" }, { "MUSCLEFEATHER", 1, "MUSCLEWING" },
          { "RESISTFEATHER", 1, "RESISTWING" }, { "GENIUSFEATHER", 1, "GENIUSWING" },
          { "CLEVERFEATHER", 1, "CLEVERWING" }, { "SWIFTFEATHER", 1, "SWIFTWING" } } },
      },
    },
  },
  look = {
    grassRest = 18, grassJitter = 3,            -- the rustle, then still; a 1 px shake every n ticks
    leaves = 4, leafLife = 26, leafFall = 0.08, -- leaves thrown out at each rustle
    dustEvery = 12, dustLife = 40, dustParts = 5, -- a puff every n ticks, each living dustLife
    dustR = { 1.5, 4.5 }, dustAlpha = 0.85,     -- each ball's radius as it grows; opacity
    ringEvery = 26, ringLife = 52, ringR = { 3, 13 }, rippleEvery = 40,
    shadowAlpha = 0.32, shadowTurn = 0.012, flapTicks = 40,
  },
}

-- Life in the water (the Water Life option, lib/water_life.lua): ambient, never met or
-- fought, drawn from the map's own fishing and Surf tables. 60 Hz ticks / px.
--   leapers -- small fish (the Water 2 egg group -- the fish -- under `maxFishHeightDm`,
--              plus `fishExtra`, minus `notFish`, national dex) jump out of the water and
--              back in with a splash;
--   whales  -- `whales` (Wailmer, Wailord) rise to the surface, drift or lie still a while,
--              blow a spray from their blowhole, and sink back under.
Config.WATER_LIFE = {
  maxFishHeightDm = 10,
  fishExtra = { [349] = true },                                -- Feebas (Water 1 / Dragon egg groups)
  -- Horsea, Octillery, Inkay, Malamar, Tatsugiri
  notFish = { [116] = true, [224] = true, [686] = true, [687] = true, [978] = true },
  whales = { [320] = true, [321] = true },                     -- Wailmer, Wailord
  leap = { every = { 420, 1200 }, max = 2, ticks = { 34, 44 }, height = 18, pmdHeight = 8, drift = 12 },
  whale = { every = { 1500, 3300 }, max = 1, riseTicks = 50, stay = { 240, 480 }, drift = { 0, 1 },
            sprays = { 1, 2 }, sprayTicks = 48 },
  minPlayerDist = 2,                                           -- tiles kept clear of the player
  -- Finizen (national dex `species`, drawn by its own art whether or not the game has it), rare,
  -- on a SEA map only (its Surf / fishing tables hold one of `seaMarkers`): a dolphin -- it
  -- surfaces with a puff from its blowhole, porpoises along in `leaps` arcs `leapDist` px
  -- apart (gliding at the surface `glideTicks` between them, puffing now and then), and dives.
  -- Now and then (`podChance` %) a pod of `pod` instead: they surface together, swim round in
  -- a ring (`ring` = x / y radius px; a lap every `lapTicks`) taking turns to leap for
  -- `play` ticks, then go under. `surfaceShow`: how much of a Finizen at the surface shows above the water (its back and fin).
  -- Drawn at its Species Sizes size (HGSS_scale / PMD_scale), never enlarged.
  dolphin = { species = 963, every = { 5400, 10800 }, leaps = { 2, 4 }, leapDist = 26, leapTicks = 30,
              height = 16, pmdHeight = 11, glideTicks = 14, glideDist = 8, riseTicks = 18,
              puffTicks = 16, puffPower = 0.55, puffChance = 50, surfaceShow = 0.45,
              podChance = 12, pod = { 3, 5 }, ring = { 26, 10 }, lapTicks = 170, play = { 480, 720 },
              podLeapEvery = 95, podStagger = 12 },
  -- sea species of every generation (national dex): one in a map's Surf / fishing tables makes it the sea
  seaMarkers = {
    [72] = true, [73] = true, [116] = true, [117] = true, [120] = true, [121] = true, [131] = true, -- Tentacool .. Lapras
    [222] = true, [223] = true, [224] = true, [226] = true, [230] = true,                         -- Corsola .. Kingdra
    [278] = true, [279] = true, [318] = true, [319] = true, [320] = true, [321] = true, [370] = true, -- Wingull .. Luvdisc
    [456] = true, [457] = true, [458] = true,                                                     -- Finneon, Lumineon, Mantyke
    [592] = true, [593] = true, [594] = true,                                                     -- Frillish, Jellicent, Alomomola
    [688] = true, [689] = true, [690] = true, [691] = true, [692] = true, [693] = true,             -- Binacle .. Clawitzer
    [746] = true, [747] = true, [748] = true, [771] = true, [779] = true, [781] = true,             -- Wishiwashi .. Dhelmise
    [845] = true, [846] = true, [847] = true, [871] = true,                                       -- Cramorant .. Pincurchin
    [940] = true, [941] = true, [960] = true, [961] = true, [963] = true, [964] = true,             -- Wattrel .. Palafin
    [976] = true, [977] = true, [978] = true,                                                     -- Veluza, Dondozo, Tatsugiri
  },
  -- under the sea (Dive maps): every fish the game knows, National Dex included (Water 2 egg group, no
  -- legendary -- the Undiscovered group -- nothing over swim.maxHeightDm) swim across as dark
  -- shadows of themselves, wiggling, trailing bubbles; small ones sometimes in a school.
  -- Like the birds, depth is distance from the camera: near the surface (h 1) bigger,
  -- sliding faster, softer and fainter; down by the seabed (h 0) smaller and sharper.
  swim = { every = { 240, 600 }, max = 3, ticks = { 360, 600 }, maxHeightDm = 20,
           schoolChance = 40, school = { 3, 4 }, schoolMaxHeightDm = 6, schoolSpread = 14,
           wave = { amp = 6, cycles = { 3, 5 } }, curve = 30, bubbleEvery = { 18, 36 }, bubbleTicks = 50,
           -- the body's own wiggle while it swims: a quick side to side sway across its way,
           -- `px` either side, a full beat every `ticks`
           wiggle = { px = 2, ticks = 14 },
           layers = {
             { h = 0, scale = 0.85, parallax = 1.0, blur = 0,   alpha = 0.5,  haze = 0 },
             { h = 1, scale = 1.35, parallax = 1.2, blur = 1.5, alpha = 0.32, haze = 0 },
           } },
}

-- Local Scenes (the Local Scenes option, lib/local_scenes.lua): little moments tied to a
-- place, ambient, never met. 60 Hz ticks / px. `every` = the wait before the next scene of
-- each cadence (an "occasional" one about every 30 s, a "rare" one about every 2 min).
Config.LOCAL_SCENES = {
  every = { occasional = { 1500, 2100 }, rare = { 6000, 8400 } },
  minPlayerDist = 2,                     -- tiles kept clear of the player
  -- Lavender Town: a ghost fades in somewhere in view, wanders about a little (through
  -- walls: `moves` drifts of `step` cells, `stepTicks` a cell, a `pause` between), fades out
  ghost = { species = { 92, 92, 93 }, alpha = 0.55, fade = 60, shade = { 0.55, 0.45, 0.75 },
            moves = { 3, 5 }, step = { 1, 2 }, stepTicks = 40, pause = { 20, 80 } },
  -- ...and Gengar behind the player when the girl who asks about ghosts is told "No"
  -- (her No line's text key: FireRed, LeafGreen)
  gengar = { species = 94, chance = 25, behind = 2, alpha = 0.85, fade = 40, linger = 30,
             noText = { ["g3:0817f568"] = true, ["g3:0817f544"] = true } },
  -- Petalburg Woods: a bug lowered on a silk thread from under a tree's crown, hanging a
  -- while, then reeled back up. `drop` px below the crown's bottom edge.
  -- `scale`: drawn smaller than a wild Pokemon, so it hangs clear of the leaves
  hang = { burmy = { species = { 412 }, scale = 0.65, drop = { 6, 12 }, down = 90, stay = { 240, 480 }, up = 120, sway = 2, swayTicks = 150 },
           cocoon = { species = { 266, 268 }, scale = 0.65, drop = { 8, 14 }, down = 60, stay = { 300, 540 }, up = 90, sway = 4, swayTicks = 120 } },
  -- ...Slakoth asleep on a tree top
  sleeper = { species = 287, scale = 0.7, ticks = { 1200, 2400 }, fade = 30, zzzEvery = 40 },
  -- ...Vigoroth leaping onto a tree top from off screen, dancing, leaping off
  dancer = { species = 288, leapTicks = 50, leapHeight = 40, loops = 2, hgssTicks = 240 },
  -- Fortree City: a big Tropius rises out of the trees, walks a little over them, sinks back
  -- only the top `half` (70%) of it above the leaves (cut there), leaves rustling round it as it moves
  -- (PMDCollab: only the Idle frames with its wings all the way down, `wingsDown`, `poseTicks`
  -- each, walking too -- its Walk spreads them, the rest of its Idle raises them)
  -- `southHalf`: facing south (PMDCollab) it is shorter (seen from the front), so more shows
  tropius = { species = 357, scale = 1.5, half = 0.7, southHalf = 0.85, wingsDown = { 1, 4, 7, 10 }, poseTicks = 18, rise = 180, steps = { 2, 4 }, stepTicks = 48, rest = { 60, 150 } },
}

-- Idle wing-flap for floating/flying species: logic ticks each pose of the
-- walkA/stand/walkB/stand cycle is held (~1.3s per full cycle at 60 ticks/s).
Config.IDLE_FLAP_TICKS = 20

-- Follower action scenes (lib/follower_actions.lua), all in 60 Hz ticks / px.
-- Pet: its Idle loop (capped), then one cry. Talk: `cries` cries in a row.
-- Play: a thrown ball, the follower runs to it, spins, runs back.
Config.ACTIONS = {
  maxTicks = 900,           -- hard cap: no scene may hold the field lock longer
  play = {
    ballDist = 3,           -- cells the ball may fly (stops short of obstacles)
    throwTicks = 26,        -- ball flight; the player's arms-up pose lasts through it
    playerPoseTicks = 24,
    runSpeed = 1.6,         -- px per tick, out and back
    spinTicksPerFacing = 6, -- ticks per quarter turn
    spins = 2,              -- full circles
    arcHeight = 18,         -- px, peak of the ball's arc
  },
  pet = { idleSpeed = 1.5, maxIdleTicks = 90, minIdleTicks = 36 },
  talk = { cries = 2, gap = 8, cryTimeout = 90 },
}

-- Swapping the companion (lib/follower_swap.lua): all ticks / px.
Config.SWAP = {
  poseTicks = 26,    -- the player's arm-up pose, a Poke Ball in hand, per phase
  recallDelay = 10,  -- ticks of holding the ball up before a ball drops onto the old one
  sendDelay = 12,    -- ... before a ball drops and the new one pops out
  ballLift = 19,     -- px the ball is held above the player's feet
  ballX = 6,         -- px to the side: the raised hand
  maxTicks = 240,    -- hard cap: the scene may not hold the field lock longer
}

-- The partner going into / coming out of a Poke Ball in a swap scene (lib/ball_drop.lua; a
-- party-menu pick or a new lead -- not the bike, a cutscene, the nurse or a Battler resting,
-- which shrink quickly into the player): all ticks / px.
--   out: the ball falls `fall` ticks from `dropZ`, bounces `bounceH` px for `bounce` ticks,
--        pops (`se`, burst) and the Pokemon grows out over `grow` ticks as the ball fades
--   in:  the ball falls `fallIn` ticks from `dropZIn` to `hitZ` (on the Pokemon), pops, the
--        Pokemon shrinks in over `shrink` ticks as the ball settles, rests `rest`, fades `fade`
Config.BALL = {
  fall = 8, dropZ = 20, bounce = 5, bounceH = 3, grow = 8,
  fallIn = 7, dropZIn = 26, hitZ = 10, shrink = 8, rest = 3, fade = 6,
  burst = 8, -- ticks the white pop ring spreads and fades
  se = "SE_BALL_OPEN", -- the pop: the battle send-out's own sound
}

-- Battler role (lib/overworld_battle.lua): all ticks / px / cells.
Config.OW_BATTLE = {
  radius = 3,           -- a wild Pokemon this close to the PLAYER (cells) may be fought
  maxWalk = 8,          -- longest charge, in cells
  scanEvery = 12,       -- ticks between looks for a target (only while everything is still)
  cooldown = 90,        -- ticks of calm after a fight
  chainPause = 24,      -- after a win: ticks it stays put before going on to the next one in range
  chainSlack = 1,       -- a charge is called off once its target is radius + this from the player
  chaseSpeed = 2.4,     -- px per tick charging in / running back
  walkMul = 2,          -- how much faster its Walk animation plays while charging
  windup = 16,          -- ticks from the start of a turn to the blow landing
  turnTicks = 52,       -- one side's whole turn (1.5x the first pace: each attack reads clearly)
  fxScale = 1.75,       -- size of the move / hit / knockout effects (spread, rings, shapes, sheets)
  -- ...by the level of the Pokemon making them (straight lines between these points);
  -- fxScale above is the size when the level is not known
  fxScaleByLevel = { { 1, 1.15 }, { 15, 1.35 }, { 30, 1.5 }, { 50, 1.75 }, { 75, 2.0 }, { 100, 2.2 } },
  lunge = 7,            -- px the attacker leans toward its target
  flashTicks = 12,      -- red hit flash / hurt animation
  attackSpeed = 1.6,    -- animation rate of attack / hurt
  winPause = 36,        -- ticks the cry plays before the defeated Pokemon sinks
  sinkTicks = 40,       -- ... then it sinks into the ground over this long
  cryPause = 36,        -- the Battler's cry before it shrinks into the player
  recallTicks = 18,     -- shrinking in / growing back out (the PMD recall length)
  restCheck = 30,       -- ticks between "healed yet?" checks while resting
  popupTicks = 110,     -- "+EXP" label time
  expShare = 0.5,       -- fraction of the engine's EXP value a win is worth
  dropChance = 25,
  -- ...or this % for a Battler with one of these abilities
  dropByAbility = { SUPER_LUCK = 50, COMPOUND_EYES = 50, PICKPOCKET = 100, MAGICIAN = 100 },      -- % of knockouts that shake loose the wild Pokemon's held item (if it holds one)
  dropShowAt = 18,      -- ticks after the knockout before the dropped item glints on the ground
  resumeFrac = 0.25,    -- healed past this share of max HP (with PP) it may fight again
}

-- Forager role (lib/forager.lua, lib/forage_items.lua): all ticks / px / cells.
-- It only ever leaves the player's side for a find, and every trip finds something.
-- Frisk (the partner's ability): a glint over each wild Pokemon holding an item, `show`
-- ticks of every `every` (staggered by Pokemon), `gap` px above its head mark line
Config.FRISK = { every = 150, show = 80, gap = 2 }

Config.FORAGE = {
  minSpread = 3,         -- the find is this many cells from the PLAYER ...
  maxSpread = 5,         -- ... to this many
  maxWalk = 12,          -- longest walk to it, in cells (round obstacles; the player keeps walking during the tell)
  -- one find per 1-3 minutes of WALKING (only counted where foraging is allowed). The wait
  -- leans long at low friendship and short at high: goal = min + (max - min) * r ^ e, with
  -- e = skewLow at friendship 0 rising to skewHigh at 255 (mean ~140 s -> ~90 s).
  intervalMin = 3600,
  intervalMax = 10800,
  skewLow = 0.5,
  skewHigh = 3.0,
  retryTicks = 60,       -- no spot / nothing that fits the bag yet: look again this much later
  -- map types it may forage on: 3 = route (outside), 4 = underground (caves). Towns,
  -- cities, buildings, water and secret bases are off limits.
  allowedMapTypes = { [3] = true, [4] = true },
  -- the tell: it stops and perks up (a sparkle shows where it is going), then dashes there;
  -- both get more eager with friendship
  perkMax = 45,          -- ticks of the tell at friendship 0 ...
  perkMin = 30,          -- ... down to this at 255
  forageSpeedMin = 2.2,  -- px per tick dashing out at friendship 0 ...
  forageSpeedMax = 3.0,  -- ... up to this at 255
  runSpeed = 2.8,        -- px per tick running back to the player
  digTicks = 90,         -- digging at the spot
  cryPause = 30,         -- after a common find: the cry, then this pause
  cryGap = 40,           -- a rare find cries twice, this far apart ...
  rarePause = 70,        -- ... and stays put this long (tier 3)
  rarePause4 = 90,       -- ... or this long (tier 4)
  popupTicks = 150,      -- the "Found X!" label (tiers 1-2) ...
  popupTicksRare = 240,  -- ... tier 3
  popupTicksTop = 300,   -- ... tier 4
  -- what it finds (lib/forage_items.lua): first a TIER by friendship, then an item in it.
  -- bands are MonMood.FRIENDSHIP_TIERS (0 Angry, 30 Sad, 70 Normal, 130 Happy, 200 Joyous,
  -- 255 Inspired); a tier below its gate never comes up.
  bands = { 0, 30, 70, 130, 200, 255 },
  tierBase = { 100, 35, 12, 3 },
  tierGate = { 0, 0, 130, 200 },
  tierMult = {             -- per band: { T1, T2, T3, T4 }
    { 1.00, 1.00, 0, 0 },  -- 0-29
    { 0.95, 1.10, 0, 0 },  -- 30-69
    { 0.90, 1.25, 0, 0 },  -- 70-129
    { 0.80, 1.35, 1.0, 0 },-- 130-199
    { 0.70, 1.40, 1.6, 1.0 }, -- 200-254
    { 0.60, 1.40, 2.6, 2.5 }, -- 255
  },
  -- abilities that make a better forager (by the ability's name, lib/engine_patch.lua
  -- abilityName): `interval` x the wait between finds, `rare` x the odds of tiers 2-4
  -- (a tier still needs its friendship gate). Pickup: the cart's own item finder. `favor` +
  -- `favorChance`: that share of its finds are first looked for among those items only
  -- (ForageItems.FAVOR: honey = WoobleDex's Honey, berry = the berry pocket, ball = balls).
  abilityBoost = {
    PICKUP = { interval = 0.6, rare = 1.6 },
    HONEY_GATHER = { favor = "honey", favorChance = 0.35 },
    HARVEST = { favor = "berry", favorChance = 0.5 },
    CUD_CHEW = { favor = "berry", favorChance = 0.5 },
    RIPEN = { favor = "berry", favorChance = 0.5 },
    GLUTTONY = { favor = "berry", favorChance = 0.5 },
    BALL_FETCH = { favor = "ball", favorChance = 0.5 },
  },
  evoTop = 3000,         -- an evolution item this dear (or dearer) is tier 4, else tier 3
  maxTmPrice = 3000,     -- TMs dearer than this are "high level" and never found
  blocklist = {},        -- extra item names to never find
}

-- PMDCollab style (lib/pmd_renderer.lua). A PMD frame stands on the ground like
-- the player: centred on the 16px tile, its feet (the bake's `foot` line: where the
-- art rests most of the time) PMD_FEET_Y px below the tile's top edge -- 15, the
-- player's own feet, 1 px above the tile's bottom edge
-- (PmdRenderer.groundOf: a flyer hovering above its shadow keeps the hover). A non-flyer
-- whose art hovers over its shadow point is grounded on its art first
-- (SpriteSource.groundPmd). PMD_SCALE multiplies the art, and
-- PMD_WALK_SPEED multiplies the Walk animation clock (1 = the durations in
-- AnimData.xml). All three are meant to be tuned by eye in game.
Config.PMD_SCALE = 1
-- The most decoded atlas shards a release build keeps (lib/sprite_atlas.lua, LRU). Each is up
-- to ~2 MB of pixels (500k px shards) and a sheet is cut from one only the first time it is
-- drawn, so kept shards are seldom used again: unlimited, a few routes held 240 MB of them
-- (measured with the old 6 MB shards). 8 = at most ~16 MB.
Config.ATLAS_MAX_SHARDS = 8
-- ...and the most sheets it keeps cut out (an Image each). lib/actor_renderer.lua holds the
-- sheets being drawn itself (its own MAX_IMAGES), so this only stops the atlas keeping every
-- sheet a session ever showed.
Config.ATLAS_MAX_IMAGES = 256
-- The bake records a per-species upscale (HGSS true size / PMD height) in
-- index.json. It made big species look oversized, so it is OFF: every PMD
-- sprite draws at PMD_SCALE x 1. Set true to apply the baked scales again.
Config.PMD_TRUE_SIZE = false
Config.PMD_FEET_Y = 15
-- A swimming PMD sprite (lib/pmd_renderer.lua) stands on its WATERLINE, the bottom of
-- its foam bowl, instead of its feet: this many px below the tile's top edge.
Config.PMD_SWIM_Y = 18
-- The HGSS / PokeMMO swimming sheets are drawn this many px lower than usual, so they
-- sit as low in the water as a PMD swimmer (PMD_SWIM_Y).
Config.SWIM_DROP = 4

-- Water reflections of wild Pokemon and the follower (lib/reflection.lua). The engine
-- recolours an NPC's reflection with a paler, bluer reflection palette; our art has
-- none, so each pixel is blended REFLECTION_MIX of the way toward REFLECTION_TINT.
-- OVERLAP: how far up the feet the mirrored image starts, like the engine's (2 px).
Config.REFLECTION_TINT = { 0.78, 0.86, 1.0 }
Config.REFLECTION_MIX = 0.45
Config.REFLECTION_OVERLAP = 2
Config.PMD_WALK_SPEED = 1
-- The PMDCollab follower's Walk plays this much faster while the player runs: its steps
-- take half the time then, and at the walking pace its legs looked slow for the ground it
-- covers. (HGSS / PokeMMO needs nothing: its frames follow each step, and run poses.)
Config.PMD_FOLLOWER_RUN_ANIM = 2
-- Ticks the Walk animation keeps playing after movement stops, so the one-tick
-- gaps between chained steps do not flick the sprite to the Idle pose and back.
Config.PMD_WALK_LINGER = 8
-- A species SpriteCollab has no Walk for, whose Idle is one still frame (Ting-Lu, Gouging
-- Fire, Raging Bolt, Stunfisk, Aromatisse, Toucannon, Dolliv, Grafaiai, Iron Treads): its
-- walk is faked from that frame (PmdRenderer.fakeStep): each step (`period` Walk-clock ticks,
-- one tile at any pace) it rises `lift` px and comes down, stretched up to `stretch` mid-step
-- and squashed as much on landing (narrower / wider by `widen` of that), facing up or down
-- swaying `sway` px to one side, the next step to the other.
Config.PMD_FAKE_STEP = { period = 16, lift = 2, stretch = 0.05, widen = 0.6, sway = 1 }
-- Fly Mount (lib/fly_mount.lua): the Pokemon carrying you when you Fly, drawn on the
-- engine's own bird path. `fallbackDex` = the species when no party Pokemon knows Fly (a mod
-- allows it without the move); `maxScale` caps the bird's zoom (it grows 3.6x flying off,
-- the rider does not); `seat` = px below the bird's centre that the mount's middle sits, so
-- the rider (8 px above it) is on its back; `flapTicks` = HGSS wing beat.
-- `noFlight` (national dex): Fly users with no flying art anywhere (every PMDCollab animation
-- stands upright, or a flightless bird): Pidgeot flies for them (the user's call). true = every
-- form, "base" = the base form only (Giratina's Origin Forme does fly).
Config.FLY_MOUNT = { fallbackDex = 18, maxScale = 1.6, minScale = 0.05, seat = 4, flapTicks = 6,
  noFlight = { [84] = true, [85] = true, [225] = true, [487] = "base", [493] = true, [623] = true,
               [644] = true, [646] = true, [649] = true } }

-- Signature effects (lib/signature_fx.lua; which species and where: lib/signature_species.lua):
-- the defaults of each particle KIND, under a species emitter's own fields. `every` = ticks
-- per particle (`burst` at once), `life` ticks, `rise` px a tick up (x `speed`, speeding up
-- by `accel`), `drift` px a tick sideways, `out` px a tick away in a random direction,
-- `sway` px, born within `spread` px. Colour runs through `colors` (or one of `palettes`,
-- picked per particle), fading out from `fadeFrom` of its life (in over `fadeIn`), times
-- `alpha`; `flicker` = blinks every that many ticks. `shape`: square (`size` px, shrinking by
-- `shrink`), circle (radius `size`, growing to `grow` x), bolt (a zigzag `length` px), plus
-- (a twinkle). `behind` = drawn under the sprite. Every size grows with the sprite (Species
-- Sizes / WoobleView). `maxParts` per Pokemon.
local FLAME = { { 1, 0.95, 0.45 }, { 1, 0.72, 0.15 }, { 0.95, 0.4, 0.08 }, { 0.75, 0.15, 0.05 } }
Config.SIGNATURE_FX = {
  maxParts = 40,
  kinds = {
    flame = { every = 3, life = { 10, 20 }, rise = { 0.3, 0.5 }, accel = 0.004, drift = 0.06, sway = 0.5,
              swaySpeed = 0.35, spread = 1, fadeFrom = 0.45, size = 1, colors = FLAME },
    spark = { every = 7, burst = 1, life = { 5, 9 }, rise = { 0, 0 }, out = 0.15, spread = 1, fadeFrom = 0.7,
              shape = "bolt", length = 5, size = 1, flicker = 2, flickerAlpha = 0.55,
              colors = { { 1, 1, 0.7 }, { 1, 0.92, 0.1 }, { 1, 0.75, 0.05 } } },
    gas   = { every = 9, life = { 40, 70 }, rise = { 0.06, 0.14 }, drift = 0.08, out = 0.05, sway = 0.6,
              swaySpeed = 0.08, spread = 1, fadeFrom = 0.3, fadeIn = 0.15, shape = "circle", size = 1.2, grow = 2.6,
              alpha = 0.55, colors = { { 0.75, 0.55, 0.9 }, { 0.6, 0.4, 0.8 } } },
    smoke = { every = 7, life = { 45, 75 }, rise = { 0.2, 0.32 }, drift = 0.1, sway = 0.8, swaySpeed = 0.07,
              spread = 1, fadeFrom = 0.35, fadeIn = 0.1, shape = "circle", size = 1.2, grow = 3, alpha = 0.6,
              colors = { { 0.55, 0.55, 0.55 }, { 0.7, 0.7, 0.7 }, { 0.8, 0.8, 0.8 } } },
    cloud = { every = 10, life = { 40, 70 }, rise = { 0.02, 0.06 }, drift = 0.12, out = 0.04, sway = 0.4,
              swaySpeed = 0.06, spread = 1.5, fadeFrom = 0.45, fadeIn = 0.15, shape = "circle", size = 2.1, grow = 1.6,
              alpha = 0.95, colors = { { 1, 1, 1 }, { 0.9, 0.94, 1 } } },
    sparkle = { every = 16, life = { 16, 26 }, rise = { 0.05, 0.15 }, out = 0.12, spread = 1, fadeFrom = 0.7,
                shape = "plus", size = 1.2, colors = { { 1, 1, 1 }, { 1, 1, 0.85 } } },
    glint = { every = 50, life = { 12, 18 }, rise = { 0, 0 }, spread = 0, fadeFrom = 0.8, shape = "plus",
              size = 1.4, colors = { { 1, 1, 1 } } },
    wisp  = { every = 8, life = { 30, 55 }, rise = { 0.12, 0.25 }, drift = 0.05, out = 0.06, sway = 0.7,
              swaySpeed = 0.12, spread = 1, fadeFrom = 0.3, fadeIn = 0.2, shape = "circle", size = 1, grow = 1.6,
              alpha = 0.55, colors = { { 0.1, 0.08, 0.12 }, { 0.2, 0.2, 0.22 } } },
    gleam = { every = 3, life = { 10, 16 }, rise = { 0, 0 }, spread = 0.5, fadeFrom = 0.3, fadeIn = 0.3, shape = "circle",
              size = 1.6, grow = 1.4, alpha = 0.5 },
    mote  = { every = 22, life = { 30, 50 }, rise = { 0.12, 0.22 }, drift = 0.04, sway = 0.5, swaySpeed = 0.1,
              spread = 1, fadeFrom = 0.4, fadeIn = 0.25, size = 1, shrink = 0, alpha = 0.8 },
  },
}
-- The PMDCollab follower: extra px of space kept behind the player on top of
-- the sprite's own overhang (a sprite wider/taller than the 16px tile would
-- otherwise overlap the player), and how many ticks it rests on the Idle
-- loop's first frame after stopping before the loop starts (300 ticks = 5 s
-- of no movement at 60 Hz), and how fast that Idle loop then plays (0.5 =
-- half speed). Wild Pokemon have no delay but play Idle at PMD_WILD_IDLE_SPEED
-- (0.75 = slowed down by 25%).
-- Fastest the follower's offset may slide when the player changes direction,
-- in px per tick (small sprites turn slower than this anyway; a big one takes
-- longer instead of snapping)
Config.PMD_FOLLOWER_TURN_SPEED = 1
-- Follower spacing (both sprite styles), from the art it shows the way it walks (px, as
-- drawn; lib/actor_renderer.lua followerPush). Walking down it trails ABOVE the player and its art
-- rises away from them: `down` px only. Walking up it trails below, drawn in front, its art
-- rising toward them: kept back until its top reaches at most `upOverlap` px above the
-- player's feet (it may cover their legs, never their head). Sideways: its overhang past
-- the tile, plus `side`.
Config.HGSS_FOLLOWER = { down = 0, upOverlap = 10, side = 0 }
-- The same spacing where a 3D pipeline stands each actor up as its own panel (Papermon:
-- lib/hd_field.lua panels): its camera shows a tile of depth short, so one tile behind
-- reads as right on the player's heels -- walking up, the partner stands over them. Kept
-- back along its trail by `depth` x (its height as drawn - one tile), at most `max` px;
-- sideways the flat rule above.
Config.PANEL_FOLLOWER = { depth = 1.5, max = 32 }
-- Pokemon in the air where a pipeline stands each actor up as a panel (Papermon; lib/sky_draw.lua):
-- drawn sharp on the ground point under them, raised `height` px at the top of the sky (h 1),
-- a perch's own lift kept; `room` = px of the box over the raised art
Config.PANEL_SKY = { height = 64, room = 8 }
-- A tall follower in front of a house ducks under its eave (lib/eave_duck.lua): down by up
-- to `nudge` px first, then squashed toward its feet for the rest, never below `minScale`
-- of its height (anything still over is cut by the eave as before); a little wider while
-- squashed (`widen` x the squash), easing in and out by `ease` of the way each tick.
-- While it crouches more than `sweatFrom` it sweats (lib/sweat_drop.lua): one drop for a light
-- crouch, up to `sweatMax` drops, cycling faster, the harder it is squashed.
-- squeezeMin / squeezeShift / squeezeSlack: squeezing sideways only when its art would come
-- out on the far side of a block beside it (a tree along a path; ending under or over one is
-- fine): at most to half its width, slid at most 8 px away from that side (not toward a tree
-- right beside it), and up to 4 px past the block do not count
Config.FOLLOWER_DUCK = { nudge = 4, minScale = 0.5, widen = 0.15, ease = 0.2, sweatFrom = 0.03, sweatMax = 3,
  squeezeMin = 0.5, squeezeShift = 8, squeezeSlack = 4 }
-- A swimmer whose nose and mouth are under the water (lib/underwater_faces.lua) blows small
-- bubbles there (lib/mouth_bubbles.lua), a few, each on its own slow beat:
--   every     one number a bubble: at most one each time this many ticks have passed
--   rest      how often it skips one (0..1)
--   lifeMin / lifeMax   ticks it takes to come up;  pop = ticks it takes to pop
--   below / above   px under the water line it comes up from, and over it where it pops
--   small     how many of them stay small (0..1);  sway = px it wavers on the way
--   front / frontMax   seen from the front: how far to the sides, as a part of its head's
--             half width, and at most so many px
--   gap / spread   seen from the side: px in front of its face, and up to so many more
--   maxScale  largest size, for a big species (gen3-hd-sprites);  alpha = how solid
Config.MOUTH_BUBBLES = {
  every = { 97, 131, 173 }, rest = 0.25, lifeMin = 34, lifeMax = 52, pop = 8,
  below = 2, above = 3, small = 0.5, sway = 1,
  front = 0.35, frontMax = 4, gap = 2, spread = 2,
  maxScale = 2, alpha = 0.95,
}
-- At home in the water though no Water type: they never blub either, and are as happy there
-- (lib/mouth_bubbles.lua). By dex number, or "079-galar" for a form with art of its own; one
-- without is drawn as its base, so that has to be here too.
Config.WATER_LOVERS = {
  [79] = true, ["079-galar"] = true, -- Slowpoke (Galar's is no Water type)
  [298] = true, -- Azurill
  [974] = true, [975] = true, -- Cetoddle, Cetitan
  [980] = true, -- Clodsire
}
Config.PMD_FOLLOWER_IDLE_DELAY = 300
Config.PMD_FOLLOWER_IDLE_SPEED = 0.5
-- Resting on Idle's first frame, the follower is nudged so that frame's feet sit on its
-- ground line (PmdRenderer.restLift); once the loop plays the nudge eases out over this
-- many ticks instead of snapping.
Config.PMD_REST_EASE_TICKS = 12
Config.PMD_WILD_IDLE_SPEED = 0.75

-- Follower interaction (lib/follower_interaction.lua, lib/interaction_limiter.lua).
-- All times are real seconds.
--   cooldown      gap needed since the last SUCCESSFUL use of that action
--   window / maxGains   at most `maxGains` successful interactions per rolling `window`
--   abuseWindow / abuseAttempts   this many selections (refused ones count)
--                 inside the window locks the menu
--   lockBase..lockMax   first lock length, doubled per repeat offence, capped
--   strikeReset   quiet time after which the repeat-offence count starts over
--   gain          friendship points for Play/Talk (Pet uses the engine's own
--                 MASSAGE friendship event, tier-aware, Soothe Bell etc. apply)
Config.INTERACT = {
  cooldown = { pet = 30, play = 45, talk = 15 },
  window = 600, maxGains = 6,
  abuseWindow = 45, abuseAttempts = 6,
  lockBase = 300, lockMax = 3600, strikeReset = 7200,
  gain = { play = 3, pet = 2, talk = 1 },
  petHealChance = 0.25, -- petting a Pokemon with a status condition: chance to cure it
  elementChance = 0.5, -- a Water type in full health, spoken to while it swims: how often it gushes about it
}

-- Reachable-only spawns (lib/reachability.lua): visible wild Pokemon on LAND
-- appear only on cells the player can walk to from where they stand (ledges
-- hop one way; a Cut tree, rock or boulder blocks until the matching move is
-- usable). Surf plays no part: water Pokemon spawn on every lake and sea for
-- atmosphere, and land across the water fills in once the player is there.
-- The area is re-measured only when what it depends on changes (a tree cut, a
-- rock smashed, a boulder pushed, Cut / Rock Smash / Strength becoming usable):
-- checked every REACH_CHECK_TICKS, acted on once unchanged for REACH_SETTLE_TICKS
-- (a boulder puzzle's pushes cost one re-measure, after the player pauses).
-- REACH_REBUILD_TICKS: the plain timer used only if the engine hides its object
-- list (60 ticks = 1 s).
Config.REACHABLE_SPAWNS = true
Config.REACH_CHECK_TICKS = 60
Config.REACH_SETTLE_TICKS = 180
Config.REACH_REBUILD_TICKS = 900

-- PMDCollab follower while the player surfs (PMD has no swim art): it shrinks
-- into the player like a recall, and grows back out once on land. Duration of
-- the shrink/grow in ticks (60 = 1 s), and how far (px) it rises toward the
-- player's body as it goes in.
Config.PMD_RECALL_TICKS = 18
Config.PMD_RECALL_LIFT = 8

-- Portrait box nudge in canvas pixels (lib/portrait_ui.lua), added to its
-- default spot above the left of the dialogue frame.
Config.PORTRAIT_X = 0
Config.PORTRAIT_Y = 0

--- Reads and compiles options.lua fresh (not cached -- this only runs once
--- at boot) and hands the schema table to the Mod Manager. Same pattern as
--- Wilds of Kanto Revival's lib/config.lua: the manifest's
--- "options_schema" field is a hint for external tooling, not something
--- the engine auto-registers for a mod -- the mod must call
--- mod.options:define itself.
-- (Show Wild Mons without Local Scenes, which the DS games do not offer yet)
Config.DS_ENABLED_TEXT = "Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons and Water Life."
function Config.defineOptions(mod)
  local source = mod:read("options.lua")
  if not source then
    error("wilds_of_hoenn: options.lua is missing", 0)
  end
  local loadcode = loadstring or load
  local chunk, err = loadcode(source, "@" .. mod.path .. "/options.lua")
  if not chunk then
    error(("wilds_of_hoenn: options.lua did not compile: %s"):format(tostring(err)), 0)
  end
  local schema = chunk()
  -- The HGSS-only release ships no PMDCollab art: don't offer a style that
  -- would silently draw HGSS anyway.
  -- (nor portraits: they are PMDCollab art too)
  if not Config.hasPmdArt(mod) then Config.withoutPmdStyle(schema) Config.withoutRow(schema, "portraits") end
  -- nothing to re-extract without official-art recipes (an HGSS-only or development bake)
  if not Config.hasRipRecipes(mod) then Config.withoutRow(schema, "pmd_reextract") end
  -- Black / White have their own phenomena
  if V.require("engine_patch").isBw then Config.withoutRow(schema, "phenomena") end
  -- no scenes made for Johto, Kanto's DS maps or Unova yet
  if V.require("engine_patch").isDs then
    Config.withoutRow(schema, "local_scenes")
    for _, row in ipairs(schema) do if row.key == "enabled" then row.description = Config.DS_ENABLED_TEXT end end
  end
  Config.translateSchema(schema)
  mod.options:define(schema)
end

--- An option schema (in place) in the current language (lib/i18n.lua): labels under the
--- "option" context, choice labels under "choice", descriptions by their English. The
--- Language row's choices are each language's own name and stay as they are. Sprite
--- Style's description is two parts (the PMDCollab sentence is cut in an HGSS-only
--- build), each translated on its own.
function Config.translateSchema(schema)
  local I18n = V.require("i18n")
  for _, row in ipairs(schema) do
    if type(row.label) == "string" then row.label = I18n.tc("option", row.label) end
    if type(row.choices) == "table" and row.key ~= "language" then
      for _, choice in ipairs(row.choices) do
        if type(choice[1]) == "string" then choice[1] = I18n.tc("choice", choice[1]) end
      end
    end
    local d = row.description
    if type(d) == "string" then
      local head, tail = d:match("^(.-)%s+(PMDCollab uses.*)$")
      if head then
        row.description = I18n.t(head) .. " " .. I18n.t(tail)
      else
        row.description = I18n.t(d)
      end
    end
  end
  return schema
end

-- Is PMDCollab art installed? (assets/pmd/index.json -- shipped loose even in an
-- atlas build -- exists in the HGSS + PMDCollab release and in a dev checkout
-- with a bake, and not in the HGSS-only release.) Cached per mod.
local pmdArtCache = setmetatable({}, { __mode = "k" })
function Config.hasPmdArt(mod)
  if type(mod) ~= "table" then return false end
  local hit = pmdArtCache[mod]
  if hit ~= nil then return hit end
  -- mod:info, not a read: the index is 1.1 MB (it is decoded once, by SpriteSource)
  local has = V.require("data_file").exists(mod, "assets/pmd/index.json")
  pmdArtCache[mod] = has
  return has
end

--- Does the PMD index carry the official art's recipes (rebuilt from the player's ROM,
--- lib/pmd_rip.lua)? (The index is decoded once and kept: main.lua reads it at boot anyway.)
function Config.hasRipRecipes(mod)
  if not Config.hasPmdArt(mod) then return false end
  local ok, index = pcall(function() return V.require("sprite_source").pmdIndex(mod) end)
  return ok and type(index) == "table" and index.ripVersion ~= nil
end

--- Removes the PMDCollab choice from the Sprite Style row of an option schema
--- (in place) and makes HGSS / PokeMMO its default.
function Config.withoutPmdStyle(schema)
  for _, row in ipairs(schema) do
    if row.key == "sprite_style" and type(row.choices) == "table" then
      local kept = {}
      for _, choice in ipairs(row.choices) do
        if choice[2] ~= "pmd" then kept[#kept + 1] = choice end
      end
      row.choices = kept
      row.default = "pokemmo"
      if type(row.description) == "string" then
        row.description = row.description:gsub("%s*PMDCollab uses.*$", "")
      end
    end
  end
  return schema
end

-- Option values are read many times a tick (Spawn Amount, Sprite Style, Pokecology ...)
-- and the engine's options:get walks the whole schema for any option the player never
-- changed. Once main.lua turns the cache on, each value is kept until an option changes
-- (Config.optionsChanged, from mod.options_changed) or, as a backstop for a change that
-- was never announced, OPT_CACHE_TICKS field ticks pass (Config.tickOptions).
local optCache, optCacheOn, optCacheAge = {}, false, 0
local OPT_CACHE_TICKS = 120
local NIL = {}

local function optRead(mod, key)
  if mod and mod.options and type(mod.options.get) == "function" then
    local v = mod.options:get(key)
    if v ~= nil then return v end
  end
  return Config.DEFAULTS[key]
end

local function optGet(mod, key)
  if not optCacheOn then return optRead(mod, key) end
  local perMod = optCache[mod or NIL]
  if not perMod then
    perMod = {}
    optCache[mod or NIL] = perMod
  end
  local v = perMod[key]
  if v == nil then
    v = optRead(mod, key)
    perMod[key] = v == nil and NIL or v
    return v
  end
  if v == NIL then return nil end
  return v
end

--- Turns the option-value cache on (main.lua; the unit tests read options live).
function Config.cacheOptions(on)
  optCacheOn = on ~= false
  optCache, optCacheAge = {}, 0
end

--- An option changed: read every value afresh.
function Config.optionsChanged()
  optCache, optCacheAge = {}, 0
end

--- Once per field tick (main.lua): forgets the values every OPT_CACHE_TICKS ticks.
function Config.tickOptions()
  optCacheAge = optCacheAge + 1
  if optCacheAge >= OPT_CACHE_TICKS then optCache, optCacheAge = {}, 0 end
end

function Config.get(mod, key)
  return optGet(mod, key)
end

--- The Language option ("en" / "ja" / "pt" / "es" / "de").
function Config.language(mod)
  local I18n = V.require("i18n")
  local v = optGet(mod, "language")
  for _, code in ipairs(I18n.LANGUAGES) do if code == v then return v end end
  return "en"
end

function Config.enabled(mod)
  return optGet(mod, "enabled") == true
end

local VALID_SPRITE_STYLE = { pokemmo = true, pmd = true }

--- PMDCollab when its art is installed, else HGSS / PokeMMO.
function Config.defaultSpriteStyle(mod)
  return Config.hasPmdArt(mod) and "pmd" or "pokemmo"
end

function Config.spriteStyle(mod)
  local v = optGet(mod, "sprite_style")
  if not VALID_SPRITE_STYLE[v] then return Config.defaultSpriteStyle(mod) end
  -- a save made with the PMDCollab release, loaded in the HGSS-only one
  if v == "pmd" and not Config.hasPmdArt(mod) then return "pokemmo" end
  return v
end

--- The Smooth Follow option: the follower is spaced out behind the player either way;
--- on, it glides to its place on a turn, off it snaps there. On unless switched off.
--- Removes the row `key` from an option schema (in place).
function Config.withoutRow(schema, key)
  for i = #schema, 1, -1 do
    if schema[i].key == key then table.remove(schema, i) end
  end
  return schema
end

--- The Portraits option: the partner's portrait above its messages (lib/portrait_ui.lua).
function Config.portraitsEnabled(mod)
  return optGet(mod, "portraits") ~= false
end

--- The Type Aura option: a soft puff of your partner's type now and then (embers, droplets,
--- leaves ...). Off unless switched on.
function Config.typeAura(mod)
  return optGet(mod, "type_aura") == true
end

--- The Fly Mount option: the Pokemon that uses Fly carries you instead of the engine's
--- black bird (lib/fly_mount.lua). Off unless switched on.
function Config.flyMountOn(mod)
  return optGet(mod, "fly_mount") == true
end

--- The Follower option: off keeps the partner in its ball (lib/follower_adapter.lua). Its
--- own key: the old "follower" toggle (removed in 1.2.0) may still be saved as false, and
--- reading it would hide the partner of a player who has had it out ever since.
function Config.followerOn(mod)
  return optGet(mod, "show_follower") ~= false
end

--- Lead Follows: a Pokemon moved to the front of the party becomes the partner (on Follow).
function Config.followLeadOn(mod)
  return optGet(mod, "follow_lead") ~= false
end

--- The controller button / keyboard key that switches the partner between Battle and
--- Follow in the overworld (lib/role_hotkey.lua): "l" / "r" / "off" and "q" / "e" / "r" /
--- "off". Anything else reads as its default.
local VALID_ROLE_PAD = { l = true, r = true, off = true }
local VALID_ROLE_KEY = { q = true, e = true, r = true, off = true }
function Config.rolePad(mod)
  local v = optGet(mod, "role_pad")
  return VALID_ROLE_PAD[v] and v or Config.DEFAULTS.role_pad
end
function Config.roleKey(mod)
  local v = optGet(mod, "role_key")
  return VALID_ROLE_KEY[v] and v or Config.DEFAULTS.role_key
end

function Config.smoothFollow(mod)
  return optGet(mod, "smooth_follow") ~= false
end

--- The Wild Reacts option: wild Pokemon flee from / chase a player running or biking
--- close by. On unless switched off.
--- The Safe Towns option: in towns and cities nothing comes at the player (no bird off its
--- perch, no wild Pokemon charging). On unless switched off.
function Config.safeTowns(mod)
  return optGet(mod, "safe_towns") ~= false
end

function Config.wildReacts(mod)
  return optGet(mod, "wild_reacts") ~= false
end

--- The Water Life option: fish leaping, whales surfacing (lib/water_life.lua). On unless
--- switched off.
function Config.waterLife(mod)
  return optGet(mod, "water_life") ~= false and Config.enabled(mod) -- (Show Wild Mons off: all off)
end

--- The Phenomena option: shaking grass, dust clouds, rippling water and flying shadows
--- (lib/phenomena.lua). On unless switched off.
function Config.phenomenaOn(mod)
  return optGet(mod, "phenomena") ~= false
end

--- The Local Scenes option: little moments tied to a place (lib/local_scenes.lua). On
--- unless switched off.
function Config.localScenes(mod)
  return optGet(mod, "local_scenes") ~= false and Config.enabled(mod) -- (Show Wild Mons off: all off)
end

function Config.classicEncEnabled(mod)
  return optGet(mod, "classic_enc") == true
end

--- The Spawn Amount option's density row ({ min, max, tilesPer }); Normal for
--- anything unknown.
function Config.spawnAmount(mod)
  local v = optGet(mod, "spawn_amount")
  return Config.SPAWN_AMOUNT[v] or Config.SPAWN_AMOUNT.normal, Config.SPAWN_AMOUNT[v] and v or "normal"
end

--- Flying Mons (`flyers`, a toggle). A save from when it was Full / Ambient / Off keeps
--- working: "full" / "ambient" read as on, "off" as off.
function Config.flyersOn(mod)
  local v = optGet(mod, "flyers")
  return v ~= false and v ~= "off" and Config.enabled(mod) -- (Show Wild Mons off: all off)
end

local VALID_SILHOUETTE ={ off = true, undiscovered = true, all = true }
function Config.silhouetteMode(mod)
  local v = optGet(mod, "wild_silhouettes")
  if VALID_SILHOUETTE[v] then return v end
  return Config.DEFAULTS.wild_silhouettes
end

--- There is no Follower option any more: a companion is always out (who, and
--- what it does, is chosen from the party menu -- lib/companion.lua). Kept as a
--- function so the callers that ask stay one-liners.
function Config.followerEnabled(_mod)
  return true
end

return Config
