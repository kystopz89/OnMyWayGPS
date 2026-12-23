"""Walk grid for a whole continent, block by block (gen_walkgrid's field and 4-yd nodes per block).

    py gen_world.py --map 0 --out <dir> [--jobs 8] [--only r0,c0]

The continent's grid starts at the top-left corner of its ADT tiles. Blocks are BS x BS fine
(2-yd) columns (BS/64 clusters a side) plus a margin of one 4-yd cell on the east and south, so
the links out of a block's last row and column are made with the same data the next block uses.
Each block writes <out>/blocks/b_<r>_<c>.npz: its nodes (global key = cell * 64 + label), the
links that start in it, and the lifts found in it. build_world.py joins them.

Lifts (off unless WG_LIFTS=1: too many false ones under trees and in Undercity's tall halls; the
lift list from the shipped floor data is used instead, see build_world.py): a small patch (3 to 150 columns) of floor under
a high ceiling (SHAFT 15 yd or more, not open sky), and within 3 columns of it a floor high up in
that space (at least SHAFT over the patch, HEAD under the ceiling): the top landing. Not a lift
when the landing can be walked to from the patch within LIFT_WALK steps.
"""
import argparse
import heapq
import math
import os
import struct
import sys
import time
from collections import deque

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_walkgrid as g   # noqa: E402
import road_probe as rp    # noqa: E402

ROAD_MIN = 0.4            # road texture share that makes a 2-yd column road
TRAIL_WIDTH = 3.0         # yards either side of a trails.txt line


def trail_lines(cid, fname="trails.txt"):
    """trails.txt (or bridges.txt) -> [[(x, y), ...]] in world yards for this continent."""
    path = os.path.join(HERE, fname)
    if not os.path.exists(path):
        return []
    if not hasattr(g.gf, "log"):
        g.gf.log = []
    asg = {}
    for r in g.gf.wago_table("UiMapAssignment", "1.60.1.71139"):
        if r["OrderIndex"] == "0":
            asg[r["UiMapID"]] = (int(r["MapID"]), float(r["Region_0"]), float(r["Region_1"]), float(r["Region_3"]), float(r["Region_4"]))
    out = []
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts_ = [p.strip() for p in line.split(";")]
        if len(parts_) < 3 or parts_[0] not in asg:
            continue
        mp, n0, w0, n1, w1 = asg[parts_[0]]
        if mp != cid:
            continue
        pts = []
        for xy in parts_[2].split():
            px, py = [float(v) for v in xy.split(",")]
            pts.append((n1 - py / 100 * (n1 - n0), w1 - px / 100 * (w1 - w0)))
        out.append(pts)
    return out


