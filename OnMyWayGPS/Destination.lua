local ADDON, ns = ...

-- Works out WHERE a quest or a clicked spot is, as { name, mapID, x, y, source }.
-- Quests try the game's own data first (the same data the map's quest pins use), then a quest
-- database add-on (Data.lua) when one is installed. Nothing here needs it.
local Dest = {}
ns.Dest = Dest

local function MapChain()
    local maps, seen = {}, {}
    local function add(id)
        if id and id ~= 0 and not seen[id] then
            seen[id] = true
            maps[#maps + 1] = id
        end
    end
    if WorldMapFrame and WorldMapFrame.GetMapID then add(WorldMapFrame:GetMapID()) end
    local id = C_Map.GetBestMapForUnit("player")
    add(id)
    for _ = 1, 4 do
        local info = id and C_Map.GetMapInfo(id)
        id = info and info.parentMapID
        add(id)
    end
    return maps
end

local function FromQuestie(questID, inLog)
    local info = ns.Data.QuestInfo(questID)
    if not info then return nil end
    local groups = inLog and info.finishers or info.starters
    local playerMap = C_Map.GetBestMapForUnit("player")
    local best, bestScore
    for _, g in ipairs(groups or {}) do
        for _, p in ipairs(g.points) do
            local score = (p.mapID == playerMap) and 0 or 1
            if not best or score < bestScore then
                best = { mapID = p.mapID, x = p.x, y = p.y, npc = g.npc, npcName = g.name,
                         source = "quest database (" .. (inLog and "turn-in: " or "quest giver: ") .. (g.name or "?") .. ")" }
                bestScore = score
            end
        end
    end
    return best
end

-- The quest log's zone header above a quest ("Silverpine Forest"), or nil.
local function LogZone(questID)
    local zone
    if C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and info.isHeader then zone = info.title
            elseif info and info.questID == questID then return zone end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        for i = 1, GetNumQuestLogEntries() do
            local title, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
            if isHeader then zone = title
            elseif id == questID then return zone end
        end
    end
end

local function MapName(m)
    local info = m and C_Map.GetMapInfo(m)
    return info and info.name
end

-- The middle of a cluster of target spots, or nil for fewer than 2.
-- Which map: a drop item or a creature can live in several zones (bears and spiders all over the
-- continent), so the map is picked by what the quest says first, not by where most spots are:
--   1. the quest's own zone: the quest log's zone header, or the quest database's zone for it
--   2. the map you're on
--   3. the map whose spots are nearest you
--   4. the map with the most spots
-- On that map: the busiest spot cluster, unless one at least half as busy is nearer you.
function Dest.AreaCentre(points, questID)
    if #points < 2 then return nil end
    local playerMap = C_Map.GetBestMapForUnit("player")
    local per = {}
    for _, p in ipairs(points) do per[p.mapID] = (per[p.mapID] or 0) + 1 end
    local bestMap
    local zone = questID and LogZone(questID)
    local dbMap = questID and ns.Data and ns.Data.QuestZoneMap and select(2, pcall(ns.Data.QuestZoneMap, questID))
    if type(dbMap) == "number" and per[dbMap] then bestMap = dbMap end
    if not bestMap and zone then
        for m in pairs(per) do if MapName(m) == zone then bestMap = m break end end
    end
    if not bestMap and playerMap and per[playerMap] then bestMap = playerMap end
    if not bestMap then
        local bd
        for _, p in ipairs(points) do
            local d = Dest.DistanceFromPlayer(p)
            if d and (not bd or d < bd) then bd, bestMap = d, p.mapID end
        end
    end
    if not bestMap then
        local bestN = 0
        for m, n in pairs(per) do if n > bestN then bestMap, bestN = m, n end end
    end
    local bestN = per[bestMap]
    local pts, step = {}, math.max(1, math.floor(bestN / 300))
    local k = 0
    for _, p in ipairs(points) do
        if p.mapID == bestMap then
            k = k + 1
            if k % step == 0 then pts[#pts + 1] = p end
        end
    end
    local R2 = 0.07 * 0.07
    local count, top = {}, 0
    for i, p in ipairs(pts) do
        local n = 0
        for _, q in ipairs(pts) do
            if (p.x - q.x) ^ 2 + (p.y - q.y) ^ 2 <= R2 then n = n + 1 end
        end
        count[i] = n
        if n > top then top = n end
    end
    local pp = bestMap == playerMap and C_Map.GetPlayerMapPosition and C_Map.GetPlayerMapPosition(bestMap, "player")
    local px, py = pp and pp.x, pp and pp.y
    if issecretvalue and (issecretvalue(px) or issecretvalue(py)) then px, py = nil, nil end
    local bi, bs
    for i, p in ipairs(pts) do
        local score
        if not px then
            score = count[i]                                   -- (not on this map: the busiest)
        elseif count[i] * 2 >= top then
            score = -((p.x - px) ^ 2 + (p.y - py) ^ 2)        -- (busy enough: the nearest wins)
        else
            score = -math.huge
        end
        if not bs or score > bs then bi, bs = i, score end
    end
    local c, sx, sy = 0, 0, 0
    for _, q in ipairs(pts) do
        if (pts[bi].x - q.x) ^ 2 + (pts[bi].y - q.y) ^ 2 <= R2 then c, sx, sy = c + 1, sx + q.x, sy + q.y end
    end
    return { mapID = bestMap, x = sx / c, y = sy / c, n = c, total = #points }
end

-- A spot given on a zone's map that lies in a city level under that zone (the game's quest marker
-- for someone in Undercity, given on Tirisfal Glades' map): put it on the city's own map, so the
-- route goes down to that level instead of to the ground above it. Areas and map spots are left alone.
-- A spot clicked on the map (`click`) goes down too, but only where the floor data has nothing
-- walked on foot there but the ground (the hills over Undercity's quarters), not on the Ruins.
local function Deeper(t, click)
    if not (t and t.mapID and t.x and t.y) or t.area or (t.point and not click) then return t end
    if click then
        -- (the zone's map doesn't know the city is under it on this client: the floor data does)
        -- (`a and f()` keeps only f's first value: written that way, this never knew the spot, and a click over
        -- a place under the ground never went down to it)
        if not (ns.Nav and ns.Nav.World) then return t end
        local c, n, w = ns.Nav.World(t.mapID, t.x, t.y)
        local below = c and ns.Floors and ns.Floors.OnlyBelow and ns.Floors.OnlyBelow(c, n, w)
        if not below then return t end
        t.below = true
        local m = type(below) == "number" and below
        if m and ns.MapFromWorld then
            -- named after the city's own map when its spot is on it
            local ok, info = pcall(C_Map.GetMapInfo, m)
            if ok and info and info.name and ns.Coords then
                t.name = ("Map point, %s\n%s"):format(info.name, ns.Coords(t.x, t.y))
            end
        end
        return t
    end
    if not (C_Map.GetMapInfoAtPosition and C_Map.GetWorldPosFromMapPos and C_Map.GetMapPosFromWorldPos
        and CreateVector2D and ns.Floors and ns.Floors.IsSubMap) then return t end
    local ok, at = pcall(C_Map.GetMapInfoAtPosition, t.mapID, t.x, t.y)
    local child = ok and at and at.mapID
    if not child or child == t.mapID then return t end
    local info, n, inside = C_Map.GetMapInfo(child), 0, false
    while info and n < 4 do                                   -- (a map inside this one)
        if info.parentMapID == t.mapID then inside = true break end
        info, n = info.parentMapID and C_Map.GetMapInfo(info.parentMapID), n + 1
    end
    if not inside then return t end
    local ok1, ci, wp = pcall(C_Map.GetWorldPosFromMapPos, t.mapID, CreateVector2D(t.x, t.y))
    if not (ok1 and ci and wp) then return t end
    local ok2, _, cp = pcall(C_Map.GetMapPosFromWorldPos, ci, wp, child)
    if not (ok2 and cp and cp.x and cp.x > 0 and cp.x < 1 and cp.y > 0 and cp.y < 1) then return t end
    if not ns.Floors.IsSubMap(child, cp.x, cp.y) then return t end
    t.mapID, t.x, t.y = child, cp.x, cp.y
    return t
end
Dest.Deeper = Deeper

local ForQuest
-- (batch I) the stop keeps its quest (s.quest): arriving at a quest's person counts within 8 yd
function Dest.ForQuest(questID)
    local t = ForQuest(questID)
    if t then
        t.quest = questID
        -- (batch X) the game's own marker says where, not who: when the quest's giver or turn-in stands there, the
        -- stop is that person (their level is known), as an icon double-clicked on the map already was
        if not t.area and not t.npc and Dest.PersonAt then t = Dest.PersonAt(t) end
    end
    return t
end
function ForQuest(questID)
    local title = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID))
        or ("quest " .. tostring(questID))
    local inLog = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID) ~= nil

    -- 0. an unfinished quest with targets to find: the middle of the area they are in
    if inLog and not (ns.db and ns.db.areaCentre == false)
        and not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(questID)) then
        local ok, pts = pcall(ns.Data.QuestObjectivePoints, questID)
        if ok and type(pts) == "table" then
            local c = Dest.AreaCentre(pts, questID)
            if c then
                return { name = title, mapID = c.mapID, x = c.x, y = c.y, area = true,
                         source = ("center of the quest area (%d of %d spots)"):format(c.n, c.total) }
            end
        end
    end

    -- 1. the game's own next waypoint for the quest
    if C_QuestLog.GetNextWaypoint then
        local ok, m, x, y = pcall(C_QuestLog.GetNextWaypoint, questID)
        if ok and m and x and y then
            return Deeper({ name = title, mapID = m, x = x, y = y, source = "game waypoint" })
        end
    end

    -- 2. per-map waypoint, and the quest markers the map itself draws
    for _, mapID in ipairs(MapChain()) do
        if C_QuestLog.GetNextWaypointForMap then
            local ok, x, y = pcall(C_QuestLog.GetNextWaypointForMap, questID, mapID)
            if ok and x and y then
                return Deeper({ name = title, mapID = mapID, x = x, y = y, source = "game waypoint (map)" })
            end
        end
        if C_QuestLog.GetQuestsOnMap then
            local ok, list = pcall(C_QuestLog.GetQuestsOnMap, mapID)
            if ok and type(list) == "table" then
                for _, q in ipairs(list) do
                    if q.questID == questID and q.x and q.y then
                        return Deeper({ name = title, mapID = mapID, x = q.x, y = q.y, source = "map marker" })
                    end
                end
            end
        end
    end

    -- 3. the quest database, when there is one
    local ok3, t = pcall(FromQuestie, questID, inLog)
    if not ok3 then t = nil end
    if t then t.name = title end
    return Deeper(t)
