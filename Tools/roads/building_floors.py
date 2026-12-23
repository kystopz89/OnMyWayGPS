"""Which floors are a building's ground floor, upstairs or basement (batch 40; used by gen_floors.py).

The floor data knows heights, not what they are: the plain ground under an upstairs was offered as
"Ground Level, Tirisfal Glades" in the middle of Gallows' End Tavern. The models do say what is inside
a building: every part (group) of a building model is marked indoors or outdoors.

label() works on one area of gen_floors, on every spot you can stand on there:
  1. inside = the floor belongs to an indoors part and has a roof over it (cities mark open streets as
     indoors parts lit from outside: those need walls round them too), or it's the ground (or an
     outdoors part) with a roof of the building right over it and walls round it (rays to the 4 sides).
  2. rooms joined on foot are one piece. A piece mostly under the terrain (a mine, a crypt, a city
     under the ground) is not a building: its floors keep their old names. So are the parts near the
     surface of a model mostly under the terrain, and cave models. A cellar (under a piece of the same
     model) counts with the building above it.
  3. a piece's ground floor height = where it meets the ground outside (doors; the most common height
     when there are several), or the first level with a good part of its floors above that (a keep up a
     ramp). A piece with no way out (an upstairs whose stairs are too steep for the
     tool) takes the height of the piece under or over it.
     An outdoors part over or under the building's own rooms (a balcony) counts with it.
  4. a floor within UP / DOWN yards of that height is the ground floor, higher = upstairs, lower =
     basement; at one spot, the lowest ground floor of a building counts.
A floor's value = kind + 4 x (index in the area's list of building names, 0 = none):
  kind 0 = not in a building (a bridge, a street, a cave, open ground), 1 = ground floor,
  2 = upstairs, 3 = basement.
"""
import re

import numpy as np

CAVE = re.compile(r"^(md_|mini-hive|.*cave|.*mine\d*\b|.*tunnel)", re.I)     # (the game's own names for cave models)
GROUND_TOL = 1.5        # (as gen_floors)
STEP_UP = 1.6           # rooms are joined on foot over steps up to this
UP, DOWN = 3.3, 3.0     # this far over / under the ground floor height is another storey
ROOF = 25.0             # a roof at most this high over the ground covers it
HALL = 90.0             # (over the floor of an indoors part)
OPEN_SHARE = 0.3        # a name with more than this share of its spots under the open sky is a quarter
LEVEL_SHARE = 0.12      # a level with less than this share of a piece's floors isn't its ground floor...
MAIN_SHARE = 0.2        # ...when a level above has at least this share
RAY = 14                # cells (2 yd) looked at to each side for a wall
UNDER = 0.5             # a piece with more than this share under the terrain is a place under the ground
STREET = 300            # this many spots joined under the open sky in a city are a street
QUARTER_PIECES = 4      # a name on this many pieces of QUARTER_SPOTS spots is a quarter, not a building
QUARTER_SPOTS = 40
QUARTER = re.compile(r"(district|quarter|square|terrace|alley|plaza|enclave|sewers?|canals)$|^valley of", re.I)
# names only the buildings' table has (no area of that name), given to the model itself: the zone they are in
HOME_OF = {"Lion's Pride Inn": "Elwynn Forest"}
HOME_NEAR = 800.0       # a building's name belongs to a zone with ground this near
NAMED_SHARE = 0.25      # a building's one name is used for its nameless rooms when this share of it has it
CITY_NAMES = 6          # a model with this many names is a city: names its streets have are quarters
MIN_PIECE = 3
N4 = ((-1, 0), (1, 0), (0, -1), (0, 1))


