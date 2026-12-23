"""OpenMap NavKit walk grid with roads (roads step 2).

Builds Terrain0.lua (Eastern Kingdoms) and Terrain1.lua (Kalimdor) for the addon from the local
WoW Forever client, like Lodestar's gen_terrain.py, plus:
  * a ROAD bit per 16.7-yard cell, from the ground textures (a cell is road when road textures
    cover at least ROAD_MIN of it; road textures are picked by name, see road-textures.txt);
  * a gentler slope rule: a cell is too steep when its AVERAGE slope is over the limit, not its
    single steepest step (that blocked ordinary hills);
  * road cells stay walkable on slopes, and road-to-road steps may climb up to RAMPA_ROAD.

Per tile the data is RLE of 1024 link bytes + 128 water bytes + 128 road bytes. The addon reads
the old format (no road bytes) too.

    py gen_navgrid.py              # both continents -> out\\Terrain0.lua, out\\Terrain1.lua + check pictures
    py gen_navgrid.py --map 0      # one continent
    py gen_navgrid.py --check-only # only the check pictures of the sample tiles (fast)

Check pictures (out\\check_*.png): the tile's minimap with road cells in gold and blocked cells in
red, old rule on the left, new rule on the right.

Reuses Lodestar's casc.py and gen_terrain.py (MIT, Copyright (c) 2026 Daniel Costa, see
THIRD-PARTY\\LICENSE-Lodestar.txt): the ADT reading (quadrante) and the file format are theirs.
"""
import argparse
import csv
import math
import os
import re
import struct
import sys
import time
import types
import urllib.request

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
LODESTAR = os.path.join(HERE, "..", "lodestar")
sys.path.insert(0, LODESTAR)
sys.path.insert(0, HERE)
import casc  # noqa: E402

# gen_terrain imports gen_travel only for its wago table reader, whose own imports are missing
# here; give it a stand-in so the terrain code loads. We read the one table it needs ourselves.
_stub = types.ModuleType("gen_travel")
_stub.tabela = lambda nome: (_ for _ in ()).throw(RuntimeError("table %s not available" % nome))
sys.modules.setdefault("gen_travel", _stub)
import gen_terrain as gt  # noqa: E402
import probe_textures as pt  # noqa: E402  (BLP/PNG helpers, client opening)

TILE, CHUNK, CEL, LADO, TOPO = gt.TILE, gt.CHUNK, gt.CEL, gt.LADO, gt.TOPO
RAMPA = gt.RAMPA               # steepest walkable rise per yard (1.25, about 51 degrees)
RAMPA_ROAD = 2.0               # road to road: the cell averages blur a road cut into a hillside
ROAD_MIN = 0.20                # share of a cell road textures must cover
DIRS = gt.DIRS
WDT = pt.WDT
SAMPLES = [("goldshire", 0, -9460.0, 60.0), ("crossroads", 1, -440.0, -2650.0),
           ("redridge", 0, -9250.0, -2150.0), ("thousandneedles", 1, -5100.0, -1400.0),
           ("deathknell", 0, 1941.0, 1587.0)]
# candidate rules for the check pictures: (label, steepest walkable rise per yard, share of a cell's
# steps that may be steeper; None = the cell's average slope instead)
STEEP, STEEP_SHARE = 1.0, 0.34
CANDIDATES = [("s125_34", 1.25, 0.34), ("s100_34", 1.0, 0.34), ("s100_50", 1.0, 0.5), ("m100", 1.0, None)]
ROAD_WORDS = ("road", "cobble", "street", "path", "brick", "paver", "pavement", "flagstone")
OUT = os.path.join(HERE, "out")
log_lines = []


def say(s=""):
    print(s)
    log_lines.append(s)


# ---------------------------------------------------------------- names and road textures
def load_names():
    names = {}
    with open(os.path.join(HERE, "tileset-listfile.csv"), encoding="utf-8") as fh:
        for row in csv.reader(fh, delimiter=";"):
            if len(row) >= 2 and row[0].isdigit():
                names[int(row[0])] = row[1].strip().lower()
    return names


