# Builds the saved-place marker art: Media\Place<Shape>.tga (the fill, tinted in game) and
# Media\Place<Shape>Edge.tga (the white outline shape, drawn under the fill). Shapes: Diamond, Pin,
# Flag, Star. 64 x 64 white anti-aliased masks. Usage: py gen_place_markers.py <Media folder>
import math, struct, sys
from PIL import Image, ImageDraw, ImageFilter
BIG, N, ERODE = 512, 64, 49          # drawn at 512 and shrunk; the fill is the shape pulled in about 3 texels

def mask(draw_fn):
    im = Image.new("L", (BIG, BIG), 0)
    draw_fn(ImageDraw.Draw(im))
    return im

def diamond(d): d.polygon([(256, 36), (476, 256), (256, 476), (36, 256)], fill=255)
def pin(d):
    d.ellipse([256 - 160, 196 - 160, 256 + 160, 196 + 160], fill=255)
    d.polygon([(256 - 139, 276), (256 + 139, 276), (256, 500)], fill=255)
def star(d):
    pts = []
    for i in range(10):
        r = 244 if i % 2 == 0 else 100
        a = -math.pi / 2 + i * math.pi / 5
        pts.append((256 + r * math.cos(a), 272 + r * math.sin(a)))
    d.polygon(pts, fill=255)
def pennant(d): d.polygon([(100, 40), (480, 150), (100, 270)], fill=255)
def pole(d): d.rectangle([48, 30, 100, 500], fill=255)

def eroded(m): return m.filter(ImageFilter.MinFilter(ERODE))
def union(a, b): return Image.eval(Image.merge("RGB", (a, b, a)).convert("L"), lambda v: v) if False else Image.fromarray(__import__("numpy").maximum(__import__("numpy").array(a), __import__("numpy").array(b)))

def save(m, path):
    m = m.resize((N, N), Image.LANCZOS)
    a = list(m.getdata())
    head = struct.pack('<BBBHHBHHHHBB', 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8)
    body = bytearray()
    for j in range(N - 1, -1, -1):
        for i in range(N):
            body += bytes((255, 255, 255, a[j * N + i]))
    open(path, 'wb').write(head + body)

out = sys.argv[1]
sh = {}
sh["Diamond"] = (mask(diamond), eroded(mask(diamond)))
pm = mask(pin)
hole = Image.new("L", (BIG, BIG), 0); ImageDraw.Draw(hole).ellipse([256 - 62, 196 - 62, 256 + 62, 196 + 62], fill=255)
import numpy as np
pfill = np.array(eroded(pm)); pfill[np.array(hole) > 0] = 0
sh["Pin"] = (pm, Image.fromarray(pfill))
sh["Star"] = (mask(star), eroded(mask(star)))
sh["Flag"] = (union(mask(pennant), mask(pole)), eroded(mask(pennant)))
for name, (edge, fill) in sh.items():
    save(edge, "%s/Place%sEdge.tga" % (out, name))
    save(fill, "%s/Place%s.tga" % (out, name))
    print(name, "ok")