def trail_notes(cid, fname="trails.txt"):
    """The name (second column) of each line trail_lines returns, in the same order."""
    path = os.path.join(HERE, fname)
    if not os.path.exists(path):
        return []
    asg = {}
    for r in g.gf.wago_table("UiMapAssignment", "1.60.1.71139"):
        if r["OrderIndex"] == "0":
            asg[r["UiMapID"]] = int(r["MapID"])
    out = []
    for line in open(path, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts_ = [p.strip() for p in line.split(";")]
        if len(parts_) < 3 or parts_[0] not in asg or asg[parts_[0]] != cid:
            continue
        out.append(parts_[1])
    return out


def road_columns(c, tiles, F, cid, bbox):
    """2-yd columns on a road texture (ROAD_MIN or more showing) or within TRAIL_WIDTH of a trail."""
    names = rp.gn.load_names()
    rules = rp.gn.road_rules()
    wts, (h, w) = rp.tex_weights(c, tiles, bbox, 2.0)
    road = np.zeros((F.H, F.W), bool)
    for f, A in wts.items():
        if rp.gn.is_road(names.get(f, ""), rules):
            road[:min(h, F.H), :min(w, F.W)] |= A[:F.H, :F.W] >= ROAD_MIN
    F.PAINT = road.copy()                   # (road by its texture alone; build_world.py narrows the traced rest)
    F.TRAIL = np.zeros((F.H, F.W), bool)
    ntrail = 0
    for pts in trail_lines(cid):
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            n = max(1, int(math.hypot(x2 - x1, y2 - y1)))
            for i in range(n + 1):
                x, y = x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n
                r, cc = int((F.N1 - x) / 2), int((F.W1 - y) / 2)
                k = int(math.ceil(TRAIL_WIDTH / 2))
                for dr in range(-k, k + 1):
                    for dc in range(-k, k + 1):
                        if 0 <= r + dr < F.H and 0 <= cc + dc < F.W and math.hypot(dr * 2, dc * 2) <= TRAIL_WIDTH + 1:
                            if not road[r + dr, cc + dc]:
                                ntrail += 1
                            road[r + dr, cc + dc] = True
                            F.TRAIL[r + dr, cc + dc] = True
    # bridges and stairs marked by hand (bridges.txt): no ground road here; bridge_roads puts the road on the
    # deck or stair (model floors where the column has one, else its ground)
    F.BRIDGE = np.zeros((F.H, F.W), bool)
    for pts in trail_lines(cid, "bridges.txt"):
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            n = max(1, int(math.hypot(x2 - x1, y2 - y1)))
            for i in range(n + 1):
                x, y = x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n
                r, cc = int((F.N1 - x) / 2), int((F.W1 - y) / 2)
                k = int(math.ceil(TRAIL_WIDTH / 2))
                for dr in range(-k, k + 1):
                    for dc in range(-k, k + 1):
                        if 0 <= r + dr < F.H and 0 <= cc + dc < F.W and math.hypot(dr * 2, dc * 2) <= TRAIL_WIDTH + 1:
                            F.BRIDGE[r + dr, cc + dc] = True
    return road, ntrail


BRIDGE_STEP = 4.0         # yd: (batch E) along a bridges.txt line a deck end is joined to the floor beside it this far over or under
BRIDGE_PAST = 4.0         # yd: ... looked for this far past the line's ends too


def bridge_links(F, cid):
    """(batch E) the author's marked bridges and stairs (bridges.txt) are walkable: along each line (and BRIDGE_PAST
    past its ends), where a building-model floor (a deck, a stair) has no link to the next 2-yd column the
    line goes to, it is joined to that column's floor nearest its height, within BRIDGE_STEP. The deck of
    the Silverpine bridge south of the Sepulcher ends 3.6 yd over the bank, so the collision data had no
    way onto it. Returns the number of links made."""
    FZ, FF, FR = F.FZ, F.FF, F.FR
    H, W, K = FZ.shape
    made = 0

    def link(r, c, r2, c2):
        nonlocal made
        if not (0 <= r < H and 0 <= c < W and 0 <= r2 < H and 0 <= c2 < W):
            return
        # (stored on the west / north one of the two: LE to col+1, LS to row+1; bit a*8+b, a on the stored one)
        if abs(r2 - r) + abs(c2 - c) != 1:
            return
        M = F.LE if r2 == r else F.LS
        if (r2, c2) > (r, c):
            ra, ca, rb, cb = r, c, r2, c2
        else:
            ra, ca, rb, cb = r2, c2, r, c
        za, zb = FZ[ra, ca], FZ[rb, cb]
        bits = int(M[ra, ca])
        for side in (0, 1):
            for i in range(K):
                zi = za[i] if side == 0 else zb[i]
                fi = FF[ra, ca, i] if side == 0 else FF[rb, cb, i]
                if np.isnan(zi) or fi != 0:
                    continue
                if any(bits >> ((i * 8 + j) if side == 0 else (j * 8 + i)) & 1 for j in range(K)):
                    continue
                best, bd = None, None
                for j in range(K):
                    zj = zb[j] if side == 0 else za[j]
                    roomj = FR[rb, cb, j] if side == 0 else FR[ra, ca, j]
                    if np.isnan(zj) or roomj < 1.5:
                        continue
                    d = abs(float(zj) - float(zi))
                    if d <= BRIDGE_STEP and (bd is None or d < bd):
                        best, bd = j, d
                if best is not None:
                    bit = (i * 8 + best) if side == 0 else (best * 8 + i)
                    bits |= 1 << bit
                    made += 1
        M[ra, ca] = np.uint64(bits)

    for pts in trail_lines(cid, "bridges.txt"):
        if len(pts) < 2:
            continue

        def past(a, b):
            d = math.hypot(a[0] - b[0], a[1] - b[1])
            return a if d < 0.01 else (a[0] + (a[0] - b[0]) / d * BRIDGE_PAST, a[1] + (a[1] - b[1]) / d * BRIDGE_PAST)
        pts = [past(pts[0], pts[1])] + list(pts) + [past(pts[-1], pts[-2])]
        cols = []
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            n = max(1, int(math.hypot(x2 - x1, y2 - y1) * 2))
            for i in range(n + 1):
                x, y = x1 + (x2 - x1) * i / n, y1 + (y2 - y1) * i / n
                rc = (int((F.N1 - x) / 2), int((F.W1 - y) / 2))
                if not cols or cols[-1] != rc:
                    cols.append(rc)
        for (r, c), (r2, c2) in zip(cols, cols[1:]):
            if r != r2 and c != c2:          # (diagonal: through both corners)
                link(r, c, r, c2)
                link(r, c2, r2, c2)
                link(r, c, r2, c)
                link(r2, c, r2, c2)
            else:
                link(r, c, r2, c2)
    return made


DECK_WATER = 1.0          # yd: a building-model floor this high over swimming water under it is a deck
DECK_GAP = 15.0           # ... or this high over any floor under it (a chasm; rocks, houses and terrace walls stand lower)
DECK_WIDE = 18.0          # yd: widest average a deck may have (wider: a hall, a square, the top of rocks)
DECK_MAX = 320.0          # yd: larger deck pieces (city halls, Ironforge) are left alone
DECK_APART = 12.0         # yd: shortest deck counted (end to end)
DECK_STEP = 3.0           # yd: a deck meets the road where it is within this height of the road's ground
DECK_NEAR = 10            # yd: ... and this near it (road paint often stops short of a bridge)
DECK_GROW = 20            # yd: a deck's approaches (model floors at its height joined to it) count with it
DECK_DETOUR = 2.5         # a bridge saves at least this many times its length against the ground way (or there is none)
DECK_SEARCH = 120.0       # yd round the deck looked at for the ground way


def bridge_roads(F):
    """Road on building-model floors (FF 0): (a) bridge decks: pieces of model floor over swimming water or a
    deep drop, with their approaches, that meet a road (DECK_STEP, DECK_NEAR) and where the ground way between
    the deck's two ends is missing or DECK_DETOUR times longer (not a wall top or a house beside a road); a
    piece cut by the block's edge counts when it is mostly over water; (b) any model floor under a trails.txt
    line. Returns (ROADK: H x W x K road per floor, [(x, y, yd, how, cells)]); WG_DEBUG_BRIDGE=1 prints each piece."""
    FZ, FF = F.FZ, F.FF
    H, W, K = FZ.shape
    ok = ~np.isnan(FZ)
    model = ok & (FF == 0)
    deck = np.zeros((H, W, K), bool)
    wetdeck = np.zeros((H, W, K), bool)
    for k in range(K):
        mk = model[:, :, k]
        if not mk.any():
            continue
        zk = FZ[:, :, k]
        below_z = np.full((H, W), -np.inf)
        below_f = np.zeros((H, W), np.uint8)
        for j in range(K):
            if j == k:
                continue
            zj = FZ[:, :, j]
            sel = ok[:, :, j] & (zj < zk - 0.5) & (zj > below_z)
            below_z[sel] = zj[sel]
            below_f[sel] = FF[:, :, j][sel]
        gap = zk - below_z
        over_w = mk & (below_z > -np.inf) & (below_f == 2) & (gap >= DECK_WATER)
        deck[:, :, k] = over_w | (mk & (below_z > -np.inf) & (gap >= DECK_GAP))
        wetdeck[:, :, k] = over_w
    ground_road = F.ROAD & (FF == 1).any(axis=2)
    gz = np.full((H, W), np.nan)
    for k in range(K):
        sel = ground_road & (FF[:, :, k] == 1) & np.isnan(gz)
        gz[sel] = FZ[:, :, k][sel]
    # ground surface for the shortcut test: top terrain floor, no way through deep water or up a step over 2 yd
    tz = np.full((H, W), np.nan)
    for k in range(K):
        sel = (FF[:, :, k] == 1) & ok[:, :, k] & ~(FZ[:, :, k] <= tz)
        tz[sel] = FZ[:, :, k][sel]
    tz[(FF == 2).any(axis=2)] = np.nan

    def shortcut(groups, GR, GC):
        # the deck is a bridge when walking on the ground between its two ends is
        # impossible near it or much longer (DECK_DETOUR) than straight: not a wall top or a house beside a road
        best = None
        for i, a in enumerate(groups):
            for b in groups[i + 1:]:
                dd = math.hypot(*(a - b))
                if best is None or dd > best[0]:
                    best = (dd, a, b)
        dd, a, b = best
        m_ = int(DECK_SEARCH / 2)
        ra, rb = max(0, GR.min() - m_), min(H, GR.max() + m_ + 1)
        ca, cb = max(0, GC.min() - m_), min(W, GC.max() + m_ + 1)
        T = tz[ra:rb, ca:cb]
        h_, w_ = T.shape

        def ground_near(p):
            r, c_ = int(round(p[0])) - ra, int(round(p[1])) - ca
            for k_ in range(0, 6):
                for dr in range(-k_, k_ + 1):
                    for dc in range(-k_, k_ + 1):
                        u, v = r + dr, c_ + dc
                        if 0 <= u < h_ and 0 <= v < w_ and not np.isnan(T[u, v]):
                            return (u, v)
            return None
        s0, s1 = ground_near(a), ground_near(b)
        if s0 is None or s1 is None:
            return True
        lim = dd * DECK_DETOUR + 10
        dist = {s0: 0.0}
        h = [(0.0, s0)]
        while h:
            d0, u = heapq.heappop(h)
            if u == s1:
                return False
            if d0 > dist[u] or d0 > lim:
                continue
            for dr, dc in N8:
                v = (u[0] + dr, u[1] + dc)
                if 0 <= v[0] < h_ and 0 <= v[1] < w_ and not np.isnan(T[v]) and abs(T[v] - T[u]) <= 2.0:
                    nd = d0 + (1.414 if dr and dc else 1.0)
                    if nd < dist.get(v, 1e18):
                        dist[v] = nd
                        heapq.heappush(h, (nd, v))
        return True

    D2 = deck.any(axis=2)
    roadk = np.zeros((H, W, K), bool)
    found = []
    seen = np.zeros((H, W), bool)
    N8 = ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1))
    R5 = DECK_NEAR // 2
    for r0, c0 in zip(*np.nonzero(D2)):
        if seen[r0, c0]:
            continue
        q = deque([(r0, c0)]); seen[r0, c0] = True; cells = []
        while q:
            r, c_ = q.popleft(); cells.append((r, c_))
            for dr, dc in N8:
                a, b = r + dr, c_ + dc
                if 0 <= a < H and 0 <= b < W and D2[a, b] and not seen[a, b]:
                    seen[a, b] = True; q.append((a, b))
        rs = [p[0] for p in cells]; cs = [p[1] for p in cells]
        size = math.hypot(max(rs) - min(rs), max(cs) - min(cs)) * 2
        if size > DECK_MAX or len(cells) < 3:
            continue
        R = np.array(rs); C = np.array(cs)
        # a bridge is narrow (a wide piece is a hall, a square or the top of rocks)
        if len(cells) * 4.0 / max(size, 2.0) > DECK_WIDE:
            continue
        zs = FZ[R, C][deck[R, C]]
        zlo, zhi = zs.min() - DECK_STEP, zs.max() + DECK_STEP
        # the deck's own approaches: model floors at its heights joined to it, up to DECK_GROW yd out
        inband = lambda a, b: model[a, b] & (FZ[a, b] >= zlo) & (FZ[a, b] <= zhi)
        dist = {p: 0 for p in cells}
        q = deque(cells)
        while q:
            r, c_ = q.popleft()
            if dist[(r, c_)] >= DECK_GROW // 2:
                continue
            for dr, dc in N8:
                a, b = r + dr, c_ + dc
                if 0 <= a < H and 0 <= b < W and (a, b) not in dist and inband(a, b).any():
                    dist[(a, b)] = dist[(r, c_)] + 1; q.append((a, b))
        # contact: a floor of the piece within DECK_NEAR yd of road ground at about its height
        cont = []
        for (r, c_) in dist:
            zd = FZ[r, c_][inband(r, c_)]
            if not len(zd):
                continue
            zg = gz[max(0, r - R5):r + R5 + 1, max(0, c_ - R5):c_ + R5 + 1]
            zg = zg[~np.isnan(zg)]
            if len(zg) and (np.abs(zd[:, None] - zg[None, :]) <= DECK_STEP).any():
                cont.append((r, c_))
        cs_ = set(cont); groups = []
        while cs_:
            s = cs_.pop(); grp = [s]; qq = [s]
            while qq:
                r, c_ = qq.pop()
                for dr, dc in N8:
                    v = (r + dr, c_ + dc)
                    if v in cs_:
                        cs_.discard(v); grp.append(v); qq.append(v)
            groups.append(np.mean(grp, axis=0))
        apart = max((math.hypot(*(a - b)) * 2 for i, a in enumerate(groups) for b in groups[i + 1:]), default=0.0)
        GR = np.array([p[0] for p in dist]); GC = np.array([p[1] for p in dist])
        edge = GR.min() == 0 or GC.min() == 0 or GR.max() == H - 1 or GC.max() == W - 1
        # the deck's two ends along its long side
        P_ = np.stack([GR, GC], axis=1).astype(float)
        if len(P_) >= 2:
            ev = np.linalg.eigh(np.cov(P_.T))[1][:, -1]
            pr_ = P_ @ ev
            ends = [P_[int(np.argmin(pr_))], P_[int(np.argmax(pr_))]]
        else:
            ends = [P_[0], P_[0]]
        sc = bool(groups) and math.hypot(*(ends[0] - ends[1])) * 2 >= DECK_APART and shortcut(ends, GR, GC)
        if os.environ.get("WG_DEBUG_BRIDGE"):
            print("deck piece at %.0f, %.0f: %d cells, %d contact groups, %.0f yd apart, shortcut %s" % (
                F.N1 - (GR.mean() + 0.5) * 2, F.W1 - (GC.mean() + 0.5) * 2, len(cells), len(groups), apart, sc))
        if sc or (edge and groups and wetdeck[R, C].any(axis=1).mean() >= 0.5):
            for (r, c_) in dist:
                roadk[r, c_] |= inband(r, c_)
            found.append((F.N1 - (GR.mean() + 0.5) * 2, F.W1 - (GC.mean() + 0.5) * 2, size, "bridge" if sc else "edge",
                          np.stack([F.N1 - (GR + 0.5) * 2, F.W1 - (GC + 0.5) * 2], axis=1)))
    F.ROADT = roadk | (F.PAINT[:, :, None] & (FF == 1))      # road that isn't only a traced trail's band
    roadk |= (F.ROAD[:, :, None] & (FF == 1))
    # not a city's rooms far under the ground a trail runs on (Undercity under the Ruins of Lordaeron, where the
    # terrain has holes or water below: there the nearest ground's height counts)
    ref = tz
    if np.isnan(tz).any() and not np.isnan(tz).all():
        from scipy.ndimage import distance_transform_edt
        near = distance_transform_edt(np.isnan(tz), return_distances=False, return_indices=True)
        ref = tz[near[0], near[1]]
    deep = ok & (np.where(ok, FZ, 0) < np.nan_to_num(ref, nan=-1e9)[:, :, None] - 40)
    tr = getattr(F, "TRAIL", None)
    if tr is not None and tr.any():
        roadk |= tr[:, :, None] & model & ~deep
    br = getattr(F, "BRIDGE", None)
    if br is not None and br.any():
        hasm = model.any(axis=2)
        for rk in (roadk, F.ROADT):
            rk |= (br & hasm)[:, :, None] & model & ~deep
            rk |= (br & ~hasm)[:, :, None] & ok & (FF == 1)
    return roadk, found


