"""Read Pokemon sprites and portraits from a Pokemon Mystery Dungeon: Explorers of Sky ROM.

A clean-room reader, written from public-domain (CC0) format notes (ppmdu, pmd_wan) and checked
pixel for pixel against SpriteCollab's official ("CHUNSOFT") sheets. lib/pmd_rip.lua is its
runtime twin (the player's own ROM, through the mod's optional import); the two must agree
byte for byte (tests/pmd_rip_unit_test.lua, tools/check_pmd_rip.py).

    rom = EosRom(path)
    sheet, shadow, meta = rom.group_sheet(sprite_index, group)   # SpriteCollab-layout sheets
    img = rom.portrait(md_index, emotion)                        # 40x40 RGBA

Formats (all little-endian):
  NDS file system: FNT at 0x40, FAT at 0x48.
  Pack (MONSTER/*.bin): u32 0, u32 count, count x (u32 offset, u32 length).
  PKDPX: "PKDPX", u16 container length, 9 flag nibbles, u32 decompressed length, data at 0x14.
  AT4PX: "AT4PX", u16 container length, 9 flag nibbles, u16 decompressed length, data at 0x12.
  SIR0: "SIR0", u32 -> content header, u32 -> pointer list; every pointer is a file offset.
  WAN: see load_wan. Portraits (FONT/kaomado.kao): 160-byte blocks of 40 s32 slots
  (slot 2e = emotion e, 2e+1 its mirror; <= 0 none), record = 16 x RGB + AT4PX 40x40 4bpp tiles.
"""
from __future__ import annotations

import struct
from functools import lru_cache

import numpy as np
from PIL import Image

PACKS = ("monster", "m_ground", "m_attack")
# A group present in several packs: SpriteCollab's rips took the LAST of m_attack > m_ground >
# monster (the dungeon file's Walk can differ from the ground file's), so look in that order.
GROUP_ORDER = ("m_attack", "m_ground", "monster")
OAM_SIZE = {(0, 0): (8, 8), (0, 1): (16, 16), (0, 2): (32, 32), (0, 3): (64, 64),
            (1, 0): (16, 8), (1, 1): (32, 8), (1, 2): (32, 16), (1, 3): (64, 32),
            (2, 0): (8, 16), (2, 1): (8, 32), (2, 2): (16, 32), (2, 3): (32, 64)}
SHADOW_BOX = (-11, -4, 11, 4)  # the largest shadow ellipse round the shadow point (x1/y1 exclusive)
CENTRE_Y = -4                  # a SpriteCollab cell is centred on sprite point (0, -4)
EMOTIONS = ("Normal", "Happy", "Pain", "Angry", "Worried", "Sad", "Crying", "Shouting",
            "Teary-Eyed", "Determined", "Joyous", "Inspired", "Surprised", "Dizzy",
            "Special0", "Special1", "Sigh", "Stunned", "Special2", "Special3")
US_MD5 = "10af6a1a4d90ffb48bfb6c444324f7fd"


def u16(b, o): return struct.unpack_from("<H", b, o)[0]
def s16(b, o): return struct.unpack_from("<h", b, o)[0]
def u32(b, o): return struct.unpack_from("<I", b, o)[0]
def s32(b, o): return struct.unpack_from("<i", b, o)[0]


def px_decompress(src: bytes, start: int, end: int, flags: list[int]) -> bytes:
    out = bytearray()
    i = start
    while i < end:
        ctrl = src[i]
        i += 1
        for bit in range(7, -1, -1):
            if i >= end:
                break
            if ctrl >> bit & 1:
                out.append(src[i])
                i += 1
                continue
            b = src[i]
            i += 1
            hi, lo = b >> 4, b & 0xF
            if hi in flags:
                k = flags.index(hi)
                if k == 0:
                    n = [lo] * 4
                else:
                    base = lo + 1 if k == 1 else lo - 1 if k == 5 else lo
                    n = [base] * 4
                    if k <= 4:
                        n[k - 1] -= 1
                    else:
                        n[k - 5] += 1
                n = [x & 0xF for x in n]
                out.append(n[0] << 4 | n[1])
                out.append(n[2] << 4 | n[3])
            else:
                at = len(out) - 0x1000 + (lo << 8 | src[i])
                i += 1
                for j in range(hi + 3):
                    out.append(out[at + j])
    return bytes(out)


