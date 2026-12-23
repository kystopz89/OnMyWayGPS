local ADDON, ns = ...

-- NavKit's button on the minimap's edge, like other add-ons have. Drag it around the edge.
-- Click: quick options (Trip window, Travel types, Search, Clear
-- route, Chat messages, hide this button). Right-click: the Options window.
local btn, quick

-- The area the minimap shows: half its width, and where its middle is from the Minimap frame's middle.
-- Usually the Minimap frame itself. A minimap add-on that zooms out past the game's range (OpenMap
-- Mini) shrinks the Minimap frame inside a bigger one; then the bigger one is the edge (ns.MiniView).
local function View()
    local w = Minimap:GetWidth() or 140
    if ns.MiniView then
        local ok, r, ox, oy, big = pcall(ns.MiniView, w)
        if ok and type(r) == "number" and type(ox) == "number" and type(oy) == "number" then
            return r + 4, ox, oy, big
        end
    end
    return w / 2, 0, 0, false
end

-- Round or square, the way minimap add-ons say it (GetMinimapShape, as other buttons use).
-- Corner and side shapes count as round here. A shrunk far-zoom frame is round.
local function IsSquare(big)
    if big or not GetMinimapShape then return false end
    local ok, shape = pcall(GetMinimapShape)
    return ok and shape == "SQUARE"
end

-- Docked by another add-on (OpenMap Mini lays its minimap buttons round its own edge): leave it there.
local function DockedElsewhere()
    if btn:GetNumPoints() < 1 then return false end
    local _, rel = btn:GetPoint(1)
    return rel ~= nil and rel ~= Minimap
end

local lastKey
local function ViewKey()
    local half, ox, oy, big = View()
    return table.concat({ half, ox, oy, tostring(big), tostring(IsSquare(big)) }, ":")
end

local function Place(force)
    if not btn then return end
    if not force and DockedElsewhere() then return end
    local half, ox, oy, big = View()
    local a = math.rad(ns.db and ns.db.miniBtnAngle or 200)
    local c, s = math.cos(a), math.sin(a)
    local dist = half + 5     -- (like other minimap buttons: on the ring, not floating off it)
    local x, y
    if IsSquare(big) then
        -- (the edge of a square: out along the angle, held to the square)
        x = math.max(-dist, math.min(dist, c * dist * 1.4142))
        y = math.max(-dist, math.min(dist, s * dist * 1.4142))
    else
        x, y = c * dist, s * dist
    end
    btn:ClearAllPoints()
    btn:SetPoint("CENTER", Minimap, "CENTER", ox + x, oy + y)
    lastKey = ViewKey()
end

-- (the shown area changes without a size event when a far-zoom map is dragged or reshaped)
local function Watch(self, e)
    self.idle = (self.idle or 0) + e
    if self.idle < 0.3 then return end
    self.idle = 0
    if ViewKey() ~= lastKey then Place() end
end

