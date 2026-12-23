local ADDON, ns = ...

-- Dungeon and raid entrances, and places you save yourself (batch 57).
--
-- Where an entrance comes from, best first:
--   1. Data\Instances.lua: the spot right outside each door of the original dungeons and raids
--      (cmangos classic-db, with each wing: Scarlet Monastery's four, Dire Maul's...).
--   2. Learned in game: the spot you stood on just before the loading screen when you went into a
--      dungeon or raid (summons, teleports, the Hearthstone and dungeon finder trips don't count).
--   3. A quest database add-on, when one is installed and has an entrance list (never needed).
--   4. Data\Instances.lua's approximate spots: the middle of the outdoor area named like an instance
--      new to WoW: Forever, until one of the above knows its door.
-- Places you save (/omw place add <name>) are kept per account in the saved variables.
local E = {}
ns.Entrances = E

local STEP = 5                 -- spots lists: continent, north, west, height (0 = not known), wing
local LEARN_AGE = 3            -- seconds: how fresh your outdoor spot must be when the loading screen comes
local TELEPORT_WAIT = 130      -- seconds after a summon or a dungeon finder offer that a trip in isn't learned

local function DB(key)
    if not ns.db then return {} end
    ns.db[key] = ns.db[key] or {}
    return ns.db[key]
end
local function Learned() return DB("entrances") end
local function Mine() return DB("myPlaces") end

local function IsNum(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

local exact = {}               -- instance map id -> true: Data\Instances.lua knows its doors
local approx = {}              -- instance map id -> row (approximate spot)
for _, row in ipairs(ns.instanceSpots or {}) do
    if row.approx then approx[row.map] = row else exact[row.map] = true end
end

-- The instance's name in the game's own language where the game gives one, else the English one.
local function InstName(map, fallback)
    if GetRealZoneText then
        local ok, n = pcall(GetRealZoneText, map)
        if ok and type(n) == "string" and n ~= "" then return n end
    end
    local k = ns.instanceKinds and ns.instanceKinds[map]
    return fallback or (k and k[1]) or ("Instance " .. tostring(map))
end
local function IsRaid(map)
    local k = ns.instanceKinds and ns.instanceKinds[map]
    return k and k[2] or false
end

----------------------------------------------------------------------
-- A quest database add-on's entrance list (optional; read once it's loaded)
----------------------------------------------------------------------
local fromDb                   -- instance map id -> flat spots list, once read
local function Norm(s)
    s = strlower(strtrim(s or ""))
    return (s:gsub("^the ", ""))
end
local function ReadQuestDb()
    if fromDb then return fromDb end
    if not (QuestieLoader and ns.instanceAreas and ns.Nav and ns.Nav.World) then return nil end
    local ok, zdb = pcall(QuestieLoader.ImportModule, QuestieLoader, "ZoneDB")
    local list = ok and type(zdb) == "table" and type(zdb.private) == "table" and zdb.private.dungeons
    if type(list) ~= "table" or next(list) == nil then return nil end   -- (not loaded yet: later)
    local toMap = zdb.GetUiMapIdByAreaId
    local out = {}
    for area, d in pairs(list) do
        local map = type(area) == "number" and ns.instanceAreas[area]
        -- (only instances this game has, and only when the names agree: an area id can mean
        -- something else in another game version)
        local k = map and ns.instanceKinds and ns.instanceKinds[map]
        if k and type(d) == "table" and type(d[1]) == "string" and type(d[4]) == "table" then
            local a, b = Norm(d[1]), Norm(k[1])
            if a == b or a:find(b, 1, true) or b:find(a, 1, true) then
                for _, loc in ipairs(d[4]) do
                    if type(loc) == "table" and IsNum(loc[1]) and IsNum(loc[2]) and IsNum(loc[3]) and type(toMap) == "function" then
                        local okM, ui = pcall(toMap, zdb, loc[1])
                        if not (okM and type(ui) == "number") then okM, ui = pcall(toMap, loc[1]) end
                        if okM and type(ui) == "number" then
                            local c, n, w = ns.Nav.World(ui, loc[2] / 100, loc[3] / 100)
                            if c and IsNum(n) and IsNum(w) then
                                local s = out[map] or {}
                                out[map] = s
                                s[#s + 1], s[#s + 2], s[#s + 3], s[#s + 4], s[#s + 5] = c, n, w, 0, false
                            end
                        end
                    end
                end
            end
        end
    end
    fromDb = out
    return out
end

----------------------------------------------------------------------
-- The Search list
----------------------------------------------------------------------
local list, dirty = nil, true
function E.Changed() dirty = true end

local zoneNames = {}
local function ZoneOf(c, n, w)
    if not ns.MapFromWorld then return "" end
    local k = c .. ":" .. math.floor(n / 50) .. ":" .. math.floor(w / 50)
    if zoneNames[k] == nil then
        local m = ns.MapFromWorld(c, n, w)
        local info = m and C_Map.GetMapInfo(m)
        zoneNames[k] = info and info.name or false
    end
    return zoneNames[k] or ""
end

local function MakeEntrance(map, name, raid, spots, src, isApprox)
    local place = ZoneOf(spots[1], spots[2], spots[3])
    local wings, seen = {}, {}
    for i = 1, #spots, STEP do
        local wg = spots[i + 4]
        if wg and not seen[wg] then seen[wg] = true; wings[#wings + 1] = wg end
    end
    local tag = (raid and "Raid entrance" or "Dungeon entrance") .. (isApprox and " (approximate)" or "")
    return {
        kind = "entrance", id = map, name = name, sub = "", tag = tag, place = place,
        cats = { dungeon = true }, spots = spots, source = src, approx = isApprox or nil,
        lname = strlower(name),
        text = strlower(name .. (raid and " raid" or " dungeon") .. " instance entrance " .. place .. " "
            .. table.concat(wings, " ")),
    }
end

local function Build()
    local out = {}
    local db = ReadQuestDb()
    local done = {}
    for _, row in ipairs(ns.instanceSpots or {}) do
        if not row.approx then
            done[row.map] = true
            out[#out + 1] = MakeEntrance(row.map, InstName(row.map, row.name), row.raid, row.spots,
                "the spot outside its door (database)")
        end
    end
    for map, l in pairs(Learned()) do
        if not done[map] and type(l) == "table" and l.c and IsNum(l.n) and IsNum(l.w) then
            done[map] = true
            out[#out + 1] = MakeEntrance(map, InstName(map, l.name), l.raid, { l.c, l.n, l.w, l.z or 0, false },
                "where you went in, learned " .. (l.t and date("%d %b %Y", l.t) or "earlier"))
        end
    end
    for map, spots in pairs(db or {}) do
        if not done[map] and #spots >= STEP then
            done[map] = true
            out[#out + 1] = MakeEntrance(map, InstName(map), IsRaid(map), spots,
                "a quest database add-on's entrance list; learned exactly when you go in")
        end
    end
    for map, row in pairs(approx) do
        if not done[map] then
            done[map] = true
            out[#out + 1] = MakeEntrance(map, InstName(map, row.name), row.raid, row.spots,
                "the middle of the area of that name, not its door; learned when you go in", true)
        end
    end
    for _, p in ipairs(Mine()) do
        if type(p) == "table" and p.name and p.c and IsNum(p.n) and IsNum(p.w) then
            local place = ZoneOf(p.c, p.n, p.w)
            out[#out + 1] = {
                kind = "myplace", id = p.name, name = p.name, sub = "", tag = "My Place", place = place, saved = p.t,
                level = p.below, levelName = p.level, marker = p.marker and true or nil, shape = p.shape, color = p.color,
                cats = { myplace = true }, spots = { p.c, p.n, p.w, p.z or 0, false },
                source = "where you saved it",
                lname = strlower(p.name), text = strlower(p.name .. " my place places saved " .. place),
            }
        end
    end
    -- (a quest database still loading: read it again next time)
    dirty = (db == nil and QuestieLoader ~= nil)
    list = out
end

function E.List()
    if dirty or not list then Build() end
    return list
end

-- Dungeons and raids only, for the browse menu.
function E.Instances()
    local out = {}
    for _, e in ipairs(E.List()) do
        if e.kind == "entrance" then out[#out + 1] = e end
    end
    return out
end

-- Where a search result with spots goes: the spot nearest you (a wing, a second door).
function E.Target(e, Dest)
    local best, bestD
    for i = 1, #e.spots - STEP + 1, STEP do
        local c, n, w, z, wing = e.spots[i], e.spots[i + 1], e.spots[i + 2], e.spots[i + 3], e.spots[i + 4]
        local m, x, y
        if ns.MapFromWorld then m, x, y = ns.MapFromWorld(c, n, w) end
        if m then
            local t = { mapID = m, x = x, y = y }
            local d = Dest.DistanceFromPlayer(t) or (1e9 + i)
            if not best or d < bestD then
                best, bestD = t, d
                t.wing, t.z = wing, z
            end
        end
    end
    if not best then return nil end
    local t = best
    if e.kind == "entrance" then
        t.name = e.name .. " entrance" .. (t.wing and (" (" .. t.wing .. ")") or "")
    else
        t.name = e.name
    end
    if e.level ~= nil and e.kind == "myplace" then t.below = e.level end   -- (a level picked when it was saved)
    if e.approx then
        t.area = true            -- (a whole area: arriving anywhere near its middle counts)
    else
        t.point = true
        if t.below == nil and IsNum(t.z) and t.z ~= 0 then t.below = t.z end     -- (the floor at the door's height)
    end
    t.wing, t.z = nil, nil
    t.source = e.source
    return t
end

----------------------------------------------------------------------
-- Learning an entrance when you go in
----------------------------------------------------------------------
local lastOut                  -- { c, n, w, z, t }: your last spot outside an instance
local summonAt, lfgAt, castAt = -1e9, -1e9, -1e9

local function InInstance()
    local _, t = IsInInstance()
    return t == "party" or t == "raid"
end

local function Sample()
    if not (ns.Nav and ns.Nav.PlayerPos and ns.Nav.World) then return end
    if IsInInstance() then return end
    if UnitOnTaxi and UnitOnTaxi("player") then return end
    local pm, px, py = ns.Nav.PlayerPos()
    if not pm then return end
    local c, n, w = ns.Nav.World(pm, px, py)
    if not (c and IsNum(n) and IsNum(w)) then return end
    local ok, _, _, z = pcall(UnitPosition, "player")
    lastOut = { c = c, n = n, w = w, z = (ok and IsNum(z)) and z or 0, t = GetTime() }
end

local pending
local function OnLeaving()
    local now = GetTime()
    Sample()
    pending = nil
    if not lastOut or now - lastOut.t > LEARN_AGE then return end
    -- (a teleport, not a walk through a door: a spell just finished or still casting, a summon or a
    -- dungeon finder offer in the last two minutes)
    local casting = (UnitCastingInfo and UnitCastingInfo("player")) or (UnitChannelInfo and UnitChannelInfo("player"))
    if casting or now - castAt < 1.5 or now - summonAt < TELEPORT_WAIT or now - lfgAt < TELEPORT_WAIT then return end
    pending = lastOut
end

local function OnEntered()
    local p = pending
    pending = nil
    if not (p and InInstance()) then return end
    local name, itype, _, _, _, _, _, map = GetInstanceInfo()
    if type(map) ~= "number" or exact[map] then return end
    local L = Learned()
    local old = L[map]
    L[map] = { name = name, raid = itype == "raid", c = p.c, n = p.n, w = p.w, z = p.z, t = time() }
    E.Changed()
    local moved = old and old.c == p.c and IsNum(old.n) and ((old.n - p.n) ^ 2 + (old.w - p.w) ^ 2) ^ 0.5
    if not old or (moved and moved > 40) or (old and old.c ~= p.c) then
        ns.Print(("Learned the way into %s. Search finds it now."):format(name or "this instance"))
    end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LEAVING_WORLD")
f:RegisterEvent("PLAYER_ENTERING_WORLD")
f:RegisterEvent("CONFIRM_SUMMON")
f:RegisterEvent("LFG_PROPOSAL_SHOW")
f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
f:SetScript("OnEvent", function(_, event, unit)
    if event == "PLAYER_LEAVING_WORLD" then
        OnLeaving()
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- (the instance's id and type are only sure a moment after the loading screen)
        C_Timer.After(1, OnEntered)
    elseif event == "CONFIRM_SUMMON" then
        summonAt = GetTime()
    elseif event == "LFG_PROPOSAL_SHOW" then
        lfgAt = GetTime()
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" and unit == "player" then
        castAt = GetTime()
    end
end)
C_Timer.NewTicker(1, Sample)

----------------------------------------------------------------------
-- Commands
----------------------------------------------------------------------
local function FindMine(name)
    local l = strlower(name)
    for i, p in ipairs(Mine()) do
        if type(p) == "table" and p.name and strlower(p.name) == l then return i, p end
    end
end

----------------------------------------------------------------------
-- Saved places (batch 58: the My Places area in Search, the map popup and /omw place)
----------------------------------------------------------------------
-- the saved places as Search entries (kind "myplace"), in the order saved
function E.Places()
    local out = {}
    for _, e in ipairs(E.List()) do
        if e.kind == "myplace" then out[#out + 1] = e end
    end
    return out
end
function E.Count()
    local k = 0
    for _, p in ipairs(Mine()) do
        if type(p) == "table" and p.name and p.c and IsNum(p.n) and IsNum(p.w) then k = k + 1 end
    end
    return k
end

local function CleanName(s)
    s = strtrim(s or ""):gsub("%s+", " ")
    if #s > 60 then s = s:sub(1, 60) end
    return s
end

-- Saves (or moves, when the name is taken) a place at a world spot. `level`: the level picked there
-- (a floor's height, "ground" or "open"), `label`: its name. Returns "saved" or "moved", and the label.
function E.Save(name, c, n, w, z, level, label)
    name = CleanName(name)
    if name == "" then return nil, "Give it a name." end
    local spot = { name = name, c = c, n = n, w = w, z = IsNum(z) and z or 0, t = time(), below = level, level = label }
    local i = FindMine(name)
    local mine = Mine()
    if i then
        spot.marker, spot.shape, spot.color = mine[i].marker, mine[i].shape, mine[i].color
        mine[i] = spot
    else
        spot.marker = (ns.db and ns.db.placeMarkNew) and true or nil      -- (Options > My Places: new places show on the maps)
        mine[#mine + 1] = spot
    end
    E.Changed()
    if ns.PlaceMarks then ns.PlaceMarks.Refresh() end
    return i and "moved" or "saved", label
end

-- Of the levels listed at a spot (Floors.Levels), the one that matches a height: the floor within
-- 3 yd, else the ground when no floor is within 6 yd. nil when none matches for sure.
function E.NearestLevel(levels, z)
    if not (levels and IsNum(z)) then return nil end
    local bo, bd
    for _, o in ipairs(levels) do
        if not o.ground and not o.surface and IsNum(o.z) then
            local d = math.abs(o.z - z)
            if not bd or d < bd then bo, bd = o, d end
        end
    end
    if bo and bd <= 3 then return bo end
    if not (bo and bd <= 6) then
        for _, o in ipairs(levels) do
            if o.ground and not o.surface then return o end
        end
    end
    return nil
end

-- Saves where you stand. With several levels there (floors, a city under the ground), a list of them
-- opens to click on, your own height marked, and the place keeps the one picked. done(how, label) or
-- done(nil, why) is called when it's saved (or can't be).
function E.AddHere(name, done)
    name = CleanName(name)
    if name == "" then return done(nil, "Give it a name.") end
    if not (ns.Nav and ns.Nav.PlayerPos and ns.Nav.World) then return done(nil, "Not ready yet. Try again in a moment.") end
    if IsInInstance() then return done(nil, "Places can only be saved outside dungeons and raids.") end
    local pm, px, py = ns.Nav.PlayerPos()
    local c, n, w
    if pm then c, n, w = ns.Nav.World(pm, px, py) end
    if not (c and IsNum(n) and IsNum(w)) then return done(nil, "Your position isn't known here.") end
    local ok, _, _, z = pcall(UnitPosition, "player")
    z = ok and IsNum(z) and z or 0
    local levels = ns.Floors and ns.Floors.Levels and ns.Floors.Levels(c, n, w, pm, px, py, true)
    if levels and #levels >= 2 and ns.PickLevel then
        local spot = { mapID = pm, x = px, y = py, point = true }
        ns.PickLevel(spot, function(sp)
            done(E.Save(name, c, n, w, z, sp.below, sp.levelLabel))
        end, "Which Level?", z)
        return
    end
    done(E.Save(name, c, n, w, z))
end

-- A spot picked on the map or minimap (a Destination target: map, x, y, the level picked there).
function E.SaveSpot(t, name)
    name = CleanName(name)
    if name == "" then return nil, "Give it a name." end
    if not (t and t.mapID and ns.Nav and ns.Nav.World) then return nil, "That spot's position isn't known." end
    local c, n, w = ns.Nav.World(t.mapID, t.x, t.y)
    if not (c and IsNum(n) and IsNum(w)) then return nil, "That spot's position isn't known." end
    return E.Save(name, c, n, w, IsNum(t.below) and t.below or 0, t.below, t.levelLabel)
end

-- Show this place as a marker on the maps (Options > My Places has the overall switch).
function E.SetMarker(name, on)
    local i, p = FindMine(name)
    if not i then return nil end
    p.marker = on and true or nil
    E.Changed()
    if ns.PlaceMarks then ns.PlaceMarks.Refresh() end
    return true
end

-- A place's own marker shape and color (nil = the Options default). color = a preset's name.
function E.SetMarkStyle(name, shape, color)
    local i, p = FindMine(name)
    if not i then return nil end
    p.shape, p.color = shape, color
    E.Changed()
    if ns.PlaceMarks then ns.PlaceMarks.Refresh() end
    return true
end

-- All saved places' marker switches on or off at once (Options > My Places). Returns how many.
function E.SetAllMarkers(on)
    local k = 0
    for _, p in ipairs(Mine()) do
        if type(p) == "table" and p.name then p.marker = on and true or nil; k = k + 1 end
    end
    E.Changed()
    if ns.PlaceMarks then ns.PlaceMarks.Refresh() end
    return k
end

function E.Rename(old, new)
    new = CleanName(new)
    if new == "" then return nil, "Give it a name." end
    local i, p = FindMine(old)
    if not i then return nil, "That place isn't saved any more." end
    local j = FindMine(new)
    if j and j ~= i then return nil, ("A place called \"%s\" is saved already."):format(new) end
    p.name = new
    E.Changed()
    return true
end

function E.Remove(name)
    local i, p = FindMine(name)
    if not i then return nil end
    table.remove(Mine(), i)
    E.Changed()
    if ns.PlaceMarks then ns.PlaceMarks.Refresh() end
    return p.name
end

-- A small window at the cursor that asks for a name: ns.AskName(title, default, function(name) ... end).
-- Enter or Save accepts, Escape or Cancel closes. The callback may return nil, "reason" to keep it open.
local ask
function ns.AskName(title, default, fn)
    if not ask then
        ask = CreateFrame("Frame", "OpenMapNavKitAskName", UIParent, "BackdropTemplate")
        ask:SetSize(236, 92)
        ask:SetFrameStrata("FULLSCREEN_DIALOG")
        ask:SetClampedToScreen(true)
        ask:EnableMouse(true)
        ask:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        ask.title = ask:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        ask.title:SetPoint("TOP", 0, -12)
        ask.title:SetWidth(210)
        ask.title:SetWordWrap(false)
        ask.box = CreateFrame("EditBox", nil, ask, "InputBoxTemplate")
        ask.box:SetSize(200, 22)
        ask.box:SetPoint("TOP", 0, -30)
        ask.box:SetAutoFocus(false)
        ask.box:SetMaxLetters(60)
        local function Accept()
            local f = ask.fn
            local name = CleanName(ask.box:GetText())
            if name == "" then ask.msg:SetText("Type a name first.") return end
            local ok, why = true, nil
            if f then ok, why = f(name) end
            if ok == nil and why then ask.msg:SetText(why) return end
            ask.fn = nil
            ask:Hide()
        end
        ask.box:SetScript("OnEnterPressed", Accept)
        ask.box:SetScript("OnEscapePressed", function() ask.fn = nil ask:Hide() end)
        ask.msg = ask:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        ask.msg:SetPoint("TOP", ask.box, "BOTTOM", 0, -2)
        ask.msg:SetWidth(210)
        ask.msg:SetWordWrap(false)
        local function Btn(label, x, fn2)
            local b = CreateFrame("Button", nil, ask, "UIPanelButtonTemplate")
            b:SetSize(96, 22)
            b:SetPoint("BOTTOM", x, 10)
            b.navFixed = true
            b:SetText(label)
            b:SetScript("OnClick", fn2)
            if ns.StyleButton then ns.StyleButton(b) end
            return b
        end
        Btn("Save", -52, Accept)
        Btn("Cancel", 52, function() ask.fn = nil ask:Hide() end)
        ask:Hide()
    end
    ask.fn = fn
    ask.title:SetText(title or "Name")
    ask.msg:SetText("")
    ask.box:SetText(default or "")
    local sc = UIParent:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    ask:ClearAllPoints()
    ask:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / sc + 14, cy / sc + 14)
    ask:Show()
    ask.box:SetFocus()
    ask.box:HighlightText()
end

-- /omw place add <name> | remove <name> | list
function E.PlaceCommand(rest)
    local sub, arg = strtrim(rest or ""):match("^(%S*)%s*(.-)$")
    sub, arg = strlower(sub or ""), strtrim(arg or "")
    if sub == "add" or sub == "save" then
        if arg == "" then ns.Print("Give it a name: /omw place add <name>.") return end
        E.AddHere(arg, function(how, label)
            if not how then ns.Print(label) return end
            ns.Print(("%s \"%s\" here%s. Search finds it by its name; Search > My Places lists them."):format(
                how == "moved" and "Moved" or "Saved", CleanName(arg), label and (", " .. label) or ""))
        end)
    elseif sub == "remove" or sub == "delete" or sub == "forget" then
        local name = E.Remove(arg)
        if not name then ns.Print(("No saved place called \"%s\". /omw place list shows them."):format(arg)) return end
        ns.Print(("Removed \"%s\"."):format(name))
    elseif sub == "list" or sub == "" then
        local mine = Mine()
        if #mine == 0 then
            ns.Print("No saved places. /omw place add <name> saves the spot you're standing on.")
            return
        end
        ns.Print("Your saved places:")
        for _, p in ipairs(mine) do
            ns.Print("  " .. tostring(p.name) .. ((p.c and IsNum(p.n)) and ("  (" .. ZoneOf(p.c, p.n, p.w) .. ")") or ""))
        end
    else
        ns.Print("/omw place add <name>, /omw place remove <name> or /omw place list.")
    end
end

-- /omw entrances | entrances forget <name>
function E.Command(rest)
    local sub, arg = strtrim(rest or ""):match("^(%S*)%s*(.-)$")
    sub, arg = strlower(sub or ""), strlower(strtrim(arg or ""))
    local L = Learned()
    if sub == "forget" then
        for map, l in pairs(L) do
            if type(l) == "table" and strlower(InstName(map, l.name)) == arg then
                L[map] = nil
                E.Changed()
                ns.Print(("Forgot the way into %s."):format(InstName(map, l.name)))
                return
            end
        end
        ns.Print("No learned entrance by that name. /omw entrances lists them.")
        return
    end
    local n = 0
    for _ in ipairs(ns.instanceSpots or {}) do n = n + 1 end
    ns.Print(("Dungeon and raid entrances: %d from OnMyWay GPS's data."):format(n))
    local any = false
    for map, l in pairs(L) do
        if type(l) == "table" then
            if not any then ns.Print("Learned when you went in:") any = true end
            ns.Print("  " .. InstName(map, l.name) .. ((l.c and IsNum(l.n)) and ("  (" .. ZoneOf(l.c, l.n, l.w) .. ")") or ""))
        end
    end
    if not any then ns.Print("None learned yet: go into a dungeon or raid through its door and it's saved.") end
    local db = ReadQuestDb()
    if db then
        local k = 0
        for _ in pairs(db) do k = k + 1 end
        ns.Print(("From a quest database add-on: %d."):format(k))
    end
end
