-- where a Prefer Roads (Strong) search spends its time, over random routes
local WG = ns.WalkGrid
WG.REF_H = tonumber(os.getenv("REFH") or ""); WG.ABS_H = tonumber(os.getenv("ABSH") or "")
ns.ROAD_PREFS = { { key = "strong", road = 0.25, h = 0.45 } }
ns.RoadPref = function() if os.getenv("NOROAD") then return nil end return ns.ROAD_PREFS[1] end
local C = tonumber(os.getenv("CONT") or "0")
math.randomseed(7)
local D = WG._Debug(C)
local G = D.G
local pts = {}
local function ok(x, y) local u = WG.NodeAt(C, x, y, nil) return u and not WG.IsWet(C, u) and WG.Reachable(C, x, y) ~= false end
local NR = tonumber(os.getenv("N") or "100")
while #pts < 2 * NR do
  local x = G.N1 - math.random() * G.HC * 4
  local y = G.W1 - math.random() * G.WC * 4
  if ok(x, y) then
    for _ = 1, 50 do
      local r, a = 200 + math.random() * 2800, math.random() * 6.2832
      local x2, y2 = x + r * math.cos(a), y + r * math.sin(a)
      if ok(x2, y2) then pts[#pts + 1] = { x, y }; pts[#pts + 1] = { x2, y2 } break end
    end
  end
end
local tot = { loc = 0, abs = 0, ref = 0, sm = 0, dec = 0, all = 0 }
local n, ms = 0, {}
for i = 1, #pts - 1, 2 do
  local a, b = pts[i], pts[i + 1]
  local d = math.sqrt((a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2)
  if d < 3000 then
    local d0 = WG.stats.decodeMs or 0
    local t0 = os.clock()
    local p = WG.Path(C, a[1], a[2], nil, b[1], b[2], nil, {})
    local dt = (os.clock() - t0) * 1000
    n = n + 1; ms[#ms + 1] = dt
    tot.all = tot.all + dt
    tot.dec = tot.dec + (WG.stats.decodeMs or 0) - d0
    local ph = WG.stats.ph or {}
    for _, k in ipairs({ "loc", "abs", "ref", "sm" }) do tot[k] = tot[k] + (ph[k] or 0) end
  end
end
table.sort(ms)
print(string.format("%d routes: median %.0f ms, 90%% %.0f, max %.0f; mean per route: total %.0f = ends %.0f + entrances %.0f + cells %.0f + straighten %.0f; unpacking (inside those) %.0f",
  n, ms[math.floor(n / 2)], ms[math.floor(n * 0.9)], ms[n], tot.all / n, tot.loc / n, tot.abs / n, tot.ref / n, tot.sm / n, tot.dec / n))
