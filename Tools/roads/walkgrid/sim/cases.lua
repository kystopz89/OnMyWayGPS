-- Named routes in the scope: old pathfinder (FL.Path) vs the prototype walk grid (WG.Path).
-- Writes OUT (json-ish lines) for the crossing check in Python.
local TR, FL, WG = ns.Terrain, ns.Floors, ns.WalkGrid
local D = ADDONDIR .. "/Data"
loadf(D .. "/NpcHeights.lua") loadf(D .. "/ObjectHeights.lua")
TR.road, TR.hscale = tonumber(os.getenv("ROAD") or "0.25"), 0.45
local SWIMOFF = os.getenv("SWIMOFF") == "1"
TR.swim = SWIMOFF and 25 or 1.5
local function place(c, s)
  if s.travel then return FL.ForTravel(c, s[1], s[2], s.z) end
  if s.ground then return nil end
  return FL.ForStop(c, s[1], s[2], nil, nil, nil, s.npc and true or nil, nil, type(s.npc) == "number" and s.npc or nil)
end
local function zof(pl)
  if not pl then return nil end
  local e = FL.Cells(pl.a)[pl.r * pl.a.wd + pl.col]
  return e and e[pl.f]
end
CASES = {
  { "Ruins east yard to Brill", { 1729, 69, z = 61.7, ground = true }, { 2250, 280, ground = true } },
  { "Brill to Ruins east yard", { 2250, 280, ground = true }, { 1729, 69, z = 61.7, ground = true } },
  { "Brill to Fenris", { 2250, 280, ground = true }, { 883, 617, ground = true } },
  { "UC FM to Fenris", { 1567, 266, travel = true, z = -43 }, { 883, 617, ground = true } },
  { "Brill to UC FM", { 2250, 280, ground = true }, { 1567, 266, travel = true, z = -43 } },
  { "UC FM to Brill", { 1567, 266, travel = true, z = -43 }, { 2250, 280, ground = true } },
  { "UC FM to Zinge", { 1567, 266, travel = true, z = -43 }, { 1442.86, 392.13, npc = true } },
  { "UC FM to Brom", { 1567, 266, travel = true, z = -43 }, { 1638.2, 335.6, npc = true } },
  { "UC FM to Royal Quarter", { 1567, 266, travel = true, z = -43 }, { 1282, 301, z = -65, ground = true } },
  { "Ruins from N (gate side)", { 1930, 245, ground = true }, { 1790, 250, z = 59.7, ground = true } },
  { "Ruins from W", { 1720, 470, ground = true }, { 1790, 250, z = 59.7, ground = true } },
  { "Ruins from E", { 1720, 40, ground = true }, { 1790, 250, z = 59.7, ground = true } },
  { "Ruins from S", { 1480, 250, ground = true }, { 1790, 250, z = 59.7, ground = true } },
  { "Ruins W to E outside", { 1720, 470, ground = true }, { 1720, 40, ground = true } },
  { "Brill inn upstairs (Marion)", { 2290, 330, ground = true }, { 2271.0, 243.0, npc = 2130 } },
  { "Brill inn Renee", { 2290, 330, ground = true }, { 2269.5, 244.9, npc = 5688 } },
  { "Brill inn ground", { 2290, 330, ground = true }, { 2270.7, 280.0, npc = true } },
  { "Valgan's Field upstairs", { 900, 1180, ground = true }, { 866.4, 1231.3, npc = false } },
  { "Faerleia from W door", { -412.1, 1536.7, ground = true }, { -416.2, 1496.9, npc = true } },
  { "Faerleia from N", { -360, 1497, ground = true }, { -416.2, 1496.9, npc = true } },
  { "Pyrewood N to S", { -330, 1500, ground = true }, { -520, 1500, ground = true } },
  { "Sepulcher to Fenris", { 500, 1580, ground = true }, { 883, 617, ground = true } },
  { "Deathknell to Brill", { 1880, 1600, ground = true }, { 2250, 280, ground = true } },
  { "Brill to Sepulcher", { 2250, 280, ground = true }, { 500, 1580, ground = true } },
  { "Pyrewood to Gilneas side", { -416, 1440, ground = true }, { -1100, 1800, ground = true } },
  { "Agamand to Bulwark", { 2900, 1400, ground = true }, { 1720, -700, ground = true } },
}
local function terrain(a, b) return TR.Path(ns.terrain, a, b, 220000) end
local out = {}
local only = os.getenv("ONLY")
for i, cs in ipairs(CASES) do
  local name, s1, s2 = cs[1], cs[2], cs[3]
  if not only or name:find(only) then
    local pa, pb = place(0, s1), place(0, s2)
    local za, zb = s1.z or zof(pa), s2.z or zof(pb)
    local t0 = os.clock()
    local p = Route(0, s1[1], s1[2], s2[1], s2[2], pa, pb)
    local dtOld = (os.clock() - t0) * 1000
    local t1 = os.clock()
    local q = WG.Path(0, s1[1], s1[2], za, s2[1], s2[2], zb, SWIMOFF)
    local dtNew = (os.clock() - t1) * 1000
    local q2t = os.clock()
    local q2 = WG.Path(0, s1[1], s1[2], za, s2[1], s2[2], zb, SWIMOFF)    -- warm (clusters decoded)
    local dtWarm = (os.clock() - q2t) * 1000
    print(string.format("%-30s OLD %s %6.0f ms | NEW %s %6.0f ms cold, %5.0f warm (cells %s, abstract %s, exp %d, decodes %d)",
      name, p and string.format("%5.0f yd %3d pts", Len(p), #p) or "  NO PATH     ", dtOld,
      q and string.format("%5.0f yd %3d pts", Len(q), #q) or "  NO PATH     ", dtNew, dtWarm,
      tostring(WG.stats.cells), tostring(WG.stats.abstract), WG.stats.exp or 0, WG.stats.decodes or 0))
    local s = {}
    for _, pt in ipairs(p or {}) do s[#s + 1] = string.format("[%.1f,%.1f,%s]", pt.x, pt.y, "null") end
    local s2 = {}
    for _, pt in ipairs(q or {}) do s2[#s2 + 1] = string.format("[%.1f,%.1f,%s]", pt.x, pt.y, pt.z and string.format("%.1f", pt.z) or "null") end
    out[#out + 1] = string.format('{"name": "%s", "za": %s, "zb": %s, "old": [%s], "new": [%s], "old_ms": %.1f, "new_ms": %.1f, "warm_ms": %.1f}',
      name, za and string.format("%.1f", za) or "null", zb and string.format("%.1f", zb) or "null", table.concat(s, ","), table.concat(s2, ","), dtOld, dtNew, dtWarm)
  end
end
if os.getenv("OUT") then local f = io.open(os.getenv("OUT"), "w") f:write(table.concat(out, "\n") .. "\n") f:close() end
