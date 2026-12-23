local ADDON, ns = ...

-- Corpse run: when you release your spirit, the trip you're on is put aside and the compass takes
-- you back to your body (on foot: no flights, boats, teleports or Hearthstone as a ghost). When
-- you're alive again the trip comes back where you left it. Options > General turns this off.
-- The body's spot comes from the game (C_DeathInfo.GetCorpseMapPosition); when it can't tell,
-- the spot where you died is used. The game gives no height: the level is the floor you were on when you
-- died (kept per character, so a /reload or a login as a ghost still knows it), when that was known.
local saved, active, corpseRoute, deathSpot

-- No new trips as a ghost: say so and answer true. (GhostTrip: starting one; GhostStop: adding a stop, which would
-- land on the way back to your body.)
local function No()
    ns.Problem("You're a ghost: new trips and stops have to wait until you're alive again.")
    return true
end
function ns.GhostTrip() return (active or UnitIsGhost and UnitIsGhost("player")) and No() or false end
function ns.GhostStop() return active and No() or false end

local function On() return not (ns.db and ns.db.corpseRun == false) end
local function IsGhost() return UnitIsGhost and UnitIsGhost("player") and true or false end

-- the player's map and its parents (zone, continent): the corpse is asked for on each in turn
local function MapChain()
    local out, m, n = {}, C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player"), 0
    while m and m ~= 0 and n < 6 do
        out[#out + 1] = m
        local info = C_Map.GetMapInfo(m)
        m, n = info and info.parentMapID, n + 1
    end
    return out
end

local function Who() return (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?") end
-- the level you died on goes on the body's spot, when that is where you died (within DEATH_NEAR yards)
local DEATH_NEAR = 10
local function WithLevel(spot)
    local d = ns.db and ns.db.deathFloor and ns.db.deathFloor[Who()]
    if not (d and d.level and spot and ns.Nav and ns.Nav.World) then return spot end
    local c, n, w = ns.Nav.World(spot.mapID, spot.x, spot.y)
    if c == d.c and n and (n - d.n) ^ 2 + (w - d.w) ^ 2 <= DEATH_NEAR * DEATH_NEAR then spot.below = d.level end
    return spot
end

local function CorpseSpot()
    if C_DeathInfo and C_DeathInfo.GetCorpseMapPosition then
        for _, m in ipairs(MapChain()) do
            local ok, pos = pcall(C_DeathInfo.GetCorpseMapPosition, m)
            if ok and pos then
                local x, y
                if pos.GetXY then x, y = pos:GetXY() else x, y = pos.x, pos.y end
                if x and y and x > 0 and y > 0 and x < 1 and y < 1 then
                    return { name = "Your body", mapID = m, x = x, y = y, point = true }, "game"
                end
            end
        end
    end
    if deathSpot then return deathSpot, "death" end
end

local function Start()
    if active or not On() or not (ns.Nav and ns.Nav.Start) then return end
    local spot, how = CorpseSpot()
    spot = WithLevel(spot)
    if not spot then
        ns.Problem("Corpse run: can't find where your body is on this map.")
        return
    end
    active = true
    ns.ghostRun = true                        -- (Travel.lua: no rides as a ghost)
    saved = ns.Nav.TakeRoute and ns.Nav.TakeRoute() or nil
    local ok = ns.Nav.Start({ spot }, true)
    corpseRoute = ok and ns.Nav.Route() or nil
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
    ns.Print(("Corpse run: the compass takes you back to your body%s.%s"):format(
        how == "death" and " (where you died)" or "",
        saved and " Your trip is on hold until you're alive again." or ""))
end

local function Finish()
    if not active then return end
    active = false
    ns.ghostRun = nil
    local cur = ns.Nav.Route and ns.Nav.Route()
    -- (another route than the corpse run's stays; else the corpse run ends and the trip is back)
    if cur and cur ~= corpseRoute then saved = nil return end
    if cur then ns.Nav.Stop() end
    if saved and ns.Nav.GiveRoute then
        ns.Nav.GiveRoute(saved)
        ns.Print("Alive again: your trip carries on.")
    end
    saved, corpseRoute = nil, nil
    if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
end

local f = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_ENTERING_WORLD" }) do
    pcall(f.RegisterEvent, f, ev)
end
f:SetScript("OnEvent", function(_, event)
    local ok, err = pcall(function()
        if event == "PLAYER_DEAD" then
            -- where you died: the fallback when the game can't show the body
            local m = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
            local p = m and C_Map.GetPlayerMapPosition(m, "player")
            local x, y
            if p then x, y = p:GetXY() end        -- (not `p and p:GetXY()`: that drops y)
            if issecretvalue and (issecretvalue(x) or issecretvalue(y)) then x, y = nil, nil end
            if ns.db then
                ns.db.deathFloor = ns.db.deathFloor or {}
                local FL, d = ns.Floors, nil
                if x and y and FL and FL.LevelNow and ns.Nav and ns.Nav.World then
                    local c, n, w = ns.Nav.World(m, x, y)
                    if c then d = { c = c, n = n, w = w, level = FL.LevelNow(c, n, w, m, x, y) } end
                end
                ns.db.deathFloor[Who()] = d
            end
            if x and y then
                deathSpot = { name = "Your body", mapID = m, x = x, y = y, point = true }
            end
        elseif IsGhost() then
            -- released (PLAYER_ALIVE fires for that), or logged in as a ghost: give the game a moment
            -- to place the body on the map
            C_Timer.After(1, function() if IsGhost() then pcall(Start) end end)
        elseif event ~= "PLAYER_ENTERING_WORLD" or active then
            Finish()
        end
    end)
    if not ok then ns.Print("|cffff5555problem|r - corpse run: " .. tostring(err)) end
end)

function ns.CorpseRunActive() return active end
-- the trip put aside meanwhile, and one put there after a /reload as a ghost (TripSave.lua)
function ns.CorpseHeld() return active and saved or nil end
function ns.CorpseHold(r) if active and not saved then saved = r end end
-- the number of stops left in the trip put aside, while running back to your body (else nil)
function ns.CorpseRunHeld()
    if not (active and saved and saved.stops) then return nil end
    local n = #saved.stops - (saved.idx or 1) + 1
    return n > 0 and n or nil
end
