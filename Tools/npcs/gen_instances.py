"""
OnMyWay GPS: builds Data/Instances.lua, the dungeon and raid entrances for Search (batch 57).

Usage:
    py gen_instances.py <ClassicDB_1_12_1_zXXXX.sql.gz> <Map.csv> <AreaTable.csv> <Places.lua> <out Instances.lua>

Sources:
  1. The cmangos classic-db world database (GPL v3, https://github.com/cmangos/classic-db):
     areatrigger_teleport. Every "Exiting" trigger sends you to the spot right outside an
     instance's door on Eastern Kingdoms or Kalimdor; that spot (with its height) is the entrance.
     instance_template's ghost entrance is used where there is no exit trigger (Stratholme's gate).
  2. The game client's own Map table (wago.tools, build 1.60.1.x): the instance names and kinds
     (dungeon or raid), and its Corpse spot (where your ghost goes) as a cross-check.
  3. For instances new to WoW: Forever, the client has no entrance spot at all (its Map rows say
     -1). Where the client's AreaTable has an outdoor area with exactly the instance's name (Demon
     Fall Canyon in Ashenvale), that area's spot from Data/Places.lua is written as an approximate
     entrance. The add-on learns the real door the first time you go in.

Also written: ns.instanceAreas = { [areaID] = instance map id }, the instances' own top areas from
the client's AreaTable, so the add-on can match an entrance list keyed by area to an instance.

Output rows, per instance:
    { map = <instance map id>, name = "<English name>", raid = true|nil, approx = true|nil,
      spots = { c, north, west, z, "wing", ... } }       (world yards; z 0 when not known)
"""
import csv
import gzip
import math
import re
import sys

dump, map_csv, area_csv, places_lua, out = sys.argv[1:6]

op = gzip.open if dump.endswith('.gz') else open
with op(dump, 'rt', encoding='utf-8', errors='replace') as f:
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


A_ID = column('areatrigger_teleport', 'id')
A_MAP = column('areatrigger_teleport', 'target_map')
A_X = column('areatrigger_teleport', 'target_position_x')
A_Y = column('areatrigger_teleport', 'target_position_y')
A_Z = column('areatrigger_teleport', 'target_position_z')
trig = {}
for r in rows('areatrigger_teleport'):
    trig[int(r[A_ID])] = (int(r[A_MAP]), float(r[A_X]), float(r[A_Y]), float(r[A_Z]))

I_MAP, I_GM = column('instance_template', 'map'), column('instance_template', 'ghostEntranceMap')
I_GX, I_GY = column('instance_template', 'ghostEntranceX'), column('instance_template', 'ghostEntranceY')
ghost = {}
for r in rows('instance_template'):
    ghost[int(r[I_MAP])] = (int(r[I_GM]), float(r[I_GX]), float(r[I_GY]))

# Which exit trigger is which instance's door (and wing). The trigger names in the database say so
# ("Deadmines - Exiting", "Scarlet Monestary Library - Exiting"); written out by hand here so a
# wrong name in the database can't move a door. None = use the ghost entrance instead.
DOORS = {
    33: [(194, None)],                                            # Shadowfang Keep
    34: [(503, None)],                                            # Stormwind Stockade
    36: [(119, None)],                                            # Deadmines
    43: [(226, None)],                                            # Wailing Caverns
    47: [(242, None)],                                            # Razorfen Kraul
    48: [(259, None)],                                            # Blackfathom Deeps
    70: [(288, None), (882, "Back Entrance")],                    # Uldaman
    90: [(322, None), (525, "Train Depot")],                      # Gnomeregan
    109: [(448, None)],                                           # Sunken Temple
    129: [(444, None)],                                           # Razorfen Downs
    189: [(602, "Graveyard"), (608, "Library"), (606, "Armory"), (604, "Cathedral")],
    209: [(922, None)],                                           # Zul'Farrak
    229: [(1470, None)],                                          # Blackrock Spire
    230: [(1472, None)],                                          # Blackrock Depths
    249: [(1064, None)],                                          # Onyxia's Lair
    289: [(2568, None)],                                          # Scholomance
    309: [(3930, None)],                                          # Zul'Gurub
    329: [("ghost", "Main Gate"), (2221, "Service Entrance")],    # Stratholme
    349: [(3126, "Purple"), (3131, "Orange")],                    # Maraudon
    389: [(2226, None)],                                          # Ragefire Chasm
    409: [(2890, None)],                                          # Molten Core
    429: [(3193, "North"), (3190, "West"), (3191, "West"), (3194, "East"), (3196, "East, Back Door")],
    469: [(3728, None)],                                          # Blackwing Lair
    509: [(4006, None)],                                          # Ruins of Ahn'Qiraj
    531: [(4012, None)],                                          # Ahn'Qiraj Temple
}


def read_csv(path):
    with open(path, encoding='utf-8') as fh:
        return list(csv.DictReader(fh))


maps = {int(r['ID']): r for r in read_csv(map_csv)}
areas = read_csv(area_csv)

# Data/Places.lua: area id -> first spot (continent, north, west)
place_spot = {}
with open(places_lua, encoding='utf-8') as fh:
    text = fh.read()
for m in re.finditer(r"ns\.placeSpots\[(\d+)\]\s*=\s*\{(.*?)\n\}", text, re.S):
    c = int(m.group(1))
    vals = re.findall(r'"(?:[^"\\]|\\.)*"|-?\d+(?:\.\d+)?', m.group(2))
    for i in range(0, len(vals) - 3, 4):
        k = vals[i]
        if k.startswith('"'):
            continue
        place_spot.setdefault(int(k), (c, float(vals[i + 2]), float(vals[i + 3])))

