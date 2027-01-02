# Vivid Worlds (formerly Wilds of Hoenn): developer guide

Everything here is for working on the mod. Players only need the [README](README.md).

## Setup

```sh
# Copy Wilds of Kanto Revival's overworld art (needs a sibling ../overworld-spawn-mod
# checkout). Not committed to this repo (.gitignore): a fresh clone needs this before
# anything draws a sprite.
python3 tools/copy_wilds_assets.py

# Bake the HGSS / PokeMMO 18-frame sheets from those raw grids. Forms come from
# tools/form_art_map.py: raw grids, the Gen 9 follower pack, and (EMERALD_FORM_ART) a
# sibling ../../pokeemerald-expansion checkout -- e.g. Zygarde Complete.
python3 tools/generate_true_size_18frame.py --report   # inspect detected column roles first
python3 tools/generate_true_size_18frame.py

# Optional: bake the PMDCollab sheets, portraits and swim bands (needs ../../SpriteCollab).
# Also bakes the optional "fly" sheets birds in the sky fly with: a real Hover-Anim.png, or the
# animation the flyer audit picked per species (FLY_SOURCE: FlapAround's wing beat, Attack,
# Special0, Hop; "Walk" = none, the runtime falls back to Walk), and the optional "hop" sheets
# the leaping fish play (HOP_SPECIES only: lib/water_life.lua), and the Local Scenes' "sleep" /
# "dance" / "rotate" sheets (SCENE_SPECIES only: Slakoth, Vigoroth, Silcoon / Cascoon,
# lib/local_scenes.lua; a one-row sheet like Sleep is repeated for every facing). An animation with no shiny
# upstream is recoloured: from the species' own shiny Walk when the two Walk sheets line up,
# else from its HGSS normal/shiny colours (shift in Lab, keeping the PMD shading).
# OFFICIAL ART: SpriteCollab also holds art ripped from the Mystery Dungeon games (a CHUNSOFT
# line in its credits.txt; tools/pmd_official.py). The release must never ship it, so the bake
# takes those animations / portrait faces from an Explorers of Sky (USA) ROM instead
# (--rom or $EOS_ROM; tools/eos_rom.py reads it, tools/pmd_rip_map.json says where each one is,
# regenerate with tools/pmd_rip.py) and writes a small recipe per sheet (`rip` in index.json /
# portraits.json) plus a normal -> shiny colour map. The atlas and the ZIP leave every official
# sheet out and blank official portrait columns (tools/pmd_release.py); in game the mod rebuilds
# them from the player's own imported ROM (manifest optional_imports "pmd_eos", the background
# job jobs/pmd_rip.lua -> mod_cache, lib/pmd_rip.lua serves them). --no-rom = SpriteCollab only
# (dev use: the result cannot be released).
# COMMUNITY EDITS: an official name whose LATEST credit line is a community artist was edited
# after the rip. When the edit redrew at least pmd_official.EDIT_MIN (10 %) of the ROM's visible
# pixels (or the ROM has no such face) it is community art and ships, shiny included
# (pmd_official.community_edits / community_redraw); a smaller touch-up (Mareep's and Grovyle's
# few pixels) still comes from the ROM.
# SHINY TOUCH-UPS: an official shiny = the ROM sheet through the colour maps plus
# assets/pmd/shinyfix.bin (tools/pmd_shiny_fix.py): per sheet the pixels whose PMDCollab shiny
# colour no one-to-one map can say (hand touch-ups), colours only, painted over the drawn art
# as lib/pmd_rip.lua decodes it (its foam band too). Shipped; check_pmd_rip.py applies it.
# ANY REGION: the import is `"verify": "mod"` (no whole-file MD5; USA C2SE and Europe C2SP read
# the same bytes). A --rom bake also writes lib/pmd_rip_fingerprints.lua (CRC-32 + size of every
# MONSTER pack entry and kaomado portrait record a recipe reads, from the USA ROM); the job checks
# each piece against it and skips one that differs (kept hidden: mod_cache .../pmdrip/skipped).
# build-mod.py refuses a ZIP whose fingerprints are not for the current ripVersion.
# Before reading, the job sorts the file (Rip.inspect): a DS header (logo CRC 0xCF56 + header
# CRC-16) with game code C2S? = usable; no DS header and >= 7.6 bits/byte = "encrypted"; else
# "invalid" (another game, GBA / 3DS, an archive; also an EoS header where every piece differs).
# A bad file is remembered by its identity (size + a hash of three samples: mod-verified imports
# report no MD5 / date) in .../pmdrip/bad, and lib/pmd_notice.lua shows that reason's text once
# per file. (An encrypted SECURE AREA is fine: nothing at 0x4000-0x7FFF is read.)
# THE REBUILD: the job reads the import through Rip.blockReader (256 KiB blocks, 24 kept; every
# engine import read opens the file again, ~4,700 opens before, ~320 now). The species are split
# into parts of PmdRip.CHUNK (40), at most 2 jobs at a time; each finished part is noted in
# mod_cache .../pmdrip/part/<i> (version, identity, part signature, counts, skipped), so a rebuild
# cut short carries on at the next boot. A part that errors is retried (TRIES 2), then the
# rebuild stops as "failed": lib/pmd_notice.lua says so once a session, and PmdRip.start() runs
# again when Sprite Style goes back to PMDCollab or the import changes (PmdRip.watch).
python3 tools/pmd_rip_fingerprints.py --rom "<Explorers of Sky (USA).nds>"   # just the fingerprints
python3 tools/generate_pmd_sprites.py --rom "<Explorers of Sky (USA).nds>"
python3 tools/validate_pmd_sprites.py
# Proves the in-game rebuild (jobs/pmd_rip.lua under LuaJIT) equals the bake, byte for byte.
# Any region's ROM; the job's fingerprint check runs too (--no-fp to skip it).
python3 tools/check_pmd_rip.py --rom "<Explorers of Sky.nds>"

# Link this repo into the ../../gen1recomp checkout's mods/ (a real NTFS junction on Windows)
./scripts/bootstrap.sh
```

