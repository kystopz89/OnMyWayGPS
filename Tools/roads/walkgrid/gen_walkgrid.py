"""PROTOTYPE (not used by the add-on): walkable grid from the client's own collision.

Reads, for a box of the world, the ground (ADT heights, holes, water), every building model (WMO)
with its doodads and liquids, and every placed prop (M2) that has a collision mesh. From that:

1. A fine 2-yard height field: per 2-yard column, every floor you can stand on (walkable surface,
   HEAD yards of room above), up to K per column (stacked floors: bridges, houses, Undercity).
   Water deeper than SWIM_DEPTH becomes a swim surface.
2. Links between neighbouring columns' floors: height step within the climb limit and no wall
   (a steep face crossing the link between the two column centres at body height).
3. Coarse 4-yard cells: the floors of a 2 x 2 block of columns that link to each other inside the
   block are one node. A wall through a cell makes two nodes, so the coarse grid keeps the walls.
4. Clusters of CL x CL cells (HPA*): entrances on cluster borders and the walking cost between
   the entrances inside each cluster (two cost sets: swimming allowed / avoided).

    py gen_walkgrid.py --box N0,N1,W0,W1 --out <dir>

Writes <dir>/grid.npz (the coarse graph, for checks and pictures) and <dir>/WalkGrid0.lua (the
data in the form the prototype runtime reads). Clean-room: our own code, ideas only.
"""
import argparse
import heapq
import math
import os
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROADS = os.path.dirname(HERE)
sys.path.insert(0, ROADS)
os.chdir(ROADS)
import gen_floors as gf          # noqa: E402
import gen_bridges as gb         # noqa: E402  (M2 collision reader, ground water)

pw, casc, gt, pt = gf.pw, gf.casc, gf.gt, gf.pt
TOPO, TILE = gt.TOPO, gt.TILE

RES = 2.0              # fine column size (yards)
K = 8                  # most floors kept per fine column
HEAD = float(os.environ.get("WG_HEAD", "2.0"))              # room needed over a floor
DROP_MIN, DROP_MAX = 2.0, 50.0   # a ledge you can step off (higher falls may kill)
STEP = 1.5             # floors closer than this in a column are one floor (the upper is kept)
CLIMB_T = 2.4          # most height change between neighbouring ground (terrain) columns (~50 deg)
CLIMB = float(os.environ.get("WG_CLIMB", "1.9"))             # the same where a model floor is involved (stairs, ramps)
JUMP = float(os.environ.get("WG_JUMP", "1.0"))   # a wall lower than this over the higher floor does not block (step over it)
GAP = float(os.environ.get("WG_GAP", "2.6"))               # a wall whose bottom is this far or more over the higher floor can be walked under
SWIM_DEPTH = 1.6       # water at least this deep over a floor: you swim at its surface
WALK_NZ = math.cos(math.radians(50))
STEEP_NZ = 0.5         # faces steeper than 60 degrees are walls
FACE = float(os.environ.get("WG_FACE", "50.5"))    # ground (terrain) faces steeper than this can't be stood on (the client's limit is 50); 0 = off
FACE_NZ = math.cos(math.radians(FACE))
FACE_TRY = ((0, 0), (0.6, 0), (-0.6, 0), (0, 0.6), (0, -0.6))   # yd: a column is too steep when the ground is at all of these
CHUNK = 256            # fine columns per processing chunk side
MIN_COMP = 6           # coarse components smaller than this are dropped (roofs, wall tops)
QUIET = False
CL = 32                # coarse cells per cluster side (128 yards)
SWIM_COST = (1.5, 25.0)   # cost factor of a swim node: (swimming on, swimming off)
LIFT_COST = 150.0
CAND = gf.CAND


def log(*a):
    print(*a, flush=True)


# ------------------------------------------------------------------ reading the client
def open_box(box, cid=0):
    c = pt.open_client(pt.DEFAULT_WOW, None)
    wdt = c.le(pt.WDT[cid])
    maid = dict(casc.pedacos_wow(wdt))["MAID"]
    tiles = {}
    for i in range(4096):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            tiles[(i // 64, i % 64)] = v
    N0, N1, W0, W1 = box
    need = {}
    for t, ids in tiles.items():
        tn1, tn0 = TOPO - t[0] * TILE, TOPO - (t[0] + 1) * TILE
        tw1, tw0 = TOPO - t[1] * TILE, TOPO - (t[1] + 1) * TILE
        if tn0 <= N1 + 60 and tn1 >= N0 - 60 and tw0 <= W1 + 60 and tw1 >= W0 - 60:
            need[t] = ids
    return c, tiles, need


def quat(qx, qy, qz, qw):
    x, y, z, w_ = qx, qy, qz, qw
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w_), 2 * (x * z + y * w_)],
                     [2 * (x * y + z * w_), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w_)],
                     [2 * (x * z - y * w_), 2 * (y * z + x * w_), 1 - 2 * (x * x + y * y)]])


def tri_flags(p, oriented_nz=None):
    nr = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
    ln = np.linalg.norm(nr, axis=1)
    nz = np.abs(nr[:, 2]) / np.where(ln > 0, ln, 1)
    if oriented_nz is not None:
        walk = oriented_nz >= WALK_NZ
    else:
        walk = nz >= WALK_NZ
    steep = nz < STEEP_NZ
    return walk, steep


WMO_CACHE = {}


