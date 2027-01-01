"""Where each alternate form's overworld art comes from.

One row per form National Dex Gen 3 registers (tools/form_list.py in that repo):
    (base dex, form name, SpriteCollab form folder or None, HGSS source variant or None)
The runtime key of a form is "%03d-<form>" (lib/form_source.lua), so the
baked sheets are <dex3>-<form>-<normal|shiny>.png.

  * PMD: sprite/<dex4>/<folder>/ in SpriteCollab (None: SpriteCollab has no such
    form, the base species' sheet is drawn). A folder with no Walk/Idle art
    of its own is skipped by the bake the same way.
  * HGSS: the raw grid followsprites/<dex3>-b-n-<variant>.png (and -b-s-) copied from
    Wilds of Kanto Revival (None: there is none, the PMD sheet or the base is drawn).
    A string instead of a number names a file in the Gen 9 follower pack (GEN9_FOLLOWERS
    below; a "Followers shiny" folder beside it holds the shiny sheet), a 4x4 grid in the
    same row order but with 64px cells.
    Variants are matched by eye against the raw grids (Rotom 1-5 = Heat, Wash, Frost,
    Fan, Mow; Kyurem 1 = White, 2 = Black).
A form not listed here simply draws its base species.
"""


class RawGrid:
    """A raw grid whose variant is not a plain number (Unown's are "01".."27")."""

    def __init__(self, name):
        self.name = name

    def __str__(self):
        return self.name


