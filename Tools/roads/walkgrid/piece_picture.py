"""Picture of a walled-off piece (build_world's unreach list) with the ground round it.
    py piece_picture.py <world dir> <map> <piece id> <out png> <label> [pad yd]
Grey: the ground you can reach (lighter = higher); red: the piece nobody can get to; black: nothing
walkable; green cross: the nearest reachable spot to the piece; white ring: the piece's middle."""
import sys
import numpy as np
from PIL import Image, ImageDraw

d, cid, pid, out, label = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), sys.argv[4], sys.argv[5]
pad = float(sys.argv[6]) if len(sys.argv) > 6 else 250
g = np.load(d + "/graph.npz")
gid, piece, z = g["gid"], g["piece"], g["z"]
meta = np.load(d + "/meta.npz")
N1, W1 = float(meta["box"][1]), float(meta["box"][3])
WC = int(meta["WC"])
cell = gid // 8
R, C = cell // WC, cell % WC
m = piece == pid
r0, r1 = R[m].min() - int(pad / 4), R[m].max() + int(pad / 4)
c0, c1 = C[m].min() - int(pad / 4), C[m].max() + int(pad / 4)
sel = (R >= r0) & (R <= r1) & (C >= c0) & (C <= c1)
H, W = r1 - r0 + 1, c1 - c0 + 1
top = np.full((H, W), np.nan)
red = np.zeros((H, W), bool)
unre = set(int(v) for v in open(d + "/WalkGrid%d.lua" % cid).read(2000000).split("unreach = {")[1].split("}")[0].replace(",", " ").split())
for i in np.nonzero(sel)[0]:
    rr, cc = R[i] - r0, C[i] - c0
    if piece[i] == pid:
        red[rr, cc] = True
    elif int(piece[i]) not in unre:
        if not (top[rr, cc] == top[rr, cc]) or z[i] > top[rr, cc]:
            top[rr, cc] = z[i]
lo, hi = np.nanpercentile(top, 2), np.nanpercentile(top, 98)
sh = np.clip((np.nan_to_num(top, nan=lo) - lo) / max(1, hi - lo), 0, 1)
img = np.stack([sh * 160 + 60] * 3, axis=-1)
img[np.isnan(top)] = (0, 0, 0)
img[red] = (230, 40, 40)
sc = max(1, int(700 / max(H, W)))
im = Image.fromarray(img.astype(np.uint8)).resize((W * sc, H * sc), Image.NEAREST)
dr = ImageDraw.Draw(im)
pr, pc = R[m].mean() - r0, C[m].mean() - c0
dr.ellipse([pc * sc - 8, pr * sc - 8, pc * sc + 8, pr * sc + 8], outline=(255, 255, 255), width=2)
# nearest reachable node to the piece's middle
cand = np.nonzero(sel & ~np.isin(piece, list(unre)))[0]
dd = (R[cand] - r0 - pr) ** 2 + (C[cand] - c0 - pc) ** 2
j = cand[np.argmin(dd)]
jr, jc = R[j] - r0, C[j] - c0
dr.line([jc * sc - 8, jr * sc, jc * sc + 8, jr * sc], fill=(40, 230, 40), width=3)
dr.line([jc * sc, jr * sc - 8, jc * sc, jr * sc + 8], fill=(40, 230, 40), width=3)
xm, ym = N1 - (R[m].mean() + 0.5) * 4, W1 - (C[m].mean() + 0.5) * 4
xj, yj = N1 - (R[j] + 0.5) * 4, W1 - (C[j] + 0.5) * 4
dr.rectangle([0, 0, W * sc, 50], fill=(0, 0, 0))
dr.text((6, 4), label + "  (north up, west left, %d x %d yd)" % (W * 4, H * 4), fill=(255, 255, 255))
dr.text((6, 20), "red: walled off (%d sq yd, height %.0f to %.0f), world %.0f, %.0f" % (m.sum() * 16, z[m].min(), z[m].max(), xm, ym), fill=(240, 80, 80))
dr.text((6, 34), "green cross: nearest reachable spot, world %.0f, %.0f, height %.0f" % (xj, yj, z[j]), fill=(80, 240, 80))
im.save(out)
print(out, "middle", round(xm), round(ym), "nearest reachable", round(xj), round(yj), round(float(z[j])))
