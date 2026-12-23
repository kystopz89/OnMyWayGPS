"""OpenMap NavKit named places for Search (batch 26).

Search used to know zones and dungeons (the game's maps) and people, but not the places inside a
zone: Northshire Abbey, Goldshire, the Crossroads, a mine, a farm. The game names them in its
AreaTable, and every 33-yard ground chunk of the world says which of those areas it's in (the
area ID in the ADT's MCNK header: the same thing the game reads to show the subzone over the
minimap). So for every area that has ground on Eastern Kingdoms or Kalimdor this tool writes
where it is: the chunk of that area nearest the middle of all its chunks (so a crescent or a
ring of chunks still gets a spot inside it).

Places named only inside buildings (Northshire Abbey, Undercity's quarters, an inn) aren't on any
ground chunk: they come from WMOAreaTable and the buildings' placements (ADT MODF): the middle of
the building (a row for the whole model) or of its named parts (a row per group, from the group
boxes in the model's MOGI). Such a place is its AreaTable id when the row has one, else the row's
own English name (a string in the list). One name far apart (more than 400 yd) is several places.

Output: out\\Places.lua (copy it to the add-on's Data\\Places.lua):
    ns.placeSpots[c] = { areaID or name, zoneAreaID, x, y, ... }   (world yards, x north, y west)
The add-on names each id in game with C_Map.GetAreaInfo(areaID), in the client's own language,
and adds the zone's name (zoneAreaID, the top parent) to what Search matches.

Zones themselves (areas with no parent) are left out: Search already has them as maps.

    py gen_places.py           # both continents
    py gen_places.py --map 0   # one
    py gen_places.py --areas   # (batch P) only out\\Areas0.lua and out\\Areas1.lua, see write_areas

(batch P) --areas writes the area of every 33-yard ground chunk instead, for naming a spot picked on the
map ("Razor Hill, Durotar"): out\\Areas<c>.lua (copy them to the add-on's Data\\ folder):
    ns.areaGrid[c] = { r0 = first row, pal = { areaID, zoneAreaID, ... }, rows = { "...", ... } }
A row is the chunks from north to south (row = floor((TOPO - x) / CHUNK)); its string is the first
column (2 letters) then runs of 3 letters: the palette entry (2 letters, 0 = no area) and the run's
length less 1 (1 letter), in the 64 letters of B64 (column = floor((TOPO - y) / CHUNK)).

Uses the local client (CASC, like gen_navgrid.py) and AreaTable / WMOAreaTable from wago.tools
(cached in build\\).
"""
import argparse
import os
import struct
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "lodestar"))
sys.path.insert(0, HERE)
import gen_navgrid as gn  # noqa: E402  (client opening, WDT ids, tile maths)
import gen_floors as gf   # noqa: E402  (wago_table, world, world_box, CAND)
import probe_wmo as pw    # noqa: E402  (WMO placements and model space)

casc, pt = gn.casc, gn.pt
TILE, CHUNK, TOPO = gn.TILE, gn.CHUNK, gn.TOPO
OUT = gn.OUT
APART = 400.0
lines_out = []
# Places whose middle is no place to go: a spot set by hand at the way in, (zone, name) -> (x, y). Undercity's four
# outer quarters: their middle is over the canal (picked by hand on the map, 2026-12-22).
WAY_IN = {
    (1497, "Magic Quarter"): (1726, 108), (1497, "Rogues' Quarter"): (1466, 108),
    (1497, "The Apothecarium"): (1466, 372), (1497, "War Quarter"): (1726, 372),
}


def say(s=""):
    print(s)
    lines_out.append(s)


