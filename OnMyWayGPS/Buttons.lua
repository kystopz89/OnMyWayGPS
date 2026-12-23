local ADDON, ns = ...

-- One round gold-ring button on the map. Click it to open or close the other
-- round buttons; right-click to pin them open. Shift-drag moves the group.
local function Over(f)
    if f.IsMouseOver then return f:IsMouseOver() end
    return MouseIsOver and MouseIsOver(f)
end

local function MakeButton(parent, iconPath, title, desc, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(31, 31)
    b:SetFrameStrata("DIALOG")
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")

    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetSize(53, 53)
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetPoint("TOPLEFT")

    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)

    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetTexture(iconPath)
    icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    icon:SetPoint("TOPLEFT", 7, -6)

    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    b:SetScript("OnClick", onClick)
    b:SetScript("OnEnter", function(self)
        -- Put the tooltip beside the row of buttons, never on top of it: left of a column
        -- (right of it near the screen's left edge), below a row (above it near the bottom).
        local dir = ns.db and ns.db.btnDir or "down"
        GameTooltip:SetOwner(self, "ANCHOR_NONE")
        GameTooltip:ClearAllPoints()
        local GAP = 8
        if dir == "left" or dir == "right" then
            local bottom = self:GetBottom() or 0
            if bottom * self:GetEffectiveScale() < 200 then
                GameTooltip:SetPoint("BOTTOM", self, "TOP", 0, GAP)
            else
                GameTooltip:SetPoint("TOP", self, "BOTTOM", 0, -GAP)
            end
        else
            local left = self:GetLeft() or 0
            if left * self:GetEffectiveScale() < 300 then
                GameTooltip:SetPoint("LEFT", self, "RIGHT", GAP, 0)
            else
                GameTooltip:SetPoint("RIGHT", self, "LEFT", -GAP, 0)
            end
        end
        GameTooltip:SetText(title)
        -- (one action per line: "Click: ...", "Right-click: ...", "Shift-drag: ...")
        local lines = type(desc) == "function" and desc() or desc
        if type(lines) ~= "table" then lines = { lines } end
        for _, l in ipairs(lines) do GameTooltip:AddLine(l, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

-- Route to whatever is selected: the tracked quest, else your map waypoint.
function ns.InitButtons()
    local db = ns.db or {}
    local anchor = WorldMapFrame.ScrollContainer or WorldMapFrame
    local STEP = 34

    local col = CreateFrame("Frame", "OpenMapNavKitButtons", WorldMapFrame)
    col:SetSize(36, 36)
    db.btnDir = db.btnDir or "down"
    col:SetFrameStrata("DIALOG")
    col:SetMovable(true)
    -- The column hangs from the corner of the map it's nearest to, so it stays against the map's
    -- border when the map isn't fullscreen. db.btnPos = { x, y, corner }; the older { x, y } form
    -- hung from the top right, and is turned into a corner the first time the map is open.
    local pos = db.btnPos
    local function Corner() return pos and pos[3] or "TOPRIGHT" end
    local function PlaceCol()
        col:ClearAllPoints()
        col:SetPoint(Corner(), anchor, Corner(), pos and pos[1] or -8, pos and pos[2] or -44)
    end
    PlaceCol()
    -- the offset of the column from a corner of the map, and which corner is nearest
    local function NearestCorner()
        local l, r, t, b = col:GetLeft(), col:GetRight(), col:GetTop(), col:GetBottom()
        local al, ar, at, ab = anchor:GetLeft(), anchor:GetRight(), anchor:GetTop(), anchor:GetBottom()
        if not (l and r and t and b and al and ar and at and ab) then return nil end
        local cx, cy = (l + r) / 2, (t + b) / 2
        local right = cx > (al + ar) / 2
        local top = cy > (at + ab) / 2
        local corner = (top and "TOP" or "BOTTOM") .. (right and "RIGHT" or "LEFT")
        return corner, (right and r - ar or l - al), (top and t - at or b - ab)
    end
    if pos and not pos[3] then
        WorldMapFrame:HookScript("OnShow", function()
            C_Timer.After(0.2, function()
                if not (pos and not pos[3]) then return end
                local corner, x, y = NearestCorner()
                if corner then
                    pos = { x, y, corner }
                    db.btnPos = pos
                    PlaceCol()
                end
            end)
        end)
    end

    local children, expanded, pinned, idle = {}, false, db.pinned and true or false, 0
    local main, pinDot

    local VEC = { down = { 0, -1 }, up = { 0, 1 }, left = { -1, 0 }, right = { 1, 0 } }
    local function Layout()
        local v = VEC[db.btnDir or "down"] or VEC.down
        for i, c in ipairs(children) do
            c:ClearAllPoints()
            c:SetPoint("CENTER", main, "CENTER", v[1] * i * STEP, v[2] * i * STEP)
            c:SetShown(expanded)
        end
    end
    ns.LayoutButtons = function() Layout() end
    local function SetExpanded(v)
        expanded, idle = v, 0
        Layout()
    end

    main = MakeButton(col, ns.ICON, "OnMyWay GPS",
        { "Click: show or hide the buttons.", "Right-click: pin them open.", "Shift-drag: move." },
        function(_, btn)
            if btn == "RightButton" then
                pinned = not pinned
                db.pinned = pinned
                pinDot:SetShown(pinned)
                SetExpanded(pinned)
            else
                if expanded and pinned then
                    pinned = false
                    db.pinned = false
                    pinDot:SetShown(false)
                end
                SetExpanded(not expanded)
            end
        end)
    main:SetPoint("TOP", col, "TOP", 0, 0)
    local function AnyOver()
        if Over(main) then return true end
        for _, c in ipairs(children) do if c:IsShown() and Over(c) then return true end end
        return false
    end

    pinDot = main:CreateTexture(nil, "OVERLAY")
    pinDot:SetSize(12, 12)
    pinDot:SetTexture("Interface\\COMMON\\Indicator-Green")
    pinDot:SetPoint("TOPRIGHT", 2, 2)
    pinDot:SetShown(pinned)

    local moving = false
    main:RegisterForDrag("LeftButton")
    main:SetScript("OnDragStart", function()
        if IsShiftKeyDown() then
            moving = true
            col:StartMoving()
        end
    end)
    main:SetScript("OnDragStop", function()
        if not moving then return end
        moving = false
        col:StopMovingOrSizing()
        local corner, x, y = NearestCorner()
        if not corner then return end
        pos = { x, y, corner }
        db.btnPos = pos
        PlaceCol()
    end)

    local function AddChild(icon, title, desc, action)
        local idx = #children + 1
        local b = MakeButton(col, icon, title, desc, function()
            action()
            if not pinned then SetExpanded(false) end
        end)
        b:Hide()
        children[idx] = b
        return b
    end

    AddChild("Interface\\Common\\UI-Searchbox-Icon", "Search",
        { "Click: find quests, vendors, trainers, flight masters, inns and places.", "Docked to the map, it stays open (the pane's X closes it)." }, function() ns.ToggleSearchCard() end)
    AddChild("Interface\\Icons\\INV_Misc_Note_01", "Trip",
        { "Click: show or hide the Trip window (your stops).", "Docked to the map, it stays open (the pane's X closes it)." }, function() if ns.ToggleTripWindow then ns.ToggleTripWindow() end end)
    -- (dock the Search and Trip windows beside the map; a green dot while docked)
    do
        local dot
        local b = AddChild("Interface\\Icons\\INV_Misc_Map_01", "Dock to Map", function()
            return { ns.db and ns.db.dockMap and "Click: put the Search and Trip windows back where they were."
                    or "Click: dock the Search and Trip windows beside the map, the full height of its window.",
                "Right-click: change the side (Auto, Left, Right).",
                "Docked: " .. (ns.db and ns.db.dockMap and "On" or "Off") .. ". Side: " .. ns.DockSideLabel() .. "." }
        end, function() end)
        dot = b:CreateTexture(nil, "OVERLAY", nil, 7)
        dot:SetSize(12, 12)
        dot:SetTexture("Interface\\COMMON\\Indicator-Green")
        dot:SetPoint("TOPRIGHT", 2, 2)
        dot:SetShown(ns.db and ns.db.dockMap and true or false)
        -- (the buttons stay open after this one, to try the sides)
        b:SetScript("OnClick", function(self, btn)
            if btn == "RightButton" then ns.NextDockSide() else ns.ToggleDock() end
            dot:SetShown(ns.db and ns.db.dockMap and true or false)
            if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
        end)
    end
    AddChild("Interface\\Icons\\Ability_Mount_Gryphon_01", "Travel Types",
        function()
            local on = {}
            for _, k in ipairs(ns.Travel.KINDS) do if ns.Travel.On(k.key) then on[#on + 1] = k.label end end
            return { "Click: pick what routes may use (flight paths, boats, zeppelins, the tram, teleports, the Hearthstone, lifts, swimming).",
                "On now: " .. (#on > 0 and table.concat(on, ", ") or "nothing (walking only)") .. "." }
        end, function() end)
    children[#children]:SetScript("OnClick", function(self) ns.ToggleTravelMenu(self) end)
    AddChild("Interface\\Buttons\\UI-StopButton", "Clear Route",
        { "Click: end the trip and remove the compass and the map pin." }, function() ns.ClearRoute() end)
    AddChild("Interface\\Icons\\INV_Gizmo_01", "Options",
        { "Click: open the OnMyWay GPS options window." }, function() if ns.ToggleOptions then ns.ToggleOptions() end end)

    col:SetScript("OnUpdate", function(_, e)
        if expanded and not pinned then
            if AnyOver() then
                idle = 0
            else
                idle = idle + e
                if idle > 4 then SetExpanded(false) end
            end
        end
    end)

    if pinned then SetExpanded(true) else Layout() end
end
