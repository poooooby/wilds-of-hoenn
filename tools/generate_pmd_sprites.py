#!/usr/bin/env python3
"""Bake PMDCollab (SpriteCollab) Walk and Idle sprites for the PMDCollab
Sprite Style.

SpriteCollab ships, per species, `sprite/<dex4>/AnimData.xml` plus
`<Anim>-Anim.png` sheets: one COLUMN per animation frame, 8 ROWS for the
directions (Down, DownRight, Right, UpRight, Up, UpLeft, Left, DownLeft --
confirmed against a real sheet), plus `<Anim>-Shadow.png` whose single white
pixel per frame marks the ground point. This tool keeps only what the engine
can use -- the Walk and Idle animations in the four cardinal directions
(Down, Right, Up, Left; PMD draws Left itself, nothing is mirrored) -- and
writes:

    assets/pmd/walk/<dex>-normal.png   (and -shiny.png when SpriteCollab has one)
    assets/pmd/idle/<dex>-normal.png
    assets/pmd/foam<anim>/<dex>-normal.png  swim band (foam bowl) for a swimming Pokemon (see bake_water)
    assets/pmd/portraits/<dex>-normal.png  (and -shiny.png) emotion sheets, 40x40 cells
    assets/pmd/portraits.json          which emotions each species' sheet has, in column order
    assets/pmd/index.json              per-species frame size, durations, anchor
    assets/pmd/CREDITS.txt             attribution (CC BY-NC 4.0) for what was baked

Sheet layout of an output PNG: columns = animation frames, rows = the four
directions in the order DIRECTIONS below. Every cell has the same size: the
union of the opaque bounds of ALL frames of the animation (one shared crop
window -- never per-frame trimming, which makes animations jitter), plus a
transparent GUTTER on every side so neighbouring frames can never bleed into
each other when the sampler blends. Pixels are copied, never resampled.

The index also records a per-species `scale` (the true-size logic, see
true_size_scale: up only, never below 1).

The index records, per animation, `cw`/`ch` (cell size), `cols`, `durations`
(60 Hz ticks, straight from AnimData.xml) and `ax`/`ay` (the ground point
inside a cell; the renderer puts that point on the tile's feet position) and
`waterline` / `bowl` (where a swimming Pokemon's foam bowl ends and how deep it is) and
`foot` (the art's median bottom edge; a non-flyer whose art hovers above its shadow point
is grounded there, see lib/sprite_source.lua) and `top` (the highest row any frame reaches:
the Sweet Scent hearts float above it, PmdRenderer:headLift).

    python3 tools/generate_pmd_sprites.py
    python3 tools/generate_pmd_sprites.py --species 6,25,252 --force
    python3 tools/generate_pmd_sprites.py --src ../../SpriteCollab

The output is gitignored (assets/pmd/); scripts/build-mod.py packs it into
the release atlas (tools/generate_sprite_atlases.py families pmd_walk and
pmd_idle) and ships index.json and CREDITS.txt as they are.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
from form_art_map import FORM_ART, SHINY_DIR_OVERRIDE  # noqa: E402
from pmd_official import community_edits, community_redraw, official_anims, official_emotions  # noqa: E402
from pmd_rip import load_map as load_rip_map  # noqa: E402
import pmd_shiny_fix  # noqa: E402
import gen10_art  # noqa: E402
DEFAULT_SRC = ROOT.parent.parent / "SpriteCollab"
DEFAULT_OUT = ROOT / "assets" / "pmd"

INDEX_VERSION = 1
# The format of a ROM rebuild (jobs/pmd_rip.lua's cache files). Part of every `ripVersion`:
# raise it when the job's output changes, so players' caches are rebuilt.
RIP_FORMAT = 1
MAX_DEX = 1025
GUTTER = 2
ANIMS = ("walk", "idle")  # output names; SpriteCollab names are Walk / Idle
# Used by the overworld fights (the Battler's blows and a struck Pokemon's flinch);
# a species without one simply plays a rapid Idle instead, so they never fail a bake.
OPTIONAL_ANIMS = ("attack", "hurt", "fly", "mount", "hop", "sleep", "dance", "rotate",
                  "rearup", "eat", "nap", "wake", "bite", "faint", "sit", "lookup", "leapforth")
# SpriteCollab: Attack (else Strike) / Hurt / Hover / Hop / Sleep / Dance / Rotate, and for
# Wild Ecology (lib/eco*.lua) RearUp / Eat / EventSleep / Wake / Bite.
# Output name -> SpriteCollab animation name when they differ.
SOURCE_ANIM = {"fly": "Hover", "rearup": "RearUp", "nap": "EventSleep", "lookup": "LookUp",
               "leapforth": "LeapForth"}
# Wild Ecology's animations are baked only from a REAL sheet of that name: an AnimData entry
# that is a <CopyOf> another animation (RearUp copying Idle ...) is not that pose. Eat's sheet
# has one row (no facing): eight_rows repeats it for every direction, like Sleep.
#   rearup -- a whale surfacing / a fish breaching / a pack's howl (RearUp, ~140 species)
#   eat    -- a herd grazing, a Pokemon at rest (Eat, ~225 species)
#   nap    -- asleep facing its way (EventSleep, ~225; the one-row Sleep has no facing)
#   wake   -- waking from it (Wake)
#   bite   -- a hunter's catch (Bite: Carvanha, Sharpedo, Seviper, Trapinch ...)
#   sleep  -- curled up asleep, one row (Sleep, every Gen 1-3 species): a day Pokemon at night,
#             a night one by day (lib/eco_sleep.lua), Slakoth on its tree top (Local Scenes)
#   faint  -- a knocked-out Pokemon keeling over (Faint: a hunt's prey, the Battler's foe)
#   sit    -- sitting down to rest, seen from behind (Sit, one row)
#   lookup -- looking up at a bird flying over, seen from behind (LookUp, one row)
#   leapforth -- a startled Pokemon's bound away up the screen (LeapForth, one row seen from
#             behind for nearly every species; the art itself climbs about a tile)
ECO_ANIMS = {"rearup", "eat", "nap", "wake", "bite", "sleep", "faint", "sit", "lookup", "leapforth"}
# One-row animations that are BACK views (PMD's "looking at the sky" cutscene poses): baked
# with `facing = "up"`, so the game turns the Pokemon away from the camera to play them.
BACK_VIEW_ANIMS = {"sit", "lookup", "leapforth"}
# Played once and held on their last frame (lib/pmd_renderer.lua ONCE): stand on frame 0, not
# the duration-weighted median (LeapForth's frames after the first are all in the air).
FOOT_FIRST_FRAME = {"leapforth"}
# "fly" (a flying Pokemon in the sky, lib/sky_flyers.lua): a REAL Hover-Anim.png only (an
# AnimData "Hover" that is a <CopyOf> another animation -- Zubat's Shoot, Applin's Charge --
# is not flight art), unless the species is listed here (the flyer audit, national dex ->
# the SpriteCollab animation it flies with). "Walk" bakes nothing: the runtime already flies
# a species without a "fly" sheet with its Walk loop. Species the audit ruled out as flyers
# altogether are Config.FLYERS.notBirds (lib/config.lua), not here.
FLY_SOURCE = {
    12: "Walk", 16: "FlapAround", 17: "FlapAround", 18: "FlapAround", 41: "Walk",
    83: "Attack", 123: "Attack", 144: "Walk", 145: "Walk", 149: "Special0", 164: "Walk",
    169: "Walk", 187: "Walk", 188: "Walk", 193: "Walk", 198: "Walk", 207: "Walk", 227: "Walk",
    267: "Walk", 276: "FlapAround", 277: "FlapAround", 279: "Walk", 373: "Walk", 416: "Walk",
    425: "Walk", 426: "Walk", 441: "Attack", 469: "Walk", 519: "FlapAround", 527: "Walk",
    561: "Attack", 566: "Attack", 580: "FlapAround", 581: "FlapAround", 627: "FlapAround",
    630: "Walk", 661: "FlapAround", 701: "Attack", 714: "Walk", 722: "Attack", 723: "Attack",
    741: "Hop", 821: "FlapAround", 845: "Attack", 931: "Attack", 940: "Attack", 941: "Walk",
}
# FlapAround is not a loop in one direction: each row is a full turn, starting facing that
# row's direction, two frames (wings in, wings out) per direction. Its first two frames are
# that direction's wing beat; they are baked as the loop, each held FLAP_TICKS.
FLAP_PICK = [0, 1]
FLAP_TICKS = 6


def fly_meta(dex: int, anims: dict) -> dict | None:
    """The AnimData entry the "fly" sheet is baked from, or None (no fly sheet)."""
    name = FLY_SOURCE.get(dex)
    if name is None:
        meta = anims.get("Hover")
        return meta if meta and meta.get("source") == "Hover" else None
    if name == "Walk":
        return None
    meta = anims.get(name)
    if meta and name == "FlapAround":
        meta = dict(meta, pick=FLAP_PICK, pickDurations=[FLAP_TICKS] * len(FLAP_PICK))
    return meta
# "mount" (the Pokemon carrying the player when they use Fly, lib/fly_mount.lua): only species
# that can learn Fly (HM02 in the cart's TM/HM data, plus National Dex Gen 3's `teach` lists;
# their forms too), drawn the way FireRed's fly bird is -- turned three-quarters toward the
# camera, heading down-left: the DOWN-LEFT row (PMD row 7) of its best flight animation, baked
# as one row. Which animation: MOUNT_SOURCE (the 2026-11 mount audit, every Fly user without
# real flight art compared by eye: Double = Double Team, which shows most of them airborne,
# wings beating; Charge a held glide; NO_FLIGHT below gets none), else a real Hover, else the FLY_SOURCE pick (not
# "Walk"), else Walk (Articuno, Latios, Rayquaza ... already fly in theirs). STEADY_MOUNT
# animations bob up and down in the art (Double Team): each frame is moved so its body stays
# put (the rider is not bobbed with it), keeping the wing beat.
FLY_LEARNERS = {
    6, 16, 17, 18, 21, 22, 83, 84, 85, 142, 144, 145, 146, 149, 151, 163, 164, 169, 176, 178, 198,
    225, 227, 249, 250, 276, 277, 278, 279, 329, 330, 333, 334, 357, 373, 380, 381, 384,
    396, 397, 398, 425, 426, 430, 441, 468, 487, 493, 519, 520, 521, 527, 528, 561, 567, 580, 581,
    623, 627, 628, 629, 630, 635, 637, 641, 642, 643, 644, 645, 646, 649, 661, 662, 663, 701, 714,
    715, 717, 731, 732, 733, 738, 741, 780, 785, 792, 797, 804, 821, 822, 823, 841, 845, 887, 890,
    905, 931, 940, 941, 962, 973, 993, 1005, 1016,
}
MOUNT_SOURCE = {
    6: "Double", 151: "Walk", 163: "Double", 178: "Double", 198: "FlapAround",
    330: "FlapAround", 373: "Charge", 487: "Double", 629: "Double", 641: "Double",
    642: "Double", 643: "Charge", 645: "Double", 717: "Double", 792: "Double", 797: "Double",
}
# No flying art at all (every animation stands upright, or a flightless bird): no mount sheet,
# Pidgeot flies for them (lib/config.lua Config.FLY_MOUNT.noFlight, which also has Giratina's
# Altered Forme -- its Origin Forme flies, so 487 is baked)
NO_FLIGHT = {84, 85, 225, 493, 623, 644, 646, 649}
STEADY_MOUNT = {"Double", "Hop"}
MOUNT_ROW = 7  # PMD's 8-row order: Down, DownRight, Right, UpRight, Up, UpLeft, Left, DownLeft


def mount_meta(dex: int, anims: dict) -> dict | None:
    """The AnimData entry the "mount" sheet is baked from (its down-left row), or None."""
    if dex not in FLY_LEARNERS or dex in NO_FLIGHT:
        return None
    name = MOUNT_SOURCE.get(dex)
    meta = None
    if name:
        meta = anims.get(name)
        if meta and meta.get("source") != name:
            meta = None
    if meta is None:
        hover = anims.get("Hover")
        if hover and hover.get("source") == "Hover":
            meta, name = hover, "Hover"
    if meta is None and FLY_SOURCE.get(dex) not in (None, "Walk"):
        # an Attack pick lunges about (fine for a bird glimpsed in the sky, not for a mount
        # carrying the player): its Double Team instead
        name = "Double" if FLY_SOURCE[dex] == "Attack" and anims.get("Double") else FLY_SOURCE[dex]
        meta = anims.get(name)
    if meta is None:
        name, meta = "Walk", anims.get("Walk")
    if meta is None:
        return None
    meta = dict(meta, row=MOUNT_ROW, steady=name in STEADY_MOUNT)
    if name == "FlapAround":
        meta.update(pick=FLAP_PICK, pickDurations=[FLAP_TICKS] * len(FLAP_PICK))
    return meta


def steady_shifts(strip: Image.Image, fw: int, fh: int, cols: int) -> list | None:
    """Per frame (dx, dy) moving its art's centre (the mean of its opaque pixels) to where the
    frames' median puts it (see steadied), or None for an empty strip."""
    centres = []
    for c in range(cols):
        a = strip.crop((c * fw, 0, (c + 1) * fw, fh)).getchannel("A")
        px, n, sx, sy = a.load(), 0, 0, 0
        for y in range(fh):
            for x in range(fw):
                if px[x, y]:
                    n, sx, sy = n + 1, sx + x, sy + y
        centres.append((sx / n, sy / n) if n else None)
    have = [c for c in centres if c]
    if not have:
        return None
    mx, my = statistics.median(c[0] for c in have), statistics.median(c[1] for c in have)
    return [(round(mx - c[0]), round(my - c[1])) if c else (0, 0) for c in centres]


