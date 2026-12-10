# Third-party notices

This mod's own code is MIT-licensed (see `LICENSE`). The art below is not.

## Code adapted from Wilds of Kanto Revival

`lib/json_decode.lua`, `lib/HGSS_scale.lua` (the per-species overworld size table; `lib/PMD_scale.lua` is its PMDCollab twin),
`tools/generate_sprite_atlases.py` and `tools/validate_sprite_atlases.py` are copied or
adapted from
**Wilds of Kanto Revival** (`poooooby/wilds-of-kanto-gen-3`), which is
released under the MIT License:

> Copyright (c) 2026 YoDrehDenSwagAuf
>
> Modifications Copyright (c) 2026 poooooby
>
> Permission is hereby granted, free of charge, to any person obtaining a copy
> of this software and associated documentation files (the "Software"), to deal
> in the Software without restriction, including without limitation the rights
> to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
> copies of the Software, and to permit persons to whom the Software is
> furnished to do so, subject to the following conditions: The above copyright
> notice and this permission notice shall be included in all copies or
> substantial portions of the Software. THE SOFTWARE IS PROVIDED "AS IS",
> WITHOUT WARRANTY OF ANY KIND (the full MIT terms are in `LICENSE`).

## Inspiration

- **TTiN** and **Untamed Tohjo**: the idea of weighting a Forager's finds by its friendship (a fonder
  Pokemon finds better and rarer items) comes from their foraging. No code or assets were copied; the
  Forager here (`lib/forager.lua`, `lib/forage_items.lua`) is this mod's own implementation.
- **TTiN** and **Untamed Tohjo**: the shiny chain -- beat or catch one species in a row and it turns up
  more, is more likely to be shiny and has better stats -- comes from their work, used with permission.
  No code or assets were copied; the chain here is our own implementation (Modern Spawns'
  `src/chain.lua`, and `lib/shiny.lua` here).

## Overworld sprites

The HGSS / PokeMMO art under `assets/enhanced_overworld/` and
`assets/wilds_generated/` is a read-only copy of **Wilds of Kanto**'s
HGSS / PokeMMO Sprite Style sources (`tools/copy_wilds_assets.py`, run against
a sibling `poooooby/wilds-of-kanto-gen-3` checkout). Originally sourced from
https://www.pokecommunity.com/threads/generation-9-resource-pack-v21-1.527398/
This mod does not modify that art and does not share a runtime dependency with 
Wilds of Kanto Revival -- the two repos may diverge over time. 

