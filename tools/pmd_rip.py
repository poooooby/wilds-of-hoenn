"""Official PMD art from the player's own Explorers of Sky ROM: the build-time half.

Which SpriteCollab sheets are official (tools/pmd_official.py) and where each comes from in
the ROM (tools/eos_rom.py). tools/generate_pmd_sprites.py --rom uses this to bake official
animations FROM THE ROM (so every number the index keeps is measured on exactly the pixels a
player's import gives) and to write each one's recipe into index.json; the release leaves
those sheets out (scripts/build-mod.py) and lib/pmd_rip.lua rebuilds them in game.

    python3 tools/pmd_rip.py --rom <EoS USA .nds>      # (re)writes tools/pmd_rip_map.json

pmd_rip_map.json (numbers only, no art): per bake key ("1", "479-heat")
    {"sprite": <pack index>, "anims": {"Walk": <group>, ...},
     "faces": {"Normal": [<kaomado block>, <ROM emotion>], ...}}
for the folders with official art. "sprite" is found by pixel matching (the ROM entry whose
sheets equal SpriteCollab's official ones), else monster.md's first entry for the dex; each
face by its pixels anywhere in kaomado.kao (see PortraitTable).
"""
from __future__ import annotations

import argparse
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import numpy as np
from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parent))
from eos_rom import EMOTIONS as ROM_EMOTIONS, EosRom  # noqa: E402
from form_art_map import FORM_ART  # noqa: E402
from pmd_official import official_anims, official_emotions  # noqa: E402

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_SRC = ROOT.parent.parent / "SpriteCollab"
MAP_PATH = Path(__file__).resolve().parent / "pmd_rip_map.json"
MAX_DEX = 1025


def bake_key(dex: int, form: str | None) -> str:
    """index.json's key (tools/generate_pmd_sprites.py index_key)."""
    return str(dex) if form is None else f"{dex:03d}-{form}"


def targets(src: Path):
    """(key, dex, sprite folder, portrait folder) for each base species and SpriteCollab form."""
    for dex in range(1, MAX_DEX + 1):
        yield bake_key(dex, None), dex, src / "sprite" / f"{dex:04d}", src / "portrait" / f"{dex:04d}"
    for dex, form, folder, _hgss in FORM_ART:
        if folder:
            yield (bake_key(dex, form), dex, src / "sprite" / f"{dex:04d}" / folder,
                   src / "portrait" / f"{dex:04d}" / folder)


def anim_indices(folder: Path) -> dict[str, int]:
    """AnimData.xml: animation name -> WAN group index (a <CopyOf> resolved to its target's)."""
    p = folder / "AnimData.xml"
    if not p.is_file():
        return {}
    raw = {}
    for el in ET.parse(p).getroot().iterfind("./Anims/Anim"):
        name = (el.findtext("Name") or "").strip()
        raw[name] = ((el.findtext("CopyOf") or "").strip() or None, el.findtext("Index"))

    def resolve(name, seen=()):
        copy, idx = raw.get(name, (None, None))
        if copy and copy not in seen:
            return resolve(copy, seen + (name,))
        return int(idx) if idx is not None and not copy else None

    return {n: i for n in raw if (i := resolve(n)) is not None}


def visible(img: Image.Image) -> bytes:
    """RGBA bytes with every fully transparent pixel zeroed (SpriteCollab's PNGs keep colour
    in some), so equal pictures compare equal (ImageChops.difference(...).getbbox() only
    sees alpha: it called pictures of other colours equal)."""
    a = np.array(img.convert("RGBA"))
    a[a[..., 3] == 0] = 0
    return a.tobytes()


def same(a: Image.Image, b: Image.Image) -> bool:
    return a.size == b.size and visible(a) == visible(b)


def md_candidates(rom: EosRom, dex: int) -> list[int]:
    """monster.md entries for a dex, primary ones (below 600) first."""
    return [i for i in range(1, rom.md_count()) if rom.md_entry(i)["dex"] == dex]


def match_sprite(rom: EosRom, dex: int, folder: Path, names: list[str], groups: dict[str, int]):
    """The pack index whose sheets equal SpriteCollab's for the most of `names` (exact)."""
    sprites = []
    for i in md_candidates(rom, dex):
        s = rom.md_entry(i)["sprite"]
        if s >= 0 and s not in sprites:
            sprites.append(s)
    if not sprites:
        return None, 0
    probe = [n for n in ("Walk", "Idle") if n in names] or names[:2]
    best, best_score = sprites[0], -1
    for s in sprites:
        score = 0
        for name in probe:
            ref = folder / f"{name}-Anim.png"
            got = rom.group_sheet(s, groups[name]) if name in groups else None
            if got is not None and ref.is_file() and same(Image.open(ref).convert("RGBA"), got[0]):
                score += 1
        if score > best_score:
            best, best_score = s, score
    return best, best_score


