"""PROTOTYPE: from gen_walkgrid's coarse graph, the data the runtime reads (WalkGrid0.lua):
drop tiny pieces (roofs, wall tops), add lifts, order each cell's nodes, find cluster entrances and
the walking cost between them inside each cluster (HPA*), encode per cluster, report sizes.

    py build_hpa.py <dir> [--lifts lifts.txt]
"""
import argparse
import heapq
import math
import os
import struct
import time
import zlib
from collections import defaultdict

import numpy as np

BIG = int(os.environ.get("WG_BIG", "2000"))     # pieces at least this many nodes are kept
SPOTS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "OnMyWayGPS", "Data")
CL = 32
SWIM = (1.5, 25.0)          # cost factor on a swim node: swimming on / off
LIFT_COST = 150.0
ORTH, DIAG = 4.0, 4.0 * math.sqrt(2)
SPREAD = 16                 # one entrance per this many cells of a border stretch


def spots():
    """(x, y, z) of known NPCs and quest objects on continent 0 (the add-on's own height data)."""
    import re
    out = []
    for fn in ("NpcHeights.lua", "ObjectHeights.lua"):
        t = open(os.path.join(SPOTS, fn), encoding="utf-8").read()
        a = t.index("[0] = {")
        b = t.index("}", a)
        v = [float(x) for x in re.findall(r"-?\d+\.?\d*", t[a + 7:b])]
        out += [(v[i], v[i + 1], v[i + 2]) for i in range(0, len(v) - 2, 3)]
    return out


