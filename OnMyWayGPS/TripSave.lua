local ADDON, ns = ...

-- Your trip kept over a /reload: its stops still ahead, or the planned ones before Go, saved per character as
-- the game closes the add-on, and brought back a moment after the loading screen. A fresh login starts with no
-- trip. Loading screens (another continent) keep it anyway, since the add-on stays loaded through those.
local TS = {}
ns.TripSave = TS
local WAIT = 3
TS.WAIT = WAIT
local FIELDS = { "name", "point", "mapID", "x", "y", "area", "below", "npc", "npcName", "quest", "levelLabel", "placeLabel" }

local function Who() return (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?") end
local function Wall() return time and time() or 0 end
local function Copy(list, from)
    local out = {}
    for i = from or 1, #list do
        local s = list[i]
        if not (s.auto or s.ride or s.hearth) and s.mapID and s.x and s.y then
            local t = {}
            for _, k in ipairs(FIELDS) do
                local v = s[k]
                if type(v) == "number" or type(v) == "string" or type(v) == "boolean" then t[k] = v end
            end
            out[#out + 1] = t
        end
    end
    return out
end

function TS.Save()
    if not ns.db then return end
    ns.db.trips = ns.db.trips or {}
    -- (running back to your body: the trip on hold is the one to keep)
    local r = ns.CorpseRunActive and ns.CorpseRunActive() and ns.CorpseHeld and ns.CorpseHeld() or nil
    if not r and not (ns.CorpseRunActive and ns.CorpseRunActive()) then r = ns.Nav and ns.Nav.Route() or nil end
    local stops, planned = r and r.stops and Copy(r.stops, r.idx or 1) or {}, false
    local manual = r and r.manual or false
    if #stops == 0 and ns.stops and #ns.stops > 0 then stops, planned, manual = Copy(ns.stops), true, ns.stopsManual end
    ns.db.trips[Who()] = #stops > 0 and { at = Wall(), stops = stops, planned = planned or nil, manual = manual and true or nil } or nil
end

function TS.Restore(reload)
    local all = ns.db and ns.db.trips
    local t = all and all[Who()]
    if type(t) ~= "table" then return false end
    all[Who()] = nil
    if type(t.stops) ~= "table" or #t.stops == 0 then return false end
    if not reload then return false end     -- (a fresh login)
    local dead = ns.CorpseRunActive and ns.CorpseRunActive()
    -- (a trip you've made since the loading screen stays)
    if not dead and ns.Nav.Route() or ns.stops and #ns.stops > 0 then return false end
    local n = #t.stops
    if t.planned then
        for _, s in ipairs(t.stops) do ns.stops[#ns.stops + 1] = s end
        ns.stopsManual = t.manual and true or false
    elseif dead then
        ns.CorpseHold({ stops = t.stops, idx = 1, paths = {}, straight = {}, hearthUsed = false, manual = t.manual and true or false })
    elseif not ns.Nav.Start(t.stops, t.manual) then
        return false
    end
    if ns.RefreshOverlay then ns.RefreshOverlay() end
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
    ns.Print(("Your trip is back: %d %s."):format(n, n == 1 and "stop" or "stops"))
    return true
end

local f = CreateFrame("Frame")
pcall(f.RegisterEvent, f, "PLAYER_LOGOUT")               -- (a /reload fires it)
pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
local done
f:SetScript("OnEvent", function(_, event, _, isReload)
    if event == "PLAYER_LOGOUT" then
        -- (gone again before the saved one was brought back: it stays as it is)
        if done then pcall(TS.Save) end
    elseif not done and C_Timer then
        C_Timer.After(WAIT, function()
            if done then return end
            done = true
            local ok, err = pcall(TS.Restore, isReload)
            if not ok then ns.Print("|cffff5555problem|r - bringing your trip back: " .. tostring(err)) end
        end)
    end
end)
