"""Check sheets of the bridge decks gen_world.py marked as road (read only).
    py bridge_sheet.py <gen_world out dir> <map> <out prefix> [--per 30]
Each tile: the game's minimap around one deck piece (1 yd per px), the deck columns marked as road in magenta."""
import sys, os, glob, math
import numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mini
rp = mini.rp
d, m, pre = sys.argv[1], int(sys.argv[2]), sys.argv[3]
per = 30
c = rp.pt.open_client(rp.pt.DEFAULT_WOW, None)
items = []
for f in sorted(glob.glob(os.path.join(d, "blocks", "b_*.npz"))):
    z = np.load(f)
    if "bridges" not in z.files or not len(z["bridges"]):
        continue
    bc = z["bridge_cells"]
    for i, (x, y, size) in enumerate(z["bridges"]):
        items.append((x, y, size, bc[bc[:, 2] == i][:, :2]))
# the same piece can show up in two blocks (edge): keep one per 30 yd
seen = []
uniq = []
for it in sorted(items, key=lambda t: (-len(t[3]))):
    if any(abs(it[0] - a) < 30 and abs(it[1] - b) < 30 for a, b in seen):
        continue
    seen.append((it[0], it[1])); uniq.append(it)
uniq.sort(key=lambda t: (-t[0], -t[1]))
print(len(items), "pieces,", len(uniq), "after joining")
T = 220
for s in range(0, len(uniq), per):
    part = uniq[s:s + per]
    cols = 6
    sheet = Image.new("RGB", (cols * (T + 4), math.ceil(len(part) / cols) * (T + 18)), (0, 0, 0))
    dr = ImageDraw.Draw(sheet)
    for k, (x, y, size, cells) in enumerate(part):
        half = max(60, min(160, size * 0.75 + 30))
        b = (x - half, x + half, y - half, y + half)
        im = mini.mosaic(c, m, b)
        a = np.asarray(im).copy()
        for cx, cy in cells:
            r, cc = int(b[1] - cx), int(b[3] - cy)
            a[max(0, r - 1):r + 1, max(0, cc - 1):cc + 1] = (255, 0, 255)
        im = Image.fromarray(a).resize((T, T), Image.LANCZOS)
        X, Y = (k % cols) * (T + 4), (k // cols) * (T + 18)
        sheet.paste(im, (X, Y + 16))
        dr.text((X + 2, Y + 2), "%d: %.0f, %.0f (%.0f yd)" % (s + k + 1, x, y, size), fill=(255, 255, 255))
    sheet.save("%s_%02d.png" % (pre, s // per + 1))
