local ADDON, ns = ...

-- Debug mode: hidden, off unless switched on. Three double-clicks in a row on the small logo in the corner of the
-- Options window (or the welcome window) switch it on or off; while it's on, Options has a Debug page with its
-- Turn Off button. It draws what the routing knows on both maps, shows a readout of floors and heights, and
-- allows the commands in D.COMMANDS. The How to Use page, the welcome window and /omw help don't mention any of it.
-- With it off nothing here runs. It stays on over a /reload only: every login starts with it off.
local D = {}
ns.Debug = D

local floor, sqrt, abs, min, max = math.floor, math.sqrt, math.abs, math.min, math.max
local TILE = 1600 / 3
local TOPO = 32 * TILE
local GROUND_CELL = TILE / 32         -- the ground grid's cells (Collision Routes off)

local BUDGET = 3                      -- ms a frame for reading data and building the drawings
local NEAR_YD, NEAR_YD_GROUND = 80, 125   -- how far round you walls and blocked ground are shown
local WORLD_MOST, MINI_MOST, MARK_MOST = 6000, 900, 400   -- lines and markers at most

D.LAYERS = {
    { key = "debugRoads", label = "Roads and Trails on Both Maps", tip = { "Every road and trail cell the routing knows, in orange.",
        "Collision Routes on: its 4-yard map. Off: the ground grid. Zoomed far out it fills in over some seconds." } },
    { key = "debugFloors", label = "Floors and Heights Readout", tip = { "A small window with your level and height, the levels at your spot, and the level of the stop you're heading to. Drag it to move it." } },
    { key = "debugPoints", label = "Route Points on Both Maps", tip = { "L = lift, C = climb too steep to walk, S = stairs or doorstep, B = bridge, D = dock, zeppelin platform or tram.",
        "Doorsteps show within 80 yards of you. An S that isn't near your height is faded. Points of one kind that touch are drawn as one. Hover on the world map for details." } },
    { key = "debugWalls", label = "Walls and Blocked Ground Around You", tip = { "Red ground: no way there on foot within 80 yards of you (another level counts too). Red lines: walls. Blue: water.",
        "Worked out again as you move." } },
}

-- The commands that only work in debug mode, listed on the Debug page (same form as ns.COMMANDS)
D.COMMANDS = {
    { "/omw floor [on | off | below | ways]", "Your building floor, floors in routes on or off, this map as underground, or the ways in and out last weighed." },
    { "/omw stairs [on | off]", "Following your height on stairs, ramps and towers." },
    { "/omw fall", "Your last jump or fall." },
    { "/omw grid [on | off]", "Collision Routes, and the last search." },
    { "/omw gate [record <name> | stop | clear <name> | here]", "Recorded ways in and out of places." },
    { "/omw why", "What is keeping your current stop open." },
    { "/omw arrow", "Where the compass aims, and why." },
    { "/omw ride", "What it makes of the ride you're on, or how the last one ended." },
    { "/omw travel why", "Explains the travel choice for this leg." },
    { "/omw probe [map | line | tracked | hooks]", "What the map, the drawing code and other add-ons report." },
}
local ONLY = { floor = true, floors = true, stairs = true, fall = true, grid = true, gate = true, gates = true, why = true,
    arrow = true, ride = true, probe = true }
