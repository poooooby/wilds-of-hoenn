#!/usr/bin/env python3
"""Overworld art for WoobleDex's Generation X starters (#1026-1034), written as ordinary raw
source grids so the usual bake picks them up.

WoobleDex registers nine species of its own past #1025: Browt, Brumpeak, Bushawk (Grass),
Pombon, Bonshin, Baronguard (Fire) and Gecqua, Tailash, Shengong (Water). Wilds of Kanto
Revival has no art for them, so this tool draws their 4x4 grids from the reference folder
(`../../1SpriteReferences/gen10`, see its credits.txt):

  * Browt, Pombon, Gecqua: TOBALCR's overworld sheets (overworld-sprites/<name>-overworld.png),
    the HGSS row order (down, left, right, up) with 64px cells -> halved to the Wilds' 32px
    cells exactly as the Gen 9 follower pack is (tools/generate_true_size_18frame.py halve).
  * the six evolutions: the generated eight-direction stills (generated/<name>/..._dir_N.png,
    made with Sprite Fusion from the battle sprites, as WoobleSpritePack's are), shrunk to the
    stage's size (area average, colours snapped back to the still's own, a one-pixel outline
    of its darkest colour around it, as HGSS overworld art has). There is no walking art: the
    walk is the still stepping up a pixel with its top half swaying, the run base the still.

Shinies follow WoobleSpritePack's: each colour moves as the nearest colour of Torchic's (the
Browt line), Charmander's (Pombon) or Quaxly's (Gecqua) sprite moves in that starter's shiny
(its tools/shiny_borrow.py, read from the sibling checkout, with the DBK pack's sheets). With
either missing, no shiny grid is written and a shiny draws its normal art.

Output: assets/enhanced_overworld/followsprites/<dex>-b-<n|s>.png (gitignored, like every raw
grid there). tools/generate_true_size_18frame.py runs this first, so a full bake always has
them; lib/HGSS_scale.lua sizes the three first stages (drawn bigger than their stage). The
first stages' PMD portraits (Emmuffin's, pmd-portraits/) go into assets/pmd/portraits with
their portraits.json entries: tools/generate_pmd_sprites.py adds them on every bake, and
running this tool adds them to the current bake.

    python3 tools/gen10_art.py [--gen10 DIR] [--sprite-pack DIR] [--sheets DIR] [--preview OUT.png]
"""
from __future__ import annotations

import argparse
import sys
from collections import Counter
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
GEN10 = ROOT.parent.parent / "1SpriteReferences" / "gen10"
SPRITE_PACK = ROOT.parent / "g9-battle-sprites-gen3"
SHEETS = ROOT.parent.parent / "g9-battle-sprites" / "assets"
OUT = ROOT / "assets" / "enhanced_overworld" / "followsprites"
CELL = 32

# dex, name, shiny reference, (generated folder, still prefix, height in px) or None (a sheet)
SPECIES = [
    (1026, "browt", "TORCHIC", None),
    (1027, "brumpeak", "TORCHIC", ("brumpeak", "out_brumpeak_dir_", 19)),
    (1028, "bushawk", "TORCHIC", ("bushawk", "out_bushawk2_dir_", 27)),
    (1029, "pombon", "CHARMANDER", None),
    (1030, "bonshin", "CHARMANDER", ("bonshin", "out_bonshin_dir_", 19)),
    (1031, "baronguard", "CHARMANDER", ("baronguard", "out_baronguard2_dir_", 27)),
    (1032, "gecqua", "QUAXLY", None),
    (1033, "tailash", "QUAXLY", ("tailash", "out_tailash8_dir_", 19)),
    (1034, "shengong", "QUAXLY", ("shengong", "out_shengong_dir_", 28)),
]
# grid row -> the still facing that way (the generated sets: 1 front, 3 right, 4 left, 6 back)
ROW_STILL = (1, 4, 3, 6)