## Tests

```sh
# Standalone unit tests (plain Lua, no engine needed)
for f in tests/*_unit_test.lua; do lua "$f" || echo "FAIL: $f"; done

# Engine tests (luajit, from inside the gen1recomp checkout; ROM-free unless noted)
cd ../../gen1recomp
luajit mods/wilds_of_hoenn/tests/engine_patch_probe_test.lua
luajit mods/wilds_of_hoenn/tests/engine_hg_probe_test.lua     # HeartGold / SoulSilver engine points
luajit mods/wilds_of_hoenn/tests/engine_bw_probe_test.lua     # Black / White engine points
luajit mods/wilds_of_hoenn/tests/modkit_boot_test.lua
luajit mods/wilds_of_hoenn/tests/classic_encounters_test.lua
luajit mods/wilds_of_hoenn/tests/forage_ndex_catalog_test.lua  # with national_dex_gen3 linked
luajit mods/wilds_of_hoenn/tests/shiny_chain_test.lua          # FireRed imported, national_dex_gen3 + modern_spawns linked
cd -
```

The in-game checklist is [docs/MANUAL_TEST.md](docs/MANUAL_TEST.md).

## Release

```sh
python3 tools/validate_option_labels.py     # option labels <= 14 chars
python3 tools/validate_release_version.py   # manifest / main.lua version agreement

# .modkitignore lists every repo-only file by exact path (modkit has no wildcards).
# Regenerate it after adding, renaming or deleting a test / tool / script / doc;
# the release build refuses to run while it is stale.
python3 tools/check_modkitignore.py --write

# Build the release ZIP. Releases ship only -hgss-pmd (HGSS / PokeMMO + PMDCollab): --variant pmd.
# With no --variant both are built (-hgss = HGSS / PokeMMO art only, no longer released).
# Sprites are packed into atlas shards first (--no-atlas for per-file sheets;
# --variant hgss|pmd for one build; --no-pmd / --rebake-pmd for the PMD bake; the bake runs
# only with --eos-rom / $EOS_ROM, else the existing assets/pmd bake (with its recipes) is used).
# Shards hold colour NUMBERS (greyscale): a normal + shiny pair is stored once, its
# real colours in <family>_pal.png, and lib/sprite_atlas.lua rebuilds the exact sheet
# on first use (~1 ms). About a third of the full-colour size; the validator proves
# every sheet byte-identical. `generate_sprite_atlases.py --rgba` = the old shards.
python3 scripts/build-mod.py            # -> dist/ (every build goes there)
python3 tools/validate_sprite_atlases.py
```

Keep [README.md](README.md) describing the mod as it is now (players read it); what
changed goes in [CHANGELOG.md](CHANGELOG.md).

## Translations

The mod's own text is translated by `lib/i18n.lua`, keyed by the ENGLISH source (like the
engine's `src/core/Strings.lua`): call sites keep readable English (`tr("Found %s!", name)`,
`trc("menu", "Back")` for a context), and `lib/lang/<code>.lua` maps each English text to its
translation (`ja`, `pt`, `es`, `de`). Option labels, choices and descriptions are translated
when the option list is defined (`Config.translateSchema`), again whenever the Language option
changes. Call-outs are per-language lists (`"list:send"`, `"list:recall"`).

