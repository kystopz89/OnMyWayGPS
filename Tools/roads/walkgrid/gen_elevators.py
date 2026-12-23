"""Elevators from the cmangos classic-db dump (GPL v3, https://github.com/cmangos/classic-db): the
moving lifts are server objects (gameobject type 11, transport), so the client's files have
their animation (TransportAnimation: offsets from the spawn) but not where they stand.

    py gen_elevators.py <ClassicDB_1_12_1_zXXXX.sql.gz> <client TransportAnimation csv> <out elevators.txt>

Writes one line per elevator: map, name, spawn x y z (bottom of the ride: the spawn is where the
car rests at time 0), and the lowest and highest heights of its ride (spawn z + animation z).
build_world.py turns each into a lift between the floor at the bottom and the floor at the top.
"""
import csv
import gzip
import re
import sys

src, anim_csv, out = sys.argv[1], sys.argv[2], sys.argv[3]
with gzip.open(src, "rt", encoding="utf-8", errors="replace") as f:
    sql = f.read()


def rows(table):
    res = []
    for m in re.finditer(r"INSERT INTO `%s` (?:\([^)]*\) )?VALUES\s*(.*?);\n" % table, sql, re.S):
        for r in re.finditer(r"\(((?:[^()']|'(?:[^'\\]|\\.|'')*')*)\)", m.group(1)):
            res.append([v.strip() for v in re.findall(r"'(?:[^'\\]|\\.|'')*'|[^,]+", r.group(1))])
    return res


def column(table, name):
    m = re.search(r"CREATE TABLE `%s` \((.*?)\) ENGINE" % table, sql, re.S)
    cols = re.findall(r"^\s*`(\w+)`", m.group(1), re.M)
    return cols.index(name)


T_ENTRY, T_TYPE, T_NAME = column("gameobject_template", "entry"), column("gameobject_template", "type"), column("gameobject_template", "name")
G_ID, G_MAP = column("gameobject", "id"), column("gameobject", "map")
G_X, G_Y, G_Z = column("gameobject", "position_x"), column("gameobject", "position_y"), column("gameobject", "position_z")
trans = {}
for t in rows("gameobject_template"):
    if t[T_TYPE] == "11":
        trans[t[T_ENTRY]] = t[T_NAME].strip("'")
anim = {}
for r in csv.DictReader(open(anim_csv, encoding="utf-8")):
    tid = r["TransportID"]
    z = float(r["Pos_2"])
    lo, hi = anim.get(tid, (z, z))
    anim[tid] = (min(lo, z), max(hi, z))
n = 0
with open(out, "w", encoding="utf-8") as f:
    for g in rows("gameobject"):
        e = g[G_ID]
        if e not in trans or g[G_MAP] not in ("0", "1"):
            continue
        x, y, z = float(g[G_X]), float(g[G_Y]), float(g[G_Z])
        lo, hi = anim.get(e, (0.0, 0.0))
        if hi - lo < 3:
            continue                                  # (not a lift that changes height)
        f.write("%s\t%s\t%.2f\t%.2f\t%.2f\t%.2f\t%.2f\n" % (g[G_MAP], trans[e].replace("\t", " "), x, y, z, z + lo, z + hi))
        n += 1
print("%d elevators (of %d transport templates)" % (n, len(trans)))
