"""Makes tileset-listfile.csv and wmo-listfile.csv, which the road and floor scripts read.

They are lists of file numbers and names cut down from the community listfile
(https://github.com/wowdev/wow-listfile, "community-listfile.csv" on its releases page, about 150 MB).
That list states no license, so the two cut-down files are not in this repository. Download it, then:

  py make_listfiles.py <community-listfile.csv> [folder to write to, default this one]

Names in the list can change over time, so a newer list may give slightly different names.
"""
import os, re, sys

GROUP = re.compile(r"_\d{3}(_lod\d)?\.wmo$")    # parts of a building model; only the whole models are needed


def main(src, out):
    tiles, wmos = [], []
    with open(src, encoding="utf-8", errors="replace") as f:
        for line in f:
            num, _, name = line.strip().partition(";")
            low = name.lower()
            if not num.isdigit():
                continue
            if low.startswith("tileset/"):
                tiles.append((int(num), low))
            elif low.startswith("world/wmo/") and low.endswith(".wmo") and not GROUP.search(low):
                wmos.append((int(num), low))
    for name, rows in (("tileset-listfile.csv", tiles), ("wmo-listfile.csv", wmos)):
        with open(os.path.join(out, name), "w", encoding="utf-8", newline="\n") as f:
            f.writelines("%d;%s\n" % r for r in sorted(rows))
        print("%s: %d names" % (name, len(rows)))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else os.path.dirname(os.path.abspath(__file__)))