end

-- Straight-line distance in yards from the player to a target, or nil.
local function WorldPos(mapID, x, y)
    local ok, continent, pos = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(x, y))
    if ok and continent and pos then return continent, pos.x, pos.y end
end

function Dest.DistanceFromPlayer(target)
    local pm = C_Map.GetBestMapForUnit("player")
    local pp = pm and C_Map.GetPlayerMapPosition(pm, "player")
    if not pp or (issecretvalue and (issecretvalue(pp.x) or issecretvalue(pp.y))) then return nil end
    local c1, x1, y1 = WorldPos(pm, pp.x, pp.y)
    local c2, x2, y2 = WorldPos(target.mapID, target.x, target.y)
    if c1 and c1 == c2 then
        return math.sqrt((x1 - x2) ^ 2 + (y1 - y2) ^ 2)
    end
end

-- The map position under the cursor, as { name, mapID, x, y } or nil.
-- On OpenMap's stitched map the cursor is in world units (u, v), so it is mapped
-- back to the zone under it; otherwise Blizzard's own canvas position is used.
-- A spot worked out on map m, moved to the map that covers it when it's past m's edge (OpenMap calls the outer
-- part of a city by the zone round it, and Durotar's map ends partway through Orgrimmar): the city's or
-- zone's map there, else the continent's. From m's corners: the game's own call may not go past an edge.
local CITY_MAPS = { 1453, 1454, 1455, 1456, 1457, 1458 }
local function OnItsMap(m, x, y)
    if x >= 0 and x <= 1 and y >= 0 and y <= 1 then return m, x, y end
    local Nav = ns.Nav
    if not (Nav and Nav.World and Nav.MapPos and ns.MapFromWorld) then return nil end
    local c, n0, w0 = Nav.World(m, 0, 0)
    local c1, n1, w1 = Nav.World(m, 1, 0)
    local c2, n2, w2 = Nav.World(m, 0, 1)
    if not (c and c == c1 and c == c2) then return nil end
    local n, w = n0 + (n1 - n0) * x + (n2 - n0) * y, w0 + (w1 - w0) * x + (w2 - w0) * y
    for _, city in ipairs(CITY_MAPS) do
        local cx, cy = Nav.MapPos(city, c, n, w)
        if cx and cx >= 0 and cx <= 1 and cy >= 0 and cy <= 1 then return city, cx, cy end
    end
    return ns.MapFromWorld(c, n, w)
end
Dest.OnItsMap = OnItsMap

function Dest.AtCursor()
    local om = OpenMapAPI
    if om and om.IsStitched and om.IsStitched() and om.CursorPosition and om.MapAt and om.WorldFromMap then
        local u, v = om.CursorPosition()
        if not (u and v) then return nil end
        local mapID = om.MapAt(u, v)
        if not mapID then return nil end
        local u0, v0 = om.WorldFromMap(mapID, 0, 0)
        local u1, v1 = om.WorldFromMap(mapID, 1, 1)
        if u0 and v0 and u1 and v1 and u1 ~= u0 and v1 ~= v0 then
            local x, y
            mapID, x, y = OnItsMap(mapID, (u - u0) / (u1 - u0), (v - v0) / (v1 - v0))
            if mapID and x and y then
                return Deeper({ name = ns.PointName(mapID, x, y), point = true, mapID = mapID, x = x, y = y }, true)
            end
        end
        return nil
    end
    local sc = WorldMapFrame and WorldMapFrame.ScrollContainer
    if sc and sc.GetNormalizedCursorPosition then
        local x, y = sc:GetNormalizedCursorPosition()
        local mapID = WorldMapFrame:GetMapID()
        if x and y and mapID and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            return Deeper({ name = ns.PointName(mapID, x, y), point = true, mapID = mapID, x = x, y = y }, true)
        end
    end
end

-- Nearest of several spawn points to the player.
function Dest.Nearest(points)
    local best, bestScore
    local playerMap = C_Map.GetBestMapForUnit("player")
    for _, p in ipairs(points) do
        local t = { mapID = p.mapID, x = p.x, y = p.y, met = p.met }
        local d = Dest.DistanceFromPlayer(t)
        local score = d or ((p.mapID == playerMap) and 1e8 or 1e9)
        if not best or score < bestScore then best, bestScore = t, score end
    end
    return best
end

-- Where to send the player for any search result (quest, NPC or place).
function Dest.ForEntry(e)
    if e.kind == "quest" then return Dest.ForQuest(e.id) end
    if e.kind == "zone" then
        return { name = e.name, mapID = e.mapID, x = 0.5, y = 0.5, source = "center of the zone" }
    end
    if e.spots and ns.Entrances then
        -- (a dungeon or raid entrance, or a place you saved: the spot nearest you)
        return ns.Entrances.Target(e, Dest)
    end
    if e.kind == "place" then
        -- (a named place: its spot from the game's map data, on the zone's map there)
        local m, x, y
        if ns.MapFromWorld then m, x, y = ns.MapFromWorld(e.c, e.wx, e.wy) end
        if not m then return nil end
        -- (a place in a city under the ground, Undercity's quarters: on the city's own map, not on
        -- the hills of the zone above it)
        local t = Deeper({ name = e.name, mapID = m, x = x, y = y })
        t.area = true
        t.source = ns.placeWayIn and ns.placeWayIn[e.name] and "the way into the place" or "the middle of the place (the game's map data)"
        return t
    end
    if e.kind == "npc" then
        local pts = ns.Data.NPCPoints(e.id)
        local t = Dest.Nearest(pts)
        if t then
            t.name = e.name
            t.npc = e.id
            t.npcName = e.name
            t.source = t.met and "where you last talked to them" or ("nearest of " .. #pts .. (#pts == 1 and " spot" or " spots"))
        end
        return t
    end
end

-- A point on the world map canvas (fractions of the canvas) as a map spot.
local function CanvasToSpot(cx, cy)
    local om = OpenMapAPI
    local host = WorldMapFrame:GetMapID()
    if not host then return nil end
    if om and om.IsStitched and om.IsStitched() and om.WorldFromMap and om.MapAt and om.MapFromWorld then
        local ok, mapID, x, y = pcall(function()
            local u, v = om.WorldFromMap(host, cx, cy)
            if not u then return nil end
            local m = om.MapAt(u, v)
            if not m then return nil end
            local mx, my = om.MapFromWorld(m, u, v)
            if not (mx and my) then return nil end
            local m2, x2, y2 = OnItsMap(m, mx, my)
            return m2 or m, m2 and x2 or mx, m2 and y2 or my
        end)
        if ok and mapID and x and y then return { mapID = mapID, x = x, y = y } end
        return nil
    end
    if cx >= 0 and cx <= 1 and cy >= 0 and cy <= 1 then return { mapID = host, x = cx, y = cy } end
end

-- Is frame f part of the world map's canvas (and not one of our own)?
local function InCanvas(f, canvas)
    local depth = 0
    while f and depth < 14 do
        if f == canvas then return true end
        if f.navkit then return false end
        local n = f.GetName and f:GetName()
        if n and n:find("^OpenMapNavKit") then return false end
        f = f.GetParent and f:GetParent() or nil
        depth = depth + 1
    end
    return false
end

-- OpenMap's own icons (flight masters, boats, dungeon doors...) hang on the map's view, not on its
-- canvas: they're known by their fields (a button with an icon, a world position and its anchor).
local function OpenMapPin(f)
    return f and f.Icon ~= nil and f.anchor ~= nil and type(f.u) == "number" and type(f.v) == "number"
end
Dest.IsOpenMapPin = OpenMapPin

-- (batch N) An icon double-clicked on a map (a quest giver's "!" or "?", a turn-in, a person's own icon): the
-- person standing there, so the stop is someone to talk to (reached within 8 yd on your level, or by talking
-- to them or targeting them). A quest's icon keeps its quest (`quest`) and gets its giver or turn-in within
-- PERSON_ICON_NEAR yards; any icon whose tooltip names someone standing within
-- that distance gets them by that name. Other icons (a mailbox, an herb) are left as they are.
-- (batch Q) Which person: the quest's own giver or turn-in by the quest data (Questie), never just whoever of the
-- bundled classic list stands nearest: Thatog (Meal Appeal, new to Forever, not in that list) got Sana, a vendor
-- on the floor under him, and the trip ended there. No quest data: nobody, so the stop's level is a guess.
-- tipName: what the icon's tooltip says (its title, or a list of its lines). Someone new to Forever isn't in the
-- classic list: anyone you've talked to counts by name too.
local PERSON_ICON_NEAR = 15
-- The quest an icon is for, and the person when it's an icon of somebody (Questie's vendors, trainers...: their
-- `Id` is the person's, not a quest's). OpenMap's minimap draws a copy of another add-on's icon (`item.from`).
function Dest.IconIds(f)
    if type(f) ~= "table" then return nil end
    local from = type(f.item) == "table" and type(f.item.from) == "table" and f.item.from or f
    local d = type(from.data) == "table" and from.data or {}
    local function id(v) return type(v) == "number" and not (issecretvalue and issecretvalue(v)) and v > 0 and v or nil end
    if d.Type == "manual" then return id(from.questID), id(d.Id) end
    return id(from.questID) or id(d.questID) or id(d.Id)
end
-- the lines of the tooltip up now, without their colors and pictures
function Dest.TipLines()
    local out = {}
    for i = 1, 12 do
        local fs = _G["GameTooltipTextLeft" .. i]
        local t = fs and fs.IsShown and fs:IsShown() and fs:GetText()
        if type(t) == "string" and not (issecretvalue and issecretvalue(t)) then
            t = strtrim(t:gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), " ")
            if t ~= "" then out[#out + 1] = t end
        end
    end
    return out
end
function Dest.PersonAt(spot, tipName)
    if type(spot) ~= "table" or not (spot.mapID and spot.x and spot.y) or spot.npc then return spot end
    if spot.questID and not spot.quest then spot.quest = spot.questID end
    local Nav = ns.Nav
    local ok, c, x, y = pcall(function() return Nav.World(spot.mapID, spot.x, spot.y) end)
    if not (ok and c and x and y) then return spot end
    if spot.quest and ns.Data and ns.Data.QuestInfo then
        local okQ, q = pcall(ns.Data.QuestInfo, spot.quest)
        local best, bd
        for _, list in ipairs(okQ and type(q) == "table" and { q.finishers or {}, q.starters or {} } or {}) do
            for _, g in ipairs(list) do
                for _, p in ipairs(g.points or {}) do
                    local ok2, c2, x2, y2 = pcall(function() return Nav.World(p.mapID, p.x, p.y) end)
                    if ok2 and c2 == c and x2 and y2 then
                        local d = (x2 - x) ^ 2 + (y2 - y) ^ 2
                        if d <= PERSON_ICON_NEAR * PERSON_ICON_NEAR and g.npc and (not bd or d < bd) then best, bd = g, d end
                    end
                end
            end
        end
        if best then
            spot.npc, spot.npcName = best.npc, best.name
            return spot
        end
    end
    local src, ids = ns.npcSpots and ns.npcSpots[c] or {}, ns.npcIds and ns.npcIds[c] or {}
    local name = ns.Data and ns.Data.NPCName
    local near, byName = {}, nil
    for k = 1, math.floor(#src / 3) do
        local i = (k - 1) * 3 + 1
        local d = (src[i] - x) ^ 2 + (src[i + 1] - y) ^ 2
        if d <= PERSON_ICON_NEAR * PERSON_ICON_NEAR and ids[k] then near[#near + 1] = { id = ids[k], d = d } end
    end
    for key, list in pairs(ns.db and ns.db.metById and ns.db.metById[c] or {}) do
        local id = type(key) == "string" and tonumber(key:match("^c(%d+)$"))
        for i = 1, id and #list - 2 or 0, 3 do
            local d = (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2
            if d <= PERSON_ICON_NEAR * PERSON_ICON_NEAR then near[#near + 1] = { id = id, d = d } end
        end
    end
    table.sort(near, function(p, q) return p.d < q.d end)
    local tips, said = type(tipName) == "table" and tipName or { tipName }, {}
    for _, t in ipairs(tips) do if t ~= "" then said[t] = true end end
    if next(said) and name then
        for _, o in ipairs(near) do
            local ok2, nm = pcall(name, o.id)
            if ok2 and nm and said[nm] then byName, tipName = o, nm break end
        end
    end
    local pick = byName
    if pick then
        spot.npc = pick.id
        local ok2, nm = pcall(name or function() end, pick.id)
        spot.npcName = (ok2 and nm) or tipName or nil
    end
    return spot
end

-- If the cursor is on a map marker (a quest, vendor, inn, flight master, herb, anything drawn on the map
-- by any addon), the marker's own position, named from its tooltip or quest. Otherwise nil.
-- The marker is the frame under the mouse, or else the frame whose tooltip is up (icons made of several
-- frames, or drawn a little bigger than the usual pin).
function Dest.AtMarker()
    local focus = (GetMouseFoci and GetMouseFoci()[1]) or (GetMouseFocus and GetMouseFocus())
    -- one of the saved-place markers (PlaceMarks.lua): exactly that place, on its level
    if type(focus) == "table" and focus.navPlace then
        local t = Dest.ForEntry(focus.navPlace)
        if t then t.name = focus.navPlace.name return t end
    end
    local canvas = WorldMapFrame and WorldMapFrame.GetCanvas and WorldMapFrame:GetCanvas()
    if not canvas then return nil end
    local sc = WorldMapFrame.ScrollContainer
    local owner = GameTooltip and GameTooltip:IsShown() and GameTooltip:GetOwner() or nil
    local function Fits(f, limit)
        if not f or f == canvas or f == sc or not (OpenMapPin(f) or InCanvas(f, canvas)) then return false end
        local es = f:GetEffectiveScale()
        local w, h = f:GetWidth(), f:GetHeight()
        return w and h and es and w > 0 and h > 0 and w * es <= limit and h * es <= limit
    end
    local pin
    if Fits(focus, 96) then pin = focus
    elseif Fits(owner, 160) and (not focus or focus == canvas or focus == sc or owner == focus
        or (focus.IsMouseOver and owner.IsMouseOver and owner:IsMouseOver())) then pin = owner end
    if not pin then return nil end
    focus = pin
    local es = focus:GetEffectiveScale()
    local fx, fy = focus:GetCenter()
    local ces = canvas:GetEffectiveScale()
    local cl, ct = canvas:GetLeft(), canvas:GetTop()
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    if not (fx and cl and ct and cw and cw > 0 and ch > 0) then return nil end
    local cx = (fx * es - cl * ces) / (cw * ces)
    local cy = (ct * ces - fy * es) / (ch * ces)
    local spot = CanvasToSpot(cx, cy)
    if not spot then return nil end
    -- a name: the quest it belongs to, else its tooltip's title
    local qid, person = Dest.IconIds(focus)
    if qid and C_QuestLog and C_QuestLog.GetTitleForQuestID then
        spot.name = C_QuestLog.GetTitleForQuestID(qid)
        spot.questID = qid
    end
    if not spot.name and GameTooltip and GameTooltip:IsShown() and GameTooltip:GetOwner() == focus
        and GameTooltipTextLeft1 and GameTooltipTextLeft1:GetText() then
        spot.name = GameTooltipTextLeft1:GetText()
    end
    spot.name = spot.name or "that marker"
    -- (batch N) the person at a quest's icon, or the one its tooltip names
    local tip = GameTooltip and GameTooltip:IsShown() and GameTooltip:GetOwner() == focus and Dest.TipLines() or nil
    if person then spot.npc, spot.npcName = person, spot.name ~= "that marker" and spot.name or nil end
    Dest.PersonAt(spot, tip)
    return spot
end