def log(*a):
    print(*a, flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir")
    ap.add_argument("--lifts", default=None)
    a = ap.parse_args()
    t0 = time.time()
    d = np.load(os.path.join(a.dir, "coarse.npz"))
    blk, z, cnt, wet, E = d["blk"], d["z"], d["n"], d["wet"], d["E"]
    HC, WC = int(d["HC"]), int(d["WC"])
    box = d["box"]
    N1, W1 = float(box[1]), float(box[3])
    n = len(z)
    first = np.searchsorted(blk, np.arange(HC * WC))
    last = np.searchsorted(blk, np.arange(HC * WC), side="right")

    def node_near(x, y, zz):
        R, C = int((N1 - x) / 4), int((W1 - y) / 4)
        best = None
        for dr in range(-2, 3):
            for dc in range(-2, 3):
                b = (R + dr) * WC + C + dc
                for i in range(first[b], last[b]):
                    s = abs(z[i] - zz) + 0.5 * (abs(dr) + abs(dc))
                    if best is None or s < best[0]:
                        best = (s, i)
        return best
    lifts = []
    if a.lifts:
        for line in open(a.lifts):
            v = line.split()
            if len(v) < 6:
                continue
            xb, yb, zb, xt, yt = map(float, v[:5])
            zt = None if v[5] == "nil" else float(v[5])
            if zt is None:
                continue
            b, t = node_near(xb, yb, zb), node_near(xt, yt, zt)
            if b and t and b[0] < 4 and t[0] < 4:
                lifts.append((b[1], t[1]))
                log("lift %.0f,%.0f z %.0f -> %.0f,%.0f z %.0f: nodes z %.1f / %.1f" % (xb, yb, zb, xt, yt, zt, z[b[1]], z[t[1]]))
            else:
                log("lift %s: no landing node (%s, %s)" % (line.strip(), b, t))
    # components; keep the big ones, ones where someone stands (NPC / quest object spots), lift landings
    parent = np.arange(n)

    def find(x):
        r = x
        while parent[r] != r:
            r = parent[r]
        while parent[x] != r:
            parent[x], x = r, parent[x]
        return r
    for u, v in E.tolist() + lifts:
        ru, rv = find(u), find(v)
        if ru != rv:
            parent[max(ru, rv)] = min(ru, rv)
    root = np.array([find(i) for i in range(n)])
    size = np.bincount(root, minlength=n)
    keep_root = set(np.nonzero(size >= BIG)[0].tolist())
    nspot = 0
    for x, y, zz in spots():
        R, C = int((N1 - x) / 4), int((W1 - y) / 4)
        if not (0 <= R < HC and 0 <= C < WC):
            continue
        b = R * WC + C
        for i in range(first[b], last[b]):
            if abs(z[i] - zz) <= 4 or abs(d["zmax"][i] - zz) <= 2:
                if root[i] not in keep_root:
                    nspot += 1
                keep_root.add(int(root[i]))
    keep = np.isin(root, list(keep_root))
    log("nodes %d, kept %d in %d pieces (%d kept for a known spot); dropped %d (roofs, wall tops, islands)" % (
        n, keep.sum(), len(keep_root), nspot, (~keep).sum()))
    # order nodes in each cell: the ground's own node first, then the highest
    idx = np.nonzero(keep)[0]
    ter = d["ter"] if "ter" in d.files else np.zeros(n)
    o = np.lexsort((-cnt[idx], -z[idx], ter[idx] < 0.5, blk[idx]))
    idx = idx[o]
    newid = -np.ones(n, np.int64)
    kb = blk[idx]
    # position within the cell
    st = np.r_[0, np.nonzero(np.diff(kb))[0] + 1]
    pos = np.arange(len(idx)) - np.repeat(st, np.diff(np.r_[st, len(idx)]))
    over = pos >= 8
    log("cells with more than 8 nodes: %d nodes dropped" % over.sum())
    gid = kb * 8 + pos                           # global node id = cell * 8 + k
    newid[idx[~over]] = gid[~over]
    rootnames = {}
    comp_of = {int(g): rootnames.setdefault(int(root[i]), len(rootnames)) for g, i in zip(gid[~over], idx[~over])}
    # links in new ids, E and S masks per node
    Emask, Smask = defaultdict(int), defaultdict(int)
    adj = defaultdict(list)
    for u, v in E.tolist():
        a_, b_ = newid[u], newid[v]
        if a_ < 0 or b_ < 0:
            continue
        ca, cb = a_ // 8, b_ // 8
        if cb == ca + 1:
            Emask[a_] |= 1 << (b_ % 8)
        elif cb == ca + WC:
            Smask[a_] |= 1 << (b_ % 8)
        elif ca == cb + 1:
            Emask[b_] |= 1 << (a_ % 8)
        elif ca == cb + WC:
            Smask[b_] |= 1 << (a_ % 8)
        adj[a_].append(b_)
        adj[b_].append(a_)
    L2 = [(int(newid[u]), int(newid[v])) for u, v in lifts if newid[u] >= 0 and newid[v] >= 0]
    nodes = sorted(int(g) for g in gid[~over])
    nodeset = set(nodes)
    zof = {int(g): float(z[i]) for g, i in zip(gid[~over], idx[~over])}
    wetof = {int(g): bool(wet[i]) for g, i in zip(gid[~over], idx[~over])}
    QM = d["qm"]
    qmof = {int(g): int(QM[i]) for g, i in zip(gid[~over], idx[~over])}
    ncell = defaultdict(int)
    for g in nodes:
        ncell[g // 8] += 1
    log("graph ready (%.0fs): %d nodes in %d cells" % (time.time() - t0, len(nodes), len(ncell)))

    # ---------------------------------------------------------------- neighbours (8 ways)
    def orth(u):
        return adj[u]

    liftadj = defaultdict(list)
    for u, v in L2:
        liftadj[u].append(v)
        liftadj[v].append(u)

    def nbrs(u):
        """(v, length) for the 4 straight steps, the diagonals (both corner ways must exist), lifts."""
        out = [(v, ORTH) for v in adj[u]]
        cu = u // 8
        via = defaultdict(set)
        for m in adj[u]:
            d1 = m // 8 - cu
            for v in adj[m]:
                d2 = v // 8 - m // 8
                if d2 != d1 and d2 != -d1:
                    via[v].add(d1)
        for v, s_ in via.items():
            if len(s_) >= 2:
                out.append((v, DIAG))
        for v in liftadj.get(u, ()):
            out.append((v, -1.0))
        return out

    def cost(u, v, length, mode):
        if length < 0:
            return LIFT_COST
        f = SWIM[mode] if (wetof[u] or wetof[v]) else 1.0
        return length * f

    # ---------------------------------------------------------------- clusters, regions, entrances
    HK, WK = (HC + CL - 1) // CL, (WC + CL - 1) // CL

    def clus(g):
        c = g // 8
        return (c // WC) // CL * WK + (c % WC) // CL
    # region = connected part of a cluster (straight steps and lifts inside it)
    region = {}
    for u in nodes:
        if u in region:
            continue
        ci = clus(u)
        region[u] = u
        todo = [u]
        while todo:
            x = todo.pop()
            for v in adj[x] + liftadj.get(x, []):
                if v not in region and clus(v) == ci:
                    region[v] = u
                    todo.append(v)
    nreg = len(set(region.values()))
    log("regions %d in %d clusters (%.0fs)" % (nreg, len(set(clus(u) for u in nodes)), time.time() - t0))
    abstract = defaultdict(set)              # cluster -> abstract node ids
    nent = 0
    for ci_r in range(HK):
        for ci_c in range(WK):
            for kind in ("E", "S"):
                pairs = []
                if kind == "E":
                    C = (ci_c + 1) * CL - 1
                    if C + 1 >= WC:
                        continue
                    for R in range(ci_r * CL, min((ci_r + 1) * CL, HC)):
                        cell = R * WC + C
                        for k in range(ncell.get(cell, 0)):
                            u = cell * 8 + k
                            for j in range(8):
                                if Emask.get(u, 0) >> j & 1:
                                    pairs.append((R, u, (cell + 1) * 8 + j))
                else:
                    R = (ci_r + 1) * CL - 1
                    if R + 1 >= HC:
                        continue
                    for C in range(ci_c * CL, min((ci_c + 1) * CL, WC)):
                        cell = R * WC + C
                        for k in range(ncell.get(cell, 0)):
                            u = cell * 8 + k
                            for j in range(8):
                                if Smask.get(u, 0) >> j & 1:
                                    pairs.append((C, u, (cell + WC) * 8 + j))
                # one group per (region here, region there): entrances spread along it, one per SPREAD cells
                grp = defaultdict(list)
                for p in pairs:
                    grp[(region[p[1]], region[p[2]])].append(p)
                for g in grp.values():
                    g.sort()
                    span = g[-1][0] - g[0][0]
                    m = 1 + span // SPREAD
                    for q in range(m):
                        want = g[0][0] + (q + 0.5) * span / m
                        _, u, v = min(g, key=lambda p: abs(p[0] - want))
                        abstract[clus(u)].add(u)
                        abstract[clus(v)].add(v)
                        nent += 1
    for u, v in L2:
        abstract[clus(u)].add(u)
        abstract[clus(v)].add(v)
    nab = sum(len(s_) for s_ in abstract.values())
    log("entrances %d, abstract nodes %d in %d clusters (%.0fs)" % (nent, nab, len(abstract), time.time() - t0))
    # intra-cluster costs (Dijkstra inside the cluster from each abstract node to the others in its region)
    intra = {}
    nd = 0
    wetcl = set(clus(u) for u in nodes if wetof[u])
    for ci, S in abstract.items():
        S = sorted(S)
        for mode in ((0, 1) if ci in wetcl else (0,)):
            for s in S:
                want = set(x for x in S if x != s and region[x] == region[s])
                dist = {s: 0.0}
                h = [(0.0, s)]
                while h and want:
                    dd, u = heapq.heappop(h)
                    if dd > dist[u]:
                        continue
                    if u in want:
                        intra[(mode, s, u)] = dd
                        want.discard(u)
                    for v, ln in nbrs(u):
                        if clus(v) != ci:
                            continue
                        nd_ = dd + cost(u, v, ln, mode)
                        if nd_ < dist.get(v, 1e18):
                            dist[v] = nd_
                            heapq.heappush(h, (nd_, v))
                nd += 1
    log("intra costs: %d Dijkstras, %d costs (%.0fs)" % (nd, len(intra), time.time() - t0))

    # ---------------------------------------------------------------- encoding per cluster
    def varint(v, out):
        v = int(v)
        while v >= 128:
            out.append(128 | (v & 127))
            v >>= 7
        out.append(v)

    def plain_sym(cell):
        if ncell.get(cell, 0) != 1:
            return None
        u = cell * 8
        e, s_ = Emask.get(u, 0), Smask.get(u, 0)
        if e not in (0, 1) or s_ not in (0, 1):
            return None
        return 1 + (4 if wetof[u] else 0) + (2 if e else 0) + (1 if s_ else 0)
    blobs = {}
    tot_sym = tot_rec = tot_abs = 0
    ncomplex = nplain = 0
    why = defaultdict(int)
    for ci_r in range(HK):
        for ci_c in range(WK):
            ci = ci_r * WK + ci_c
            syms, rec = [], bytearray()
            for R in range(ci_r * CL, min((ci_r + 1) * CL, HC)):
                for C in range(ci_c * CL, min((ci_c + 1) * CL, WC)):
                    cell = R * WC + C
                    k = ncell.get(cell, 0)
                    if k == 0:
                        syms.append(0)
                        continue
                    p = plain_sym(cell)
                    if p is not None:
                        syms.append(p)
                        nplain += 1
                        continue
                    syms.append(9)
                    ncomplex += 1
                    why["stacked or split" if k > 1 else "links to a stacked neighbour"] += 1
                    wb = 0
                    for j in range(k):
                        if wetof[cell * 8 + j]:
                            wb |= 1 << j
                    rec += bytes([k, wb])
                    for j in range(k):
                        u = cell * 8 + j
                        zq = int(round(zof[u] * 4))
                        rec += struct.pack("<hBBB", max(-32768, min(32767, zq)), Emask.get(u, 0), Smask.get(u, 0), qmof[u])
            if not any(syms):
                continue
            rl = bytearray()
            i = 0
            while i < len(syms):
                j = i
                while j < len(syms) and syms[j] == syms[i] and j - i < 25:
                    j += 1
                rl.append(syms[i] * 25 + (j - i - 1))
                i = j
            # abstract: count, then per node local id (2 bytes) and region number in the cluster (1 byte);
            # a flag (1 = wet cluster: two cost lists), then for each pair i < j in the same region its
            # cost (varint, 0 = no way, else 1 + yards); the second list has swimming avoided
            S = sorted(abstract.get(ci, ()))
            regs = {}
            ab = bytearray()
            varint(len(S), ab)
            for u in S:
                cell = u // 8
                lr, lc = (cell // WC) % CL, (cell % WC) % CL
                ab += struct.pack("<H", (lr * CL + lc) * 8 + u % 8)
                ab.append(regs.setdefault(region[u], len(regs)) % 256)
                varint(comp_of[u], ab)
            modes = (0, 1) if ci in wetcl else (0,)
            ab.append(1 if len(modes) == 2 else 0)
            for mode in modes:
                for x in range(len(S)):
                    for y in range(x + 1, len(S)):
                        if region[S[x]] == region[S[y]]:
                            c_ = intra.get((mode, S[x], S[y]))
                            varint(0 if c_ is None else 1 + int(round(c_)), ab)
            blobs[ci] = (bytes(rl), bytes(rec), bytes(ab))
            tot_sym += len(rl)
            tot_rec += len(rec)
            tot_abs += len(ab)
    raw = tot_sym + tot_rec + tot_abs
    log("cells: %d plain, %d complex (%s); bytes: symbols %d, complex records %d, abstract graph %d, total %d (%.2f MB)" % (
        nplain, ncomplex, dict(why), tot_sym, tot_rec, tot_abs, raw, raw / 1e6))
    import pickle
    pickle.dump({"blobs": blobs, "L2": L2, "meta": (N1, W1, HC, WC, CL, HK, WK)}, open(os.path.join(a.dir, "blobs.pkl"), "wb"))
    write_lua(a.dir, blobs, L2, (N1, W1, HC, WC, CL, HK, WK))
    log("(%.0fs)" % (time.time() - t0))


def write_lua(d, blobs, L2, meta):
    import base64
    N1, W1, HC, WC, CL, HK, WK = meta
    path = os.path.join(d, "WalkGrid0.lua")
    with open(path, "w", encoding="ascii", newline="\n") as f:
        f.write("-- PROTOTYPE walk grid (Tools\\roads\\walkgrid): 4-yd cells from the client's collision. base64 per cluster:\n")
        f.write("-- cell symbols (run-length), stacked-cell records, cluster entrances and costs.\n")
        f.write("local _, ns = ...\n")
        f.write("ns.walkgrid = ns.walkgrid or {}\nns.walkgrid[0] = { N1 = %.3f, W1 = %.3f, HC = %d, WC = %d, CL = %d, HK = %d, WK = %d,\n" % (N1, W1, HC, WC, CL, HK, WK))
        f.write("  lifts = { %s },\n  c = {\n" % ", ".join("%d, %d" % (u, v) for u, v in L2))
        for ci in sorted(blobs):
            f.write('[%d]={"%s","%s","%s"},\n' % ((ci,) + tuple(base64.b64encode(x).decode("ascii") for x in blobs[ci])))
        f.write("  },\n}\n")
    fs = os.path.getsize(path)
    zs = len(zlib.compress(open(path, "rb").read(), 9))
    log("wrote %s: %.2f MB (zip about %.2f MB)" % (path, fs / 1e6, zs / 1e6))


if __name__ == "__main__":
    main()
