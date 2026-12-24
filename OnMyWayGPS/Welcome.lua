local ADDON, ns = ...

-- The welcome window: shown once, on the first launch after a fresh install, and reopened with the
-- button on Options > How to Use or /omw welcome. It covers only the main things and points to How to Use.
-- First launch = the saved settings table is brand new (nothing in it yet). Settings of existing users
-- are never touched: they just get db.welcomeSeen so the window doesn't pop up for them.
-- (Every change to what the add-on does must also update the How to Use page: see Docs\HANDOVER.md.)
local W = {}
ns.Welcome = W

local win

-- (three columns)
local COLUMNS = {
    {
        { "Routes and Trips", "Go to a spot, quest, person or saved place. Add stops for a trip." },
        { "Travel", "Flights, boats, zeppelins, the tram and your Hearthstone, when faster." },
        { "Double-Click the Map", "World map or minimap: route there or add a stop." },
        { "The Compass", "Points the way; a line shows on both maps." },
    },
    {
        { "Round Map Buttons", "Search, Trip, Dock to Map, Travel Types, Clear Route and Options. Hover for help." },
        { "The Trip Window", "Stops, distances and times. Drag to reorder, Go to start." },
        { "Road Preference", "None, Strong or Roads Whenever Possible. Set in Travel Types or the Trip window's three bars." },
        { "The Minimap Button", "Click: quick options. Right-click: all options." },
    },
    {
        { "Search", "Magnifier: quests, people, trainers, vendors, inns, banks, flight masters, places, dungeons and My Places." },
        { "My Places", "Save where you stand and show it on the maps." },
        { "Keys", "Search and Trip keys: Key Bindings > OnMyWay GPS, or Options > Keybindings." },
    },
}
local WIDTH = 800
local GOLD = { 1, 0.82, 0 }