def road_walls(F, road):
    """Road columns next to road columns whose ground floors are about level but not linked: a wall
    across a road (a gate the collision closes, or a road painted through a wall). World (x, y)."""
    out = []
    isT = F.FF == 1
    has = isT.any(axis=2)
    ti = np.argmax(isT, axis=2)
    zt = np.take_along_axis(F.FZ, ti[:, :, None], axis=2)[:, :, 0]
    for kind in ("E", "S"):
        if kind == "E":
            A, B, M = (slice(None), slice(0, F.W - 1)), (slice(None), slice(1, F.W)), F.LE[:, :F.W - 1]
        else:
            A, B, M = (slice(0, F.H - 1), slice(None)), (slice(1, F.H), slice(None)), F.LS[:F.H - 1]
        both = road[A] & road[B] & has[A] & has[B] & (np.abs(zt[A] - zt[B]) <= g.CLIMB_T)
        bit = np.left_shift(np.uint64(1), (ti[A] * 8 + ti[B]).astype(np.uint64))
        blocked = both & ((M & bit) == 0)
        rr, cc = np.nonzero(blocked)
        for r, c_ in zip(rr.tolist(), cc.tolist()):
            out.append((F.N1 - (r + 0.5) * 2, F.W1 - (c_ + 0.5) * 2))
    return out

