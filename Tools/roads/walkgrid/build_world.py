"""Join gen_world.py's blocks into one continent's walk grid and write the add-on data.

    py build_world.py <dir from gen_world> [--jobs 8] [--lifts lifts_old.txt] [--lua <path>]

Same steps as build_hpa.py (the prototype), done with arrays so a whole continent fits:
keep big pieces and pieces where someone stands, lifts, order each cell's nodes (ground first,
then highest), 32x32-cell clusters, their regions, entrances, the costs between entrances (worker
processes), and the packed per-cluster data:

cell runs: one byte per run, sym * 25 + (run - 1); sym 0 none, 1..8 one node (1 + wet*4 + E*2 + S,
E / S = linked to the next cell's node 0), 9 stacked or split (record follows in the record string).
record: count byte, then per node a flag byte (bits 0-3: the 2-yd columns it covers, 15 = all;
bit 4 wet; bit 5 long masks; bit 6 long height), height (node 0 and long: int16 quarter yards;
else int8 half yards from the node before), masks (short: E low nibble, S high nibble; long: E, S).
abstract: varint count; per entrance: local id (2 bytes LE: (row * 32 + col) * 8 + k), region byte,
varint piece; flag byte (1 = two cost lists); per pair in one region: varint 0 none / 1 + yards.
"""
import argparse
import base64
import glob
import heapq
import math
import os
import re
import struct
import time
import zlib
from collections import defaultdict

import numpy as np

from road_patches import patches

HERE = os.path.dirname(os.path.abspath(__file__))
SPOTS = os.path.join(HERE, "..", "..", "..", "OnMyWayGPS", "Data")
BIG = 2000
CL = 32
SPREAD = 16
ROAD = 0.25                      # entrance costs count road steps like Prefer Roads: Strong
DROP_MIN, DROP_MAX = 2.0, 50.0   # (a ledge you can step off; higher falls may kill)
SWIM = (1.5, 25.0)
LIFT_COST = 150.0
TRAIL_ROAD = 3.0                 # yd: a traced path is road on the cells whose middle lies this near its line (narrow_trails)
TRAIL_SEE = 14.0                 # ... and the rest of its band goes only where the lines within this many yd
TRAIL_SPAN = float(os.environ.get("WG_SPAN", 270))      # lie around it this many degrees: inside rings. (165, bends too,
#                                  and 0, everywhere, made some traced paths worse: HANDOVER 136)
KEEP_NEAR = 6.0                  # yd: (batch D) in a notroad.txt 'keep near trails only' box, road farther than this from a trails.txt line goes
ORTH, DIAG = 4.0, 4.0 * math.sqrt(2)


def log(*a):
    print(*a, flush=True)


def spots(cid):
    out = []
    for fn in ("NpcHeights.lua", "ObjectHeights.lua"):
        t = open(os.path.join(SPOTS, fn), encoding="utf-8").read()
        a = t.index("[%d] = {" % cid)
        b = t.index("}", a)
        v = [float(x) for x in re.findall(r"-?\d+\.?\d*", t[a + 7:b])]
        out += [(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v) - 2, 3)]
    return out


CLIMB_RISE = 14.0        # yd: highest hard climb (climbs)
CLIMB_DEG = 68.0         # steepest one, end to end
CLIMB_CELLS = 3          # its ends are at most this many cells apart
CLIMB_TRY = 12           # candidates checked per pair of pieces
DIVE = 40.0              # yd: a floor under water this far down is joined to the surface over it


