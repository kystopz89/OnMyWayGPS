"""
OpenMap NavKit: builds Data/ObjectHeights.lua from the cmangos classic-db world database (GPL v3,
https://github.com/cmangos/classic-db), the same source as Data/NpcHeights.lua. Our own script: it
only reads the database's game object tables and writes positions (with heights) of quest objects.

Usage:  py gen_object_heights.py <ClassicDB_1_12_1_zXXXX.sql.gz> <out ObjectHeights.lua> [--max N]

Kept: every spawn in the Eastern Kingdoms (map 0) and Kalimdor (map 1) of a game object that
1. starts or ends a quest (wanted posters, books, graves, shrines...), or
2. is a quest objective you use (ReqCreatureOrGOId < 0), or
3. holds a quest item to loot (a chest-type object whose loot has an item a quest asks for),
when it has at most N spawns (default 12; spread-out objectives such as crates in a camp are
better served by the quest area's middle). World coordinates as the game uses them: x north,
y west, z up.

Also (ns.serviceSpots, not used as floor evidence by gen_floors): mailboxes, meeting stones,
forges and anvils (names with Forge or Anvil: no campfires or bonfires), and herb and ore nodes
whose spawn is on a floor of the add-on's floor data (caves, mines, towers, buildings: within a
2-yard cell and 4 yards of height of a kept floor), with --floors <the add-on's Data folder>.
"""
import gzip, re, sys, collections

FLOORS = sys.argv[sys.argv.index("--floors") + 1] if "--floors" in sys.argv else None
args = [a for i, a in enumerate(sys.argv[1:]) if not a.startswith("--") and sys.argv[i] not in ("--floors", "--max")]
src, out = args[0], args[1]
MAXN = 12
if "--max" in sys.argv:
    MAXN = int(sys.argv[sys.argv.index("--max") + 1])
op = gzip.open if src.endswith('.gz') else open
with op(src, 'rt', encoding='utf-8', errors='replace') as f:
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


G_ID, G_MAP = column('gameobject', 'id'), column('gameobject', 'map')
G_X, G_Y, G_Z = column('gameobject', 'position_x'), column('gameobject', 'position_y'), column('gameobject', 'position_z')
T_ENTRY, T_TYPE, T_D1 = column('gameobject_template', 'entry'), column('gameobject_template', 'type'), column('gameobject_template', 'data1')
T_NAME = column('gameobject_template', 'name')
Q_REQITEM = [column('quest_template', 'ReqItemId%d' % i) for i in range(1, 5)]
Q_REQGO = [column('quest_template', 'ReqCreatureOrGOId%d' % i) for i in range(1, 5)]

why = collections.defaultdict(set)
for r in rows('gameobject_questrelation'):
    why[int(r[0])].add("starts")
for r in rows('gameobject_involvedrelation'):
    why[int(r[0])].add("ends")
quest_items = set()
for q in rows('quest_template'):
    for i in Q_REQITEM:
        v = int(q[i])
        if v:
            quest_items.add(v)
    for i in Q_REQGO:
        v = int(q[i])
        if v < 0:
            why[-v].add("use")
loot_quest = collections.defaultdict(bool)
for r in rows('gameobject_loot_template'):
    if int(r[1]) in quest_items:
        loot_quest[int(r[0])] = True
tmpl = {}
for t in rows('gameobject_template'):
    tmpl[int(t[T_ENTRY])] = (int(t[T_TYPE]), t[T_NAME].strip("'").replace("\'", "'"))
    if int(t[T_TYPE]) == 3 and loot_quest.get(int(t[T_D1])):      # a chest whose loot has a quest item
        why[int(t[T_ENTRY])].add("loot")

spawns = collections.defaultdict(list)
for r in rows('gameobject'):
    m = int(r[G_MAP])
    if m in (0, 1):
        spawns[int(r[G_ID])].append((m, float(r[G_X]), float(r[G_Y]), float(r[G_Z])))

per = {0: [], 1: []}
n, skipped, kinds = 0, 0, collections.Counter()
for gid, lst in sorted(spawns.items()):
    if gid not in why:
        continue
    if len(lst) > MAXN and not (why[gid] & {"starts", "ends"}):
        skipped += len(lst)
        continue
    for k in why[gid]:
        kinds[k] += len(lst)
    for m, x, y, z in lst:
        per[m].append("%.1f,%.1f,%.1f" % (x, y, z))
        n += 1

# ---------------------------------------------------------------- services and gathering nodes
HERBS = {"Peacebloom", "Silverleaf", "Earthroot", "Mageroyal", "Briarthorn", "Stranglekelp", "Bruiseweed",
         "Wild Steelbloom", "Grave Moss", "Kingsblood", "Liferoot", "Fadeleaf", "Goldthorn", "Khadgar's Whisker",
         "Wintersbite", "Firebloom", "Purple Lotus", "Arthas' Tears", "Sungrass", "Blindweed", "Ghost Mushroom",
         "Gromsblood", "Golden Sansam", "Dreamfoil", "Mountain Silversage", "Plaguebloom", "Icecap", "Black Lotus"}


