"""Picture: fine field (ground shade, red = wall between neighbouring floors at the main level),
old route (cyan) and new route (magenta). py plot_routes.py <dir> <routes> <name substring> <box n0,n1,w0,w1> [scale]"""
import sys, json, numpy as np
from PIL import Image, ImageDraw
d, routes, want, box = sys.argv[1], sys.argv[2], sys.argv[3], [float(v) for v in sys.argv[4].split(",")]
sc = int(sys.argv[5]) if len(sys.argv) > 5 else 2
f = np.load(d + "/fine.npz"); FZ, FF, LE, LS = f["FZ"], f["FF"], f["LE"], f["LS"]; N0, N1, W0, W1 = f["box"]
r0, r1 = int((N1 - box[1]) / 2), int((N1 - box[0]) / 2)
c0, c1 = int((W1 - box[3]) / 2), int((W1 - box[2]) / 2)
fz = FZ[r0:r1, c0:c1]; ff = FF[r0:r1, c0:c1]
isT = ff == 1
top = np.nanargmax(np.where(np.isnan(fz), -1e9, fz), axis=2)
mi = np.where(isT.any(axis=2), np.argmax(isT, axis=2), top)
zmain = np.take_along_axis(fz, mi[:, :, None], axis=2)[:, :, 0]
lo, hi = np.nanpercentile(zmain, 2), np.nanpercentile(zmain, 98)
sh = np.clip((np.nan_to_num(zmain, nan=lo) - lo) / max(1, hi - lo), 0, 1)
img = np.stack([sh * 150 + 70] * 3, axis=-1); img[np.isnan(zmain)] = (0, 0, 0)
wet = np.take_along_axis(ff, mi[:, :, None], axis=2)[:, :, 0] == 2
img[wet] = (60, 80, 170)
hh, ww = fz.shape[:2]
wall = np.zeros((hh, ww), bool)
for kind in ("E", "S"):
    M = (LE if kind == "E" else LS)[r0:r1, c0:c1]
    A, B, M2 = (fz[:, :-1], fz[:, 1:], M[:, :-1]) if kind == "E" else (fz[:-1], fz[1:], M[:-1])
    mA = mi[:, :-1] if kind == "E" else mi[:-1]; mB = mi[:, 1:] if kind == "E" else mi[1:]
    za = np.take_along_axis(A, mA[:, :, None], axis=2)[:, :, 0]; zb = np.take_along_axis(B, mB[:, :, None], axis=2)[:, :, 0]
    bit = (np.uint64(1) << (mA * 8 + mB).astype(np.uint64))
    bad = (np.abs(za - zb) <= 2.4) & ((M2 & bit) == 0)
    if kind == "E": wall[:, :-1] |= bad
    else: wall[:-1] |= bad
img[wall] = (230, 40, 40)
im = Image.fromarray(img.clip(0, 255).astype(np.uint8)).resize((ww * sc, hh * sc), Image.NEAREST)
dr = ImageDraw.Draw(im)
for l in open(routes):
    R = json.loads(l)
    if want not in R["name"]: continue
    for kind, colr in (("old", (0, 230, 230)), ("new", (255, 0, 255))):
        pts = [((W1 - p[1]) / 2 * sc - c0 * sc, (N1 - p[0]) / 2 * sc - r0 * sc) for p in R[kind]]
        if len(pts) > 1: dr.line(pts, fill=colr, width=2)
out = d + "/route_%s.png" % want.replace(" ", "_").replace("'", "")
im.save(out); print(out)
