#!/usr/bin/env python3
"""Proves the in-game rebuild of the official PMD art equals the bake, byte for byte.

Runs jobs/pmd_rip.lua (the background job's code, as a module) under LuaJIT / Lua on an
Explorers of Sky ROM for every recipe in a bake's index.json / portraits.json, then decodes
what it wrote the way lib/pmd_rip.lua does (shiny = the normal sheet through the colour
maps + the shiny touch-ups of shinyfix.bin, foam band, portrait faces) and compares each sheet with the baked PNG.

    python3 tools/check_pmd_rip.py --rom <EoS USA .nds>                 # assets/pmd
    python3 tools/check_pmd_rip.py --rom <rom> --bake <dir> --species 1,6,25

Exit 1 on any difference.
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(Path(__file__).resolve().parent))
import pmd_shiny_fix  # noqa: E402

RUNNER = r"""
local repo, romPath, bake, outDir, only, useFp = ...
local Rip = assert(loadfile(repo .. "/jobs/pmd_rip.lua"))("module")
local fp = useFp == "1" and assert(loadfile(repo .. "/lib/pmd_rip_fingerprints.lua"))().rows or nil
local J = dofile(repo .. "/lib/json_decode.lua")
local function slurp(p) local f = assert(io.open(p, "rb")) local s = f:read("*a") f:close() return s end
local index = J.decode(slurp(bake .. "/index.json"))
local pindex = J.decode(slurp(bake .. "/portraits.json"))
local want
if only ~= "" then
  want = {}
  for k in only:gmatch("[^,]+") do want[k] = true end
end
local fh = assert(io.open(romPath, "rb"))
local rom, problem, why = Rip.openRom(function(off, len) fh:seek("set", off) return fh:read(len) end, fp)
if not rom then print("ROM " .. tostring(problem) .. ": " .. tostring(why)) os.exit(3) end
print("ROM " .. rom.code .. (fp and " (fingerprints checked)" or " (fingerprints NOT checked)"))
local skipped = {}
local keys = {}
for k in pairs(index.dex) do keys[k] = true end
for k in pairs(pindex.dex) do keys[k] = true end
local function write(path, bytes)
  local f = assert(io.open(outDir .. "/" .. path:gsub("/", "__"), "wb"))
  f:write(bytes)
  f:close()
