"""Prototype (scratch): gen_world with ground faces over 50 degrees (the client's walk limit) not walkable.
Terrain triangles as the client has them (4 a quad, with the middle vertex)."""
import sys, os, math, struct
W = r".\Tools\roads\walkgrid"
sys.path.insert(0, W)
import numpy as np
import gen_walkgrid as g, gen_world
LIM = math.cos(math.radians(float(os.environ.get("WG_FACE", "50.5"))))
RUN = os.environ.get("WG_LONE", "1") == "1"      # a lone steep column between gentle ones stays (a hop)
casc = g.casc
def tile_nz(adt):
    o = np.zeros((129, 129)); m = np.zeros((128, 128))
    for nome, b in casc.pedacos_wow(adt):
        if nome != "MCNK": continue
        _, ix, iy = struct.unpack_from("<III", b, 0); pz = struct.unpack_from("<f", b, 0x70)[0]
        mc = dict(casc.pedacos_wow(b[128:])).get("MCVT")
        if not mc: continue
        v = np.array(struct.unpack_from("<145f", mc)) + pz
        for r in range(9): o[iy * 8 + r, ix * 8:ix * 8 + 9] = v[r * 17:r * 17 + 9]
        for r in range(8): m[iy * 8 + r, ix * 8:ix * 8 + 8] = v[r * 17 + 9:r * 17 + 17]
    q = g.TILE / 128; a, b_, c, d = o[:-1, :-1], o[:-1, 1:], o[1:, :-1], o[1:, 1:]     # r down, c right
    # per triangle gradient (yd per yd): along its outer edge, and from that edge's middle to the centre
    def nz(e, f):
        G = np.hypot((f - e) / q, (m - (e + f) / 2) / (q / 2)); return 1 / np.sqrt(1 + G * G)
    return np.stack([nz(a, b_), nz(c, d), nz(a, c), nz(b_, d)], -1).astype(np.float32)   # top, bottom, left, right
CA = {}
def steep_at(ground, n, w):
    out = np.zeros(n.shape, bool)
    li = ((g.TOPO - n) // g.TILE).astype(int); co = ((g.TOPO - w) // g.TILE).astype(int)
    for t in set(zip(li.ravel().tolist(), co.ravel().tolist())):
        if t not in CA:
            ids = ground.tiles.get(t); adt = ground.c.le(ids[0]) if ids else None
            CA[t] = tile_nz(adt) if adt else None
            if len(CA) > 40: CA.pop(next(iter(CA)))
        z = CA.get(t)
        if z is None: continue
        k = (li == t[0]) & (co == t[1])
        fr = (g.TOPO - n[k] - t[0] * g.TILE) / (g.TILE / 128); fc = (g.TOPO - w[k] - t[1] * g.TILE) / (g.TILE / 128)
        ir, ic = np.clip(fr.astype(int), 0, 127), np.clip(fc.astype(int), 0, 127); y, x = fr - ir - .5, fc - ic - .5
        tri = np.where(np.abs(y) >= np.abs(x), np.where(y < 0, 0, 1), np.where(x < 0, 2, 3))
        out[k] = z[ir, ic, tri] < LIM
    return out
F = g.Field
_fw, _ln = F.floors_window, F.links
def fw(self, ground, P, walk, steep, liq, r0, c0, h, w):
    n, wv = self.centres(r0, c0, h, w)
    s = steep_at(ground, n, wv)
    if RUN:
        l = np.zeros_like(s); l[:, 1:-1] = s[:, 1:-1] & ~s[:, :-2] & ~s[:, 2:]
        u = np.zeros_like(s); u[1:-1] = s[1:-1] & ~s[:-2] & ~s[2:]
        s = s & ~(l | u)
    self._steep = s
    fz, ff, fr = _fw(self, ground, P, walk, steep, liq, r0, c0, h, w)
    gone = s[:, :, None] & (ff == 1)          # nobody can stand there: no floor
    fz[gone] = np.nan; ff[gone] = 0
    return fz, ff, fr
ROW = [np.uint64(0xFF << (a * 8)) for a in range(8)]
COL = [np.uint64(sum(1 << (a * 8 + b) for a in range(8))) for b in range(8)]
def ln(self, fz, ff, walls, r0, c0, h, w, fr=None):
    R = list(_ln(self, fz, ff, walls, r0, c0, h, w, fr)); s = self._steep
    for i, (A, B, SA, SB) in enumerate(((ff[:-1, :-1], ff[:-1, 1:], s[:-1, :-1], s[:-1, 1:]), (ff[:-1, :-1], ff[1:, :-1], s[:-1, :-1], s[1:, :-1]))):
        M = R[i]
        for a in range(g.K):
            c = SA & (A[:, :, a] == 1); M[c] &= ~ROW[a]
            c = SB & (B[:, :, a] == 1); M[c] &= ~COL[a]
    return tuple(R)
F.floors_window, F.links = fw, ln
if __name__ == "__main__":
    gen_world.main()
