"""Checks on a built coarse grid: flood from a spot, and a picture (north up, west left).
    py look.py <dir> --from x,y[,z] [--to x,y[,z]] [--png name] [--box n0,n1,w0,w1]"""
import argparse
import os
from collections import deque

import numpy as np
from PIL import Image

ap = argparse.ArgumentParser()
ap.add_argument("dir")
ap.add_argument("--from", dest="frm", action="append", default=[])
ap.add_argument("--png", default="look.png")
ap.add_argument("--route", action="append", default=[])
ap.add_argument("--box", default=None)
ap.add_argument("--scale", type=int, default=2)
a = ap.parse_args()
d = np.load(os.path.join(a.dir, "coarse.npz"))
blk, z, wet, E = d["blk"], d["z"], d["wet"], d["E"]
HC, WC = int(d["HC"]), int(d["WC"])
N0, N1, W0, W1 = d["box"]
n = len(z)
adj = [[] for _ in range(n)]
for x, y in E.tolist():
    adj[x].append(y)
    adj[y].append(x)
if "L" in d.files:
    for x, y in d["L"].tolist():
        adj[x].append(y)
        adj[y].append(x)
# components (to pick the main one when no height is given)
comp = -np.ones(n, np.int64)
for s0 in range(n):
    if comp[s0] < 0:
        comp[s0] = s0
        q = deque([s0])
        while q:
            u = q.popleft()
            for w_ in adj[u]:
                if comp[w_] < 0:
                    comp[w_] = s0
                    q.append(w_)
csize = np.bincount(comp, minlength=n)
first = np.searchsorted(blk, np.arange(HC * WC))
last = np.searchsorted(blk, np.arange(HC * WC), side="right")


def node_at(x, y, zz=None):
    R, C = int((N1 - x) / 4), int((W1 - y) / 4)
    best = None
    for rad in range(0, 6):
        for dr in range(-rad, rad + 1):
            for dc in range(-rad, rad + 1):
                if max(abs(dr), abs(dc)) != rad:
                    continue
                b = (R + dr) * WC + C + dc
                if not (0 <= R + dr < HC and 0 <= C + dc < WC):
                    continue
                for i in range(first[b], last[b]):
                    s = abs(z[i] - zz) if zz is not None else -csize[comp[i]]
                    if best is None or s < best[0]:
                        best = (s, i)
        if best:
            return best[1]
    return None


img = None
reach_all = np.zeros(n, bool)
for f in a.frm:
    v = [float(t) for t in f.split(",")]
    s = node_at(v[0], v[1], v[2] if len(v) > 2 else None)
    seen = np.zeros(n, bool)
    seen[s] = True
    q = deque([s])
    while q:
        u = q.popleft()
        for w_ in adj[u]:
            if not seen[w_]:
                seen[w_] = True
                q.append(w_)
    R, C = divmod(int(blk[s]), WC)
    print("from %s: node %d (cell %d,%d z %.1f): reaches %d nodes (%.0f sq yd), of %d" % (f, s, R, C, z[s], seen.sum(), seen.sum() * 16, n))
    reach_all |= seen
import heapq, math
def xy(i):
    R, C = divmod(int(blk[i]), WC)
    return N1 - (R + 0.5) * 4, W1 - (C + 0.5) * 4
def astar(s, t):
    tx, ty = xy(t)
    g = {s: 0.0}
    prev = {s: None}
    h = [(0.0, s)]
    done = set()
    while h:
        f, u = heapq.heappop(h)
        if u in done:
            continue
        done.add(u)
        if u == t:
            break
        ux, uy = xy(u)
        for v in adj[u]:
            vx, vy = xy(v)
            c = math.hypot(ux - vx, uy - vy) * (5 if wet[v] else 1) + (150 if abs(z[u]-z[v]) > 8 else 0)
            ng = g[u] + c
            if ng < g.get(v, 1e18):
                g[v] = ng
                prev[v] = u
                heapq.heappush(h, (ng + math.hypot(vx - tx, vy - ty), v))
    if t not in prev:
        return None, len(done)
    p = []
    u = t
    while u is not None:
        p.append(u)
        u = prev[u]
    return p[::-1], len(done)
routes = []
for rt in a.route:
    A, B = rt.split(":")
    va = [float(t) for t in A.split(",")]
    vb = [float(t) for t in B.split(",")]
    s = node_at(va[0], va[1], va[2] if len(va) > 2 else None)
    t = node_at(vb[0], vb[1], vb[2] if len(vb) > 2 else None)
    p, nexp = astar(s, t)
    if p:
        L = sum(math.hypot(xy(p[i])[0] - xy(p[i+1])[0], xy(p[i])[1] - xy(p[i+1])[1]) for i in range(len(p) - 1))
        print("route %s: %d cells, %.0f yd (grid steps), expanded %d" % (rt, len(p), L, nexp))
        routes.append(p)
    else:
        print("route %s: NO PATH (expanded %d)" % (rt, nexp))
