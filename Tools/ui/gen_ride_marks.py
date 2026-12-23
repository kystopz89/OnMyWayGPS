# Builds the ride marker art: Media\Ride<Kind>.tga (fill) and Media\Ride<Kind>Edge.tga (outline), seen
# from above with the bow up. Own simple shapes; their proportions are measured from the vehicles the
# client uses (yards, length x width): zeppelin 77.7 x 37.9, boat hull with bowsprit 103.1 x 31.2, the
# tram's train of three cars 57.9 x 11.4 (cars 18.4 long, 19.7 apart). The picture's height is the
# length (RideMark.lua SIZE), a margin of 4% each side for the outline.
# Usage: py gen_ride_marks.py <Media folder> [preview.png]
import struct, sys
from PIL import Image, ImageDraw, ImageFilter
import numpy as np
BIG, N, M = 1024, 128, 0.04

def shape(length, parts):
    im = Image.new("L", (BIG, BIG), 0); d = ImageDraw.Draw(im); k = BIG * (1 - 2 * M) / length
    P = lambda x, y: (BIG / 2 + x * k, BIG / 2 - y * k)          # x right, y toward the bow, yards from the middle
    for kind, pts in parts:
        if kind == "poly": d.polygon([P(*p) for p in pts], fill=255)
        elif kind == "sym": d.polygon([P(*p) for p in pts] + [P(-x, y) for x, y in reversed(pts)], fill=255)
        elif kind == "both":
            for s in (1, -1): d.polygon([P(s * x, y) for x, y in pts], fill=255)
        elif kind == "box": (x0, y0), (x1, y1) = P(*pts[0]), P(*pts[1]); d.rounded_rectangle([x0, y0, x1, y1], 2 * k, fill=255)
    return im

def cut(im, px): return im.filter(ImageFilter.MinFilter(px))
def save(m, path):
    m = m.resize((N, N), Image.LANCZOS); a = np.array(m)[::-1]
    px = np.full((N, N, 4), 255, np.uint8); px[..., 3] = a
    open(path, "wb").write(struct.pack("<BBBHHBHHHHBB", 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8) + px.tobytes())

KINDS = {
    "Zeppelin": (77.7, [("sym", [(0, 38.8), (2.2, 27), (7, 21.5), (4.6, 21.5), (8, 15), (13, 7.5), (15.5, -3.5), (13, -16),
                                 (8.5, -24), (7, -30)]),
                        ("both", [(17, -8), (18.9, -20), (18.2, -30), (15, -33), (9, -38.8), (7.5, -30), (12, -22)])]),
    "Boat": (103.1, [("sym", [(0.9, 51.5), (1.6, 34), (12, 22), (15.6, 10), (15.6, 8), (13, 7), (13, -14), (10.2, -36), (9.6, -44),
                              (6, -49.5), (0, -51.5)])]),
    "Tram": (57.9, [("box", ((-5.7, y + 9.2), (5.7, y - 9.2))) for y in (19.7, 0, -19.7)] +
                   [("box", ((-1.2, 12), (1.2, 7))), ("box", ((-1.2, -7), (1.2, -12)))]),
}
out = sys.argv[1]; prev = []
for name, (length, parts) in KINDS.items():
    full = shape(length, parts); inner = cut(full, 33)
    ring = Image.fromarray(np.array(full) - np.array(inner))
    save(full, "%s/Ride%s.tga" % (out, name)); save(ring, "%s/Ride%sEdge.tga" % (out, name))
    prev.append((full, ring)); print(name, "ok")
if len(sys.argv) > 2:
    im = Image.new("RGB", (900, 420), (70, 95, 60))
    for i, (f, r) in enumerate(prev):
        for px, y in ((256, 10), (64, 290), (24, 370)):
            a = f.resize((N, N), Image.LANCZOS).resize((px, px), Image.LANCZOS); b = r.resize((N, N), Image.LANCZOS).resize((px, px), Image.LANCZOS)
            im.paste((115, 190, 255), (20 + i * 290, y), a.point(lambda v: v * 0.4)); im.paste((115, 190, 255), (20 + i * 290, y), b)
    im.save(sys.argv[2])