def steadied(strip: Image.Image, fw: int, fh: int, cols: int, shifts: list | None = None) -> Image.Image:
    """A one-row strip with each frame moved so its art's centre (the mean of its opaque
    pixels) stays where the frames' median puts it: an animation that bobs in its art
    (Double Team) keeps its pose changes but not the bob. `shifts` = steady_shifts' answer
    (the normal sheet's, so a shiny moves the same way)."""
    if shifts is None:
        shifts = steady_shifts(strip, fw, fh, cols)
    if shifts is None:
        return strip
    out = Image.new(strip.mode, strip.size, (0, 0, 0, 0))
    for c in range(cols):
        cell = strip.crop((c * fw, 0, (c + 1) * fw, fh))
        dx, dy = shifts[c]
        out.paste(cell.crop((max(0, -dx), max(0, -dy), fw - max(0, dx), fh - max(0, dy))),
                  (c * fw + max(0, dx), max(0, dy)))
    return out


# Animations never drawn swimming: no foam band is baked for them.
NO_WATER_ANIMS = {"fly", "mount", "hop", "sleep", "dance", "rotate", "rearup", "eat", "nap", "wake", "bite",
                  "faint", "sit", "lookup", "leapforth"}
# "hop" is baked for every species that has one (SpriteCollab: all of them): a fish's leap out
# of the water (lib/eco_water.lua, lib/water_life.lua), and Wild Ecology's other hops.
# Only for the Local Scenes that use them (lib/local_scenes.lua, Petalburg Woods): Vigoroth
# dancing on a tree top, Silcoon / Cascoon spinning on a silk line.
# (288 Vigoroth: Local Scenes' canopy dancer; 741 Oricorio: a Dancer partner dances -- only a
# REAL Dance sheet, its Pom-Pom form's Dance is a <CopyOf> Shoot)
SCENE_SPECIES = {"dance": {288, 741}, "rotate": {266, 268}}
ALL_ANIMS = ANIMS + OPTIONAL_ANIMS
WALK_FROM_IDLE_MAX_TICKS = 10  # see the Idle-stands-in-for-Walk case in main()

# Output direction -> source row (the 8-row PMD order: Down, DownRight,
# Right, UpRight, Up, UpLeft, Left, DownLeft).
DIRECTIONS = (("down", 0), ("right", 2), ("up", 4), ("left", 6))

# The shiny sprites live in <dex>/<form>/<shiny>: form 0, shiny 0001.
SHINY_SUBDIR = Path("0000") / "0001"
GROUND_MARKER = (255, 255, 255, 255)


def index_key(dex: int, key: str) -> str:
    """The key an entry has in index.json / portraits.json. The runtime looks a base
    species up by tostring(<dex number>) -- "6", NOT the zero-padded "006" its sheet
    files are named with -- and a form by its "<dex3>-<form>" key (lib/form_source.lua)."""
    return str(dex) if key == f"{dex:03d}" else key


def bake_targets(sprite_root: Path, wanted):
    """(dex, key, folder, shiny folder) for every sheet to bake: each base species
    (key "%03d"), then each alternate form SpriteCollab draws (key "%03d-<form>",
    see tools/form_art_map.py; a form whose folder is missing is left out and the
    game draws the base species instead)."""
    for dex in range(1, MAX_DEX + 1):
        if wanted is not None and dex not in wanted:
            continue
        folder = sprite_root / f"{dex:04d}"
        yield dex, f"{dex:03d}", folder, folder / SHINY_SUBDIR
    for dex, form, pmd_folder, _hgss in FORM_ART:
        if not pmd_folder or (wanted is not None and dex not in wanted):
            continue
        folder = sprite_root / f"{dex:04d}" / pmd_folder
        shiny = SHINY_DIR_OVERRIDE.get((dex, form)) or f"{pmd_folder}/0001"
        yield dex, f"{dex:03d}-{form}", folder, sprite_root / f"{dex:04d}" / shiny


