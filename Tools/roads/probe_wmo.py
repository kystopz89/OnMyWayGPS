"""OpenMap NavKit building probe: can floors, stairs and bridges be found automatically?

Reads, from the local client (CASC), every building model (WMO) placed in a square around a
world position, plus the ground there, keeps the surfaces a character collides with, and finds
where a character could stand: a surface flat enough, with room above it. Stacked floors stay
separate. Then it floods out from open ground to see what you can walk to.

    py probe_wmo.py                       # Undercity + Ruins of Lordaeron, and the Lakeshire bridge
    py probe_wmo.py --pos 1585 240 --map 0 --radius 260 --label undercity

Pictures in out\\ (north up, 1 yard per pixel):
  wmo_<label>_top.png    highest place to stand, coloured by height (blue low .. red high)
  wmo_<label>_low.png    lowest place to stand
  wmo_<label>_floors.png how many floors are stacked there (1 grey, 2 yellow, 3+ red)
  wmo_<label>_reach.png  green: reachable on foot from open ground; magenta: standable but not reached
Text in out\\probe_wmo_output.txt.

Not included yet: small props (fences, crates), and moving parts (elevators, which Undercity's
lifts are: the city floor is expected to show as "not reached" for that reason).
Uses Lodestar's casc.py / gen_terrain.py (MIT) for reading files and ground.
"""
import argparse
import csv
import math
import os
import struct
import sys
import time
import types

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lodestar"))
sys.path.insert(0, HERE)
import casc  # noqa: E402
_stub = types.ModuleType("gen_travel")
_stub.tabela = lambda nome: (_ for _ in ()).throw(RuntimeError(nome))
sys.modules.setdefault("gen_travel", _stub)
import gen_terrain as gt  # noqa: E402
import probe_textures as pt  # noqa: E402

TILE, TOPO = gt.TILE, gt.TOPO
RES = 1.0                     # yards per cell
HEAD = 2.0                    # room needed above a floor
STEP = 1.0                    # height a step to the next cell may climb or drop
WALK_NZ = math.cos(math.radians(50))
SAMPLES = [("undercity", 0, 1585.0, 240.0, 260.0), ("lakeshire_bridge", 0, -9300.0, -2250.0, 200.0)]
OUT = os.path.join(HERE, "out")
log = []
WHY = {}
GFLAGS = {}       # NavKit: fdid -> {group id: the group's flags (MOGP)}, see read_wmo
LIQ = {}          # NavKit: fdid -> liquid surfaces of its groups (MLIQ), see read_wmo


def say(s=""):
    print(s)
    log.append(s)


def names():
    d = {}
    p = os.path.join(HERE, "wmo-listfile.csv")
    if os.path.exists(p):
        for row in csv.reader(open(p, encoding="utf-8"), delimiter=";"):
            if len(row) >= 2 and row[0].isdigit():
                d[int(row[0])] = row[1]
    return d


def chunks(b, start=0, end=None):
    end = len(b) if end is None else end
    out, p = [], start
    while p + 8 <= end:
        nm = b[p:p + 4][::-1].decode("latin-1")
        n = struct.unpack_from("<I", b, p + 4)[0]
        out.append((nm, p + 8, n))
        p += 8 + n
    return out


