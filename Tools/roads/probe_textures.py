"""OpenMap NavKit roads probe (step 1): which ground textures does one map tile use, and where?

Reads the local WoW Forever client through Lodestar's casc.py (MIT, used unchanged from
..\\lodestar) and, for one ADT tile (533 x 533 yards), lists every ground texture layer:
its file name, how many of the 256 chunks use it, how much of the tile it covers, and a
32 x 32 letter map (one letter per 16.7-yard walk-grid cell) of the texture that shows most.
Road textures should show up as names with "road", "cobble", "path"... and as lines on the map.

It also saves the tile's minimap image (and, with --png, every texture) as PNG files, so the
minimap fallback can be judged from the same run.

Nothing is changed in the game folder. Output goes to the screen and to probe_output.txt.

    py probe_textures.py                          # two road-heavy test tiles (Goldshire, Crossroads)
    py probe_textures.py --pos -9460 60 --map 0   # the tile under a world position
    py probe_textures.py --tile 48 32 --map 0     # tile row 48, column 32 (Eastern Kingdoms)
    py probe_textures.py --png                    # also save each texture as PNG
    py probe_textures.py --wow "D:\\Games\\World of Warcraft"

--pos takes the first two numbers of  /run print(UnitPosition("player"))  as printed;
the fourth number printed is the map (0 = Eastern Kingdoms, 1 = Kalimdor).

Written for OpenMap NavKit. Uses no code or data from other addons.
"""
import argparse
import csv
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lodestar"))
import casc  # noqa: E402  (Lodestar, MIT)

TILE = 1600 / 3                    # yards per ADT tile
TOPO = 32 * TILE                   # world x/y of the grid's top-left corner
WDT = {0: 775971, 1: 782779}       # world/maps/azeroth/azeroth.wdt, world/maps/kalimdor/kalimdor.wdt
DEFAULT_WOW = r"C:\Program Files (x86)\World of Warcraft"
SAMPLES = [("Goldshire, Elwynn Forest", 0, -9460.0, 60.0),
           ("The Crossroads, The Barrens", 1, -440.0, -2650.0)]
ROADISH = ("road", "cobble", "path", "trail", "brick", "pave", "street", "flagstone")
LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

out_lines = []


def say(s=""):
    print(s)
    out_lines.append(s)


# ---------------------------------------------------------------- client / names
def open_client(wow, product):
    info_path = os.path.join(wow, ".build.info")
    if not os.path.exists(info_path):
        sys.exit("No .build.info in %s. Pass the World of Warcraft folder (the one that holds "
                 "Data and _forever_) with --wow." % wow)
    rows = [l.rstrip("\n").split("|") for l in open(info_path, encoding="utf-8")]
    head = [h.split("!")[0] for h in rows[0]]
    prods = [dict(zip(head, r)) for r in rows[1:] if len(r) == len(head)]
    say("Products in .build.info: " + ", ".join("%s (%s)" % (p.get("Product"), p.get("Version")) for p in prods))
    names = [p.get("Product") for p in prods]
    if not product:
        pick = [p for p in prods if p.get("Product") == "wowf"] or \
               [p for p in prods if p.get("Version", "").startswith("1.60")] or \
               [p for p in prods if p.get("Product") == casc.PRODUTO] or prods
        product = pick[0].get("Product")
    if product not in names:
        sys.exit("Product %r is not in .build.info; pick one with --product." % product)
    say("Using product: %s" % product)
    c = casc.Casc(raiz=wow, produto=product)
    say("Build: %s, %d files in root" % (c.versao, len(c._raiz)))
    return c


def load_names(paths):
    names = {}
    for p in paths:
        if not p or not os.path.exists(p):
            continue
        with open(p, encoding="utf-8", errors="replace") as fh:
            for row in csv.reader(fh, delimiter=";"):
                if len(row) >= 2 and row[0].isdigit():
                    names[int(row[0])] = row[1].strip()
        say("Names loaded from %s (%d so far)" % (os.path.basename(p), len(names)))
    return names


# ---------------------------------------------------------------- ADT tex0 parsing
def maid_entry(wdt, row, col):
    maid = dict(casc.pedacos_wow(wdt)).get("MAID")
    if not maid:
        return None
    vals = struct.unpack_from("<8I", maid, (row * 64 + col) * 32)
    keys = ("root", "obj0", "obj1", "tex0", "lod", "mapTexture", "mapTextureN", "minimap")
    return dict(zip(keys, vals))