-- does this command need debug mode, and is it off? (then /omw answers as for a command that doesn't exist)
function D.Locked(cmd) return ONLY[cmd] and not D.On() or false end

function D.On() return ns.db and ns.db.debug and true or false end
function D.Has(key) return D.On() and ns.db[key] and true or false end

----------------------------------------------------------------------
-- The switch
----------------------------------------------------------------------
local PAIR, BETWEEN = 0.5, 1.5        -- seconds: inside a double-click, and from one to the next
local clicks = {}
-- a click on the logo; true when it was the last of three double-clicks
function D.LogoClick(now)
    now = now or GetTime()
    local n = #clicks
    if n > 0 and now - clicks[n] > (n % 2 == 1 and PAIR or BETWEEN) then clicks = {} end
    clicks[#clicks + 1] = now
    if #clicks < 6 then return false end
    clicks = {}
    D.Set(not D.On())
    if D.On() and ns.OpenOptionsPage then ns.OpenOptionsPage("Debug") end
    return true
end

----------------------------------------------------------------------
-- Roads: the data in pieces ("chunks" of 32 x 32 cells), read when they're needed and kept
----------------------------------------------------------------------
local sources = {}
local function Source(c)
    local WG = ns.WalkGrid
    local fine = WG and WG.On() and WG.Has(c)
    local id = (fine and "w" or "g") .. c
    if sources[id] ~= nil then return sources[id] end
    local S
    if fine then
        local d = ns.walkgrid[c]
        S = { N1 = d.N1, W1 = d.W1, WK = d.WK, HK = d.HK, n = d.CL, cell = 4,
            has = function(k) return d.c[k] ~= nil end, read = function(k) return WG.RoadCells(c, k) end }
    else
        local TR, grid = ns.Terrain, ns.terrain and ns.terrain[c]
        if not (TR and grid) then sources[id] = false return false end
        if TR.SetRoadLinks and ns.roadLinks then TR.SetRoadLinks(grid, ns.roadLinks[c]) end
        if TR.UseBridgeData then TR.UseBridgeData(grid, c) end
        S = { N1 = TOPO, W1 = TOPO, WK = 64, HK = 64, n = 32, cell = GROUND_CELL, grid = grid,
            has = function(k) return grid[k] ~= nil end,
            read = function(k)
                local out, any = {}, false
                local r0, c0 = floor(k / 64) * 32, k % 64 * 32
                for i = 0, 1023 do
                    local _, _, road = TR.Info(grid, r0 + floor(i / 32), c0 + i % 32)
                    if road then out[i], any = true, true end
                end
                return any and out or nil
            end }
    end
    S.id, S.c, S.yd, S.rects = id, c, S.n * S.cell, {}
    sources[id] = S
    return S
end

-- cells in a set as few rectangles: { row, col, last row, last col, ... }, none more than 3 cells both ways (they're
-- drawn as thick lines, and those are cut off at the minimap's edge by their middle)
local function Rects(set, rows, cols)
    local used, out = {}, {}
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local i = r * cols + c
            if set[i] and not used[i] then
                local c2, r2 = c, r
                while c2 + 1 < cols and set[r * cols + c2 + 1] and not used[r * cols + c2 + 1] do c2 = c2 + 1 end
                local last = c2 - c < 3 and rows - 1 or min(rows - 1, r + 2)
                while r2 < last do
                    local all = true
                    for k = c, c2 do
                        local j = (r2 + 1) * cols + k
                        if not set[j] or used[j] then all = false break end
                    end
                    if not all then break end
                    r2 = r2 + 1
                end
                for y = r, r2 do for x = c, c2 do used[y * cols + x] = true end end
                local n = #out
                out[n + 1], out[n + 2], out[n + 3], out[n + 4] = r, c, r2, c2
            end
        end
    end
    return out
end
D.Rects = Rects

-- a chunk's roads as rectangles, in blocks of B x B cells (B = 1, 2, 4 ... 32: coarser on a zoomed-out map)
local function RoadRects(S, key, B)
    local by = S.rects[B]
    if not by then by = {}; S.rects[B] = by end
    if by[key] ~= nil then return by[key] end
    local set = S.read(key)
    if set and B > 1 then
        local m, big = S.n / B, {}
        for i in pairs(set) do big[floor(floor(i / S.n) / B) * m + floor(i % S.n / B)] = true end
        set = big
    end
    by[key] = set and Rects(set, S.n / B, S.n / B) or false
    return by[key]
end

-- a rectangle of cells (size yards each, the grid's north-west corner at N, W) as a thick line: its two ends and width
local function Bar(N, W, size, r, c, r2, c2)
    local n1, n2, w1, w2 = N - r * size, N - (r2 + 1) * size, W - c * size, W - (c2 + 1) * size
    if c2 - c >= r2 - r then return (n1 + n2) / 2, w1, (n1 + n2) / 2, w2, n1 - n2 end
    return n1, (w1 + w2) / 2, n2, (w1 + w2) / 2, w1 - w2
end

----------------------------------------------------------------------
-- Points: lifts, climbs, stairs, bridges, docks
----------------------------------------------------------------------
local KINDS = {
    lift = { "L", 0.2, 0.9, 1 }, climb = { "C", 1, 0.45, 0.1 }, stairs = { "S", 1, 0.85, 0.1 },
    bridge = { "B", 0.4, 0.9, 0.3 }, dock = { "D", 0.45, 0.6, 1 },
}
local APART = { lift = 12, climb = 12, stairs = 8, bridge = 40, dock = 5 }   -- closer than this (yards): one point
-- a list that takes a point unless one of its kind is that close (and, with heights, on that level): add(kind, n, w, text, z)
local function PointList()
    local list, hash = {}, {}
    return list, function(kind, n, w, text, z)
        local a = APART[kind]
        local r, k = floor(n / a), floor(w / a)
        for i = -1, 1 do
            for j = -1, 1 do
                for _, p in ipairs(hash[kind .. (r + i) .. "/" .. (k + j)] or {}) do
                    if (p.n - n) ^ 2 + (p.w - w) ^ 2 < a * a and (not z or abs(p.z - z) <= 3) then return end
                end
            end
        end
        local p = { kind = kind, n = n, w = w, text = text, z = z }
        local key = kind .. r .. "/" .. k
        hash[key] = hash[key] or {}
        table.insert(hash[key], p)
        list[#list + 1] = p
    end
end

local points = {}
local function Points(c)
    local WG = ns.WalkGrid
    local fine = WG and WG.On() and WG.Has(c)
    local id = (fine and "w" or "g") .. c
    if points[id] then return points[id] end
    local list, add = PointList()
    if fine then
        local d = ns.walkgrid[c]
        local climb = {}
        for _, u in ipairs(d.climb or {}) do climb[u] = true end
        local L = d.lifts or {}
        for i = 1, #L - 1, 2 do
            local steep = climb[L[i]] or climb[L[i + 1]]
            for e = 0, 1 do
                local cell = floor(L[i + e] / 8)
                add(steep and "climb" or "lift", d.N1 - (floor(cell / d.WC) + 0.5) * 4, d.W1 - (cell % d.WC + 0.5) * 4,
                    steep and "Climb Too Steep to Walk" or "Lift")
            end
        end
    end
    for _, a in ipairs(ns.floors and ns.floors[c] or {}) do
        for _, o in ipairs({ { a.lifts, "lift", "Lift" }, { a.st, "stairs", "Steep Stairs" } }) do
            local L = o[1] or {}
            for i = 1, #L - 2, 3 do
                add(o[2], a.n - (L[i] + 0.5) * 2, a.w - (L[i + 1] + 0.5) * 2, o[3],
                    o[2] == "stairs" and L[i + 2] or nil)
            end
        end
    end
    -- (the ground grid's spans hold every deck, big props too: all of them with Collision Routes off, which walks
    -- them, else only the bridges a road goes over)
    local s = ns.bridgeSpans and ns.bridgeSpans[c] or ""
    for i = 1, #s - 10, 11 do
        local a1, a2, a3, a4, b1, b2, b3, b4, lo, hi, road = s:byte(i, i + 10)
        local a, b = a1 + a2 * 256 + a3 * 65536 + a4 * 16777216, b1 + b2 * 256 + b3 * 65536 + b4 * 16777216
        local r = (floor(a / 2048) + floor(b / 2048) + 1) / 2
        local k = (a % 2048 + b % 2048 + 1) / 2
        if road % 2 == 1 or not fine then
            add("bridge", TOPO - r * GROUND_CELL, TOPO - k * GROUND_CELL, ("Bridge, %.0f yd"):format((lo + hi * 256) / 10))
        end
    end
    local T = ns.travel or {}
    for _, ship in ipairs(T.ships or {}) do
        for _, st in ipairs(ship.stops) do
            if st.c == c then add("dock", st.x, st.y, (ship.k == "boat" and "Boat Dock, " or "Zeppelin Platform, ") .. tostring(st.n)) end
        end
    end
    for _, e in ipairs(T.tram and { T.tram.a, T.tram.b } or {}) do
        if e.c == c then add("dock", e.x, e.y, tostring(e.n)) end
    end
    points[id] = list
    return list
end
D.Points = Points

-- doorsteps and stairs near you: where a building's floor meets the ground (from the floor data)
local function DoorsNear(c, n, w, pause)
    local list, add = PointList()
    local FL, Y = ns.Floors, NEAR_YD
    for _, a in ipairs(ns.floors and ns.floors[c] or {}) do
        if n <= a.n + Y and n >= a.n - a.h * 2 - Y and w <= a.w + Y and w >= a.w - a.wd * 2 - Y then
            local cells = FL.Cells(a, pause)
            for r = max(0, floor((a.n - n - Y) / 2)), min(a.h - 1, floor((a.n - n + Y) / 2)) do
                for k = max(0, floor((a.w - w - Y) / 2)), min(a.wd - 1, floor((a.w - w + Y) / 2)) do
                    local e = cells[r * a.wd + k]
                    for j = 1, e and #e or 0 do
                        if e.door[j] then
                            add("stairs", a.n - (r + 0.5) * 2, a.w - (k + 0.5) * 2, "Stairs or Doorstep", e[j])
                        end
                    end
                end
                pause()
            end
        end
    end
    return list
end

----------------------------------------------------------------------
-- Walls and blocked ground round you, as bars: near = { red, blue, walls (lists of n1, w1, n2, w2, width) }
----------------------------------------------------------------------
local function GroundNear(c, x, y)
    local S = Source(c)
    local TR = ns.Terrain
    if not (S and S.grid) then return nil end
    local k = floor(NEAR_YD_GROUND / GROUND_CELL)
    local n = 2 * k + 1
    local r0, c0 = TR.Cell(x, y)
    r0, c0 = r0 - k, c0 - k
    local out = { N = TOPO - r0 * GROUND_CELL, W = TOPO - c0 * GROUND_CELL, size = GROUND_CELL, n = n, g = {}, v = {}, h = {} }
    for i = 0, n * n - 1 do
        local conn, wet = TR.Info(S.grid, r0 + floor(i / n), c0 + i % n)
        if conn ~= 0 then
            out.g[i] = wet and 2 or 1
            if i % n < n - 1 and conn % 8 < 4 then out.v[i] = true end        -- (no link east)
            if conn % 32 < 16 then out.h[i] = true end                         -- (no link south)
        end
    end
    for i = 0, n * n - 1 do
        if not out.g[i + 1] then out.v[i] = nil end
        if not out.g[i + n] then out.h[i] = nil end
    end
    return out
end

local function NearShapes(m)
    local out = { red = {}, blue = {}, walls = {}, z = m.z, kind = m.kind, loose = m.loose }
    local n, size = m.n, m.size
    local function put(list, ...)
        local k = #list
        for i = 1, 5 do list[k + i] = (select(i, ...)) end
    end
    local red, blue = {}, {}
    for i = 0, n * n - 1 do
        if not m.g[i] then red[i] = true elseif m.g[i] == 2 then blue[i] = true end
    end
    for _, o in ipairs({ { red, out.red }, { blue, out.blue } }) do
        local R = Rects(o[1], n, n)
        for i = 1, #R, 4 do put(o[2], Bar(m.N, m.W, size, R[i], R[i + 1], R[i + 2], R[i + 3])) end
    end
    -- (walls in one line are joined)
    for a = 0, n - 1 do
        local v0, h0
        for b = 0, n do
            local v = b < n and m.v[b * n + a]
            if v and not v0 then v0 = b
            elseif not v and v0 then
                local w = m.W - (a + 1) * size
                put(out.walls, m.N - v0 * size, w, m.N - b * size, w, 0)
                v0 = nil
            end
            local h = b < n and m.h[a * n + b]
            if h and not h0 then h0 = b
            elseif not h and h0 then
                local nn = m.N - (a + 1) * size
                put(out.walls, nn, m.W - h0 * size, nn, m.W - b * size, 0)
                h0 = nil
            end
        end
    end
    return out
end
D.NearShapes = NearShapes

----------------------------------------------------------------------
-- Work done in slices: one job of each kind, BUDGET ms a frame between them
----------------------------------------------------------------------
local jobs, sliceStart = {}, 0
local function Pause()
    if debugprofilestop() - sliceStart > BUDGET then coroutine.yield() end
end
local function Start(name, fn) jobs[name] = coroutine.create(fn) end
local function RunJobs()
    sliceStart = debugprofilestop()
    for _, name in ipairs({ "near", "doors", "world" }) do
        local co = jobs[name]
        if co and debugprofilestop() - sliceStart <= BUDGET then
            local ok, err = coroutine.resume(co)
            if not ok and not D.failed then
                D.failed = true
                ns.Problem("problem in debug mode (" .. name .. "): " .. tostring(err))
            end
            if coroutine.status(co) == "dead" and jobs[name] == co then jobs[name] = nil end
        end
    end
end

----------------------------------------------------------------------
-- Drawing
----------------------------------------------------------------------
local ROAD, RED, BLUE, WALL = { 1, 0.55, 0.05, 0.6 }, { 1, 0.1, 0.1, 0.28 }, { 0.2, 0.5, 1, 0.35 }, { 1, 0.15, 0.15, 0.95 }
local function Pool(sub) return { n = 0, sub = sub } end
local function Line(host, pool, rel, point, x1, y1, x2, y2, th, col)
    pool.n = pool.n + 1
    local l = pool[pool.n]
    if not l then
        l = host:CreateLine(nil, "ARTWORK")
        l:SetDrawLayer("ARTWORK", pool.sub)
        l:SetColorTexture(col[1], col[2], col[3], col[4])
        pool[pool.n] = l
    end
    l:SetThickness(th)
    l:SetStartPoint(point, rel, x1, y1)
    l:SetEndPoint(point, rel, x2, y2)
    l:Show()
end
-- hides the pool's lines (or markers) that weren't used this time
local function Done(pool)
    for i = pool.n + 1, pool.most or 0 do pool[i]:Hide() end
    pool.most = pool.n
end
local function Clear(pool)
    pool.most = max(pool.most or 0, pool.n)
    pool.n = 0
    Done(pool)
end

local me = {}                        -- where you are: c, n, w, z (your height, nil = not known)

-- a point with a height (stairs) that isn't on your level: "above you" or "below you"; nil: near it, or not known
local LEVEL = 5
local function Away(p)
    local d = p.z and me.z and p.z - me.z
    return d and abs(d) > LEVEL and (d > 0 and "above you" or "below you") or nil
end
D.Away = Away

local function Mark(host, pool, rel, point, x, y, size, p, hover)
    pool.n = pool.n + 1
    local f = pool[pool.n]
    if not f then
        f = CreateFrame("Frame", nil, host)
        f.navkit = true
        f.bg = f:CreateTexture(nil, "ARTWORK")
        f.bg:SetAllPoints()
        f.t = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        f.t:SetPoint("CENTER")
        f.t:SetTextColor(0, 0, 0)
        f.t:SetShadowOffset(0, 0)
        -- (a click goes through to the map; only where the client can do that is there a tooltip)
        if hover and f.SetMouseClickEnabled then
            f:EnableMouse(true)
            f:SetMouseClickEnabled(false)
            f:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:SetText(self.p.text)
                if self.p.z then
                    local away = Away(self.p)
                    GameTooltip:AddLine(("Height %.1f"):format(self.p.z)
                        .. (away and (", %.0f yd %s"):format(abs(self.p.z - me.z), away) or ""), 1, 1, 1)
                end
                GameTooltip:AddLine(("World: %.0f, %.0f"):format(self.p.n, self.p.w), 1, 1, 1)
                GameTooltip:Show()
            end)
            f:SetScript("OnLeave", function() GameTooltip:Hide() end)
        else
            f:EnableMouse(false)
        end
        pool[pool.n] = f
    end
    f.p = p
    local k = KINDS[p.kind]
    -- (12 units big and scaled, so the letter keeps its size)
    f:SetSize(12, 12)
    f:SetScale(size / 12)
    f.bg:SetColorTexture(k[2], k[3], k[4], 0.9)
    f.t:SetText(k[1])
    f:SetAlpha(Away(p) and 0.3 or 1)
    f:ClearAllPoints()
    f:SetPoint("CENTER", rel, point, x * 12 / size, y * 12 / size)
    f:Show()
end

local near, doors = nil, nil         -- what the jobs found last

-- World map -----------------------------------------------------------
local W = { roads = Pool(-6), red = Pool(-5), blue = Pool(-5), walls = Pool(-4), marks = {} }
W.marks.n = 0
local function Stitched()
    local om = OpenMapAPI
    return om and om.IsStitched and om.IsStitched() and om.CanvasFromWorldPos and true or false
end
-- world yards of continent c to the canvas (0..1): x = x0 + xn * north + xw * west, y the same way; nil: not on this map
local function Affine(c)
    local host = WorldMapFrame:GetMapID()
    if not host then return nil end
    local f = ns.WorldToCanvas
    if not Stitched() then
        local info = C_Map.GetMapInfo(host)
        if not info or (info.mapType or 0) < 2 then return nil end           -- (both continents on one map)
        f = function(...) return ns.Nav.MapPos(host, ...) end
    end
    local x0, y0 = f(c, 0, 0)
    local x1, y1 = f(c, 1000, 0)
    local x2, y2 = f(c, 0, 1000)
    if not (x0 and y0 and x1 and y1 and x2 and y2) then return nil end
    local A = { x0 = x0, y0 = y0, xn = (x1 - x0) / 1000, yn = (y1 - y0) / 1000, xw = (x2 - x0) / 1000, yw = (y2 - y0) / 1000 }
    A.det = A.xn * A.yw - A.xw * A.yn
    return abs(A.det) > 1e-16 and A or nil
end
local function Inverse(A, x, y)
    local dx, dy = x - A.x0, y - A.y0
    return (dx * A.yw - dy * A.xw) / A.det, (dy * A.xn - dx * A.yn) / A.det
end
-- the part of the canvas on screen (0..1 each way)
local function Shown(canvas)
    local sc = WorldMapFrame.ScrollContainer
    if not (sc and sc.GetLeft and sc:GetLeft() and canvas:GetLeft()) then return 0, 0, 1, 1 end
    local s, k = sc:GetEffectiveScale(), canvas:GetEffectiveScale()
    local w, h = canvas:GetWidth() * k, canvas:GetHeight() * k
    local x, y = (sc:GetLeft() * s - canvas:GetLeft() * k) / w, (canvas:GetTop() * k - sc:GetTop() * s) / h
    return max(0, x), max(0, y), min(1, x + sc:GetWidth() * s / w), min(1, y + sc:GetHeight() * s / h)
end

local function HideWorld()
    jobs.world, W.sig = nil, nil
    for _, k in ipairs({ "roads", "red", "blue", "walls", "marks" }) do Clear(W[k]) end
end

local function UpdateWorld()
    local canvas = WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetCanvas()
    if not canvas then
        if W.sig then HideWorld() end
        return
    end
    if not W.host then
        W.host = CreateFrame("Frame", nil, canvas)
        W.host:SetAllPoints(canvas)
        W.host.navkit = true
    end
    local top = ns.MapArtLevel and ns.MapArtLevel(canvas) or canvas:GetFrameLevel()
    W.host:SetFrameLevel(min(top + 3, 9989))                 -- (under the route's line)
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    local sc = WorldMapFrame.ScrollContainer
    local scale = sc and sc.GetCanvasScale and sc:GetCanvasScale() or 1
    if not (scale and scale > 0) then scale = 1 end
    local maps, sig = {}, tostring(WorldMapFrame:GetMapID()) .. tostring(Stitched()) .. floor(cw)
    for c = 0, 1 do
        local A = Affine(c)
        if A then
            A.c, A.px = c, sqrt((A.xw * cw) ^ 2 + (A.yw * ch) ^ 2)               -- (canvas units a yard)
            maps[#maps + 1] = A
            sig = sig .. ("/%d %.5f %.5f"):format(c, A.x0, A.y0)
        end
    end
    local function at(A, n, w) return A.x0 + A.xn * n + A.xw * w, A.y0 + A.yn * n + A.yw * w end
    local function bar(A, pool, col, n1, w1, n2, w2, th, least)
        local x1, y1 = at(A, n1, w1)
        local x2, y2 = at(A, n2, w2)
        local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
        if mx < 0 or my < 0 or mx > 1 or my > 1 then return end
        Line(W.host, pool, canvas, "TOPLEFT", x1 * cw, -y1 * ch, x2 * cw, -y2 * ch, max(th * A.px, (least or 1.5) / scale), col)
    end
    local vx1, vy1, vx2, vy2 = Shown(canvas)
    if W.sig ~= sig then HideWorld(); W.sig, W.built, W.nearAt, W.markAt = sig, nil, nil, nil end

    -- roads: built again when the view leaves what is built, or the zoom wants other blocks
    if not D.Has("debugRoads") then
        if W.built then jobs.world = nil; Clear(W.roads); W.built = nil end
    else
        local want = {}
        for _, A in ipairs(maps) do
            local S = Source(A.c)
            if S then
                local B = 1
                while B < S.n and B * S.cell * A.px * scale < 2 do B = B * 2 end
                local n1, w1 = Inverse(A, vx1, vy1)
                local n2, w2 = Inverse(A, vx2, vy2)
                local function range(more)
                    local dn, dw = abs(n1 - n2) * more, abs(w1 - w2) * more
                    return max(0, floor((S.N1 - max(n1, n2) - dn) / S.yd)), min(S.HK - 1, floor((S.N1 - min(n1, n2) + dn) / S.yd)),
                        max(0, floor((S.W1 - max(w1, w2) - dw) / S.yd)), min(S.WK - 1, floor((S.W1 - min(w1, w2) + dw) / S.yd))
                end
                want[#want + 1] = { S = S, A = A, B = B, need = { range(0) }, get = { range(0.3) } }
            end
        end
        local fits = W.built and #W.built == #want
        for i, o in ipairs(fits and want or {}) do
            local b = W.built[i]
            local p, q = o.need, b.get
            if b.S ~= o.S or b.B ~= o.B or p[1] < q[1] or p[2] > q[2] or p[3] < q[3] or p[4] > q[4] then fits = false end
        end
        if not fits then
            W.built = want
            W.roads.most = max(W.roads.most or 0, W.roads.n)
            W.roads.n = 0
            local all, done = 0, 0
            for _, o in ipairs(want) do all = all + max(0, o.get[2] - o.get[1] + 1) end
            W.full = nil
            Start("world", function()
                for _, o in ipairs(want) do
                    local S = o.S
                    for r = o.get[1], o.get[2] do
                        for k = o.get[3], o.get[4] do
                            local key = r * S.WK + k
                            if S.has(key) then
                                local R = RoadRects(S, key, o.B)
                                for i = 1, R and #R or 0, 4 do
                                    if W.roads.n >= WORLD_MOST then W.full = true break end
                                    bar(o.A, W.roads, ROAD, Bar(S.N1 - r * S.yd, S.W1 - k * S.yd, S.cell * o.B, R[i], R[i + 1], R[i + 2], R[i + 3]))
                                end
                                Pause()
                            end
                        end
                        done = done + 1
                        W.part = done / all
                    end
                end
                Done(W.roads)
                W.part = nil
            end)
        end
    end

    -- walls and blocked ground (only when they, the map or the zoom changed)
    local shapes = D.Has("debugWalls") and near or nil
    if W.nearAt ~= shapes or W.nearScale ~= scale then
        W.nearAt, W.nearScale = shapes, scale
        for _, o in ipairs({ { "red", RED, 0 }, { "blue", BLUE, 0 }, { "walls", WALL, 1.5 } }) do
            local pool = W[o[1]]
            pool.most = max(pool.most or 0, pool.n)
            pool.n = 0
            for _, A in ipairs(shapes and maps or {}) do
                if A.c == shapes.c then
                    local L = shapes[o[1]]
                    for i = 1, #L, 5 do bar(A, pool, o[2], L[i], L[i + 1], L[i + 2], L[i + 3], L[i + 4], o[3]) end
                end
            end
            Done(pool)
        end
    end

    -- points: one of a kind for each bit of screen
    local on = D.Has("debugPoints")
    local key = on and ("%s %.4f %.4f %.4f %.4f %s"):format(scale, vx1, vy1, vx2, vy2, tostring(me.z and floor(me.z))) or "off"
    if W.markAt ~= key or W.markDoors ~= doors then
        W.markAt, W.markDoors = key, doors
        local pool = W.marks
        pool.most = max(pool.most or 0, pool.n)
        pool.n = 0
        local size, taken = 13 / scale, {}
        -- (the faded ones last: they don't take the place of one on your level)
        for pass = 1, 2 do
        for _, A in ipairs(on and maps or {}) do
            for _, list in ipairs({ Points(A.c), doors and doors.c == A.c and doors or {} }) do
                for _, p in ipairs(list) do
                    local x, y = at(A, p.n, p.w)
                    if (Away(p) ~= nil) == (pass == 2) and x >= vx1 and x <= vx2 and y >= vy1 and y <= vy2 and pool.n < MARK_MOST then
                        local cell = p.kind .. floor(x * cw / size) .. "/" .. floor(y * ch / size)
                        if not taken[cell] then
                            taken[cell] = true
                            Mark(W.host, pool, canvas, "TOPLEFT", x * cw, -y * ch, size, p, true)
                        end
                    end
                end
            end
        end
        end
        Done(pool)
    end
end

-- Minimap -------------------------------------------------------------
local M = { roads = Pool(-6), red = Pool(-5), blue = Pool(-5), walls = Pool(-4), marks = {} }
M.marks.n = 0
local function HideMini()
    if not M.at then return end
    M.at = nil
    for _, k in ipairs({ "roads", "red", "blue", "walls", "marks" }) do Clear(M[k]) end
end
local function ViewRadius()
    if C_Minimap and C_Minimap.GetViewRadius then
        local ok, r = pcall(C_Minimap.GetViewRadius)
        if ok and type(r) == "number" and r > 0 then return r end
    end
    local Z = { [0] = 466.67, [1] = 400, [2] = 333.33, [3] = 266.67, [4] = 200, [5] = 133.33 }
    return (Z[Minimap:GetZoom() or 0] or 400) / 2
end
-- the part of a line inside a circle round 0, 0 (nil: none)
local function Clip(x1, y1, x2, y2, R)
    local dx, dy = x2 - x1, y2 - y1
    local a = dx * dx + dy * dy
    if a <= 0 then return nil end
    local b, c = x1 * dx + y1 * dy, x1 * x1 + y1 * y1 - R * R
    local q = b * b - a * c
    if q <= 0 then return nil end
    q = sqrt(q)
    local s, e = max(0, (-b - q) / a), min(1, (-b + q) / a)
    if s >= e then return nil end
    return x1 + dx * s, y1 + dy * s, x1 + dx * e, y1 + dy * e
end
D.Clip = Clip

local function UpdateMini()
    local w = Minimap and Minimap:IsVisible() and Minimap:GetWidth()
    if not (type(w) == "number" and w >= 4 and me.c and ns.MiniView
        and (D.Has("debugRoads") or D.Has("debugWalls") or D.Has("debugPoints"))) then
        HideMini()
        return
    end
    if not M.host then
        M.host = CreateFrame("Frame", nil, Minimap:GetParent() or UIParent)
        M.host:SetAllPoints(Minimap)
        M.host.navkit = true
    end
    M.host:SetFrameStrata(Minimap:GetFrameStrata())
    M.host:SetFrameLevel(Minimap:GetFrameLevel() + 4)          -- (under the route's line)
    local radius, ox, oy = ns.MiniView(w)
    local px = (w / 2) / ViewRadius()
    local facing = GetPlayerFacing and GetPlayerFacing() or 0
    if issecretvalue and issecretvalue(facing) then facing = 0 end
    facing = GetCVar and GetCVar("rotateMinimap") == "1" and facing or 0
    -- (nothing moved or changed: leave it as it is)
    local a = M.at
    local layers = (D.Has("debugRoads") and "r" or "") .. (D.Has("debugWalls") and "w" or "") .. (D.Has("debugPoints") and "p" or "")
    if a and not M.more and a.c == me.c and abs(a.n - me.n) < 0.3 and abs(a.w - me.w) < 0.3 and abs(a.f - facing) < 0.01
        and a.px == px and a.r == radius and a.ox == ox and a.oy == oy and a.near == near and a.doors == doors and a.z == (me.z and floor(me.z)) and a.layers == layers then return end
    M.at = { c = me.c, n = me.n, w = me.w, f = facing, px = px, r = radius, ox = ox, oy = oy, near = near, doors = doors, layers = layers, z = me.z and floor(me.z) }
    local cf, sf = math.cos(facing), math.sin(facing)
    local function proj(n, ww)
        local east, north = me.w - ww, n - me.n
        return (east * cf + north * sf) * px - ox, (north * cf - east * sf) * px - oy
    end
    local function bar(pool, col, n1, w1, n2, w2, th, least)
        if pool.n >= MINI_MOST then return end
        local x1, y1 = proj(n1, w1)
        local x2, y2 = proj(n2, w2)
        x1, y1, x2, y2 = Clip(x1, y1, x2, y2, radius)
        if x1 then Line(M.host, pool, Minimap, "CENTER", x1 + ox, y1 + oy, x2 + ox, y2 + oy, max(th * px, least or 1.5), col) end
    end
    for _, k in ipairs({ "roads", "red", "blue", "walls", "marks" }) do
        M[k].most = max(M[k].most or 0, M[k].n)
        M[k].n = 0
    end
    M.more = nil
    local S = D.Has("debugRoads") and Source(me.c)
    if S then
        local yd = (radius + sqrt(ox * ox + oy * oy)) / px
        local t0 = debugprofilestop()
        for r = max(0, floor((S.N1 - me.n - yd) / S.yd)), min(S.HK - 1, floor((S.N1 - me.n + yd) / S.yd)) do
            for k = max(0, floor((S.W1 - me.w - yd) / S.yd)), min(S.WK - 1, floor((S.W1 - me.w + yd) / S.yd)) do
                local key = r * S.WK + k
                local got = S.rects[1] and S.rects[1][key]
                if got == nil and S.has(key) then
                    if debugprofilestop() - t0 < BUDGET then got = RoadRects(S, key, 1) else M.more = true end
                end
                for i = 1, got and #got or 0, 4 do
                    bar(M.roads, ROAD, Bar(S.N1 - r * S.yd, S.W1 - k * S.yd, S.cell, got[i], got[i + 1], got[i + 2], got[i + 3]))
                end
            end
        end
    end
    if D.Has("debugWalls") and near and near.c == me.c then
        for _, o in ipairs({ { "red", RED, 0 }, { "blue", BLUE, 0 }, { "walls", WALL, 1.5 } }) do
            local L = near[o[1]]
            for i = 1, #L, 5 do bar(M[o[1]], o[2], L[i], L[i + 1], L[i + 2], L[i + 3], L[i + 4], o[3]) end
        end
    end
    if D.Has("debugPoints") then
        local taken = {}
        for pass = 1, 2 do
        for _, list in ipairs({ Points(me.c), doors and doors.c == me.c and doors or {} }) do
            for _, p in ipairs(list) do
                local x, y = proj(p.n, p.w)
                local cell = p.z and floor(p.n / 8) .. "/" .. floor(p.w / 8)
                if (Away(p) ~= nil) == (pass == 2) and x * x + y * y < (radius - 4) ^ 2 and M.marks.n < MARK_MOST
                    and not (cell and taken[cell]) then
                    if cell then taken[cell] = true end
                    Mark(M.host, M.marks, Minimap, "CENTER", x + ox, y + oy, 11, p)
                end
            end
        end
        end
    end
    for _, k in ipairs({ "roads", "red", "blue", "walls", "marks" }) do Done(M[k]) end
end

----------------------------------------------------------------------
-- The readout
----------------------------------------------------------------------
local read
local stopAt, stopLines = 0, {}
local function Num(z) return z and ("%.1f"):format(z) or "?" end
local HOW = { known = "known", guess = "a guess", pick = "picked by you", met = "from meeting them", none = "one level here", travel = "a travel stop" }

function D.ReadoutText()
    local FL, out = ns.Floors, {}
    local function add(name, text) out[#out + 1] = "|cffffd100" .. name .. ":|r " .. text end
    if not me.c then return "Your position can't be read here." end
    add("Map", ("%s (%s)"):format(ns.MapName and ns.MapName(me.map) or "?", tostring(me.map)))
    add("World", ("%d: %.1f, %.1f"):format(me.c, me.n, me.w))
    local p = FL.Current()
    local cell = p and p.a and FL.Cells(p.a)[p.r * p.a.wd + p.col]
    local kind, name = nil, nil
    if cell then kind, name = FL.Story(p.a, cell.bk and cell.bk[p.f]) end
    add("Your Level", (p and ("floor at " .. Num(p.z)) or "the ground") .. (kind and (", " .. kind .. (name and (": " .. name) or "")) or "")
        .. (FL.Unknown() and " (not sure)" or ""))
    local mine = FL.MyHeight()
    local ok, _, _, uz = pcall(UnitPosition, "player")
    if not ok or type(uz) ~= "number" or (issecretvalue and issecretvalue(uz)) or uz == 0 then uz = nil end
    add("Your Height", (mine and (Num(mine) .. (p and " (floor)" or " (route line)")) or "not known") .. (uz and ("; the game says " .. Num(uz)) or ""))
    local a, r, col = FL.At(me.c, me.n, me.w)
    local e = a and FL.Cells(a)[r * a.wd + col]
    local zs = {}
    for j = 1, e and #e or 0 do zs[j] = Num(e[j]) .. (e.door[j] and " (door)" or "") .. (e.iso[j] and " (lift or portal)" or "") end
    if not e or e.free then table.insert(zs, 1, "ground") end
    add("Levels Here", table.concat(zs, ", "))
    local WG = ns.WalkGrid
    if WG and WG.On() and WG.Has(me.c) then
        local gz, wet = WG.MainZs(me.c, me.n, me.w)
        for i = 1, #gz do gz[i] = Num(gz[i]) .. (wet[i] and " (water)" or "") end
        add("Collision Routes Here", #gz > 0 and table.concat(gz, ", ") or "one level or none")
    end
    -- (the stop's level is looked up at most every 2 seconds)
    local now = GetTime()
    if now - stopAt > 2 then
        stopAt, stopLines = now, {}
        local good, t, c, n, w, place, how = pcall(ns.Nav.StopLevel)
        if good and t then
            stopLines[1] = { "Stop", ns.OneLine and ns.OneLine(t.name or "?") or tostring(t.name) }
            local z = place and (place.z or (function()
                local f = place.a and FL.Cells(place.a)[place.r * place.a.wd + place.col]
                return f and f[place.f]
            end)())
            stopLines[2] = { "Stop's Level", not c and "no known place" or ((z and ("floor at " .. Num(z)) or "the ground")
                .. (how and (", " .. (HOW[how] or tostring(how))) or "")) }
            if z and mine then stopLines[3] = { "Height to Go", ("%+.1f"):format(z - mine) } end
        else
            stopLines[1] = { "Stop", good and "no trip" or ("problem: " .. tostring(t)) }
        end
    end
    for _, l in ipairs(stopLines) do add(l[1], l[2]) end
    if D.Has("debugWalls") and near and near.loose then add("Walls", "no known ground under you, so every known cell counts as open") end
    if W.part then add("Roads on the World Map", ("%d%% read"):format(floor(W.part * 100)))
    elseif W.full and W.built then add("Roads on the World Map", "too many to draw: zoom in") end
    return table.concat(out, "\n")
end

local function UpdateReadout()
    if not D.Has("debugFloors") then
        if read then read:Hide() end
        return
    end
    if not read then
        read = CreateFrame("Frame", "OnMyWayGPSDebugReadout", UIParent, "BackdropTemplate")
        read:SetPoint("TOPLEFT", 20, -140)
        read:SetFrameStrata("HIGH")
        read:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
        read:SetBackdropColor(0.03, 0.03, 0.04, 0.85)
        read:SetBackdropBorderColor(1, 0.55, 0.05, 0.8)
        ns.MakeMovable(read, "debugWin")
        read.t = read:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        read.t:SetPoint("TOPLEFT", 8, -8)
        read.t:SetWidth(300)
        read.t:SetJustifyH("LEFT")
        read.t:SetSpacing(2)
    end
    local ok, text = pcall(D.ReadoutText)
    read.t:SetText(ok and text or ("problem: " .. tostring(text)))
    read:SetSize(316, read.t:GetStringHeight() + 16)
    read:Show()
end

----------------------------------------------------------------------
-- Driver
----------------------------------------------------------------------
local NEAR_MOVE, NEAR_WAIT = 4, 0.5          -- walls: worked out again after this many yards, at most this often
local function WhereAmI()
    me.c, me.z = nil, nil
    local ok, m, x, y = pcall(ns.Nav.PlayerPos)
    if not (ok and m) then return end
    me.map = m
    me.c, me.n, me.w = ns.Nav.World(m, x, y)
    local FL = ns.Floors
    if FL and not FL.Unknown() then me.z = FL.MyHeight() end
end
local function StartNear(now)
    if not me.c then near, doors = nil, nil return end
    local z = ns.Floors and ns.Floors.MyHeight() or nil
    local c, n, w = me.c, me.n, me.w
    local WG = ns.WalkGrid
    local fine = WG and WG.On() and WG.Has(c) or false
    local function moved(o, yd)
        return not o or o.c ~= c or (o.n - n) ^ 2 + (o.w - w) ^ 2 >= yd * yd
    end
    if D.Has("debugWalls") and not jobs.near then
        local o = near and near.from
        if (moved(o, NEAR_MOVE) or o.fine ~= fine or abs((o.z or z or 0) - (z or o.z or 0)) > 2 or (o.z == nil) ~= (z == nil))
            and now - (D.nearT or -9) >= NEAR_WAIT then
            D.nearT = now
            local from = { c = c, n = n, w = w, z = z, fine = fine }
            Start("near", function()
                local m
                if fine then m = ns.WalkGrid.Near(c, n, w, z, NEAR_YD, Pause) else m = GroundNear(c, n, w) end
                local s = m and NearShapes(m) or { red = {}, blue = {}, walls = {} }
                s.c, s.from = c, from
                near = s
            end)
        end
    end
    if D.Has("debugPoints") and not jobs.doors and moved(doors and doors.from, 15) then
        Start("doors", function()
            local list = DoorsNear(c, n, w, Pause)
            list.c, list.from = c, { c = c, n = n, w = w }
            doors = list
        end)
    end
end

local driver = CreateFrame("Frame")
driver:Hide()
local acc, slow = 0, 0
driver:SetScript("OnUpdate", function(_, dt)
    acc, slow = acc + dt, slow + dt
    if next(jobs) then RunJobs() end
    if acc < 0.1 then return end
    acc = 0
    WhereAmI()
    StartNear(GetTime())
    UpdateMini()
    UpdateWorld()
    if slow >= 0.3 then slow = 0; UpdateReadout() end
end)

local function Stop()
    driver:Hide()
    jobs = {}
    HideWorld()
    HideMini()
    if read then read:Hide() end
    near, doors, sources, points, stopAt = nil, nil, {}, {}, 0     -- (its memory is given back)
end
function D.Set(on, quiet)
    if not ns.db then return end
    on = on and true or nil
    if (ns.db.debug or nil) == on then return end
    ns.db.debug, D.failed = on, nil
    if on then driver:Show() else Stop() end
    if ns.ShowDebugPage then ns.ShowDebugPage(on) end
    if ns.SyncOptions then ns.SyncOptions() end
    if quiet then return end
    ns.Print("Debug mode: " .. (on and "On. Its switches are on the Debug page in Options." or "Off."))
end
function D.SetLayer(key, v)
    if not ns.db then return end
    ns.db[key] = v and true or nil
    if key == "debugWalls" and not v then near = nil end
    if key == "debugPoints" and not v then doors = nil end
    if key == "debugFloors" then UpdateReadout() end
end
function D.Init()
    if D.On() then driver:Show() end
end

-- (the first loading screen says whether this is a login or a /reload; later ones are travel and change nothing)
local entry = CreateFrame("Frame")
pcall(entry.RegisterEvent, entry, "PLAYER_ENTERING_WORLD")
entry:SetScript("OnEvent", function(self, _, _, isReload)
    pcall(self.UnregisterEvent, self, "PLAYER_ENTERING_WORLD")
    if not isReload then D.Set(false, true) end
end)
