"""OpenMap NavKit floors: buildings, cities, caves and bridges, for routing (Floors0.lua / Floors1.lua).

For every building model (WMO) on a continent, plus the ground around it, finds where a character
can stand (flat enough, room above), floor by floor, on a 2-yard grid. Buildings close together
are one "area". An area is kept when it adds something the ground grid doesn't have: a second
floor, a bridge, an underground level, or floors where the ground has a hole. Areas the ground
grid already describes (a shed on flat ground) are left out.

    py gen_floors.py               # both continents -> out\\Floors0.lua, out\\Floors1.lua (+ pictures)
    py gen_floors.py --map 0       # one continent
    py gen_floors.py --only 1585 240 --map 0   # just the area at a world position (quick check)

Only floors the ground grid can't describe are kept: off the ground (more than GROUND_TOL from
it) and reachable on foot from the ground (neighbour steps within CLIMB), or in big groups
(places reached by lifts or portals). Roofs and wall tops fall out. Stored per area over the tight
box round those floors, run-length coded (see write_lua). Where an area joins the ground grid is
worked out by the addon (a kept floor next to a plain cell, within CLIMB of its ground). Lifts are
not in the models (they move); they are added separately (links).

Pictures: out\\floors_<n>_<name>.png for the largest areas (kept floors coloured by top height,
plain ground grey, cells with stacked floors outlined).
Uses Lodestar's casc.py / gen_terrain.py (MIT) for reading files and ground.
"""
import argparse
import csv
import math
import os
import struct
import sys
import time
import urllib.request

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import building_floors as bf  # noqa: E402  (ground floor, upstairs, basement)
import probe_wmo as pw  # noqa: E402  (WMO reading and placement, ground reader)

casc, gt, pt = pw.casc, pw.gt, pw.pt
TILE, TOPO = gt.TILE, gt.TOPO
RES = 2.0                       # yards per cell
HEAD = 2.0                      # room needed above a floor
STEP = 1.5                      # floors closer than this in one cell are one floor
GROUND_TOL = 1.5                # a floor this close to the ground is "at ground"
PAD = 10.0                      # yards of ground kept round an area
JOIN = 8.0                      # buildings closer than this are one area
CLIMB = 1.6                     # most height change between two neighbouring cells you can walk
STAIR = 1.6                     # the same between two floors off the ground (stairs in houses are
                                # steeper than CLIMB over a 2-yard cell); --stair sets it
BIG = 1500                      # floors not reachable on foot are kept only in groups this big
                                # (places reached by lifts or portals, e.g. Undercity); smaller
                                # unreachable ones are roofs and tops of walls
SHAFT = 15.0                    # a lift shaft: open air above a floor for at least this many yards
MIN_KEEP = 4                    # areas with fewer special cells than this are dropped
LIQ_UNIT = 533.33333 / 128      # size of a WMO liquid tile (yards)
WET_MIN = 0.5                   # a floor this far or more under a liquid surface is "wet" (stored)
WALK_NZ = math.cos(math.radians(50))
CAND = (False, 1, -1, -1, 90)   # model -> placement axes (fitted by probe_wmo on this client)
OUT = os.path.join(HERE, "out")
log = []
DUMP = None                     # --dump: (north, west) to list the floors around, with --only
# Evidence (batch 25): heights of the people you talk to and of quest objects (the addon's
# Data\NpcHeights.lua and Data\ObjectHeights.lua, from the cmangos classic-db) show floors that exist.
EVID_DZ = 1.5                   # a spot this close to a dropped floor stands on it
EVID_STAIR = 3.2                # steps up to this high are walked on the way down from such a floor
EVID_MAX = 80                   # the way may cost at most this many steps (a step over STAIR counts 2)
EVID_LOG = []                   # (cell, z, floor spots, connected) per evidence group, for the output
EVIDENCE = True                 # --no-evidence: the old rule only
# Ground walls (batch 28): the ground inside buildings and ruins has walls too. Ground under a floor
# is open only with FREE_HEAD yards of room under it; plain ground spots get a wall mask (and 16 =
# not standable: a low roof, a hole); an area with no kept floors is kept for its walls when at least
# MIN_WALLS ground spots have one (a single-story building). CUTS: links of the 16.7-yard ground grid
# that walls cut (worked out with a 2-yard walk, so a gate or a door keeps its link).
FREE_HEAD = 3.0
MIN_WALLS = 12
MIN_PART = 12                   # (spots: about 50 square yards)
CUTS = True
CUT_LOG = []
# Building floors (batch 40, building_floors.py): which floors, and which ground under them, are a
# building's ground floor, upstairs or basement, and the building's name. EXTRA: what area_floors
# found besides (kept out of its result, which gen_bridges.py reads too).
BUILDINGS = True                # --no-buildings: leave them out (the data as before batch 40)
EXTRA = {}
ADDON_DATA = os.path.join(HERE, "..", "..", "OnMyWayGPS", "Data")


def say(s=""):
    print(s)
    log.append(s)


def world(P):
    return np.stack([TOPO - P[:, 2], TOPO - P[:, 0], P[:, 1]], axis=1)


