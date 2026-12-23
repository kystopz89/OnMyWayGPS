local ADDON, ns = ...

-- Key Bindings screen names, set first so they exist before the game reads Bindings.xml
_G["BINDING_NAME_OPENMAPNAVKIT_SEARCH"] = "Show or Hide the Search Window"
_G["BINDING_NAME_OPENMAPNAVKIT_TRIP"] = "Show or Hide the Trip Window"
ns.TITLE = "OnMyWay GPS" -- the one place the display name lives
ns.ICON = "Interface\\AddOns\\OnMyWayGPS\\Media\\NavKit"   -- OnMyWay GPS's own icon (Media\NavKit.tga)

-- Chat lines. Options > Chat Messages: "all", "important" (only problems) or "none". Answers to /omw
-- commands and lines marked "problem" (errors) show at every level. Before the three levels there was an
-- on / off switch (db.chat): on is "all", off is "none".
function ns.ChatLevel()
    local db = ns.db
    if not db then return "all" end
    return db.chatLevel or (db.chat == false and "none") or "all"
end
function ns.SetChatLevel(v)
    if ns.db then ns.db.chatLevel = v end
end
ns.CHAT_LEVELS = {
    { "all", "All", "Every message: routes, arrivals, rides and problems." },
    { "important", "Important", "Only problems, such as no way to walk there or a double-click that did nothing." },
    { "none", "None", "Quiet. Answers to /omw commands and errors still show." },
}
local function Say(...)
    print("|cff66ccff" .. ns.TITLE .. "|r:", ...)
end
function ns.Print(...)
    if ns.ChatLevel() ~= "all" and not ns.inCommand then
        local first = tostring((...))
        if not first:find("problem", 1, true) then return end
    end
    Say(...)
end
-- something asked for couldn't be done, or the route has a fault: shown at "important" too
function ns.Problem(...)
    if ns.ChatLevel() == "none" and not ns.inCommand then return end
    Say(...)
end

-- Drop a Blizzard map waypoint (a pin on the map). Mainline calls, guarded.
-- Returns true if the pin was placed.
function ns.SetWaypoint(mapID, x, y, track, quiet)
    if not (mapID and x and y) then
        if not quiet then ns.Problem("No known location.") end
        return false
    end
    local ok = pcall(function()
        if C_Map.CanSetUserWaypointOnMap(mapID) then
            C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
            if track and C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
                C_SuperTrack.SetSuperTrackedUserWaypoint(true)
            end
        else
            error("this map can't hold a waypoint")
        end
    end)
    if not ok and not quiet then ns.Problem("Can't place a map pin there.") end
    return ok
end

-- A small up/down arrow button (dir = "up" or "down").
function ns.ArrowButton(parent, dir, onClick, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size or 18, size or 18)
    local n = dir == "up" and "ScrollUpButton" or "ScrollDownButton"
    b:SetNormalTexture("Interface\\Buttons\\UI-ScrollBar-" .. n .. "-Up")
    b:SetPushedTexture("Interface\\Buttons\\UI-ScrollBar-" .. n .. "-Down")
    b:SetDisabledTexture("Interface\\Buttons\\UI-ScrollBar-" .. n .. "-Disabled")
    b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    -- (the art has empty margins: crop them like the game's own scroll buttons, so the arrow is centered)
    local w = math.floor((size or 18) * 0.72 + 0.5)
    for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
        local t = b[get](b)
        if t then
            t:SetTexCoord(0.2, 0.8, 0.25, 0.75)
            t:ClearAllPoints()
            t:SetPoint("CENTER")
            t:SetSize(w, math.floor(w * 0.9 + 0.5))
        end
    end
    b:SetScript("OnClick", onClick)
    b.navKind = dir
    if ns.StyleIcon then ns.StyleIcon(b) end
    return b
end

-- Show one of the world map's windows (search, Trip) on its own, without the map (from the
-- minimap button). It stays on the screen until the world map opens, then goes back onto the map.
-- Escape closes it while it's on its own. A kept window (the Trip window with "Keep the Trip window
-- on screen" in Options) stays on the screen for good, also over the map, and Escape leaves it.
local alone, kept = {}, {}
local function Special(f, on)
    local name = f:GetName()
    if not (name and UISpecialFrames) then return end
    for i = #UISpecialFrames, 1, -1 do
        if UISpecialFrames[i] == name then table.remove(UISpecialFrames, i) end
    end
    if on then tinsert(UISpecialFrames, name) end
end
local function Lift(f)
    if alone[f] then return end
    if f.navDocked and ns.SetDocked then ns.SetDocked(f, false) end
    local p = f:GetParent()
    alone[f] = (p and p.navPane) and WorldMapFrame or p     -- (it goes back to the map, not into the pane)
    local l, t = f:GetLeft(), f:GetTop()
    local s = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    f:SetParent(UIParent)
    f:ClearAllPoints()
    if l and t and l * s > 0 and t * s < UIParent:GetHeight() then
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l * s, t * s)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 80)
    end
    -- (on the screen it sits with the game's own windows: the game's Options and menus cover it)
    f:SetFrameStrata("MEDIUM")
end
-- over the map while it's open (its strata can be above DIALOG), back to DIALOG after
local function OverMap(f, mapOpen)
    local ms = WorldMapFrame and WorldMapFrame:GetFrameStrata()
    local order = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
    if mapOpen and ms and (order[ms] or 0) >= order.DIALOG then
        f:SetFrameStrata(ms == "TOOLTIP" and ms or (ms == "FULLSCREEN" and "FULLSCREEN_DIALOG" or ms))
    else
        f:SetFrameStrata("MEDIUM")
    end
    f:Raise()
end
function ns.ShowAlone(f)
    if not f then return end
    if WorldMapFrame and WorldMapFrame:IsShown() and not kept[f] then f:Show() return end
    Lift(f)
    Special(f, not kept[f])
    if f.navPlace then f.navPlace(true) end
    f:Show()
    if ns.PlaceDocked then ns.PlaceDocked() end     -- (the other docked window moves up)
end
function ns.IsAlone(f) return f and alone[f] ~= nil end
function ns.IsKept(f) return f and kept[f] ~= nil end
-- keep a window on the screen for good (on), or let it go back onto the map (off)
function ns.KeepAlone(f, on)
    if not f then return end
    kept[f] = on and true or nil
    if on then
        Lift(f)
        Special(f, false)
        OverMap(f, WorldMapFrame and WorldMapFrame:IsShown())
    elseif alone[f] then
        Special(f, WorldMapFrame and not WorldMapFrame:IsShown())
        if WorldMapFrame and WorldMapFrame:IsShown() then ns.BackOnMap(f) end
    end
end
do
    local function Back(f, parent)
        local l, t = f:GetLeft(), f:GetTop()
        local shown = f:IsShown()
        f:SetParent(parent)
        f:SetFrameStrata("DIALOG")
        if l and t then
            local s = UIParent:GetEffectiveScale() / f:GetEffectiveScale()
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l * s, t * s)
        end
        f:SetShown(shown)
        Special(f, false)
        alone[f] = nil
        if f.navPlace then f.navPlace(false) end   -- (its own saved spot on the map)
        if ns.PlaceDocked then ns.PlaceDocked() end
    end
    function ns.BackOnMap(f)
        if alone[f] then Back(f, alone[f]) end
    end
    local function MapShown()
        for f, parent in pairs(alone) do
            if kept[f] then OverMap(f, true) else Back(f, parent) end
        end
    end
    local function MapHidden()
        for f in pairs(kept) do OverMap(f, false) end
    end
    local w = CreateFrame("Frame")
    w:RegisterEvent("PLAYER_LOGIN")
    w:SetScript("OnEvent", function()
        if WorldMapFrame then
            WorldMapFrame:HookScript("OnShow", function() pcall(MapShown) end)
            WorldMapFrame:HookScript("OnHide", function() pcall(MapHidden) end)
        end
    end)
end

-- Make a frame draggable (and optionally resizable by its bottom-right grip). Position and size are saved.
function ns.MakeMovable(frame, key, opts)
    opts = opts or {}
    local fixedKey = key
    if type(fixedKey) == "function" then key = nil end
    local function K() if type(fixedKey) == "function" then return fixedKey() end return fixedKey end
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) if not self.navDocked then self:StartMoving() end end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        if self.navDocked then return end
        local p, _, rp, x, y = self:GetPoint()
        local k = K()
        if ns.db then ns.db[k] = ns.db[k] or {}; ns.db[k].pos = { p, rp, x, y } end
    end)
    local saved = ns.db and ns.db[K()]
    if saved and saved.pos then
        frame:ClearAllPoints()
        frame:SetPoint(saved.pos[1], UIParent, saved.pos[2], saved.pos[3], saved.pos[4])
    end
    if opts.resizable then
        frame:SetResizable(true)
        local minW, minH, maxW, maxH = opts.minW or 200, opts.minH or 100, opts.maxW or 700, opts.maxH or 700
        if frame.SetResizeBounds then frame:SetResizeBounds(minW, minH, maxW, maxH)
        elseif frame.SetMinResize then frame:SetMinResize(minW, minH) end
        if saved and saved.size then
            frame:SetSize(math.max(minW, math.min(maxW, saved.size[1])), math.max(minH, math.min(maxH, saved.size[2])))
        end
        local grip = CreateFrame("Button", nil, frame)
        frame.navGrip, frame.navBounds = grip, { minW, minH, maxW, maxH }
        grip:SetSize(16, 16)
        grip:SetPoint("BOTTOMRIGHT", -4, 4)
        grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
        grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
        grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
        -- Sizing by hand (not StartSizing, which can jump on the first click): the size follows the
        -- mouse from where it was pressed, so a click alone changes nothing.
        local start
        local function Track()
            if not start then return end
            local cx, cy = GetCursorPosition()
            local sc = frame:GetEffectiveScale()
            local w = math.max(minW, math.min(maxW, start.w + (cx - start.x) / sc))
            local h = math.max(minH, math.min(maxH, start.h - (cy - start.y) / sc))
            frame:SetSize(w, h)
        end
        grip:SetScript("OnMouseDown", function()
            -- (a window placed on its own hangs from its top-left corner, so it grows to the right and down)
            local l, t = frame:GetLeft(), frame:GetTop()
            if l and t and frame:IsMovable() then
                frame:ClearAllPoints()
                frame:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l, t)     -- (both in the window's own units)
            end
            local cx, cy = GetCursorPosition()
            start = { x = cx, y = cy, w = frame:GetWidth(), h = frame:GetHeight() }
            grip:SetScript("OnUpdate", Track)
        end)
        grip:SetScript("OnMouseUp", function()
            Track()
            start = nil
            grip:SetScript("OnUpdate", nil)
            if ns.db then
                local k = K()
                ns.db[k] = ns.db[k] or {}
                ns.db[k].size = { frame:GetWidth(), frame:GetHeight() }
                if frame:IsMovable() then
                    local p, _, rp, x, y = frame:GetPoint()
                    ns.db[k].pos = { p, rp, x, y }
                end
            end
            if opts.onResize then opts.onResize(frame) end
        end)
    end
end

-- Distances are kept in yards and shown in yards, or meters with db.units = "m" (Options > General).
function ns.FmtDist(d)
    if ns.db and ns.db.units == "m" then
        d = d * 0.9144
        if d >= 10000 then return ("%d km"):format(math.floor(d / 1000)) end
        if d >= 1000 then return ("%.1f km"):format(d / 1000) end
        return math.floor(d) .. " m"
    end
    if d >= 10000 then return ("%dk yd"):format(math.floor(d / 1000)) end
    if d >= 1000 then return ("%.1fk yd"):format(d / 1000) end
    return math.floor(d) .. " yd"
end

function ns.MapName(mapID)
    local info = mapID and C_Map.GetMapInfo(mapID)
    return info and info.name or "unknown zone"
end

