"""The zone's own world map drawing next to its ground textures (read only).
    py map_vs_ground.py --map 0 --uimap 1420 --out <png> [--res 4] [--label Tirisfal]
Left: the game's map of the zone with today's road cells (road-named textures, 40%+) in red over it.
Right: the ground, coloured by the texture that shows most at each spot; the legend lists every
texture with its colour, how much ground it has, and whether it counts as road today (ROAD)."""
import argparse
import os
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)
import road_probe as rp     # noqa: E402
import gen_floors as gf     # noqa: E402

gn, pt = rp.gn, rp.pt
PALETTE = [(31, 119, 180), (255, 127, 14), (44, 160, 44), (148, 103, 189), (140, 86, 75), (227, 119, 194),
           (127, 127, 127), (188, 189, 34), (23, 190, 207), (174, 199, 232), (255, 187, 120), (152, 223, 138),
           (197, 176, 213), (196, 156, 148), (247, 182, 210), (199, 199, 199), (219, 219, 141), (158, 218, 229)]


def map_image(c, uimap, parts=False):
    x = gf.wago_table("UiMapXMapArt", "1.60.1.71139")
    art = [r["UiMapArtID"] for r in x if r["UiMapID"] == str(uimap)]
    tiles = [r for r in gf.wago_table("UiMapArtTile", "1.60.1.71139") if r["UiMapArtID"] in art and r["LayerIndex"] == "0"]
    R = max(int(t["RowIndex"]) for t in tiles) + 1
    C = max(int(t["ColIndex"]) for t in tiles) + 1
    img = Image.new("RGB", (C * 256, R * 256))
    for t in tiles:
        b = c.le(int(t["FileDataID"]))
        if not b:
            continue
        rgba = pt.blp_to_rgba(b)
        if not rgba:
            continue
        w, h, px = rgba
        im = Image.frombytes("RGBA", (w, h), bytes(px)).convert("RGB")
        img.paste(im, (int(t["ColIndex"]) * 256, int(t["RowIndex"]) * 256))
    # the explored-area overlays (towns, fields, roads: what a fully explored map shows)
    ov = [r for r in gf.wago_table("WorldMapOverlay", "1.60.1.71139") if r["UiMapArtID"] in art]
    ot = gf.wago_table("WorldMapOverlayTile", "1.60.1.71139")
    byov = {}
    for t in ot:
        byov.setdefault(t["WorldMapOverlayID"], []).append(t)
    img = img.convert("RGBA")
    base = img.copy()
    amask = np.zeros((img.size[1], img.size[0]), np.uint8)
    for o in ov:
        ts = [t for t in byov.get(o["ID"], []) if t["LayerIndex"] == "0"]
        if not ts:
            continue
        R = max(int(t["RowIndex"]) for t in ts) + 1
        C = max(int(t["ColIndex"]) for t in ts) + 1
        oi = Image.new("RGBA", (C * 256, R * 256), (0, 0, 0, 0))
        for t in ts:
            b = c.le(int(t["FileDataID"]))
            rgba = pt.blp_to_rgba(b) if b else None
            if not rgba:
                continue
            w, h, px = rgba
            oi.paste(Image.frombytes("RGBA", (w, h), bytes(px)), (int(t["ColIndex"]) * 256, int(t["RowIndex"]) * 256))
        oi = oi.crop((0, 0, int(o["TextureWidth"]), int(o["TextureHeight"])))
        img.alpha_composite(oi, (int(o["OffsetX"]), int(o["OffsetY"])))
        am = Image.new("L", img.size, 0)
        am.paste(oi.getchannel("A"), (int(o["OffsetX"]), int(o["OffsetY"])))
        amask = np.maximum(amask, np.asarray(am))
    if parts:
        box = (0, 0, 1002, 668)
        return img.convert("RGB").crop(box), base.convert("RGB").crop(box), Image.fromarray(amask).crop(box)
    return img.convert("RGB").crop((0, 0, 1002, 668))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--uimap", type=int, default=0)
    ap.add_argument("--out", required=True)
    ap.add_argument("--res", type=float, default=4.0)
    ap.add_argument("--label", default="")
    ap.add_argument("--box", default=None, help="N0,N1,W0,W1: a close-up (no map art; roads outlined)")
    a = ap.parse_args()
    if a.box:
        n0, n1, w0, w1 = [float(v) for v in a.box.split(",")]
    else:
        asg = [r for r in gf.wago_table("UiMapAssignment", "1.60.1.71139") if r["UiMapID"] == str(a.uimap) and r["OrderIndex"] == "0"][0]
        n0, w0, n1, w1 = (float(asg["Region_0"]), float(asg["Region_1"]), float(asg["Region_3"]), float(asg["Region_4"]))
    c = pt.open_client(pt.DEFAULT_WOW, None)
    tiles = gn.maid_all(c.le(pt.WDT[a.map]))
    names = gn.load_names()
    rules = gn.road_rules()
    wts, (H, W) = rp.tex_weights(c, tiles, (n0, n1, w0, w1), a.res)
    fds = list(wts)
    stack = np.stack([wts[f] for f in fds])
    best = stack.argmax(axis=0)
    has = stack.max(axis=0) > 0
    area = {f: int(((best == i) & has).sum() * a.res * a.res) for i, f in enumerate(fds)}
    order = sorted(fds, key=lambda f: -area[f])
    col = {f: PALETTE[i % len(PALETTE)] for i, f in enumerate(order)}
    road = np.zeros((H, W), bool)
    lut = np.zeros((len(fds), 3), np.uint8)
    for i, f in enumerate(fds):
        lut[i] = col[f]
        if gn.is_road(names.get(f, ""), rules):
            road |= wts[f] >= 0.4
    ground = lut[best]
    ground[~has] = (0, 0, 0)
    # the map, resampled onto the same grid (map x = west -> east, y = north -> south)
    if a.box:
        # close-up: left = the ground with today's road cells red, right = the ground alone
        left = ground.astype(np.float32).copy()
        left[road] = (255, 0, 0)
    else:
        m = map_image(c, a.uimap).resize((W, H), Image.BILINEAR)
        left = np.asarray(m).astype(np.float32)
        left[road] = left[road] * 0.35 + np.array([255, 0, 0]) * 0.65
    pad = 260
    canvas = Image.new("RGB", (W * 2 + 10 + pad, max(H, 40 + 16 * min(len(order), 40))), (20, 20, 20))
    canvas.paste(Image.fromarray(left.astype(np.uint8)), (0, 0))
    canvas.paste(Image.fromarray(ground), (W + 10, 0))
    d = ImageDraw.Draw(canvas)
    d.rectangle([0, 0, 330, 16], fill=(0, 0, 0))
    d.text((4, 4), "%s: %s + today's roads (red)" % (a.label, "ground" if a.box else "game map"), fill=(255, 255, 255))
    d.rectangle([W + 10, 0, W + 280, 16], fill=(0, 0, 0))
    d.text((W + 14, 4), "ground: the texture that shows most", fill=(255, 255, 255))
    x0 = W * 2 + 18
    d.text((x0, 4), "textures (sq yd, ROAD = counted)", fill=(255, 255, 255))
    for i, f in enumerate(order[:40]):
        y = 24 + i * 16
        d.rectangle([x0, y, x0 + 12, y + 12], fill=col[f])
        nm = names.get(f, str(f)).rsplit("/", 1)[-1].replace("_s.blp", "").replace(".blp", "")
        tag = " ROAD" if gn.is_road(names.get(f, ""), rules) else ""
        d.text((x0 + 16, y), "%s %dk%s" % (nm[:26], area[f] // 1000, tag), fill=(255, 90, 90) if tag else (220, 220, 220))
    canvas.save(a.out)
    txt = os.path.splitext(a.out)[0] + ".txt"
    with open(txt, "w", encoding="utf-8") as fh:
        for f in order:
            fh.write("%9d  %-50s %s\n" % (area[f], names.get(f, str(f)), "ROAD" if gn.is_road(names.get(f, ""), rules) else ""))
    print(a.out)


if __name__ == "__main__":
    main()
