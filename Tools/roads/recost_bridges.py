"""OpenMap NavKit: charge each span of a Bridges.lua its real length plus its climb (batch 28).

The shipped spans (batch 23 gen_bridges) include many hops that aren't bridges: over cliff rocks,
mine and cave models, tree crowns. Some of them are the only link the walking grid has out of a
closed region (Dun Morogh's tunnel, Booty Bay's cliff walkways), so they can't simply go. Instead
each span costs at least the straight way between its two ground cells plus CLIMB_W times the height
between the cells' ground: a route still takes a hop where nothing else exists, but no longer a 100 yd
cliff climb for an 8 yd "deck" when walking round is possible.

    py recost_bridges.py <in Bridges.lua> <out Bridges.lua> [--climb 3]

Ground heights come from the client (gen_floors' ground reader, the middle of each ground cell).
"""
import argparse
import math
import re
import struct
import sys
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_floors as gf  # noqa: E402
import gen_bridges as gb  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("src")
    ap.add_argument("dst")
    ap.add_argument("--climb", type=float, default=3.0)
    ap.add_argument("--wow", default=gf.pt.DEFAULT_WOW)
    a = ap.parse_args()
    c = gf.pt.open_client(a.wow, None)
    src = open(a.src, encoding="latin-1").read()
    out = []
    for line in src.split("\n"):
        m = re.match(r'ns\.bridgeSpans\[(\d)\] = "((?:[^"\\]|\\\d{3})*)"$', line)
        if not m:
            out.append(line)
            continue
        cid = int(m.group(1))
        wdt = c.le(gf.pt.WDT[cid])
        maid = dict(gf.casc.pedacos_wow(wdt))["MAID"]
        tiles = {}
        for i in range(4096):
            v = struct.unpack_from("<8I", maid, i * 32)
            if v[0]:
                tiles[(i // 64, i % 64)] = v
        ground = gf.Ground(c, tiles)
        b = gb.lua_strings(m.group(2))
        recs = [struct.unpack_from("<IIHB", b, i) for i in range(0, len(b) - 10, 11)]
        cells = sorted({k for r in recs for k in r[:2]})
        n = np.array([gb.TOPO - (k // 2048 + 0.5) * gb.CEL for k in cells])
        w = np.array([gb.TOPO - (k % 2048 + 0.5) * gb.CEL for k in cells])
        order = np.lexsort((w, n))                     # (tile by tile keeps the ground reader's cache warm)
        h = np.full(len(cells), np.nan)
        h[order] = ground.heights(n[order], w[order])
        hz = dict(zip(cells, h.tolist()))
        nb = bytearray()
        up = 0
        for ka, kb, d10, fl in recs:
            ra, ca = divmod(ka, 2048)
            rb, cb = divmod(kb, 2048)
            za, zb = hz.get(ka), hz.get(kb)
            climb = abs(za - zb) if za is not None and zb is not None and not (math.isnan(za) or math.isnan(zb)) else 0.0
            cost = max(d10 / 10, gb.CEL * math.hypot(ra - rb, ca - cb)) + a.climb * climb
            if cost > d10 / 10 * 1.5 + 5:
                up += 1
            nb += struct.pack("<IIHB", ka, kb, min(65535, int(round(cost * 10))), fl)
        out.append("ns.bridgeSpans[%d] = %s" % (cid, gb.gt.lua_bytes(bytes(nb))))
        print("map %d: %d spans, %d cost more now" % (cid, len(recs), up))
    if not out[1].startswith("-- (batch 28"):
        out.insert(1, "-- (batch 28: each span costs at least the straight way between its two ground cells plus %g x the"
                      " height between them: Tools\\roads\\recost_bridges.py)" % a.climb)
    with open(a.dst, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(out))


if __name__ == "__main__":
    main()
