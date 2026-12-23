# Builds Media\Gear.tga (a white anti-aliased gear, tinted in game) for the Trip window's settings button.
import math, struct, sys
N = 32                       # texels; shown as 16 x 16 UI units
CX = CY = 16.0
R_BODY, R_TOOTH, R_HOLE = 10.0, 14.0, 4.6   # texels
TEETH = 8
S = 8
def inside(x, y):
    dx, dy = x - CX, y - CY
    r = math.hypot(dx, dy)
    if r < R_HOLE or r > R_TOOTH: return False
    if r <= R_BODY: return True
    a = math.atan2(dy, dx) % (2 * math.pi / TEETH)
    c = a - math.pi / TEETH
    # tooth: trapezoid, narrower toward the tip
    half = (0.30 - 0.10 * (r - R_BODY) / (R_TOOTH - R_BODY)) * (2 * math.pi / TEETH) / 2 * 2
    return abs(c) <= half
alpha = [[round(255 * sum(inside(i + (a + .5) / S, j + (b + .5) / S) for a in range(S) for b in range(S)) / (S * S))
          for i in range(N)] for j in range(N)]
head = struct.pack('<BBBHHBHHHHBB', 0, 0, 2, 0, 0, 0, 0, 0, N, N, 32, 8)
body = bytearray()
for j in range(N - 1, -1, -1):
    for i in range(N):
        body += bytes((255, 255, 255, alpha[j][i]))
open(sys.argv[1], 'wb').write(head + body)
for row in alpha: print(''.join('#' if v > 127 else '.' for v in row))