-- A thin scroll bar for our lists: drag the knob or click the track; shows only when the list is longer
-- than what fits. bar:Set(offset, maxOffset) keeps it in step; onScroll(offset) is called when it's moved.
function ns.MakeScrollBar(parent, onScroll)
    local bar = CreateFrame("Slider", nil, parent)
    bar:SetWidth(12)
    bar:SetOrientation("VERTICAL")
    bar:SetValueStep(1)
    if bar.SetObeyStepOnDrag then bar:SetObeyStepOnDrag(true) end
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0, 0, 0, 0.45)
    bar:SetThumbTexture("Interface\\Buttons\\UI-ScrollBar-Knob")
    local thumb = bar:GetThumbTexture()
    if thumb then thumb:SetSize(18, 24) end
    bar:EnableMouseWheel(true)
    bar:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() - d) end)
    bar:SetScript("OnValueChanged", function(self, v)
        if self.busy then return end
        onScroll(math.floor(v + 0.5))
    end)
    function bar:Set(offset, maxOffset)
        self.busy = true
        self:SetMinMaxValues(0, math.max(0, maxOffset))
        self:SetValue(offset)
        self.busy = false
        self:SetShown(maxOffset > 0)
    end
    bar:Hide()
    return bar
end

-- Swaps a ScrollFrame's game-art scroll bar (made by UIPanelScrollFrameTemplate) for our themed one:
-- up and down arrow buttons and a slim bar in the column just right of the frame. Call it after
-- the frame is anchored. Shows only when the content is taller than the frame.
function ns.ThemedScroll(sf)
    local old = sf.ScrollBar or (sf:GetName() and _G[sf:GetName() .. "ScrollBar"])
    if old then
        old:Hide()
        old.Show = function() end
        for _, k in ipairs({ "ScrollUpButton", "ScrollDownButton" }) do
            local b = old[k]
            if b then b:Hide(); b.Show = function() end end
        end
    end
    local parent = sf:GetParent()
    local STEP = 36
    local bar
    local function Go(v)
        local max = sf:GetVerticalScrollRange()
        sf:SetVerticalScroll(math.max(0, math.min(max, v)))
    end
    local up = ns.ArrowButton(parent, "up", function() Go(sf:GetVerticalScroll() - STEP) end, 16)
    local down = ns.ArrowButton(parent, "down", function() Go(sf:GetVerticalScroll() + STEP) end, 16)
    up:SetPoint("TOPLEFT", sf, "TOPRIGHT", 4, 0)
    down:SetPoint("BOTTOMLEFT", sf, "BOTTOMRIGHT", 4, 0)
    bar = ns.MakeScrollBar(parent, function(v) Go(v) end)
    bar:SetPoint("TOP", up, "BOTTOM", 0, -2)
    bar:SetPoint("BOTTOM", down, "TOP", 0, 2)
    local function Sync()
        local max = sf:GetVerticalScrollRange()
        bar:Set(sf:GetVerticalScroll(), max)
        up:SetShown(max > 0)
        down:SetShown(max > 0)
    end
    sf:SetScript("OnScrollRangeChanged", Sync)
    sf:SetScript("OnVerticalScroll", function(self, off) self:SetVerticalScroll(off); Sync() end)
    sf:EnableMouseWheel(true)
    sf:SetScript("OnMouseWheel", function(self, d) Go(self:GetVerticalScroll() - d * STEP) end)
    sf.navBar, sf.navUp, sf.navDown = bar, up, down
    Sync()
    return bar
end

-- Buttons as wide as their labels: grows any of our buttons whose text doesn't fit (all frames below f).
function ns.FitButton(b, pad)
    if b and b.navFixed then return end
    local fs = b and b.GetFontString and b:GetFontString()
    if not fs then return end
    local need = fs:GetStringWidth() + (pad or 20)
    if need > b:GetWidth() then b:SetWidth(need) end
end
function ns.FitButtons(f, depth)
    depth = depth or 0
    if not f or depth > 6 or not f.GetChildren then return end
    for _, c in ipairs({ f:GetChildren() }) do
        if c.GetObjectType and c:GetObjectType() == "Button" and c.GetFontString and c:GetFontString()
            and (c:GetFontString():GetText() or "") ~= "" then
            ns.FitButton(c)
        end
        ns.FitButtons(c, depth + 1)
    end
end
local fitHooked = {}
function ns.FitOnShow()
    for _, n in ipairs({ "OpenMapNavKitOptions", "OpenMapNavKitRoute", "OpenMapNavKitStopPopup", "OpenMapNavKitCard",
        "OpenMapNavKitTravelMenu", "OpenMapNavKitRouteBar", "OpenMapNavKitQuestMenu", "OpenMapNavKitAddMode",
        "OpenMapNavKitQuick", "OpenMapNavKitReport", "OpenMapNavKitLevelPick", "OpenMapNavKitWelcome" }) do
        local f = _G[n]
        if f and not fitHooked[n] then
            fitHooked[n] = true
            f:HookScript("OnShow", function(self) pcall(ns.FitButtons, self); pcall(ns.StyleButtonsIn, self) end)
        end
    end
end

-- Our windows, each with its own background opacity (Options > Windows). key: saved under
-- db.winAlpha[key]; label: the name shown in Options; frames: what to fade (their backgrounds only,
-- the text stays readable). whole = true: the whole frame fades instead (the arrow).
ns.WINDOWS = {
    { key = "trip", label = "Trip Window (Map)", names = { "OpenMapNavKitRoute" } },
    { key = "tripScreen", label = "Trip Window (While You Play)", names = { "OpenMapNavKitTripScreen" }, def = 0.6 },
    { key = "search", label = "Search", names = { "OpenMapNavKitCard" } },
    { key = "popup", label = "Map Popups (Route Here, Stop Added)", names = { "OpenMapNavKitRouteBar", "OpenMapNavKitStopPopup", "OpenMapNavKitLevelPick" } },
    { key = "addbar", label = "Adding Stops Bar", names = { "OpenMapNavKitAddMode" } },
    { key = "travel", label = "Travel Types Menu", names = { "OpenMapNavKitTravelMenu" } },
    { key = "quest", label = "Right-Click and Minimap Menus", names = { "OpenMapNavKitQuestMenu", "OpenMapNavKitQuick" } },
    { key = "options", label = "Options Window", names = { "OpenMapNavKitOptions" } },
    { key = "report", label = "Report Window", names = { "OpenMapNavKitReport" } },
    { key = "welcome", label = "Welcome Window", names = { "OpenMapNavKitWelcome" }, fixed = true },
    { key = "arrow", label = "Compass", names = { "OpenMapNavKitArrow" }, whole = true },
}
function ns.WindowAlpha(key)
    if key == "welcome" then return 1 end       -- (always solid)
    local v = ns.db and ns.db.winAlpha and ns.db.winAlpha[key]
    if type(v) == "number" then return v end
    for _, w in ipairs(ns.WINDOWS) do if w.key == key and w.def then return w.def end end
    return 1
end

-- Themes (Options > Windows): one look for every NavKit window but the compass: border, background,
-- title band, buttons and the Trip window's rows.
ns.WINDOW_STYLES = {
    { key = "classic", label = "Classic", short = "The game's own dialog frames.", tip = "The game's own dialog border and red buttons." },
    { key = "game", label = "Blizzard", short = "Like the game's own windows.", tip = "The standard game window: metal frame, title bar, rock background and the game's own red buttons." },
    { key = "borderless", label = "Unbound", short = "Dark, with no frame at all.", tip = "The same dark background with no border, and plain dark buttons." },
    { key = "modern", label = "Ironforge", short = "Flat dark plate, thin edge.", tip = "A flat dark panel with a thin edge in the accent color, flat buttons and rows." },
    { key = "minimal", label = "Shade", short = "See-through, a single line.", tip = "A see-through black panel with a thin line, so the world shows through." },
    { key = "glass", label = "Dalaran Glass", short = "Translucent, softly lit.", tip = "A translucent blue-black panel with a soft edge in the accent color." },
    { key = "meter", label = "Ledger", short = "Title band, clear body, color bars.", tip = "A dark title band, an almost clear body, flat buttons and stops as flat color bars." },
}

-- Accent colors: titles, the current stop, flat buttons and edges.
ns.ACCENTS = {
    { key = "gilded", label = "Gilded", rgb = { 1, 0.82, 0.1 } },
    { key = "class", label = "Class Color", tip = "Your character's class color." },
    { key = "frostfire", label = "Frostfire", rgb = { 0.45, 0.78, 1 } },
    { key = "felfire", label = "Felfire", rgb = { 0.45, 1, 0.3 } },
    { key = "ember", label = "Ember", rgb = { 1, 0.42, 0.18 } },
    { key = "mithril", label = "Mithril", rgb = { 0.8, 0.82, 0.88 } },
    { key = "arcane", label = "Arcane", rgb = { 0.72, 0.45, 1 } },
    { key = "shadow", label = "Shadow", rgb = { 0.58, 0.48, 0.78 } },
    { key = "custom", label = "Your Own", tip = "The color set with the three sliders below." },
}
-- (your own accent: db.accentHSV = { hue, strength, brightness }, each 0 to 1)
function ns.CustomHSV()
    local v = ns.db and ns.db.accentHSV
    if type(v) == "table" then return tonumber(v[1]) or 0.55, tonumber(v[2]) or 0.7, tonumber(v[3]) or 1 end
    return 0.55, 0.7, 1
end
function ns.HSVToRGB(h, s, v)
    local i = math.floor(h * 6)
    local f = h * 6 - i
    local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
    i = i % 6
    if i == 0 then return v, t, p
    elseif i == 1 then return q, v, p
    elseif i == 2 then return p, v, t
    elseif i == 3 then return p, q, v
    elseif i == 4 then return t, p, v end
    return v, p, q
end
function ns.AccentKey()
    local k = ns.db and ns.db.accent
    for _, a in ipairs(ns.ACCENTS) do if a.key == k then return k end end
    return "gilded"