def climbs(cid, A, piece, joined, HC, WC, N1, W1):
    """Hard climbs: a hilltop or ledge with no walkable way to it (all round it is ground a little too steep to walk)
    is joined to the rest at its easiest spot, so that a route goes to that spot; the add-on draws the climb dotted.
    One link per piece (the cheapest tree over the pieces in joined). -> [(node, node)]"""
    main = int(np.bincount(piece).argmax())
    cell = A["key"] // 64
    ok = np.isin(piece, np.array(sorted(joined), np.int64)) & ((A["ter"] >= 0.5) | A["wet"].astype(bool))
    st = np.r_[0, np.nonzero(np.diff(cell))[0] + 1]
    zt = np.repeat(np.maximum.reduceat(A["z"].astype(np.float64), st), np.diff(np.r_[st, len(cell)]))
    # (open ground only: not ground buried under a city)
    pm = np.bincount(piece, minlength=len(piece))
    tp = np.bincount(piece, weights=(A["z"] >= zt - 0.1), minlength=len(piece))
    small = np.flatnonzero(ok & (piece != main) & ((tp[piece] >= 0.8 * pm[piece]) | (pm[piece] < BIG)))
    wet = A["wet"].astype(bool)
    z = A["z"].astype(np.float64)
    rows = []
    for dr in range(-CLIMB_CELLS, CLIMB_CELLS + 1):
        for dc in range(-CLIMB_CELLS, CLIMB_CELLS + 1):
            want = cell[small] + dr * WC + dc
            lo = np.searchsorted(cell, want)
            for k in range(6):
                j = np.minimum(lo + k, len(cell) - 1)
                q = (cell[j] == want) & ok[j] & (piece[j] != piece[small])
                if not q.any():
                    continue
                u, v = small[q], j[q]
                dz = np.abs(z[u] - z[v])
                dist = 4 * math.hypot(dr, dc)
                if dr == 0 and dc == 0:
                    up = np.where(z[u] > z[v], u, v)
                    k2 = wet[up] & (dz >= 1.5) & (dz <= DIVE)
                    cost = dz + 1
                else:
                    deg = np.degrees(np.arctan2(dz, dist))
                    k2 = (dz <= CLIMB_RISE) & (deg <= CLIMB_DEG)
                    cost = dz * (1 + np.maximum(0, deg - 50) / 10) + 0.3 * dist
                rows.append(np.stack([cost[k2], u[k2], v[k2]], 1))
    R = np.concatenate(rows) if rows else np.zeros((0, 3))
    if not len(R):
        return []
    u, v = R[:, 1].astype(np.int64), R[:, 2].astype(np.int64)
    a, b = np.minimum(piece[u], piece[v]), np.maximum(piece[u], piece[v])
    o = np.lexsort((R[:, 0], b, a))
    R, u, v, a, b = R[o], u[o], v[o], a[o], b[o]
    new = np.r_[True, (a[1:] != a[:-1]) | (b[1:] != b[:-1])]
    s0 = np.flatnonzero(new)
    rank = np.arange(len(a)) - np.repeat(s0, np.diff(np.r_[s0, len(a)]))
    k = rank < CLIMB_TRY
    R, u, v = R[k], u[k], v[k]
    # the ground runs from one end to the other without a gap or a higher edge between
    cwd = os.getcwd()
    import gen_world
    g = gen_world.g
    client = g.pt.open_client(g.pt.DEFAULT_WOW, None)
    os.chdir(cwd)
    ground = g.GroundFine(client, gen_world.continent_box(client, cid)[0])
    xy = lambda i: (N1 - (cell[i] // WC + 0.5) * 4, W1 - (cell[i] % WC + 0.5) * 4)
    (ux, uy), (vx, vy) = xy(u), xy(v)
    n = 16
    t = (np.arange(n) + 0.5)[None, :] / n
    lx, ly = ux[:, None] * (1 - t) + vx[:, None] * t, uy[:, None] * (1 - t) + vy[:, None] * t
    H = ground.heights(lx, ly)
    lo, hi = np.minimum(z[u], z[v])[:, None], np.maximum(z[u], z[v])[:, None]
    # (and it is steepness that parts them, not a wall or a fence on gentle ground)
    good = ((np.isfinite(H) & (H >= lo - 3) & (H <= hi + 3)).all(1) & ground.steep(lx, ly).any(1)) | (cell[u] == cell[v])
    R, u, v = R[good], u[good], v[good]
    par = {}

    def root(p):
        while par.setdefault(p, p) != p:
            p = par[p]
        return p
    out, used = [], set()
    for i in np.argsort(R[:, 0], kind="stable").tolist():
        x, y = int(u[i]), int(v[i])
        p, q = root(int(piece[x])), root(int(piece[y]))
        if p != q and x not in used and y not in used:
            par[p] = q
            used.update((x, y))
            out.append((x, y))
    return out


def labels(n, a, b):
    """connected parts over links a-b: label = smallest index (min propagation + pointer jumping)."""
    lab = np.arange(n, dtype=np.int64)
    for it in range(200):
        la, lb = lab[a], lab[b]
        m = np.minimum(la, lb)
        old = lab.copy()
        np.minimum.at(lab, la, m)
        np.minimum.at(lab, lb, m)
        while True:
            nl = lab[lab]
            if np.array_equal(nl, lab):
                break
            lab = nl
        if np.array_equal(old, lab):
            break
    return lab


def travel_spots(cid):
    """flight masters, docks, tram doors, portals: (x, y, z) from the add-on's Data\Travel.lua."""
    t = open(os.path.join(SPOTS, "Travel.lua"), encoding="utf-8").read()
    out = []
    for m in re.finditer(r"c = (\d+), x = (-?[\d.]+), y = (-?[\d.]+), z = (-?[\d.]+)", t):
        if int(m.group(1)) == cid:
            out.append((float(m.group(2)), float(m.group(3)), float(m.group(4))))
    return out


def varint(v, out):
    v = int(v)
    while v >= 128:
        out.append(128 | (v & 127))
        v >>= 7
    out.append(v)


# ------------------------------------------------------------------ per-cluster work (worker processes)
def cluster_work(job):
    """job: (ci, gids (sorted), z, wet, qm, E masks, S masks, local orth pairs, lift pairs (local),
    abstract local indices, region per node, piece per node, wet cluster, R0, C0, hcl, wcl, WC)
    -> (ci, symbol bytes, record bytes, abstract bytes)."""
    (ci, gid, z, wet, qm, em, sm, pa, pb, la, lb, absl, reg, piece, wetc, R0, C0, hcl, wcl, WC, partners) = job
    n = len(gid)
    adj = [[] for _ in range(n)]
    for x, y in zip(pa.tolist(), pb.tolist()):
        adj[x].append(y)
        adj[y].append(x)
    lift = [[] for _ in range(n)]
    for x, y in zip(la.tolist(), lb.tolist()):
        lift[x].append(y)
        lift[y].append(x)
    cell = (gid // 8).tolist()

    def nbrs(u):
        out = [(v, ORTH) for v in adj[u]]
        via = {}
        for m in adj[u]:
            d1 = cell[m] - cell[u]
            for v in adj[m]:
                d2 = cell[v] - cell[m]
                if d2 != d1 and d2 != -d1:
                    via.setdefault(v, set()).add(d1)
        for v, s_ in via.items():
            if len(s_) >= 2:
                out.append((v, DIAG))
        for v in lift[u]:
            out.append((v, -1.0))
        return out
    absl = absl.tolist()
    costs = {}
    for mode in ((0, 1) if wetc else (0,)):
        for s in absl:
            want = set(x for x in absl if x != s and reg[x] == reg[s])
            if not want:
                continue
            dist = {s: 0.0}
            h = [(0.0, s)]
            while h and want:
                dd, u = heapq.heappop(h)
                if dd > dist[u]:
                    continue
                if u in want:
                    costs[(mode, s, u)] = dd
                    want.discard(u)
                for v, ln in nbrs(u):
                    if ln < 0:
                        c = LIFT_COST
                    elif wet[u] or wet[v]:
                        c = ln * SWIM[mode]
                    else:
                        ru, rv = qm[u] >= 256, qm[v] >= 256          # (road: Prefer Roads' Strong cost)
                        c = ln * (ROAD if (ru and rv) else ((1 + ROAD) / 2 if (ru or rv) else 1.0))
                    nd = dd + c
                    if nd < dist.get(v, 1e18):
                        dist[v] = nd
                        heapq.heappush(h, (nd, v))
    # cells of the cluster
    byc = defaultdict(list)
    for i, cc in enumerate(cell):
        byc[cc].append(i)
    syms, rec = [], bytearray()
    for lr in range(hcl):
        for lc in range(wcl):
            cc = (R0 + lr) * WC + C0 + lc
            L = byc.get(cc)
            if not L:
                syms.append(0)
                continue
            L.sort(key=lambda i: gid[i])
            # (a cell with one of its four 2-yd columns missing keeps its record: a straight line may not cross it there)
            if len(L) == 1 and em[L[0]] in (0, 1) and sm[L[0]] in (0, 1) and qm[L[0]] & 15 == 15:
                u = L[0]
                syms.append(1 + (8 if qm[u] >= 256 else 0) + (4 if wet[u] else 0) + (2 if em[u] else 0) + (1 if sm[u] else 0))
                continue
            syms.append(17)
            rec.append(len(L))
            zprev = None
            for i in L:
                fl = int(qm[i]) & 15
                if qm[i] >= 256:
                    fl |= 128
                if wet[i]:
                    fl |= 16
                short = em[i] < 16 and sm[i] < 16
                if not short:
                    fl |= 32
                dz = None if zprev is None else int(round((z[i] - zprev) * 2))
                longz = zprev is None or not (-127 <= dz <= 127)
                if longz and zprev is not None:
                    fl |= 64
                rec.append(fl)
                if longz:
                    rec += struct.pack("<h", max(-32768, min(32767, int(round(z[i] * 4)))))
                    zprev = round(z[i] * 4) / 4
                else:
                    rec += struct.pack("<b", dz)
                    zprev = zprev + dz / 2
                if short:
                    rec.append(int(em[i]) | (int(sm[i]) << 4))
                else:
                    rec += bytes([int(em[i]), int(sm[i])])
    rl = bytearray()
    i = 0
    while i < len(syms):
        j = i
        while j < len(syms) and syms[j] == syms[i] and j - i < 14:
            j += 1
        rl.append(syms[i] * 14 + (j - i - 1))
        i = j
    ab = bytearray()
    varint(len(absl), ab)
    regs = {}
    for u in absl:
        cc = cell[u]
        lr, lc = cc // WC - R0, cc % WC - C0
        ab += struct.pack("<H", (lr * CL + lc) * 8 + int(gid[u] % 8))
        ab.append(regs.setdefault(int(reg[u]), len(regs)) % 256)
        varint(int(piece[u]), ab)
        # flags (1 wet, 2 road) and the entrances across the border it joins: direction (0 E, 1 W,
        # 2 S, 3 N) and their local id in that cluster
        ab.append((1 if wet[u] else 0) | (2 if qm[u] >= 256 else 0))
        pl = partners.get(int(gid[u]), [])
        ab.append(len(pl))
        for dr_, lid in pl:
            ab.append(dr_)
            ab += struct.pack("<H", lid)
    modes = (0, 1) if wetc else (0,)
    ab.append(1 if len(modes) == 2 else 0)
    for mode in modes:
        for x in range(len(absl)):
            for y in range(x + 1, len(absl)):
                if reg[absl[x]] == reg[absl[y]]:
                    c_ = costs.get((mode, absl[x], absl[y]))
                    varint(0 if c_ is None else 1 + int(round(c_)), ab)
    return ci, bytes(rl), bytes(rec), bytes(ab), len(costs)


def trail_cells(cid, N1, W1):
    """cells within 8 yd of a hand-drawn line (trails.txt)"""
    cwd = os.getcwd()
    import gen_world
    os.chdir(cwd)       # (its tools work from their own folder)
    out = set()
    for pts in gen_world.trail_lines(cid) + gen_world.trail_lines(cid, "bridges.txt"):
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            m = int(math.hypot(bx - ax, by - ay) / 2) + 1
            for i in range(m + 1):
                R = int((N1 - ax - (bx - ax) * i / m) / 4)
                C = int((W1 - ay - (by - ay) * i / m) / 4)
                out.update((R + p, C + q) for p in (-2, -1, 0, 1, 2) for q in (-2, -1, 0, 1, 2))
    return out


def narrow_trails(cid, road, paint, rc, ea, eb, N1, W1, WC):
    """gen_world.py marks a band of about 12 yd along every trails.txt line, so a traced ring filled up and routes cut
    through it. Here the band inside rings (TRAIL_SPAN) shrinks to the cells whose middle lies within TRAIL_ROAD of
    the line. Where two cells the line runs through have no link (a wall, a step, a prop on the way), the cheapest way round inside the old
    band stays road too. Road paint, decks and bridges.txt stay as they are; no road is added, nothing walkable
    changes. rc: the nodes' cells (sorted), ea, eb: the links."""
    cwd = os.getcwd()
    import gen_world
    os.chdir(cwd)
    m = road[ea] & road[eb]
    adj = {}
    for u, v in zip(ea[m].tolist(), eb[m].tolist()):
        adj.setdefault(u, []).append(v)
        adj.setdefault(v, []).append(u)
    at = {}
    for u in np.nonzero(road)[0].tolist():
        at.setdefault(int(rc[u]), []).append(u)
    keepc, keepn = set(), set()
    samples = {}
    ways = lost = 0
    for pts in gen_world.trail_lines(cid):
        chain, near = [], set()
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            k = int(math.hypot(bx - ax, by - ay) * 2) + 1
            for i in range(k + 1):
                x, y = ax + (bx - ax) * i / k, ay + (by - ay) * i / k
                R, C = int((N1 - x) / 4), int((W1 - y) / 4)
                samples.setdefault((R // 4, C // 4), set()).add((round(x), round(y)))
                if not chain or chain[-1] != R * WC + C:
                    chain.append(R * WC + C)
                for r in (R - 1, R, R + 1):
                    for c in (C - 1, C, C + 1):
                        if math.hypot(N1 - (r + 0.5) * 4 - x, W1 - (c + 0.5) * 4 - y) <= TRAIL_ROAD:
                            near.add(r * WC + c)
        keepc |= near
        for i in range(len(chain) - 1):
            a, b = at.get(chain[i], []), set(at.get(chain[i + 1], []))
            if not a or any(v in b for u in a for v in adj.get(u, ())):
                continue
            goal = {u for cc in chain[i + 1:i + 9] if cc != chain[i] for u in at.get(cc, [])}
            R0, C0 = chain[i] // WC, chain[i] % WC
            D, back, H, end = {u: 0.0 for u in a}, {}, [(0.0, u) for u in a], None
            heapq.heapify(H)
            while H:
                d, u = heapq.heappop(H)
                if d > D[u]:
                    continue
                if u in goal:
                    end = u
                    break
                for v in adj.get(u, ()):
                    cv = int(rc[v])
                    if abs(cv // WC - R0) > 8 or abs(cv % WC - C0) > 8:
                        continue
                    nd = d + (1.0 if cv in near else 2.0)
                    if nd < D.get(v, 1e18):
                        D[v], back[v] = nd, u
                        heapq.heappush(H, (nd, v))
            if end is None:
                lost += 1
                continue
            ways += 1
            while end is not None:
                keepn.add(end)
                end = back.get(end)
    out = road.copy()
    only = np.nonzero(road & ~paint)[0]
    around = {}
    def inside(cell):
        if cell not in around:
            R, C = cell // WC, cell % WC
            cx, cy = N1 - (R + 0.5) * 4, W1 - (C + 0.5) * 4
            an = sorted(math.atan2(y - cy, x - cx) for r in range(R // 4 - 1, R // 4 + 2) for c in range(C // 4 - 1, C // 4 + 2)
                        for x, y in samples.get((r, c), ()) if math.hypot(x - cx, y - cy) <= TRAIL_SEE)
            gap = max([b - a_ for a_, b in zip(an, an[1:])] + [an[0] + 2 * math.pi - an[-1]]) if an else 7
            around[cell] = 360 - math.degrees(gap) >= TRAIL_SPAN
        return around[cell]
    drop = [u for u in only.tolist() if int(rc[u]) not in keepc and u not in keepn and inside(int(rc[u]))]
    out[np.array(drop, np.int64)] = False
    log("traced paths narrowed: %d of %d road nodes only traced, %d dropped; ways round kept %d, none found %d" % (
        len(only), int(road.sum()), len(drop), ways, lost))
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--jobs", type=int, default=8)
    ap.add_argument("--lifts", default=os.path.join(HERE, "lifts_old.txt"))
    ap.add_argument("--lua", default=None)
    ap.add_argument("--elevators", default=os.path.join(HERE, "elevators.txt"))
    a = ap.parse_args()
    t0 = time.time()
    meta = np.load(os.path.join(a.dir, "meta.npz"))
    N0, N1, W0, W1 = [float(v) for v in meta["box"]]
    HC, WC, cid = int(meta["HC"]), int(meta["WC"]), int(meta["cid"])
    parts = {k: [] for k in ("key", "z", "zmax", "n", "wet", "ter", "qm", "road", "roadt")}
    RW = []
    EL, DL, SL, ns_ = [], [], [], 0
    for f in sorted(glob.glob(os.path.join(a.dir, "blocks", "b_*.npz"))):
        d = np.load(f)
        if "key" not in d.files:
            continue
        for k in parts:
            parts[k].append(d[k])
        EL.append(d["E"])
        if "rwalls" in d.files:
            RW.append(d["rwalls"])
        if "S" in d.files and len(d["S"]):
            s_ = d["S"].copy()
            m_ = int(max(s_[:, 1].max(), s_[s_[:, 2] == 3, 0].max(initial=0))) + 1
            s_[:, 1] += ns_
            s_[s_[:, 2] == 3, 0] += ns_
            SL.append(s_)
            ns_ += m_
        DL.append(d["D"] if "D" in d.files else np.zeros((0, 2), np.int64))
    A = {k: np.concatenate(v) for k, v in parts.items()}
    o = np.argsort(A["key"])
    A = {k: v[o] for k, v in A.items()}
    key = A["key"]
    n = len(key)
    E = np.unique(np.concatenate(EL), axis=0)
    ia = np.searchsorted(key, E[:, 0])
    ib = np.searchsorted(key, E[:, 1])
    ok = (ia < n) & (ib < n)
    ok[ok] &= (key[ia[ok]] == E[ok, 0]) & (key[ib[ok]] == E[ok, 1])
    ia, ib = ia[ok], ib[ok]
    log("map %d: %d nodes, %d links (%.0fs)" % (cid, n, len(ia), time.time() - t0))
    cellof = key // 64
    first = np.searchsorted(cellof, np.arange(HC * WC, dtype=np.int64)) if HC * WC < 60_000_000 else None

    def cell_nodes(x, y):
        R, C = int((N1 - x) / 4), int((W1 - y) / 4)
        c = R * WC + C
        lo = np.searchsorted(cellof, c)
        hi = np.searchsorted(cellof, c, side="right")
        return range(lo, hi)

    def near(x, y, zz):
        best = None
        R0_, C0_ = int((N1 - x) / 4), int((W1 - y) / 4)
        for dr in range(-3, 4):
            for dc in range(-3, 4):
                cc = (R0_ + dr) * WC + C0_ + dc
                lo = np.searchsorted(cellof, cc)
                hi = np.searchsorted(cellof, cc, side="right")
                for i in range(lo, hi):
                    if zz is None:
                        s = (0 if A["ter"][i] >= 0.5 else 50) + abs(dr) + abs(dc)
                    else:
                        s = abs(A["z"][i] - zz) + 0.5 * (abs(dr) + abs(dc))
                    if best is None or s < best[0]:
                        best = (s, i)
        return best
    lifts = []
    for line in open(a.lifts):
        v = line.split()
        if len(v) < 7 or int(v[0]) != cid:
            continue
        xb, yb, zb, xt, yt = map(float, v[1:6])
        zt = None if v[6] in ("false", "nil") else float(v[6])
        b, t = near(xb, yb, zb), near(xt, yt, zt)
        if b and t and b[0] < 6 and t[0] < 6:
            lifts.append((b[1], t[1]))
        else:
            log("  lift %s: no landing (%s, %s)" % (line.strip(), b, t))
    # elevators from the server database (gen_elevators.py): the car's spot at the bottom and the top
    if a.elevators and os.path.exists(a.elevators):
        ne = 0
        for line in open(a.elevators, encoding="utf-8"):
            v = line.rstrip().split(chr(9))
            if len(v) < 7 or int(v[0]) != cid:
                continue
            x, y, lo, hi = float(v[2]), float(v[3]), float(v[5]), float(v[6])
            if hi - lo < 10:
                continue                                  # (doors and small plungers)
            b, t = near(x, y, lo), near(x, y, hi)
            if b and t and b[0] < 6 and t[0] < 6 and b[1] != t[1]:
                lifts.append((b[1], t[1]))
                ne += 1
            else:
                log("  elevator %s at %.0f, %.0f (%.0f to %.0f): no landing (%s, %s)" % (v[1], x, y, lo, hi, b, t))
        log("elevators %d" % ne)
    log("lifts %d" % len(lifts))
    la = np.array([p[0] for p in lifts], np.int64)
    lb = np.array([p[1] for p in lifts], np.int64)
    piece = labels(n, np.r_[ia, la], np.r_[ib, lb])
    size = np.bincount(piece, minlength=n)
    keepp = set(np.nonzero(size >= BIG)[0].tolist())
    nsp = 0
    # pieces someone can get to: the biggest, ones where someone stands (an NPC, a quest object),
    # ones with a flight master, dock, tram door or portal (Data\Travel.lua); the other kept pieces are
    # walled in (the Ruins of Lordaeron's outer yard) and the add-on doesn't let you pick spots there
    reach = {int(np.argmax(size))}
    for x, y, zz in spots(cid):
        for i in cell_nodes(x, y):
            if abs(A["z"][i] - zz) <= 4 or abs(A["zmax"][i] - zz) <= 2:
                if piece[i] not in keepp:
                    nsp += 1
                keepp.add(int(piece[i]))
                reach.add(int(piece[i]))
    for x, y, zz in travel_spots(cid):
        b = near(x, y, zz)
        if b and b[0] < 8:
            reach.add(int(piece[b[1]]))
    known = set(reach)
    # a piece you can drop into from one you can reach is reachable too (gen_walkgrid's drops: step
    # off an open edge onto a floor 2 to 50 yd lower, no wall in the way), until nothing changes
    DD = np.unique(np.concatenate(DL), axis=0) if DL else np.zeros((0, 2), np.int64)
    da = np.searchsorted(key, DD[:, 0]) if len(DD) else np.zeros(0, np.int64)
    db = np.searchsorted(key, DD[:, 1]) if len(DD) else np.zeros(0, np.int64)
    okd = (da < n) & (db < n)
    okd[okd] &= (key[da[okd]] == DD[okd, 0]) & (key[db[okd]] == DD[okd, 1])
    pa_, pb_ = piece[da[okd]], piece[db[okd]]
    cross_ = pa_ != pb_
    pairs = set(zip(pa_[cross_].tolist(), pb_[cross_].tolist()))
    # (only things that are surely out of reach count: a piece with water in it may be reached by
    # diving, and one whose edge to a reachable piece below is a steep but short ground slope, 8 yd
    # or less, may be scrambled up; those stay reachable)
    dzs = A["z"][da[okd]] - A["z"][db[okd]]
    terp = (A["ter"][da[okd]] >= 0.5) & (A["ter"][db[okd]] >= 0.5) & (dzs <= 8)
    up = set(zip(pa_[cross_ & terp].tolist(), pb_[cross_ & terp].tolist()))
    wetp = set(np.unique(piece[A["wet"].astype(bool)]).tolist())
    reach |= (wetp & keepp)
    # (the same over ground left out as too steep to walk: you may slide or drop down there, or find a
    # jump up. Nodes: piece p, a stretch of steep ground -1 - s, a column of it on a block's edge ("c", q))
    ways = defaultdict(set)
    if SL:
        S = np.concatenate(SL)
        fl = (S[:, 0] >= 0) & (S[:, 2] != 3)
        i_ = np.searchsorted(key, S[:, 0])
        real = fl & (i_ < n)
        real[real] &= key[i_[real]] == S[real, 0]
        rows = np.unique(np.column_stack([piece[i_[real]], S[real, 1:]]), axis=0)
        for p_, s_, w_ in rows.tolist():
            if p_ in keepp:
                if w_ != 2:
                    ways[p_].add(-1 - s_)
                if w_ != 1:
                    ways[-1 - s_].add(p_)
        for q_, s_, w_ in S[(S[:, 2] == 3) | (S[:, 0] < 0)].tolist():
            if w_ == 3:
                ways[-1 - q_].add(-1 - s_)
            else:
                ways[("c", q_)].add(-1 - s_)
                ways[-1 - s_].add(("c", q_))
    log("drops %d (%d piece pairs, %d short ground slopes)" % (okd.sum(), len(pairs), len(up)))
    for hi_p, lo_p in pairs:
        ways[hi_p].add(lo_p)
    for hi_p, lo_p in up:
        ways[lo_p].add(hi_p)
    todo = list(reach)
    while todo:
        for q_ in ways.get(todo.pop(), ()):
            if q_ not in reach:
                reach.add(q_)
                todo.append(q_)
    # hard climbs: only between pieces some way leads to (never into a walled-in one)
    cl = climbs(cid, A, piece, reach & keepp, HC, WC, N1, W1)
    if cl:
        ca_, cb_ = np.array([p[0] for p in cl], np.int64), np.array([p[1] for p in cl], np.int64)
        old = piece
        piece = labels(n, np.r_[ia, la, ca_], np.r_[ib, lb, cb_])
        for s_ in (keepp, reach, known):
            new_ = {int(p) for p in np.unique(piece[np.isin(old, np.array(sorted(q for q in s_ if isinstance(q, (int, np.integer)) and q >= 0), np.int64))])}
            s_.clear()
            s_ |= new_
        log("hard climbs %d: rise median %.1f, most %.1f yd" % (len(cl), np.median(np.abs(A["z"][ca_] - A["z"][cb_])), np.abs(A["z"][ca_] - A["z"][cb_]).max()))
        lset = set(la.tolist()) | set(lb.tolist())
        cl = [p for p in cl if p[0] not in lset and p[1] not in lset]
        ncl = len(cl)
        la = np.r_[la, np.array([p[0] for p in cl], np.int64)].astype(np.int64)
        lb = np.r_[lb, np.array([p[1] for p in cl], np.int64)].astype(np.int64)
    else:
        ncl = 0
    isclimb = np.r_[np.zeros(len(la) - ncl, bool), np.ones(ncl, bool)]
    keep = np.isin(piece, np.array(sorted(keepp), np.int64))
    log("kept %d of %d nodes in %d pieces (%d for a known spot) (%.0fs)" % (keep.sum(), n, len(keepp), nsp, time.time() - t0))
    # order in each cell: ground first, then highest, then biggest
    idx = np.nonzero(keep)[0]
    o = np.lexsort((-A["n"][idx], -A["z"][idx], A["ter"][idx] < 0.5, cellof[idx]))
    idx = idx[o]
    kc = cellof[idx]
    st = np.r_[0, np.nonzero(np.diff(kc))[0] + 1]
    pos = np.arange(len(idx)) - np.repeat(st, np.diff(np.r_[st, len(idx)]))
    # a cell holds 8 nodes. In a fuller one the ground's own node and the nodes some way leads to (of the main piece
    # first) stay before rock and roofs nobody gets to: by height alone the foot of a stair went (the house at
    # 1599,-4469 in Orgrimmar) and its upstairs was cut off
    full = np.repeat(np.diff(np.r_[st, len(idx)]) > 8, np.diff(np.r_[st, len(idx)]))
    if full.any():
        pn = piece[idx]
        can = np.isin(pn, np.array(sorted(q for q in reach if isinstance(q, (int, np.integer)) and q >= 0), np.int64))
        mainp = np.bincount(piece).argmax()
        o2 = np.lexsort((pos, pn != mainp, ~can, A["ter"][idx] < 0.5, kc))
        rank = np.empty(len(idx), np.int64)
        rank[o2] = np.arange(len(idx)) - np.repeat(st, np.diff(np.r_[st, len(idx)]))
        good = rank < 8
        log("cells with more than 8 nodes: %d; dropped %d nodes, %d of them some way leads to, %d on the main piece" % (
            len(np.unique(kc[full])), (~good).sum(), (~good & can).sum(), (~good & (pn == mainp)).sum()))
        idx, kc = idx[good], kc[good]
        st = np.r_[0, np.nonzero(np.diff(kc))[0] + 1]
        pos = np.arange(len(idx)) - np.repeat(st, np.diff(np.r_[st, len(idx)]))
    newg = -np.ones(n, np.int64)
    newg[idx] = kc * 8 + pos
    # final node arrays sorted by gid
    gid = newg[idx]
    o = np.argsort(gid)
    idx, gid = idx[o], gid[o]
    m = len(gid)
    remap = -np.ones(n, np.int64)
    remap[idx] = np.arange(m)
    z = A["z"][idx]
    wet = A["wet"][idx].astype(bool)
    qm = A["qm"][idx].astype(np.int64)
    road = A["road"][idx].astype(bool)
    log("road nodes %d (%.1f%%)" % (road.sum(), 100.0 * road.sum() / max(1, len(road))))
    # road-textured ground that is a patch by its shape, not a road (road_patches.py)
    rc = key[idx] // 64
    t1 = time.time()
    bad = patches([(int(c) // WC, int(c) % WC) for c in np.unique(rc[road])], trail_cells(cid, N1, W1))
    off = np.array([r * WC + c for _, L in bad for r, c in L], np.int64)
    road &= ~np.isin(rc, off)
    # road-texture patches crossed out by hand (notroad.txt boxes): a road piece half or more in a box loses its road
    # there, except cells near a trail or bridge line
    import gen_world
    boxes = []
    keepb = []      # (batch D) "keep near trails only" boxes: road farther than KEEP_NEAR from a trails.txt line goes
    for (pts, note) in zip(gen_world.trail_lines(cid, "notroad.txt"), gen_world.trail_notes(cid, "notroad.txt")):
        (ax, ay), (bx, by) = pts[0], pts[-1]
        b_ = (min(ax, bx), max(ax, bx), min(ay, by), max(ay, by))
        (keepb if "keep near trails only" in note else boxes).append(b_)
    if keepb:
        from scipy.spatial import cKDTree
        samp = []
        for pts in gen_world.trail_lines(cid) + gen_world.trail_lines(cid, "bridges.txt"):
            for (ax, ay), (bx, by) in zip(pts, pts[1:]):
                m_ = int(math.hypot(bx - ax, by - ay)) + 1
                samp += [(ax + (bx - ax) * i / m_, ay + (by - ay) * i / m_) for i in range(m_ + 1)]
        tree = cKDTree(np.array(samp)) if samp else None
        cl = np.unique(rc[road])
        cx = N1 - (cl // WC + 0.5) * 4
        cy = W1 - (cl % WC + 0.5) * 4
        inb = np.zeros(len(cl), bool)
        for x0, x1, y0, y1 in keepb:
            inb |= (cx >= x0) & (cx <= x1) & (cy >= y0) & (cy <= y1)
        far = inb.copy()
        if tree is not None and inb.any():
            d, _ = tree.query(np.stack([cx[inb], cy[inb]], 1))
            far[inb] = d > KEEP_NEAR
        road &= ~np.isin(rc, cl[far])
        log("keep-near-trail boxes: %d, cells dropped %d" % (len(keepb), int(far.sum())))
    if boxes:
        tc = trail_cells(cid, N1, W1)
        cells = [(int(c) // WC, int(c) % WC) for c in np.unique(rc[road])]
        inbox = lambda r, c: any(x0 <= N1 - (r + 0.5) * 4 <= x1 and y0 <= W1 - (c + 0.5) * 4 <= y1 for x0, x1, y0, y1 in boxes)
        near = [p for p in cells if N1 - (p[0] + 0.5) * 4 >= min(b_[0] for b_ in boxes) - 400 and N1 - (p[0] + 0.5) * 4 <= max(b_[1] for b_ in boxes) + 400]
        from road_patches import pieces as rpieces
        drop = []
        for L in rpieces(near):
            ins = [p for p in L if inbox(*p)]
            if ins and len(ins) * 2 >= len(L):
                drop += [p for p in ins if p not in tc]
        offn = np.array([r * WC + c for r, c in drop], np.int64)
        road &= ~np.isin(rc, offn)
        log("not-road boxes: %d, cells dropped %d" % (len(boxes), len(offn)))
    log("road patches dropped: %d (%d cells: %s) in %.0fs" % (
        len(bad), len(off), ", ".join("%d %s" % (sum(w == k for w, _ in bad), k) for k in ("round", "wide", "crowd")), time.time() - t1))
    # roads a wall crosses (possible gates the collision closes): groups 24 yd apart
    if RW:
        pts = np.concatenate(RW)
        groups = []
        for x, y in pts.tolist():
            for gg in groups:
                if abs(gg[0] - x) <= 24 and abs(gg[1] - y) <= 24:
                    gg[2] += 1
                    break
            else:
                groups.append([x, y, 1])
        groups.sort(key=lambda gg: -gg[2])
        with open(os.path.join(a.dir, "roads_vs_walls_%d.txt" % cid), "w") as fh:
            fh.write("# road columns next to road columns at about the same height with a wall between: x y count\n")
            for x, y, k in groups:
                fh.write("%.0f %.0f %d\n" % (x, y, k))
        log("road-vs-wall: %d blocked road steps in %d places (roads_vs_walls_%d.txt)" % (len(pts), len(groups), cid))
    ea, eb = remap[ia], remap[ib]
    ok = (ea >= 0) & (eb >= 0)
    ea, eb = ea[ok], eb[ok]
    if os.environ.get("WG_TRAIL") != "wide":
        road = narrow_trails(cid, road, A["roadt"][idx].astype(bool), rc, ea, eb, N1, W1, WC)
    la2, lb2 = remap[la], remap[lb]
    okl = (la2 >= 0) & (lb2 >= 0)
    la2, lb2, isclimb = la2[okl], lb2[okl], isclimb[okl]
    piece2 = piece[idx]
    ulab, piece2 = np.unique(piece2, return_inverse=True)
    unreach = [k for k, lab in enumerate(ulab.tolist()) if lab not in reach]
    # (batch T) big pieces with no walking way to the main one and nobody and nothing known on them (cliff
    # tops, buried ground under a city), reachable at best by a drop or a scramble: the add-on leaves such a
    # level out when another level at the same spot is on the main piece
    cutp = [k for k, lab in enumerate(ulab.tolist()) if lab not in known]
    log("pieces with no walking way known %d" % len(cutp))
    log("pieces %d, walled in (no way there) %d: %s nodes" % (len(ulab), len(unreach), [int((piece2 == k).sum()) for k in unreach][:12]))
    # E / S masks
    ca, cb = gid[ea] // 8, gid[eb] // 8
    em = np.zeros(m, np.int64)
    sm = np.zeros(m, np.int64)
    for (src, dst) in ((ea, eb), (eb, ea)):
        cs, cd = gid[src] // 8, gid[dst] // 8
        e_ = cd == cs + 1
        np.bitwise_or.at(em, src[e_], (1 << (gid[dst[e_]] % 8)).astype(np.int64))
        s_ = cd == cs + WC
        np.bitwise_or.at(sm, src[s_], (1 << (gid[dst[s_]] % 8)).astype(np.int64))
    # clusters and regions
    HK, WK = (HC + CL - 1) // CL, (WC + CL - 1) // CL
    gc = gid // 8
    clus = (gc // WC) // CL * WK + (gc % WC) // CL
    same = clus[ea] == clus[eb]
    samel = clus[la2] == clus[lb2]
    reg = labels(m, np.r_[ea[same], la2[samel]], np.r_[eb[same], lb2[samel]])
    log("graph: %d nodes, %d links, %d lifts, %d regions (%.0fs)" % (m, len(ea), len(la2), len(np.unique(reg)), time.time() - t0))
    # entrances: links between clusters, grouped by (border, region here, region there)
    cross = ~same
    xa, xb = ea[cross], eb[cross]
    # orient: xa in the west / north cluster
    flip = gc[xa] > gc[xb]
    xa, xb = np.where(flip, xb, xa), np.where(flip, xa, xb)
    horiz = (gc[xb] - gc[xa]) == 1
    posn = np.where(horiz, gc[xa] // WC, gc[xa] % WC)
    grp = defaultdict(list)
    for p_, u, v in zip(posn.tolist(), xa.tolist(), xb.tolist()):
        grp[(int(reg[u]), int(reg[v]), int(clus[u]), int(clus[v]))].append((p_, u, v))
    isab = np.zeros(m, bool)
    nent = 0
    for gl in grp.values():
        gl.sort()
        span = gl[-1][0] - gl[0][0]
        k = 1 + span // SPREAD
        for q in range(k):
            want = gl[0][0] + (q + 0.5) * span / k
            _, u, v = min(gl, key=lambda p: abs(p[0] - want))
            isab[u] = isab[v] = True
            nent += 1
        # and one where each road crosses the border (the walk between entrances keeps to it)
        runs = []
        for p_, u, v in gl:
            if road[u] and road[v]:
                if runs and p_ - runs[-1][-1][0] <= 2:
                    runs[-1].append((p_, u, v))
                else:
                    runs.append([(p_, u, v)])
        for run in runs:
            _, u, v = run[len(run) // 2]
            if not (isab[u] and isab[v]):
                isab[u] = isab[v] = True
                nent += 1
    isab[la2] = True
    # (every region gets an entrance-like node, so a spot's piece can be found from its cluster)
    first_of = {}
    for v, rg in enumerate(reg.tolist()):
        if rg not in first_of:
            first_of[rg] = v
    has_ab = set(reg[isab].tolist())
    for rg, v in first_of.items():
        if rg not in has_ab:
            isab[v] = True
    isab[lb2] = True
    log("entrances %d, abstract nodes %d (%.0fs)" % (nent, isab.sum(), time.time() - t0))
    # each entrance's partners across the border (straight links between two entrances of different clusters)
    partners_by_cl = defaultdict(dict)
    xm = cross & isab[ea] & isab[eb]
    for u, v in zip(ea[xm].tolist(), eb[xm].tolist()):
        for a_, b_ in ((u, v), (v, u)):
            ga, gb = int(gid[a_]), int(gid[b_])
            dcell = gb // 8 - ga // 8
            dr_ = 0 if dcell == 1 else (1 if dcell == -1 else (2 if dcell == WC else 3))
            cb_ = gb // 8
            lid = (((cb_ // WC) % CL) * CL + (cb_ % WC) % CL) * 8 + gb % 8
            partners_by_cl[int(clus[a_])].setdefault(ga, []).append((dr_, lid))
    # jobs per cluster
    order = np.argsort(clus, kind="stable")
    cs_ = clus[order]
    starts = np.r_[0, np.nonzero(np.diff(cs_))[0] + 1]
    ends = np.r_[starts[1:], len(cs_)]
    # links inside each cluster: group by cluster too
    eo = np.argsort(clus[ea[same]], kind="stable")
    sa, sb = ea[same][eo], eb[same][eo]
    sc = clus[sa]
    lo_o = np.argsort(clus[la2[samel]], kind="stable")
    lla, llb = la2[samel][lo_o], lb2[samel][lo_o]
    lc_ = clus[lla]
    wetcl = set(np.unique(clus[wet]).tolist())

    def jobs():
        for s0, e0 in zip(starts.tolist(), ends.tolist()):
            nodes = np.sort(order[s0:e0])
            ci = int(clus[nodes[0]])
            loc = {int(v): i for i, v in enumerate(nodes.tolist())}
            i0, i1 = np.searchsorted(sc, ci), np.searchsorted(sc, ci, side="right")
            pa = np.array([loc[int(v)] for v in sa[i0:i1].tolist()], np.int64)
            pb = np.array([loc[int(v)] for v in sb[i0:i1].tolist()], np.int64)
            j0, j1 = np.searchsorted(lc_, ci), np.searchsorted(lc_, ci, side="right")
            qa = np.array([loc[int(v)] for v in lla[j0:j1].tolist()], np.int64)
            qb = np.array([loc[int(v)] for v in llb[j0:j1].tolist()], np.int64)
            absl = np.nonzero(isab[nodes])[0]
            R0, C0 = (ci // WK) * CL, (ci % WK) * CL
            yield (ci, gid[nodes], z[nodes], wet[nodes], qm[nodes] + road[nodes].astype(np.int64) * 256, em[nodes], sm[nodes], pa, pb, qa, qb, absl,
                   reg[nodes], piece2[nodes], ci in wetcl, R0, C0, min(CL, HC - R0), min(CL, WC - C0), WC,
                   partners_by_cl.get(ci, {}))
    blobs = {}
    ncost = 0
    from multiprocessing import Pool
    with Pool(a.jobs) as pool:
        for k_, (ci, rl, rec, ab, nc) in enumerate(pool.imap_unordered(cluster_work, jobs(), chunksize=16)):
            blobs[ci] = (rl, rec, ab)
            ncost += nc
            if k_ % 2000 == 0:
                log("  clusters %d (%.0fs)" % (k_, time.time() - t0))
    tot = [sum(len(b[i]) for b in blobs.values()) for i in range(3)]
    log("clusters %d, costs %d; bytes: runs %d, records %d, abstract %d, total %.2f MB (%.0fs)" % (
        len(blobs), ncost, tot[0], tot[1], tot[2], sum(tot) / 1e6, time.time() - t0))
    path = a.lua or os.path.join(a.dir, "WalkGrid%d.lua" % cid)
    with open(path, "w", encoding="ascii", newline="\n") as f:
        f.write("-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\walkgrid (gen_world.py, build_world.py) from the game client's\n")
        f.write("-- collision: 4-yard cells with stacked floors and walls, 32x32-cell clusters with entrance costs. base64.\n")
        f.write("local _, ns = ...\nif not ns then return end\n")
        f.write("ns.walkgrid = ns.walkgrid or {}\nns.walkgrid[%d] = { N1 = %.4f, W1 = %.4f, HC = %d, WC = %d, CL = %d, HK = %d, WK = %d, v = 4,\n" % (cid, N1, W1, HC, WC, CL, HK, WK))
        f.write("  main = %d,\n" % int(np.bincount(piece2).argmax()))     # (the biggest piece)
        f.write("  unreach = { %s },\n" % ", ".join(str(k) for k in unreach))
        f.write("  climb = { %s },\n" % ", ".join("%d" % int(gid[u]) for u in np.r_[la2[isclimb], lb2[isclimb]].tolist()))
        f.write("  cut = { %s },\n" % ", ".join(str(k) for k in cutp))
        f.write("  lifts = { %s },\n  c = {\n" % ", ".join("%d, %d" % (int(gid[u]), int(gid[v])) for u, v in zip(la2.tolist(), lb2.tolist())))
        for ci in sorted(blobs):
            f.write('[%d]={"%s","%s","%s"},\n' % ((ci,) + tuple(base64.b64encode(x).decode("ascii") for x in blobs[ci])))
        f.write("  },\n}\n")
    fs = os.path.getsize(path)
    zs = len(zlib.compress(open(path, "rb").read(), 9))
    log("wrote %s: %.2f MB (zip about %.2f MB) (%.0fs)" % (path, fs / 1e6, zs / 1e6, time.time() - t0))
    np.savez_compressed(os.path.join(a.dir, "graph.npz"), gid=gid, z=z, wet=wet, ea=ea, eb=eb, la=la2, lb=lb2, piece=piece2)


if __name__ == "__main__":
    main()