FORM_ART = [
    (554, "galar", '0001', "DARUMAKA_2.png"),  # DARUMAKA_GALAR
    (555, "galar_standard", '0002', "DARMANITAN_2.png"),  # DARMANITAN_GALAR_STANDARD
    (562, "galar", '0001', "YAMASK_1.png"),  # YAMASK_GALAR
    (618, "galar", '0001', "STUNFISK_1.png"),  # STUNFISK_GALAR
    (570, "hisui", '0001', "ZORUA_1.png"),  # ZORUA_HISUI
    (571, "hisui", '0001', "ZOROARK_1.png"),  # ZOROARK_HISUI
    (503, "hisui", '0001', "SAMUROTT_1.png"),  # SAMUROTT_HISUI
    (549, "hisui", '0001', "LILLIGANT_1.png"),  # LILLIGANT_HISUI
    (628, "hisui", '0001', "BRAVIARY_1.png"),  # BRAVIARY_HISUI
    (705, "hisui", '0001', "SLIGGOO_1.png"),  # SLIGGOO_HISUI
    (706, "hisui", '0001', "GOODRA_1.png"),  # GOODRA_HISUI
    (713, "hisui", '0001', "AVALUGG_1.png"),  # AVALUGG_HISUI
    (724, "hisui", '0001', "DECIDUEYE_1.png"),  # DECIDUEYE_HISUI
    (413, "sandy", '0001', 1),  # WORMADAM_SANDY
    (413, "trash", '0002', 2),  # WORMADAM_TRASH
    (479, "heat", '0001', 1),  # ROTOM_HEAT
    (479, "wash", '0002', 2),  # ROTOM_WASH
    (479, "frost", '0003', 3),  # ROTOM_FROST
    (479, "fan", '0004', 4),  # ROTOM_FAN
    (479, "mow", '0005', 5),  # ROTOM_MOW
    (741, "pau", '0002', "ORICORIO_2.png"),  # ORICORIO_PAU
    (741, "pom_pom", '0001', "ORICORIO_1.png"),  # ORICORIO_POM_POM
    (741, "sensu", '0003', "ORICORIO_3.png"),  # ORICORIO_SENSU
    (710, "small", '0001', None),  # PUMPKABOO_SMALL
    (710, "large", '0002', None),  # PUMPKABOO_LARGE
    (710, "super", '0003', None),  # PUMPKABOO_SUPER
    (711, "small", '0001', None),  # GOURGEIST_SMALL
    (711, "large", '0002', None),  # GOURGEIST_LARGE
    (711, "super", '0003', None),  # GOURGEIST_SUPER
    (745, "midnight", '0001', "LYCANROC_1.png"),  # LYCANROC_MIDNIGHT
    (745, "dusk", '0002', "LYCANROC_2.png"),  # LYCANROC_DUSK
    (892, "rapid_strike", '0001', "URSHIFU_1.png"),  # URSHIFU_RAPID_STRIKE
    (487, "origin", '0001', 1),  # GIRATINA_ORIGIN
    (483, "origin", '0001', "DIALGA_1.png"),  # DIALGA_ORIGIN
    (484, "origin", '0001', "PALKIA_1.png"),  # PALKIA_ORIGIN
    (492, "sky", '0001', 1),  # SHAYMIN_SKY
    (641, "therian", '0001', "TORNADUS_1.png"),  # TORNADUS_THERIAN
    (642, "therian", '0001', "THUNDURUS_1.png"),  # THUNDURUS_THERIAN
    (645, "therian", '0001', "LANDORUS_1.png"),  # LANDORUS_THERIAN
    (905, "therian", '0001', "ENAMORUS_1.png"),  # ENAMORUS_THERIAN
    (646, "black", '0001', 2),  # KYUREM_BLACK
    (646, "white", '0002', 1),  # KYUREM_WHITE
    (720, "unbound", '0001', "HOOPA_1.png"),  # HOOPA_UNBOUND
    (800, "dusk", '0001', "NECROZMA_1.png"),  # NECROZMA_DUSK
    (800, "dawn", '0002', "NECROZMA_2.png"),  # NECROZMA_DAWN
    (898, "ice", '0001', "CALYREX_1.png"),  # CALYREX_ICE
    (898, "shadow", '0002', "CALYREX_2.png"),  # CALYREX_SHADOW
    (888, "crowned", '0001', "ZACIAN_1.png"),  # ZACIAN_CROWNED
    (889, "crowned", '0001', "ZAMAZENTA_1.png"),  # ZAMAZENTA_CROWNED
    (1017, "wellspring_mask", '0005', "OGERPON_1.png"),  # OGERPON_WELLSPRING_MASK
    (1017, "hearthflame_mask", '0006', "OGERPON_2.png"),  # OGERPON_HEARTHFLAME_MASK
    (1017, "cornerstone_mask", '0007', "OGERPON_3.png"),  # OGERPON_CORNERSTONE_MASK
    (901, "bloodmoon", '0001', "URSALUNA_1.png"),  # URSALUNA_BLOODMOON
    (718, "10", '0001', "ZYGARDE_1.png"),  # ZYGARDE_10
    (718, "complete", '0002', None),  # ZYGARDE_COMPLETE
    (670, "eternal", '0005', "FLOETTE_5.png"),  # FLOETTE_ETERNAL
    (869, "ruby_cream", '0007', "ALCREMIE_7.png"),  # ALCREMIE_RUBY_CREAM
    (869, "matcha_cream", '0014', "ALCREMIE_14.png"),  # ALCREMIE_MATCHA_CREAM
    (869, "mint_cream", '0021', "ALCREMIE_21.png"),  # ALCREMIE_MINT_CREAM
    (869, "lemon_cream", '0028', "ALCREMIE_28.png"),  # ALCREMIE_LEMON_CREAM
    (869, "salted_cream", '0035', "ALCREMIE_35.png"),  # ALCREMIE_SALTED_CREAM
    (869, "ruby_swirl", '0042', "ALCREMIE_42.png"),  # ALCREMIE_RUBY_SWIRL
    (869, "caramel_swirl", '0049', "ALCREMIE_49.png"),  # ALCREMIE_CARAMEL_SWIRL
    (869, "rainbow_swirl", '0056', "ALCREMIE_56.png"),  # ALCREMIE_RAINBOW_SWIRL
    (422, "east", '0001', 1),  # SHELLOS_EAST
    (423, "east", '0001', 1),  # GASTRODON_EAST
    (669, "yellow", '0001', "FLABEBE_1.png"),  # FLABEBE_YELLOW
    (669, "orange", '0002', "FLABEBE_2.png"),  # FLABEBE_ORANGE
    (669, "blue", '0003', "FLABEBE_3.png"),  # FLABEBE_BLUE
    (669, "white", '0004', "FLABEBE_4.png"),  # FLABEBE_WHITE
    (670, "yellow", '0001', "FLOETTE_1.png"),  # FLOETTE_YELLOW
    (670, "orange", '0002', "FLOETTE_2.png"),  # FLOETTE_ORANGE
    (670, "blue", '0003', "FLOETTE_3.png"),  # FLOETTE_BLUE
    (670, "white", '0004', "FLOETTE_4.png"),  # FLOETTE_WHITE
    (671, "yellow", '0001', "FLORGES_1.png"),  # FLORGES_YELLOW
    (671, "orange", '0002', "FLORGES_2.png"),  # FLORGES_ORANGE
    (671, "blue", '0003', "FLORGES_3.png"),  # FLORGES_BLUE
    (671, "white", '0004', "FLORGES_4.png"),  # FLORGES_WHITE
    (550, "white_striped", '0002', "BASCULIN_2.png"),  # BASCULIN_WHITE_STRIPED
    (902, "female", '0000/0000/0002', "BASCULEGION_female.png"),  # BASCULEGION_FEMALE
    # Regional forms of earlier Pokemon (National Dex Gen 3 slots 1174+): SpriteCollab's
    # Alola / Galar / Hisui / Paldea folders; the Gen 9 pack's numbered sheets, checked by eye
    # (Meowth 1 Alola / 2 Galar, Tauros 1 Combat / 2 Blaze / 3 Aqua, Raichu 1 Alola).
    (211, "hisui", '0001', "QWILFISH_1.png"),  # QWILFISH_HISUI
    (19, "alola", '0001', "RATTATA_1.png"),  # RATTATA_ALOLA
    (20, "alola", '0001', "RATICATE_1.png"),  # RATICATE_ALOLA
    (26, "alola", '0001', "RAICHU_1.png"),  # RAICHU_ALOLA
    (27, "alola", '0001', "SANDSHREW_1.png"),  # SANDSHREW_ALOLA
    (28, "alola", '0001', "SANDSLASH_1.png"),  # SANDSLASH_ALOLA
    (37, "alola", '0001', "VULPIX_1.png"),  # VULPIX_ALOLA
    (38, "alola", '0001', "NINETALES_1.png"),  # NINETALES_ALOLA
    (50, "alola", '0001', "DIGLETT_1.png"),  # DIGLETT_ALOLA
    (51, "alola", '0001', "DUGTRIO_1.png"),  # DUGTRIO_ALOLA
    (52, "alola", '0001', "MEOWTH_1.png"),  # MEOWTH_ALOLA
    (53, "alola", '0001', "PERSIAN_1.png"),  # PERSIAN_ALOLA
    (74, "alola", '0001', "GEODUDE_1.png"),  # GEODUDE_ALOLA
    (75, "alola", '0001', "GRAVELER_1.png"),  # GRAVELER_ALOLA
    (76, "alola", '0001', "GOLEM_1.png"),  # GOLEM_ALOLA
    (88, "alola", '0001', "GRIMER_1.png"),  # GRIMER_ALOLA
    (89, "alola", '0001', "MUK_1.png"),  # MUK_ALOLA
    (103, "alola", '0001', "EXEGGUTOR_1.png"),  # EXEGGUTOR_ALOLA
    (105, "alola", '0001', "MAROWAK_1.png"),  # MAROWAK_ALOLA
    (52, "galar", '0002', "MEOWTH_2.png"),  # MEOWTH_GALAR
    (77, "galar", '0001', "PONYTA_1.png"),  # PONYTA_GALAR
    (78, "galar", '0001', "RAPIDASH_1.png"),  # RAPIDASH_GALAR
    (79, "galar", '0001', "SLOWPOKE_1.png"),  # SLOWPOKE_GALAR
    (80, "galar", '0001', "SLOWBRO_1.png"),  # SLOWBRO_GALAR
    (199, "galar", '0001', "SLOWKING_1.png"),  # SLOWKING_GALAR
    (83, "galar", '0001', "FARFETCHD_1.png"),  # FARFETCHD_GALAR
    (110, "galar", '0001', "WEEZING_1.png"),  # WEEZING_GALAR
    (122, "galar", '0001', "MRMIME_1.png"),  # MR_MIME_GALAR
    (144, "galar", '0001', "ARTICUNO_1.png"),  # ARTICUNO_GALAR
    (145, "galar", '0001', "ZAPDOS_1.png"),  # ZAPDOS_GALAR
    (146, "galar", '0001', "MOLTRES_1.png"),  # MOLTRES_GALAR
    (222, "galar", '0001', "CORSOLA_1.png"),  # CORSOLA_GALAR
    (263, "galar", '0001', "ZIGZAGOON_1.png"),  # ZIGZAGOON_GALAR
    (264, "galar", '0001', "LINOONE_1.png"),  # LINOONE_GALAR
    (58, "hisui", '0001', "GROWLITHE_1.png"),  # GROWLITHE_HISUI
    (59, "hisui", '0001', "ARCANINE_1.png"),  # ARCANINE_HISUI
    (100, "hisui", '0001', "VOLTORB_1.png"),  # VOLTORB_HISUI
    (101, "hisui", '0001', "ELECTRODE_1.png"),  # ELECTRODE_HISUI
    (157, "hisui", '0001', "TYPHLOSION_1.png"),  # TYPHLOSION_HISUI
    (215, "hisui", '0001', "SNEASEL_1.png"),  # SNEASEL_HISUI
    (194, "paldea", '0002', "WOOPER_1.png"),  # WOOPER_PALDEA
    (128, "paldea_combat_breed", '0001', "TAUROS_1.png"),  # TAUROS_PALDEA_COMBAT_BREED
    (128, "paldea_blaze_breed", '0002', "TAUROS_2.png"),  # TAUROS_PALDEA_BLAZE_BREED
    (128, "paldea_aqua_breed", '0003', "TAUROS_3.png"),  # TAUROS_PALDEA_AQUA_BREED
    # Forms a Pokemon changes into and out of (National Dex Gen 3 slots 1218-1270: Arceus' plates,
    # Silvally's memories, Keldeo, Genesect's drives and the battle-only forms). SpriteCollab folders
    # by tracker.json subgroup name; the Gen 9 pack's numbered sheets as g9-battle-sprites'
    # data/dbk_data.lua names them (Arceus / Silvally 1-8, 10-18 in type order, no 9; Genesect 1
    # Shock / 2 Burn / 3 Chill / 4 Douse; Minior 7 = the Red Core), checked by eye against
    # SpriteCollab's colours. The pack has no sheet for Aegislash Blade, Wishiwashi School, Eiscue
    # Noice, Mimikyu Busted, Darmanitan Zen (either), Cramorant, Cherrim Sunshine or Greninja Ash.
    (493, "fighting", '0005', "ARCEUS_1.png"),  # ARCEUS_FIGHTING
    (493, "flying", '0007', "ARCEUS_2.png"),  # ARCEUS_FLYING
    (493, "poison", '0012', "ARCEUS_3.png"),  # ARCEUS_POISON
    (493, "ground", '0010', "ARCEUS_4.png"),  # ARCEUS_GROUND
    (493, "rock", '0014', "ARCEUS_5.png"),  # ARCEUS_ROCK
    (493, "bug", '0001', "ARCEUS_6.png"),  # ARCEUS_BUG
    (493, "ghost", '0008', "ARCEUS_7.png"),  # ARCEUS_GHOST
    (493, "steel", '0015', "ARCEUS_8.png"),  # ARCEUS_STEEL
    (493, "fire", '0006', "ARCEUS_10.png"),  # ARCEUS_FIRE
    (493, "water", '0016', "ARCEUS_11.png"),  # ARCEUS_WATER
    (493, "grass", '0009', "ARCEUS_12.png"),  # ARCEUS_GRASS
    (493, "electric", '0004', "ARCEUS_13.png"),  # ARCEUS_ELECTRIC
    (493, "psychic", '0013', "ARCEUS_14.png"),  # ARCEUS_PSYCHIC
    (493, "ice", '0011', "ARCEUS_15.png"),  # ARCEUS_ICE
    (493, "dragon", '0003', "ARCEUS_16.png"),  # ARCEUS_DRAGON
    (493, "dark", '0002', "ARCEUS_17.png"),  # ARCEUS_DARK
    (493, "fairy", '0017', "ARCEUS_18.png"),  # ARCEUS_FAIRY
    (773, "fighting", '0001', "SILVALLY_1.png"),  # SILVALLY_FIGHTING
    (773, "flying", '0002', "SILVALLY_2.png"),  # SILVALLY_FLYING
    (773, "poison", '0003', "SILVALLY_3.png"),  # SILVALLY_POISON
    (773, "ground", '0004', "SILVALLY_4.png"),  # SILVALLY_GROUND
    (773, "rock", '0005', "SILVALLY_5.png"),  # SILVALLY_ROCK
    (773, "bug", '0006', "SILVALLY_6.png"),  # SILVALLY_BUG
    (773, "ghost", '0007', "SILVALLY_7.png"),  # SILVALLY_GHOST
    (773, "steel", '0008', "SILVALLY_8.png"),  # SILVALLY_STEEL
    (773, "fire", '0009', "SILVALLY_10.png"),  # SILVALLY_FIRE
    (773, "water", '0010', "SILVALLY_11.png"),  # SILVALLY_WATER
    (773, "grass", '0011', "SILVALLY_12.png"),  # SILVALLY_GRASS
    (773, "electric", '0012', "SILVALLY_13.png"),  # SILVALLY_ELECTRIC
    (773, "psychic", '0013', "SILVALLY_14.png"),  # SILVALLY_PSYCHIC
    (773, "ice", '0014', "SILVALLY_15.png"),  # SILVALLY_ICE
    (773, "dragon", '0015', "SILVALLY_16.png"),  # SILVALLY_DRAGON
    (773, "dark", '0016', "SILVALLY_17.png"),  # SILVALLY_DARK
    (773, "fairy", '0017', "SILVALLY_18.png"),  # SILVALLY_FAIRY
    (647, "resolute", '0001', "KELDEO_1.png"),  # KELDEO_RESOLUTE (SpriteCollab: portrait only)
    (649, "shock", '0002', "GENESECT_1.png"),  # GENESECT_SHOCK
    (649, "burn", '0003', "GENESECT_2.png"),  # GENESECT_BURN
    (649, "chill", '0004', "GENESECT_3.png"),  # GENESECT_CHILL
    (649, "douse", '0001', "GENESECT_4.png"),  # GENESECT_DOUSE
    (681, "blade", '0001', None),  # AEGISLASH_BLADE
    (774, "red", '0001', "MINIOR_7.png"),  # MINIOR_RED (the Core; no SpriteCollab shiny: recoloured from the HGSS pair)
    (964, "hero", '0001', "PALAFIN_1.png"),  # PALAFIN_HERO
    (875, "noice", '0001', None),  # EISCUE_NOICE
    (778, "busted", '0001', None),  # MIMIKYU_BUSTED
    (555, "zen", '0001', None),  # DARMANITAN_ZEN
    (555, "galar_zen", '0003', None),  # DARMANITAN_GALAR_ZEN (SpriteCollab: portrait only)
    (877, "hangry", '0001', "MORPEKO_1.png"),  # MORPEKO_HANGRY
    (845, "gulping", None, None),  # CRAMORANT_GULPING
    (845, "gorging", None, None),  # CRAMORANT_GORGING
    (421, "sunshine", '0001', None),  # CHERRIM_SUNSHINE
    (648, "pirouette", '0001', "MELOETTA_1.png"),  # MELOETTA_PIROUETTE
    (658, "ash", '0001', None),  # GRENINJA_ASH (SpriteCollab: portrait only)
    # Cloaks, seasons and trims (National Dex Gen 3's Burmy, Deerling / Sawsbuck and Furfrou forms).
    # SpriteCollab folders by tracker.json subgroup name (Burmy Sand / Trash; Summer / Autumn /
    # Winter; of Furfrou's trims only Kabuki has Walk / Idle art, Heart / Debutante / Matron a
    # portrait, the rest nothing). HGSS: the Wilds raw grids for Burmy (1 Sandy, 2 Trash) and the
    # seasons (1 Summer, 2 Autumn, 3 Winter; no suffix is Spring), which have no Furfrou trims, so
    # those are the Gen 9 pack's FURFROU_1-9 (Heart, Star, Diamond, Debutante, Matron, Dandy,
    # La Reine, Kabuki, Pharaoh); all checked by eye.
    (412, "sandy", '0001', 1),  # BURMY_SANDY
    (412, "trash", '0002', 2),  # BURMY_TRASH
    (585, "summer", '0001', 1),  # DEERLING_SUMMER
    (585, "autumn", '0002', 2),  # DEERLING_AUTUMN
    (585, "winter", '0003', 3),  # DEERLING_WINTER
    (586, "summer", '0001', 1),  # SAWSBUCK_SUMMER
    (586, "autumn", '0002', 2),  # SAWSBUCK_AUTUMN
    (586, "winter", '0003', 3),  # SAWSBUCK_WINTER
    (676, "heart", '0001', "FURFROU_1.png"),  # FURFROU_HEART (SpriteCollab: portrait only)
    (676, "star", None, "FURFROU_2.png"),  # FURFROU_STAR
    (676, "diamond", None, "FURFROU_3.png"),  # FURFROU_DIAMOND
    (676, "debutante", '0004', "FURFROU_4.png"),  # FURFROU_DEBUTANTE (SpriteCollab: portrait only)
    (676, "matron", '0005', "FURFROU_5.png"),  # FURFROU_MATRON (SpriteCollab: portrait only)
    (676, "dandy", None, "FURFROU_6.png"),  # FURFROU_DANDY
    (676, "la_reine", None, "FURFROU_7.png"),  # FURFROU_LA_REINE
    (676, "kabuki", '0008', "FURFROU_8.png"),  # FURFROU_KABUKI
    (676, "pharaoh", None, "FURFROU_9.png"),  # FURFROU_PHARAOH
    # No source draws these apart from the base (SpriteCollab and the Gen 9 pack have one
    # sheet each), so they are listed to say so: they draw the base species' sprite.
    (854, "antique", None, None),  # SINISTEA_ANTIQUE
    (855, "antique", None, None),  # POLTEAGEIST_ANTIQUE
    (1012, "artisan", None, None),  # POLTCHAGEIST_ARTISAN
    (1013, "masterpiece", None, None),  # SINISTCHA_MASTERPIECE
    # Forms the DS games keep as a form NUMBER of the species, not as a slot of its own
    # (lib/form_source.lua NATIVE): Unown B-Z ! ? (no suffix is A), Deoxys, blue-striped Basculin,
    # Spiky-eared Pichu. SpriteCollab folders and the Wilds raw grids both count as the games do,
    # checked by eye. No raw grid has the Pichu; HeartGold / SoulSilver draw it from the cartridge.
    (201, "b", '0001', RawGrid("01")),
    (201, "c", '0002', RawGrid("02")),
    (201, "d", '0003', RawGrid("03")),
    (201, "e", '0004', RawGrid("04")),
    (201, "f", '0005', RawGrid("05")),
    (201, "g", '0006', RawGrid("06")),
    (201, "h", '0007', RawGrid("07")),
    (201, "i", '0008', RawGrid("08")),
    (201, "j", '0009', RawGrid("09")),
    (201, "k", '0010', RawGrid("10")),
    (201, "l", '0011', RawGrid("11")),
    (201, "m", '0012', RawGrid("12")),
    (201, "n", '0013', RawGrid("13")),
    (201, "o", '0014', RawGrid("14")),
    (201, "p", '0015', RawGrid("15")),
    (201, "q", '0016', RawGrid("16")),
    (201, "r", '0017', RawGrid("17")),
    (201, "s", '0018', RawGrid("18")),
    (201, "t", '0019', RawGrid("19")),
    (201, "u", '0020', RawGrid("20")),
    (201, "v", '0021', RawGrid("21")),
    (201, "w", '0022', RawGrid("22")),
    (201, "x", '0023', RawGrid("23")),
    (201, "y", '0024', RawGrid("24")),
    (201, "z", '0025', RawGrid("25")),
    (201, "exclamation", '0026', RawGrid("26")),
    (201, "question", '0027', RawGrid("27")),
    (386, "attack", '0001', 1),  # DEOXYS_ATTACK
    (386, "defense", '0002', 2),  # DEOXYS_DEFENSE
    (386, "speed", '0003', 3),  # DEOXYS_SPEED
    (550, "blue_striped", '0001', 1),  # BASCULIN_BLUE_STRIPED
    (172, "spiky_eared", '0001', None),  # PICHU_SPIKY_EARED
    # Not a form a Pokemon is met in: Wishiwashi's School Form, drawn as the big dark shape a
    # Wishiwashi school gathers into under the water (lib/eco_water.lua "school"; PMD art only)
    (746, "school", '0001', None),  # WISHIWASHI_SCHOOL
]