BS = 1024                 # fine columns per block side (2048 yd, 16 clusters)
SHAFT = 15.0
LIFT_WALK = 400           # 2-yd steps (800 yd)


def continent_box(c, cid):
    wdt = c.le(g.pt.WDT[cid])
    maid = dict(g.casc.pedacos_wow(wdt))["MAID"]
    tiles = {}
    for i in range(4096):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            tiles[(i // 64, i % 64)] = v
    rows = [t[0] for t in tiles]
    cols = [t[1] for t in tiles]
    N1 = g.TOPO - min(rows) * g.TILE
    W1 = g.TOPO - min(cols) * g.TILE
    N0 = g.TOPO - (max(rows) + 1) * g.TILE
    W0 = g.TOPO - (max(cols) + 1) * g.TILE
    return tiles, (N0, N1, W0, W1)


def lifts_in(F):
    """[(r, c, k bottom, r, c, k top)] in the block's fine grid."""
    FZ, FF, FR, LE, LS = F.FZ, F.FF, F.FR, F.LE, F.LS
    H, W, K = FZ.shape
    cand = (FR >= SHAFT) & (FR < 999) & ~np.isnan(FZ) & (FF != 2)
    cs = set(map(tuple, np.argwhere(cand).tolist()))
    seen, out = set(), []

    def linked(r, c, k, r2, c2):
        if r2 == r and c2 == c + 1:
            m = int(LE[r, c]); return [j for j in range(K) if m >> (k * 8 + j) & 1]
        if r2 == r and c2 == c - 1:
            return [j for j in range(K) if int(LE[r2, c2]) >> (j * 8 + k) & 1]
        if r2 == r + 1 and c2 == c:
            m = int(LS[r, c]); return [j for j in range(K) if m >> (k * 8 + j) & 1]
        if r2 == r - 1 and c2 == c:
            return [j for j in range(K) if int(LS[r2, c2]) >> (j * 8 + k) & 1]
        return []
    for s in cs:
        if s in seen:
            continue
        grp, todo = [], [s]
        seen.add(s)
        while todo:
            r, c, k = todo.pop()
            grp.append((r, c, k))
            if len(grp) > 400:
                continue
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    for j in range(K):
                        q = (r + dr, c + dc, j)
                        if q in cs and q not in seen and abs(FZ[q] - FZ[r, c, k]) <= 2:
                            seen.add(q)
                            todo.append(q)
        if not 3 <= len(grp) <= 150:
            continue
        z1 = min(float(FZ[p]) for p in grp)
        top = min(float(FZ[p] + FR[p]) for p in grp)
        cells = set((p[0], p[1]) for p in grp)
        rs = [p[0] for p in grp]
        cl = [p[1] for p in grp]
        best = None
        for r in range(max(0, min(rs) - 3), min(H, max(rs) + 4)):
            for c in range(max(0, min(cl) - 3), min(W, max(cl) + 4)):
                if (r, c) in cells:
                    continue
                for j in range(K):
                    z = FZ[r, c, j]
                    if z == z and z1 + SHAFT <= z <= top - g.HEAD and FF[r, c, j] != 2 and (best is None or z > best[3]):
                        best = (r, c, j, float(z))
        if not best:
            continue
        # a pit or a cliff you can walk round is not a lift
        goal = best[:3]
        start = grp[len(grp) // 2]
        dist = {start: 0}
        q = deque([start])
        walked = False
        while q:
            u = q.popleft()
            if u == goal:
                walked = True
                break
            if dist[u] >= LIFT_WALK:
                continue
            for r2, c2 in ((u[0] + 1, u[1]), (u[0] - 1, u[1]), (u[0], u[1] + 1), (u[0], u[1] - 1)):
                if 0 <= r2 < H and 0 <= c2 < W:
                    for j in linked(u[0], u[1], u[2], r2, c2):
                        v = (r2, c2, j)
                        if v not in dist:
                            dist[v] = dist[u] + 1
                            q.append(v)
        if walked:
            continue
        out.append(start + goal)
    return out


def do_block(args):
    out, cid, box, br, bc, need_keys = args
    t0 = time.time()
    path = os.path.join(out, "blocks", "b_%d_%d.npz" % (br, bc))
    if os.path.exists(path):
        return path, "cached", 0
    g.QUIET = True
    global _client
    try:
        _client
    except NameError:
        _client = None
    if _client is None:
        c = g.pt.open_client(g.pt.DEFAULT_WOW, None)
        tiles, _ = continent_box(c, cid)
        _client = (c, tiles)
    c, tiles = _client
    N0, N1, W0, W1 = box
    r0, c0 = br * BS, bc * BS
    bn1, bw1 = N1 - r0 * 2, W1 - c0 * 2
    bbox = (bn1 - (BS + 2) * 2, bn1, bw1 - (BS + 2) * 2, bw1)
    need = {}
    for t, ids in tiles.items():
        tn1, tn0 = g.TOPO - t[0] * g.TILE, g.TOPO - (t[0] + 1) * g.TILE
        tw1, tw0 = g.TOPO - t[1] * g.TILE, g.TOPO - (t[1] + 1) * g.TILE
        if tn0 <= bbox[1] + 60 and tn1 >= bbox[0] - 60 and tw0 <= bbox[3] + 60 and tw1 >= bbox[2] - 60:
            need[t] = ids
    if not need:
        np.savez_compressed(path, empty=1)
        return path, "empty", 0
    P, walk, steep, L, stats = g.collect(c, need, bbox)
    ground = g.GroundFine(c, tiles)
    F = g.Field(bbox)
    F.ROAD, ntrail = road_columns(c, tiles, F, cid, bbox)
    F.KEEP = F.ROAD | F.BRIDGE              # (roads and traced trails stay walkable however steep the ground)
    F.build(ground, P, walk, steep, L)
    nbl = bridge_links(F, cid)
    F.ROADK, bridges = bridge_roads(F)
    rwalls = road_walls(F, F.ROAD)
    nodes, E, CN, (HCb, WCb) = g.coarse(F)
    WCg = int(math.ceil((W1 - W0) / 4))
    R0, C0 = r0 // 2, c0 // 2
    lb = nodes["blk"]
    lr, lc = lb // WCb, lb % WCb
    gcell = (lr + R0) * WCg + (lc + C0)
    key = gcell * 64 + nodes["lab"]
    inside = (lr < BS // 2) & (lc < BS // 2)
    # links: keep those that start or end inside the block (not margin to margin)
    a, b = E[:, 0], E[:, 1]
    keepE = inside[a] | inside[b]
    EK = np.stack([key[a[keepE]], key[b[keepE]]], axis=1)
    lifts = []
    for (r, c_, k, r2, c2, j) in (lifts_in(F) if os.environ.get("WG_LIFTS") else []):
        u, v = CN[r, c_, k], CN[r2, c2, j]
        if u >= 0 and v >= 0 and (inside[u] or inside[v]):
            lifts.append((key[u], key[v], N1 - (r0 + r + 0.5) * 2, W1 - (c0 + c_ + 0.5) * 2, float(F.FZ[r, c_, k]),
                          N1 - (r0 + r2 + 0.5) * 2, W1 - (c0 + c2 + 0.5) * 2, float(F.FZ[r2, c2, j])))
    Dr = nodes["drops"]
    keepD = inside[Dr[:, 0]] | inside[Dr[:, 1]] if len(Dr) else np.zeros(0, bool)
    DK = np.stack([key[Dr[keepD, 0]], key[Dr[keepD, 1]]], axis=1) if len(Dr) else np.zeros((0, 2), np.int64)
    # what each stretch of too steep ground touches (drop_steep): (node key, or -(world column) - 1, stretch, way)
    S = F.SCR
    WF = int(math.ceil((W1 - W0) / 2)) + 4
    ss = S[S[:, 2] == 3]
    S = S[S[:, 2] != 3]
    k_ = S[:, 0] >= 0
    nd = CN.ravel()[S[k_, 0]]
    q_ = -S[~k_, 0] - 1
    SK = np.concatenate([np.column_stack([key[nd], S[k_, 1:]])[nd >= 0],
                         np.column_stack([-((q_ // F.W + r0) * WF + q_ % F.W + c0) - 1, S[~k_, 1:]]), ss])
    SK = np.unique(SK, axis=0)
    sel = np.nonzero(inside)[0]
    np.savez_compressed(path, key=key[sel], z=nodes["z"][sel].astype(np.float32), zmax=nodes["zmax"][sel].astype(np.float32),
                        n=nodes["n"][sel].astype(np.int32), wet=nodes["wet"][sel], ter=nodes["ter"][sel].astype(np.float32),
                        qm=nodes["qm"][sel].astype(np.uint8), road=nodes["road"][sel], roadt=nodes["roadt"][sel], E=EK, D=DK, S=SK, lifts=np.array(lifts, np.float64).reshape(-1, 8),
                        rwalls=np.array(rwalls, np.float64).reshape(-1, 2), ntrail=ntrail,
                        bridges=np.array([b[:3] for b in bridges], np.float64).reshape(-1, 3),
                        bridge_cells=np.concatenate([np.column_stack([b[4], np.full(len(b[4]), i)]) for i, b in enumerate(bridges)])
                        if bridges else np.zeros((0, 3)))
    return path, "%d nodes, %d links, %d lifts, %d tris, %d bridge links" % (len(sel), len(EK), len(lifts), len(P), nbl), time.time() - t0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--out", required=True)
    ap.add_argument("--jobs", type=int, default=6)
    ap.add_argument("--only", default=None)
    a = ap.parse_args()
    os.makedirs(os.path.join(a.out, "blocks"), exist_ok=True)
    c = g.pt.open_client(g.pt.DEFAULT_WOW, None)
    tiles, box = continent_box(c, a.map)
    N0, N1, W0, W1 = box
    HB = int(math.ceil((N1 - N0) / 2 / BS))
    WB = int(math.ceil((W1 - W0) / 2 / BS))
    HCg, WCg = int(math.ceil((N1 - N0) / 4)), int(math.ceil((W1 - W0) / 4))
    np.savez(os.path.join(a.out, "meta.npz"), box=np.array(box), HC=HCg, WC=WCg, BS=BS, cid=a.map)
    g.log("map %d: %d tiles, box %s, %d x %d blocks, grid %d x %d cells" % (a.map, len(tiles), [round(v) for v in box], HB, WB, HCg, WCg))
    jobs = []
    for br in range(HB):
        for bc in range(WB):
            if a.only and (br, bc) != tuple(int(v) for v in a.only.split(",")):
                continue
            jobs.append((a.out, a.map, box, br, bc, None))
    t0 = time.time()
    if a.jobs <= 1:
        for j in jobs:
            p, what, dt = do_block(j)
            g.log("  %s: %s (%.0fs)" % (os.path.basename(p), what, dt))
    else:
        from multiprocessing import Pool
        with Pool(a.jobs) as pool:
            for p, what, dt in pool.imap_unordered(do_block, jobs):
                g.log("  %s: %s (%.0fs, total %.0fs)" % (os.path.basename(p), what, dt, time.time() - t0))
    g.log("done in %.0fs" % (time.time() - t0))


if __name__ == "__main__":
    main()
