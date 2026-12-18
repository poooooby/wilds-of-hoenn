-- Who turns up in a phenomenon (lib/phenomena.lua): one list per kind, by NATIONAL dex.
-- Black / White's own phenomenon Pokemon (Audino, Emolga, Drilbur, Excadrill, Alomomola,
-- Basculin, Jellicent, Ducklett, Swanna, Unfezant ...) plus rare or iconic ones of every
-- other generation for the same place. Hand-edited.
--
-- Entry: { dex, tier, lv } -- tier "c" common / "u" uncommon / "r" rare
-- (Config.PHENOMENA.tiers: the weights), `lv` the lowest level it turns up at (evolved
-- ones wait for the level they evolve at; default 1). A species the game does not know is
-- skipped (EnginePatch.speciesForNational): without National Dex Gen 3 (WoobleDex) only the
-- Gen 1-3 entries are left -- that IS the fallback. Shadows also have to fly
-- (SkyFlyers.flies). No legendaries / mythicals (tests/phenomenon_species_unit_test.lua).
local PhenomenonSpecies = {}

-- shaking grass (tall / long grass)
PhenomenonSpecies.grass = {
  -- Gen 1
  { 83, "u" },        -- Farfetch'd
  { 113, "r" },       -- Chansey
  { 115, "r", 15 },   -- Kangaskhan
  { 123, "r", 10 },   -- Scyther
  { 127, "r", 10 },   -- Pinsir
  { 128, "r", 15 },   -- Tauros
  { 132, "u", 10 },   -- Ditto
  { 133, "r" },       -- Eevee
  -- Gen 2
  { 193, "u" },       -- Yanma
  { 203, "u" },       -- Girafarig
  { 206, "u" },       -- Dunsparce
  { 209, "u" },       -- Snubbull
  { 214, "r", 10 },   -- Heracross
  { 234, "u" },       -- Stantler
  { 235, "u" },       -- Smeargle
  { 241, "r", 15 },   -- Miltank
  -- Gen 3
  { 280, "u" },       -- Ralts
  { 300, "c" },       -- Skitty
  { 311, "u" },       -- Plusle
  { 312, "u" },       -- Minun
  { 313, "u" },       -- Volbeat
  { 314, "u" },       -- Illumise
  { 335, "u" },       -- Zangoose
  { 336, "u" },       -- Seviper
  { 352, "u" },       -- Kecleon
  { 357, "r", 15 },   -- Tropius
  { 359, "r", 15 },   -- Absol
  -- Gen 4
  { 415, "c" },       -- Combee
  { 417, "u" },       -- Pachirisu
  { 440, "u" },       -- Happiny
  { 441, "u" },       -- Chatot
  { 446, "r" },       -- Munchlax
  { 447, "r" },       -- Riolu
  { 453, "u" },       -- Croagunk
  -- Gen 5: Black / White's shaking grass
  { 531, "c" },       -- Audino
  { 587, "u" },       -- Emolga
  { 511, "u" },       -- Pansage
  { 513, "u" },       -- Pansear
  { 515, "u" },       -- Panpour
  { 538, "u" },       -- Throh
  { 539, "u" },       -- Sawk
  { 518, "r", 30 },   -- Musharna
  { 542, "r", 30 },   -- Leavanny
  { 547, "r", 30 },   -- Whimsicott
  { 549, "r", 30 },   -- Lilligant
  { 573, "r", 30 },   -- Cinccino
  { 508, "r", 32 },   -- Stoutland
  -- Gen 5: others
  { 540, "c" },       -- Sewaddle
  { 546, "c" },       -- Cottonee
  { 548, "c" },       -- Petilil
  { 572, "c" },       -- Minccino
  { 585, "u" },       -- Deerling
  { 590, "u" },       -- Foongus
  -- Gen 6
  { 661, "c" },       -- Fletchling
  { 669, "c" },       -- Flabebe
  { 672, "u" },       -- Skiddo
  { 674, "u" },       -- Pancham
  { 677, "u" },       -- Espurr
  { 701, "r", 15 },   -- Hawlucha
  { 702, "u" },       -- Dedenne
  -- Gen 7
  { 742, "c" },       -- Cutiefly
  { 753, "u" },       -- Fomantis
  { 759, "u" },       -- Stufful
  { 764, "u" },       -- Comfey
  { 765, "r" },       -- Oranguru
  { 766, "r" },       -- Passimian
  { 777, "u" },       -- Togedemaru
  { 778, "r", 15 },   -- Mimikyu
  -- Gen 8
  { 819, "c" },       -- Skwovet
  { 827, "c" },       -- Nickit
  { 831, "c" },       -- Wooloo
  { 835, "u" },       -- Yamper
  { 840, "u" },       -- Applin
  { 870, "r", 20 },   -- Falinks
  { 876, "r" },       -- Indeedee
  { 877, "u" },       -- Morpeko
  -- Gen 9
  { 915, "c" },       -- Lechonk
  { 921, "u" },       -- Pawmi
  { 924, "u" },       -- Tandemaus
  { 926, "u" },       -- Fidough
  { 928, "c" },       -- Smoliv
  { 931, "u" },       -- Squawkabilly
  { 944, "u" },       -- Shroodle
  { 946, "u" },       -- Bramblin
  { 948, "u" },       -- Toedscool
  { 955, "u" },       -- Flittle
  { 957, "u" },       -- Tinkatink
}

