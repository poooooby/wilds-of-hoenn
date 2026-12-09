"""Which SpriteCollab sheets are OFFICIAL Mystery Dungeon art (credited CHUNSOFT).

The Gen1Recomp mod index cannot serve art ripped from the official games, so an official
sheet never ships in the release: the player's own Explorers of Sky import supplies it
(lib/pmd_import.lua). Community-made sheets ship as before.

Rule (the user, 2026-12-09): an animation (sprite folder) or emotion (portrait folder) is
official when ANY line of that folder's credits.txt naming it is credited CHUNSOFT -- a
community edit of an official sheet is still drawn from it. A shiny folder's sheets follow
their normal sheet (a shiny is a recolour of the same pixels).

    python3 tools/pmd_official.py [--src ../SpriteCollab]   # summary
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SRC = ROOT.parent / "SpriteCollab"
OFFICIAL_AUTHOR = "CHUNSOFT"


def credited_names(credits: Path, author: str = OFFICIAL_AUTHOR) -> set[str]:
    """Names (animations or emotions) any line by `author` lists in a credits.txt."""
    names: set[str] = set()
    if not credits.is_file():
        return names
    for line in credits.read_text(encoding="utf-8", errors="replace").splitlines():
        cols = line.split("\t")
        if len(cols) < 5 or cols[1].strip() != author:
            continue
        names.update(n.strip() for n in cols[4].split(",") if n.strip())
    return names


def official_anims(folder: Path) -> set[str]:
    """Official animation names of a sprite folder (sprite/<dex4>[/<form>...])."""
    return credited_names(folder / "credits.txt")


def official_emotions(folder: Path) -> set[str]:
    """Official emotion names of a portrait folder (portrait/<dex4>[/<form>...])."""
    return credited_names(folder / "credits.txt")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--src", default=str(DEFAULT_SRC))
    args = ap.parse_args()
    src = Path(args.src)
    if not (src / "sprite").is_dir():
        print(f"ERROR: no SpriteCollab at {src}", file=sys.stderr)
        return 1
    folders = anims = 0
    for credits in sorted((src / "sprite").rglob("credits.txt")):
        names = official_anims(credits.parent)
        if names:
            folders += 1
            anims += len(names)
    pfolders = emotions = 0
    for credits in sorted((src / "portrait").rglob("credits.txt")):
        names = official_emotions(credits.parent)
        if names:
            pfolders += 1
            emotions += len(names)
    print(f"sprites: {folders} folders with official animations ({anims} animations)")
    print(f"portraits: {pfolders} folders with official emotions ({emotions} emotions)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
