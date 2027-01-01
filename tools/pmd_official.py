"""Which SpriteCollab sheets are OFFICIAL Mystery Dungeon art (credited CHUNSOFT).

The Gen1Recomp mod index cannot serve art ripped from the official games, so an official
sheet never ships in the release: the player's own Explorers of Sky import supplies it
(lib/pmd_import.lua). Community-made sheets ship as before.

Rule (the user, 2026-12-09): an animation (sprite folder) or emotion (portrait folder) is
official when ANY line of that folder's credits.txt naming it is credited CHUNSOFT. A shiny
folder's sheets follow their normal sheet (a shiny is a recolour of the same pixels).

COMMUNITY EDITS (the user, 2026-12-09: "keep the edited ones, those are community sprites"):
an official name whose LATEST credit line is a community artist (`community_edits`) AND whose
SpriteCollab art differs from the ROM's (`same_art`, decided by the bake) is community art:
SpriteCollab's sheet / face ships, shiny included, as before the import. Today: Mareep's
Walk / Idle / Hurt, and 8 portrait faces. One the community edited that still equals the ROM
(or that CHUNSOFT re-credited later) comes from the ROM.

    python3 tools/pmd_official.py [--src ../../SpriteCollab]   # summary
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SRC = ROOT.parent.parent / "SpriteCollab"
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


def community_edits(folder: Path, author: str = OFFICIAL_AUTHOR) -> set[str]:
    """Official names (credited `author` somewhere) whose latest credit line is someone else's."""
    credits = folder / "credits.txt"
    if not credits.is_file():
        return set()
    latest: dict[str, tuple[str, str]] = {}
    official: set[str] = set()
    for line in credits.read_text(encoding="utf-8", errors="replace").splitlines():
        cols = line.split("\t")
        if len(cols) < 5:
            continue
        when, who = cols[0].strip(), cols[1].strip()
        for n in (x.strip() for x in cols[4].split(",")):
            if not n:
                continue
            if who == author:
                official.add(n)
            if n not in latest or when >= latest[n][0]:
                latest[n] = (when, who)
    return {n for n in official if latest[n][1] != author}


# A community edit counts as community art only when it redrew at least this share of the
# official art's visible pixels (2026-12-09, the user: "set a minimum edit size"). Measured: the
# edits fall in two groups, touch-ups of 0.01-1.5 % (a few pixels on Mareep's and Grovyle's
# sheets, Psyduck / Machop / Cubone / Armaldo faces) and redraws of 73-90 % (Butterfree,
# Gardevoir, Bidoof faces).
EDIT_MIN = 0.10


def edit_share(official, edited) -> float:
    """The share of `official`'s visible pixels `edited` changed (1.0: no official to compare,
    or another size)."""
    import numpy as np
    if official is None or edited is None or official.size != edited.size:
        return 1.0
    x, y = np.asarray(official.convert("RGBA")).copy(), np.asarray(edited.convert("RGBA")).copy()
    x[x[..., 3] == 0] = 0
    y[y[..., 3] == 0] = 0
    shown = int(((x[..., 3] > 0) | (y[..., 3] > 0)).sum())
    return float((x != y).any(axis=2).sum()) / max(1, shown)


def community_redraw(official, edited, minimum: float = EDIT_MIN) -> bool:
    """Is `edited` (a community edit of `official`) community art: a redraw of at least
    `minimum` of it? Smaller touch-ups leave the art official."""
    return edit_share(official, edited) >= minimum


def same_art(a, b) -> bool:
    """Two RGBA images with the same visible pixels (transparent ones' colour ignored)."""
    import numpy as np
    if a is None or b is None or a.size != b.size:
        return False
    x, y = np.asarray(a.convert("RGBA")).copy(), np.asarray(b.convert("RGBA")).copy()
    x[x[..., 3] == 0] = 0
    y[y[..., 3] == 0] = 0
    return bool((x == y).all())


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