-- KStopz's K in a window's bottom right corner (Options and the welcome window); a click shows the whole
-- mark, another puts it back
function ns.KStopzMark(win)
    local mark = CreateFrame("Button", nil, win)
    mark:SetPoint("BOTTOMRIGHT", -14, 11)
    local art = mark:CreateTexture(nil, "OVERLAY")
    art:SetAllPoints()
    local whole
    local function Paint()
        mark:SetSize(whole and 38 or 14, 14)
        art:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\" .. (whole and "KStopzMark.tga" or "KStopzFlat.tga"))
        if whole then art:SetTexCoord(0, 1, 0.314, 0.686)       -- (the file's empty rows are cut off)
        else art:SetTexCoord(0, 1, 0, 1) end
    end
    mark:SetAlpha(0.85)
    mark:SetScript("OnClick", function()
        whole = not whole
        Paint()
        if ns.Debug then ns.Debug.LogoClick() end
    end)
    Paint()
end

local function Build()
    win = CreateFrame("Frame", "OpenMapNavKitWelcome", UIParent, "BackdropTemplate")
    win:SetSize(WIDTH, 660)
    win:SetPoint("CENTER", 0, 10)
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetToplevel(true)
    win:EnableMouse(true)
    win:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    -- (solid whatever the theme: nothing behind the window shows through)
    local backing = win:CreateTexture(nil, "BACKGROUND", nil, -8)
    backing:SetPoint("TOPLEFT", 4, -4)
    backing:SetPoint("BOTTOMRIGHT", -4, 4)
    backing:SetColorTexture(0.05, 0.05, 0.06, 1)
    ns.MakeMovable(win, "welcomeWin")
    ns.TitleBar(win, { h = 24 })
    local t = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("LEFT", win.navBar, "LEFT", 10, 0)
    t:SetText("OnMyWay GPS")
    win.navTitle = t
    local x = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    x.navKind = "close"
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", win.navBar, "RIGHT", -3, 0)
    if ns.StyleIcon then ns.StyleIcon(x) end
    x:SetScript("OnClick", function() win:Hide() end)
    if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitWelcome") end

    local heads = { t }
    local function Text(font, str, y, width, justify)
        local fs = win:CreateFontString(nil, "OVERLAY", font)
        fs:SetPoint("TOP", win, "TOP", 0, y)
        fs:SetWidth(width or WIDTH - 40)
        fs:SetJustifyH(justify or "CENTER")
        fs:SetText(str)
        return fs
    end
    local function Box(parent, x, y, w, h, r, g, b, layer)
        local tex = parent:CreateTexture(nil, "ARTWORK", nil, layer or 0)
        tex:SetPoint("TOPLEFT", x, -y)
        tex:SetSize(w, h)
        tex:SetColorTexture(r, g, b, 1)
        return tex
    end

    -- a filled rectangle with round corners (stacked plain rectangles, so no art is needed)
    local function Round(x, y, w, h, radius, r, g, b, layer)
        for i = 0, radius - 1 do
            local dy = radius - i - 0.5
            local inset = radius - math.sqrt(radius * radius - dy * dy)
            Box(win, x + inset, y + i, w - 2 * inset, h - 2 * i, r, g, b, layer)
        end
        Box(win, x, y + radius, w, h - 2 * radius, r, g, b, layer)
    end
    -- (each section in a card of its own)
    local function Card(y, h)
        Round(16, y, WIDTH - 32, h, 12, 0.38, 0.38, 0.44, -7)
        Round(17, y + 1, WIDTH - 34, h - 2, 11, 0.11, 0.11, 0.14, -6)
    end

    -- the welcome
    Card(30, 100)
    local logo = win:CreateTexture(nil, "ARTWORK")
    logo:SetSize(44, 44)
    logo:SetPoint("TOP", 0, -38)
    logo:SetTexture(ns.ICON)
    heads[#heads + 1] = Text("GameFontNormalLarge", "Welcome to OnMyWay GPS!", -88)
    Text("GameFontHighlight", "Pick where you're headed and follow the line.", -108)

    local function Header(str, y)
        local fs = Text("GameFontNormalLarge", str, -y - 5)
        fs:SetTextColor(0.08, 0.06, 0.02)
        fs:SetShadowColor(0, 0, 0, 0)
        local w = (fs.GetStringWidth and fs:GetStringWidth() or 200) + 28
        Round(math.floor((WIDTH - w) / 2), y, math.ceil(w), 26, 10, GOLD[1], GOLD[2], GOLD[3], -5)
    end

    -- the basics, in three columns
    local first = 140
    Header("What It Can Do", first + 10)
    local bottom = 0
    for c, items in ipairs(COLUMNS) do
        local left, y = 24 + (c - 1) * 258, first + 46
        for _, it in ipairs(items) do
            local h = win:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            h:SetPoint("TOPLEFT", left, -y)
            h:SetText(it[1])
            heads[#heads + 1] = h
            local d = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            d:SetPoint("TOPLEFT", left, -y - 15)
            d:SetWidth(236)
            d:SetJustifyH("LEFT")
            d:SetText(it[2])
            y = y + 15 + d:GetStringHeight() + 9
        end
        bottom = math.max(bottom, y)
    end

    -- the choice: the map's Search and Trip windows floating on it, or docked beside it (a drawing of each)
    Card(first, bottom - first)
    local at = bottom + 12        -- (the second card, under the topics)
    Header("Choose Your Map Windows", at + 10)
    Card(at, 236)
    local function Window(pic, x, y, w, h, name)
        Box(pic, x, y, w, h, 0.09, 0.09, 0.11, 2)
        Box(pic, x, y, w, 11, 0.2, 0.2, 0.26, 3)
        for ly = y + 17, y + h - 5, 8 do Box(pic, x + 5, ly, w - 10, 2, 0.5, 0.5, 0.55, 3) end
        local fs = pic:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", x + 4, -y)
        fs:SetText(name)
    end
    local picks, buttons = {}, {}
    local function Chosen()
        local now = ns.db and ns.db.dockMap and true or false
        for docked, edges in pairs(picks) do
            for _, e in ipairs(edges) do
                e:SetShown(now == docked)
                e:SetColorTexture(GOLD[1], GOLD[2], GOLD[3])
            end
            local label = docked and "Docked" or "Floating"
            buttons[docked]:SetText(now == docked and label .. " (Selected)" or "Choose " .. label)
        end
    end
    local function Pick(docked)
        if not ns.db then return end
        if (ns.db.dockMap and true or false) ~= docked then
            if docked and ns.ToggleDock then
                ns.ToggleDock()
            else
                ns.db.dockMap = nil
                if ns.PlaceDocked then ns.PlaceDocked() end
                if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
            end
        end
        Chosen()
    end
    local PW, PH = 250, 130
    local function Choice(docked, x)
        local pic = CreateFrame("Button", nil, win)
        pic:SetSize(PW, PH)
        pic:SetPoint("TOPLEFT", x, -at - 46)
        picks[docked] = { Box(pic, -3, -3, PW + 6, 3, 1, 1, 1), Box(pic, -3, PH, PW + 6, 3, 1, 1, 1),
            Box(pic, -3, 0, 3, PH, 1, 1, 1), Box(pic, PW, 0, 3, PH, 1, 1, 1) }
        Box(pic, 0, 0, PW, PH, 0.02, 0.02, 0.02)
        if docked then
            Window(pic, 8, 8, 68, 64, "Search")
            Box(pic, 8, 73, 68, 2, GOLD[1], GOLD[2], GOLD[3], 4)
            Window(pic, 8, 76, 68, 46, "Trip")
            Box(pic, 78, 8, PW - 86, PH - 16, 0.55, 0.44, 0.25, 1)
        else
            Box(pic, 8, 8, PW - 16, PH - 16, 0.55, 0.44, 0.25, 1)
            Window(pic, 15, 15, 70, 76, "Search")
            Window(pic, PW - 85, 15, 70, 56, "Trip")
        end
        pic:SetScript("OnClick", function() Pick(docked) end)
        local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
        b:SetSize(180, 26)
        b.navFixed = true
        if ns.StyleButton then ns.StyleButton(b) end
        b:SetPoint("TOP", pic, "BOTTOM", 0, -10)
        b:SetScript("OnClick", function() Pick(docked) end)
        buttons[docked] = b
    end
    Choice(false, WIDTH / 2 - PW - 25)
    Choice(true, WIDTH / 2 + 25)
    Text("GameFontHighlightSmall", "Change it any time: the round Dock to Map button.", -at - 216)
    win:HookScript("OnShow", Chosen)
    Chosen()

    -- the limits
    local top = at + 248
    Header("Known Limits", top + 10)
    local limits = Text("GameFontHighlight", "No routes inside dungeons. Level can be wrong on some stairs and floors. Some new people's height is unknown until you talk to them. Some roads and trails aren't mapped. Zeppelin and boat positions are estimates. Searching for quests needs the free Questie addon. Some people may have moved, and new ones are searchable once you've talked to them. Made for the English game client.", -top - 44, WIDTH - 80)
    local boxH = 44 + limits:GetStringHeight() + 10
    Card(top, boxH)
    win:SetHeight(top + boxH + 72)
    -- (a short screen or a large UI Scale: the window shrinks to fit)
    if win.SetScale and UIParent.GetHeight then win:SetScale(math.min(1, (UIParent:GetHeight() - 30) / (top + boxH + 72))) end

    win:HookScript("OnShow", function() for _, fs in ipairs(heads) do fs:SetTextColor(ns.AccentRGB()) end end)
    for _, fs in ipairs(heads) do fs:SetTextColor(ns.AccentRGB()) end

    local function Btn(label, w, fn, ox)
        local b = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
        b:SetSize(w, 26)
        b.navFixed = true
        if ns.StyleButton then ns.StyleButton(b) end
        b:SetPoint("BOTTOM", ox, 30)
        b:SetText(label)
        b:SetScript("OnClick", fn)
        return b
    end
    Btn("Open How to Use", 170, function()
        win:Hide()
        if ns.OpenOptionsPage then ns.OpenOptionsPage("How to Use") end
    end, -95)
    Btn("Got It", 120, function() win:Hide() end, 95)
    ns.KStopzMark(win)
    local foot = win:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    foot:SetPoint("BOTTOM", 0, 12)
    foot:SetText("Reopen this any time with /omw welcome.")
end

function W.Show()
    if not win then
        Build()
        win:Hide()
        if ns.FitOnShow then pcall(ns.FitOnShow) end          -- (made late: theme and opacity now)
        if ns.HookWindowAlpha then pcall(ns.HookWindowAlpha) end
    end
    win:Show()
    if win.Raise then win:Raise() end
end

function W.Defaults()
    local db = ns.db
    if not db then return end
    -- the compass, kept on screen, and the Trip window on its own, hidden in combat
    db.arrowStyle, db.arrowAlways, db.compassScale = "compass", true, 0.9
    db.screenTrip, db.tripAlways, db.tripHideCombat = "float", true, true
    db.arrowTripDir, db.btnDir = "right", "right"
    db.winAlpha = { tripScreen = 0.2, trip = 0.5, travel = 0.85 }
    -- colors: your class color for the windows, and these for the lines and markers
    db.winStyle, db.accent = "minimal", "class"       -- (the Shade theme)
    db.lineColor, db.lineRGB = "Custom", { 0.349, 0.459, 0.71 }
    db.stopColor, db.glowColor, db.currentColor = "Blue", "Green", "Green"
    db.floorColor, db.laterColor = "Cyan", "Purple"
    -- routes may swim; new saved places show on the maps
    db.allowSwim, db.placeMarkNew = true, true
    if ns.PlaceScreenTrip then pcall(ns.PlaceScreenTrip) end
    if ns.Nav and ns.Nav.KeepArrow then pcall(ns.Nav.KeepArrow) end
    if ns.RefreshRoutePanel then pcall(ns.RefreshRoutePanel) end
end

-- Called at login (Core.lua) with whether the settings table was brand new.
function W.Login(firstRun)
    local db = ns.db
    if not db then return end
    local show = false
    db.welcomeForce = nil      -- (left by a removed test command)
    if db.welcomeSeen == nil then
        db.welcomeSeen = true
        if firstRun then
            W.Defaults()
            show = true
        end
    end
    if show then C_Timer.After(4, function() pcall(W.Show) end) end
end

function W.Command() W.Show() end