class Ground:
    """Ground height and holes from the ADTs (cached per tile)."""
    def __init__(self, c, tiles):
        self.c, self.tiles, self.cache = c, tiles, {}

    def tile(self, t):
        if t not in self.cache:
            ids = self.tiles.get(t)
            adt = self.c.le(ids[0]) if ids else None
            self.cache[t] = gt.quadrante(adt, set())[:2] if adt else None
            if len(self.cache) > 64:                       # keep memory in check
                self.cache.pop(next(iter(self.cache)))
        return self.cache[t]

    def heights(self, n, w):
        """Ground height at points (nan where there is none or a hole)."""
        out = np.full(n.shape, np.nan)
        lin = ((TOPO - n) // TILE).astype(int)
        col = ((TOPO - w) // TILE).astype(int)
        for t in set(zip(lin.ravel().tolist(), col.ravel().tolist())):
            q = self.tile(t)
            if not q:
                continue
            alt, buraco = q
            m = (lin == t[0]) & (col == t[1])
            fr = (TOPO - n[m] - t[0] * TILE) / (TILE / 128)
            fc = (TOPO - w[m] - t[1] * TILE) / (TILE / 128)
            ir, ic = np.clip(fr.astype(int), 0, 127), np.clip(fc.astype(int), 0, 127)
            ar, ac = fr - ir, fc - ic
            h = (alt[ir, ic] * (1 - ar) * (1 - ac) + alt[ir + 1, ic] * ar * (1 - ac)
                 + alt[ir, ic + 1] * (1 - ar) * ac + alt[ir + 1, ic + 1] * ar * ac)
            hole = buraco[np.clip(ir // 4, 0, 31), np.clip(ic // 4, 0, 31)]
            h[hole] = np.nan
            out[m] = h
        return out


def placements(c, tiles):
    out = {}
    for t, ids in tiles.items():
        for e in pw.modf_entries(c, ids):
            out[e["uid"]] = e
    return list(out.values())


def world_box(e):
    lo, hi = e["ext"]
    n0, n1 = TOPO - hi[2], TOPO - lo[2]
    w0, w1 = TOPO - hi[0], TOPO - lo[0]
    return n0, n1, w0, w1


def clusters(es):
    """Buildings whose boxes (grown by JOIN) touch: one area."""
    boxes = [world_box(e) for e in es]
    parent = list(range(len(es)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    order = sorted(range(len(es)), key=lambda i: boxes[i][0])
    active = []
    for i in order:
        n0, n1, w0, w1 = boxes[i]
        active = [j for j in active if boxes[j][1] + JOIN >= n0]
        for j in active:
            a = boxes[j]
            if a[0] - JOIN <= n1 and n0 <= a[1] + JOIN and a[2] - JOIN <= w1 and w0 <= a[3] + JOIN:
                parent[find(i)] = find(j)
        active.append(i)
    groups = {}
    for i in range(len(es)):
        groups.setdefault(find(i), []).append(es[i])
    return list(groups.values())


def area_floors(c, group, cache, ground):
    """Floors of one area: (north0, west0, H, W, floors dict cell -> [z...], ground heights, names)."""
    boxes = [world_box(e) for e in group]
    n1 = max(b[1] for b in boxes) + PAD
    w1 = max(b[3] for b in boxes) + PAD
    n0 = min(b[0] for b in boxes) - PAD
    w0 = min(b[2] for b in boxes) - PAD
    H, W = int(math.ceil((n1 - n0) / RES)), int(math.ceil((w1 - w0) / RES))
    cells, zs, walks, keys = [], [], [], []
    zero = np.zeros(3)
    used = []
    gkeys, gindex = [], {}          # (wmoID, nameSetID, WMO group id) of the surfaces, for map tags
    ginfo = []                      # (the building it's in, how much indoors the part is) for each of gkeys
    walls = {}                      # (cell, 0 = link to the next column / 1 = to the next row) -> [(z low, z high)]
    water = {}                      # cell -> height of the highest liquid surface over it (WMO liquids)
    for e in group:
        m = pw.read_wmo(c, e["fdid"], cache) if e["fdid"] else None
        if not m:
            continue
        V, T, IN, bbox, ng, NRM = m[:6]
        GID, wmo_id = (m[6], m[7]) if len(m) >= 8 else (np.zeros(len(T), np.int64), 0)
        tk = np.empty(len(T), np.int64)
        for gid in np.unique(GID):
            key = (int(wmo_id), int(e.get("nameset", 0)), int(gid))
            ikey = (key, e["uid"])
            if ikey not in gindex:
                gindex[ikey] = len(gkeys)
                gkeys.append(key)
                fl_ = pw.GFLAGS.get(e["fdid"], {}).get(int(gid), 0)      # (2 = indoors, 1 = indoors but lit from outside, 0 = outdoors)
                ginfo.append((e["uid"], (1 if fl_ & 0x40 else 2) if fl_ & 0x2000 else 0))
            tk[GID == gid] = gindex[ikey]
        used.append(e["fdid"])
        # liquid surfaces (canals, pools): 4 x 4 samples per liquid tile -> highest surface per cell
        for vx, vy, tx_, ty_, cx_, cy_, cz_, hts, tf in pw.LIQ.get(e["fdid"], []):
            jj, ii = np.nonzero((tf.reshape(ty_, tx_) & 0x0F) != 0x0F)
            if not len(ii):
                continue
            sub_ = np.array([0.125, 0.375, 0.625, 0.875])
            ss, tt = np.meshgrid(sub_, sub_)
            ss, tt = ss.ravel(), tt.ravel()
            I = (ii[:, None] + ss[None, :]).ravel()
            J = (jj[:, None] + tt[None, :]).ravel()
            i0, j0 = np.floor(I).astype(int), np.floor(J).astype(int)
            fs, ft = I - i0, J - j0
            hh = hts.reshape(vy, vx)
            zz_ = (hh[j0, i0] * (1 - fs) * (1 - ft) + hh[j0, i0 + 1] * fs * (1 - ft)
                   + hh[j0 + 1, i0] * (1 - fs) * ft + hh[j0 + 1, i0 + 1] * fs * ft)
            Lp = np.stack([cx_ + I * LIQ_UNIT, cy_ + J * LIQ_UNIT, zz_], axis=1)
            Lw = world(pw.place(Lp, CAND, e["rot"], e["pos"], e["scale"]))
            lr = np.floor((n1 - Lw[:, 0]) / RES).astype(int)
            lc = np.floor((w1 - Lw[:, 1]) / RES).astype(int)
            okl = (lr >= 0) & (lr < H) & (lc >= 0) & (lc < W)
            for kk_, zv in zip((lr[okl] * W + lc[okl]).tolist(), Lw[okl, 2].tolist()):
                if zv > water.get(kk_, -1e9):
                    water[kk_] = zv
        Pw = world(pw.place(V, CAND, e["rot"], e["pos"], e["scale"]))
        Nw = world(pw.place(NRM, CAND, e["rot"], zero, 1.0)) - world(np.zeros((1, 3)))
        rows = (n1 - Pw[:, 0]) / RES
        cols = (w1 - Pw[:, 1]) / RES
        tr, tc, tz = rows[T], cols[T], Pw[T][:, :, 2]
        p = Pw[T]
        nrm = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
        ln = np.linalg.norm(nrm, axis=1)
        vn = Nw[T].sum(axis=1)
        flip = np.sign((nrm * vn).sum(axis=1))
        flip[flip == 0] = 1
        nz = nrm[:, 2] * flip / np.where(ln > 0, ln, 1)
        if not np.abs(vn).sum():
            nz = np.abs(nz)
        walk = nz >= WALK_NZ
        # walls (near-vertical faces): which links between neighbouring cell centres they cut, and
        # at what heights. A thin wall between two floors leaves no hole in the floor grid, so
        # without this the router walks through it (the back of Undercity's lifts).
        for i in np.nonzero(np.abs(nz) < 0.5)[0]:
            zlo, zhi = float(tz[i].min()), float(tz[i].max())
            for p_, q_ in ((0, 1), (1, 2), (2, 0)):
                ra, ca, rb, cb = tr[i, p_], tc[i, p_], tr[i, q_], tc[i, q_]
                # links east-west run along row centres r+0.5: where does the edge cross them?
                lo_, hi_ = (ra, rb) if ra <= rb else (rb, ra)
                for rr_ in range(int(math.ceil(lo_ - 0.5)), int(math.floor(hi_ - 0.5)) + 1):
                    if hi_ == lo_ or not 0 <= rr_ < H:
                        continue
                    cx_ = ca + (cb - ca) * ((rr_ + 0.5) - ra) / (rb - ra)
                    cc_ = int(math.floor(cx_ - 0.5))
                    if 0 <= cc_ < W:
                        walls.setdefault((rr_ * W + cc_, 0), []).append((zlo, zhi))
                lo_, hi_ = (ca, cb) if ca <= cb else (cb, ca)
                for cc_ in range(int(math.ceil(lo_ - 0.5)), int(math.floor(hi_ - 0.5)) + 1):
                    if hi_ == lo_ or not 0 <= cc_ < W:
                        continue
                    rx_ = ra + (rb - ra) * ((cc_ + 0.5) - ca) / (cb - ca)
                    rr_ = int(math.floor(rx_ - 0.5))
                    if 0 <= rr_ < H:
                        walls.setdefault((rr_ * W + cc_, 1), []).append((zlo, zhi))
        rmin, rmax = np.floor(tr.min(1)).astype(int), np.ceil(tr.max(1)).astype(int)
        cmin, cmax = np.floor(tc.min(1)).astype(int), np.ceil(tc.max(1)).astype(int)
        for i in range(len(T)):
            ra, rb = max(rmin[i], 0), min(rmax[i], H - 1)
            ca, cb = max(cmin[i], 0), min(cmax[i], W - 1)
            if ra > rb or ca > cb:
                continue
            rr, cc = np.mgrid[ra:rb + 1, ca:cb + 1]
            yr, xc = rr.ravel() + 0.5, cc.ravel() + 0.5
            (r1, r2, r3), (c1, c2, c3) = tr[i], tc[i]
            det = (r2 - r3) * (c1 - c3) + (c3 - c2) * (r1 - r3)
            if abs(det) < 1e-9:
                continue
            l1 = ((r2 - r3) * (xc - c3) + (c3 - c2) * (yr - r3)) / det
            l2 = ((r3 - r1) * (xc - c3) + (c1 - c3) * (yr - r3)) / det
            l3 = 1 - l1 - l2
            mk = (l1 >= -1e-6) & (l2 >= -1e-6) & (l3 >= -1e-6)
            if not mk.any():
                continue
            cells.append(rr.ravel()[mk] * W + cc.ravel()[mk])
            zs.append(l1[mk] * tz[i, 0] + l2[mk] * tz[i, 1] + l3[mk] * tz[i, 2])
            walks.append(np.full(int(mk.sum()), walk[i]))
            keys.append(np.full(int(mk.sum()), tk[i], np.int64))
    rr, cc = np.mgrid[0:H, 0:W]
    gn = n1 - (rr + 0.5) * RES
    gw = w1 - (cc + 0.5) * RES
    g = ground.heights(gn, gw).ravel()
    ok = ~np.isnan(g)
    idx = np.nonzero(ok)[0]
    cells.append(idx)
    zs.append(g[idx])
    walks.append(np.ones(len(idx), bool))
    keys.append(np.full(len(idx), -1, np.int64))
    cell = np.concatenate(cells)
    z = np.concatenate(zs)
    wk = np.concatenate(walks)
    o = np.lexsort((z, cell))
    cl, zl, wl = cell[o].tolist(), z[o].tolist(), wk[o].tolist()
    kl = np.concatenate(keys)[o].tolist()
    floors = {}
    fkey = {}                       # (cell, floor z) -> index in gkeys of the surface (-1 = the ground)
    tall = {}                       # cell -> {floor z: height of the next surface above} for tall open columns
    room = {}                       # (cell, floor z) -> yards of room above it (to the next surface)
    akey = {}                       # (cell, floor z) -> index in gkeys of that next surface (-1 = the ground)
    i, n = 0, len(cl)
    while i < n:
        j = i
        while j < n and cl[j] == cl[i]:
            j += 1
        surf = []
        for q in range(i, j):
            if surf and zl[q] - surf[-1][0] < 0.05:
                s0 = surf[-1]
                surf[-1] = (zl[q], s0[1] or wl[q], kl[q] if (wl[q] or not s0[1]) else s0[2])
            else:
                surf.append((zl[q], wl[q], kl[q]))
        fl, up, fk, ak = [], [], [], []
        for q, (zz, w_, kk) in enumerate(surf):
            if w_ and (q == len(surf) - 1 or surf[q + 1][0] - zz > HEAD):
                above = surf[q + 1][0] if q < len(surf) - 1 else float("inf")
                akk = surf[q + 1][2] if q < len(surf) - 1 else -1
                if fl and zz - fl[-1] <= STEP:
                    fl[-1], up[-1], fk[-1], ak[-1] = zz, above, kk, akk
                else:
                    fl.append(zz)
                    up.append(above)
                    fk.append(kk)
                    ak.append(akk)
        if fl:
            floors[cl[i]] = fl
            for zz, kk, a_, akk in zip(fl, fk, up, ak):
                fkey[(cl[i], zz)] = kk
                akey[(cl[i], zz)] = akk
                room[(cl[i], zz)] = a_ - zz
            t = {zz: a for zz, a in zip(fl, up) if a - zz > SHAFT}
            if t:
                tall[cl[i]] = t
        i = j
    EXTRA["ginfo"], EXTRA["akey"] = ginfo, akey
    return n1, w1, H, W, floors, g, used, tall, gkeys, fkey, walls, water, room


def wall_mask(H, W, walls, k, z):
    """Directions a floor can't be left by because a wall stands there: bit 1 = row-1, 2 = row+1,
    4 = col-1, 8 = col+1. A wall counts when it rises above a step's height (CLIMB) and starts
    below head height (HEAD), so stair risers and low rails don't block."""
    r, c = divmod(k, W)
    m = 0
    for bit, key in ((1, ((r - 1) * W + c, 1) if r > 0 else None), (2, (k, 1)),
                     (4, (k - 1, 0) if c > 0 else None), (8, (k, 0))):
        if key and any(lo < z + HEAD and hi > z + CLIMB + 0.2 for lo, hi in walls.get(key, ())):
            m |= bit
    return m


def area_spots(spots, n1, w1, H, W):
    """The known spots (NPCs, quest objects) inside an area's box, as [(cell, z)]."""
    if spots is None:
        return []
    X, Y, Z = spots
    m = (X <= n1) & (X > n1 - H * RES) & (Y <= w1) & (Y > w1 - W * RES)
    r = ((n1 - X[m]) // RES).astype(int)
    c = ((w1 - Y[m]) // RES).astype(int)
    return [(int(a) * W + int(b), float(z)) for a, b, z in zip(r, c, Z[m]) if 0 <= a < H and 0 <= b < W]


def load_spots(cid):
    """x, y, z arrays of the addon's known NPC and quest object spots on continent `cid`."""
    import re
    xs = []
    for fn in ("NpcHeights.lua", "ObjectHeights.lua"):
        p = os.path.join(ADDON_DATA, fn)
        if not os.path.exists(p):
            continue
        txt = open(p, encoding="utf-8").read().split("ns.serviceSpots")[0]   # (services and nodes: not evidence)
        m = re.search(r"\[%d\] = \{(.*?)\n\t\}," % cid, txt, re.S)
        if m:
            xs += [float(v) for v in re.findall(r"-?\d+(?:\.\d+)?", m.group(1))]
    if len(xs) < 3:
        return None
    a = np.array(xs[:len(xs) // 3 * 3]).reshape(-1, 3)
    return a[:, 0], a[:, 1], a[:, 2]


def special_floors(H, W, floors, g, spots=(), room=None):
    """The floors the ground grid can't describe, that you can actually stand on and get to.

    A floor is "off ground" when it is more than GROUND_TOL from the ground height (or the ground
    has a hole / none there). Off-ground floors are joined to neighbours (4 directions) whose
    floor or ground is within CLIMB. Groups that touch the ground are reachable on foot and kept;
    groups that don't are kept only when big (lift/portal places), the rest are roofs and walls.
    Returns {cell: [(z, door, isolated), ...]} (kept floors only, low to high; door = a ground spot
    you can step to is next to it; isolated = in a big group not reached on foot), {cell: ground
    free?} and the number of kept groups reached on foot / kept big."""
    off = {}
    for k, fl in floors.items():
        gz = g[k]
        o = [z for z in fl if np.isnan(gz) or abs(z - gz) > GROUND_TOL]
        if o:
            off[k] = o
    nodes = [(k, z) for k, o in off.items() for z in o]
    index = {}
    for i, (k, z) in enumerate(nodes):
        index.setdefault(k, []).append(i)
    parent = list(range(len(nodes)))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    touches = set()                       # floors with a walkable ground spot next to them (doors)
    for i, (k, z) in enumerate(nodes):
        r, c = divmod(k, W)
        for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            rr, cc = r + dr, c + dc
            if not (0 <= rr < H and 0 <= cc < W):
                continue
            q = rr * W + cc
            for j in index.get(q, ()):
                if abs(nodes[j][1] - z) <= STAIR:
                    parent[find(i)] = find(j)
            gz = g[q]
            if not np.isnan(gz) and any(abs(f - gz) <= GROUND_TOL and abs(f - z) <= max(CLIMB, STAIR)
                                        for f in floors.get(q, ())):   # a floor on the ground there
                touches.add(i)
    size, ground_root = {}, set()
    for i in range(len(nodes)):
        r = find(i)
        size[r] = size.get(r, 0) + 1
        if i in touches:
            ground_root.add(r)
    keep = {r for r in size if r in ground_root or size[r] >= BIG}
    # Evidence (batch 25): someone you talk to or a quest object stands on a floor that the rules
    # above dropped (an upstairs whose stairs are steeper than STAIR, e.g. a farmhouse): that floor
    # exists. Keep its group, and find the way down to the ground or to a kept floor with steps up
    # to EVID_STAIR high; the steps over STAIR become links (the addon walks them) and where the way
    # meets the ground the floor is a door.
    links, extra = [], set()
    for root in evidence_roots(H, W, nodes, index, find, keep, g, spots):
        members = {i for i in range(len(nodes)) if find(i) == root}
        way = evidence_way(H, W, nodes, index, find, keep, ground_root, touches, floors, g, members)
        m0 = min(members, key=lambda i: nodes[i][1])
        EVID_LOG.append((nodes[m0][0], nodes[m0][1], len(members), way is not None))
        if way is None:
            continue
        keep.add(root)
        ground_root.add(root)
        path, end_door = way
        for a, b in zip(path, path[1:]):
            if abs(nodes[a][1] - nodes[b][1]) > STAIR:
                links.append((nodes[a][0], nodes[a][1], nodes[b][0], nodes[b][1]))
        for i in path:
            if find(i) not in keep:
                extra.add(i)
        if end_door is not None:
            touches.add(end_door)
    out = {}
    for i, (k, z) in enumerate(nodes):
        r = find(i)
        if r in keep or i in extra:
            out.setdefault(k, []).append((z, i in touches, r not in ground_root and i not in extra))
    free = {}
    for k in out:
        gz = g[k]
        free[k] = (not np.isnan(gz)) and any(abs(f - gz) <= GROUND_TOL and (room is None or room.get((k, f), 1e9) >= FREE_HEAD)
                                             for f in floors.get(k, ()))
        out[k].sort()
    walked = sum(1 for r in keep if r in ground_root)
    return out, free, walked, len(keep) - walked, links


def evidence_roots(H, W, nodes, index, find, keep, g, spots):
    """Groups that were dropped although a known NPC or quest object stands on them (`spots`:
    [(cell, z)]), standing more than GROUND_TOL above the ground with no kept floor at its feet."""
    roots = set()
    for k, sz in spots or ():
        gz = g[k]
        if not np.isnan(gz) and sz - gz <= GROUND_TOL + 0.5:
            continue                                  # (on the ground floor)
        r, c = divmod(k, W)
        best, bd, kept_near = None, None, False
        for dr in (-1, 0, 1):
            for dc in (-1, 0, 1):
                rr, cc = r + dr, c + dc
                if not (0 <= rr < H and 0 <= cc < W):
                    continue
                for j in index.get(rr * W + cc, ()):
                    d = abs(nodes[j][1] - sz)
                    if d > EVID_DZ:
                        continue
                    if find(j) in keep:
                        kept_near = True
                    elif bd is None or d + abs(dr) + abs(dc) < bd:
                        best, bd = j, d + abs(dr) + abs(dc)
        if best is not None and not kept_near:
            roots.add(find(best))
    return roots


def evidence_way(H, W, nodes, index, find, keep, ground_root, touches, floors, g, members):
    """The shortest way (Dijkstra over floor spots, 4 directions, steps up to EVID_STAIR, a step
    over STAIR counting double) from a group to a floor reached on foot or to the ground.
    Returns ([node indexes, from the group to the end], index of the end node to make a door or
    None), or None when there's no way within EVID_MAX steps."""
    import heapq
    dist, came = {}, {}
    q = []
    for i in members:
        dist[i] = 0
        heapq.heappush(q, (0, i))
    done = set()
    while q:
        d, i = heapq.heappop(q)
        if i in done:
            continue
        done.add(i)
        if d > EVID_MAX:
            break
        k, z = nodes[i]
        root = find(i)
        if root in keep and root in ground_root and i not in members:
            end, door = i, None
        elif i in touches:
            end, door = i, None
        else:
            end, door = None, None
            r, c = divmod(k, W)
            for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                rr, cc = r + dr, c + dc
                if not (0 <= rr < H and 0 <= cc < W):
                    continue
                qk = rr * W + cc
                gz = g[qk]
                if not np.isnan(gz) and any(abs(f - gz) <= GROUND_TOL and abs(f - z) <= EVID_STAIR
                                            for f in floors.get(qk, ())):
                    end, door = i, i                  # steps down onto the ground floor here
                    break
        if end is not None:
            path = [end]
            while path[-1] in came:
                path.append(came[path[-1]])
            path.reverse()
            return path, door
        r, c = divmod(k, W)
        for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            rr, cc = r + dr, c + dc
            if not (0 <= rr < H and 0 <= cc < W):
                continue
            for j in index.get(rr * W + cc, ()):
                dz = abs(nodes[j][1] - z)
                if dz > EVID_STAIR or j in done:
                    continue
                nd = d + (2 if dz > STAIR else 1)
                if j not in dist or nd < dist[j]:
                    dist[j], came[j] = nd, i
                    heapq.heappush(q, (nd, j))
    return None


def ground_layer(H, W, floors, g, room, kept, free, walls):
    """The ground spots of an area: {cell: mask} for the plain ones (not kept) that have a wall on a
    side (bits 1, 2, 4, 8 as wall_mask) or can't be stood on (16: no ground with HEAD yards of
    room: a hole, a low roof, the inside of a model), and for kept cells with open ground under their
    floors, the wall bits at that ground. Also the set of standable ground spots."""
    gmask, stand = {}, set()
    for k in range(H * W):
        gz = g[k]
        zg = None
        if not np.isnan(gz):
            for f in floors.get(k, ()):       # (a plain spot needs HEAD of room, as any floor; free ground FREE_HEAD)
                if abs(f - gz) <= GROUND_TOL:
                    zg = f
                    break
        if k in kept:
            if not free.get(k) or zg is None:
                continue
        elif zg is None:
            gmask[k] = 16
            continue
        stand.add(k)
        m = wall_mask(H, W, walls, k, zg)
        if m:
            gmask[k] = m
    return gmask, stand


N8 = ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (-1, 1), (1, -1), (1, 1))   # (as Floors.lua DIRS)
WOUT8 = (1, 2, 4, 8, 1 | 4, 1 | 8, 2 | 4, 2 | 8)
WIN8 = (2, 1, 8, 4, 2 | 8, 2 | 4, 1 | 8, 1 | 4)
GDIRS = ((-1, 0), (-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1))   # (NavTerrain's DIRS: bit d-1)
CEL = TILE / 32


class TerrainLinks:
    """The links byte of each cell of the shipped ground grid (Data\\Terrain<c>.lua)."""
    def __init__(self, cid, data=None):
        import re as re_
        self.tiles = {}
        src = open(os.path.join(data or ADDON_DATA, "Terrain%d.lua" % cid), encoding="latin-1").read()
        for m in re_.finditer(r'\[(\d+)\] = "((?:[^"\\]|\\\d{3})*)"', src):
            t, i, out = m.group(2), 0, bytearray()
            while i < len(t):
                if t[i] == "\\":
                    out.append(int(t[i + 1:i + 4]))
                    i += 4
                else:
                    out.append(ord(t[i]))
                    i += 1
            b = bytearray()
            for j in range(0, len(out) - 1, 2):
                b += bytes([out[j + 1]]) * out[j]
            self.tiles[int(m.group(1))] = bytes(b)

    def conn(self, r, c):
        d = self.tiles.get((r // 32) * 64 + c // 32)
        return d[(r % 32) * 32 + c % 32] if d and 0 <= r < 2048 and 0 <= c < 2048 else 0


def ground_cuts(n1, w1, H, W, kept, masks, gmask, stand, links, cuts, seen):
    """Links of the 16.7-yard ground grid between cells A and B that this area's walls cut: from the
    walkable parts of A (2-yard ground spots and floors reached on foot, walked as the add-on walks
    them: walls, doors, steps up to CLIMB) of at least MIN_PART spots, staying inside A and B (and
    the two cells beside a diagonal), no such part of B is reached. (A cell a wall crosses keeps the
    links of both its sides: one coarse cell can't be two places, and cutting by its biggest part
    only sealed narrow passages, Stormwind's gate.) Spots outside the area's box are open ground.
    Adds them to cuts[(row, col)] |= bit, both ways. seen[(cellA, cellB)] = True for a link kept here."""
    def crow(r):
        return int((TOPO - (n1 - (r + 0.5) * RES)) // CEL)

    def ccol(c):
        return int((TOPO - (w1 - (c + 0.5) * RES)) // CEL)
    PADS = 12
    rows = {r: crow(r) for r in range(-PADS, H + PADS)}
    cols = {c: ccol(c) for c in range(-PADS, W + PADS)}
    spots_of = {}
    for r, R in rows.items():
        spots_of.setdefault(("r", R), []).append(r)
    for c, C in cols.items():
        spots_of.setdefault(("c", C), []).append(c)
    flo = {}                                     # cell -> [(z, door)] floors reached on foot
    for k, fl in kept.items():
        L = [(z, d) for z, d, iso in fl if not iso]
        if L:
            flo[k] = L
    touched = set()
    for k, m in gmask.items():
        r, c = divmod(k, W)
        touched.add((rows[r], cols[c]))
    for (k, z), m in masks.items():
        if k in flo:
            r, c = divmod(k, W)
            touched.add((rows[r], cols[c]))
    if not touched:
        return 0

    def inbox(r, c):
        return 0 <= r < H and 0 <= c < W

    def gstand(r, c):
        return (not inbox(r, c)) or (r * W + c) in stand

    def gm(r, c):
        return gmask.get(r * W + c, 0) & 15 if inbox(r, c) else 0

    def nbrs(node, region):
        r, c, j = node
        k = r * W + c
        if j == 0:
            my, z, door = gm(r, c), None, True
        else:
            z, door = flo[k][j - 1]
            my = masks.get((k, z), 0)
        for d, (dr, dc) in enumerate(N8):
            if my & WOUT8[d]:
                continue
            nr, nc = r + dr, c + dc
            if (rows.get(nr), cols.get(nc)) not in region:
                continue
            nk = nr * W + nc
            if j == 0:
                if gstand(nr, nc) and not gm(nr, nc) & WIN8[d]:
                    yield (nr, nc, 0)
                if inbox(nr, nc):
                    for i, (z2, d2) in enumerate(flo.get(nk, ())):
                        if d2 and not masks.get((nk, z2), 0) & WIN8[d]:
                            yield (nr, nc, i + 1)
            else:
                lim = CLIMB * (1.4142 if d >= 4 else 1.0)
                if inbox(nr, nc):
                    for i, (z2, d2) in enumerate(flo.get(nk, ())):
                        if abs(z2 - z) <= lim and not masks.get((nk, z2), 0) & WIN8[d]:
                            yield (nr, nc, i + 1)
                if door and gstand(nr, nc) and not gm(nr, nc) & WIN8[d]:
                    yield (nr, nc, 0)

    def nodes_in(R, C):
        out = []
        for r in spots_of.get(("r", R), ()):
            for c in spots_of.get(("c", C), ()):
                if gstand(r, c):
                    out.append((r, c, 0))
                if inbox(r, c):
                    for i in range(len(flo.get(r * W + c, ()))):
                        out.append((r, c, i + 1))
        return out
    best = {}

    def biggest(R, C):
        """The walkable parts of cell (R, C) of MIN_PART spots or more (walking inside it only), as one set."""
        if (R, C) in best:
            return best[(R, C)]
        left = set(nodes_in(R, C))
        top = set()
        reg = {(R, C)}
        while left:
            s0 = left.pop()
            comp, todo = {s0}, [s0]
            while todo:
                x = todo.pop()
                for nb in nbrs(x, reg):
                    if nb in left:
                        left.discard(nb)
                        comp.add(nb)
                        todo.append(nb)
            if len(comp) >= MIN_PART:
                top |= comp
        best[(R, C)] = top
        return top
    ncut = 0
    for (R, C) in sorted(touched):
        for d in range(8):
            dr, dc = GDIRS[d]
            R2, C2 = R + dr, C + dc
            if (R2, C2) in touched and (R2, C2) < (R, C):
                continue                          # (that pair is looked at from the other side)
            if not links.conn(R, C) >> d & 1:
                continue
            key = ((R, C), (R2, C2))
            A, B = biggest(R, C), biggest(R2, C2)
            if not A or not B:
                continue                          # (hardly any ground there: leave the grid's own link)
            region = {(R, C), (R2, C2)}
            if dr and dc:
                region |= {(R + dr, C), (R, C + dc)}
            got, todo, ok = set(A), list(A), False
            while todo and not ok:
                x = todo.pop()
                for nb in nbrs(x, region):
                    if nb not in got:
                        if nb in B:
                            ok = True
                            break
                        got.add(nb)
                        todo.append(nb)
            if ok:
                seen[key] = True
                continue
            cuts[(R, C)] = cuts.get((R, C), 0) | (1 << d)
            cuts[(R2, C2)] = cuts.get((R2, C2), 0) | (1 << ((d + 4) % 8))
            ncut += 1
    return ncut


def find_lifts(H, W, kept, free, g, tall):
    """Lifts (they move, so the models don't have them): a patch of floor not reached on foot with
    open air above it (a shaft) and, beside the shaft, a floor reached on foot (or free ground) high
    up in that open air: the top landing. Returns [(bottom cell, z, top cell, z or None = ground)]."""
    shaft = {}
    for k, fl in kept.items():
        for z, door, iso in fl:
            if iso and k in tall and z in tall[k]:
                shaft[k] = (z, tall[k][z])
    seen, out = set(), []
    for k0 in shaft:
        if k0 in seen:
            continue
        grp, todo = [], [k0]
        seen.add(k0)
        while todo:                                 # the shaft: neighbouring cells at about the same height
            k = todo.pop()
            grp.append(k)
            r, c = divmod(k, W)
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    q = (r + dr) * W + c + dc
                    if 0 <= r + dr < H and 0 <= c + dc < W and q in shaft and q not in seen \
                            and abs(shaft[q][0] - shaft[k][0]) <= 2:
                        seen.add(q)
                        todo.append(q)
        if not 3 <= len(grp) <= 150:                # (a lift is a few yards wide)
            continue
        z1 = min(shaft[k][0] for k in grp)
        top = min(shaft[k][1] for k in grp)
        cells = set(grp)
        rs = [k // W for k in grp]
        cs = [k % W for k in grp]
        best = None
        for r in range(min(rs) - 3, max(rs) + 4):
            for c in range(min(cs) - 3, max(cs) + 4):
                q = r * W + c
                if not (0 <= r < H and 0 <= c < W) or q in cells:
                    continue
                cand = [z for z, door, iso in kept.get(q, ()) if not iso]
                gz = g[q]
                if not np.isnan(gz) and (q not in kept or free.get(q)):
                    cand.append(gz)
                for z in cand:
                    if z1 + SHAFT <= z <= top - HEAD and (best is None or z > best[1]):
                        best = (q, z, q not in kept or (free.get(q) and abs(z - gz) < 0.01))
        if best:
            mid = grp[len(grp) // 2]
            zb = shaft[mid][0]
            out.append((mid, zb, best[0], None if best[2] else best[1]))
    return out


def rle_tags(seq):
    """A tag per floor -> (the list of tags, pairs (count 1-255, index into the list; 0 = none))."""
    lst = sorted({t for t in seq if t})[:255]
    pos = {m: i + 1 for i, m in enumerate(lst)}
    out = bytearray()
    for t in seq:
        x = pos.get(t, 0)
        if out and out[-1] == x and out[-2] < 255:
            out[-2] += 1
        else:
            out += bytes((1, x))
    return lst, bytes(out)


def encode(W, kept, free, extra=(), tags=None, masks=None, areas=None, wets=None, gmask=None, bvals=None):
    """Bytes for the kept floors, over the tight box round them.
    Returns (row0, col0, rows, cols, bytes). Per cell, row by row:
      0, r        -> this cell and the next r cells (0-255) have nothing: use the ground grid
      n (1-127)   -> n floors follow, +128 when the ground under them is also free to stand on
                     (e.g. under a bridge). Each floor: 2 bytes, low 14 bits height*2+8192, +16384
                     when not reached on foot (lift/portal place), +32768 when it's a door (a ground
                     spot you can step to is next to it).
    With `tags` ({(cell, z): uiMapID}) also returns the map list and the tag stream: the floors in
    the same order, run-length coded as pairs (count 1-255, index into the map list; 0 = none)."""
    rows = [k // W for k in list(kept) + list(extra)]
    cols = [k % W for k in list(kept) + list(extra)]
    r0, r1, c0, c1 = min(rows), max(rows), min(cols), max(cols)
    data = bytearray()
    run = -1
    seq = []
    mseq = []
    aseq = []
    qseq = []
    bseq, bgseq = [], []
    for r in range(r0, r1 + 1):
        for c in range(c0, c1 + 1):
            k = r * W + c
            fl = kept.get(k)
            if not fl:
                if run >= 0 and data[run] < 255:
                    data[run] += 1
                else:
                    data += b"\x00\x00"
                    run = len(data) - 1
                continue
            run = -1
            fl = sorted(fl)[:127]
            data.append(len(fl) | (128 if free.get(k) else 0))
            if bvals and free.get(k):
                bgseq.append(bvals[1].get(k, 0))
            for zz, door, iso in fl:
                seq.append((tags or {}).get((k, zz), 0))
                mseq.append((masks or {}).get((k, zz), 0))
                aseq.append((areas or {}).get((k, zz), 0))
                qseq.append((wets or {}).get((k, zz), 0))
                if bvals:
                    bseq.append(bvals[0].get((k, zz), 0))
                v = max(0, min(16383, int(round(zz * 2 + 8192))))
                data += struct.pack("<H", v | (16384 if iso else 0) | (32768 if door else 0))
    maps, ts = rle_tags(seq)
    alist, zs = rle_tags(aseq)
    bs = bytearray()                # walls: the same pairs (count, mask), floor by floor
    for x in mseq:
        if bs and bs[-1] == x and bs[-2] < 255:
            bs[-2] += 1
        else:
            bs += bytes((1, x))
    qs = bytearray()                # liquid depth over each floor: pairs (count, quarter yards; 0 = dry)
    for x in qseq:
        if qs and qs[-1] == x and qs[-2] < 255:
            qs[-2] += 1
        else:
            qs += bytes((1, x))
    vs, vg = bytearray(), bytearray()   # building floors: pairs (count, value) of the floors, and of the free ground
    for out_, seq_ in ((vs, bseq), (vg, bgseq)):
        for x in seq_:
            if out_ and out_[-1] == x and out_[-2] < 255:
                out_[-2] += 1
            else:
                out_ += bytes((1, x))
    gs = bytearray()                # ground masks over the whole box, cell by cell: pairs (count, mask)
    if gmask:
        for r in range(r0, r1 + 1):
            for c in range(c0, c1 + 1):
                x = gmask.get(r * W + c, 0)
                if gs and gs[-1] == x and gs[-2] < 255:
                    gs[-2] += 1
                else:
                    gs += bytes((1, x))
    return (r0, c0, r1 - r0 + 1, c1 - c0 + 1, bytes(data), maps, ts, (bytes(bs) if any(mseq) else b""),
            alist, (zs if any(aseq) else b""), (bytes(qs) if any(qseq) else b""), bytes(gs),
            (bytes(vs) if any(bseq) else b""), (bytes(vg) if any(bgseq) else b""))


def picture(path, H, W, floors, kept):
    """Kept floors coloured by their top height; plain ground grey; nothing dark."""
    top = np.full(H * W, np.nan)
    cnt = np.zeros(H * W, int)
    for k, fl in kept.items():
        top[k], cnt[k] = max(f[0] for f in fl), len(fl)
    grey = np.zeros(H * W, bool)
    for k in floors:
        grey[k] = True
    if np.isnan(top).all():
        return
    lo, hi = np.nanpercentile(top, 2), np.nanpercentile(top, 98)
    t = np.clip((top - lo) / max(hi - lo, 1), 0, 1)
    rgb = np.stack([np.clip(1.5 - abs(4 * t - 3), 0, 1), np.clip(1.5 - abs(4 * t - 2), 0, 1),
                    np.clip(1.5 - abs(4 * t - 1), 0, 1)], axis=1) * 255
    rgb[np.isnan(top)] = (25, 25, 30)
    rgb[np.isnan(top) & grey] = (90, 90, 90)
    img = rgb.reshape(H, W, 3)
    multi = (cnt >= 2).reshape(H, W)
    edge = multi & ~(np.roll(multi, 1, 0) & np.roll(multi, -1, 0) & np.roll(multi, 1, 1) & np.roll(multi, -1, 1))
    img[edge] = (255, 255, 255)
    img = np.repeat(np.repeat(img, 2, 0), 2, 1).astype(np.uint8)        # 1 yard per pixel
    h2, w2 = img.shape[:2]
    rgba = np.concatenate([img, np.full((h2, w2, 1), 255, np.uint8)], axis=2)
    pt.write_png(path, w2, h2, rgba.tobytes())


# ---------------------------------------------------------------- floors -> game maps (uiMapID)
def wago_table(name, version):
    """A client table as CSV from wago.tools, cached in build\\ (rows as dicts), or None."""
    cache = os.path.join(HERE, "build")
    os.makedirs(cache, exist_ok=True)
    for build in (version, "1.60.1.70245"):
        path = os.path.join(cache, "%s-%s.csv" % (name, build))
        if not os.path.exists(path):
            try:
                req = urllib.request.Request("https://wago.tools/db2/%s/csv?build=%s" % (name, build),
                                             headers={"User-Agent": "navkit-tools/1.0"})
                with urllib.request.urlopen(req, timeout=120) as r:
                    data = r.read().decode("utf-8")
                if not data.strip() or "<html" in data[:200].lower():
                    raise ValueError("empty or not a table")
                with open(path, "w", encoding="utf-8") as fh:
                    fh.write(data)
            except Exception as e:
                say("  (%s for %s not downloaded: %s)" % (name, build, e))
                continue
        with open(path, encoding="utf-8") as fh:
            rows = list(csv.DictReader(fh))
        if rows:
            say("  %s: %d rows (build %s)" % (name, len(rows), build))
            return rows
    return None


def _i(r, k, d=0):
    v = r.get(k)
    if v is None:                       # (wago's column names vary in case: WMOID, WMOGroupID...)
        lk = k.lower()
        v = next((x for kk, x in r.items() if kk.lower() == lk), None)
    try:
        return int(float(v or d))
    except ValueError:
        return d


def _f(r, k):
    try:
        return float(r.get(k) or 0)
    except ValueError:
        return 0.0


class MapTags:
    """Which game map (uiMapID) a floor belongs to, the way the game picks the map you see: a
    UiMapAssignment row for the floor's WMO group, else for its area (WMOAreaTable -> AreaTable,
    walking up to the parent areas), else one whose box holds the spot. Inside each kind the row
    with the smallest box wins (the most specific)."""

    def __init__(self, version):
        say("Map tags (game tables from wago.tools, cached in build\\):")
        ua = wago_table("UiMapAssignment", version)
        wa = wago_table("WMOAreaTable", version)
        at = wago_table("AreaTable", version)
        um = wago_table("UiMap", version)
        self.ok = bool(ua and wa and at)
        if not self.ok:
            say("WARNING: map tables not available: floors are not tagged with their maps (the addon falls back to its old guess)")
            return
        self.names = {_i(r, "ID"): r.get("Name_lang") or r.get("Name") or "" for r in (um or [])}
        self.utype = {_i(r, "ID"): _i(r, "Type") for r in (um or [])}
        self.uparent = {_i(r, "ID"): _i(r, "ParentUiMapID") for r in (um or [])}
        self.parent = {_i(r, "ID"): _i(r, "ParentAreaID") for r in at}
        self.aname = {_i(r, "ID"): r.get("AreaName_lang") or r.get("ZoneName") or "" for r in at}
        self.acont = {_i(r, "ID"): _i(r, "ContinentID", -1) for r in at}
        self.wmo_area = {}
        self.wmo_name = {}
        for r in wa:
            k_ = (_i(r, "WmoID"), _i(r, "NameSetID"), _i(r, "WmoGroupID"))
            self.wmo_area[k_] = _i(r, "AreaTableID")
            nm_ = (r.get("AreaName_lang") or "").strip()
            if nm_:
                self.wmo_name[k_] = nm_
        self.by_group, self.by_area, self.by_box = {}, {}, {}
        for r in ua:
            box = [_f(r, "Region_%d" % i) for i in range(6)]
            has = any(box)
            vol = ((box[3] - box[0]) * (box[4] - box[1])) if has else float("inf")
            ui = _i(r, "UiMapID")
            # (most specific first: zones and cities before continents before the world map,
            # maps under the world map before stand-alone copies, then the smaller box)
            rank = (-self.utype.get(ui, 3), self.uparent.get(ui, 1) == 0, vol)
            row = (rank, _i(r, "OrderIndex"), ui, box if has else None)
            mid, gid, aid = _i(r, "MapID", -1), _i(r, "WmoGroupID"), _i(r, "AreaID")
            if gid > 0:
                self.by_group.setdefault((mid, gid), []).append(row)
            elif aid > 0:
                self.by_area.setdefault(aid, []).append((mid,) + row)
            elif mid >= 0:
                self.by_box.setdefault(mid, []).append(row)
        for d in (self.by_group, self.by_area, self.by_box):
            for v in d.values():
                v.sort()
        self.cands = {}
        self.axis, self.axis_n = [0, 0], 0
        say("  %d assignments by WMO group, %d by area, %d by box"
            % (sum(map(len, self.by_group.values())), sum(map(len, self.by_area.values())),
               sum(map(len, self.by_box.values()))))

    def name(self, ui):
        return self.names.get(ui, "")

    def area_of(self, key):
        wmo, nset, gid = key
        for k in ((wmo, nset, gid), (wmo, 0, gid), (wmo, nset, -1), (wmo, 0, -1)):
            a = self.wmo_area.get(k)
            if a:
                return a
        return 0

    def place_name(self, key):
        """The name the game shows for where you are on this floor (the subzone): the WMO group's
        own name in WMOAreaTable, else its area's name. "" = not known."""
        if not key:
            return ""
        wmo, nset, gid = key
        for k in ((wmo, nset, gid), (wmo, 0, gid), (wmo, nset, -1), (wmo, 0, -1)):
            if k in self.wmo_name:
                return self.wmo_name[k]
            a = self.wmo_area.get(k)
            if a:
                return self.aname.get(a, "")
        return ""

    def _cands(self, cid, key):
        ck = (cid, key)
        if ck in self.cands:
            return self.cands[ck]
        out = []
        if key:
            out += self.by_group.get((cid, key[2]), [])
            a, seen = self.area_of(key), set()
            while a and a not in seen:
                seen.add(a)
                out += [r[1:] for r in self.by_area.get(a, []) if r[0] in (cid, -1)]
                a = self.parent.get(a, 0)
        out += sorted(r[1:] for v in self.by_area.values() for r in v if r[0] == cid)   # any zone whose box holds it
        out += self.by_box.get(cid, [])
        self.cands[ck] = out
        return out

    def tag(self, cid, key, north, west, z):
        # (check of the box axes: how many spots fall in some box of this continent, as is / swapped)
        bb = self.by_box.get(cid, [])
        if bb and self.axis_n < 20000:
            self.axis_n += 1
            inb = lambda x, y: any(b[0] <= x <= b[3] and b[1] <= y <= b[4] for _, _, _, b in bb if b)
            self.axis[0] += inb(north, west)
            self.axis[1] += inb(west, north)
        for rank, order, ui, box in self._cands(cid, key):
            if box is None or (box[0] - 1 <= north <= box[3] + 1 and box[1] - 1 <= west <= box[4] + 1
                               and (box[2] == box[5] or box[2] - 1 <= z <= box[5] + 1)):
                return ui
        return 0


def continent(c, cid, names, only=None, maps=None):
    wdt = c.le(pt.WDT[cid])
    maid = dict(casc.pedacos_wow(wdt))["MAID"]
    tiles = {}
    for i in range(4096):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            tiles[(i // 64, i % 64)] = v
    es = [e for e in placements(c, tiles) if e["fdid"]]
    if only:
        n, w = only
        es = [e for e in es if (lambda b: b[0] - 50 <= n <= b[1] + 50 and b[2] - 50 <= w <= b[3] + 50)(world_box(e))]
    groups = clusters(es)
    say("Map %d: %d buildings in %d areas" % (cid, len(es), len(groups)))
    spots = load_spots(cid) if EVIDENCE else None
    say("  %d known NPC and quest object spots (evidence for floors)" % (0 if spots is None else len(spots[0])))
    nevid = [0, 0, 0]
    ground = Ground(c, tiles)
    cache = {}
    kept, t0, total = [], time.time(), 0
    bridges = set()
    nlifts = 0
    tag_count = {}
    used_areas = {}
    nwalled = 0
    nwet = 0
    bnames = bf.Names(maps, cid, ground_areas(c, tiles, cid)) if BUILDINGS and maps else None
    nb = {}                         # (name, kind) -> floors and ground spots, for the output
    links = TerrainLinks(cid) if CUTS else None
    cuts, cut_seen = {}, {}        # (cut_seen: links an area's walk kept, for checks)
    ngw = [0, 0, 0]                 # areas kept for ground walls only, ground spots with walls, cut links
    for gi, group in enumerate(sorted(groups, key=lambda g: world_box(g[0]))):
        try:
            n1, w1, H, W, floors, g, used, tall, gkeys, fkey, walls, water, room = area_floors(c, group, cache, ground)
        except Exception as ex:
            say("  area %d failed: %r" % (gi, ex))
            continue
        if len(cache) > 300:
            cache.clear()
        if not floors:
            continue
        nev = len(EVID_LOG)
        kept_f, free, walked, big, slinks = special_floors(H, W, floors, g, area_spots(spots, n1, w1, H, W), room)
        for k0, z0, cnt, okw in EVID_LOG[nev:]:
            r_, c_ = divmod(k0, W)
            say("    evidence in %s: an upper floor at %.0f, %.0f, height %.1f (%d floor spots): %s" % (
                names.get(used[0], "?").rsplit("/", 1)[-1] if used else "?", n1 - (r_ + 0.5) * RES, w1 - (c_ + 0.5) * RES,
                z0, cnt, "kept, joined to the ground" if okw else "left out, no way down found"))
            nevid[0 if okw else 1] += 1
        nevid[2] += len(slinks)
        if DUMP:
            dn, dw = DUMP
            r0_, c0_ = int((n1 - dn) / RES), int((w1 - dw) / RES)
            if 0 <= r0_ < H and 0 <= c0_ < W:
                say("  DUMP area %s at %.1f, %.1f (STAIR %.1f): cell: ground | all floors | kept floors" % (
                    names.get(used[0], "?").rsplit("/", 1)[-1] if used else "?", dn, dw, STAIR))
                for dr in range(-6, 7):
                    for dc in range(-6, 7):
                        rr, cc = r0_ + dr, c0_ + dc
                        if not (0 <= rr < H and 0 <= cc < W):
                            continue
                        k = rr * W + cc
                        if k not in floors:
                            continue
                        say("    %.0f,%.0f: g %s | %s | %s" % (n1 - (rr + 0.5) * RES, w1 - (cc + 0.5) * RES,
                            "-" if np.isnan(g[k]) else "%.1f" % g[k],
                            " ".join("%.1f" % z for z in floors[k]),
                            " ".join("%.1f%s" % (z, "d" if d else "") for z, d, i in kept_f.get(k, []))))
        wall_only = False
        if len(kept_f) < MIN_KEEP:
            kept_f, free, slinks = {}, {}, []
            wall_only = True
        gmask, gstand = ground_layer(H, W, floors, g, room, kept_f, free, walls)
        nwg = sum(1 for m_ in gmask.values() if m_ & 15)
        if wall_only and nwg < MIN_WALLS:
            continue
        if wall_only:
            ngw[0] += 1
        ngw[1] += nwg
        lifts = find_lifts(H, W, kept_f, free, g, tall)
        nlifts += len(lifts)
        tags = {}
        fareas = {}
        if maps:
            for k, fl in kept_f.items():
                r, cc = divmod(k, W)
                pn, pw_ = n1 - (r + 0.5) * RES, w1 - (cc + 0.5) * RES
                for zz, door, iso in fl:
                    ki = fkey.get((k, zz), -1)
                    t = maps.tag(cid, gkeys[ki] if ki >= 0 else None, pn, pw_, zz)
                    pnm = maps.place_name(gkeys[ki]) if ki >= 0 else ""
                    if pnm:
                        fareas[(k, zz)] = pnm
                        used_areas[pnm] = used_areas.get(pnm, 0) + 1
                    if t:
                        tags[(k, zz)] = t
                        tag_count[t] = tag_count.get(t, 0) + 1
        masks = {}
        for k, fl in kept_f.items():
            for zz, door, iso in fl:
                m_ = wall_mask(H, W, walls, k, zz)
                if m_:
                    masks[(k, zz)] = m_
        nwalled += len(masks)
        if CUTS:
            ngw[2] += ground_cuts(n1, w1, H, W, kept_f, masks, gmask, gstand, links, cuts, cut_seen)
        # (the box keeps the ground spots with walls; spots that only can't be stood on stay inside it)
        gextra = [k for k, m_ in gmask.items() if m_ & 15]
        wets = {}                   # floors under a liquid surface: depth in quarter yards (1-255)
        for k, fl in kept_f.items():
            wz = water.get(k)
            if wz is None:
                continue
            for zz, door, iso in fl:
                if wz - zz >= WET_MIN:
                    wets[(k, zz)] = max(1, min(255, int(round((wz - zz) * 4))))
        nwet += len(wets)
        bvals, blist = None, []
        if BUILDINGS and not wall_only:
            mdl = names.get(used[0], "?").rsplit("/", 1)[-1].replace(".wmo", "") if used else "?"
            caves = {e["uid"] for e in group if bf.CAVE.match(names.get(e["fdid"], "").rsplit("/", 1)[-1])}
            fv, gv, blist = bf.label(H, W, floors, g, kept_f, free, room, fkey, gkeys, EXTRA["ginfo"], EXTRA["akey"],
                                     walls, HEAD, CLIMB, bnames, caves, n1, w1)
            bvals = (fv, gv)
            for v in list(fv.values()):
                kk = (blist[v // 4 - 1] if v >= 4 else "(no name)", v % 4)
                nb[kk] = nb.get(kk, 0) + 1
            for v in gv.values():
                kk = (blist[v // 4 - 1] if v >= 4 else "(no name)", "g%d" % (v % 4))
                nb[kk] = nb.get(kk, 0) + 1
            if BDUMP is not None:
                BDUMP.append((cid, n1, w1, W, mdl, fv, gv, blist, {k: kept_f[k] for k in kept_f if k in gv or any((k, z) in fv for z, _, _ in kept_f[k])}))
        r0, c0, h, wd, data, amaps, ts, bs, alist, zs, qs, gs, vs, vg = encode(W, kept_f, free, [q for L in lifts for q in (L[0], L[2])] + gextra,
                                                                      tags, masks, fareas, wets, gmask, bvals)
        total += len(data)
        nm = names.get(used[0], "fdid %d" % used[0]) if used else "?"
        total += len(gs) + len(vs) + len(vg)
        kept.append({"n": n1 - r0 * RES, "w": w1 - c0 * RES, "h": h, "wd": wd, "data": data, "maps": amaps, "t": ts, "b": bs, "ar": alist, "z": zs, "q": qs, "gw": gs, "bf": vs, "bg": vg, "bn": blist,
                     "steps": [((k1 // W) - r0, (k1 % W) - c0, z1, (k2 // W) - r0, (k2 % W) - c0, z2)
                               for k1, z1, k2, z2 in slinks],
                     "lifts": [((k1 // W) - r0, (k1 % W) - c0, z1, (k2 // W) - r0, (k2 % W) - c0, z2)
                               for k1, z1, k2, z2 in lifts],
                     "name": nm.rsplit("/", 1)[-1].replace(".wmo", ""), "floors": floors, "kept": kept_f,
                     "H": H, "W": W, "cells": len(kept_f), "walked": walked, "big": big,
                     "multi": sum(1 for k in kept_f if len(kept_f[k]) > 1 or free[k])})
        for k, fl in kept_f.items():                       # base-grid cells crossed by a walkable floor
            if any(not iso for _, _, iso in fl):
                r, cc = divmod(k, W)
                bridges.add((int((TOPO - (n1 - (r + 0.5) * RES)) // (TILE / 32)),
                             int((TOPO - (w1 - (cc + 0.5) * RES)) // (TILE / 32))))
        if (gi + 1) % 200 == 0:
            print("  %d/%d areas, %d kept, %.0f s" % (gi + 1, len(groups), len(kept), time.time() - t0))
    say("  kept %d areas (%d KB of floor data, %d cells, %d groups reached on foot, %d big ones not), %.0f s"
        % (len(kept), total // 1024, sum(a["cells"] for a in kept), sum(a["walked"] for a in kept),
           sum(a["big"] for a in kept), time.time() - t0))
    say("  %d lifts found" % nlifts)
    say("  evidence: %d upper floors kept because someone or a quest object stands there (%d steep steps), %d left out (no way down)"
        % (nevid[0], nevid[2], nevid[1]))
    say("  %d floor spots have a wall on at least one side" % nwalled)
    say("  ground walls: %d ground spots with a wall, %d areas kept for their ground walls only (single-story)" % (ngw[1], ngw[0]))
    # a link one area's walls cut but another area's walk keeps (areas overlap: a small building's
    # box inside a city's, which sees only its own walls) stays: a missed cut costs a line through a
    # wall, a wrong one can cut a city off
    cuts_out, vetoed = {}, 0
    for (R, C), m_ in cuts.items():
        for d in range(8):
            if m_ >> d & 1:
                dr, dc = GDIRS[d]
                if cut_seen.get(((R, C), (R + dr, C + dc))) or cut_seen.get(((R + dr, C + dc), (R, C))):
                    m_ &= ~(1 << d)
                    vetoed += 1
        if m_:
            cuts_out[(R, C)] = m_
    if CUTS:
        say("  %d links of the 16.7-yard ground grid cut by walls (%d cells; %d link ends kept because another area's walk crosses there)"
            % (ngw[2], len(cuts_out), vetoed))
    CUT_LOG.append((cid, cuts_out))
    say("  %d floor spots are under water or another liquid (%.1f+ yd deep)" % (nwet, WET_MIN))
    if nb:
        say("  building floors (ground = plain ground inside): name: ground spots, ground floor, upstairs, basement floor spots")
        for nm in sorted({n_ for n_, _ in nb}, key=lambda n_: -sum(v for (m_, _), v in nb.items() if m_ == n_)):
            say("    %s: %d, %d, %d, %d" % (nm, sum(nb.get((nm, "g%d" % q), 0) for q in (1, 2, 3)), nb.get((nm, 1), 0), nb.get((nm, 2), 0), nb.get((nm, 3), 0)))
        say("    names not used (they name the land or a city's quarter): %s" % ", ".join(sorted(bnames.refused)) if bnames else "")
    if maps:
        nk = sum(sum(len(v) for v in a["kept"].values()) for a in kept)
        say("  map tags: %d of %d kept floors tagged; most floors per map:" % (sum(tag_count.values()), nk))
        for t, n in sorted(tag_count.items(), key=lambda x: -x[1])[:25]:
            say("    map %d %s: %d floors" % (t, maps.name(t), n))
        say("  box axes check: %d of %d spots inside a box as (north, west), %d swapped"
            % (maps.axis[0], maps.axis_n, maps.axis[1]))
        maps.axis, maps.axis_n = [0, 0], 0
        say("  place names: %d names on %d floors" % (len(used_areas), sum(used_areas.values())))
        for ar in kept:
            if 1458 in (ar["maps"] or []) or len(ar["ar"]) >= 6:
                say("    names in %s (maps %s): %s" % (ar["name"], ",".join(str(m) for m in ar["maps"]), ", ".join(ar["ar"])))
    for ar in kept:
        for r1, c1, z1, r2, c2, z2 in ar["lifts"]:
            say("    lift in %s: bottom %.0f, %.0f at height %.0f -> top %.0f, %.0f at %s"
                % (ar["name"], ar["n"] - (r1 + 0.5) * RES, ar["w"] - (c1 + 0.5) * RES, z1,
                   ar["n"] - (r2 + 0.5) * RES, ar["w"] - (c2 + 0.5) * RES, "ground" if z2 is None else "%.0f" % z2))
    say("  %d ground-grid cells have a walkable floor in them (bridges over water count as land there)" % len(bridges))
    return kept, bridges


BDUMP = None                    # --bdump FILE: every building floor found, pickled (for checking)


def ground_areas(c, tiles, cid):
    """{area id: [(x, y), ...]} of the ground itself on a continent (the land's own names aren't a building's)."""
    import gen_places
    return gen_places.chunk_areas(c, tiles, cid)


def write_lua(path, cid, version, areas, bridges, cuts=None):
    lines = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_floors.py from client %s (local CASC)." % version,
             "-- Floors the ground grid can't describe (upper floors, bridges, undergrounds), per area.",
             "-- n/w = north/west edge (yards) of the area's box, h/wd = rows/columns of %g-yard cells." % RES,
             "-- d, cell by cell, row by row: 0,r = this and the next r cells use the ground grid;",
             "-- n (1-127, +128 = ground below is also free) then n floors of 2 bytes, LE: low 14 bits",
             "-- height*2+8192, +16384 = not reached on foot (lift/portal place), +32768 = door to the ground.",
             "-- m = the game maps (uiMapID) of the floors, t = which map each floor is on, floor by floor in the",
             "-- order of d, as pairs (count, index into m; 0 = not known). From UiMapAssignment / WMOAreaTable.",
             "-- ar = the place names the game shows on the floors (subzones, from WMOAreaTable / AreaTable),",
             "-- z = which name each floor has, coded like t.",
             "-- q = how deep each floor is under water or another liquid, pairs (count, quarter yards; 0 = dry).",
             "-- st = steep steps, 6 numbers each (row, col, height of a floor, row, col, height of the next):",
             "-- stairs too steep for the usual rule, on the way to a floor where someone you talk to or a quest",
             "-- object stands (they are walked like any step).",
             "-- gw = the ground's walls over the whole box, cell by cell, pairs (count, mask): bits 1, 2, 4, 8 =",
             "-- a wall on the side to row-1, row+1, col-1, col+1 (as b), 16 = ground you can't stand on (a plain",
             "-- cell: a hole, a low roof). Cells with floors and free ground below have the wall bits of that ground.",
             "-- bf = building floors: pairs (count, value), floor by floor in the order of d; bg = the same for the",
             "-- free ground of the cells that have any: value = kind + 4 x name; kind 0 = not in a building, 1 = ground floor, 2 = upstairs,",
             "-- 3 = basement; name = index into bn, the building's name (0 = none in the game data).",
             "-- ns.floorCells: ground-grid cells (row*2048+col, 4 bytes LE each) with a walkable floor in them.",
             "-- ns.groundCuts: ground-grid cells (4 bytes) and the links walls cut there (1 byte, bit d-1 = the",
             "-- link to NavTerrain's direction d: N, NE, E, SE, S, SW, W, NW), worked out on the 2-yard grid.",
             "local ADDON, ns = ...", "if not ns then return end",
             "ns.floors = ns.floors or {}",
             "ns.floors[%d] = {" % cid]
    for a in areas:
        lifts = ""
        if a["lifts"]:
            lifts = ", lifts = {%s}" % ",".join("%d,%d,%.1f,%d,%d,%s" % (r1, c1, z1, r2, c2, "false" if z2 is None else "%.1f" % z2)
                                               for r1, c1, z1, r2, c2, z2 in a["lifts"])
        if a.get("maps"):
            lifts += ", m = {%s}, t = %s" % (",".join(str(m) for m in a["maps"]), gt.lua_bytes(a["t"]))
        if a.get("b"):
            lifts += ", b = %s" % gt.lua_bytes(a["b"])
        if a.get("z"):
            lifts += ", ar = {%s}, z = %s" % (",".join(gt.lua_bytes(x.encode("utf-8")) for x in a["ar"]), gt.lua_bytes(a["z"]))
        if a.get("q"):
            lifts += ", q = %s" % gt.lua_bytes(a["q"])
        if a.get("gw") and any(a["gw"][1::2]):
            lifts += ", gw = %s" % gt.lua_bytes(a["gw"])
        if a.get("bf") or a.get("bg"):
            if a["bn"]:
                lifts += ", bn = {%s}" % ",".join(gt.lua_bytes(x.encode("utf-8")) for x in a["bn"])
            for k_ in ("bf", "bg"):
                if a[k_]:
                    lifts += ", %s = %s" % (k_, gt.lua_bytes(a[k_]))
        if a.get("steps"):
            lifts += ", st = {%s}" % ",".join("%d,%d,%.1f,%d,%d,%.1f" % L for L in a["steps"])
        lines.append("\t{ n = %.1f, w = %.1f, h = %d, wd = %d, name = %s, d = %s%s },"
                     % (a["n"], a["w"], a["h"], a["wd"], gt.lua_bytes(a["name"].encode("ascii", "replace")),
                        gt.lua_bytes(a["data"]), lifts))
    lines.append("}")
    keys = sorted(r * 2048 + c for r, c in bridges if 0 <= r < 2048 and 0 <= c < 2048)
    lines.append("ns.floorCells = ns.floorCells or {}")
    lines.append("ns.floorCells[%d] = %s" % (cid, gt.lua_bytes(b"".join(struct.pack("<I", k) for k in keys))))
    if cuts:
        lines.append("ns.groundCuts = ns.groundCuts or {}")
        lines.append("ns.groundCuts[%d] = %s" % (cid, gt.lua_bytes(b"".join(struct.pack("<IB", r * 2048 + c, m) for (r, c), m in sorted(cuts.items())))))
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lines) + "\n")


def main():
    global STAIR, DUMP
    ap = argparse.ArgumentParser()
    ap.add_argument("--wow", default=pt.DEFAULT_WOW)
    ap.add_argument("--product")
    ap.add_argument("--map", type=int, choices=(0, 1))
    ap.add_argument("--only", type=float, nargs=2, metavar=("NORTH", "WEST"))
    ap.add_argument("--pictures", type=int, default=6, help="pictures of the N largest areas per continent")
    ap.add_argument("--stair", type=float, help="most height change between two floors off the ground (default %.1f)" % STAIR)
    ap.add_argument("--dump", action="store_true", help="with --only: list every floor around that spot")
    ap.add_argument("--no-evidence", action="store_true", help="don't use the known NPC and quest object heights")
    ap.add_argument("--out", help="folder for the output (default out)")
    ap.add_argument("--no-cuts", action="store_true", help="don't work out the ground grid links walls cut")
    ap.add_argument("--no-buildings", action="store_true", help="leave out which floors are a building's ground floor, upstairs, basement")
    ap.add_argument("--bdump", help="write every building floor found to this file (pickle)")
    a = ap.parse_args()
    global BUILDINGS, BDUMP
    if a.no_buildings:
        BUILDINGS = False
    if a.bdump:
        BDUMP = []
    global EVIDENCE, OUT
    if a.no_evidence:
        EVIDENCE = False
    global CUTS
    if a.no_cuts:
        CUTS = False
    if a.out:
        OUT = os.path.abspath(a.out)
    if a.stair:
        STAIR = a.stair
    if a.dump and a.only:
        DUMP = tuple(a.only)
    os.makedirs(OUT, exist_ok=True)
    pt.out_lines = log
    say("OpenMap NavKit gen_floors (Python %s)" % sys.version.split()[0])
    c = pt.open_client(a.wow, a.product)
    names = pw.names()
    maps = MapTags(c.versao)
    for cid in ((a.map,) if a.map is not None else (0, 1)):
        areas, bridges = continent(c, cid, names, a.only, maps if maps.ok else None)
        big = sorted(areas, key=lambda x: -x["cells"])[:a.pictures]
        for i, ar in enumerate(big):
            p = os.path.join(OUT, "floors_%d_%s.png" % (cid, ar["name"]))
            picture(p, ar["H"], ar["W"], ar["floors"], ar["kept"])
            say("  picture: %s (%d x %d yd box, %d floor cells, %d stacked)"
                % (os.path.basename(p), ar["wd"] * RES, ar["h"] * RES, ar["cells"], ar["multi"]))
        if not a.only:
            write_lua(os.path.join(OUT, "Floors%d.lua" % cid), cid, c.versao, areas, bridges, dict(CUT_LOG[-1][1]) if CUT_LOG else None)
            say("  wrote out\\Floors%d.lua (%d KB)" % (cid, os.path.getsize(os.path.join(OUT, "Floors%d.lua" % cid)) // 1024))
    if a.bdump:
        import pickle
        with open(a.bdump, "wb") as fh:
            pickle.dump(BDUMP, fh)
    with open(os.path.join(OUT, "gen_floors_output.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(log) + "\n")


if __name__ == "__main__":
    try:
        main()
    except BaseException as e:
        if isinstance(e, SystemExit) and e.code in (None, 0):
            raise
        import traceback
        say("STOPPED: %r" % e)
        say(traceback.format_exc())
        os.makedirs(OUT, exist_ok=True)
        with open(os.path.join(OUT, "gen_floors_output.txt"), "w", encoding="utf-8") as fh:
            fh.write("\n".join(log) + "\n")
        sys.exit(1)
