"""OpenMap NavKit bridges and canals for the walking grid (Bridges.lua).

The addon's walking grid (Terrain0/1.lua, 16.7-yard cells) is the ground only. Where a bridge
crosses a chasm or a river the ground under it is a gorge or water, so routes went round or swam;
city canals (Stormwind) are not in the ground at all, so routes walked over them; and road
textures stop at a bridge's ends, so road-loving routes avoided bridges.

This tool finds, from the client's own models (building models, WMO, and props, M2, with a
collision mesh), every walkable deck over something you can't walk: deep liquid or a drop of
GAP yards or more. Where a deck joins walkable land at two places in different ground cells it
records a SPAN: a link from one ground cell to the other, with the walk along the deck in yards
and whether roads meet it at both ends (then the deck counts as road). A span is kept only when
the ground grid has no about-as-good way between those cells already. It also records CANAL
cells: ground cells mostly covered by building liquid (a city canal) with no dry floor above.

    py gen_bridges.py                      # both continents -> out\\Bridges.lua
    py gen_bridges.py --map 0 --only -2360 -2500   # one spot (world north, west): text + picture

Reads the shipped ground grid and floor data from the add-on's Data folder (for road bits and
the cells already counted as bridges). Uses gen_floors.py / probe_wmo.py (and through them
Lodestar's casc.py / gen_terrain.py, MIT) for reading files, placing models and finding floors.
"""
import argparse
import collections
import heapq
import math
import os
import re
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_floors as gf  # noqa: E402

pw, casc, gt, pt = gf.pw, gf.casc, gf.gt, gf.pt
TILE, TOPO = gt.TILE, gt.TOPO
CEL = TILE / 32                 # ground-grid cell (yards)
GW = 64 * 32                    # ground-grid cells per side
RES = gf.RES                    # floor grid (2 yards)
CLIMB = gf.CLIMB
GAP = 8.0                       # a deck at least this high over the next thing below it crosses a drop
DEEP = 1.5                      # liquid this deep is swum (as the add-on)
DRY = 0.5                       # a surface this far under a liquid surface or less is still dry
MAX_SPAN = 320.0                # longest deck walk looked at (yards)
MIN_SPAN = 8.0                  # shorter decks are left to the ground grid
GROUND_FIT = 3.0                # a deck lands where the land beside it is the ground the walking grid knows
                                # (not a city street over a hidden ground far below, not an underground hall)
GROUND_REACH = 400              # ... within this many 2-yard spots of walking on land
CANAL_SHARE = 0.5               # a ground cell this much covered by canal is a canal cell
ROAD = 0.4                      # road step cost (the add-on's "Normal"), for weighing a span
KEEP_X = 1.15                   # a span is kept when the ground way costs more than this x the deck
M2_MIN_SIZE = 12.0              # props: collision box at least this long (yards) ...
M2_MIN_WALK = 20.0              # ... and this much walkable collision surface (square yards)
# Batch 28 (mountain hops): a deck had to be "8+ yards over the next thing below", which tree crowns,
# cliff rocks, cave mounds and buildings also are, and a span cost only the deck walk however far
# apart its ends were. Now:
# 1. a span costs at least the straight way between its two ground cells;
# 2. a landing in a cell the ground grid can't stand on moves only to a cell beside it whose ground
#    is within SNAP_DZ yards of the landing's height (and a cell whose ground is nowhere near the
#    landing's height isn't a landing);
# 3. props (M2) are decks only when named like a bridge (BRIDGE_NAME) or over deep liquid; props with
#    no name in the file are weighed like buildings;
# 4. buildings, caves and landscape pieces (WMO) make a span only when somewhere on the deck's way
#    the ground right under it is LOW yards lower than both landings, or liquid.
BRIDGE_NAME = re.compile(r"bridge|plank|fallen|log|dock|pier|rope|walkway|span", re.I)
SNAP_DZ = 6.0
LOW = 3.0
SPAN_LOG = []
REJECT_LOG = []                 # (for checks) candidates dropped: (cell a, cell b, deck yards, why)
# Passages (batch 28): a walk inside a building model (a tunnel through a mountain, a cave with two
# ways in, a cliff walkway like Booty Bay's) between two spots where it meets the ground, which the
# ground grid can't see. Charged its real walk (at least the straight way), both ends at the height
# of the ground there, kept like a bridge only when the ground's own way costs clearly more. Props
# (trees, rocks) never make one. PASS_CLIMB: most height change per yard of walk between the ends.
PASS_MIN, MAX_PASS, PASS_CLIMB = 16.0, 600.0, 0.8
FRINGE, PASS_SHARE = 6, 0.5     # ground spots round a model a passage may use; share of its walk on the model
AREA_MAX = 240                  # seconds one area may take (a guard: one prop area once took hours)                   # (for checks) kept candidates: (cell a, cell b, deck yards, models)
DATA = os.path.normpath(os.path.join(HERE, "..", "..", "OnMyWayGPS", "Data"))
FLOORS_DATA = None              # --floors: the folder of the Floors<c>.lua to read (default DATA)
OUT = os.path.join(HERE, "out")
DIRS = [(-1, 0), (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1)]   # (the ground grid's bit order)
N8 = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1)]
WOUT = [1, 2, 4, 8, 1 | 4, 1 | 8, 2 | 4, 2 | 8]       # wall bits that stop leaving by N8[i] (as Floors.lua)
WIN = [2, 1, 8, 4, 2 | 8, 2 | 4, 1 | 8, 1 | 4]
log = []