# A form folder's shiny sheet lives in <folder>/0001 unless listed here (gender
# variants sit one level deeper: <form>/<shiny>/<gender>).
SHINY_DIR_OVERRIDE = {
    (902, "female"): "0000/0001/0002",  # Basculegion female
}

# Gen 9 follower pack (Essentials-style 4x4 sheets) for forms the Wilds grids lack.
# Override with $GEN9_FOLLOWERS; the shiny sheets are in the folder named "<dir> shiny".
import os as _os
from pathlib import Path as _Path
GEN9_FOLLOWERS = _Path(_os.environ.get("GEN9_FOLLOWERS") or
    _Path(__file__).resolve().parent.parent.parent.parent / "1SpriteReferences" / "Gen 9 Pack"
    / "Graphics" / "Characters" / "Followers")

# Forms whose HGSS-style art comes from a pokeemerald-expansion checkout instead
# (rh-hideout/pokeemerald-expansion, the ../../pokeemerald-expansion or
# $POKEEMERALD): (dex, form) -> its graphics/pokemon/<folder>/, which holds
# overworld.png (eight 32x32 frames: down A/B, up A/B, left A/B, right A/B) and
# overworld_normal.pal / overworld_shiny.pal. Baked by
# tools/generate_true_size_18frame.py (bake_emerald) into the land and swimming
# 18-frame sheets; credited in THIRD_PARTY_NOTICES.md.
POKEEMERALD = _Path(_os.environ.get("POKEEMERALD") or
    _Path(__file__).resolve().parent.parent.parent.parent / "pokeemerald-expansion")
EMERALD_FORM_ART = {
    (718, "complete"): "zygarde/complete",  # Zygarde 100% (Complete Forme)
}
