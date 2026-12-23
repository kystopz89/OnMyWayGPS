"""Trails read off the game's explored zone map (a test: Tirisfal, Elwynn). The explored-area
overlays draw roads as solid lines and trails as thin or dotted lines; the bare map underneath has
the mountains and rivers. Ink = map pixels clearly darker than their surroundings; new ink = ink
on an explored overlay that the bare map doesn't have there (so mountain strokes drop out). New ink
is joined over small gaps (dotted lines), and a joined piece counts as a line when it is long
(LINE_LEN map pixels or more) and thin (ink pixels per pixel of length at most THIN): letters,
icons, fields and buildings fail that. Lines on today's road cells are roads already; the rest
are trails. Each trail pixel then goes to world yards (map pixel -> zone box).
    py map_trails.py --map 0 --uimap 1420 --out <png> [--patrols patrols.txt] [--label]
Writes <out>.png (check picture) and <out>_trails.txt (world x y per trail map pixel)."""
import argparse
import os
import sys
from collections import deque

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import map_vs_ground as mv   # noqa: E402

rp, gn, gf, pt = mv.rp, mv.gn, mv.gf, mv.pt
DARK = float(os.environ.get("MT_DARK", "22"))     # ink: this much darker (0..255) than the 9x9 surroundings
LINE_LEN = 25                                      # map pixels
THIN = float(os.environ.get("MT_THIN", "3.2"))     # ink pixels per pixel of length
SPARSE = int(os.environ.get("MT_SPARSE", "10"))    # most ink pixels in the 7x7 round a line pixel


def ink(img):
    g = np.asarray(img.convert("L")).astype(np.float32)
    blur = np.asarray(img.convert("L").filter(ImageFilter.BoxBlur(4))).astype(np.float32)
    rgb = np.asarray(img).astype(np.int32)
    brownish = rgb[:, :, 0] >= rgb[:, :, 2]          # (not the blue-grey water edges)
    return (blur - g > DARK) & brownish


def grow(m, k):
    for _ in range(k):
        e = m.copy()
        e[1:] |= m[:-1]
        e[:-1] |= m[1:]
        e[:, 1:] |= m[:, :-1]
        e[:, :-1] |= m[:, 1:]
        m = e
    return m


def parts(m):
    H, W = m.shape
    lab = np.zeros(m.shape, np.int32)
    out = []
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
            for dr in (-1, 0, 1):
                for dc in (-1, 0, 1):
                    a, b = r + dr, c + dc
                    if 0 <= a < H and 0 <= b < W and m[a, b] and not lab[a, b]:
                        lab[a, b] = k
                        q.append((a, b))
        out.append(pts)
    return out


def span(pts):
    rs = [p[0] for p in pts]
    cs = [p[1] for p in pts]
    return float(np.hypot(max(rs) - min(rs), max(cs) - min(cs)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--uimap", type=int, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--patrols", default=None)
    ap.add_argument("--label", default="")
    a = ap.parse_args()
    asg = [r for r in gf.wago_table("UiMapAssignment", "1.60.1.71139") if r["UiMapID"] == str(a.uimap) and r["OrderIndex"] == "0"][0]
    n0, w0, n1, w1 = (float(asg["Region_0"]), float(asg["Region_1"]), float(asg["Region_3"]), float(asg["Region_4"]))
    c = pt.open_client(pt.DEFAULT_WOW, None)
    full, base, amask = mv.map_image(c, a.uimap, parts=True)
    MW, MH = full.size
    over = np.asarray(amask) > 128
    new = ink(full) & ~grow(ink(base), 1) & over
    # today's road cells, at map pixels
    res = max((n1 - n0) / MH, (w1 - w0) / MW) / 2
    tiles = gn.maid_all(c.le(pt.WDT[a.map]))
    names = gn.load_names()
    rules = gn.road_rules()
    wts, (H, W) = rp.tex_weights(c, tiles, (n0, n1, w0, w1), res)
    road = np.zeros((H, W), bool)
    for f, A in wts.items():
        if gn.is_road(names.get(f, ""), rules):
            road |= A >= 0.4
    roadm = np.asarray(Image.fromarray(road.astype(np.uint8) * 255).resize((MW, MH), Image.BILINEAR)) > 60
    # lines: sparse new ink (a thin line or a row of dots: few ink pixels round each one; fields,
    # letters, icons and double-lined roads are denser), joined over 2-pixel gaps, long and thin
    k = 7
    pad_ = np.pad(new.astype(np.int32), k // 2)
    cs = pad_.cumsum(0).cumsum(1)
    cs = np.pad(cs, ((1, 0), (1, 0)))
    dens = cs[k:, k:] - cs[:-k, k:] - cs[k:, :-k] + cs[:-k, :-k]
    new = new & (dens <= SPARSE)
    joined = grow(new, 2)
    line = np.zeros(new.shape, bool)
    for pts in parts(joined):
        length = span(pts)
        if length < LINE_LEN:
            continue
        nink = sum(1 for p in pts if new[p])
        if nink / length <= THIN:
            for p in pts:
                if new[p]:
                    line[p] = True
    trail = line & ~grow(roadm, 3)
    keep = np.zeros(trail.shape, bool)
    for pts in parts(grow(trail, 2)):
        if span(pts) >= LINE_LEN * 0.6:
            for p in pts:
                if trail[p]:
                    keep[p] = True
    trail = keep
    # picture
    img = np.asarray(full).astype(np.float32) * 0.75
    img[roadm] = (230, 30, 30)
    img[grow(trail, 1)] = (0, 230, 255)
    im = Image.fromarray(img.clip(0, 255).astype(np.uint8)).resize((MW * 2, MH * 2), Image.NEAREST)
    d = ImageDraw.Draw(im)
    npat = near = 0
    if a.patrols:
        tr_big = grow(trail, 3)
        for l in open(a.patrols):
            v = l.split()
            if int(v[0]) != a.map:
                continue
            x1, y1, _, x2, y2, _ = map(float, v[1:7])
            px1, py1 = (w1 - y1) / (w1 - w0) * MW, (n1 - x1) / (n1 - n0) * MH
            px2, py2 = (w1 - y2) / (w1 - w0) * MW, (n1 - x2) / (n1 - n0) * MH
            if not (0 <= px1 < MW and 0 <= py1 < MH):
                continue
            d.line([(px1 * 2, py1 * 2), (px2 * 2, py2 * 2)], fill=(60, 230, 90), width=1)
            npat += 1
            if tr_big[int(py1), int(px1)]:
                near += 1
    d.rectangle([0, 0, 900, 40], fill=(0, 0, 0))
    d.text((6, 4), "%s: red = road textures (today), cyan = trails read off the map, green = patrol paths" % a.label, fill=(255, 255, 255))
    d.text((6, 20), "trail map pixels %d (about %d yd of trail); patrol steps %d, of them on a detected trail %d" % (
        trail.sum(), int(trail.sum() * res * 2), npat, near), fill=(200, 200, 200))
    im.save(a.out)
    with open(os.path.splitext(a.out)[0] + "_trails.txt", "w") as f:
        for r, cc in zip(*np.nonzero(trail)):
            f.write("%.1f %.1f\n" % (n1 - (r + 0.5) / MH * (n1 - n0), w1 - (cc + 0.5) / MW * (w1 - w0)))
    print(a.out, "trail px", int(trail.sum()), "patrol steps", npat, "on trails", near)


if __name__ == "__main__":
    main()