def parse_anims(xml_path: Path) -> dict[str, dict]:
    """name -> {fw, fh, durations, source} with <CopyOf> resolved. `source`
    is the anim name whose PNG actually holds the frames."""
    root = ET.parse(xml_path).getroot()
    raw: dict[str, dict] = {}
    for el in root.iterfind("./Anims/Anim"):
        name = (el.findtext("Name") or "").strip()
        if not name:
            continue
        entry = {"copy": (el.findtext("CopyOf") or "").strip() or None}
        if el.find("FrameWidth") is not None:
            entry["fw"] = int(el.findtext("FrameWidth"))
            entry["fh"] = int(el.findtext("FrameHeight"))
            entry["durations"] = [int(d.text) for d in el.iterfind("./Durations/Duration")]
        raw[name] = entry

    def resolve(name: str, seen: tuple[str, ...] = ()) -> dict | None:
        e = raw.get(name)
        if e is None or name in seen:
            return None
        if e["copy"]:
            target = resolve(e["copy"], seen + (name,))
            return dict(target) if target else None
        if "fw" not in e or not e["durations"]:
            return None
        return {"fw": e["fw"], "fh": e["fh"], "durations": e["durations"], "source": name}

    return {name: r for name in raw if (r := resolve(name))}


def load_sheet(folder: Path, anim: str, kind: str) -> Image.Image | None:
    p = folder / f"{anim}-{kind}.png"
    return Image.open(p).convert("RGBA") if p.is_file() else None


def cell_of(sheet: Image.Image, fw: int, fh: int, col: int, row: int) -> Image.Image:
    return sheet.crop((col * fw, row * fh, (col + 1) * fw, (row + 1) * fh))


def ground_point(shadow: Image.Image | None, fw: int, fh: int, cols: int) -> tuple[float, float]:
    """Median of the white ground-marker pixel over the used cells (it is the
    same pixel in every cell of a well-formed sheet); frame bottom-centre if
    the sheet has none."""
    xs, ys = [], []
    if shadow is not None:
        px = shadow.load()
        for _name, row in DIRECTIONS:
            for col in range(cols):
                found = [(x, y)
                         for y in range(row * fh, (row + 1) * fh)
                         for x in range(col * fw, (col + 1) * fw)
                         if px[x, y] == GROUND_MARKER]
                if found:
                    xs.append(sum(p[0] for p in found) / len(found) - col * fw)
                    ys.append(sum(p[1] for p in found) / len(found) - row * fh)
    if not xs:
        return fw / 2.0, float(fh)
    return statistics.median(xs) + 0.5, statistics.median(ys) + 0.5


def union_bounds(sheets: list[Image.Image], fw: int, fh: int, cols: int):
    box = None
    for sheet in sheets:
        for _name, row in DIRECTIONS:
            for col in range(cols):
                b = cell_of(sheet, fw, fh, col, row).getchannel("A").getbbox()
                if b:
                    box = b if box is None else (min(box[0], b[0]), min(box[1], b[1]),
                                                 max(box[2], b[2]), max(box[3], b[3]))
    return box


def compose(sheet: Image.Image, fw: int, fh: int, cols: int, box) -> Image.Image:
    x0, y0, x1, y1 = box
    cw, ch = (x1 - x0) + 2 * GUTTER, (y1 - y0) + 2 * GUTTER
    out = Image.new("RGBA", (cw * cols, ch * len(DIRECTIONS)), (0, 0, 0, 0))
    for r, (_name, row) in enumerate(DIRECTIONS):
        for col in range(cols):
            window = cell_of(sheet, fw, fh, col, row).crop(box)
            out.paste(window, (col * cw + GUTTER, r * ch + GUTTER), window)
    return out


def pick_columns(img: Image.Image | None, fw: int, picks: list[int]) -> Image.Image | None:
    """Only the frame columns `picks` of a sheet, side by side (all rows kept)."""
    if img is None:
        return None
    out = Image.new(img.mode, (fw * len(picks), img.height), (0, 0, 0, 0))
    for i, c in enumerate(picks):
        out.paste(img.crop((c * fw, 0, (c + 1) * fw, img.height)), (i * fw, 0))
    return out


def eight_rows(sheet, fh: int):
    """A one-row sheet (an animation with no facing: Sleep) repeated for all 8 directions."""
    if sheet is None or sheet.height != fh:
        return sheet
    out = Image.new(sheet.mode, (sheet.width, fh * 8), (0, 0, 0, 0))
    for r in range(8):
        out.paste(sheet, (0, r * fh))
    return out