def big_alpha(wdt):
    mphd = dict(casc.pedacos_wow(wdt)).get("MPHD")
    flags = struct.unpack_from("<I", mphd, 0)[0] if mphd else 0
    return bool(flags & 0x4 or flags & 0x80), flags


def alpha_map(mcal, off, compressed, big):
    """64 x 64 alpha (0..255) for one layer, as a list of 4096 ints."""
    if compressed:
        a, p = [], off
        while len(a) < 4096 and p < len(mcal):
            b = mcal[p]
            p += 1
            n = b & 0x7F
            if b & 0x80:
                a.extend([mcal[p]] * n)
                p += 1
            else:
                a.extend(mcal[p:p + n])
                p += n
        a = list(a[:4096])
    elif big:
        a = list(mcal[off:off + 4096])
    else:
        a = []
        for b in mcal[off:off + 2048]:
            a.append((b & 0x0F) * 17)
            a.append((b >> 4) * 17)
    a += [0] * (4096 - len(a))
    return a


def tex_list(chunks):
    d = dict(chunks)
    if "MDID" in d:
        n = len(d["MDID"]) // 4
        return [("fdid", v) for v in struct.unpack_from("<%dI" % n, d["MDID"], 0)], "MDID"
    if "MTEX" in d:
        return [("name", s.decode("latin-1")) for s in d["MTEX"].split(b"\0") if s], "MTEX"
    return [], "none"


