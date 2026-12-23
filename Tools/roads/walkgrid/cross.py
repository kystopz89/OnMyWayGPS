"""Wall crossings of drawn routes against the fine 2-yd collision field (gen_walkgrid fine.npz).
Walks each route line in 0.5-yd steps; at every change of 2-yd column it needs a link from the
floor it is on to a floor of the next column (a diagonal change needs one of the two corner ways).
No link = a crossing (a wall, a cliff, or a floor change the field doesn't allow); it then carries on
from the next column's floor nearest in height.
    py cross.py <dir with fine.npz> <routes file> [--box n0,n1,w0,w1] [--png prefix]"""
import argparse
import json
import math
import os

import numpy as np

ap = argparse.ArgumentParser()
ap.add_argument("dir")
ap.add_argument("routes")
ap.add_argument("--box", default="1450,1960,-60,480", help="count crossings only inside this box (the Ruins)")
ap.add_argument("--png", default=None)
ap.add_argument("--no-areas", action="store_true")
a = ap.parse_args()
f = np.load(os.path.join(a.dir, "fine.npz"))
FZ, FF, LE, LS = f["FZ"], f["FF"], f["LE"], f["LS"]
N0, N1, W0, W1 = f["box"]
H, W, K = FZ.shape
bx = [float(v) for v in a.box.split(",")]


def col(x, y):
    return int((N1 - x) / 2), int((W1 - y) / 2)


def linked(r, c, k, r2, c2):
    """floors of (r2, c2) linked from floor k of (r, c) (4-neighbours)."""
    out = []
    if r2 == r and c2 == c + 1:
        m = int(LE[r, c])
        out = [j for j in range(K) if m >> (k * 8 + j) & 1]
    elif r2 == r and c2 == c - 1:
        out = [j for j in range(K) if int(LE[r2, c2]) >> (j * 8 + k) & 1]
    elif r2 == r + 1 and c2 == c:
        m = int(LS[r, c])
        out = [j for j in range(K) if m >> (k * 8 + j) & 1]
    elif r2 == r - 1 and c2 == c:
        out = [j for j in range(K) if int(LS[r2, c2]) >> (j * 8 + k) & 1]
    return out


def nearest(r, c, z):
    best = None
    for j in range(K):
        v = FZ[r, c, j]
        if v == v:
            s = abs(v - z) if z is not None else (0 if FF[r, c, j] == 1 else 1)
            if best is None or s < best[0]:
                best = (s, j)
    return best[1] if best else None


# areas: fine floors joined by links (no lifts) inside the box; a route that goes from one area to
# another without a link (and without a big height change) went through a wall that closes an area
from collections import deque
br0, br1 = max(0, int((N1 - bx[1]) / 2)), min(H, int((N1 - bx[0]) / 2))
bc0, bc1 = max(0, int((W1 - bx[3]) / 2)), min(W, int((W1 - bx[2]) / 2))
AREA = -np.ones((H, W, K), np.int64)
asize = {}
for r in (range(br0, br1) if not a.no_areas else ()):
    for c in range(bc0, bc1):
        for k in range(K):
            if FZ[r, c, k] != FZ[r, c, k] or AREA[r, c, k] >= 0:
                continue
            lab = (r * W + c) * K + k
            AREA[r, c, k] = lab
            q = deque([(r, c, k)])
            nn = 0
            while q:
                a_, b_, k_ = q.popleft()
                nn += 1
                for a2, b2 in ((a_ + 1, b_), (a_ - 1, b_), (a_, b_ + 1), (a_, b_ - 1)):
                    if br0 <= a2 < br1 and bc0 <= b2 < bc1:
                        for j in linked(a_, b_, k_, a2, b2):
                            if AREA[a2, b2, j] < 0:
                                AREA[a2, b2, j] = lab
                                q.append((a2, b2, j))
            asize[lab] = nn
print("areas in the box: %d, big ones (2000+ floor spots): %s" % (len(asize), sorted([v for v in asize.values() if v >= 2000], reverse=True)[:8]))


