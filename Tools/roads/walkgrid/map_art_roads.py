"""The zone's map art as the game draws it, next to the same art with our road cells (road-named
ground textures, 40%+) drawn on it as a thin red outline (read only).
    py map_art_roads.py --map 0 --uimap 1429 --out <png> --label Elwynn"""
import argparse
import os
import sys

import numpy as np
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import map_vs_ground as mv   # noqa: E402

rp, gn, gf, pt = mv.rp, mv.gn, mv.gf, mv.pt


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--map", type=int, default=0)
    ap.add_argument("--uimap", type=int, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--label", default="")
    a = ap.parse_args()
    asg = [r for r in gf.wago_table("UiMapAssignment", "1.60.1.71139") if r["UiMapID"] == str(a.uimap) and r["OrderIndex"] == "0"][0]
    n0, w0, n1, w1 = (float(asg["Region_0"]), float(asg["Region_1"]), float(asg["Region_3"]), float(asg["Region_4"]))
    c = pt.open_client(pt.DEFAULT_WOW, None)
    art = mv.map_image(c, a.uimap)                     # 1002 x 668, covers the region
    MW, MH = art.size
    res = max((n1 - n0) / MH, (w1 - w0) / MW) / 2      # two ground spots per map pixel
    tiles = gn.maid_all(c.le(pt.WDT[a.map]))
    names = gn.load_names()
    rules = gn.road_rules()
    wts, (H, W) = rp.tex_weights(c, tiles, (n0, n1, w0, w1), res)
    road = np.zeros((H, W), bool)
    for f, A in wts.items():
        if gn.is_road(names.get(f, ""), rules):
            road |= A >= 0.4
    # to map pixels
    rm = np.asarray(Image.fromarray(road.astype(np.uint8) * 255).resize((MW, MH), Image.BILINEAR)) > 60
    edge = rm & ~(np.roll(rm, 1, 0) & np.roll(rm, -1, 0) & np.roll(rm, 1, 1) & np.roll(rm, -1, 1))
    over = np.asarray(art).copy()
    over[edge] = (255, 0, 0)
    out = Image.new("RGB", (MW * 2 + 8, MH), (0, 0, 0))
    out.paste(art, (0, 0))
    out.paste(Image.fromarray(over), (MW + 8, 0))
    out.save(a.out)
    print(a.out, "road map pixels", int(rm.sum()))


if __name__ == "__main__":
    main()