-- dust clouds (cave floors)
PhenomenonSpecies.dust = {
  -- Gen 1 / 2
  { 95, "u" },        -- Onix
  { 208, "r", 30 },   -- Steelix
  { 246, "r" },       -- Larvitar
  -- Gen 3
  { 299, "u" },       -- Nosepass
  { 302, "u" },       -- Sableye
  { 303, "u" },       -- Mawile
  { 304, "c" },       -- Aron
  { 305, "u", 32 },   -- Lairon
  { 328, "u" },       -- Trapinch
  { 337, "u" },       -- Lunatone
  { 338, "u" },       -- Solrock
  { 371, "r" },       -- Bagon
  { 374, "r" },       -- Beldum
  -- Gen 4
  { 408, "r" },       -- Cranidos
  { 410, "r" },       -- Shieldon
  { 436, "u" },       -- Bronzor
  { 443, "r" },       -- Gible
  { 449, "u" },       -- Hippopotas
  -- Gen 5: Black / White's dust clouds
  { 529, "c" },       -- Drilbur
  { 530, "r", 31 },   -- Excadrill
  -- Gen 5: others
  { 524, "c" },       -- Roggenrola
  { 525, "u", 25 },   -- Boldore
  { 527, "c" },       -- Woobat
  { 557, "u" },       -- Dwebble
  { 595, "u" },       -- Joltik
  { 610, "r" },       -- Axew
  { 632, "u" },       -- Durant
  { 633, "r" },       -- Deino
  -- Gen 6
  { 703, "u" },       -- Carbink
  { 712, "u" },       -- Bergmite
  { 714, "u" },       -- Noibat
  -- Gen 7
  { 744, "u" },       -- Rockruff
  { 749, "u" },       -- Mudbray
  { 782, "r" },       -- Jangmo-o
  -- Gen 8
  { 837, "c" },       -- Rolycoly
  { 838, "u", 18 },   -- Carkol
  { 843, "u" },       -- Silicobra
  { 850, "u" },       -- Sizzlipede
  { 874, "r" },       -- Stonjourner
  { 878, "u" },       -- Cufant
  -- Gen 9
  { 932, "c" },       -- Nacli
  { 933, "u", 24 },   -- Naclstack
  { 965, "u" },       -- Varoom
  { 968, "r" },       -- Orthworm
  { 969, "u" },       -- Glimmet
  { 996, "r" },       -- Frigibax
}

