local ADDON, ns = ...

-- City ways in and out ("gates"). Some places can't be walked on the terrain grid: Undercity is
-- under the ground, and cities show as their own sub-maps where you can't walk everywhere the map
-- shows. A gate is a walked trail from inside such a place to the open ground outside, recorded in
-- game (/omw gate record <name>, walk out, /omw gate stop). When a route starts or ends on the
-- gate's inside map, the route follows the trail out (or in) and uses the terrain grid only outside.
-- Trails are saved per account in SavedVariables; good ones can be shipped in Data later.

local Gates = {}
ns.Gates = Gates

local STEP = 8                 -- yards walked between two recorded points
local rec                      -- recording: { name, inside, pts, ticker }

local function DB()
    if not ns.db then return nil end
    ns.db.gates = ns.db.gates or {}
    return ns.db.gates
end

-- every gate (shipped ones first, then the player's own, which win on the same name)
local function All()
    local out = {}
    for name, g in pairs(ns.shippedGates or {}) do out[name] = g end
    for name, g in pairs(DB() or {}) do out[name] = g end
    return out
end

local function PlayerWorld()
    local m, x, y = ns.Nav.PlayerPos()
    if not m then return nil end
    local c, n, w = ns.Nav.World(m, x, y)
    if not c then return nil end
    return m, c, n, w
end

local function MapName(m)
    local info = m and C_Map.GetMapInfo(m)
    return info and info.name or tostring(m)
end

-- The gate whose inside map is `mapID` (or one of its parents, up to two levels), on continent `c`.
function Gates.ForMap(mapID, c)
    if not mapID then return nil end
    local all = All()
    local m, depth = mapID, 0
    while m and depth < 3 do
        local best
        for name, g in pairs(all) do
            if g.inside == m and g.pts and #g.pts >= 2 and g.pts[1].c == c then
                best = best or { name = name, g = g }
            end
        end
        if best then return best.name, best.g end
        local info = C_Map.GetMapInfo(m)
        -- (only climb out of a city's own floors and sub-maps, never to the zone or continent)
        if not info or not info.parentMapID or info.mapType == Enum.UIMapType.Zone
            or info.mapType == Enum.UIMapType.Continent then break end
        m, depth = info.parentMapID, depth + 1
    end
end

local function Nearest(pts, n, w)
    local bi, bd = 1, math.huge
    for i, p in ipairs(pts) do
        local d = (p.x - n) ^ 2 + (p.y - w) ^ 2
        if d < bd then bi, bd = i, d end
    end
    return bi
end

-- Splits a leg around gates. Returns before, a, b, after: `a`/`b` are where the terrain search
-- should start and end (outside), `before`/`after` the trail points to put in front of and after
-- its result. `inside` = true when both ends are inside the same place (no terrain search then).
function Gates.Split(from, fromMap, to, toMap)
    local before, after = {}, {}
    local a, b = from, to
    local nameA, gA = Gates.ForMap(fromMap, from.c)
    local nameB, gB = Gates.ForMap(toMap, to.c)
    -- an end with floor data (Undercity's levels, a building) is walked on the floors themselves:
    -- they know the way to the door, a recorded trail only knows one corridor
    local FL = ns.Floors
    if FL and FL.HasCell then
        if gA and FL.HasCell(from.c, from.x, from.y) then gA = nil end
        if gB and FL.HasCell(to.c, to.x, to.y) then gB = nil end
    end
    if gA and gA == gB then
        return nil, nil, nil, nil, true
    end
    if gA then
        local pts = gA.pts
        for i = Nearest(pts, from.x, from.y), #pts do before[#before + 1] = { c = from.c, x = pts[i].x, y = pts[i].y } end
        a = before[#before]
    end
    if gB then
        local pts = gB.pts
        for i = #pts, Nearest(pts, to.x, to.y), -1 do after[#after + 1] = { c = to.c, x = pts[i].x, y = pts[i].y } end
        b = after[1]
    end
    return before, a, b, after, false
end

-- The whole leg: trail out, terrain between, trail in. `search(a, b)` runs the terrain search.
function Gates.Path(from, fromMap, to, toMap, search)
    local before, a, b, after, inside = Gates.Split(from, fromMap, to, toMap)
    if inside then return { from, to } end
    if #before == 0 and #after == 0 then return search(from, to) end
    -- (batch 35) no way found between the trails: a straight guess, marked as one (drawn dotted)
    local Gap = ns.Floors and ns.Floors.Gap or function(p) return p end
    local mid = search(a, b) or { Gap(a), b }
    local out = { from }
    for _, p in ipairs(before) do out[#out + 1] = p end
    if mid[1] and mid[1].gapAfter then out[#out] = Gap(out[#out]) end
    for i = 2, #mid - 1 do out[#out + 1] = mid[i] end     -- (its ends are already in: `from`/trail, trail/`to`)
    for _, p in ipairs(after) do out[#out + 1] = p end
    out[#out + 1] = to
    return out
end

----------------------------------------------------------------------
-- Recording
----------------------------------------------------------------------
local function Tick()
    if not rec then return end
    local m, c, n, w = PlayerWorld()
    if not m then return end
    local last = rec.pts[#rec.pts]
    if last and last.c ~= c then
        ns.Print("Gate recording stopped: you left the continent.")
        Gates.Stop(true)
        return
    end
    if not last or (last.x - n) ^ 2 + (last.y - w) ^ 2 >= STEP * STEP then
        rec.pts[#rec.pts + 1] = { c = c, x = n, y = w }
    end
end

function Gates.Record(name)
    if rec then Gates.Stop() end
    local m, c, n, w = PlayerWorld()
    if not m then
        ns.Print("Can't read your position here.")
        return
    end
    name = (name and name ~= "") and name or MapName(m)
    rec = { name = name, inside = m, pts = { { c = c, x = n, y = w } } }
    rec.ticker = C_Timer.NewTicker(0.25, Tick)
    ns.Print(("Recording the way out of %s (inside map: %s). Walk out to open ground, then type /omw gate stop.")
        :format(name, MapName(m)))
end

-- (`left`: called by Tick itself, which has no last point to add)
function Gates.Stop(left)
    if not rec then
        ns.Print("Not recording.")
        return
    end
    rec.ticker:Cancel()
    if not left then Tick() end
    if not rec then return end
    local r = rec
    rec = nil
    if #r.pts < 3 then
        ns.Print("Too short to keep (walk at least a few steps).")
        return
    end
    local db = DB()
    if db then db[r.name] = { inside = r.inside, pts = r.pts, made = date("%Y-%m-%d") } end
    ns.Print(("Saved the way out of %s: %d points. Routes from or to %s now use it.")
        :format(r.name, #r.pts, MapName(r.inside)))
end

function Gates.Command(rest)
    local sub, arg = strtrim(rest or ""):match("^(%S*)%s*(.-)$")
    sub = strlower(sub or "")
    if sub == "record" then
        Gates.Record(arg)
    elseif sub == "stop" then
        Gates.Stop()
    elseif sub == "clear" and arg ~= "" then
        local db = DB()
        if db and db[arg] then
            db[arg] = nil
            ns.Print("Removed the way out of " .. arg .. ".")
        else
            ns.Print("No recorded way called " .. arg .. ".")
        end
    elseif sub == "here" then
        local m = ns.Nav.PlayerPos()
        local name = Gates.ForMap(m, (select(2, PlayerWorld())))
        ns.Print("Map here: " .. MapName(m) .. " (" .. tostring(m) .. "). Way out: " .. (name or "none"))
    else
        local n = 0
        for name, g in pairs(All()) do
            n = n + 1
            ns.Print(("%s: inside %s, %d points%s"):format(name, MapName(g.inside), g.pts and #g.pts or 0,
                (ns.shippedGates and ns.shippedGates[name] and not (DB() or {})[name]) and " (built in)" or ""))
        end
        if n == 0 then ns.Print("No ways in or out recorded yet.") end
        ns.Print("/omw gate record <name> (stand inside, then walk out), /omw gate stop, /omw gate clear <name>, /omw gate here")
    end
end
