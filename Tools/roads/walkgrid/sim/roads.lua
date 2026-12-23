-- walk grid routes with Prefer Roads off and on (Strong, Whenever Possible): length and share on road
local WG = ns.WalkGrid
WG.REF_H = tonumber(os.getenv("REFH") or ""); WG.ABS_H = tonumber(os.getenv("ABSH") or "")
-- (Navigation.lua's Prefer Roads presets; the sim doesn't load Navigation.lua)
ns.ROAD_PREFS = ns.ROAD_PREFS or {
    { key = "normal", label = "Normal", road = 0.4, h = 0.6 },
    { key = "strong", label = "Strong", road = 0.25, h = 0.45 },
    { key = "max", label = "Roads Whenever Possible", road = 0.12, h = 0.3 },
}
ns.RoadPref = ns.RoadPref or function()
  for _, p in ipairs(ns.ROAD_PREFS) do if p.key == ns.db.roads then return p end end
  return ns.ROAD_PREFS[2]
end
local C = tonumber(os.getenv("CONT") or "0")
local cases = C == 0 and {
  { "Deathknell to Sepulcher", 1880, 1590, 479, 1537 },
  { "Brill to Agamand Mills", 2250, 280, 2820, 870 },
  { "Brill to Scarlet Monastery gate", 2250, 280, 2880, -830 },
  { "Goldshire to Eastvale camp", -9460, 60, -9440, -1310 },
  { "Goldshire to Stormwind gate", -9460, 60, -9000, 450 },
  { "Sentinel Hill to Moonbrook", -10630, 1040, -11000, 1500 },
} or {
  { "Crossroads to Ratchet", -450, -2650, -950, -3700 },
  { "Razor Hill to Orgrimmar", 320, -4700, 1380, -4370 },
}
local function share(c, p)
  local on, all = 0, 0
  for i = 2, #p do
    local a, b = p[i - 1], p[i]
    local L = math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2)
    local n = math.max(1, math.floor(L / 4))
    for k = 1, n do
      local x, y = a.x + (b.x - a.x) * k / n, a.y + (b.y - a.y) * k / n
      local u = WG.NodeAt(c, x, y, nil)
      all = all + 1
      if u and WG.IsRoad(c, u) then on = on + 1 end
    end
  end
  return all > 0 and on / all or 0
end
for _, cs in ipairs(cases) do
  local line = string.format("%-34s", cs[1])
  for _, pref in ipairs({ "off", "strong", "max" }) do
    ns.db.roads = pref ~= "off" and pref or nil
    local t0 = os.clock()
    local p = WG.Path(C, cs[2], cs[3], nil, cs[4], cs[5], nil, { noRoads = pref == "off" })
    local dt = (os.clock() - t0) * 1000
    local cp, on = WG.stats.cellPath or {}, 0
    for _, u in ipairs(cp) do if WG.IsRoad(C, u) then on = on + 1 end end
    line = line .. (p and string.format(" | %s %5.0f yd %3.0f%%/%3.0f%% road %4.0f ms", pref, Len(p), 100 * share(C, p), 100 * on / math.max(1, #cp), dt) or (" | " .. pref .. " none " .. tostring(WG.stats.why)))
  end
  print(line)
end
