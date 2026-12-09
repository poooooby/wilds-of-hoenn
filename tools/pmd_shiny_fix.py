#!/usr/bin/env python3
"""The shiny colour fixes of the official PMD sheets (assets/pmd/shinyfix.bin).

An official animation's shiny is rebuilt in game from the player's ROM: the normal sheet
recoloured through a colour map (index.json `shinyMap` / `rip.smap`). PMDCollab's shinies of
that art are community recolours that were touched up by hand here and there (a flame, a
band, a few leaves), which a one-colour-to-one-colour map cannot say. This file holds those
touches: per sheet, the pixels whose shiny colour is not the map's answer, with PMDCollab's
colour. Only colours -- a pixel is listed only where the normal art (the ROM's) is drawn, and
the game paints it over the recoloured sheet as it loads it (lib/pmd_rip.lua), the same
pixels of its foam band too.

Format (little-endian): "PSF1", u16 sheets, then per sheet u8 name length, name
("<anim>/<index key>", e.g. "walk/6"), u32 offset, u32 length; each body = u16 colours,
colours x RGB, then runs until its end: LEB128 gap (pixels after the previous run), LEB128
run length, run length x colour index (u8, or u16 when there are more than 256 colours).
Pixels are counted row by row over the baked sheet (its exact size).
"""
from __future__ import annotations

import struct
from pathlib import Path

MAGIC = b"PSF1"
FILE_NAME = "shinyfix.bin"


def _leb(n: int) -> bytes:
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def _unleb(b: bytes, i: int) -> tuple[int, int]:
    n, shift = 0, 0
    while True:
        c = b[i]
        i += 1
        n |= (c & 0x7F) << shift
        if c < 0x80:
            return n, i
        shift += 7


def encode_sheet(fixes: list[tuple[int, tuple[int, int, int]]]) -> bytes:
    """[(pixel index, rgb)] ascending -> one body."""
    colours: dict = {}
    for _, c in fixes:
        colours.setdefault(c, len(colours))
    wide = len(colours) > 256
    out = bytearray(struct.pack("<H", len(colours)))
    for c in colours:
        out += bytes(c)
    k, last = 0, 0
    while k < len(fixes):
        start = fixes[k][0]
        j = k
        while j + 1 < len(fixes) and fixes[j + 1][0] == fixes[j][0] + 1:
            j += 1
        out += _leb(start - last) + _leb(j - k + 1)
        for _, c in fixes[k:j + 1]:
            out += struct.pack("<H", colours[c]) if wide else bytes([colours[c]])
        last = fixes[j][0] + 1
        k = j + 1
    return bytes(out)


def decode_sheet(body: bytes) -> list[tuple[int, tuple[int, int, int]]]:
    n = struct.unpack_from("<H", body, 0)[0]
    cols = [tuple(body[2 + 3 * k:5 + 3 * k]) for k in range(n)]
    wide = n > 256
    i, at, out = 2 + 3 * n, 0, []
    while i < len(body):
        gap, i = _unleb(body, i)
        run, i = _unleb(body, i)
        at += gap
        for _ in range(run):
            if wide:
                c = struct.unpack_from("<H", body, i)[0]
                i += 2
            else:
                c = body[i]
                i += 1
            out.append((at, cols[c]))
            at += 1
    return out


def write(path: Path, sheets: dict[str, list]) -> None:
    """{name: [(pixel, rgb)]} -> the file (empty lists left out; none -> no file)."""
    sheets = {k: v for k, v in sheets.items() if v}
    if not sheets:
        path.unlink(missing_ok=True)
        return
    bodies = [(k.encode(), encode_sheet(sorted(v))) for k, v in sorted(sheets.items())]
    head = 6 + sum(1 + len(n) + 8 for n, _ in bodies)
    table, data, off = bytearray(), bytearray(), head
    for n, b in bodies:
        table += bytes([len(n)]) + n + struct.pack("<II", off, len(b))
        data += b
        off += len(b)
    path.write_bytes(MAGIC + struct.pack("<H", len(bodies)) + bytes(table) + bytes(data))


def read(path: Path) -> dict[str, list]:
    """The file -> {name: [(pixel, rgb)]} ({} without one)."""
    if not path.is_file():
        return {}
    b = path.read_bytes()
    if b[:4] != MAGIC:
        return {}
    n = struct.unpack_from("<H", b, 4)[0]
    i, out = 6, {}
    for _ in range(n):
        ln = b[i]
        name = b[i + 1:i + 1 + ln].decode()
        off, size = struct.unpack_from("<II", b, i + 1 + ln)
        i += 1 + ln + 8
        out[name] = decode_sheet(b[off:off + size])
    return out