def collect(c, need, box):
    """All collision triangles in the box (world: north, west, z) + walk / steep flags, and the
    WMO liquid samples (north, west, z)."""
    N0, N1, W0, W1 = box
    tris, walks, steeps, liq = [], [], [], []
    stats = {"wmo": 0, "wmo_tris": 0, "doodads": 0, "dood_tris": 0, "props": 0, "prop_tris": 0}
    cache = WMO_CACHE
    seen = set()
    zero = np.zeros(3)

    def inbox(P):
        return (P[:, :, 0].max() >= N0 - 8 and P[:, :, 0].min() <= N1 + 8 and
                P[:, :, 1].max() >= W0 - 8 and P[:, :, 1].min() <= W1 + 8)

    def add(P, walk, steep, kind):
        if not len(P):
            return
        m = ((P[:, :, 0].max(1) >= N0 - 8) & (P[:, :, 0].min(1) <= N1 + 8) &
             (P[:, :, 1].max(1) >= W0 - 8) & (P[:, :, 1].min(1) <= W1 + 8))
        tris.append(P[m].astype(np.float32))
        walks.append(walk[m])
        steeps.append(steep[m])
        stats[kind] += int(m.sum())

    for t, ids in need.items():
        for e in pw.modf_entries(c, ids):
            if e["uid"] in seen or not e["fdid"]:
                continue
            seen.add(e["uid"])
            n0, n1, w0, w1 = gf.world_box(e)
            if n1 < N0 - 8 or n0 > N1 + 8 or w1 < W0 - 8 or w0 > W1 + 8:
                continue
            m = pw.read_wmo(c, e["fdid"], cache)
            if not m:
                continue
            stats["wmo"] += 1
            V, T, IN, bbox, ng, NRM = m[:6]
            Pw = gf.world(pw.place(V, CAND, e["rot"], e["pos"], e["scale"]))
            Nw = gf.world(pw.place(NRM, CAND, e["rot"], zero, 1.0)) - gf.world(np.zeros((1, 3)))
            p = Pw[T]
            nrm = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
            ln = np.linalg.norm(nrm, axis=1)
            vn = Nw[T].sum(axis=1)
            flip = np.sign((nrm * vn).sum(axis=1))
            flip[flip == 0] = 1
            onz = nrm[:, 2] * flip / np.where(ln > 0, ln, 1)
            if not np.abs(vn).sum():
                onz = np.abs(onz)
            walk, steep = tri_flags(p, onz)
            add(p, walk, steep, "wmo_tris")
            # liquids (canals, pools)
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
                Lp = np.stack([cx_ + I * gf.LIQ_UNIT, cy_ + J * gf.LIQ_UNIT, zz_], axis=1)
                liq.append(gf.world(pw.place(Lp, CAND, e["rot"], e["pos"], e["scale"])))
            # doodads of the placement's doodad sets
            root = c.le(e["fdid"])
            rc = {nmx: (o, n) for nmx, o, n in pw.chunks(root)}
            if "MODD" not in rc:
                continue
            modi = []
            if "MODI" in rc:
                o, n = rc["MODI"]
                modi = list(struct.unpack_from("<%dI" % (n // 4), root, o))
            sets = []
            if "MODS" in rc:
                o, n = rc["MODS"]
                for i in range(n // 32):
                    nmb, start, count = struct.unpack_from("<20sII", root, o + i * 32)
                    sets.append((start, count))
            o, n = rc["MODD"]
            want = set(range(sets[0][0], sets[0][0] + sets[0][1])) if sets else set()
            ns_ = e.get("nameset", 0)
            if sets and 0 < ns_ < len(sets):
                want |= set(range(sets[ns_][0], sets[ns_][0] + sets[ns_][1]))
            for i in range(n // 40):
                ofs_flags, tx, ty, tz, qx, qy, qz, qw, sc, color = struct.unpack_from("<I3f4ffI", root, o + i * 40)
                if want and i not in want:
                    continue
                idx = ofs_flags & 0xFFFFFF
                fd = modi[idx] if idx < len(modi) else None
                if not fd:
                    continue
                mm = gb.m2_read(c, fd)
                if not mm:
                    continue
                Vl = mm[0] @ quat(qx, qy, qz, qw).T * sc + np.array([tx, ty, tz])
                Pd = gf.world(pw.place(Vl, CAND, e["rot"], e["pos"], e["scale"]))[mm[1]]
                if not inbox(Pd):
                    continue
                stats["doodads"] += 1
                w_, s_ = tri_flags(Pd)
                add(Pd, w_, s_, "dood_tris")
    seenp = set()
    for t, ids in need.items():
        obj = c.le(ids[1]) if ids[1] else None
        if not obj:
            continue
        ch = {nm: (o, n) for nm, o, n in pw.chunks(obj)}
        if "MDDF" not in ch:
            continue
        o, n = ch["MDDF"]
        for i in range(n // 36):
            fd, uid, px, py, pz, rx, ry, rz, sc, fl = struct.unpack_from("<II3f3fHH", obj, o + i * 36)
            if not fl & 0x40 or uid in seenp:
                continue
            seenp.add(uid)
            wn, wwp = TOPO - pz, TOPO - px
            if not (N0 - 60 <= wn <= N1 + 60 and W0 - 60 <= wwp <= W1 + 60):
                continue
            mm = gb.m2_read(c, fd)
            if not mm:
                continue
            Pp = gf.world(pw.place(mm[0], CAND, np.array([rx, ry, rz]), np.array([px, py, pz]),
                                   sc / 1024.0 if sc else 1.0))[mm[1]]
            if not inbox(Pp):
                continue
            stats["props"] += 1
            w_, s_ = tri_flags(Pp)
            add(Pp, w_, s_, "prop_tris")
    P = np.concatenate(tris) if tris else np.zeros((0, 3, 3), np.float32)
    L = np.concatenate(liq) if liq else np.zeros((0, 3))
    if not tris:
        return P, np.zeros(0, bool), np.zeros(0, bool), L, stats
    return P, np.concatenate(walks), np.concatenate(steeps), L, stats


# ------------------------------------------------------------------ rasterising
def ray_hits(tr, tc, tz, r0, c0, h, w, budget=3_000_000):
    """Vertical rays at column centres of the window rows r0..r0+h-1, cols c0..c0+w-1 against
    triangles (fine-grid coords tr, tc: M x 3; heights tz: M x 3). -> (row, col, z, tri index)."""
    rmin = np.maximum(np.ceil(tr.min(1) - 0.5), r0).astype(np.int64)
    rmax = np.minimum(np.floor(tr.max(1) - 0.5), r0 + h - 1).astype(np.int64)
    cmin = np.maximum(np.ceil(tc.min(1) - 0.5), c0).astype(np.int64)
    cmax = np.minimum(np.floor(tc.max(1) - 0.5), c0 + w - 1).astype(np.int64)
    nr = np.maximum(rmax - rmin + 1, 0)
    nc = np.maximum(cmax - cmin + 1, 0)
    tot = nr * nc
    sel = np.nonzero(tot > 0)[0]
    outR, outC, outZ, outI = [], [], [], []
    i = 0
    cs = np.cumsum(tot[sel])
    while i < len(sel):
        start = cs[i] - tot[sel[i]]
        j = int(np.searchsorted(cs, start + budget, side="right"))
        j = max(j, i + 1)
        part = sel[i:j]
        tp = tot[part]
        idx = np.repeat(part, tp)
        off = np.arange(int(tp.sum())) - np.repeat(np.cumsum(tp) - tp, tp)
        R = rmin[idx] + off // nc[idx]
        C = cmin[idx] + off % nc[idx]
        y = R + 0.5
        x = C + 0.5
        r1, r2, r3 = tr[idx, 0], tr[idx, 1], tr[idx, 2]
        c1, c2, c3 = tc[idx, 0], tc[idx, 1], tc[idx, 2]
        det = (r2 - r3) * (c1 - c3) + (c3 - c2) * (r1 - r3)
        ok = np.abs(det) > 1e-9
        det = np.where(ok, det, 1)
        l1 = ((r2 - r3) * (x - c3) + (c3 - c2) * (y - r3)) / det
        l2 = ((r3 - r1) * (x - c3) + (c1 - c3) * (y - r3)) / det
        l3 = 1 - l1 - l2
        m = ok & (l1 >= -1e-6) & (l2 >= -1e-6) & (l3 >= -1e-6)
        z = l1 * tz[idx, 0] + l2 * tz[idx, 1] + l3 * tz[idx, 2]
        outR.append(R[m]); outC.append(C[m]); outZ.append(z[m]); outI.append(idx[m])
        i = j
    if not outR:
        e = np.zeros(0, np.int64)
        return e, e, np.zeros(0), e
    return np.concatenate(outR), np.concatenate(outC), np.concatenate(outZ), np.concatenate(outI)


def wall_crossings(tr, tc, tz, r0, c0, h, w):
    """Where steep triangles cross the links between column centres, and at what heights.
    Each triangle meets a line of column centres along a short span (two edge crossings); the part
    of that span on each link (centre to centre) gives the triangle's height range on that link.
    -> {"E": rows (row, col, zlo, zhi) for the link (row, col)-(row, col+1), "S": ... (row+1, col)}."""
    out = {}
    for kind in ("E", "S"):
        # E links run along y = r + 0.5 (rows are y = tr, cols are x = tc); S links along x = c + 0.5
        A, B = (tr, tc) if kind == "E" else (tc, tr)
        lo_lim, hi_lim = (r0, r0 + h - 1) if kind == "E" else (c0, c0 + w - 1)
        Ls, Ts, Bs, Zs = [], [], [], []
        for p, q in ((0, 1), (1, 2), (2, 0)):
            a1, a2, b1, b2, z1, z2 = A[:, p], A[:, q], B[:, p], B[:, q], tz[:, p], tz[:, q]
            amin, amax = np.minimum(a1, a2), np.maximum(a1, a2)
            k0 = np.maximum(np.ceil(amin - 0.5), lo_lim).astype(np.int64)
            k1 = np.minimum(np.floor(amax - 0.5), hi_lim).astype(np.int64)
            n = np.maximum(k1 - k0 + 1, 0)
            n[amax - amin < 1e-9] = 0
            sel = np.nonzero(n)[0]
            if not len(sel):
                continue
            idx = np.repeat(sel, n[sel])
            off = np.arange(len(idx)) - np.repeat(np.cumsum(n[sel]) - n[sel], n[sel])
            line = k0[idx] + off
            t = (line + 0.5 - a1[idx]) / (a2[idx] - a1[idx])
            Ls.append(line); Ts.append(idx)
            Bs.append(b1[idx] + t * (b2[idx] - b1[idx]))
            Zs.append(z1[idx] + t * (z2[idx] - z1[idx]))
        if not Ls:
            out[kind] = np.zeros((0, 4))
            continue
        line, tri, b, z = np.concatenate(Ls), np.concatenate(Ts), np.concatenate(Bs), np.concatenate(Zs)
        # per (line, triangle): the span between its two extreme crossings
        key = line * (len(tr) + 1) + tri
        o = np.lexsort((b, key))
        key, line, b, z = key[o], line[o], b[o], z[o]
        st = np.r_[0, np.nonzero(np.diff(key))[0] + 1]
        en = np.r_[st[1:], len(key)] - 1
        Ln, b1, z1, b2, z2 = line[st], b[st], z[st], b[en], z[en]
        # links k (centre k+0.5 .. k+1.5) the span touches
        k0 = np.floor(b1 - 0.5).astype(np.int64)
        k1 = np.floor(b2 - 0.5).astype(np.int64)
        lim0, lim1 = (c0 - 1, c0 + w - 1) if kind == "E" else (r0 - 1, r0 + h - 1)
        k0 = np.maximum(k0, lim0)
        k1 = np.minimum(k1, lim1)
        n = np.maximum(k1 - k0 + 1, 0)
        sel = np.nonzero(n)[0]
        idx = np.repeat(sel, n[sel])
        off = np.arange(len(idx)) - np.repeat(np.cumsum(n[sel]) - n[sel], n[sel])
        k = k0[idx] + off
        s0 = np.maximum(b1[idx], k + 0.5)
        s1 = np.minimum(b2[idx], k + 1.5)
        db = b2[idx] - b1[idx]
        flat = db < 1e-9
        dbs = np.where(flat, 1, db)
        za = np.where(flat, z1[idx], z1[idx] + (s0 - b1[idx]) / dbs * (z2[idx] - z1[idx]))
        zb = np.where(flat, z2[idx], z1[idx] + (s1 - b1[idx]) / dbs * (z2[idx] - z1[idx]))
        zlo, zhi = np.minimum(za, zb), np.maximum(za, zb)
        if kind == "E":
            rr, cc = Ln[idx], k
        else:
            rr, cc = k, Ln[idx]
        out[kind] = np.stack([rr, cc, zlo, zhi], axis=1)
    return out


# ------------------------------------------------------------------ the fine height field
class GroundFine(gb.Ground2):
    """The ground as the client has it: 4 triangles per 4-yd square (each side to the square's middle
    vertex) and holes square by square (gen_terrain.quadrante makes a hole 17 yd wide, which cut the way in
    and out of tunnels like the passes between Dun Morogh and Loch Modan)."""
    def __init__(self, c, tiles):
        super().__init__(c, tiles)
        self.fcache = {}

    def fine(self, t):
        """(outer vertices 129 x 129, middle ones 128 x 128, holes 128 x 128, up part of the normals 128 x 128
        x (north, south, west, east triangle)) of a tile, or None."""
        if t in self.fcache:
            return self.fcache[t]
        ids = self.tiles.get(t)
        adt = self.c.le(ids[0]) if ids else None
        if len(self.fcache) > 40:
            self.fcache.pop(next(iter(self.fcache)))
        if not adt:
            self.fcache[t] = None
            return None
        o = np.zeros((129, 129))
        m = np.zeros((128, 128))
        hole = np.zeros((128, 128), bool)
        for name, b in casc.pedacos_wow(adt):
            if name != "MCNK":
                continue
            flags, ix, iy = struct.unpack_from("<III", b, 0)
            pz = struct.unpack_from("<f", b, 0x70)[0]
            mc = dict(casc.pedacos_wow(b[128:])).get("MCVT")
            if mc:
                v = np.array(struct.unpack_from("<145f", mc)) + pz
                for r in range(9):
                    o[iy * 8 + r, ix * 8:ix * 8 + 9] = v[r * 17:r * 17 + 9]
                for r in range(8):
                    m[iy * 8 + r, ix * 8:ix * 8 + 8] = v[r * 17 + 9:r * 17 + 17]
            if flags & 0x10000:                       # 8 x 8 squares
                for r in range(8):
                    for q in range(8):
                        if b[0x14 + r] >> q & 1:
                            hole[iy * 8 + r, ix * 8 + q] = True
            else:                                     # 4 x 4, each 2 x 2 squares
                h = struct.unpack_from("<H", b, 0x3C)[0]
                for i in range(16):
                    if h >> i & 1:
                        r, q = iy * 8 + i // 4 * 2, ix * 8 + i % 4 * 2
                        hole[r:r + 2, q:q + 2] = True
        s = TILE / 128
        a, b_, c, d = o[:-1, :-1], o[:-1, 1:], o[1:, :-1], o[1:, 1:]

        def nz(e, f):
            g = np.hypot((f - e) / s, (m - (e + f) / 2) / (s / 2))
            return 1 / np.sqrt(1 + g * g)
        self.fcache[t] = (o, m, hole, np.stack([nz(a, b_), nz(c, d), nz(a, c), nz(b_, d)], -1))
        return self.fcache[t]

    def _each(self, n, w):
        """per tile of the points: (its data, which points, square row, col, y and x from its middle -0.5..0.5, triangle)"""
        li = np.floor((TOPO - n) / TILE).astype(int)
        co = np.floor((TOPO - w) / TILE).astype(int)
        for t in set(zip(li.ravel().tolist(), co.ravel().tolist())):
            z = self.fine(t)
            if z is None:
                continue
            k = (li == t[0]) & (co == t[1])
            fr = (TOPO - n[k] - t[0] * TILE) / (TILE / 128)
            fc = (TOPO - w[k] - t[1] * TILE) / (TILE / 128)
            ir, ic = np.clip(fr.astype(int), 0, 127), np.clip(fc.astype(int), 0, 127)
            y, x = fr - ir - 0.5, fc - ic - 0.5
            yield z, k, ir, ic, y, x, np.where(np.abs(y) >= np.abs(x), np.where(y < 0, 0, 1), np.where(x < 0, 2, 3))

    def heights(self, n, w):
        out = np.full(n.shape, np.nan)
        for (o, m, hole, _), k, ir, ic, y, x, tri in self._each(n, w):
            a, b, c, d, mm = o[ir, ic], o[ir, ic + 1], o[ir + 1, ic], o[ir + 1, ic + 1], m[ir, ic]
            e = np.choose(tri, [a, c, a, b])          # the triangle's side: from e to f
            f = np.choose(tri, [b, d, c, d])
            u = np.where(tri < 2, x, y)               # along the side (from its middle)
            v = 1 - 2 * np.where(tri < 2, np.abs(y), np.abs(x))    # 0 on the side, 1 at the middle vertex
            h = (e + f) / 2 + (f - e) * u + (mm - (e + f) / 2) * v
            h[hole[ir, ic]] = np.nan
            out[k] = h
        return out

    def steep(self, n, w):
        """True where the ground lies on a face steeper than FACE."""
        out = np.zeros(n.shape, bool)
        for (_, _, _, nz), k, ir, ic, _, _, tri in self._each(n, w):
            out[k] = nz[ir, ic, tri] < FACE_NZ
        return out


class Field:
    def __init__(self, box):
        self.box = box
        N0, N1, W0, W1 = box
        self.N1, self.W1 = N1, W1
        self.H = int(math.ceil((N1 - N0) / RES / 2)) * 2
        self.W = int(math.ceil((W1 - W0) / RES / 2)) * 2
        self.FZ = np.full((self.H, self.W, K), np.nan, np.float32)
        self.FF = np.zeros((self.H, self.W, K), np.uint8)      # 1 terrain, 2 swim surface
        self.FR = np.full((self.H, self.W, K), 1000.0, np.float32)   # room over each floor
        self.LE = np.zeros((self.H, self.W), np.uint64)        # bit a*8+b: floor a here -> floor b at col+1
        self.LS = np.zeros((self.H, self.W), np.uint64)        # the same to row+1
        self.DE = np.zeros((self.H, self.W), np.uint64)        # drops (same bits): step off one onto the other
        self.DS = np.zeros((self.H, self.W), np.uint64)
        self.KEEP = np.zeros((self.H, self.W), bool)           # ground walkable however steep (roads, traced trails)
        self.STEEP = np.zeros((self.H, self.W), bool)          # ground too steep to stand on (left out)
        self.overflow = 0

    def centres(self, r0, c0, h, w):
        rr, cc = np.mgrid[r0:r0 + h, c0:c0 + w]
        return self.N1 - (rr + 0.5) * RES, self.W1 - (cc + 0.5) * RES

    def floors_window(self, ground, P, walk, steep, liqcols, r0, c0, h, w):
        """Floors of the window's columns -> (fz h x w x K, ff)."""
        n, wv = self.centres(r0, c0, h, w)
        g = ground.heights(n.ravel(), wv.ravel()).reshape(h, w)
        wat = ground.water(n.ravel(), wv.ravel()).reshape(h, w)
        tr = (self.N1 - P[:, :, 0]) / RES
        tc = (self.W1 - P[:, :, 1]) / RES
        R, C, Z, I = ray_hits(tr, tc, P[:, :, 2].astype(np.float64), r0, c0, h, w)
        fz = np.full((h, w, K), np.nan, np.float32)
        ff = np.zeros((h, w, K), np.uint8)
        fr = np.full((h, w, K), 1000.0, np.float32)      # room over each floor (1000 = open sky)
        col = (R - r0) * w + (C - c0)
        wk = walk[I]
        # simple columns: ground only
        has = np.zeros(h * w, bool)
        has[col] = True
        gflat = g.ravel()
        wflat = wat.ravel()
        simple = ~has
        idx = np.nonzero(simple & ~np.isnan(gflat))[0]
        zz = gflat[idx].copy()
        fl = np.ones(len(idx), np.uint8)
        wet = ~np.isnan(wflat[idx]) & (wflat[idx] - zz >= SWIM_DEPTH)
        zz[wet] = wflat[idx][wet]
        fl[wet] = 2
        fzv = fz.reshape(h * w, K)
        ffv = ff.reshape(h * w, K)
        frv = fr.reshape(h * w, K)
        fzv[idx, 0] = zz
        ffv[idx, 0] = fl
        # complex columns: sort hits per column
        o = np.lexsort((Z, col))
        col, Z, wk = col[o], Z[o], wk[o]
        st = np.r_[0, np.nonzero(np.diff(col))[0] + 1, len(col)] if len(col) else np.zeros(1, np.int64)
        cl = col.tolist()
        zl = Z.tolist()
        wl = wk.tolist()
        for a, b in zip(st[:-1].tolist(), st[1:].tolist()):
            k = cl[a]
            surf = []
            gz = gflat[k]
            items = [(zl[q], wl[q], 0) for q in range(a, b)]
            if gz == gz:
                items.append((float(gz), True, 1))
                items.sort()
            for zz_, w_, t_ in items:
                if surf and zz_ - surf[-1][0] < 0.05:
                    s0 = surf[-1]
                    surf[-1] = (zz_, s0[1] or w_, t_ if w_ else s0[2])
                else:
                    surf.append((zz_, w_, t_))
            fl_ = []
            for q, (zz_, w_, t_) in enumerate(surf):
                if w_ and (q == len(surf) - 1 or surf[q + 1][0] - zz_ > HEAD):
                    room = surf[q + 1][0] - zz_ if q < len(surf) - 1 else 1000.0
                    if fl_ and zz_ - fl_[-1][0] <= STEP:
                        fl_[-1] = [zz_, t_, room]
                    else:
                        fl_.append([zz_, t_, room])
            # liquids: ground water and model liquids over this column
            levels = [(L, False) for L in liqcols.get((r0 + k // w, c0 + k % w), [])]
            if wflat[k] == wflat[k] and gz == gz:
                levels.append((float(wflat[k]), True))     # (the ground's own water: only over ground, not in holes)
            for L, gw in sorted(set(levels)):
                below = [f for f in fl_ if f[0] <= L + 0.05 and (not gw or f[1] == 1)]
                if gw and not below:
                    continue
                if below:
                    f = below[-1]
                    if L - f[0] >= SWIM_DEPTH:
                        f[2] = max(0.0, f[2] - (L - f[0]))
                        f[0], f[1] = L, 2
                elif not fl_ or fl_[0][0] > L + HEAD:
                    fl_.insert(0, [L, 2, (fl_[0][0] - L) if fl_ else 1000.0])
            fl_.sort()
            dd = []
            for f in fl_:
                if dd and f[0] - dd[-1][0] <= 0.05:
                    continue
                dd.append(f)
            if len(dd) > K:
                self.overflow += 1
                dd = dd[-K:]
            for j, (zz_, t_, rm) in enumerate(dd):
                fzv[k, j] = zz_
                ffv[k, j] = 2 if t_ == 2 else (1 if t_ == 1 else 0)
                frv[k, j] = min(rm, 1000.0)
        if FACE > 0:
            # ground on a face too steep to stand on is no floor (neither up it nor along it)
            s = np.ones((h, w), bool)
            for dn, dw in FACE_TRY:
                s &= ground.steep(n + dn, wv + dw)
            kp = np.zeros((h, w), bool)
            part = self.KEEP[r0:r0 + h, c0:c0 + w]
            kp[:part.shape[0], :part.shape[1]] = part
            part = self.STEEP[r0:r0 + h, c0:c0 + w]        # (left out by drop_steep, once the links are made)
            part |= (s & ~kp & (ff == 1).any(axis=2))[:part.shape[0], :part.shape[1]]
        return fz, ff, fr

    def links(self, fz, ff, walls, r0, c0, h, w, fr=None):
        """Link masks of the window's top-left (h-1) x (w-1) columns to their E and S neighbours,
        and drop masks (the same bits: from the higher floor you can step off the edge onto the
        lower one, DROP_MIN..DROP_MAX yd down, with nothing in between and no wall in the way)."""
        out = {}
        for kind in ("E", "S"):
            if kind == "E":
                A, B, FA, FB = fz[:-1, :-1], fz[:-1, 1:], ff[:-1, :-1], ff[:-1, 1:]
                RA, RB = (fr[:-1, :-1], fr[:-1, 1:]) if fr is not None else (None, None)
            else:
                A, B, FA, FB = fz[:-1, :-1], fz[1:, :-1], ff[:-1, :-1], ff[1:, :-1]
                RA, RB = (fr[:-1, :-1], fr[1:, :-1]) if fr is not None else (None, None)
            mask = np.zeros(A.shape[:2], np.uint64)
            drop = np.zeros(A.shape[:2], np.uint64)
            for a in range(K):
                za, fa = A[:, :, a], FA[:, :, a]
                if np.isnan(za).all():
                    continue
                for b in range(K):
                    zb, fb = B[:, :, b], FB[:, :, b]
                    dz = np.abs(za - zb)
                    lim = np.where((fa == 1) & (fb == 1), CLIMB_T, CLIMB)
                    ok = dz <= lim
                    if ok.any():
                        mask[ok] |= np.uint64(1 << (a * 8 + b))
                    if RA is not None:
                        # the lower floor's room must reach over the higher one (no floor or roof between)
                        down_b = (za - zb > DROP_MIN) & (za - zb <= DROP_MAX) & (RB[:, :, b] >= za - zb + HEAD)
                        down_a = (zb - za > DROP_MIN) & (zb - za <= DROP_MAX) & (RA[:, :, a] >= zb - za + HEAD)
                        dd = (down_a | down_b) & ~ok
                        if dd.any():
                            drop[dd] |= np.uint64(1 << (a * 8 + b))
            # walls
            Wl = walls[kind]
            if len(Wl):
                rr = Wl[:, 0].astype(np.int64) - r0
                cc = Wl[:, 1].astype(np.int64) - c0
                ok = (rr >= 0) & (rr < h - 1) & (cc >= 0) & (cc < w - 1)
                Wl, rr, cc = Wl[ok], rr[ok], cc[ok]
                key = rr * w + cc
                o = np.argsort(key, kind="stable")
                Wl, rr, cc, key = Wl[o], rr[o], cc[o], key[o]
                if len(key):
                    st = np.r_[0, np.nonzero(np.diff(key))[0] + 1, len(key)]
                    for s, e in zip(st[:-1].tolist(), st[1:].tolist()):
                        r_, c_ = int(rr[s]), int(cc[s])
                        lo, hi = Wl[s:e, 2], Wl[s:e, 3]
                        for M in (mask, drop):
                            m = int(M[r_, c_])
                            if not m:
                                continue
                            for a in range(K):
                                for b in range(K):
                                    bit = 1 << (a * 8 + b)
                                    if m & bit:
                                        za, zb = float(A[r_, c_, a]), float(B[r_, c_, b])
                                        top = max(za, zb)
                                        if ((lo < top + GAP) & (hi > top + JUMP)).any():
                                            m &= ~bit
                            M[r_, c_] = np.uint64(m)
            out[kind] = (mask, drop)
        if fr is None:
            return out["E"][0], out["S"][0]
        return out["E"][0], out["S"][0], out["E"][1], out["S"][1]

    def build(self, ground, P, walk, steep, L):
        # model liquid samples -> per column levels
        liqcols = {}
        if len(L):
            lr = np.floor((self.N1 - L[:, 0]) / RES).astype(int)
            lc = np.floor((self.W1 - L[:, 1]) / RES).astype(int)
            for r, cc, z in zip(lr.tolist(), lc.tolist(), L[:, 2].tolist()):
                lst = liqcols.setdefault((r, cc), [])
                if all(abs(z - q) > 0.5 for q in lst):
                    lst.append(z)
        trA = (self.N1 - P[:, :, 0]) / RES
        tcA = (self.W1 - P[:, :, 1]) / RES
        bb = (trA.min(1), trA.max(1), tcA.min(1), tcA.max(1))
        t0 = time.time()
        nch = 0
        for r0 in range(0, self.H, CHUNK):
            for c0 in range(0, self.W, CHUNK):
                h = min(CHUNK, self.H - r0) + 1
                w = min(CHUNK, self.W - c0) + 1
                sel = np.nonzero((bb[1] >= r0 - 2) & (bb[0] <= r0 + h + 2) & (bb[3] >= c0 - 2) & (bb[2] <= c0 + w + 2))[0]
                Pc, wk, sp = P[sel], walk[sel], steep[sel]
                fz, ff, fr = self.floors_window(ground, Pc, wk, sp, liqcols, r0, c0, h, w)
                st = np.nonzero(sp)[0]
                trc = (self.N1 - Pc[st, :, 0]) / RES
                tcc = (self.W1 - Pc[st, :, 1]) / RES
                walls = wall_crossings(trc.astype(np.float64), tcc.astype(np.float64), Pc[st, :, 2].astype(np.float64), r0, c0, h, w)
                le, ls, de, ds = self.links(fz, ff, walls, r0, c0, h, w, fr)
                hh, ww = h - 1, w - 1
                self.FZ[r0:r0 + hh, c0:c0 + ww] = fz[:hh, :ww]
                self.FF[r0:r0 + hh, c0:c0 + ww] = ff[:hh, :ww]
                self.FR[r0:r0 + hh, c0:c0 + ww] = fr[:hh, :ww]
                self.LE[r0:r0 + hh, c0:c0 + ww] = le
                self.LS[r0:r0 + hh, c0:c0 + ww] = ls
                self.DE[r0:r0 + hh, c0:c0 + ww] = de
                self.DS[r0:r0 + hh, c0:c0 + ww] = ds
                nch += 1
                if not QUIET:
                    log("  chunk %d,%d: %d tris (%d steep), %.0fs" % (r0, c0, len(sel), len(st), time.time() - t0))
        # the last column / row link to nothing
        self.LE[:, -1] = 0
        self.LS[-1, :] = 0
        self.DE[:, -1] = 0
        self.DS[-1, :] = 0
        self.drop_steep()

    def drop_steep(self):
        """Leaves out the ground too steep to stand on (STEEP) with its links and drops. self.SCR (floor id
        r * W * K + c * K + k or -(column r * W + c) - 1 of a steep one, its stretch, way): the floors each
        stretch of steep ground touches, i.e. what a slide or a scramble over it could join; way 0 both ways,
        1 floor to stretch only (a drop), 2 stretch to floor only, 3 stretch (first number) to stretch."""
        H, W = self.H, self.W
        stp = self.STEEP[:, :, None] & (self.FF == 1)
        self.SCR = np.zeros((0, 3), np.int64)
        if not stp.any():
            return
        from scipy.sparse import coo_matrix
        from scipy.sparse.csgraph import connected_components
        ids = np.arange(H * W * K, dtype=np.int64).reshape(H, W, K)
        both, touch, fall = [], [], []
        zero = lambda k: np.zeros(int(k.sum()), np.int64)
        for M, D, src, dst in ((self.LE, self.DE, (slice(None), slice(0, W - 1)), (slice(None), slice(1, W))),
                               (self.LS, self.DS, (slice(0, H - 1), slice(None)), (slice(1, H), slice(None)))):
            for a in range(K):
                for b in range(K):
                    bit = np.uint64(1 << (a * 8 + b))
                    sa, sb = stp[src][:, :, a], stp[dst][:, :, b]
                    any_ = sa | sb
                    if not any_.any():
                        continue
                    ia, ib = ids[src][:, :, a], ids[dst][:, :, b]
                    dz = self.FZ[src][:, :, a] - self.FZ[dst][:, :, b]
                    dr = any_ & ((D[src] & bit) != 0)
                    low = dr & (np.abs(dz) <= 8) & (self.FF[src][:, :, a] == 1) & (self.FF[dst][:, :, b] == 1)
                    on = (any_ & ((M[src] & bit) != 0)) | low      # (a short ground slope counts both ways)
                    if on.any():
                        k = on & sa & sb
                        both.append(np.stack([ia[k], ib[k]], 1))
                        k = on & sa & ~sb
                        touch.append(np.stack([ib[k], ia[k], zero(k)], 1))
                        k = on & ~sa & sb
                        touch.append(np.stack([ia[k], ib[k], zero(k)], 1))
                    dr &= ~low
                    for k, hi, lo, sh, sl in ((dr & (dz > 0), ia, ib, sa, sb), (dr & (dz < 0), ib, ia, sb, sa)):
                        if k.any():
                            j = k & sh & sl
                            fall.append(np.stack([hi[j], lo[j]], 1))
                            j = k & ~sh
                            touch.append(np.stack([hi[j], lo[j], zero(j) + 1], 1))
                            j = k & ~sl
                            touch.append(np.stack([lo[j], hi[j], zero(j) + 2], 1))
                    M[src][any_] &= ~bit
                    D[src][any_] &= ~bit
        si = ids[stp]                                # (sorted)
        E = np.concatenate(both) if both else np.zeros((0, 2), np.int64)
        u, v = np.searchsorted(si, E[:, 0]), np.searchsorted(si, E[:, 1])
        _, lab = connected_components(coo_matrix((np.ones(len(u), np.int8), (u, v)), shape=(len(si), len(si))), directed=False)
        T = np.concatenate(touch) if touch else np.zeros((0, 3), np.int64)
        out = [np.stack([T[:, 0], lab[np.searchsorted(si, T[:, 1])], T[:, 2]], 1)]
        if fall:
            T = np.concatenate(fall)
            T = np.stack([lab[np.searchsorted(si, T[:, 0])], lab[np.searchsorted(si, T[:, 1])]], 1)
            T = T[T[:, 0] != T[:, 1]]
            out.append(np.column_stack([T, np.full(len(T), 3)]))
        r, c = si // K // W, si // K % W
        e = (r < 2) | (r >= H - 2) | (c < 2) | (c >= W - 2)      # (a stretch goes on in the next block)
        out.append(np.stack([-(si[e] // K) - 1, lab[e], np.zeros(int(e.sum()), np.int64)], 1))
        self.SCR = np.unique(np.concatenate(out), axis=0)
        self.FZ[stp] = np.nan
        self.FF[stp] = 0


# ------------------------------------------------------------------ coarse 4-yard nodes
def coarse(F):
    H, W = F.H, F.W
    HC, WC = H // 2, W // 2
    exists = ~np.isnan(F.FZ)                     # H x W x K
    # local label per fine node in its block: position q (0..3) * K + k
    q = (np.arange(H)[:, None] % 2) * 2 + (np.arange(W)[None, :] % 2)
    lab = (q[:, :, None] * K + np.arange(K)[None, None, :]).astype(np.int16)
    lab = np.where(exists, lab, 99).astype(np.int16)
    LE, LS = F.LE, F.LS
    # internal links: E from even cols, S from even rows
    for it in range(4 * K):
        changed = False
        for kind in ("E", "S"):
            if kind == "E":
                src = (slice(None), slice(0, W, 2))
                dst = (slice(None), slice(1, W, 2))
                M = LE[src]
            else:
                src = (slice(0, H, 2), slice(None))
                dst = (slice(1, H, 2), slice(None))
                M = LS[src]
            la = lab[src]
            lb = lab[dst]
            for a in range(K):
                for b in range(K):
                    bit = np.uint64(1 << (a * 8 + b))
                    m = (M & bit) != 0
                    if not m.any():
                        continue
                    x, y = la[:, :, a], lb[:, :, b]
                    mn = np.minimum(x, y)
                    if (m & (mn != x)).any() or (m & (mn != y)).any():
                        changed = True
                    x[m] = mn[m]
                    y[m] = mn[m]
                    la[:, :, a] = x
                    lb[:, :, b] = y
            lab[src] = la
            lab[dst] = lb
        # propagate equal labels: a label may now point to a node whose own label is lower
        if not changed:
            break
    # labels -> coarse nodes per block
    R = np.arange(H)[:, None, None] // 2
    C = np.arange(W)[None, :, None] // 2
    blk = (R * WC + C) * 1 + np.zeros((1, 1, K), np.int64)
    key = blk * 100 + lab
    key = np.where(exists, key, -1)
    flat = key.ravel()
    ok = flat >= 0
    uk, inv = np.unique(flat[ok], return_inverse=True)
    CN = np.full(flat.shape, -1, np.int32)
    CN[ok] = inv
    CN = CN.reshape(H, W, K)
    nn = len(uk)
    nblk = uk // 100
    # node height (mean), wet share, member count
    zsum = np.bincount(inv, weights=F.FZ.ravel()[ok].astype(np.float64), minlength=nn)
    cnt = np.bincount(inv, minlength=nn)
    wet = np.bincount(inv, weights=(F.FF.ravel()[ok] == 2).astype(np.float64), minlength=nn)
    zmax = np.full(nn, -1e9)
    np.maximum.at(zmax, inv, F.FZ.ravel()[ok].astype(np.float64))
    qq = np.broadcast_to(q[:, :, None], (H, W, K)).ravel()[ok]
    qm = np.zeros(nn, np.int64)
    np.bitwise_or.at(qm, inv, (1 << qq).astype(np.int64))
    ter = np.bincount(inv, weights=(F.FF.ravel()[ok] == 1).astype(np.float64), minlength=nn)
    # road: a ground floor on a road column (road textures, trails.txt) makes its node road
    road = roadt = np.zeros(nn, bool)       # (roadt: not only by a trails.txt line)
    if getattr(F, "ROADK", None) is not None:      # gen_world: ground road plus bridge decks (bridge_roads)
        rr_ = F.ROADK.ravel()[ok]
        road = np.bincount(inv, weights=rr_.astype(np.float64), minlength=nn) > 0
        roadt = np.bincount(inv, weights=F.ROADT.ravel()[ok].astype(np.float64), minlength=nn) > 0
    elif getattr(F, "ROAD", None) is not None:
        rr_ = (np.broadcast_to(F.ROAD[:, :, None], (H, W, K)) & (F.FF == 1)).ravel()[ok]
        road = np.bincount(inv, weights=rr_.astype(np.float64), minlength=nn) > 0
    nodes = {"blk": nblk, "lab": (uk % 100).astype(np.int64), "z": zsum / cnt, "zmax": zmax, "n": cnt, "wet": wet / cnt >= 0.5, "ter": ter / cnt, "qm": qm, "road": road, "roadt": roadt}
    # coarse links across block borders
    edges = []
    for kind in ("E", "S"):
        if kind == "E":
            src = (slice(None), slice(1, W - 1, 2))
            dst = (slice(None), slice(2, W, 2))
            M = LE[src]
        else:
            src = (slice(1, H - 1, 2), slice(None))
            dst = (slice(2, H, 2), slice(None))
            M = LS[src]
        ca, cb = CN[src], CN[dst]
        for a in range(K):
            for b in range(K):
                bit = np.uint64(1 << (a * 8 + b))
                m = (M & bit) != 0
                if m.any():
                    edges.append(np.stack([ca[:, :, a][m], cb[:, :, b][m]], axis=1))
    E = np.unique(np.concatenate(edges), axis=0) if edges else np.zeros((0, 2), np.int64)
    # drops (from the higher node to the lower one), anywhere (inside a block too)
    drops = []
    for kind in ("E", "S"):
        if kind == "E":
            src, dst, M = (slice(None), slice(0, W - 1)), (slice(None), slice(1, W)), F.DE[:, :W - 1]
        else:
            src, dst, M = (slice(0, H - 1), slice(None)), (slice(1, H), slice(None)), F.DS[:H - 1]
        ca, cb = CN[src], CN[dst]
        za_, zb_ = F.FZ[src], F.FZ[dst]
        for a in range(K):
            for b in range(K):
                bit = np.uint64(1 << (a * 8 + b))
                m = (M & bit) != 0
                if m.any():
                    u, v = ca[:, :, a][m], cb[:, :, b][m]
                    hi_a = za_[:, :, a][m] > zb_[:, :, b][m]
                    drops.append(np.stack([np.where(hi_a, u, v), np.where(hi_a, v, u)], axis=1))
    D = np.unique(np.concatenate(drops), axis=0) if drops else np.zeros((0, 2), np.int64)
    D = D[(D[:, 0] >= 0) & (D[:, 1] >= 0) & (D[:, 0] != D[:, 1])]
    nodes["drops"] = D
    E = E[(E[:, 0] >= 0) & (E[:, 1] >= 0)]
    return nodes, E, CN, (HC, WC)


def components(n, E):
    parent = np.arange(n)

    def find(x):
        r = x
        while parent[r] != r:
            r = parent[r]
        while parent[x] != r:
            parent[x], x = r, parent[x]
        return r
    for a, b in E.tolist():
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[max(ra, rb)] = min(ra, rb)
    return np.array([find(i) for i in range(n)])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--box", default="-1133,3837,-1485,3450")
    ap.add_argument("--out", default=os.path.join(HERE, "out"))
    ap.add_argument("--lifts", default=None, help="text file: xb yb zb xt yt zt per line")
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--fine-only", action="store_true")
    a = ap.parse_args()
    box = [float(v) for v in a.box.split(",")]
    os.makedirs(a.out, exist_ok=True)
    t0 = time.time()
    c, tiles, need = open_box(box, a.map)
    log("tiles in the box: %d" % len(need))
    P, walk, steep, L, stats = collect(c, need, box)
    log("collision: %s, liquid samples %d (%.0fs)" % (stats, len(L), time.time() - t0))
    ground = GroundFine(c, tiles)
    F = Field(box)
    log("fine grid %d x %d columns" % (F.H, F.W))
    F.build(ground, P, walk, steep, L)
    log("fine field done (%.0fs), columns over K floors: %d" % (time.time() - t0, F.overflow))
    nodes, E, CN, (HC, WC) = coarse(F)
    log("coarse: %d nodes, %d links (%.0fs)" % (len(nodes["z"]), len(E), time.time() - t0))
    np.savez_compressed(os.path.join(a.out, "fine.npz"), FZ=F.FZ, FF=F.FF, FR=F.FR, LE=F.LE, LS=F.LS, box=np.array(box))
    np.savez_compressed(os.path.join(a.out, "coarse.npz"), blk=nodes["blk"], z=nodes["z"], zmax=nodes["zmax"],
                        n=nodes["n"], wet=nodes["wet"], ter=nodes["ter"], qm=nodes["qm"], E=E, HC=HC, WC=WC, box=np.array(box))
    log("saved (%.0fs)" % (time.time() - t0))


if __name__ == "__main__":
    main()
