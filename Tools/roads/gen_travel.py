"""OpenMap NavKit: travel data (flight paths, boats, zeppelins, the Deeprun Tram, class teleports)
from the game client's own tables (wago.tools CSVs of the pinned build, cached in build\\).

Adapted from Lodestar's tools/gen_travel.py (github.com/danielcosta42/lodestar), MIT licence,
Copyright (c) Daniel Costa - see THIRD-PARTY\\LICENSE-Lodestar.txt. Changes: English, no QuestieDB
(services and zone names dropped), our own output format and file (out\\Travel.lua).

    py gen_travel.py                 # writes out\\Travel.lua and out\\gen_travel_output.txt
    py gen_travel.py --build 1.60.1.71037

World coordinates as the client has them: x = north, y = west (yards), c = continent
(0 Eastern Kingdoms, 1 Kalimdor).
"""
import argparse
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gen_floors as gf  # noqa: E402  (wago_table, the cached client tables)

OUT = os.path.join(HERE, "out")
log = []


def say(s):
    print(s)
    log.append(s)


gf.say = say                                  # (wago_table reports through this)

FLIGHT_SPEED = 32.0                           # yards/s; times = length / speed (learned in game later)
SHIP_SPEED = 30.0
SHIP_ACCEL = 1.0                              # ships speed up leaving a dock and slow down arriving
TOL = 5.0                                     # yards: drawn flights may drift this much from the real one
SHIP_TOL = 1.5                                # the same for boats and zeppelins
SKIP = ("zzOLD", "Programmer", "Quest Path")
CONTINENTS = {0, 1}
TRAM = (("2173", "Deeprun Tram (Stormwind)"), ("2175", "Deeprun Tram (Ironforge)"))
TRAM_S = 120
# class teleports: the server decides where you land, so the arrival is the city's flight master
TELEPORTS = [
    (3561, "Stormwind"), (3562, "Ironforge"), (3565, "Rut'theran"),
    (3567, "Orgrimmar"), (3563, "Undercity"), (3566, "Thunder Bluff"),
    (18960, "Moonglade"),
]


def num(r, k, d=0.0):
    v = r.get(k)
    if v is None:
        lk = k.lower()
        v = next((x for kk, x in r.items() if kk.lower() == lk), None)
    try:
        return float(v if v not in (None, "") else d)
    except ValueError:
        return d


def inum(r, k, d=0):
    return int(num(r, k, d))


def leg_time(dist):
    """Seconds for a dock-to-dock leg: speed up to SHIP_SPEED, cruise, slow down."""
    ramp = SHIP_SPEED ** 2 / SHIP_ACCEL
    if dist >= ramp:
        return dist / SHIP_SPEED + SHIP_SPEED / SHIP_ACCEL
    return 2 * math.sqrt(dist / SHIP_ACCEL)


