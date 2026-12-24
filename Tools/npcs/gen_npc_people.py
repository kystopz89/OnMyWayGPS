"""
OnMyWay GPS: builds Data/NpcPeople.lua from the cmangos classic-db world database (GPL v3,
https://github.com/cmangos/classic-db). Our own script: it only reads the database's creature and
quest-relation tables and writes who can be searched for: name, title, services and spots.

Usage:  py gen_npc_people.py <ClassicDB_1_12_1_zXXXX.sql.gz> <out NpcPeople.lua>

Kept: everyone in the Eastern Kingdoms (map 0) and Kalimdor (map 1) who offers a service, gives or takes a
quest or just talks. Left out: monsters and critters, and spawns that are only there during a game event
(holidays, the Darkmoon Faire, the Ahn'Qiraj war...). People met in game are learned by the add-on itself.

A line per person:  id;services;side;name;title;spots
  services: the database's own NpcFlags numbers (1 talks, 2 quests, 4 vendor, 8 flights, 16 trainer, ...)
  side: A or H for a trainer who only serves that faction, else empty
  spots: "place x y" (world yards, x north, y west), separated by commas. Place 0 or 1 = that continent,
  u = in Undercity, i = in Ironforge (the zone above has the same x and y).
"""
import gzip, re, sys, collections

src, out = sys.argv[1], sys.argv[2]
op = gzip.open if src.endswith('.gz') else open
with op(src, 'rt', encoding='utf-8', errors='replace') as f:
    sql = f.read()


def rows(table, want):
    m = re.search(r"CREATE TABLE `%s` \((.*?)\) ENGINE" % table, sql, re.S)
    cols = re.findall(r"^\s*`(\w+)`", m.group(1), re.M)
    ids = [cols.index(w) for w in want]
    for m in re.finditer(r"INSERT INTO `%s` (?:\([^)]*\) )?VALUES\s*(.*?);\n" % table, sql, re.S):
        for r in re.finditer(r"\(((?:[^()']|'(?:[^'\\]|\\.|'')*')*)\)", m.group(1)):
            v = [x.strip() for x in re.findall(r"'(?:[^'\\]|\\.|'')*'|[^,]+", r.group(1))]
            yield [v[i] for i in ids]


def text(v):
    if v == 'NULL':
        return ''
    v = re.sub(r"\\(.)", r"\1", v[1:-1].replace("''", "'")).strip()
    return re.sub(r"[;\n\]]", " ", v)


# Factions (FactionTemplate ids) of trainers who only serve one side: the capitals, their allies and towns.
SIDE = {**{f: 'A' for f in (12, 55, 64, 80, 122, 123, 694, 875, 894, 1076)},
        **{f: 'H' for f in (29, 68, 104, 126, 876, 1494)}}
MONSTER = {14, 16, 28, 44, 674}         # hostile to everyone
CRITTER = 8
KNOWN = 1 | 2 | 4 | 8 | 16 | 32 | 64 | 128 | 256 | 512 | 1024 | 2048 | 4096 | 8192 | 16384
ALWAYS = {400, 27}                      # "events" that are only the time of day
SAME = 10                               # yards: the same person listed twice

quest = {int(r[0]) for t in ('creature_questrelation', 'creature_involvedrelation') for r in rows(t, ['id'])}
event = {int(g) for g, e in rows('game_event_creature', ['guid', 'event']) if int(e) > 0 and int(e) not in ALWAYS}
several = collections.defaultdict(list)     # a spawn that is one of several people
for g, e in rows('creature_spawn_entry', ['guid', 'entry']):
    several[int(g)].append(int(e))
spawns = collections.defaultdict(list)
for g, cid, m, x, y, z in rows('creature', ['guid', 'id', 'map', 'position_x', 'position_y', 'position_z']):
    g, cid, m, x, y, z = int(g), int(cid), int(m), float(x), float(y), float(z)
    if m not in (0, 1) or g in event:
        continue
    # (Undercity lies under the Ruins of Lordaeron, Ironforge inside its mountain: told apart by height)
    where = str(m)
    if m == 0 and 1238 < x < 1878 and -86 < y < 873 and z < 20:
        where = 'u'
    elif m == 0 and -5097 < x < -4569 and -1504 < y < -714 and 440 < z < 620 and not (x < -4960 and y > -900):
        where = 'i'
    for i in ([cid] if cid else several.get(g, [])):
        spawns[i].append((where, x, y))

# People new to Forever that Data/NpcHeights.lua knows too: { id: (services, name, title, spots) }
FOREVER = {268701: (3, 'Thatog', '', [('1', 1599.1, -4461.3)])}

lines, byname = {}, collections.defaultdict(list)
for cid, name, sub, faction, kind, flags in rows('creature_template', ['Entry', 'Name', 'SubName', 'Faction', 'CreatureType', 'NpcFlags']):
    cid, faction, kind, flags = int(cid), int(faction), int(kind), int(flags) & KNOWN
    if cid in quest:
        flags |= 2
    if not flags or faction in MONSTER or kind == CRITTER or not spawns.get(cid):
        continue
    name, sub = text(name), text(sub)
    spots = []
    for w, x, y in spawns[cid]:
        if not any(w == a and (x - b) ** 2 + (y - c) ** 2 < SAME ** 2 for a, b, c in spots):
            spots.append((w, x, y))
    # (the same person under two ids at the same spot: the first one, with the services of both)
    twin = next((o for o in byname[name] if len(lines[o][3]) == len(spots) and all(
        any(w == a and (x - b) ** 2 + (y - c) ** 2 < SAME ** 2 for a, b, c in lines[o][3]) for w, x, y in spots)), None)
    if twin:
        print('twin', name, twin, cid)
        lines[twin][0] |= flags
        continue
    lines[cid] = [flags, SIDE.get(faction, '') if flags & 16 else '', (name, sub), spots]
    byname[name].append(cid)
for cid, (flags, name, sub, spots) in FOREVER.items():
    lines.setdefault(cid, [flags, '', (name, sub), spots])

ver = re.search(r"ClassicDB_[\w.]+", src)
with open(out, 'w', encoding='utf-8', newline='\n') as f:
    f.write("-- AUTO-GENERATED by OnMyWay GPS Tools\\npcs\\gen_npc_people.py from the cmangos classic-db\n")
    f.write("-- world database (%s), https://github.com/cmangos/classic-db, GPL v3 (see\n" % (ver.group(0) if ver else "?"))
    f.write("-- LICENSE-classic-db.md). The people Search knows by itself, %d of them. A line each:\n" % len(lines))
    f.write("-- id;services;side;name;title;spots (gen_npc_people.py says what they mean; People.lua reads them).\n")
    f.write("local ADDON, ns = ...\nif not ns then return end\nns.npcPeople = [==[\n")
    for cid in sorted(lines):
        flags, side, (name, sub), spots = lines[cid]
        f.write("%d;%d;%s;%s;%s;%s\n" % (cid, flags, side, name, sub, ",".join("%s %.0f %.0f" % s for s in spots)))
    f.write("]==]\n")
print("people", len(lines), "spots", sum(len(l[3]) for l in lines.values()),
      "undercity", sum(l[3][0][0] == 'u' for l in lines.values()), "ironforge", sum(l[3][0][0] == 'i' for l in lines.values()))