def blocked(r, c, r2, c2, z):
    """the link between these neighbouring columns at about height z is missing (both have a floor there)."""
    if not (0 <= r < H and 0 <= c < W and 0 <= r2 < H and 0 <= c2 < W):
        return False
    ka, kb = nearest(r, c, z), nearest(r2, c2, z)
    if ka is None or kb is None or abs(FZ[r, c, ka] - z) > 2.4 or abs(FZ[r2, c2, kb] - z) > 2.4:
        return False
    return kb not in linked(r, c, ka, r2, c2)


def long_wall(r, c, r2, c2, z):
    """a crossing counts only where the wall goes on: 3 of the 4 links beside it (1 and 2 columns
    either side, across the way) are missing too (lamp posts, trunks and crates don't count)."""
    if abs(r2 - r) + abs(c2 - c) != 1:
        return True
    dr, dc = (1, 0) if r2 == r else (0, 1)
    k = sum(blocked(r + dr * s, c + dc * s, r2 + dr * s, c2 + dc * s, z) for s in (-2, -1, 1, 2))
    return k >= 3


def crossings(pts, z0):
    """-> (wall crossings, of them in the box, where, level jumps). A wall crossing: no link to the
    next column although it has a floor within a step (2.4 yd) of the one you're on."""
    n_all = n_box = jumps = n_area = 0
    where, area_where = [], []
    r, c = col(pts[0][0], pts[0][1])
    k = nearest(r, c, z0)
    if k is None:
        return 0, 0, [], 0, 0, []
    for (x1, y1, *z1), (x2, y2, *_) in zip(pts, pts[1:]):
        r, c = col(x1, y1)
        if not (0 <= r < H and 0 <= c < W):
            continue
        zz = z1[0] if z1 and z1[0] is not None else None
        if zz is not None:
            k2 = nearest(r, c, zz)
            if k2 is not None:
                k = k2
        if k is None or FZ[r, c, k] != FZ[r, c, k]:
            k = nearest(r, c, None)
            if k is None:
                continue
        L = math.hypot(x2 - x1, y2 - y1)
        n = max(1, int(L / 0.5))
        for i in range(1, n + 1):
            x, y = x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n
            r2, c2 = col(x, y)
            if (r2, c2) == (r, c):
                continue
            if not (0 <= r2 < H and 0 <= c2 < W):
                continue
            z = float(FZ[r, c, k])
            if abs(r2 - r) + abs(c2 - c) == 1:
                nxt = linked(r, c, k, r2, c2)
            else:
                nxt = []
                for (ra, ca) in ((r2, c), (r, c2)):
                    for m in linked(r, c, k, ra, ca):
                        nxt += linked(ra, ca, m, r2, c2)
            if nxt:
                k = min(nxt, key=lambda j: abs(FZ[r2, c2, j] - z))
            else:
                k2 = nearest(r2, c2, z)
                if k2 is None:
                    continue
                if abs(FZ[r2, c2, k2] - z) <= 2.4:
                    la, lb = AREA[r, c, k], AREA[r2, c2, k2]
                    if la >= 0 and lb >= 0 and la != lb and asize[la] >= 200 and asize[lb] >= 200:
                        n_area += 1
                        area_where.append((round(x), round(y)))
                if abs(FZ[r2, c2, k2] - z) <= 2.4 and long_wall(r, c, r2, c2, z):
                    n_all += 1
                    if bx[0] <= x <= bx[1] and bx[2] <= y <= bx[3]:
                        n_box += 1
                        where.append((round(x), round(y)))
                else:
                    jumps += 1
                k = k2
            r, c = r2, c2
    return n_all, n_box, where, jumps, n_area, area_where


rows = [json.loads(l) for l in open(a.routes) if l.strip()]
print("%-30s %40s %40s" % ("route", "OLD", "NEW"))
for R in rows:
    res = []
    for kind in ("old", "new"):
        pts = R[kind]
        if not pts:
            res.append("no path")
            continue
        z0 = R["za"] if kind == "old" else pts[0][2] if pts[0][2] is not None else R["za"]
        na, nb, wh, jp, ar, aw = crossings(pts, z0)
        res.append("walls %2d, area changes %d%s" % (na, ar, (" at %s" % (aw[:2],)) if aw else ""))
    print("%-30s %40s %40s" % (R["name"], res[0], res[1]))