class Names:
    """Building names: the names of models and their parts, without those that name the land or a
    city's quarter round it (Lakeshire's inn is called "Lakeshire" in the game's table)."""

    def __init__(self, maps, cid, ground_areas):
        """ground_areas = {area id: [(x, y), ...]}: the middles of the ground chunks in each area."""
        self.maps, self.cid = maps, cid
        self.ground = {maps.aname[a] for a in ground_areas if maps.aname.get(a)}
        self.land = {}                  # zone -> [(x, y)] of its ground chunks on this continent
        for a, pts in ground_areas.items():
            self.land.setdefault(self._top(a), []).extend(pts)
        self.land = {z: np.array(p) for z, p in self.land.items()}
        # the zones a name is at home in: those of the areas with that name
        self.home = {}
        for a, n in maps.aname.items():
            if n:
                self.home.setdefault(n, set()).add(self._top(a))
        for n, z in HOME_OF.items():
            self.home[n] = {a for a, t in maps.aname.items() if t == z and not maps.parent.get(a)}
            assert self.home[n], "no zone called " + z
        self.far = {}
        self.zones = {n for a, n in maps.aname.items() if not maps.parent.get(a)}
        self.cache = {}
        self.refused = {}

    def _top(self, a):
        seen = set()
        while self.maps.parent.get(a) and a not in seen:
            seen.add(a)
            a = self.maps.parent[a]
        return a

    def elsewhere(self, nm, x, y):
        """Is this the name of a building in another zone (the model's first name, used for every copy:
        Theramore's inn is a Lion's Pride Inn in the table)?"""
        zones = [z for z in self.home.get(nm, ()) if self.maps.acont.get(z, -1) in (0, 1)]
        if not zones:
            return False
        key = (nm, int(x // 200), int(y // 200))
        if key not in self.far:
            near = False
            for z in zones:
                p = self.land.get(z)
                if p is None:
                    near = near or self.maps.acont[z] == self.cid     # (a zone with no ground of its own)
                elif ((p[:, 0] - x) ** 2 + (p[:, 1] - y) ** 2).min() <= HOME_NEAR ** 2:
                    near = True
            self.far[key] = not near
        return self.far[key]

    def _cands(self, key):
        wmo, nset, gid = key
        for k in ((wmo, nset, gid), (wmo, 0, gid), (wmo, nset, -1), (wmo, 0, -1)):
            nm = self.maps.wmo_name.get(k) or self.maps.aname.get(self.maps.wmo_area.get(k, 0), "")
            if nm:
                yield nm

    def cities(self, keys):
        """The models (WMO ids) with many names."""
        by = {}
        for key in keys:
            nm = next(self._cands(key), None)
            if nm:
                by.setdefault(key[0], set()).add(nm)
        return {w for w, t in by.items() if len(t) >= CITY_NAMES}

    def quarters(self, keys, spots, pieces, fkey):
        """Names of a city's quarters: in a model with many names, those with a good share of their
        spots under the open sky, or on several pieces (buildings not joined inside).
        spots[i] = [spots on keys[i] inside, under the open sky]."""
        by = {}
        for key, (ins, sky) in zip(keys, spots):
            nm = next(self._cands(key), None)
            if nm:
                t = by.setdefault(key[0], {}).setdefault(nm, [0, 0])
                t[0] += ins
                t[1] += sky
        out = set()
        for t in by.values():
            if len(t) >= CITY_NAMES:
                for nm, (ins, sky) in t.items():
                    if sky > OPEN_SHARE * (ins + sky):
                        out.add(nm)
        cities = self.cities(keys)
        on = {}
        for p in pieces:
            cnt = {}
            for n in p["mem"]:
                ki = fkey.get(n, -1)
                if ki >= 0 and keys[ki][0] in cities:
                    cnt[ki] = cnt.get(ki, 0) + 1
            names = {}
            for ki, v in cnt.items():
                nm = next(self._cands(keys[ki]), None)
                if nm:
                    names[nm] = names.get(nm, 0) + v
            for nm, v in names.items():
                if v >= QUARTER_SPOTS:
                    on[nm] = on.get(nm, 0) + 1
        return out | {nm for nm, v in on.items() if v >= QUARTER_PIECES}

    def name(self, key, quarters, x, y):
        for nm in self._cands(key):
            if nm in self.ground or nm in self.zones or nm in quarters or not nm[:1].isupper() or QUARTER.search(nm):
                self.refused[nm] = self.refused.get(nm, 0) + 1
                continue
            if self.elsewhere(nm, x, y):
                self.refused[nm + " (elsewhere)"] = 1
                continue
            return nm
        return ""


def _common(zs):
    """The most common height: the middle of the fullest 2.5-yard window (the lowest on a tie)."""
    zs = sorted(zs)
    best, bi, j = 0, (0, 0), 0
    for i in range(len(zs)):
        j = max(j, i)
        while j < len(zs) and zs[j] - zs[i] <= 2.5:
            j += 1
        if j - i > best:
            best, bi = j - i, (i, j)
    return zs[(bi[0] + bi[1] - 1) // 2]


def _main(mem, ref):
    """The ground floor's height of a piece entered at `ref`: that, unless hardly any of it is at that
    height and a level higher up has a good part of it."""
    zs = sorted(z for _, z in mem)
    n = len(zs)
    if sum(1 for z in zs if -DOWN <= z - ref <= UP) >= LEVEL_SHARE * n:
        return ref
    j = 0
    for i in range(n):
        j = max(j, i)
        while j < n and zs[j] - zs[i] <= 2.5:
            j += 1
        if zs[i] > ref and j - i >= MAIN_SHARE * n:
            return _common(zs[i:j])
    return ref


def label(H, W, floors, g, kept, free, room, fkey, gkeys, ginfo, akey, walls, head, climb, names, caves=(), n1=0.0, w1=0.0):
    """({(cell, z): value} for kept floors, {cell: value} for free ground under them, [names])."""
    if not ginfo:
        return {}, {}, []
    blocked_cache = {}

    def blocked(r, c, d, z):
        """Is there a wall between cell (r, c) and its neighbour in direction d at height z?"""
        key = ((r - 1) * W + c, 1) if d == 0 else (r * W + c, 1) if d == 1 else \
              (r * W + c - 1, 0) if d == 2 else (r * W + c, 0)
        ws = walls.get(key)
        return bool(ws) and any(lo < z + head and hi > z + climb + 0.2 for lo, hi in ws)

    def sides(k, z):
        """On how many of the 4 sides a wall stands within RAY cells."""
        r0, c0 = divmod(k, W)
        n = 0
        for d, (dr, dc) in enumerate(N4):
            r, c = r0, c0
            for _ in range(RAY):
                if not (0 <= r < H and 0 <= c < W):
                    break
                if blocked(r, c, d, z):
                    n += 1
                    break
                r, c = r + dr, c + dc
        return n
    # 1. inside
    node_uid = {}
    spots = [[0, 0] for _ in gkeys]     # (per part: spots inside, spots under the open sky)
    for k, fl in floors.items():
        for z in fl:
            ki, a, up = fkey.get((k, z), -1), akey.get((k, z), -1), room.get((k, z), 1e9)
            ind = ginfo[ki][1] if ki >= 0 else 0
            if a < 0 or up > HALL or (ki >= 0 and ginfo[ki][0] in caves) or ginfo[a][0] in caves:
                uid = None
            elif ind == 2:
                uid = ginfo[ki][0]
            elif up <= ROOF and sides(k, z) >= (3 if ind or ginfo[a][1] else 4):
                uid = ginfo[ki][0] if ind else ginfo[a][0]
            else:
                uid = None
            if uid is not None:
                node_uid[(k, z)] = uid
            if ki >= 0:
                spots[ki][0 if uid is not None else 1] += 1
    if not node_uid:
        return {}, {}, []
    # 2. pieces: rooms of one building joined on foot
    piece, pieces = {}, []
    for n0 in node_uid:
        if n0 in piece:
            continue
        uid, pid = node_uid[n0], len(pieces)
        piece[n0] = pid
        todo, mem = [n0], []
        while todo:
            k, z = todo.pop()
            mem.append((k, z))
            r, c = divmod(k, W)
            for dr, dc in N4:
                rr, cc = r + dr, c + dc
                if 0 <= rr < H and 0 <= cc < W:
                    q = rr * W + cc
                    for z2 in floors.get(q, ()):
                        n2 = (q, z2)
                        if n2 not in piece and node_uid.get(n2) == uid and abs(z2 - z) <= STEP_UP:
                            piece[n2] = pid
                            todo.append(n2)
        pieces.append({"uid": uid, "mem": mem, "ref": None})
    by_uid = {}
    # (a city stands over a flat stand-in ground: its doors are where its rooms meet its streets)
    cities = names.cities(gkeys) if names else set()
    city_uid = {ginfo[i][0] for i, key in enumerate(gkeys) if key[0] in cities}
    street = {}
    if city_uid:
        for k0, fl0 in floors.items():
            for z0 in fl0:
                ki = fkey.get((k0, z0), -1)
                if ki < 0 or ginfo[ki][0] not in city_uid or (k0, z0) in node_uid or (k0, z0) in street:
                    continue
                comp, todo = [(k0, z0)], [(k0, z0)]
                street[(k0, z0)] = False
                while todo:
                    k, z = todo.pop()
                    r, c = divmod(k, W)
                    for dr, dc in N4:
                        rr, cc = r + dr, c + dc
                        if 0 <= rr < H and 0 <= cc < W:
                            q = rr * W + cc
                            for z2 in floors.get(q, ()):
                                n2 = (q, z2)
                                if abs(z2 - z) <= STEP_UP and n2 not in street and n2 not in node_uid and fkey.get(n2, -1) >= 0:
                                    street[n2] = False
                                    comp.append(n2)
                                    todo.append(n2)
                if len(comp) >= STREET:
                    for n2 in comp:
                        street[n2] = True
    deep = {}                           # building -> [spots under the terrain, spots]
    for p in pieces:
        p["deep"] = sum(1 for k, z in p["mem"] if not np.isnan(g[k]) and g[k] > z + GROUND_TOL)
        t = deep.setdefault(p["uid"], [0, 0])
        t[0] += p["deep"]
        t[1] += len(p["mem"])
    for pid, p in enumerate(pieces):
        p["under"] = p["deep"] > UNDER * len(p["mem"])
        if deep[p["uid"]][0] > UNDER * deep[p["uid"]][1] and p["deep"] > 0.1 * len(p["mem"]):
            p["under"] = True           # (a cave's rooms near its mouth)
        by_uid.setdefault(p["uid"], []).append(pid)
        # 3. where it meets the outside
        onground, other = [], []
        for k, z in p["mem"]:
            r, c = divmod(k, W)
            for d, (dr, dc) in enumerate(N4):
                rr, cc = r + dr, c + dc
                if not (0 <= rr < H and 0 <= cc < W) or blocked(r, c, d, z):
                    continue
                q = rr * W + cc
                for z2 in floors.get(q, ()):
                    if abs(z2 - z) <= STEP_UP and (q, z2) not in node_uid:
                        if p["uid"] in city_uid:
                            (onground if street.get((q, z2)) else other).append(z)
                        elif not np.isnan(g[q]) and abs(z2 - g[q]) <= GROUND_TOL:
                            onground.append(z)
                        else:
                            other.append(z)
        p["n"] = len(p["mem"])
        if p["n"] < MIN_PIECE:
            onground, other = [], []
        if not p["under"]:
            if onground:
                p["ref"] = _main(p["mem"], _common(onground))
            p["other"] = _main(p["mem"], _common(other)) if other else None
    for uid, pids in by_uid.items():
        good = [i for i in pids if pieces[i]["ref"] is not None]
        cells = {i: {k for k, _ in pieces[i]["mem"]} for i in good}

        def over(i):
            """The joined piece it stands over or under most, with the share of it that does."""
            mine = {k for k, _ in pieces[i]["mem"]}
            near = set(mine)
            for dk in (1, -1, W, -W):
                near |= {k + dk for k in mine}
            best, bn = None, 0
            for j in good:
                n = len(mine & cells[j]) * 4 + len(near & cells[j])
                if n > bn:
                    best, bn = j, n
            return best, (len(mine & cells[best]) / len(mine) if best is not None else 0)
        late = []
        for i in pids:
            p = pieces[i]
            if p["ref"] is not None:
                continue
            j, share = over(i)
            if p["under"]:
                if j is not None and share >= 0.5:
                    late.append((i, pieces[j]["ref"]))
            elif j is not None:
                late.append((i, pieces[j]["ref"]))
            elif p.get("other") is not None:
                late.append((i, p["other"]))
            elif good:
                late.append((i, pieces[max(good, key=lambda q: pieces[q]["n"])]["ref"]))
        for i, ref in late:
            pieces[i]["ref"] = ref
    # 4. values
    quarters = names.quarters(gkeys, spots, pieces, fkey) if names else set()
    lst, pos = [], {}
    # (a building's own name for spots on the bare ground or in a nameless room: the name most of its floors have)
    uid_name = {}
    for (k, z), uid in node_uid.items():
        ki = fkey.get((k, z), -1)
        if ki >= 0 and names:
            nm = names.name(gkeys[ki], quarters, n1 - (k // W) * 2.0, w1 - (k % W) * 2.0)
            if nm:
                t = uid_name.setdefault(uid, {})
                t[nm] = t.get(nm, 0) + 1

    def value(k, z):
        pid = piece.get((k, z))
        ki = fkey.get((k, z), -1)
        if pid is None and ki >= 0:
            # an outdoors part of the building right over or under its rooms (a balcony, a landing)
            for z2 in floors.get(k, ()):
                p2 = piece.get((k, z2))
                if abs(z2 - z) > UP and p2 is not None and pieces[p2]["uid"] == ginfo[ki][0] \
                        and pieces[p2]["uid"] not in city_uid and pieces[p2]["ref"] is not None:
                    pid = p2
                    break
        if pid is None or pieces[pid]["ref"] is None:
            return 0
        dz = z - pieces[pid]["ref"]
        kind = 2 if dz > UP else 3 if dz < -DOWN else 1
        if ki < 0 or ginfo[ki][0] != pieces[pid]["uid"]:
            ki = akey.get((k, z), -1)
        nm = names.name(gkeys[ki], quarters, n1 - (k // W) * 2.0, w1 - (k % W) * 2.0) if names and ki >= 0 else ""
        if not nm:
            uid = pieces[pid]["uid"]
            t = uid_name.get(uid) if uid not in city_uid else None
            if t and len(t) == 1:
                nm = next(iter(t))
                if t[nm] < NAMED_SHARE * deep[uid][1]:
                    nm = ""
        if not nm:
            return kind
        if nm not in pos:
            if len(lst) >= 62:
                return kind
            lst.append(nm)
            pos[nm] = len(lst)
        return kind + 4 * pos[nm]
    fv, gv = {}, {}
    vals = {}                           # cell -> its levels [z, value, kept floor's z or None]
    for k, fl in kept.items():
        here = []                       # [z, value, the kept floor's z or None = the free ground]
        if free.get(k):
            for f in floors.get(k, ()):
                if abs(f - g[k]) <= GROUND_TOL:
                    if not city_uid or piece.get((k, f)) is None or pieces[piece[(k, f)]]["uid"] not in city_uid:
                        here.append([f, value(k, f), None])
                    break
        here += [[zz, value(k, zz), zz] for zz, door, iso in fl if not iso]
        if here:
            vals[k] = here
    # (a level with no value where another level of the spot has one, along a wall or by a window:
    # as the same level right beside it)
    for _ in range(2):
        add = []
        for k, here in vals.items():
            if len(here) < 2 or all(t[1] for t in here) or not any(t[1] for t in here):
                continue
            r, c = divmod(k, W)
            for t in here:
                if t[1]:
                    continue
                got = {}
                for dr in (-1, 0, 1):
                    for dc in (-1, 0, 1):
                        rr, cc = r + dr, c + dc
                        if (dr or dc) and 0 <= rr < H and 0 <= cc < W:
                            for q in vals.get(rr * W + cc, ()):
                                if q[1] and abs(q[0] - t[0]) <= STEP_UP:
                                    got[q[1]] = got.get(q[1], 0) + 1
                if got:
                    add.append((t, max(sorted(got), key=got.get)))
        if not add:
            break
        for t, v in add:
            t[1] = v
    for k, here in vals.items():
        # (buildings built over each other can each have their own ground floor: at one spot the lowest
        # of a name is the ground floor, what's over it upstairs, what's under it the basement)
        low = {}
        for z, v, _ in here:
            if v % 4 == 1:
                low[v // 4] = min(z, low.get(v // 4, z))
        for t in here:
            z0 = low.get(t[1] // 4) if t[1] else None
            if z0 is not None:
                t[1] = t[1] // 4 * 4 + (2 if t[0] > z0 + UP else 3 if t[0] < z0 - DOWN else 1)
        for z, v, zz in here:
            if v and zz is None:
                gv[k] = v
            elif v:
                fv[(k, zz)] = v
    return fv, gv, lst
