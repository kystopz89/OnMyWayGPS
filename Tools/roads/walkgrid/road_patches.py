"""Ground patches painted with a road texture that aren't roads (Durotar's sand patches and canyon floors).

The road flag comes from ground textures, and some zones use their road's texture for bare patches too. A road is
long and narrow, a patch is short and round, so the road cells are joined into pieces (gaps of one cell allowed)
and each short piece is judged by its shape:
  round  length * length / area under ROUND (a disc is about 1.3, a 100-yd road 12 yd wide is 8)
  wide   a good part of it is 20 yd or wider, and it isn't long for that width
  crowd  a short piece with at least 3 of the two kinds above near it, held to a looser limit
Long pieces, large areas (city streets), tiny bits (a road's stones between two bridges) and hand-drawn trails stay."""
import heapq
import math

import numpy as np

CELL = 4.0
GAP = 2             # cells: a piece goes on over a one-cell gap
LONG = 400.0        # yd: a piece this long is a road
BIG = 800           # cells: larger areas are left alone (city streets)
TINY, SPECK = 20, 12    # cells: smaller pieces are only judged in a crowd / never
ROUND, WIDE, CROWD = 3.0, 7.0, 7.0      # length^2 / area under which a piece can be a patch
NEAR, MANY = 400.0, 3                   # yd, patches: what makes a crowd


def opened(T, k):
    """cells of T inside some full k x k square"""
    h, w = T.shape
    O = np.zeros((h, w), bool)
    if h < k or w < k:
        return O
    S = np.pad(T.astype(int), ((1, 0), (1, 0))).cumsum(0).cumsum(1)
    F = (S[k:, k:] - S[:-k, k:] - S[k:, :-k] + S[:-k, :-k]) == k * k
    for a, b in zip(*np.nonzero(F)):
        O[a:a + k, b:b + k] = True
    return O


def fill(T, most=6):
    """small holes (a rock, a camp fire) closed"""
    V = np.pad(T, 1)
    seen, out = V.copy(), V.copy()
    for a, b in zip(*np.nonzero(~V)):
        if seen[a, b]:
            continue
        seen[a, b] = True
        q, hole = [(a, b)], []
        while q:
            y, x = q.pop()
            hole.append((y, x))
            for v, u in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= v < V.shape[0] and 0 <= u < V.shape[1] and not seen[v, u]:
                    seen[v, u] = True
                    q.append((v, u))
        if len(hole) <= most:
            for y, x in hole:
                out[y, x] = True
    return out[1:-1, 1:-1]


NB = [(i, j, math.hypot(i, j)) for i in range(-GAP, GAP + 1) for j in range(-GAP, GAP + 1) if i or j]


def far(cells, start):
    """the cell of the piece farthest from start, and how far (cells)"""
    d, h = {start: 0.0}, [(0.0, start)]
    while h:
        dd, u = heapq.heappop(h)
        if dd > d[u]:
            continue
        for i, j, s in NB:
            v = (u[0] + i, u[1] + j)
            if v in cells and dd + s < d.get(v, 1e9):
                d[v] = dd + s
                heapq.heappush(h, (dd + s, v))
    u = max(d, key=lambda k: (d[k], k))
    return u, d[u]


def pieces(cells):
    left, out = set(cells), []
    for s in sorted(cells):
        if s not in left:
            continue
        left.discard(s)
        q, L = [s], [s]
        while q:
            y, x = q.pop()
            for i, j, _ in NB:
                v = (y + i, x + j)
                if v in left:
                    left.discard(v)
                    q.append(v)
                    L.append(v)
        out.append(L)
    return out


def patches(cells, trails=()):
    """cells: (row, column) of every road cell; trails: those near a hand-drawn line.
    Returns [(reason, [cells])], the pieces that are patches."""
    trails = set(trails)
    S = []
    for L in pieces(cells):
        n = len(L)
        if n < SPECK or n >= BIG or sum(c in trails for c in L) * 2 >= n:
            continue
        P = set(L)
        length = (far(P, far(P, L[0])[0])[1] + 1) * CELL
        if length >= LONG:
            continue
        A = np.array(L)
        lo = A.min(0)
        T = np.zeros(A.max(0) - lo + 1, bool)
        T[A[:, 0] - lo[0], A[:, 1] - lo[1]] = True
        T = fill(T)
        area = n * CELL * CELL
        elo = length * length / area
        part = lambda k: opened(T, k).sum() / T.sum()
        why = None
        if n >= TINY:
            if elo < ROUND:
                why = "round"
            elif elo < WIDE and area / length >= 18 and part(5) >= 0.4:
                why = "wide"
        S.append([why, L, elo, part(4), A.mean(0) * CELL])
    sure = [s[4] for s in S if s[0]]
    for s in S:
        if not s[0] and (s[2] < ROUND or (s[2] < CROWD and s[3] >= 0.25)):
            if sum(math.hypot(*(s[4] - q)) < NEAR for q in sure) >= MANY:
                s[0] = "crowd"
    return [(s[0], s[1]) for s in S if s[0]]
