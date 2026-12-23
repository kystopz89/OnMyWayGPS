local ADDON, ns = ...

-- Planned stops: double-click spots on the map (or search results) and press "Add stop", then Go
-- builds one route through all of them in the order you added them (Order: Auto in the Trip window sorts
-- them for you). They show in the same Trip window as a running route (RoutePanel.lua).
ns.stops = {}
ns.stopsManual = false
local MAXSTOPS = 200

-- The order you last picked with the Trip window's Order button (kept; Auto until you pick). Moving or
-- dragging a stop only switches the list you're on.
function ns.OrderPref() return ns.db and ns.db.orderManual == true or false end

local function Refresh()
    if ns.RefreshOverlay then ns.RefreshOverlay() end
    if ns.ShowTripWindow then ns.ShowTripWindow() end
end
ns.RefreshStops = Refresh

function ns.AddStop(t, quiet)
    if ns.GhostStop() then return end
    if not t then ns.Problem("Nothing to add.") return end
    if #ns.stops >= MAXSTOPS then
        ns.Problem("That's the most stops a route can hold (" .. MAXSTOPS .. ").")
        return
    end
    local name = t.name
    if not name or t.point or name == "that spot" then
        name = ns.PointName(t.mapID, t.x, t.y, t.placeLabel)
    end
    ns.stops[#ns.stops + 1] = { name = name, point = t.point, mapID = t.mapID, x = t.x, y = t.y, area = t.area, below = t.below, npc = t.npc, npcName = t.npcName, quest = t.quest, placeLabel = t.placeLabel }
    if ns.TripScrollToEnd then ns.TripScrollToEnd() end
    -- (Order: Auto in the Trip window: a new stop goes in where it fits the shortest way)
    if not ns.stopsManual and #ns.stops > 1 then ns.OrderStops() return end
    Refresh()
end
-- (put a removed stop back where it was: Undo in the Trip window)
function ns.InsertStop(i, st)
    if not st then return end
    table.insert(ns.stops, math.max(1, math.min(i or (#ns.stops + 1), #ns.stops + 1)), st)
    Refresh()
end

function ns.MoveStop(i, d)
    local j = i + d
    if not (ns.stops[i] and ns.stops[j]) then return end
    ns.stops[i], ns.stops[j] = ns.stops[j], ns.stops[i]
    ns.stopsManual = true
    Refresh()
end

-- (dragged in the Trip window: stop i goes to place k)
function ns.MoveStopTo(i, k)
    local st = ns.stops[i]
    if not st or not k or k == i then return end
    k = math.max(1, math.min(k, #ns.stops))
    table.remove(ns.stops, i)
    table.insert(ns.stops, k, st)
    ns.stopsManual = true
    Refresh()
end

function ns.RemoveStop(i)
    table.remove(ns.stops, i)
    Refresh()
end

function ns.ClearStops()
    wipe(ns.stops)
    ns.stopsManual = ns.OrderPref()
    if ns.RefreshOverlay then ns.RefreshOverlay() end
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
end

function ns.OrderStops()
    ns.stopsManual = false
    local pm, px, py = ns.Nav.PlayerPos()
    local cur = pm and { mapID = pm, x = px, y = py }
    local left = {}
    for _, s in ipairs(ns.stops) do left[#left + 1] = s end
    -- (batch 30: the quickest order, flights and other travel counted: Navigation.lua)
    ns.stops = ns.Nav.BestOrder(cur, left)
    Refresh()
end

function ns.GoStops()
    if #ns.stops == 0 then ns.Problem("No stops yet. Double-click the map and choose Add stop.") return end
    if ns.GhostTrip() then return end
    -- the trip is set: adding stops is over (its bar and popup close)
    if ns.EndAddMode then ns.EndAddMode() end
    local list, manual = ns.stops, ns.stopsManual
    ns.stops = {}
    ns.stopsManual = ns.OrderPref()
    ns.RouteMulti(list, manual)
end

-- (the list lives in the Trip window now; the saved order choice is read here)
function ns.InitStops() ns.stopsManual = ns.OrderPref() end