def chunk_key(x, y):
    return int((TOPO - x) // CHUNK), int((TOPO - y) // CHUNK)


def chunk_areas(c, tiles, cid):
    """{areaID: [(x, y), ...]}: the middle of every ground chunk, by the area it's in."""
    out = {}
    t0 = time.time()
    for n, (lin, col) in enumerate(sorted(tiles)):
        adt = c.le(tiles[(lin, col)][0])
        if not adt:
            continue
        for nome, b in casc.pedacos_wow(adt):
            if nome != "MCNK" or len(b) < 0x38:
                continue
            _flags, ix, iy = struct.unpack_from("<III", b, 0)
            area = struct.unpack_from("<I", b, 0x34)[0]
            if not area:
                continue
            x = TOPO - lin * TILE - (iy + 0.5) * CHUNK
            y = TOPO - col * TILE - (ix + 0.5) * CHUNK
            out.setdefault(area, []).append((x, y))
        if (n + 1) % 200 == 0:
            print("  map %d: ground, %d/%d tiles, %.0f s" % (cid, n + 1, len(tiles), time.time() - t0))
    return out


B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"


def write_areas(cid, areas, top, name):
    """(batch P) out\\Areas<cid>.lua: the area of every ground chunk (see the notes at the top)."""
    grid = {}
    for aid, pts in areas.items():
        for x, y in pts:
            grid[chunk_key(x, y)] = aid
    pal, idx = [], {}
    for aid in sorted(set(grid.values())):
        idx[aid] = len(pal) // 2 + 1
        pal += [aid, top(aid)]
    assert len(pal) // 2 < 4096
    byrow = {}
    for k in grid:
        byrow.setdefault(k[0], []).append(k[1])
    rows = sorted(byrow)
    r0, r1 = rows[0], rows[-1]
    out_rows, runs = [], 0
    for r in range(r0, r1 + 1):
        cols = sorted(byrow.get(r, ()))
        if not cols:
            out_rows.append("")
            continue
        c0, c1 = cols[0], cols[-1]
        txt = [B64[c0 // 64], B64[c0 % 64]]
        col = c0
        while col <= c1:
            v = idx.get(grid.get((r, col)), 0)
            n = 1
            while col + n <= c1 and n < 64 and idx.get(grid.get((r, col + n)), 0) == v:
                n += 1
            txt += [B64[v // 64], B64[v % 64], B64[n - 1]]
            col += n
            runs += 1
        out_rows.append("".join(txt))
    lua = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_places.py --areas (local client ADT area IDs:",
           "-- the area of every 33-yard ground chunk, AreaTable from wago.tools for each area's zone). Names",
           "-- come from the game in game (C_Map.GetAreaInfo). Format: gen_places.py's notes, Core.lua ns.PlaceName.",
           "local ADDON, ns = ...", "if not ns then return end",
           "ns.areaGrid = ns.areaGrid or {}",
           "ns.areaGrid[%d] = { r0 = %d, pal = {" % (cid, r0)]
    for i in range(0, len(pal), 24):
        lua.append("\t" + ",".join(str(v) for v in pal[i:i + 24]) + ",")
    lua.append("}, rows = {")
    for i in range(0, len(out_rows), 8):
        lua.append("\t" + ",".join('"%s"' % t for t in out_rows[i:i + 8]) + ",")
    lua.append("} }")
    path = os.path.join(OUT, "Areas%d.lua" % cid)
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lua) + "\n")
    say("  areas: %d chunks, %d areas, %d rows, %d runs, wrote %s (%d KB)" % (
        len(grid), len(pal) // 2, len(out_rows), runs, path, os.path.getsize(path) // 1024))
    for aid in (1637, 362, 367, 1497, 85):
        if aid in idx:
            say("    %d %s in %s" % (aid, name.get(aid, "?"), name.get(top(aid), "?")))


def wmo_info(c, fdid, cache):
    """A WMO's id (WMOAreaTable.WMOID), each group's box in model space, its group files."""
    if fdid in cache:
        return cache[fdid]
    info = None
    try:
        root = c.le(fdid)
    except Exception:
        root = None
    if root:
        rc = {nm: (o, n) for nm, o, n in pw.chunks(root)}
        if "MOHD" in rc:
            o, _ = rc["MOHD"]
            ngroups = struct.unpack_from("<I", root, o + 4)[0]
            wmo_id = struct.unpack_from("<I", root, o + 32)[0]
            boxes = []
            if "MOGI" in rc:
                o2, n2 = rc["MOGI"]
                for i in range(min(ngroups, n2 // 32)):
                    boxes.append(np.array(struct.unpack_from("<6f", root, o2 + i * 32 + 4)).reshape(2, 3))
            gfid = []
            if "GFID" in rc:
                o3, n3 = rc["GFID"]
                gfid = list(struct.unpack_from("<%dI" % (n3 // 4), root, o3))[:ngroups]
            info = {"id": wmo_id, "boxes": boxes, "gfid": gfid, "gids": None}
    cache[fdid] = info
    return info


def group_ids(c, info):
    """Group index -> MOGP group id (read once per model, only when a table row needs it)."""
    if info["gids"] is None:
        gids = []
        for gfd in info["gfid"]:
            gid = None
            try:
                g = c.le(gfd) if gfd else None
            except Exception:
                g = None
            if g:
                top = {nm: (o, n) for nm, o, n in pw.chunks(g)}
                if "MOGP" in top:
                    mo, mn = top["MOGP"]
                    gid = struct.unpack_from("<I", g, mo + 56)[0] if mn >= 60 else None
            gids.append(gid)
        info["gids"] = gids
    return info["gids"]


def box_middle(e, box):
    """The middle (north, west) of a model-space box placed by placement `e`, and its size."""
    P = gf.world(pw.place(pw.box_corners(box), gf.CAND, e["rot"], e["pos"], e["scale"]))
    return (float(P[:, 0].mean()), float(P[:, 1].mean()),
            float((P[:, 0].max() - P[:, 0].min()) * (P[:, 1].max() - P[:, 1].min())))


def wmo_places(c, tiles, cid, rows_by_wmo, named_wmo, buildings):
    """Places named inside buildings: {key: [(x, y, size)]}. Also fills `buildings` with every
    building that has rooms named in WMOAreaTable (`named_wmo`): (x, y, size)."""
    seen, cache, out = set(), {}, {}
    t0 = time.time()
    for n, t in enumerate(sorted(tiles)):
        for e in pw.modf_entries(c, tiles[t]):
            if e["uid"] in seen or not e["fdid"]:
                continue
            seen.add(e["uid"])
            info = wmo_info(c, e["fdid"], cache)
            if not info:
                continue
            n0, n1, w0, w1 = gf.world_box(e)
            if info["id"] in named_wmo:
                buildings.append(((n0 + n1) / 2, (w0 + w1) / 2, (n1 - n0) * (w1 - w0)))
            rows = rows_by_wmo.get(info["id"])
            if not rows:
                continue
            mine = [r for r in rows if r[0] == e["nameset"]] or [r for r in rows if r[0] == 0]
            for _nset, gid, key in mine:
                if gid == -1:
                    pts = [((n0 + n1) / 2, (w0 + w1) / 2, (n1 - n0) * (w1 - w0))]
                else:
                    pts = [box_middle(e, info["boxes"][i]) for i, g in enumerate(group_ids(c, info))
                           if g == gid and i < len(info["boxes"])]
                for p in pts:
                    out.setdefault(key, []).append(p)
        if (n + 1) % 200 == 0:
            print("  map %d: buildings, %d/%d tiles, %.0f s" % (cid, n + 1, len(tiles), time.time() - t0))
    return out


def split_far(pts):
    """Groups of spots, each within APART yards of another in it (one name, several places)."""
    groups = []
    for p in pts:
        for g in groups:
            if any((p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 <= APART * APART for q in g):
                g.append(p)
                break
        else:
            groups.append([p])
    return groups


def nearest_middle(pts):
    """The spot nearest the (size-weighted) middle of them all."""
    W = sum(max(1.0, p[2]) for p in pts)
    mx = sum(p[0] * max(1.0, p[2]) for p in pts) / W
    my = sum(p[1] * max(1.0, p[2]) for p in pts) / W
    return min(pts, key=lambda p: (p[0] - mx) ** 2 + (p[1] - my) ** 2)[:2]


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--wow", default=pt.DEFAULT_WOW)
    ap.add_argument("--product")
    ap.add_argument("--map", type=int, choices=(0, 1))
    ap.add_argument("--areas", action="store_true", help="only the chunk area grids (batch P)")
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    say("OpenMap NavKit gen_places (Python %s)" % sys.version.split()[0])
    c = pt.open_client(a.wow, a.product)
    at = gf.wago_table("AreaTable", c.versao)
    wat = gf.wago_table("WMOAreaTable", c.versao) or []
    if not at:
        raise SystemExit("AreaTable not available (no cached copy in build\\ and no download)")
    parent = {gf._i(r, "ID"): gf._i(r, "ParentAreaID") for r in at}
    cont = {gf._i(r, "ID"): gf._i(r, "ContinentID", -1) for r in at}
    named_wmo = {gf._i(r, "WMOID") for r in wat if (r.get("AreaName_lang") or "").strip()}
    in_building = {gf._i(r, "AreaTableID") for r in wat}       # (areas a building row has named)
    name = {gf._i(r, "ID"): (r.get("AreaName_lang") or r.get("ZoneName") or "") for r in at}
    name = {k: v for k, v in name.items() if "UNUSED" not in v and not v.startswith("*")}

    def top(aid):
        n = 0
        while parent.get(aid) and n < 10:
            aid, n = parent[aid], n + 1
        return aid

    lua = ["-- AUTO-GENERATED by OpenMap NavKit Tools\\roads\\gen_places.py from client %s (local CASC:" % c.versao,
           "-- ADT area IDs and building placements) and AreaTable / WMOAreaTable (wago.tools). Named places",
           "-- for Search: per continent { areaID or name, zoneAreaID, x, y, ... } (world yards). An id is",
           "-- named by the game in game (its own language); a name is a place named only in a building.",
           "local ADDON, ns = ...", "if not ns then return end",
           "ns.placeSpots = ns.placeSpots or {}",
           "ns.placeWayIn = { %s }\t-- (spots set by hand, gen_places.py WAY_IN)" % ", ".join(
               '["%s"] = true' % n for _z, n in sorted(WAY_IN))]
    for cid in ((a.map,) if a.map is not None else (0, 1)):
        say()
        say("Map %d: reading every tile's area IDs and buildings..." % cid)
        tiles = gn.maid_all(c.le(gn.WDT[cid]))
        areas = chunk_areas(c, tiles, cid)
        if a.areas:
            write_areas(cid, areas, top, name)
            continue
        chunk_area = {}
        for aid, pts in areas.items():
            for x, y in pts:
                chunk_area[chunk_key(x, y)] = aid
        rows = []
        for aid, pts in areas.items():
            if not parent.get(aid) or not name.get(aid):
                continue                     # (a zone: Search has it as a map)
            mx = sum(p[0] for p in pts) / len(pts)
            my = sum(p[1] for p in pts) / len(pts)
            x, y = min(pts, key=lambda p: (p[0] - mx) ** 2 + (p[1] - my) ** 2)
            rows.append((aid, top(aid), x, y, len(pts)))
        have = {r[0] for r in rows}
        say("  %d areas with ground, %d named places kept" % (len(areas), len(rows)))
        rows_by_wmo = {}
        zone_of = {}                         # (a building-only name: the zone its rows give, e.g. Undercity)
        for r in wat:
            nm_ = (r.get("AreaName_lang") or "").strip()
            aid = gf._i(r, "AreaTableID")
            if nm_ and nm_ != nm_.lower() and (not parent.get(aid) or nm_ != name.get(aid)):
                key = nm_                    # (a name of its own, what the game shows there; Undercity's
                                             # quarters are rows of the zone with their own names)
            elif aid and parent.get(aid) and name.get(aid):
                key = aid                    # (an area the game names: its id)
            else:
                continue
            if key in have:
                continue                     # (already a place on the ground)
            if isinstance(key, str) and aid and key not in zone_of:
                zone_of[key] = top(aid)
            rows_by_wmo.setdefault(gf._i(r, "WMOID"), []).append(
                (gf._i(r, "NameSetID"), gf._i(r, "WMOGroupID", -1), key))
        buildings = []
        wp = wmo_places(c, tiles, cid, rows_by_wmo, named_wmo, buildings)
        nw, dropped = 0, 0
        by_name = {}
        for aid, nm_ in name.items():
            if nm_ and parent.get(aid) and cont.get(aid) == cid:
                by_name.setdefault(nm_.lower(), set()).add(top(aid))
        for key, pts in wp.items():
            for g in split_far(pts):
                x, y = nearest_middle(g)
                z = top(key) if isinstance(key, int) else (zone_of.get(key) or top(chunk_area.get(chunk_key(x, y), 0)))
                # (a building model used again somewhere else keeps its first home's name: the old
                # Northshire Abbey model stands in the Eastern Plaguelands. A name the game gives an
                # area of another zone is that other place, not this one.)
                if isinstance(key, str) and by_name.get(key.lower()) and z not in by_name[key.lower()]:
                    dropped += 1
                    continue
                rows.append((key, z, x, y, -len(g)))
                nw += 1
        say("  %d more named inside buildings (%d left out: a model named after a place in another zone)" % (nw, dropped))
        # Areas the game names but that no ground chunk or building row uses on this client (the remade
        # Northshire Abbey has rooms of its own names, and the ground round it is Northshire Valley):
        # where one placed area of the same zone starts with the same word ("Northshire ..."), the
        # largest building with named rooms on that area's ground (the one with the most chunks). Else
        # left out: there's nothing to tell where it is. Only areas some building's rows name (the old
        # abbey model's), so a river or a field isn't put in a building.
        placed = {r[0] for r in rows}
        byzone = {}
        for r in rows:
            if isinstance(r[0], int) and r[4] > 0:
                byzone.setdefault(r[1], []).append(r)
        nguess = 0
        for aid, nm_ in sorted(name.items()):
            if aid in placed or not nm_ or not parent.get(aid) or cont.get(aid) != cid:
                continue
            if aid not in in_building:
                continue                     # (only places the game once named a building after)
            w0 = nm_.split()[0].lower()
            if len(w0) < 4:
                continue
            z = top(aid)
            cands = [r for r in byzone.get(z, []) if name.get(r[0], "").lower().startswith(w0 + " ")]
            if not cands:
                continue
            host = max(cands, key=lambda r: r[4])
            mine = set(map(tuple, [chunk_key(x, y) for x, y in areas[host[0]]]))
            inside = [b for b in buildings if chunk_key(b[0], b[1]) in mine]
            if not inside:
                continue
            b = max(inside, key=lambda b: b[2])
            rows.append((aid, z, b[0], b[1], 0))
            nguess += 1
            say("    placed by its neighbour's name: %s at %.0f, %.0f (largest named building in %s)" % (nm_, b[0], b[1], name.get(host[0])))
        say("  %d more placed by a neighbour's name" % nguess)
        rows.sort(key=lambda r: (str(r[0]), r[2]))
        for aid, z, x, y, n in rows:
            nm_ = aid if isinstance(aid, str) else name.get(aid, "")
            low = nm_.lower()
            if "northshire" in low or "quarter" in low or "goldshire" in low or n >= 2000:
                say("    %-6s %-32s in %-24s %8.0f %8.0f  (%s)" % (
                    aid if isinstance(aid, int) else "-", nm_[:32], name.get(z, "?")[:24], x, y,
                    ("%d chunks" % n) if n > 0 else ("%d building parts" % -n) if n < 0 else "by a neighbour's name"))
        vals = []
        for aid, z, x, y, n in rows:
            x, y = WAY_IN.get((z, aid), (x, y))
            k = str(aid) if isinstance(aid, int) else '"%s"' % aid.replace("\\", "").replace('"', "'")
            vals += [k, str(z), "%d" % round(x), "%d" % round(y)]
        lua.append("ns.placeSpots[%d] = {" % cid)
        for i in range(0, len(vals), 24):
            lua.append("\t" + ",".join(vals[i:i + 24]) + ",")
        lua.append("}")
    if a.areas:
        return
    path = os.path.join(OUT, "Places.lua")
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write("\n".join(lua) + "\n")
    say()
    say("wrote %s (%d KB)" % (path, os.path.getsize(path) // 1024))
    with open(os.path.join(OUT, "gen_places_output.txt"), "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines_out) + "\n")


if __name__ == "__main__":
    main()
