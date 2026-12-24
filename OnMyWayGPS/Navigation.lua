local ADDON, ns = ...

-- Route engine: stops, walking paths per leg, the arrow, the lines and markers on the world map
-- and the line on the minimap. A route is a list of stops; the arrow points at the current one.
-- A stop can be a Hearthstone ride (stop.hearth): you use the stone and arrive at your inn.
local Nav = {}
ns.Nav = Nav

local arrow, route, elapsed = nil, nil, 0
-- (in combat the game hands back "secret" numbers that addons may not compare or use: treat them as unknown)
local function Plain(v) if issecretvalue and issecretvalue(v) then return nil end return v end
local pathJob
local mapHost, mapLines, mapDots = nil, {}, {}
local miniHost, miniDot
local miniLater = {}     -- (markers for the stops after the next one)
local miniSegs = {}
local orient            -- "std": north = worldPos.y, west = worldPos.x (as C_Map gives them); "swap": reverse
local preview, previewUntil

local MINI_DIAMETER = { [0] = 466.67, [1] = 400, [2] = 333.33, [3] = 266.67, [4] = 200, [5] = 133.33 }
local WALK_SPEED, HEARTH_TIME = 7, 25
local COLORS = {
    route = { 1, 0.82, 0.1, 0.95, 4 },
    later = { 1, 0.82, 0.1, 0.55, 3 },
    planned = { 0.75, 0.88, 1, 0.7, 3 },
    pending = { 0.8, 0.8, 0.8, 0.6, 3 },        -- still being worked out: a grey dashed straight line
    ride = { 0.45, 0.75, 1, 0.85, 3 },           -- a flight, boat, zeppelin or tram ride (dashed)
    floor = { 1, 0.82, 0.1, 0.9, 3 },            -- walking on another level than yours (dotted)
    ride_flight = { 0.45, 0.75, 1, 0.85, 3 },
    ride_boat = { 0.45, 0.75, 1, 0.85, 3 },
    ride_zeppelin = { 0.45, 0.75, 1, 0.85, 3 },
    ride_tram = { 0.45, 0.75, 1, 0.85, 3 },
    unreachable = { 1, 0.25, 0.2, 0.75, 2 },     -- (batch 35) to a stop with no way there: thin red dots
}
local GOLD = COLORS.route