def read_layers(adt, has_header, big):
    """Per chunk (256, row-major): list of (texture index, flags, alpha or None)."""
    chunks = casc.pedacos_wow(adt)
    texs, src = tex_list(chunks)
    per_chunk = []
    for nome, b in chunks:
        if nome != "MCNK":
            continue
        sub = dict(casc.pedacos_wow(b[128:] if has_header else b))
        mcly, mcal = sub.get("MCLY", b""), sub.get("MCAL", b"")
        layers = []
        for i in range(len(mcly) // 16):
            tid, flags, off, _eff = struct.unpack_from("<IIIi", mcly, i * 16)
            a = None
            if i > 0 and flags & 0x100:
                a = alpha_map(mcal, off, bool(flags & 0x200), big)
            layers.append((tid, flags, a))
        per_chunk.append(layers)
    return texs, src, per_chunk


def weights(layers):
    """Visible weight (0..1) of each layer at each of 4096 alpha pixels, blending in order."""
    w = [[1.0] * 4096]
    for tid, flags, a in layers[1:]:
        a = a or [0] * 4096
        f = [x / 255.0 for x in a]
        for prev in w:
            for k in range(4096):
                prev[k] *= (1.0 - f[k])
        w.append(f)
    return w


# ---------------------------------------------------------------- BLP -> PNG (for looking only)
def write_png(path, w, h, rgba):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    raw = b"".join(b"\0" + bytes(rgba[y * w * 4:(y + 1) * w * 4]) for y in range(h))
    with open(path, "wb") as fh:
        fh.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
                 + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def _565(c):
    return (((c >> 11) & 31) * 255 // 31, ((c >> 5) & 63) * 255 // 63, (c & 31) * 255 // 31)


def _color_block(b, p, dxt1):
    c0, c1, bits = struct.unpack_from("<HHI", b, p)
    a, z = _565(c0), _565(c1)
    if c0 > c1 or not dxt1:
        pal = [a + (255,), z + (255,),
               tuple((2 * a[i] + z[i]) // 3 for i in range(3)) + (255,),
               tuple((a[i] + 2 * z[i]) // 3 for i in range(3)) + (255,)]
    else:
        pal = [a + (255,), z + (255,), tuple((a[i] + z[i]) // 2 for i in range(3)) + (255,), (0, 0, 0, 0)]
    return [pal[(bits >> (2 * k)) & 3] for k in range(16)]


def blp_to_rgba(b):
    if b[:4] != b"BLP2":
        return None
    comp, adepth, atype, _mips = b[8], b[9], b[10], b[11]
    w, h = struct.unpack_from("<II", b, 12)
    off, size = struct.unpack_from("<I", b, 20)[0], struct.unpack_from("<I", b, 84)[0]
    d = b[off:off + size]
    px = bytearray(w * h * 4)

    def put(x, y, c):
        if x < w and y < h:
            i = (y * w + x) * 4
            px[i:i + 4] = bytes(c)
    if comp == 2:
        bs = 8 if atype == 0 else 16
        p = 0
        for by in range(0, h, 4):
            for bx in range(0, w, 4):
                if p + bs > len(d):
                    break
                alpha = None
                if bs == 16 and atype == 1:            # DXT3
                    v = int.from_bytes(d[p:p + 8], "little")
                    alpha = [((v >> (4 * k)) & 15) * 17 for k in range(16)]
                elif bs == 16:                         # DXT5
                    a0, a1 = d[p], d[p + 1]
                    v = int.from_bytes(d[p + 2:p + 8], "little")
                    if a0 > a1:
                        tab = [a0, a1] + [((7 - i) * a0 + i * a1) // 7 for i in range(1, 7)]
                    else:
                        tab = [a0, a1] + [((5 - i) * a0 + i * a1) // 5 for i in range(1, 5)] + [0, 255]
                    alpha = [tab[(v >> (3 * k)) & 7] for k in range(16)]
                cols = _color_block(d, p + (8 if bs == 16 else 0), bs == 8)
                for k in range(16):
                    c = cols[k]
                    if alpha is not None:
                        c = c[:3] + (alpha[k],)
                    put(bx + k % 4, by + k // 4, c)
                p += bs
    elif comp == 3:
        for i in range(min(w * h, len(d) // 4)):
            bl, g, r, a = d[i * 4:i * 4 + 4]
            px[i * 4:i * 4 + 4] = bytes((r, g, bl, a))
    elif comp == 1:
        pal = b[148:148 + 1024]
        for i in range(min(w * h, len(d))):
            bl, g, r, _ = pal[d[i] * 4:d[i] * 4 + 4]
            px[i * 4:i * 4 + 4] = bytes((r, g, bl, 255))
    else:
        return None
    return w, h, px


def save_blp(c, fdid, path):
    b = c.le(fdid)
    if not b:
        return "not in local storage"
    try:
        r = blp_to_rgba(b)
    except Exception as e:                      # looking aid only; never stop the probe
        return "could not decode (%s)" % e
    if not r:
        return "not a BLP2 image"
    write_png(path, *r)
    return "saved %s (%dx%d)" % (os.path.basename(path), r[0], r[1])


# ---------------------------------------------------------------- the probe
def probe_tile(c, names, cid, row, col, label, outdir, png):
    say()
    say("=" * 78)
    say("%s: map %d, tile row %d col %d (ADT %d_%d)" % (label, cid, row, col, col, row))
    wdt = c.le(WDT[cid])
    if not wdt:
        say("  WDT not readable")
        return
    big, mphd = big_alpha(wdt)
    e = maid_entry(wdt, row, col)
    if not e or not e["root"]:
        say("  No ADT at this tile.")
        return
    say("  WDT MPHD flags 0x%X (big alpha: %s)" % (mphd, big))
    say("  FileDataIDs: " + ", ".join("%s=%d" % kv for kv in e.items()))
    adt, has_header = None, False
    if e["tex0"]:
        adt = c.le(e["tex0"])
    if not adt:
        say("  No _tex0 file; reading textures from the root ADT")
        adt, has_header = c.le(e["root"]), True
    if not adt:
        say("  ADT not in local storage")
        return
    texs, src, per_chunk = read_layers(adt, has_header, big)
    say("  Texture list from %s: %d textures, %d chunks" % (src, len(texs), len(per_chunk)))

    def tname(i):
        if i >= len(texs):
            return "?index %d" % i
        kind, v = texs[i]
        return v if kind == "name" else names.get(v, "fdid %d (no name in listfile)" % v)

    used = {}                            # tex index -> [chunks, layer slots, weight sum]
    cells = [[None] * 32 for _ in range(32)]
    for ci, layers in enumerate(per_chunk[:256]):
        iy, ix = divmod(ci, 16)
        w = weights(layers)
        for li, (tid, _f, _a) in enumerate(layers):
            u = used.setdefault(tid, [0, set(), 0.0])
            u[0] += 1
            u[1].add(li)
            u[2] += sum(w[li]) / 4096.0
        for sy in range(2):              # 2 x 2 walk cells per chunk, 32 x 32 alpha px each
            for sx in range(2):
                best, bv = None, -1.0
                for li, (tid, _f, _a) in enumerate(layers):
                    s = 0.0
                    for yy in range(sy * 32, sy * 32 + 32):
                        base = yy * 64 + sx * 32
                        s += sum(w[li][base:base + 32])
                    if s > bv:
                        best, bv = tid, s
                cells[iy * 2 + sy][ix * 2 + sx] = best
    order = sorted(used, key=lambda t: -used[t][2])
    letter = {t: LETTERS[i % len(LETTERS)] for i, t in enumerate(order)}
    say()
    say("  key  chunks  cover%  layers  roadish  texture")
    for t in order:
        n, slots, cov = used[t]
        nm = tname(t)
        base = nm.lower().replace("\\", "/").rsplit("/", 1)[-1]
        rd = "YES" if any(k in base for k in ROADISH) else ""
        say("  %-3s  %6d  %6.1f  %-6s  %-7s  %s" % (letter[t], n, 100.0 * cov / 256, ",".join(map(str, sorted(slots))), rd, nm))
    say()
    say("  Most visible texture per 16.7-yard cell (north at top, west at left):")
    for r in range(32):
        say("    " + "".join(letter.get(cells[r][k], ".") for k in range(32)))
    stem = os.path.join(outdir, "map%d_%02d_%02d" % (cid, row, col))
    if e["minimap"]:
        say("  Minimap image: " + save_blp(c, e["minimap"], stem + "_minimap.png"))
    else:
        say("  Minimap image: no minimap FileDataID in the WDT")
    if png:
        for t in order:
            kind, v = texs[t] if t < len(texs) else ("", 0)
            if kind == "fdid":
                say("  Texture %s: %s" % (letter[t], save_blp(c, v, "%s_tex_%s%s.png" % (stem, letter[t], "_" if letter[t].islower() else ""))))


def tile_of(x, y):
    return int((TOPO - x) // TILE), int((TOPO - y) // TILE)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--wow", default=DEFAULT_WOW, help="World of Warcraft folder (holds Data and _forever_)")
    ap.add_argument("--product", help="product from .build.info (default: wowf, else the 1.60 one)")
    ap.add_argument("--map", type=int, choices=(0, 1), help="0 = Eastern Kingdoms, 1 = Kalimdor")
    ap.add_argument("--pos", type=float, nargs=2, metavar=("X", "Y"), help="world position (UnitPosition order)")
    ap.add_argument("--tile", type=int, nargs=2, metavar=("ROW", "COL"))
    ap.add_argument("--listfile", help="extra listfile (id;path), e.g. the full community-listfile.csv")
    ap.add_argument("--png", action="store_true", help="also save every texture as PNG")
    ap.add_argument("--out", default=os.path.join(HERE, "probe_out"), help="folder for PNGs and probe_output.txt")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    say("OpenMap NavKit roads probe (Python %s)" % sys.version.split()[0])
    c = open_client(a.wow, a.product)
    names = load_names([os.path.join(HERE, "tileset-listfile.csv"), a.listfile])
    jobs = []
    if a.tile:
        jobs.append(("Tile", a.map or 0, a.tile[0], a.tile[1]))
    elif a.pos:
        r, k = tile_of(*a.pos)
        jobs.append(("Position %.0f, %.0f" % tuple(a.pos), a.map or 0, r, k))
        r2, k2 = tile_of(a.pos[1], a.pos[0])   # in case the two numbers came the other way round
        jobs.append(("Same position, numbers swapped (only one of these two is right)", a.map or 0, r2, k2))
    else:
        for label, cid, x, y in SAMPLES:
            r, k = tile_of(x, y)
            jobs.append((label, cid, r, k))
    for label, cid, r, k in jobs:
        try:
            probe_tile(c, names, cid, r, k, label, a.out, a.png)
        except Exception as e:
            import traceback
            say("  FAILED: %r" % e)
            say(traceback.format_exc())
    path = os.path.join(a.out, "probe_output.txt")
    with open(path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(out_lines) + "\n")
    print("\nSaved to %s" % path)


if __name__ == "__main__":
    log = os.path.join(HERE, "probe_out", "probe_output.txt")
    try:
        main()
    except BaseException as e:            # keep a record whatever goes wrong, even an early stop
        import traceback
        if isinstance(e, SystemExit) and e.code in (None, 0):
            raise
        say("STOPPED: %s" % (e.code if isinstance(e, SystemExit) else repr(e)))
        if not isinstance(e, SystemExit):
            say(traceback.format_exc())
        os.makedirs(os.path.dirname(log), exist_ok=True)
        with open(log, "w", encoding="utf-8") as fh:
            fh.write("\n".join(out_lines) + "\n")
        print("\nSaved to %s" % log)
        sys.exit(1)
