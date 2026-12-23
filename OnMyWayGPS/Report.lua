local ADDON, ns = ...

-- /omw report: a copy box with the facts a bug report needs (versions, settings, where you are,
-- the trip, and the problems NavKit logged). It reads only the add-on's own runtime data and
-- the game's own functions; it never reads or writes any file.
local R = {}
ns.Report = R

local MAX_ERRORS = 10
local errors = {}

-- Problems NavKit catches (the "problem - ..." chat lines) are kept here for the report.
function ns.LogError(what, err)
    errors[#errors + 1] = ("%s | %s: %s"):format(date and date("%H:%M:%S") or "?", tostring(what), tostring(err))
    while #errors > MAX_ERRORS do table.remove(errors, 1) end
end

local function Meta(addon, field)
    if C_AddOns and C_AddOns.GetAddOnMetadata then return C_AddOns.GetAddOnMetadata(addon, field) end
    if GetAddOnMetadata then return GetAddOnMetadata(addon, field) end
end

local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function OnOff(v) return v and "on" or "off" end

function R.Build()
    local L = {}
    local function Add(...) L[#L + 1] = table.concat({ ... }) end
    local db = ns.db or {}
    Add("OnMyWay GPS report (", date and date("%Y-%m-%d %H:%M") or "?", ")")
    Add("")
    Add("[Versions]")
    Add("OnMyWay GPS: ", tostring(Meta(ADDON, "Version") or ns.VERSION or "?"))
    local om = ns.OpenMapState()
    Add("OpenMap: ", om == "found" and tostring(Meta("OpenMap", "Version") or "?")
        or (om == "disabled" and "installed, not enabled" or "not installed"))
    local ver, build, _, toc = GetBuildInfo()
    Add("Game: ", tostring(ver), " (build ", tostring(build), ", interface ", tostring(toc), ") ", tostring(GetLocale and GetLocale() or ""))
    Add("Faction: ", tostring(UnitFactionGroup and UnitFactionGroup("player") or "?"), "  Level: ", tostring(UnitLevel and UnitLevel("player") or "?"))
    if Minimap then
        local mp, mrel = Minimap:GetPoint(1)
        local mw = Minimap:GetWidth()
        local rw = type(mrel) == "table" and mrel.GetWidth and mrel:GetWidth()
        local rname = type(mrel) == "table" and mrel.GetName and mrel:GetName()
        local pr = Minimap:GetParent()
        Add("Minimap: width ", tostring(mw and math.floor(mw)), "  anchor ", tostring(mp), " to ", tostring(rname or mrel),
            " (width ", tostring(rw and math.floor(rw)), ")  parent ", tostring(pr and pr.GetName and pr:GetName() or pr),
            "  game frame: ", tostring(type(mrel) == "table" and ns.IsGameMinimapFrame and ns.IsGameMinimapFrame(mrel)))
    end
    Add("")
    Add("[Settings]")
    Add("Window theme: ", tostring(db.winStyle or "classic"), "  accent: ", tostring(db.accent or "default"))
    Add("Direction display: ", tostring(db.arrowStyle or "compass"), "  Trip window on screen: ", tostring(db.screenTrip or "off"))
    local WG = ns.WalkGrid
    Add("Collision Routes: ", OnOff(db.walkGrid), "  map data: ", ns.walkgrid and "loaded" or "not loaded",
        WG and WG.stats.ms and ("  last search: %.0f ms"):format(WG.stats.ms) or "", WG and WG.stats.why and (", " .. WG.stats.why) or "")
    Add("Distances: ", db.units == "m" and "meters" or "yards")
    Add("Prefer roads: ", tostring(ns.RoadPref and ns.RoadPref().key or "?"), "  swimming: ", OnOff(db.allowSwim))
    local kinds = {}
    if ns.Travel and ns.Travel.KINDS then
        for _, k in ipairs(ns.Travel.KINDS) do kinds[#kinds + 1] = k.key .. "=" .. OnOff(ns.Travel.On(k.key)) end
    end
    Add("Travel types: ", table.concat(kinds, " "))
    Add("Travel items: ", OnOff(db.hearthItems ~= false), "  wait for hearth: ", tostring(db.hearthWait or 0), " min")
    local inn = db.hearth
    Add("Hearth inn: ", inn and (tostring(inn.name) .. " (" .. tostring(inn.src) .. ")") or "unknown")
    Add("")
    Add("[Where You Are]")
    Add("Zone: ", tostring(GetZoneText and GetZoneText() or "?"), " / ", tostring(GetSubZoneText and GetSubZoneText() or ""))
    local okp, pm, px, py = pcall(ns.Nav.PlayerPos)
    if okp and pm then
        local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(pm)
        Add("Map: ", tostring(pm), " ", info and info.name or "", "  x ", ("%.2f"):format((px or 0) * 100), "  y ", ("%.2f"):format((py or 0) * 100))
        if C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D then
            local c, wp = C_Map.GetWorldPosFromMapPos(pm, CreateVector2D(px, py))
            if c and wp then Add("World: continent ", tostring(c), "  x ", ("%.1f"):format(wp.x), "  y ", ("%.1f"):format(wp.y)) end
        end
    else
        Add("Position: not readable right now")
    end
    Add("In combat: ", tostring(InCombatLockdown and InCombatLockdown() or false), "  dead/ghost: ", tostring(UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") or false),
        "  on taxi: ", tostring(UnitOnTaxi and UnitOnTaxi("player") or false))
    local speed = Plain(GetUnitSpeed and GetUnitSpeed("player") or nil)
    if speed then Add("Speed: ", ("%.1f"):format(speed), " yd/s  learned mount speed: ", tostring(db.mountSpeed or "none")) end
    Add("")
    Add("[Trip]")
    local r = ns.Nav and ns.Nav.Route and ns.Nav.Route()
    if r then
        Add("Stop ", tostring(r.idx), " of ", tostring(#r.stops), "  order: ", r.manual and "manual" or "auto", "  hearth used: ", tostring(r.hearthUsed))
        local cs = r.stops[r.idx]
        if cs then Add("Current: ", ns.OneLine and ns.OneLine(cs.name or "?") or tostring(cs.name), " (map ", tostring(cs.mapID), ", ", ("%.2f"):format((cs.x or 0) * 100), ", ", ("%.2f"):format((cs.y or 0) * 100), ")") end
        for i, s in ipairs(r.stops) do
            if i > 12 then Add("...") break end
            local flags = {}
            if s.auto then flags[#flags + 1] = "auto" end
            if s.hearth then flags[#flags + 1] = "hearth" end
            if s.ride then flags[#flags + 1] = "ride:" .. tostring(s.ride) end
            if s.unreachable then flags[#flags + 1] = "unreachable" end
            Add(i == r.idx and "> " or "  ", i, ". ", ns.OneLine and ns.OneLine(s.name or "?") or tostring(s.name), #flags > 0 and ("  [" .. table.concat(flags, ", ") .. "]") or "")
        end
        local okS, text = pcall(ns.Nav.Status)
        if okS and text then Add("Status: ", text) end
    elseif ns.stops and #ns.stops > 0 then
        Add("Planning ", tostring(#ns.stops), " stops, no trip started")
    else
        Add("No trip")
    end
    Add("")
    Add("[Problems OnMyWay GPS Logged]")
    if #errors == 0 then Add("None this session") end
    for _, e in ipairs(errors) do Add(e) end
    return table.concat(L, "\n")
end

local win, box
local reportText = ""
-- (read-only: the box shows the text, and anything typed or cut is undone; select and copy work)
local function SetReport(t)
    reportText = t or ""
    if box then box:SetText(reportText) end
end
local function Build()
    win = CreateFrame("Frame", "OpenMapNavKitReport", UIParent, "BackdropTemplate")
    win:SetSize(520, 420)
    win:SetPoint("CENTER")
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetToplevel(true)
    win:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    ns.MakeMovable(win, "reportWin")
    ns.TitleBar(win, { h = 24, foot = 20 })
    local t = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("LEFT", win.navBar, "LEFT", 10, 0)
    t:SetText("OnMyWay GPS Report")
    win.navTitle = t
    local x = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    x.navKind = "close"
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", win.navBar, "RIGHT", -3, 0)
    if ns.StyleIcon then ns.StyleIcon(x) end
    x:SetScript("OnClick", function() win:Hide() end)
    if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitReport") end

    local hint = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    hint:SetPoint("LEFT", win.navFoot, "LEFT", 10, 0)
    hint:SetText("Read only. Click Select All, then press Ctrl+C.")

    local sf = CreateFrame("ScrollFrame", "OpenMapNavKitReportScroll", win, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 14, -34)
    sf:SetPoint("BOTTOMRIGHT", -32, 64)
    box = CreateFrame("EditBox", nil, sf)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFontObject("ChatFontNormal")
    box:SetWidth(470)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    box:SetScript("OnTextChanged", function(self, user)
        if user and self:GetText() ~= reportText then
            self:SetText(reportText)
            self:HighlightText()
        end
        sf:UpdateScrollChildRect()
    end)
    sf:SetScrollChild(box)
    ns.ThemedScroll(sf)

    local function Btn(label, w, fn, point)
        local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
        b:SetSize(w, 24)
        b.navFixed = true
        if ns.StyleButton then ns.StyleButton(b) end
        b:SetPoint("BOTTOMLEFT", point, 30)
        b:SetText(label)
        b:SetScript("OnClick", fn)
        return b
    end
    -- (an add-on can't write to the clipboard itself: Select All, then Ctrl+C does the copying)
    local function SelectAll()
        box:SetFocus()
        box:HighlightText()
        hint:SetText("Everything is selected. Press Ctrl+C to copy it.")
    end
    Btn("Select All", 110, SelectAll, 10)
    Btn("Refresh", 110, function() SetReport(R.Build()); box:HighlightText(); box:SetFocus() end, 126)
end

function R.Show()
    if not win then
        Build()
        if ns.FitOnShow then pcall(ns.FitOnShow) end
        if ns.HookWindowAlpha then pcall(ns.HookWindowAlpha) end
    end
    SetReport(R.Build())
    win:Show()
    box:SetFocus()
    box:HighlightText()
end
