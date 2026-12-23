local ADDON, ns = ...

-- Routing from the map and quest log that already exist (Blizzard's quest log
-- inside OpenMap's map). No panel of our own:
--   * click a quest in the quest log or on the map -> a "Route" bar appears
--   * double-click a quest in the quest log        -> routes straight away
--   * double-click an empty spot on the map        -> bar offers a route there
--   * a Route button sits next to Back in the quest details
--   * double-click the minimap                  -> the same popup, to route there
--     (Options: "Route from the minimap" turns this off)
local bar, barTarget, barTimer

function ns.HideRouteBar()
    if barTimer then
        barTimer:Cancel()
        barTimer = nil
    end
    if bar then bar:Hide() end
    if ns.SetPreview then ns.SetPreview(nil) end
end

-- "Adding stops" mode: after Add stop in the popup, every double-click on the map adds a stop
-- straight away (no popup) until Done, Escape or closing the map.
local modeBar
local function EndAddMode()
    ns.addMode = false
    ns.stopPopupMoved = nil
    if ns.HideStopPopup then ns.HideStopPopup() end
    if modeBar and modeBar:IsShown() then modeBar:Hide() end
end
ns.EndAddMode = EndAddMode
local function StartAddMode()
    if not modeBar then
        modeBar = CreateFrame("Frame", "OpenMapNavKitAddMode", WorldMapFrame, "BackdropTemplate")
        modeBar:SetSize(360, 40)
        -- (along the bottom of the map, so it never covers the zone name at the top)
        modeBar:SetPoint("BOTTOM", WorldMapFrame.ScrollContainer or WorldMapFrame, "BOTTOM", 0, 14)
        modeBar:SetFrameStrata("FULLSCREEN_DIALOG")
        modeBar:EnableMouse(true)
        modeBar:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        modeBar.text = modeBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        modeBar.text:SetPoint("LEFT", 14, 0)
        modeBar.text:SetText("Adding Stops: Double-Click the Map")
        local done = CreateFrame("Button", nil, modeBar, "UIPanelButtonTemplate")
        done:SetSize(70, 22)
        done:SetPoint("RIGHT", -10, 0)
        done:SetText("Done")
        done:SetScript("OnClick", EndAddMode)
        modeBar:SetScript("OnHide", function() ns.addMode = false end)
        -- (Escape ends it first, before it closes the map)
        if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitAddMode") end
        if ns.HookWindowAlpha then ns.HookWindowAlpha() end
    end
    ns.addMode = true
    modeBar:Show()
end

-- A popup beside a stop on the map:
--   "adding" (after each stop in adding-stops mode): Done / Remove / Cancel trip
--   "stop"   (double-click a stop that's already there): Remove stop / Close
local sp, spInfo
local function HideStopPopup() if sp then sp:Hide() end end
ns.HideStopPopup = HideStopPopup
local function BuildStopPopup()
    sp = CreateFrame("Frame", "OpenMapNavKitStopPopup", UIParent, "BackdropTemplate")
    sp:SetFrameStrata("FULLSCREEN_DIALOG")
    sp:SetClampedToScreen(true)
    sp:EnableMouse(true)
    -- (drag it out of the way; it then stays where you put it until adding stops ends)
    sp:SetMovable(true)
    sp:RegisterForDrag("LeftButton")
    sp:SetScript("OnDragStart", sp.StartMoving)
    sp:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        ns.stopPopupMoved = true
    end)
    sp:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    sp.text = sp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    sp.text:SetPoint("TOP", 0, -10)
    sp.text:SetWidth(132)
    sp.text:SetMaxLines(4)
    sp.btns = {}
    for i = 1, 3 do
        local b = CreateFrame("Button", nil, sp, "UIPanelButtonTemplate")
        b:SetSize(130, 22)
        b:SetPoint("TOP", 0, -30 - (i - 1) * 24)
        sp.btns[i] = b
    end
    if WorldMapFrame then WorldMapFrame:HookScript("OnHide", HideStopPopup) end
    sp:Hide()
    if ns.HookWindowAlpha then ns.HookWindowAlpha() end
end
-- "Did you mean...": a spot clicked where levels are stacked (a city under the ground, a building's
-- floors) lists the levels there to pick from, then goes on with the one picked (`go(spot)`).
-- One level (or none known): straight on.
local lp
function ns.HideLevelPick() if lp and lp:IsShown() then lp:Hide() end end
local function LevelName(o, spot)
    -- (a floor of a building: "Gallows' End Tavern (Ground Floor)", "... (Upstairs)"; Floors.lua)
    if o.label then return o.label end
    if o.ground and o.pick == "open" then
        -- the open ground over a city below (Tirisfal's over Undercity): named after the zone it's on
        return ("Open Ground%s"):format(o.zone and (", " .. o.zone) or "")
    end
    if o.ground then
        local z = GetZoneText and GetZoneText() or ""
        local m = ns.MapName and ns.MapName(spot.mapID)
        return ("Ground Level%s"):format((m or z) ~= "" and (", " .. (m or z)) or "")
    end
    local nm = o.area ~= "" and o.area or nil
    if not nm and o.map and ns.MapName then nm = ns.MapName(o.map) end
    return nm or "A level here"
end
-- Why a double-click did nothing: said in chat, and kept for /omw probe map (ns.clickWhy)
local function Nothing(why, spot)
    local where = spot and spot.mapID and spot.x and ns.MapName
        and (" at %s %.1f, %.1f"):format(tostring(ns.MapName(spot.mapID)), spot.x * 100, spot.y * 100) or ""
    local text = (ns.clicking and "That double-click did nothing%s: %s" or "Nothing to pick%s: %s"):format(where, why)
    ns.clickWhy = { text = text, t = GetTime() }
    ns.Problem(text)
end
local NO_WAY = "Collision Routes knows no way to walk there."

local function PickLevel(spot, go, title, hereZ)
    local levels
    if spot and (spot.point or spot.iconLevels) and spot.mapID and ns.Nav and ns.Nav.World and ns.Floors and ns.Floors.SpotLevels then
        local c, n, w = ns.Nav.World(spot.mapID, spot.x, spot.y)
        -- (batch Q: one list for the popup, Pick Level and the level strip, Floors.lua SpotLevels; for a stop
        -- or an icon not the open ground a long way round)
        local stop = spot.nearLevels or spot.iconLevels
        levels = c and ns.Floors.SpotLevels(c, n, w, spot.mapID, spot.x, spot.y, stop, stop) or nil
        if stop then
            for i = #(levels or {}), 1, -1 do if levels[i].outside or levels[i].surface then table.remove(levels, i) end end
        end
    end
    -- (an icon keeps its own name: the level picked goes in levelLabel)
    local function Named(label)
        spot.levelLabel = label
        if not spot.iconLevels then spot.name = ("Map point, %s\n%s"):format(label, ns.Coords(spot.x, spot.y)) end
    end
    -- (Collision Routes on: a place nobody can get to at all, such as the Ruins of Lordaeron's
    -- walled outer yard, can't be picked: its levels are left out, and with none left a line in
    -- chat says so)
    local WG = ns.WalkGrid
    if spot and spot.mapID and WG and WG.On() and ns.Nav and ns.Nav.World then
        local c, n, w = ns.Nav.World(spot.mapID, spot.x, spot.y)
        if c and n and WG.Has(c) then
            if levels and #levels > 0 then
                local keep = {}
                for _, o in ipairs(levels) do
                    local ox, oy = n, w
                    if o.surface and o.x then ox, oy = o.x, o.y end
                    if WG.Reachable(c, ox, oy, (not o.ground) and o.z or nil) ~= false then keep[#keep + 1] = o end
                end
                if #keep == 0 then
                    if lp and lp:IsShown() then lp:Hide() end
                    Nothing(NO_WAY, spot)
                    return
                end
                if #keep == 1 and #levels >= 2 then
                    -- (one level left: it's the one meant)
                    local o = keep[1]
                    if lp and lp:IsShown() then lp:Hide() end
                    if o.surface and o.x then
                        local mx, my = ns.Nav.MapPos(spot.mapID, c, o.x, o.y)
                        if mx then spot.x, spot.y = mx, my end
                    end
                    spot.below = o.pick or o.z
                    Named(LevelName(o, spot))
                    return go(spot)
                end
                levels = keep
            elseif WG.Reachable(c, n, w, nil) == false then
                if lp and lp:IsShown() then lp:Hide() end
                Nothing(NO_WAY, spot)
                return
            end
        end
    end
    if not (levels and #levels >= 2) then
        -- (one level here: straight on, and an older picker still up is no longer about this spot)
        if lp and lp:IsShown() then lp:Hide() end
        -- (batch D: a named street, such as Orgrimmar's "Valley of Strength, Orgrimmar", names the
        -- stop instead of the map that was clicked: Durotar, Kalimdor)
        local o = levels and levels[1]
        -- (batch O) a bridge deck with only water under it: the deck, by its height
        if o and o.bridge and o.z and spot then spot.below = o.z end
        -- (batch T) the other level here has no way to it (a cliff top): this one, not the one left out
        if o and levels.cut and spot then spot.below = o.pick or o.z end
        if o and (o.street or o.bridge) and o.label and spot then spot.levelLabel = o.label end
        -- (batch P) named after its area and zone ("Valley of Strength, Orgrimmar", "Razor Hill, Durotar"), or a
        -- building floor's own name in place of the area; a city found under the map keeps the city's name
        if spot and spot.point and spot.below ~= true then
            spot.placeLabel = spot.levelLabel or (o and o.label and not (o.ground or o.outside or o.surface) and o.label) or nil
            spot.name = ns.PointName(spot.mapID, spot.x, spot.y, spot.placeLabel)
        end
        return go(spot)
    end
    -- the Route Here / Add Stop popup belongs to a spot with one level; the picker comes first
    if ns.HideRouteBar then ns.HideRouteBar() end
    -- the zone the open ground is on
    local c, n, w = ns.Nav.World(spot.mapID, spot.x, spot.y)
    for i, o in ipairs(levels) do
        if o.ground and o.pick == "open" and ns.MapFromWorld and ns.MapName then
            local zm = ns.MapFromWorld(c, n, w)
            o.zone = zm and zm ~= spot.mapID and ns.MapName(zm) or nil
        end
    end
    -- the floors (not the ground or a surface beside the spot) named top, middle, bottom, each with
    -- how far under the top one it is: Undercity has three here, and they all used to say "lower"
    local floorZ = {}
    for _, o in ipairs(levels) do
        if not (o.ground or o.surface) and o.z then floorZ[#floorZ + 1] = o.z end
    end
    table.sort(floorZ, function(a, b) return a > b end)
    local function FloorNote(o)
        -- (under the ground, wherever it is: a crypt's only floor used to say "top")
        if o.under then return o.under == true and "underground" or ("underground, %s down"):format(ns.FmtDist(o.under)) end
        local nf = #floorZ
        if not o.z or nf == 0 then return "lower" end
        local k = 1
        for _, z in ipairs(floorZ) do if z > o.z + 0.5 then k = k + 1 end end
        if k == 1 then return "top" end
        local down = math.floor(floorZ[1] - o.z + 0.5)
        local name = k >= nf and "bottom" or (nf == 3 and "middle") or ("level %d of %d"):format(k, nf)
        return ("%s, %s down"):format(name, ns.FmtDist(down))
    end
    if not lp then
        lp = CreateFrame("Frame", "OpenMapNavKitLevelPick", UIParent, "BackdropTemplate")
        lp:SetFrameStrata("FULLSCREEN_DIALOG")
        lp:SetClampedToScreen(true)
        lp:EnableMouse(true)
        lp:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 16,
            insets = { left = 4, right = 4, top = 4, bottom = 4 },
        })
        lp.text = lp:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        lp.text:SetPoint("TOP", 0, -10)
        lp.text:SetText("Did You Mean...")
        lp.navTitle = lp.text
        C_Timer.After(0, function()
            if ns.FitOnShow then pcall(ns.FitOnShow) end
            if ns.HookWindowAlpha then pcall(ns.HookWindowAlpha) end
        end)
        lp.btns = {}
        tinsert(UISpecialFrames, "OpenMapNavKitLevelPick")
        if WorldMapFrame then WorldMapFrame:HookScript("OnHide", function() if lp.onMap then lp:Hide() end end) end
    end
    lp.text:SetText(title or "Did You Mean...")
    -- (opened by itself for a person with no height known: say why. Not for map points or objects)
    local person = spot.iconLevels and (type(spot.npc) == "number" or spot.npcName ~= nil)
    if not lp.note then
        lp.note = lp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        lp.note:SetPoint("TOP", 0, -28)
        lp.note:SetText("Their level isn't known yet.")
    end
    lp.note:SetShown(person and true or false)
    local head = person and 46 or 30     -- (where the buttons start)
    -- (saving where you stand: the level that matches your height is marked, any can be picked)
    local hereO = hereZ and ns.Entrances and ns.Entrances.NearestLevel and ns.Entrances.NearestLevel(levels, hereZ)
    local W = 230
    -- (two entries that would read the same also say how far apart they are)
    local function Note(o)
        if o.surface then return ("surface, %s away"):format(ns.FmtDist((o.dist or 0) + 0.5)) end
        if o.label then return o.under and not o.label:find("Basement", 1, true) and FloorNote(o) or nil end
        if o.ground then return o.outside and "outside" or nil end
        return FloorNote(o)
    end
    local texts, topOf = {}, {}
    for _, o in ipairs(levels) do
        local k = LevelName(o, spot) .. "/" .. tostring(Note(o))
        texts[k] = (texts[k] or 0) + 1
        if o.z and (not topOf[k] or o.z > topOf[k]) then topOf[k] = o.z end
    end
    for i, o in ipairs(levels) do
        local b = lp.btns[i]
        if not b then
            b = CreateFrame("Button", nil, lp, "UIPanelButtonTemplate")
            b:SetSize(W - 20, 22)
            b.navFixed = true
            lp.btns[i] = b
            if ns.StyleButton then ns.StyleButton(b) end
        end
        b:ClearAllPoints()
        b:SetPoint("TOP", 0, -head - (i - 1) * 24)
        local label = LevelName(o, spot)
        local note = Note(o)
        local k = label .. "/" .. tostring(note)
        if texts[k] > 1 and o.z then
            local down = math.floor(topOf[k] - o.z + 0.5)
            local more = down > 0 and ("%s lower"):format(ns.FmtDist(down)) or "upper"
            note = note and (note .. ", " .. more) or more
        end
        if o == hereO then
            note = note and (note .. ", you are here") or "you are here"
        end
        b:SetText(note and ("%s  |cffaaaaaa(%s)|r"):format(label, note) or label)
        b:SetScript("OnClick", function()
            lp:Hide()
            if o.surface then
                -- the map's own surface beside the spot (the Ruins of Lordaeron over Undercity):
                -- the stop moves there, on that floor
                local mx, my = ns.Nav.MapPos(spot.mapID, c, o.x, o.y)
                if mx then spot.x, spot.y = mx, my end
            end
            spot.below = o.pick or o.z
            Named(label)
            go(spot)
        end)
        b:Show()
    end
    local nb = #levels + 1
    local cancel = lp.btns[nb]
    if not cancel then
        cancel = CreateFrame("Button", nil, lp, "UIPanelButtonTemplate")
        cancel:SetSize(W - 20, 22)
        cancel.navFixed = true
        lp.btns[nb] = cancel
        if ns.StyleButton then ns.StyleButton(cancel) end
    end
    cancel:ClearAllPoints()
    cancel:SetPoint("TOP", 0, -head - (nb - 1) * 24)
    cancel:SetText("Cancel")
    cancel:SetScript("OnClick", function() lp:Hide() end)
    cancel:Show()
    for i = nb + 1, #lp.btns do lp.btns[i]:Hide() end
    -- as wide as the longest name (a long place name used to run out of its button)
    local need = lp.text:GetStringWidth() + 30
    if person then need = math.max(need, lp.note:GetStringWidth() + 30) end
    for i = 1, nb do
        local fs = lp.btns[i]:GetFontString()
        if fs then
            fs:SetWidth(0)          -- (unconstrained, so the width read is the text's own)
            need = math.max(need, fs:GetStringWidth() + 46)
        end
    end
    local scr = UIParent:GetWidth() or 1024
    W = math.min(math.max(W, need), math.max(W, scr * 0.6))
    for i = 1, nb do
        lp.btns[i]:SetWidth(W - 20)
        local fs = lp.btns[i]:GetFontString()
        if fs then fs:SetWidth(W - 30) end
    end
    lp:SetSize(W, head + 10 + nb * 24)
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    lp:ClearAllPoints()
    lp:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s + 12, y / s + 12)
    lp.onMap = WorldMapFrame and WorldMapFrame:IsShown()
    lp:Show()
    if ns.ApplyWindowStyle then pcall(ns.ApplyWindowStyle) end
end

ns.PickLevel = PickLevel
ns.LevelName = LevelName
-- (batch Q) An icon (a book, a quest's person, a mailbox) where floors are stacked and nothing says which one it
-- is on: the same popup first, then the Route Here / Add Stop one. Otherwise straight on, as before.
local function IconPick(spot, go)
    local FL, Nav = ns.Floors, ns.Nav
    if FL and FL.ForStop and FL.StopLevels and Nav and Nav.World and spot and spot.mapID and not spot.area and spot.below == nil then
        local c, n, w = Nav.World(spot.mapID, spot.x, spot.y)
        local how
        if c then how = select(2, FL.ForStop(c, n, w, spot.mapID, spot.x, spot.y, true, nil, spot.npc)) end
        if how == "guess" and FL.StopLevels(c, n, w, nil, spot.mapID, spot.x, spot.y) then
            spot.iconLevels = true
            return PickLevel(spot, go, "Which Level?")
        end
    end
    if ns.HideLevelPick then ns.HideLevelPick() end
    return go(spot)
end
ns.IconPick = IconPick
-- the name an icon's popup shows, with the level picked under it
local function IconName(spot)
    return spot.levelLabel and spot.name and (spot.name .. "\n" .. spot.levelLabel) or spot.name
end

-- remove stop i of the planned list or of the running route (Undo in the Trip window puts it back)
local function RemoveAt(kind, i)
    if ns.RemoveWithUndo then
        ns.RemoveWithUndo(kind, i)
    elseif kind == "plan" then
        ns.RemoveStop(i)
    elseif ns.Nav then
        ns.Nav.RemoveStop(i)
    end
    if ns.ShowTripWindow then ns.ShowTripWindow() end
end

-- Where a spot on the world map is on the screen (UIParent units), kept inside the part of the map
-- you can see; nil when the world map isn't open.
local function ScreenPoint(t)
    if not ns.CanvasPoint then return nil end
    local canvas, x, y = ns.CanvasPoint(t)
    if not (canvas and x and y) then return nil end
    local l, tp = canvas:GetLeft(), canvas:GetTop()
    if not (l and tp) then return nil end
    local es, us = canvas:GetEffectiveScale(), UIParent:GetEffectiveScale()
    local sx, sy = (l + x) * es / us, (tp + y) * es / us
    local sc = WorldMapFrame.ScrollContainer
    if sc and sc:GetLeft() then
        local ss = sc:GetEffectiveScale() / us
        sx = math.max(sc:GetLeft() * ss + 10, math.min(sx, sc:GetRight() * ss - 10))
        sy = math.max(sc:GetBottom() * ss + 10, math.min(sy, sc:GetTop() * ss - 10))
    end
    return sx, sy
end
local function ShowStopPopup(kind, t, actions, text)
    if not sp then BuildStopPopup() end
    sp.text:SetText(text or t.name or "")
    for i, b in ipairs(sp.btns) do
        local a = actions[i]
        if a then
            b:SetText(a[1])
            b:SetScript("OnClick", function() HideStopPopup(); a[2]() end)
            b:Show()
        else
            b:Hide()
        end
    end
    local th = math.max(12, sp.text:GetStringHeight() or 12)
    for i, b in ipairs(sp.btns) do
        b:ClearAllPoints()
        b:SetPoint("TOP", 0, -16 - th - (i - 1) * 24)
    end
    sp:SetSize(150, 26 + th + #actions * 24)
    if ns.stopPopupMoved and ns.addMode and sp:IsShown() then return end     -- (you moved it: it stays)
    if ns.stopPopupMoved and ns.addMode and sp:GetLeft() then sp:Show() return end
    sp:ClearAllPoints()
    local sx, sy = ScreenPoint(t)
    if sx then
        -- right beside the stop's marker (a little to its right, so the marker stays visible)
        sp:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", sx / sp:GetEffectiveScale() * UIParent:GetEffectiveScale() + 16,
            sy / sp:GetEffectiveScale() * UIParent:GetEffectiveScale() + 10)
    else
        local sc = UIParent:GetEffectiveScale()
        local cx, cy = GetCursorPosition()
        sp:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / sc + 14, cy / sc + 14)
    end
    sp:Show()
end

-- in adding-stops mode: the popup at the stop just added
local function AfterAdd(t)
    ns.stopPopupMoved = nil          -- (a drag moves the popup for one stop; the next one is beside its marker again)
    local kind = (ns.Nav and ns.Nav.Route()) and "trip" or "plan"
    local list = kind == "trip" and ns.Nav.Route().stops or ns.stops
    -- the stop just added: a running trip in best order puts it anywhere in the list, so find it by
    -- its spot rather than taking the last one
    local mine, num, at = 0, nil, nil
    for _, st in ipairs(list) do
        if not st.auto then
            mine = mine + 1
            if st.mapID == t.mapID and math.abs(st.x - t.x) < 1e-6 and math.abs(st.y - t.y) < 1e-6 then num, at = mine, st end
        end
    end
    ShowStopPopup(kind, at or t, {
        { "Done", function()
            if ns.EndAddMode then ns.EndAddMode() end
            if kind == "plan" and #ns.stops > 0 then ns.GoStops() end
        end },
        { "Remove", function()
            -- (this stop, wherever it is in the list now)
            local k2 = (ns.Nav and ns.Nav.Route()) and "trip" or "plan"
            local l2 = k2 == "trip" and ns.Nav.Route().stops or ns.stops
            for i = #l2, 1, -1 do
                local st = l2[i]
                if not st.auto and st.mapID == t.mapID and math.abs(st.x - t.x) < 1e-6 and math.abs(st.y - t.y) < 1e-6 then
                    RemoveAt(k2, i)
                    return
                end
            end
        end },
        { "Cancel Trip", function()
            if ns.EndAddMode then ns.EndAddMode() end
            ns.ClearRoute()
        end },
    }, ("Stop %d added"):format(num or mine))
end
local function AddInMode(t)
    if ns.GhostStop() then return end
    ns.AddStopSmart(t)
    AfterAdd(t)
end

-- A small popup right at the cursor: Route here / Add stop / Dismiss (map, minimap and quest clicks).
local function BuildBar()
    bar = CreateFrame("Frame", "OpenMapNavKitRouteBar", UIParent, "BackdropTemplate")
    bar:SetSize(150, 136)
    bar:SetFrameStrata("FULLSCREEN_DIALOG")
    bar:SetClampedToScreen(true)
    bar:EnableMouse(true)
    bar:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    bar.text:SetPoint("TOP", 0, -10)
    bar.text:SetWidth(132)
    bar.text:SetMaxLines(4)
    local function Btn(label, y, fn)
        local b = CreateFrame("Button", nil, bar, "UIPanelButtonTemplate")
        b:SetSize(130, 22)
        b:SetPoint("TOP", 0, y)
        b:SetText(label)
        b:SetScript("OnClick", function()
            local t = barTarget
            ns.HideRouteBar()
            if t and fn then fn(t) end
        end)
        return b
    end
    bar.go = Btn("Route Here", -38, function(t) ns.RouteTo(t) end)
    bar.add = Btn("Add Stop", -62, function(t)
        if ns.GhostStop() then return end
        if bar.onMap and WorldMapFrame:IsShown() then
            StartAddMode()
            AddInMode(t)
        else
            ns.AddStopSmart(t)
        end
    end)
    bar.add:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Add Stop")
        GameTooltip:AddLine(ns.Nav and ns.Nav.Route() and "Click: add this to the end of the route you're on."
            or "Click: add this to your planned stops.", 1, 1, 1, true)
        GameTooltip:AddLine("Then every double-click on the map adds another stop, until Done.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    bar.add:SetScript("OnLeave", function() GameTooltip:Hide() end)
    bar.save = Btn("Save Place", -86, function(t)
        -- (asks for a name, at the cursor; the default is the spot's own name or its map)
        local def = (t.name and t.name ~= "that spot" and not t.name:find("\n", 1, true)) and t.name or ns.MapName(t.mapID)
        ns.AskName("Name This Place", def, function(name)
            local how, why = ns.Entrances.SaveSpot(t, name)
            if not how then return nil, why end
            ns.Print(("%s \"%s\"%s. Search > My Places lists your saved places."):format(how == "moved" and "Moved" or "Saved", name,
                t.levelLabel and (", " .. t.levelLabel) or ""))
            if ns.RefreshSearch then ns.RefreshSearch() end
            return true
        end)
    end)
    bar.no = Btn("Dismiss", -110)
    if WorldMapFrame then WorldMapFrame:HookScript("OnHide", function() if bar.onMap then ns.HideRouteBar() end end) end
    bar:Hide()
end

-- onMap: hide it again when the world map closes (not for the minimap popup)
local function ShowBar(target, text, onMap)
    if not bar then return end
    barTarget = target
    bar.onMap = onMap ~= false
    bar.text:SetText(text)
    bar.go:SetShown(target ~= nil)
    bar.add:SetShown(target ~= nil)
    bar.save:SetShown(target ~= nil and target.mapID ~= nil and ns.Entrances ~= nil)
    -- (the buttons go under the text, however many lines it takes: name, then coordinates)
    local th = math.max(12, bar.text:GetStringHeight() or 12)
    local y = -16 - th
    bar.go:ClearAllPoints(); bar.go:SetPoint("TOP", 0, y)
    bar.add:ClearAllPoints(); bar.add:SetPoint("TOP", 0, y - 24)
    local canSave = bar.save:IsShown()
    bar.save:ClearAllPoints(); bar.save:SetPoint("TOP", 0, y - 48)
    bar.no:ClearAllPoints()
    bar.no:SetPoint("TOP", 0, target and (y - (canSave and 72 or 48)) or y)
    bar:SetHeight((target and (canSave and 96 or 72) or 24) + 26 + th)
    if ns.SetPreview and bar.onMap then ns.SetPreview(target) end
    -- right at the cursor (a little to its right so the spot stays visible); clamped to the screen
    local sc = UIParent:GetEffectiveScale()
    local cx, cy = GetCursorPosition()
    bar:ClearAllPoints()
    bar:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", cx / sc + 14, cy / sc + 14)
    bar:Show()
    if barTimer then barTimer:Cancel() end
    barTimer = C_Timer.NewTimer(15, function()
        barTimer = nil
        ns.HideRouteBar()
    end)
end

-- A quest was clicked (in the log or on the map): the game super-tracks it.
local function OnSuperTrackChanged()
    if not (WorldMapFrame and WorldMapFrame:IsShown()) then return end
    local questID = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID
        and C_SuperTrack.GetSuperTrackedQuestID()
    if not questID or questID == 0 then return end
    local target = ns.Dest.ForQuest(questID)
    if target then
        ShowBar(target, target.name)
    else
        ShowBar(nil, "No known location for that quest.")
    end
end

-- Double-click on an empty part of the map.
-- Do what a double-click asks for; an error, or no popup at the end of it, is said in chat instead of
-- looking like a dead spot. fn returns true when it's done without a popup (a stop removed, a reason given).
local function RunClick(fn, ...)
    ns.clicking, ns.clickWhy = true, nil
    local ok, res = pcall(fn, ...)
    if not ok then
        Nothing("the add-on ran into an error (" .. tostring(res) .. ").")
    elseif not (res or ns.clickWhy or ns.addMode or (bar and bar:IsShown()) or (lp and lp:IsShown())) then
        Nothing("the popup didn't open.")
    end
    ns.clicking = nil
    if not ok and geterrorhandler then geterrorhandler()(res) end
end

local lastUp, lastX, lastY = 0, 0, 0
-- (batch 51) The icon under the first click, looked at as the button goes down: many an add-on's icon
-- opens a menu or window on that click, or goes away, and the second click never reaches it.
local pressIcon, firstIcon
local function MapDouble(covered)
    -- a stop that's already there: it goes straight away (Undo in the Trip window)
    local kind, idx, st
    if ns.StopAtCursor then kind, idx, st = ns.StopAtCursor() end
    if kind and idx and st then
        ns.HideRouteBar()
        HideStopPopup()
        RemoveAt(kind, idx)
        return true
    end
    local marker = not covered and ns.Dest.AtMarker() or firstIcon
    local spot = marker or ns.Dest.AtCursor()
    if marker then
        -- an icon (an inn, a flight master, a quest, a mailbox...) is its own answer: the popup for
        -- where it is. (batch Q) Its level is asked first when it isn't known (IconPick)
        IconPick(spot, function(spot)
            if ns.addMode then AddInMode(spot) else ShowBar(spot, IconName(spot)) end
        end)
    elseif spot then
        PickLevel(spot, function(spot)
            if ns.addMode then
                AddInMode(spot)
            elseif spot.name and (not spot.point or spot.below) and spot.name ~= "that spot" then
                ShowBar(spot, spot.name)
            else
                ShowBar(spot, ("%s\n%s"):format(ns.PlaceName(spot.mapID, spot.x, spot.y, spot.placeLabel)
                    or ns.MapName(spot.mapID), ns.Coords(spot.x, spot.y)))
            end
        end)
    else
        Nothing("no map position could be read there.")
    end
end
-- `covered`: something that isn't ours lies over the map by now. Only a double-click begun on an
-- icon goes on then.
local function OnMapMouseUp(button, covered)
    if button ~= "LeftButton" then return end
    if covered and not (firstIcon or pressIcon) then lastUp = 0 return end
    local now, cx, cy = GetTime(), GetCursorPosition()
    if now - lastUp < 0.35 and math.abs(cx - lastX) < 6 and math.abs(cy - lastY) < 6 then
        lastUp = 0
        RunClick(MapDouble, covered)
    else
        lastUp, lastX, lastY = now, cx, cy
        firstIcon = pressIcon
    end
end

-- Double-click on a quest in the quest log.
local lastQuest, lastClick = nil, 0
local function HookQuestLog()
    if type(QuestMapLogTitleButton_OnClick) ~= "function" then return false end
    hooksecurefunc("QuestMapLogTitleButton_OnClick", function(self, button)
        if button ~= "LeftButton" or IsShiftKeyDown() or IsControlKeyDown() then return end
        local questID = self and self.questID
        if not questID then return end
        local now = GetTime()
        if lastQuest == questID and now - lastClick < 0.4 then
            lastQuest = nil
            local target = ns.Dest.ForQuest(questID)
            if target and ns.WalkGrid and ns.WalkGrid.Unreachable(target) then ns.Problem("No way to that quest's spot: it's walled in on every side.") elseif target then ns.RouteTo(target) else ns.Problem("No known location for that quest.") end
        else
            lastQuest, lastClick = questID, now
        end
    end)
    return true
end

-- A Route button next to Back in the quest details.
local function AddDetailsButton()
    local d = QuestMapFrame and QuestMapFrame.DetailsFrame
    local back = d and d.BackButton
    if not back then return false end
    local b = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    b:SetSize(80, 22)
    b:SetText("Route")
    b:SetPoint("LEFT", back, "RIGHT", 6, 0)
    b:SetScript("OnClick", function()
        local questID = d.questID
        if not questID and QuestMapFrame.GetDetailQuestID then questID = QuestMapFrame:GetDetailQuestID() end
        if not questID and C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID then
            questID = C_SuperTrack.GetSuperTrackedQuestID()
        end
        if not questID or questID == 0 then
            ns.Problem("Couldn't tell which quest that is.")
            return
        end
        local target = ns.Dest.ForQuest(questID)
        if target and ns.WalkGrid and ns.WalkGrid.Unreachable(target) then ns.Problem("No way to that quest's spot: it's walled in on every side.") elseif target then ns.RouteTo(target) else ns.Problem("No known location for that quest.") end
    end)
    return true
end

local hooked = {}
local function EnsureHooks()
    if not hooked.log then hooked.log = HookQuestLog() end
    if not hooked.details then
        local ok, res = pcall(AddDetailsButton)
        hooked.details = ok and res
    end
end

-- Double-click on the minimap: the same popup, at the cursor.
local function MiniRouting() return not (ns.db and ns.db.miniRouting == false) end
local function MinimapPopup()
    local spot = ns.MinimapSpot and ns.MinimapSpot()
    if not spot then
        Nothing("no position could be read on the minimap there.")
        return
    end
    -- on an icon (a mailbox, a quest giver...): its own name, from its tooltip
    local focus = (GetMouseFoci and GetMouseFoci()[1]) or (GetMouseFocus and GetMouseFocus())
    -- a saved place's marker: that place exactly, on its level
    if type(focus) == "table" and focus.navPlace and ns.Dest and ns.Dest.ForEntry then
        local t = ns.Dest.ForEntry(focus.navPlace)
        if t then
            t.name, t.icon = focus.navPlace.name, true
            if ns.HideLevelPick then ns.HideLevelPick() end
            if ns.addMode then AddInMode(t) return end
            return ShowBar(t, t.name, false)
        end
    end
    -- (batch N) someone standing at the icon whose name is in its tooltip: a person to talk to. And as on the world
    -- map, the quest the icon is for says who (Thatog, new to Forever, still had to have their level picked)
    local D = ns.Dest
    local tip = GameTooltip and GameTooltip:IsShown() and D and D.TipLines and D.TipLines() or {}
    local owner = tip[1] and GameTooltip:GetOwner() or nil
    if focus and focus ~= Minimap and D and D.IconIds then
        local qid, person = D.IconIds(focus)
        -- (a copy's tooltip is the icon's own: OpenMap's minimap)
        local own = owner and (owner == focus or type(focus.item) == "table" and owner == focus.item.from)
        if own then spot.name, spot.icon = tip[1], true end
        if qid and C_QuestLog and C_QuestLog.GetTitleForQuestID then
            local title = C_QuestLog.GetTitleForQuestID(qid)
            if title then spot.name, spot.icon, spot.questID = title, true, qid end
        end
        if person and own then spot.npc, spot.npcName = person, tip[1] end
        if spot.icon then D.PersonAt(spot, own and tip or nil) end
    elseif focus == Minimap and owner == Minimap and D and D.PersonAt then
        -- (the game's own marks are part of the minimap: only its tooltip says who)
        D.PersonAt(spot, tip)
        if spot.npc then spot.name, spot.icon = spot.npcName or tip[1], true end
    end
    local function Go(spot)
        if ns.addMode then AddInMode(spot) return end
        ShowBar(spot, (spot.iconLevels and IconName(spot) or spot.name) or ns.Coords(spot.x, spot.y), false)
    end
    -- (an icon is its own answer: it goes to where the icon is; its level is asked when it isn't known)
    if spot.icon then return IconPick(spot, Go) end
    PickLevel(spot, Go)
end

-- Double-click a stop marker on the minimap: it goes, as on the world map (Undo in the Trip window).
-- Double-click anywhere else: Route here / Add stop.
-- (heard for every click: icons on the minimap from the game or other add-ons take the click
-- themselves, so a click on the mailbox never reached the minimap's own handler)
local function OnMinimap()
    if not (Minimap and Minimap:IsVisible()) then return false end
    local w, sc = Minimap:GetWidth(), Minimap:GetEffectiveScale()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    if not (w and w > 0 and sc and mx and cx) then return false end
    local dx, dy = cx / sc - mx, cy / sc - my
    -- (the area the minimap shows: past the game's own zooms a minimap add-on paints a bigger one)
    local half, ox, oy = w / 2, 0, 0
    if ns.MiniView then
        local ok, r, a, b = pcall(ns.MiniView, w)
        if ok and type(r) == "number" and type(a) == "number" and type(b) == "number" then half, ox, oy = r + 4, a, b end
    end
    dx, dy = dx - ox, dy - oy
    if dx * dx + dy * dy > half ^ 2 then return false end
    -- (not through one of NavKit's own windows or buttons in front of it)
    local focus = (GetMouseFoci and GetMouseFoci()[1]) or (GetMouseFocus and GetMouseFocus())
    local f, depth = focus, 0
    while f and depth < 8 do
        if f == Minimap then return true end
        local n = f.GetName and f:GetName()
        if n and n:find("^OpenMapNavKit") then return false end
        f = f.GetParent and f:GetParent() or nil
        depth = depth + 1
    end
    return true
end
local mLast, mX, mY = 0, 0, 0
local function OnMinimapLeft(_, button)
    if button ~= "LeftButton" or IsShiftKeyDown() or not OnMinimap() then return end
    local now, cx, cy = GetTime(), GetCursorPosition()
    if now - mLast < 0.4 and math.abs(cx - mX) < 6 and math.abs(cy - mY) < 6 then
        mLast = 0
        local kind, idx, st
        if ns.MiniStopAtCursor then kind, idx, st = ns.MiniStopAtCursor() end
        if kind and idx and st then
            RemoveAt(kind, idx)
        elseif MiniRouting() then
            RunClick(MinimapPopup)
        end
    else
        mLast, mX, mY = now, cx, cy
    end
end

-- A view of the whole map laid over it (OpenMap's in a fight, or with a controller): no name,
-- the map's size, and it clips what's drawn on it. A window or a panel is none of these.
local function WholeMapView(f, sc)
    if f:GetName() or not (f.DoesClipChildren and f:DoesClipChildren()) then return false end
    return math.abs(f:GetWidth() - sc:GetWidth()) < 2 and math.abs(f:GetHeight() - sc:GetHeight()) < 2
end
-- Is this frame, the one under the mouse, something on top of the world map rather than the map?
-- The map is: itself, everything drawn on its canvas (pins and icons, any add-on's), OpenMap's own
-- icons (on the map's view, not the canvas) and a view of the whole map. Anything else under the
-- mouse (OpenMap's options, a settings page, a drawing tool, another add-on's window) covers it.
local function Covers(focus)
    local map = WorldMapFrame
    local sc = map and map.ScrollContainer
    if not (sc and focus) or focus == map then return false end
    local canvas = map.GetCanvas and map:GetCanvas()
    local f, depth = focus, 0
    while f and depth < 20 do
        if f.IsForbidden and f:IsForbidden() then return true end
        if f == sc or f == canvas or (ns.Dest and ns.Dest.IsOpenMapPin(f)) then return false end
        local parent = f.GetParent and f:GetParent() or nil
        if parent == sc or parent == map then
            return not (f == canvas or WholeMapView(f, sc))
        end
        f = parent
        depth = depth + 1
    end
    return true
end
local function MouseFocus()
    return (GetMouseFoci and GetMouseFoci()[1]) or (GetMouseFocus and GetMouseFocus())
end

-- Is the mouse over a window (one of ours, the color wheel, or any other in front of the map)
-- rather than the map itself? Then a click there must not reach the map.
local OUR = { "OpenMapNavKitCard", "OpenMapNavKitRouteBar", "OpenMapNavKitButtons", "OpenMapNavKitRoute", "OpenMapNavKitTripScreen",
    "OpenMapNavKitAddMode", "OpenMapNavKitOptions", "OpenMapNavKitColorDrop", "OpenMapNavKitTravelMenu",
    "OpenMapNavKitQuestMenu", "OpenMapNavKitStopPopup", "OpenMapNavKitLevelPick", "OpenMapNavKitLearnedDrop", "ColorPickerFrame" }
-- Returns true for both; the second value says whether it's one of ours (or the color wheel). The third is
-- the name of one of ours that is there but isn't what the mouse is on (it may lie behind the map).
function ns.MouseOnOurWindow()
    local focus = MouseFocus()
    for _, name in ipairs(OUR) do
        local f = _G[name]
        if f and f:IsShown() and f:IsMouseOver() then
            local g, depth = focus, 0
            while g and depth < 20 do
                if g == f then return true, true end
                g = g.GetParent and g:GetParent() or nil
                depth = depth + 1
            end
            return true, true, name
        end
    end
    local f, depth = focus, 0
    while f and depth < 12 do
        local n = f.GetName and f:GetName()
        if n and n:find("^OpenMapNavKit") then return true, true end
        f = f.GetParent and f:GetParent() or nil
        depth = depth + 1
    end
    -- (any other window in front of the map: the frame under the mouse isn't part of the map)
    return Covers(focus)
end

-- What the frame under the mouse is: its name (or its parents'), the file that made it when the game tells,
-- and whether it can be seen at all
local function Describe(f)
    if not f then return "nothing" end
    if f.IsForbidden and f:IsForbidden() then return "a protected frame of the game" end
    local function Ask(k)
        local ok, v = pcall(function() return f[k] and f[k](f) end)
        return ok and v or nil
    end
    local name = Ask("GetName") or Ask("GetDebugName")
    name = type(name) == "string" and name ~= "" and name or tostring(Ask("GetObjectType") or "a frame")
    local src, alpha = Ask("GetSourceLocation"), Ask("GetEffectiveAlpha")
    if type(src) == "string" and src ~= "" then name = name .. ", from " .. src end
    if type(alpha) == "number" and alpha < 0.05 then name = name .. ", invisible" end
    return name
end
-- A click over the map that something else took. The second of a double-click says what took it (not again
-- within 10 s for the same one: it may be a window you're simply using).
local tUp, tX, tY, told = 0, 0, 0, {}
local function TakenClick(button, taken, behind)
    if button ~= "LeftButton" then return end
    local now, cx, cy = GetTime(), GetCursorPosition()
    local double = now - tUp < 0.35 and math.abs(cx - tX) < 6 and math.abs(cy - tY) < 6
    tUp, tX, tY = double and 0 or now, cx, cy
    if not (double and taken) then return end
    local what = behind and ("the add-on's own window " .. behind .. " is there, maybe behind the map") or (Describe(MouseFocus()) .. " is in front of the map there")
    if told[what] and now - told[what] < 10 then return end
    told[what] = now
    local ok, spot = pcall(ns.Dest.AtCursor)
    ns.clicking = true
    Nothing(what .. ".", ok and spot or nil)
    ns.clicking = nil
end

function ns.InitMapRouting()
    BuildBar()
    if Minimap then
        pcall(function()
            local mf = CreateFrame("Frame")
            mf:RegisterEvent("GLOBAL_MOUSE_UP")
            mf:SetScript("OnEvent", function(_, _, button) OnMinimapLeft(nil, button) end)
        end)
    end
    local sc = WorldMapFrame.ScrollContainer
    -- Listen for clicks anywhere so double-clicking a map icon (herb, ore, vendor...) works too.
    local global = pcall(function()
        local ev = CreateFrame("Frame")
        local pressCovered, pressOurs, pressBehind
        ev:RegisterEvent("GLOBAL_MOUSE_DOWN")
        ev:RegisterEvent("GLOBAL_MOUSE_UP")
        ev:SetScript("OnEvent", function(_, event, button)
            local over = sc and WorldMapFrame:IsShown() and sc:IsMouseOver()
            -- (looked at as the button goes down as well: a window's button can close its window
            -- before the release is heard, and the map would seem to have been clicked)
            if event == "GLOBAL_MOUSE_DOWN" then
                pressCovered, pressOurs, pressBehind = false, false, nil
                if over then pressCovered, pressOurs, pressBehind = ns.MouseOnOurWindow() end
                pressIcon = nil
                if over and not pressCovered and button == "LeftButton" then
                    local ok, icon = pcall(ns.Dest.AtMarker)
                    pressIcon = ok and icon or nil
                end
                return
            end
            if not over then return end
            -- (a click on a window also breaks off a double-click begun on the map, unless that one was
            -- on an icon: then the window may well be what the icon's first click opened, batch 51)
            local covered, ours, behind = ns.MouseOnOurWindow()
            if pressOurs or ours then
                behind = behind or pressBehind
                TakenClick(button, behind ~= nil, behind)
                lastUp = 0
                return
            end
            TakenClick(button, (pressCovered or covered) and not (firstIcon or pressIcon))
            OnMapMouseUp(button, pressCovered or covered)
        end)
    end)
    if not global and sc then sc:HookScript("OnMouseUp", function(_, button) OnMapMouseUp(button) end) end
    local ok = pcall(function()
        local ev = CreateFrame("Frame")
        ev:RegisterEvent("SUPER_TRACKING_CHANGED")
        ev:SetScript("OnEvent", OnSuperTrackChanged)
    end)
    if not ok then ns.Problem("Can't watch quest clicks on this client; right-click a quest for its menu instead.") end
    EnsureHooks()
    WorldMapFrame:HookScript("OnShow", EnsureHooks)
    -- a faint hint on the world map, and a one-time tip in chat
    pcall(function()
        local host = WorldMapFrame.ScrollContainer or WorldMapFrame
        -- (on its own little frame above the map picture: a text on WorldMapFrame itself is drawn
        -- under the map and can't be seen)
        local hf = CreateFrame("Frame", nil, host)
        hf:SetAllPoints(host)
        hf:SetFrameLevel(host:GetFrameLevel() + 30)
        hf:EnableMouse(false)
        local hint = hf:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        hint:SetPoint("BOTTOM", hf, "BOTTOM", 0, 8)
        hint:SetShadowOffset(1, -1)
        hint:SetText("Double-click the map to route there or add a stop")
        hint:SetAlpha(0.6)
        function ns.UpdateMapHint() hint:SetShown(not (ns.db and ns.db.mapHint == false)) end
        ns.UpdateMapHint()
    end)
    if ns.db and not ns.db.tipDoubleClick then
        ns.db.tipDoubleClick = true
        C_Timer.After(8, function()
            print("|cff33ff99OnMyWay GPS|r: tip - double-click a spot on the world map or the minimap to route there or add a stop. More in Options > How to Use.")
        end)
    end
end

function ns.OpenMapHelp()
    if not WorldMapFrame:IsShown() and not InCombatLockdown() then
        if ToggleWorldMap then ToggleWorldMap() else WorldMapFrame:Show() end
    end
    if ns.ShowSearchCard then ns.ShowSearchCard() end
end

----------------------------------------------------------------------
-- /omw probe map | tracked | hooks
----------------------------------------------------------------------
function ns.ProbeUI(arg)
    arg = strlower(strtrim(arg or ""))
    if arg == "hooks" then
        ns.Print("QuestMapLogTitleButton_OnClick:", type(QuestMapLogTitleButton_OnClick))
        ns.Print("QuestMapFrame:", type(QuestMapFrame), " DetailsFrame:", tostring(QuestMapFrame and QuestMapFrame.DetailsFrame ~= nil))
        ns.Print("Hooks active - quest log double-click:", tostring(hooked.log), " details button:", tostring(hooked.details))
        ns.Print("ScrollContainer:", tostring(WorldMapFrame and WorldMapFrame.ScrollContainer ~= nil))
        return true
    elseif arg == "line" then
        ns.Nav.ProbeLine()
        return true
    elseif arg == "map" then
        local om = OpenMapAPI
        ns.Print("Map shown:", tostring(WorldMapFrame:GetMapID()), " player map:", tostring(C_Map.GetBestMapForUnit("player")))
        ns.Print("Stitched:", tostring(om and om.IsStitched and om.IsStitched()))
        if om and om.CursorPosition then
            local u, v = om.CursorPosition()
            ns.Print("Cursor u,v:", tostring(u), tostring(v), " zone:", tostring(u and om.MapAt and om.MapAt(u, v)))
        end
        local f, chain = MouseFocus(), {}
        while f and #chain < 6 do
            chain[#chain + 1] = (f.GetName and f:GetName()) or (f.GetObjectType and f:GetObjectType()) or "?"
            f = f.GetParent and f:GetParent() or nil
        end
        ns.Print("Under the mouse:", #chain > 0 and table.concat(chain, " < ") or "nothing",
            " double-click counts as the map:", tostring(not ns.MouseOnOurWindow()))
        local _, _, behind = ns.MouseOnOurWindow()
        ns.Print("That frame:", Describe(MouseFocus()), behind and (" Our window there: " .. behind) or "")
        local last = ns.clickWhy
        ns.Print("Last double-click that did nothing:", last and ("%d s ago. %s"):format(GetTime() - last.t, last.text) or "none since the last one that worked")
        local spot = ns.Dest.AtCursor()
        ns.Print("Cursor spot:", spot and (ns.MapName(spot.mapID) .. (" %.1f, %.1f"):format(spot.x * 100, spot.y * 100)) or "none")
        -- (the levels there, each with whether Collision Routes finds a way to it)
        local WG, c, n, w = ns.WalkGrid, nil, nil, nil
        if spot then c, n, w = ns.Nav.World(spot.mapID, spot.x, spot.y) end
        if c then
            local out = {}
            local on = WG and WG.On() and WG.Has(c)
            local function Way(z)
                if not on then return "Collision Routes off" end
                local ok = WG.Reachable(c, n, w, z)
                return ok and "way" or ok == false and "no way" or "way not known"
            end
            for _, o in ipairs(ns.Floors and ns.Floors.SpotLevels(c, n, w, spot.mapID, spot.x, spot.y) or {}) do
                out[#out + 1] = ("%s (%s)"):format(o.z and ("%.0f"):format(o.z) or "ground", Way(not o.ground and o.z or nil))
            end
            ns.Print("Levels there:", #out > 0 and table.concat(out, ", ") or ("one (%s)"):format(Way(nil)))
        end
        local list = C_QuestLog.GetQuestsOnMap and C_QuestLog.GetQuestsOnMap(WorldMapFrame:GetMapID())
        ns.Print("Quest markers on this map:", type(list) == "table" and #list or "n/a")
        return true
    elseif arg == "tracked" then
        local id = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
        if not id or id == 0 then
            ns.Print("No quest is tracked. Click one in the quest log first.")
            return true
        end
        local t = ns.Dest.ForQuest(id)
        ns.Print("Quest " .. id .. ":", t and (ns.MapName(t.mapID) .. (" %.1f, %.1f via "):format(t.x * 100, t.y * 100) .. t.source) or "no location found")
        return true
    end
    return false
end