def halve(im: Image.Image) -> Image.Image:
    """2x downscale of RGBA pixel art: colours weighted by alpha, alpha cut hard at half."""
    w, h = im.size
    src, out = im.load(), Image.new("RGBA", (w // 2, h // 2))
    px = out.load()
    for y in range(h // 2):
        for x in range(w // 2):
            r = g = b = a = 0
            for dy in (0, 1):
                for dx in (0, 1):
                    p = src[2 * x + dx, 2 * y + dy]
                    r, g, b, a = r + p[0] * p[3], g + p[1] * p[3], b + p[2] * p[3], a + p[3]
            if a >= 2 * 255:
                px[x, y] = (r // a, g // a, b // a, 255)
    return out


def colours(im: Image.Image) -> list[tuple[int, int, int]]:
    rgba = im.convert("RGBA")
    pixels = rgba.get_flattened_data() if hasattr(rgba, "get_flattened_data") else rgba.getdata()
    seen = Counter(p[:3] for p in pixels if p[3] >= 128)
    return sorted(c for c, n in seen.items() if n >= 3)


def shrink(im: Image.Image, scale: float) -> Image.Image:
    """`im` (cropped RGBA) at `scale`: area average over premultiplied colour, alpha cut at
    110, each colour snapped to the nearest of the still's own, then a one-pixel outline."""
    w, h = im.size
    nw, nh = max(1, round(w * scale)), max(1, round(h * scale))
    pm = Image.new("RGBA", im.size)
    s, d = im.load(), pm.load()
    for y in range(h):
        for x in range(w):
            r, g, b, a = s[x, y]
            d[x, y] = (r * a // 255, g * a // 255, b * a // 255, a)
    small = pm.resize((nw, nh), Image.BOX).load()
    pal = colours(im)
    memo: dict = {}

    def near(c):
        if c not in memo:
            memo[c] = min(pal, key=lambda p: ((p[0] - c[0]) ** 2 * 0.3 + (p[1] - c[1]) ** 2 * 0.59
                                              + (p[2] - c[2]) ** 2 * 0.11, p))
        return memo[c]

    body = Image.new("RGBA", (nw + 2, nh + 2))
    b = body.load()
    for y in range(nh):
        for x in range(nw):
            r, g, bl, a = small[x, y]
            if a >= 110:
                b[x + 1, y + 1] = near((r * 255 // a, g * 255 // a, bl * 255 // a)) + (255,)
    dark = min(pal, key=lambda p: (sum(p), p)) + (255,)
    out = body.copy()
    o = out.load()
    for y in range(nh + 2):
        for x in range(nw + 2):
            if b[x, y][3]:
                continue
            if any(0 <= x + dx < nw + 2 and 0 <= y + dy < nh + 2 and b[x + dx, y + dy][3]
                   for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1))):
                o[x, y] = dark
    return out


def sway(im: Image.Image, dx: int) -> Image.Image:
    """`im` with its top half moved `dx` pixels sideways (a step's lean)."""
    out = Image.new("RGBA", im.size)
    half = im.height // 2
    out.paste(im.crop((0, half, im.width, im.height)), (0, half))
    out.paste(im.crop((0, 0, im.width, half)), (dx, 0))
    return out


def still_grid(folder: Path, prefix: str, height: int) -> Image.Image:
    """A 4x4 grid (32px cells) from the eight-direction stills: column 0 stands, 1 and 2 step
    up a pixel leaning left / right (the walk), 3 stands again (the run base)."""
    stills = {}
    for k in ROW_STILL:
        im = Image.open(folder / f"{prefix}{k}.png").convert("RGBA")
        stills[k] = im.crop(im.getbbox())
    scale = (height - 2) / stills[1].height  # every direction at the front's scale
    widest = max(round(s.width * scale) + 2 for s in stills.values())
    if widest > CELL - 2:
        scale *= (CELL - 4) / (widest - 2)
    grid = Image.new("RGBA", (CELL * 4, CELL * 4))
    for row, k in enumerate(ROW_STILL):
        sprite = shrink(stills[k], scale)
        x, y = (CELL - sprite.width) // 2, CELL - sprite.height - 1  # feet one pixel above the edge
        cell = Image.new("RGBA", (CELL, CELL))
        cell.paste(sprite, (x, y), sprite)
        up = Image.new("RGBA", (CELL, CELL))
        up.paste(cell, (0, -1))
        for col, img in enumerate((cell, sway(up, -1), sway(up, 1), cell)):
            grid.paste(img, (col * CELL, row * CELL))
    return grid


def shiny_maker(sprite_pack: Path, sheets: Path):
    """reference -> (image -> its shiny), or None without the sprite pack's shiny_borrow."""
    tool = sprite_pack / "tools" / "shiny_borrow.py"
    if not tool.is_file() or not (sheets / "front").is_dir():
        return None
    sys.path.insert(0, str(tool.parent))
    import shiny_borrow  # noqa: E402

    cache: dict = {}

    def make(reference: str):
        if reference not in cache:
            pairs = shiny_borrow.reference_pairs(sheets / "front" / f"{reference}.png",
                                                 sheets / "front_shiny" / f"{reference}.png")
            cache[reference] = (shiny_borrow.borrower(pairs), {})
        shiny, memo = cache[reference]
        return lambda img: shiny_borrow.recolour(img, shiny, memo)
    return make


def grids(gen10: Path = GEN10, sprite_pack: Path = SPRITE_PACK, sheets: Path = SHEETS):
    """[(dex, normal grid, shiny grid or None)], 128x128 each; [] without the art folder."""
    if not (gen10 / "overworld-sprites").is_dir():
        return []
    make = shiny_maker(sprite_pack, sheets)
    out = []
    for dex, name, reference, still in SPECIES:
        if still is None:
            grid = halve(Image.open(gen10 / "overworld-sprites" / f"{name}-overworld.png").convert("RGBA"))
        else:
            folder, prefix, height = still
            grid = still_grid(gen10 / "generated" / folder, prefix, height)
        out.append((dex, grid, make(reference)(grid) if make else None))
    return out


def write(out_dir: Path = OUT, **kw) -> int:
    """Writes every grid; returns how many species were written (0 without the art)."""
    made = grids(**kw)
    if made:
        out_dir.mkdir(parents=True, exist_ok=True)
    for dex, normal, shiny in made:
        normal.save(out_dir / f"{dex}-b-n.png", "PNG", optimize=True)
        if shiny is not None:
            shiny.save(out_dir / f"{dex}-b-s.png", "PNG", optimize=True)
        else:
            (out_dir / f"{dex}-b-s.png").unlink(missing_ok=True)
    return len(made)


# Emmuffin's PMD-style portraits of the three first stages (pmd-portraits/<name>-normal.png,
# one 40x40 Normal face each; no shiny face: a shiny one talks with its normal face, as most do)
PORTRAITS = {1026: "browt", 1029: "pombon", 1032: "gecqua"}
PMD = ROOT / "assets" / "pmd"


def add_portraits(pmd_out: Path, entries: dict, gen10: Path = GEN10) -> int:
    """Writes <dex>-normal.png into pmd_out/portraits and adds each one's portraits.json entry
    to `entries` (the index's "dex" table); returns how many. tools/generate_pmd_sprites.py
    calls this before it writes the index."""
    n = 0
    for dex, name in PORTRAITS.items():
        src = gen10 / "pmd-portraits" / f"{name}-normal.png"
        if not src.is_file():
            continue
        (pmd_out / "portraits").mkdir(parents=True, exist_ok=True)
        Image.open(src).convert("RGBA").save(pmd_out / "portraits" / f"{dex}-normal.png", "PNG", optimize=True)
        (pmd_out / "portraits" / f"{dex}-shiny.png").unlink(missing_ok=True)
        entries[str(dex)] = {"emotions": ["Normal"], "shiny": False}
        n += 1
    return n


def merge_portraits(pmd_out: Path = PMD, gen10: Path = GEN10) -> int:
    """add_portraits into an existing assets/pmd bake's portraits.json (same JSON form the
    PMD bake writes), without rebaking anything else."""
    import json
    index_path = pmd_out / "portraits.json"
    if not index_path.is_file():
        return 0
    index = json.loads(index_path.read_text(encoding="utf-8"))
    n = add_portraits(pmd_out, index.setdefault("dex", {}), gen10)
    if n:
        index_path.write_text(json.dumps(index, separators=(",", ":"), sort_keys=True), encoding="utf-8")
    return n


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--gen10", type=Path, default=GEN10)
    ap.add_argument("--sprite-pack", type=Path, default=SPRITE_PACK)
    ap.add_argument("--sheets", type=Path, default=SHEETS)
    ap.add_argument("--out", type=Path, default=OUT)
    ap.add_argument("--preview", type=Path, help="also write every grid side by side, 3x, here")
    args = ap.parse_args()
    kw = dict(gen10=args.gen10, sprite_pack=args.sprite_pack, sheets=args.sheets)
    n = write(args.out, **kw)
    if not n:
        print(f"no Generation X art at {args.gen10}: nothing written")
        return 0
    print(f"Generation X: {n} species -> {args.out}")
    p = merge_portraits(gen10=args.gen10)
    print(f"Generation X: {p} portraits -> {PMD / 'portraits'}" if p
          else "Generation X: no PMD bake (assets/pmd/portraits.json) to add portraits to")
    if args.preview:
        made = grids(**kw)
        sheet = Image.new("RGBA", (len(made) * 132, 2 * 132), (170, 200, 170, 255))
        for i, (_dex, normal, shiny) in enumerate(made):
            sheet.paste(normal, (i * 132, 0), normal)
            if shiny is not None:
                sheet.paste(shiny, (i * 132, 132), shiny)
        sheet.resize((sheet.width * 3, sheet.height * 3), Image.NEAREST).save(args.preview)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