out_rows = []
report = []
for mid in sorted(DOORS):
    mr = maps.get(mid)
    name = mr['MapName_lang'] if mr else str(mid)
    raid = mr is not None and mr['InstanceType'] == '2'
    spots = []
    for tid, wing in DOORS[mid]:
        if tid == "ghost":
            gm, gx, gy = ghost[mid]
            spots.append((gm, gx, gy, 0.0, wing))
            continue
        tm, tx, ty, tz = trig[tid]
        assert tm in (0, 1), (mid, tid, tm)
        spots.append((tm, tx, ty, tz, wing))
    # (cross-check against the client's ghost spot: the first door should be near it)
    if mr and mr['CorpseMapID'] in ('0', '1'):
        cm, cx, cy = int(mr['CorpseMapID']), float(mr['Corpse_0']), float(mr['Corpse_1'])
        d = min(math.hypot(s[1] - cx, s[2] - cy) for s in spots if s[0] == cm) if any(s[0] == cm for s in spots) else -1
        report.append("%-22s %d door(s), nearest to the client's ghost spot: %.0f yd" % (name, len(spots), d))
    out_rows.append((mid, name, raid, False, spots))

# Instances new to Forever: no entrance spot in the client; an outdoor area of the same name.
# (533: Naxxramas, no door outside in the data. 2999: Forever's "Ruins of Lordaeron" instance; the
# outdoor area of that name is Undercity's surface, too big and busy to stand for a door.)
known = set(DOORS) | {533, 2999}
outdoor = {}
for a in areas:
    if a['ContinentID'] in ('0', '1') and a['ParentAreaID'] not in ('0', ''):
        outdoor.setdefault(a['AreaName_lang'].strip().lower(), []).append(int(a['ID']))
for mid in sorted(maps):
    mr = maps[mid]
    if mid in known or mr['InstanceType'] not in ('1', '2'):
        continue
    if mr['CorpseMapID'] not in ('-1', ''):
        continue
    name = mr['MapName_lang'].strip()
    ids = [i for i in outdoor.get(name.lower(), []) if i in place_spot]
    if not ids:
        report.append("%-22s (new, map %d): no outdoor area of that name; learned in game" % (name, mid))
        continue
    c, n, w = place_spot[ids[0]]
    out_rows.append((mid, name, mr['InstanceType'] == '2', True, [(c, n, w, 0.0, None)]))
    report.append("%-22s (new, map %d): approximate, area %d" % (name, mid, ids[0]))


def lua_str(s):
    return '"' + s.replace('\\', '\\\\').replace('"', '\\"') + '"'


lines = [
    "-- AUTO-GENERATED by OnMyWay GPS Tools\\npcs\\gen_instances.py. Dungeon and raid entrances for Search:",
    "-- the spot right outside each door, from the cmangos classic-db world database (areatrigger_teleport,",
    "-- instance_template; GPL v3, https://github.com/cmangos/classic-db, see LICENSE-classic-db.md), and",
    "-- names and kinds from the game client's Map table. Rows with approx = true are instances new to",
    "-- WoW: Forever that the client has no entrance for: the middle of the outdoor area of the same",
    "-- name (client AreaTable); the add-on learns the real door when you go in.",
    "-- spots = { continent, north, west, height (0 = not known), wing name or false, ... } (world yards)",
    "local ADDON, ns = ...",
    "if not ns then return end",
    "ns.instanceSpots = {",
]
for mid, name, raid, approx, spots in out_rows:
    parts = []
    for c, n, w, z, wing in spots:
        parts.append("%d,%.1f,%.1f,%.1f,%s" % (c, n, w, z, lua_str(wing) if wing else "false"))
    lines.append("\t{ map = %d, name = %s%s%s, spots = { %s } }," % (
        mid, lua_str(name), ", raid = true" if raid else "", ", approx = true" if approx else "", ", ".join(parts)))
lines.append("}")
# The instances' own top areas (client AreaTable: no parent, on the instance's map), so the add-on
# can tell which instance an area id means (a quest database add-on keys its entrances by area).
inst_maps = {i for i, r in maps.items() if r['InstanceType'] in ('1', '2')}
pairs = sorted((int(a['ID']), int(a['ContinentID'])) for a in areas
               if a['ParentAreaID'] in ('0', '') and a['ContinentID'].lstrip('-').isdigit()
               and int(a['ContinentID']) in inst_maps)
# Every dungeon and raid the client lists (name, raid or not), for entrances learned in game or read
# from a quest database add-on (test maps and ones with no name left out).
lines.append("-- (every dungeon and raid in the client's Map table: { English name, raid })")
lines.append("ns.instanceKinds = {")
for i in sorted(inst_maps):
    nm = maps[i]['MapName_lang'].strip()
    if i in (13, 29) or not nm or nm.startswith('<'):
        continue
    lines.append("\t[%d] = { %s, %s }," % (i, lua_str(nm), "true" if maps[i]['InstanceType'] == '2' else "false"))
lines.append("}")
lines.append("-- (instance areas: client AreaTable areas with no parent on an instance's map; area id = map id)")
lines.append("ns.instanceAreas = {")
for i in range(0, len(pairs), 8):
    lines.append("\t" + " ".join("[%d] = %d," % p for p in pairs[i:i + 8]))
lines.append("}")
with open(out, 'w', encoding='utf-8', newline='\n') as fh:
    fh.write("\n".join(lines) + "\n")
print("\n".join(report))
print("wrote %d instances to %s" % (len(out_rows), out))