# ---------------------------------------------------------------- WMO files
def read_wmo(c, fdid, cache):
    """Collidable triangles of a WMO in its own space: (verts N x 3, tris M x 3, indoor M bool), bbox."""
    if fdid in cache:
        return cache[fdid]
    why = WHY.setdefault(fdid, [])
    try:
        root = c.le(fdid)
    except Exception as e:
        why.append("root file error: %r" % e)
        root = None
    if not root:
        if fdid not in c._raiz:
            why.append("root file not listed in this build")
        elif not why:
            why.append("root file not in the local game data (only online)")
        cache[fdid] = None
        return None
    why.append("root %d bytes, chunks %s" % (len(root), [nm for nm, _, _ in chunks(root)][:20]))
    LIQ.pop(fdid, None)
    rc = {nm: (o, n) for nm, o, n in chunks(root)}
    o, n = rc["MOHD"]
    ngroups = struct.unpack_from("<I", root, o + 4)[0]
    bbox = np.array(struct.unpack_from("<6f", root, o + 36), np.float64).reshape(2, 3)
    wmo_id = struct.unpack_from("<I", root, o + 32)[0]          # (WMOAreaTable.WmoID)
    gfid = []
    if "GFID" in rc:
        o2, n2 = rc["GFID"]
        gfid = list(struct.unpack_from("<%dI" % (n2 // 4), root, o2))[:ngroups]
    V, T, IN, NR, GID = [], [], [], [], []
    base = 0
    why.append("groups %d, GFID entries %d" % (ngroups, len(gfid)))
    missing = 0
    bad = []
    for gf in gfid:
        try:
            g = c.le(gf) if gf else None
        except Exception as e:
            why.append("group %d error: %r" % (gf, e))
            g = None
        if not g:
            missing += 1
            continue
        top = {nm: (o, n) for nm, o, n in chunks(g)}
        if "MOGP" not in top:
            continue
        mo, mn = top["MOGP"]
        gflags = struct.unpack_from("<I", g, mo + 8)[0]
        group_id = struct.unpack_from("<I", g, mo + 56)[0] if mn >= 60 else 0   # (WMOAreaTable.WmoGroupID)
        GFLAGS.setdefault(fdid, {})[group_id] = gflags
        # first sub-chunk (the group header's size varies); newer models use MPY2 / MOVX
        cands_ = [q for q in (g.find(b"YPOM", mo, mo + mn), g.find(b"2YPM", mo, mo + mn)) if q >= 0]
        if not cands_:
            bad.append("no MOPY/MPY2")
            continue
        sub = {nm: (so, sn) for nm, so, sn in chunks(g, min(cands_), mo + mn)}
        if "MLIQ" in sub:
            # NavKit: the group's liquid (water, slime...): a grid of heights over tiles, in the
            # model's own space. Header: verts x/y, tiles x/y (int32), corner (3 floats), material
            # (uint16); then 8 bytes per vertex (height = float at +4); then 1 byte per tile
            # (low 4 bits 15 = no liquid on that tile).
            try:
                lo_, ln_ = sub["MLIQ"]
                vx, vy, tx_, ty_ = struct.unpack_from("<4i", g, lo_)
                cx_, cy_, cz_ = struct.unpack_from("<3f", g, lo_ + 16)
                if 0 < vx <= 4096 and 0 < vy <= 4096 and 30 + vx * vy * 8 + tx_ * ty_ <= ln_:
                    raw = np.frombuffer(g, np.uint8, vx * vy * 8, lo_ + 30).reshape(-1, 8)
                    hts = raw[:, 4:8].copy().view(np.float32).ravel().astype(np.float64)
                    tf = np.frombuffer(g, np.uint8, tx_ * ty_, lo_ + 30 + vx * vy * 8).copy()
                    LIQ.setdefault(fdid, []).append((vx, vy, tx_, ty_, cx_, cy_, cz_, hts, tf))
            except Exception as ex:
                why.append("MLIQ error %r" % (ex,))
        if "MOVT" not in sub or not ("MOVI" in sub or "MOVX" in sub) or not ("MOPY" in sub or "MPY2" in sub):
            bad.append("sub-chunks %s" % sorted(sub)[:12])
            continue
        if "MOPY" in sub:
            so, sn = sub["MOPY"]
            mp = np.frombuffer(g, np.uint8, sn, so).reshape(-1, 2).astype(np.int64)
        else:
            so, sn = sub["MPY2"]
            mp = np.frombuffer(g, np.uint16, sn // 2, so).reshape(-1, 2).astype(np.int64)
        mopy = mp
        if "MOVX" in sub:
            so, sn = sub["MOVX"]
            movi = np.frombuffer(g, np.uint32, sn // 4, so).reshape(-1, 3).astype(np.int64)
        else:
            so, sn = sub["MOVI"]
            movi = np.frombuffer(g, np.uint16, sn // 2, so).reshape(-1, 3).astype(np.int64)
        so, sn = sub["MOVT"]
        movt = np.frombuffer(g, np.float32, sn // 4, so).reshape(-1, 3).astype(np.float64)
        if "MONR" in sub:                                  # vertex normals: which side is up
            so, sn = sub["MONR"]
            monr = np.frombuffer(g, np.float32, sn // 4, so).reshape(-1, 3).astype(np.float64)
        else:
            monr = np.zeros_like(movt)
        f, mat = mopy[:, 0], mopy[:, 1]
        render = (f & 0x20 != 0) & (f & 0x04 == 0)
        collide = (f & 0x08 != 0) | render                # (collision faces, and drawn faces that aren't detail)
        k = min(len(collide), len(movi))
        keep = collide[:k]
        V.append(movt)
        NR.append(monr[:len(movt)] if len(monr) >= len(movt) else np.zeros_like(movt))
        T.append(movi[:k][keep] + base)
        IN.append(np.full(int(keep.sum()), bool(gflags & 0x2000)))
        GID.append(np.full(int(keep.sum()), group_id, np.int64))
        base += len(movt)
    if missing:
        why.append("%d group files not readable" % missing)
    if bad:
        why.append("%d groups skipped, e.g. %s" % (len(bad), bad[:3]))
    if not V:
        cache[fdid] = None
        return None
    cache[fdid] = (np.concatenate(V), np.concatenate(T), np.concatenate(IN), bbox, ngroups, np.concatenate(NR),
                   np.concatenate(GID), wmo_id)
    return cache[fdid]


# ---------------------------------------------------------------- placement
def yaw_matrix(deg):
    a = math.radians(deg)
    return np.array([[math.cos(a), -math.sin(a)], [math.sin(a), math.cos(a)]])


def candidates():
    """Ways a model's (x, y) could map onto the placement's horizontal axes (px, pz) before the
    yaw is applied, with the yaw's sign and offset: tried against the stored bounding boxes."""
    out = []
    for swap in (False, True):
        for sx in (1, -1):
            for sy in (1, -1):
                for ys in (1, -1):
                    for off in (0, 90, 180, 270):
                        out.append((swap, sx, sy, ys, off))
    return out


def tilt_matrix(rot):
    """The placement's lean (rot[0] and rot[2], degrees), applied to the model before its turn. Order and signs
    fitted to the stored boxes of the 685 leaning buildings on both continents (mean error 0.01 yd)."""
    a, b = math.radians(rot[0]), math.radians(rot[2])
    ca, sa, cb, sb = math.cos(a), math.sin(a), math.cos(b), math.sin(b)
    return np.array([[ca, 0, sa], [0, 1, 0], [-sa, 0, ca]]) @ np.array([[1, 0, 0], [0, cb, -sb], [0, sb, cb]])


def place(verts, cand, rot, pos, scale):
    swap, sx, sy, ys, off = cand
    if rot[0] or rot[2]:
        verts = np.asarray(verts) @ tilt_matrix(rot).T
    a, b = (verts[:, 1], verts[:, 0]) if swap else (verts[:, 0], verts[:, 1])
    h = np.stack([sx * a, sy * b], axis=1) @ yaw_matrix(ys * rot[1] + off).T
    px = h[:, 0] * scale + pos[0]
    pz = h[:, 1] * scale + pos[2]
    py = verts[:, 2] * scale + pos[1]
    return np.stack([px, py, pz], axis=1)


def box_corners(bbox):
    lo, hi = bbox
    return np.array([[x, y, z] for x in (lo[0], hi[0]) for y in (lo[1], hi[1]) for z in (lo[2], hi[2])])


def modf_entries(c, ids):
    """WMO placements of one tile: list of dicts (fdid, pos, rot, extents, scale)."""
    out = []
    obj = c.le(ids[1]) if ids[1] else None
    if not obj:
        return out
    ch = {nm: (o, n) for nm, o, n in chunks(obj)}
    if "MODF" not in ch:
        return out
    o, n = ch["MODF"]
    for i in range(n // 64):
        e = struct.unpack_from("<II3f3f6fHHHH", obj, o + i * 64)
        nameid, uid = e[0], e[1]
        flags, scale = e[14], e[17]
        out.append({"fdid": nameid if flags & 0x8 else None, "nameid": nameid, "uid": uid, "nameset": e[16],
                    "pos": np.array(e[2:5]), "rot": np.array(e[5:8]),
                    "ext": np.array(e[8:14]).reshape(2, 3), "scale": (scale / 1024.0) if flags & 0x4 and scale else 1.0,
                    "flags": flags})
    return out


# ---------------------------------------------------------------- the probe
def run(c, label, cid, cx, cy, R, nm):
    say()
    say("=" * 78)
    say("%s: map %d around %.0f, %.0f (radius %.0f yd)" % (label, cid, cx, cy, R))
    t0 = time.time()
    wdt = c.le(pt.WDT[cid])
    tiles = {}
    maid = dict(casc.pedacos_wow(wdt))["MAID"]
    for i in range(4096):
        v = struct.unpack_from("<8I", maid, i * 32)
        if v[0]:
            tiles[(i // 64, i % 64)] = v
    r0, r1 = int((TOPO - (cx + R)) // TILE), int((TOPO - (cx - R)) // TILE)
    c0, c1 = int((TOPO - (cy + R)) // TILE), int((TOPO - (cy - R)) // TILE)
    near = [(r, k) for r in range(r0, r1 + 1) for k in range(c0, c1 + 1) if (r, k) in tiles]
    say("  tiles: %s" % near)
    placements = {}
    for t in near:
        for e in modf_entries(c, tiles[t]):
            placements[e["uid"]] = e                 # (a WMO crossing tiles is listed in each)
    cache = {}
    fits = {}
    models = []
    for e in placements.values():
        if e["fdid"] is None:
            say("  WMO placed by name id %d (not by file id): skipped" % e["nameid"])
            continue
        w = read_wmo(c, e["fdid"], cache)
        if not w:
            say("  WMO %d (%s) not readable: %s" % (e["fdid"], nm.get(e["fdid"], "no name"), "; ".join(WHY.get(e["fdid"], []))))
            continue
        models.append((e, w))
    if not models:
        say("  no buildings here")
        return
    # which axis convention matches the stored bounding boxes best (summed over all placements)
    cands = candidates()
    err = np.zeros(len(cands))
    for e, w in models:
        corners = box_corners(w[3])
        for i, cd in enumerate(cands):
            P = place(corners, cd, e["rot"], e["pos"], e["scale"])
            err[i] += np.abs(P.min(axis=0) - e["ext"][0]).sum() + np.abs(P.max(axis=0) - e["ext"][1]).sum()
    best = int(np.argmin(err))
    say("  axis fit: %s, error %.1f yd over %d buildings (next best %.1f)"
        % (cands[best], err[best], len(models), np.partition(err, 1)[1]))
    # world: two ways the placement's horizontal axes could map to north/west; pick the one that puts
    # the buildings inside the tiles they are listed in
    def world(P, way):
        if way == 0:
            return np.stack([TOPO - P[:, 2], TOPO - P[:, 0], P[:, 1]], axis=1)
        return np.stack([TOPO - P[:, 0], TOPO - P[:, 2], P[:, 1]], axis=1)
    inside = [0, 0]
    for e, w in models:
        for way in (0, 1):
            n, wv = world(e["pos"][None, :], way)[0][:2]
            t = (int((TOPO - n) // TILE), int((TOPO - wv) // TILE))
            inside[way] += t in near
    way = 0 if inside[0] >= inside[1] else 1
    say("  world axes: way %d (%d of %d buildings land in their own tiles; other way %d)"
        % (way, inside[way], len(models), inside[1 - way]))
    # grid
    N = int(2 * R / RES)
    north0, west0 = cx + R, cy + R
    hits_cell, hits_z, hits_walk = [], [], []
    ntri = 0
    zero = np.zeros(3)
    for e, w in models:
        V, T, IN, bbox, ng, NRM = w[:6]
        Pw = world(place(V, cands[best], e["rot"], e["pos"], e["scale"]), way)
        # normals turned the same way (no move, no scale); world() adds TOPO, take it back off
        Nw = world(place(NRM, cands[best], e["rot"], zero, 1.0), way) - world(np.zeros((1, 3)), way)
        rows = (north0 - Pw[:, 0]) / RES
        cols = (west0 - Pw[:, 1]) / RES
        z = Pw[:, 2]
        tri = T
        tr, tc, tz = rows[tri], cols[tri], z[tri]
        ok = (tr.max(1) >= 0) & (tr.min(1) < N) & (tc.max(1) >= 0) & (tc.min(1) < N)
        tri, tr, tc, tz = tri[ok], tr[ok], tc[ok], tz[ok]
        ntri += len(tri)
        p = Pw[tri]
        nrm = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])
        ln = np.linalg.norm(nrm, axis=1)
        vn = Nw[tri].sum(axis=1)                          # the model's own normals say which side is up
        flip = np.sign((nrm * vn).sum(axis=1))
        flip[flip == 0] = 1
        nz = nrm[:, 2] * flip / np.where(ln > 0, ln, 1)
        if not np.abs(vn).sum():                          # (no normals stored: either side)
            nz = np.abs(nz)
        walk = nz >= WALK_NZ
        rmin, rmax = np.floor(tr.min(1)).astype(int), np.ceil(tr.max(1)).astype(int)
        cmin, cmax = np.floor(tc.min(1)).astype(int), np.ceil(tc.max(1)).astype(int)
        for i in range(len(tri)):
            ra, rb = max(rmin[i], 0), min(rmax[i], N - 1)
            ca, cb = max(cmin[i], 0), min(cmax[i], N - 1)
            if ra > rb or ca > cb:
                continue
            rr, cc = np.mgrid[ra:rb + 1, ca:cb + 1]
            yr, xc = rr.ravel() + 0.5, cc.ravel() + 0.5
            (r1_, r2_, r3_), (c1_, c2_, c3_) = tr[i], tc[i]
            det = (r2_ - r3_) * (c1_ - c3_) + (c3_ - c2_) * (r1_ - r3_)
            if abs(det) < 1e-9:
                continue
            l1 = ((r2_ - r3_) * (xc - c3_) + (c3_ - c2_) * (yr - r3_)) / det
            l2 = ((r3_ - r1_) * (xc - c3_) + (c1_ - c3_) * (yr - r3_)) / det
            l3 = 1 - l1 - l2
            m = (l1 >= -1e-6) & (l2 >= -1e-6) & (l3 >= -1e-6)
            if not m.any():
                continue
            zz = l1[m] * tz[i, 0] + l2[m] * tz[i, 1] + l3[m] * tz[i, 2]
            hits_cell.append((rr.ravel()[m] * N + cc.ravel()[m]))
            hits_z.append(zz)
            hits_walk.append(np.full(len(zz), walk[i]))
    say("  %d buildings, %d collidable triangles in the square, %.0f s" % (len(models), ntri, time.time() - t0))
    for e, w in models[:60]:
        say("    %s (%d groups)" % (nm.get(e["fdid"], "fdid %d" % e["fdid"]), w[4]))
    # ground
    ground = np.full((N, N), np.nan)
    for t in near:
        adt = c.le(tiles[t][0])
        if not adt:
            continue
        alt, buraco, _, _ = gt.quadrante(adt, set())
        lin, col = t
        rr, cc = np.mgrid[0:N, 0:N]
        n_ = north0 - (rr + 0.5) * RES
        w_ = west0 - (cc + 0.5) * RES
        fr = (TOPO - n_ - lin * TILE) / (TILE / 128)
        fc = (TOPO - w_ - col * TILE) / (TILE / 128)
        m = (fr >= 0) & (fr < 128) & (fc >= 0) & (fc < 128)
        ir, ic = np.clip(fr.astype(int), 0, 127), np.clip(fc.astype(int), 0, 127)
        ar, ac = fr - ir, fc - ic
        h = (alt[ir, ic] * (1 - ar) * (1 - ac) + alt[ir + 1, ic] * ar * (1 - ac)
             + alt[ir, ic + 1] * (1 - ar) * ac + alt[ir + 1, ic + 1] * ar * ac)
        hole = buraco[np.clip(ir // 4, 0, 31), np.clip(ic // 4, 0, 31)]
        sel = m & ~hole
        ground[sel] = h[sel]
    gm = ~np.isnan(ground)
    idx = np.nonzero(gm.ravel())[0]
    hits_cell.append(idx)
    hits_z.append(ground.ravel()[idx])
    hits_walk.append(np.ones(len(idx), bool))
    cell = np.concatenate(hits_cell)
    zs = np.concatenate(hits_z)
    wk = np.concatenate(hits_walk)
    o = np.lexsort((zs, cell))
    cell, zs, wk = cell[o], zs[o], wk[o]
    # standable: a walkable surface with nothing collidable from just above it to HEAD above it.
    # Hits closer than 5 cm are one surface (kept once, walkable if any of them is)
    sc_l, sz_l = [], []
    n_all = len(cell)
    i = 0
    cl, zl, wl = cell.tolist(), zs.tolist(), wk.tolist()
    while i < n_all:
        j = i
        while j < n_all and cl[j] == cl[i]:
            j += 1
        surf = []
        for q in range(i, j):
            if surf and zl[q] - surf[-1][0] < 0.05:
                surf[-1] = (zl[q], surf[-1][1] or wl[q])
            else:
                surf.append((zl[q], wl[q]))
        for q, (z, w_) in enumerate(surf):
            if w_ and (q == len(surf) - 1 or surf[q + 1][0] - z > HEAD):
                sc_l.append(cl[i])
                sz_l.append(z)
        i = j
    sc, sz = np.array(sc_l, np.int64), np.array(sz_l)
    say("  standable spots: %d (in %d of %d cells)" % (len(sc), len(np.unique(sc)), N * N))
    # floors per cell, merged when within STEP
    floors = {}
    for k, z in zip(sc.tolist(), sz.tolist()):
        lst = floors.setdefault(k, [])
        if not lst or z - lst[-1] > STEP:
            lst.append(z)
        else:
            lst[-1] = z
    counts = np.zeros(N * N, int)
    top = np.full(N * N, np.nan)
    low = np.full(N * N, np.nan)
    for k, lst in floors.items():
        counts[k], top[k], low[k] = len(lst), lst[-1], lst[0]
    say("  cells with 2 floors: %d, 3 or more: %d" % ((counts == 2).sum(), (counts >= 3).sum()))
    # reach from the edge of the square on open ground (the lowest floor of edge cells that are ground)
    nodes = {}
    for k, lst in floors.items():
        for j, z in enumerate(lst):
            nodes[(k, j)] = z
    seen = set()
    stack = []
    for k in range(N * N):
        r, cc_ = divmod(k, N)
        if (r in (0, N - 1) or cc_ in (0, N - 1)) and k in floors and gm.ravel()[k]:
            for j, z in enumerate(floors[k]):
                if abs(z - ground.ravel()[k]) < STEP:
                    stack.append((k, j))
    while stack:
        nd = stack.pop()
        if nd in seen:
            continue
        seen.add(nd)
        k, j = nd
        z = nodes[nd]
        r, cc_ = divmod(k, N)
        for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            rr_, c2 = r + dr, cc_ + dc
            if 0 <= rr_ < N and 0 <= c2 < N:
                k2 = rr_ * N + c2
                for j2, z2 in enumerate(floors.get(k2, ())):
                    if abs(z2 - z) <= STEP and (k2, j2) not in seen:
                        stack.append((k2, j2))
    total = len(nodes)
    say("  reachable from open ground: %d of %d standable floor spots (%.0f%%)"
        % (len(seen), total, 100.0 * len(seen) / max(total, 1)))
    unreached = [(k, j) for (k, j) in nodes if (k, j) not in seen]
    if unreached:
        zz = np.array([nodes[u] for u in unreached])
        say("  not reached: heights %.0f to %.0f (median %.0f)" % (zz.min(), zz.max(), np.median(zz)))
    # pictures
    def colour(h):
        lo, hi = np.nanpercentile(h, 2), np.nanpercentile(h, 98)
        t = np.clip((h - lo) / max(hi - lo, 1), 0, 1)
        rgb = np.stack([np.clip(1.5 - abs(4 * t - 3), 0, 1), np.clip(1.5 - abs(4 * t - 2), 0, 1),
                        np.clip(1.5 - abs(4 * t - 1), 0, 1)], axis=1) * 255
        rgb[np.isnan(h)] = (25, 25, 30)
        return rgb, lo, hi

    def save(name, rgb):
        img = rgb.reshape(N, N, 3).astype(np.uint8)
        rgba = np.concatenate([img, np.full((N, N, 1), 255, np.uint8)], axis=2)
        pt.write_png(os.path.join(OUT, "wmo_%s_%s.png" % (label, name)), N, N, rgba.tobytes())
    rgb, lo, hi = colour(top)
    save("top", rgb)
    rgb2, _, _ = colour(low)
    save("low", rgb2)
    say("  heights in the pictures: blue %.0f .. red %.0f" % (lo, hi))
    fl = np.full((N * N, 3), (25, 25, 30), float)
    fl[counts == 1] = (150, 150, 150)
    fl[counts == 2] = (240, 200, 40)
    fl[counts >= 3] = (230, 40, 40)
    save("floors", fl)
    rc_ = np.full((N * N, 3), (25, 25, 30), float)
    for (k, j) in nodes:
        if (k, j) not in seen:
            rc_[k] = (210, 50, 200)
    for (k, j) in seen:
        rc_[k] = (40, 200, 60)
    save("reach", rc_)
    say("  pictures: out\\wmo_%s_*.png (%.0f s)" % (label, time.time() - t0))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--wow", default=pt.DEFAULT_WOW)
    ap.add_argument("--product")
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--pos", type=float, nargs=2)
    ap.add_argument("--radius", type=float, default=250)
    ap.add_argument("--label", default="here")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    pt.out_lines = log
    say("OpenMap NavKit building probe (Python %s)" % sys.version.split()[0])
    c = pt.open_client(a.wow, a.product)
    nm = names()
    jobs = [(a.label, a.map, a.pos[0], a.pos[1], a.radius)] if a.pos else SAMPLES
    for job in jobs:
        try:
            run(c, *job, nm)
        except Exception:
            import traceback
            say("  FAILED:")
            say(traceback.format_exc())
    with open(os.path.join(OUT, "probe_wmo_output.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(log) + "\n")


if __name__ == "__main__":
    main()
