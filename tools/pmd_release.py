"""What a release may NOT carry of the PMD bake: the official (CHUNSOFT) art.

tools/generate_pmd_sprites.py --rom bakes every official animation from an Explorers of Sky
ROM and gives it a `rip` recipe in assets/pmd/index.json; official portrait columns get a
`rip` in portraits.json. A release leaves all of that out -- players rebuild it from their
own ROM (jobs/pmd_rip.lua, lib/pmd_rip.lua) -- and keeps the community art:

  * every sheet of an animation with a recipe (normal, shiny, and its foam band) is left out
    of the atlas (tools/generate_sprite_atlases.py) and so of the ZIP;
  * a portrait sheet's official columns are shipped BLANK (transparent), the rest as baked.

tools/validate_sprite_atlases.py checks the atlas against exactly this, and
scripts/build-mod.py refuses a PMD build whose index has no recipes (a bake without the ROM
would otherwise ship the official sheets under their SpriteCollab names).
"""
from __future__ import annotations

import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PMD = ROOT / "assets" / "pmd"
CELL = 40


def file_key(key: str) -> str:
    """index.json key -> the sheets' file name stem ("6" -> "006", "479-heat" as it is)."""
    return key if "-" in key else f"{int(key):03d}"


def load(path: Path) -> dict:
    return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}


def official_files(pmd: Path = PMD) -> set[str]:
    """Repo-relative paths of every official sheet (whether or not the file exists)."""
    out = set()
    rel = pmd.relative_to(ROOT).as_posix() if pmd.is_relative_to(ROOT) else pmd.as_posix()
    for key, entry in load(pmd / "index.json").get("dex", {}).items():
        stem = file_key(key)
        for anim, info in entry.items():
            if isinstance(info, dict) and "rip" in info:
                for folder in (anim, "foam" + anim):
                    for variant in ("normal", "shiny"):
                        out.add(f"{rel}/{folder}/{stem}-{variant}.png")
    return out


def blank_columns(pmd: Path = PMD) -> dict[str, list[int]]:
    """{repo-relative portrait sheet: [official column indices]} (normal and shiny sheets)."""
    out = {}
    rel = pmd.relative_to(ROOT).as_posix() if pmd.is_relative_to(ROOT) else pmd.as_posix()
    for key, entry in load(pmd / "portraits.json").get("dex", {}).items():
        rip = entry.get("rip")
        if not rip:
            continue
        cols = [i for i, e in enumerate(rip["e"]) if e != -1]
        for variant in ("normal", "shiny"):
            out[f"{rel}/portraits/{file_key(key)}-{variant}.png"] = cols
    return out


def blanked(img, cols: list[int]):
    """A copy of a portrait sheet with `cols` cleared."""
    from PIL import Image
    out = img.convert("RGBA").copy()
    clear = Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0))
    for c in cols:
        out.paste(clear, (c * CELL, 0))
    return out


def has_recipes(pmd: Path = PMD) -> bool:
    """Did the bake run with --rom (index.json carries a rip version)?"""
    return bool(load(pmd / "index.json").get("ripVersion"))
