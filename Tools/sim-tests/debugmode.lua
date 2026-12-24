-- Debug mode (Debug.lua): MAPS=0,1 py h.py debugmode.lua
-- the switch, the locked commands' gate, the road reader against the searches' own, walls round a spot, and both
-- maps' drawing over stub frames
local WG, FL = ns.WalkGrid, ns.Floors
ns.db.walkGrid = true
strlower = string.lower
local made = {}
local function Frame(kind)
  local f = { kind = kind, shown = true, scripts = {} }
  setmetatable(f, { __index = function(_, k)
    if k == "Show" then return function(s) s.shown = true end end
    if k == "Hide" then return function(s) s.shown = false end end
    if k == "IsShown" or k == "IsVisible" then return function(s) return s.shown end end
    if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
    if k == "CreateLine" then return function() return Frame("Line") end end
    if k == "CreateTexture" or k == "CreateFontString" then return function() return Frame(k) end end
    if k == "SetStartPoint" then return function(s, _, _, x, y) s.x1, s.y1 = x, y end end
    if k == "SetEndPoint" then return function(s, _, _, x, y) s.x2, s.y2 = x, y end end
    if k == "SetAlpha" then return function(s, v) s.alpha = v end end
    if k == "SetThickness" then return function(s, v) s.th = v end end
    if k == "SetText" then return function(s, v) s.text = v end end
    if k == "GetCanvas" then return function(s) return s.canvas end end
    if k == "GetMapID" then return function(s) return s.map end end
    if k == "GetWidth" then return function(s) return s.w or 140 end end
    if k == "GetHeight" or k == "GetStringHeight" then return function(s) return s.h or 140 end end
    if k == "GetLeft" then return function() return 0 end end
    if k == "GetTop" then return function(s) return s.h or 140 end end
    if k == "GetFrameLevel" or k == "GetEffectiveScale" or k == "GetCanvasScale" then return function() return 1 end end
    if k == "GetFrameStrata" then return function() return "LOW" end end
    return type(k) == "string" and k:match("^[A-Z]") and function() end or nil
  end })
  made[#made + 1] = f
  return f
end
CreateFrame = function(kind) return Frame(kind) end
UIParent, GameTooltip, Minimap, WorldMapFrame = Frame(), Frame(), Frame(), Frame()
WorldMapFrame.map = 1; WorldMapFrame.canvas = Frame(); WorldMapFrame.ScrollContainer = Frame()
for _, f in ipairs({ WorldMapFrame.canvas, WorldMapFrame.ScrollContainer }) do f.w, f.h = 1002, 668 end
C_Minimap = { GetViewRadius = function() return 233 end }
GetPlayerFacing, GetCVar = function() return 1 end, function() return ROT or "0" end
UnitPosition = function() return 0, 0, 0 end
local clock = 100
GetTime = function() return clock end
C_Map.GetMapInfo = function() return { mapType = 3 } end
-- the map shown: a box of the world (north, south, west, east)
local BOX = { 1800, -1962.5, -1962.5, -7250 }            -- (Durotar)
local pc, pn, pw = 1, 1592, -4430
ns.Nav = { PlayerPos = function() return 1411, .5, .5 end, World = function() return pc, pn, pw end,
  MapPos = function(_, c, n, w) if c ~= pc then return nil end return (BOX[3] - w) / (BOX[3] - BOX[4]), (BOX[1] - n) / (BOX[1] - BOX[2]) end,
  StopLevel = function() return { name = "Doras" }, 1, 1676, -4313, nil, "known" end }
ns.MiniView = function(w) return w / 2 - 4, 0, 0 end
ns.MapArtLevel, ns.MakeMovable, ns.MapName = function() return 10 end, function() end, function() return "Orgrimmar" end
ns.Print, ns.Problem = function(...) print("  chat:", ...) end, function(...) error(...) end
loadf(ADDONDIR .. "/Data/Travel.lua")
loadf(ADDONDIR .. "/Debug.lua")
local D, driver, entry = ns.Debug, made[#made - 1], made[#made]
local function run(sec) local worst = 0 for _ = 1, sec * 60 do clock = clock + 1 / 60 if driver.shown then local t = os.clock() driver.scripts.OnUpdate(driver, 1 / 60) worst = max and 0 or math.max(worst, os.clock() - t) end end return worst * 1000 end
local function count(host) local n = 0 for _, f in ipairs(made) do if f.kind == "Line" and f.shown and f.x1 then n = n + 1 end end return n end

-- 1. the switch
assert(not D.On() and D.Locked("floor") and D.Locked("gate") and not D.Locked("report") and not D.Locked("status"))
local function clicksAt(...) local r for _, t in ipairs({ ... }) do r = D.LogoClick(1000 + t) end return r end
assert(not clicksAt(0, .2, .8, 1, 1.6) and not D.On(), "five clicks do nothing")
assert(clicksAt(1.8) and D.On(), "three double-clicks switch it on")
assert(not clicksAt(20, 21, 22, 23, 24, 25, 26) and D.On(), "slow clicks do nothing")
assert(not clicksAt(40, 40.2, 40.4, 45, 45.2, 45.4, 45.6) and D.On(), "a long break starts over")
assert(clicksAt(60, 61, 61.2, 61.8, 62, 62.6, 62.8) and not D.On(), "a stray click first is fine; off again")
D.Set(true)
assert(not D.Locked("floor"))

-- (a /reload keeps it, a login switches it off without a word)
local chat, said = ns.Print, 0
ns.Print = function() said = said + 1 end
entry.scripts.OnEvent(entry, "PLAYER_ENTERING_WORLD", false, true); assert(D.On() and driver.shown, "kept over a /reload")
entry.scripts.OnEvent(entry, "PLAYER_ENTERING_WORLD", true, false); assert(not D.On() and not driver.shown and said == 0, "off after a login")
ns.Print = chat
D.Set(true)

-- 2. roads read by themselves = the searches' own road flags
local cells, wrong = 0, 0
for _, o in ipairs({ { 1, 1592, -4430 }, { 1, 300, -4700 }, { 0, 2060, 260 }, { 0, -8900, 560 }, { 0, -4900, -950 } }) do
  local d = ns.walkgrid and ns.walkgrid[o[1]] or (WG.Has(o[1]) and ns.walkgrid[o[1]])
  for dr = -2, 2 do for dk = -2, 2 do
    local r, k = math.floor((d.N1 - o[2]) / 128) + dr, math.floor((d.W1 - o[3]) / 128) + dk
    local set = WG.RoadCells(o[1], r * d.WK + k) or {}
    for i = 0, 1023 do
      local x, y = d.N1 - (r * 32 + math.floor(i / 32) + .5) * 4, d.W1 - (k * 32 + i % 32 + .5) * 4
      local road = false
      for _, u in ipairs(WG.CellNodes(o[1], x, y)) do if WG.IsRoad(o[1], u) then road = true end end
      cells = cells + 1
      if road ~= (set[i] or false) then wrong = wrong + 1 end
    end
  end end
end
print("road cells checked", cells, "wrong", wrong)
assert(wrong == 0)
-- the rectangles cover exactly the set
local set = {} for i = 0, 1023 do if (i * 7919) % 5 < 2 then set[i] = true end end
local R, back, n = D.Rects(set, 32, 32), {}, 0
for i = 1, #R, 4 do for r = R[i], R[i + 2] do for c = R[i + 1], R[i + 3] do assert(not back[r * 32 + c]); back[r * 32 + c] = true end end end
for i = 0, 1023 do assert((set[i] or false) == (back[i] or false)) end

-- 3. walls round a spot
for _, o in ipairs({ { 1, 1592, -4430, nil, "Orgrimmar street" }, { 0, 2246, 290, nil, "Brill" }, { 0, 1568, 268, -43, "Undercity" }, { 1, 300, -4700, nil, "Razor Hill" } }) do
  local t = os.clock()
  local m = WG.Near(o[1], o[2], o[3], o[4], 80)
  local ms = (os.clock() - t) * 1000
  t = os.clock()
  local m2 = WG.Near(o[1], o[2], o[3], o[4], 80)
  local s = D.NearShapes(m2)
  local open, wall = 0, 0
  for _ in pairs(m.g) do open = open + 1 end
  print(("%s: %d of %d cells open, height %s, %s; bars: red %d, blue %d, walls %d; first %.1f ms, again %.1f ms"):format(o[5], open, m.n ^ 2,
    tostring(m.z), tostring(m.kind), #s.red / 5, #s.blue / 5, #s.walls / 5, ms, (os.clock() - t) * 1000))
  assert(open > 100 and open < m.n ^ 2)
end

local function Counts() for c = 0, 1 do local k = {} for _, p in ipairs(D.Points(c)) do k[p.kind] = (k[p.kind] or 0) + 1 end print("points", c, "lifts", k.lift, "climbs", k.climb, "stairs", k.stairs, "bridges", k.bridge, "docks", k.dock) end end
-- 4. drawing
for i, l in ipairs(D.LAYERS) do D.SetLayer(l.key, true) end
local function stage(name, sec) local w = run(sec) print(("%s: %d lines shown, worst frame %.1f ms"):format(name, count(), w)) return count() end
stage("map open, first 0.5 s", .5)
assert(D.ReadoutText():find("Your Level"))
local full = stage("after 6 s", 6)
assert(full > 200)
-- a road drawn on the zone map lies on a road cell
local checked, off = 0, 0
for _, f in ipairs(made) do
  if f.kind == "Line" and f.shown and f.th and f.x1 and f.y1 < 0 and f.x1 > 0 and checked < 400 and f.th < 10 then
    local X, Y = (f.x1 + f.x2) / 2 / 1002, -(f.y1 + f.y2) / 2 / 668
    local nn, ww = BOX[1] + (BOX[2] - BOX[1]) * Y, BOX[3] + (BOX[4] - BOX[3]) * X
    local hit = false
    for dx = -8, 8, 4 do for dy = -8, 8, 4 do for _, u in ipairs(WG.CellNodes(1, nn + dx, ww + dy)) do if WG.IsRoad(1, u) then hit = true end end end end
    checked = checked + 1
    if not hit then off = off + 1 end
  end
end
print("lines on the zone map checked against the road cells:", checked, "off the road (walls and minimap lines count too):", off)
pn = pn - 60; stage("walked 60 yd", 2)
ROT = "1"; stage("turning minimap", 1); ROT = "0"
BOX = { 17066, -17066, 17066, -17066 }; WorldMapFrame.map = 1414; stage("continent map", 40)
print((D.ReadoutText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
-- stairs by height: at the Undercity lifts' foot the doorsteps are all in the ruins above
do
  local function look(z)
    local mh = FL.MyHeight; FL.MyHeight = function() return z end
    run(2)
    local full, faded = 0, 0
    for _, f in ipairs(made) do if f.p and f.shown and f.p.kind == "stairs" and (f.p.n - pn) ^ 2 + (f.p.w - pw) ^ 2 < 90 ^ 2 then
      if D.Away(f.p) then faded = faded + 1; assert(D.Away(f.p) == (f.p.z > z and "above you" or "below you") and f.alpha == 0.3) else full = full + 1; assert(f.alpha == 1) end end end
    FL.MyHeight = mh
    return full, faded
  end
  local a, b, c0 = pn, pw, pc
  pc, pn, pw = 0, 1592, 294
  local f1, g1 = look(-41); print("stairs marks at the lift's foot: full", f1, "faded", g1); assert(f1 == 0 and g1 > 0)
  local f2, g2 = look(64); print("up in the ruins: full", f2, "faded", g2); assert(f2 > 0)
  local f3, g3 = look(nil); print("height not known: full", f3, "faded", g3); assert(f3 > 0 and g3 == 0)
  pc, pn, pw = c0, a, b; run(2)
end
WorldMapFrame.shown = false; stage("map closed", 1)
Counts(); ns.db.walkGrid = nil; WorldMapFrame.shown = true; BOX = { 1800, -1962.5, -1962.5, -7250 }; WorldMapFrame.map = 1; stage("Collision Routes off, zone map", 6)
Counts()
D.Set(false)
assert(count() == 0 and not driver.shown, "off: nothing left")
print("OK")
