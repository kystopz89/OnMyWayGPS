local ADDON, ns = ...

-- Right-click a quest in the world map's quest list, or Alt-click one in the game's quest tracker
-- or another add-on's tracker, and a small NavKit menu appears: on the map just left of the quest
-- list (clear of the game's own quest menu, so both work), or by the cursor for a tracker: Route to this quest /
-- Add to trip. (Trackers keep right-click for their own menus; on the map,
-- Alt-click would open the quest's page.)
-- Trackers change between versions, so finding the quest is guarded and fails quietly.
local menu, menuQuest, shownAt

-- (batch K) Questie 12.21.0 lays its own secure button (Questie_QuestLogButton, parented to UIParent)
-- over the tracker line under the mouse, so the frame under the mouse is that button, not the line.
-- The line is the frame the button is anchored to: follow GetPoint(1) to it.
local function FramesUnderMouse()
    local list = (GetMouseFoci and GetMouseFoci()) or nil
    if list and #list > 0 then return list end
    local f = GetMouseFocus and GetMouseFocus()
    return f and { f } or {}
end

local function QuestFromFrame(focus)
    local f, depth, tracker = focus, 0, false
    local idCandidate
    while f and depth < 7 do
        local n = f.GetName and f:GetName()
        if n and n:find("^OpenMapNavKit") then return nil end
        if n and (n:find("Track") or n:find("Quest")) then tracker = true end
        if f.module or f.parentModule then tracker = true end
        if type(f.questID) == "number" and f.questID > 0 then return f.questID end
        for _, k in ipairs({ "questId", "QuestId", "QuestID" }) do
            if type(f[k]) == "number" and f[k] > 0 then return f[k] end
        end
        -- (tracker lines that hold the quest itself: { Id = ... })
        for _, k in ipairs({ "Quest", "quest" }) do
            local q = rawget(f, k)
            if type(q) == "table" then
                local id = q.Id or q.id or q.questID or q.ID
                if type(id) == "number" and id > 0 then return id end
            end
        end
        if not idCandidate and type(f.id) == "number" and f.id > 0 then idCandidate = f.id end
        f = f.GetParent and f:GetParent() or nil
        depth = depth + 1
    end
    if tracker and idCandidate and C_QuestLog and C_QuestLog.GetTitleForQuestID
        and C_QuestLog.GetTitleForQuestID(idCandidate) then
        return idCandidate
    end
end

local function FindQuestID()
    for _, focus in ipairs(FramesUnderMouse()) do
        local n = focus.GetName and focus:GetName()
        if n and n:find("^OpenMapNavKit") then return nil end
        -- (an overlay button: the line it covers is what it is anchored to)
        if n and n:find("Questie_QuestLogButton") and focus.GetPoint then
            local ok, _, rel = pcall(focus.GetPoint, focus, 1)
            if ok and rel and rel ~= UIParent then
                local id = QuestFromFrame(rel)
                if id then return id end
            end
        end
        local id = QuestFromFrame(focus)
        if id then return id end
    end
end

-- Quest tour: every quest in the log (objective area, or turn-in when done) as stops, in a good order.
local function LogQuests()
    local ids = {}
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetInfo then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID and info.questID > 0 then ids[#ids + 1] = info.questID end
        end
    elseif GetNumQuestLogEntries and GetQuestLogTitle then
        for i = 1, GetNumQuestLogEntries() do
            local _, _, _, isHeader, _, _, _, questID = GetQuestLogTitle(i)
            if not isHeader and questID and questID > 0 then ids[#ids + 1] = questID end
        end
    end
    return ids
end

function ns.TourQuests()
    if ns.GhostStop() then return end
    local ids, added, missing = LogQuests(), 0, 0
    if #ids == 0 then ns.Problem("Your quest log is empty.") return end
    for _, id in ipairs(ids) do
        local ok, t = pcall(ns.Dest.ForQuest, id)
        if ok and t then
            ns.AddStop(t, true)
            added = added + 1
        else
            missing = missing + 1
        end
    end
    if added > 0 then ns.OrderStops() end
    ns.Print(("Quest tour: %d quests added as stops in the best order%s. Press Go in the Trip window to start.")
        :format(added, missing > 0 and (" (" .. missing .. " with no known location)") or ""))
end

local function Build()
    menu = CreateFrame("Frame", "OpenMapNavKitQuestMenu", UIParent, "BackdropTemplate")
    menu:SetSize(176, 86)
    menu:SetFrameStrata("TOOLTIP")
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    -- (a slim title bar, like the Travel Types menu's)
    ns.TitleBar(menu, { h = 22 })
    menu.title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    menu.title:SetPoint("LEFT", menu.navBar, "LEFT", 8, 0)
    menu.title:SetWidth(152)
    menu.navTitle = menu.title
    menu.title:SetJustifyH("LEFT")
    menu.title:SetWordWrap(false)
    menu.title:SetText("OnMyWay GPS")

    local function Btn(i, text, fn)
        local b = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
        b:SetSize(152, 22)
        b:SetPoint("TOPLEFT", 12, -32 - (i - 1) * 24)
        b:SetText(text)
        b:SetScript("OnClick", function()
            local id = menuQuest
            menu:Hide()
            if not id then return end
            local t = ns.Dest.ForQuest(id)
            if not t then ns.Problem("No known location for that quest.") return end
            if ns.WalkGrid and ns.WalkGrid.Unreachable(t) then ns.Problem("No way to that quest's spot: it's walled in on every side.") return end
            fn(t)
        end)
        return b
    end
    Btn(1, "Route to This Quest", function(t) ns.RouteTo(t) end)
    Btn(2, "Add to Trip", function(t) ns.AddStopSmart(t) end)

    menu:SetScript("OnUpdate", function(self, e)
        if GetTime() - (shownAt or 0) > 10 then self:Hide() return end
        if GetTime() - (shownAt or 0) > 0.5 and not self:IsMouseOver() and IsMouseButtonDown and IsMouseButtonDown("LeftButton") then
            self:Hide()
        end
    end)
    menu:Hide()
    if ns.FitOnShow then pcall(ns.FitOnShow) end
    if ns.HookWindowAlpha then pcall(ns.HookWindowAlpha) end
end

local function Show(questID)
    if not menu then Build() end
    if menu:IsShown() and menuQuest == questID and GetTime() - (shownAt or 0) < 0.5 then return end
    menuQuest = questID
    shownAt = GetTime()
    menu.title:SetText(C_QuestLog.GetTitleForQuestID(questID) or "Quest")
    local x, y = GetCursorPosition()
    local s = UIParent:GetEffectiveScale()
    menu:ClearAllPoints()
    -- From the world map's quest list: on the map itself, just left of the list, at the cursor's
    -- height (over the list, or under the game's own quest menu, clicks went to the list instead).
    local list = QuestMapFrame and QuestMapFrame:IsVisible() and QuestMapFrame:IsMouseOver() and QuestMapFrame
    local left = list and list:GetLeft()
    if left then
        local ls = list:GetEffectiveScale() / s
        menu:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", left * ls - 8, y / s + 10)
    else
        -- (a quest tracker: by the cursor, to its left, away from the tracker's own menu)
        menu:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", x / s - 12, y / s + 10)
    end
    menu:Show()
end

function ns.InitQuestMenu()
    Build()
    local ok = pcall(function()
        local ev = CreateFrame("Frame")
        -- the quest is read when the button goes down too: a click in the map's quest list opens
        -- the quest's details, so by the time it comes up the line under the mouse is gone
        local downID, downAt
        ev:RegisterEvent("GLOBAL_MOUSE_DOWN")
        ev:RegisterEvent("GLOBAL_MOUSE_UP")
        ev:SetScript("OnEvent", function(_, event, button)
            -- on the world map (its quest list): right-click, as Alt-click there opens the quest's
            -- page. Elsewhere (quest trackers, whose right-click is their own menu): Alt-click.
            local onMap = WorldMapFrame and WorldMapFrame:IsVisible() and WorldMapFrame:IsMouseOver()
            if onMap then
                if button == "RightButton" and event == "GLOBAL_MOUSE_UP" then
                    local ok3, id = pcall(FindQuestID)
                    if ok3 and id then Show(id) end
                end
                return
            end
            if button ~= "LeftButton" or not IsAltKeyDown() then return end
            local ok2, id = pcall(FindQuestID)
            if not ok2 then id = nil end
            if event == "GLOBAL_MOUSE_DOWN" then
                downID, downAt = id, GetTime()
                return
            end
            if not id and downID and GetTime() - (downAt or 0) < 1 then id = downID end
            downID = nil
            if id then Show(id) end
        end)
    end)
    -- (the map's own quest list, also when the events above are missing)
    if type(QuestMapLogTitleButton_OnClick) == "function" then
        hooksecurefunc("QuestMapLogTitleButton_OnClick", function(self, button)
            if button == "RightButton" and self and self.questID then Show(self.questID) end
        end)
    end
end
