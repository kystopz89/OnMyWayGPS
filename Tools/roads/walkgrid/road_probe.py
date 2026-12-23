"""Roads and dirt trails seen from the ground textures (read only): a picture and a texture list
for a box, to agree on what counts as a road.

    py road_probe.py --map 0 --box N0,N1,W0,W1 --out <png> [--label name]

Today's road rule (gen_navgrid.py): a texture whose file name has road, cobble, street, path,
brick, paver, pavement or flagstone (plus road-textures.txt). Shown red.
Proposed for trails: any other texture whose name says dirt, gravel, mud, trail or track (not grass), where it
lies in a strip narrower than TRAIL_W yards (an opening of the texture's patch with that width
leaves it out) and the strip runs at least TRAIL_LEN yards. Shown yellow; the same textures in wide
patches (fields, clearings, bare ground) are shown brown and wouldn't count.
"""
import argparse
import os
import struct
import sys
from collections import deque

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import gen_navgrid as gn   # noqa: E402

casc, gt, pt = gn.casc, gn.gt, gn.pt
TOPO, TILE = gt.TOPO, gt.TILE
CH = TILE / 16
DIRT_WORDS = ("dirt", "gravel", "mud", "trail", "track")
TRAIL_W = 12.0
TRAIL_LEN = 50.0


