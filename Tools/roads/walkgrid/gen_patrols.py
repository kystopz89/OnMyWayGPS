"""Where the world's walkers go: the patrol and escort paths from the cmangos classic-db dump
(GPL v3): creature_movement (per spawned creature), creature_movement_template (per creature kind,
placed at each spawn's path) and waypoint_path. Writes one line per path step on maps 0 and 1:
    map  x1 y1 z1  x2 y2 z2
(steps longer than 60 yd are left out: a jump in the path, not a walk).
    py gen_patrols.py <ClassicDB.sql.gz> <out patrols.txt>"""
import gzip
import math
import re
import sys
from collections import defaultdict

src, out = sys.argv[1], sys.argv[2]
sql = gzip.open(src, "rt", encoding="utf-8", errors="replace").read()


def rows(table):
    res = []
    for m in re.finditer(r"INSERT INTO `%s` (?:\([^)]*\) )?VALUES\s*(.*?);\n" % table, sql, re.S):
        for r in re.finditer(r"\(((?:[^()']|'(?:[^'\\]|\\.|'')*')*)\)", m.group(1)):
            res.append([v.strip() for v in re.findall(r"'(?:[^'\\]|\\.|'')*'|[^,]+", r.group(1))])
    return res


def cols(table):
    m = re.search(r"CREATE TABLE `%s` \((.*?)\) ENGINE" % table, sql, re.S)
    c = re.findall(r"^\s*`(\w+)`", m.group(1), re.M)
    return {n: i for i, n in enumerate(c)}


C = cols("creature")
spawn = {}
by_entry = defaultdict(list)
for r in rows("creature"):
    g, e, mp = r[C["guid"]], r[C["id"]], r[C["map"]]
    if mp in ("0", "1"):
        spawn[g] = mp
        by_entry[e].append(mp)
paths = defaultdict(list)
M = cols("creature_movement")
for r in rows("creature_movement"):
    g = r[M["Id"]]
    if g in spawn:
        paths[("g", g)].append((int(r[M["Point"]]), float(r[M["PositionX"]]), float(r[M["PositionY"]]), float(r[M["PositionZ"]]), spawn[g]))
T = cols("creature_movement_template")
for r in rows("creature_movement_template"):
    e = r[T["Entry"]]
    if e in by_entry:
        paths[("t", e, r[T["PathId"]])].append((int(r[T["Point"]]), float(r[T["PositionX"]]), float(r[T["PositionY"]]), float(r[T["PositionZ"]]), by_entry[e][0]))
n = 0
with open(out, "w") as f:
    for k, pts in paths.items():
        pts.sort()
        for a, b in zip(pts, pts[1:]):
            if math.hypot(a[1] - b[1], a[2] - b[2]) <= 60:
                f.write("%s %.1f %.1f %.1f %.1f %.1f %.1f\n" % (a[4], a[1], a[2], a[3], b[1], b[2], b[3]))
                n += 1
print("%d paths, %d steps" % (len(paths), n))