-- colours picked in Options: key, r, g, b (presets) or "Custom" (colour wheel, stored as db[rgb])
ns.LINE_COLORS = {
    { "Blue", 0.25, 0.6, 1 }, { "Gold", 1, 0.82, 0.1 }, { "Green", 0.3, 0.95, 0.3 }, { "Red", 1, 0.3, 0.25 },
    { "Purple", 0.8, 0.45, 1 }, { "Cyan", 0.3, 1, 1 }, { "White", 1, 1, 1 }, { "Orange", 1, 0.55, 0.1 },
}
-- which: line (route line), stop (numbered stop markers), glow (hover glow), ride (flight/boat legs; Auto)
ns.COLOR_SETTINGS = {
    line = { key = "lineColor", rgb = "lineRGB", default = "Blue" },
    stop = { key = "stopColor", rgb = "stopRGB", default = "Gold" },
    glow = { key = "glowColor", rgb = "glowRGB", default = "Green" },
    floor = { key = "floorColor", rgb = "floorRGB", default = "Same", same = true },
    later = { key = "laterColor", rgb = "laterRGB", default = "Same", same = true },
    current = { key = "currentColor", rgb = "currentRGB", default = "Auto", auto = true },
    flight = { key = "flightColor", rgb = "flightRGB", default = "Auto", auto = true },
    boat = { key = "boatColor", rgb = "boatRGB", default = "Auto", auto = true },
    zeppelin = { key = "zeppelinColor", rgb = "zeppelinRGB", default = "Auto", auto = true },
    tram = { key = "tramColor", rgb = "tramRGB", default = "Auto", auto = true },
    rideMark = { key = "rideMarkColor", rgb = "rideMarkRGB", default = "Auto", auto = true },   -- (RideMark.lua; Auto = the ride line's)
    ride = { key = "rideColor", rgb = "rideRGB", default = "Auto", auto = true },
}
-- the order and names shown in Options
ns.COLOR_ORDER = {
    { "line", "Walking Route" }, { "later", "Later Legs" }, { "floor", "Other Level (Floor, Indoor/Outdoor)" }, { "flight", "Flights" }, { "boat", "Boats" },
    { "zeppelin", "Zeppelins" }, { "tram", "Deeprun Tram" }, { "current", "Next Stop" }, { "stop", "Stop Markers" }, { "glow", "Hover Glow" },
}
function ns.ColorKey(which)
    local c = ns.COLOR_SETTINGS[which]
    return ns.db and ns.db[c.key] or c.default
end
function ns.LineColorKey() return ns.ColorKey("line") end
function ns.ColorRGB(which)
    local c, key = ns.COLOR_SETTINGS[which], ns.ColorKey(which)
    local v = ns.db and ns.db[c.rgb]
    if key == "Custom" and type(v) == "table" and v[1] then return v[1], v[2], v[3] end
    if key == "Same" then return ns.ColorRGB("line") end
    if key == "Auto" and which == "current" then return 1, 0.65, 0.1 end   -- (the built-in look)
    if key == "Auto" then
        -- (rides stand out from the line: white when the line is bluish, else blue)
        local r, g, b = ns.ColorRGB("line")
        if b > 0.6 and b >= r and b >= g then return 1, 1, 1 end
        return 0.45, 0.75, 1
    end
    for _, p in ipairs(ns.LINE_COLORS) do
        if p[1] == key then return p[2], p[3], p[4] end
    end
    for _, p in ipairs(ns.LINE_COLORS) do
        if p[1] == c.default then return p[2], p[3], p[4] end
    end
    return 0.25, 0.6, 1
end
function ns.LineRGB() return ns.ColorRGB("line") end

-- Line styles (Options > Colors): solid, dotted or dashed, per line type.
ns.STYLE_DEFAULT = { line = "solid", later = "solid", floor = "dotted", flight = "dashed", boat = "dashed",
    zeppelin = "dashed", tram = "dashed" }
ns.STYLE_NAMES = { solid = "Solid", dotted = "Dotted", dashed = "Dashed" }
function ns.LineStyle(which)
    local v = ns.db and ns.db.lineStyle and ns.db.lineStyle[which]
    if v == "solid" or v == "dotted" or v == "dashed" then return v end
    return ns.STYLE_DEFAULT[which] or "solid"
end
-- the style for a piece of line: its color key (route, later, floor, ride_boat...) and whether it
-- must stand out as not-quite-walkable (another level, a stretch with no known way): then never solid
local STYLE_OF = { route = "line", later = "later", floor = "floor", ride_flight = "flight", ride_boat = "boat",
    ride_zeppelin = "zeppelin", ride_tram = "tram" }
local function SegStyle(key, forced)
    if key == "pending" or key == "ride" then return "dashed" end
    if key == "unreachable" then return "dotted" end
    if key == "planned" then return forced and "dotted" or "solid" end
    local st = STYLE_OF[key] and ns.LineStyle(STYLE_OF[key]) or "solid"
    if forced and st == "solid" and (key == "route" or key == "later") then st = "dotted" end
    return st
end
-- (batch 39) a ride's color for the stretch a ship jumps over: the same, see-through
local JUMP_ALPHA = 0.4
local function Faint(c) return { c[1], c[2], c[3], c[4] * JUMP_ALPHA, c[5] } end
ns.colors = {}
local function ApplyLineColor()
    local r, g, b = ns.ColorRGB("line")
    COLORS.route[1], COLORS.route[2], COLORS.route[3] = r, g, b
    COLORS.later[1], COLORS.later[2], COLORS.later[3] = ns.ColorRGB("later")
    COLORS.ride[1], COLORS.ride[2], COLORS.ride[3] = ns.ColorRGB("ride")
    COLORS.floor[1], COLORS.floor[2], COLORS.floor[3] = ns.ColorRGB("floor")
    for _, k in ipairs({ "flight", "boat", "zeppelin", "tram" }) do
        local c = COLORS["ride_" .. k]
        c[1], c[2], c[3] = ns.ColorRGB(k)
    end
    ns.colors.stop = { ns.ColorRGB("stop") }
    ns.colors.current = ns.ColorKey("current") ~= "Auto" and { ns.ColorRGB("current") } or nil
    ns.colors.glow = { ns.ColorRGB("glow") }
end
local HAS_ATLAS = C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("WhiteCircle-RaidBlips") and true

local function Warn(key, what, err)
    if not Nav[key] then
        Nav[key] = true
        ns.Print("|cffff5555problem|r - " .. what .. ": " .. tostring(err))
        if ns.LogError then ns.LogError(what, err) end
    end
end

local function IsNum(v)
    return type(v) == "number" and not (issecretvalue and issecretvalue(v))
end

local function MapSize(mapID)
    if C_Map.GetMapWorldSize then
        local ok, w, h = pcall(C_Map.GetMapWorldSize, mapID)
        if ok and w and h and w > 0 and h > 0 then return w, h end
    end
end

-- A point on one map expressed on another (can fall outside 0..1).
local function Convert(fromMap, x, y, toMap)
    if fromMap == toMap then return x, y end
    local ok, continent, wp = pcall(C_Map.GetWorldPosFromMapPos, fromMap, CreateVector2D(x, y))
    if not (ok and continent and wp) then return nil end
    local ok2, _, mp = pcall(C_Map.GetMapPosFromWorldPos, continent, wp, toMap)
    if ok2 and mp then return mp.x, mp.y end
end

function Nav.PlayerPos()
    local pm = C_Map.GetBestMapForUnit("player")
    if not pm then return nil end
    local pp = C_Map.GetPlayerMapPosition(pm, "player")
    if not pp then return nil end
    local x, y = Plain(pp.x), Plain(pp.y)
    if not (x and y) then return nil end
    return pm, x, y
end

local function Offset(am, ax, ay, bm, bx, by)
    local cx, cy = Convert(bm, bx, by, am)
    if not cx then return nil end
    local w, h = MapSize(am)
    if not w then return nil end
    return (cx - ax) * w, (cy - ay) * h
end

function Nav.Dist(a, b)
    local dx, dy = Offset(a.mapID, a.x, a.y, b.mapID, b.x, b.y)
    if dx then return math.sqrt(dx * dx + dy * dy) end
end

local function Current() return route and route.stops[route.idx] end
local function Ride(s) return s and (s.hearth or s.ride) end


----------------------------------------------------------------------
-- World coordinates (continent, north yards, west yards)
----------------------------------------------------------------------
local function RawWorld(mapID, x, y)
    local ok, c, wp = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
    if ok and c and wp and IsNum(wp.x) and IsNum(wp.y) then return c, wp.x, wp.y end
end

local function WorldPos(mapID, x, y)
    local c, a, b = RawWorld(mapID, x, y)
    if not c then return nil end
    if orient == "swap" then return c, a, b end
    return c, b, a
end

-- (for other files: works out the coordinate order first if no route has done it yet)
function Nav.World(mapID, x, y)
    if not Nav.calibrated and Nav.Calibrate then pcall(Nav.Calibrate) end
    return WorldPos(mapID, x, y)
end

-- The other way on one map: world (continent c, north n, west w) to a position on `mapID` (0-1,
-- may fall outside it), from three of its corners (a map is a flat, straight frame of the world).
function Nav.MapPos(mapID, c, n, w)
    local c0, n0, w0 = Nav.World(mapID, 0, 0)
    local c1, n1, w1 = Nav.World(mapID, 1, 0)
    local c2, n2, w2 = Nav.World(mapID, 0, 1)
    if not (c0 and c1 and c2) or c0 ~= c then return nil end
    local a, b, d, e = n1 - n0, n2 - n0, w1 - w0, w2 - w0
    local det = a * e - b * d
    if math.abs(det) < 1e-9 then return nil end
    local dn, dw = n - n0, w - w0
    return (dn * e - b * dw) / det, (a * dw - dn * d) / det
end

-- The other way: world (continent, north, west) to a zone map position (the zone under that spot,
-- else the continent map). Returns mapID, x, y or nil.
local CONTINENT_MAP = { [0] = 1415, [1] = 1414 }
function ns.MapFromWorld(c, n, w)
    if not Nav.calibrated and Nav.Calibrate then pcall(Nav.Calibrate) end
    local cont = CONTINENT_MAP[c]
    if not cont then return nil end
    local v = (orient == "swap") and CreateVector2D(n, w) or CreateVector2D(w, n)
    local ok, _, mp = pcall(C_Map.GetMapPosFromWorldPos, c, v, cont)
    if not (ok and mp and IsNum(mp.x) and IsNum(mp.y)) then return nil end
    local ok2, info = pcall(C_Map.GetMapInfoAtPosition, cont, mp.x, mp.y)
    if ok2 and info and info.mapID and info.mapID ~= cont then
        local ok3, _, zp = pcall(C_Map.GetMapPosFromWorldPos, c, v, info.mapID)
        if ok3 and zp and IsNum(zp.x) and IsNum(zp.y) and zp.x >= 0 and zp.x <= 1 and zp.y >= 0 and zp.y <= 1 then
            return info.mapID, zp.x, zp.y
        end
    end
    return cont, mp.x, mp.y
end

-- a stop that is someone to talk to (a quest giver, a turn-in, a flight master), not a spot or an area
local function IsNpc(s) return s and not s.point and not s.area and true or false end
-- (batch I) a stop for a person: someone by name or id, or a quest's giver or turn-in
local function IsPerson(s) return s and not s.point and not s.area and not s.auto and (s.npc ~= nil or s.npcName ~= nil or s.quest ~= nil) or false end
-- The floor a stop stands on. Flight masters, boat docks and other travel stops the route adds
-- itself stand up top, never on a canal bed or in a cellar under their spot.
local function StopFloor(s, c, n, w, mapID)
    local FL = ns.Floors
    if not (FL and c and s) then return nil end
    if s.auto or Ride(s) then return (FL.ForTravel and FL.ForTravel(c, n, w, s.wz)), "travel" end
    return FL.ForStop(c, n, w, mapID or s.mapID, s.x, s.y, IsNpc(s), s.below, s.npc)
end

-- (batch I) A stop for someone (s.npc) whom you met more than MET_MOVED yards from the data's spot
-- (within MET_FAR of it): the stop's spot is where you met them (Floors.lua FL.MetSpot).
local MET_MOVED, MET_FAR = 15, 40
local function StopWorld(s)
    if s.wo ~= orient or not s.wc then
        s.wc, s.wn, s.ww = WorldPos(s.mapID, s.x, s.y)
        s.wo = orient
        local FL = ns.Floors
        if s.wc and s.npc and not s.auto and not s.ride and FL and FL.MetSpot then
            local mx, my = FL.MetSpot(s.wc, s.wn, s.ww, s.npc, MET_FAR)
            if mx and (mx - s.wn) ^ 2 + (my - s.ww) ^ 2 > MET_MOVED * MET_MOVED then s.wn, s.ww, s.metMoved = mx, my, true end
        end
    end
    return s.wc, s.wn, s.ww
end

----------------------------------------------------------------------
-- Time estimates (the approved plan, docs/TODO.md "TRIP TIME"): walking legs are their path
-- length over your speed. Speed: how fast you really move right now (mounted or not), else the
-- riding speed last seen on this character (Travel.lua learns it), else running speed. Flights,
-- boats, the tram and teleports use the travel plan's own seconds.
----------------------------------------------------------------------
local liveSpeed, liveAt = nil, 0
local function Speed()
    local s = GetUnitSpeed and Plain(GetUnitSpeed("player"))
    if s and s > 0.5 and not (UnitOnTaxi and UnitOnTaxi("player")) then
        liveSpeed, liveAt = s, GetTime()
        return s
    end
    -- (standing still a moment: keep the speed you just had)
    if liveSpeed and GetTime() - liveAt < 3 then return liveSpeed end
    return ns.Travel and ns.Travel.Speed and ns.Travel.Speed() or 7
end
local function PathLen(p)
    local L = 0
    for i = 2, #p do L = L + math.sqrt((p[i].x - p[i - 1].x) ^ 2 + (p[i].y - p[i - 1].y) ^ 2) end
    return L
end
-- Swimming (batch 25): the share of a path that's in water (worked out once per path), swum at
-- SWIM_SPEED (you can't ride in water). The current leg uses the same share of what's left.
local SWIM_SPEED = 4.72
local function WetShare(p)
    if type(p) ~= "table" or #p < 2 then return 0 end
    if p.swim then return p.swim.share end             -- (Collision Routes: WalkGrid.lua)
    if p.wetShare == nil then
        local wet, tot = 0, 0
        if ns.Terrain and ns.Terrain.Wet and ns.terrain then wet, tot = ns.Terrain.Wet(ns.terrain, p) end
        p.wetShare = tot > 0 and wet / tot or 0
    end
    return p.wetShare
end
local function WalkTime(yd, speed, share)
    return yd * (1 - share) / speed + yd * share / SWIM_SPEED
end
-- (batch 44) On board the boat or zeppelin of stop s: the seconds left to its dock (nil when not on
-- board). Kept going through a loading screen and the last slow yards to the dock, when the ship
-- can't be told by its speed.
local RIDE_KEEP = 90
local function ShipRide(s) return s and (s.ride == "boat" or s.ride == "zeppelin") end
local function RideLeft(s)
    if not (route and ShipRide(s)) then return nil end
    -- (batch 52: on board, by the deck's own place on the line, so walking about the deck doesn't change it)
    local ab = ns.Aboard and ns.Aboard.TimeLeft(s)
    if ab then return ab end
    local tr, now = ns.Travel and ns.Travel.InTransit and ns.Travel.InTransit(), GetTime()
    local r = route.rideLeft
    if tr and tr.kind == s.ride and tr.left then
        -- (batch 45: lines of two ships run together at a dock: a reading that suddenly says much
        -- longer is the other one, unless it stays that way)
        if r and r.s == s and tr.left > r.left - (now - r.t) + 20 and now - (r.odd or now) < 5 then
            r.odd = r.odd or now
        else
            r = { s = s, left = tr.left, t = now }
            route.rideLeft = r
        end
    end
    if r and r.s == s and now - r.t <= RIDE_KEEP then return math.max(1, r.left - (now - r.t)) end
end
-- seconds for each stop still to do (by index), the total, the distances, and whether every one of
-- those times is exact; nil when there's no route
function Nav.Times()
    if not route then return nil end
    local out, total, dists, exact = {}, 0, {}, true
    local AB = ns.Aboard
    local sp = Speed()
    local plan = ns.Travel and ns.Travel.Speed and ns.Travel.Speed() or 7
    for j = route.idx, #route.stops do
        local s = route.stops[j]
        local t
        if Ride(s) then
            t = s.s or 0
            -- (on a flight NavKit saw start: what's left of it)
            local fl = j == route.idx and s.ride == "flight" and ns.Travel and ns.Travel.FlightElapsed and ns.Travel.FlightElapsed()
            if fl then t = math.max(0, t - fl) end
            if j == route.idx then t = RideLeft(s) or t end       -- (the same on a boat or zeppelin)
            -- (batch 63) a boat or zeppelin whose times are learned: the wait for the one you'll catch
            -- when you get there, and its ride (in place of the average wait)
            if j ~= route.idx and (s.ride == "boat" or s.ride == "zeppelin") and s.sail and AB and AB.When then
                local _, leave = AB.When(s, total)
                if leave then t = math.max(0, leave - total) + s.sail end
            end
        elseif j == route.idx then
            -- (swimming right now: the live speed is the swim speed, so the dry part uses the usual one)
            local swim = IsSwimming and IsSwimming()
            t = WalkTime(route.dist or 0, swim and plan or sp, WetShare(route.paths[j]))
            dists[j] = route.dist
        else
            local p = route.paths[j]
            local yd
            if type(p) == "table" and #p >= 2 then
                yd = PathLen(p)
            else
                local c1, n1, w1 = StopWorld(route.stops[j - 1])
                local c2, n2, w2 = StopWorld(s)
                yd = (c1 and c1 == c2) and math.sqrt((n1 - n2) ^ 2 + (w1 - w2) ^ 2) * 1.25 or 0
            end
            t = WalkTime(yd, plan, WetShare(p))
            if yd > 0 then dists[j] = yd end
        end
        out[j] = t
        total = total + t
        exact = exact and s.exact or false
    end
    return out, total, dists, exact
end
-- "~45s", "~3 min", "~1 h 5 min": the "~" marks an estimate (dropped when exact: a flight time learned from a real flight). Under a minute it counts down the
-- seconds (callers work the time out again from the distance left and the speed, or from the
-- learned flight time, each time they redraw).
function ns.ShortTime(sec, exact)
    if not sec or sec ~= sec or sec == math.huge then return "" end
    local tl = exact and "" or "~"
    if sec < 60 then return (tl .. "%ds"):format(math.max(1, math.floor(sec + 0.5))) end
    local m = math.floor(sec / 60 + 0.5)
    if m < 60 then return (tl .. "%d min"):format(math.max(1, m)) end
    return (tl .. "%d h %d min"):format(math.floor(m / 60), m % 60)
end

----------------------------------------------------------------------
-- World map: where things sit on the canvas
----------------------------------------------------------------------
local function ToCanvas(mapID, x, y)
    local om = OpenMapAPI
    local host = WorldMapFrame:GetMapID()
    if om and om.IsStitched and om.IsStitched() and om.WorldFromMap and om.MapFromWorld and host then
        local ok, cx, cy = pcall(function()
            local u, v = om.WorldFromMap(mapID, x, y)
            if not u then return nil end
            return om.MapFromWorld(host, u, v)
        end)
        if ok and type(cx) == "number" and type(cy) == "number" then return cx, cy end
    end
    if host then return Convert(mapID, x, y, host) end
end

local function WorldToCanvas(c, n, w)
    local om = OpenMapAPI
    if om and om.IsStitched and om.IsStitched() and om.CanvasFromWorldPos then
        local a, b = n, w
        if Nav.canvasSwap then a, b = w, n end
        local ok, cx, cy = pcall(om.CanvasFromWorldPos, c, a, b)
        if ok and type(cx) == "number" and type(cy) == "number" then return cx, cy end
    end
    local host = WorldMapFrame:GetMapID()
    if not host then return nil end
    local v = (orient == "swap") and CreateVector2D(n, w) or CreateVector2D(w, n)
    local ok, _, mp = pcall(C_Map.GetMapPosFromWorldPos, c, v, host)
    if ok and mp then return mp.x, mp.y end
end

ns.WorldToCanvas = function(c, n, w) return WorldToCanvas(c, n, w) end

-- Works out which way round the game's world coordinates are, once the player's position is known.
local function Calibrate()
    local pm, px, py = Nav.PlayerPos()
    if not pm then return end
    local c, a, b = RawWorld(pm, px, py)
    if not c then return end
    local function close(p, q) return math.abs(p - q) < 150 end
    local found
    local ok, u1, u2 = pcall(UnitPosition, "player")
    if ok and Plain(u1) and Plain(u2) and IsNum(u1) and IsNum(u2) then
        if close(u1, b) and close(u2, a) then found = "std"
        elseif close(u1, a) and close(u2, b) then found = "swap" end
    end
    local om = OpenMapAPI
    local firstIsB
    if om and om.IsStitched and om.IsStitched() and om.CanvasFromWorldPos then
        local rx, ry = ToCanvas(pm, px, py)
        if rx then
            local function err(p, q)
                local okk, cx, cy = pcall(om.CanvasFromWorldPos, c, p, q)
                if okk and type(cx) == "number" then return (cx - rx) ^ 2 + (cy - ry) ^ 2 end
            end
            local e1, e2 = err(b, a), err(a, b)
            if e1 and e2 then firstIsB = e1 < e2 end
        end
    end
    if not found and firstIsB ~= nil then found = firstIsB and "std" or "swap" end
    orient = found or "std"
    if firstIsB ~= nil then Nav.canvasSwap = ((orient == "std") ~= firstIsB) end
    Nav.calibrated = true
end
Nav.Calibrate = Calibrate

----------------------------------------------------------------------
-- Markers and lines on the world map
----------------------------------------------------------------------
-- (batch G, plan 2) Solid or dotted: one rule. Solid = you can walk there from your place on the line
-- without a lift or a portal; dotted = only after one. Each point of a walking path gets a fixed
-- "reach" number when it is first drawn (Reach): 0 at its start, one more after each break. Your reach is
-- the number at your place on the line (path.mark). Nothing else decides: not the floor tracker's guess,
-- not your height band, not the kind of floor. Stairs, ramps and tower spirals are never breaks.
local function PointKind(p)
    if p.kind == nil then
        local FL = ns.Floors
        p.kind = FL and FL.PointKind and FL.PointKind(p.c or 0, p.x, p.y, p.z, p.fl) or "ground"
    end
    return p.kind
end
-- (batch 35) for TR.Ahead when you're on the ground: a point on an upper floor is far from you
local function UpFar(p) return PointKind(p) == "floor" end
-- (batch A) your height for following the line (Progress.lua): your floor's, or on the ground the
-- Collision Routes line's height under you (Floors.MyHeight), so the line's place moves on up a ramp you
-- walk onto from the ground (the Orgrimmar zeppelin tower's: the distance left froze at its foot). nil:
-- not known (upFar then marks upper floors as far).
local function LineZ(here)
    if here then return here.z end
    local FL = ns.Floors
    return FL and FL.MyHeight and FL.MyHeight() or nil
end
-- A break between two points of a path: a lift (a marked lift step, or a rise or drop of more than 6 yd
-- plus the piece's flat length), a jump, a portal or a tram door. Points with no height (Collision Routes
-- off, a ground point of the old search): only a step between the open ground and an underground floor
-- of the data (`iso`: Undercity's halls, reached by lifts), and not at the end spots of a Collision
-- Routes path.
local REACH_DZ = 6
local function IsoAt(p)
    local FL = ns.Floors
    if not (p.fl and p.z and FL and FL.At and FL.Cells) then return false end
    local a, r, col = FL.At(p.c or 0, p.x, p.y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    if not e then return false end
    local bj, bd
    for j = 1, #e do
        local d = math.abs(e[j] - p.z)
        if d <= 2.5 and (not bd or d < bd) then bj, bd = j, d end
    end
    return bj ~= nil and e.iso[bj] and true or false
end
local function Reach(path)
    if path.reachN == #path then return path end
    local n, lz, lx, ly = 0, nil, nil, nil
    for i = 1, #path do
        local p = path[i]
        if i > 1 then
            local q = path[i - 1]
            local brk = p.lift or q.jump or p.portal or q.portal or p.tram or false
            if not brk and p.z and lz then
                local d = math.sqrt((p.x - lx) ^ 2 + (p.y - ly) ^ 2)
                brk = math.abs(p.z - lz) > REACH_DZ + d
            end
            -- (a Collision Routes path has heights everywhere but maybe at its two ends, the spots
            -- themselves: no height there is "not known", not "the open ground")
            if not brk and (p.z == nil) ~= (q.z == nil) and not (p.wg or q.wg) then
                brk = IsoAt(p.z and p or q)
            end
            if brk then n = n + 1 end
        end
        p.rc = n
        if p.z then lz, lx, ly = p.z, p.x, p.y end
    end
    path.reachN = #path
    return path
end
Nav.Reach = Reach
-- Your reach on `path`: the number at your place on it (its mark). On the piece of a break itself (riding
-- a lift: its far end is a checkpoint, so the mark waits at its foot) your height says which end you're at;
-- with no height, the share of the piece.
local MYREACH = 0
local function YourReach(path)
    if type(path) ~= "table" or not path[1] then return 0 end
    Reach(path)
    local m, A = path.mark, path.arc
    if not (m and m.i and path[m.i]) then
        return path[1].rc or 0
    end
    local i = m.i
    local a, b = path[i], path[i + 1]
    local r = a.rc or 0
    local FL = ns.Floors
    local h = FL and FL.MyHeight and FL.MyHeight()
    if b and b.rc ~= a.rc then
        if h and a.z and b.z then
            if math.abs(b.z - h) < math.abs(a.z - h) then r = b.rc end
        elseif A and A[i + 1] and A[i + 1] > A[i] and (m.s - A[i]) / (A[i + 1] - A[i]) >= 0.5 then
            r = b.rc
        end
    elseif i > 1 and path[i - 1].rc ~= a.rc and A and m.s - A[i] < 1 and h and a.z and path[i - 1].z
        and math.abs(path[i - 1].z - h) < math.abs(a.z - h) then
        r = path[i - 1].rc                       -- (just at a lift's far end, but still at its foot)
    end
    return r or 0
end
Nav.YourReach = YourReach
-- (for drawing the leg you're on) work out the path's numbers and yours
local function SetReach(path)
    MYREACH = YourReach(path)
end

-- The line drawn for a walking path (batch 26): the walk grid is 16.7-yard cells, so a path is
-- straight pieces that turn by 45 degrees at cell middles, and a road's bend showed as a corner.
-- For the drawing only (lengths, times and the arrow still use the path itself), each turn on the
-- open ground is rounded: a curve from a point on the piece before it to one on the piece after
-- it, each at most ROUND_YD from the corner (and at most ROUND_SHARE of either piece), bent toward
-- the corner. The curve never leaves the corner's own cell and the pieces' cells (it stays within
-- ROUND_YD / 2 of the corner, less than half a cell), so it can't cross water, a cliff or the off-
-- road ground beside a road that the path itself kept clear of. Indoors (the 2-yard floor grid,
-- walls a step away), over a bridge span and at a gap in the data it isn't rounded.
-- Returns a list of { x, y, p = the path point it stands for, i = that point's index }, kept on the
-- path (worked out once).
local ROUND_YD, ROUND_SHARE, ROUND_STEPS = 8, 0.45, 5
local function Smooth(path)
    if path.smooth then return path.smooth end
    local out = {}
    local n = #path
    for i = 1, n do
        local b = path[i]
        local a, c = path[i - 1], path[i + 1]
        local round = a and c and not (a.fl or b.fl or c.fl or b.span or c.span or a.gapAfter or b.gapAfter or b.g2)
            and (a.c or 0) == (b.c or 0) and (b.c or 0) == (c.c or 0)
        local done = false
        if round then
            local l1 = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
            local l2 = math.sqrt((c.x - b.x) ^ 2 + (c.y - b.y) ^ 2)
            if l1 > 0.5 and l2 > 0.5 then
                -- (no rounding for a turn of almost nothing, or a turn right back)
                local cosT = ((b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y)) / (l1 * l2)
                if cosT < 0.995 and cosT > -0.5 then
                    local d = math.min(ROUND_YD, l1 * ROUND_SHARE, l2 * ROUND_SHARE)
                    -- (a corner off a cell's middle, e.g. where a walk leaves a building: the curve
                    -- may only use cells the straight pieces go through, else a smaller one, else none)
                    local TR = ns.Terrain
                    for _ = 1, 2 do
                        local px, py = b.x - (b.x - a.x) / l1 * d, b.y - (b.y - a.y) / l1 * d
                        local qx, qy = b.x + (c.x - b.x) / l2 * d, b.y + (c.y - b.y) / l2 * d
                        local cells, ok = {}, true
                        if TR and TR.Cell then
                            for k = 0, 8 do
                                local t = k / 8
                                local r1, c1 = TR.Cell(px + (b.x - px) * t, py + (b.y - py) * t)
                                local r2, c2 = TR.Cell(b.x + (qx - b.x) * t, b.y + (qy - b.y) * t)
                                cells[r1 * 100000 + c1], cells[r2 * 100000 + c2] = true, true
                            end
                        end
                        local pts = {}
                        for k = 0, ROUND_STEPS do
                            local t = k / ROUND_STEPS
                            local u = 1 - t
                            local x, y = u * u * px + 2 * u * t * b.x + t * t * qx, u * u * py + 2 * u * t * b.y + t * t * qy
                            if TR and TR.Cell then
                                local r, cc = TR.Cell(x, y)
                                if not cells[r * 100000 + cc] then ok = false break end
                            end
                            pts[#pts + 1] = { x = x, y = y, p = b, i = i }
                        end
                        if ok then
                            for _, q in ipairs(pts) do out[#out + 1] = q end
                            done = true
                            break
                        end
                        d = d / 2
                    end
                end
            end
        end
        if not done then out[#out + 1] = { x = b.x, y = b.y, p = b, i = i } end
    end
    path.smooth = out
    return out
end
Nav.Smooth = Smooth

-- (batch 50) The line drawn lies still on the ground: it starts at your place on it (the marker of
-- Progress.lua), not at you. It used to go from you straight to the path's next corner, up to some
-- hundred yards off, and that piece swung along with you. Off the line, a short piece joins you to it
-- a little further on: as far on as you're off it, at most LEAD_MAX yards.
local LINE_BY, LEAD_MAX = 1, 20
-- `lead` yards on along the points P from the place at share t of the piece k -> k + 1 (not past a
-- ship's jump): the piece it's on then, and the spot
local function Onward(P, k, t, lead)
    while true do
        local a, b = P[k], P[k + 1]
        local len = math.sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
        local rest = len * (1 - t)
        if lead <= rest or not P[k + 2] or b.jump then
            if len > 0 then t = math.min(1, t + lead / len) end
            return k, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t
        end
        k, t, lead = k + 1, 0, lead - rest
    end
end
-- the place on the points P (pieces `from` to `to`) nearest to x, y: piece, share of it, yards off
local function NearestPiece(P, x, y, from, to, ok)
    local bk, bt, bd
    for k = from, to do
        local a, b = P[k], P[k + 1]
        if not ok or ok(a, b) then
            local vx, vy = b.x - a.x, b.y - a.y
            local l2 = vx * vx + vy * vy
            local t = l2 > 0 and math.max(0, math.min(1, ((x - a.x) * vx + (y - a.y) * vy) / l2)) or 0
            local d = (x - a.x - vx * t) ^ 2 + (y - a.y - vy * t) ^ 2
            if not bd or d < bd then bk, bt, bd = k, t, d end
        end
    end
    return bk, bt, bd and math.sqrt(bd)
end
-- Where the drawn line of a walking path starts for you at x, y: { x, y, c, p = the point it counts as,
-- k = the last point of Smooth(path) behind it, me = joined to you by a short piece }, or nil (no
-- place on the path yet).
local function LineStart(path, x, y)
    local m, A = path.mark, path.arc
    if not (m and A and m.i and path[m.i + 1] and A[m.i + 1]) then return nil end
    local a, b, len = path[m.i], path[m.i + 1], A[m.i + 1] - A[m.i]
    local t = len > 0 and math.max(0, math.min(1, (m.s - A[m.i]) / len)) or 0
    local Q = Smooth(path)
    local k1, k2
    for k = 1, #Q - 1 do
        if Q[k].i > m.i + 1 then break end
        if Q[k].i >= m.i and Q[k + 1].i <= m.i + 1 then k1, k2 = k1 or k, k end
    end
    if not k1 then return nil end
    local k, share = NearestPiece(Q, a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, k1, k2)
    local _, sx, sy = Onward(Q, k, share, 0)
    local off = math.sqrt((sx - x) ^ 2 + (sy - y) ^ 2)
    if off > LINE_BY then k, sx, sy = Onward(Q, k, share, math.min(off, LEAD_MAX)) end
    local q, nx = Q[k], Q[k + 1]
    return { x = sx, y = sy, c = q.p.c, k = k, i = nx.i, me = off > LINE_BY,
        p = { src = nx.p, gapAfter = q.i ~= nx.i and q.p.gapAfter or nil } }
end
Nav.LineStart = LineStart

local function Off(p)
    if type(p) == "table" and p.src then p = p.src end         -- (a point of a rounded turn: its corner's)
    if p == "me" or type(p) ~= "table" or p.nolayer or p.rc == nil then return false end
    return p.rc ~= MYREACH
end

-- (for the offline checks) the points of the leg you're on from `from`: kind, height, reach, yours or not
function Nav._Levels(path, from)
    SetReach(path)
    local out = {}
    for i = from or 1, #path do
        local p = path[i]
        out[#out + 1] = { i = i, kind = PointKind(p), z = p.z, reach = p.rc, mine = MYREACH, near = p.rc == MYREACH, off = Off(p) }
    end
    return out
end

-- `rest` (rides): the length of the whole line from a to its far end. The dashes are then counted from
-- that end, so they run on over the many short pieces of a curved line (each piece starting with a
-- dash of its own made it look solid on a zoomed-out map), and stay still while you fly along it.
local function Dashes(ax, ay, bx, by, on, off, draw, rest)
    local dx, dy = bx - ax, by - ay
    local len = math.sqrt(dx * dx + dy * dy)
    if len <= 0 then return end
    local period = math.max(on + off, len / 80)
    local t = rest and rest % period - period or 0
    local dash = on * period / (on + off)
    while t < len do
        local s, e = math.max(0, t), math.min(len, t + dash)
        if e > s then draw(ax + dx * s / len, ay + dy * s / len, ax + dx * e / len, ay + dy * e / len) end
        t = t + period
    end
end

-- Draws a piece of line in a style: solid, dotted (short dots) or dashed. unit = one pixel on screen.
local function Styled(style, ax, ay, bx, by, unit, draw, rest)
    if style == "dotted" then
        Dashes(ax, ay, bx, by, 2.5 * unit, 4 * unit, draw, rest)
    elseif style == "dashed" then
        Dashes(ax, ay, bx, by, 7 * unit, 5 * unit, draw, rest)
    else
        draw(ax, ay, bx, by)
    end
end

local function NewMarker(host)
    local d = CreateFrame("Frame", nil, host)
    d.ring = d:CreateTexture(nil, "OVERLAY", nil, 1)
    d.ring:SetAllPoints()
    d.core = d:CreateTexture(nil, "OVERLAY", nil, 2)
    d.core:SetPoint("CENTER")
    d.icon = d:CreateTexture(nil, "OVERLAY", nil, 3)
    d.icon:SetPoint("CENTER")
    d.icon:SetTexture("Interface\\Icons\\INV_Misc_Rune_01")
    d.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    d.num = d:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    d.num:SetPoint("CENTER", 0, 0)
    if HAS_ATLAS then
        d.ring:SetAtlas("WhiteCircle-RaidBlips")
        d.core:SetAtlas("WhiteCircle-RaidBlips")
    else
        d.ring:SetTexture("Interface\\COMMON\\Indicator-Yellow")
        d.core:SetTexture("Interface\\COMMON\\Indicator-Yellow")
    end
    return d
end

-- kind: current | stop | planned | hearth | preview
local KIND = {
    current = { ring = { 1, 1, 1 }, core = { 0.75, 0.5, 0.0 } },
    stop = { ring = { 1, 0.82, 0.1 }, core = { 0.14, 0.1, 0.02 } },
    planned = { ring = { 0.75, 0.88, 1 }, core = { 0.05, 0.1, 0.2 } },
    hearth = { ring = { 0.35, 0.65, 1 }, core = { 0.05, 0.1, 0.25 } },
    ride = { ring = { 0.35, 0.65, 1 }, core = { 0.05, 0.1, 0.25 } },
    board = { ring = { 0.35, 0.65, 1 }, core = { 0.14, 0.1, 0.02 } },
    preview = { ring = { 0.45, 1, 0.45 }, core = { 0.05, 0.2, 0.05 } },
    unreachable = { ring = { 1, 0.3, 0.25 }, core = { 0.35, 0.05, 0.05 } },   -- (batch 35) no way there
}
local function StyleMarker(d, kind, num, size, scale, icon)
    local k = KIND[kind] or KIND.stop
    if kind == "stop" and ns.colors.stop then
        -- (filled with the chosen color, a darker rim, so the color shows even under the number)
        local c = ns.colors.stop
        k = { ring = { c[1] * 0.35, c[2] * 0.35, c[3] * 0.35 }, core = c }
    elseif kind == "current" and ns.colors.current then
        local c = ns.colors.current
        k = { ring = { 1, 1, 1 }, core = c }
    end
    local s = size / scale
    d:SetSize(s, s)
    d.core:SetSize(s - 5 / scale, s - 5 / scale)
    d.ring:SetVertexColor(k.ring[1], k.ring[2], k.ring[3], 1)
    d.core:SetVertexColor(k.core[1], k.core[2], k.core[3], 1)
    d.icon:SetShown(kind == "hearth" or kind == "ride")
    d.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_Rune_01")
    d.icon:SetSize(s - 9 / scale, s - 9 / scale)
    d.num:SetText(num and tostring(num) or "")
    d.num:SetScale(1 / scale)
    -- the number in black or white, whichever reads better on the marker's fill, with an outline
    local cr, cg, cb = k.core[1], k.core[2], k.core[3]
    local light = (0.299 * cr + 0.587 * cg + 0.114 * cb) > 0.55
    local font, size = d.num:GetFont()
    if font then d.num:SetFont(font, size or 10, light and "" or "OUTLINE") end
    if light then d.num:SetTextColor(0, 0, 0) else d.num:SetTextColor(1, 1, 1) end
    d.num:SetShadowOffset(light and 0 or 1, light and 0 or -1)
end

local highlight, hlFrame
local function HideMapLines()
    for _, l in ipairs(mapLines) do l:Hide() end
    for _, d in ipairs(mapDots) do d:Hide() end
    if hlFrame then hlFrame:Hide() end
    if ns.RideMark then ns.RideMark.HideWorld() end
end

local function DisplayNumber(j)
    local n, total = 0, 0
    for i, s in ipairs(route.stops) do
        if not (s.hearth or s.auto) then
            total = total + 1
            if i <= j then n = n + 1 end
        end
    end
    return n, total
end

-- (batch 37) Does the map shown have both continents on it? The game's Azeroth map (a world map, type
-- 1 or lower) does; with OpenMap's stitched map, also a continent (type 2: the other one is beside it).
-- (batch 39) `one`: for a jump within one continent, that continent's own map will do too.
local function ShowsBothContinents(one)
    local host = WorldMapFrame:GetMapID()
    local info = host and C_Map.GetMapInfo(host)
    local kind = info and info.mapType
    if not IsNum(kind) then return false end
    local om = OpenMapAPI
    return kind <= ((one or om and om.IsStitched and om.IsStitched()) and 2 or 1)
end

-- (batch 38) The frame level above the map art. OpenMap says where its art ends; on the game's own map
-- the explored-map art is a pin at its own (high) level, so lines went under it. Go above that level.
function ns.MapArtLevel(canvas)
    if OpenMapAPI and OpenMapAPI.ArtTopLevel then
        local ok, v = pcall(OpenMapAPI.ArtTopLevel)
        if ok and IsNum(v) then return v end
    end
    local lvl = canvas:GetFrameLevel()
    local m = WorldMapFrame and WorldMapFrame.pinFrameLevelsManager
    if m and m.GetValidFrameLevel then
        local ok, v = pcall(m.GetValidFrameLevel, m, "PIN_FRAME_LEVEL_MAP_EXPLORATION")
        if ok and IsNum(v) and v > lvl then lvl = v end
    end
    if lvl <= canvas:GetFrameLevel() + 10 then       -- (the manager gave nothing: above the highest pin art)
        for _, ch in ipairs({ canvas:GetChildren() }) do
            local l = ch.GetFrameLevel and ch:GetFrameLevel()
            if IsNum(l) and l > lvl and l < 5000 and not ch.navkit then lvl = l end
        end
    end
    return lvl
end

-- (batch 44) On board ride s (a flight, boat or zeppelin): the first point of its line still ahead of
-- you (the line used to go back to where the ride began and come out again beside you), and (batch 50)
-- where the line starts beside you: { x, y, c, me = joined to you by a short piece }, as LineStart does.
-- 1 and nil when not on board or not near its line.
local RIDE_NEAR = 200
local function RideAhead(s, c, n, w)
    -- (batch 52) on board a boat or zeppelin the line is pinned to the ship, wherever you walk on board: it
    -- starts at the drawn ship's nose (RideMark.lua), also while it's still docked
    local AB = ns.Aboard
    local m = s.line and ns.RideMark and ns.RideMark.Ship(s)
    if m then return m.next, { x = m.sx, y = m.sy, c = m.c, jump = m.jump, done = m.done } end
    if AB and s.line and AB.Pinned(s) then
        local x, y, dc, k = AB.Deck(s)
        if x then return k + 1, { x = x, y = y, c = dc } end
    end
    if route.aboard ~= s or not s.line or not c then return 1 end
    local k, t, d = NearestPiece(s.line, n, w, 1, #s.line - 1, function(a, b) return a.c == c and b.c == c and not a.jump end)
    if not (d and d <= RIDE_NEAR) then return 1 end
    local i, x, y = Onward(s.line, k, t, d > LINE_BY and math.min(d, LEAD_MAX) or 0)
    return i + 1, { x = x, y = y, c = c, me = d > LINE_BY }
end

local function Overlay()
    ApplyLineColor()
    local planned = ns.stops or {}
    if preview and GetTime() > previewUntil then preview = nil end
    if not (WorldMapFrame and WorldMapFrame:IsShown() and (route or #planned > 0 or preview or highlight)) then
        HideMapLines()
        return
    end
    local canvas = WorldMapFrame:GetCanvas()
    if not canvas then return end
    if not mapHost then
        mapHost = CreateFrame("Frame", nil, canvas)
        mapHost:SetAllPoints(canvas)
        mapHost.navkit = true
    end
    -- OpenMap paints its art up to a frame level; draw above it or everything hides underneath.
    local top = ns.MapArtLevel(canvas)
    mapHost:SetFrameLevel(math.min(top + 5, 9990))
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    local sc = WorldMapFrame.ScrollContainer
    local scale = (sc and sc.GetCanvasScale and sc:GetCanvasScale()) or 1
    if not scale or scale <= 0 then scale = 1 end

    local segs, marks = {}, {}
    local curN                     -- (how many of segs belong to the current leg)

    -- planned stops (while building the route)
    local prev
    for i, s in ipairs(planned) do
        local cx, cy = ToCanvas(s.mapID, s.x, s.y)
        if cx then
            if prev then segs[#segs + 1] = { prev[1], prev[2], cx, cy, "planned" } end
            prev = { cx, cy }
            marks[#marks + 1] = { cx, cy, "planned", #planned > 1 and i or nil }
        end
    end
    if preview then
        local cx, cy = ToCanvas(preview.mapID, preview.x, preview.y)
        if cx then marks[#marks + 1] = { cx, cy, "preview", nil } end
    end

    -- the active route
    if route then
        local cur = route.idx
        -- (on board already, before it leaves: the ride is what's drawn, not the walk to its platform)
        if ns.RideMark and ns.RideMark.Docked(route.stops[cur + 1]) then cur = cur + 1 end
        local pm, px, py = Nav.PlayerPos()
        local start
        if pm then
            local cx, cy = ToCanvas(pm, px, py)
            if cx then start = { cx, cy } end
        end
        for j = cur, #route.stops do
            if j > cur and not curN then curN = #segs end     -- (the segments so far are the current leg's)
            local s = route.stops[j]
            local ex, ey = ToCanvas(s.mapID, s.x, s.y)
            if not ex then
                -- (the stop's own map can't be placed on the map shown, a sibling map such as Undercity
                -- for a Tirisfal stop: place it by its spot in the world instead)
                local wc, wn, ww = StopWorld(s)
                if wc then ex, ey = WorldToCanvas(wc, wn, ww) end
            end
            local color = (j == cur) and "route" or "later"
            if s.ride then
                -- a ride: its own line (the flight path, the ship's way), dashed blue
                local pts = {}
                if start then pts[1] = start end
                local ahead, st = 1, nil
                if j == cur and pm then ahead, st = RideAhead(s, WorldPos(pm, px, py)) end
                if st then
                    local cx, cy = WorldToCanvas(st.c, st.x, st.y)
                    if cx then pts[st.me and #pts + 1 or 1] = { cx, cy, st.c, st.jump } end
                end
                for k, q in ipairs(ns.RideMark and ns.RideMark.Line(s) or s.line or {}) do
                    local cx, cy = WorldToCanvas(q.c, q.x, q.y)
                    if cx and k >= ahead then pts[#pts + 1] = { cx, cy, q.c, q.jump } end
                end
                if ex and not (st and st.done) then pts[#pts + 1] = { ex, ey } end
                for i = 1, #pts - 1 do
                    local a, b = pts[i], pts[i + 1]
                    -- (batch 37: the crossing between the continents, where the ship's line jumps from one
                    -- to the other, is drawn straight over the sea when the map shows both)
                    local cross = a[3] and b[3] and a[3] ~= b[3]
                    local show
                    -- (batch 39: so is a jump within one continent, Grom'gol to Undercity. Both fainter:
                    -- the ship doesn't really sail there)
                    if cross then show = ShowsBothContinents()
                    elseif a[4] then show = a[3] == b[3] and ShowsBothContinents(true)
                    else show = math.abs(a[1] - b[1]) + math.abs(a[2] - b[2]) < 0.5 end
                    if show then
                        segs[#segs + 1] = { a[1], a[2], b[1], b[2], COLORS["ride_" .. tostring(s.ride)] and ("ride_" .. s.ride) or "ride", true,
                            (cross or a[4]) and true or nil, ride = j }
                    end
                end
            elseif s.unreachable then
                -- (no way there with the travel switched on: a thin red dotted straight line, batch 35)
                if start and ex then segs[#segs + 1] = { start[1], start[2], ex, ey, "unreachable", true } end
            elseif not s.hearth then
                local pts = {}
                local path = route.paths[j]
                if path == nil and route.prevPath and route.prevPath.idx == j then path = route.prevPath.path end   -- (until the new one is ready)
                local pending = path == nil and ns.Terrain and ns.terrain and true or false
                if start then pts[1] = { start[1], start[2], j == cur and "me" or (path and path[1]) } end
                if path then
                    local from = (j == cur) and (route.nextPt or 2) or 2
                    local st
                    if j == cur and pm then
                        local c, n, w = WorldPos(pm, px, py)
                        st = c and c == (path[1].c or c) and LineStart(path, n, w) or nil
                        local cx, cy
                        if st then cx, cy = WorldToCanvas(st.c or c, st.x, st.y) end
                        if cx then
                            pts[st.me and #pts + 1 or 1] = { cx, cy, st.p }
                            from = math.min(from, st.i)
                        else
                            st = nil
                        end
                    end
                    if j == cur then SetReach(path) end
                    for k, q in ipairs(Smooth(path)) do
                        if (st and k > st.k or not st and q.i >= from) and q.i <= #path - 1 then
                            local cx, cy = WorldToCanvas(q.p.c, q.x, q.y)
                            if cx then pts[#pts + 1] = { cx, cy, q.p } end
                        end
                    end
                end
                if ex then pts[#pts + 1] = { ex, ey, path and path[#path] } end
                -- no walking way known (a straight line), or the last stretch of one: dotted
                local noWay = path == false or route.straight[j]
                for i = 1, #pts - 1 do
                    -- (dotted: indoors, on another floor, underground. Only on the leg you're on: a later
                    -- leg doesn't start from your floor, so your floor says nothing about it, batch 37)
                    local dotted = j == cur and (Off(pts[i][3]) or Off(pts[i + 1][3]))
                    if noWay or (type(pts[i][3]) == "table" and pts[i][3].gapAfter) then dotted = "gap" end
                    if pending then
                        segs[#segs + 1] = { pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2], "pending", true }
                    else
                        segs[#segs + 1] = { pts[i][1], pts[i][2], pts[i + 1][1], pts[i + 1][2],
                            (dotted == true and j == cur) and "floor" or color, dotted and true or false }
                    end
                end
            end
            if ex then
                local num, total = DisplayNumber(j)
                local kind = s.hearth and "hearth" or s.ride and "ride" or s.auto and (j == cur and "current" or "board")
                    or s.unreachable and "unreachable" or (j == cur and "current" or "stop")
                marks[#marks + 1] = { ex, ey, kind, (not (Ride(s) or s.auto) and total > 1) and num or nil,
                    s.ride and ns.Travel and ns.Travel.ICONS[s.ride] or nil }
                start = { ex, ey }
            end
        end
    end

    local nl = 0
    local function line(ax, ay, bx, by, col, sub)
        nl = nl + 1
        local l = mapLines[nl]
        if not l then
            l = mapHost:CreateLine(nil, "OVERLAY")
            mapLines[nl] = l
        end
        l:SetDrawLayer("OVERLAY", sub or 0)
        l:SetColorTexture(col[1], col[2], col[3], col[4])
        l:SetThickness(col[5] / scale)
        l:SetStartPoint("TOPLEFT", canvas, ax, -ay)
        l:SetEndPoint("TOPLEFT", canvas, bx, -by)
        l:Show()
    end
    -- the boat or zeppelin you're on, under its line and your own marker (RideMark.lua)
    if ns.RideMark then
        local s = Current()
        local nx = route and route.stops[route.idx + 1]
        if ns.RideMark.Docked(nx) then s = nx end
        local m = s and s.ride and ns.RideMark.Ship(s)
        local pm, px, py = Nav.PlayerPos()
        local mx, my
        if m and pm then mx, my = ToCanvas(pm, px, py) end
        ns.RideMark.World(mapHost, canvas, m, WorldToCanvas, m and COLORS["ride_" .. s.ride], scale, mx and { mx, my })
    end
    -- the current leg on top of the later ones (draw sublevels: 4 above 1)
    curN = curN or #segs
    -- (a ride's dashes run on from piece to piece: how much of its line is left at each piece's start)
    for k = #segs, 1, -1 do
        local sg, nx = segs[k], segs[k + 1]
        if sg.ride then
            sg.rest = math.sqrt(((sg[3] - sg[1]) * cw) ^ 2 + ((sg[4] - sg[2]) * ch) ^ 2) + (nx and nx.ride == sg.ride and nx.rest or 0)
        end
    end
    for k, sg in ipairs(segs) do
        local col = sg[7] and Faint(COLORS[sg[5]]) or COLORS[sg[5]]
        local sub = k <= curN and 4 or 1
        local ax, ay, bx, by = sg[1] * cw, sg[2] * ch, sg[3] * cw, sg[4] * ch
        Styled(SegStyle(sg[5], sg[6]), ax, ay, bx, by, 1 / scale, function(x1, y1, x2, y2) line(x1, y1, x2, y2, col, sub) end, sg.rest)
    end
    for i = nl + 1, #mapLines do mapLines[i]:Hide() end

    for i, m in ipairs(marks) do
        local d = mapDots[i]
        if not d then
            d = NewMarker(mapHost)
            mapDots[i] = d
        end
        StyleMarker(d, m[3], m[4], m[3] == "current" and 22 or 19, scale, m[5])
        d:SetFrameStrata("FULLSCREEN")                 -- (above other addons' pins: ore, quest icons...)
        d:ClearAllPoints()
        d:SetPoint("CENTER", canvas, "TOPLEFT", m[1] * cw, -m[2] * ch)
        d:Show()
    end
    for i = #marks + 1, #mapDots do mapDots[i]:Hide() end

    -- the stop you're pointing at in a list: a big pulsing ring above every pin on the map
    if highlight then
        local cx, cy = ToCanvas(highlight.mapID, highlight.x, highlight.y)
        if not hlFrame then
            hlFrame = CreateFrame("Frame", nil, mapHost)
            hlFrame.ring = hlFrame:CreateTexture(nil, "OVERLAY", nil, 7)
            hlFrame.ring:SetAllPoints()
            if HAS_ATLAS then hlFrame.ring:SetAtlas("WhiteCircle-RaidBlips") else hlFrame.ring:SetTexture("Interface\\COMMON\\Indicator-Yellow") end
            hlFrame.glow = hlFrame:CreateTexture(nil, "OVERLAY", nil, 6)
            hlFrame.glow:SetPoint("CENTER")
            hlFrame.glow:SetTexture("Interface\\Cooldown\\star4")
            hlFrame.glow:SetBlendMode("ADD")
            hlFrame.num = hlFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
            hlFrame.num:SetPoint("CENTER")
            hlFrame:SetScript("OnUpdate", function(f)
                local a = 0.55 + 0.45 * math.sin(GetTime() * 6)
                local c = ns.colors.glow or { 0.3, 1, 0.3 }
                f.ring:SetVertexColor(c[1], c[2], c[3], a)
                f.glow:SetVertexColor(c[1], c[2], c[3])
                f.glow:SetAlpha(a)
            end)
        end
        if cx then
            hlFrame:SetFrameStrata("FULLSCREEN_DIALOG")
            local sz = 34 / scale
            hlFrame:SetSize(sz, sz)
            hlFrame.glow:SetSize(sz * 2.2, sz * 2.2)
            hlFrame.num:SetText(highlight.num and tostring(highlight.num) or "")
            hlFrame.num:SetScale(1 / scale)
            hlFrame:ClearAllPoints()
            hlFrame:SetPoint("CENTER", canvas, "TOPLEFT", cx * cw, -cy * ch)
            hlFrame:Show()
        else
            hlFrame:Hide()
        end
    elseif hlFrame then
        hlFrame:Hide()
    end
end

local drive = 0
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(_, e)
    drive = drive + e
    if drive < 0.25 then return end
    drive = 0
    local ok, err = pcall(Overlay)
    if not ok then Warn("mapWarned", "map overlay", err) end
    pcall(Nav.HoverTip)
end)

-- Pointing at a stop with no way there (on the world map): a tooltip that says what to turn on.
local tipOwned = false
function Nav.HoverTip()
    local st
    if route and WorldMapFrame and WorldMapFrame:IsShown() and not (ns.MouseOnOurWindow and ns.MouseOnOurWindow()) then
        local _, _, s2 = ns.StopAtCursor()
        if s2 and s2.unreachable then st = s2 end
    end
    if st then
        GameTooltip:SetOwner(UIParent, "ANCHOR_CURSOR")
        GameTooltip:SetText("Route unavailable", 1, 0.4, 0.4)
        GameTooltip:AddLine(st.name or "", 1, 1, 1)
        GameTooltip:AddLine(Nav.NeedsText(st), 1, 1, 1, true)
        GameTooltip:Show()
        tipOwned = true
    elseif tipOwned then
        tipOwned = false
        if GameTooltip:GetOwner() == UIParent then GameTooltip:Hide() end
    end
end

-- Why a stop can't be reached: "Turn on Zeppelins or Boats in Travel types."
function Nav.NeedsText(s)
    if s and s.needs and ns.Travel and ns.Travel.NeedsText then
        return ns.Travel.NeedsText(s.needs)
    end
    return "No way there is known yet. Talk to flight masters so OnMyWay GPS learns their flights."
end

function ns.RefreshOverlay()
    drive = 1
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
end

-- Point at a stop from a list (Route stops, Route window): t = { mapID, x, y, num } or nil.
-- Where a spot sits on the world map canvas: canvas frame, x, y (offsets from its top left), or nil.
function ns.CanvasPoint(t)
    if not (WorldMapFrame and WorldMapFrame:IsShown() and t and t.mapID) then return nil end
    local canvas = WorldMapFrame:GetCanvas()
    local cx, cy = ToCanvas(t.mapID, t.x, t.y)
    if not (canvas and cx) then return nil end
    return canvas, cx * canvas:GetWidth(), -cy * canvas:GetHeight()
end

-- The stop under the cursor on the world map: "plan" or "trip", its index, the stop (or nil).
function ns.StopAtCursor()
    if not (WorldMapFrame and WorldMapFrame:IsShown()) then return nil end
    local canvas = WorldMapFrame:GetCanvas()
    local left, top = canvas:GetLeft(), canvas:GetTop()
    if not (left and top) then return nil end
    local es = canvas:GetEffectiveScale()
    local mx, my = GetCursorPosition()
    mx, my = mx / es - left, my / es - top
    local sc = WorldMapFrame.ScrollContainer
    local scale = (sc and sc.GetCanvasScale and sc:GetCanvasScale()) or 1
    local reach = 14 / ((scale and scale > 0) and scale or 1)
    local best, bd
    local function try(kind, list, from)
        for i = from, #list do
            local st = list[i]
            if not st.auto then
                local _, x, y = ns.CanvasPoint(st)
                if x then
                    local d = math.sqrt((x - mx) ^ 2 + (y - my) ^ 2)
                    if d <= reach and (not bd or d < bd) then best, bd = { kind, i, st }, d end
                end
            end
        end
    end
    if route then try("trip", route.stops, route.idx) end
    if ns.stops then try("plan", ns.stops, 1) end
    if best then return best[1], best[2], best[3] end
end

function ns.HighlightStop(t)
    if t and t.mapID and t.x and t.y then
        highlight = { mapID = t.mapID, x = t.x, y = t.y, num = t.num }
    else
        highlight = nil
    end
    ns.RefreshOverlay()
end

-- A temporary green marker (a search result, or the spot you just double-clicked).
function ns.SetPreview(t)
    if t and t.mapID and t.x and t.y then
        preview = { mapID = t.mapID, x = t.x, y = t.y }
        previewUntil = GetTime() + 120
    else
        preview = nil
    end
    ns.RefreshOverlay()
end

----------------------------------------------------------------------
-- Minimap line
----------------------------------------------------------------------
local function HideMini()
    for _, l in ipairs(miniSegs) do l:Hide() end
    for _, d in ipairs(miniLater) do d:Hide() end
    if miniDot then miniDot:Hide() end
    if ns.RideMark then ns.RideMark.HideMini() end
end

-- Yards from the minimap's middle to its edge, as the game reports it (right indoors and in cities
-- too); the outdoor zoom table only if the game can't say.
local function MiniViewRadius()
    if C_Minimap and C_Minimap.GetViewRadius then
        local ok, r = pcall(C_Minimap.GetViewRadius)
        if ok and IsNum(r) and r > 0 then return r end
    end
    return (MINI_DIAMETER[Minimap:GetZoom() or 0] or 400) / 2
end

-- The part of the screen where the minimap shows, in the minimap's own units: its radius, and where
-- its middle is from the minimap's middle. Usually the minimap itself. A minimap addon that zooms out
-- further than the game (OpenMap Mini) paints a bigger map and shrinks the game's minimap in its
-- middle, centred on the bigger frame; then that frame is what shows.
function ns.IsGameMinimapFrame(rel)
    local cluster = _G.MinimapCluster
    local cont = _G.MinimapContainer or (cluster and cluster.MinimapContainer)
    local f, depth = rel, 0
    while type(f) == "table" and depth < 8 do
        if f == cluster or f == cont or f == _G.MinimapBackdrop then return true end
        local n = f.GetName and f:GetName()
        if n and n:find("^Minimap") then return true end
        f = f.GetParent and f:GetParent() or nil
        depth = depth + 1
    end
    return false
end

local function MiniView(w)
    local radius = w / 2 - 4
    if Minimap:GetNumPoints() ~= 1 then return radius, 0, 0 end
    local point, rel = Minimap:GetPoint(1)
    if point ~= "CENTER" or type(rel) ~= "table" or rel == UIParent or not rel.GetWidth then
        return radius, 0, 0
    end
    -- (batch 38) the game's own minimap container is wider than the minimap but is no zoomed-out
    -- minimap add-on's frame: its circle would be too big
    -- (batch 38b: the game's container has no global name, so go by who it is: the cluster, its
    -- container, or anything inside the cluster)
    if ns.IsGameMinimapFrame(rel) then return radius, 0, 0 end
    local ms, rs, rw = Minimap:GetEffectiveScale(), rel:GetEffectiveScale(), rel:GetWidth()
    if not (IsNum(ms) and IsNum(rs) and IsNum(rw) and ms > 0) then return radius, 0, 0 end
    local big = rw * rs / ms
    if big < w * 1.2 then return radius, 0, 0 end
    local mx, my = Minimap:GetCenter()
    local rx, ry = rel:GetCenter()
    if not (IsNum(mx) and IsNum(my) and IsNum(rx) and IsNum(ry)) then return radius, 0, 0 end
    return big / 2 - 4, (rx * rs - mx * ms) / ms, (ry * rs - my * ms) / ms, true
end
ns.MiniView = MiniView   -- (the minimap button and the minimap double-click use the same area)

-- `ride` (batch 50): the current leg is this ride: its line ahead of you, as on the world map
local function UpdateMini(pn, pw, dest, pc, ride)
    if not Minimap then return end
    if not miniHost then
        -- (beside the minimap, not on it: a frame on it fades and clips with it)
        miniHost = CreateFrame("Frame", nil, Minimap:GetParent() or UIParent)
        miniHost:SetAllPoints(Minimap)
        miniDot = NewMarker(miniHost)
        StyleMarker(miniDot, "current", nil, 12, 1)
    end
    miniHost:SetFrameStrata(Minimap:GetFrameStrata())
    miniHost:SetFrameLevel(Minimap:GetFrameLevel() + 6)
    local w = Minimap:GetWidth()
    if not Minimap:IsVisible() or not IsNum(w) or w < 4 then
        miniHost:Hide()
        return
    end
    local radius, ox, oy = MiniView(w)
    if ox * ox + oy * oy >= radius * radius then        -- you're outside the shown area (map dragged away)
        miniHost:Hide()
        return
    end
    miniHost:Show()
    local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = (GetPlayerFacing and Plain(GetPlayerFacing())) or 0
    local pxPerYd = (w / 2) / MiniViewRadius()
    local cf, sf = math.cos(facing), math.sin(facing)
    local function proj(n, ww)
        local east, north = -(ww - pw), n - pn
        local right, up = east, north
        if rotate then right, up = east * cf + north * sf, -east * sf + north * cf end
        return right * pxPerYd, up * pxPerYd
    end
    local function inside(x, y)
        local dx, dy = x - ox, y - oy
        return dx * dx + dy * dy <= radius * radius
    end
    local list = { { 0, 0 } }
    local ends = false
    local targets = {}
    local path = route.paths[route.idx]
    if path == nil and route.prevPath and route.prevPath.idx == route.idx then path = route.prevPath.path end
    local pending = path == nil and not ride and ns.Terrain and ns.terrain and true or false
    if ride then
        list = {}                                        -- (drawn further down, see `rideLine`)
    elseif path then
        -- (the rounded line, from the next point on: see Smooth)
        -- (batch 50: from your place on it, see LineStart)
        local from = route.nextPt or 2
        local st = LineStart(path, pn, pw)
        if st then
            if not st.me then list = {} end
            targets[1] = { x = st.x, y = st.y, src = st.p.src, gapAfter = st.p.gapAfter }
            from = math.min(from, st.i)
        end
        for k, q in ipairs(Smooth(path)) do
            if st and k > st.k or not st and q.i >= from then targets[#targets + 1] = q.p.x == q.x and q.p.y == q.y and q.p or { x = q.x, y = q.y, src = q.p } end
        end
        SetReach(path)
    else
        targets[1] = { x = dest.n, y = dest.w, nolayer = true }
    end
    if list[1] then list[1][3] = "me" end
    -- the whole rest of the leg: a part that leaves the shown circle and comes back into it (down
    -- a lift and back under you) is drawn too, each segment clipped to the circle
    for i, p in ipairs(targets) do
        local rx, ry = proj(p.x, p.y)
        list[#list + 1] = { rx, ry, p }
        if i == #targets then ends = inside(rx, ry) end
    end
    local n, laterNow = 0, false
    local function seg(x1, y1, x2, y2, col)
        n = n + 1
        local l = miniSegs[n]
        if not l then
            l = miniHost:CreateLine(nil, "OVERLAY")
            l:SetThickness(2)
            miniSegs[n] = l
        end
        col = col or (pending and COLORS.pending or GOLD)
        l:SetDrawLayer("OVERLAY", laterNow and 1 or 4)     -- (the current leg on top of the later ones)
        l:SetColorTexture(col[1], col[2], col[3], col[4])
        l:SetStartPoint("CENTER", Minimap, x1, y1)
        l:SetEndPoint("CENTER", Minimap, x2, y2)
        l:Show()
    end
    local function clip(ax, ay, bx, by)
        -- the part of a..b inside the shown circle, or nil
        local dx, dy = bx - ax, by - ay
        local fx, fy = ax - ox, ay - oy
        local A = dx * dx + dy * dy
        if A <= 0 then return nil end
        local B = fx * dx + fy * dy
        local C = fx * fx + fy * fy - radius * radius
        local disc = B * B - A * C
        if disc <= 0 then return nil end
        local sq = math.sqrt(disc)
        local t1, t2 = math.max(0, (-B - sq) / A), math.min(1, (-B + sq) / A)
        if t1 >= t2 then return nil end
        return ax + t1 * dx, ay + t1 * dy, ax + t2 * dx, ay + t2 * dy
    end
    local noWay = route.paths[route.idx] == false or route.straight[route.idx]
    for i = 1, #list - 1 do
        local a, b = list[i], list[i + 1]
        local x1, y1, x2, y2 = clip(a[1], a[2], b[1], b[2])
        if not x1 then
            -- (outside the shown circle)
        elseif pending then Dashes(x1, y1, x2, y2, 4, 3, seg)                           -- dashed: not worked out yet
        elseif Off(a[3]) or Off(b[3]) then                                                 -- another level than yours
            Styled(ns.LineStyle("floor"), x1, y1, x2, y2, 0.6, function(p1, q1, p2, q2) seg(p1, q1, p2, q2, COLORS.floor) end)
        elseif noWay or (type(a[3]) == "table" and a[3].gapAfter) then                   -- no known way: dotted
            Styled("dotted", x1, y1, x2, y2, 0.6, seg)
        else
            Styled(ns.LineStyle("line"), x1, y1, x2, y2, 0.6, seg)
        end
    end
    -- a ride's points on the minimap: { x, y, how much of the line is left from there (see Dashes) }
    local function ridePts(pts, X, Y)
        local Q = {}
        for i = #pts, 1, -1 do
            local x, y = proj(pts[i][X], pts[i][Y])
            local nx = Q[i + 1]
            Q[i] = { x, y, nx and nx[3] + math.sqrt((nx[1] - x) ^ 2 + (nx[2] - y) ^ 2) or 0 }
        end
        return Q
    end
    local function rideKey(s) return COLORS["ride_" .. tostring(s.ride)] and ("ride_" .. s.ride) or "ride" end
    if ride and ride.line then
        local ahead, st = RideAhead(ride, pc, pn, pw)
        local pts, key = {}, rideKey(ride)
        local l1 = ride.line[1]
        -- (not on board yet: from you to where it leaves, when that's close by)
        if st and st.me or not st and not ride.mark and l1 and l1.c == pc and (l1.x - pn) ^ 2 + (l1.y - pw) ^ 2 <= RIDE_NEAR * RIDE_NEAR then
            pts[1] = { c = pc, x = pn, y = pw }
        end
        if st then pts[#pts + 1] = st end
        local rl = ns.RideMark and ns.RideMark.Line(ride) or ride.line
        for k = ahead, #rl do pts[#pts + 1] = rl[k] end
        if dest.n and not (st and st.done) then pts[#pts + 1] = { c = dest.c, x = dest.n, y = dest.w } end
        local Q = ridePts(pts, "x", "y")
        for i = 1, #pts - 1 do
            local a, b = pts[i], pts[i + 1]
            if a.c == pc and b.c == pc then
                local q = Q[i]
                local x1, y1, x2, y2 = clip(q[1], q[2], Q[i + 1][1], Q[i + 1][2])
                local col = a.jump and Faint(COLORS[key]) or COLORS[key]
                if x1 then Styled(SegStyle(key, true), x1, y1, x2, y2, 0.6, function(p1, q1, p2, q2) seg(p1, q1, p2, q2, col) end,
                    q[3] - math.sqrt((x1 - q[1]) ^ 2 + (y1 - q[2]) ^ 2)) end
            end
        end
    end
    -- the vehicle itself, under the line and your arrow (RideMark.lua)
    if ns.RideMark then
        local _, _, _, far = MiniView(w)
        local m = ride and (ride.mark or ns.RideMark.Ship(ride))
        ns.RideMark.Mini(miniHost, m and m.c == pc and m or nil, proj, ride and COLORS[rideKey(ride)], radius, ox, oy, far, rotate and 0 or facing)
    end
    if ride and dest.n and dest.c == pc then
        local rx, ry = proj(dest.n, dest.w)
        list[1], ends = { rx, ry }, inside(rx, ry)
    end
    -- the legs after this one, thinner and in the "later" colour, with their stop markers
    laterNow = true
    local nm = 0
    if pc and not (ns.db and ns.db.miniLater == false) then
        -- (on board before it leaves: the ride drawn above is the leg after yours)
        local at = ride and route.stops[route.idx + 1] == ride and route.idx + 1 or route.idx
        local prevC, prevN, prevW = StopWorld(route.stops[at])
        for j = at + 1, math.min(#route.stops, at + 25) do
            local s = route.stops[j]
            local c, sn, sw = StopWorld(s)
            local pts = {}
            if s.unreachable then
                pts = nil
            elseif s.ride then
                for _, q in ipairs(ns.RideMark and ns.RideMark.Line(s) or s.line or {}) do pts[#pts + 1] = { q.c, q.x, q.y, nil, q.jump } end
                pts[#pts + 1] = { c, sn, sw }
            else
                local path = route.paths[j]
                if path then
                    for _, q in ipairs(path) do pts[#pts + 1] = { q.c or c, q.x, q.y, q } end
                else
                    pts[1] = { prevC, prevN, prevW }
                    pts[2] = { c, sn, sw }
                end
            end
            if pts and not s.ride and not route.paths[j] then pts.straight = true end
            local Q = s.ride and pts and sn and ridePts(pts, 2, 3)
            for i = 1, pts and #pts - 1 or 0 do
                local a, b = pts[i], pts[i + 1]
                if a[1] == pc and b[1] == pc and a[2] and b[2] then
                    local ax, ay = proj(a[2], a[3])
                    local bx, by = proj(b[2], b[3])
                    local x1, y1, x2, y2 = clip(ax, ay, bx, by)
                    if x1 then
                        local key = s.ride and rideKey(s) or "later"
                        local col = a[5] and Faint(COLORS[key]) or COLORS[key]
                        -- (not by your floor: that only counts on the leg you're on, batch 37)
                        local forced = pts.straight or (type(a[4]) == "table" and a[4].gapAfter)
                        Styled(SegStyle(key, forced), x1, y1, x2, y2, 0.6, function(p1, q1, p2, q2) seg(p1, q1, p2, q2, col) end,
                            Q and Q[i][3] - math.sqrt((x1 - ax) ^ 2 + (y1 - ay) ^ 2) or nil)
                    end
                end
            end
            if c == pc and sn then
                local mx, my = proj(sn, sw)
                if inside(mx, my) and not s.auto then
                    nm = nm + 1
                    local d = miniLater[nm]
                    if not d then
                        d = NewMarker(miniHost)
                        miniLater[nm] = d
                    end
                    StyleMarker(d, "stop", (DisplayNumber(j)), 11, 1)
                    d.stopIdx = j
                    d:ClearAllPoints()
                    d:SetPoint("CENTER", Minimap, "CENTER", mx, my)
                    d:Show()
                end
            end
            prevC, prevN, prevW = c, sn, sw
        end
    end
    for i = nm + 1, #miniLater do miniLater[i]:Hide() end
    for i = n + 1, #miniSegs do miniSegs[i]:Hide() end
    StyleMarker(miniDot, "current", nil, 12, 1)
    local last = list[#list]
    miniDot:ClearAllPoints()
    if last then miniDot:SetPoint("CENTER", Minimap, "CENTER", last[1], last[2]) end
    miniDot:SetShown(ends)
    miniDot.stopIdx = route.idx
end

-- The stop marker under the cursor on the minimap: "trip", its index, the stop (or nil).
function ns.MiniStopAtCursor()
    if not (route and miniHost and miniHost:IsShown()) then return nil end
    local function hit(d)
        return d and d:IsShown() and d.stopIdx and route.stops[d.stopIdx] and d:IsMouseOver(5, -5, -5, 5)
    end
    for _, d in ipairs(miniLater) do
        if hit(d) then return "trip", d.stopIdx, route.stops[d.stopIdx] end
    end
    if hit(miniDot) and not route.stops[miniDot.stopIdx].auto then return "trip", miniDot.stopIdx, route.stops[miniDot.stopIdx] end
end

-- The spot under the cursor on the minimap, as { mapID, x, y } (nil when it can't be told).
function ns.MinimapSpot()
    if not (Minimap and Minimap:IsVisible()) then return nil end
    if not Nav.calibrated then pcall(Calibrate) end
    local pm, px, py = Nav.PlayerPos()
    if not pm then return nil end
    local c, pn, pw = WorldPos(pm, px, py)
    if not c then return nil end
    local w = Minimap:GetWidth()
    local sc = Minimap:GetEffectiveScale()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    if not (IsNum(w) and w > 0 and mx and cx) then return nil end
    local ydPerPx = MiniViewRadius() / (w / 2)
    local right, up = (cx / sc - mx) * ydPerPx, (cy / sc - my) * ydPerPx
    local east, north = right, up
    if GetCVar and GetCVar("rotateMinimap") == "1" then
        local f = (GetPlayerFacing and Plain(GetPlayerFacing())) or 0
        local cf, sf = math.cos(f), math.sin(f)
        east, north = right * cf - up * sf, right * sf + up * cf
    end
    local m, x, y = ns.MapFromWorld(c, pn + north, pw - east)
    if not m then return nil end
    local t = { mapID = m, x = x, y = y, point = true, name = ns.PointName and ns.PointName(m, x, y) or nil }
    return ns.Dest and ns.Dest.Deeper and ns.Dest.Deeper(t, true) or t
end

----------------------------------------------------------------------
-- Walking paths: one per leg, worked out in small slices so the game doesn't stutter
----------------------------------------------------------------------
local bridgesSet = {}
-- Swimming (Travel types) and how strongly routes keep to roads (Options > General).
ns.ROAD_PREFS = {
    -- (batch 63: "None" was "Normal" (road 0.4): now no pull toward roads at all, the shortest way. A saved
    -- "normal" counts as None.)
    { key = "none", label = "None", road = 1, h = 1, exp = 150000 },
    { key = "strong", label = "Strong", road = 0.25, h = 0.45, exp = 220000 },
    { key = "max", label = "Roads Whenever Possible", road = 0.12, h = 0.3, exp = 300000 },
}
function ns.RoadPref()
    local k = ns.db and ns.db.roads
    if k == "normal" then k = "none" end
    for _, p in ipairs(ns.ROAD_PREFS) do if p.key == k then return p end end
    return ns.ROAD_PREFS[2]   -- (new users: Strong; a saved choice always wins)
end
function ns.SetRoadPref(key)
    if ns.db then ns.db.roads = key end
    ns.ApplyTerrainPrefs()
    if Nav.ResetAllPaths then Nav.ResetAllPaths() end
    if ns.RefreshTravelMenu then ns.RefreshTravelMenu() end
    for _, f in ipairs(ns.roadButtons or {}) do pcall(f) end   -- (the Trip window's roads button)
    if ns.SyncOptions then ns.SyncOptions() end
end
function ns.ApplyTerrainPrefs()
    local TR = ns.Terrain
    if not TR then return end
    TR.swim = (ns.db and ns.db.allowSwim) and 2.5 or 25
    local p = ns.RoadPref()
    TR.road, TR.hscale, TR.maxExp = p.road, p.h, p.exp
end

local JOB_MS = 5
-- the floor place (Floors.lua) of a path's point
local function PointPlace(q, c)
    local FL = ns.Floors
    if not (q.fl and q.z and FL and FL.At and FL.Cells) then return nil end
    local a, r, col = FL.At(q.c or c, q.x, q.y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    local b, bd
    for j = 1, e and #e or 0 do
        local d = math.abs(e[j] - q.z)
        if d <= 2.5 and (not bd or d < bd) then b, bd = j, d end
    end
    return b and { a = a, r = r, col = col, f = b } or nil
end
-- `tail` (batch 45) = { path, k }: the line you drifted off and its next checkpoint: only the way to
-- that point is worked out, and the rest of the old line goes on from there.
local function StartJob(idx, from, to, fromMap, toMap, pa, pb, tail)
    local t0 = 0
    -- (each frame gives the search JOB_MS milliseconds; see the job frame in Build)
    local function ceder() return debugprofilestop() - t0 > JOB_MS end
    if ns.Floors and not bridgesSet[from.c] and ns.terrain[from.c] then
        bridgesSet[from.c] = true
        ns.Terrain.SetBridges(ns.terrain[from.c], ns.Floors.BridgeCells(from.c))
        -- (links of the ground grid that walls cut: Data\Floors*.lua, ns.groundCuts)
        if ns.Terrain.SetCuts and ns.Floors.GroundCuts then ns.Terrain.SetCuts(ns.terrain[from.c], ns.Floors.GroundCuts(from.c)) end
        -- (the gaps in roads stored as dashed lines: Data\RoadLinks.lua)
        if ns.Terrain.SetRoadLinks and ns.roadLinks then ns.Terrain.SetRoadLinks(ns.terrain[from.c], ns.roadLinks[from.c]) end
    end
    -- (bridge spans and city canals: Data\Bridges.lua)
    if ns.Terrain.UseBridgeData then ns.Terrain.UseBridgeData(ns.terrain[from.c], from.c) end
    local function terrain(a, b) return ns.Terrain.Path(ns.terrain, a, b, ns.Terrain.maxExp or 150000, ceder) end
    local function search(a, b, qa, qb)
        qa, qb = qa or a == from and pa or nil, qb or b == to and pb or nil
        -- (test: the walk grid made from the game's collision, /omw grid on: WalkGrid.lua)
        local WG = ns.WalkGrid
        if WG and WG.On() and WG.Has(a.c) then
            local p = WG.Search(a, b, qa, qb, ceder)
            if p then return p end
        end
        -- (upper floors, undergrounds, city levels at either end: Floors.lua)
        if ns.Floors then
            return ns.Floors.Path(a, b, qa, qb, terrain, ceder)
        end
        return terrain(a, b)
    end
    pathJob = {
        co = coroutine.create(function()
            -- (the buildings at both ends, unpacked over a few frames)
            if ns.Floors and ns.Floors.Warm then
                local function pause() if ceder() then coroutine.yield() end end
                ns.Floors.Warm(from.c, from.x, from.y, 0, pause)
                ns.Floors.Warm(to.c, to.x, to.y, 0, pause)
            end
            if tail then
                local q = tail.path[tail.k]
                local r = search(from, { c = from.c, x = q.x, y = q.y }, nil, PointPlace(q, from.c))
                if type(r) == "table" and #r >= 2 and not Nav.HasGap(r)
                    and PathLen(r) <= 3 * math.sqrt((q.x - from.x) ^ 2 + (q.y - from.y) ^ 2) + 60 then
                    local out = { swim = r.swim and tail.path.swim }
                    for i = 1, #r - 1 do out[i] = r[i] end
                    for i = tail.k, #tail.path do out[#out + 1] = tail.path[i] end
                    return out
                end
            end
            -- (ways in and out of cities and underground places: Gates.lua)
            if ns.Gates then return ns.Gates.Path(from, fromMap, to, toMap, search) end
            return search(from, to)
        end),
        idx = idx, owner = route, from = from,
        begin = function() t0 = debugprofilestop() end,
    }
end

-- Travel is planned from straight lines (Travel.lua: a walk is the straight line x 1.3). When the
-- walk to one of your own stops turns out much longer than that (a lake, a mountain in the way),
-- the real length is kept for that stop and its travel is planned again: a flight may beat the
-- walk now. And when that plan's own last walk (from where you land) is long too, it is measured
-- and planned once more, which may go back to walking. At most two per stop, so it never goes round.
-- (batch 32) A walk is measured by its time, not only its length: the stretch that swims counts at
-- swim speed (WalkYards). And when the measured walk and a travel plan come out close (the travel
-- plan's own walks are still guesses at 1.3 x the straight line), the travel plan is tried and its
-- walks measured too: the faster of the two is kept (s.trial; s.noTravel = walking won).
local REPLAN_RATIO, REPLAN_YD, REPLAN_MAX = 1.8, 250, 2
local TRIAL_CLOSE = 1.25          -- a travel plan up to this much slower (by its guesses) is tried
-- a found path as yards walked at the planning speed (the share that swims counts as more), and
-- that speed
local function WalkYards(p)
    local len = PathLen(p)
    local share = WetShare(p)
    local sp = ns.Travel and ns.Travel.Speed and ns.Travel.Speed() or 7
    return len * (1 - share) + len * share * sp / SWIM_SPEED, sp
end
local function Near(a, b, yd) return a.c == b.c and (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 <= yd * yd end
-- the measured detours for stop s, for Travel.lua (nil: none)
local function DetourFor(s)
    local list = s.walkFix
    if not list then return nil end
    return function(v)
        for _, m in ipairs(list) do if v and Near(m, v, 300) then return m.ratio end end
    end
end
local TOWER_STAIRS = 130
local function LongWalk(j, res)
    local s = route.stops[j.idx]
    if not s or s.auto or Ride(s) or route.straight[j.idx] then return false end
    if s.walkFix and #s.walkFix >= REPLAN_MAX then return false end
    local T = ns.Travel
    local c, n, w = StopWorld(s)
    local f = j.from
    if not (T and T.Plan and c and f and c == f.c) then return false end
    local d = math.sqrt((n - f.x) ^ 2 + (w - f.y) ^ 2)
    local len, sp = WalkYards(res)
    -- (batch 44: the stairs down a zeppelin's tower are no detour another plan could save)
    local pv = route.stops[j.idx - 1]
    if pv and pv.ride == "zeppelin" then len = math.max(d, len - TOWER_STAIRS) end
    if d < 1 or len < d * REPLAN_RATIO or len - d * 1.3 < REPLAN_YD then return false end
    s.walkFix = s.walkFix or {}
    table.insert(s.walkFix, { c = f.c, x = f.x, y = f.y, ratio = len / d })
    -- (you picked walking or travel for this stop with its Alt button: that stays)
    if s.pick then return false end
    -- the last walk of a travel plan: its estimate was wrong, so plan again
    local prev = route.stops[j.idx - 1]
    if prev and prev.auto then return true end
    if s.noTravel then return false end
    -- a plain walk: only plan again if the real length changes the answer (planning resets every
    -- leg's path)
    local goal = { c = c, x = n, y = w }
    local first = j.idx == route.idx
    local steps = T.Plan(f, goal, { first = first, detour = DetourFor(s) })
    if steps then return true end
    -- (batch 32: close: try the travel plan, measure its walks, keep the faster)
    if not s.trial and T.Plan(f, goal, { first = first, detour = DetourFor(s), close = TRIAL_CLOSE }) then
        s.trial = { walk = len / sp }
        return true
    end
    return false
end

-- (batch 32) A travel plan being tried against a measured walk (s.trial): once every leg of it is
-- worked out, its time (rides as planned, walks as measured, swims at swim speed) is weighed
-- against the walk's. Returns the stop when walking turned out faster (travel is then planned again
-- without it), or false.
local function CheckTrial()
    for k = route.idx, #route.stops do
        local s = route.stops[k]
        if s.trial and not s.trial.done and not s.auto and not Ride(s) then
            local i0 = k
            while i0 > route.idx and route.stops[i0 - 1].auto do i0 = i0 - 1 end
            if i0 == k or s.pick then
                s.trial.done = true                 -- (no travel came of it, or you picked with Alt)
            else
                local total, ready, fly = 0, true, false
                for i = i0, k do
                    local st = route.stops[i]
                    if Ride(st) then
                        total = total + (st.s or 0)
                        if st.ride == "flight" then fly = true end
                    else
                        local p = route.paths[i]
                        if p == nil then ready = false break end
                        if type(p) ~= "table" or #p < 2 or route.straight[i] then total = math.huge break end
                        local yd, sp = WalkYards(p)
                        total = total + yd / sp
                    end
                end
                if ready then
                    s.trial.done, s.trial.travel, s.trial.fly = true, total, fly
                    local walk = s.trial.walk
                    -- (a plan with a flight also wins a close call: Travel.lua T.Margin)
                    local slack = (fly and ns.Travel and ns.Travel.Margin) and ns.Travel.Margin(walk) or 0
                    if total > walk + slack then
                        s.noTravel = true
                        return s
                    end
                    local close = fly and ns.Travel.Close and ns.Travel.Close(total, walk)
                    if close then
                        s.alt, s.altSaid = { kind = "walk", sec = walk }, "walk"
                        if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
                    end
                    ns.Print(("Measured both ways to %s: %s (%s) %s walking (%s)%s."):format(
                        ns.OneLine(s.name or "that stop"), fly and "flying" or "the travel plan", ns.ShortTime(total),
                        close and "is close to" or "beats",
                        ns.ShortTime(walk),
                        close and ", so it flies. The Alt button on its row in the Trip window switches it to walking" or ""))
                end
            end
        end
    end
    return false
end

-- (batch 35) Does a path hold a stretch with no known way (a straight guess: gapAfter)?
function Nav.HasGap(path)
    if type(path) ~= "table" then return false end
    -- (batch X: second value: every such stretch is a short climb too steep to walk, WalkGrid.lua G.climb)
    local climb = false
    for i = 1, #path - 1 do
        if path[i].gapAfter then
            if not path[i].climb then return true, false end
            climb = true
        end
    end
    return climb, climb
end
-- (batch 35) A failed or partly failed search, said once per stop and route in chat: the line
-- shows it dotted, never as a normal route.
local function SayNoWay(idx, part, climb)
    route.noWaySaid = route.noWaySaid or {}
    local s = route.stops[idx]
    if not s or route.noWaySaid[s] then return end
    route.noWaySaid[s] = true
    local name = ns.OneLine(s.name or "that stop")
    if climb then
        ns.Problem(("The way to %s has a short climb too steep to walk, and no other way up is known. It is dotted on the map: try jumping up there."):format(name))
    elseif part then
        ns.Problem(("No walking way was found for part of the walk to %s (walls, cliffs or water the map can't get past). That part is a dotted straight line: it is not a real way, so find your own way there by eye."):format(name))
    else
        ns.Problem(("No walking way was found to %s. A dotted straight line is shown: it is not a real way, so find your own way there by eye."):format(name))
    end
end

local SWIM_NEED = 2         -- (batch 35) steps of open water in a row (about 33 yd) that need Swimming
local function StepJob()
    local j = pathJob
    if not j then return end
    if j.owner ~= route then pathJob = nil return end
    j.begin()
    local ok, res = coroutine.resume(j.co)
    if coroutine.status(j.co) == "dead" then
        pathJob = nil
        -- (a straight line from an earlier try of this leg doesn't stick to the new one: it used to
        -- keep "No walking way known" up after a reroute had found the way, until the stops moved)
        route.straight[j.idx] = nil
        if ok and type(res) == "table" and #res >= 2 then
            -- a path that swims a lot where the straight line doesn't is the map data's walls, not a real way:
            -- show the straight line instead of sending you into the sea. (Swimming on in Travel types:
            -- you asked for swims, so the path stays.)
            local swimOn = ns.db and ns.db.allowSwim
            if not swimOn and ns.Terrain.SwimsTooMuch(ns.terrain, res) then
                res = { res[1], res[#res] }
                route.straight[j.idx] = true
                if not route.warnedStraight then
                    route.warnedStraight = true
                    ns.Problem("The only walking way found here goes through the sea, so a straight line is shown. Follow the land and the roads by eye.")
                end
            end
            -- (batch 35) Swimming off, and the way found still swims open water (SWIM_NEED steps or
            -- more in a row): there's no dry way (an island like Fenris Isle), so the stop is
            -- unavailable, with the same message and red "unavailable" as a stop across the sea
            -- with ships switched off. (Batch 30 swam there anyway.)
            local js = route.stops[j.idx]
            -- (batch 59: not when you're in the water already: the swim to land is no choice)
            -- (nor from a boat's deck to the dock it lies at, for the ride back: the data has only water there)
            local r1, r2 = type(res) == "table" and res[1], type(res) == "table" and res[#res]
            local atDock = r1 and r2 and js and js.auto and ShipRide(route.stops[j.idx + 1]) and (r1.x - r2.x) ^ 2 + (r1.y - r2.y) ^ 2 <= 45 * 45
            if not swimOn and not atDock and not route.straight[j.idx] and js and not Ride(js) and not (IsSwimming and IsSwimming())
                and ns.Terrain.SwimRun and ns.Terrain.SwimRun(ns.terrain, res) >= SWIM_NEED then
                js.unreachable, js.needs = true, { ns.Travel and ns.Travel.Label and ns.Travel.Label("swim") or "Swimming" }
                -- (a travel plan's last walk: the stop it leads to is the one that can't be reached)
                local k = j.idx
                while route.stops[k] and route.stops[k].auto and route.stops[k + 1] do k = k + 1 end
                local target = route.stops[k]
                if target ~= js then target.unreachable, target.needs = true, js.needs end
                route.swimSaid = route.swimSaid or {}
                if not route.swimSaid[target] then
                    route.swimSaid[target] = true
                    ns.Problem(("Route unavailable to %s: it can only be reached by swimming. %s"):format(
                    ns.OneLine(target.name or "that stop"), ns.Travel and ns.Travel.NeedsText(js.needs) or ""))
                end
                res = false
            end
        end
        if ok and type(res) == "table" and #res >= 2 then
            route.paths[j.idx] = res
            if route.prevPath and route.prevPath.idx == j.idx then route.prevPath = nil end
            -- (batch 35) a stretch the search couldn't find a way for is drawn dotted: say so once
            local gap, climb = Nav.HasGap(res)
            if gap and not route.straight[j.idx] then SayNoWay(j.idx, true, climb) end
            if LongWalk(j, res) then
                local name = ns.OneLine(route.stops[j.idx].name or "that stop")
                local note = Nav.PlanTravel()
                ns.Print(("The walk to %s is much longer than the straight line (water or high ground in the way), so travel was planned again. %s")
                    :format(name, note or ""))
                return
            end
            local back = CheckTrial()
            if back then
                local walk, travel = back.trial.walk, back.trial.travel
                Nav.PlanTravel()
                ns.Print(("Measured both ways to %s: walking (%s) beats the travel plan (%s), so it walks."):format(
                    ns.OneLine(back.name or "that stop"), ns.ShortTime(walk), ns.ShortTime(travel)))
                return
            end
        else
            route.paths[j.idx] = false
            if not ok then Warn("pathWarned", "pathfinding", res) end
            if ok and not (route.stops[j.idx] and route.stops[j.idx].unreachable) then SayNoWay(j.idx, false) end
        end
        if j.idx == route.idx then
            route.nextPt = 2; route.pathTime = GetTime()
            -- where this leg was worked out from: with no way found (or only a straight line), it's
            -- tried again once you've moved on a bit (see Update)
            local f = j.from
            route.failAt = (route.paths[j.idx] == false or route.straight[j.idx]) and f
                and { idx = j.idx, c = f.c, x = f.x, y = f.y } or nil
        end
        -- tell once per route when every leg is worked out (the grey dashed lines were guesses)
        if not route.readySaid and Nav.AllLegsDone() then
            route.readySaid = true
            local text, good = Nav.WayText()
            if good then ns.Print("Route ready: follow the line.") else ns.Problem(text .. ".") end
        end
        ns.RefreshOverlay()
    end
end

-- Every leg gets a path: the current one from you, the later ones from the stop before them.
local function ManagePaths(pc, pn, pw)
    if not (ns.Terrain and ns.terrain) then return end
    if not pathJob then
        local cur = route.idx
        for j = cur, #route.stops do
            local s = route.stops[j]
            if s.unreachable and route.paths[j] == nil then route.paths[j] = false end
            if not Ride(s) and route.paths[j] == nil then
                local from, fromMap, pa
                local FL = ns.Floors
                if j == cur then
                    if pc then from = { c = pc, x = pn, y = pw } end
                    fromMap = Nav.PlayerPos()
                    pa = FL and FL.Current()
                else
                    local c, n, w = StopWorld(route.stops[j - 1])
                    if c then from = { c = c, x = n, y = w } end
                    fromMap = route.stops[j - 1].mapID
                    local ps = route.stops[j - 1]
                    pa = StopFloor(ps, c, n, w, fromMap)
                end
                if from then
                    local c, n, w = StopWorld(s)
                    if c and c == from.c then
                        local tail = j == cur and route.tail or nil
                        route.tail = nil
                        StartJob(j, from, { c = c, x = n, y = w }, fromMap, s.mapID, pa,
                            (StopFloor(s, c, n, w)), tail and tail.idx == j and tail.c == c and tail or nil)
                        break
                    else
                        route.paths[j] = false    -- another continent: no walking path
                    end
                end
            end
        end
    end
    StepJob()
end

----------------------------------------------------------------------
-- Hearthstone as part of a route
----------------------------------------------------------------------
-- Travel (Travel.lua plans it): before each of your stops, the fastest way there may add stops of
-- its own (auto = true): walk to a flight master, "Fly to ...", the Hearthstone, a boat... They
-- are planned again when you change the Travel menu or the order of your stops.
local function StripAuto(from)
    for j = #route.stops, from, -1 do
        if route.stops[j].auto then table.remove(route.stops, j) end
    end
end

local function MapPosOf(c, n, w)
    if ns.MapFromWorld then return ns.MapFromWorld(c, n, w) end
end

-- Returns a chat note about the plan (or nil).
function Nav.PlanTravel()
    if not route then return nil end
    local T = ns.Travel
    if not T then return nil end
    if not orient then Calibrate() end
    -- (stops you've already done: a walk to a flight master planned again and again while you stood
    -- next to it, opening the flight map each time, left a row of the same stop. Keep one.)
    for k = route.idx - 1, 2, -1 do
        local a, b = route.stops[k - 1], route.stops[k]
        if a.auto and b.auto and a.name == b.name then
            table.remove(route.stops, k)
            route.idx = route.idx - 1
        end
    end
    local pm, px, py = Nav.PlayerPos()
    local here
    if pm then
        local c, n, w = WorldPos(pm, px, py)
        if c then here = { c = c, x = n, y = w } end
    end
    -- in flight (or on a boat): the ride you're on stays, and the rest is planned from where it lands
    local cur = route.stops[route.idx]
    -- (batch 52: on board a boat or zeppelin too)
    local riding = cur and cur.ride and cur.auto and ((UnitOnTaxi and UnitOnTaxi("player"))
        or (ns.Aboard and ns.Aboard.Pinned(cur)))
    -- (any flight: a trip started, changed or worked out again in the air has the flight you're on as its first
    -- step, whichever it is, and goes on from where it lands. It used to be planned from the ground under you:
    -- a walk, or a flight from the flight master nearest there.)
    local fly = T.Flying and T.Flying()
    local flyStep, flyFrom
    route.flyPlan = fly
    if fly then flyStep, flyFrom = T.FlightStep(here) end
    if riding and flyStep and cur.ride == "flight" and cur.toName ~= flyStep.toName then riding = false end
    if riding then
        StripAuto(route.idx + 1)
        local c, n, w = StopWorld(cur)
        if c then here = { c = c, x = n, y = w } end
    else
        StripAuto(route.idx)
        -- (batch H) a trip started (or worked out again) on a boat or zeppelin, moving or docked: that ride
        -- is its first step, from the stop it left to its next, and the rest is planned from there. It used
        -- to be planned as a walk from wherever the ship was.
        local onShip = not fly and Nav.ShipUnderYou and Nav.ShipUnderYou(here)
        if flyStep then
            local st = flyStep
            local m, x, y = MapPosOf(st.c, st.x, st.y)
            if m then
                table.insert(route.stops, route.idx, { name = st.name, mapID = m, x = x, y = y, auto = true, ride = "flight",
                    line = st.line, s = st.s, exact = st.exact, wc = st.c, wn = st.x, ww = st.y, wo = orient, wz = st.z,
                    toName = st.toName, board = flyFrom, startedOn = "flight" })
                riding = true
                here = { c = st.c, x = st.x, y = st.y }
            end
        end
        if onShip then
            local st = onShip.step
            local sx, sy, sz = st.x, st.y, st.z
            if st.ride == "zeppelin" and ns.Floors and ns.Floors.Deck then
                local dx, dy, dz = ns.Floors.Deck(st.c, st.x, st.y, st.z)
                if dx then sx, sy, sz = dx, dy, dz end
            end
            local m, x, y = MapPosOf(st.c, sx, sy)
            if m then
                local b = onShip.board
                table.insert(route.stops, route.idx, { name = st.name, mapID = m, x = x, y = y, auto = true, ride = st.ride,
                    line = st.line, s = st.s, exact = ns.Aboard and ns.Aboard.RideTime and ns.Aboard.RideTime(st) and true or nil,
                    wc = st.c, wn = sx, ww = sy, wo = orient, wz = sz, sail = st.sail, dataSail = st.dataSail, via = st.via,
                    toName = st.toName, shipId = st.shipId, shipFrom = st.shipFrom, shipTo = st.shipTo,
                    board = { c = b.c, x = b.x, y = b.y, z = b.z }, startedOn = onShip.docked and "docked" or "moving" })
                riding = true
                here = { c = st.c, x = sx, y = sy }
            end
        end
    end
    -- (in the air, and where it lands isn't known: nothing to plan from. Update plans once you've landed.)
    if not riding and UnitOnTaxi and UnitOnTaxi("player") then
        route.paths, route.straight, route.nextPt, route.prevPath = {}, {}, nil, nil
        route.landPlan = true
        pathJob = nil
        ns.RefreshOverlay()
        return nil
    end
    route.landPlan = nil
    -- your inn, for the Hearthstone (only on the first leg, from where you stand)
    local inn
    local H = ns.Hearth
    if H and T.On("hearth") and not route.hearthUsed and H.Available() then
        local i = H.Inn()
        if i then
            local c, n, w = WorldPos(i.mapID, i.x, i.y)
            if c then inn = { c = c, x = n, y = w, name = i.name, wait = select(3, H.Available()) } end
        end
    end
    local notes, saved = {}, 0
    local j, from, first = route.idx + (riding and 1 or 0), here, not riding
    local elapsed = 0          -- (batch F) seconds from now to `from`, for ship times learned from your rides
    while j <= #route.stops do
        local s = route.stops[j]
        local c, n, w = StopWorld(s)
        if from and c then
            local to = { c = c, x = n, y = w }
            local steps, total, walk, fly
            s.alt = nil
            if s.pick == "walk" then
                -- (you picked walking with the Alt button: the travel plan is only the other choice)
                local st2, t2, _, f2 = T.Plan(from, to, { first = first, inn = inn, detour = DetourFor(s), force = true, at = elapsed })
                if st2 then
                    local tr = s.trial and s.trial.done and s.trial.travel
                    s.alt = { kind = f2 and "fly" or "travel", sec = (tr and tr ~= math.huge) and tr or t2 }
                end
                steps, total, walk = nil, 0, 0
            elseif s.noTravel and s.pick ~= "travel" then
                steps, total, walk = nil, 0, 0        -- (batch 32: measured, walking is faster)
            else
                steps, total, walk, fly = T.Plan(from, to, { first = first, inn = inn, detour = DetourFor(s),
                    close = s.trial and TRIAL_CLOSE or nil, force = s.pick == "travel" or nil, at = elapsed })
                -- (a flight that won a close call, or one you picked: walking is the other choice, with
                -- its measured time where it was measured)
                local mw = s.trial and s.trial.walk
                local mt = s.trial and s.trial.done and s.trial.travel
                if steps and fly and (s.pick == "travel" or (T.Close and T.Close(mt or total, mw or walk))) then
                    s.alt = { kind = "walk", sec = mw or walk }
                    if not s.pick and s.altSaid ~= "walk" then
                        s.altSaid = "walk"
                        notes.close = notes.close or {}
                        notes.close[#notes.close + 1] = ("%s (flying %s, walking %s)"):format(ns.OneLine(s.name or "a stop"),
                            ns.ShortTime(mt or total), ns.ShortTime(mw or walk))
                    end
                end
            end
            s.unreachable, s.needs = nil, nil
            if not steps and walk == math.huge then
                -- no way there with the travel you have switched on (e.g. across the sea without ships)
                s.unreachable = true
                s.needs = T.WouldHelp(from, to, { first = first, inn = inn })
                ns.Problem(("Route unavailable to %s. %s"):format(ns.OneLine(s.name or "that stop"), T.NeedsText(s.needs)))
            end
            if steps then
                local add = {}
                -- (batch 52) where each ride leaves from: the walk before it, else where the plan starts
                local board = { c = from.c, x = from.x, y = from.y }
                for si, st in ipairs(steps) do
                    -- (batch 41) the walk to a zeppelin ends up on its platform. The zeppelin's own
                    -- point is about 18 yards over it, where no floor is: that sent the walk to the
                    -- ground at the tower's foot, and the trip moved on to the ride down there.
                    -- (Only with a zeppelin to take there: some plans just walk past a tower.)
                    local sx, sy, sz, deck = st.x, st.y, st.z, nil
                    -- (batch 44) and a zeppelin ride ends on its platform, so the walk after it starts
                    -- up there and goes down the stairs.
                    -- (batch B: this used to be called `board` too, which hid the table above, so a ride never
                    -- had its boarding place)
                    local toShip = st.walk and st.kind == "zeppelin" and steps[si + 1] and steps[si + 1].ride == "zeppelin"
                    if (toShip or st.ride == "zeppelin") and ns.Floors and ns.Floors.Deck then
                        local dx, dy, dz = ns.Floors.Deck(st.c, st.x, st.y, st.z)
                        if dx then sx, sy, sz, deck = dx, dy, dz, toShip and dz or nil end
                    end
                    local m, x, y = MapPosOf(st.c, sx, sy)
                    if m then
                        add[#add + 1] = { name = st.name, mapID = m, x = x, y = y, auto = true, ride = st.ride ~= "hearth" and st.ride or nil,
                            hearth = st.ride == "hearth" or nil, spell = st.spell, line = st.line, s = st.s, boardKind = st.kind, exact = st.exact,
                            wc = st.c, wn = sx, ww = sy, wo = orient, wz = sz, deck = deck, sail = st.sail, dataSail = st.dataSail, via = st.via, toName = st.toName,
                            shipId = st.shipId, shipFrom = st.shipFrom, shipTo = st.shipTo,
                            board = st.ride and board or nil }
                        board = { c = st.c, x = sx, y = sy, z = deck, name = st.walk and st.name or nil }
                    else
                        add = nil
                        break
                    end
                end
                -- (a walk to where you already stand, e.g. the flight master beside you: no stop for it;
                -- under a zeppelin's platform you aren't there yet)
                local fl = ns.Floors and ns.Floors.Current()
                local deck = add and add[1] and add[1].deck
                local under = deck and not (fl and fl.z and math.abs(fl.z - deck) <= 2.5)
                if add and first and here and add[1] and not Ride(add[1]) and add[1].wc == here.c and not under
                    and math.sqrt((add[1].wn - here.x) ^ 2 + (add[1].ww - here.y) ^ 2) < 15 then
                    table.remove(add, 1)
                end
                if add then
                    for k = #add, 1, -1 do table.insert(route.stops, j, add[k]) end
                    j = j + #add
                    local rides = {}
                    for _, st in ipairs(steps) do if st.ride then rides[#rides + 1] = st.name end end
                    notes[#notes + 1] = ("to %s: %s"):format(s.name, table.concat(rides, ", then "))
                    if walk ~= math.huge then saved = saved + (walk - total) end
                    if first then inn = nil end            -- (one Hearthstone, one teleport)
                end
            end
            from = to
            local seg = (steps and total) or walk
            if seg and seg ~= math.huge then elapsed = elapsed + seg end
        end
        first = false
        j = j + 1
    end
    route.paths, route.straight, route.nextPt = {}, {}, nil
    pathJob = nil
    ns.RefreshOverlay()
    -- (close calls the flight won: said once per stop, with how to switch)
    local closeNote = notes.close and (" Close call, so it flies: %s. The Alt button on the stop's row in the Trip window switches to walking."):format(
        table.concat(notes.close, "; ")) or ""
    if #notes == 0 then return closeNote ~= "" and closeNote:sub(2) or nil end
    return ("Travel %s%s.%s"):format(table.concat(notes, "; "),
        saved > 60 and (" (%s faster than walking)"):format(T.Minutes(saved)) or "", closeNote)
end

-- "Alt: Walk ~4 min" / "Alt: Fly ~3 min": the Alt button's text for stop s (nil: no other choice)
function Nav.AltLabel(s)
    local a = s and s.alt
    if not a then return nil end
    local what = a.kind == "walk" and "Walk" or a.kind == "fly" and "Fly" or "Travel"
    local t = a.sec and a.sec ~= math.huge and ns.ShortTime(a.sec) or ""
    return "Alt: " .. what .. (t ~= "" and (" " .. t) or "")
end

-- The Alt button on a stop's row (RoutePanel.lua): switch stop i between its flight and walking,
-- when the two came out close (s.alt, set by PlanTravel and CheckTrial). Clicking again switches back.
function Nav.SwitchAlt(i)
    local s = route and route.stops[i]
    if not (s and s.alt) then return end
    if UnitOnTaxi and UnitOnTaxi("player") then
        ns.Problem("You're in the air: the plan for this stop can be switched once you've landed.")
        return
    end
    local toWalk = s.alt.kind == "walk"
    local other = s.alt.sec
    s.pick = toWalk and "walk" or "travel"
    s.altSaid = s.pick == "travel" and "walk" or nil
    Nav.PlanTravel()
    local name = ns.OneLine(s.name or "that stop")
    local now = toWalk and "walking" or (s.alt and s.alt.kind == "walk" and "flying" or "travel")
    ns.Print(("%s: now %s%s. Click %s on its row in the Trip window to switch back."):format(name, now,
        other and (" (%s)"):format(ns.ShortTime(other)) or "", s.alt and Nav.AltLabel(s) or "Alt"))
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
end

-- Plan the travel again (the Travel menu changed, stops moved...). why: said in chat.
function Nav.Replan(why)
    if not route then
        if why then ns.Print("Travel in routes: " .. why .. ".") end
        return
    end
    local note = Nav.PlanTravel()
    ns.Print((why and (why .. ". ") or "") .. (note or "Walking the whole way."))
end

-- (old name, kept for other files: the Hearthstone switch)
function Nav.SetHearth(on)
    if ns.Travel then ns.Travel.Set("hearth", on) end
end
function Nav.PlanHearth() return Nav.PlanTravel() end

----------------------------------------------------------------------
-- Arrow and per-tick update
----------------------------------------------------------------------
-- Direction styles (Options > General): "arrow" (turns to point the way) or "compass" (a strip:
-- the middle tick is where you face, the gold marker is the way to go and slides left or right).
local function Compass(rel)
    local st = arrow.strip
    local on = not (ns.db and ns.db.arrowStyle == "arrow") and arrow.mode == "arrow"
    st:SetShown(on and true or false)
    arrow.tex:SetShown(not on)
    -- (the theme's accent: the arrow's tint on the non-Classic themes, the distance, the marker)
    local look = ns.ThemeLook and ns.ThemeLook()
    local ar, ag, ab = 1, 0.82, 0.1
    if ns.AccentRGB then ar, ag, ab = ns.AccentRGB(ns.AccentKey and ns.AccentKey()) end
    if look and arrow.mode == "arrow" then arrow.tex:SetVertexColor(ar, ag, ab) else arrow.tex:SetVertexColor(1, 1, 1) end
    arrow.dist:SetTextColor(ar, ag, ab)
    st.accent = st.accent or {}
    st.accent[1], st.accent[2], st.accent[3] = ar, ag, ab
    local bg = look and look.bg
    st.bg:SetColorTexture(0, 0, 0, bg and math.max(0.35, bg[4]) or 0.45)
    st.edge:SetColorTexture(ar, ag, ab, look and 0.6 or 0.25)
    -- (the arrow's frame is as wide as the strip, so a Trip list docked beside it doesn't overlap)
    local sc = ns.db and tonumber(ns.db.compassScale) or 1
    if st.scale ~= sc then
        st.scale = sc
        st:SetScale(sc)
        -- (it grows and shrinks from its bottom middle, so the gap to the distance below stays the same;
        -- the offset is in the strip's own scale)
        st:ClearAllPoints()
        st:SetPoint("BOTTOM", arrow, "TOP", 0, -38 / sc)
    end
    local w = on and math.max(210, st:GetWidth() * sc + 8) or 210
    if math.abs(arrow:GetWidth() - w) > 0.5 then arrow:SetWidth(w) end
    -- (the arrow's own size: the compass keeps the arrow's space at 48 so the text under it stays put)
    local asz = on and 48 or 48 * (ns.db and tonumber(ns.db.arrowScale) or 1)
    if math.abs(arrow.tex:GetWidth() - asz) > 0.5 then
        arrow.tex:SetSize(asz, asz)
        arrow:SetHeight(100 + asz - 48)
    end
    if arrow.tripBtn then
        local how = ns.db and ns.db.screenTrip
        -- (the +/- button sits under the compass strip, so it adds no height; at the corner for the arrow)
        local tb0 = arrow.tripBtn
        if tb0.navOn ~= on then
            tb0.navOn = on
            tb0:ClearAllPoints()
            if on then tb0:SetPoint("TOPRIGHT", st, "BOTTOMRIGHT", 0, -2) else tb0:SetPoint("TOPRIGHT", arrow, "TOPRIGHT", -2, -2) end
        end
        arrow.tripBtn:SetShown(how == "dock")
        if how == "dock" then
            local p = ns.TripScreenShown and ns.TripScreenShown()
            local tb = arrow.tripBtn
            local key = (p and "-" or "+") .. tostring(look) .. ar .. ag .. ab
            if tb.navLast ~= key then
                tb.navLast = key
                tb:SetNormalTexture(p and "Interface\\Buttons\\UI-MinusButton-Up" or "Interface\\Buttons\\UI-PlusButton-Up")
                -- (the theme's flat square with a + or - in the accent color, or the game's own art)
                tb.navText = p and "-" or "+"
                if ns.ThemeIcon then pcall(ns.ThemeIcon, tb, look) end
                if tb.navGlyph and tb.navGlyph.SetText then tb.navGlyph:SetText(tb.navText) end
                local hl = tb:GetHighlightTexture()
                if hl then hl:SetAlpha(look and look.btn and 0.4 or 1) end
            end
        end
    end
    if not on or (not rel and not arrow.idle) then return end
    local half = st:GetWidth() / 2
    local PI = math.pi
    local function wrap(a) a = a % (2 * PI) if a > PI then a = a - 2 * PI end return a end
    local off = false
    if rel then
        rel = wrap(rel)
        off = math.abs(rel) > PI / 2
        -- (carried on a flight, ship, zeppelin or the tram: no turn hints, the marker stays plain)
        if off and Nav.Carried and Nav.Carried() then off = false end
        local x = math.max(-1, math.min(1, rel / (PI / 2))) * (half - 4)
        st.mark:ClearAllPoints()
        st.mark:SetPoint("CENTER", st, "CENTER", x, 0)
        if off then st.mark:SetVertexColor(1, 0.35, 0.3) else st.mark:SetVertexColor(st.accent[1], st.accent[2], st.accent[3]) end
        st.mark:Show()
        if off then st.back:SetText(rel > 0 and "turn right >>" or "<< turn left") end
    else
        st.mark:Hide()          -- (no trip: just the compass letters)
    end
    st.back:SetShown(off)
    -- the compass letters slide past as you turn
    local facing = GetPlayerFacing and Plain(GetPlayerFacing()) or 0
    for i, l in ipairs(st.letters) do
        local o = wrap((i - 1) * PI / 4 + facing)
        if math.abs(o) <= PI / 2 then
            l:ClearAllPoints()
            l:SetPoint("CENTER", st, "CENTER", o / (PI / 2) * (half - 4), 0)
            l:Show()
        else
            l:Hide()
        end
    end
end

local function SetArrowMode(mode)
    if arrow.mode == mode then return end
    arrow.mode = mode
    if arrow.strip then Compass(nil) end
    if mode ~= "arrow" then
        arrow.tex:SetTexture(ns.Travel and ns.Travel.ICONS[mode] or "Interface\\Icons\\INV_Misc_Rune_01")
        arrow.tex:SetRotation(0)
    else
        arrow.tex:SetTexture("Interface\\Minimap\\ROTATING-MINIMAPARROW")
    end
end

local function Advance(said)
    local t = Current()
    if said then
        ns.Print(said)              -- (batch 52: "On board: ..." in place of "Arrived at ...")
    elseif t.hearth then
        route.hearthUsed = true
        ns.Print("Arrived at " .. (t.name:gsub("^Hearthstone to ", "")) .. ".")
    elseif t.ride then
        if t.ride == "teleport" then route.hearthUsed = true end
        ns.Print("Arrived: " .. (t.arrive or t.name) .. ".")
    else
        ns.Print("Arrived at " .. ns.OneLine(t.name) .. ".")
    end
    route.idx = route.idx + 1
    route.nextPt = nil
    pathJob = nil
    route.offAt, route.onAt, route.wait, route.tail = nil, nil, nil, nil
    if route.idx > #route.stops then
        Nav.Stop()
    else
        local n = Current()
        route.paths[route.idx] = route.paths[route.idx]   -- (a path worked out ahead of time is kept)
        local num, total = DisplayNumber(route.idx)
        ns.Print(("Next: %s%s."):format(ns.OneLine(n.name), (not (Ride(n) or n.auto) and total > 1) and (" (stop %d of %d)"):format(num, total) or ""))
    end
    ns.RefreshOverlay()
end

----------------------------------------------------------------------
-- Uncertain levels (batch 25, the batch 10 plan): a stop whose level NavKit can only guess (a spot
-- on the map or a quest point where floors are stacked, someone whose height isn't known) is a
-- "hedged" stop. Its leg goes to the guessed level, and Try Level Above / Below (Trip window,
-- /omw level above | below) routes to the level over or under it instead. It isn't done when you
-- reach its spot (you may be a floor off): it is when you talk to someone there (quests, gossip, a
-- vendor, loot...), target or point at the one it's named after, or press Found (/omw found).
----------------------------------------------------------------------
local FOUND_NEAR, NAME_NEAR = 25, 40
local QUEST_DIALOG = { QUEST_GREETING = true, QUEST_DETAIL = true, QUEST_PROGRESS = true, QUEST_COMPLETE = true }

-- nil when the stop's level is known (or there's only one level there); else { levels (lowest
-- first), cur (the index of the level it goes to now), how }. A stop that was unsure once stays
-- so (Try Level keeps working) until it's found.
function Nav.LevelInfo(s)
    s = s or Current()
    if not (s and route) or Ride(s) or s.auto or s.area or s.found then return nil end
    local FL = ns.Floors
    if not (FL and FL.StopLevels) then return nil end
    local now = GetTime()
    local lc = s.lvCache
    if lc and lc.below == s.below and lc.o == orient and now - lc.t < 2 then return lc.info end
    local c, n, w = StopWorld(s)
    if not c then return nil end
    local place, how = StopFloor(s, c, n, w)
    if how == "guess" then s.hedge = true end
    local info
    if s.hedge then
        local levels, cur = FL.StopLevels(c, n, w, place, s.mapID, s.x, s.y)
        if levels then info = { levels = levels, cur = cur, how = how } end
    end
    s.lvCache = { below = s.below, o = orient, t = now, info = info }
    return info
end

local function LevelLabel(o, i, n)
    if o.under and not (o.label and o.label:find("Basement", 1, true)) then
        local nm = o.label or (o.area and o.area ~= "" and o.area) or (o.map and ns.MapName and ns.MapName(o.map)) or nil
        return ("level %d of %d (%sunderground)"):format(i, n, nm and (nm .. ", ") or "")
    end
    if o.label then return ("%s, level %d of %d"):format(o.label, i, n) end
    local nm
    if o.ground then
        nm = "ground level"
    else
        nm = (o.area and o.area ~= "" and o.area) or (o.map and ns.MapName and ns.MapName(o.map)) or nil
    end
    return ("level %d of %d%s"):format(i, n, nm and (" (" .. nm .. ")") or "")
end

-- a stop's level changed by hand: this leg, and the next one (it starts at this stop), worked out again
local function LevelChanged(s)
    s.lvCache, s.atSpot = nil, nil
    for j = route.idx, math.min(route.idx + 1, #route.stops) do
        if not Ride(route.stops[j]) then route.paths[j], route.straight[j] = nil, nil end
        if pathJob and pathJob.idx == j then pathJob = nil end
    end
    route.prevPath, route.nextPt, route.failAt = nil, nil, nil
    route.pathTime = GetTime()
    ns.RefreshOverlay()
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
end

-- Try Level Above (dir 1) or Below (dir -1) for the stop you're on the way to.
function Nav.TryLevel(dir)
    local s = Current()
    if not s then ns.Problem("No trip.") return end
    local info = Nav.LevelInfo(s)
    if not info then ns.Problem("This stop's level is known (or there is only one here): nothing to try.") return end
    local i = (info.cur or (dir > 0 and 0 or #info.levels + 1)) + dir
    local o = info.levels[i]
    if not o then ns.Problem(dir > 0 and "There is no level above this one here." or "There is no level below this one here.") return end
    s.below = o.pick or (o.ground and "ground") or o.z
    ns.Print(("Trying the %s: %s."):format(dir > 0 and "level above" or "level below", LevelLabel(o, i, #info.levels)))
    LevelChanged(s)
end

-- (batch J) Pick Level (Trip window): the "Did you mean..." list of map clicks for the stop you're on
-- the way to; the level picked is kept on the stop (s.below, s.levelLabel) and its leg worked out again
function Nav.PickLevel()
    local s = Current()
    if not (s and ns.PickLevel) then ns.Print("No trip.") return end
    if not Nav.LevelInfo(s) then ns.Problem("This stop's level is known (or there is only one here): nothing to pick.") return end
    local spot = { point = true, mapID = s.mapID, x = s.x, y = s.y, name = s.name, nearLevels = true }
    ns.PickLevel(spot, function(sp)
        if Current() ~= s then return end
        if sp.below == nil then ns.Problem("There is only one level here.") return end
        if sp.x ~= s.x or sp.y ~= s.y then s.x, s.y, s.wc = sp.x, sp.y, nil end
        s.below, s.levelLabel = sp.below, sp.levelLabel
        if s.point and type(s.name) == "string" and s.name:find("^Map point") then s.name = sp.name end
        ns.Print(("Going to %s%s."):format(ns.OneLine(s.name), (sp.levelLabel and not s.name:find(sp.levelLabel, 1, true))
            and (", " .. sp.levelLabel) or ""))
        LevelChanged(s)
    end, "Which Level?")
end

local function MarkFound(why)
    local s = Current()
    if not s or Ride(s) then return end
    s.found = true
    if why then ns.Print(("Found %s (%s)."):format(ns.OneLine(s.name), why)) end
    Advance()
end

-- Found: the stop you're on the way to is done. The first press from the Trip window says what it does.
function Nav.Found(fromButton)
    local s = Current()
    if not s then ns.Problem("No trip.") return end
    if Ride(s) then ns.Problem("You're on a ride (a flight, a boat...): it's done when you get off at the other end.") return end
    if fromButton and ns.db and not ns.db.foundExplained and StaticPopupDialogs and StaticPopup_Show then
        StaticPopupDialogs["OPENMAPNAVKIT_FOUND"] = StaticPopupDialogs["OPENMAPNAVKIT_FOUND"] or {
            text = "Found marks the stop you're on the way to as done, and the trip goes on to the next one.\n\n"
                .. "OnMyWay GPS shows Found when it isn't sure which level a stop is on (a floor up, a cellar, a city level): "
                .. "such a stop isn't done when you reach its spot. It's also done when you talk to someone there, or target "
                .. "or point at the one it's named after.\n\nTry Level Above and Below send the route to the level over or under it.",
            button1 = "Found", button2 = "Cancel",
            OnAccept = function()
                if ns.db then ns.db.foundExplained = true end
                Nav.Found()
            end,
            timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        }
        StaticPopup_Show("OPENMAPNAVKIT_FOUND")
        return
    end
    MarkFound()
end

-- /omw level [above | below]  and  /omw found
function Nav.LevelCommand(rest)
    local arg = strlower(strtrim(rest or ""))
    if arg == "above" or arg == "up" then return Nav.TryLevel(1) end
    if arg == "below" or arg == "down" then return Nav.TryLevel(-1) end
    local s = Current()
    local info = s and Nav.LevelInfo(s)
    if not s then
        ns.Print("No trip.")
    elseif not info then
        ns.Print(("%s: its level is known (or there is only one there)."):format(ns.OneLine(s.name)))
    else
        local o = info.cur and info.levels[info.cur]
        ns.Print(("%s: the level isn't known for sure. The route goes to %s."):format(ns.OneLine(s.name),
            o and LevelLabel(o, info.cur, #info.levels) or "a guessed level"))
    end
    ns.Print("/omw level above | below  routes to the level over or under it.  /omw found  marks the stop as done.")
end

-- talking to someone near a hedged stop, or targeting / pointing at the one it's named after
local function NearStop(s, lim)
    local pm, px, py = Nav.PlayerPos()
    if not pm then return false end
    local pc, pn, pw = WorldPos(pm, px, py)
    local tc, tn, tw = StopWorld(s)
    return pc and tc and pc == tc and ((tn - pn) ^ 2 + (tw - pw) ^ 2) <= lim * lim or false
end
do
    local f = CreateFrame("Frame")
    for _, ev in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
        "MERCHANT_SHOW", "TAXIMAP_OPENED", "TRAINER_SHOW", "BANKFRAME_OPENED", "LOOT_OPENED",
        "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT" }) do
        pcall(f.RegisterEvent, f, ev)
    end
    f:SetScript("OnEvent", function(_, e)
        local ok, err = pcall(function()
            local s = Current()
            if not (s and not s.found and not Ride(s) and not s.auto) then return end
            -- (batch I) opening a quest dialog doesn't end a stop by itself (2026-12-21): talking to the
            -- stop's person ends it, and clicking them targets them, which counts
            if QUEST_DIALOG[e] then return end
            -- (batch 35, batch I) a stop that isn't level-unsure is also done when you talk to or target
            -- that same person or object within NAME_NEAR yards of its spot: by its id, or by its name when
            -- the id doesn't match (event people can have another id on this server than in the data)
            if not s.hedge then
                if e == "UPDATE_MOUSEOVER_UNIT" or not NearStop(s, NAME_NEAR) then return end
                local want = ns.Floors and ns.Floors.StopKey and ns.Floors.StopKey(s.npc)
                local who, unit
                if e == "PLAYER_TARGET_CHANGED" then
                    unit = "target"
                    who = ns.Floors.GuidKey(UnitGUID and Plain(UnitGUID("target")))
                elseif e == "LOOT_OPENED" then
                    local okL, g = pcall(function() return GetLootSourceInfo and GetLootSourceInfo(1) end)
                    who = okL and ns.Floors.GuidKey(Plain(g))
                else
                    unit = "npc"
                    who = ns.Floors.MetWho and ns.Floors.MetWho()
                end
                local nm = unit and UnitName and Plain(UnitName(unit))
                local byName = nm and nm ~= "" and (nm == s.npcName or nm == ns.OneLine(s.name)) and IsPerson(s)
                if (want and who == want) or byName then
                    -- (batch I) they stand away from where the data has them: remembered where you met
                    -- them (Floors.lua RememberHere), so the next route to them ends there
                    if who and ns.Floors.RememberHere and not NearStop(s, 15) then pcall(ns.Floors.RememberHere, who) end
                    s.found = true
                    Advance()
                end
                return
            end
            if e == "PLAYER_TARGET_CHANGED" or e == "UPDATE_MOUSEOVER_UNIT" then
                local unit = e == "PLAYER_TARGET_CHANGED" and "target" or "mouseover"
                -- (batch 35) by the stop's creature id when it has one, else by name
                local want = ns.Floors and ns.Floors.StopKey and ns.Floors.StopKey(s.npc)
                local who = want and ns.Floors.GuidKey(UnitGUID and Plain(UnitGUID(unit)))
                local nm = UnitName and Plain(UnitName(unit))
                local same = want and who == want or (nm and (nm == s.npcName or (not want and nm == ns.OneLine(s.name))))
                if same and NearStop(s, NAME_NEAR) then
                    MarkFound(e == "PLAYER_TARGET_CHANGED" and "targeted" or "pointed at")
                end
            elseif NearStop(s, FOUND_NEAR) then
                -- (batch 35) a stop for someone: only talking to that same one (by id) finds it,
                -- not anyone standing near (Innkeeper Renee under Marion Call)
                local want = ns.Floors and ns.Floors.StopKey and ns.Floors.StopKey(s.npc)
                local who
                if e == "LOOT_OPENED" then
                    local okL, g = pcall(function() return GetLootSourceInfo and GetLootSourceInfo(1) end)
                    who = okL and ns.Floors and ns.Floors.GuidKey and ns.Floors.GuidKey(Plain(g))
                else
                    who = ns.Floors and ns.Floors.MetWho and ns.Floors.MetWho()
                end
                if not want or who == want then
                    MarkFound("you talked to someone there")
                end
            end
        end)
        if not ok then Warn("foundWarned", "found check", err) end
    end)
end

-- True when you're right above or below the stop but not on its level yet (a floor up, the city
-- under the Ruins...): the 2D distance is small, so only the floors and the path can tell.
-- (batch 30) not there while more than ARRIVE_PATH yards of path are left, or while it still
-- climbs or drops more than LEVEL_STEP yards from your floor (it was 30 yards, and floors 4 yards
-- apart counted as one level)
local ARRIVE_PATH, LEVEL_STEP = 20, 2.5
-- (batch N) Someone to talk to, within reach: on your level when the line from your place on it to them has
-- no lift, portal or change of level (the same "reach" number, as for the line's solid part) and doesn't
-- climb or drop more than PERSON_DZ yards. true / false; nil: the line has no heights here (Collision Routes
-- off), then the floor check below decides as before. The floor tracker's "ground or floor" no longer does:
-- on Orgrimmar's streets it said "ground" while the person stood on the street's floor, and the stop never
-- ended. (Also why: the reason, for /omw why.)
local function PersonLevel(path)
    local PERSON_DZ = 2.5
    if type(path) ~= "table" or #path < 2 or route.straight[route.idx] or Nav.HasGap(path) then return nil, "no line" end
    local m = path.mark
    local h = ns.Progress and ns.Progress.Height and ns.Progress.Height(path)
    if not h and m and m.i and path[m.i] then
        -- (the last piece often ends on the person's own spot, which has no Collision Routes height: the
        -- height of the piece's other end)
        local a, b = path[m.i], path[m.i + 1]
        if a.wg or (b and b.wg) then h = a.z or (b and b.z) end
    end
    if not h then return nil, "no heights on the line" end
    Reach(path)
    local mine = YourReach(path)
    local lo, hi = h, h
    for i = (m and m.i or 1) + 1, #path do
        local q = path[i]
        if (q.rc or 0) ~= mine then return false, "a lift, a portal or a change of level on the way" end
        if q.z then
            if q.z < lo then lo = q.z end
            if q.z > hi then hi = q.z end
        elseif i < #path then return nil, "no heights on the line" end
    end
    if hi - lo > PERSON_DZ then return false, ("the line climbs or drops %.1f yd"):format(hi - lo) end
    return true, "same level by the line"
end
Nav._PersonLevel = PersonLevel
local function OtherLevel(t, tc, tn, tw, pc, pn, pw, pm)
    if t.area then return false end
    if IsPerson(t) then
        local same = PersonLevel(route.paths[route.idx])
        if same ~= nil then return not same end
    end
    local FL = ns.Floors
    local here = FL and FL.Current()
    -- (batch 35) your floor isn't known yet (after a login, a teleport, the Hearthstone): it no
    -- longer holds up arriving. Only the path is asked (how far it still goes, measured flat), not
    -- the floor guess. (Batch 30 held every arrival until the floor was known, and inside the
    -- Brill inn it never was.)
    if FL and FL.Unknown and FL.Unknown() then
        local path = route.paths[route.idx]
        -- (batch 41: a zeppelin's platform has the tower's foot right under it: wait for the path)
        if t.deck and path == nil then return true end
        if path and #path > 2 then
            local _, _, falta = ns.Terrain.Ahead(path, { x = pn, y = pw }, 0, nil, nil)
            if falta and falta > ARRIVE_PATH then return true end
        end
        return false
    end
    -- the walking path still has a fair way to go (stairs, a lift), or still climbs or drops: the
    -- stop's spot may be right over the stairs' landing (Brill inn: 37.5 under the upstairs at 41)
    local path = route.paths[route.idx]
    if path and #path > 2 then
        local _, _, falta, _, nextPt = ns.Progress.Update(path, { x = pn, y = pw }, 0, LineZ(here), not LineZ(here) and UpFar or nil, GetTime())
        if falta and falta > ARRIVE_PATH then return true end
        local hz = here and here.z
        for i = math.max(1, (nextPt or 2) - 1), #path do
            local q = path[i]
            local qz = q.fl and q.z or nil
            if hz and qz and math.abs(qz - hz) > LEVEL_STEP then return true end
        end
    end
    if FL then
        local want = StopFloor(t, tc, tn, tw)
        local have = here
        if want and want.f > 0 then
            -- on the ground, stop on a floor: the same level when that floor is the ground's own
            -- (one that steps up from the ground through a door, like Innkeeper Renee's)
            if not have then return not (FL.AtGroundLevel and FL.AtGroundLevel(want)) end
            local we = want.a and FL.Cells(want.a)[want.r * want.a.wd + want.col]
            local wz = we and we[want.f]
            if have.z and wz and math.abs(have.z - wz) > LEVEL_STEP then return true end
        elseif have and have.f > 0 and have.iso then
            return true                                                       -- under the ground, stop is up top
        elseif have and have.f > 0 and have.z and FL.AtGroundLevel and not FL.AtGroundLevel(have) then
            return true                                                       -- upstairs, stop on the ground
        end
    end
    return false
end

local RETRY_YD = 10

-- (batch 35) Close enough to a stop? A named place: Nav.AtPlace below. A stop the route added itself (a flight
-- master, a dock, the tram door): 15 yd, as before (a dock's spot can be out over the water). Any
-- other stop (someone to talk to, a map point): ARRIVE_NEAR yards of route left, or that far in a
-- straight line when there's no walking way. It used to be 15 yd on the map, so a stop for Innkeeper
-- Renee was done 14 yd from her. (Leaving the line still re-plans as before: that's a distance from
-- the line, not from a stop or a corner of it.)
local ARRIVE_NEAR = 5
-- (batch I) someone to talk to (a quest giver, a turn-in, a person you searched for): ARRIVE_NPC yards from
-- their spot, flat, on your level (OtherLevel, checked where this is called). The line ends at their spot,
-- often inside them or on a step, and you talk from a few yards off, so "5 yd of route left" often never
-- came while you stood talking to them.
-- And no more than that and a little left to walk along the line (Nav.NPC_WALK): 8 yd off in a straight line can be
-- halfway up the stairs to them.
local ARRIVE_NPC = 8
Nav.NPC_WALK = 12
-- every height the line p has within LINE_BY yards of n, w (looked up again once you've moved a yard)
Nav.LINE_BY = 1.5
function Nav.LineHeights(p, n, w)
    local k = Nav.lineHeights
    if k and k.p == p and (k.n - n) ^ 2 + (k.w - w) ^ 2 < 1 then return k end
    k = { p = p, n = n, w = w }
    for i = 1, #p - 1 do
        local a, b = p[i], p[i + 1]
        if a.x and b.x and (a.z or b.z) and not a.gapAfter then
            local dx, dy = b.x - a.x, b.y - a.y
            local l2 = dx * dx + dy * dy
            local t = l2 > 0 and math.max(0, math.min(1, ((n - a.x) * dx + (w - a.y) * dy) / l2)) or 0
            if (a.x + dx * t - n) ^ 2 + (a.y + dy * t - w) ^ 2 <= Nav.LINE_BY ^ 2 then
                local za, zb = a.z or b.z, b.z or a.z
                k[#k + 1] = za + (zb - za) * t
            end
        end
    end
    Nav.lineHeights = k
    return k
end
function Nav.WalkLeft()          -- yards left of the walking line you're on, nil without one that's known to the end
    local path = route.paths[route.idx]
    if type(path) ~= "table" or #path < 2 or route.straight[route.idx] or Nav.HasGap(path) or not route.lastN then return nil end
    local FL = ns.Floors
    local z = not (FL and FL.Unknown and FL.Unknown()) and LineZ(FL and FL.Current()) or nil
    local known = not (FL and FL.Unknown and FL.Unknown())
    local _, _, left = ns.Progress.Update(path, { x = route.lastN, y = route.lastW }, 0, z, known and not z and UpFar or nil, GetTime())
    return left
end
-- A named place (or a dungeon's rough spot): NEAR_PLACE yards or less left to walk along the line, on your level (the
-- line's height says so). It used to be 40 yards in a straight line, which ended The Apothecarium's stop across the
-- canal. Where the last bit of the way isn't known (a dotted end): that near in a straight line, or where the known
-- part ends when that is no more than PLACE_GAP yards from it.
Nav.NEAR_PLACE, Nav.PLACE_GAP = 15, 40
function Nav.AtPlace(direct)
    if direct > Nav.PLACE_GAP then return false end
    local path = route.paths[route.idx]
    if path == nil and not route.straight[route.idx] then return false end          -- (the line is on its way)
    local left = Nav.WalkLeft()
    if left then return left <= Nav.NEAR_PLACE end
    if direct <= Nav.NEAR_PLACE then return true end
    local n = type(path) == "table" and #path or 0
    local q = n >= 3 and path[n - 1]
    return q and q.gapAfter and route.lastN and (q.x - route.lastN) ^ 2 + (q.y - route.lastW) ^ 2 <= 25 or false
end
local function Arrived(t, direct)
    if t.area then return Nav.AtPlace(direct) end
    if t.auto then return direct < 15 end
    if IsPerson(t) then
        if direct > ARRIVE_NPC then return false end
        local left = Nav.WalkLeft()
        return not left or left <= Nav.NPC_WALK
    end
    if direct >= 15 then return false end
    local path = route.paths[route.idx]
    if type(path) == "table" and #path >= 2 and not route.straight[route.idx] and not Nav.HasGap(path) then
        local pc, pn, pw = route.lastC, route.lastN, route.lastW
        if not pn then return false end
        local FL = ns.Floors
        local here = FL and FL.Current()
        local unknown = FL and FL.Unknown and FL.Unknown()
        local _, _, falta = ns.Progress.Update(path, { x = pn, y = pw }, 0,
            not unknown and LineZ(here) or nil, not unknown and not LineZ(here) and UpFar or nil, GetTime())
        return falta ~= nil and falta <= ARRIVE_NEAR
    end
    return direct <= ARRIVE_NEAR
end

-- (batch N) /omw why: one chat line on the current stop: someone to talk to or a spot, how far, how its level
-- was chosen, and what still holds it (or that nothing does)
function Nav.Why()
    local HOW_WORDS = { known = "known", guess = "a guess", pick = "picked by you", met = "remembered from meeting them",
        none = "one level here", travel = "the travel stop's own" }
    local t = Current()
    if not t then ns.Print("Why: no trip.") return end
    local pc, pn, pw, m
    local okP, pm, px, py = pcall(Nav.PlayerPos)
    if okP and pm then
        m = pm
        local ok2, c, x, y = pcall(Nav.World, pm, px, py)
        if ok2 then pc, pn, pw = c, x, y end
    end
    local tc, tn, tw = StopWorld(t)
    local kind = IsPerson(t) and "someone to talk to" or t.area and "an area" or t.auto and "a travel stop"
        or Ride(t) and "a ride" or "a spot"
    local d = pc and tc and pc == tc and math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2) or nil
    local how = "?"
    if tc and not Ride(t) then
        local _, h = StopFloor(t, tc, tn, tw)
        how = HOW_WORDS[h] or tostring(h)
    end
    local hold
    if Ride(t) then
        hold = "it's a ride: it ends when you get off at the other end"
    elseif not d then
        hold = "you're not on the stop's map"
    elseif t.waitRide then
        hold = "the wait for the ride (it starts when you're on board or in the air)"
    elseif not Arrived(t, d) then
        local left = IsPerson(t) and d <= ARRIVE_NPC and Nav.WalkLeft()
        hold = left and ("%s still to walk to them (%s or less ends it)"):format(ns.FmtDist(left), ns.FmtDist(Nav.NPC_WALK))
            or IsPerson(t) and ("more than %s from them"):format(ns.FmtDist(ARRIVE_NPC))
            or t.area and ("more than %s still to walk"):format(ns.FmtDist(Nav.NEAR_PLACE)) or "not there yet"
    elseif OtherLevel(t, tc, tn, tw, pc, pn, pw, m) then
        local same, why
        if IsPerson(t) then same, why = PersonLevel(route.paths[route.idx]) end
        hold = "another level (" .. (same == false and why or ("the floor check: you on "
            .. ((ns.Floors and ns.Floors.Current() and ("a floor at " .. math.floor(ns.Floors.Current().z or 0))) or "the ground")
            .. (why and ("; " .. why) or ""))) .. ")"
    elseif Nav.LevelInfo(t) then
        hold = "its level isn't known: talk to them, target them, or press Found"
    else
        hold = "nothing: it ends now"
    end
    ns.Print(("Why: %s, %s, %s, level %s. Held by: %s."):format(ns.OneLine(t.name or "?"), kind,
        d and ns.FmtDist(d + 0.5) or "distance unknown", how, hold))
end

-- Carried (batch 26): on a flight, a ship, a zeppelin or the tram you don't steer, so "off route"
-- and "turn left / right" mean nothing (and the walk mustn't be worked out again from the deck).
-- A flight is UnitOnTaxi. The others give no sign on this client, so: you move over the ground
-- clearly faster than your own speed (standing on a deck your own speed is 0). Kept for CARRY_HOLD
-- seconds after the last such reading (a ship slowing down to dock, a stop at a platform).
-- (Read over at least CARRY_DT seconds; a jump of more than CARRY_JUMP yards is a teleport.)
local CARRY_DT, CARRY_FAST, CARRY_HOLD, CARRY_JUMP = 0.5, 4, 4, 150
local carry = {}
local function Carried(pc, pn, pw)
    local now = GetTime()
    if UnitOnTaxi and UnitOnTaxi("player") then carry.untl = now + CARRY_HOLD return true end
    if not (pc and pn and pw) then carry.c = nil return carry.untl ~= nil and now < carry.untl end
    if carry.c ~= pc or not carry.t then
        carry.c, carry.n, carry.w, carry.t = pc, pn, pw, now
    elseif now - carry.t >= CARRY_DT then
        local dt = now - carry.t
        local d = math.sqrt((pn - carry.n) ^ 2 + (pw - carry.w) ^ 2)
        local own = Plain(GetUnitSpeed and GetUnitSpeed("player")) or 0
        if d <= CARRY_JUMP and d / dt > own + CARRY_FAST then carry.untl = now + CARRY_HOLD end
        carry.n, carry.w, carry.t = pn, pw, now
    end
    return carry.untl ~= nil and now < carry.untl
end
Nav.Carried = function()
    return (ns.Aboard and ns.Aboard.Pinned()) or (carry.untl ~= nil and GetTime() < carry.untl) or false
end

-- (batch 52) A boat, zeppelin or tram ride starts when you're on board, not when you reach the dock:
-- the walk there stays your leg and waits at its end (WAIT_NEAR yards of it) for the ride. Walk off
-- further and it's an ordinary walk again (the line back is worked out as usual).
local WAIT_NEAR, WAIT_FAR = 45, 120
-- (batch I) the walk to a flight master waits there too, until you're in the air (UnitOnTaxi); walking
-- more than FM_OFF yards away works the walk back out again
-- (batch M: 15 yd, was 30; you arrive within FM_NEAR, a little closer, so standing about 15 yd off
-- doesn't flip between the two)
local FM_OFF, FM_NEAR = 15, 12
-- (batch M) boats: the wait holds within BOAT_NEAR yards of the dock's spot (about a boat's length along
-- the pier; it was 45, so walking off the pier still said "At the dock")
local BOAT_NEAR = 20
-- (batch M) zeppelins: "On the platform" only on the platform's own cells within ZEP_STRIP yards of the
-- boarding spot (it starts there too, not 15 yd off). Orgrimmar's whole tower top is at platform height.
local ZEP_STRIP = 12
-- how far the wait for a ride holds (yards from the stop's spot)
local function WaitFar(nx)
    if nx and nx.ride == "flight" then return FM_OFF end
    if nx and nx.ride == "boat" then return BOAT_NEAR end
    return WAIT_NEAR
end
local function WaitsForRide(s) return s and (ShipRide(s) or s.ride == "tram" or s.ride == "flight") end
local function WaitText(s)
    if s.ride == "flight" then return "Talk to the flight master" end
    if s.ride == "zeppelin" then return "Wait here and get on the zeppelin" end
    if s.ride == "boat" then return "Wait on the dock and get on the boat" end
    return "Go through the door to the tram"
end
local function OwnSpeed() return Plain(GetUnitSpeed and GetUnitSpeed("player")) or 0 end
-- (batch B) "Leaves in m:ss", or "Leaving now" once its learned leaving time has come (Aboard.lua AB.HOLD)
-- (batch H: g = a guess from the client data's times, shown with "~")
local function LeavesIn(leave, g)
    return leave > 0.5 and ("Leaves in " .. (g and "~" or "") .. ns.Aboard.Clock2(leave)) or "Leaving now"
end
local function Clk(sec, g) return (g and "~" or "") .. ns.Aboard.Clock2(sec) end
local function InAir() return (IsFalling and IsFalling()) and true or false end

local PLAT_BY, SHIP_NEAR, SHIP_HOLD, PLAT_Z = 2, 30, 0.3, 4
-- (batch B) The ramp under you: a floor a little under the platform (RAMP_UNDER yards at most) and none
-- at its height. The ship lies off the tower's side, with no floor that high under its deck.
local RAMP_UNDER = 12
local function RampUnder(c, x, y, z)
    local FL = ns.Floors
    if not (FL and FL.At and FL.Cells) then return false end
    for dx = -PLAT_BY, PLAT_BY, PLAT_BY do
        for dy = -PLAT_BY, PLAT_BY, PLAT_BY do
            local a, r, col = FL.At(c, x + dx, y + dy)
            local e = a and FL.Cells(a)[r * a.wd + col]
            for j = 1, e and #e or 0 do
                if e[j] < z - PLAT_Z and e[j] > z - RAMP_UNDER then return true end
            end
        end
    end
    return false
end
-- (batch B) Down off a zeppelin's platform (t: the walk to it, with OnDockedShip's state): after a fall
-- off it, or down its ramp (seen under you since you left the platform) and the floor tracker puts you
-- more than PLAT_BELOW yards under it (on the ground counts). Not while your floor is unknown. The
-- tracker alone isn't enough: off the platform's edge toward the ship it often says "the ground", as
-- no floor is under the deck.
local PLAT_BELOW = 8
local function BelowPlatform(t)
    local FL = ns.Floors
    if not (t and t.wz and FL and FL.Current and ns.db and ns.db.floors ~= false) or t.onShip then return false end
    if t.fell then return true end
    if not t.downRamp or (FL.Unknown and FL.Unknown()) then return false end
    local h = FL.MyHeight and FL.MyHeight()
    if h then return t.wz - h > PLAT_BELOW end
    return FL.Current() == nil
end
-- (batch H) The platform's own 2-yard cell under you (no box round it): a floor within PLAT_EXACT of the
-- platform's height, and whether that cell also has a floor well under it (the ramp passes under there,
-- so you may be on the ramp below the deck).
local PLAT_EXACT = 1
local function PlatCell(c, x, y, z)
    local FL = ns.Floors
    if not (FL and FL.At and FL.Cells) then return nil, false end
    local a, r, col = FL.At(c, x, y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    local plat, lower = false, false
    for j = 1, e and #e or 0 do
        if math.abs(e[j] - z) <= PLAT_EXACT then plat = true
        elseif e[j] < z - PLAT_Z then lower = true end
    end
    return plat, lower
end
-- (batch H) Which side of the platform the ship lies on: from the ship's line at its stop, the side across
-- it where the platform's cells end first. { nx, ny = toward the ship, ux, uy = along its line }, worked
-- out once per ride stop (`ride`) and platform spot (`pl`: wc, wn, ww, wz). false: not known.
local SHIP_LONG, EDGE_LOOK = 25, 12
local function ShipSide(ride, pl)
    if not (ride and pl and pl.wz) then return false end
    local key = pl.wc .. ":" .. pl.wn .. ":" .. pl.ww
    if ride.sideKey == key then return ride.side end
    ride.sideKey, ride.side = key, false
    local sh
    for _, q in ipairs(ns.travel and ns.travel.ships or {}) do if q.id == ride.shipId then sh = q end end
    local A = sh and ride.shipFrom and sh.stops[ride.shipFrom]
    if not A then return false end
    local p, bk, bd = sh.p, nil, nil
    local n = math.floor(#p / 3)
    for k = 0, n - 1 do
        if p[k * 3 + 3] == A.c then
            local d = (p[k * 3 + 1] - A.x) ^ 2 + (p[k * 3 + 2] - A.y) ^ 2
            if not bd or d < bd then bk, bd = k, d end
        end
    end
    if not bk then return false end
    local k2 = (bk + 1) % n
    local ux, uy = p[k2 * 3 + 1] - p[bk * 3 + 1], p[k2 * 3 + 2] - p[bk * 3 + 2]
    if ux * ux + uy * uy < 0.01 then
        local k0 = (bk - 1) % n
        ux, uy = p[bk * 3 + 1] - p[k0 * 3 + 1], p[bk * 3 + 2] - p[k0 * 3 + 2]
    end
    local L = math.sqrt(ux * ux + uy * uy)
    if L < 0.1 then return false end
    ux, uy = ux / L, uy / L
    local best, be
    for _, sg in ipairs({ 1, -1 }) do
        local nx, ny = -uy * sg, ux * sg
        local e
        for d = 0, 20, 0.5 do
            if PlatCell(pl.wc, pl.wn + nx * d, pl.ww + ny * d, pl.wz) == false then e = d break end
        end
        -- (a tie: the side the ship's middle lies on)
        local toward = (A.x - pl.wn) * nx + (A.y - pl.ww) * ny
        if e and (not be or e < be or (e == be and toward > 0)) then best, be = { nx = nx, ny = ny, ux = ux, uy = uy, ax = A.x, ay = A.y }, e end
    end
    ride.side = best or false
    return ride.side
end
-- (batch H) On the ship's side of the platform, past its edge by `by` yards (counted back toward the
-- platform from you, square to the ship's line): the docked ship's deck. Beside the platform only (its
-- cells within EDGE_LOOK yards back), within SHIP_LONG yards along the ship of the spot. Not over the ramp.
local SHIP_BY = 1
local function PastEdge(side, pl, c, x, y)
    if not side then return false end
    local rx, ry = x - pl.wn, y - pl.ww
    if rx * side.nx + ry * side.ny < -1 or math.abs(rx * side.ux + ry * side.uy) > SHIP_LONG then return false end
    local FL = ns.Floors
    local a, r, col = FL.At(c, x, y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    for j = 1, e and #e or 0 do
        if e[j] < pl.wz - PLAT_EXACT and e[j] > pl.wz - RAMP_UNDER then return false end     -- (the ramp)
    end
    for b = 0, EDGE_LOOK, 0.5 do
        if PlatCell(c, x - side.nx * b, y - side.ny * b, pl.wz) then return b >= SHIP_BY end
    end
    return false
end
-- (batch H) Off the platform on any side but the ship's: its own cells left for OFF_T seconds or OFF_YD
-- yards (the time and the yards count only while you're off them). A cell of the platform with a floor
-- well under it (the ramp passes under the deck there) neither ends nor counts it. True: the wait ends.
local OFF_T, OFF_YD = 1, 6
-- (batch M) the platform's own cell, within ZEP_STRIP yards of the boarding spot (the strip you wait on)
local function OnStrip(pl, c, x, y)
    local plat, lower = PlatCell(c, x, y, pl.wz)
    if plat and (x - pl.wn) ^ 2 + (y - pl.ww) ^ 2 > ZEP_STRIP * ZEP_STRIP then plat = false end
    return plat, lower
end
local function OffPlatform(pl, side, c, x, y)
    local plat, lower = OnStrip(pl, c, x, y)
    if plat == nil then return false end
    local now = GetTime()
    local last = pl.offAt
    pl.offAt = now
    if plat then
        if not lower then pl.offT, pl.offYd = nil, nil end            -- (back on the deck itself)
        pl.offX, pl.offY = x, y
        return false
    end
    if PastEdge(side, pl, c, x, y) then
        pl.offX, pl.offY = x, y
        return false
    end
    if not pl.offT then
        pl.offT, pl.offYd = 0, 0
    else
        pl.offT = pl.offT + math.min(0.5, now - (last or now))
        if pl.offX then pl.offYd = pl.offYd + math.min(10, math.sqrt((x - pl.offX) ^ 2 + (y - pl.offY) ^ 2)) end
    end
    pl.offX, pl.offY = x, y
    return pl.offT >= OFF_T or pl.offYd >= OFF_YD
end
-- (batch 63, batch H) Waiting at a zeppelin's tower: stepped onto the docked zeppelin? The ship isn't in
-- the floor data. So: past the platform's edge on the ship's side by SHIP_BY yards (PastEdge), not
-- falling, for SHIP_HOLD seconds. Only after you were on the platform, or with the floor tracker up at the
-- platform's height (a trip started on the ship): from the ground under the ship it isn't the deck.
-- Stepping back onto the platform, going off SHIP_NEAR, the ramp or a fall ends it.
-- (t: the platform: wc, wn, ww, wz, and the state kept between updates; nx: the ride)
-- Once on board, anywhere on the docked ship's deck: within its size (Aboard.lua AB.WANDER) of where its middle
-- lies, not on the platform's own cell and not over the ramp. PastEdge finds the platform only within
-- EDGE_LOOK yards back, so walking across the deck used to read as off the ship, and only the edge got you back on.
local function StillOnDeck(t, side, c, x, y)
    local AB = ns.Aboard
    local W = AB and AB.WANDER and AB.WANDER.zeppelin
    if not (side and side.ax and W) then return false end
    local rx, ry = x - side.ax, y - side.ay
    if math.abs(rx * side.ux + ry * side.uy) > W.along or math.abs(rx * side.nx + ry * side.ny) > W.side then return false end
    if (x - t.wn) * side.nx + (y - t.ww) * side.ny < -1 or PlatCell(c, x, y, t.wz) then return false end
    local FL = ns.Floors
    local a, r, col = FL.At(c, x, y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    for j = 1, e and #e or 0 do
        if e[j] < t.wz - PLAT_EXACT and e[j] > t.wz - RAMP_UNDER then return false end
    end
    return true
end
-- On a docked boat? It lies in a berth the floor data has nothing in (no pier, no bridge), so standing there,
-- not swimming and not falling, for BOAT_HOLD seconds: the boat is under you. t keeps the state (t.onBoat). A
-- ghost walks on water, so it never counts. Under a water-walking effect standing there proves nothing: then
-- only when the learned times say the boat is in, unless you were on board before the effect came.
Nav.BOAT_HOLD = 1
-- every spell of the client's data with the water-walking aura (SpellEffect, EffectAura 104, build 1.60.1.71542):
-- Water Walking, its elixir, Levitate and the rest
Nav.WATER_WALK = { 546, 1706, 11319, 10665, 24927, 27986, 440804, 460591, 461120, 461329, 1221095, 1256158, 1262528,
    1265304, 1270422, 1285839, 1299351, 1310296 }
function Nav.WaterWalking()
    local now, W = GetTime(), Nav.ww
    if W and now - W.t < 0.5 then return W.on end
    W = W or {}
    Nav.ww, W.t = W, now
    -- (while the game hides your effects, as it may in a fight, the last known answer stands)
    local S = C_Secrets and C_Secrets.ShouldAurasBeSecret
    local okS, hidden = pcall(function() return S and S() and true or false end)
    if not okS or hidden then return W.on or false end
    local get = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    local on = false
    for _, id in ipairs(Nav.WATER_WALK) do
        local ok, a = pcall(function() return get and get(id) and true or false end)
        if not ok then on = on or W.on or false elseif a then on = true end
    end
    W.on = on
    return on
end
function Nav.OnDockedBoat(t, s, pc, pn, pw)
    local RM, FL, now = ns.RideMark, ns.Floors, GetTime()
    local l1 = s and s.ride == "boat" and s.line and s.line[1]
    local on = false
    if RM and l1 and pc == l1.c and (l1.x - pn) ^ 2 + (l1.y - pw) ^ 2 < 80 * 80
        and not (IsSwimming and IsSwimming()) and not (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) then
        local m, D = RM.AtStop(s), RM.DECK
        if m then
            local f, l = (pn - m.x) * m.ux + (pw - m.y) * m.uy, (pw - m.y) * m.ux - (pn - m.x) * m.uy
            on = f <= D.ahead and f >= -D.back and math.abs(l) <= (t.onBoat and D.keep or D.side)
        end
        if on and FL and FL.At then
            local a, r, col = FL.At(pc, pn, pw)
            local e = a and FL.Cells(a)[r * a.wd + col]
            if e and #e > 0 then on = false end
        end
    end
    if on and InAir() then                       -- (a jump on the deck, or one onto it: no news)
        t.boatAir = t.boatAir or now
        if now - t.boatAir > 1 then t.onBoat, t.boatAt = nil, nil end
        return t.onBoat or false
    end
    t.boatAir = nil
    if not on then t.onBoat, t.boatAt = nil, nil return false end
    if Nav.WaterWalking() and (not t.onBoat or t.boatByTimes) then
        local AB = ns.Aboard
        local _, docked, guess
        if AB and AB.When then _, _, docked, _, guess = AB.When(s, -AB.MARGIN, AB.HOLD) end
        t.boatByTimes = docked and not guess or nil
        if not t.boatByTimes then t.onBoat, t.boatAt = nil, nil return false end
    else
        t.boatByTimes = nil
    end
    t.boatAt = t.boatAt or now
    if now - t.boatAt >= Nav.BOAT_HOLD then t.onBoat = true end
    return t.onBoat or false
end
local function OnDockedShip(t, nx, pc, pn, pw)
    if nx and nx.ride == "boat" then return Nav.OnDockedBoat(t, nx, pc, pn, pw) end
    if not (nx and nx.ride == "zeppelin" and t.wz and t.wn and pc and pc == t.wc) then return false end
    local now = GetTime()
    if t.onShip and not InAir() and StillOnDeck(t, ShipSide(nx, t), pc, pn, pw) then
        t.airAt = nil
        return true
    end
    if (t.wn - pn) ^ 2 + (t.ww - pw) ^ 2 > SHIP_NEAR * SHIP_NEAR then
        t.onShip, t.onPlat, t.offPlat = nil, nil, nil
        return false
    end
    if InAir() then
        t.airAt = t.airAt or now
        if now - t.airAt > 1 then t.onShip, t.onPlat, t.offPlat = nil, nil, nil end   -- (fell off)
        return t.onShip or false
    end
    -- (batch B) landed after longer in the air than a jump lasts: off the edge, down by about as much as
    -- that fall takes (the floor tracker can't tell: the game gives no height here). The floor of this
    -- spot nearest that, or the ground; the wait for the ride then ends (BelowPlatform).
    local AB = ns.Aboard
    if t.airAt and AB and AB.AirLimit and now - t.airAt > AB.AirLimit() and ns.Floors and ns.Floors.Landed then
        local secs = now - t.airAt
        ns.Floors.Landed(pc, pn, pw, t.wz - math.max(0, AB.GRAVITY * secs * secs / 2 - AB.JUMP_V * secs / 2))
        t.fell = true
    end
    t.airAt = nil
    -- (batch B) the floor tracker on a floor of this spot more than PLAT_Z under the platform: the ramp
    local FL = ns.Floors
    local h = FL and FL.Current and FL.Current() and FL.MyHeight and FL.MyHeight()
    if h and t.wz - h > PLAT_Z and FL.At and FL.Cells then
        local a, r, col = FL.At(pc, pn, pw)
        local e = a and FL.Cells(a)[r * a.wd + col]
        for j = 1, e and #e or 0 do
            if math.abs(e[j] - h) <= 1 then t.downRamp = true break end
        end
        if t.downRamp then
            t.onShip, t.onPlat, t.offPlat = nil, nil, nil
            return false
        end
    end
    local side = ShipSide(nx, t)
    local plat = PlatCell(pc, pn, pw, t.wz)
    if plat == nil then return false end
    if plat then
        t.onPlat, t.onShip, t.offPlat, t.downRamp, t.fell = now, nil, nil, nil, nil
        return false
    end
    if t.downRamp or t.fell then
        t.onShip, t.offPlat = nil, nil
        return false
    end
    local up = t.onPlat or (h and math.abs(t.wz - h) <= PLAT_Z)
    if up and PastEdge(side, t, pc, pn, pw) then
        if t.onShip then return true end
        t.offPlat = t.offPlat or now
        if now - t.offPlat >= SHIP_HOLD then t.onShip = true end
        return t.onShip or false
    end
    t.onShip, t.offPlat = nil, nil
    return false
end
-- (batch H) Started on a boat or zeppelin? The ship you're riding (Travel.lua T.Sailing: carried along its
-- line faster than your own feet), or a docked zeppelin you stand on: past a tower platform's edge on the
-- ship's side (PastEdge), not in the air, the floor tracker at the platform's height or on no floor of the
-- data there (the deck isn't in it). Returns { step = the ride as a T.Plan step, board = its stop's spot
-- { c, x, y, z }, docked }, or nil.
local SHIP_START_NEAR = 60
function Nav.ShipUnderYou(here)
    local T = ns.Travel
    if not (here and T and T.ShipStep) then return nil end
    local function spot(sh, k)
        local st = sh.stops[k]
        local x, y, z = st.x, st.y, st.z
        if sh.k == "zeppelin" and ns.Floors and ns.Floors.Deck then
            local dx, dy, dz = ns.Floors.Deck(st.c, st.x, st.y, st.z)
            if dx then x, y, z = dx, dy, dz end
        end
        return { c = st.c, x = x, y = y, z = z }
    end
    if T.Sailing then
        local sh, from = T.Sailing()
        local step = sh and T.On(sh.k) and T.ShipStep(sh, from)
        -- (and right by its line now)
        local AB = ns.Aboard
        local P = step and AB and AB.Place and AB.Place(step.line, here.c, here.x, here.y)
        local W = AB and AB.WANDER and AB.WANDER[sh and sh.k or "boat"]
        if step and P and W and P.d <= W.side then return { step = step, board = spot(sh, from), docked = false } end
    end
    if InAir() or not (ns.Floors and ns.Floors.Deck and T.On("zeppelin")) then return nil end
    local FL = ns.Floors
    local h = FL.MyHeight and FL.MyHeight()
    for _, sh in ipairs(ns.travel and ns.travel.ships or {}) do
        if sh.k == "zeppelin" then
            for k, st in ipairs(sh.stops) do
                if st.c == here.c and (st.x - here.x) ^ 2 + (st.y - here.y) ^ 2 <= SHIP_START_NEAR * SHIP_START_NEAR then
                    local b = spot(sh, k)
                    local pl = { wc = b.c, wn = b.x, ww = b.y, wz = b.z }
                    local probe = { shipId = sh.id, shipFrom = k }
                    if b.z and (b.x - here.x) ^ 2 + (b.y - here.y) ^ 2 <= SHIP_NEAR * SHIP_NEAR
                        and (not h or math.abs(h - b.z) <= PLAT_Z)
                        and PastEdge(ShipSide(probe, pl), pl, here.c, here.x, here.y) then
                        local step = T.ShipStep(sh, k)
                        if step then return { step = step, board = b, docked = true } end
                    end
                end
            end
        end
    end
end

local function InWater() return (IsSwimming and IsSwimming()) and true or false end

-- (batch 59) your speed over the ground (yards/s, smoothed over about half a second), read each update
local groundV = {}
local function GroundSpeed(c, x, y)
    local g, now = groundV, GetTime()
    if not c then g.c = nil return g.v or 0 end
    if g.c == c and g.t and now > g.t then
        local dt = now - g.t
        local d = math.sqrt((x - g.x) ^ 2 + (y - g.y) ^ 2)
        if d <= 150 then g.v = (g.v or 0) + (d / dt - (g.v or 0)) * math.min(1, dt / 0.5) end
    end
    g.c, g.x, g.y, g.t = c, x, y, now
    return g.v or 0
end
-- (batch B) this update's reading of it
local function GroundV() return groundV.v or 0 end
-- carried along (a ship, a tram) clearly faster than your own feet
local function BeingCarried(c, x, y) return GroundSpeed(c, x, y) > OwnSpeed() + 3 end
-- (batch 59) off a boat or zeppelin before it docked: nothing is worked out again until you stand on
-- something (or swim) and nothing carries you; the trip then goes on from there. LAND_HOLD seconds of it.
local LAND_HOLD = 0.5
local function Landing(land, c, x, y)
    local now = GetTime()
    local still = c and (InWater() or (not InAir() and not BeingCarried(c, x, y)))
    if not still then land.since = nil return false end
    land.since = land.since or now
    return now - land.since >= LAND_HOLD
end
-- the grey line under a boat's or zeppelin's name, by how far the ride has got
local function RideText(t)
    local AB = ns.Aboard
    local p = AB and AB.pin
    local to = t.toName and ns.OneLine(t.toName)
    if p and p.s == t then
        if p.L - p.sd <= AB.DOCK_NEAR then return "Docking: get off when it stops" end
        if to and (t.via or 0) > 0 then return "On board: stay on until " .. to end
        return to and ("On board: get off at " .. to) or "On board: get off at its next stop"
    end
    if t.ride == "zeppelin" then return "Wait at the tower, ride, get off at the other end" end
    return "Wait on the dock, ride, get off at the next stop it names"
end

-- (batch 44) off a zeppelin at the end of ride s: you're on its tower's platform (StopWorld is that spot)
local DECK_BY = 45
local function Landed(s, pc, pn, pw)
    local FL = ns.Floors
    if not (s.ride == "zeppelin" and s.wz and FL and FL.OnDeck and pc) then return end
    local c, n, w = StopWorld(s)
    if c == pc and (n - pn) ^ 2 + (w - pw) ^ 2 <= DECK_BY * DECK_BY then FL.OnDeck(c, n, w, s.wz) end
end

-- (batch 45) Work the current leg out again from where you are. The old line stays up until the new
-- one is ready (route.prevPath). `part`: only as far as the line's next checkpoint.
local function Replan(part)
    local P, idx = ns.Progress, route.idx
    local path = route.paths[idx]
    route.tail = nil
    if part and path and not route.straight[idx] then
        local k = P.NextCheck(path, 5)
        if k then route.tail = { idx = idx, path = path, k = k, c = route.lastC } end
    end
    route.prevPath = path and { idx = idx, path = path } or nil
    route.paths[idx], route.straight[idx] = nil, nil
    route.pathTime, route.offAt, route.onAt = GetTime(), nil, nil
    route.wait = math.min(P.WAIT_MAX, (route.wait or P.WAIT) * 2)
end
-- Off the line (`off` yards), in steps: a little does nothing; more than that for a few seconds works
-- out the way to the line's next checkpoint; far off, the whole leg. First it looks whether you're
-- back on the line somewhere else, and each time it waits longer until you're on the line again.
-- (The limits: the table at the top of Progress.lua. Later legs start at your stops: they stay.)
-- (batch 55) The distance left shown: a rise of under RISE_SMALL yards shows only once it has lasted
-- RISE_HOLD seconds (your place on the line settling a few yards back). A new line, a bigger rise or
-- walking back along the line still shows.
local RISE_SMALL, RISE_HOLD = 10, 2
local function HeldDist(d, p)
    local h, now = route.held, GetTime()
    if not d then return d end
    if not h or h.p ~= p or h.idx ~= route.idx then
        route.held = { p = p, idx = route.idx, d = d }
        return d
    end
    if d > h.d and d - h.d < RISE_SMALL then
        h.since = h.since or now
        if now - h.since < RISE_HOLD then return h.d end
    end
    h.since, h.d = nil, d
    return d
end

-- Is a new line on its way: you're counted off the line, or it's being worked out (the old one is still up)?
function Nav.Recalculating()
    if not route then return false end
    if route.offAt and route.offIdx == route.idx and GetTime() - (route.offSeen or 0) < 0.5 then return true end
    local p = route.prevPath
    return p and p.idx == route.idx and route.paths[route.idx] == nil and true or false
end
-- ...and its sign in the compass: circling arrows beside the distance, turning, in the theme's accent (the Trip
-- windows have the same one with the word, in their status line: RoutePanel.lua)
function Nav.RecalcSign()
    if not arrow or not arrow.dist then return end
    local on = Nav.Recalculating() and arrow.mode == "arrow"
    local s = arrow.recalc
    if on and not s then
        s = arrow:CreateTexture(nil, "OVERLAY")
        s:SetSize(16, 16)
        s:SetPoint("RIGHT", arrow.dist, "LEFT", -5, 0)
        s:SetTexture("Interface\\Buttons\\UI-RefreshButton")
        s:SetDesaturated(true)          -- (the art is gold: greyed first, so the accent is its true color)
        arrow.recalc = s
    end
    if s then
        s:SetShown(on)
        if on then
            if ns.AccentRGB then s:SetVertexColor(ns.AccentRGB(ns.AccentKey and ns.AccentKey())) end
            s:SetRotation(-(GetTime() * 4) % (2 * math.pi))
        end
    end
    -- (the Trip windows' status line changes with it at once)
    if on ~= (arrow.recalcOn or false) then
        arrow.recalcOn = on
        if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
    end
end

-- ...and round your own marker on the minimap and the world map, where you're often looking instead. On
-- their own frames, turned every frame by the path worker's ticker: the compass may be hidden.
function Nav.RecalcMapSigns()
    local on = Nav.Recalculating()
    local signs = Nav.mapSigns or {}
    Nav.mapSigns = signs
    local function ring(key, parent)
        local f = signs[key]
        if not f then
            f = CreateFrame("Frame", nil, parent)
            f.tex = f:CreateTexture(nil, "OVERLAY")
            f.tex:SetAllPoints(f)
            if key == "mini" then       -- (a thinner line on the minimap than the button art's)
                f.tex:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\RecalcRing.tga")
            else
                f.tex:SetTexture("Interface\\Buttons\\UI-RefreshButton")
                f.tex:SetDesaturated(true)
            end
            signs[key] = f
        end
        if ns.AccentRGB then f.tex:SetVertexColor(ns.AccentRGB(ns.AccentKey and ns.AccentKey())) end
        f.tex:SetRotation(-(GetTime() * 4) % (2 * math.pi))
        return f
    end
    -- the minimap: its middle is you, unless a minimap add-on's map has been dragged away from you
    local w = on and not (ns.db and ns.db.miniRecalc == false) and Minimap and Minimap:IsVisible() and Minimap:GetWidth()
    local near = false
    if IsNum(w) and w >= 4 then
        local radius, ox, oy = MiniView(w)
        near = ox * ox + oy * oy < radius * radius
    end
    if near then
        local f = ring("mini", Minimap:GetParent() or UIParent)
        f:SetFrameStrata(Minimap:GetFrameStrata())
        f:SetFrameLevel(Minimap:GetFrameLevel() + 7)
        f:SetSize(32, 32)
        f:ClearAllPoints()
        f:SetPoint("CENTER", Minimap, "CENTER", 0, 0)
        f:Show()
    elseif signs.mini then
        signs.mini:Hide()
    end
    -- the world map, when it shows where you are
    local canvas = on and mapHost and WorldMapFrame and WorldMapFrame:IsShown() and WorldMapFrame:GetCanvas()
    local cx, cy
    if canvas then
        local pm, px, py = Nav.PlayerPos()
        if pm then cx, cy = ToCanvas(pm, px, py) end
    end
    if cx and cx >= 0 and cx <= 1 and cy >= 0 and cy <= 1 then
        local sc = WorldMapFrame.ScrollContainer
        local scale = (sc and sc.GetCanvasScale and sc:GetCanvasScale()) or 1
        if not scale or scale <= 0 then scale = 1 end
        local f = ring("world", mapHost)
        f:SetFrameStrata("FULLSCREEN")
        f:SetSize(40 / scale, 40 / scale)
        f:ClearAllPoints()
        f:SetPoint("CENTER", canvas, "TOPLEFT", cx * canvas:GetWidth(), -cy * canvas:GetHeight())
        f:Show()
    elseif signs.world then
        signs.world:Hide()
    end
end

local function Drift(path, off, carried, pn, pw)
    local P, now = ns.Progress, GetTime()
    local i = route.nextPt or 2
    -- (indoors the ways are narrow: leaving the line by a few yards already means another way)
    local inside = path[i] and path[i].fl or path[i - 1] and path[i - 1].fl
    local m = path.mark
    local stuck = m and m.stuck and now - m.stuck >= P.HOLD
    if off <= (inside and P.OFF_IN or P.OFF_OUT) and not stuck then
        route.offAt, route.onAt = nil, route.onAt or now
        if now - route.onAt > P.WAIT_RESET then route.wait = nil end
        return
    end
    route.onAt = nil
    -- (in the air your height isn't known, and a line from up there would be wrong once you land)
    if carried or pathJob or InAir() then route.offAt = nil return end
    route.offAt = route.offAt or now
    route.offSeen, route.offIdx = now, route.idx          -- (Nav.Recalculating)
    if not stuck and now - route.offAt < ((inside or off > P.OFF_BIG) and P.HOLD_BIG or P.HOLD) then return end
    local here = ns.Floors and ns.Floors.Current()
    if P.Rejoin(path, { x = pn, y = pw }, LineZ(here), not LineZ(here) and UpFar or nil) then
        route.offAt = nil
        ns.RefreshOverlay()
        return
    end
    -- (batch I) always the whole leg from where you are: a join to a checkpoint further on drew long
    -- lines you wouldn't follow
    if now - (route.pathTime or 0) > (route.wait or P.WAIT) then Replan(false) end
end

-- (batch A) A safety net: on the line, but the distance left keeps rising while you walk (RISE_YD more
-- than its lowest, rising for RISE_T seconds): the line's way doesn't fit where you go (the Orgrimmar
-- tower's line started at the top while you walked out along the street it also uses), so it's worked
-- out again from where you are.
local RISE_T, RISE_YD = 2.5, 6                 -- (batch I: 2.5 s, was 5)
local function WatchRise(path, dist, carried)
    local now = GetTime()
    local w = route.rise
    if carried or pathJob or not dist or InAir() then route.rise = nil return end
    if not w or w.path ~= path or w.idx ~= route.idx then
        route.rise = { path = path, idx = route.idx, low = dist }
        return
    end
    if dist <= w.low + 0.5 then
        if dist < w.low then w.low = dist end
        w.up = nil
        return
    end
    w.up = w.up or now
    if dist - w.low >= RISE_YD and now - w.up >= RISE_T and now - (route.pathTime or 0) > RISE_T then
        route.rise = nil
        Replan(false)
    end
end

-- (batch 50) the minimap while ride s is the current leg (it used to be empty then)
local function RideMini(s, pc, pn, pw, tc, tn, tw)
    -- (the tram has no map: the train and its track by where the game says you are in there)
    if not pc and s.ride == "tram" and ns.RideMark then
        local m, n, w = ns.RideMark.Tram(s)
        if m then
            local ok, err = pcall(UpdateMini, n, w, { c = tc }, m.c, { ride = "tram", line = m.line, mark = m })
            if not ok then Warn("miniWarned", "minimap line", err) end
            return
        end
    end
    if not pc then HideMini() return end
    local ok, err = pcall(UpdateMini, pn, pw, { c = tc, n = tn, w = tw }, pc, s)
    if not ok then Warn("miniWarned", "minimap line", err) end
end

-- Taken away from the leg you're on: works the trip out again from where you are, and says so (true).
-- 1. A boat or zeppelin that isn't this leg's ride, or the next one's, carries you along its line: you stayed
--    on past your stop, or got on another one. The trip then starts with that ride (Nav.ShipUnderYou).
-- 2. On another continent than the stop you walk to, standing still or walking there, for AWAY_HOLD seconds
--    (the ride back is over, a portal, a summon). Once for each stop and continent: with no way back
--    in the travel types that are on, planning again wouldn't change it.
Nav.AWAY_HOLD, Nav.CARRY_AGAIN, Nav.STOP_CLEAR = 3, 15, 80
function Nav.TakenAway(t, nx, pc, pn, pw, tc)
    local AB, T, now = ns.Aboard, ns.Travel, GetTime()
    if not pc or route.offShip or (AB and AB.Pinned()) or (UnitOnTaxi and UnitOnTaxi("player")) then return false end
    local sh, from, to
    if T and T.Sailing then sh, from, to = T.Sailing() end
    if sh and now - (route.carryPlan or -99) > Nav.CARRY_AGAIN then
        local function its(s) return s and s.shipId == sh.id and s.shipFrom == from end
        -- (still counted as riding for a moment after it docked at your stop)
        local l = AB and AB.last
        local came = l and l.docked and l.s and l.s.shipId == sh.id and l.s.shipTo == to and now - (l.t or 0) < 60
        -- (and only once it's clearly away from its stops: near one it may be coming in, or you're walking its deck)
        local by = false
        for _, st in ipairs(sh.stops) do
            if st.c == pc and (st.x - pn) ^ 2 + (st.y - pw) ^ 2 < Nav.STOP_CLEAR * Nav.STOP_CLEAR then by = true end
        end
        if not by and not its(t) and not (t.auto and its(nx)) and not came then
            local u = Nav.ShipUnderYou({ c = pc, x = pn, y = pw })
            if u and not u.docked then
                route.carryPlan = now
                ns.Print(("The %s is taking you to %s: the trip is worked out again."):format(sh.k, ns.OneLine(u.step.toName or "its next stop")))
                Nav.PlanTravel()
                return true
            end
        end
    end
    if Ride(t) or not tc or pc == tc then
        route.awayT = nil
        if pc == tc then route.awayFor, route.awayC = nil, nil end
        return false
    end
    if sh or InAir() or BeingCarried(pc, pn, pw) then route.awayT = nil return false end
    route.awayT = route.awayT or now
    if now - route.awayT < Nav.AWAY_HOLD or (route.awayFor == t and route.awayC == pc) then return false end
    route.awayFor, route.awayC, route.awayT = t, pc, nil
    ns.Print("You're on another continent than your next stop: the trip is worked out again.")
    Nav.PlanTravel()
    return true
end

local function Update()
    local t = Current()
    if not t then
        -- no trip: with Options > Arrow "Keep it on the screen with no trip", the arrow or compass idles
        if arrow.idle and not arrow.stopped then
            -- (on a flight, boat or zeppelin the idle compass says so, with the time left)
            local tr = ns.Travel and ns.Travel.InTransit and ns.Travel.InTransit()
            SetArrowMode(tr and tr.kind or "arrow")
            arrow.tex:SetRotation(0)
            arrow.dist:SetText(tr and tr.time or "No trip")
            arrow.name:SetText(tr and tr.title or "|cffaaaaaaDouble-click the map or use Search to start one|r")
            Compass(nil)
        end
        return
    end
    arrow.idle = nil
    if not Nav.calibrated then Calibrate() end
    local num, total = DisplayNumber(route.idx)
    -- "Stop 2 of 10" on its own line, the place name under it (and its coordinates under that)
    local label = (not (Ride(t) or t.auto) and total > 1) and ("Stop %d of %d\n%s"):format(num, total, t.name) or t.name
    local pm, px, py = Nav.PlayerPos()
    local pc, pn, pw
    if pm then pc, pn, pw = WorldPos(pm, px, py) end
    local tc, tn, tw = StopWorld(t)
    local carried = Carried(pc, pn, pw)
    GroundSpeed(pc, pn, pw)
    local AB = ns.Aboard
    -- (batch 52) a ride pinned earlier that isn't your leg any more (the trip changed): let it go
    if AB and AB.pin and AB.pin.s ~= t then AB.Clear() end
    if AB and AB.Pinned() then carried = true end
    route.onBoard = nil        -- (set below while riding: the Trip window says "On board")
    local nx = route.stops[route.idx + 1]

    -- (any flight that isn't the trip's own: taken by hand, or the trip was started in the air before the flight
    -- was known: worked out again with it as the first step, once per flight)
    if UnitOnTaxi and UnitOnTaxi("player") then
        local T = ns.Travel
        local fly = T and T.Flying and T.Flying()
        local leg = t.ride == "flight" and t or t.auto and not Ride(t) and nx and nx.ride == "flight" and nx or nil
        if fly and route.flyPlan ~= fly then
            route.flyPlan = fly
            local st = T.FlightStep({ c = pc, x = pn, y = pw })
            if not leg or st and leg.toName ~= st.toName then
                Nav.PlanTravel()
                return
            end
        end
        if not leg then
            if not route.landPlan then Nav.PlanTravel() return end
            route.onBoard = route.idx
            SetArrowMode("flight")
            arrow.dist:SetText("In flight")
            arrow.name:SetText(ns.OneLine(t.name) .. "\n|cffaaaaaaThe route starts where you land|r")
            HideMini()
            return
        end
    elseif route.landPlan then
        Nav.PlanTravel()
        return
    end

    -- (batch 52) the walk to a dock, tower or tram door: done when you're on board, not on arrival
    if t.auto and not Ride(t) and nx and nx.ride == "flight" and UnitOnTaxi and UnitOnTaxi("player") then
        Advance()                                       -- (batch I: in the air: the flight is your leg now)
        return
    end
    if AB and t.auto and not Ride(t) and nx then
        if ShipRide(nx) then
            if AB.Board(nx, pc, pn, pw, OwnSpeed(), GetTime()) then
                Advance(("On board: %s."):format(ns.OneLine(nx.name)))
                return
            end
        elseif nx.ride == "flight" then
            -- (batch I) the flight starts once you're in the air
            if UnitOnTaxi and UnitOnTaxi("player") then
                Advance()
                return
            end
        elseif nx.ride == "tram" then
            local near = pc and tc and pc == tc and (tn - pn) ^ 2 + (tw - pw) ^ 2 <= WAIT_NEAR * WAIT_NEAR
            if near then t.nearRide = GetTime() end
            -- (through the door: the tram is a place of its own, off this map)
            if not (pc and tc and pc == tc) and (t.waitRide or (t.nearRide and GetTime() - t.nearRide < 30)) then
                Advance(("Through the door: %s."):format(ns.OneLine(nx.name)))
                return
            end
        end
    end

    if Nav.TakenAway(t, nx, pc, pn, pw, tc) then return end

    if Ride(t) then
        -- (nothing to walk on this leg, but the walking legs after it are worked out meanwhile: a
        -- route that starts with a flight used to sit on "Calculating route..." until you landed)
        local ok, err = pcall(ManagePaths, pc, pn, pw)
        if not ok then Warn("pathWarned", "pathfinding", err) end
    end
    -- a walk to a tram door, dock or tower whose ride you've already taken (the tram's door is a
    -- portal: you can go through it before you're right at its spot): on past the ride
    if t.auto and not Ride(t) and nx and nx.ride and nx.ride ~= "flight" and pc then
        local nc, nn, nw = StopWorld(nx)
        if nc == pc and math.sqrt((nn - pn) ^ 2 + (nw - pw) ^ 2) < 150 and not (ShipRide(nx) and carried)
            and not (tc == pc and math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2) < 300) then
            Advance()
            Advance()
            Landed(nx, pc, pn, pw)
            return
        end
    end
    if t.hearth then
        SetArrowMode("hearth")
        if pc and tc and pc == tc and math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2) < 60 then
            Advance()
            return
        end
        local cd = ns.Hearth and ns.Hearth.Cooldown() or 0
        arrow.dist:SetText(cd > 0 and ("%d:%02d"):format(math.floor(cd / 60), math.floor(cd % 60)) or "Ready")
        arrow.name:SetText("Use your " .. (ns.Hearth and ns.Hearth.ItemName() or "Hearthstone") .. "\n" .. t.name:gsub("^Hearthstone to ", "to "))
        HideMini()
        return
    end
    if t.ride then
        -- a ride: nothing to walk; done when you're at the other end (off the flight, off the ship)
        local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
        -- (batch 32) a flight you haven't taken off on yet: the arrow stays on the flight master (the
        -- walk to him ends 15 yards off) until you're in the air; the flight's own display starts then
        if t.ride == "flight" and not onTaxi then
            local fm = route.stops[route.idx - 1]
            local fc, fn, fw
            if fm and fm.auto and not Ride(fm) then fc, fn, fw = StopWorld(fm) else fm = nil end
            -- (batch I) no walk to him (the trip started beside him): more than FM_OFF yards from where it
            -- started, the trip is worked out again, with the walk back to him
            local b = t.board
            if not fc and b and pc and b.c == pc and math.sqrt((b.x - pn) ^ 2 + (b.y - pw) ^ 2) > FM_OFF
                and GetTime() - (route.boardPlan or 0) > 15 then
                route.boardPlan = GetTime()
                Nav.PlanTravel()
                return
            end
            if not fc and b and pc and b.c == pc then fc, fn, fw = b.c, b.x, b.y end
            if fc and pc and fc == pc and math.sqrt((fn - pn) ^ 2 + (fw - pw) ^ 2) < 80 then
                SetArrowMode("arrow")
                local east, north = -(fw - pw), fn - pn
                local facing = GetPlayerFacing and Plain(GetPlayerFacing())
                arrow.tex:SetRotation(-(math.atan2(east, north) + (facing or 0)))
                Compass(math.atan2(east, north) + (facing or 0))
                arrow.dist:SetText(ns.FmtDist(math.sqrt(east * east + north * north)))
                arrow.name:SetText(ns.OneLine(fm and fm.name or b and b.name or "Flight master") .. "\n|cffaaaaaaTalk to the flight master: "
                    .. t.name .. ", " .. ns.ShortTime(t.s, t.exact) .. "|r")
                RideMini(t, pc, pn, pw, tc, tn, tw)
                return
            end
        end
        -- (batch 52) a boat or zeppelin: on board, off it, docked
        if ShipRide(t) and AB then
            local now = GetTime()
            -- (batch 59) off it before its stop: wait till you land, then go on from there
            local land = route.offShip
            if land and land.s ~= t then route.offShip, land = nil, nil end
            if land and AB.Board(t, pc, pn, pw, OwnSpeed(), now) then
                route.offShip, land = nil, nil                -- (back on board: it carries you again)
            end
            if land then
                if InAir() then land.lastAir = now end
                if Landing(land, pc, pn, pw) then
                    route.offShip = nil
                    local d = pc and tc and pc == tc and math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2)
                    -- (batch 65) off by a fall or a swim: the floor is where you landed. A fall's length says
                    -- how far down from the deck (about the height of its stop's platform near the stop):
                    -- the floor of this spot nearest that, or the ground.
                    if (land.why == "fall" or land.why == "swim") and ns.Floors and ns.Floors.Landed then
                        local z
                        if land.why == "fall" and land.air and t.wz and land.near then
                            local secs = math.max(0, (land.lastAir or now) - land.air)
                            z = t.wz - math.max(0, AB.GRAVITY * secs * secs / 2 - AB.JUMP_V * secs / 2)
                        end
                        ns.Floors.Landed(pc, pn, pw, z)
                    end
                    if land.near and d and d < 150 then
                        -- (off near its stop, toward the exit: arrived; down a long way or in the water,
                        -- you're not on its platform)
                        if land.why == "fall" or land.why == "swim" then
                            Advance(("Off the %s near its stop: the walk starts here."):format(t.ride))
                            -- (the walk was worked out from the platform: again, from where you are)
                            route.paths[route.idx], route.straight[route.idx], route.prevPath = nil, nil, nil
                            if pathJob and pathJob.idx == route.idx then pathJob = nil end
                            ns.RefreshOverlay()
                        else
                            Advance()
                            Landed(t, pc, pn, pw)
                        end
                        return
                    end
                    ns.Print(("Off the %s before its stop: the trip is worked out again from here."):format(t.ride))
                    Nav.PlanTravel()
                    return
                end
                SetArrowMode(t.ride)
                arrow.dist:SetText("...")
                arrow.name:SetText(ns.OneLine(t.name) .. "\n|cffaaaaaa" .. ((land.why == "lost" or land.why == "late")
                    and ("Lost track of the " .. t.ride .. ": the trip goes on once you stop moving")
                    or ("Off the " .. t.ride .. ": the trip goes on once you land")) .. "|r")
                HideMini()
                return
            end
            if AB.Pinned(t) or AB.Board(t, pc, pn, pw, OwnSpeed(), now) then
                local st, why, near = AB.Update(t, pc, pn, pw, now, OwnSpeed(), InAir(), InWater(),
                    tc and { c = tc, x = tn, y = tw } or nil)
                if st == "docked" then
                    Advance()
                    Landed(t, pc, pn, pw)
                    return
                elseif st == "off" then
                    -- (batch 59: nothing is worked out again until you've landed; see `land` above)
                    route.aboard = nil
                    route.offShip = { s = t, why = why, near = near, air = AB.last and AB.last.air }
                    return
                end
                carried = true
            else
                -- not on board yet: the way to where it leaves, as for a flight before take-off. (If you're
                -- already by its other end, you got there some other way: arrived.)
                local d = pc and tc and pc == tc and math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2)
                local b = t.board or (t.line and t.line[1])
                local bc, bn, bw = b and b.c, b and b.x, b and b.y
                local bd = bc and pc == bc and math.sqrt((bn - pn) ^ 2 + (bw - pw) ^ 2)
                if d and d < 150 and not carried and not (bd and bd < 300) then
                    Advance()
                    Landed(t, pc, pn, pw)
                    return
                end
                SetArrowMode("arrow")
                -- (batch B) a trip that starts on a zeppelin's platform: on the docked ship, or down off the
                -- platform (the ramp, off the edge), as for the walk to it. b.z: the platform's height.
                local plat = t.ride == "zeppelin" and b and b.z and b.c and { wc = b.c, wn = b.x, ww = b.y, wz = b.z } or nil
                if plat and t.boardAt and t.boardAt.wc == plat.wc and t.boardAt.wn == plat.wn and t.boardAt.ww == plat.ww then
                    plat = t.boardAt                         -- (it keeps the on board state between updates)
                end
                t.boardAt = plat
                local onShip = plat and bd and (bd <= SHIP_NEAR or plat.onShip) and OnDockedShip(plat, t, pc, pn, pw)
                    or t.ride == "boat" and OnDockedShip(t, t, pc, pn, pw) or false
                if onShip and ns.RideMark then ns.RideMark.SetDocked(t) end
                -- (batch H) off the platform's own cells on a side other than the ship's for 1 s or 6 yd
                -- (OffPlatform), else down the ramp by the floor tracker or a fall (BelowPlatform)
                if plat and plat.downRamp then plat.wasDown = true end
                if plat and bd and bd < 10 and not plat.downRamp then plat.wasDown = nil end
                local offPlat = plat and bd and not onShip and bd <= WAIT_NEAR and OffPlatform(plat, ShipSide(t, plat), pc, pn, pw) or false
                local below = plat and bd and not onShip and (offPlat or (plat.wasDown and bd >= 15) or BelowPlatform(plat)) or false
                -- (batch H) on the platform: anywhere on its own cells, not only near the boarding spot
                -- (batch M: the strip within ZEP_STRIP yards of the boarding spot only)
                local onPlatNow = plat and not below and not onShip and OnStrip(plat, pc, pn, pw) or false
                if bd then
                    local east, north = -(bw - pw), bn - pn
                    local facing = GetPlayerFacing and Plain(GetPlayerFacing())
                    arrow.tex:SetRotation(-(math.atan2(east, north) + (facing or 0)))
                    Compass(math.atan2(east, north) + (facing or 0))
                    -- (batch 63: at the platform or dock itself, that instead of yards)
                    local here = onShip and "On board"
                        or ((t.ride == "zeppelin" and plat and onPlatNow) or (not (t.ride == "zeppelin" and plat) and bd < 15)) and not below
                        and (t.ride == "zeppelin" and "On the platform" or "At the dock") or nil
                    arrow.dist:SetText(here or ns.FmtDist(bd))
                    if onShip and AB.Still and OwnSpeed() < 0.5 and GroundV() < 0.5 then AB.Still(t, now) end
                    -- (far from where it leaves, or under its platform: the trip is worked out again, with the
                    -- walk there first)
                    if (bd > WAIT_FAR or below) and now - (route.boardPlan or 0) > 15 and not BeingCarried(pc, pn, pw) then
                        route.boardPlan = now
                        -- (down the ramp but the tracker still on the platform or the ground: the ramp's
                        -- floor here, the highest under the platform, so the walk back up starts on it)
                        local FL = ns.Floors
                        local h = FL and FL.MyHeight and FL.MyHeight()
                        -- (batch M) off the strip up top (not a fall, not the ramp): the tracker keeps the platform's
                        -- height, so the walk back starts up there, not at the tower's foot
                        if offPlat and not plat.fell and not plat.downRamp and not plat.wasDown and FL and FL.OnDeck then
                            FL.OnDeck(plat.wc, plat.wn, plat.ww, plat.wz)
                        end
                        if below and plat.wasDown and FL and FL.At and FL.Landed and not (h and plat.wz - h > PLAT_Z) then
                            local a, r, col = FL.At(pc, pn, pw)
                            local e = a and FL.Cells(a)[r * a.wd + col]
                            local rz
                            for j = 1, e and #e or 0 do
                                if e[j] < plat.wz - PLAT_Z and (not rz or e[j] > rz) then rz = e[j] end
                            end
                            if rz then FL.Landed(pc, pn, pw, rz) end
                        end
                        Nav.PlanTravel()
                        return
                    end
                else
                    arrow.dist:SetText("?")
                end
                local bname = t.board and t.board.name
                -- (batch 63) when it comes and goes, once learned from a ride
                local AB2, sched = ns.Aboard, ""
                local to = ns.OneLine(t.toName or t.name)
                local onText = onShip and ("Stay on: it takes you to " .. to)
                if AB2 and AB2.When and bd then
                    local at = (onShip or (((t.ride == "zeppelin" and plat and onPlatNow) or (not (t.ride == "zeppelin" and plat) and bd < 15)) and not below))
                    local arrive, leave, docked, _, guess = AB2.When(t, onShip and -AB2.MARGIN or at and (2 - AB2.MARGIN) or bd / math.max(1, Speed()),
                        at and AB2.HOLD or nil)
                    local kind = t.ride == "zeppelin" and "Zeppelin" or "Boat"
                    if leave and onShip then
                        route.leaveText, route.leaveT = LeavesIn(leave, guess), GetTime()     -- (batch C: the Trip row shows it too)
                        onText = LeavesIn(leave, guess) .. ": stay on for " .. to
                    elseif onShip then
                        sched = ""
                    elseif leave then
                        sched = "\n|cffcccccc" .. ((docked or not at) and (docked and at and ("%s here now\n%s"):format(kind, LeavesIn(leave, guess))
                            or ("%s leaves in %s"):format(kind, Clk(leave, guess)))
                            or ("%s here in %s\nLeaves in %s"):format(kind, Clk(arrive, guess), Clk(leave, guess))) .. "|r"
                    else
                        sched = "\n|cff888888Times not learned yet: ride once to learn them|r"
                    end
                end
                arrow.name:SetText(ns.OneLine(bname or t.name) .. "\n|cffaaaaaa" .. (onText or (WaitText(t)
                    .. (bname and (": " .. ns.OneLine(t.name)) or ""))) .. "|r" .. sched)
                RideMini(t, pc, pn, pw, tc, tn, tw)
                return
            end
        end
        SetArrowMode(t.ride)
        if carried and not ShipRide(t) then route.aboard = t end
        if (carried or onTaxi) and (t.ride or t.auto) then route.onBoard = route.idx end
        if pc and tc and pc == tc and not onTaxi then
            local d = math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2)
            -- (batch 44: a boat or zeppelin still moving hasn't docked: it used to count as arrived
            -- 150 yards out, so its icon and time went and the walk's time came up in the air)
            if d < (t.ride == "flight" and 80 or 150) and not (ShipRide(t) and carried) then
                Advance()
                Landed(t, pc, pn, pw)
                return
            end
        end
        local how
        if t.ride == "flight" then
            how = onTaxi and "In flight" or "Talk to the flight master"
        elseif t.ride == "boat" or t.ride == "zeppelin" then
            how = RideText(t)
        elseif t.ride == "tram" then
            how = "Take the tram, get off at the other end"
            if carried and t.toName then
                how = "On the tram: get off at " .. (ns.OneLine(t.toName):gsub("^Deeprun Tram %((.-)%)$", "%1"))
            end
        elseif t.ride == "teleport" then
            local ready = not t.spell or not (ns.Travel and ns.Travel.SpellCooldown) or ns.Travel.SpellCooldown(t.spell) == 0
            how = ready and "Cast it now" or "Waiting for the spell"
        end
        local left = t.ride == "flight" and onTaxi and ns.Travel and ns.Travel.FlightElapsed and ns.Travel.FlightElapsed()
        local sail = RideLeft(t)
        if left then
            arrow.dist:SetText("lands in " .. ns.ShortTime(math.max(1, (t.s or 0) - left), t.exact))
        elseif sail then
            arrow.dist:SetText("Arrives in " .. ns.ShortTime(sail, t.exact))   -- (batch F: exact once its times are learned)
        else
            arrow.dist:SetText(ns.ShortTime(t.s, t.exact))
        end
        arrow.name:SetText(t.name .. "\n|cffaaaaaa" .. (how or "") .. "|r")
        RideMini(t, pc, pn, pw, tc, tn, tw)
        return
    end
    SetArrowMode("arrow")

    if not (pc and tc and pc == tc) then
        arrow.dist:SetText("?")
        arrow.name:SetText(label .. (pc and tc and "\nOn another continent" or "\nPosition unavailable here"))
        HideMini()
        return
    end

    -- a jump (released as a ghost, a teleport, a summon): a walking path worked out from where you
    -- were is no use, so work it out again from here right away instead of drawing the old one
    if route.lastC == pc and route.lastN and ((route.lastN - pn) ^ 2 + (route.lastW - pw) ^ 2) > 60 * 60 then
        local path = route.paths[route.idx]
        local p1 = path and path[1]
        if p1 and ((p1.x - pn) ^ 2 + (p1.y - pw) ^ 2) > 60 * 60 then
            route.paths[route.idx], route.prevPath, route.nextPt = nil, nil, nil
            if pathJob and pathJob.idx == route.idx then pathJob = nil end
            ns.RefreshOverlay()
        end
    end
    route.lastC, route.lastN, route.lastW = pc, pn, pw

    local direct = math.sqrt((tn - pn) ^ 2 + (tw - pw) ^ 2)
    -- (a stop whose level is only a guess waits there for you to talk to someone, or for Found)
    local lvInfo = Nav.LevelInfo(t)
    t.atSpot = nil
    -- (batch 52: at a dock, tower or tram door it waits for you to get on; see the top of Update)
    local waits = t.auto and WaitsForRide(nx)
    -- (batch B) at a zeppelin's tower the wait also ends more than PLAT_BELOW yards under the platform
    -- (down the ramp, off the edge), unless you're on the docked ship. It used to be 45 yards flat, so
    -- "On the platform" stayed all the way down the ramp. The way back up is worked out again.
    local below = waits and nx.ride == "zeppelin" and BelowPlatform(t)
    -- (batch H) or off the platform's own cells on a side other than the ship's for 1 s or 6 yd
    local zep = waits and nx.ride == "zeppelin" and t.wz and t.wn and true or false
    local offPlat = t.waitRide and zep and not t.onShip
        and not OnDockedShip(t, nx, pc, pn, pw) and OffPlatform(t, ShipSide(nx, t), pc, pn, pw)
    -- (on the docked boat's deck, which is longer than BOAT_NEAR: still waiting there)
    local onBoat = waits and nx.ride == "boat" and OnDockedShip(t, nx, pc, pn, pw)
    if t.waitRide and not onBoat and (direct > WaitFar(nx) or below or offPlat) then
        -- (batch M) off the strip up top (not a fall, not down the ramp): the floor tracker keeps the platform's
        -- height (as after a ride), so the line back starts up there and not at the tower's foot
        if offPlat and not below and not t.fell and not t.downRamp and ns.Floors and ns.Floors.OnDeck then
            ns.Floors.OnDeck(t.wc or pc, t.wn, t.ww, t.wz)
        end
        t.waitRide, t.onShip, t.onPlat, t.offPlat, t.downRamp, t.fell = nil, nil, nil, nil, nil, nil
        t.offT, t.offYd, t.offX, t.offY = nil, nil, nil, nil
        if direct <= WAIT_NEAR or (nx and nx.ride == "flight") then Replan(false) end
    end
    -- (batch M) at a zeppelin's tower you arrive on the strip: the platform's own cells within ZEP_STRIP yards
    -- of the boarding spot, with the floor tracker up at its height. Walking back onto it says "On the platform"
    -- again whatever the old line said (one worked out from the ground never "arrived"), so "On board" works.
    local strip
    if zep and not below then
        local plat = OnStrip(t, pc, pn, pw)
        local FL = ns.Floors
        local h = FL and FL.MyHeight and FL.MyHeight()
        strip = plat and h and math.abs(h - t.wz) <= PLAT_BELOW or false
        if plat == nil then strip = nil end                    -- (no floor data here: as before)
    end
    local arrivedNow
    if strip ~= nil then
        arrivedNow = strip
    elseif onBoat then
        arrivedNow = true
    elseif waits and nx.ride == "flight" then
        arrivedNow = direct < FM_NEAR and not below and not OtherLevel(t, tc, tn, tw, pc, pn, pw, pm)
    else
        arrivedNow = Arrived(t, direct) and not below and not OtherLevel(t, tc, tn, tw, pc, pn, pw, pm)
    end
    if arrivedNow then
        if waits then
            if not t.waitRide then
                t.waitRide = true
                if not t.waitSaid then
                    t.waitSaid = true            -- (said once, also when you walk off and come back)
                    ns.Print(("At %s. %s: %s."):format(ns.OneLine(t.name), WaitText(nx), ns.OneLine(nx.name)))
                end
            end
        elseif not lvInfo then
            Advance()
            return
        else
            t.atSpot = true
        end
    end

    local east, north, dist = -(tw - pw), tn - pn, direct
    local note = ""
    if ns.Floors then
        -- which floor you're on; a different guess (teleport, going in or out...) re-plans the leg
        local fp, changed = ns.Floors.Track(pc, pn, pw, pm, px, py)
        -- (batch 32: the floor is also followed between updates, map open or not: a change seen
        -- there re-plans the leg too)
        if ns.Floors.TakeChanged and ns.Floors.TakeChanged() then changed = true end
        -- (batch G) the map line's solid/dotted parts go by your reach on the line: redraw when it changes
        local lp = route.paths[route.idx]
        local lz = type(lp) == "table" and YourReach(lp) or 0
        if lz ~= route.drawnLevel then
            route.drawnLevel = lz
            ns.RefreshOverlay()
        end
        -- (down after a fall from anywhere: the old line started from up there, and it may still pass close by
        -- you (a tower's stairs), so it's always worked out again; not while you're in the air)
        if ns.Floors.Fell and ns.Floors.Fell() and not InAir() and not pathJob then
            ns.Floors.ClearFell()
            if not t.waitRide and route.paths[route.idx] ~= nil then
                Replan(false)
                changed = false
            end
        end
        -- (also when the last try found no way: from another level there may be one)
        -- (batch 45: not when the line has a piece on your level right by you: you go on from there)
        if changed and not InAir() and not t.waitRide and route.paths[route.idx] ~= nil and not pathJob and GetTime() - (route.pathTime or 0) > math.max(3, route.wait or 0) then
            local p = route.paths[route.idx]
            if not (p and not route.straight[route.idx] and ns.Progress.Rejoin(p, { x = pn, y = pw }, fp and fp.z, not fp and UpFar or nil, true)) then
                Replan(false)
            end
        end
    end
    -- No walking way found from where you were (or only a straight line): try again once you've
    -- walked RETRY_YD on (the floor guess there may have been a scrap of floor cut off in the data,
    -- or the wrong level). It used to stay that way until the stops were moved.
    -- (a later leg worked out ahead from the stop before it counts from where it became yours)
    if not pathJob and not t.unreachable and (route.paths[route.idx] == false or route.straight[route.idx]) then
        local fa = route.failAt
        if not fa or fa.idx ~= route.idx or fa.c ~= pc then
            route.failAt = { idx = route.idx, c = pc, x = pn, y = pw }
        elseif ((fa.x - pn) ^ 2 + (fa.y - pw) ^ 2) > RETRY_YD * RETRY_YD and GetTime() - (route.pathTime or 0) > 2 then
            route.failAt = nil
            route.paths[route.idx], route.straight[route.idx] = nil, nil
            route.pathTime = GetTime()
        end
    end
    ManagePaths(pc, pn, pw)
    local path = route.paths[route.idx]
    -- (while a new line is worked out, the old one goes on: it's still drawn too)
    local old = path == nil and route.prevPath and route.prevPath.idx == route.idx and route.prevPath.path or nil
    if path or old then
        local here = ns.Floors and ns.Floors.Current()
        local ax, ay, falta, off, nextPt = ns.Progress.Update(path or old, { x = pn, y = pw }, 25, LineZ(here), not LineZ(here) and UpFar or nil, GetTime())
        route.nextPt = nextPt
        -- (batch 45) on a Collision Routes line the height of the line under you is known, also on
        -- stairs the floor data has no floor for: the floor tracker goes by it there
        if ns.Floors and ns.Floors.Hint then
            local p = path or old
            ns.Floors.Hint(pc, pn, pw, off <= 2.5 and ns.Progress.Height(p) or nil, off <= 2.5 and Nav.LineHeights(p, pn, pw) or nil)
        end
        -- (batch 55) going round a zeppelin tower's ramp: the floor tracker keeps to your lap by the line
        if ns.Floors and ns.Floors.Spiral then ns.Floors.Spiral(pc, ns.Progress.SpiralHint(path or old)) end
        east, north, dist = -(ay - pw), ax - pn, HeldDist(falta, path or old)
        -- (batch 32: no "off route" wording any more: the time left always shows)
        -- (batch 52: waiting at a dock or on the zeppelin's deck before it leaves is no reason for a new line)
        if path and not t.waitRide then
            Drift(path, off, carried, pn, pw)
            if route.paths[route.idx] == path then WatchRise(path, falta, carried) end
        end
    elseif path == nil and ns.Terrain and ns.terrain then
        note = " |cffaaaaaa(calculating route...)|r"
    elseif path == false or route.straight[route.idx] then
        note = "\n|cffaaaaaaNo walking way known: find a way (OnMyWay GPS learns it)|r"
    end
    if path then
        for i = math.max(1, (route.nextPt or 2) - 1), #path do
            if path[i].gapAfter then
                -- (batch 35: a gap can be anywhere now, not only the last stretch)
                note = path[i].climb and "\n|cffaaaaaaDotted part: a short steep climb, try jumping up|r"
                    or (i >= #path - 1) and "\n|cffaaaaaaLast stretch: no known way, find a way up|r"
                    or "\n|cffaaaaaaDotted part: no known way, find your own|r"
                break
            end
        end
    end
    -- (batch 63) waiting for the ride: where you are instead of yards to go (the spot you were sent to
    -- is the platform's edge, within 15 yd of you)
    -- (batch 63) and when the ship comes and goes, once learned from a ride (Aboard.lua AB.When)
    local atText
    local AB = ns.Aboard
    local shipName = nx and (nx.ride == "zeppelin" and "Zeppelin" or nx.ride == "boat" and "Boat") or nil
    if t.waitRide and nx then
        local to = ns.OneLine(nx.toName or nx.name)
        if OnDockedShip(t, nx, pc, pn, pw) then
            atText = "On board"
            if ns.RideMark then ns.RideMark.SetDocked(nx) end
            if AB and AB.Still and OwnSpeed() < 0.5 and GroundV() < 0.5 then AB.Still(nx, GetTime()) end
            local _, leave, guess
            if AB and AB.When then _, leave, _, _, guess = AB.When(nx, -AB.MARGIN, AB.HOLD) end
            if leave then route.leaveText, route.leaveT = LeavesIn(leave, guess), GetTime() end     -- (batch C: the Trip row shows it too)
            note = "\n|cffaaaaaa" .. (leave and (LeavesIn(leave, guess) .. ": stay on for " .. to)
                or ("Stay on: it takes you to " .. to)) .. "|r"
        else
            atText = nx.ride == "zeppelin" and "On the platform" or nx.ride == "boat" and "At the dock" or nil
            note = "\n|cffaaaaaa" .. WaitText(nx) .. (nx.ride == "flight" and (": " .. nx.name .. ", "
                .. ns.ShortTime(nx.s, nx.exact)) or "") .. "|r"
            local arrive, leave, docked, guess, _ = nil, nil, nil, nil, nil
            if shipName and AB and AB.When then arrive, leave, docked, _, guess = AB.When(nx, 2 - AB.MARGIN, AB.HOLD) end
            if leave then
                note = note .. "\n|cffcccccc" .. (docked and ("%s here now\n%s"):format(shipName, LeavesIn(leave, guess))
                    or ("%s here in %s\nLeaves in %s"):format(shipName, Clk(arrive, guess), Clk(leave, guess))) .. "|r"
            elseif shipName then
                note = note .. "\n|cff888888Times not learned yet: ride once to learn them|r"
            end
        end
    elseif t.auto and shipName and AB and AB.When and not route.stops[route.idx].unreachable then
        -- on the way to the dock or tower: when the one you can catch leaves
        local times = Nav.Times()
        -- (batch C: when it gets there too, on its own line, as at the platform)
        local arrive, leave, docked, _, guess = AB.When(nx, times and times[route.idx] or 0)
        if leave then
            note = note .. "\n|cffcccccc" .. (docked and ("%s here now\n%s"):format(shipName, LeavesIn(leave, guess))
                or arrive and ("%s here in %s\nLeaves in %s"):format(shipName, Clk(arrive, guess), Clk(leave, guess))
                or ("%s leaves in %s"):format(shipName, Clk(leave, guess))) .. "|r"
        else note = note .. "\n|cff888888Times not learned yet: ride once to learn them|r" end
    end
    -- (batch 32: no "Which floor are you on?" line: an unknown floor settles on your first step)
    if lvInfo and not (ns.Floors and ns.Floors.Unknown and ns.Floors.Unknown()) then
        -- (batch J) nothing known about its level where floors are stacked: said so, in grey
        note = note .. (t.atSpot and "\n|cffffd100Here? Talk to them, or press Found|r\n|cffaaaaaaNot here? Use Pick Level|r"
            or lvInfo.how == "guess" and "\n|cffaaaaaaLevel not known. Not here? Use Pick Level|r"
            or lvInfo.how == "pick" and ""                    -- (picked by hand: nothing to say)
            or "\n|cffffd100Level unsure|r |cffaaaaaa(Try Level in the Trip window)|r")
    end
    local cs = route.stops[route.idx]
    if cs and cs.unreachable then
        note = "\n|cffff6060Route unavailable|r\n|cffaaaaaa" .. Nav.NeedsText(cs) .. "|r"
    end
    local facing = GetPlayerFacing and Plain(GetPlayerFacing())
    arrow.tex:SetRotation(-(math.atan2(east, north) + (facing or 0)))
    Compass(math.atan2(east, north) + (facing or 0))
    route.arrowInfo = { east = east, north = north, facing = facing, dist = dist, nextPt = route.nextPt,
        hasPath = route.paths[route.idx] and true or false, x = pn, y = pw, t = GetTime() }
    route.dist = dist
    local times = Nav.Times()
    local eta = times and times[route.idx] and ns.ShortTime(times[route.idx], route.stops[route.idx] and route.stops[route.idx].exact) or ""
    arrow.dist:SetText(atText or (ns.FmtDist(dist)
        .. (eta ~= "" and ("  |cffcccccc" .. eta .. "|r") or "")))
    arrow.name:SetText(label .. note)
    route.dist = dist
    local ok, err = true, nil
    if cs and cs.unreachable then
        HideMini()
    elseif ns.RideMark and ns.RideMark.Docked(nx) then
        local c, n, w = StopWorld(nx)
        RideMini(nx, pc, pn, pw, c, n, w)
    else
        ok, err = pcall(UpdateMini, pn, pw, { n = tn, w = tw }, pc)
    end
    if not ok then Warn("miniWarned", "minimap line", err) end
end

local function Build()
    arrow = CreateFrame("Frame", "OpenMapNavKitArrow", UIParent)
    arrow:SetSize(210, 100)
    -- (under the world map: an open map covers it, like the rest of the game's screen)
    arrow:SetFrameStrata("MEDIUM")
    arrow:SetMovable(true)
    arrow:EnableMouse(true)
    arrow:SetClampedToScreen(true)
    arrow:RegisterForDrag("LeftButton")
    local p = ns.db and ns.db.arrowPos
    if p then
        arrow:SetPoint(p[1], UIParent, p[2], p[3], p[4])
    else
        arrow:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end

    arrow.tex = arrow:CreateTexture(nil, "ARTWORK")
    arrow.tex:SetSize(48, 48)
    arrow.tex:SetPoint("TOP", 0, -2)
    arrow.tex:SetTexture("Interface\\Minimap\\ROTATING-MINIMAPARROW")
    arrow.mode = "arrow"

    -- the compass strip (style "compass")
    local st = CreateFrame("Frame", nil, arrow)
    st:SetSize(200, 16)
    st:SetPoint("TOP", arrow, "TOP", 0, -16)
    local bg = st:CreateTexture(nil, "BACKGROUND")
    bg:SetAllPoints()
    bg:SetColorTexture(0, 0, 0, 0.45)
    st.bg = bg
    local edge = st:CreateTexture(nil, "BORDER")
    st.edge = edge
    edge:SetPoint("BOTTOMLEFT"); edge:SetPoint("BOTTOMRIGHT"); edge:SetHeight(1)
    edge:SetColorTexture(1, 1, 1, 0.25)
    st.letters = {}
    for i, t in ipairs({ "N", "NE", "E", "SE", "S", "SW", "W", "NW" }) do
        local l = st:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        l:SetText(t)
        st.letters[i] = l
    end
    local tick = st:CreateTexture(nil, "OVERLAY")
    tick:SetSize(2, 22)
    tick:SetPoint("CENTER")
    tick:SetColorTexture(1, 1, 1, 0.9)
    st.mark = st:CreateTexture(nil, "OVERLAY", nil, 2)
    st.mark:SetSize(8, 14)
    st.mark:SetColorTexture(1, 1, 1, 1)
    st.mark:SetVertexColor(1, 0.82, 0.1)
    st.back = st:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    st.back:SetPoint("BOTTOM", st, "TOP", 0, 12)
    st.back:SetTextColor(1, 0.45, 0.4)
    st:Hide()
    arrow.strip = st

    -- the Trip list's open/close button (Options > Windows: Trip window while you play)
    local tb = CreateFrame("Button", nil, arrow)
    tb:SetSize(14, 14)
    tb.navKind = "plus"
    tb:SetPoint("TOPRIGHT", arrow, "TOPRIGHT", -2, -2)
    tb:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up")
    tb:SetHighlightTexture("Interface\\Buttons\\UI-PlusButton-Hilight", "ADD")
    tb:SetScript("OnClick", function() if ns.ToggleArrowTrip then ns.ToggleArrowTrip() end end)
    tb:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Trip Window")
        GameTooltip:AddLine("Click: show or hide your stops beside the compass.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    tb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    tb:Hide()
    arrow.tripBtn = tb

    arrow.dist = arrow:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    arrow.dist:SetPoint("TOP", arrow.tex, "BOTTOM", 0, -2)
    arrow.dist:SetShadowOffset(1, -1)

    arrow.name = arrow:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    arrow.name:SetPoint("TOP", arrow.dist, "BOTTOM", 0, -2)
    arrow.name:SetWidth(206)
    arrow.name:SetShadowOffset(1, -1)

    arrow:SetScript("OnDragStart", function(self) self.dragged = true; self:StartMoving() end)
    arrow:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:SetText("OnMyWay GPS Compass")
        GameTooltip:AddLine("Drag: move the compass.", 1, 1, 1)
        GameTooltip:AddLine("Double-click: open the search window.", 1, 1, 1)
        if ns.db and ns.db.screenTrip == "dock" then GameTooltip:AddLine("The +/- button shows or hides the Trip window.", 1, 1, 1) end
        GameTooltip:AddLine("Right-click: stop the route.", 1, 1, 1)
        GameTooltip:Show()
    end)
    arrow:SetScript("OnLeave", function() GameTooltip:Hide() end)
    arrow:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local pt, _, rp, x, y = self:GetPoint()
        if ns.db then ns.db.arrowPos = { pt, rp, x, y } end
    end)
    arrow:SetScript("OnMouseUp", function(self, button)
        if button == "RightButton" then
            -- a second right-click while "Route stopped" shows brings the route back
            local kept = self.stopped
            if kept and not route and GetTime() - kept.t < 6 then
                self.stopped, self.stoppedAt = nil, nil
                if kept.plan then for k, s in ipairs(kept.plan) do ns.stops[k] = s end end
                ns.stopsManual = kept.manual
                Nav.GiveRoute(kept.r)
                self.tex:Show()
                ns.Print("Route back on.")
                if ns.RefreshRoutePanel then pcall(ns.RefreshRoutePanel) end
                self.dragged = nil
                return
            end
            if not route then self.dragged = nil return end
            local plan = {}
            for k, s in ipairs(ns.stops or {}) do plan[k] = s end
            local manual = ns.stopsManual
            local r = Nav.TakeRoute()
            ns.ClearRoute()
            self.stopped = { r = r, plan = plan, manual = manual, t = GetTime() }
            -- (say so on the arrow for a few seconds before it goes)
            self.tex:Hide(); self.strip:Hide(); self.tripBtn:Hide()
            self.dist:SetText("Route stopped")
            self.name:SetText("|cffaaaaaaRight-click again to undo. Start a new one: double-click the map or minimap, or use Search|r")
            self:Show()
            local stamp = GetTime()
            self.stoppedAt = stamp
            C_Timer.After(6, function()
                if self.stoppedAt == stamp and not route then self.stopped = nil; Nav.KeepArrow() end
            end)
        elseif button == "LeftButton" and not self.dragged then
            -- (a double-click opens the search window)
            local now = GetTime()
            if self.lastClick and now - self.lastClick < 0.4 then
                self.lastClick = nil
                if ns.OpenSearch then ns.OpenSearch() end
            else
                self.lastClick = now
            end
        end
        self.dragged = nil
    end)
    arrow:HookScript("OnShow", function() if ns.RefreshRoutePanel then pcall(ns.RefreshRoutePanel) end end)
    arrow:HookScript("OnHide", function() if ns.RefreshRoutePanel then pcall(ns.RefreshRoutePanel) end end)
    arrow:SetScript("OnUpdate", function(_, e)
        elapsed = elapsed + e
        if elapsed >= 0.05 then
            elapsed = 0
            local ok, err = pcall(Update)
            if not ok then Warn("updWarned", "arrow update", err) end
            pcall(Nav.RecalcSign)
        end
    end)
    arrow:Hide()
    -- Working out a path runs a slice every frame (not only on the arrow's 20-a-second update), so a
    -- long route through a city is ready in about a second instead of several.
    local jobFrame = CreateFrame("Frame")
    jobFrame:SetScript("OnUpdate", function()
        if pathJob then
            local ok, err = pcall(StepJob)
            if not ok then Warn("pathWarned", "pathfinding", err) end
        end
        pcall(Nav.RecalcMapSigns)
    end)
    if ns.HookWindowAlpha then ns.HookWindowAlpha() end
end

-- stops: list of {name,mapID,x,y}. Returns ok, note (a line about the Hearthstone, if it's used).
function Nav.Start(stops, manual)
    if type(stops) ~= "table" or #stops == 0 then return false end
    local list = {}
    for _, t in ipairs(stops) do
        if t.mapID and t.x and t.y then
            list[#list + 1] = { name = t.name or "Destination", point = t.point, mapID = t.mapID, x = t.x, y = t.y, area = t.area, below = t.below, npc = t.npc, npcName = t.npcName, quest = t.quest, placeLabel = t.placeLabel }
        end
    end
    if #list == 0 then return false end
    local note
    local ok, err = pcall(function()
        if not arrow then Build() end
        arrow.stopped, arrow.stoppedAt = nil, nil     -- (a "Route stopped" notice still on it is over)
        route = { stops = list, idx = 1, paths = {}, straight = {}, hearthUsed = false, manual = manual and true or false }
        ns.ApplyTerrainPrefs()
        pathJob = nil
        preview = nil
        if not Nav.calibrated then Calibrate() end
        note = Nav.PlanTravel()
        arrow:Show()
        Update()
    end)
    if not ok then
        ns.Print("|cffff5555problem|r - route: " .. tostring(err))
        return false
    end
    ns.RefreshOverlay()
    return true, note
end

-- Add a stop to the end of the route that's running.
function Nav.Append(t)
    if not (route and t and t.mapID and t.x and t.y) then return false end
    local name = t.name
    if not name or t.point or name == "that spot" then
        name = ns.PointName(t.mapID, t.x, t.y, t.placeLabel)
    end
    route.stops[#route.stops + 1] = { name = name, point = t.point, mapID = t.mapID, x = t.x, y = t.y, area = t.area, below = t.below, npc = t.npc, npcName = t.npcName, quest = t.quest, placeLabel = t.placeLabel }
    if route.manual then
        local note = Nav.PlanTravel()
        if note then ns.Print(note) end
    else
        Nav.OrderRemaining()
    end
    ns.RefreshOverlay()
    return true
end

local function ResetPaths()
    route.paths = {}
    route.straight = {}
    route.nextPt = nil
    pathJob = nil
end

-- Work out every walking path again (a setting that changes them was switched).
function Nav.ResetAllPaths()
    if not route then return end
    ResetPaths()
    route.readySaid = nil
    ns.RefreshOverlay()
end

-- Has every walking leg still ahead got its path (or is known to have none)?
function Nav.AllLegsDone()
    if not route then return false end
    if not (ns.Terrain and ns.terrain) then return true end
    for j = route.idx, #route.stops do
        local s = route.stops[j]
        if not Ride(s) and not s.unreachable and route.paths[j] == nil then return false end
    end
    return true
end

-- (batch T) What's known of the way: text, and true when every walk ahead has one from end to end. A walk
-- with no way found, only a straight line or a stretch with no known way (dotted) is never "Route ready".
function Nav.WayText()
    if not (ns.Terrain and ns.terrain) then return "Route ready", true end
    for j = route.idx, #route.stops do
        local s = route.stops[j]
        if not Ride(s) and not s.unreachable then
            local p = route.paths[j]
            local which = j == route.idx and "this stop" or "stop " .. DisplayNumber(j)
            if p == false or route.straight[j] then
                return ("No Known Route to %s: the dotted line is only a guess"):format(which), false
            elseif select(2, Nav.HasGap(p)) then
                return ("The way to %s has a short steep climb: dotted on the map"):format(which), false
            elseif Nav.HasGap(p) then
                return ("No Known Route for part of the way to %s: dotted on the map"):format(which), false
            end
        end
    end
    return "Route ready", true
end

-- What the Trip window says about the route: text, and r, g, b.
function Nav.Status()
    if not route then return nil end
    local cs = Current()
    if not cs then return nil end
    local held = ns.CorpseRunHeld and ns.CorpseRunHeld()
    if held then
        return ("Your trip (%d %s) is on hold until you're alive again"):format(held, held == 1 and "stop" or "stops"), 0.75, 0.85, 1
    end
    if cs.unreachable then
        return "Route unavailable: " .. Nav.NeedsText(cs), 1, 0.4, 0.4
    end
    if Nav.Recalculating() then
        local r, g, b = 1, 0.82, 0
        if ns.AccentRGB then r, g, b = ns.AccentRGB() end
        return "Recalculating...", r, g, b
    end
    if not Nav.AllLegsDone() then
        return "Calculating route...", 0.7, 0.7, 0.7
    end
    local way, good = Nav.WayText()
    if not good then return way, 1, 0.82, 0.1 end
    for j = route.idx + 1, #route.stops do
        if route.stops[j].unreachable then
            return ("Route ready. Stop %d is unavailable: %s"):format((DisplayNumber(j)), Nav.NeedsText(route.stops[j])), 1, 0.82, 0.1
        end
    end
    return "Route ready", 0.4, 1, 0.4
end

-- Swap stop j with the one next to it (d = -1 up, +1 down). Hearthstone rides and finished stops stay put.
function Nav.MoveStop(j, d)
    if not route then return false end
    local a = route.stops[j]
    if not a or Ride(a) or a.auto or j < route.idx then return false end
    local k = j + d
    while route.stops[k] and route.stops[k].auto do k = k + d end      -- (past the travel stops)
    local b = route.stops[k]
    if not b or k < route.idx then return false end
    route.stops[j], route.stops[k] = b, a
    route.manual = true
    ResetPaths()
    local note = Nav.PlanTravel()
    if note then ns.Print(note) end
    ns.RefreshOverlay()
    return true
end

-- Dragged in the Trip window: stop j goes to place k (one step at a time past the other stops,
-- the travel legs staying where they are), then the route is planned again once.
function Nav.MoveStopTo(j, k)
    if not route or not k or j == k then return false end
    local d = k > j and 1 or -1
    local cur, moved = j, false
    while cur ~= k do
        local a = route.stops[cur]
        if not a or Ride(a) or a.auto or cur < route.idx then break end
        local n = cur + d
        while route.stops[n] and route.stops[n].auto and n ~= k do n = n + d end
        local b = route.stops[n]
        if not b or n < route.idx or b.auto then break end
        route.stops[cur], route.stops[n] = b, a
        cur, moved = n, true
    end
    if not moved then return false end
    route.manual = true
    ResetPaths()
    local note = Nav.PlanTravel()
    if note then ns.Print(note) end
    ns.RefreshOverlay()
    return true
end

-- (batch 30) Auto order by time, not distance: the travel planner's time for each leg (flights,
-- boats, the tram and teleports that are on in the Travel menu, else walking). Every order is tried
-- for up to ORDER_ALL stops; for more, the quickest next stop each time.
local ORDER_ALL = 7
local function LegTime(a, b)
    local ac, an, aw = WorldPos(a.mapID, a.x, a.y)
    local bc, bn, bw = WorldPos(b.mapID, b.x, b.y)
    if not (ac and bc) then return 1e9 end
    local T = ns.Travel
    if T and T.Plan then
        local ok, _, total, walk = pcall(T.Plan, { c = ac, x = an, y = aw }, { c = bc, x = bn, y = bw }, {})
        local t = ok and (total or walk) or nil
        if t and t < 1e8 then return t end
    end
    if ac ~= bc then return 1e9 end
    return math.sqrt((an - bn) ^ 2 + (aw - bw) ^ 2) * 1.3 / 7
end
-- `start` = { mapID, x, y } or nil; `list` = stops. Returns the stops in the quickest order.
function Nav.BestOrder(start, list)
    local ORDER_LONG, ORDER_NEAR = 40, 12       -- (in here: this file is at its limit of locals)
    local n = #list
    if n < 2 then return list end
    local M = {}
    for i = 0, n do M[i] = {} end
    local function Leg(i, j)          -- (each leg is worked out once, when it's needed)
        local t = M[i][j]
        if not t then
            local a = i == 0 and start or list[i]
            t = a and LegTime(a, list[j]) or 0
            M[i][j] = t
        end
        return t
    end
    local out = {}
    if n <= ORDER_ALL then
        local best, bestT = nil, math.huge
        local cur, used = {}, {}
        local function go(depth, at, t)
            if t >= bestT then return end
            if depth > n then
                best, bestT = { unpack(cur) }, t
                return
            end
            for j = 1, n do
                if not used[j] then
                    used[j], cur[depth] = true, j
                    go(depth + 1, j, t + Leg(at, j))
                    used[j] = nil
                end
            end
        end
        go(1, 0, 0)
        for k, j in ipairs(best) do out[k] = list[j] end
    else
        -- (a very long list: only the ORDER_NEAR stops nearest in a straight line are timed at each step)
        local P
        if n > ORDER_LONG then
            P = {}
            for i = 0, n do
                local a = i == 0 and start or list[i]
                if a then
                    local c, x, y = WorldPos(a.mapID, a.x, a.y)
                    P[i] = c and { c, x, y } or nil
                end
            end
        end
        local used, at = {}, 0
        for k = 1, n do
            local left = {}
            for j = 1, n do if not used[j] then left[#left + 1] = j end end
            local p = P and P[at]
            if p and #left > ORDER_NEAR then
                local d = {}
                for _, j in ipairs(left) do
                    local q = P[j]
                    d[j] = q and ((p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2 + (p[1] ~= q[1] and 1e12 or 0)) or 1e15
                end
                table.sort(left, function(u, v) if d[u] ~= d[v] then return d[u] < d[v] end return u < v end)
                for q = #left, ORDER_NEAR + 1, -1 do left[q] = nil end
            end
            local bj, bt
            for _, j in ipairs(left) do
                local t = Leg(at, j)
                if not bt or t < bt then bj, bt = j, t end
            end
            used[bj], at, out[k] = true, bj, list[bj]
        end
    end
    return out
end

-- Put the stops still to do in the quickest order (from you; flights and other travel count).
function Nav.OrderRemaining()
    if not route then return end
    local first = route.idx
    local cur
    local pm, px, py = Nav.PlayerPos()
    if pm then cur = { mapID = pm, x = px, y = py } end
    StripAuto(route.idx)
    local left, out = {}, {}
    for j = first, #route.stops do left[#left + 1] = route.stops[j] end
    if #left < 2 then route.manual = false; Nav.PlanTravel() return end
    out = Nav.BestOrder(cur, left)
    local changed = false
    for i, s in ipairs(out) do
        if route.stops[first + i - 1] ~= s then changed = true end
        route.stops[first + i - 1] = s
    end
    route.manual = false
    if changed then ResetPaths() end
    local note = Nav.PlanTravel()
    if note then ns.Print(note) end
    ns.RefreshOverlay()
end

-- Which of your own stops (not counting travel steps) stop j is, counted from the current one: 1, 2...
function Nav.StopOrdinal(j)
    if not route then return nil end
    local n = 0
    for k = route.idx, math.min(j, #route.stops) do
        if not route.stops[k].auto then n = n + 1 end
    end
    return n
end

-- Put a stop back as your ord-th stop still to do (Undo after removing it).
function Nav.InsertStop(ord, t)
    if not (route and t) then return false end
    local pos, n = #route.stops + 1, 0
    for k = route.idx, #route.stops do
        if not route.stops[k].auto then
            n = n + 1
            if n == ord then pos = k break end
        end
    end
    -- (before the travel steps that lead to the stop it goes in front of)
    while pos > route.idx and route.stops[pos - 1] and route.stops[pos - 1].auto do pos = pos - 1 end
    table.insert(route.stops, pos, t)
    route.paths, route.straight, route.nextPt = {}, {}, nil
    pathJob = nil
    Nav.PlanTravel()
    ns.RefreshOverlay()
    return true
end

-- A done stop that was marked done by mistake becomes the stop you are on again (the Trip window's
-- redo button on a done row). The stops after it, done or not, are pending again.
function Nav.Reactivate(j)
    if not route then return false end
    local s = route.stops[j]
    if not s or s.auto or j >= route.idx then return false end
    route.idx = j
    s.found, s.lvCache = nil, nil
    route.paths, route.straight, route.nextPt = {}, {}, nil
    pathJob = nil
    route.offAt, route.onAt, route.wait, route.tail = nil, nil, nil, nil
    ns.Print("Back to " .. ns.OneLine(s.name) .. ".")
    Nav.PlanTravel()
    ns.RefreshOverlay()
    return true
end

function Nav.RemoveStop(j)
    if not (route and route.stops[j]) or route.stops[j].auto then return end
    table.remove(route.stops, j)
    if j < route.idx then route.idx = route.idx - 1 end
    route.paths = {}
    route.nextPt = nil
    pathJob = nil
    local mine = false
    for k = route.idx, #route.stops do if not route.stops[k].auto then mine = true end end
    if not mine then
        Nav.Stop()
        return
    end
    Nav.PlanTravel()
    ns.RefreshOverlay()
end

-- With no trip the arrow goes away, unless Options > Arrow says to keep it (then it idles).
function Nav.KeepArrow()
    if route then return end
    local want = ns.db and ns.db.arrowAlways and true or false
    if want and not arrow then Build() end
    if not arrow then return end
    arrow.idle = want or nil
    if want then
        -- (a "Route stopped" notice running on it finishes first)
        if not arrow.stopped then arrow:Show() end
    else
        arrow:Hide()
    end
end

function Nav.Stop()
    route = nil
    if ns.Aboard then ns.Aboard.Clear() end
    pathJob = nil
    Nav.KeepArrow()
    HideMini()
    ns.RefreshOverlay()
end

-- Put the trip aside (corpse run) and bring it back later where it was.
function Nav.TakeRoute()
    local r = route
    route = nil
    pathJob = nil
    Nav.KeepArrow()
    HideMini()
    ns.RefreshOverlay()
    return r
end
function Nav.GiveRoute(r)
    if not r then return end
    if not arrow then Build() end
    route = r
    route.paths, route.straight, route.nextPt, route.readySaid = {}, {}, nil, nil
    pathJob = nil
    local note = Nav.PlanTravel()
    if note then ns.Print(note) end
    arrow:Show()
    ns.RefreshOverlay()
end

-- /omw arrow: what the arrow points at, to check it against the line on the map
function Nav.ArrowCommand()
    local i = route and route.arrowInfo
    if not i then ns.Print("No compass showing.") return end
    local bearing = (math.deg(math.atan2(i.east, i.north)) + 360) % 360
    local face = i.facing and (360 - math.deg(i.facing)) % 360
    local rel = face and (bearing - face + 360) % 360
    local function dir(a)
        local names = { "north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest" }
        return names[math.floor((a + 22.5) / 45) % 8 + 1]
    end
    ns.Print(("Arrow: aims %s (%.0f deg, %.0f yd off), you face %s (%s). Turn: %s."):format(
        dir(bearing), bearing, math.sqrt(i.east ^ 2 + i.north ^ 2),
        face and dir(face) or "?", face and ("%.0f deg"):format(face) or "unknown",
        rel and ("%.0f deg to the right"):format(rel) or "?"))
    ns.Print("(The arrow turns with your character, not the camera: swing the camera with the left mouse button and it stays put.)")
    ns.Print(("Following the walking line: %s (point %s). Position: %.1f, %.1f. Stop: %s, %.0f yd to go."):format(
        i.hasPath and "yes" or "no (straight at the stop)", tostring(i.nextPt), i.x, i.y,
        (Current() and Current().name) or "?", i.dist or 0))
end

function Nav.Active() return Current() end
function ns.ArrowFrame(build)
    if build and not arrow then Build() end
    return arrow
end
function Nav.Route() return route end
-- (for /omw travel why) where you stand and the next stop you walk to (past the travel stops), in world terms
function Nav.LegEnds()
    if not route then return nil end
    local pm, px, py = Nav.PlayerPos()
    if not pm then return nil end
    local c, n, w = WorldPos(pm, px, py)
    if not c then return nil end
    for j = route.idx, #route.stops do
        local s = route.stops[j]
        if not s.auto then
            local c2, n2, w2 = StopWorld(s)
            if c2 then return { c = c, x = n, y = w }, { c = c2, x = n2, y = w2 }, s.name end
            return nil
        end
    end
end

-- /omw probe line
function Nav.ProbeLine()
    local om = OpenMapAPI
    local pm, px, py = Nav.PlayerPos()
    ns.Print("Player map:", tostring(pm), " pos:", px and ("%.3f, %.3f"):format(px, py) or "?")
    ns.Print("Stitched:", tostring(om and om.IsStitched and om.IsStitched()),
        " CanvasFromWorldPos:", type(om and om.CanvasFromWorldPos), " WorldFromMap:", type(om and om.WorldFromMap))
    if pm then
        local cx, cy = ToCanvas(pm, px, py)
        ns.Print("Player on canvas:", cx and ("%.3f, %.3f"):format(cx, cy) or "none",
            " host map:", tostring(WorldMapFrame:GetMapID()), " art top level:", tostring(om and om.ArtTopLevel and om.ArtTopLevel()))
    end
    ns.Print("Canvas:", tostring(WorldMapFrame:GetCanvas() ~= nil), " host frame:", tostring(mapHost ~= nil),
        " lines:", #mapLines, " markers:", #mapDots, " atlas dots:", tostring(HAS_ATLAS))
    ns.Print("World axes:", tostring(orient), " calibrated:", tostring(Nav.calibrated), " OpenMap arg swap:", tostring(Nav.canvasSwap))
    ns.Print("Terrain code:", tostring(ns.Terrain ~= nil), " data:", tostring(ns.terrain and (ns.terrain[0] ~= nil) and (ns.terrain[1] ~= nil)))
    if route then
        local have = 0
        for _, p in pairs(route.paths) do if p then have = have + 1 end end
        ns.Print("Route stops:", #route.stops, " current:", route.idx, " legs with a path:", have, pathJob and " (searching)" or "")
    end
    ns.Print("Route active:", tostring(route ~= nil), " planned stops:", ns.stops and #ns.stops or 0)
end

-- (for Debug.lua) the stop you're heading to: the stop, its place in the world, the floor it's on (nil = the
-- ground) and how that is known
function Nav.StopLevel()
    local t = Current()
    if not t then return nil end
    local c, n, w = StopWorld(t)
    if not c then return t end
    local place, how = StopFloor(t, c, n, w)
    return t, c, n, w, place, how
end