def ship_legs(rows):
    """The legs (seconds from each docking to the next) and docked times of a ship's loop, the way the
    server runs it (batch S): the path's first and last nodes aren't part of it, a node the ship is
    teleported from (flag 1, or the next node on another continent) and the one after it are skipped,
    and the way between nodes is a Catmull-Rom curve. Checked: Orgrimmar - Undercity 356.3 s against
    356.4 s timed on the author's rides (the old sums gave 370, 3 minutes off after 13 loops)."""
    segs, skip = [[]], False
    for i in range(1, len(rows) - 1):
        if skip:
            skip = False
        elif inum(rows[i], "Flags") & 1 or rows[i]["ContinentID"] != rows[i + 1]["ContinentID"]:
            segs.append([])
            skip = True
        else:
            segs[-1].append(rows[i])

    def pos(r):
        return tuple(num(r, "Loc_%d" % k) for k in range(3))

    def curve(p0, p1, p2, p3, n=20):
        s, last = 0.0, p1
        for i in range(1, n + 1):
            t = i / n
            q = tuple(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3)
                      for a, b, c, d in zip(p0, p1, p2, p3))
            s += math.dist(last, q)
            last = q
        return s
    seq = []                                       # (yards from the node before, seconds docked)
    for g in segs:
        P = [pos(r) for r in g]
        for i, r in enumerate(g):
            d = 0.0
            if i:
                a, b = P[i - 1], P[i]
                p0 = P[i - 2] if i > 1 else tuple(2 * u - v for u, v in zip(a, b))
                p3 = P[i + 1] if i + 1 < len(P) else tuple(2 * v - u for u, v in zip(a, b))
                d = curve(p0, a, b, p3)
            seq.append((d, inum(r, "Delay") if inum(r, "Flags") == 2 else 0))
    st = [i for i, (_, w) in enumerate(seq) if w > 0]
    n, legs, dock = len(seq), [], []
    for a, b in zip(st, st[1:] + [st[0] + n]):
        legs.append(leg_time(sum(seq[q % n][0] for q in range(a + 1, b + 1))))
        dock.append(seq[a][1])
    # (a docking split over the path's two ends, Feathermoon: one docking)
    if len(st) > 2 and legs[-1] < 1:
        dock[0] += dock.pop()
        legs.pop()
    return [round(v, 1) for v in legs], dock


def faction(r):
    flags = inum(r, "Flags")
    f = ("A" if flags & 1 else "") + ("H" if flags & 2 else "")
    if not f:
        f = ("A" if inum(r, "MountCreatureID_1") else "") + ("H" if inum(r, "MountCreatureID_0") else "")
    return f or None


def length(pts):
    return sum(math.hypot(b[0] - a[0], b[1] - a[1]) for a, b in zip(pts, pts[1:]))


def flight_curve(pts, step=12):
    """The way a flight really flies: a smooth (Catmull-Rom) curve through the game's path points,
    `step` points for each stretch. The points alone, joined by straight lines, cut every bend."""
    P = [tuple(2 * u - v for u, v in zip(pts[0], pts[1]))] + pts + [tuple(2 * u - v for u, v in zip(pts[-1], pts[-2]))]
    out = []
    for p0, p1, p2, p3 in zip(P, P[1:], P[2:], P[3:]):
        for i in range(step):
            t = i / step
            out.append(tuple(0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t ** 3)
                             for a, b, c, d in zip(p0, p1, p2, p3)))
    return out + [pts[-1]]


def simplify(pts, tol=TOL):
    """Douglas-Peucker over [(x, y, ...)], ends kept."""
    if len(pts) < 3:
        return list(pts)
    (ax, ay), (bx, by) = pts[0][:2], pts[-1][:2]
    dx, dy = bx - ax, by - ay
    base = math.hypot(dx, dy) or 1e-9
    worst, idx = 0.0, 0
    for i in range(1, len(pts) - 1):
        px, py = pts[i][:2]
        d = abs(dy * px - dx * py + bx * ay - by * ax) / base
        if d > worst:
            worst, idx = d, i
    if worst <= tol:
        return [pts[0], pts[-1]]
    return simplify(pts[:idx + 1], tol)[:-1] + simplify(pts[idx:], tol)


