local ADDON, ns = ...

-- The options window (also reachable from the round button's Options child, /omw options,
-- and the game's own Options > AddOns list). Tabs down the left side; each tab is a page.
-- To add a tab: AddPage("Name", function(page, sync) ... end) in Build below.
local win
-- (the game's slider knob is a small picture, about 8 wide, in the middle of a 32 wide one, so its middle stops 16
-- short of the slider's ends. Each track ends this far in, level with the knob's outer edge at either end.)
local KNOB = 12
-- (its size is set here: the first time a slider shows, the game places the knob before it has loaded the picture,
-- takes its width as 0 and puts it up to 32 too far right)
local function Knob(sl)
    sl:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
    local t = sl:GetThumbTexture()
    if t then t:SetSize(32, 32) end
end
local syncs = {}            -- (functions that bring the controls up to date when the window opens)

local function Tip(f, title, lines)
    f.navTip = { title, lines }          -- (what the Options search looks through)
    f:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(title)
        for _, l in ipairs(type(lines) == "table" and lines or { lines }) do GameTooltip:AddLine(l, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- opens the game's Key Bindings (the add-on's keys are in its own "OnMyWay GPS" section)
function ns.OpenKeyBindings()
    if InCombatLockdown() then ns.Problem("Key Bindings can't open in combat.") return end
    local ok
    if Settings and Settings.OpenToCategory and Settings.KEYBINDINGS_CATEGORY_ID then
        ok = pcall(Settings.OpenToCategory, Settings.KEYBINDINGS_CATEGORY_ID)
    end
    if not ok then
        if not KeyBindingFrame and UIParentLoadAddOn then pcall(UIParentLoadAddOn, "Blizzard_BindingUI") end
        if KeyBindingFrame then ok = pcall(ShowUIPanel, KeyBindingFrame) end
    end
    if not ok then ns.Problem("Couldn't open Key Bindings. Open the game's Options > Key Bindings.") end
end

local function Check(parent, y, text, tip, get, set, icon)
    local b = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    b:SetSize(26, 26)
    b:SetPoint("TOPLEFT", 0, y)
    local anchor = b
    if icon then
        local ic = b:CreateTexture(nil, "OVERLAY")
        ic:SetSize(18, 18)
        ic:SetPoint("LEFT", b, "RIGHT", 2, 0)
        ic:SetTexture(icon)
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        anchor = ic
    end
    local l = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    l:SetPoint("LEFT", anchor, "RIGHT", icon and 6 or 2, icon and 0 or 1)
    l:SetText(text)
    b:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    Tip(b, text, tip)
    syncs[#syncs + 1] = function() b:SetChecked(get() and true or false) end
    return b
end

----------------------------------------------------------------------
-- Color picker dropdown: presets (plus Auto / Same where they apply) and the color wheel
----------------------------------------------------------------------
local drop, dropWhich, dropDone
local function OpenWheel(which, done)
    if not (ColorPickerFrame and ns.db) then return end
    local cs = ns.COLOR_SETTINGS[which]
    local oldKey, oldRGB = ns.db[cs.key], ns.db[cs.rgb]
    local r, g, b = ns.ColorRGB(which)
    local function Changed()
        local nr, ng, nb = ColorPickerFrame:GetColorRGB()
        ns.db[cs.rgb] = { nr, ng, nb }
        ns.db[cs.key] = "Custom"
        done()
    end
    local function Cancel()
        ns.db[cs.key], ns.db[cs.rgb] = oldKey, oldRGB
        done()
    end
    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({ r = r, g = g, b = b, hasOpacity = false,
            swatchFunc = Changed, cancelFunc = Cancel })
    else
        ColorPickerFrame:Hide()
        ColorPickerFrame.hasOpacity = false
        ColorPickerFrame.previousValues = { r, g, b }
        ColorPickerFrame.func = Changed
        ColorPickerFrame.opacityFunc = nil
        ColorPickerFrame.cancelFunc = Cancel
        ColorPickerFrame:SetColorRGB(r, g, b)
        if ShowUIPanel then ShowUIPanel(ColorPickerFrame) else ColorPickerFrame:Show() end
    end
    ColorPickerFrame:SetFrameStrata("TOOLTIP")
end

local function BuildDrop()
    drop = CreateFrame("Frame", "OpenMapNavKitColorDrop", UIParent, "BackdropTemplate")
    drop:SetFrameStrata("TOOLTIP")
    drop:SetClampedToScreen(true)
    drop:EnableMouse(true)
    drop:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    drop:SetBackdropColor(0.05, 0.05, 0.05, 0.97)
    drop.items = {}
    local function Item(i, key, label, paint)
        local b = CreateFrame("Button", nil, drop)
        b:SetSize(150, 20)
        b:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 20)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.sw = b:CreateTexture(nil, "ARTWORK")
        b.sw:SetSize(14, 14)
        b.sw:SetPoint("LEFT", 2, 0)
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.text:SetPoint("LEFT", b.sw, "RIGHT", 8, 0)
        b.text:SetText(label)
        b.check = b:CreateTexture(nil, "OVERLAY")
        b.check:SetSize(14, 14)
        b.check:SetPoint("RIGHT", -2, 0)
        b.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
        b.key, b.paint = key, paint
        b:SetScript("OnClick", function()
            local which, done = dropWhich, dropDone
            drop:Hide()
            if key == "Wheel" then
                OpenWheel(which, done)
            elseif ns.db then
                ns.db[ns.COLOR_SETTINGS[which].key] = key
                done()
            end
        end)
        drop.items[#drop.items + 1] = b
        return b
    end
    local i = 1
    Item(i, "Auto", "Auto", function(t)
        if dropWhich == "place" and ns.PlaceMarks then t:SetColorTexture(ns.AccentRGB())
        else t:SetColorTexture(ns.ColorRGB(dropWhich == "rideMark" and "zeppelin" or dropWhich)) end
    end).only = "auto"
    Item(i, "Same", "Same as walking", function(t) t:SetColorTexture(ns.ColorRGB("line")) end).only = "same"
    for _, c in ipairs(ns.LINE_COLORS or {}) do
        i = i + 1
        Item(i, c[1], c[1], function(t) t:SetColorTexture(c[2], c[3], c[4], 1) end)
    end
    i = i + 1
    Item(i, "Custom", "Your own color", function(t)
        local v = ns.db and ns.db[ns.COLOR_SETTINGS[dropWhich].rgb]
        if type(v) == "table" and v[1] then t:SetColorTexture(v[1], v[2], v[3], 1) else t:SetColorTexture(0.25, 0.25, 0.25, 1) end
    end).custom = true
    i = i + 1
    Item(i, "Wheel", "Color wheel...", function(t) t:SetTexture("Interface\\Icons\\INV_Misc_Gem_Variety_01"); t:SetTexCoord(0.1, 0.9, 0.1, 0.9) end)
    drop:SetScript("OnUpdate", function(self)
        if (IsMouseButtonDown and IsMouseButtonDown("LeftButton")) and not self:IsMouseOver() and GetTime() - (self.t or 0) > 0.3 then
            self:Hide()
        end
    end)
    drop:Hide()
end

local function ShowDrop(anchor, which, done)
    if not drop then BuildDrop() end
    dropWhich, dropDone = which, done
    local cs, cur = ns.COLOR_SETTINGS[which], ns.ColorKey(which)
    local y = 0
    for _, b in ipairs(drop.items) do
        local show = not b.only or (b.only == "auto" and cs.auto) or (b.only == "same" and cs.same)
        if b.custom then show = type(ns.db and ns.db[cs.rgb]) == "table" end
        b:SetShown(show)
        if show then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 8, -8 - y * 20)
            y = y + 1
            b.paint(b.sw)
            b.check:SetShown(b.key == cur)
        end
    end
    drop:SetSize(166, 16 + y * 20)
    drop:ClearAllPoints()
    drop:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    drop.t = GetTime()
    drop:Show()
end

----------------------------------------------------------------------
-- The window
----------------------------------------------------------------------
local function Build()
    win = CreateFrame("Frame", "OpenMapNavKitOptions", UIParent, "BackdropTemplate")
    win:SetSize(560, 530)
    win:SetPoint("CENTER")
    -- (above the map, and it takes the clicks: nothing goes through to the map behind it)
    win:SetFrameStrata("FULLSCREEN_DIALOG")
    win:SetToplevel(true)
    win:EnableMouse(true)
    win:EnableMouseWheel(true)
    win:SetScript("OnMouseWheel", function() end)
    win:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    local solid = win:CreateTexture(nil, "BACKGROUND", nil, -8)
    solid:SetPoint("TOPLEFT", 5, -5)
    solid:SetPoint("BOTTOMRIGHT", -5, 5)
    solid:SetColorTexture(0.04, 0.04, 0.05, 0.96)
    win.navSolid = solid
    ns.MakeMovable(win, "optionsWin")
    ns.TitleBar(win, { h = 40 })     -- (a slim header strip behind the logo, the title and the close button)
    local logo = win:CreateTexture(nil, "OVERLAY")
    logo:SetSize(28, 28)
    logo:SetPoint("TOPLEFT", 14, -10)
    logo:SetTexture(ns.ICON)
    local t = win:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    t:SetPoint("LEFT", logo, "RIGHT", 8, 0)
    t:SetText("OnMyWay GPS Options")
    win.navTitle = t
    local x = CreateFrame("Button", nil, win, "UIPanelCloseButton")
    x.navKind = "close"
    x:SetPoint("RIGHT", win.navBar, "RIGHT", -6, 0)
    if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitOptions") end

    -- (in the game's frame the logo and title move up into its title strip)
    win.navSkinned = function(on)
        logo:SetSize(on and 18 or 28, on and 18 or 28)
        logo:ClearAllPoints()
        logo:SetPoint("TOPLEFT", on and 10 or 14, on and -3 or -10)
    end

    ns.KStopzMark(win)

    -- tabs down the left, pages on the right
    local tabs, pages = {}, {}
    local divider = win:CreateTexture(nil, "ARTWORK")
    divider:SetColorTexture(1, 0.82, 0.1, 0.25)
    divider:SetPoint("TOPLEFT", 150, -48)
    divider:SetSize(1, 462)
    local selected = 1
    -- (tabs are lightly rounded pills: the chosen one filled with the accent color)
    local function PaintTabs()
        local ar, ag, ab = ns.AccentRGB()
        local game = ns.WindowStyle() == "game"
        for k, b in ipairs(tabs) do
            if b.sel then b.sel:SetShown(game and k == selected) end
            if game then
                if not b.sel then
                    b.sel = b:CreateTexture(nil, "ARTWORK")
                    b.sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
                    b.sel:SetBlendMode("ADD")
                    b.sel:SetAllPoints()
                    b.sel:SetShown(k == selected)
                end
                ns.PaintShape(b.fill, 0, 0, 0, 0)
                ns.PaintShape(b.edge, 0, 0, 0, 0)
                if k == selected then b.text:SetTextColor(1, 1, 1) else b.text:SetTextColor(1, 0.82, 0) end
            elseif k == selected then
                ns.PaintShape(b.fill, ar * 0.3, ag * 0.3, ab * 0.3, 0.95)
                ns.PaintShape(b.edge, ar, ag, ab, 0.9)
                b.text:SetTextColor(1, 1, 1)
            else
                ns.PaintShape(b.fill, 0.1, 0.1, 0.13, 0.7)
                ns.PaintShape(b.edge, 0.4, 0.4, 0.45, 0.6)
                b.text:SetTextColor(ar, ag, ab)
            end
        end
    end
    local function Select(i)
        for k, p in ipairs(pages) do p:SetShown(k == i) end
        selected = i
        PaintTabs()
    end
    win:HookScript("OnShow", PaintTabs)
    local function AddPage(name, build)
        local i = #pages + 1
        local b = CreateFrame("Button", nil, win)
        b:SetSize(128, 26)
        b:SetPoint("TOPLEFT", 14, -50 - (i - 1) * 30)
        b.edge = ns.RoundShape(b, -7, 0, 0, 0)
        b.fill = ns.RoundShape(b, -6, 1, 0, 0)
        b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
        local hl = b:GetHighlightTexture()
        if hl then
            hl:ClearAllPoints()
            hl:SetPoint("TOPLEFT", 3, -3)
            hl:SetPoint("BOTTOMRIGHT", -3, 3)
            hl:SetVertexColor(1, 1, 1, 0.12)
        end
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        b.text:SetPoint("LEFT", 12, 0)
        b.text:SetText(name)
        b:SetScript("OnClick", function() Select(i) end)
        tabs[i] = b
        local p = CreateFrame("Frame", nil, win)
        p:SetPoint("TOPLEFT", 166, -50)
        p:SetPoint("BOTTOMRIGHT", -16, 30)
        p:Hide()
        pages[i] = p
        local h = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        h:SetPoint("TOPLEFT", 0, 0)
        h:SetText(name)
        build(p)
    end

    -- General
    AddPage("General", function(p)
        local cl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        cl:SetPoint("TOPLEFT", 4, -30)
        cl:SetText("Chat Messages:")
        local chats = {}
        local function SyncChat()
            local cur = ns.ChatLevel()
            for k, r in pairs(chats) do r:SetChecked(k == cur) end
        end
        local cx = 122
        for _, e in ipairs(ns.CHAT_LEVELS) do
            local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
            r:SetSize(20, 20)
            r:SetPoint("TOPLEFT", cx, -27)
            local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("LEFT", r, "RIGHT", 2, 1)
            l:SetText(e[2])
            r:SetScript("OnClick", function() ns.SetChatLevel(e[1]); SyncChat() end)
            Tip(r, "Chat Messages: " .. e[2], { e[3] })
            chats[e[1]] = r
            cx = cx + 30 + l:GetStringWidth() + 16
        end
        syncs[#syncs + 1] = SyncChat
        Check(p, -52, "Route to the Center of a Quest's Area", "For kill and gather quests, aim for the middle of where the targets are instead of a single spot.",
            function() return not (ns.db and ns.db.areaCentre == false) end,
            function(v) if ns.db then ns.db.areaCentre = v end end)
        Check(p, -80, "Show the Trip Window While Routing", "The list of stops with the distance left.",
            function() return not (ns.db and ns.db.showRoutePanel == false) end,
            function(v) if ns.db then ns.db.showRoutePanel = v end; if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end end)
        Check(p, -108, "Show Later Legs on the Minimap", "The rest of the trip after the stop you're heading to, in the Later legs color.",
            function() return not (ns.db and ns.db.miniLater == false) end,
            function(v) if ns.db then ns.db.miniLater = v end end)
        Check(p, -136, "Show the Minimap Button", { "OnMyWay GPS's button on the edge of the minimap. Click: quick options. Right-click: these options.", "Drag it to move it around the minimap." },
            function() return not (ns.db and ns.db.miniBtnHidden) end,
            function(v) if ns.db then ns.db.miniBtnHidden = not v end; if ns.UpdateMinimapButton then ns.UpdateMinimapButton() end end)
        Check(p, -164, "Route From the Minimap", { "Double-click a spot on the minimap for Route here / Add stop.", "Each click on the minimap also pings your party, as the game does." },
            function() return not (ns.db and ns.db.miniRouting == false) end,
            function(v) if ns.db then ns.db.miniRouting = v end end)
        Check(p, -192, "Route to Your Body When You Die", { "When you release your spirit, the compass takes you back to your body (on foot, no flights).", "The trip you were on carries on when you're alive again." },
            function() return not (ns.db and ns.db.corpseRun == false) end,
            function(v) if ns.db then ns.db.corpseRun = v end end)
        Check(p, -220, "Show the Double-Click Hint on the World Map", "A faint line at the bottom of the world map: double-click the map to route there or add a stop.",
            function() return not (ns.db and ns.db.mapHint == false) end,
            function(v) if ns.db then ns.db.mapHint = v end; if ns.UpdateMapHint then ns.UpdateMapHint() end end)
        Check(p, -248, "Show Other Faction Trainers in Search", { "On: Search lists trainers of both factions.", "Off: trainers who only serve the other faction are left out." },
            function() return ns.db and ns.db.showOtherTrainers and true or false end,
            function(v) if ns.db then ns.db.showOtherTrainers = v or nil end; if ns.RefreshSearch then ns.RefreshSearch() end end)
        Check(p, -276, "Collision Routes (Recommended)", { "Recommended: leave this on.", "On (the default): walking routes use a finer map made from the game's own walls, buildings, props and water, and keep closer to roads. Uses about 45 to 65 MB more memory. The game may pause for a moment when you switch it on.", "Off: the usual routes. The memory is freed at the next login or /reload." },
            function() return ns.db and ns.db.walkGrid and true or false end,
            function(v) if ns.WalkGrid then ns.WalkGrid.Set(v) end end)
        Check(p, -304, "Show the Recalculating Symbol on the Minimap", { "On (the default): turning arrows circle your marker on the minimap while a new line is on its way.", "Off: no arrows on the minimap. They still show in the compass, on the world map and in the Trip window." },
            function() return not (ns.db and ns.db.miniRecalc == false) end,
            function(v) if ns.db then ns.db.miniRecalc = v end end)
        -- distances in yards or meters
        local ul = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        ul:SetPoint("TOPLEFT", 4, -388)
        ul:SetText("Distances:")
        local units = {}
        local function SyncUnits()
            local cur = ns.db and ns.db.units == "m" and "m" or "yd"
            for k, r in pairs(units) do r:SetChecked(k == cur) end
        end
        for i, e in ipairs({ { "yd", "Yards", "As the game measures. From 1,000: 1.3k yd." }, { "m", "Meters", "From 1,000 meters: 1.2 km." } }) do
            local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
            r:SetSize(20, 20)
            r:SetPoint("TOPLEFT", 100 + (i - 1) * 90, -385)
            local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("LEFT", r, "RIGHT", 2, 1)
            l:SetText(e[2])
            r:SetScript("OnClick", function()
                if ns.db then ns.db.units = e[1] == "m" and "m" or nil end
                SyncUnits()
                if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
                if ns.RefreshSearch then ns.RefreshSearch() end
            end)
            Tip(r, "Distances: " .. e[2], { e[3] })
            units[e[1]] = r
        end
        syncs[#syncs + 1] = SyncUnits
        -- Alt-click a quest: the NavKit menu
        local qn = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        qn:SetPoint("TOPLEFT", 4, -340)
        qn:SetWidth(370)
        qn:SetJustifyH("LEFT")
        qn:SetText("|cffffd100Quests:|r Right-click a quest in the world map's quest list, or Alt-click one in a quest tracker, for the OnMyWay GPS menu: Route to this quest, Add to trip.")
        local reset = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        reset:SetSize(176, 24)
        reset:SetPoint("BOTTOMLEFT", 0, 0)
        reset:SetText("Reset Window Positions")
        Tip(reset, "Reset Window Positions", { "Click: put the OnMyWay GPS windows, the compass, the docked pane, the round button and the minimap button back where they started.", "Type /reload afterwards." })
        reset:SetScript("OnClick", function()
            if ns.db then
                for _, k in ipairs({ "searchCard", "searchScreen", "stopsPanel", "routePanel", "tripScreen", "optionsWin", "reportWin", "welcomeWin",
                    "arrowPos", "btnPos", "miniBtnAngle", "debugWin", "dockW", "dockSplit", "dockSide" }) do ns.db[k] = nil end
            end
            ns.Print("Window positions reset. Type /reload to apply.")
        end)
    end)

    -- Keybindings: the two keys, what each is set to, and the way to the game's Key Bindings
    AddPage("Keybindings", function(p)
        local note = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        note:SetPoint("TOPLEFT", 0, -26)
        note:SetWidth(370)
        note:SetJustifyH("LEFT")
        note:SetText("Keys are set in the game's Key Bindings, under OnMyWay GPS. Neither has a key to start with.")
        for i, e in ipairs({
            { "OPENMAPNAVKIT_SEARCH", "Show or Hide the Search Window" },
            { "OPENMAPNAVKIT_TRIP", "Show or Hide the Trip Window" },
        }) do
            local y = -66 - (i - 1) * 24
            local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("TOPLEFT", 0, y)
            l:SetText(e[2])
            local v = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            v:SetPoint("TOPLEFT", 240, y)
            local function Sync()
                local k = GetBindingKey and GetBindingKey(e[1])
                v:SetText(k and (GetBindingText and GetBindingText(k) or k) or "Not Set")
            end
            syncs[#syncs + 1] = Sync
            p:HookScript("OnShow", Sync)
        end
        local keys = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        keys:SetSize(168, 24)
        keys:SetPoint("TOPLEFT", 0, -124)
        keys:SetText("Open Key Bindings...")
        Tip(keys, "Open Key Bindings", { "Click: open the game's Key Bindings. Open the \"OnMyWay GPS\" section to set a key." })
        keys:SetScript("OnClick", function() ns.OpenKeyBindings() end)
        p:RegisterEvent("UPDATE_BINDINGS")
        p:SetScript("OnEvent", function() ns.SyncOptions() end)
    end)

    -- Compass: compass strip or arrow, their sizes, and whether it stays up with no trip
    AddPage("Compass", function(p)
        local function Slider(y, label, title, key, lo, hi)
            local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("TOPLEFT", 4, y - 2)
            l:SetText(label)
            local sl = CreateFrame("Slider", nil, p)
            sl:SetOrientation("HORIZONTAL")
            sl:SetSize(140, 14)
            sl:SetPoint("TOPLEFT", 120, y)
            local track = sl:CreateTexture(nil, "BACKGROUND")
            track:SetPoint("LEFT", KNOB, 0); track:SetPoint("RIGHT", -KNOB, 0); track:SetHeight(6)
            track:SetColorTexture(1, 1, 1, 0.18)
            Knob(sl)
            sl:SetMinMaxValues(lo, hi)
            sl:SetValueStep(0.05)
            if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
            sl:EnableMouseWheel(true)
            sl:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * 0.05) end)
            local v = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            v:SetPoint("LEFT", sl, "RIGHT", 10, 0)
            sl:SetScript("OnValueChanged", function(self, val)
                v:SetText(("%d%%"):format(math.floor(val * 100 + 0.5)))
                if not self.busy and ns.db then ns.db[key] = val end
            end)
            Tip(sl, title, { "Drag: make it smaller or bigger." })
            syncs[#syncs + 1] = function()
                sl.busy = true
                sl:SetValue(ns.db and tonumber(ns.db[key]) or 1)
                sl.busy = false
            end
        end
        local sh = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        sh:SetPoint("TOPLEFT", 0, -26)
        sh:SetText("Show the Way With:")
        local rs = {}
        local function SyncStyle()
            local cur = (ns.db and ns.db.arrowStyle == "arrow") and "arrow" or "compass"
            for k, r in pairs(rs) do r:SetChecked(k == cur) end
        end
        for i, e in ipairs({
            { "compass", "Compass", "A strip with compass letters. The white tick in the middle is where you face; the gold marker is the way to go. Turn toward the marker until it sits on the tick." },
            { "arrow", "Arrow", "An arrow that turns to point the way." },
        }) do
            local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
            r:SetSize(20, 20)
            r:SetPoint("TOPLEFT", 150 + (i - 1) * 100, -24)
            local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("LEFT", r, "RIGHT", 2, 1)
            l:SetText(e[2])
            r:SetScript("OnClick", function() if ns.db then ns.db.arrowStyle = e[1] end; SyncStyle() end)
            Tip(r, e[2], { e[3] })
            rs[e[1]] = r
        end
        syncs[#syncs + 1] = SyncStyle
        Slider(-58, "Compass Size", "Compass Size", "compassScale", 0.6, 1.6)
        Slider(-84, "Arrow Size", "Arrow Size", "arrowScale", 0.6, 1.6)
        Check(p, -114, "Keep It on the Screen With No Trip", { "On: the compass (or arrow) stays on the screen (it says \"No trip\") even with no route, so you can place it where you like.", "Right-click still stops a route; the compass stays.", "The Trip window has its own switch of this kind, in Windows." },
            function() return ns.db and ns.db.arrowAlways and true or false end,
            function(v)
                if ns.db then ns.db.arrowAlways = v or nil end
                if ns.Nav and ns.Nav.KeepArrow then ns.Nav.KeepArrow() end
                if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
            end)
        local note = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        note:SetPoint("TOPLEFT", 0, -148)
        note:SetWidth(370)
        note:SetJustifyH("LEFT")
        note:SetText("Drag the compass to move it. Double-click it to open the search window. With the Trip window docked to it (Windows tab), the +/- button under it shows or hides the list. Its colors follow the Theme tab.")
    end)

    -- Map buttons
    AddPage("Map Buttons", function(p)
        local d = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        d:SetPoint("TOPLEFT", 0, -26)
        d:SetText("The Round Buttons Unfold:")
        local radios = {}
        local dirs = { { "down", "Down" }, { "up", "Up" }, { "left", "Left" }, { "right", "Right" } }
        local function SyncRadios()
            local cur = ns.db and ns.db.btnDir or "down"
            for k, r in pairs(radios) do r:SetChecked(k == cur) end
        end
        for i, e in ipairs(dirs) do
            local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
            r:SetSize(20, 20)
            r:SetPoint("TOPLEFT", (i - 1) * 84, -48)
            local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("LEFT", r, "RIGHT", 2, 1)
            l:SetText(e[2])
            r:SetScript("OnClick", function()
                if ns.db then ns.db.btnDir = e[1] end
                SyncRadios()
                if ns.LayoutButtons then ns.LayoutButtons() end
            end)
            radios[e[1]] = r
        end
        syncs[#syncs + 1] = SyncRadios
        local hint = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        hint:SetPoint("TOPLEFT", 0, -78)
        hint:SetWidth(360)
        hint:SetJustifyH("LEFT")
        hint:SetText("Pick the way they unfold, so they stay on the map wherever you move them.\nShift-drag the main button to move it. It stays in the map's corner when the map is windowed.")
    end)

    -- Travel types
    AddPage("Travel Types", function(p)
        local h = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        h:SetPoint("TOPLEFT", 0, -20)
        h:SetText("What routes may use. The same switches as the Travel types button.")
        local T = ns.Travel
        local n = 0
        local ROW = 28          -- (rows of switches: 28 apart, so the close-call row fits too)
        for i, k in ipairs(T and T.KINDS or {}) do
            Check(p, -40 - (i - 1) * ROW, k.label, k.tip,
                function() return T.On(k.key) end,
                function(v) T.Set(k.key, v) end, T.ICONS and T.ICONS[k.key])
            n = i
        end
        -- how strongly walking routes keep to roads
        local rl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        rl:SetPoint("TOPLEFT", 4, -40 - n * ROW - 8)
        rl:SetText("Prefer Roads:")
        local radios, x = {}, 0
        local function SyncRoads()
            local cur = ns.RoadPref().key
            for k, r in pairs(radios) do r:SetChecked(k == cur) end
        end
        for _, e in ipairs(ns.ROAD_PREFS or {}) do
            local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
            r:SetSize(20, 20)
            r:SetPoint("TOPLEFT", x, -40 - n * ROW - 28)
            local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("LEFT", r, "RIGHT", 2, 1)
            l:SetText(e.label)
            r:SetScript("OnClick", function()
                ns.SetRoadPref(e.key)
                SyncRoads()
            end)
            Tip(r, "Prefer Roads: " .. e.label, ({
                none = "Routes take the shortest way and don't seek out roads.",
                strong = "Routes follow roads even when that's a fair bit longer.",
                max = "Routes stay on roads whenever there is one, even when cutting across would be much shorter.",
            })[e.key] or "")
            radios[e.key] = r
            x = x + 30 + l:GetStringWidth() + 16
        end
        syncs[#syncs + 1] = SyncRoads
        -- close calls: how much slower a flight may be than walking and still be used (Travel.lua T.Margin)
        if T and T.CLOSE_CALLS then
            local cy = -40 - n * ROW - 56
            local cl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            cl:SetPoint("TOPLEFT", 4, cy)
            cl:SetText("Flights Win Close Calls Within:")
            local cr, cx = {}, 0
            local function SyncClose()
                local cur = T.CloseCall().key
                for k, r in pairs(cr) do r:SetChecked(k == cur) end
            end
            for _, e in ipairs(T.CLOSE_CALLS) do
                local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
                r:SetSize(20, 20)
                r:SetPoint("TOPLEFT", cx, cy - 20)
                local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                l:SetPoint("LEFT", r, "RIGHT", 2, 1)
                l:SetText(e.label)
                r:SetScript("OnClick", function() T.SetCloseCall(e.key); SyncClose() end)
                local secs = e.sec >= 60 and ((e.sec / 60) .. (e.sec == 60 and " minute" or " minutes")) or (e.sec .. " seconds")
                Tip(r, "Flights Win Close Calls Within: " .. e.label, e.pct <= 0
                    and { "Off: a flight is used only when it saves at least 30 seconds over walking (or swimming)." }
                    or { ("When a flight comes out at most %s or %s slower than walking (or swimming), whichever is more, the route flies."):format(e.label, secs),
                        "The stop's row in the Trip window then has an Alt button that switches it to walking, and back." })
                cr[e.key] = r
                cx = cx + 30 + l:GetStringWidth() + 16
            end
            syncs[#syncs + 1] = SyncClose
        end
        -- the Hearthstone: travel items and waiting for the cooldown
        local H = ns.Hearth
        if H then
            local y0 = -40 - n * ROW - 64 - 40
            Check(p, y0, "Use Travel Items", "Also use other items and toys that take you to your hearth inn, when you have them.",
                function() return H.UseItems() end,
                function(v) ns.db.hearthItems = v and true or false; if ns.Nav and ns.Nav.Replan then ns.Nav.Replan("Travel items " .. (v and "on" or "off")) end end)
            local wl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            wl:SetPoint("TOPLEFT", 4, y0 - 36)
            wl:SetText("Wait For the Hearthstone If Under:")
            local wr, wx = {}, 0
            local function SyncWait()
                local cur = H.WaitMinutes()
                for m, r in pairs(wr) do r:SetChecked(m == cur) end
            end
            for _, m in ipairs(H.WAITS) do
                local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
                r:SetSize(20, 20)
                r:SetPoint("TOPLEFT", wx, y0 - 56)
                local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                l:SetPoint("LEFT", r, "RIGHT", 2, 1)
                l:SetText(m == 0 and "Off" or (m .. " Min"))
                r:SetScript("OnClick", function() ns.db.hearthWait = m; SyncWait(); if ns.RefreshTravelMenu then ns.RefreshTravelMenu() end end)
                Tip(r, "Wait For the Hearthstone If Under: " .. (m == 0 and "Off" or (m .. " Min")),
                    m == 0 and "Off: a Hearthstone that is on cooldown is never used. The route walks or flies instead."
                    or ("If the Hearthstone has less than " .. m .. " minutes of cooldown left, the route waits for it and uses it instead of walking or flying. The compass counts down until you can use it."))
                wr[m] = r
                wx = wx + 30 + l:GetStringWidth() + 16
            end
            syncs[#syncs + 1] = SyncWait
            -- (the note that stood under these is in each choice's tooltip: the close-call row took its room)
        end
    end)

    -- Colors: one row per line or marker, a swatch that opens a dropdown of presets and the color wheel
    AddPage("Colors", function(p)
        local rowsC = {}
        local function Repaint()
            for _, r in ipairs(rowsC) do r.Paint() end
            if ns.RefreshOverlay then ns.RefreshOverlay() end
        end
        for i, e in ipairs(ns.COLOR_ORDER or {}) do
            local which = e[1]
            local y = -26 - (i - 1) * 30
            local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("TOPLEFT", 0, y + 2)
            l:SetSize(166, 26)
            l:SetJustifyH("LEFT")
            l:SetJustifyV("MIDDLE")
            l:SetMaxLines(2)
            l:SetText(e[2])
            local b = CreateFrame("Button", nil, p, "BackdropTemplate")
            b:SetSize(120, 22)
            b:SetPoint("TOPLEFT", 170, y)
            b:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            b:SetBackdropColor(0, 0, 0, 0.8)
            b.sw = b:CreateTexture(nil, "ARTWORK")
            b.sw:SetSize(16, 14)
            b.sw:SetPoint("LEFT", 6, 0)
            b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.name:SetPoint("LEFT", b.sw, "RIGHT", 6, 0)
            local arrow = b:CreateTexture(nil, "OVERLAY")
            arrow:SetSize(16, 16)
            arrow:SetPoint("RIGHT", -2, 0)
            arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
            b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            local row = { Paint = function()
                b.sw:SetColorTexture(ns.ColorRGB(which))
                local key = ns.ColorKey(which)
                b.name:SetText(key == "Custom" and "Your own" or key == "Same" and "Same as walking" or key)
            end }
            rowsC[#rowsC + 1] = row
            b:SetScript("OnClick", function(self) ShowDrop(self, which, Repaint) end)
            Tip(b, e[2], { "Click: pick a color, or open the color wheel." })
            -- the line style (solid, dotted, dashed) for the line types
            if ns.STYLE_DEFAULT and ns.STYLE_DEFAULT[which] then
                local sb = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
                sb:SetSize(80, 22)
                sb:SetPoint("TOPLEFT", 298, y)
                local function PaintStyle() sb:SetText(ns.STYLE_NAMES[ns.LineStyle(which)]) end
                rowsC[#rowsC + 1] = { Paint = PaintStyle }
                sb:SetScript("OnClick", function()
                    local order = { solid = "dotted", dotted = "dashed", dashed = "solid" }
                    if ns.db then
                        ns.db.lineStyle = ns.db.lineStyle or {}
                        ns.db.lineStyle[which] = order[ns.LineStyle(which)]
                    end
                    Repaint()
                end)
                Tip(sb, e[2] .. ": line style", { "Click: switch between solid, dotted and dashed." })
            end
        end
        syncs[#syncs + 1] = Repaint
    end)

    -- My Places: saved places drawn on the world map and the minimap
    AddPage("My Places", function(p)
        local PM = ns.PlaceMarks
        local note = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        note:SetPoint("TOPLEFT", 0, -22)
        note:SetWidth(370)
        note:SetJustifyH("LEFT")
        note:SetText("Places you add in Search > My Places can show as markers. A place shows only when this switch and its own Show on Maps button are both on. New places follow New Places Show on Maps by Default.")
        Check(p, -78, "Show My Places on the Maps", { "On: the places that have Show on Maps turned on get a marker on the world map and the minimap.",
            "Off: no place markers at all. On by default; each place also needs its own Show on Maps turned on." },
            function() return not (ns.db and ns.db.placeMarkers == false) end,
            function(v) if ns.db then ns.db.placeMarkers = v end; if PM then PM.Refresh() end end)
        Check(p, -104, "New Places Show on Maps by Default", { "On: a place you add starts with Show on Maps turned on.",
            "Off: a new place starts hidden; turn it on from its own page. Places you already saved keep their setting." },
            function() return ns.db and ns.db.placeMarkNew == true end,
            function(v) if ns.db then ns.db.placeMarkNew = v and true or nil end end)
        -- all places at once
        local function AllBtn(label, x, on)
            local ab = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
            ab:SetSize(140, 22)
            ab:SetPoint("TOPLEFT", x, -296)
            ab.navFixed = true
            ab:SetText(label)
            ab:SetScript("OnClick", function()
                local k = ns.Entrances and ns.Entrances.SetAllMarkers(on) or 0
                ns.Print(("%d saved %s %s on the maps."):format(k, k == 1 and "place" or "places", on and "now show" or "no longer show"))
                if ns.RefreshSearch then ns.RefreshSearch() end
            end)
            Tip(ab, label, on and "Click: turn Show on Maps on for every saved place." or "Click: turn Show on Maps off for every saved place.")
        end
        local al = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        al:SetPoint("TOPLEFT", 4, -272)
        al:SetText("All Saved Places")
        AllBtn("Show All Places", 4, true)
        AllBtn("Hide All Places", 150, false)
        local sl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        sl:SetPoint("TOPLEFT", 4, -134)
        sl:SetText("Marker Shape")
        local shapeBtns = {}
        local function PaintShapes()
            local r, g, b = PM.RGB()
            local ar, ag, ab = ns.AccentRGB()
            for _, sb in ipairs(shapeBtns) do
                local on = PM.Shape() == sb.shape
                sb:SetBackdropBorderColor(on and ar or 0.4, on and ag or 0.4, on and ab or 0.45, on and 1 or 0.6)
                sb:SetBackdropColor(on and ar * 0.2 or 0.08, on and ag * 0.2 or 0.08, on and ab * 0.2 or 0.1, 0.95)
                sb.fill:SetVertexColor(r, g, b, 1)
            end
        end
        for i, shape in ipairs(PM.SHAPES) do
            local sb = CreateFrame("Button", nil, p, "BackdropTemplate")
            sb:SetSize(84, 66)
            sb:SetPoint("TOPLEFT", (i - 1) * 90, -154)
            sb:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            sb.shape = shape
            sb.edge = sb:CreateTexture(nil, "ARTWORK", nil, 1)
            sb.edge:SetSize(32, 32)
            sb.edge:SetPoint("TOP", 0, -8)
            sb.edge:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\Place" .. shape .. "Edge")
            sb.fill = sb:CreateTexture(nil, "ARTWORK", nil, 2)
            sb.fill:SetAllPoints(sb.edge)
            sb.fill:SetTexture("Interface\\AddOns\\OnMyWayGPS\\Media\\Place" .. shape)
            local t = sb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            t:SetPoint("BOTTOM", 0, 7)
            t:SetText(shape)
            sb:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            sb:SetScript("OnClick", function()
                if ns.db then ns.db.placeShape = shape end
                PaintShapes()
                PM.Refresh()
            end)
            Tip(sb, shape, "Click: use this shape for the place markers. A place can pick its own on its page.")
            shapeBtns[i] = sb
        end
        local cl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        cl:SetPoint("TOPLEFT", 4, -242)
        cl:SetText("Marker Color")
        local b = CreateFrame("Button", nil, p, "BackdropTemplate")
        b:SetSize(150, 22)
        b:SetPoint("TOPLEFT", 130, -238)
        b:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        b:SetBackdropColor(0, 0, 0, 0.8)
        b.sw = b:CreateTexture(nil, "ARTWORK")
        b.sw:SetSize(16, 14)
        b.sw:SetPoint("LEFT", 6, 0)
        b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.name:SetPoint("LEFT", b.sw, "RIGHT", 6, 0)
        local arrow = b:CreateTexture(nil, "OVERLAY")
        arrow:SetSize(16, 16)
        arrow:SetPoint("RIGHT", -2, 0)
        arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        local function PaintColor()
            b.sw:SetColorTexture(PM.RGB())
            local key = ns.ColorKey("place")
            b.name:SetText(key == "Auto" and "Match the Theme" or key == "Custom" and "Your own" or key)
            PaintShapes()
            PM.Refresh()
        end
        b:SetScript("OnClick", function(self) ShowDrop(self, "place", PaintColor) end)
        Tip(b, "Marker Color", { "Click: pick a color, or open the color wheel.", "Auto: the markers use the theme's accent color." })
        syncs[#syncs + 1] = PaintColor
        -- marker size: steps from half size to double
        local zl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        zl:SetPoint("TOPLEFT", 4, -332)
        zl:SetText("Marker Size")
        local sz = CreateFrame("Slider", nil, p)
        sz:SetOrientation("HORIZONTAL")
        sz:SetSize(140, 14)
        sz:SetPoint("TOPLEFT", 130, -330)
        local track = sz:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT", KNOB, 0); track:SetPoint("RIGHT", -KNOB, 0); track:SetHeight(6)
        track:SetColorTexture(1, 1, 1, 0.18)
        Knob(sz)
        sz:SetMinMaxValues(0.5, 2)
        sz:SetValueStep(0.1)
        if sz.SetObeyStepOnDrag then sz:SetObeyStepOnDrag(true) end
        sz:EnableMouseWheel(true)
        sz:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * 0.1) end)
        local zv = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        zv:SetPoint("LEFT", sz, "RIGHT", 10, 0)
        sz:SetScript("OnValueChanged", function(self, val)
            zv:SetText(("%d%%"):format(math.floor(val * 100 + 0.5)))
            if not self.busy and ns.db then ns.db.placeScale = math.floor(val * 10 + 0.5) / 10; if PM then PM.Refresh() end end
        end)
        Tip(sz, "Marker Size", { "Drag: make the place markers smaller or bigger on the world map and the minimap." })
        local ob = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        ob:SetSize(140, 22)
        ob:SetPoint("TOPLEFT", 4, -372)
        ob.navFixed = true
        ob:SetText("Open My Places")
        ob:SetScript("OnClick", function() if ns.OpenMyPlaces then ns.OpenMyPlaces() end end)
        Tip(ob, "Open My Places", "Click: open your saved places in the Search window.")
        syncs[#syncs + 1] = function()
            sz.busy = true
            sz:SetValue(PM and PM.Scale() or 1)
            sz.busy = false
        end
    end)

    -- Ride Markers: the zeppelin, boat or tram drawn on the maps while you ride it (RideMark.lua, which reads
    -- these settings each time it draws)
    AddPage("Ride Markers", function(p)
        local note = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        note:SetPoint("TOPLEFT", 0, -22)
        note:SetWidth(370)
        note:SetJustifyH("LEFT")
        note:SetText("The zeppelin, boat or tram drawn on the maps while you're on it. The small dot where its line starts always stays.")
        Check(p, -60, "Show Ride Markers", { "On (the default): your zeppelin, boat or tram is drawn on the maps, true to size, under your own arrow.", "Off: no drawing. The dot and the line stay." },
            function() return not (ns.db and ns.db.rideMark == false) end,
            function(v) if ns.db then ns.db.rideMark = v end end)
        local cl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        cl:SetPoint("TOPLEFT", 4, -106)
        cl:SetText("Marker Color")
        local b = CreateFrame("Button", nil, p, "BackdropTemplate")
        b:SetSize(150, 22)
        b:SetPoint("TOPLEFT", 130, -102)
        b:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
        b:SetBackdropColor(0, 0, 0, 0.8)
        b.sw = b:CreateTexture(nil, "ARTWORK")
        b.sw:SetSize(16, 14)
        b.sw:SetPoint("LEFT", 6, 0)
        b.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        b.name:SetPoint("LEFT", b.sw, "RIGHT", 6, 0)
        local arrow = b:CreateTexture(nil, "OVERLAY")
        arrow:SetSize(16, 16)
        arrow:SetPoint("RIGHT", -2, 0)
        arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        local function Paint()
            local key = ns.ColorKey("rideMark")
            b.sw:SetColorTexture(ns.ColorRGB(key == "Auto" and "zeppelin" or "rideMark"))
            b.name:SetText(key == "Auto" and "Match the Line" or key == "Custom" and "Your Own" or key)
        end
        b:SetScript("OnClick", function(self) ShowDrop(self, "rideMark", Paint) end)
        Tip(b, "Marker Color", { "Click: pick a color, or open the color wheel.", "Auto: the marker uses the color of that ride's line." })
        syncs[#syncs + 1] = Paint
        local tl = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        tl:SetPoint("TOPLEFT", 4, -146)
        tl:SetText("Transparency")
        local sl = CreateFrame("Slider", nil, p)
        sl:SetOrientation("HORIZONTAL")
        sl:SetSize(140, 14)
        sl:SetPoint("TOPLEFT", 130, -144)
        local track = sl:CreateTexture(nil, "BACKGROUND")
        track:SetPoint("LEFT", KNOB, 0); track:SetPoint("RIGHT", -KNOB, 0); track:SetHeight(6)
        track:SetColorTexture(1, 1, 1, 0.18)
        Knob(sl)
        sl:SetMinMaxValues(0, 0.9)
        sl:SetValueStep(0.05)
        if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
        sl:EnableMouseWheel(true)
        sl:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * 0.05) end)
        local v = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        v:SetPoint("LEFT", sl, "RIGHT", 10, 0)
        local function Show(val) v:SetText(("%d%%"):format(math.floor(val * 100 + 0.5))) end
        sl:SetScript("OnValueChanged", function(self, val)
            Show(val)
            if not self.busy and ns.db then ns.db.rideMarkAlpha = math.floor((1 - val) * 100 + 0.5) / 100 end
        end)
        Tip(sl, "Transparency", { "Drag right: the marker gets fainter. Left: more solid." })
        syncs[#syncs + 1] = function()
            local val = 1 - (ns.RideMark and ns.RideMark.Alpha() or 0.55)
            sl.busy = true
            sl:SetValue(val)
            Show(val)
            sl.busy = false
        end
    end)

    -- Windows: each NavKit window on its own, with its own settings (room for more later)
    AddPage("Windows", function(p)
        -- a row of radio buttons: items = { {key, label, tip}, ... }
        local function Radios(y, x0, step, items, get, set)
            local rs, prev = {}, nil
            local function Sync() local cur = get() for k, r in pairs(rs) do r:SetChecked(k == cur) end end
            for i, e in ipairs(items) do
                local r = CreateFrame("CheckButton", nil, p, "UIRadioButtonTemplate")
                r:SetSize(20, 20)
                local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
                l:SetJustifyV("MIDDLE")
                l:SetText(e[2])
                l:SetPoint("LEFT", r, "RIGHT", 3, 0)
                -- (each choice starts a little after the end of the one before, so the words never touch the next dot)
                if prev then r:SetPoint("LEFT", prev.label, "RIGHT", step, 0) else r:SetPoint("TOPLEFT", x0, y) end
                r:SetHitRectInsets(0, -(l:GetStringWidth() + 6), 0, 0)
                r.label = l
                prev = r
                r:SetScript("OnClick", function() set(e[1]) Sync() end)
                if e[3] then Tip(r, e[2], { e[3] }) end
                rs[e[1]] = r
            end
            syncs[#syncs + 1] = Sync
            return rs
        end
        local DirOn            -- (greys out the "Opens" choices unless the Trip window is docked)
        -- the Trip window on the screen (the map has its own)
        local th = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        th:SetPoint("TOPLEFT", 0, -22)
        th:SetText("Trip Window While You Play (The Map Keeps Its Own):")
        Radios(-42, 0, 18, {
            { "off", "Off", "Only on the world map." },
            { "dock", "At the Compass", "Docked to the compass (or arrow): its +/- button opens or closes it. It opens toward the side picked below." },
            { "float", "On Its Own", "A window of its own while the map is closed. Drag it where you like; its X hides it until the stops change." },
        }, function() return ns.db and ns.db.screenTrip or "off" end,
        function(k)
            if ns.db then ns.db.screenTrip = (k ~= "off") and k or nil end
            if k == "dock" and ns.db then ns.db.tripOpenAtArrow = true end
            if ns.PlaceScreenTrip then ns.PlaceScreenTrip() end
            if DirOn then DirOn() end
        end)
        local dl = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        dl:SetPoint("TOPLEFT", 0, -68)
        dl:SetHeight(20)
        dl:SetJustifyV("MIDDLE")
        dl:SetText("Opens:")
        local dirRs = Radios(-68, 46, 16, { { "down", "Down" }, { "up", "Up" }, { "left", "Left" }, { "right", "Right" } },
            function() return ns.db and ns.db.arrowTripDir or "down" end,
            function(k) if ns.db then ns.db.arrowTripDir = k end; if ns.PlaceScreenTrip then ns.PlaceScreenTrip() end end)
        DirOn = function()
            local on = ns.db and ns.db.screenTrip == "dock"
            local c = on and 1 or 0.45
            dl:SetTextColor(c, c, c)
            for _, r in pairs(dirRs) do
                r:SetEnabled(on and true or false)
                r:SetAlpha(on and 1 or 0.5)
                r.label:SetTextColor(c, c, c)
            end
        end
        syncs[#syncs + 1] = DirOn
        Check(p, -88, "Keep the Trip Window on the Screen With No Trip", { "On: the Trip window stays on the screen (docked or on its own) even with no stops, ready for the next ones.", "It also stays up behind the world map when you open it, so a windowed map shows it.", "Its X still hides it until the stops change." },
            function() return ns.db and ns.db.tripAlways and true or false end,
            function(v) if ns.db then ns.db.tripAlways = v or nil end; if ns.PlaceScreenTrip then ns.PlaceScreenTrip() end end)
        Check(p, -116, "Hide the Trip Window in Combat", { "On: the on-screen Trip window hides while you're in combat and comes back when it ends.", "The compass stays up." },
            function() return ns.db and ns.db.tripHideCombat and true or false end,
            function(v) if ns.db then ns.db.tripHideCombat = v or nil end; if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end end)
        local tn = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        tn:SetPoint("TOPLEFT", 0, -146)
        tn:SetText("The look of the windows and their accent color: the Theme tab.")
        local h = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        h:SetPoint("TOPLEFT", 0, -168)
        h:SetText("Background Opacity of Each Window (the text stays readable).")
        local faded = {}
        for _, w in ipairs(ns.WINDOWS or {}) do if not w.fixed then faded[#faded + 1] = w end end
        for i, w in ipairs(faded) do
            local y = -188 - (i - 1) * 26
            local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("TOPLEFT", 0, y - 2)
            l:SetWidth(196)
            l:SetJustifyH("LEFT")
            l:SetWordWrap(false)
            l:SetText(w.label)
            local sl = CreateFrame("Slider", nil, p)
            sl:SetOrientation("HORIZONTAL")
            sl:SetSize(120, 14)
            sl:SetPoint("TOPLEFT", 200, y)
            local track = sl:CreateTexture(nil, "BACKGROUND")
            track:SetPoint("LEFT", KNOB, 0)
            track:SetPoint("RIGHT", -KNOB, 0)
            track:SetHeight(6)
            track:SetColorTexture(1, 1, 1, 0.18)
            Knob(sl)
            sl:SetMinMaxValues(w.whole and 0.2 or 0, 1)
            sl:SetValueStep(0.05)
            if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
            sl:EnableMouseWheel(true)
            sl:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * 0.05) end)
            local v = p:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            v:SetPoint("LEFT", sl, "RIGHT", 10, 0)
            sl:SetScript("OnValueChanged", function(self, val)
                v:SetText(("%d%%"):format(math.floor(val * 100 + 0.5)))
                if self.busy then return end
                if ns.db then
                    ns.db.winAlpha = ns.db.winAlpha or {}
                    ns.db.winAlpha[w.key] = val
                end
                if ns.ApplyWindowAlpha then ns.ApplyWindowAlpha(w.key) end
            end)
            Tip(sl, w.label, { "Drag: how solid its background is (left: see-through, right: solid).",
                w.whole and "For the compass this fades the whole compass." or "The text and buttons stay as they are." })
            syncs[#syncs + 1] = function()
                sl.busy = true
                sl:SetValue(ns.WindowAlpha(w.key))
                v:SetText(("%d%%"):format(math.floor(ns.WindowAlpha(w.key) * 100 + 0.5)))
                sl.busy = false
            end
        end
    end)

    -- Theme: one look and one accent color for all NavKit windows (tiles to pick from)
    AddPage("Theme", function(p)
        local TILE = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1,
            insets = { left = 1, right = 1, top = 1, bottom = 1 } }
        local function Tile(parent, w, h)
            local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
            b:SetSize(w, h)
            b:SetBackdrop(TILE)
            b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
            b:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.06)
            return b
        end
        local themeTiles, accentTiles = {}, {}
        local function Sync()
            local ar, ag, ab = ns.AccentRGB()
            local cur = ns.WindowStyle and ns.WindowStyle() or "classic"
            for k, b in pairs(themeTiles) do
                local on = k == cur
                b:SetBackdropColor(on and 0.1 or 0.05, on and 0.12 or 0.05, on and 0.16 or 0.06, 0.95)
                if on then b:SetBackdropBorderColor(ar, ag, ab, 1) else b:SetBackdropBorderColor(0.3, 0.3, 0.32, 1) end
                b.name:SetTextColor(ar, ag, ab)
            end
            local acc = ns.AccentKey()
            for k, b in pairs(accentTiles) do
                local on = k == acc
                b:SetBackdropColor(on and 0.1 or 0.05, on and 0.12 or 0.05, on and 0.16 or 0.06, 0.95)
                if on then b:SetBackdropBorderColor(ar, ag, ab, 1) else b:SetBackdropBorderColor(0.3, 0.3, 0.32, 1) end
            end
        end
        local function Changed()
            if ns.ApplyWindowStyle then ns.ApplyWindowStyle() end
            if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
            if ns.PlaceMarks then pcall(ns.PlaceMarks.Refresh) end
            Sync()
            if ns.PaintOptionsAccent then ns.PaintOptionsAccent() end
        end
        for i, e in ipairs(ns.WINDOW_STYLES or {}) do
            local b = Tile(p, 122, 62)
            b:SetPoint("TOPLEFT", ((i - 1) % 3) * 128, -24 - math.floor((i - 1) / 3) * 68)
            b.name = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            b.name:SetPoint("TOPLEFT", 8, -7)
            b.name:SetText(e.label)
            local d = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            d:SetPoint("TOPLEFT", 8, -24)
            d:SetPoint("BOTTOMRIGHT", -6, 4)
            d:SetJustifyH("LEFT")
            d:SetJustifyV("TOP")
            d:SetText(e.short or "")
            b:SetScript("OnClick", function() if ns.db then ns.db.winStyle = e.key end; Changed() end)
            Tip(b, e.label, { e.tip })
            themeTiles[e.key] = b
        end
        local ah = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        ah:SetPoint("TOPLEFT", 0, -234)
        ah:SetText("Accent Color")
        local ad = p:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        ad:SetPoint("LEFT", ah, "RIGHT", 8, 0)
        ad:SetText("(titles, the current stop, buttons, edges)")
        for i, e in ipairs(ns.ACCENTS or {}) do
            local b = Tile(p, 90, 26)
            b:SetPoint("TOPLEFT", ((i - 1) % 4) * 96, -254 - math.floor((i - 1) / 4) * 32)
            local l = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("CENTER")
            l:SetText(e.label)
            local r, g, bb = ns.AccentRGB(e.key)
            l:SetTextColor(r, g, bb)
            b.label = l
            b:SetScript("OnClick", function() if ns.db then ns.db.accent = e.key end; Changed() end)
            if e.tip then Tip(b, e.label, { e.tip }) end
            accentTiles[e.key] = b
        end
        -- Your Own: hue, strength and brightness sliders, each with a track showing what it does
        local bars = {}
        local function PaintSliders()
            local h, s, v = ns.CustomHSV()
            for k, bar in ipairs(bars) do
                for i, seg in ipairs(bar.segs) do
                    local x = (i - 0.5) / #bar.segs
                    if k == 1 then seg:SetColorTexture(ns.HSVToRGB(x, 1, 1))
                    elseif k == 2 then seg:SetColorTexture(ns.HSVToRGB(h, x, v))
                    else seg:SetColorTexture(ns.HSVToRGB(h, s, 0.35 + 0.65 * x)) end
                end
                local val = (k == 1 and h) or (k == 2 and s) or v
                bar.busy = true
                bar:SetValue(val)
                bar.busy = false
            end
            local own = accentTiles.custom
            if own then own.label:SetTextColor(ns.AccentRGB("custom")) end
        end
        for i, e in ipairs({ { "Color", 0, 1 }, { "Strength", 0, 1 }, { "Brightness", 0.35, 1 } }) do
            local y = -356 - (i - 1) * 24
            local l = p:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            l:SetPoint("TOPLEFT", 4, y - 2)
            l:SetText(e[1])
            local sl = CreateFrame("Slider", nil, p)
            sl:SetOrientation("HORIZONTAL")
            sl:SetSize(240, 14)
            sl:SetPoint("TOPLEFT", 96, y)
            sl.segs = {}
            for k = 1, 24 do
                local seg = sl:CreateTexture(nil, "BACKGROUND")
                seg:SetSize((240 - 2 * KNOB) / 24, 8)
                seg:SetPoint("LEFT", KNOB + (k - 1) * (240 - 2 * KNOB) / 24, 0)
                sl.segs[k] = seg
            end
            Knob(sl)
            sl:SetMinMaxValues(e[2], e[3])
            sl:SetValueStep(0.01)
            if sl.SetObeyStepOnDrag then sl:SetObeyStepOnDrag(true) end
            sl:EnableMouseWheel(true)
            sl:SetScript("OnMouseWheel", function(self, d) self:SetValue(self:GetValue() + d * 0.02) end)
            sl:SetScript("OnValueChanged", function(self, val)
                if self.busy or not ns.db then return end
                local hsv = { ns.CustomHSV() }
                hsv[i] = val
                ns.db.accentHSV, ns.db.accent = hsv, "custom"
                Changed()
                PaintSliders()
            end)
            Tip(sl, e[1], { "Drag: set your own accent color. Moving a slider picks Your Own." })
            bars[i] = sl
        end
        Check(p, -432, "Docked Pane Uses My Theme", { "Off (the default): the pane docked beside the world map looks like the map window.", "On: it takes the theme and accent color picked here, always solid (window opacity doesn't apply)." },
            function() return ns.db and ns.db.dockTheme and true or false end,
            function(v) if ns.db then ns.db.dockTheme = v or nil end; Changed() end)
        syncs[#syncs + 1] = Sync
        syncs[#syncs + 1] = PaintSliders
    end)

    -- Commands: every /omw command (the same list /omw help prints)
    AddPage("Commands", function(p)
        local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 0, -26)
        sf:SetPoint("BOTTOMRIGHT", -24, 0)
        ns.ThemedScroll(sf)
        local child = CreateFrame("Frame", nil, sf)
        child:SetSize(350, 10)
        sf:SetScrollChild(child)
        local t = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", 0, 0)
        t:SetWidth(350)
        t:SetJustifyH("LEFT")
        t:SetSpacing(2)
        local lines = {}
        for _, c in ipairs(ns.COMMANDS or {}) do
            if c.head then
                lines[#lines + 1] = (#lines > 0 and "\n" or "") .. "|cffffd100" .. c.head .. "|r"
            else
                lines[#lines + 1] = "|cffffffff" .. c[1] .. "|r\n   |cffbbbbbb" .. c[2] .. "|r"
            end
        end
        t:SetText(table.concat(lines, "\n"))
        local function Fit() child:SetHeight(math.max(10, t:GetStringHeight() + 8)) end
        Fit()
        p:HookScript("OnShow", Fit)
    end)

    -- How to Use: a guide for a new user, in short numbered sections. It scrolls.
    -- (Every change to what the add-on does must update this text: see Docs\HANDOVER.md.)
    AddPage("How to Use", function(p)
        local wb = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        wb:SetSize(130, 20)
        wb:SetPoint("TOPRIGHT", -2, 2)
        wb:SetText("Welcome Window")
        wb:SetScript("OnClick", function() if ns.Welcome then ns.Welcome.Show() end end)
        p:HookScript("OnShow", function() if ns.StyleButton then ns.StyleButton(wb) end end)
        local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 0, -26)
        sf:SetPoint("BOTTOMRIGHT", -24, 0)
        ns.ThemedScroll(sf)
        local child = CreateFrame("Frame", nil, sf)
        child:SetSize(350, 10)
        sf:SetScrollChild(child)
        local t = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", 0, 0)
        t:SetWidth(350)
        t:SetJustifyH("LEFT")
        t:SetSpacing(3)
        local SECTIONS = {
            { "Welcome", {
                "Reopen the welcome screen with the button above, or /omw welcome.",
            } },
            { "Getting Started", {
                "Double-click the world map or minimap: Route Here starts a trip, Add Stop adds to it. Double-click a stop's marker to Remove it.",
                "A trip and planned stops stay through /reload and loading screens (such as changing continents), and are forgotten when you log in.",
                "A double-click that can't work says why in chat: no walkable way, or a window in the way (silent with Chat Messages on None). /omw report has details to send.",
                "Search: the magnifier on the map, the Trip window or the minimap button's menu.",
                "It finds quests, people, trainers, vendors, innkeepers, flight masters, banks, auction houses, stable masters, zones, named places, dungeon and raid entrances, and My Places.",
                "Quests need the free Questie addon (from CurseForge). Without it they're grayed out, and everything else works.",
                "People: about 2,900 vendors, trainers, innkeepers and others are built in, from the original game. With Questie, its own list is used instead.",
                "Anyone you talk to is saved for all your characters: name, what they do, and where you stood. Search then leads there, not to the older spot. New WoW: Forever people show up this way.",
                "Somebody moved? Talk to them again and the new spot replaces the old one.",
                "Ore, herbs and books aren't in Search: double-click their icon on the map.",
                "Keybindings page: your keys for Search and the Trip window, and a button to the game's Key Bindings.",
            } },
            { "The Compass", {
                "Shows the arrow, distance left and place; a line is drawn on the map and minimap.",
                "Drag to move it, double-click to search, right-click to stop the route.",
                "Compass page: strip or arrow, their sizes, and whether it stays up with no trip.",
            } },
            { "The Trip Window", {
                "Your stops with distance and time. Drag one to reorder (Order becomes Manual).",
                "X removes a stop; Undo at the bottom puts it back.",
                "A done stop has a circling-arrow button: click it if it was marked done by mistake.",
                "Planning: Go starts, Clear removes all stops.",
                "Order is Auto (the default) or Manual; set it any time, stops or not, and it's remembered. Moving a stop switches that list to Manual.",
                "Traveling: Go becomes Travel Types. Clear Route ends the route (click twice within 4 seconds).",
                "Title bar: gear = options, magnifier = Search (again to close), three bars = Prefer Roads, C = hide in combat (on-screen window).",
                "Alt on a row switches between flying and walking when they came out close.",
                "Window too short? It scrolls; \"2-4 of 4\" shows which stops you see.",
                "Windows page: show it while you play (Off, At the Compass or On Its Own), keep it up with no trip, or hide it in combat.",
            } },
            { "Docked Windows", {
                "Docked puts Search and Trip in one OnMyWay GPS pane beside the map, as tall as its window. Pick it on the welcome window or with the round Dock to Map button.",
                "The pane's X closes it; the round button brings it back, and a second click undocks. Search and Trip buttons and keys don't close docked windows.",
                "Right-click the button for the side: Auto, Left or Right. Drag the pane's side edges for width, the gold line for the Search and Trip heights.",
                "The map stops at the screen's edge with the pane on it; a full-screen map shrinks to fit. The pane looks like the map window, or your theme (Theme page).",
            } },
            { "Quests", {
                "Right-click a quest in the map's quest list, or Alt-click one in a tracker: Route to This Quest or Add to Trip.",
                "/omw tour adds every quest in your log as a stop.",
                "Kill and gather quests aim for the middle of their targets (turn off in General).",
                "A stop for a person ends within 8 yards with at most 12 yards of line left to walk (no lift or portal between), or when you talk to or target them.",
                "A stop for a named place (town, city quarter, farm) ends with 15 yards or less to walk. Undercity's Magic, Rogues' and War Quarters and The Apothecarium lead to the way in.",
            } },
            { "Floors and Levels", {
                "A new line comes within a few seconds when you're more than 12 yards off it (10 in buildings) or jump down. Meanwhile turning arrows show in the compass, round your marker on both maps, and by \"Recalculating...\" in the Trip window. General switches the minimap's arrows off.",
                "Solid line: walkable from here. Dotted: after a lift, portal or level change, a short steep climb, or a guess.",
                "\"No Known Route\": no way was found for all or part of the walk. The dotted part is a guess, so find your own way.",
                "Double-click where floors stack and a list asks which level. It lists only levels with somewhere to stand (no roofs), and says when it opened because a person's level isn't known. \"Underground, 60 yd down\" is measured from the ground there, whichever map you click.",
                "Your height is followed on stairs, ramps and towers, through jumps, falls, step-offs and short drops onto ramps or ledges (needs Collision Routes).",
                "\"Level not known\" in the compass: use Pick Level, Above, Below or Found in the Trip window.",
                "A quest icon on either map leads to its own giver or turn-in, on their level when known.",
                "Talking to someone saves their level for next time, when the add-on is sure of yours.",
                "Your level is kept over /reload or logging out, on stairs and tower platforms too. A wrong guess is put right when you walk where that level has a wall.",
                "After death, the corpse run goes to the floor you died on.",
                "\"Route ready\" means every walk has a known way.",
            } },
            { "Travel Types", {
                "Travel Types switches flight paths, boats, zeppelins, the Deeprun Tram, teleports, the Hearthstone, lifts and swimming. Prefer Roads is there too.",
                "Hearthstone: your inn is saved when you stand in it (or /omw hearth here). Routes can also use other travel items and wait out a short cooldown.",
                "Flights Win Close Calls Within: how close walking and flying may be before the flight wins.",
                "At a flight master the trip waits until you take off.",
                "A route set or changed in the air starts with your current flight.",
                "Flight lines curve the way the flight really goes. A flight taken start to end is learned and drawn the way you flew. /omw travel paths lists them.",
                "With Swimming on, Undercity and Stormwind canals are swum only when it saves a lot of walking.",
            } },
            { "Zeppelins and Ships", {
                "Tower: \"On the platform\" near the docking strip, \"On board\" on the docked zeppelin. Dock: \"At the dock\" within 20 yards, \"On board\" after a second on the boat. With Water Walking or Levitate on, only when its learned times say it's in, or once it moves.",
                "Ship times are learned from your rides; \"~\" means worked out from the other stop. /omw ships lists them.",
                "A trip started while riding or on a docked zeppelin begins with that ride.",
                "Stayed past your stop or boarded the wrong one? The trip is reworked: this ride, the way back, then the walk. The same after a portal to another continent.",
                "On board, both maps show the ship from above, true to size and heading, under your arrow, with the ride's line starting at a dot on its nose. It shows before it leaves. In the Deeprun Tram the minimap shows your train.",
                "Options > Ride Markers turns that drawing off or sets its color and transparency. The dot stays.",
            } },
            { "Roads and Collision Routes", {
                "Prefer Roads: None = shortest, Strong = keeps to roads, Roads Whenever Possible = most.",
                "Collision Routes (on by default, recommended): finer routes from the game's walls and water, for about 45 to 65 MB more memory. Switch it off in General.",
                "It keeps off ground too steep to walk and goes round to the real way in. Roads and traced trails always count as walkable.",
                "Trails and bridges missing from the game data are hand traced in 28 zones, such as Silithus, Arathi Highlands and Riverglades. With Prefer Roads on, routes follow them, winding ones too.",
                "On stairs, ramps and narrow ways the line keeps to the middle, and follows traced circles, such as round a statue.",
                "No walkable way up a hilltop or ledge: the line goes to the easiest climb and dots only that bit. Try jumping there.",
            } },
            { "My Places and Markers", {
                "Search > My Places > Add Place (or /omw place add <name>) saves where you stand. Each place has Rename, Remove and Show on Maps.",
                "Shape, size, color and switches: the My Places page.",
                "Dungeon and raid entrances are in Search. Walking in saves the door's exact spot.",
            } },
            { "Buttons and Looks", {
                "Round map buttons: Search, Trip, Dock to Map, Travel Types, Clear Route and Options.",
                "Map Buttons page: which way they unfold. Right-click the main one to keep them open, Shift-drag to move it.",
                "Theme page: seven window styles, one the game's own look (Blizzard, always gold), and your accent color, picked or mixed with the Color, Strength and Brightness sliders. Headings follow it.",
                "Colors and Windows pages: line colors and styles, and window see-through.",
            } },
            { "The Minimap Button", {
                "Click: Trip window, Travel Types, Search, Clear Route, chat messages. Right-click: Options. Drag it round the minimap.",
                "Chat Messages (General): All, Important (only problems) or None. /omw commands still answer.",
            } },
            { "Known Limits", {
                "No arrow or route inside dungeons and raids: the game hides your position.",
                "Your level can be wrong on some stairs and multi-floor places.",
                "Some new WoW: Forever people have no known height until you talk to them.",
                "Some roads and trails aren't mapped yet.",
                "Your place on a zeppelin or boat is an estimate.",
                "Searching for quests needs the free Questie addon.",
                "Without Questie, some built-in people may have moved, and new ones are found once you've talked to them.",
                "Made for the English game client. In other languages your level can be wrong more often.",
            } },
            { "Other Things", {
                "Dead: the route takes you to your body, and your trip waits. New trips and stops have to wait until you're alive again.",
                "Distances in yards or meters: General.",
                "Looking for a setting? Type in Search Options at the top of this window.",
                "Memory: floor plans of buildings load as you come near and are put away again later, so the add-on's memory goes up and down.",
                "Commands: the Commands page, or /omw help.",
                "Something wrong? /omw report opens a report to copy.",
            } },
        }
        local out = {}
        for _, sec in ipairs(SECTIONS) do
            out[#out + 1] = "|cffffd100" .. sec[1] .. "|r"
            for _, line in ipairs(sec[2]) do
                out[#out + 1] = "|cffffd100-|r " .. line
            end
            out[#out + 1] = " "
        end
        t:SetText(table.concat(out, "\n"))
        child:SetHeight(math.max(10, t:GetStringHeight() + 8))
        p:HookScript("OnShow", function() child:SetHeight(math.max(10, t:GetStringHeight() + 8)) end)
    end)

    -- Debug: only there while debug mode is on (Debug.lua)
    local debugPage
    if ns.Debug then
        AddPage("Debug", function(p)
            local off = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
            off:SetSize(150, 24)
            off:SetPoint("TOPLEFT", 0, -26)
            off:SetText("Turn Off Debug Mode")
            local function Fit() local fs = off:GetFontString() if fs then off:SetWidth(fs:GetStringWidth() + 24) end end
            Fit()
            p:HookScript("OnShow", Fit)
            Tip(off, "Turn Off Debug Mode", { "Click: this page, its drawings and its commands are gone.", "Back on: three double-clicks in a row on the small logo in this window's corner." })
            off:SetScript("OnClick", function() ns.Debug.Set(false) end)
            for i, l in ipairs(ns.Debug.LAYERS) do
                Check(p, -30 - i * 28, l.label, l.tip, function() return ns.db and ns.db[l.key] end, function(v) ns.Debug.SetLayer(l.key, v) end)
            end
            local h = p:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            h:SetPoint("TOPLEFT", 0, -186)
            h:SetText("Debug Commands")
            local sf = CreateFrame("ScrollFrame", nil, p, "UIPanelScrollFrameTemplate")
            sf:SetPoint("TOPLEFT", 0, -206)
            sf:SetPoint("BOTTOMRIGHT", -24, 0)
            ns.ThemedScroll(sf)
            local child = CreateFrame("Frame", nil, sf)
            child:SetSize(350, 10)
            sf:SetScrollChild(child)
            local t = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            t:SetPoint("TOPLEFT", 0, 0)
            t:SetWidth(350)
            t:SetJustifyH("LEFT")
            t:SetSpacing(2)
            local lines = {}
            for _, c in ipairs(ns.Debug.COMMANDS) do lines[#lines + 1] = "|cffffffff" .. c[1] .. "|r\n   |cffbbbbbb" .. c[2] .. "|r" end
            t:SetText(table.concat(lines, "\n"))
            local function Fit() child:SetHeight(math.max(10, t:GetStringHeight() + 8)) end
            Fit()
            p:HookScript("OnShow", Fit)
        end)
        debugPage = #pages
        -- (set apart from the other tabs: at the bottom of the column)
        tabs[debugPage]:ClearAllPoints()
        tabs[debugPage]:SetPoint("BOTTOMLEFT", 14, 20)
        tabs[debugPage]:SetShown(ns.Debug.On())
        function ns.ShowDebugPage(on)
            tabs[debugPage]:SetShown(on and true or false)
            if not on and selected == debugPage then Select(1) end
        end
    end

    -- (opens the options window on a page by its name: the welcome window's How to Use button)
    function ns.OpenOptionsPage(name)
        win:Show()
        for i, b in ipairs(tabs) do
            if b.text and b.text:GetText() == name then Select(i) end
        end
    end

    -- Text in the accent color: every heading in the game's gold font (not buttons: they have their own
    -- painting), the gold words inside the long texts, the divider and the tabs.
    local heads, texts = {}, {}
    local function Collect(f, depth)
        if depth > 5 then return end
        local kind = f:GetObjectType()
        if kind ~= "Button" and kind ~= "CheckButton" then
            for _, r in ipairs({ f:GetRegions() }) do
                if r:GetObjectType() == "FontString" then
                    local font, raw = r:GetFontObject(), r:GetText()
                    if raw and raw:find("|cffffd100", 1, true) then texts[#texts + 1] = { r, raw }
                    elseif font == GameFontNormal or font == GameFontNormalLarge then heads[#heads + 1] = r end
                end
            end
        end
        for _, c in ipairs({ f:GetChildren() }) do Collect(c, depth + 1) end
    end
    for _, p in ipairs(pages) do Collect(p, 1) end
    local function PaintAccent()
        local r, g, b = ns.AccentRGB()
        for _, fs in ipairs(heads) do fs:SetTextColor(r, g, b) end
        local hex = ("|cff%02x%02x%02x"):format(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255))
        for _, t in ipairs(texts) do t[1]:SetText((t[2]:gsub("|cffffd100", hex))) end
        divider:SetColorTexture(r, g, b, 0.25)
        t:SetTextColor(r, g, b)
        PaintTabs()
    end
    ns.PaintOptionsAccent = PaintAccent
    syncs[#syncs + 1] = PaintAccent

    local clearSearch
    -- Search: a box in the header finds any option on any page, by its name or its tooltip's words.
    do
        local box = CreateFrame("EditBox", "OpenMapNavKitOptionsSearch", win, "BackdropTemplate")
        box:SetSize(180, 20)
        box:SetPoint("RIGHT", win.navBar, "RIGHT", -34, 0)
        box:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 10, insets = { left = 2, right = 2, top = 2, bottom = 2 } })
        box:SetBackdropColor(0, 0, 0, 0.8)
        box:SetAutoFocus(false)
        box:SetFontObject(GameFontHighlightSmall)
        box:SetTextInsets(8, 8, 0, 0)
        box:SetMaxLetters(40)
        local hint = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        hint:SetPoint("LEFT", 8, 0)
        hint:SetText("Search Options...")

        local list = CreateFrame("Frame", nil, win)
        list:SetPoint("TOPLEFT", 166, -50)
        list:SetPoint("BOTTOMRIGHT", -16, 30)
        list:Hide()
        local note = list:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        note:SetPoint("BOTTOMLEFT", 0, 0)
        local rows, found, index = {}, {}, nil

        -- the frame put round the option picked, for a moment
        local mark = CreateFrame("Frame", nil, win)
        mark:Hide()
        local edges = {}
        for k = 1, 4 do
            local e = mark:CreateTexture(nil, "OVERLAY")
            if k == 1 then e:SetPoint("TOPLEFT"); e:SetPoint("TOPRIGHT"); e:SetHeight(2)
            elseif k == 2 then e:SetPoint("BOTTOMLEFT"); e:SetPoint("BOTTOMRIGHT"); e:SetHeight(2)
            elseif k == 3 then e:SetPoint("TOPLEFT"); e:SetPoint("BOTTOMLEFT"); e:SetWidth(2)
            else e:SetPoint("TOPRIGHT"); e:SetPoint("BOTTOMRIGHT"); e:SetWidth(2) end
            edges[k] = e
        end
        local marked = 0
        local function Mark(target, label)
            mark:ClearAllPoints()
            mark:SetPoint("TOPLEFT", target, "TOPLEFT", -3, 3)
            mark:SetPoint("BOTTOMRIGHT", label or target, "BOTTOMRIGHT", 3, -3)
            mark:SetFrameLevel(win:GetFrameLevel() + 20)
            for _, e in ipairs(edges) do e:SetColorTexture(ns.AccentRGB()) end
            mark:Show()
            marked = marked + 1
            local mine = marked
            C_Timer.After(3, function() if mine == marked then mark:Hide() end end)
        end

        local function Plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
        -- every control with a tooltip, every short label, and the long texts (which only lead to their page)
        local function Index()
            local out = {}
            for i, p in ipairs(pages) do
                local page = Plain(tabs[i].text:GetText())
                out[#out + 1] = { page = i, name = page, label = page, hay = page:lower() }
                local long = {}
                local function Walk(f, depth)
                    if depth > 5 then return end
                    local tip = f.navTip
                    local words, own = {}, nil
                    for _, r in ipairs({ f:GetRegions() }) do
                        if r:GetObjectType() == "FontString" then
                            local s = Plain(r:GetText())
                            if s ~= "" then words[#words + 1] = s; own = own or r end
                        end
                    end
                    local kind = f:GetObjectType()
                    if tip or kind == "Button" or kind == "CheckButton" then
                        local name = tip and Plain(tip[1]) or words[1]
                        if name then
                            local lines = tip and tip[2]
                            lines = type(lines) == "table" and table.concat(lines, " ") or (type(lines) == "string" and lines) or ""
                            out[#out + 1] = { page = i, name = page, label = name, frame = f, text = kind == "CheckButton" and own or nil,
                                hay = (name .. " " .. table.concat(words, " ") .. " " .. Plain(lines)):lower() }
                        end
                    else
                        for _, r in ipairs({ f:GetRegions() }) do
                            if r:GetObjectType() == "FontString" then
                                local s = Plain(r:GetText())
                                if #s > 48 then long[#long + 1] = s
                                elseif s ~= "" and s ~= page and not s:match("^[%d%%]+$") then
                                    out[#out + 1] = { page = i, name = page, label = (s:gsub(":$", "")), frame = r, hay = s:lower() }
                                end
                            end
                        end
                    end
                    for _, c in ipairs({ f:GetChildren() }) do Walk(c, depth + 1) end
                end
                local from = #out
                Walk(p, 1)
                -- (the page's name finds its options too, and opacity, transparency and see-through are one thing)
                for k = from + 1, #out do
                    local e = out[k]
                    e.hay = e.hay .. " " .. page:lower()
                    if e.hay:find("opacity", 1, true) or e.hay:find("transparen", 1, true) or e.hay:find("see-through", 1, true) or e.hay:find("how solid", 1, true) then
                        e.hay = e.hay .. " opacity transparency translucency see-through"
                    end
                end
                if #long > 0 then
                    out[#out + 1] = { page = i, name = page, label = "Mentioned on " .. page, text_only = true, hay = table.concat(long, " "):lower() }
                end
            end
            return out
        end

        local function Pick(e)
            box:SetText("")
            box:ClearFocus()
            Select(e.page)
            if e.frame then Mark(e.frame, e.text) end
        end
        local function Row(k)
            local b = rows[k]
            if b then return b end
            b = CreateFrame("Button", nil, list)
            b:SetSize(370, 24)
            b:SetPoint("TOPLEFT", 0, -(k - 1) * 26)
            b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            b.where = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
            b.where:SetPoint("RIGHT", -4, 0)
            b.label = b:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            b.label:SetPoint("LEFT", 4, 0)
            b.label:SetPoint("RIGHT", b.where, "LEFT", -8, 0)
            b.label:SetJustifyH("LEFT")
            b.label:SetWordWrap(false)
            b:SetScript("OnClick", function(self) if self.entry then Pick(self.entry) end end)
            rows[k] = b
            return b
        end
        local function Find()
            local q = strtrim(box:GetText() or ""):lower()
            hint:SetShown(q == "")
            if q == "" then
                if list:IsShown() then list:Hide(); Select(selected) end
                return
            end
            index = index or Index()
            local first, rest, seen = {}, {}, {}
            for _, e in ipairs(index) do
                local all = true
                for word in q:gmatch("%S+") do
                    if not e.hay:find(word, 1, true) then all = false break end
                end
                if e.page == debugPage and not ns.Debug.On() then all = false end
                local key = e.page .. "/" .. e.label
                if all and not seen[key] then
                    seen[key] = true
                    local into = (not e.text_only and e.label:lower():find(q, 1, true)) and first or rest
                    into[#into + 1] = e
                end
            end
            for _, e in ipairs(rest) do first[#first + 1] = e end
            found = first
            for _, p in ipairs(pages) do p:Hide() end
            mark:Hide()
            list:Show()
            for k = 1, math.max(#rows, math.min(#found, 16)) do
                local e = k <= 16 and found[k] or nil
                local b = Row(k)
                b.entry = e
                b:SetShown(e and true or false)
                if e then b.label:SetText(e.label); b.where:SetText(e.name) end
            end
            note:SetText(#found == 0 and "Nothing found." or #found > 16 and ((#found - 16) .. " more: type more to narrow it down.") or "")
        end
        box:SetScript("OnTextChanged", Find)
        box:SetScript("OnEnterPressed", function() if found[1] and list:IsShown() then Pick(found[1]) else box:ClearFocus() end end)
        box:SetScript("OnEscapePressed", function() box:SetText(""); box:ClearFocus() end)
        -- (called by the window's own OnShow and OnHide below: SetScript there would drop a hook made here)
        clearSearch = function() box:SetText(""); box:ClearFocus(); list:Hide(); mark:Hide() end
        -- (a tab clicked while results show: the results go)
        for _, b in ipairs(tabs) do b:HookScript("OnClick", function() if list:IsShown() then box:SetText(""); box:ClearFocus(); list:Hide() end end) end
        ns.FindOptions = function(q) box:SetText(q); Find(); return found end
    end

    win:SetScript("OnShow", function(self)
        -- (always opens in the middle of the screen, wherever it was dragged last time)
        self:ClearAllPoints()
        self:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
        for _, f in ipairs(syncs) do pcall(f) end
        clearSearch()
        Select(1)
    end)
    win:SetScript("OnHide", function() if drop then drop:Hide() end; clearSearch() end)
    win:Hide()
end

function ns.SyncOptions()
    if win and win:IsShown() then for _, f in ipairs(syncs) do pcall(f) end end
end

function ns.ToggleOptions()
    if not win then return end
    win:SetShown(not win:IsShown())
end

function ns.InitOptions()
    Build()
    -- an entry in the game's own Options > AddOns list with a button that opens this window
    pcall(function()
        local p = CreateFrame("Frame")
        p.name = "OnMyWay GPS"
        local ic = p:CreateTexture(nil, "ARTWORK")
        ic:SetSize(32, 32)
        ic:SetPoint("TOPLEFT", 16, -12)
        ic:SetTexture(ns.ICON)
        local h = p:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
        h:SetPoint("LEFT", ic, "RIGHT", 8, 0)
        h:SetText("OnMyWay GPS")
        local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
        b:SetSize(200, 26)
        b:SetPoint("TOPLEFT", 16, -56)
        b:SetText("Open options window")
        b:SetScript("OnClick", function()
            if HideUIPanel and SettingsPanel then pcall(HideUIPanel, SettingsPanel) end
            if win then win:Show() end
        end)
        if Settings and Settings.RegisterCanvasLayoutCategory then
            local cat = Settings.RegisterCanvasLayoutCategory(p, p.name)
            Settings.RegisterAddOnCategory(cat)
        elseif InterfaceOptions_AddCategory then
            InterfaceOptions_AddCategory(p)
        end
    end)
end
