-- memory of the walk grid alone: data strings loaded, then every cluster decoded
collectgarbage("collect")
local m0 = collectgarbage("count")
loadf(os.getenv("WGDATA") .. "/WalkGrid0.lua")
collectgarbage("collect")
local m1 = collectgarbage("count")
local WG = ns.WalkGrid
WG.Use(0)
local d = ns.walkgrid[0]
local t0 = os.clock()
for ci in pairs(d.c) do WG.Info(0) end
local n = 0
for ci in pairs(d.c) do
  local r, c = math.floor(ci / d.WK) * d.CL, (ci % d.WK) * d.CL
  WG.Cnt(r * d.WC + c); n = n + 1
end
local t1 = os.clock()
collectgarbage("collect")
local m2 = collectgarbage("count")
print(string.format("data strings: %.1f MB; all %d clusters decoded: +%.1f MB (%.2f s to decode all)", (m1 - m0) / 1024, n, (m2 - m1) / 1024, t1 - t0))