def ship_line(pts, jumps, stops, step=12):
    """The way a ship really goes round its loop, [(x, y, c)]: a Catmull-Rom curve through the path's points, as
    flights have (flight_curve), thinned to SHIP_TOL. From a point in `jumps` the ship is moved to the next one
    (another continent, a teleport): nothing is sailed there and the points on both sides are kept, as are the
    `stops` (their places in pts)."""
    n = len(pts)
    # (a path that ends with the points it began with, Feathermoon's: once round)
    over = next((k for k in range(n // 2, 2, -1) if pts[-k:] == pts[:k]), 0)
    n -= over
    out, run = [], []
    for i in range(n):
        a, b = pts[i], pts[(i + 1) % n]
        run.append(a)
        if i in stops and len(run) > 1:                # (a stop: kept, a new run from it)
            out += simplify(run, SHIP_TOL)[:-1]
            run = [a]
        if i in jumps:
            out += simplify(run, SHIP_TOL)
            run = []
            continue
        before, after = pts[i - 1], pts[(i + 2) % n]
        if (i - 1) % n in jumps:
            before = tuple(2 * u - v for u, v in zip(a, b))
        if (i + 1) % n in jumps:
            after = tuple(2 * v - u for u, v in zip(a, b))
        for k in range(1, step):
            t = k / step
            run.append(tuple(0.5 * (2 * q + (r - p) * t + (2 * p - 5 * q + 4 * r - s) * t * t + (3 * q - p - 3 * r + s) * t ** 3)
                             for p, q, r, s in zip(before[:2], a[:2], b[:2], after[:2])) + (a[2],))
    if run:                                            # (round to the first point again)
        out += simplify(run + [pts[0]], SHIP_TOL)[:-1]
    return out


def dock(nodes, c, x, y, zep, z=None):
    """A boat/zeppelin stop: named after the nearest flight master (within 1500 yd); usable by the
    factions of the flight masters within 700 yd (both at Booty Bay, Ratchet). None near: neutral;
    a zeppelin with none near is Horde (the towers are theirs)."""
    def d(v):
        return math.hypot(v["x"] - x, v["y"] - y)
    same = [v for v in nodes.values() if v["c"] == c]
    f = "".join(sorted(set("".join(v["f"] for v in same if d(v) < 700)))) or ("H" if zep else "AH")
    near = min(same, key=d, default=None)
    n = near["n"].split(",")[0] if near and d(near) < 1500 else None
    return {"c": c, "x": round(x, 1), "y": round(y, 1), "f": f, "n": n, "z": None if z is None else round(z, 1)}


def build(version):
    N = gf.wago_table("TaxiNodes", version)
    P = gf.wago_table("TaxiPath", version)
    PN = gf.wago_table("TaxiPathNode", version)
    AT = gf.wago_table("AreaTrigger", version) or []
    if not (N and P and PN):
        raise SystemExit("taxi tables not available (wago.tools)")
    per = {}
    for r in PN:
        per.setdefault(inum(r, "PathID"), []).append(r)
    for v in per.values():
        v.sort(key=lambda r: inum(r, "NodeIndex"))

    used = {inum(p, "FromTaxiNode") for p in P} | {inum(p, "ToTaxiNode") for p in P}
    nodes = {}
    for r in N:
        nid, f, name = inum(r, "ID"), faction(r), r.get("Name_lang") or ""
        if nid not in used or name.startswith(SKIP) or not f or inum(r, "ContinentID", -1) not in CONTINENTS:
            continue
        nodes[nid] = {"n": name, "c": inum(r, "ContinentID"), "x": round(num(r, "Pos_0"), 1),
                      "y": round(num(r, "Pos_1"), 1), "f": f, "z": round(num(r, "Pos_2"), 1)}

    flights = {}
    for p in P:
        a, b = inum(p, "FromTaxiNode"), inum(p, "ToTaxiNode")
        pts = [(num(r, "Loc_0"), num(r, "Loc_1")) for r in per.get(inum(p, "ID"), [])]
        if a in nodes and b in nodes and len(pts) >= 2:
            flights.setdefault(a, {})[b] = {
                "s": round(length(pts) / FLIGHT_SPEED),
                "p": [(round(x, 1), round(y, 1)) for x, y in simplify(flight_curve(pts))],
            }

    ships = []
    for pid, rows in sorted(per.items()):
        if any(inum(r, "ContinentID", -1) not in CONTINENTS for r in rows):
            continue                                   # (paths that leave the open world)
        stops, seen = [], []
        for i, r in enumerate(rows):
            if inum(r, "Delay") <= 0:
                continue
            x, y, c = num(r, "Loc_0"), num(r, "Loc_1"), inum(r, "ContinentID")
            if any(c == sc and math.hypot(x - sx, y - sy) < 60 for sc, sx, sy in seen):
                continue                               # (a dock passed twice)
            seen.append((c, x, y))
            stops.append((i, r))
        if len(stops) < 2:
            continue
        zep = any(num(r, "Loc_2") > 30 for _, r in stops)
        pts = [(num(r, "Loc_0"), num(r, "Loc_1"), inum(r, "ContinentID")) for r in rows]
        jump = [inum(r, "Flags") & 1 for r in rows]    # from this node the transport is teleported

        n = len(pts)
        jumps = {i for i in range(n) if pts[i][2] != pts[(i + 1) % n][2] or jump[i]
                 or math.hypot(pts[(i + 1) % n][0] - pts[i][0], pts[(i + 1) % n][1] - pts[i][1]) >= 1000}
        legs, docked = ship_legs(rows)
        if len(legs) != len(stops):
            raise SystemExit("ship path %s: %d stops, %d legs" % (pid, len(stops), len(legs)))
        cycle = sum(legs) + sum(docked)
        ships.append({
            "id": pid, "k": "zeppelin" if zep else "boat", "w": round(cycle / 2),
            "stops": [dock(nodes, inum(r, "ContinentID"), num(r, "Loc_0"), num(r, "Loc_1"), zep, num(r, "Loc_2")) for _, r in stops],
            "s": legs, "d": docked,
            "p": [(round(x, 1), round(y, 1), c) for x, y, c in ship_line(pts, jumps, {i for i, _ in stops})],
        })

    tram = None
    g = {str(inum(r, "ID")): r for r in AT}
    if all(k in g for k, _ in TRAM):
        def end(k, n):
            r = g[k]
            return {"c": inum(r, "ContinentID"), "x": round(num(r, "Pos_0"), 1), "y": round(num(r, "Pos_1"), 1), "n": n,
                    "z": round(num(r, "Pos_2"), 1)}
        tram = {"a": end(*TRAM[0]), "b": end(*TRAM[1]), "s": TRAM_S}

    teleports = []
    for spell, prefix in TELEPORTS:
        n = next((i for i, v in sorted(nodes.items()) if v["n"].startswith(prefix)), None)
        if n:
            teleports.append({"spell": spell, "node": n})
    return {"nodes": nodes, "flights": flights, "ships": ships, "tram": tram, "teleports": teleports}


def ls(s):
    return '"%s"' % s.replace("\\", "\\\\").replace('"', '\\"')


def write_lua(path, d, version):
    L = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_travel.py from client tables %s (wago.tools)." % version,
         "-- Adapted from Lodestar's gen_travel.py (MIT, see LICENSE-Lodestar.txt).",
         "-- World coordinates: x = north, y = west (yards), c = continent. Times in seconds.",
         "-- nodes: flight masters (n = name as the flight map shows it, f = A/H/AH). flights[a][b] = direct",
         "-- flight: s = time, p = line (x, y pairs). ships: k = boat/zeppelin, stops in order, s[i] = time from",
         "-- stop i to the next, d[i] = time docked, w = average wait, p = line (x, y, c triples).",
         "-- z = height (yards) of a flight master, dock or tram door: picks the floor it stands on in cities.",
         "local ADDON, ns = ...", "if not ns then return end",
         "ns.travel = {", "\tnodes = {"]
    for i, v in sorted(d["nodes"].items()):
        L.append("\t\t[%d] = { n = %s, c = %d, x = %s, y = %s, z = %s, f = %s }," % (i, ls(v["n"]), v["c"], v["x"], v["y"], v["z"], ls(v["f"])))
    L += ["\t},", "\tflights = {"]
    for a, to in sorted(d["flights"].items()):
        L.append("\t\t[%d] = {" % a)
        for b, f in sorted(to.items()):
            L.append("\t\t\t[%d] = { s = %d, p = { %s } }," % (b, f["s"], ", ".join("%s, %s" % xy for xy in f["p"])))
        L.append("\t\t},")
    L += ["\t},", "\tships = {"]
    for s in d["ships"]:
        L.append("\t\t{ id = %d, k = %s, w = %d, s = { %s }, d = { %s }, stops = { %s }, p = { %s } }," % (
            s["id"], ls(s["k"]), s["w"], ", ".join(map(str, s["s"])), ", ".join(map(str, s["d"])),
            ", ".join("{ c = %d, x = %s, y = %s, z = %s, f = %s%s }" % (
                p["c"], p["x"], p["y"], p["z"], ls(p["f"]), (", n = %s" % ls(p["n"])) if p["n"] else "") for p in s["stops"]),
            ", ".join("%s, %s, %d" % p for p in s["p"])))
    L.append("\t},")
    t = d["tram"]
    if t:
        L.append("\ttram = { s = %d, a = { c = %d, x = %s, y = %s, z = %s, n = %s }, b = { c = %d, x = %s, y = %s, z = %s, n = %s } }," % (
            t["s"], t["a"]["c"], t["a"]["x"], t["a"]["y"], t["a"]["z"], ls(t["a"]["n"]), t["b"]["c"], t["b"]["x"], t["b"]["y"], t["b"]["z"], ls(t["b"]["n"])))
    L.append("\tteleports = { %s }," % ", ".join("{ spell = %d, node = %d }" % (x["spell"], x["node"]) for x in d["teleports"]))
    L.append("}")
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(L) + "\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--build", default="1.60.1.71037")
    ap.add_argument("--curves", help="also write the full curves of some flights (from-to,from-to by node id) to "
                    "out\\FlightCurves.lua, for sim-tests\\flightlines.lua")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    say("OpenMap NavKit gen_travel (Python %s), build %s" % (sys.version.split()[0], a.build))
    d = build(a.build)
    nodes = d["nodes"]
    for fac in "AH":
        say("  flight masters usable by %s: %d" % (fac, sum(1 for v in nodes.values() if fac in v["f"])))
    say("  direct flights: %d" % sum(len(v) for v in d["flights"].values()))
    for s in d["ships"]:
        say("  %s %d: %s (legs %s s, wait about %d s)" % (s["k"], s["id"], " -> ".join(
            "%s [%s, c%d]" % (p["n"] or "?", p["f"], p["c"]) for p in s["stops"]), s["s"], s["w"]))
    say("  tram: %s" % ("yes" if d["tram"] else "NOT FOUND"))
    say("  teleports: %s" % ", ".join("%d -> %s" % (t["spell"], nodes[t["node"]]["n"]) for t in d["teleports"]))
    path = os.path.join(OUT, "Travel.lua")
    write_lua(path, d, a.build)
    say("  wrote out\\Travel.lua (%d KB)" % (os.path.getsize(path) // 1024))
    if a.curves:
        per, L = {}, ["return {"]
        for r in gf.wago_table("TaxiPathNode", a.build):
            per.setdefault(inum(r, "PathID"), []).append(r)
        for p in gf.wago_table("TaxiPath", a.build):
            u, v = inum(p, "FromTaxiNode"), inum(p, "ToTaxiNode")
            if "%d-%d" % (u, v) in a.curves.split(","):
                rows = sorted(per[inum(p, "ID")], key=lambda r: inum(r, "NodeIndex"))
                L.append("{ a = %d, b = %d, p = { %s } }," % (u, v, ", ".join(
                    "%.1f, %.1f" % xy for xy in flight_curve([(num(r, "Loc_0"), num(r, "Loc_1")) for r in rows]))))
        with open(os.path.join(OUT, "FlightCurves.lua"), "w", encoding="utf-8", newline="\n") as fh:
            fh.write("\n".join(L + ["}"]) + "\n")
    with open(os.path.join(OUT, "gen_travel_output.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(log) + "\n")


if __name__ == "__main__":
    main()
