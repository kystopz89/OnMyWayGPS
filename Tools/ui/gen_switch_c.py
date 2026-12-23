# Builds Media\SwitchC.tga (a white anti-aliased "C", tinted in game) and a preview picture.
import math, struct, sys, zlib
N = 32                      # texels; shown as 16 x 16 UI units (2 texels per unit)
RO, RI = 7.8, 4.6           # ring: 7.8 units across, about 1.5 units thick, like the X
HALF = math.radians(45)     # half the opening
CY = 16.0
CX = 16.0 + RO * (1 - math.cos(HALF)) / 2    # the drawn shape's middle is the texture's middle
S = 16                      # samples per texel side

def inside(x, y):
    dx, dy = x - CX, y - CY
    r = math.hypot(dx, dy)
    return RI <= r <= RO and abs(math.atan2(dy, dx)) >= HALF

alpha = [[round(255 * sum(inside(i + (a + .5) / S, j + (b + .5) / S) for a in range(S) for b in range(S)) / (S * S))
          for i in range(N)] for j in range(N)]

head = struct.pack('<BBBHHBHHHHBB', 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8)
body = bytearray()
for j in range(N - 1, -1, -1):
    for i in range(N):
        body += bytes((255, 255, 255, alpha[j][i]))
open(sys.argv[1], 'wb').write(head + body)
xs = [i for j in range(N) for i in range(N) if alpha[j][i] > 127]
ys = [j for j in range(N) for i in range(N) if alpha[j][i] > 127]
print('solid box x', min(xs), max(xs) + 1, 'y', min(ys), max(ys) + 1)

# preview: the button at a screen scale (px per UI unit), point-sampled quads and bilinear texture
BG, FILL, EDGE, GOLD = (20, 20, 22), (38, 38, 48), (76, 76, 87), (255, 209, 26)
def quad(px, py, cx, cy, w, h, ang):
    dx, dy = px - cx, py - cy
    u = dx * math.cos(ang) + dy * math.sin(ang)
    v = -dx * math.sin(ang) + dy * math.cos(ang)
    return abs(u) <= w / 2 and abs(v) <= h / 2
def old_c(x, y):          # the six bars of the old drawing (UI units, y up)
    R, GAP, n = 3, 45, 6
    step = (360 - 2 * GAP) / n
    for k in range(1, n + 1):
        a = math.radians(GAP + (k - .5) * step)
        w = 2 * R * math.sin(math.radians(step) / 2) + .8
        if quad(x, y, R * math.cos(a) + .5, R * math.sin(a), w, 1.5, a + math.pi / 2): return 1
    return 0
def the_x(x, y):
    return 1 if quad(x, y, 0, 0, 9, 1.5, math.pi / 4) or quad(x, y, 0, 0, 9, 1.5, -math.pi / 4) else 0
def tex(x, y):
    u, v = (x + 8) * 2 - .5, (8 - y) * 2 - .5
    i, j = math.floor(u), math.floor(v)
    fu, fv = u - i, v - j
    g = lambda a, b: alpha[b][a] / 255 if 0 <= a < N and 0 <= b < N else 0
    return (g(i, j) * (1 - fu) + g(i + 1, j) * fu) * (1 - fv) + (g(i, j + 1) * (1 - fu) + g(i + 1, j + 1) * fu) * fv
def button(fn, s):
    size = round(18 * s)
    img = [[BG] * size for _ in range(size)]
    for py in range(size):
        for px in range(size):
            x, y = (px + .5) / s - 9, 9 - (py + .5) / s
            c = FILL if max(abs(x), abs(y)) <= 8 else EDGE
            a = fn(x, y)
            img[py][px] = tuple(round(c[k] * (1 - a) + GOLD[k] * a) for k in range(3))
    return img
Z, PAD = 8, 24
rows = []
for s in (1.2, 1.5, 2.0):
    tiles = [button(f, s) for f in (old_c, tex, the_x)]
    h = len(tiles[0]) * Z
    for y in range(h):
        row = [BG] * PAD
        for t in tiles:
            for x in range(len(t[0]) * Z): row.append(t[y // Z][x // Z])
            row += [BG] * PAD
        rows.append(row)
    rows += [[BG] * len(rows[-1])] * PAD
W = max(len(r) for r in rows)
rows = [[BG] * W] * PAD + [r + [BG] * (W - len(r)) for r in rows]
raw = b''.join(b'\0' + bytes(v for p in r for v in p) for r in rows)
def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
open(sys.argv[2], 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, len(rows), 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b''))