end
local t0, ns, nf = os.clock(), 0, 0
for key in pairs(keys) do
  if not want or want[key] then
    local item = { key = key, sheets = {}, faces = {} }
    for anim, a in pairs(index.dex[key] or {}) do
      if type(a) == "table" and a.rip then
        item.sheets[#item.sheets + 1] = { anim = anim, rip = a.rip,
          entry = { cw = a.cw, ch = a.ch, cols = a.cols, waterline = a.waterline, bowl = a.bowl } }
      end
    end
    local p = pindex.dex[key]
    if p and p.rip then
      for i, v in ipairs(p.rip.e) do
        if type(v) == "table" then item.faces[#item.faces + 1] = { col = i - 1, b = v[1], e = v[2] }
        elseif v ~= -1 then item.faces[#item.faces + 1] = { col = i - 1, b = p.rip.b, e = v } end
      end
    end
    local s, f, errs = rom:bakeItem(item, write, "v", skipped)
    ns, nf = ns + s, nf + f
    for _, e in ipairs(errs) do print("ERR " .. e) end
  end
end
print(("LUA sheets %d faces %d skipped %d in %.1f s"):format(ns, nf, #skipped, os.clock() - t0))
"""


def unruns(b: bytes, n: int) -> bytes:
    out, i = bytearray(), 0
    while len(out) < n and i < len(b):
        c = b[i]
        if c < 128:
            out += b[i + 1:i + 2 + c]
            i += c + 2
        else:
            out += bytes([b[i + 1]]) * (c - 126)
            i += 2
    return bytes(out)


def sheet_rgba(path: Path, cmap: dict | None, fix: list | None = None) -> np.ndarray:
    b = path.read_bytes()
    assert b[:4] == b"PMR1", path
    w, h, n = struct.unpack_from("<HHH", b, 4)
    pal = [tuple(b[10 + 3 * k:13 + 3 * k]) for k in range(n)]
    o = 10 + 3 * n
    foam = struct.unpack_from("<H", b, o)[0] - 1
    idx = np.frombuffer(unruns(b[o + 2:], w * h), dtype=np.uint8).reshape(h, w)
    lut = np.zeros((256, 4), dtype=np.uint8)
    for k, c in enumerate(pal):
        if k == 0:
            continue
        if cmap and k != foam:
            c = cmap.get(c, c)
        lut[k] = c + (255,)
    out = lut[idx]
    if fix:
        flat, fi = out.reshape(-1, 4), idx.reshape(-1)
        for at, rgb in fix:
            if at < fi.size and fi[at] != 0 and fi[at] != foam:
                flat[at] = rgb + (255,)
    return out


def visible(p: Path) -> np.ndarray:
    a = np.array(Image.open(p).convert("RGBA"))
    a[a[..., 3] == 0] = 0
    return a


def maplist(lst) -> dict:
    lst = lst or []
    return {tuple(lst[i:i + 3]): tuple(lst[i + 3:i + 6]) for i in range(0, len(lst) - 5, 6)}


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--rom", default=os.environ.get("EOS_ROM"), help="Explorers of Sky ROM, any region ($EOS_ROM)")
    ap.add_argument("--bake", default=str(ROOT / "assets" / "pmd"), help="a --rom bake (default assets/pmd)")
    ap.add_argument("--species", default="", help="comma list of index keys (\"6\", \"479-heat\")")
    ap.add_argument("--lua", default=shutil.which("luajit") or shutil.which("lua"))
    ap.add_argument("--no-fp", action="store_true", help="do not check the ROM against lib/pmd_rip_fingerprints.lua")
    args = ap.parse_args()
    if not args.rom or not args.lua:
        print("ERROR: needs --rom and luajit (or lua) on PATH", file=sys.stderr)
        return 2
    bake = Path(args.bake)
    index = json.loads((bake / "index.json").read_text(encoding="utf-8"))["dex"]
    pindex = json.loads((bake / "portraits.json").read_text(encoding="utf-8"))["dex"]
    only = {k for k in args.species.split(",") if k}
    fixes = pmd_shiny_fix.read(bake / pmd_shiny_fix.FILE_NAME)
    with tempfile.TemporaryDirectory() as tmp:
        runner = Path(tmp) / "run.lua"
        runner.write_text(RUNNER, encoding="utf-8")
        out = Path(tmp) / "out"
        out.mkdir()
        res = subprocess.run([args.lua, str(runner), ROOT.as_posix(), args.rom, bake.as_posix(), out.as_posix(),
                              args.species, "0" if args.no_fp else "1"], capture_output=True, text=True)
        print(res.stdout.strip())
        if res.returncode != 0:
            print(res.stderr, file=sys.stderr)
            return 1
        ok, bad = 0, []
        for key, e in index.items():
            if only and key not in only:
                continue
            stem = key if "-" in key else f"{int(key):03d}"
            for anim, a in e.items():
                if not isinstance(a, dict) or "rip" not in a:
                    continue
                cmap = maplist(e.get("shinyMap"))
                cmap.update(maplist(a["rip"].get("smap")))
                for folder in (anim, "foam" + anim):
                    f = out / f"v__s__{folder}__{key}.bin"
                    for variant, m, fx in (("normal", None, None), ("shiny", cmap, fixes.get(f"{anim}/{key}"))):
                        p = bake / folder / f"{stem}-{variant}.png"
                        if not p.exists():
                            continue
                        if not f.exists():
                            bad.append(f"{key} {folder}: not rebuilt")
                            break
                        got, want = sheet_rgba(f, m, fx), visible(p)
                        if got.shape != want.shape or not (got == want).all():
                            n = "size" if got.shape != want.shape else int((got != want).any(axis=2).sum())
                            bad.append(f"{key} {folder} {variant}: {n} px differ")
                        else:
                            ok += 1
        for key, p in pindex.items():
            if (only and key not in only) or "rip" not in p:
                continue
            stem = key if "-" in key else f"{int(key):03d}"
            f = out / f"v__p__{key}.bin"
            if not f.exists():
                bad.append(f"{key} portraits: not rebuilt")
                continue
            b = f.read_bytes()
            want = visible(bake / "portraits" / f"{stem}-normal.png")
            o = 5
            for _ in range(b[4]):
                col = b[o]
                lut = np.array([tuple(b[o + 1 + 3 * k:o + 4 + 3 * k]) + (255,) for k in range(16)], dtype=np.uint8)
                got = lut[np.frombuffer(b[o + 49:o + 49 + 1600], dtype=np.uint8).reshape(40, 40)]
                o += 49 + 1600
                if (got == want[:, col * 40:col * 40 + 40]).all():
                    ok += 1
                else:
                    bad.append(f"{key} portrait column {col} differs")
    for line in bad[:60]:
        print("DIFF " + line)
    print(f"{ok} identical, {len(bad)} different")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
