-- Mod Manager option schema for wilds_of_hoenn.
-- Labels are limited to 14 characters (tools/validate_option_labels.py).
--
-- Wandering is Idle or Roam; Pokecology (wild_reacts) adds fleeing / chasing when the player runs or
-- bikes close by (lib/wild_reactions.lua). Local Scenes are place-specific ambient moments
-- (lib/local_scenes.lua). Not offered: Sprite Fade, Control Mode /
-- Trainer Trail, Water Mons presentation modes, a Hidden behaviour.
--
-- Grouped (the Mod Manager has no headings, so the order is the grouping): language, wild
-- Pokemon, the world around, your partner, sprites. README's options table follows this order.

return {
  {
    key = "language",
    label = "Language",
    type = "choice",
    default = "en",
    -- each language's own name (lib/i18n.lua NAMES); never translated
    choices = {
      { "ENGLISH", "en" },
      { "にほんご", "ja" },
      { "PORTUGUÊS", "pt" },
      { "ESPAÑOL", "es" },
      { "DEUTSCH", "de" },
    },
    description = "The language of Vivid Worlds' own text: these options, your partner's words, its menus and the labels over it. The game's own text is not changed. Japanese is written in kana, like the original Japanese games.",
  },
  -- Wild Pokemon (Show Wild Mons is the master switch of the rows with visible_if)
  {
    key = "enabled",
    label = "Show Wild Mons",
    type = "toggle",
    default = true,
    description = "Spawn visible wild Pokemon in eligible grass/water encounter areas. Off also stops Flying Mons, Water Life and Local Scenes.",
  },
  {
    key = "spawn_amount",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Spawn Amount",
    type = "choice",
    default = "normal",
    choices = {
      { "LOW", "low" },
      { "NORMAL", "normal" },
      { "HIGH", "high" },
    },
    description = "How many wild Pokemon are out at once, for grass and water each, growing with the size of the area. Low: about half (up to 4). Normal: up to 8. High: about one and a half times (up to 12).",
  },
  {
    key = "wild_reacts",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Pokecology",
    type = "toggle",
    default = true,
    description = "Run or bike close to wild Pokemon and they react: weaker ones than your lead Pokemon are startled and run off (small birds fly away), stronger ones get angry and chase you (catching you starts the battle). Walking past disturbs only the skittish (they run) and the territorial (they charge). They also live like their kind: packs and schools keep together, fish leap out of the water, whales blow spouts, sea birds dive for fish, some sleep by night (or by day) and diggers burrow. Off: they just wander on their own.",
  },
  {
    key = "safe_towns",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Safe Towns",
    type = "toggle",
    default = true,
    description = "In towns and cities nothing comes at you: a bird perched in town never swoops down at you, and wild Pokemon there never charge (skittish ones still run off). Walking into one yourself still starts a battle. Off: a town's aggressive birds may swoop at you and territorial Pokemon may charge, as on routes.",
  },
  {
    key = "wild_silhouettes",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Silhouette",
    type = "choice",
    default = "off",
    choices = {
      { "OFF", "off" },
      { "UNDISCOVERED", "undiscovered" },
      { "ALL", "all" },
    },
    description = "Off keeps normal colours. Undiscovered silhouettes species not yet caught in your Pokedex. All silhouettes every visible wild Pokemon.",
  },
  {
    key = "classic_enc",
    label = "Classic Enc",
    type = "toggle",
    default = true,
    description = "Classic Encounters: the original step-based random encounters in grass and water (Surf). Visible wild Pokemon stay active either way. Fishing and Rock Smash are unaffected.",
  },
  -- The world around
  {
    key = "flyers",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Flying Mons",
    type = "toggle",
    default = true,
    description = "Flying Pokemon in the sky: birds of the area pass overhead, and now and then one high up comes down into the field to be met; in towns they perch on trees, roofs and signposts (an aggressive one may swoop at you), and real sea birds dive for food, sometimes staying up on the water with their catch, both met at once; wild Flying-type Pokemon swoop down to land (and take off again) instead of rising out of the grass. Off: none of it, wild Pokemon all arrive the usual way.",
  },
  {
    key = "water_life",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Water Life",
    type = "toggle",
    default = true,
    description = "Life in the water, just for the scenery: small fish of the area (Magikarp, Goldeen, Luvdisc ...) leap out of the water and splash back in, and Wailmer and Wailord surface for a while, blowing a spray, before sinking back under. Out at sea, Finizen porpoise by now and then (once in a while a whole pod comes up to play). Diving, fish swim by under the sea as dark shadows trailing bubbles. Never battled.",
  },
  {
    key = "local_scenes",
    visible_if = { key = "enabled", equals = true }, -- (Show Wild Mons is their master switch)
    label = "Local Scenes",
    type = "toggle",
    default = true,
    description = "Little moments in a few special places: ghosts drift through Lavender Town, bug Pokemon dangle from the trees of Petalburg Woods where Slakoth naps and Vigoroth dances on the treetops, and a great Tropius rises out of Fortree's trees. Just for the scenery.",
  },
  {
    key = "phenomena",
    label = "Phenomena",
    type = "toggle",
    default = true,
    description = "Now and then as you walk, grass shakes, a dust cloud rises in a cave, water ripples or a flying Pokemon's shadow passes over. Step on it for a rare Pokemon from any generation, or an item: Gems and evolution stones in dust clouds, Feathers in shadows, sea treasures in rippling water. Appears after your first Badge; Repel does not stop it.",
  },
  -- Your partner
  {
    key = "show_follower",
    label = "Follower",
    type = "toggle",
    default = true,
    description = "Your partner Pokemon walks behind you. Off: it stays in its Poke Ball (its Battle and Forage jobs and Pet / Play / Talk wait until it is out again).",
  },
  {
    key = "follow_lead",
    label = "Lead Follows",
    type = "toggle",
    default = true,
    description = "Moving a Pokemon to the front of your party makes it your partner. Off: your partner stays until you pick another one in the party menu.",
  },
  {
    key = "smooth_follow",
    label = "Smooth Follow",
    type = "toggle",
    default = true,
    description = "Your partner is always spaced out behind you by its size. On: it glides round when you turn. Off: it snaps straight to its place behind you, step for step like the original games.",
  },
  {
    key = "role_pad",
    label = "Battler: Pad",
    type = "choice",
    default = "off",
    choices = {
      { "R", "r" },
      { "L", "l" },
      { "OFF", "off" },
    },
    description = "A controller shoulder button that switches your partner between Battle and Follow while you walk around -- you call it out like a trainer in battle ('Go! Mudkip!', 'Come back, Mudkip!'). In FireRed / LeafGreen that button then no longer opens Help in the overworld; the other shoulder still does.",
  },
  {
    key = "role_key",
    label = "Battler: Key",
    type = "choice",
    default = "off",
    choices = {
      { "E (R)", "e" },
      { "Q (L)", "q" },
      { "R", "r" },
      { "OFF", "off" },
    },
    description = "The keyboard key that switches your partner between Battle and Follow while you walk around. E and Q are the game's R and L buttons (in FireRed / LeafGreen that one then no longer opens Help in the overworld); R is a free key.",
  },
  {
    key = "type_aura",
    label = "Type Aura",
    type = "toggle",
    default = false,
    description = "Now and then your partner gives off a little puff of its type: embers from a Fire type, droplets from a Water type, leaves, sparks, snow, wisps ... Off: only while you Pet, Play or Talk with it.",
  },
  {
    key = "fly_mount",
    label = "Fly Mount",
    type = "toggle",
    default = false,
    description = "When you Fly, the Pokemon that knows Fly carries you instead of the plain bird. Off: the original bird.",
  },
  {
    key = "portraits",
    label = "Portraits",
    type = "toggle",
    default = true,
    description = "Your partner's PMDCollab portrait above its messages when you Pet, Play or Talk with it. Off: the messages show without it.",
  },
  -- Sprites
  {
    key = "sprite_style",
    label = "Sprite Style",
    type = "choice",
    default = "pmd",
    choices = {
      { "HGSS", "pokemmo" },
      { "PMD", "pmd" },
    },
    description = "Overworld sprite style for wild Pokemon and your follower. HGSS / PokeMMO draws each species at its own native size (\"True Size\"), anchored at its feet -- a Snorlax is drawn much bigger than a Rattata. PMDCollab uses the PMD Explorers-style sprites with fully animated walking and idle loops (species without PMD art fall back to HGSS / PokeMMO).",
  },
  {
    -- a button in toggle form (the Mod Manager has no button rows): ON starts the rebuild,
    -- and main.lua puts it back to OFF once it is over (lib/pmd_rip.lua PmdRip.reextract)
    key = "pmd_reextract",
    label = "Re-Extract PMD",
    type = "toggle",
    default = false,
    visible_if = { key = "sprite_style", equals = "pmd" },
    description = "Builds the Mystery Dungeon sprites and portraits from your imported Explorers of Sky ROM again, from scratch, with the progress bar in the top right corner. Only needed if some of them look wrong or are missing. It turns itself back OFF when it is done.",
  },
  {
    key = "species_sizes",
    label = "Species Sizes",
    type = "toggle",
    default = true,
    description = "Draw each species at its own size next to you, in either sprite style: small ones knee-high, giants towering over you. Needs the WoobleView mod (with its Field HD option on), or High Res Models in HeartGold and SoulSilver; without it every species is drawn at its sheet's size.",
  },
}