class PortraitTable:
    """Every portrait in kaomado.kao by its pixels: SpriteCollab files a few official faces
    under another emotion's name (Diglett's "Stunned" is the ROM's Pain) or another entry's
    block (Gligar's are in a later one), so faces are found by their pixels, not their names."""

    def __init__(self, rom: EosRom):
        self.rom = rom
        self.where: dict[bytes, list[tuple[int, int]]] = {}
        b = 0
        while b < 4096:
            try:
                rom.portrait_slot(b, 0)
            except Exception:  # past the table
                break
            for e in range(len(ROM_EMOTIONS)):
                try:
                    im = rom.portrait(b, e)
                except Exception:
                    im = None
                if im is not None:
                    self.where.setdefault(visible(im), []).append((b, e))
            b += 1

    def find(self, img: Image.Image, prefer: list[int]):
        """(block, emotion) holding exactly `img`, a block in `prefer` first; None."""
        hits = self.where.get(visible(img)) if img.size == (40, 40) else None
        if not hits:
            return None
        return min(hits, key=lambda h: (prefer.index(h[0]) if h[0] in prefer else len(prefer), h))


def match_faces(rom: EosRom, table: PortraitTable, dex: int, folder: Path, emotions: list[str], log=print):
    """{emotion name: [block, ROM emotion]} for the official faces of a portrait folder: by
    pixels, else the same-named face of the dex's first block that has one (a face SpriteCollab
    retouched -- still the official picture), else left out (logged)."""
    blocks = md_candidates(rom, dex)
    out = {}
    for name in emotions:
        ref = folder / f"{name}.png"
        hit = table.find(Image.open(ref), blocks) if ref.is_file() else None
        if hit is None and name in ROM_EMOTIONS:
            e = ROM_EMOTIONS.index(name)
            b = next((b for b in blocks if rom.portrait_slot(b, 2 * e) > 0), None)
            hit = (b, e) if b is not None else None
            log(f"{folder.name if folder.name.isdigit() else folder}: {name} "
                + ("not found by pixels, the ROM's own" if hit else "not in the ROM: left out"))
        if hit is not None:
            out[name] = [int(hit[0]), int(hit[1])]
    return out


def build_map(rom: EosRom, src: Path, log=print) -> dict:
    out = {}
    unmatched = []
    table = PortraitTable(rom)
    for key, dex, sfolder, pfolder in targets(src):
        entry = {}
        names = sorted(official_anims(sfolder))
        groups = anim_indices(sfolder)
        names = [n for n in names if n in groups]
        if names:
            sprite, score = match_sprite(rom, dex, sfolder, names, groups)
            if sprite is not None:
                entry["sprite"] = sprite
                entry["anims"] = {n: groups[n] for n in names}
                if score == 0:
                    unmatched.append(f"{key} sprite (md fallback {sprite})")
        emos = [e for e in sorted(official_emotions(pfolder)) if not e.endswith("^")]
        faces = match_faces(rom, table, dex, pfolder, emos, log) if emos else {}
        if faces:
            entry["faces"] = faces
        if entry:
            out[key] = entry
    for u in unmatched:
        log("no pixel match: " + u)
    return out


def load_map() -> dict:
    return json.loads(MAP_PATH.read_text(encoding="utf-8")) if MAP_PATH.is_file() else {}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rom", required=True, help="Explorers of Sky (USA) .nds")
    ap.add_argument("--src", default=str(DEFAULT_SRC), help="SpriteCollab checkout")
    args = ap.parse_args()
    rom = EosRom(args.rom)
    m = build_map(rom, Path(args.src))
    MAP_PATH.write_text(json.dumps(m, indent=1, sort_keys=True) + "\n", encoding="utf-8")
    sprites = sum(1 for v in m.values() if "sprite" in v)
    anims = sum(len(v.get("anims", {})) for v in m.values())
    blocks = sum(1 for v in m.values() if "faces" in v)
    faces = sum(len(v.get("faces", {})) for v in m.values())
    print(f"{MAP_PATH.name}: {sprites} sprite folders ({anims} animations), {blocks} portrait folders ({faces} faces)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