def bake_anim(src_dir: Path, shiny_dir: Path | None, anim_name: str, meta: dict, rip=None):
    """-> (entry, normal_sheet, shiny_sheet|None) or None when unusable. `meta["pick"]`
    keeps only those frame columns (with `pickDurations`): FlapAround's wing beat.

    `rip` = (EosRom, sprite, group) for an OFFICIAL animation: its frames, shadow points, cell
    size and timing come from the ROM (tools/eos_rom.py), SpriteCollab only lends the shiny
    colours (a colour map: the shiny is the normal sheet recoloured, exactly what the game
    rebuilds from a player's ROM, lib/pmd_rip.lua). The entry then carries `rip`, the recipe."""
    source = meta["source"]
    rom_shadow = None
    if rip is not None:
        got = rip[0].group_sheet(rip[1], rip[2])
        if got is None:
            return None
        raw, rom_shadow, rmeta = got
        meta = dict(meta, fw=int(rmeta["fw"]), fh=int(rmeta["fh"]))
        if not meta.get("pick"):
            meta["durations"] = [int(d) for d in rmeta["durations"]]
    fw, fh, durations = meta["fw"], meta["fh"], meta["durations"]
    cols = len(durations)
    if rip is None:
        raw = load_sheet(src_dir, source, "Anim")
    # a one-row animation (Sleep, Eat: no facing) is baked as ONE row, `rows = 1` in the
    # index (lib/pmd_renderer.lua rowIn draws it for every facing): a quarter of the size
    one_row = raw is not None and raw.height == fh
    sheet = eight_rows(raw, fh)
    if sheet is None or sheet.size != (fw * cols, fh * 8):
        return None
    shiny = None
    if shiny_dir is not None:
        shiny = eight_rows(load_sheet(shiny_dir, source, "Anim"), fh)
        if shiny is not None and shiny.size != sheet.size:
            shiny = None
    shiny_map = None
    if rip is not None:
        # the shiny = the ROM's frames in SpriteCollab's shiny colours (never its pixels):
        # a colour map plus the community's touch-ups (shiny_maps -> shinyfix.bin)
        shiny_map = colour_map(sheet, shiny) if shiny is not None else None
        if shiny_map:
            sc_normal = eight_rows(load_sheet(src_dir, source, "Anim"), fh)
            shiny = community_shiny(sheet, sc_normal, shiny, shiny_map)
        else:
            shiny = None
        shadow = eight_rows(rom_shadow, fh)
    else:
        shadow = eight_rows(load_sheet(src_dir, source, "Shadow"), fh)
    row = meta.get("row")
    shifts = None
    if row is not None and not one_row:
        # one row of it (the mount's down-left), baked as a one-row animation
        if meta.get("steady") and sheet.height >= (row + 1) * fh:
            shifts = steady_shifts(sheet.crop((0, row * fh, sheet.width, (row + 1) * fh)), fw, fh, sheet.width // fw)

        def only(img):
            if img is None or img.height < (row + 1) * fh:
                return None
            strip = img.crop((0, row * fh, img.width, (row + 1) * fh))
            if meta.get("steady"):
                strip = steadied(strip, fw, fh, img.width // fw, shifts)
            return eight_rows(strip, fh)
        sheet, shiny, shadow = only(sheet), only(shiny), only(shadow)
        if sheet is None:
            return None
        one_row = True
    picks = meta.get("pick")
    if picks:
        sheet, shiny = pick_columns(sheet, fw, picks), pick_columns(shiny, fw, picks)
        shadow = pick_columns(shadow, fw, picks) if shadow is not None and shadow.width >= fw * cols else None
        durations = list(meta["pickDurations"])
        cols = len(durations)
    box = union_bounds([s for s in (sheet, shiny) if s is not None], fw, fh, cols)
    if box is None:
        return None
    ax, ay = ground_point(shadow, fw, fh, cols)
    cw, ch = (box[2] - box[0]) + 2 * GUTTER, (box[3] - box[1]) + 2 * GUTTER
    entry = {
        "cw": cw, "ch": ch, "cols": cols, "durations": durations,
        "ax": round(ax - box[0] + GUTTER, 2), "ay": round(ay - box[1] + GUTTER, 2),
    }
    normal = compose(sheet, fw, fh, cols, box)
    shiny = compose(shiny, fw, fh, cols, box) if shiny is not None else None
    if one_row:
        entry["rows"] = 1
        normal = normal.crop((0, 0, normal.width, ch))
        shiny = shiny.crop((0, 0, shiny.width, ch)) if shiny is not None else None
    if rip is not None:
        recipe = {"s": int(rip[1]), "g": int(rip[2]), "fw": int(fw), "fh": int(fh), "box": [int(v) for v in box]}
        if row is not None:
            recipe["row"] = row
            if shifts:
                recipe["shift"] = [int(v) for d in shifts for v in d]
        if picks:
            recipe["pick"] = list(picks)
        entry["rip"] = recipe
    return entry, normal, shiny


def rip_version(recipes: dict, entries: dict | None = None) -> str:
    """A fingerprint of every recipe (and what the job reads beside them: each official
    animation's cell size, frame count, waterline and bowl) plus RIP_FORMAT: a player's cache
    built for another one is rebuilt (lib/pmd_rip.lua)."""
    body = {"format": RIP_FORMAT, "recipes": recipes}
    if entries is not None:
        body["cells"] = {k: {a: [e[a].get(f) for f in ("cw", "ch", "cols", "rows", "waterline", "bowl")]
                             for a in r} for k, r in recipes.items() for e in [entries[k]] if r}
    return hashlib.sha1(json.dumps(body, sort_keys=True, separators=(",", ":")).encode()).hexdigest()[:16]


def colour_map(normal: Image.Image, shiny: Image.Image | None) -> dict | None:
    """normal RGB -> shiny RGB, by majority over the opaque pixels both sheets share; None
    without a pairing (different sizes, nothing in common)."""
    if shiny is None or shiny.size != normal.size:
        return None
    votes: dict = {}
    for a, b in zip(pixels(normal), pixels(shiny)):
        if a[3] and b[3]:
            votes.setdefault(a[:3], {}).setdefault(b[:3], 0)
            votes[a[:3]][b[:3]] += 1
    if not votes:
        return None
    return {n: max(bs, key=bs.get) for n, bs in votes.items()}


def apply_colour_map(sheet: Image.Image, cmap: dict) -> Image.Image:
    """`sheet` recoloured: each opaque pixel whose RGB is in `cmap` takes the mapped RGB."""
    out = sheet.copy()
    out.putdata([p if not p[3] or p[:3] not in cmap else cmap[p[:3]] + (p[3],) for p in pixels(sheet)])
    return out


def community_shiny(rom: Image.Image, sc_normal: Image.Image | None, sc_shiny: Image.Image,
                    cmap: dict) -> Image.Image:
    """The ROM sheet in PMDCollab's shiny colours: recoloured by `cmap`, then every pixel the
    ROM draws where PMDCollab's normal sheet is the very same pixel and its shiny is drawn
    takes that shiny's colour (its hand touch-ups). Only colours: the shape is the ROM's."""
    out = np.array(apply_colour_map(rom, cmap))
    if sc_normal is None or sc_normal.size != rom.size or sc_shiny.size != rom.size:
        return Image.fromarray(out, "RGBA")
    r, n, s = (np.array(i.convert("RGBA")) for i in (rom, sc_normal, sc_shiny))
    take = (r[..., 3] > 0) & (s[..., 3] > 0) & (r == n).all(axis=2)
    out[take, :3] = s[take, :3]
    return Image.fromarray(out, "RGBA")


def shiny_fixes(normal: Image.Image, shiny: Image.Image, cmap: dict) -> list:
    """[(pixel index, rgb)] where `shiny` is not `normal` through `cmap` (drawn pixels)."""
    want = np.array(shiny.convert("RGBA"))
    got = np.array(apply_colour_map(normal, cmap))
    diff = (got[..., 3] > 0) & (want[..., 3] > 0) & (got[..., :3] != want[..., :3]).any(axis=2)
    ys, xs = np.nonzero(diff)
    w = want.shape[1]
    return [(int(y) * w + int(x), tuple(int(v) for v in want[y, x, :3])) for y, x in zip(ys, xs)]


def map_list(cmap: dict, keep_same: bool = False) -> list:
    """A colour map as index.json keeps it: [r, g, b, r2, g2, b2, ...] (changed colours only,
    unless `keep_same`: an animation's exceptions must say "this one stays")."""
    out = []
    for n in sorted(cmap):
        if keep_same or cmap[n] != n:
            out += list(n) + list(cmap[n])
    return out


def shiny_maps(entry: dict, ripped: list, key: str | None = None, fixes: dict | None = None) -> None:
    """The shiny colours of a species' ROM-baked animations as the game rebuilds them: one
    species map (`entry["shinyMap"]`, the majority answer per colour) plus, on an animation
    whose own shiny differs from it, that animation's exceptions (`rip.smap`), plus the
    pixels no map can say (PMDCollab's touch-ups, community_shiny) into `fixes`
    ("<anim>/<key>" -> [(pixel, rgb)], tools/pmd_shiny_fix.py). Maps + fixes applied to the
    normal sheet give the baked shiny back exactly."""
    per_anim, votes = {}, {}
    for anim, normal, shiny in ripped:
        if shiny is None:
            continue
        m = colour_map(normal, shiny) or {}
        per_anim[anim] = m
        for n, sc in m.items():
            votes.setdefault(n, {}).setdefault(sc, 0)
            votes[n][sc] += 1
    species = {n: max(bs, key=bs.get) for n, bs in votes.items()}
    if any(species[n] != n for n in species):
        entry["shinyMap"] = map_list(species)
    for anim, m in per_anim.items():
        diff = {n: sc for n, sc in m.items() if species.get(n, n) != sc}
        if diff:
            entry[anim]["rip"]["smap"] = map_list(diff, keep_same=True)
    if fixes is not None and key is not None:
        for anim, normal, shiny in ripped:
            if shiny is not None:
                fixes[f"{anim}/{key}"] = shiny_fixes(normal, shiny, {**species, **per_anim[anim]})


# True size. The HGSS 18-frame bake (tools/generate_true_size_18frame.py) draws
# every species at its own real-world relative size; PMD art is usually
# larger than that, so the rule is UP ONLY: a species whose PMD sprite is
# clearly smaller than its HGSS sprite is drawn at a larger scale (quarter
# steps, at most TRUE_SIZE_MAX), everything else stays at exactly 1 -- PMD's
# own art is never downscaled. Needs the HGSS bake; without it every scale is 1.
HGSS_DIR = ROOT / "assets" / "wilds_generated" / "true_size18" / "hgss"
TRUE_SIZE_MAX = 2.0
TRUE_SIZE_MIN = 1.25  # below this the difference isn't worth uneven pixels


def median_height(sheet: Image.Image, cells: list[tuple[int, int]], cw: int, ch: int) -> float | None:
    hs = []
    for x, y in cells:
        box = sheet.crop((x, y, x + cw, y + ch)).getchannel("A").getbbox()
        if box:
            hs.append(box[3] - box[1])
    return statistics.median(hs) if hs else None


def true_size_scale(dex: int, key: str, walk_sheet: Image.Image, walk: dict) -> float:
    p = HGSS_DIR / f"{key}-normal.png"
    if not p.is_file():  # a form with no HGSS sheet of its own is sized like its base
        p = HGSS_DIR / f"{dex:03d}-normal.png"
    if not p.is_file():
        return 1.0
    hgss = Image.open(p).convert("RGBA")
    fh = hgss.height // 18
    ref = median_height(hgss, [(0, i * fh) for i in range(9)], hgss.width, fh)
    cw, ch, cols = walk["cw"], walk["ch"], walk["cols"]
    own = median_height(walk_sheet, [(c * cw, r * ch) for r in range(len(DIRECTIONS)) for c in range(cols)], cw, ch)
    if not ref or not own:
        return 1.0
    ratio = min(TRUE_SIZE_MAX, ref / own)
    ratio = round(ratio * 4) / 4
    return ratio if ratio >= TRUE_SIZE_MIN else 1.0


# Water. PMDCollab has no swimming art, so a Pokemon on water is drawn SWIMMING the way
# the HGSS swimming sheets draw it: the body ends in a bowl of foam (232, 232, 248 --
# their colour). Measured on those sheets, the bowl's bottom row is solid foam, and each
# row above it steps OUT by about 2 px per side, foam on its ends, until it meets the
# body's own edge; the body outside the bowl is cut away. So the bowl follows the
# width of each frame (narrow front/back, wide side views).
#
# Drawn in two parts (lib/pmd_renderer.lua), neither a second copy of the art:
#   * the animation sheet itself, its quad cut off at the TOP of the bowl
#     (`waterline - bowl` rows);
#   * a BAND sheet (assets/pmd/foam<anim>/<key>-<normal|shiny>.png) with the sheet's
#     exact layout, holding only the bowl rows: the body pixels inside the bowl plus the
#     foam. Mostly transparent, so tiny; same pivot as the sheet, so it lines up at any
#     size (gen3-hd-sprites).
# How much of the body shows is the species' OWN HGSS ratio (swimming height / land
# height, hgss_keep) when it has HGSS swim art, else WATER_KEEP.
WATER_KEEP = 0.80          # share of the body above the water without HGSS swim art
KEEP_RANGE = (0.65, 0.92)  # clamp of an HGSS-derived share
FOAM = (232, 232, 248, 255)
SWIM_DIR = ROOT / "assets" / "wilds_generated" / "true_size18" / "swimming"


def hgss_keep(dex: int, key: str, fallback: float) -> float:
    """Share of the body an HGSS swim sprite shows: median stand height of the swimming
    sheet over that of the land sheet (a form without its own uses its base species)."""
    def height(folder: Path):
        p = folder / f"{key}-normal.png"
        if not p.is_file():
            p = folder / f"{dex:03d}-normal.png"
        if not p.is_file():
            return None
        im = Image.open(p).convert("RGBA")
        fh = im.height // 18
        return median_height(im, [(0, i * fh) for i in range(3)], im.width, fh)
    swim, land = height(SWIM_DIR), height(HGSS_DIR)
    if not swim or not land:
        return fallback
    return max(KEEP_RANGE[0], min(KEEP_RANGE[1], swim / land))


def cells_of(entry: dict):
    cw, ch = entry["cw"], entry["ch"]
    for r in range(entry.get("rows", len(DIRECTIONS))):
        for c in range(entry["cols"]):
            yield c * cw, r * ch


def waterline_of(sheet: Image.Image, entry: dict, keep: float) -> int | None:
    """Row (cell pixels, exclusive) where the bowl ends: per frame, `keep` of the way
    from the body's top to its bottom; the median over the frames (one cut per
    animation). None when the sheet has no visible body."""
    cw, ch = entry["cw"], entry["ch"]
    ws = []
    for x, y in cells_of(entry):
        box = sheet.crop((x, y, x + cw, y + ch)).getchannel("A").getbbox()
        if box:
            ws.append(box[1] + keep * (box[3] - box[1]))
    if not ws:
        return None
    return max(3, min(ch, round(statistics.median(ws))))


def foot_of(sheet: Image.Image, entry: dict, first_frame: bool = False) -> float | None:
    """Where the art stands (cell pixels): the bottom edge it shows most of the time --
    the median of the frames' bottom edges, each frame weighted by how long it is held
    (`durations`), so a bouncing sprite (Kakuna's Idle: 40 ticks resting on its shadow,
    a few short hops) stands on its resting frame, not halfway up its hop. PMD's shadow
    point can sit below the art (Gyarados' coils hover over it); the game grounds such a
    non-flyer here instead (lib/sprite_source.lua). None for an empty sheet."""
    cw, ch = entry["cw"], entry["ch"]
    durations = entry.get("durations") or []
    weighted = []  # (bottom, ticks)
    for x, y in cells_of(entry):
        if first_frame and x // cw != 0:
            continue  # (`first_frame`: where it stands before it leaps -- LeapForth)
        box = sheet.crop((x, y, x + cw, y + ch)).getchannel("A").getbbox()
        if box:
            col = x // cw
            ticks = durations[col] if col < len(durations) and durations[col] > 0 else 1
            weighted.append((box[3], ticks))
    if not weighted:
        return None
    weighted.sort()
    total = sum(t for _, t in weighted)
    lo = hi = None
    seen = 0
    for bottom, ticks in weighted:
        seen += ticks
        if lo is None and seen * 2 >= total:
            lo = bottom
        if seen * 2 > total:
            hi = bottom
            break
    return float((lo + hi) / 2)


def top_of(sheet: Image.Image, entry: dict) -> int | None:
    """The highest the art ever reaches (cell pixels): the smallest top edge over every
    frame and direction. Things floating over a Pokemon (the Sweet Scent hearts) start
    above this, so no frame of the animation covers them. None for an empty sheet."""
    cw, ch = entry["cw"], entry["ch"]
    tops = []
    for x, y in cells_of(entry):
        box = sheet.crop((x, y, x + cw, y + ch)).getchannel("A").getbbox()
        if box:
            tops.append(box[1])
    return min(tops) if tops else None


def pixels(img: Image.Image):
    """Every pixel of img in order (Pillow 12 renamed getdata)."""
    return getattr(img, "get_flattened_data", img.getdata)()



# Shiny from HGSS. SpriteCollab has no shiny art at all for a few dozen species (mostly
# Gen 5+, Alcremie's flavours, Ogerpon's masks). Their HGSS sheets have one, and the HGSS
# normal and shiny sheets are pixel-aligned, so they give the exact normal -> shiny colour
# pairs. Each PMD colour is matched to its nearest HGSS normal colour (CIE Lab) and shifted
# the way that colour shifts to its shiny (in Lab), so the PMD art keeps its own shading;
# colours the HGSS shiny leaves alone (outline, eyes) stay. Index entries get
# `shinyFromHgss`.
def _srgb_to_lab(c):
    def lin(v):
        v /= 255
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(v) for v in c[:3])
    x = (0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047
    y = 0.2126 * r + 0.7152 * g + 0.0722 * b
    z = (0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883
    f = lambda t: t ** (1 / 3) if t > 0.008856 else 7.787 * t + 16 / 116
    fx, fy, fz = f(x), f(y), f(z)
    return (116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))


def _lab_to_srgb(lab):
    L, a, b = lab
    fy = (L + 16) / 116
    fx, fz = fy + a / 500, fy - b / 200
    inv = lambda t: t ** 3 if t ** 3 > 0.008856 else (t - 16 / 116) / 7.787
    x, y, z = inv(fx) * 0.95047, inv(fy), inv(fz) * 1.08883
    rgb = (3.2406 * x - 1.5372 * y - 0.4986 * z, -0.9689 * x + 1.8758 * y + 0.0415 * z,
           0.0557 * x - 0.2040 * y + 1.0570 * z)
    def enc(v):
        v = max(0.0, min(1.0, v))
        v = 12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055
        return int(round(v * 255))
    return tuple(enc(v) for v in rgb)


def hgss_shiny_recolorer(dex: int, key: str):
    """A function sheet -> shiny sheet built from the species' HGSS normal / shiny colour
    pairs (its form's sheets, else its base species'), or None without both HGSS sheets."""
    for name in (key, f"{dex:03d}"):
        n_path, s_path = HGSS_DIR / f"{name}-normal.png", HGSS_DIR / f"{name}-shiny.png"
        if n_path.is_file() and s_path.is_file():
            break
    else:
        return None
    return shift_recolorer(Image.open(n_path).convert("RGBA"), Image.open(s_path).convert("RGBA"))


def real_shiny(normal: Image.Image, shiny: Image.Image | None) -> Image.Image | None:
    """`shiny`, or None when it is a byte-for-byte copy of `normal` (a reference pair with no
    colour change to learn). Not applied to SpriteCollab's own sheets: there a copy is
    deliberate -- Diglett / Dugtrio's Walk is the burrow mound, the same dirt when shiny;
    Pecharunt is shiny-locked."""
    if shiny is None or shiny.size != normal.size:
        return shiny
    return None if shiny.tobytes() == normal.tobytes() else shiny


def walk_recolorer(walk_pair, entry: dict):
    """The species' own shiny Walk as a recolour reference, or None (no SpriteCollab shiny
    Walk, a Walk shiny made from HGSS, or one not lining up with the normal Walk)."""
    if walk_pair[1] is None or entry.get("walk", {}).get("shinyFromHgss"):
        return None
    return shift_recolorer(*walk_pair, same_outline=True)


ALIGN_TOLERANCE = 0.03  # share of a sheet's opaque pixels whose outline may differ


def shift_recolorer(n_img: Image.Image, s_img: Image.Image, same_outline: bool = False):
    """A function sheet -> shiny sheet from two pixel-aligned sheets (normal, shiny): each
    colour is SHIFTED (in Lab) the way its nearest reference colour shifts, so several
    shades never collapse into one (a plain swap to the nearest colour flattened faces and
    detail: Archen's, Marshadow's). A colour the reference has maps exactly. Used with the
    HGSS sheets, and with a species' own shiny Walk for an animation SpriteCollab has no
    shiny of. None when the sheets do not line up: the same size is not enough -- a few
    SpriteCollab shiny Walks are drawn in another pose (Marshadow, Archen), and colour pairs
    read from them are garbage -- so with `same_outline` (a SpriteCollab Walk pair) the
    two sheets' outlines must match too. Not for HGSS: its shiny sheets carry sparkles."""
    if n_img.size != s_img.size:
        return None
    na, sa = n_img.getchannel("A").tobytes(), s_img.getchannel("A").tobytes()
    opaque = sum(1 for a in na if a) or 1
    if same_outline and sum(1 for a, b in zip(na, sa) if (a > 0) != (b > 0)) > opaque * ALIGN_TOLERANCE:
        return None
    votes: dict = {}
    for a, b in zip(pixels(n_img), pixels(s_img)):
        if a[3] and b[3]:
            votes.setdefault(a[:3], {}).setdefault(b[:3], 0)
            votes[a[:3]][b[:3]] += 1
    if not votes:
        return None
    pairs = [(_srgb_to_lab(n), _srgb_to_lab(max(bs, key=bs.get)), n == max(bs, key=bs.get))
             for n, bs in votes.items()]
    cache: dict = {}

    def shift(c):
        if c not in cache:
            lab = _srgb_to_lab(c)
            nl, sl, same = min(pairs, key=lambda t: sum((t[0][i] - lab[i]) ** 2 for i in range(3)))
            cache[c] = c if same else _lab_to_srgb(tuple(lab[i] + sl[i] - nl[i] for i in range(3)))
        return cache[c]

    def apply(sheet: Image.Image) -> Image.Image:
        out = sheet.copy()
        out.putdata([(p if not p[3] else shift(p[:3]) + (p[3],)) for p in pixels(sheet)])
        return out

    return apply



def bowl_rows(sheet: Image.Image, entry: dict, w: int) -> int:
    """Depth of the bowl: 3 rows for a body at least 14 px wide at the waterline, else 2
    (the HGSS sheets: Lapras 3, Squirtle 2)."""
    widths = []
    for x0, y0 in cells_of(entry):
        row = [x for x in range(entry["cw"]) if sheet.getpixel((x0 + x, y0 + w - 3))[3] > 0]
        if row:
            widths.append(row[-1] - row[0] + 1)
    return 3 if widths and statistics.median(widths) >= 14 else 2


def band_sheet(sheet: Image.Image, entry: dict, w: int, depth: int) -> Image.Image:
    """The bowl band for `sheet`: rows w-depth .. w-1 of every cell. The bowl spans the
    body's width just above it (left..right); row k from the top is inset by k * step on
    each side (step up to 2 px, smaller for a narrow body), keeps the body pixels inside
    that span, and is foam on its `edge` outermost pixels each side; the last row is all
    foam."""
    cw = entry["cw"]
    out = Image.new("RGBA", sheet.size, (0, 0, 0, 0))
    src, dst = sheet.load(), out.load()
    top = w - depth
    for x0, y0 in cells_of(entry):
        xs = [x for y in range(max(0, top - 1), top + 1) for x in range(cw) if src[x0 + x, y0 + y][3] > 0]
        if not xs:
            continue
        left, right = min(xs), max(xs)
        width = right - left + 1
        step = min(2.0, width / 8.0)
        edge = 2 if width >= 14 else 1
        for k in range(depth):
            inset = round(k * step)
            lo, hi = left + inset, right - inset
            if lo > hi:
                break
            y = y0 + top + k
            for x in range(lo, hi + 1):
                if k == depth - 1 or x < lo + edge or x > hi - edge:
                    dst[x0 + x, y] = FOAM
                elif src[x0 + x, y][3] > 0:
                    dst[x0 + x, y] = src[x0 + x, y]
    return out


def bake_water(out: Path, anim: str, dex: int, key: str, normal: Image.Image, shiny: Image.Image | None,
               info: dict, keep: float, force: bool):
    """Adds `waterline` (the bowl's bottom, exclusive) and `bowl` (its depth in rows) to
    `info` and writes the band sheets (a shiny one when the animation has a shiny sheet)."""
    folder = out / f"foam{anim}"
    w = waterline_of(normal, info, hgss_keep(dex, key, keep))
    if w is None:
        for variant in ("normal", "shiny"):
            (folder / f"{key}-{variant}.png").unlink(missing_ok=True)
        return
    depth = bowl_rows(normal, info, w)
    info["waterline"], info["bowl"] = w, depth
    for variant, sheet in (("normal", normal), ("shiny", shiny)):
        path = folder / f"{key}-{variant}.png"
        if sheet is None:
            path.unlink(missing_ok=True)
        elif force or not path.exists():
            band_sheet(sheet, info, w, depth).save(path, "PNG", optimize=True)


# Portraits. SpriteCollab keeps one 40x40 PNG per emotion in
# portrait/<dex4>/ (form 0, default gender; shiny in 0000/0001/, which may
# hold only the emotions that differ). Per species one sheet is baked:
# columns = the emotions that exist, in EMOTIONS order; the shiny sheet takes
# the shiny file for an emotion when there is one, else the normal one.
# Unflipped art only (the `^` files are pre-mirrored copies).
EMOTIONS = ("Normal", "Happy", "Joyous", "Inspired", "Worried", "Sad",
            "Surprised", "Pain", "Determined", "Angry", "Crying", "Dizzy",
            "Shouting", "Sigh", "Stunned", "Teary-Eyed")
PORTRAIT_SIZE = 40


def bake_portraits(src: Path, out: Path, dex: int, include_shiny: bool = False,
                   folder: Path | None = None, rip=None):
    """-> (entry, normal_sheet, shiny_sheet|None) or None.

    `rip` = (EosRom, {emotion name: [kaomado block, ROM emotion]}, official emotion names) for a
    species with official portraits (tools/pmd_rip.py): those columns come from the ROM
    (tools/eos_rom.py portrait) and the entry gets `rip = {b = <block>, e = [per column: a ROM
    emotion in block b, a {block, emotion} pair elsewhere, or -1 = not official]}`; an official
    face the ROM does not have is left out. rip[3] = the names whose latest credit is a community
    artist's (pmd_official.community_edits): such a face that differs from the ROM's, or that the
    ROM does not have, is community art and SpriteCollab's ships.

    Shiny portraits are skipped unless `include_shiny`: they are about half of
    all portrait art and a shiny Pokemon talking with its normal face is a
    fair trade. A species without a shiny sheet is served its normal one by
    SpriteSource.portraitCell (info.shiny == false), so nothing else changes."""
    folder = folder or src / "portrait" / f"{dex:04d}"
    shiny_dir = folder / SHINY_SUBDIR
    names, normal_imgs, shiny_imgs = [], [], []
    rip_cols = []
    for emotion in EMOTIONS:
        p = folder / f"{emotion}.png"
        if not p.is_file():
            continue
        rom_e = rip[1].get(emotion, -1) if rip else -1
        img = None
        if rom_e != -1:
            img = rip[0].portrait(rom_e[0], rom_e[1])
            if img is None:
                continue
            if len(rip) > 3 and emotion in rip[3]:
                own = Image.open(p).convert("RGBA")
                if community_redraw(img, own):
                    # a community edit of an official face: community art (SpriteCollab's ships)
                    print(f"  portrait {folder.name} {emotion}: community edit of the official face -> SpriteCollab's")
                    img, rom_e = own, -1
        elif rip and emotion in rip[2] and not (len(rip) > 3 and emotion in rip[3]):
            continue  # official, but not in the ROM: never shipped (a community edit of it ships)
        else:
            img = Image.open(p).convert("RGBA")
        if img.size != (PORTRAIT_SIZE, PORTRAIT_SIZE):
            continue
        sp = shiny_dir / f"{emotion}.png"
        shiny = Image.open(sp).convert("RGBA") if sp.is_file() else None
        if shiny is not None and shiny.size != img.size:
            shiny = None
        names.append(emotion)
        normal_imgs.append(img)
        shiny_imgs.append(shiny)
        rip_cols.append(rom_e)
    if "Normal" not in names:
        return None
    has_shiny = include_shiny and any(s is not None for s in shiny_imgs)
    extra = {}
    faces = [e for e in rip_cols if e != -1]
    if faces:
        blocks = [b for b, _ in faces]
        main_b = max(set(blocks), key=blocks.count)
        extra = {"rip": {"b": main_b, "e": [-1 if e == -1 else e[1] if e[0] == main_b else list(e)
                                           for e in rip_cols]}}

    def sheet(images):
        out_img = Image.new("RGBA", (PORTRAIT_SIZE * len(images), PORTRAIT_SIZE), (0, 0, 0, 0))
        for i, im in enumerate(images):
            out_img.paste(im, (i * PORTRAIT_SIZE, 0))
        return out_img

    return (dict({"emotions": names, "shiny": has_shiny}, **extra), sheet(normal_imgs),
            sheet([s if s is not None else n for s, n in zip(shiny_imgs, normal_imgs)]) if has_shiny else None)


def read_names(src: Path) -> dict[str, str]:
    """Discord id -> display name, from credit_names.txt."""
    names: dict[str, str] = {}
    p = src / "credit_names.txt"
    if p.is_file():
        for line in p.read_text(encoding="utf-8", errors="replace").splitlines()[1:]:
            parts = line.split("\t")
            if len(parts) >= 2:
                names[parts[1].strip()] = parts[0].strip()
    return names


# Sprites added by hand from the PMDCollab Discord before they reached the public
# SpriteCollab repo. Their credits.txt files are free text (a handle, not the
# structured "CUR" log lines credit_line() reads), so the artists are named here
# -- and in THIRD_PARTY_NOTICES.md ("Sprites added manually"). Keep both in step.
# Used only when the folder has no structured credit line of its own.
MANUAL_CREDITS = {
    514: "butchcats",
    520: "Pokejavi, POWERCRISTAL",
    522: "Pokejavi, POWERCRISTAL",
    558: "JaiFain, POWERCRISTAL",
    564: "Pokejavi, Soulja",
    592: "Pokejavi, POWERCRISTAL",
    616: "Pokejavi",
    626: "Pokejavi, POWERCRISTAL",
    741: "baronessfaron",
    837: "baroness faron",
    838: "baroness faron",
    931: "Pokejavi, pi",
    943: "Gust, DavKriz",
    956: "rhys",
    962: "JaiFain",
    973: "pi",
    1008: "Delta L",
    1014: "JaiFain",
}


def credit_line(src: Path, dex: int, names: dict[str, str]) -> str | None:
    """Current (CUR) authors of the Walk/Idle art for one species (or, for a
    sprite added by hand before it reached SpriteCollab, MANUAL_CREDITS)."""
    p = src / "sprite" / f"{dex:04d}" / "credits.txt"
    if not p.is_file():
        return MANUAL_CREDITS.get(dex)
    who: list[str] = []
    for line in p.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split("\t")
        if len(parts) < 5 or parts[2] != "CUR":
            continue
        files = {f.strip() for f in parts[4].split(",")}
        if not files & {"Walk", "Idle"}:
            continue
        author = names.get(parts[1].strip(), parts[1].strip())
        if author and author not in who:
            who.append(author)
    if who:
        return ", ".join(who)
    return MANUAL_CREDITS.get(dex)


def portrait_credit_line(src: Path, dex: int, names: dict[str, str]) -> str | None:
    """Current (CUR) authors of one species' portraits (portrait/<dex>/credits.txt)."""
    p = src / "portrait" / f"{dex:04d}" / "credits.txt"
    if not p.is_file():
        return None
    who: list[str] = []
    for line in p.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = line.split("\t")
        if len(parts) < 5 or parts[2] != "CUR":
            continue
        author = names.get(parts[1].strip(), parts[1].strip())
        if author and author not in who:
            who.append(author)
    return ", ".join(who) if who else None


CREDITS_HEADER = """PMDCollab SpriteCollab -- sprite credits
=======================================

The PMDCollab sprites in this mod are from the SpriteCollab project:
https://github.com/PMDCollab/SpriteCollab  (https://sprites.pmdcollab.org/)

All custom graphics not originating from official PMD games are licensed
under Attribution-NonCommercial 4.0 International
(http://creativecommons.org/licenses/by-nc/4.0/). Graphics originating from
the official games are (c) Spike Chunsoft / Nintendo / The Pokemon Company
and are NOT in this download: the mod rebuilds them on the player's own
machine from the player's own Pokemon Mystery Dungeon: Explorers of Sky ROM
(imported in the Mod Manager). Without that import those animations and
portrait faces are left out (the species uses its other art).
The community sprites were repacked (a selection of animations, cardinal
directions only, cropped and padded) -- no pixels were altered. The
community portraits (40x40 faces) are copied unaltered. Shiny colours of
the rebuilt official art are recoloured from the normal sprite by a colour
map taken from SpriteCollab's shiny.

Per-species artists (current sprites), by National Dex number:
"""

CREDITS_PORTRAITS_HEADER = """
Per-species artists (portraits), by National Dex number:
"""


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--src", default=str(DEFAULT_SRC), help="SpriteCollab checkout")
    ap.add_argument("--out", default=str(DEFAULT_OUT))
    ap.add_argument("--species", default=None, help="comma list of dex numbers to limit to")
    ap.add_argument("--force", action="store_true", help="rewrite existing output files")
    ap.add_argument("--shiny-portraits", action="store_true",
                    help="also bake the shiny portrait sheets (about half of all portrait art); "
                         "by default a shiny Pokemon uses its normal portrait")
    ap.add_argument("--rom", default=os.environ.get("EOS_ROM"),
                    help="Explorers of Sky (USA) ROM (default $EOS_ROM): bake the official animations and "
                         "portraits from it (tools/pmd_rip.py's map) and record each one's recipe, so the "
                         "release can leave them out. Required unless --no-rom")
    ap.add_argument("--no-rom", action="store_true",
                    help="bake official art from SpriteCollab's copies with no recipes (development only: "
                         "scripts/build-mod.py refuses to release such a bake)")
    ap.add_argument("--water-keep", type=float, default=WATER_KEEP,
                    help=f"share of the body left above the water for a species without HGSS swim art (default {WATER_KEEP})")
    args = ap.parse_args()

    src, out = Path(args.src), Path(args.out)
    sprite_root = src / "sprite"
    if not sprite_root.is_dir():
        print(f"ERROR: no SpriteCollab sprites at {sprite_root} (use --src)", file=sys.stderr)
        return 1
    wanted = {int(x) for x in args.species.split(",") if x.strip()} if args.species else None

    for anim in ALL_ANIMS:
        (out / anim).mkdir(parents=True, exist_ok=True)
        if anim not in NO_WATER_ANIMS:
            (out / f"foam{anim}").mkdir(parents=True, exist_ok=True)
    index_path = out / "index.json"
    index = {"version": INDEX_VERSION, "directions": [n for n, _ in DIRECTIONS], "gutter": GUTTER, "dex": {}}
    if index_path.is_file() and wanted is not None:
        try:
            index["dex"] = json.loads(index_path.read_text(encoding="utf-8")).get("dex", {})
        except (OSError, ValueError):
            pass
    # the shiny touch-ups of the official sheets (tools/pmd_shiny_fix.py); a partial bake
    # keeps the other species'
    fixes = pmd_shiny_fix.read(out / pmd_shiny_fix.FILE_NAME) if wanted is not None else {}

    rom, rip_map = None, {}
    if not args.rom and not args.no_rom:
        print("ERROR: no Explorers of Sky ROM (--rom or $EOS_ROM): official PMD art must come from it "
              "so a release can leave it out (--no-rom for a development bake)", file=sys.stderr)
        return 1
    if args.rom and args.shiny_portraits:
        print("ERROR: --shiny-portraits with --rom: official shiny portraits are not rebuilt in game",
              file=sys.stderr)
        return 1
    if args.rom:
        from eos_rom import EosRom
        rom, rip_map = EosRom(args.rom), load_rip_map()
    names = read_names(src)
    credits: dict[int, str] = {}
    stats = {"baked": 0, "skipped_existing": 0, "no_sprites": 0, "unusable": 0}

    for dex, key, folder, shiny_dir in bake_targets(sprite_root, wanted):
        xml_path = folder / "AnimData.xml"
        if not xml_path.is_file():
            stats["no_sprites"] += 1
            continue
        try:
            anims = parse_anims(xml_path)
        except ET.ParseError as e:
            print(f"WARN dex {dex}: AnimData.xml unreadable ({e})", file=sys.stderr)
            stats["unusable"] += 1
            continue
        shiny_dir = shiny_dir if shiny_dir.is_dir() else None
        # no shiny art upstream for an animation (none at all, or an empty shiny folder):
        # made from the species' HGSS shiny colours -- built on first use
        hgss_cache: list = []

        def hgss_shiny():
            if not hgss_cache:
                hgss_cache.append(hgss_shiny_recolorer(dex, key))
            return hgss_cache[0]

        entry: dict = {}
        walk_pair = (None, None)
        ok = True
        rinfo = rip_map.get(index_key(dex, key)) if rom is not None else None
        ripped: list = []  # (anim, normal, shiny) of every animation baked from the ROM

        edits = community_edits(folder) if rinfo else set()
        edited: dict[str, bool] = {}

        def rip_of(meta):
            got = rinfo and rinfo["anims"].get(meta["source"]) if meta else None
            if got is None:
                return None
            source = meta["source"]
            if source in edits:
                # a community edit of an official sheet: community art (SpriteCollab's ships)
                # when it redrew at least pmd_official.EDIT_MIN of it; a touch-up stays the ROM's
                if source not in edited:
                    rom_raw = rom.group_sheet(rinfo["sprite"], got)
                    edited[source] = community_redraw(rom_raw[0] if rom_raw else None,
                                                      load_sheet(folder, source, "Anim"))
                    if edited[source]:
                        print(f"  {key} {source}: community edit of the official sheet -> SpriteCollab's")
                if edited[source]:
                    return None
            return (rom, rinfo["sprite"], got)
        for anim in ANIMS:
            meta = anims.get(anim.capitalize())
            if meta is None and anim == "walk" and anims.get("Idle"):
                # A few species (Stunfisk, Toucannon, Iron Treads ...) ship an Idle
                # animation but no Walk. Their Idle frames stand in for the walk
                # loop, with each frame held at most WALK_FROM_IDLE_MAX_TICKS so a
                # moving sprite still visibly animates instead of sliding along on
                # a 40-tick hold. Flagged in the index (`walkFromIdle`).
                meta = dict(anims["Idle"])
                meta["durations"] = [min(d, WALK_FROM_IDLE_MAX_TICKS) for d in meta["durations"]]
                entry["walkFromIdle"] = True
            if meta is None:
                ok = False
                break
            result = bake_anim(folder, shiny_dir, anim.capitalize(), meta, rip_of(meta))
            if result is None:
                ok = False
                break
            info, normal, shiny = result
            info["foot"] = foot_of(normal, info)
            info["top"] = top_of(normal, info)
            walk_shift = walk_recolorer(walk_pair, entry) if shiny is None and anim != "walk" else None
            if walk_shift is not None:
                # an Idle with no shiny upstream, but SpriteCollab's own shiny Walk: its colours
                shiny = walk_shift(normal)
                info["shinyRecolored"] = True
            elif shiny is None and hgss_shiny() is not None:
                shiny = hgss_shiny()(normal)
                info["shinyFromHgss"] = True
            bake_water(out, anim, dex, key, normal, shiny, info, args.water_keep, args.force)
            entry[anim] = dict(info, shiny=shiny is not None)
            if "rip" in info:
                ripped.append((anim, normal, shiny))
            if anim == "walk":
                entry["scale"] = true_size_scale(dex, key, normal, info)
                walk_pair = (normal, shiny)
            normal_path = out / anim / f"{key}-normal.png"
            shiny_path = out / anim / f"{key}-shiny.png"
            if args.force or not normal_path.exists():
                normal.save(normal_path, "PNG", optimize=True)
            else:
                stats["skipped_existing"] += 1
            if shiny is not None and (args.force or not shiny_path.exists()):
                shiny.save(shiny_path, "PNG", optimize=True)
        if ok:
            for anim in OPTIONAL_ANIMS:
                source = SOURCE_ANIM.get(anim, anim.capitalize())
                if anim == "fly":
                    meta = fly_meta(dex, anims)
                elif anim == "mount":
                    meta = mount_meta(dex, anims)
                elif anim in ECO_ANIMS:
                    meta = anims.get(source)
                    if meta and meta.get("source") != source:
                        meta = None  # a <CopyOf> another animation: not this pose
                elif anim in SCENE_SPECIES:
                    meta = anims.get(source) if dex in SCENE_SPECIES[anim] else None
                    if meta and anim == "dance" and meta.get("source") != source:
                        meta = None  # a <CopyOf> another animation: no dance
                else:
                    meta = anims.get(source)
                if meta is None and anim == "attack":
                    meta = anims.get("Strike")
                result = bake_anim(folder, shiny_dir, source, meta, rip_of(meta)) if meta else None
                normal_path = out / anim / f"{key}-normal.png"
                if result is None:
                    normal_path.unlink(missing_ok=True)
                    (out / anim / f"{key}-shiny.png").unlink(missing_ok=True)
                    for variant in ("normal", "shiny"):
                        (out / f"foam{anim}" / f"{key}-{variant}.png").unlink(missing_ok=True)
                    continue
                info, normal, shiny = result
                info["foot"] = foot_of(normal, info, first_frame=anim in FOOT_FIRST_FRAME)
                info["top"] = top_of(normal, info)
                if anim in BACK_VIEW_ANIMS and info.get("rows") == 1:
                    info["facing"] = "up"
                if anim in FOOT_FIRST_FRAME and info["foot"] is not None:
                    # LeapForth's shadow point marks mid-leap: it stands where it takes off
                    info["shadowY"], info["ay"] = info["ay"], info["foot"] - 1
                walk_shift = walk_recolorer(walk_pair, entry) if shiny is None else None
                if walk_shift is not None:
                    # no shiny art for this animation upstream, but SpriteCollab's own shiny
                    # Walk (lining up with the normal one): its colour pairs
                    shiny = walk_shift(normal)
                    info["shinyRecolored"] = True
                elif shiny is None and hgss_shiny() is not None:
                    # no shiny art upstream at all: the HGSS sheets' colours
                    shiny = hgss_shiny()(normal)
                    info["shinyFromHgss"] = True
                if anim not in NO_WATER_ANIMS:
                    bake_water(out, anim, dex, key, normal, shiny, info, args.water_keep, args.force)
                entry[anim] = dict(info, shiny=shiny is not None)
                if "rip" in info:
                    ripped.append((anim, normal, shiny))
                shiny_path = out / anim / f"{key}-shiny.png"
                if shiny is None:
                    shiny_path.unlink(missing_ok=True)
                if args.force or not normal_path.exists():
                    normal.save(normal_path, "PNG", optimize=True)
                if shiny is not None and (args.force or not shiny_path.exists()):
                    shiny.save(shiny_path, "PNG", optimize=True)
        if not ok:
            for anim in ALL_ANIMS:  # never leave half a species behind
                for variant in ("normal", "shiny"):
                    (out / anim / f"{key}-{variant}.png").unlink(missing_ok=True)
                    (out / f"foam{anim}" / f"{key}-{variant}.png").unlink(missing_ok=True)
            index["dex"].pop(index_key(dex, key), None)
            stats["unusable"] += 1
            continue
        ikey = index_key(dex, key)
        for name in [n for n in fixes if n.split("/", 1)[1] == ikey]:
            del fixes[name]  # this species' old fixes (a re-bake)
        if ripped:
            shiny_maps(entry, ripped, ikey, fixes)
        index["dex"][index_key(dex, key)] = entry
        line = credit_line(src, dex, names) if key == f"{dex:03d}" else None  # a form is credited with its base
        if line:
            credits[dex] = line
        stats["baked"] += 1

    index.pop("ripVersion", None)
    if rom is not None:
        index["ripVersion"] = rip_version({k: {a: v["rip"] for a, v in e.items() if isinstance(v, dict) and "rip" in v}
                                           for k, e in index["dex"].items()}, index["dex"])
    index_path.write_text(json.dumps(index, separators=(",", ":"), sort_keys=True), encoding="utf-8")
    fixes = {n: v for n, v in fixes.items() if rom is not None and n.split("/", 1)[1] in index["dex"]}
    pmd_shiny_fix.write(out / pmd_shiny_fix.FILE_NAME, fixes)
    if fixes:
        print(f"shiny touch-ups: {sum(len(v) for v in fixes.values() if v)} px over "
              f"{sum(1 for v in fixes.values() if v)} sheets -> {pmd_shiny_fix.FILE_NAME}")

    # portraits: assets/pmd/portraits/<dex>-<normal|shiny>.png + portraits.json
    # (kept OUTSIDE the portraits/ dir: that dir is atlas-packed and left out
    # of an atlas-mode ZIP, the index must always ship)
    (out / "portraits").mkdir(parents=True, exist_ok=True)
    pindex_path = out / "portraits.json"
    pindex = {"version": INDEX_VERSION, "size": PORTRAIT_SIZE, "dex": {}}
    if pindex_path.is_file() and wanted is not None:
        try:
            pindex["dex"] = json.loads(pindex_path.read_text(encoding="utf-8")).get("dex", {})
        except (OSError, ValueError):
            pass
    pstats = {"baked": 0, "none": 0}
    portrait_credits: dict[int, str] = {}
    targets = [(d, f"{d:03d}", src / "portrait" / f"{d:04d}")
               for d in range(1, MAX_DEX + 1) if wanted is None or d in wanted]
    # alternate forms (tools/form_art_map.py): one sheet per form that has its own
    # portrait folder; a form without one is shown with its base species' portrait
    targets += [(d, f"{d:03d}-{form}", src / "portrait" / f"{d:04d}" / folder)
                for d, form, folder, _hgss in FORM_ART
                if folder and (wanted is None or d in wanted) and not folder.count("/")]
    for dex, key, folder in targets:
        if not folder.is_dir():
            pstats["none"] += 1
            continue
        pinfo = rip_map.get(index_key(dex, key)) if rom is not None else None
        prip = None
        if pinfo and pinfo.get("faces"):
            pfolder_official = official_emotions(folder)
            prip = (rom, pinfo["faces"], pfolder_official, community_edits(folder))
        result = bake_portraits(src, out, dex, args.shiny_portraits, folder, prip)
        if result is None:
            pstats["none"] += 1
            continue
        entry, normal, shiny = result
        pindex["dex"][index_key(dex, key)] = entry
        pline = portrait_credit_line(src, dex, names) if key == f"{dex:03d}" else None
        if pline:
            portrait_credits[dex] = pline
        if shiny is None:  # never leave an earlier bake's shiny sheet behind
            (out / "portraits" / f"{key}-shiny.png").unlink(missing_ok=True)
        normal_path = out / "portraits" / f"{key}-normal.png"
        if args.force or not normal_path.exists():
            normal.save(normal_path, "PNG", optimize=True)
            if shiny is not None:
                shiny.save(out / "portraits" / f"{key}-shiny.png", "PNG", optimize=True)
        pstats["baked"] += 1
    # WoobleDex's Generation X first stages (Browt, Pombon, Gecqua): Emmuffin's portraits from
    # the reference folder (tools/gen10_art.py; nothing without it). Not ROM pieces: no `rip`.
    if wanted is None or any(d in wanted for d in gen10_art.PORTRAITS):
        pstats["baked"] += gen10_art.add_portraits(out, pindex["dex"])
    pindex.pop("ripVersion", None)
    if rom is not None:
        pindex["ripVersion"] = rip_version({k: e["rip"] for k, e in pindex["dex"].items() if "rip" in e})
    pindex_path.write_text(json.dumps(pindex, separators=(",", ":"), sort_keys=True), encoding="utf-8")
    print(f"portraits: {pstats['baked']} species baked, {pstats['none']} without usable portraits")
    if wanted is None:
        body = "".join(f"{d:04d}  {credits[d]}\n" for d in sorted(credits))
        pbody = "".join(f"{d:04d}  {portrait_credits[d]}\n" for d in sorted(portrait_credits))
        (out / "CREDITS.txt").write_text(CREDITS_HEADER + body + CREDITS_PORTRAITS_HEADER + pbody,
                                         encoding="utf-8")
    print(f"baked {stats['baked']} species ({len(index['dex'])} in index), "
          f"{stats['skipped_existing']} sheets kept (--force to rewrite), "
          f"{stats['no_sprites']} without PMD sprites, {stats['unusable']} unusable")
    if rom is not None:
        import pmd_rip_fingerprints  # the pieces the in-game rebuild checks an import against
        if out.resolve() == pmd_rip_fingerprints.PMD.resolve():
            pmd_rip_fingerprints.write(args.rom, out)
        else:
            print("note: not the repo's assets/pmd: lib/pmd_rip_fingerprints.lua left as it is")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