- `lua tests/i18n_keys.lua` prints every key the code uses (collected from options.lua, the
  dialogue tables, the menus and every `tr` / `trc` call).
- `lua tests/i18n_coverage_unit_test.lua` checks each language has every key and no stale ones,
  fills `%s` / `%d` / `{name}` like the English, keeps dialogue to two lines, fits option labels
  (14 letters; kana count about 1.75) and the party menu box, and uses only characters the Gen 3
  font has; `engine_patch_probe_test.lua` re-checks the characters against the real font.
- Changing an English text orphans its translations: the coverage test then names the missing
  key in each language.
- The font has kana but no kanji (Japanese is written in kana, phrases split by spaces, full-width
  `！？。` and `‥`), the Spanish / German letters, and no `ã` / `õ` (drawn as a / o, `I18n.FONT_FALLBACK`).

## For other mods: spawn filters

A mod that changes which species a wild encounter turns out to be (version exclusives in both
games, a "catch them all in one game" mod) should hand Vivid Worlds a spawn filter, so the
visible Pokemon is the one you fight:

```lua
local woh = mod.find("wilds_of_hoenn")
if woh and woh.exports.addSpawnFilter then
  woh.exports.addSpawnFilter("my_mod", function(enc, info)
    -- enc: { species, level, personality, ... }; info: { mapId, terrain, lured }
    return enc -- species changed as you like, or nil to leave it
  end)
end
```

Battles started by touching a visible Pokemon pass `wildsOfHoenn = true` and
`speciesLocked = true` to `BattleBridge.startWild`: their species is already decided, so a
mod that swaps species at battle time should leave them alone. Roamers never go through
filters; a failing filter is skipped and logged once. `removeSpawnFilter(id)` takes one out.
Contract: `lib/spawn_filters.lua` (contributed by the Project Highlander author).

## For other mods: a Pokemon's overworld frames

For a mod that draws field events itself (Fly, a scene). Both may be missing in an older release: ask for them by
presence.

- `exports.eventSheet(dex, role)` -> `bytes, cellWidth, cellHeight, columns, family`, or nil with no art: RGBA pixels of a
  sheet of National Dex number 1 to 386. `family` "pmd": four rows, one a direction; "hgss": eighteen frames, one over
  another. `role` "flight": on the wing (a flyer with no flying sheet, like Charizard, on its walk); anything else:
  standing. It makes a copy of the pixels, so keep what it gave. `lib/event_sheet.lua`, test
  `tests/event_sheet_unit_test.lua`.
- `exports.flyMount:departureRenderer(mon)` -> a new renderer for the party Pokemon `mon` (its form, shiny or not, the
  sprite style chosen), or nil. It's the caller's own: the Fly Mount's stays as it is.

## How it works

Gen1Recomp's Gen 3 engine (`src/core/game3/`) has no mod seam yet for a visible overworld
actor: `mod.world:spawnNpc` returns "not supported", `ow.entities` is a read-only snapshot,
the field renderer has no draw hook and collision has no mod hook
([RFC 0014](https://github.com/bryanthaboi/gen1recomp/blob/main/docs/rfcs/0014-mod-driven-actors-and-adopted-link-sessions.md)
proposes one). This mod ships ahead of that with the `engine_internals` permission.
`lib/engine_patch.lua` is the *only* file that touches engine internals, and documents why
each touch is needed. The core three:

- `FieldEffects.collectActors` draws our wild Pokémon with the player, NPCs and the follower.
- `Objects.blocks` makes a wild Pokémon solid to NPCs, trainer sight and other wild Pokémon,
  while letting the player step onto one (the battle starts once they stand on its tile).
- `Follower.update` carries our per-tick update on the engine's own follower tick.

The party menu's companion rows, the follower's A-button menu, portraits and reflections add
a few more (`PartyMenu.update` / `handleInput`, `FieldMoves.fromMenu`, `Field.interact`,
`Message.draw`, `FieldEffects.drawBehind`). Every touch point is probed (`EnginePatch.probe()`)
before it is patched, and `tests/engine_patch_probe_test.lua` runs the same probe against a
real engine checkout: if a Gen1Recomp update moves one, the mod switches itself off and logs
what changed instead of crashing. Wild encounters come from the engine's own rules
(`Encounters.rules().rollSweetScent`); nothing about wild generation is reimplemented.

Start reading at the header of `lib/engine_patch.lua`, then each module's header in `lib/`.
Tests mirror `lib/` one to one in `tests/`.

This mod is a sister project to [Wilds of Kanto Revival](https://github.com/poooooby/wilds-of-kanto-gen-3),
built from scratch for Gen 3's engine. It shares no runtime code or save data with it, only a
read-only copy of its overworld art.