- **HGSS / PokeMMO** (raw sources in `assets/enhanced_overworld/followsprites/`
  and `water_sprites/`, baked here into `assets/wilds_generated/true_size18/`):
  a large multi-author gap-filling set credited to numerous
  individual artists in Wilds of Kanto Revival's own
  `THIRD_PARTY_NOTICES.md` (MissingLukey, Kymoyonian, Getsuei-H, and many
  others listed there), plus the Pokemon Tower ghost sprite by
  Nuclear-Blizzard. Full credits list [here](https://docs.google.com/spreadsheets/d/1T-KC-4XDOeFKq0Z6tfN6Sz4JIlpaK7B8A0lbmBg9fNY/edit?usp=sharing).

See Wilds of Kanto Revival's `THIRD_PARTY_NOTICES.md` and `README.md` for
the complete, authoritative credit list for this art.

- **Zygarde 100% (Complete Forme)** -- its HGSS / PokeMMO land and swimming sheets
  (`718-complete-*`) are baked from the overworld follower sprite and its normal / shiny
  palettes in [pokeemerald-expansion](https://github.com/rh-hideout/pokeemerald-expansion)
  (`graphics/pokemon/zygarde/complete/`): the follower sprites added by **Liamjd14**
  ([#5336](https://github.com/rh-hideout/pokeemerald-expansion/pull/5336)) and redrawn
  asymmetrical by **kittenchilly**
  ([#9792](https://github.com/rh-hideout/pokeemerald-expansion/pull/9792)), with thanks to the
  rh-hideout contributors. `tools/generate_true_size_18frame.py` here lays it out as an 18-frame
  sheet, enlarges it (nearest neighbour) to Zygarde 50%'s size and draws the swimming sheet's foam
  line.

- **WoobleDex's Generation X starters (#1026-1034)** -- drawn by `tools/gen10_art.py` from a
  reference folder (not in this repo):
  - Browt, Pombon and Gecqua's overworld sheets by **TOBALCR**
    (<https://www.deviantart.com/tobalcr>), halved to this mod's cell size.
  - Brumpeak, Bushawk, Bonshin, Baronguard, Tailash and Shengong: direction stills generated
    with Sprite Fusion (<https://www.spritefusion.com>) from the battle sprites
    [WoobleSpritePack](https://github.com/poooooby/g9-battle-sprites-gen3) uses, shrunk and
    outlined here. Designs from fan art by **sbg1990** (<https://www.deviantart.com/sbg1990>;
    the Browt and Gecqua lines) and **Nooklaus** (<https://www.deviantart.com/nooklaus>; the
    Pombon line); Browt's and Pombon's battle sprites by **BluebirdDxD**
    (<https://www.deviantart.com/bluebirddxd>).
  - Browt, Pombon and Gecqua's PMD-style portraits by **Emmuffin**
    (<https://bsky.app/profile/emmuffin.bsky.social>).
  - Shinies recoloured as WoobleSpritePack's are, after Torchic's, Charmander's and Quaxly's.

## PMDCollab sprites

The **PMDCollab** Sprite Style uses the Portraits and a selection of the sprite animations of
[PMDCollab/SpriteCollab](https://github.com/PMDCollab/SpriteCollab)
(https://sprites.pmdcollab.org/), repacked by `tools/generate_pmd_sprites.py`
into `assets/pmd/` (cropped, padded, cardinal directions only -- no pixels
altered). That art is not committed to this repo and is not covered by this
mod's own licence: all custom graphics not originating from official PMD
games are licensed under
[Attribution-NonCommercial 4.0 International](http://creativecommons.org/licenses/by-nc/4.0/).
The per-species artist credits are generated into
`assets/pmd/CREDITS.txt`, which ships with any build that includes the
PMDCollab sheets. **A build containing them is therefore non-commercial only.**

**Official-game graphics are never shipped.** SpriteCollab also carries art
ripped from the official Mystery Dungeon games ((c) Spike Chunsoft / Nintendo /
The Pokemon Company; credited to CHUNSOFT in its `credits.txt`). The release
leaves every such sheet and portrait face out (`tools/pmd_release.py`; the
build refuses a ZIP containing one) and carries only a small recipe per sheet
(which sprite, animation group and frames of the ROM, how it is cropped) plus a
normal-to-shiny colour map. The mod rebuilds that art on the player's machine
from the player's own **Pokemon Mystery Dungeon: Explorers of Sky** ROM (USA or Europe),
imported through the Mod Manager (`optional_imports` in `manifest.json`), into
its private cache (`jobs/pmd_rip.lua`, `lib/pmd_rip.lua`). Without the import
those species use their HGSS / PokeMMO art and those portrait faces are not
shown.

### Sprites added manually (not yet in the public SpriteCollab repo)

These sprites were added by hand from the PMDCollab Discord before they reached
the public SpriteCollab repository, so their artists are not credited publicly
there yet. They are covered by the same CC BY-NC 4.0 terms as the rest of the
PMDCollab art. Artist handles are as given in each sprite folder's
`credits.txt`. (The generated `assets/pmd/CREDITS.txt` lists the same artists.)

| # | Pokemon | Artist(s) |
|---|---|---|
| 514 | Simisear | butchcats |
| 520 | Tranquill | Pokejavi, POWERCRISTAL |
| 522 | Blitzle | Pokejavi, POWERCRISTAL |
| 558 | Crustle | JaiFain, POWERCRISTAL |
| 564 | Tirtouga | Pokejavi, Soulja |
| 592 | Frillish (male) | Pokejavi, POWERCRISTAL |
| 616 | Shelmet | Pokejavi |
| 626 | Bouffalant | Pokejavi, POWERCRISTAL |
| 741 | Oricorio | baronessfaron |
| 837 | Rolycoly | baroness faron |
| 838 | Carkol | baroness faron |
| 931 | Squawkabilly | Pokejavi, pi |
| 943 | Mabosstiff | Gust, DavKriz |
| 956 | Espathra | rhys |
| 962 | Bombirdier | JaiFain |
| 973 | Flamigo | pi |
| 1008 | Miraidon | Delta L |
| 1014 | Okidogi | JaiFain |

### Portraits added or updated manually

These portraits were added or updated by hand from the PMDCollab Discord before
the change (and its updated credits) reached the public SpriteCollab repository.
They are covered by the same CC BY-NC 4.0 terms. Artist names are the display
names from SpriteCollab's `credit_names.txt` for the Discord accounts listed in
each portrait folder's `credits.txt`. (`assets/pmd/CREDITS.txt` lists the
portrait artists for every species.)

| # | Pokemon | Artist(s) |
|---|---|---|
| 45 | Vileplume | Emmuffin |
| 68 | Machamp | Soulja |
| 107 | Hitmonchan | RibbonDove, G〜 |
| 124 | Jynx | baronessfaron |
| 295 | Exploud | Tainted#3886 |
| 365 | Walrein | Top_Kec |
| 681 | Aegislash | Emmuffin, radpeepo |

## Engine

Built against [Gen1Recomp](https://github.com/bryanthaboi/gen1recomp),
which this mod does not redistribute.