-- rippling water (where the player can Surf)
PhenomenonSpecies.water = {
  -- Gen 1
  { 86, "u" },        -- Seel
  { 90, "u" },        -- Shellder
  { 116, "u" },       -- Horsea
  { 118, "c" },       -- Goldeen
  { 120, "u" },       -- Staryu
  { 131, "r", 15 },   -- Lapras
  { 147, "r" },       -- Dratini
  -- Gen 2
  { 170, "u" },       -- Chinchou
  { 194, "c" },       -- Wooper
  { 211, "u" },       -- Qwilfish
  { 222, "u" },       -- Corsola
  { 223, "u" },       -- Remoraid
  { 226, "r" },       -- Mantine
  -- Gen 3
  { 339, "c" },       -- Barboach
  { 349, "r" },       -- Feebas
  { 363, "u" },       -- Spheal
  { 366, "u" },       -- Clamperl
  { 369, "r", 15 },   -- Relicanth
  { 370, "c" },       -- Luvdisc
  -- Gen 4
  { 418, "c" },       -- Buizel
  { 422, "c" },       -- Shellos
  { 456, "c" },       -- Finneon
  { 458, "u" },       -- Mantyke
  -- Gen 5: Black / White's rippling water
  { 550, "c" },       -- Basculin
  { 592, "c" },       -- Frillish
  { 594, "r" },       -- Alomomola
  { 618, "u" },       -- Stunfisk
  { 536, "u" },       -- Palpitoad
  { 537, "r", 36 },   -- Seismitoad
  { 593, "r", 40 },   -- Jellicent
  -- Gen 6
  { 688, "u" },       -- Binacle
  { 690, "u" },       -- Skrelp
  { 692, "u" },       -- Clauncher
  -- Gen 7
  { 746, "u" },       -- Wishiwashi
  { 747, "u" },       -- Mareanie
  { 767, "u" },       -- Wimpod
  { 771, "u" },       -- Pyukumuku
  { 779, "r" },       -- Bruxish
  { 781, "r", 30 },   -- Dhelmise
  -- Gen 8
  { 833, "c" },       -- Chewtle
  { 845, "r" },       -- Cramorant
  { 846, "c" },       -- Arrokuda
  { 871, "u" },       -- Pincurchin
  -- Gen 9
  { 960, "u" },       -- Wiglett
  { 963, "u" },       -- Finizen
  { 976, "r" },       -- Veluza
  { 977, "r", 30 },   -- Dondozo
  { 978, "r" },       -- Tatsugiri
}

-- flying Pokemon's shadows (bridges, else open ground on a route)
PhenomenonSpecies.shadow = {
  -- Gen 1
  { 17, "u", 18 },    -- Pidgeotto
  { 18, "r", 36 },    -- Pidgeot
  { 22, "u", 20 },    -- Fearow
  -- Gen 2
  { 164, "u", 20 },   -- Noctowl
  { 176, "r" },       -- Togetic
  { 198, "u" },       -- Murkrow
  { 227, "r" },       -- Skarmory
  -- Gen 3
  { 277, "u", 22 },   -- Swellow
  { 278, "c" },       -- Wingull
  { 279, "u", 25 },   -- Pelipper
  { 333, "c" },       -- Swablu
  { 334, "r", 35 },   -- Altaria
  -- Gen 4
  { 397, "u", 14 },   -- Staravia
  { 398, "r", 34 },   -- Staraptor
  { 426, "r", 28 },   -- Drifblim
  { 430, "r", 30 },   -- Honchkrow
  { 441, "u" },       -- Chatot
  { 468, "r", 35 },   -- Togekiss
  -- Gen 5: Black / White's shadows
  { 580, "c" },       -- Ducklett
  { 581, "r", 35 },   -- Swanna
  { 520, "u", 21 },   -- Tranquill
  { 521, "r", 32 },   -- Unfezant
  -- Gen 5: others
  { 561, "r" },       -- Sigilyph
  { 627, "u" },       -- Rufflet
  { 628, "r", 40 },   -- Braviary
  { 629, "u" },       -- Vullaby
  { 630, "r", 40 },   -- Mandibuzz
  -- Gen 6
  { 662, "u", 17 },   -- Fletchinder
  { 663, "r", 35 },   -- Talonflame
  { 701, "r" },       -- Hawlucha
  { 714, "u" },       -- Noibat
  { 715, "r", 40 },   -- Noivern
  -- Gen 7
  { 731, "c" },       -- Pikipek
  { 741, "u" },       -- Oricorio
  -- Gen 8
  { 821, "c" },       -- Rookidee
  { 822, "u", 18 },   -- Corvisquire
  { 823, "r", 38 },   -- Corviknight
  -- Gen 9
  { 931, "u" },       -- Squawkabilly
  { 940, "c" },       -- Wattrel
  { 941, "u", 25 },   -- Kilowattrel
  { 962, "r" },       -- Bombirdier
  { 973, "r" },       -- Flamigo
}

return PhenomenonSpecies