end
function ns.AccentRGB(key)
    -- (the Blizzard theme keeps the game's own gold; asking for a color by its key still gets that color)
    if not key and ns.WindowStyle and ns.WindowStyle() == "game" then return 1, 0.82, 0 end
    key = key or ns.AccentKey()
    if key == "class" then
        local _, cls = UnitClass("player")
        local c = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
        if c then return c.r, c.g, c.b end
        key = "gilded"
    end
    if key == "custom" then return ns.HSVToRGB(ns.CustomHSV()) end
    for _, a in ipairs(ns.ACCENTS) do if a.key == key and a.rgb then return a.rgb[1], a.rgb[2], a.rgb[3] end end
    return 1, 0.82, 0.1
end
local FLAT = "Interface\\Buttons\\WHITE8X8"
local STYLE_LOOK = {
    borderless = { btn = { 0.12, 0.12, 0.12, 0.9 }, btnLine = { 0, 0, 0, 0 } },
    modern = { flat = true, bg = { 0.08, 0.08, 0.1, 0.94 }, line = { 0.45, 0.45, 0.5, 0.9 },
        btn = { 0.18, 0.18, 0.22, 1 }, btnLine = { 0.5, 0.5, 0.56, 1 }, row = { 0.16, 0.16, 0.2 } },
    minimal = { flat = true, bg = { 0, 0, 0, 0.6 }, line = { 1, 1, 1, 0.35 },
        btn = { 0, 0, 0, 0.55 }, btnLine = { 1, 1, 1, 0.3 }, row = { 0.1, 0.1, 0.1 } },
    glass = { flat = true, bg = { 0.04, 0.07, 0.12, 0.6 }, line = { 0.45, 0.7, 1, 0.55 },
        btn = { 0.1, 0.18, 0.3, 0.75 }, btnLine = { 0.45, 0.7, 1, 0.6 }, row = { 0.1, 0.16, 0.28 } },
    meter = { flat = true, bg = { 0, 0, 0, 0.18 }, line = { 0, 0, 0, 0 }, band = true,
        btn = { 0.14, 0.14, 0.2, 0.85 }, btnLine = { 0, 0, 0, 0 }, row = { 0.3, 0.35, 0.55 }, rowFill = true },
}
-- the look of the current theme (nil = Classic)
function ns.ThemeLook() return STYLE_LOOK[ns.WindowStyle()] end
-- Every NavKit button (text buttons and the small X, up, down and +/- squares) shares one look: a
-- slightly rounded square with a soft shadow, in the theme's colors (or a default dark one on Classic).
-- It is drawn from plain colored strips (no backdrop, no game art), so it shows the same on every client.
local DEFAULT_BTN = { btn = { 0.15, 0.15, 0.19, 0.95 }, btnLine = { 0.5, 0.5, 0.55, 1 } }
local function BtnLook(look)
    return (look and look.btn) and look or DEFAULT_BTN
end
-- (a rounded rectangle from three overlapping strips whose corners step in by 2, 1 and 0 pixels)
local function Shape(b, sub, inset, dx, dy)
    local g = {}
    local steps = { { 2, 0 }, { 1, 1 }, { 0, 2 } }     -- { sideInset, topInset }
    for k, s in ipairs(steps) do
        local t = b:CreateTexture(nil, "BACKGROUND", nil, sub)
        local sx, sy = inset + s[1], inset + s[2]
        t:SetPoint("TOPLEFT", sx + dx, -sy + dy)
        t:SetPoint("BOTTOMRIGHT", -sx + dx, sy + dy)
        t:SetColorTexture(0, 0, 0, 0)
        g[k] = t
    end
    return g
end
local function Paint(g, r, gr, bl, a)
    for _, t in ipairs(g) do t:SetColorTexture(r, gr, bl, a) end
end
ns.RoundShape, ns.PaintShape = Shape, Paint
-- Docked to the map (ns.PlaceDocked): the window and everything in it takes the map window's own look,
-- whatever the theme and accent.
function ns.DockedFrame(f)
    for _ = 1, 6 do
        if not f then return false end
        -- (docked, or the docked pane itself: the map window's look, unless it's set to the theme)
        if f.navDocked or f.navPane then return not (ns.db and ns.db.dockTheme) end
        f = f.GetParent and f:GetParent()
    end
    return false
end
function ns.AccentFor(f)
    if ns.DockedFrame(f) then return 1, 0.82, 0 end
    return ns.AccentRGB()
end
function ns.LookFor(f)
    if ns.DockedFrame(f) then return nil end
    return ns.ThemeLook()
end
-- (the game's red button art under one of our own buttons)
local function RedArt(b, show)
    if show and not b.navRed then
        local slices = (b:GetWidth() or 0) > 24
            and { { 0, 0.09375 }, { 0.09375, 0.53125 }, { 0.53125, 0.625 } } or { { 0, 0.625 } }
        b.navRed = {}
        for k, c in ipairs(slices) do
            local t = b:CreateTexture(nil, "BACKGROUND", nil, -2)
            t:SetTexture("Interface\\Buttons\\UI-Panel-Button-Up")
            t:SetTexCoord(c[1], c[2], 0, 0.6875)
            t.navMine = true
            b.navRed[k] = t
        end
        local t = b.navRed
        if #t == 1 then
            t[1]:SetAllPoints()
        else
            t[1]:SetPoint("TOPLEFT"); t[1]:SetPoint("BOTTOMLEFT"); t[1]:SetWidth(12)
            t[3]:SetPoint("TOPRIGHT"); t[3]:SetPoint("BOTTOMRIGHT"); t[3]:SetWidth(12)
            t[2]:SetPoint("TOPLEFT", t[1], "TOPRIGHT"); t[2]:SetPoint("BOTTOMRIGHT", t[3], "BOTTOMLEFT")
        end
    end
    for _, t in ipairs(b.navRed or {}) do
        t:SetShown(show and true or false)
        if t.SetDesaturated then t:SetDesaturated(b.IsEnabled and not b:IsEnabled() or false) end
    end
end
ns.RedArt = RedArt
local function PaintBtn(b)
    if b.navNative then     -- (Blizzard theme: the game's own art; only the letters are kept gold or grey)
        if b.navRed then RedArt(b, false) end
        local fs = not b.navKind and b.GetFontString and b:GetFontString()
        if fs then
            if not b.IsEnabled or b:IsEnabled() then fs:SetTextColor(1, 0.82, 0) else fs:SetTextColor(0.5, 0.5, 0.5) end
        end
        return
    end
    local look = b.navLookT
    if not (look and b.navFill) then return end
    local ar, ag, ab = ns.AccentFor(b)
    local on = not b.IsEnabled or b:IsEnabled()
    local docked = ns.DockedFrame(b)
    local red = docked or (b.navKind and ns.WindowStyle() == "game") and true or false
    if red or b.navRed then RedArt(b, red) end
    local c = look.btn
    Paint(b.navFill, c[1], c[2], c[3], on and c[4] or c[4] * 0.5)
    -- (the same quiet pill as the Options tabs: a dark fill and a thin grey edge)
    Paint(b.navEdge, 0.3, 0.3, 0.34, on and 0.55 or 0.3)
    b.navGloss:SetColorTexture(0, 0, 0, 0)
    b.navTopLine:SetColorTexture(0, 0, 0, 0)
    b.navBotLine:SetColorTexture(0, 0, 0, 0)
    Paint(b.navShadow, 0, 0, 0, 0)
    if red then
        Paint(b.navFill, 0, 0, 0, 0)
        Paint(b.navEdge, 0, 0, 0, 0)
    end
    if b.navGlyph then
        if b.navGlyph.SetTextColor then b.navGlyph:SetTextColor(ar, ag, ab) else b.navGlyph:SetVertexColor(ar, ag, ab) end
        b.navGlyph:SetAlpha(on and 1 or 0.3)
    end
    -- (a switch button, b.navActive set: the same square as the X; only the letter shows the state,
    -- in the accent color when on, grey when off)
    if b.navActive == false and b.navGlyph then
        if b.navGlyph.SetTextColor then b.navGlyph:SetTextColor(0.5, 0.5, 0.53) else b.navGlyph:SetVertexColor(0.5, 0.5, 0.53) end
    end
    local fs = b.GetFontString and b:GetFontString()
    if fs and not b.navKind then
        if on then fs:SetTextColor(ar, ag, ab) else fs:SetTextColor(0.5, 0.5, 0.5) end
    end
end
-- (the game's own button art, whatever the client calls its parts, is made invisible)
local function HideArt(b)
    for _, k in ipairs({ "Left", "Middle", "Right", "Center" }) do
        if b[k] and b[k].SetAlpha then b[k]:SetAlpha(0); b[k].navHid = true end
    end
    for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
        local t = b[get] and b[get](b)
        if t then t:SetAlpha(0); t.navHid = true end
    end
    for _, r in ipairs({ b:GetRegions() }) do
        if r.GetObjectType and r:GetObjectType() == "Texture" and not r.navMine and r ~= b:GetHighlightTexture() then
            r:SetAlpha(0)
            r.navHid = true
        end
    end
end
-- (the other way round, for the Blizzard theme: our square goes, the game's art and highlight come back)
local function Native(b)
    b.navNative = true
    if not b.navFill then return PaintBtn(b) end
    for _, g in ipairs({ b.navShadow, b.navEdge, b.navFill }) do Paint(g, 0, 0, 0, 0) end
    for _, t in ipairs({ b.navGloss, b.navTopLine, b.navBotLine }) do t:SetColorTexture(0, 0, 0, 0) end
    if b.navGlyph then b.navGlyph:Hide() end
    for _, k in ipairs({ "Left", "Middle", "Right", "Center" }) do if b[k] and b[k].navHid then b[k]:SetAlpha(1) end end
    for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture" }) do
        local t = b[get] and b[get](b)
        if t and t.navHid then t:SetAlpha(1) end
    end
    for _, r in ipairs({ b:GetRegions() }) do if r.navHid then r:SetAlpha(1) end end
    b:SetHighlightTexture(b.navKind == "close" and "Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight"
        or "Interface\\Buttons\\UI-Panel-Button-Highlight", "ADD")
    local hl = b:GetHighlightTexture()
    if hl then
        hl:ClearAllPoints()
        hl:SetAllPoints()
        hl:SetVertexColor(1, 1, 1, 1)
        if b.navKind ~= "close" then hl:SetTexCoord(0, 0.625, 0, 0.6875) else hl:SetTexCoord(0, 1, 0, 1) end
    end
    b.navHl = nil
    PaintBtn(b)
end
-- the parts every button gets once: shadow, edge and fill, the soft highlight, the game's art hidden
local function BaseButton(b)
    if not b.navFill then
        b.navShadow = Shape(b, -8, 1, 1, -2)
        b.navEdge = Shape(b, -7, 0, 0, 0)
        b.navFill = Shape(b, -6, 1, 0, 0)
        for _, g in ipairs({ b.navShadow, b.navEdge, b.navFill }) do
            for _, t in ipairs(g) do t.navMine = true end
        end
        -- (a little depth: a lighter top half, a bright line under the top edge, a dark line above the bottom)
        b.navGloss = b:CreateTexture(nil, "BACKGROUND", nil, -5)
        b.navGloss:SetPoint("TOPLEFT", 3, -3)
        b.navGloss:SetPoint("BOTTOMRIGHT", b, "RIGHT", -3, 0)
        b.navTopLine = b:CreateTexture(nil, "BACKGROUND", nil, -4)
        b.navTopLine:SetPoint("TOPLEFT", 4, -3)
        b.navTopLine:SetPoint("TOPRIGHT", -4, -3)
        b.navTopLine:SetHeight(1)
        b.navBotLine = b:CreateTexture(nil, "BACKGROUND", nil, -4)
        b.navBotLine:SetPoint("BOTTOMLEFT", 4, 3)
        b.navBotLine:SetPoint("BOTTOMRIGHT", -4, 3)
        b.navBotLine:SetHeight(1)
        for _, t in ipairs({ b.navGloss, b.navTopLine, b.navBotLine }) do t.navMine = true end
        b:HookScript("OnDisable", PaintBtn)
        b:HookScript("OnEnable", PaintBtn)
        b:HookScript("OnMouseDown", function(self) if not self.navNative then pcall(HideArt, self) end end)
        b:HookScript("OnMouseUp", function(self) if not self.navNative then pcall(HideArt, self) end end)
    end
    if not b.navHl then
        b.navHl = true
        b:SetHighlightTexture(FLAT, "ADD")
        local hl = b:GetHighlightTexture()
        if hl then
            hl:SetTexCoord(0, 1, 0, 1)
            hl:ClearAllPoints()
            hl:SetPoint("TOPLEFT", 2, -2)
            hl:SetPoint("BOTTOMRIGHT", -2, 2)
            hl:SetVertexColor(1, 1, 1, 0.14)
        end
    end
    pcall(HideArt, b)
end
local function ThemeButton(b, look)
    if ns.WindowStyle() == "game" or ns.DockedFrame(b) then return Native(b) end
    b.navNative = nil
    b.navLookT = BtnLook(look)
    BaseButton(b)
    PaintBtn(b)
end
-- A small icon button (an X that closes or removes, an up or down arrow, a + or -): the same square
-- with a simple glyph in the accent color.
local function ThemeIcon(b, look)
    -- (Blizzard theme: a window's X made from the game's close button keeps the game's art)
    if b.navKind == "close" and (ns.WindowStyle() == "game" or ns.DockedFrame(b)) and b.GetNormalTexture
        and b:GetNormalTexture() then return Native(b) end
    b.navNative = nil
    if b.navGlyph then b.navGlyph:Show() end
    b.navLookT = BtnLook(look)
    if not b.navGlyph then
        if b.navKind == "close" then
            -- (an x from two crossed bars, so it sits exactly in the middle at any button size)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetAllPoints()
            b.navGlyph:EnableMouse(false)
            b.navGlyph.bars = {}
            local len = b:GetWidth() > 16 and 9 or 7
            for k = 1, 2 do
                local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(1, 1, 1, 1)
                t:SetSize(len, 1.5)
                t:SetPoint("CENTER")
                t:SetRotation(k == 1 and math.pi / 4 or -math.pi / 4)
                b.navGlyph.bars[k] = t
            end
            b.navGlyph.SetVertexColor = function(self, r, g, bb)
                for _, t in ipairs(self.bars) do t:SetColorTexture(r, g, bb, 1) end
            end
        elseif b.navKind == "c" then
            -- (a "C" from our own smooth-edged picture, tinted like the X: the X's size and weight,
            -- and exactly in the middle, which a font's letter isn't. Short rotated bars, used before,
            -- came out jagged at this size. Tools\ui\gen_switch_c.py makes the picture.)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetAllPoints()
            b.navGlyph:EnableMouse(false)
            local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
            t:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\SwitchC")
            t:SetSize(16, 16)
            t:SetPoint("CENTER")
            -- (left off the pixel grid, so the soft edges aren't squeezed to one side)
            if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false) end
            if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
            b.navGlyph.SetVertexColor = function(_, r, g, bb) t:SetVertexColor(r, g, bb, 1) end
        elseif b.navKind == "gear" then
            -- (a gear from our own smooth-edged picture, tinted like the X; Tools\ui\gen_gear.py makes it)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetAllPoints()
            b.navGlyph:EnableMouse(false)
            local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
            t:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\Gear")
            t:SetSize(14, 14)
            t:SetPoint("CENTER")
            if t.SetSnapToPixelGrid then t:SetSnapToPixelGrid(false) end
            if t.SetTexelSnappingBias then t:SetTexelSnappingBias(0) end
            b.navGlyph.SetVertexColor = function(_, r, g, bb) t:SetVertexColor(r, g, bb, 1) end
        elseif b.navKind == "road" then
            -- (three short stacked bars, exactly centered; b.navLevel (1 to 3) of them are lit in the
            -- accent color, the rest dim: how strongly routes keep to roads)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetSize(10, 8)
            b.navGlyph:SetPoint("CENTER")
            b.navGlyph:EnableMouse(false)
            b.navGlyph.bars = {}
            for k = 1, 3 do
                local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(1, 1, 1, 1)
                t:SetSize(10, 2)
                t:SetPoint("BOTTOM", 0, (k - 1) * 3)
                b.navGlyph.bars[k] = t
            end
            b.navGlyph.SetVertexColor = function(self, r, g, bb)
                local lv = b.navLevel or 3
                for k, t in ipairs(self.bars) do t:SetColorTexture(r, g, bb, k <= lv and 1 or 0.22) end
            end
        elseif b.navKind == "search" then
            -- (a magnifier from the game's own search-box picture, tinted like the X)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetAllPoints()
            b.navGlyph:EnableMouse(false)
            local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
            t:SetTexture("Interface\\Common\\UI-Searchbox-Icon")
            t:SetSize(12, 12)
            t:SetPoint("CENTER")
            b.navGlyph.SetVertexColor = function(_, r, g, bb) t:SetVertexColor(r, g, bb, 1) end
        elseif b.navKind == "redo" then
            -- (a circling arrow from the game's own refresh-button picture, tinted like the X: a done stop
            -- put back as the stop you're on)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetAllPoints()
            b.navGlyph:EnableMouse(false)
            local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
            t:SetTexture("Interface\\Buttons\\UI-RefreshButton")
            t:SetSize(11, 11)
            t:SetPoint("CENTER")
            b.navGlyph.SetVertexColor = function(_, r, g, bb) t:SetVertexColor(r, g, bb, 1) end
        elseif b.navKind == "plus" then
            b.navGlyph = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            b.navGlyph:SetPoint("CENTER", 0, 1)
            b.navGlyph:SetText(b.navKind == "plus" and (b.navText or "+") or "x")
        else
            -- (a small triangle built from stacked bars, so it sits exactly in the middle)
            b.navGlyph = CreateFrame("Frame", nil, b)
            b.navGlyph:SetSize(10, 5)
            b.navGlyph:SetPoint("CENTER")
            b.navGlyph:EnableMouse(false)
            b.navGlyph.bars = {}
            for k = 1, 5 do
                local t = b.navGlyph:CreateTexture(nil, "OVERLAY")
                t:SetColorTexture(1, 1, 1, 1)
                t:SetSize(k * 2, 1)
                t:SetPoint("TOP", 0, -((b.navKind == "up" and k or 6 - k) - 1))
                b.navGlyph.bars[k] = t
            end
            b.navGlyph.SetVertexColor = function(self, r, g, bb)
                for _, t in ipairs(self.bars) do t:SetColorTexture(r, g, bb, 1) end
            end
        end
        -- (the square is the whole button: the window X and the row buttons are 20 wide)
        if b.navKind == "close" and b:GetWidth() > 20 then
            b:SetSize(20, 20)
            -- (a window's X in the corner moves in a little, off the frame's border)
            local pt, rel, rp, x, y = b:GetPoint(1)
            if pt == "TOPRIGHT" and b:GetNumPoints() == 1 and x and y and math.abs(x + 2) < 1.5 and math.abs(y + 2) < 1.5 then
                b:SetPoint(pt, rel, rp, -5, -5)
            end
        end
    end
    BaseButton(b)
    PaintBtn(b)
end

ns.ThemeIcon = ThemeIcon

local function ThemeButtons(f, look, depth)
    if depth > 3 then return end
    for _, c in ipairs({ f:GetChildren() }) do
        if c.navKind then
            pcall(ThemeIcon, c, look)
            if c.GetChildren then ThemeButtons(c, look, depth + 1) end
        elseif c.GetObjectType and c:GetObjectType() == "Button" and (c.Left or c.Middle) and c.GetText then
            pcall(ThemeButton, c, look)
        elseif c.GetChildren then
            ThemeButtons(c, look, depth + 1)
        end
    end
end

function ns.StyleButton(b)
    if b then pcall(ThemeButton, b, ns.ThemeLook()) end
end
-- (the same for a small icon button: it needs b.navKind set first)
function ns.StyleIcon(b)
    if b then pcall(ThemeIcon, b, ns.ThemeLook()) end
end
-- (buttons made after the window was themed, and windows that aren't in the themed list)
function ns.StyleButtonsIn(f)
    if f and f.GetChildren then ThemeButtons(f, ns.ThemeLook(), 1) end
end

-- A slim header strip (and an optional footer strip) for a window, like a damage-meter header:
-- a dark band with the title on the left and small controls on the right, a dim line under it.
-- cfg.h = header height (24), cfg.foot = footer height (none if nil). The strips sit inside the
-- window's border, so they re-fit when the theme changes (see StyleOne).
function ns.TitleBar(f, cfg)
    cfg = cfg or {}
    f.navBarH = cfg.h or 24
    f.navFootH = cfg.foot
    if not f.navBar then
        f.navBar = f:CreateTexture(nil, "BACKGROUND", nil, 2)
        f.navBarLine = f:CreateTexture(nil, "BACKGROUND", nil, 3)
        f.navBar:SetColorTexture(0, 0, 0, 0.45)
        f.navBarLine:SetColorTexture(0.3, 0.3, 0.34, 0.55)
        f.navBarLine:SetHeight(1)
    end
    if f.navFootH and not f.navFoot then
        f.navFoot = f:CreateTexture(nil, "BACKGROUND", nil, 2)
        f.navFootLine = f:CreateTexture(nil, "BACKGROUND", nil, 3)
        f.navFoot:SetColorTexture(0, 0, 0, 0.35)
        f.navFootLine:SetColorTexture(0.3, 0.3, 0.34, 0.55)
        f.navFootLine:SetHeight(1)
    end
    ns.FitTitleBar(f)
    return f.navBar
end
function ns.FitTitleBar(f)
    if not f.navBar then return end
    local skin = (f.navSkin and f.navSkin:IsShown()) or (f.navMapSkin and f.navMapSkin:IsShown())
    local inset = (skin or (ns.ThemeLook and ns.ThemeLook())) and 1 or 4
    f.navBar:ClearAllPoints()
    f.navBar:SetPoint("TOPLEFT", inset, -inset)
    f.navBar:SetPoint("TOPRIGHT", -inset, -inset)
    -- (in the game's frame the title and its buttons sit in that frame's own title strip)
    f.navBar:SetHeight(skin and 22 or f.navBarH)
    f.navBar:SetAlpha(skin and 0 or 1)
    f.navBarLine:SetAlpha(skin and 0 or 1)
    f.navBarLine:ClearAllPoints()
    f.navBarLine:SetPoint("TOPLEFT", f.navBar, "BOTTOMLEFT")
    f.navBarLine:SetPoint("TOPRIGHT", f.navBar, "BOTTOMRIGHT")
    if f.navFoot then
        f.navFoot:ClearAllPoints()
        local fi = skin and 4 or inset
        f.navFoot:SetPoint("BOTTOMLEFT", fi, fi)
        f.navFoot:SetPoint("BOTTOMRIGHT", -fi, fi)
        f.navFoot:SetHeight(f.navFootH)
        f.navFootLine:ClearAllPoints()
        f.navFootLine:SetPoint("BOTTOMLEFT", f.navFoot, "TOPLEFT")
        f.navFootLine:SetPoint("BOTTOMRIGHT", f.navFoot, "TOPRIGHT")
    end
end

function ns.WindowStyle()
    local k = ns.db and ns.db.winStyle
    return (k and (k == "classic" or k == "game" or STYLE_LOOK[k])) and k or "classic"
end
-- The Blizzard theme's frame: the game's own window template, laid just under our window.
local function SkinLevel(f) if f.navSkin then f.navSkin:SetFrameLevel(math.max(0, f:GetFrameLevel() - 1)) end end
local function Skin(f)
    if f.navSkin == nil then
        if f:GetFrameLevel() < 2 then f:SetFrameLevel(2) end
        local ok, s = pcall(CreateFrame, "Frame", nil, f, "BasicFrameTemplate")
        f.navSkin = ok and s or false
        if f.navSkin then
            s:SetAllPoints()
            if s.CloseButton then s.CloseButton:Hide() end
            f:HookScript("OnShow", SkinLevel)
        end
    end
    return f.navSkin
end
-- The frame of the map window itself, for a docked window: Blizzard's metal border without the portrait
-- (WoW Forever draws it in bronze) over its rock background.
local function MapSkin(f)
    if f.navMapSkin == nil then
        f.navMapSkin = false
        if f:GetFrameLevel() < 2 then f:SetFrameLevel(2) end
        local util = _G.NineSliceUtil
        local layout = "ButtonFrameTemplateNoPortrait"
        if util and util.GetLayout and util.GetLayout(layout) then
            local holder = CreateFrame("Frame", nil, f)
            holder:SetAllPoints()
            local ok, nine = pcall(CreateFrame, "Frame", nil, holder, "NineSlicePanelTemplate")
            if ok and nine and pcall(util.ApplyLayoutByName, nine, layout) then
                nine:SetAllPoints()
                local bg = holder:CreateTexture(nil, "BACKGROUND", nil, -8)
                bg:SetPoint("TOPLEFT", 6, -21)
                bg:SetPoint("BOTTOMRIGHT", -2, 3)
                bg:SetTexture("Interface\\FrameGeneral\\UI-Background-Rock", "REPEAT", "REPEAT")
                bg:SetHorizTile(true)
                bg:SetVertTile(true)
                local shade = holder:CreateTexture(nil, "BACKGROUND", nil, -7)
                shade:SetAllPoints(bg)
                shade:SetColorTexture(0, 0, 0, 0.4)     -- (the rock darkened, so the small print reads)
                holder.nine = nine
                f.navMapSkin = holder
                f:HookScript("OnShow", function()
                    local level = math.max(0, f:GetFrameLevel() - 1)
                    holder:SetFrameLevel(level)
                    nine:SetFrameLevel(level)
                end)
            else
                holder:Hide()
            end
        end
    end
    if f.navMapSkin then
        local level = math.max(0, f:GetFrameLevel() - 1)
        f.navMapSkin:SetFrameLevel(level)
        f.navMapSkin.nine:SetFrameLevel(level)
    end
    return f.navMapSkin
end
local function StyleOne(f)
    if not (f and f.SetBackdrop and f.GetBackdrop) then return end
    if not f.navOrig then
        local ok, bd = pcall(f.GetBackdrop, f)
        if not (ok and bd) then return end
        local r, g, b, a = 1, 1, 1, 1
        local ok2, r1, g1, b1, a1 = pcall(f.GetBackdropColor, f)
        if ok2 and r1 then r, g, b, a = r1, g1, b1, a1 or 1 end
        local br, bg, bb, ba = 1, 1, 1, 1
        local ok3, r2, g2, b2, a2 = pcall(f.GetBackdropBorderColor, f)
        if ok3 and r2 then br, bg, bb, ba = r2, g2, b2, a2 or 1 end
        if f.navBg then r, g, b, a, br, bg, bb, ba = unpack(f.navBg) end
        f.navOrig = { bd = bd, col = { r, g, b, a, br, bg, bb, ba } }
    end
    -- (docked, a window is a section of the pane: no frame or background of its own)
    local st = f.navDocked and not (ns.db and ns.db.dockTheme) and "game" or ns.WindowStyle()
    local o = f.navOrig
    local look = STYLE_LOOK[st]
    if f.navMapSkin and not f.navPane then f.navMapSkin:Hide() end
    -- (windows with a title bar get the game's frame; the small popups keep the game's dialog border)
    local skin = not f.navDocked and st == "game" and f.navBar and Skin(f) or nil
    if f.navSkin then f.navSkin:SetShown(skin and true or false); SkinLevel(f) end
    if skin or f.navDocked then
        f:SetBackdrop(nil)
        f.navBg = { unpack(o.col) }
    elseif not look then
        f:SetBackdrop(o.bd)
        f.navBg = { unpack(o.col) }
    elseif not look.flat then
        local bd = {}
        for k, v in pairs(o.bd) do bd[k] = v end
        bd.edgeFile, bd.edgeSize = nil, nil
        bd.insets = { left = 0, right = 0, top = 0, bottom = 0 }
        f:SetBackdrop(bd)
        f.navBg = { o.col[1], o.col[2], o.col[3], o.col[4], 0, 0, 0, 0 }
    else
        f:SetBackdrop({ bgFile = FLAT, edgeFile = FLAT, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } })
        local ar, ag, ab = ns.AccentRGB()
        -- (Ironforge and Dalaran Glass take their edge from the accent color)
        local lr, lg, lb = look.line[1], look.line[2], look.line[3]
        if st == "modern" or st == "glass" then lr, lg, lb = ar, ag, ab end
        f.navBg = { look.bg[1], look.bg[2], look.bg[3], look.bg[4], lr, lg, lb, look.line[4] }
    end
    if f.navTitle then f.navTitle:SetTextColor(ns.AccentFor(f)) end
    -- (a thin light outline on every window that has no line of its own)
    if not f.navOutline then
        f.navOutline = {}
        for k = 1, 4 do
            local t = f:CreateTexture(nil, "OVERLAY", nil, 7)
            if k == 1 then t:SetPoint("TOPLEFT"); t:SetPoint("TOPRIGHT"); t:SetHeight(1)
            elseif k == 2 then t:SetPoint("BOTTOMLEFT"); t:SetPoint("BOTTOMRIGHT"); t:SetHeight(1)
            elseif k == 3 then t:SetPoint("TOPLEFT"); t:SetPoint("BOTTOMLEFT"); t:SetWidth(1)
            else t:SetPoint("TOPRIGHT"); t:SetPoint("BOTTOMRIGHT"); t:SetWidth(1) end
            f.navOutline[k] = t
        end
    end
    do
        local show = not (look and look.flat and look.line[4] > 0)
        local ar, ag, ab = ns.AccentRGB()
        for _, t in ipairs(f.navOutline) do
            t:SetColorTexture(0.22, 0.22, 0.26, 0.5)   -- (close to the window background: subtle)
            t:SetShown(show and not skin and not f.navDocked)
        end
    end
    if f.navSolid then f.navSolid:SetShown(not skin and not f.navDocked and (not look or not look.flat)) end
    if f.navSkinned then f.navSkinned(skin and true or false) end
    ThemeButtons(f, look, 1)
    if f.navDockPaint then f.navDockPaint() end
    -- (Meter: a dark band behind the title, with a thin line under it)
    if look and look.band and not f.navBand and not f.navBar then
        f.navBand = f:CreateTexture(nil, "BACKGROUND", nil, 1)
        f.navBand:SetPoint("TOPLEFT", 1, -1)
        f.navBand:SetPoint("TOPRIGHT", -1, -1)
        f.navBand:SetHeight(26)
        f.navBand:SetColorTexture(0, 0, 0, 0.6)
        f.navBandLine = f:CreateTexture(nil, "BORDER")
        f.navBandLine:SetPoint("TOPLEFT", f.navBand, "BOTTOMLEFT")
        f.navBandLine:SetPoint("TOPRIGHT", f.navBand, "BOTTOMRIGHT")
        f.navBandLine:SetHeight(1)
    end
    if f.navBand then
        local ar, ag, ab = ns.AccentRGB()
        f.navBandLine:SetColorTexture(ar, ag, ab, 0.6)
        local band = look and look.band and not f.navBar
        f.navBand:SetShown(band and true or false)
        f.navBandLine:SetShown(band and true or false)
    end
    if f.navBar then ns.FitTitleBar(f) end
end
local function FadeOne(f, a, whole)
    if not f then return end
    if whole then f:SetAlpha(math.max(0.2, a)) return end
    if f.SetBackdropColor then
        if not f.navBg then
            local r, g, b, ba = 1, 1, 1, 1
            if f.GetBackdropColor then
                local ok, r1, g1, b1, a1 = pcall(f.GetBackdropColor, f)
                if ok and r1 then r, g, b, ba = r1, g1, b1, a1 or 1 end
            end
            local br, bg, bb, bba = 1, 1, 1, 1
            if f.GetBackdropBorderColor then
                local ok, r1, g1, b1, a1 = pcall(f.GetBackdropBorderColor, f)
                if ok and r1 then br, bg, bb, bba = r1, g1, b1, a1 or 1 end
            end
            f.navBg = { r, g, b, ba, br, bg, bb, bba }
        end
        local c = f.navBg
        pcall(f.SetBackdropColor, f, c[1], c[2], c[3], c[4] * a)
        pcall(f.SetBackdropBorderColor, f, c[5], c[6], c[7], c[8] * math.max(a, 0.35))
    end
    if f.navSkin then f.navSkin:SetAlpha(a) end
    if f.navSolid then
        f.navSolidA = f.navSolidA or f.navSolid:GetAlpha()
        f.navSolid:SetAlpha(f.navSolidA * a)
    end
end
function ns.ApplyWindowAlpha(key)
    for _, w in ipairs(ns.WINDOWS) do
        if not key or w.key == key then
            for _, n in ipairs(w.names) do FadeOne(_G[n], ns.WindowAlpha(w.key), w.whole) end
        end
    end
    if ns.StylePane and (not key or key == "search") then ns.StylePane() end
end
function ns.ApplyWindowStyle()
    for _, w in ipairs(ns.WINDOWS) do
        if not w.whole then
            for _, n in ipairs(w.names) do
                local f = _G[n]
                if f then pcall(StyleOne, f); FadeOne(f, ns.WindowAlpha(w.key), w.whole) end
            end
        end
    end
    if ns.StylePane then ns.StylePane() end
end
----------------------------------------------------------------------
-- Docked to the map window (the map's round Dock to Map button)
----------------------------------------------------------------------
do
    local DOCK_W, DOCK_MIN, DOCK_MAX, TRIP_MIN = 360, 300, 600, 140
    -- (the pane's title bar, its frame on the left and right and at the foot, and the gap the divider sits in)
    local TOP_H, EDGE_L, EDGE_R, EDGE_B, GAP = 24, 6, 4, 4, 8
    local EDGES = EDGE_L + EDGE_R
    local function WantW() return math.max(DOCK_MIN, math.min(DOCK_MAX, ns.db and ns.db.dockW or DOCK_W)) end
    local DOCKED = { { name = "OpenMapNavKitCard", key = "search" }, { name = "OpenMapNavKitRoute", key = "trip" } }
    local pane_of                -- (the pane, once made)
    function ns.SetDocked(f, on)
        on = on and true or nil
        if f.navDocked == on then return end
        if on then f.navW, f.navH = f:GetSize() end
        f.navDocked = on
        local b = f.navBounds
        if f.navGrip then
            f.navGrip:SetShown(not on)
            if f.SetResizeBounds then f:SetResizeBounds(on and DOCK_MIN or b[1], on and 80 or b[2], (not on) and b[3] or nil, (not on) and b[4] or nil)
            elseif f.SetMinResize then f:SetMinResize(on and DOCK_MIN or b[1], on and 80 or b[2]) end
        end
        if on then
            f:SetWidth(WantW())
        else
            if f.navW then f:SetSize(f.navW, f.navNatural or f.navH) end
            if pane_of and f:GetParent() == pane_of() then f:SetParent(WorldMapFrame) end
            if f.navHome then f.navHome() end
            f.navRoom = nil
            if f.navLayout then f.navLayout(f:GetWidth(), f:GetHeight()) end
        end
        pcall(StyleOne, f)
        for _, w in ipairs(ns.WINDOWS) do
            if w.names[1] == f:GetName() then FadeOne(f, ns.WindowAlpha(w.key)) end
        end
    end
    -- One column the full height of the map window: an OnMyWay GPS header, Search, then the Trip window
    -- taking the rest (either one alone takes it all). db.dockSide: "left", "right" or nil (Auto);
    -- db.dockW: its width; db.dockSplit: Search's height. In a window the map is kept from being dragged
    -- so far that the column would leave the screen. On a full-screen map nothing is left beside it, so
    -- the map is scaled down and moved over to make room.
    local placing
    local fitted          -- the full-screen map as we found it: { k = our scale, pts = its anchors }
    local clamp           -- the windowed map's clamp as we found it: { on, l, r, t, b }
    local clampL, clampR = 0, 0
    local clamping
    local autoSide        -- (Auto's pick, kept while the map is open so dragging it doesn't flip the column)
    local pane, split, grips
    local function CanMove(map)
        if InCombatLockdown() and map.IsProtected and map:IsProtected() then return false end
        if IsInInstance then
            local inside, kind = IsInInstance()
            if inside and (kind == "pvp" or kind == "arena") then return false end   -- (left to the game there)
        end
        return true
    end
    local function Unfit()
        local map = WorldMapFrame
        if not (fitted and CanMove(map)) then return end
        if math.abs(map:GetScale() - fitted.k) < 0.001 then map:SetScale(1) end
        if map.IsMaximized and map:IsMaximized() and fitted.pts[1] then
            local w, h = map:GetSize()
            map:ClearAllPoints()
            for _, p in ipairs(fitted.pts) do map:SetPoint(unpack(p, 1, 5)) end
            map:SetSize(w, h)
        end
        fitted = nil
    end
    local function Fit(side, cw)
        local map = WorldMapFrame
        if not CanMove(map) then return end
        if not fitted then
            fitted = { pts = {} }
            for i = 1, map:GetNumPoints() do fitted.pts[i] = { map:GetPoint(i) } end
        end
        local w, h = map:GetSize()
        local k = math.min(1, UIParent:GetWidth() / (w + cw + 2))
        -- (offsets are in the map's own units, so half the column's width centers the pair)
        local x = (cw + 2) / 2 * (side == "left" and 1 or -1)
        fitted.k = k
        local p, rel, rp, px = map:GetPoint(1)
        if math.abs(map:GetScale() - k) < 0.001 and map:GetNumPoints() == 1 and p == "CENTER" and rel == UIParent
            and rp == "CENTER" and math.abs((px or 0) - x) < 0.5 then return end
        map:SetScale(k)
        map:ClearAllPoints()
        map:SetPoint("CENTER", UIParent, "CENTER", x, 0)
        map:SetSize(w, h)
    end
    local function ApplyClamp()
        local map = WorldMapFrame
        if not (clamp and map.SetClampRectInsets and CanMove(map)) then return end
        clamping = true
        map:SetClampedToScreen(true)
        map:SetClampRectInsets(clampL, clampR, 0, 0)
        clamping = nil
    end
    local function Clamp(side, cw)
        local map = WorldMapFrame
        if not (map.SetClampRectInsets and CanMove(map)) then return end
        if not clamp then
            local l, r, t, b = 0, 0, 0, 0
            if map.GetClampRectInsets then l, r, t, b = map:GetClampRectInsets() end
            clamp = { on = map.IsClampedToScreen and map:IsClampedToScreen() or false, l, r, t, b }
        end
        -- (the clamp's rectangle reaches out past the map by the column on that side)
        clampL, clampR = side == "left" and -(cw + 2) or 0, side == "right" and cw + 2 or 0
        ApplyClamp()
    end
    local function Unclamp()
        local map = WorldMapFrame
        if not (clamp and CanMove(map)) then return end
        local c = clamp
        clamp = nil
        map:SetClampRectInsets(c[1] or 0, c[2] or 0, c[3] or 0, c[4] or 0)
        map:SetClampedToScreen(c.on and true or false)
    end
    -- (Auto: left on a full-screen map, else the side of the map with more room)
    local function Side(max, cw)
        local side = ns.db and ns.db.dockSide
        if side then return side end
        if max then return "left" end
        if autoSide then return autoSide end
        local l, r = WorldMapFrame:GetLeft(), WorldMapFrame:GetRight()
        if not (l and r) then return "right" end
        local s = WorldMapFrame:GetEffectiveScale()
        local screen = UIParent:GetWidth() * UIParent:GetEffectiveScale()
        autoSide = (screen - r * s >= cw * s or screen - r * s >= l * s) and "right" or "left"
        return autoSide
    end

    -- (the pane and its drag handles, made the first time the column is shown)
    local function Handle(tip, onDrag)
        local h = CreateFrame("Button", nil, WorldMapFrame)
        h:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
        local hl = h:GetHighlightTexture()
        local function Stop() h:SetScript("OnUpdate", nil) end
        h:SetScript("OnMouseDown", function(self)
            if not GetCursorPosition then return end
            local step = onDrag(self, GetCursorPosition())
            h:SetScript("OnUpdate", function()
                step(GetCursorPosition())
                ns.PlaceDocked()
            end)
        end)
        h:SetScript("OnMouseUp", Stop)
        h:SetScript("OnHide", Stop)
        h:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(tip)
            GameTooltip:AddLine("Drag: resize.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        h:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return h
    end
    local columnSide, columnW = "left", DOCK_W
    -- The pane's look: the map window's frame, or (Options > Theme) the add-on's own theme.
    function ns.StylePane()
        if not pane then return end
        local theme = ns.db and ns.db.dockTheme
        if theme then
            if pane.navMapSkin then pane.navMapSkin:Hide() end
            pcall(StyleOne, pane)
            -- (never see-through here, whatever the opacity setting or the theme: it's hard to read over the game)
            FadeOne(pane, 1)
            local c = pane.navBg
            if c and pane:GetBackdrop() then
                pane:SetBackdropColor(c[1], c[2], c[3], 1)
                pane.navBacking:SetShown(not (pane.navSkin and pane.navSkin:IsShown()))
            else
                pane.navBacking:Hide()
            end
        else
            pane.navBacking:Hide()
            pane:SetBackdrop(nil)
            if pane.navSkin then pane.navSkin:Hide() end
            for _, t in ipairs(pane.navOutline or {}) do t:Hide() end
            local skin = MapSkin(pane)
            if skin then skin:Show() end
            ns.FitTitleBar(pane)
        end
        pane.navTitle:SetTextColor(ns.AccentFor(pane))
        -- (the divider and the drag edges: gold in the map's look, the accent color in the theme's)
        if split then
            local r, g, b = ns.AccentFor(pane)
            split.navLine:SetColorTexture(r, g, b, 0.45)
            for _, h in ipairs({ split, grips.LEFT, grips.RIGHT }) do
                local hl = h:GetHighlightTexture()
                if hl then hl:SetVertexColor(r, g, b, 0.3) end
            end
        end
        if ns.StyleIcon then ns.StyleIcon(pane.navX) end
    end
    local function Chrome()
        if pane then return end
        pane = CreateFrame("Frame", "OnMyWayGPSDockPane", WorldMapFrame, "BackdropTemplate")
        pane.navPane = true
        pane_of = function() return pane end
        pane:EnableMouse(true)
        local card = _G.OpenMapNavKitCard or _G.OpenMapNavKitRoute
        local o = card and card.navOrig
        if o then
            -- (kept as the pane's own, since the map look takes the backdrop off before the theme ever sees it)
            pane.navOrig = { bd = o.bd, col = o.col }
        end
        ns.TitleBar(pane, { h = TOP_H })
        pane.navBacking = pane:CreateTexture(nil, "BACKGROUND", nil, -8)
        pane.navBacking:SetPoint("TOPLEFT", 3, -3)
        pane.navBacking:SetPoint("BOTTOMRIGHT", -3, 3)
        pane.navBacking:SetColorTexture(0.04, 0.04, 0.05, 1)
        pane.navTitle = pane:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        pane.navTitle:SetPoint("CENTER", pane.navBar, "CENTER")
        pane.navTitle:SetText("OnMyWay GPS")
        local x = CreateFrame("Button", nil, pane, "UIPanelCloseButton")
        x.navKind = "close"
        x:SetSize(22, 22)
        x:SetPoint("RIGHT", pane.navBar, "RIGHT", -2, 0)
        x:SetScript("OnClick", function()
            local c = _G.OpenMapNavKitCard
            if c then c:Hide() end
            if ns.CloseMapTrip then ns.CloseMapTrip() end
        end)
        x:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Close")
            GameTooltip:AddLine("Click: close the whole pane. The round Dock to Map button brings it back.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        x:SetScript("OnLeave", function() GameTooltip:Hide() end)
        pane.navX = x
        ns.StylePane()

        local function Width(self, x0)
            local map = WorldMapFrame
            local u = UIParent:GetEffectiveScale()
            local start = (columnW + EDGES) * map:GetEffectiveScale() / u     -- (the pane as wide as it looks)
            local max = map.IsMaximized and map:IsMaximized()
            local edge = self.navEdge
            -- (dragging an edge away from the pane's middle widens it)
            local dir = edge == "RIGHT" and 1 or -1
            return function(x)
                local p = start + dir * (x - x0) / u
                local w = p / (map:GetEffectiveScale() / u)
                if max then
                    local screen, mw = UIParent:GetWidth(), map:GetWidth()
                    w = p
                    if mw + w + 2 > screen then w = p * (mw + 2) / math.max(1, screen - p) end
                end
                ns.db.dockW = math.floor(math.max(DOCK_MIN, math.min(DOCK_MAX, w - EDGES)) + 0.5)
            end
        end
        -- (both edges drag: the outer one can be against the screen's edge)
        grips = { LEFT = Handle("Pane Width", Width), RIGHT = Handle("Pane Width", Width) }
        grips.LEFT.navEdge, grips.RIGHT.navEdge = "LEFT", "RIGHT"
        split = Handle("Search and Trip Heights", function(_, _, y0)
            local c = _G.OpenMapNavKitCard
            local start, s = c:GetHeight(), c:GetEffectiveScale()
            return function(_, y) ns.db.dockSplit = math.floor(math.max(200, start + (y0 - y) / s) + 0.5) end
        end)
        local line = split:CreateTexture(nil, "ARTWORK")
        line:SetPoint("LEFT", 2, 0)
        line:SetPoint("RIGHT", -2, 0)
        line:SetHeight(2)
        split.navLine = line
        ns.StylePane()
    end
    local function HideChrome()
        if pane then pane:Hide(); split:Hide(); grips.LEFT:Hide(); grips.RIGHT:Hide() end
    end

    local function Layout(column)
        local map = WorldMapFrame
        local max = map.IsMaximized and map:IsMaximized() and true or false
        local cw = WantW()
        if not max and map.GetEffectiveScale then
            local rel = map:GetEffectiveScale() / UIParent:GetEffectiveScale()
            cw = math.max(DOCK_MIN, math.min(cw, math.floor(UIParent:GetWidth() / rel - map:GetWidth() - 2 - EDGES)))
        end
        local side = Side(max, cw + EDGES)
        columnSide, columnW = side, cw
        if max then
            pcall(Unclamp)
            pcall(Fit, side, cw + EDGES)
        else
            pcall(Unfit)
            pcall(Clamp, side, cw + EDGES)
        end
        Chrome()
        -- (one strata for the pane and everything on it. A section left in a lower one is drawn behind the
        -- pane's background and looks blank: the Trip window keeps DIALOG while Search takes a full-screen
        -- map's strata)
        local order = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
        local strata = map:GetFrameStrata()
        if (order[strata] or 0) < order.DIALOG then strata = "DIALOG"
        elseif strata == "FULLSCREEN" then strata = "FULLSCREEN_DIALOG" end
        local level = map:GetFrameLevel() + 5
        pane:ClearAllPoints()
        if side == "right" then pane:SetPoint("TOPLEFT", map, "TOPRIGHT", 2, 0)
        else pane:SetPoint("TOPRIGHT", map, "TOPLEFT", -2, 0) end
        pane:SetSize(cw + EDGES, map:GetHeight())
        pane:SetFrameStrata(strata)
        pane:SetFrameLevel(level)
        if not pane:IsShown() then pane:Show(); ns.StylePane() end
        local rest = map:GetHeight() - TOP_H - EDGE_B
        for i, f in ipairs(column) do
            local h = rest
            if #column == 2 and i == 1 then
                local want = ns.db.dockSplit or f.navNatural or f:GetHeight()
                h = math.max(f.navMin or 200, math.min(want, rest - GAP - TRIP_MIN))
            elseif i == 2 then
                h = math.max(TRIP_MIN, rest - column[1]:GetHeight() - GAP)
            end
            -- (a child of the pane, so it can never be drawn behind the pane's background)
            if f:GetParent() ~= pane then f:SetParent(pane) end
            if f:GetFrameStrata() ~= strata then f:SetFrameStrata(strata) end
            f:ClearAllPoints()
            if i == 1 then f:SetPoint("TOPLEFT", pane, "TOPLEFT", EDGE_L, -TOP_H)
            else f:SetPoint("TOPLEFT", column[1], "BOTTOMLEFT", 0, -GAP) end
            if f:GetFrameLevel() ~= level + 5 then f:SetFrameLevel(level + 5) end
            if math.abs(f:GetWidth() - cw) > 0.5 then f:SetWidth(cw) end
            -- (the Trip window shows as many stops as its room holds)
            if f.navTrip and math.abs((f.navRoom or 0) - h) > 0.5 then
                f.navRoom = h
                if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
            end
            if math.abs(f:GetHeight() - h) > 0.5 then f:SetHeight(h) end
            if f.navLayout then f.navLayout(cw, h) end
        end
        -- (width handles: the edge against the map only, on a full screen; both edges in a window)
        local inner = side == "right" and "LEFT" or "RIGHT"
        for edge, grip in pairs(grips) do
            grip:SetFrameStrata(strata)
            grip:SetFrameLevel(level + 40)
            grip:ClearAllPoints()
            grip:SetPoint("TOP", pane, "TOP" .. edge, 0, -TOP_H)
            grip:SetPoint("BOTTOM", pane, "BOTTOM" .. edge, 0, 8)
            grip:SetWidth(10)
            grip:SetShown(not max or edge == inner)
        end
        if #column == 2 then
            split:SetFrameStrata(strata)
            split:SetFrameLevel(level + 40)
            split:ClearAllPoints()
            split:SetPoint("LEFT", column[1], "BOTTOMLEFT", 4, -GAP / 2)
            split:SetPoint("RIGHT", column[1], "BOTTOMRIGHT", -4, -GAP / 2)
            split:SetHeight(12)
            split:Show()
        else
            split:Hide()
        end
    end
    function ns.PlaceDocked()
        if placing or not WorldMapFrame then return end
        placing = true
        local want = ns.db and ns.db.dockMap and true or false
        local column = {}
        for _, d in ipairs(DOCKED) do
            local f = _G[d.name]
            if f then
                pcall(ns.SetDocked, f, want and not ns.IsAlone(f))
                if f.navDocked and f:IsShown() then column[#column + 1] = f end
            end
        end
        if not (want and #column > 0) then
            -- (both closed: back on the map, so showing one again is seen at once, not inside a hidden pane)
            for _, d in ipairs(DOCKED) do
                local f = _G[d.name]
                if f and pane_of and f:GetParent() == pane_of() then f:SetParent(WorldMapFrame) end
            end
            HideChrome()
            autoSide = nil
            pcall(Unfit)
            pcall(Unclamp)
        elseif WorldMapFrame:IsShown() then
            local ok, err = pcall(Layout, column)
            if not ok and geterrorhandler then geterrorhandler()(err) end
        end
        placing = nil
    end
    function ns.ToggleDock()
        if not ns.db then return end
        -- (docked but closed with the pane's X: the button brings the pane back instead of undocking)
        local c, t = _G.OpenMapNavKitCard, _G.OpenMapNavKitRoute
        local closed = ns.db.dockMap and not (c and c:IsShown()) and not (t and t:IsShown())
        if not closed then ns.db.dockMap = (not ns.db.dockMap) or nil end
        autoSide = nil
        local card = _G.OpenMapNavKitCard
        if ns.db.dockMap then
            ns.db.dockSearchOpen = true
            if card and WorldMapFrame:IsShown() then
                if ns.IsAlone(card) then ns.BackOnMap(card) end
                card:Show()
            end
            if ns.ShowMapTrip then ns.ShowMapTrip() end
        end
        ns.PlaceDocked()
        if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
        ns.PlaceDocked()
    end
    ns.DOCK_SIDES = { { label = "Auto" }, { key = "left", label = "Left" }, { key = "right", label = "Right" } }
    function ns.DockSideLabel()
        for _, s in ipairs(ns.DOCK_SIDES) do if s.key == (ns.db and ns.db.dockSide) then return s.label end end
        return "Auto"
    end
    function ns.NextDockSide()
        if not ns.db then return end
        for i, s in ipairs(ns.DOCK_SIDES) do
            if s.key == ns.db.dockSide then ns.db.dockSide = ns.DOCK_SIDES[i % #ns.DOCK_SIDES + 1].key break end
        end
        autoSide = nil
        ns.PlaceDocked()
    end
    -- (the map can be moved and resized while open, so the column is laid out again a few times a second)
    local w = CreateFrame("Frame")
    w:RegisterEvent("PLAYER_LOGIN")
    w:SetScript("OnEvent", function()
        if not WorldMapFrame then return end
        local function Soon()
            autoSide = nil
            C_Timer.After(0, function() if ns.db and (ns.db.dockMap or fitted) then ns.PlaceDocked() end end)
        end
        for _, method in ipairs({ "Maximize", "Minimize", "UpdateMaximizedSize" }) do
            if WorldMapFrame[method] then hooksecurefunc(WorldMapFrame, method, Soon) end
        end
        -- (something else setting the map's clamp while docked: ours goes straight back, before a drag)
        if WorldMapFrame.SetClampRectInsets then
            hooksecurefunc(WorldMapFrame, "SetClampRectInsets", function() if clamp and not clamping then ApplyClamp() end end)
        end
        WorldMapFrame:HookScript("OnHide", function() autoSide = nil end)
        -- (the first time the map opens after login the Trip section could come up blank until it was
        -- closed and opened again, so it's done once for you)
        local redrawn
        local function Redraw()
            local t = _G.OpenMapNavKitRoute
            if redrawn or not (t and t.navDocked and t:IsShown() and WorldMapFrame:IsShown()) then return end
            redrawn = true
            t.selfHide = true
            t:Hide()
            t.selfHide = nil
            t:Show()
            if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
            ns.PlaceDocked()
        end
        WorldMapFrame:HookScript("OnShow", function()
            C_Timer.After(0, function()
                local card = _G.OpenMapNavKitCard
                local open = ns.db and ns.db.dockMap and ns.db.dockSearchOpen and card and WorldMapFrame:IsShown()
                if open then card:Show() end
                if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
                if open and ns.ShowMapTrip then ns.ShowMapTrip() end     -- (the pane comes back whole)
                ns.PlaceDocked()
                C_Timer.After(0.1, Redraw)
            end)
        end)
        local watch, t = CreateFrame("Frame", nil, WorldMapFrame), 0
        watch:SetScript("OnUpdate", function(_, e)
            t = t + e
            if t < 0.3 then return end
            t = 0
            if ns.db and (ns.db.dockMap or fitted or clamp) then ns.PlaceDocked() end
        end)
    end)
end

-- (frames made later, the first time they open, get their opacity then)
local alphaHooked = {}
function ns.HookWindowAlpha()
    for _, w in ipairs(ns.WINDOWS) do
        for _, n in ipairs(w.names) do
            local f = _G[n]
            if f and not alphaHooked[n] then
                alphaHooked[n] = true
                if not w.whole then pcall(StyleOne, f) end
                FadeOne(f, ns.WindowAlpha(w.key), w.whole)
                f:HookScript("OnShow", function() FadeOne(f, ns.WindowAlpha(w.key), w.whole) end)
            end
        end
    end
end

-- Put a popup beside the button that opened it: on the side with more room (left or right), and
-- growing upward when the button is in the lower half of the screen, so it never runs off the bottom.
function ns.PlacePopup(f, anchor)
    f:ClearAllPoints()
    local ax, ay = anchor:GetCenter()
    local as, us = anchor:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if not (ax and ay) then f:SetPoint("CENTER") return end
    ax, ay = ax * as, ay * as
    local sw, sh = UIParent:GetWidth() * us, UIParent:GetHeight() * us
    local right = ax <= sw / 2
    local up = ay < sh / 2
    local v = up and "BOTTOM" or "TOP"
    if right then
        f:SetPoint(v .. "LEFT", anchor, v .. "RIGHT", 6, 0)
    else
        f:SetPoint(v .. "RIGHT", anchor, v .. "LEFT", -6, 0)
    end
end

-- Coordinates always go on their own line, under the place name (grey).
function ns.Coords(x, y)
    return ("|cffaaaaaa%.1f, %.1f|r"):format((x or 0) * 100, (y or 0) * 100)
end
-- (batch P) The area a world spot is in (Razor Hill), and its zone (Durotar): Data\Areas<c>.lua, made by
-- Tools\roads\gen_places.py --areas, has the area of every 33-yard ground chunk; the game names them
-- (C_Map.GetAreaInfo, in the client's language). Each row of chunks (north to south) is a string: its
-- first column in 2 letters, then runs of 3 letters (palette entry in 2, 0 = no area; length less 1 in 1).
local AreaAt
do
    local TILE = 1600 / 3
    local CHUNK, TOPO = TILE / 16, 32 * TILE
    local B64, letters = {}, "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, #letters do B64[letters:byte(i)] = i - 1 end
    function AreaAt(c, n, w)
        local G = ns.areaGrid and ns.areaGrid[c]
        if not (G and n and w) then return nil end
        local s = G.rows[math.floor((TOPO - n) / CHUNK) - G.r0 + 1]
        if not s or #s < 5 then return nil end
        local col = math.floor((TOPO - w) / CHUNK)
        local at = B64[s:byte(1)] * 64 + B64[s:byte(2)]
        if col < at then return nil end
        for i = 3, #s - 2, 3 do
            local len = B64[s:byte(i + 2)] + 1
            if col < at + len then
                local v = B64[s:byte(i)] * 64 + B64[s:byte(i + 1)]
                if v == 0 then return nil end
                return G.pal[v * 2 - 1], G.pal[v * 2]
            end
            at = at + len
        end
    end
end
ns.AreaAt = AreaAt
local gameAreaNames = {}
local function GameAreaName(id)
    if not id or id <= 0 then return nil end
    local v = gameAreaNames[id]
    if v == nil then
        local ok, nm = pcall(function() return C_Map.GetAreaInfo(id) end)
        v = ok and type(nm) == "string" and nm ~= "" and nm or false
        gameAreaNames[id] = v
    end
    return v or nil
end
-- "Razor Hill, Durotar" for a spot on a map; a level's own name (a building's floor, a city street, a
-- bridge) comes first in place of the area when given. nil when the spot is on no known ground.
function ns.PlaceName(mapID, x, y, label)
    if not (ns.Nav and ns.Nav.World and mapID and x and y) then return nil end
    local c, n, w = ns.Nav.World(mapID, x, y)
    local aid, zid = AreaAt(c, n, w)
    local area, zone = GameAreaName(aid), GameAreaName(zid)
    if type(label) == "string" and label ~= "" and not (label:find("^[Uu]pstairs") or label:find("^Ground Floor")
        or label:find("^Basement") or label:find("^[Gg]round$") or label:find("^Level ")) then
        area = label
    end
    if not area then return zone end
    if zone and not area:find(zone, 1, true) then return area .. ", " .. zone end
    return area
end
-- Name for a spot picked on the map: "Map point, Razor Hill, Durotar" with "61.6, 44.0" on the line below
-- (the map's name where the spot's area isn't known).
function ns.PointName(mapID, x, y, label)
    return ("Map point, %s\n%s"):format(ns.PlaceName(mapID, x, y, label) or (ns.MapName and ns.MapName(mapID)) or "map",
        ns.Coords(x, y))
end
-- A name on one line (chat): the coordinates in brackets after it.
function ns.OneLine(name)
    return (tostring(name or ""):gsub("\n", " "))
end

-- Route through one or more stops: our own arrow, a line on the world map and
-- on the minimap, plus a Blizzard map pin when the client allows one.
function ns.RouteMulti(list, manual)
    if manual == nil and ns.db then manual = ns.db.orderManual end     -- (the order you picked, if you have)
    if ns.HideRouteBar then ns.HideRouteBar() end
    if type(list) ~= "table" or #list == 0 then
        ns.Problem("Nothing to route to.")
        return
    end
    if ns.GhostTrip() then return end
    local first = list[1]
    local ok, note = false, nil
    if ns.Nav then ok, note = ns.Nav.Start(list, manual) end
    if not ok then
        ns.Print("|cffff5555problem|r - the route could not start. Quit and restart the game fully, then try again.")
        return
    end
    if #list == 1 then
        ns.Print(("Routing to %s in %s. Follow the compass, or the line on the map and minimap."):format(
            ns.OneLine(first.name or "the destination"), ns.MapName(first.mapID)))
    else
        ns.Print(("Routing through %d stops, starting with %s."):format(#list, ns.OneLine(first.name or "stop 1")))
    end
    if note then ns.Print(note) end
end

function ns.RouteTo(target)
    if not target then
        if ns.HideRouteBar then ns.HideRouteBar() end
        ns.Problem("Nothing to route to.")
        return
    end
    if ns.GhostTrip() then return end
    -- Route here always starts a new trip to this one spot: planned stops and the trip you're on are replaced
    if ns.EndAddMode then ns.EndAddMode() end
    if ns.ClearStops then ns.ClearStops() end
    ns.RouteMulti({ target })
end

-- Add a stop to the route that's running now.
-- One "Add stop" for everything: adds to the route that's running, or to the planned stops when none is.
function ns.AddStopSmart(t)
    if not t then ns.Problem("Nothing to add.") return end
    if ns.GhostStop() then return end
    if ns.Nav and ns.Nav.Route() then ns.Nav.Append(t) else ns.AddStop(t) end
end

function ns.AddToRoute(t)
    if not (ns.Nav and ns.Nav.Route()) then ns.Problem("There's no route running to add to.") return end
    if not t then ns.Problem("Nothing to add.") return end
    if ns.GhostStop() then return end
    ns.Nav.Append(t)
end

function ns.ClearRoute()
    if ns.HideRouteBar then ns.HideRouteBar() end
    if ns.Nav then ns.Nav.Stop() end
    if ns.ClearStops then ns.ClearStops() end
    pcall(function() if C_Map.ClearUserWaypoint then C_Map.ClearUserWaypoint() end end)
    pcall(function()
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
            C_SuperTrack.SetSuperTrackedUserWaypoint(false)
        end
    end)
    ns.Print("Route cleared. Start a new one with a double-click on the map or minimap, or from Search; the compass comes back with it.")
end

----------------------------------------------------------------------
-- OpenMap (optional)
----------------------------------------------------------------------
-- NavKit works on the game's own world map; OpenMap, when it's running, adds its seamless one.
-- "found" (running), "disabled" (installed but not running) or "missing" (not installed).
function ns.OpenMapState()
    if OpenMapAPI ~= nil then return "found" end
    local ok, name, reason = pcall(function()
        local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
        local n, _, _, _, r = info("OpenMap")
        return n, r
    end)
    if ok and name ~= nil and reason ~= "MISSING" then return "disabled" end
    return "missing"
end

-- The OpenMap line of /omw status.
function ns.OpenMapLine()
    local state = ns.OpenMapState()
    if state == "found" then
        local on = OpenMapAPI.IsStitched and OpenMapAPI.IsStitched()
        return "OpenMap: Found. Stitched Map: " .. (on and "On" or "Off")
    end
    return "OpenMap: Not Found (" .. (state == "disabled" and "Installed, Not Enabled" or "Not Installed")
        .. "). Using the Game's Own Map."
end

-- Said once, ever, to someone playing without OpenMap.
local function OpenMapTip()
    if not ns.db or ns.db.tipOpenMap or ns.ChatLevel() ~= "all" or ns.OpenMapState() == "found" then return end
    ns.db.tipOpenMap = true
    ns.Print("Tip: OpenMap is optional. With it the world map is one seamless map, so routes draw across zone borders.")
end

----------------------------------------------------------------------
-- Startup
----------------------------------------------------------------------
local VERSION = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version"))
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON, "Version")) or "?"
ns.VERSION = VERSION

-- Every setup step runs on its own and reports its own failure in chat, so
-- nothing fails silently.
local function TryInit()
    if ns.initDone or not ns.ready or not WorldMapFrame then return end
    ns.initDone = true
    C_Timer.After(0, function() pcall(ns.FitOnShow); pcall(ns.HookWindowAlpha) end)
    local steps = {
        { "map routing", ns.InitMapRouting },
        { "search card", ns.InitSearchCard },
        { "map buttons", ns.InitButtons },
        { "stops panel", ns.InitStops },
        { "hearthstone", ns.InitHearth },
        { "travel", ns.InitTravel },
        { "route panel", ns.InitRoutePanel },
        { "quest menu", ns.InitQuestMenu },
        { "minimap button", ns.InitMinimapButton },
        { "options", ns.InitOptions },
        { "arrow", function() if ns.Nav and ns.Nav.KeepArrow then ns.Nav.KeepArrow() end end },
    }
    local failed = {}
    for _, step in ipairs(steps) do
        local name, fn = step[1], step[2]
        if type(fn) ~= "function" then
            failed[#failed + 1] = name .. " is missing. Quit the game fully and restart it (a /reload is not enough after an update)."
        else
            local ok, err = pcall(fn)
            if not ok then failed[#failed + 1] = name .. ": " .. tostring(err) end
        end
    end
    if #failed == 0 then
        ns.Print("v" .. VERSION .. " ready. Use the round buttons on the map, or type /omw.")
        OpenMapTip()
    else
        for _, f in ipairs(failed) do ns.Print("|cffff5555problem|r - " .. f) end
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_LOGIN" then
        -- (first launch: a brand-new settings table, before anything below writes to it)
        -- (the settings are saved as OnMyWayGPSDB since 1.0.0. Ones under the old name, OpenMapNavKitDB, are taken
        -- over. The old name goes only once the new one has come back from disk: a game that was running when this
        -- version was copied in still saves just the old name until it's restarted)
        if type(OnMyWayGPSDB) == "table" and next(OnMyWayGPSDB) ~= nil then
            OpenMapNavKitDB = nil
        elseif type(OpenMapNavKitDB) == "table" then
            OnMyWayGPSDB = OpenMapNavKitDB
        end
        local firstRun = type(OnMyWayGPSDB) ~= "table" or next(OnMyWayGPSDB) == nil
        if type(OnMyWayGPSDB) ~= "table" then OnMyWayGPSDB = {} end
        ns.db = OnMyWayGPSDB
        if ns.Welcome then ns.Welcome.Login(firstRun) end
        ns.ready = true
        -- (batch 51) Collision Routes are on by default: switched on once, also in settings saved while
        -- they were off by default; after that your own choice stays (nil = switched off)
        if not ns.db.gridDefault then ns.db.walkGrid, ns.db.gridDefault = true, 1 end
        -- (Collision Routes on: its data is loaded here, behind the loading screen)
        if ns.WalkGrid and ns.WalkGrid.On() then ns.WalkGrid.Load() end
        TryInit()
    elseif event == "ADDON_LOADED" and arg1 == "Blizzard_WorldMap" then
        TryInit()
    end
end)

-- Every /omw command, for /omw help and Options > Commands (one list, so they can't drift apart).
-- { what you type, what it does }
ns.COMMANDS = {
    { head = "Everyday" },
    { "/omw", "Opens the map with Search. /navkit works the same." },
    { "/omw help", "Lists these commands in chat." },
    { "/omw options", "Opens the options window." },
    { "/omw welcome", "Opens the welcome window." },
    { head = "Trip" },
    { "/omw tour", "Adds every quest in your log as a stop." },
    { "/omw clear", "Stops the route and clears the trip." },
    { "/omw level [above | below]", "Says whether the stop's level is sure, or routes to the level above or below." },
    { "/omw found", "Marks the stop done when its level isn't sure." },
    { head = "Travel" },
    { "/omw travel [<type> on | off]", "Shows or switches travel types: flight, boat, zeppelin, tram, teleport, hearth, lift, swim." },
    { "/omw travel why | times | paths [clear]", "Explains this leg, or lists timed flights and learned flight paths." },
    { "/omw hearth [on | off | here | clear | detect]", "The Hearthstone in routes. here saves the inn you're in." },
    { "/omw ships", "Boat and zeppelin times learned from your rides." },
    { head = "Places" },
    { "/omw place add | remove <name> | list", "Your own saved places." },
    { "/omw entrances [forget <name>]", "Dungeon and raid entrances learned when you walked in." },
    { head = "Troubleshooting" },
    { "/omw report", "Opens a report to copy into a bug report." },
    { "/omw status", "Version, OpenMap and setup state." },
    { "/omw why", "What is keeping your current stop open." },
    { "/omw arrow", "Where the compass aims, and why." },
    { "/omw fall", "Your last jump or fall." },
    { "/omw floor [on | off | below]", "Your building floor, floors in routes on or off, or this map as underground." },
    { "/omw stairs on | off", "Following your height on stairs, ramps and towers." },
    { "/omw grid [on | off]", "Collision Routes (on is recommended)." },
    { "/omw gate", "Recorded ways in and out of places." },
}
function ns.PrintHelp()
    ns.Print("Commands (/omw or /navkit):")
    for _, c in ipairs(ns.COMMANDS) do
        if c.head then ns.Print("|cffffd100" .. c.head .. "|r") else ns.Print("  |cffffffff" .. c[1] .. "|r  " .. c[2]) end
    end
    ns.Print("Keys for the Search and Trip windows: set them in the game's Key Bindings, under OnMyWay GPS.")
end

SLASH_OPENMAPNAVKIT1 = "/omw"
SLASH_OPENMAPNAVKIT2 = "/navkit"
SlashCmdList["OPENMAPNAVKIT"] = function(msg)
    local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
    cmd = strlower(cmd or "")
    ns.inCommand = true
    C_Timer.After(0.5, function() ns.inCommand = false end)
    if cmd == "status" or cmd == "info" then
        ns.Print("v" .. tostring(ns.VERSION))
        ns.Print(ns.OpenMapLine())
        ns.Print("Stops planned:", ns.stops and #ns.stops or "?")
        ns.Print("Setup finished:", tostring(ns.initDone),
            " routing:", type(ns.InitMapRouting), " card:", type(ns.InitSearchCard), " buttons:", type(ns.InitButtons), " arrow:", type(ns.Nav and ns.Nav.Start))
    elseif cmd == "help" or cmd == "?" then
        ns.PrintHelp()
    elseif cmd == "options" or cmd == "config" or cmd == "settings" then
        if ns.ToggleOptions then ns.ToggleOptions() end
    elseif cmd == "swim" then
        local on = strlower(strtrim(rest or "")) == "on"
        if ns.Travel then ns.Travel.Set("swim", on) elseif ns.db then ns.db.allowSwim = on end
        ns.Print("Swimming in routes: " .. (on and "allowed" or "avoided (only when there is no land way)") .. ".")
    elseif cmd == "hearth" then
        ns.Hearth.Command(rest)
    elseif cmd == "welcome" then
        if ns.Welcome then ns.Welcome.Command(rest) end
    elseif cmd == "report" then
        if ns.Report then ns.Report.Show() end
    elseif cmd == "tour" then
        ns.TourQuests()
    elseif cmd == "travel" then
        ns.Travel.Command(rest)
    elseif cmd == "clear" then
        ns.ClearRoute()
    elseif cmd == "gate" or cmd == "gates" then
        ns.Gates.Command(rest)
    elseif cmd == "floor" or cmd == "floors" then
        ns.Floors.Command(rest)
    elseif cmd == "fall" then
        ns.Floors.FallReport()
    elseif cmd == "stairs" then
        ns.Floors.StairsCommand(rest)
    elseif cmd == "grid" then
        if ns.WalkGrid then ns.WalkGrid.Command(rest) end
    elseif cmd == "ride" then
        if ns.Aboard then ns.Aboard.Report(GetTime()) end
    elseif cmd == "why" then
        ns.Nav.Why()
    elseif cmd == "ships" or cmd == "ship" then
        if ns.Aboard and ns.Aboard.ShipsReport then ns.Aboard.ShipsReport() end
    elseif cmd == "arrow" then
        ns.Nav.ArrowCommand()
    elseif cmd == "level" then
        ns.Nav.LevelCommand(rest)
    elseif cmd == "found" then
        ns.Nav.Found()
    elseif cmd == "place" or cmd == "places" then
        ns.Entrances.PlaceCommand(rest)
    elseif cmd == "entrances" or cmd == "entrance" then
        ns.Entrances.Command(rest)
    elseif cmd == "probe" then
        if not (ns.ProbeUI and ns.ProbeUI(rest)) then ns.Data.Probe(rest) end
    elseif cmd == "" then
        ns.OpenMapHelp()
    else
        ns.Print("Unknown command: /omw " .. cmd .. ". Type /omw help for the list.")
    end
end