def say(s=""):
    print(s, flush=True)
    log.append(s)


def gcell(n, w):
    return int((TOPO - n) // CEL), int((TOPO - w) // CEL)


# ---------------------------------------------------------------- the add-on's ground grid
def lua_strings(text):
    r"""Lua string literals written by gen_terrain.lua_bytes ("...", \ddd escapes) -> bytes."""
    out = bytearray()
    i, n = 0, len(text)
    while i < n:
        ch = text[i]
        if ch == "\\":
            out.append(int(text[i + 1:i + 4]))
            i += 4
        else:
            out.append(ord(ch))
            i += 1
    return bytes(out)


class Grid:
    """Links, deep water and road bits of the shipped ground grid, and the cells the floor data
    already counts as bridges (water crossed on a floor)."""
    def __init__(self, cid):
        self.tiles = {}
        src = open(os.path.join(DATA, "Terrain%d.lua" % cid), encoding="latin-1").read()
        for m in re.finditer(r'\[(\d+)\] = "((?:[^"\\]|\\\d{3})*)"', src):
            rle = lua_strings(m.group(2))
            b = bytearray()
            for i in range(0, len(rle) - 1, 2):
                b += bytes([rle[i + 1]]) * rle[i]
            self.tiles[int(m.group(1))] = bytes(b)
        self.bridged = set()
        fl = open(os.path.join(FLOORS_DATA or DATA, "Floors%d.lua" % cid), encoding="latin-1").read()
        m = re.search(r'ns\.floorCells\[%d\] = "((?:[^"\\]|\\\d{3})*)"' % cid, fl)
        if m:
            s = lua_strings(m.group(1))
            for i in range(0, len(s) - 3, 4):
                self.bridged.add(struct.unpack_from("<I", s, i)[0])
        self.canal = set()

    def info(self, r, c):
        """(links byte, deep water, road) of ground cell (r, c)."""
        if not (0 <= r < GW and 0 <= c < GW):
            return 0, False, False
        d = self.tiles.get((r // 32) * 64 + c // 32)
        if not d:
            return 0, False, False
        i = (r % 32) * 32 + c % 32
        wet = d[1024 + i // 8] >> (i % 8) & 1 == 1
        road = len(d) >= 1280 and d[1152 + i // 8] >> (i % 8) & 1 == 1
        k = r * GW + c
        if wet and k in self.bridged:
            wet = False
        if k in self.canal:
            wet = True
        return d[i], wet, road

    def near_road(self, r, c, rad=2):
        return any(self.info(r + dr, c + dc)[2] for dr in range(-rad, rad + 1) for dc in range(-rad, rad + 1))

    def passable(self, r, c):
        return self.info(r, c)[0] != 0

    def line(self, a, b):
        """Cost (cells) of the straight cell-by-cell line from a to b when every step links and none
        is water, else None."""
        (r, c), (br, bc) = a, b
        n = max(abs(br - r), abs(bc - c))
        total = 0.0
        for i in range(1, n + 1):
            nr = a[0] + round((br - a[0]) * i / n)
            nc = a[1] + round((bc - a[1]) * i / n)
            dr, dc = nr - r, nc - c
            conn, _, road = self.info(r, c)
            d = DIRS.index((dr, dc))
            if not conn >> d & 1:
                return None
            _, wet, road2 = self.info(nr, nc)
            if wet:
                return None
            total += (ROAD if road and road2 else ((1 + ROAD) / 2 if road or road2 else 1.0)) * (1.4142 if d % 2 else 1.0)
            r, c = nr, nc
        return total

    def cost(self, a, b, cap, max_exp=30000):
        """Cheapest ground walk (in cells, as the add-on weighs it) from cell a to cell b, or None
        when it costs more than `cap` (or the search gives up)."""
        (ar, ac), (br, bc) = a, b
        if a == b:
            return 0.0
        def h(r, c):
            dr, dc = abs(r - br), abs(c - bc)
            return (max(dr, dc) + 0.4142 * min(dr, dc)) * ROAD
        g = {a: 0.0}
        q = [(h(ar, ac), 0.0, a)]
        done = set()
        n = 0
        while q:
            f, gc, k = heapq.heappop(q)
            if f > cap:
                return None
            if k == b:
                return gc
            if k in done:
                continue
            done.add(k)
            n += 1
            if n > max_exp:
                return None
            r, c = k
            conn, _, road = self.info(r, c)
            for d in range(8):
                if not conn >> d & 1:
                    continue
                nr, nc = r + DIRS[d][0], c + DIRS[d][1]
                nk = (nr, nc)
                if nk in done:
                    continue
                _, wet, road2 = self.info(nr, nc)
                cst = 25.0 if wet else (ROAD if road and road2 else ((1 + ROAD) / 2 if road or road2 else 1.0))
                ng = gc + cst * (1.4142 if d % 2 else 1.0)
                if ng < g.get(nk, 1e18):
                    g[nk] = ng
                    heapq.heappush(q, (ng + h(nr, nc), ng, nk))
        return None


# ---------------------------------------------------------------- props (M2) with a collision mesh
M2INFO = {}
M2NAME = {}                     # prop file id -> the name inside the file ("" when it has none)


def m2_read(c, fdid):
    """Collision mesh of a prop in its own space: (verts N x 3, tris M x 3, box) or None."""
    if fdid in M2INFO:
        return M2INFO[fdid]
    r = None
    try:
        b = c.le(fdid)
    except Exception:
        b = None
    if b and b[:4] == b"MD21":
        b = b[8:8 + struct.unpack_from("<I", b, 4)[0]]
    if b and b[:4] == b"MD20" and len(b) > 0xF0:
        try:
            nn, on = struct.unpack_from("<II", b, 8)
            M2NAME[fdid] = b[on:on + nn].split(b"\0")[0].decode("latin-1") if 0 < nn < 200 and on + nn <= len(b) else ""
        except Exception:
            M2NAME[fdid] = ""
        nI, oI, nV, oV = struct.unpack_from("<IIII", b, 0xD8)
        if nI >= 3 and nV >= 3 and oI + nI * 2 <= len(b) and oV + nV * 12 <= len(b):
            I = np.frombuffer(b, np.uint16, nI - nI % 3, oI).reshape(-1, 3).astype(np.int64)
            V = np.frombuffer(b, np.float32, nV * 3, oV).reshape(-1, 3).astype(np.float64)
            if I.max() < len(V):
                p = V[I]
                nr = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
                ln = np.linalg.norm(nr, axis=1)
                nz = np.abs(nr[:, 2]) / np.where(ln > 0, ln, 1)
                walk = float((ln / 2 * (nz >= gf.WALK_NZ)).sum())
                size = float(max(np.ptp(V[:, 0]), np.ptp(V[:, 1])))
                r = (V, I, np.array([V.min(axis=0), V.max(axis=0)]), size, walk)
    M2INFO[fdid] = r
    return r


def m2_placements(c, tiles):
    """Props big enough to walk on (collision box >= M2_MIN_SIZE yards, walkable surface >=
    M2_MIN_WALK square yards), as placement dicts gen_floors' area code can use."""
    out = {}
    for t, ids in tiles.items():
        obj = c.le(ids[1]) if ids[1] else None
        if not obj:
            continue
        ch = {nm: (o, n) for nm, o, n in pw.chunks(obj)}
        if "MDDF" not in ch:
            continue
        o, n = ch["MDDF"]
        for i in range(n // 36):
            fd, uid, px, py, pz, rx, ry, rz, sc, fl = struct.unpack_from("<II3f3fHH", obj, o + i * 36)
            if not fl & 0x40 or uid in out:
                continue
            m = m2_read(c, fd)
            scale = sc / 1024.0 if sc else 1.0
            if not m or m[3] * scale < M2_MIN_SIZE or m[4] * scale * scale < M2_MIN_WALK:
                continue
            e = {"fdid": fd, "m2": True, "uid": uid, "nameset": 0, "pos": np.array([px, py, pz]),
                 "rot": np.array([rx, ry, rz]), "scale": scale, "flags": fl}
            corners = pw.box_corners(m[2])
            P = pw.place(corners, gf.CAND, e["rot"], e["pos"], scale)
            e["ext"] = np.array([P.min(axis=0), P.max(axis=0)])
            out[uid] = e
    return list(out.values())


_read_wmo = pw.read_wmo


def read_any(c, fdid, cache):
    """gen_floors reads models through probe_wmo.read_wmo: props answer in the same shape."""
    if fdid in M2INFO:
        m = M2INFO[fdid]
        if not m:
            return None
        V, I = m[0], m[1]
        return (V, I, np.zeros(len(I), bool), m[2], 1, np.zeros_like(V), np.zeros(len(I), np.int64), fdid)   # (fdid: which prop)
    return _read_wmo(c, fdid, cache)


pw.read_wmo = read_any


class Ground2(gf.Ground):
    """gen_floors' ground reader, plus the ground's own water (lakes, rivers) per spot."""
    def __init__(self, c, tiles):
        super().__init__(c, tiles)
        self.wcache = {}

    def water(self, n, w):
        out = np.full(n.shape, np.nan)
        lin = ((TOPO - n) // TILE).astype(int)
        col = ((TOPO - w) // TILE).astype(int)
        for t in set(zip(lin.ravel().tolist(), col.ravel().tolist())):
            if t not in self.wcache:
                ids = self.tiles.get(t)
                adt = self.c.le(ids[0]) if ids else None
                self.wcache[t] = gt.quadrante(adt, set())[2] if adt else None
                if len(self.wcache) > 64:
                    self.wcache.pop(next(iter(self.wcache)))
            agua = self.wcache[t]
            if agua is None:
                continue
            m = (lin == t[0]) & (col == t[1])
            ir = np.clip(((TOPO - n[m] - t[0] * TILE) / (TILE / 128)).astype(int), 0, 127)
            ic = np.clip(((TOPO - w[m] - t[1] * TILE) / (TILE / 128)).astype(int), 0, 127)
            out[m] = agua[ir, ic]
        return out


# ---------------------------------------------------------------- decks, contacts, spans
def analyse(c, group, cache, ground, grid, canal_count, label=None):
    """Spans of one area: [(ground cell a, ground cell b, deck yards, where)]; adds its canal
    2-yard cells to canal_count[ground cell]."""
    n1, w1, H, W, floors, g, used, tall, gkeys, fkey, walls, water = gf.area_floors(c, group, cache, ground)[:12]
    if not floors:
        return [], None
    props = bool(group and group[0].get("m2"))

    def cat(k, z):
        """'named' (a prop named like a bridge), 'prop' (another prop), 'check' (a building, cave or
        landscape piece, or a prop with no name: weighed by the ground under it), None = the ground."""
        ki = fkey.get((k, z), -1)
        if ki < 0:
            return None
        if not props:
            return "check"
        nm = M2NAME.get(gkeys[ki][0], "")
        if not nm:
            return "check"
        return "named" if BRIDGE_NAME.search(nm) else "prop"
    under_wet = {}                  # deck node -> liquid right under it
    rr, cc = np.divmod(np.arange(H * W), W)
    gn, gw_ = n1 - (rr + 0.5) * RES, w1 - (cc + 0.5) * RES
    tw = ground.water(gn, gw_)
    # nodes: (cell, z) for every walkable surface; kind 1 = land, 2 = deck, 0 = under liquid
    kind = {}
    for k, S in floors.items():
        lw = water.get(k)
        lt = tw[k]
        L = max(x for x in (lw, None if np.isnan(lt) else float(lt)) if x is not None) if (lw is not None or not np.isnan(lt)) else None
        gz = g[k]
        under = sorted(set(S) | ({float(gz)} if not np.isnan(gz) else set()))
        top = S[-1]
        if lw is not None and lw - top >= DEEP and np.isnan(lt):
            r_, c_ = divmod(k, W)
            gc_ = gcell(n1 - (r_ + 0.5) * RES, w1 - (c_ + 0.5) * RES)
            canal_count[gc_] = canal_count.get(gc_, 0) + 1
        for z in S:
            if L is not None and z < L - DRY:
                kind[(k, z)] = 0
                continue
            below = [s for s in under if s < z - 0.1]
            support = below[-1] if below else z          # (nothing below at all: a floor where the ground has a hole)
            gap = z - support >= GAP
            liq = False
            if L is not None and L <= z + DRY:
                bed = [s for s in under if s <= L + 0.3]
                bottom = bed[-1] if bed else -1e9
                liq = L - bottom >= DEEP and (not below or below[-1] <= L + 0.3)
            ct = cat(k, z)
            deck = liq or (gap and ct != "prop")         # (a tree crown or a rock top over dry ground isn't a deck)
            if deck and liq:
                under_wet[(k, z)] = True
            kind[(k, z)] = 2 if deck else 1
    deck = [nd for nd, v in kind.items() if v == 2]
    if not deck and props:
        return [], None
    masks = {}
    gh = {}

    def cell_near(q, z):
        """Is the ground of ground cell q within SNAP_DZ of height z somewhere (9 spots)?"""
        if q not in gh:
            fr = np.array([0.17, 0.5, 0.83])
            nn = (TOPO - (q[0] + fr) * CEL)[:, None] * np.ones(3)[None, :]
            ww = np.ones(3)[:, None] * (TOPO - (q[1] + fr) * CEL)[None, :]
            gh[q] = ground.heights(nn.ravel(), ww.ravel())
        h = gh[q]
        return bool(np.any(np.abs(h[~np.isnan(h)] - z) <= SNAP_DZ))

    def mask(k, z):
        key = (k, z)
        if key not in masks:
            masks[key] = gf.wall_mask(H, W, walls, k, z)
        return masks[key]

    def nbrs(k, z):
        r, cl = divmod(k, W)
        m = mask(k, z)
        for i, (dr, dc) in enumerate(N8):
            nr, nc = r + dr, cl + dc
            if not (0 <= nr < H and 0 <= nc < W) or m & WOUT[i]:
                continue
            nk = nr * W + nc
            lim = CLIMB * (1.4142 if i >= 4 else 1.0)
            for z2 in floors.get(nk, ()):
                if abs(z2 - z) <= lim and not mask(nk, z2) & WIN[i]:
                    yield (nk, z2), (2.828 if i >= 4 else 2.0)
    # land next to a deck is a bank, an abutment or a quay (where the deck lands) when it leads down
    # to the ground the walking grid knows within a short walk; other land (a pier top, a stretch of
    # the deck with something just under it, a city street over a hidden ground far below, an
    # underground hall: Undercity's walkways would join the ruins above them) is part of the bridge
    fit = {}

    def grounded(nd):
        if nd in fit:
            return fit[nd]
        got, todo, res = {nd}, collections.deque([nd]), False
        while todo and len(got) < GROUND_REACH:
            x = todo.popleft()
            gz = g[x[0]]
            if not np.isnan(gz) and abs(x[1] - gz) <= GROUND_FIT:
                res = True
                break
            for nb, _ in nbrs(*x):
                if kind.get(nb) == 1 and nb not in got:
                    got.add(nb)
                    todo.append(nb)
        fit[nd] = res
        if not res and not todo:            # (the whole patch was walked: none of it is grounded)
            for x in got:
                fit[x] = False
        return res

    seen = set()
    spans = []
    t_area = time.time()
    for start in deck:
        if time.time() - t_area > AREA_MAX:
            say("    area with %s: stopped after %d s (decks left unweighed)" % (group[0]["fdid"], AREA_MAX))
            break
        if start in seen:
            continue
        comp, todo = [], [start]
        seen.add(start)
        contacts = {}                   # ground cell -> [bridge nodes next to land there]
        landz = {}                      # ground cell -> [heights of the land beside the deck there]
        while todo:
            nd = todo.pop()
            comp.append(nd)
            for nb, _ in nbrs(*nd):
                if nb in seen:
                    continue
                v = kind.get(nb)
                if v == 2 or (v == 1 and not grounded(nb)):
                    seen.add(nb)
                    todo.append(nb)
                elif v == 1:
                    r_, c_ = divmod(nb[0], W)
                    gc_ = gcell(n1 - (r_ + 0.5) * RES, w1 - (c_ + 0.5) * RES)
                    contacts.setdefault(gc_, []).append(nd)
                    landz.setdefault(gc_, []).append(nb[1])
        compset = set(comp)
        if len(contacts) < 2:
            continue
        # a contact cell the ground grid can't stand on, or whose ground is nowhere near the landing's
        # height: the nearest one beside it that it can, at about the landing's height
        zones, zheight = {}, {}
        for gc_, nds in contacts.items():
            zl_ = sorted(landz[gc_])
            zmid = zl_[len(zl_) // 2]
            best = None
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    q = (gc_[0] + dr, gc_[1] + dc)
                    if (dr or dc) and best is not None and best[0] == 0:
                        break
                    if grid.passable(*q) and cell_near(q, zmid) and (best is None or abs(dr) + abs(dc) < best[0]):
                        best = (abs(dr) + abs(dc), q)
            if not best:
                continue
            z_ = best[1]
            zones.setdefault(z_, []).extend(nds)
            zheight.setdefault(z_, []).extend(zl_)
        if len(zones) < 2:
            continue
        # one walk over the deck from every landing at once: each spot belongs to its nearest landing;
        # where two landings' parts meet, the way between them (a landing's neighbours only: further
        # ones chain through them, since every landing is a ground cell the grid walks on from)
        zl = list(zones)
        zh = []
        for zc in zl:
            v = sorted(zheight[zc])
            zh.append(v[len(v) // 2])
        lab, dist, par = {}, {}, {}
        q = []
        for zi, zc in enumerate(zl):
            for nd in zones[zc]:
                if 2.0 < dist.get(nd, 1e18):
                    dist[nd], lab[nd] = 2.0, zi
                    q.append((2.0, nd, zi))
        heapq.heapify(q)
        while q:
            d, nd, zi = heapq.heappop(q)
            if d > dist.get(nd, 1e18) or lab.get(nd) != zi or d > MAX_SPAN / 2:
                continue
            for nb, st in nbrs(*nd):
                if nb in compset and d + st < dist.get(nb, 1e18):
                    dist[nb], lab[nb], par[nb] = d + st, zi, nd
                    heapq.heappush(q, (d + st, nb, zi))
        pair = {}
        for nd, zi in lab.items():
            for nb, st in nbrs(*nd):
                zj = lab.get(nb)
                if zj is not None and zj != zi:
                    key = (zi, zj) if zi < zj else (zj, zi)
                    d = dist[nd] + st + dist[nb] + 2.0
                    if d < pair.get(key, (1e18,))[0]:
                        pair[key] = (d, nd, nb)

        def way(nd):
            out = []
            while nd is not None:
                out.append(nd)
                nd = par.get(nd)
            return out
        for (zi, zj), (d, na, nb_) in pair.items():
            if not MIN_SPAN <= d <= MAX_SPAN:
                continue
            # what the deck crosses: a bridge-named prop, liquid, or ground clearly lower than both
            # landings somewhere on the way (else it's a mound, a crown, a cliff step or a building top)
            low = min(zh[zi], zh[zj]) - LOW
            ok = False
            for x in way(na) + way(nb_):
                ct = cat(*x)
                gz = g[x[0]]
                if ct == "named" or under_wet.get(x) or (kind.get(x) == 2 and not np.isnan(gz) and gz < low):
                    ok = True
                    break
            if os.environ.get("BRIDGE_DEBUG"):
                wy = way(na) + way(nb_)
                gzs = [float(g[x[0]]) for x in wy if kind.get(x) == 2 and not np.isnan(g[x[0]])]
                cts = sorted({str(cat(*x)) for x in wy})
                say("    pair %s %s deck %.0f ends %.1f/%.1f, ground under deck min %s, cats %s, wet %s -> %s" % (
                    zl[zi], zl[zj], d, zh[zi], zh[zj], "%.1f" % min(gzs) if gzs else "-", cts,
                    any(under_wet.get(x) for x in wy), "kept" if ok else "dropped"))
            if not ok:
                REJECT_LOG.append((zl[zi], zl[zj], d, "deck over ground that isn't lower than both ends"))
                continue
            (ar_, ac_), (br_, bc_) = zl[zi], zl[zj]
            dd = max(d, CEL * math.hypot(ar_ - br_, ac_ - bc_))      # (at least the straight way)
            spans.append((zl[zi], zl[zj], dd, "bridge"))
            SPAN_LOG.append((zl[zi], zl[zj], dd, [("M2 " + M2NAME.get(e["fdid"], "")) if e.get("m2") else e["fdid"] for e in group[:3]]))
    if not props and time.time() - t_area < AREA_MAX:
        spans.extend(passages(nbrs, kind, cat, fkey, n1, w1, W, grid, cell_near, group, t_area))
    return spans, (n1, w1, H, W, floors, kind, used)


def passages(nbrs, kind, cat, fkey, n1, w1, W, grid, cell_near, group, t_area):
    """Passage candidates of one building area: [(cell a, cell b, walk yards, "passage")].
    The walk may step on the ground right round the model (FRINGE spots: a tunnel's mouth, the ground
    between a cave's parts), but at least PASS_SHARE of it is on the model; its ends are ground spots
    in two ground cells, each at the height of the ground grid's cell there."""
    pas = {nd for nd, v in kind.items() if v in (1, 2) and cat(*nd) == "check"}
    if not pas:
        return []
    fringe, todo = {}, list(pas)
    for x in todo:
        fringe[x] = 0
    i = 0
    while i < len(todo):
        x = todo[i]
        i += 1
        dx = fringe[x]
        if dx >= FRINGE:
            continue
        for nb, _ in nbrs(*x):
            if nb not in fringe and fkey.get(nb, -1) < 0 and kind.get(nb) == 1:
                fringe[nb] = dx + 1
                todo.append(nb)
    allowed = set(fringe)
    out = []
    done = set()
    for st0 in list(pas):
        if st0 in done:
            continue
        if time.time() - t_area > AREA_MAX:
            say("    area with %s: passages stopped after %d s" % (group[0]["fdid"], AREA_MAX))
            break
        comp, todo = {st0}, [st0]
        done.add(st0)
        while todo:
            x = todo.pop()
            for nb, _ in nbrs(*x):
                if nb in allowed and nb not in done:
                    done.add(nb)
                    comp.add(nb)
                    todo.append(nb)
        contacts, landz = {}, {}
        for x in comp:
            if x not in pas:                                      # a ground spot round the model
                r_, c_ = divmod(x[0], W)
                gc_ = gcell(n1 - (r_ + 0.5) * RES, w1 - (c_ + 0.5) * RES)
                contacts.setdefault(gc_, []).append(x)
                landz.setdefault(gc_, []).append(x[1])
        dbg = os.environ.get("BRIDGE_DEBUG") and len(comp) >= 50
        if dbg:
            say("    passage comp %d spots (%d on the model), %d ground cells" % (len(comp), len(comp & pas), len(contacts)))
            if os.environ.get("BRIDGE_DEBUG_PIC"):
                DEBUG_COMPS.append((n1, w1, W, comp & pas, comp - pas))
        if len(contacts) < 2:
            continue
        zones, zheight = {}, {}
        for gc_, nds in contacts.items():
            if not grid.passable(*gc_):
                continue
            zl_ = sorted(landz[gc_])
            zmid = zl_[len(zl_) // 2]
            if not cell_near(gc_, zmid):
                continue
            zones[gc_] = nds
            zheight[gc_] = zl_
        if len(zones) < 2:
            continue
        zl = list(zones)
        zh = []
        for zc in zl:
            v = zheight[zc]
            zh.append(v[len(v) // 2])
        lab, dist, par = {}, {}, {}
        q = []
        for zi, zc in enumerate(zl):
            for nd in zones[zc]:
                dist[nd], lab[nd] = 0.0, zi
                q.append((0.0, nd, zi))
        heapq.heapify(q)
        while q:
            d, nd, zi = heapq.heappop(q)
            if d > dist.get(nd, 1e18) or lab.get(nd) != zi or d > MAX_PASS / 2:
                continue
            for nb, st in nbrs(*nd):
                if nb in comp and d + st < dist.get(nb, 1e18):
                    dist[nb], lab[nb], par[nb] = d + st, zi, nd
                    heapq.heappush(q, (d + st, nb, zi))
        pair = {}
        for nd, zi in lab.items():
            for nb, st in nbrs(*nd):
                zj = lab.get(nb)
                if zj is not None and zj != zi:
                    key = (zi, zj) if zi < zj else (zj, zi)
                    d = dist[nd] + st + dist[nb]
                    if d < pair.get(key, (1e18,))[0]:
                        pair[key] = (d, nd, nb)

        def way(nd):
            w_ = []
            while nd is not None:
                w_.append(nd)
                nd = par.get(nd)
            return w_
        for (zi, zj), (d, na, nb_) in pair.items():
            if not PASS_MIN <= d <= MAX_PASS:
                continue
            wy = way(na) + way(nb_)
            if sum(1 for x in wy if x in pas) < PASS_SHARE * len(wy):
                continue                                          # (mostly the ground's own walk)
            (ar_, ac_), (br_, bc_) = zl[zi], zl[zj]
            straight = CEL * math.hypot(ar_ - br_, ac_ - bc_)
            dd = max(d, straight)
            if abs(zh[zi] - zh[zj]) > PASS_CLIMB * dd:
                REJECT_LOG.append((zl[zi], zl[zj], d, "passage too steep"))
                continue
            out.append((zl[zi], zl[zj], dd, "passage"))
            PASS_LOG.append((zl[zi], zl[zj], d, straight, zh[zi], zh[zj], group[0]["fdid"]))
    return out


DEBUG_COMPS = []
PASS_LOG = []                   # (for checks) passage candidates: cells, walk, straight, end heights, model


def keep_spans(grid, cand):
    """The spans the ground grid needs: its own way between the two cells costs clearly more.
    Of spans whose two ends are both beside (within a cell of) a kept one's, only the shortest stays."""
    best, kinds = {}, {}
    for a, b, d, kd in cand:
        key = (a, b) if a <= b else (b, a)
        if key not in best or d < best[key]:
            best[key] = d
            kinds[key] = kd
    out = []

    def near(p, q):
        return abs(p[0] - q[0]) <= 1 and abs(p[1] - q[1]) <= 1
    for (a, b), d in sorted(best.items(), key=lambda kv: kv[1]):
        if any((near(a, x[0]) and near(b, x[1])) or (near(a, x[1]) and near(b, x[0])) for x in out):
            REJECT_LOG.append((a, b, d, "a kept one beside it is as good"))
            continue
        road = grid.near_road(*a) and grid.near_road(*b)
        deck = d / CEL * (ROAD if road else 1.0)
        line = grid.line(a, b)                  # (quick: a dry straight way on the grid already)
        if line is not None and line <= deck * KEEP_X + 0.5:
            REJECT_LOG.append((a, b, d, "the ground has a way about as good"))
            continue
        gcost = grid.cost(a, b, deck * KEEP_X + 0.5, 6000)
        if gcost is not None:
            REJECT_LOG.append((a, b, d, "the ground has a way about as good"))
            continue
        out.append((a, b, d, road, kinds[(a, b)]))
    return out


def write_lua(path, version, per):
    lines = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_bridges.py from client %s (local CASC)." % version,
             "-- Bridges and canals for the walking grid (Terrain0/1.lua). Per continent:",
             "-- ns.bridgeSpans[c]: links from a ground cell to another along a bridge deck (chasms, rivers,",
             "--   canals): 11 bytes each, LE: cell a (row*2048+col, 4 bytes), cell b (4), deck walk in",
             "--   tenths of a yard (2), flags (1: bit 1 = roads meet it at both ends, it counts as road;",
             "--   bit 2 = a passage: a walk inside a building model, a tunnel or a cave, not a bridge).",
             "-- ns.canalCells[c]: ground cells (4 bytes each) mostly covered by a city's canal water.",
             "local ADDON, ns = ...", "if not ns then return end",
             "ns.bridgeSpans = ns.bridgeSpans or {}", "ns.canalCells = ns.canalCells or {}"]
    for cid, (spans, canals) in sorted(per.items()):
        b = b"".join(struct.pack("<IIHB", a[0] * GW + a[1], bb[0] * GW + bb[1], min(65535, int(round(d * 10))),
                                 (1 if road else 0) | (2 if kd == "passage" else 0))
                     for a, bb, d, road, kd in spans)
        lines.append("ns.bridgeSpans[%d] = %s" % (cid, gt.lua_bytes(b)))
        lines.append("ns.canalCells[%d] = %s" % (cid, gt.lua_bytes(b"".join(struct.pack("<I", r * GW + c) for r, c in sorted(canals)))))
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")


def picture(path, info, spans):
    n1, w1, H, W, floors, kind, used = info
    img = np.zeros((H * W, 3), np.uint8)
    for k, S in floors.items():
        img[k] = (80, 80, 80)
    for (k, z), v in kind.items():
        if v == 0 and not img[k].any() or v == 0:
            img[k] = np.maximum(img[k], (20, 60, 200))
    for (k, z), v in kind.items():
        if v == 2:
            img[k] = (240, 200, 0)
    im = img.reshape(H, W, 3).copy()
    for a, b, d, road, *_ in spans:
        for cell in (a, b):
            n = TOPO - (cell[0] + 0.5) * CEL
            w = TOPO - (cell[1] + 0.5) * CEL
            r, c_ = int((n1 - n) / RES), int((w1 - w) / RES)
            im[max(0, r - 2):r + 3, max(0, c_ - 2):c_ + 3] = (255, 40, 40) if not road else (255, 0, 255)
    im = np.repeat(np.repeat(im, 2, 0), 2, 1)
    h2, w2 = im.shape[:2]
    rgba = np.concatenate([im, np.full((h2, w2, 1), 255, np.uint8)], axis=2)
    pt.write_png(path, w2, h2, rgba.tobytes())


def continent(c, cid, only=None):
    wdt = c.le(pt.WDT[cid])
    maid = dict(casc.pedacos_wow(wdt))["MAID"]
    tiles = {}
    for i in range(4096):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            tiles[(i // 64, i % 64)] = v
    t0 = time.time()
    grid = Grid(cid)
    say("Map %d: ground grid %d tiles, %d cells already bridges (%.0f s)" % (cid, len(grid.tiles), len(grid.bridged), time.time() - t0))
    wmos = [e for e in gf.placements(c, tiles) if e["fdid"]]
    props = m2_placements(c, tiles)
    if only:
        n, w = only

        def near(e):
            b = gf.world_box(e)
            return b[0] - 60 <= n <= b[1] + 60 and b[2] - 60 <= w <= b[3] + 60
        wmos = [e for e in wmos if near(e)]
        props = [e for e in props if near(e)]
    groups = gf.clusters(wmos) + gf.clusters(props)
    say("  %d building models, %d props to walk on, %d areas (%.0f s)" % (len(wmos), len(props), len(groups), time.time() - t0))
    ground = Ground2(c, tiles)
    cache = {}
    cand, canal_count, infos = [], {}, []
    for gi, group in enumerate(groups):
        ta = time.time()
        try:
            sp, info = analyse(c, group, cache, ground, grid, canal_count)
        except Exception as ex:
            say("  area %d failed: %r" % (gi, ex))
            continue
        if len(cache) > 300:
            cache.clear()
        cand.extend(sp)
        if time.time() - ta > 20:
            say("    slow area %d (%d models, first %s): %.0f s, %d candidate links" % (gi, len(group), group[0]["fdid"], time.time() - ta, len(sp)))
        if only and info:
            infos.append((info, sp))
        if (gi + 1) % 500 == 0:
            print("  %d/%d areas, %d candidate spans, %.0f s" % (gi + 1, len(groups), len(cand), time.time() - t0), flush=True)
    share = (CEL / RES) ** 2
    canals = {k for k, v in canal_count.items() if v >= share * CANAL_SHARE and not grid.info(*k)[1]}
    grid.canal = {r * GW + c_ for r, c_ in canals}
    say("  %d candidate links from %d areas (%.0f s); weighing them against the ground grid" % (len(cand), len(groups), time.time() - t0))
    spans = keep_spans(grid, cand)
    import json
    with open(os.path.join(OUT, "spans_%d%s.jsonl" % (cid, "_only" if only else "")), "w") as fh:
        info = {}
        for a_, b_, d_, m_ in SPAN_LOG:
            info[(a_, b_) if a_ <= b_ else (b_, a_)] = m_
        for a_, b_, d_, road, kd in spans:
            fh.write(json.dumps({"a": [TOPO - (a_[0] + .5) * CEL, TOPO - (a_[1] + .5) * CEL], "b": [TOPO - (b_[0] + .5) * CEL, TOPO - (b_[1] + .5) * CEL],
                                 "cells": [list(a_), list(b_)], "d": round(d_, 1), "road": road, "kind": kd,
                                 "models": [str(x) for x in info.get((a_, b_) if a_ <= b_ else (b_, a_), [])]}) + "\n")
    with open(os.path.join(OUT, "rejects_%d%s.jsonl" % (cid, "_only" if only else "")), "w") as fh:
        for a_, b_, d_, why in REJECT_LOG:
            fh.write(json.dumps({"cells": [list(a_), list(b_)], "d": round(d_, 1), "why": why}) + "\n")
    with open(os.path.join(OUT, "passages_%d%s.jsonl" % (cid, "_only" if only else "")), "w") as fh:
        for a_, b_, d_, st_, za, zb, fd in PASS_LOG:
            fh.write(json.dumps({"cells": [list(a_), list(b_)], "walk": round(d_, 1), "straight": round(st_, 1),
                                 "za": round(za, 1), "zb": round(zb, 1), "model": fd}) + "\n")
    SPAN_LOG.clear()
    REJECT_LOG.clear()
    PASS_LOG.clear()
    say("  %d decks' and passages' candidate links, %d kept as spans (%d count as road, %d passages), %d canal cells (%.0f s)"
        % (len(cand), len(spans), sum(1 for s in spans if s[3]), sum(1 for s in spans if s[4] == "passage"), len(canals), time.time() - t0))
    for a, b, d, road, kd in spans[:400] if only else []:
        say("    %s %.0f,%.0f -> %.0f,%.0f  %.0f yd%s" % ("span" if kd == "bridge" else kd, TOPO - (a[0] + .5) * CEL, TOPO - (a[1] + .5) * CEL,
                                                       TOPO - (b[0] + .5) * CEL, TOPO - (b[1] + .5) * CEL, d, ", road" if road else ""))
    if only:
        for i, (info, sp) in enumerate(infos):
            keep = [s for s in spans if any((s[0], s[1]) in ((x[0], x[1]), (x[1], x[0])) for x in sp)]
            p = os.path.join(OUT, "bridges_%d_only_%d.png" % (cid, i))
            picture(p, info, keep)
            say("  picture %s (%d x %d yd): grey floors, blue under liquid, yellow decks, red/magenta span ends"
                % (os.path.basename(p), info[3] * RES, info[2] * RES))
    return spans, canals


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--wow", default=pt.DEFAULT_WOW)
    ap.add_argument("--product")
    ap.add_argument("--map", type=int, choices=(0, 1))
    ap.add_argument("--only", type=float, nargs=2, metavar=("NORTH", "WEST"))
    ap.add_argument("--out", help="folder for the output (default out)")
    ap.add_argument("--floors", help="folder with the Floors<c>.lua to read (default the add-on's Data)")
    a = ap.parse_args()
    global OUT, FLOORS_DATA
    if a.out:
        OUT = os.path.abspath(a.out)
    if a.floors:
        FLOORS_DATA = os.path.abspath(a.floors)
    os.makedirs(OUT, exist_ok=True)
    pt.out_lines = log
    say("OpenMap NavKit gen_bridges (Python %s)" % sys.version.split()[0])
    c = pt.open_client(a.wow, a.product)
    per = {}
    for cid in ((a.map,) if a.map is not None else (0, 1)):
        per[cid] = continent(c, cid, a.only)
    if not a.only:
        write_lua(os.path.join(OUT, "Bridges.lua"), c.versao, per)
        say("wrote out\\Bridges.lua (%d KB)" % (os.path.getsize(os.path.join(OUT, "Bridges.lua")) // 1024))
    with open(os.path.join(OUT, "gen_bridges_output%s.txt" % ("_only" if a.only else "")), "w", encoding="utf-8") as fh:
        fh.write("\n".join(log) + "\n")


if __name__ == "__main__":
    main()