----------------------------------------------------------------------
-- Quick options (click)
----------------------------------------------------------------------
local function BuildQuick()
    quick = CreateFrame("Frame", "OpenMapNavKitQuick", UIParent, "BackdropTemplate")
    -- (the same strata as the Travel Types menu it opens, so that one can come up over it)
    quick:SetFrameStrata("FULLSCREEN_DIALOG")
    quick:SetToplevel(true)
    quick:SetClampedToScreen(true)
    quick:EnableMouse(true)
    quick:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    -- (a slim title bar, like the Travel Types menu's)
    ns.TitleBar(quick, { h = 24 })
    local t = quick:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("LEFT", quick.navBar, "LEFT", 10, 0)
    t:SetText(ns.TITLE)
    quick.navTitle = t
    local y = -34
    quick.checks = {}
    local function Button(label, fn)
        local b = CreateFrame("Button", nil, quick, "UIPanelButtonTemplate")
        b:SetSize(196, 22)
        b:SetPoint("TOPLEFT", 12, y)
        b:SetText(label)
        b:SetScript("OnClick", function(self) fn(self) end)
        y = y - 24
        return b
    end
    local function Check(label, get, set)
        local c = CreateFrame("CheckButton", nil, quick, "UICheckButtonTemplate")
        c:SetSize(24, 24)
        c:SetPoint("TOPLEFT", 10, y)
        local l = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("LEFT", c, "RIGHT", 2, 0)
        l:SetText(label)
        c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
        c.get = get
        quick.checks[#quick.checks + 1] = c
        y = y - 24
    end
    Button("Trip Window", function()
        quick:Hide()
        if ns.ShowTripAlone then ns.ShowTripAlone() elseif ns.ShowTripWindow then ns.ShowTripWindow() end
    end)
    Button("Travel Types...", function(self) if ns.ToggleTravelMenu then ns.ToggleTravelMenu(self) end end)
    Button("Search", function() quick:Hide(); if ns.ShowSearchAlone then ns.ShowSearchAlone() elseif ns.OpenMapHelp then ns.OpenMapHelp() end end)
    Button("Clear Route", function() quick:Hide(); ns.ClearRoute() end)
    Button("Options...", function() quick:Hide(); if ns.ToggleOptions then ns.ToggleOptions() end end)
    y = y - 4
    -- Chat Messages: All / Important / None
    local ct = quick:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    ct:SetPoint("TOPLEFT", 14, y - 4)
    ct:SetText("Chat Messages:")
    y = y - 20
    local chats, cx = {}, 12
    for i, e in ipairs(ns.CHAT_LEVELS) do
        local r = CreateFrame("CheckButton", nil, quick, "UIRadioButtonTemplate")
        r:SetSize(18, 18)
        r:SetPoint("TOPLEFT", cx, y)
        local l = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("LEFT", r, "RIGHT", 1, 0)
        l:SetText(e[2])
        r.get = function() return ns.ChatLevel() == e[1] end
        r:SetScript("OnClick", function()
            ns.SetChatLevel(e[1])
            for _, o in ipairs(chats) do o:SetChecked(o.get()) end
        end)
        chats[i] = r
        quick.checks[#quick.checks + 1] = r
        cx = cx + 22 + l:GetStringWidth() + 10
    end
    y = y - 24
    Check("Show This Minimap Button", function() return not (ns.db and ns.db.miniBtnHidden) end,
        function(v)
            if ns.db then ns.db.miniBtnHidden = not v end
            ns.UpdateMinimapButton()
            if not v then ns.Print("Minimap button hidden. Options > General brings it back.") end
        end)
    quick:SetSize(220, -y + 10)
    local idle = 0
    quick:SetScript("OnUpdate", function(self, e)
        if self:IsMouseOver() or (btn and btn:IsMouseOver()) then idle = 0 return end
        idle = idle + e
        if idle > 3 then self:Hide() end
    end)
    if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitQuick") end
    quick:Hide()
    if ns.FitOnShow then pcall(ns.FitOnShow) end
    if ns.HookWindowAlpha then pcall(ns.HookWindowAlpha) end
end

local function ShowQuick()
    if not quick then BuildQuick() end
    if quick:IsShown() then quick:Hide() return end
    for _, c in ipairs(quick.checks) do c:SetChecked(c.get() and true or false) end
    ns.PlacePopup(quick, btn)
    quick:Show()
end

----------------------------------------------------------------------
-- The button
----------------------------------------------------------------------
function ns.UpdateMinimapButton()
    if not btn then return end
    btn:SetShown(not (ns.db and ns.db.miniBtnHidden))
    Place()
end

function ns.InitMinimapButton()
    if not Minimap then return end
    btn = CreateFrame("Button", "OpenMapNavKitMinimapButton", Minimap)
    btn:SetSize(31, 31)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(Minimap:GetFrameLevel() + 8)
    btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    btn:RegisterForDrag("LeftButton")
    local bg = btn:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)
    local icon = btn:CreateTexture(nil, "ARTWORK")
    icon:SetSize(19, 19)
    icon:SetTexture(ns.ICON)
    icon:SetPoint("TOPLEFT", 6, -6)
    local border = btn:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    btn:SetScript("OnClick", function(_, b)
        if b == "RightButton" then if ns.ToggleOptions then ns.ToggleOptions() end else ShowQuick() end
    end)
    btn:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local s = Minimap:GetEffectiveScale()
            local _, ox, oy = View()   -- (the shown area's middle: not the Minimap frame's when zoomed out far)
            local a = math.deg(math.atan2(cy / s - my - oy, cx / s - mx - ox))
            if ns.db then ns.db.miniBtnAngle = a end
            Place(true)   -- (a drag is the player's own choice: it takes the button back from any dock)
        end)
    end)
    btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", Watch) end)
    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:SetText(ns.TITLE)
        GameTooltip:AddLine("Click: quick options.", 1, 1, 1)
        GameTooltip:AddLine("Right-click: options.", 1, 1, 1)
        GameTooltip:AddLine("Drag: move it around the minimap.", 1, 1, 1)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    btn:SetScript("OnUpdate", Watch)
    ns.UpdateMinimapButton()
    -- (a minimap add-on may resize the minimap later)
    Minimap:HookScript("OnSizeChanged", function() pcall(Place) end)
end
