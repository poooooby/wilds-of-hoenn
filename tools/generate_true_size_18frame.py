#!/usr/bin/env python3
"""Bakes 18-frame walker sheets (stand/walk-A/walk-B/run-base/run-A/run-B per
direction) for HGSS/PokeMMO-style rendering, from the raw 4x4-grid source art
tools/copy_wilds_assets.py copies in from the sibling Wilds of Kanto Revival
checkout.

Source grid convention (one PNG per species+form+variant, confirmed by
opening sample files directly): 4 columns x 4 rows, cell size = image size /
4. Rows are directions: 0=down, 1=left, 2=right (always unused -- visually a
completely different, irrelevant pose in every source file checked; the
real player/NPC never draws a stored right frame either, it always mirrors
left), 3=up. Column 0 is the stand/idle pose. Columns 1-3 are three
candidate poses with no guaranteed fixed meaning across species (confirmed
against Wilds of Kanto Revival's own tooling, which has a `pick_walk_column`
auto-detection step for exactly this reason) -- see detect_roles() below for
how this script decides which is which, per species, per direction.

Output: assets/wilds_generated/true_size18/{hgss,swimming,levitates}/
<dex>-{normal,shiny}.png -- a plain vertical strip, NATIVE per-species frame
size (frame height = image height / 18, frame width = the strip's own
width), no forced 16x16, no scaling, no separate geometry JSON.
lib/actor_renderer.lua already reads real frame dimensions off the loaded
image rather than predicting them from an authored table, and this keeps
that.

Frame order (18 total), matching the real Gen 3 player/NPC's own layout
(sapphire/data/generated/gba/ow/manifest.lua graphics id 0, decoded via
src/core/game3/ow_sprites.lua's STAND/WALK_A/WALK_B/RUN_BASE/RUN_A/RUN_B
tables in the gen1recomp engine):
    0  stand-down     3  walk-down-A   9  run-down-base
    1  stand-up       4  walk-down-B  10  run-down-A
    2  stand-left     5  walk-up-A    11  run-down-B
                       6  walk-up-B   12  run-up-base
                       7  walk-left-A 13  run-up-A
                       8  walk-left-B 14  run-up-B
                                      15  run-left-base
                                      16  run-left-A
                                      17  run-left-B

There is no dedicated running art (confirmed: the source only has walking
poses). Per the user's own mapping, run-A and run-B reuse walk-B's and
walk-A's pixels respectively (baked once, here -- not a runtime trick):
    run-base = the detected "odd one out" candidate column
    run-A    = walk-B's pixels (same column as walk-B)
    run-B    = walk-A's pixels (same column as walk-A)

detect_roles() heuristic: for the 3 non-stand candidate columns, compute all
3 pairwise pixel-difference magnitudes (PIL ImageChops.difference, summed).
The two columns with the SMALLEST pairwise difference are treated as a
walk-A/walk-B pair (most similar to each other -- a plausible two-phase gait
oscillating around a shared base); the third (the one not in that closest
pair) becomes run-base. This is a heuristic, not a certainty -- run with
--report first and spot-check a sample of species against the real source
images before trusting it across the full dex range. --species-override
lets you pin specific species by hand (same escape-hatch idea as Wilds of
Kanto Revival's own MANUAL_OVERRIDES in generate_true_size_runtime.py).

Usage:
    python3 tools/generate_true_size_18frame.py --report               # inspect choices, writes nothing
    python3 tools/generate_true_size_18frame.py                        # bake everything
    python3 tools/generate_true_size_18frame.py --kind hgss --species 1,4,7
    python3 tools/generate_true_size_18frame.py --species-override 352:2,1,3

Alternate forms come from tools/form_art_map.py: raw grids (FORM_ART) and, for a few,
a pokeemerald-expansion checkout's follower strip (EMERALD_FORM_ART, see bake_emerald;
skipped when no checkout is found).

WoobleDex's Generation X starters (#1026-1034) are drawn as raw grids by tools/gen10_art.py,
which a land bake runs first; from there they bake like any other species.
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageStat

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from form_art_map import EMERALD_FORM_ART, FORM_ART, GEN9_FOLLOWERS, POKEEMERALD  # noqa: E402

FORM_PREFERENCE = ("b", "f", "m")  # "both" gender art preferred; gendered-only species fall back
DIRECTION_ROW = {"down": 0, "left": 1, "up": 3}  # row 2 ("right") is never read
GRID_COLS, GRID_ROWS = 4, 4

KINDS = ("hgss", "swimming", "levitates")

# Canonical 18-frame order -- see module docstring. (direction, role).
OUTPUT_FRAMES = [
    ("down", "stand"), ("up", "stand"), ("left", "stand"),
    ("down", "walkA"), ("down", "walkB"),
    ("up", "walkA"), ("up", "walkB"),
    ("left", "walkA"), ("left", "walkB"),
    ("down", "runBase"), ("down", "runA"), ("down", "runB"),
    ("up", "runBase"), ("up", "runA"), ("up", "runB"),
    ("left", "runBase"), ("left", "runA"), ("left", "runB"),
]
FRAME_COUNT = len(OUTPUT_FRAMES)


def source_dir(kind: str, variant: str) -> Path:
    if kind == "hgss":
        return ROOT / "assets/enhanced_overworld/followsprites"
    return ROOT / "assets/enhanced_overworld/water_sprites" / kind / variant


def source_filename(kind: str, dex: int, form: str, variant: str) -> str:
    letter = "n" if variant == "normal" else "s"
    prefix = "" if kind == "hgss" else f"{kind}_"
    return f"{prefix}{dex:03d}-{form}-{letter}.png"


def find_source(kind: str, dex: int, variant: str) -> Path | None:
    d = source_dir(kind, variant)
    for form in FORM_PREFERENCE:
        p = d / source_filename(kind, dex, form, variant)
        if p.is_file():
            return p
    return None


def known_dexes(kind: str) -> list[int]:
    """Every dex with normal source art for this kind, from the real files
    on disk (not a hardcoded range -- water kinds cover fewer species)."""
    d = source_dir(kind, "normal")
    if not d.is_dir():
        return []
    seen = set()
    for p in d.glob("*.png"):
        stem = p.stem
        # strip the kind_ prefix (water kinds) and any trailing _suffix
        # (e.g. swimming_003-b-n_female)
        core = stem.split("_", 1)[1] if kind != "hgss" and stem.startswith(f"{kind}_") else stem
        head = core.split("-", 1)[0]
        if head.isdigit():
            seen.add(int(head))
    return sorted(seen)


def crop_tile(im: Image.Image, col: int, row: int, cw: int, ch: int) -> Image.Image:
    x0, y0 = col * cw, row * ch
    return im.crop((x0, y0, x0 + cw, y0 + ch))


def pixel_distance(a: Image.Image, b: Image.Image) -> float:
    a, b = a.convert("RGBA"), b.convert("RGBA")
    diff = ImageChops.difference(a, b)
    return float(sum(ImageStat.Stat(diff).sum))


def detect_roles(tiles: dict[int, Image.Image], override: tuple[int, int, int] | None):
    """tiles = {1: cand, 2: cand, 3: cand} (grid columns 1-3, column 0 is
    stand and handled separately). Returns (walkA_col, walkB_col,
    runBase_col). `override`, if given, is trusted directly."""
    if override:
        return override
    d12 = pixel_distance(tiles[1], tiles[2])
    d13 = pixel_distance(tiles[1], tiles[3])
    d23 = pixel_distance(tiles[2], tiles[3])
    ranked = sorted([(d12, 1, 2, 3), (d13, 1, 3, 2), (d23, 2, 3, 1)], key=lambda t: t[0])
    # Some source sheets repeat their frames (A, A, B, B). The closest pair is
    # then the IDENTICAL pair, which made walkA == walkB and left the sprite
    # with no walk animation at all (the old 6-frame look). Prefer the closest
    # pair that actually differs.
    distinct = [r for r in ranked if r[0] > 0]
    _dist, walk_a, walk_b, run_base = (distinct or ranked)[0]
    return walk_a, walk_b, run_base


def detect_roles_shared(per_direction: list[dict[int, Image.Image]]):
    """One (walkA, walkB, runBase) column mapping for ALL directions of a
    WATER sheet, in the source's natural column order: stand = col 0, walk
    A/B = cols 1 and 2, run base = col 3 -- the order the art is drawn as one
    flap/swim cycle. The first candidate whose walk pair differs in every
    direction wins (so repeated-frame sheets, e.g. A A B B, still animate);
    failing that, the first that differs in at least one.

    Not the closest-pair heuristic of detect_roles(): for flyers the two
    NEAREST columns are the near-identical wings-spread frames, and picking
    them per direction gave Charizard's levitates art (2, 3) for up/down but
    (1, 2) for left/right -- moving up/down held spread wings against a
    raised-wings stand frame and visibly snapped."""
    cands = [(1, 2, 3), (1, 3, 2), (2, 3, 1)]
    dists = [[pixel_distance(t[a], t[b]) for t in per_direction] for a, b, _ in cands]
    for (a, b, run), d in zip(cands, dists):
        if all(x > 0 for x in d):
            return a, b, run
    for (a, b, run), d in zip(cands, dists):
        if any(x > 0 for x in d):
            return a, b, run
    return cands[0]


# --- Water art scale -------------------------------------------------------
# The swimming/levitates source sheets are drawn on 64px cells, roughly twice
# the HGSS land art's scale, so baking them raw draws a water Charizard at
# about double its land size. Mirrors Wilds of Kanto Revival's "perceived
# size" match (tools/generate_true_size_runtime.py): shrink the water art
# (nearest-neighbour, never upscaled) until its median opaque pixel area
# equals the same species' LAND sprite, times WATER_PERCEIVED_TARGET. Land is
# the hgss sheet in the same out-root, baked first (KINDS order).
#
# Tried and reverted: a width cap on top of this, and area-averaged (BOX)
# resampling. The artefacts came from cropping each sheet TIGHT with no margin
# (see WATER_PAD), not from the nearest-neighbour choice itself.
WATER_PERCEIVED_TARGET = 0.97
# frames 0-8: stand + walkA/walkB for down/up/left (see OUTPUT_FRAMES)
METRIC_FRAMES = range(9)


def median_opaque_area(sheet: Image.Image) -> float | None:
    """Median per-frame opaque pixel count over METRIC_FRAMES."""
    ch = sheet.height // FRAME_COUNT
    areas = []
    for i in METRIC_FRAMES:
        alpha = sheet.crop((0, i * ch, sheet.width, (i + 1) * ch)).getchannel("A")
        n = sum(alpha.point(lambda a: 1 if a > 0 else 0).histogram()[1:])
        if n:
            areas.append(n)
    if not areas:
        return None
    areas.sort()
    return float(areas[len(areas) // 2])


def land_reference(out_root: Path, dex: int, variant: str) -> Image.Image | None:
    p = out_root / "hgss" / f"{dex:03d}-{variant}.png"
    return Image.open(p).convert("RGBA") if p.is_file() else None


def water_scale(sheet: Image.Image, land: Image.Image | None) -> float:
    if land is None:
        return 1.0
    water_area, land_area = median_opaque_area(sheet), median_opaque_area(land)
    if not water_area or not land_area:
        return 1.0
    return min(1.0, WATER_PERCEIVED_TARGET * (land_area / water_area) ** 0.5)


# Transparent border around every baked water frame. Frames are stacked
# vertically in one sheet and drawn through quads, so opaque pixels on a
# frame's first/last row bleed into the neighbouring frame whenever the
# sampler blends (non-integer camera scale / sub-pixel positions) -- the
# "bottom of the previous frame showing at the top" artefact. Same 2px
# safety margin as Wilds of Kanto Revival's TRUE_SIZE_PADDING. The BOTTOM
# margin is mirrored in lib/sprite_source.lua (WATER_BOTTOM_PAD) so the
# renderer can keep the feet flush with the tile.
WATER_PAD = 2
# Scales this close to 0.5 snap to exactly 0.5 (Kanto's snap_friendly_scales):
# a clean 2:1 reduction instead of an uneven fractional one.
SNAP_HALF_TOLERANCE = 0.1


def scale_and_trim(sheet: Image.Image, scale: float) -> Image.Image:
    """Kanto's compose_native_sheet recipe: ONE shared crop window (union of
    every frame's opaque bounds) cut at native resolution, ONE nearest-
    neighbour resize of that window, the same paste offset for every frame
    (no per-frame trim/centering, so no jitter), plus WATER_PAD of
    transparent margin. The window origin is aligned to even pixels so a 0.5
    reduction of 2x-upscaled source art stays pixel-exact."""
    ch = sheet.height // FRAME_COUNT
    tiles = [sheet.crop((0, i * ch, sheet.width, (i + 1) * ch)) for i in range(FRAME_COUNT)]
    union = None
    for t in tiles:
        b = t.getchannel("A").getbbox()
        if b:
            union = b if union is None else (min(union[0], b[0]), min(union[1], b[1]),
                                             max(union[2], b[2]), max(union[3], b[3]))
    if union is None:
        union = (0, 0, sheet.width, ch)
    x0, y0 = union[0] - union[0] % 2, union[1] - union[1] % 2
    x1 = min(sheet.width, union[2] + union[2] % 2)
    y1 = min(ch, union[3] + union[3] % 2)
    cw, chh = x1 - x0, y1 - y0
    if abs(scale - 0.5) <= SNAP_HALF_TOLERANCE:
        scale = 0.5
    resized = scale < 1.0
    nw = max(1, round(cw * scale)) if resized else cw
    nh = max(1, round(chh * scale)) if resized else chh
    fw, fh = nw + 2 * WATER_PAD, nh + 2 * WATER_PAD
    out = Image.new("RGBA", (fw, fh * FRAME_COUNT), (0, 0, 0, 0))
    for i, t in enumerate(tiles):
        window = t.crop((x0, y0, x1, y1))
        if resized:
            window = window.resize((nw, nh), Image.NEAREST)
        out.paste(window, (WATER_PAD, i * fh + WATER_PAD), window)
    return out


def halve(im: Image.Image) -> Image.Image:
    """2x box downscale of RGBA pixel art: colours weighted by alpha so transparent
    pixels do not darken the edges, alpha then cut hard (>= half) to stay crisp.
    The Gen 9 follower pack draws twice the size of the Wilds grids."""
    w, h = im.size
    small = im.resize((w // 2, h // 2), Image.BOX)  # alpha = coverage
    src, out = im.load(), Image.new("RGBA", small.size)
    px = out.load()
    for y in range(h // 2):
        for x in range(w // 2):
            r = g = b = a = 0
            for dy in (0, 1):
                for dx in (0, 1):
                    pr, pg, pb, pa = src[x * 2 + dx, y * 2 + dy]
                    r, g, b, a = r + pr * pa, g + pg * pa, b + pb * pa, a + pa
            if a >= 2 * 255:  # at least half covered
                px[x, y] = (round(r / a), round(g / a), round(b / a), 255)
    return out


# The HGSS shiny source art draws a blue sparkle into every frame (a four-point star at the
# top right, dots at the bottom left), often over the Pokemon itself. The mod draws its own
# shiny twinkle (lib/shiny_sparkle.lua), so the baked one is cut out (desparkle).
SPARKLE_COLOURS = ((151, 159, 246), (75, 91, 237))


def is_sparkle(c) -> bool:
    return min(sum((x - y) ** 2 for x, y in zip(c, s)) for s in SPARKLE_COLOURS) < 400


def desparkle(normal: Image.Image, shiny: Image.Image) -> Image.Image:
    """`shiny` without its sparkle, against its frame-aligned `normal` sheet: a sparkle pixel
    where the normal sheet is empty is cleared; one over the Pokemon is refilled with the colour
    that pixel's normal colour becomes everywhere else in the shiny (a shiny that really is that
    blue keeps it: its own colour is then the usual one)."""
    if normal.size != shiny.size:
        return shiny
    n_px = normal.load()
    out = shiny.copy()
    s_px = out.load()
    votes: dict = {}
    for y in range(out.height):
        for x in range(out.width):
            a, b = n_px[x, y], s_px[x, y]
            if a[3] > 0 and b[3] > 0:
                row = votes.setdefault(a[:3], {})
                row[b[:3]] = row.get(b[:3], 0) + 1
    usual = {c: max(row, key=row.get) for c, row in votes.items()}
    for y in range(out.height):
        for x in range(out.width):
            b = s_px[x, y]
            if b[3] == 0 or not is_sparkle(b[:3]):
                continue
            a = n_px[x, y]
            if a[3] == 0:
                s_px[x, y] = (0, 0, 0, 0)
            elif usual.get(a[:3], b[:3]) != b[:3]:
                s_px[x, y] = usual[a[:3]] + (a[3],)
    return out


def bake_species(kind: str, dex: int, variant: str, override, report: bool,
                 out_root: Path | None = None, src: Path | None = None,
                 roles: dict | None = None) -> dict | None:
    """`roles` (direction -> (walkA, walkB, runBase) columns, a normal sheet's `detected`):
    use these columns instead of detecting them. A shiny is its normal sheet recoloured, so it
    takes the normal sheet's: detected on its own, the shiny's sparkle (or a recolour) could
    pick other columns, and the shiny walked with another gait (116 HGSS sheets did)."""
    src = src or find_source(kind, dex, variant)
    if not src:
        return None
    im = Image.open(src).convert("RGBA")
    if GEN9_FOLLOWERS in src.parents or GEN9_FOLLOWERS.with_name(GEN9_FOLLOWERS.name + " shiny") in src.parents:
        im = halve(im)
    w, h = im.size
    cw, ch = w // GRID_COLS, h // GRID_ROWS

    frames = {}  # (direction, role) -> Image
    detected = {}  # direction -> (walkA_col, walkB_col, runBase_col), for the report
    all_tiles = {d: {c: crop_tile(im, c, row, cw, ch) for c in range(GRID_COLS)}
                 for d, row in DIRECTION_ROW.items()}
    shared = None
    if kind != "hgss" and not override:
        shared = detect_roles_shared(list(all_tiles.values()))
    for direction, row in DIRECTION_ROW.items():
        tiles = all_tiles[direction]
        walk_a, walk_b, run_base = (override and detect_roles({}, override)) or (roles or {}).get(direction)             or shared or detect_roles({1: tiles[1], 2: tiles[2], 3: tiles[3]}, None)
        detected[direction] = (walk_a, walk_b, run_base)
        frames[(direction, "stand")] = tiles[0]
        frames[(direction, "walkA")] = tiles[walk_a]
        frames[(direction, "walkB")] = tiles[walk_b]
        frames[(direction, "runBase")] = tiles[run_base]
        frames[(direction, "runA")] = tiles[walk_b]  # reuse: run-A = walk-B's art
        frames[(direction, "runB")] = tiles[walk_a]  # reuse: run-B = walk-A's art

    if report:
        return {"src": src, "cell": (cw, ch), "detected": detected}

    sheet = Image.new("RGBA", (cw, ch * FRAME_COUNT), (0, 0, 0, 0))
    for i, key in enumerate(OUTPUT_FRAMES):
        sheet.paste(frames[key], (0, i * ch))
    scale = 1.0
    if kind != "hgss" and out_root is not None:
        scale = water_scale(sheet, land_reference(out_root, dex, variant))
        sheet = scale_and_trim(sheet, scale)
        cw, ch = sheet.width, sheet.height // FRAME_COUNT
    return {"image": sheet, "cell": (cw, ch), "detected": detected, "scale": scale}


# ------------------------------------------------------------- pokeemerald forms
# A form drawn by pokeemerald-expansion's followers (form_art_map.EMERALD_FORM_ART):
# overworld.png is a 16-colour strip of eight 32x32 frames -- down A/B, up A/B,
# left A/B, right A/B -- whose palette index 0 is the transparent colour; the
# colours come from overworld_normal.pal / overworld_shiny.pal (JASC). The sheet is
# enlarged (nearest neighbour) so the body stands as tall as the base species' own
# HGSS sheet, so it is the right size with or without gen3-hd-sprites. The 18-frame layout has no right-facing frames (the renderer
# mirrors left), so the strip's own right frames go unused. Its swimming sheet is
# cut from the same frames the way the HGSS swim art is drawn: the body ends in a
# bowl of foam, as much of it above the water as the base species' own swim sheet
# shows, padded by WATER_PAD like the swimming pack.
EMERALD_FRAME = 32
EMERALD_FIRST = {"down": 0, "up": 2, "left": 4}  # frame A of each direction; B follows
FOAM = (232, 232, 248, 255)


def read_jasc(path: Path) -> list[tuple[int, int, int]]:
    lines = path.read_text(encoding="utf-8").split()
    if lines[:2] != ["JASC-PAL", "0100"]:
        raise ValueError(f"{path}: not a JASC palette")
    count = int(lines[2])
    nums = [int(x) for x in lines[3:3 + count * 3]]
    return [tuple(nums[i:i + 3]) for i in range(0, len(nums), 3)]


def emerald_strip(folder: Path, variant: str) -> Image.Image | None:
    """The overworld strip in `variant`'s colours, index 0 transparent."""
    png, pal = folder / "overworld.png", folder / f"overworld_{variant}.pal"
    if not (png.is_file() and pal.is_file()):
        return None
    src = Image.open(png)
    if src.mode != "P":
        raise ValueError(f"{png}: expected a paletted PNG")
    colours = read_jasc(pal)
    idx = src.load()
    out = Image.new("RGBA", src.size, (0, 0, 0, 0))
    px = out.load()
    for y in range(src.height):
        for x in range(src.width):
            i = idx[x, y]
            if i != 0 and i < len(colours):
                px[x, y] = colours[i] + (255,)
    return out


def emerald_land_sheet(strip: Image.Image) -> Image.Image:
    """The 18-frame sheet: stand = frame A; the walk alternates B and A (the GBA
    follower's own two-frame walk); there is no running art, so the run reuses it."""
    f = EMERALD_FRAME
    tiles = {}
    for direction, first in EMERALD_FIRST.items():
        a = strip.crop((first * f, 0, (first + 1) * f, f))
        b = strip.crop(((first + 1) * f, 0, (first + 2) * f, f))
        tiles.update({(direction, "stand"): a, (direction, "walkA"): b, (direction, "walkB"): a,
                      (direction, "runBase"): a, (direction, "runA"): b, (direction, "runB"): a})
    sheet = Image.new("RGBA", (f, f * FRAME_COUNT), (0, 0, 0, 0))
    for i, key in enumerate(OUTPUT_FRAMES):
        sheet.paste(tiles[key], (0, i * f))
    return sheet


def stand_height(sheet: Image.Image) -> float | None:
    """Median body height of the three standing frames of an 18-frame sheet."""
    fh = sheet.height // FRAME_COUNT
    hs = []
    for i in range(3):
        box = sheet.crop((0, i * fh, sheet.width, (i + 1) * fh)).getchannel("A").getbbox()
        if box:
            hs.append(box[3] - box[1])
    return sorted(hs)[len(hs) // 2] if hs else None


def swim_keep(out_root: Path, dex: int, variant: str) -> float:
    """Share of the body the base species' own swim sheet shows (land vs swimming
    standing height, less the swimming pack's padding); 0.75 without one."""
    land = out_root / "hgss" / f"{dex:03d}-{variant}.png"
    swim = out_root / "swimming" / f"{dex:03d}-{variant}.png"
    if not (land.is_file() and swim.is_file()):
        return 0.75
    lh = stand_height(Image.open(land).convert("RGBA"))
    sh = stand_height(Image.open(swim).convert("RGBA"))
    if not (lh and sh):
        return 0.75
    return max(0.6, min(0.95, sh / lh))


def emerald_swim_sheet(land: Image.Image, keep: float) -> Image.Image:
    """Each frame cut at one shared waterline (`keep` of the body above it), its last
    rows a foam bowl -- solid at the bottom, stepping out about 2 px per row to the
    body's edge, foam on the ends -- then padded by WATER_PAD on every side."""
    fw, fh = land.width, land.height // FRAME_COUNT
    frames = [land.crop((0, i * fh, fw, (i + 1) * fh)) for i in range(FRAME_COUNT)]
    cuts = []
    for fr in frames:
        box = fr.getchannel("A").getbbox()
        if box:
            cuts.append(box[1] + keep * (box[3] - box[1]))
    w = round(sorted(cuts)[len(cuts) // 2]) if cuts else fh
    w = max(3, min(fh, w))
    widths = []
    for fr in frames:
        row = [x for x in range(fw) if fr.getpixel((x, max(0, w - 3)))[3] > 0]
        if row:
            widths.append(row[-1] - row[0] + 1)
    depth = 3 if widths and sorted(widths)[len(widths) // 2] >= 14 else 2
    cw, ch = fw + 2 * WATER_PAD, w + 2 * WATER_PAD
    out = Image.new("RGBA", (cw, ch * FRAME_COUNT), (0, 0, 0, 0))
    for i, fr in enumerate(frames):
        cut = fr.crop((0, 0, fw, w))
        px = cut.load()
        top = w - depth
        xs = [x for y in range(max(0, top - 1), top + 1) for x in range(fw) if px[x, y][3] > 0]
        if xs:
            left, right = min(xs), max(xs)
            step = min(2.0, (right - left + 1) / 8.0)
            edge = 2 if right - left + 1 >= 14 else 1
            for k in range(depth):
                lo, hi = left + round(k * step), right - round(k * step)
                y = top + k
                for x in range(fw):
                    if x < lo or x > hi:
                        px[x, y] = (0, 0, 0, 0)
                    elif k == depth - 1 or x < lo + edge or x > hi - edge:
                        px[x, y] = FOAM
        out.paste(cut, (WATER_PAD, i * ch + WATER_PAD), cut)
    return out


def match_scale(out_root: Path, dex: int, land: Image.Image) -> float:
    """How much to enlarge a form's sheet so its body stands as tall as its base
    species' own land sheet (1 when there is none to compare with, or it is not
    smaller). Baked into the art, so the size is right without gen3-hd-sprites."""
    base = out_root / "hgss" / f"{dex:03d}-normal.png"
    if not base.is_file():
        return 1.0
    want, have = stand_height(Image.open(base).convert("RGBA")), stand_height(land)
    if not (want and have) or want <= have:
        return 1.0
    return want / have


def scale_sheet(sheet: Image.Image, scale: float) -> Image.Image:
    """Every frame enlarged by `scale`, nearest neighbour (crisp edges, a few rows and
    columns doubled when the scale is not a whole number)."""
    if scale == 1.0:
        return sheet
    fw, fh = sheet.width, sheet.height // FRAME_COUNT
    nw, nh = round(fw * scale), round(fh * scale)
    out = Image.new("RGBA", (nw, nh * FRAME_COUNT), (0, 0, 0, 0))
    for i in range(FRAME_COUNT):
        frame = sheet.crop((0, i * fh, fw, (i + 1) * fh)).resize((nw, nh), Image.NEAREST)
        out.paste(frame, (0, i * nh))
    return out


SPRITECOLLAB = ROOT.parent.parent / "SpriteCollab" / "sprite"


def spritecollab_shiny(dex: int, form: str, pmd_folder, normal: Image.Image) -> Image.Image | None:
    """`normal` recoloured with the form's SpriteCollab normal -> shiny colour shifts (its
    Walk, else its Idle: the two sheets are pixel-aligned, and the shift maps colours, so it
    applies to HGSS art too -- generate_pmd_sprites.shift_recolorer). None when SpriteCollab
    has no real shiny for the form."""
    if not pmd_folder:
        return None
    import generate_pmd_sprites as pmd  # the recolourer; lazily, only a few forms need it
    from form_art_map import SHINY_DIR_OVERRIDE
    base = SPRITECOLLAB / f"{dex:04d}"
    folder = base / pmd_folder
    shiny_dir = base / (SHINY_DIR_OVERRIDE.get((dex, form)) or f"{pmd_folder}/0001")
    for anim in ("Walk", "Idle"):
        n_path, s_path = folder / f"{anim}-Anim.png", shiny_dir / f"{anim}-Anim.png"
        if not (n_path.is_file() and s_path.is_file()):
            continue
        n_img, s_img = Image.open(n_path).convert("RGBA"), Image.open(s_path).convert("RGBA")
        if pmd.real_shiny(n_img, s_img) is None:
            continue
        recolor = pmd.shift_recolorer(n_img, s_img, same_outline=True)
        if recolor is not None:
            return recolor(normal)
    return None


def bake_emerald(out_root: Path, dex: int, form: str, folder: Path, force: bool, stats: dict) -> None:
    """Writes hgss/ and swimming/ <dex3>-<form>-<normal|shiny>.png for one form,
    enlarged to its base species' size (match_scale, from the normal sheet)."""
    scale = None
    for variant in ("normal", "shiny"):
        strip = emerald_strip(folder, variant)
        if strip is None:
            stats["missing_source"] += 1
            continue
        land = emerald_land_sheet(strip)
        if scale is None:
            scale = match_scale(out_root, dex, land)
        land = scale_sheet(land, scale)
        # one waterline for both colours (the base species' normal sheets decide it)
        for kind, sheet in (("hgss", land), ("swimming", emerald_swim_sheet(land, swim_keep(out_root, dex, "normal")))):
            path = out_root / kind / f"{dex:03d}-{form}-{variant}.png"
            if path.exists() and not force:
                stats["skipped_existing"] += 1
                continue
            path.parent.mkdir(parents=True, exist_ok=True)
            sheet.save(path, "PNG", optimize=True)
            stats["written"] += 1


# (kind, dex) -> (walkA_col, walkB_col, runBase_col). Pins a known-bad
# auto-detection permanently, so a future full rebake (no --species-override
# on the command line) doesn't regress it -- same escape-hatch idea as
# Wilds of Kanto Revival's own MANUAL_OVERRIDES, confirmed by eye against
# the raw source grid, not re-guessed. Keyed by (kind, dex), NOT dex alone
# -- different kinds are independent source art with their own column
# layouts (confirmed: Charizard's levitates grid auto-detects a DIFFERENT
# or column mapping than its hgss grid, and is internally consistent
# across all 3 directions there -- correct as detected, do not touch).
MANUAL_OVERRIDES: dict[tuple[str, int], tuple[int, int, int]] = {
    # Charizard (dex 6), hgss/land only, "up" row: auto-detect paired the
    # wings-folded extreme pose (col 2) with a wings-spread pose (col 3) as
    # the walk-A/walk-B cycle, producing a visible snap between a folded
    # and a spread-wing pose every step. down/left correctly pair cols 1 &
    # 3 (both subtle wings-spread variants) and reserve col 2 (folded) for
    # running only -- forcing that same (1, 3, 2) mapping onto "up" fixes
    # it to match.
    ("hgss", 6): (1, 3, 2),
    # WoobleDex's Generation X evolutions (tools/gen10_art.py): columns 1 / 2 are its walk
    # (a step up, leaning left / right), 3 the run base -- fixed by construction, never guessed
    # (Baronguard's back view auto-detected another pairing).
    **{("hgss", dex): (1, 2, 3) for dex in (1027, 1028, 1030, 1031, 1033, 1034)},
}


def parse_overrides(raw: str) -> dict[int, tuple[int, int, int]]:
    out = {}
    if not raw:
        return out
    for entry in raw.split(";"):
        entry = entry.strip()
        if not entry:
            continue
        dex_str, cols = entry.split(":", 1)
        a, b, c = (int(x) for x in cols.split(","))
        out[int(dex_str)] = (a, b, c)
    return out


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--kind", default="all", help="hgss, swimming, levitates, or all (comma list ok)")
    ap.add_argument("--species", default=None, help="comma list of dex numbers to limit to")
    ap.add_argument("--max-species", type=int, default=None, help="only dex <= this")
    ap.add_argument("--species-override", default="",
                     help="dex:col1,col2,col3[;dex:col1,col2,col3...] -- pins walkA,walkB,runBase "
                          "source columns (1-3) for specific dex, skipping auto-detection")
    ap.add_argument("--force", action="store_true", help="rewrite existing output files")
    ap.add_argument("--report", action="store_true", help="print detected roles, write nothing")
    ap.add_argument("--out-root", default=str(ROOT / "assets/wilds_generated/true_size18"))
    args = ap.parse_args()

    kinds = list(KINDS) if args.kind == "all" else [k.strip() for k in args.kind.split(",") if k.strip()]
    unknown = [k for k in kinds if k not in KINDS]
    if unknown:
        print(f"unknown kind(s): {unknown}; known: {KINDS}", file=sys.stderr)
        return 2

    # WoobleDex's Generation X (#1026-1034) has no Wilds of Kanto art: its raw grids are drawn
    # here first, from the reference folder (tools/gen10_art.py; nothing without it)
    if "hgss" in kinds and not args.report:
        import gen10_art
        if gen10_art.write():
            print("Generation X: raw grids written (tools/gen10_art.py)")

    cli_overrides = parse_overrides(args.species_override)
    species_filter = None
    if args.species:
        species_filter = {int(x) for x in args.species.split(",") if x.strip()}

    out_root = Path(args.out_root)
    stats = {"written": 0, "skipped_existing": 0, "missing_source": 0}

    for kind in kinds:
        dexes = known_dexes(kind)
        if species_filter is not None:
            dexes = [d for d in dexes if d in species_filter]
        if args.max_species is not None:
            dexes = [d for d in dexes if d <= args.max_species]

        out_dir = out_root / kind
        if not args.report:
            out_dir.mkdir(parents=True, exist_ok=True)

        for dex in dexes:
            normal = None
            for variant in ("normal", "shiny"):
                # CLI takes precedence (useful for trying a new override
                # before committing it to MANUAL_OVERRIDES above).
                override = cli_overrides.get(dex) or MANUAL_OVERRIDES.get((kind, dex))
                result = bake_species(kind, dex, variant, override, args.report, out_root,
                                      roles=normal and normal["detected"])
                if result is not None and variant == "normal":
                    normal = result
                elif result is not None and normal is not None and kind == "hgss" and not args.report:
                    result["image"] = desparkle(normal["image"], result["image"])
                if result is None:
                    stats["missing_source"] += 1
                    continue

                if args.report:
                    for direction, (wa, wb, rb) in result["detected"].items():
                        print(f"{kind:9s} dex={dex:4d} {variant:6s} {direction:5s} "
                              f"walkA=col{wa} walkB=col{wb} runBase=col{rb} "
                              f"(src={result['src'].name}, cell={result['cell']})")
                    continue

                out_path = out_dir / f"{dex:03d}-{variant}.png"
                if out_path.exists() and not args.force:
                    stats["skipped_existing"] += 1
                    continue
                result["image"].save(out_path, "PNG", optimize=True)
                stats["written"] += 1

    # Alternate forms (tools/form_art_map.py): HGSS land art only, written as
    # <dex3>-<form>-<normal|shiny>.png beside the base sheets. A form with no raw
    # grid is simply absent and the game draws its base species.
    if "hgss" in kinds:
        out_dir = out_root / "hgss"
        for dex, form, pmd_folder, hgss_variant in FORM_ART:
            if hgss_variant is None or (species_filter is not None and dex not in species_filter):
                continue
            normal_image, normal_roles = None, None
            for variant in ("normal", "shiny"):
                letter = "n" if variant == "normal" else "s"
                if isinstance(hgss_variant, str):  # a file of the Gen 9 follower pack
                    folder = GEN9_FOLLOWERS if variant == "normal" else GEN9_FOLLOWERS.with_name(GEN9_FOLLOWERS.name + " shiny")
                    src = folder / hgss_variant
                else:
                    src = source_dir("hgss", variant) / f"{dex:03d}-b-{letter}-{hgss_variant}.png"
                if not src.is_file():
                    stats["missing_source"] += 1
                    continue
                result = bake_species("hgss", dex, variant, None, args.report, out_root, src=src,
                                      roles=normal_roles)
                if result is None or args.report:
                    continue
                if variant == "normal":
                    normal_image, normal_roles = result["image"], result["detected"]
                elif normal_image is not None:
                    result["image"] = desparkle(normal_image, result["image"])
                if variant == "shiny" and normal_image is not None and result["image"].tobytes() == normal_image.tobytes():
                    # the source's shiny sheet is the normal one (Gen 9 pack: Hisuian
                    # Typhlosion): recoloured with the form's SpriteCollab shiny colours
                    recolored = spritecollab_shiny(dex, form, pmd_folder, normal_image)
                    if recolored is None:
                        print(f"WARN {dex:03d}-{form}: shiny sheet is the normal one, no colours to recolour it")
                    else:
                        result["image"] = recolored
                        print(f"{dex:03d}-{form}: shiny recoloured from SpriteCollab")
                out_dir.mkdir(parents=True, exist_ok=True)
                out_path = out_dir / f"{dex:03d}-{form}-{variant}.png"
                if out_path.exists() and not args.force:
                    stats["skipped_existing"] += 1
                    continue
                result["image"].save(out_path, "PNG", optimize=True)
                stats["written"] += 1

    # Forms drawn from a pokeemerald-expansion checkout (form_art_map.EMERALD_FORM_ART):
    # land and swimming sheets. No checkout: skipped, the game draws its PMD / base art.
    if "hgss" in kinds and not args.report:
        for (dex, form), sub in EMERALD_FORM_ART.items():
            if species_filter is not None and dex not in species_filter:
                continue
            folder = POKEEMERALD / "graphics" / "pokemon" / sub
            if not folder.is_dir():
                stats["missing_source"] += 2
                continue
            bake_emerald(out_root, dex, form, folder, args.force, stats)

    if args.report:
        print("\n(report mode: nothing written)")
    else:
        print(f"\nwrote {stats['written']} files, skipped {stats['skipped_existing']} existing "
              f"(--force to rewrite), {stats['missing_source']} had no source art")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