if os.environ.get("FINE"):
    f = np.load(os.path.join(a.dir, "fine.npz"))
    FZ, LE, LS = f["FZ"], f["LE"], f["LS"]
    H, W = FZ.shape[:2]
    if a.box:
        b0, b1, b2, b3 = [float(t) for t in a.box.split(",")]
        r0, r1 = int((N1 - b1) / 2), int((N1 - b0) / 2)
        c0, c1 = int((W1 - b3) / 2), int((W1 - b2) / 2)
    else:
        r0, r1, c0, c1 = 0, H, 0, W
    # main floor per column: the one nearest the ground-ish (lowest floor within 3 yd of the column's first floor that has links)
    fz = FZ[r0:r1, c0:c1]
    zz = np.nanmax(np.where(np.isnan(fz), -1e9, fz), axis=2)
    ffl = f["FF"][r0:r1, c0:c1]
    isT = ffl == 1
    top = np.nanargmax(np.where(np.isnan(fz), -1e9, fz), axis=2)
    mi = np.where(isT.any(axis=2), np.argmax(isT, axis=2), top)
    zmain = np.take_along_axis(fz, mi[:, :, None], axis=2)[:, :, 0]
    lo_, hi_ = np.nanpercentile(zmain, 2), np.nanpercentile(zmain, 98)
    sh = np.clip((np.nan_to_num(zmain, nan=lo_) - lo_) / max(1, hi_ - lo_), 0, 1)
    img = np.stack([sh * 150 + 70] * 3, axis=-1)
    img[np.isnan(zmain)] = (0, 0, 0)
    # walls: a missing link between two floors within CLIMB of each other (any floor pair)
    hh, ww = fz.shape[:2]
    wall = np.zeros((hh, ww), bool)
    for kind in ("E", "S"):
        M = (LE if kind == "E" else LS)[r0:r1, c0:c1]
        if kind == "E":
            A, B, M2 = fz[:, :-1], fz[:, 1:], M[:, :-1]
        else:
            A, B, M2 = fz[:-1], fz[1:], M[:-1]
        mA = mi[:, :-1] if kind == "E" else mi[:-1]
        mB = mi[:, 1:] if kind == "E" else mi[1:]
        za = np.take_along_axis(A, mA[:, :, None], axis=2)[:, :, 0]
        zb = np.take_along_axis(B, mB[:, :, None], axis=2)[:, :, 0]
        bit = (np.uint64(1) << (mA * 8 + mB).astype(np.uint64))
        has = (M2 & bit) != 0
        bad = (np.abs(za - zb) <= 1.9) & ~has
        if kind == "E":
            wall[:, :-1] |= bad
        else:
            wall[:-1] |= bad
    img[wall] = (230, 40, 40)
    for i in np.nonzero(reach_all)[0]:
        R, C = divmod(int(blk[i]), WC)
        rr, cc = 2 * R - r0, 2 * C - c0
        if 0 <= rr < hh - 1 and 0 <= cc < ww - 1:
            img[rr:rr + 2, cc:cc + 2] = img[rr:rr + 2, cc:cc + 2] * 0.5 + np.array([20, 200, 20]) * 0.5
    for p in routes:
        for i in p:
            R, C = divmod(int(blk[i]), WC)
            rr, cc = 2 * R - r0, 2 * C - c0
            if 0 <= rr < hh - 1 and 0 <= cc < ww - 1:
                img[rr:rr + 2, cc:cc + 2] = (255, 40, 255)
    im = Image.fromarray(img.clip(0, 255).astype(np.uint8)).resize((ww * a.scale, hh * a.scale), Image.NEAREST)
    im.save(os.path.join(a.dir, a.png))
    print("fine picture", os.path.join(a.dir, a.png))
    raise SystemExit
# picture: per cell the top node height, reached nodes green
top = np.full(HC * WC, np.nan)
np.fmax.at(top, blk, z)
rch = np.zeros(HC * WC, bool)
np.logical_or.at(rch, blk, reach_all)
wt = np.zeros(HC * WC, bool)
np.logical_or.at(wt, blk, wet)
multi = np.bincount(blk, minlength=HC * WC) > 1
top = top.reshape(HC, WC)
g = np.nan_to_num(top, nan=np.nanmin(top))
sh = (g - np.nanmin(top)) / max(1, np.nanmax(top) - np.nanmin(top))
img = np.stack([sh * 170 + 50] * 3, axis=-1)
img[np.isnan(top)] = (0, 0, 0)
img[wt.reshape(HC, WC)] = (40, 60, 160)
img[multi.reshape(HC, WC)] *= np.array([1.0, 0.8, 0.8])
r = rch.reshape(HC, WC)
img[r] = img[r] * 0.4 + np.array([30, 200, 30]) * 0.6
# missing links between single-node neighbours: draw as red edge marks
for p in routes:
    for i in p:
        R, C = divmod(int(blk[i]), WC)
        img[R, C] = (255, 40, 255)
im = Image.fromarray(img.clip(0, 255).astype(np.uint8)).resize((WC * a.scale, HC * a.scale), Image.NEAREST)
im.save(os.path.join(a.dir, a.png))
print("picture", os.path.join(a.dir, a.png))