def road_rules():
    """road-textures.txt: lines '+text' always road, '-text' never road (matched in the file name)."""
    plus, minus = [], []
    p = os.path.join(HERE, "road-textures.txt")
    if os.path.exists(p):
        for line in open(p, encoding="utf-8"):
            line = line.strip().lower()
            if line.startswith("+"):
                plus.append(line[1:].strip())
            elif line.startswith("-"):
                minus.append(line[1:].strip())
    return plus, minus


def is_road(name, rules):
    if not name:
        return False
    base = name.replace("\\", "/").rsplit("/", 1)[-1]
    plus, minus = rules
    if any(m and m in base for m in minus):
        return False
    if any(p and p in base for p in plus):
        return True
    return any(w in base for w in ROAD_WORDS)


# ---------------------------------------------------------------- harmful liquids
def harmful_liquids(version):
    """LiquidType ids that hurt (magma, slime): SoundBank 2 or 3, from wago.tools (cached)."""
    cache = os.path.join(HERE, "build")
    os.makedirs(cache, exist_ok=True)
    for build in (version, "1.60.1.70245"):
        path = os.path.join(cache, "LiquidType-%s.csv" % build)
        if not os.path.exists(path):
            try:
                req = urllib.request.Request("https://wago.tools/db2/LiquidType/csv?build=%s" % build,
                                             headers={"User-Agent": "navkit-tools/1.0"})
                with urllib.request.urlopen(req, timeout=60) as r:
                    data = r.read().decode("utf-8")
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(data)
            except Exception as e:
                say("  (LiquidType for %s not downloaded: %s)" % (build, e))
                continue
        rows = list(csv.DictReader(open(path, encoding="utf-8")))
        ids = {int(r["ID"]) for r in rows if r.get("SoundBank") in ("2", "3")}
        if ids:
            say("Harmful liquids from LiquidType %s: %s" % (build, sorted(ids)))
            return ids
    ids = {3, 4, 7, 8, 11, 12, 15, 19, 20, 21}
    say("WARNING: LiquidType table not available; using a best guess for lava/slime: %s" % sorted(ids))
    return ids


# ---------------------------------------------------------------- ground textures -> road weight
def _alpha(mcal, off, compressed, big):
    if compressed:
        out, p = bytearray(), off
        while len(out) < 4096 and p < len(mcal):
            b = mcal[p]
            p += 1
            n = b & 0x7F
            if b & 0x80:
                out += bytes((mcal[p],)) * n
                p += 1
            else:
                out += mcal[p:p + n]
                p += n
        a = np.frombuffer(bytes(out[:4096]).ljust(4096, b"\0"), np.uint8)
    elif big:
        a = np.frombuffer(mcal[off:off + 4096].ljust(4096, b"\0"), np.uint8)
    else:
        b = np.frombuffer(mcal[off:off + 2048].ljust(2048, b"\0"), np.uint8)
        a = np.empty(4096, np.uint8)
        a[0::2] = (b & 0x0F) * 17
        a[1::2] = (b >> 4) * 17
    return a.reshape(64, 64).astype(np.float32) / 255.0