def tex_weights(c, tiles, box, res=1.0):
    """{texture fdid: visible weight per res-yd spot over the box}."""
    N0, N1, W0, W1 = box
    H, W = int((N1 - N0) / res), int((W1 - W0) / res)
    out = {}
    for t, ids in tiles.items():
        tn1, tn0 = TOPO - t[0] * TILE, TOPO - (t[0] + 1) * TILE
        tw1, tw0 = TOPO - t[1] * TILE, TOPO - (t[1] + 1) * TILE
        if tn0 > N1 or tn1 < N0 or tw0 > W1 or tw1 < W0:
            continue
        tex0 = c.le(ids[3]) if ids[3] else None
        if not tex0:
            continue
        chunks = casc.pedacos_wow(tex0)
        d = dict(chunks)
        mdid = d.get("MDID", b"")
        fd = struct.unpack_from("<%dI" % (len(mdid) // 4), mdid, 0) if mdid else ()
        ci = 0
        for nome, b in chunks:
            if nome != "MCNK":
                continue
            iy, ix = divmod(ci, 16)
            ci += 1
            cn1 = tn1 - iy * CH
            cw1 = tw1 - ix * CH
            if cn1 - CH > N1 or cn1 < N0 or cw1 - CH > W1 or cw1 < W0:
                continue
            sub = dict(casc.pedacos_wow(b))
            mcly, mcal = sub.get("MCLY", b""), sub.get("MCAL", b"")
            layers = [struct.unpack_from("<IIIi", mcly, i * 16) for i in range(len(mcly) // 16)]
            alphas = []
            for i, (tid, flags, off, _e) in enumerate(layers):
                if i == 0:
                    alphas.append(np.ones((64, 64), np.float32))
                elif flags & 0x100:
                    alphas.append(gn._alpha(mcal, off, bool(flags & 0x200), True))
                else:
                    alphas.append(np.zeros((64, 64), np.float32))
            # spots of this chunk in the box
            rr = ((N1 - (cn1 - (np.arange(64) + 0.5) * CH / 64)) / res).astype(int)
            cc = ((W1 - (cw1 - (np.arange(64) + 0.5) * CH / 64)) / res).astype(int)
            okr, okc = (rr >= 0) & (rr < H), (cc >= 0) & (cc < W)
            for i, L in enumerate(layers):
                if L[0] >= len(fd):
                    continue
                vis = alphas[i].copy()
                for j in range(i + 1, len(layers)):
                    vis *= 1.0 - alphas[j]
                f = fd[L[0]]
                if f not in out:
                    out[f] = np.zeros((H, W), np.float32)
                A = out[f]
                R2, C2 = np.meshgrid(rr[okr], cc[okc], indexing="ij")
                np.maximum.at(A, (R2, C2), vis[np.ix_(okr, okc)])
    return out, (H, W)


def erode(m, k):
    for _ in range(k):
        e = m.copy()
        e[1:] &= m[:-1]; e[:-1] &= m[1:]; e[:, 1:] &= m[:, :-1]; e[:, :-1] &= m[:, 1:]
        m = e
    return m


def dilate(m, k):
    for _ in range(k):
        e = m.copy()
        e[1:] |= m[:-1]; e[:-1] |= m[1:]; e[:, 1:] |= m[:, :-1]; e[:, :-1] |= m[:, 1:]
        m = e
    return m


def long_parts(m, min_len):
    """keep connected parts whose box diagonal is at least min_len spots."""
    H, W = m.shape
    lab = np.zeros(m.shape, np.int32)
    keep = np.zeros(m.shape, bool)
    k = 0
    for r0, c0 in zip(*np.nonzero(m)):
        if lab[r0, c0]:
            continue
        k += 1
        q = deque([(r0, c0)])
        lab[r0, c0] = k
        pts = []
        while q:
            r, c = q.popleft()
            pts.append((r, c))
            for dr, dc in ((1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)):
                a, b = r + dr, c + dc
                if 0 <= a < H and 0 <= b < W and m[a, b] and not lab[a, b]:
                    lab[a, b] = k
                    q.append((a, b))
        rs = [p[0] for p in pts]; cs = [p[1] for p in pts]
        if np.hypot(max(rs) - min(rs), max(cs) - min(cs)) >= min_len:
            for p in pts:
                keep[p] = True
    return keep


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--box", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--label", default="")
    a = ap.parse_args()
    box = [float(v) for v in a.box.split(",")]
    N0, N1, W0, W1 = box
    c = pt.open_client(pt.DEFAULT_WOW, None)
    tiles = gn.maid_all(c.le(pt.WDT[a.map]))
    names = gn.load_names()
    rules = gn.road_rules()
    wts, (H, W) = tex_weights(c, tiles, box)
    paved = np.zeros((H, W), np.float32)
    dirt = np.zeros((H, W), np.float32)
    rows = []
    for f, A in wts.items():
        nm = names.get(f, str(f))
        base = nm.rsplit("/", 1)[-1]
        kind = "road (today)" if gn.is_road(nm, rules) else ("dirt-type" if any(w in base for w in DIRT_WORDS) and "grass" not in base else "")
        if kind == "road (today)":
            paved = np.maximum(paved, A)
        elif kind:
            dirt = np.maximum(dirt, A)
        rows.append((float((A >= 0.4).sum()), base, kind))
    rows.sort(reverse=True)
    dm = dirt >= 0.5
    k = int(TRAIL_W / 2)
    wide = dilate(erode(dm, k), k)
    # (a wide patch's rim and a paved road's dirt shoulder aren't trails)
    narrow = dm & ~dilate(wide, 3) & ~dilate(paved >= 0.4, 3)
    trail = long_parts(narrow, TRAIL_LEN)
    # faint road: a road texture painted lightly (8% to 40% showing) in a long strip: how Tirisfal
    # draws its dirt trails
    faint = (paved >= 0.08) & (paved < 0.4)
    faint = long_parts(faint & ~erode(faint, k), TRAIL_LEN) | long_parts(faint, TRAIL_LEN)
    # picture: ground height shade
    rr, cc = np.mgrid[0:H, 0:W]
    ground = gn.gt  # (heights from gen_floors' Ground is heavier; shade by texture only)
    img = np.full((H, W, 3), 70, np.float32)
    img[dm] = (130, 95, 60)
    img[trail] = (240, 210, 40) if os.environ.get("DIRT") else img[trail]
    img[faint] = (60, 200, 255)
    img[paved >= 0.4] = (220, 40, 40)
    im = Image.fromarray(img.astype(np.uint8))
    sc = max(1, int(900 / max(H, W)))
    if sc > 1:
        im = im.resize((W * sc, H * sc), Image.NEAREST)
    d = ImageDraw.Draw(im)
    pat = os.environ.get("PATROLS")
    npat = 0
    if pat:
        for line in open(pat):
            v = line.split()
            if int(v[0]) != a.map:
                continue
            x1, y1, _, x2, y2, _ = map(float, v[1:7])
            if not (N0 <= x1 <= N1 and W0 <= y1 <= W1):
                continue
            d.line([((W1 - y1) * sc, (N1 - x1) * sc), ((W1 - y2) * sc, (N1 - x2) * sc)], fill=(60, 230, 90), width=2)
            npat += 1
    d.rectangle([0, 0, 470, 66], fill=(0, 0, 0))
    d.text((6, 4), "%s  (north up, west left, %d x %d yd)" % (a.label, W, H), fill=(255, 255, 255))
    d.text((6, 20), "red: road today (paved: road/cobble/path... in the texture name)", fill=(230, 60, 60))
    d.text((6, 34), "green lines: where patrols and escorts walk (server data)", fill=(60, 230, 90))
    d.text((6, 48), "brown: dirt-named ground textures (not used: they cover open ground too)", fill=(170, 130, 90))
    im.save(a.out)
    txt = os.path.splitext(a.out)[0] + ".txt"
    with open(txt, "w", encoding="utf-8") as f:
        f.write("%s: textures by area (square yards with 40%%+ cover)\n" % a.label)
        for area, base, kind in rows[:30]:
            f.write("%8.0f  %-45s %s\n" % (area, base, kind))
        f.write("\npaved %d sq yd, dirt-type %d, proposed trail %d\n" % ((paved >= 0.4).sum(), dm.sum(), trail.sum()))
    print(a.out, "paved", int((paved >= 0.4).sum()), "faint", int(faint.sum()), "dirt", int(dm.sum()))


if __name__ == "__main__":
    main()
