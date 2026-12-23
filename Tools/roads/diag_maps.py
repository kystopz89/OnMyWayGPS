import csv, os, sys, struct
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import probe_wmo as pw
B = os.path.join(HERE, "build"); V = "1.60.1.71037"
def T(n): return list(csv.DictReader(open(os.path.join(B, "%s-%s.csv" % (n, V)), encoding="utf-8")))
ua, um, at, wa = T("UiMapAssignment"), T("UiMap"), T("AreaTable"), T("WMOAreaTable")
print("UiMapAssignment columns:", list(ua[0].keys()))
for r in ua: print("UA", {k: v for k, v in r.items() if v not in ("0", "", "0.0")})
print("UiMap columns:", list(um[0].keys()))
for r in um: print("UM", r.get("ID"), r.get("Name_lang"), "parent", r.get("ParentUiMapID"), "type", r.get("Type"), "flags", r.get("Flags"))
print("AreaTable columns:", list(at[0].keys()))
print("WMOAreaTable columns:", list(wa[0].keys()))
c = pw.pt.open_client(pw.pt.DEFAULT_WOW, None)
m = pw.read_wmo(c, 7675285, {})
gids = sorted(set(int(x) for x in m[6]))
print("Undercity wmoID", m[7], "groups", len(gids), "first ids", gids[:15])
rows = [r for r in wa if r.get("WmoID") == str(m[7])]
print("WMOAreaTable rows for that wmoID:", len(rows))
for r in rows[:25]: print("WA", {k: v for k, v in r.items() if v not in ("0", "")})
ids = {r.get("AreaTableID") for r in rows}
for r in at:
    if r.get("ID") in ids or r.get("ID") in ("1497", "85"):
        print("AT", r.get("ID"), r.get("ZoneName"), r.get("AreaName_lang"), "parent", r.get("ParentAreaID"), "cont", r.get("ContinentID"))
hit = sum(1 for r in wa if r.get("WmoGroupID") in {str(g) for g in gids})
print("WMOAreaTable rows whose WmoGroupID is one of Undercity's group ids:", hit)