def unpx(b: bytes) -> bytes:
    if b[:5] == b"PKDPX":
        return px_decompress(b, 0x14, u16(b, 5), list(b[7:16]))
    if b[:5] == b"AT4PX":
        return px_decompress(b, 0x12, u16(b, 5), list(b[7:16]))
    return b


def paste_opaque(dst: np.ndarray, img: np.ndarray, x: int, y: int) -> None:
    """Copy img's non-zero pixels into dst at (x, y), clipped to dst (a frame's piece boxes can
    reach past the sheet; their opaque pixels never do)."""
    h, w = img.shape
    sx0, sy0 = max(0, -x), max(0, -y)
    sx1, sy1 = min(w, dst.shape[1] - x), min(h, dst.shape[0] - y)
    if sx0 >= sx1 or sy0 >= sy1:
        return
    part = img[sy0:sy1, sx0:sx1]
    view = dst[y + sy0:y + sy1, x + sx0:x + sx1]
    np.copyto(view, part, where=part > 0)


class Wan:
    """One decoded WAN sprite file."""

    def __init__(self, b: bytes):
        sub = u32(b, 4)
        anim_info, img_info = u32(b, sub), u32(b, sub + 4)
        imgtab, palinfo = u32(b, img_info), u32(b, img_info + 4)
        nimg = u16(b, img_info + 14)
        paldata = u32(b, palinfo)
        ncol = (palinfo - paldata) // 4
        self.palette = [tuple(b[paldata + 4 * k:paldata + 4 * k + 3]) for k in range(ncol)]
        self.images = []
        for k in range(nimg):
            p, raw = u32(b, imgtab + 4 * k), bytearray()
            while True:
                at, n = u32(b, p), u16(b, p + 4)
                p += 12
                if at == 0 and n == 0:
                    break
                raw += bytes(n) if at == 0 else b[at:at + n]
            arr = np.frombuffer(bytes(raw), dtype=np.uint8)
            px = np.empty(arr.size * 2, dtype=np.uint8)
            px[0::2], px[1::2] = arr & 0xF, arr >> 4  # low nibble = left pixel
            self.images.append(px)
        mf_tab, off_tab = u32(b, anim_info), u32(b, anim_info + 4)
        grp_tab, ngrp = u32(b, anim_info + 8), u16(b, anim_info + 12)
        nframes = (off_tab - mf_tab) // 4
        self.frames = []
        for f in range(nframes):
            p, pieces = u32(b, mf_tab + 4 * f), []
            while True:
                pieces.append((s16(b, p), u16(b, p + 4), u16(b, p + 6), u16(b, p + 8)))
                last = u16(b, p + 6) & 0x800
                p += 10
                if last:
                    break
            self.frames.append(pieces)
        self.points = [struct.unpack_from("<8h", b, off_tab + 16 * f) for f in range(nframes)]
        self.groups = []
        for g in range(ngrp):
            gp, gl = u32(b, grp_tab + 8 * g), u16(b, grp_tab + 8 * g + 4)
            if not gp or not gl:
                self.groups.append(None)
                continue
            ptrs = [u32(b, gp + 4 * k) for k in range(gl)]
            seqs = []
            for k, sp in enumerate(ptrs):
                if k > 0 and sp == ptrs[k - 1]:
                    continue  # a direction-less group: one row
                seq, q = [], sp
                while b[q] != 0:
                    ox, oy, sx, sy = struct.unpack_from("<4h", b, q + 4)
                    seq.append((b[q], b[q + 1], u16(b, q + 2), ox, oy, sx, sy))
                    q += 12
                seqs.append(seq)
            self.groups.append(seqs)
        self._render = {}

    def render(self, fi: int):
        """Meta-frame fi -> (x0, y0, indices array h x w, 0 = transparent) in sprite space."""
        if fi in self._render:
            return self._render[fi]
        resolved = []
        for idx, a0, a1, a2 in self.frames[fi]:
            if idx == -1:  # the image of the earlier piece with the same tile number
                idx = next(r[0] for r in reversed(resolved) if r[3] & 0x3FF == a2 & 0x3FF)
            resolved.append((idx, a0, a1, a2))
        parts = []
        for idx, a0, a1, a2 in resolved:
            w, h = OAM_SIZE[(a0 >> 14, a1 >> 14)]
            x, y = (a1 & 0x1FF) - 256, (a0 & 0x3FF) - 512
            tiles = self.images[idx][: w * h].reshape(h // 8, w // 8, 8, 8)
            piece = tiles.transpose(0, 2, 1, 3).reshape(h, w)
            if a1 & 0x1000:
                piece = piece[:, ::-1]
            if a1 & 0x2000:
                piece = piece[::-1, :]
            pal = (a2 >> 12) * 16
            parts.append((x, y, (piece + pal * (piece > 0)).astype(np.uint8) if pal else piece))
        if not parts:
            out = (0, 0, np.zeros((0, 0), dtype=np.uint8))
        else:
            x0 = min(p[0] for p in parts)
            y0 = min(p[1] for p in parts)
            x1 = max(p[0] + p[2].shape[1] for p in parts)
            y1 = max(p[1] + p[2].shape[0] for p in parts)
            canvas = np.zeros((y1 - y0, x1 - x0), dtype=np.uint8)
            for x, y, piece in reversed(parts):  # the first piece ends up on top
                view = canvas[y - y0:y - y0 + piece.shape[0], x - x0:x - x0 + piece.shape[1]]
                np.copyto(view, piece, where=piece > 0)
            out = (x0, y0, canvas)
        self._render[fi] = out
        return out


class EosRom:
    def __init__(self, path):
        self.data = open(path, "rb").read()
        # any region (C2SE USA, C2SP Europe ...): what is read is checked piece by piece against
        # the reference ROM's fingerprints instead (tools/pmd_rip_fingerprints.py)
        if self.data[0xC:0xF] != b"C2S":
            raise ValueError("not Explorers of Sky: game code %r" % self.data[0xC:0x10])
        self.files = {}
        self._walk(0xF000, "")
        self.packs = {name: self._pack(self.file(f"MONSTER/{name}.bin")) for name in PACKS}
        self.md = self.file("BALANCE/monster.md")
        self.kao = self.file("FONT/kaomado.kao")

    def _walk(self, dir_id, path):
        d = self.data
        fnt = u32(d, 0x40)
        base = fnt + (dir_id & 0xFFF) * 8
        p, fid = fnt + u32(d, base), u16(d, base + 4)
        while True:
            t = d[p]
            p += 1
            if t == 0:
                break
            name = d[p:p + (t & 0x7F)].decode("latin1")
            p += t & 0x7F
            if t & 0x80:
                self._walk(u16(d, p), path + name + "/")
                p += 2
            else:
                self.files[path + name] = fid
                fid += 1

    def file(self, path) -> bytes:
        fat, fid = u32(self.data, 0x48), self.files[path]
        return self.data[u32(self.data, fat + 8 * fid):u32(self.data, fat + 8 * fid + 4)]

    @staticmethod
    def _pack(b):
        return b, [(u32(b, 8 + 8 * i), u32(b, 12 + 8 * i)) for i in range(u32(b, 4))]

    @lru_cache(maxsize=64)
    def wan(self, pack: str, sprite: int) -> Wan | None:
        b, ents = self.packs[pack]
        off, n = ents[sprite]
        if not n:
            return None
        w = Wan(unpx(b[off:off + n]))
        return w if w.images else None

    def group_wan(self, sprite: int, group: int) -> Wan | None:
        for pack in GROUP_ORDER:
            w = self.wan(pack, sprite)
            if w is not None and group < len(w.groups) and w.groups[group]:
                return w
        return None

    def group_count(self, sprite: int) -> int:
        w = self.wan("monster", sprite) or self.wan("m_ground", sprite)
        return len(w.groups) if w else 0

    def group_sheet(self, sprite: int, group: int):
        """SpriteCollab's layout for one animation group: (Anim sheet, Shadow sheet (a white pixel
        at each cell's shadow point), {fw, fh, durations, rows}) or None."""
        w = self.group_wan(sprite, group)
        if w is None:
            return None
        seqs = w.groups[group]
        bx0 = by0 = 10 ** 6
        bx1 = by1 = -10 ** 6
        for seq in seqs:
            for _d, _f, fi, ox, oy, sx, sy in seq:
                x0, y0, img = w.render(fi)
                ys, xs = np.nonzero(img)
                if xs.size:
                    bx0, bx1 = min(bx0, x0 + xs.min() + ox), max(bx1, x0 + xs.max() + 1 + ox)
                    by0, by1 = min(by0, y0 + ys.min() + oy), max(by1, y0 + ys.max() + 1 + oy)
                pts = w.points[fi]
                for k in range(4):
                    px, py = pts[2 * k], pts[2 * k + 1]
                    bx0, bx1 = min(bx0, px + ox), max(bx1, px + ox + 1)
                    by0, by1 = min(by0, py + oy), max(by1, py + oy + 1)
                bx0, by0 = min(bx0, SHADOW_BOX[0] + sx), min(by0, SHADOW_BOX[1] + sy)
                bx1, by1 = max(bx1, SHADOW_BOX[2] + sx), max(by1, SHADOW_BOX[3] + sy)
        hw = max(-bx0, bx1)
        hh = max(CENTRE_Y - by0, by1 - CENTRE_Y)
        fw = ((2 * hw - 1) // 8 + 1) * 8
        fh = ((2 * hh - 1) // 8 + 1) * 8
        left, top = -fw // 2, CENTRE_Y - fh // 2
        cols = max(len(s) for s in seqs)
        idx = np.zeros((fh * len(seqs), fw * cols), dtype=np.uint8)
        shadow = Image.new("RGBA", (fw * cols, fh * len(seqs)), (0, 0, 0, 0))
        for r, seq in enumerate(seqs):
            for c, (_d, _f, fi, ox, oy, sx, sy) in enumerate(seq):
                x0, y0, img = w.render(fi)
                if img.size:
                    paste_opaque(idx, img, c * fw + x0 + ox - left, r * fh + y0 + oy - top)
                shadow.putpixel((c * fw + sx - left, r * fh + sy - top), (255, 255, 255, 255))
        durations = []
        for c in range(cols):
            durations.append(next(s[c][0] for s in seqs if len(s) > c))
        sheet = self.colour(idx, w.palette)
        return sheet, shadow, {"fw": fw, "fh": fh, "durations": durations, "rows": len(seqs)}

    @staticmethod
    def colour(idx: np.ndarray, palette) -> Image.Image:
        lut = np.zeros((256, 4), dtype=np.uint8)
        for k, (r, g, b) in enumerate(palette):
            lut[k] = (r, g, b, 255 if k % 16 else 0)
        return Image.fromarray(lut[idx], "RGBA")

    # ---- monster.md
    def md_count(self) -> int:
        return u32(self.md, 4)

    def md_entry(self, i: int) -> dict:
        o = 8 + 68 * i
        return {"dex": u16(self.md, o + 4), "sprite": s16(self.md, o + 0x10),
                "gender": self.md[o + 0x12], "shadow": struct.unpack_from("<b", self.md, o + 0x2E)[0]}

    # ---- portraits
    def portrait_slot(self, block: int, slot: int) -> int:
        return s32(self.kao, block * 160 + slot * 4)

    def portrait(self, block: int, emotion: int, mirrored: bool = False) -> Image.Image | None:
        v = self.portrait_slot(block, 2 * emotion + (1 if mirrored else 0))
        if v <= 0:
            return None
        k = self.kao
        pal = [tuple(k[v + 3 * i:v + 3 * i + 3]) for i in range(16)]
        raw = np.frombuffer(unpx(k[v + 48:]), dtype=np.uint8)
        px = np.empty(raw.size * 2, dtype=np.uint8)
        px[0::2], px[1::2] = raw & 0xF, raw >> 4
        idx = px.reshape(5, 5, 8, 8).transpose(0, 2, 1, 3).reshape(40, 40)
        lut = np.array([(r, g, b, 255) for r, g, b in pal], dtype=np.uint8)
        return Image.fromarray(lut[idx], "RGBA")
