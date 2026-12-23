-- Random walking routes inside Tirisfal / Silverpine: old FL.Path vs WG.Path. Same pairs (seeded).
local TR, FL, WG = ns.Terrain, ns.Floors, ns.WalkGrid
WG.ABS_H = tonumber(os.getenv("ABSH") or "")
ns.ROAD_PREFS = ns.ROAD_PREFS or {
    { key = "normal", road = 0.4, h = 0.6 }, { key = "strong", road = 0.25, h = 0.45 }, { key = "max", road = 0.12, h = 0.3 } }
ns.RoadPref = ns.RoadPref or function() for _, p in ipairs(ns.ROAD_PREFS) do if p.key == (ns.db.roads or "strong") then return p end end end
TR.road, TR.hscale = tonumber(os.getenv("ROAD") or "0.25"), 0.45
CONT = tonumber(os.getenv("CONT") or "0")
local SWIMOFF = os.getenv("SWIMOFF") == "1"
TR.swim = SWIMOFF and 25 or 1.5
math.randomseed(tonumber(os.getenv("SEED") or "7"))
local mem0 = collectgarbage("count")
local function land(x, y)
  -- a dry spot both grids know: the walk grid has a dry ground node there

  local u = WG.NodeAt(CONT, x, y, nil)
  if not u then return false end

  return not WG.IsWet(CONT, u)
end
local zones = { { 825, 3837, -1485, 3033 }, { -1133, 1667, -750, 3450 } }   -- Tirisfal, Silverpine boxes
if os.getenv("ALL") then
  local d = ns.walkgrid[CONT]
  zones = { { d.N1 - d.HC * 4, d.N1, d.W1 - d.WC * 4, d.W1 } }
end
local MAXD = tonumber(os.getenv("MAXD") or "1e9")
local pts = {}
while #pts < 2 * tonumber(os.getenv("N") or "100") do
  local Z = zones[math.random(#zones)]
  local x, y = Z[1] + math.random() * (Z[2] - Z[1]), Z[3] + math.random() * (Z[4] - Z[3])
  local prev = pts[#pts]
  local okd = (#pts % 2 == 0) or ((x - prev[1]) ^ 2 + (y - prev[2]) ^ 2 <= MAXD * MAXD)
  if okd and land(x, y) then pts[#pts + 1] = { x, y } end
end
local function terrain(a, b) return TR.Path(ns.terrain, a, b, 220000) end
local stat = { old = { n = 0, fail = 0, ms = {}, len = 0 }, new = { n = 0, fail = 0, ms = {}, len = 0 } }
local both, ratio = 0, 0
local lines = {}
for i = 1, #pts - 1, 2 do
  local a, b = pts[i], pts[i + 1]
  local d = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
  local t0 = os.clock()
  local p = Route(CONT, a[1], a[2], b[1], b[2], nil, nil)
  local t1 = os.clock()
  local q = WG.Path(CONT, a[1], a[2], nil, b[1], b[2], nil, { swimOff = SWIMOFF })
  local t2 = os.clock()
  local gap = false
  for _, pt in ipairs(p or {}) do if pt.gapAfter then gap = true end end
  stat.old.n = stat.old.n + 1; stat.new.n = stat.new.n + 1
  if not p or gap then stat.old.fail = stat.old.fail + 1 end
  if not q then stat.new.fail = stat.new.fail + 1 end
  table.insert(stat.old.ms, (t1 - t0) * 1000); table.insert(stat.new.ms, (t2 - t1) * 1000)
  if p and q and not gap then both = both + 1; stat.old.len = stat.old.len + Len(p); stat.new.len = stat.new.len + Len(q) end
  lines[#lines + 1] = string.format("%.0f,%.0f -> %.0f,%.0f (%.0f yd): old %s %.0f ms, new %s %.0f ms%s", a[1], a[2], b[1], b[2], d,
    p and string.format("%.0f yd%s", Len(p), gap and " GAP" or "") or "none", (t1 - t0) * 1000, q and string.format("%.0f yd", Len(q)) or "none", (t2 - t1) * 1000,
    q and "" or (" (" .. tostring(WG.stats.why) .. ")"))
end
local function pct(t, p) table.sort(t) return t[math.max(1, math.floor(#t * p + 0.5))] end
local function sum(t) local s = 0 for _, v in ipairs(t) do s = s + v end return s end
for _, k in ipairs({ "old", "new" }) do
  local S = stat[k]
  print(string.format("%s: %d routes, %d without a full way; time median %.0f ms, 90%% %.0f ms, max %.0f ms, total %.1f s", k, S.n, S.fail,
    pct(S.ms, 0.5), pct(S.ms, 0.9), pct(S.ms, 1.0), sum(S.ms) / 1000))
end
print(string.format("found by both: %d; total length old %.0f yd, new %.0f yd (%.1f%%)", both, stat.old.len, stat.new.len, 100 * (stat.new.len / stat.old.len - 1)))
collectgarbage("collect")
print(string.format("Lua memory now %.1f MB (walk grid decodes %d clusters, %.0f ms decoding)", collectgarbage("count") / 1024, WG.stats.decodes or 0, WG.stats.decodeMs or 0))
if os.getenv("LIST") then for _, l in ipairs(lines) do print(l) end end