def floor_cells(data_dir, cid):
    """{(row, col) of 2-yard cells: [kept floor heights]} from the add-on's Floors<cid>.lua."""
    def lua_str(t):
        o, i = bytearray(), 0
        while i < len(t):
            if t[i] == "\\":
                o.append(int(t[i + 1:i + 4]))
                i += 4
            else:
                o.append(ord(t[i]))
                i += 1
        return bytes(o)
    import os
    txt = open(os.path.join(data_dir, "Floors%d.lua" % cid), encoding="latin-1").read()
    out = {}
    for m in re.finditer(r'\{ n = (-?[\d.]+), w = (-?[\d.]+), h = (\d+), wd = (\d+), name = "(?:[^"\\]|\\\d{3})*", d = "((?:[^"\\]|\\\d{3})*)"', txt):
        n, w, wd = float(m.group(1)), float(m.group(2)), int(m.group(4))
        d = lua_str(m.group(5))
        i, k = 0, 0
        while i < len(d):
            b = d[i]
            if b == 0:
                k += 1 + d[i + 1]
                i += 2
                continue
            cnt = b % 128
            zs = []
            for j in range(cnt):
                v = d[i + 1 + 2 * j] + d[i + 2 + 2 * j] * 256
                zs.append(((v % 16384) - 8192) / 2)
            r, c = divmod(k, wd)
            out.setdefault((int((n - (r + 0.5) * 2) // 2), int((w - (c + 0.5) * 2) // 2)), []).extend(zs)
            k += 1
            i += 1 + 2 * cnt
    return out


svc = {0: [], 1: []}
skinds = collections.Counter()
fcells = {}
for gid, lst in sorted(spawns.items()):
    t = tmpl.get(gid)
    if not t:
        continue
    typ, nm = t
    kind = None
    if typ == 19:
        kind = "mailbox"
    elif typ == 23:
        kind = "meeting stone"
    elif typ == 8 and re.search(r"forge|anvil", nm, re.I):
        kind = "forge/anvil"
    elif typ == 3 and (nm.endswith(" Vein") or nm.endswith(" Deposit") or nm in HERBS):
        kind = "node"
    if not kind:
        continue
    for m, x, y, z in lst:
        if kind == "node":
            if not FLOORS:
                continue
            if m not in fcells:
                fcells[m] = floor_cells(FLOORS, m)
            r0, c0 = int(x // 2), int(y // 2)
            if not any(abs(fz - z) <= 4 for dr in (-1, 0, 1) for dc in (-1, 0, 1) for fz in fcells[m].get((r0 + dr, c0 + dc), ())):
                continue
        svc[m].append("%.1f,%.1f,%.1f" % (x, y, z))
        skinds[kind] += 1

ver = re.search(r"ClassicDB_[\w.]+", src)
with open(out, 'w', encoding='utf-8', newline='\n') as f:
    f.write("-- AUTO-GENERATED by OpenMap NavKit Tools\\npcs\\gen_object_heights.py from the cmangos classic-db\n")
    f.write("-- world database (%s), https://github.com/cmangos/classic-db, GPL v3 (see\n" % (ver.group(0) if ver else "?"))
    f.write("-- LICENSE-classic-db.md). Positions of quest objects (ones that start or end a quest, that a quest\n")
    f.write("-- asks you to use, or that hold a quest item): x north, y west, z up (yards), per continent. %d spawns.\n" % n)
    f.write("local ADDON, ns = ...\nif not ns then return end\nns.objectSpots = {\n")
    for m in (0, 1):
        f.write("\t[%d] = {\n" % m)
        for i in range(0, len(per[m]), 8):
            f.write("\t\t" + ", ".join(per[m][i:i + 8]) + ",\n")
        f.write("\t},\n")
    f.write("}\n")
print("spawns", n, "skipped (more than %d spawns)" % MAXN, skipped, dict(kinds))
with open(out, 'a', encoding='utf-8', newline='\n') as f:
    f.write("-- Services and gathering nodes (%d spawns: %s): mailboxes, meeting stones, forges and anvils,\n"
            % (sum(skinds.values()), ", ".join("%d %s" % (v, k) for k, v in sorted(skinds.items()))))
    f.write("-- and herb and ore nodes on a floor of the floor data (caves, mines, towers, buildings).\n")
    f.write("ns.serviceSpots = {\n")
    for m in (0, 1):
        f.write("\t[%d] = {\n" % m)
        for i in range(0, len(svc[m]), 8):
            f.write("\t\t" + ", ".join(svc[m][i:i + 8]) + ",\n")
        f.write("\t},\n")
    f.write("}\n")
print("services and nodes", dict(skinds))