def road_weight(tex0, roadset, big, seen):
    """32 x 32 share of each cell covered by road textures (visible weight, layers blended in
    order). `seen` collects {texture fdid: cells where it is the main road texture}."""
    chunks = casc.pedacos_wow(tex0)
    d = dict(chunks)
    mdid = d.get("MDID", b"")
    fdids = struct.unpack_from("<%dI" % (len(mdid) // 4), mdid, 0) if mdid else ()
    out = np.zeros((32, 32), np.float32)
    ci = 0
    for nome, b in chunks:
        if nome != "MCNK":
            continue
        iy, ix = divmod(ci, 16)
        ci += 1
        if ci > 256:
            break
        sub = dict(casc.pedacos_wow(b))
        mcly, mcal = sub.get("MCLY", b""), sub.get("MCAL", b"")
        layers = [struct.unpack_from("<IIIi", mcly, i * 16) for i in range(len(mcly) // 16)]
        roads = [i for i, L in enumerate(layers) if L[0] < len(fdids) and fdids[L[0]] in roadset]
        if not roads:
            continue
        alphas = []
        for i, (tid, flags, off, _e) in enumerate(layers):
            if i == 0:
                alphas.append(None)
            elif flags & 0x100:
                alphas.append(_alpha(mcal, off, bool(flags & 0x200), big))
            else:
                alphas.append(np.zeros((64, 64), np.float32))
        w = np.zeros((64, 64), np.float32)
        best, bestw = None, 0.0
        for i in roads:
            vis = np.ones((64, 64), np.float32) if i == 0 else alphas[i].copy()
            for j in range(i + 1, len(layers)):
                vis *= 1.0 - alphas[j]
            w += vis
            s = float(vis.sum())
            if s > bestw:
                best, bestw = fdids[layers[i][0]], s
        cells = np.minimum(w, 1.0).reshape(2, 32, 2, 32).mean(axis=(1, 3))
        out[iy * 2:iy * 2 + 2, ix * 2:ix * 2 + 2] = cells
        if best is not None:
            seen[best] = seen.get(best, 0) + int((cells >= ROAD_MIN).sum())
    return out


# ---------------------------------------------------------------- the grid
def maid_all(wdt):
    maid = dict(casc.pedacos_wow(wdt))["MAID"]
    out = {}
    for i in range(64 * 64):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            out[(i // 64, i % 64)] = v
    return out


def tile_grids(c, ids, ruins, roadset, big, seen):
    """For one tile: centre height, old passable, new passable, deep water, road, steep(avg)."""
    adt = c.le(ids[0])
    if not adt:
        return None
    alt, buraco, agua, ruim = gt.quadrante(adt, ruins)
    v = np.lib.stride_tricks.sliding_window_view(alt, (5, 5))[::4, ::4]           # 32x32x5x5
    centro = v.mean(axis=(2, 3))
    passo = CHUNK / 8
    d0, d1 = np.abs(np.diff(v, axis=2)), np.abs(np.diff(v, axis=3))
    worst = np.maximum(d0.max(axis=(2, 3)), d1.max(axis=(2, 3))) / passo
    mean = (d0.mean(axis=(2, 3)) + d1.mean(axis=(2, 3))) / 2 / passo
    a4 = agua.reshape(32, 4, 32, 4)
    sup = np.nanmax(np.where(np.isnan(a4), -np.inf, a4), axis=(1, 3))
    funda = sup - centro > gt.FUNDO
    nociva = ruim.reshape(32, 4, 32, 4).any(axis=(1, 3))
    tex0 = c.le(ids[3]) if ids[3] else None
    rw = road_weight(tex0, roadset, big, seen) if tex0 else np.zeros((32, 32), np.float32)
    road = (rw >= ROAD_MIN) & ~buraco & ~nociva & ~funda
    H = np.where(funda & ~nociva, sup, centro)
    W = funda & ~nociva
    P_old = (~(worst > RAMPA) | funda) & ~buraco & ~nociva
    # slope rule (0.15): blocked when the mean slope is too steep, or when more than a third of the
    # cell's steps rise more than 1 yd per yd (seals ridges whose average looks walkable)
    share = ((d0 / passo > STEEP).mean(axis=(2, 3)) + (d1 / passo > STEEP).mean(axis=(2, 3))) / 2
    P_new = (~((mean > RAMPA) | (share > STEEP_SHARE)) | funda | road) & ~buraco & ~nociva
    # (candidate rules: blocked when a good part of the cell is too steep, even if its average isn't)
    cands = []
    for _, lim, sh in CANDIDATES:
        if sh is None:
            bad = mean > lim
        else:
            share = ((d0 / passo > lim).mean(axis=(2, 3)) + (d1 / passo > lim).mean(axis=(2, 3))) / 2
            bad = (mean > RAMPA) | (share > sh)
        cands.append((~bad | funda | road) & ~buraco & ~nociva)
    return H, P_old, P_new, W, road, np.stack(cands)


def links(H, P, R):
    L = np.zeros(H.shape, np.uint8)
    for d, (dr, dc) in enumerate(DIRS):
        Hn = np.roll(np.roll(H, -dr, 0), -dc, 1)
        Pn = np.roll(np.roll(P, -dr, 0), -dc, 1)
        Rn = np.roll(np.roll(R, -dr, 0), -dc, 1)
        rise = np.abs(Hn - H) / (CEL * math.hypot(dr, dc))
        ok = P & Pn & ((rise <= RAMPA) | (R & Rn & (rise <= RAMPA_ROAD)))
        if dr and dc:
            ok &= np.roll(P, -dr, 0) & np.roll(P, -dc, 1)
        if dr == -1:
            ok[0, :] = False
        if dr == 1:
            ok[-1, :] = False
        if dc == 1:
            ok[:, -1] = False
        if dc == -1:
            ok[:, 0] = False
        L |= ok.astype(np.uint8) << d
    return L


def continent(c, cid, names, rules, ruins, only=None):
    wdt = c.le(WDT[cid])
    big = bool(struct.unpack_from("<I", dict(casc.pedacos_wow(wdt))["MPHD"], 0)[0] & 0x84)
    tiles = maid_all(wdt)
    roadset = set()
    for fdid, nm in names.items():
        if is_road(nm, rules):
            roadset.add(fdid)
    H = np.full((LADO, LADO), np.nan, np.float32)
    Po = np.zeros((LADO, LADO), bool)
    Pn = np.zeros((LADO, LADO), bool)
    W = np.zeros((LADO, LADO), bool)
    R = np.zeros((LADO, LADO), bool)
    Ps = np.zeros((len(CANDIDATES), LADO, LADO), bool)
    seen = {}
    todo = sorted(tiles) if only is None else [t for t in sorted(tiles) if t in only]
    t0 = time.time()
    for n, (lin, col) in enumerate(todo):
        g = tile_grids(c, tiles[(lin, col)], ruins, roadset, big, seen)
        if g is None:
            continue
        r0, c0 = lin * 32, col * 32
        for arr, val in zip((H, Po, Pn, W, R), g[:5]):
            arr[r0:r0 + 32, c0:c0 + 32] = val
        Ps[:, r0:r0 + 32, c0:c0 + 32] = g[5]
        if (n + 1) % 50 == 0:
            print("  map %d: %d/%d tiles, %.0f s" % (cid, n + 1, len(todo), time.time() - t0))
    return H, Po, Pn, W, R, tiles, seen, Ps


# ---------------------------------------------------------------- output
def write_lua(path, cid, version, L, W, R, tiles):
    lines = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_navgrid.py from client %s (local CASC)." % version,
             "-- Based on Lodestar's gen_terrain.py (MIT, see LICENSE-Lodestar.txt).",
             "-- Per tile (row*64+col): RLE of 1024 link bytes + 128 deep-water bits + 128 road bits.",
             "local ADDON, ns = ...", "if not ns then return end",
             "ns.terrain = ns.terrain or {}",
             "ns.terrain[%d] = {" % cid]
    total = 0
    for (lin, col) in sorted(tiles):
        sl = (slice(lin * 32, lin * 32 + 32), slice(col * 32, col * 32 + 32))
        bl = L[sl].tobytes()
        bw = np.packbits(W[sl].ravel(), bitorder="little").tobytes()
        br = np.packbits(R[sl].ravel(), bitorder="little").tobytes()
        s = gt.rle(bl + bw + br)
        total += len(s)
        lines.append("\t[%d] = %s," % (lin * 64 + col, gt.lua_bytes(s)))
    lines.append("}")
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")
    return total


def check_picture(c, cid, lin, col, tiles, Po, Pn, R, label, Ps=None):
    ids = tiles.get((lin, col))
    if not ids or not ids[7]:
        say("  %s: no minimap picture" % label)
        return
    img = pt.blp_to_rgba(c.le(ids[7]) or b"")
    if not img:
        say("  %s: minimap picture not readable" % label)
        return
    w, h, px = img
    base = np.frombuffer(bytes(px), np.uint8).reshape(h, w, 4)[:, :, :3].astype(np.float32)
    k = w // 32
    sl = (slice(lin * 32, lin * 32 + 32), slice(col * 32, col * 32 + 32))
    panels = []
    sets = [(Po[sl], np.zeros((32, 32), bool)), (Pn[sl], R[sl])]
    if Ps is not None:
        for i in range(len(CANDIDATES)):
            sets.append((Ps[i][sl], R[sl]))
    for P, roads in sets:
        im = base.copy()
        red = np.kron(~P, np.ones((k, k), bool))
        gold = np.kron(roads, np.ones((k, k), bool))
        im[red] = im[red] * 0.45 + np.array([220, 30, 30]) * 0.55
        im[gold] = im[gold] * 0.35 + np.array([255, 205, 30]) * 0.65
        panels.append(im)
    gap = np.full((h, 8, 3), 255, np.float32)
    parts = []
    for i, pn in enumerate(panels):
        if i:
            parts.append(gap)
        parts.append(pn)
    out = np.concatenate(parts, axis=1).astype(np.uint8)
    rgba = np.concatenate([out, np.full(out.shape[:2] + (1,), 255, np.uint8)], axis=2)
    path = os.path.join(OUT, "check_%s.png" % label)
    pt.write_png(path, rgba.shape[1], rgba.shape[0], rgba.tobytes())
    say("  %s: %s (panels: old rule, current rule, %s; red blocked, gold road)"
        % (label, os.path.basename(path), ", ".join(c[0] for c in CANDIDATES)))


def main():
    ap = argparse.ArgumentParser(description="OpenMap NavKit walk grid with roads")
    ap.add_argument("--wow", default=pt.DEFAULT_WOW)
    ap.add_argument("--product")
    ap.add_argument("--map", type=int, choices=(0, 1))
    ap.add_argument("--check-only", action="store_true", help="only the sample tiles' check pictures")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    say("OpenMap NavKit gen_navgrid (Python %s)" % sys.version.split()[0])
    pt.out_lines = log_lines
    c = pt.open_client(a.wow, a.product)
    names = load_names()
    rules = road_rules()
    ruins = harmful_liquids(c.versao)
    for cid in ((a.map,) if a.map is not None else (0, 1)):
        samples = [(lbl, pt.tile_of(x, y)) for lbl, m, x, y in SAMPLES if m == cid]
        only = {t for _, t in samples} if a.check_only else None
        say()
        say("Map %d: reading %s..." % (cid, "sample tiles" if only else "every tile (a few minutes)"))
        H, Po, Pn, W, R, tiles, seen, Ps = continent(c, cid, names, rules, ruins, only)
        say("  walkable cells: old rule %d, current rule %d (+%d), %s; road cells %d"
            % (Po.sum(), Pn.sum(), Pn.sum() - Po.sum(),
               ", ".join("%s %d" % (c[0], Ps[i].sum()) for i, c in enumerate(CANDIDATES)), R.sum()))
        say("  road textures used (cells where each is the main road texture):")
        for fdid, n in sorted(seen.items(), key=lambda kv: -kv[1])[:40]:
            say("    %7d  %s" % (n, names.get(fdid, "fdid %d" % fdid)))
        for lbl, (lin, col) in samples:
            check_picture(c, cid, lin, col, tiles, Po, Pn, R, lbl, Ps)
        if not a.check_only:
            L = links(H, Pn, R)
            size = write_lua(os.path.join(OUT, "Terrain%d.lua" % cid), cid, c.versao, L, W, R, tiles)
            say("  wrote out\\Terrain%d.lua (%d KB of data)" % (cid, size // 1024))
    with open(os.path.join(OUT, "gen_navgrid_output.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(log_lines) + "\n")


if __name__ == "__main__":
    try:
        main()
    except BaseException as e:
        if isinstance(e, SystemExit) and e.code in (None, 0):
            raise
        import traceback
        say("STOPPED: %s" % (e.code if isinstance(e, SystemExit) else repr(e)))
        if not isinstance(e, SystemExit):
            say(traceback.format_exc())
        os.makedirs(OUT, exist_ok=True)
        with open(os.path.join(OUT, "gen_navgrid_output.txt"), "w", encoding="utf-8") as fh:
            fh.write("\n".join(log_lines) + "\n")
        sys.exit(1)
