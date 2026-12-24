local ADDON, ns = ...

-- Search card floating over the top-left of the map. Search quests, vendors,
-- trainers, flight masters, inns, banks, auctions, other services and places.
local ROWS, ROW_H = 11, 21
local CARD_W, LIST_H, DEST_H = 360, 346, 264
local PILL_H, PILL_STEP, PILL_GAP = 20, 21, 4
local card, edit, filterBtn, listView, destView, rows, status
local destTitle, destInfo, routeBtn, showBtn, addRouteBtn
local saveBtn, placesBtn, renameBtn, removeBtn, markBtn, shapeBtn, colorBtn   -- (My Places: Add Place; Rename and Remove on a saved place's page)
local inPlaces = false          -- the My Places area is open (its list is mode "places")
local results, current, note = {}, nil, nil
local filters, filterPanel = {}, nil
local inLog = {}
local mode = "groups"            -- groups (the browse menu) | sub (a group's kinds) | search | group (one browsed list)
local parent                     -- the group whose kinds list was opened (Back returns to it)
local shown                      -- the group whose kinds or places are listed
local groupLabel, measuring, browseToken = nil, nil, 0
local offset = 0
local over = 0                   -- (how far the list, or the menu, can scroll)
local MakeRow, Widths
local backBtn, sortBtn
local menu = {}                  -- the browse menu's buttons
local scrollBar, scrollUp, scrollDown

local function FmtDist(d)
    return d and ns.FmtDist(d) or ""
end

local function EntryDistance(e)
    if e._d ~= nil and GetTime() - (e._dt or 0) < 10 then return e._d or nil end
    local ok, t = pcall(ns.Dest.ForEntry, e)
    local d = ok and t and ns.Dest.DistanceFromPlayer(t) or nil
    e._d = d or false
    e._dt = GetTime()
    return d
end

local function RefreshLog()
    inLog = {}
    if C_QuestLog and C_QuestLog.GetNumQuestLogEntries then
        for i = 1, C_QuestLog.GetNumQuestLogEntries() do
            local info = C_QuestLog.GetInfo(i)
            if info and not info.isHeader and info.questID then inLog[info.questID] = true end
        end
    end
end

-- results order: nearest first unless "By Name" is picked
local function ByName() return ns.db and ns.db.searchNear == false end

-- A pill button: a slightly rounded strip with a label and, on the right, a count.
local function MakePill(on, w)
    local b = CreateFrame("Button", nil, on)
    b:SetSize(w, PILL_H)
    b.edge = ns.RoundShape(b, -7, 0, 0, 0)
    b.fill = ns.RoundShape(b, -6, 1, 0, 0)
    b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
    local hl = b:GetHighlightTexture()
    if hl then
        hl:ClearAllPoints()
        hl:SetPoint("TOPLEFT", 2, -2)
        hl:SetPoint("BOTTOMRIGHT", -2, 2)
        hl:SetVertexColor(1, 1, 1, 0.12)
    end
    b.count = b:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    b.count:SetPoint("RIGHT", -7, 0)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("LEFT", 8, 0)
    b.text:SetPoint("RIGHT", b.count, "LEFT", -3, 0)
    b.text:SetJustifyH("LEFT")
    b.text:SetWordWrap(false)
    return b
end
-- (the game's own look: under the Blizzard theme, and docked to the map unless that follows the theme)
local function Game(f) return ns.DockedFrame(f) or ns.WindowStyle() == "game" end
-- (a switch in that look is a check box, a menu entry a plain gold line with the game's highlight)
local function GamePill(b, on)
    ns.PaintShape(b.edge, 0, 0, 0, 0)
    ns.PaintShape(b.fill, 1, 1, 1, on == nil and 0.06 or 0)
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    if on ~= nil and not b.box then
        b.box = b:CreateTexture(nil, "ARTWORK")
        b.box:SetTexture("Interface\\Buttons\\UI-CheckButton-Up")
        b.box:SetSize(22, 22)
        b.box:SetPoint("LEFT", 0, 0)
        b.tick = b:CreateTexture(nil, "OVERLAY")
        b.tick:SetTexture("Interface\\Buttons\\UI-CheckButton-Check")
        b.tick:SetAllPoints(b.box)
    end
    if b.box then b.box:SetShown(on ~= nil); b.tick:SetShown(on == true) end
    if on == nil then b.text:SetTextColor(1, 0.82, 0)
    elseif on then b.text:SetTextColor(1, 1, 1)
    else b.text:SetTextColor(0.6, 0.6, 0.6) end
    b.text:SetPoint("LEFT", on == nil and 8 or 24, 0)
    b.navGame = true
end
-- on = nil: a menu button (accent text); true or false: a switch (filled with the accent when on)
local function PaintPill(b, on)
    if Game(b) then return GamePill(b, on) end
    if b.navGame then     -- (back from the game's look)
        b.navGame = nil
        if b.box then b.box:Hide(); b.tick:Hide() end
        b.text:SetPoint("LEFT", 8, 0)
        b:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
        local hl = b:GetHighlightTexture()
        if hl then hl:SetVertexColor(1, 1, 1, 0.12) end
    end
    local r, g, bl = ns.AccentFor(b)
    if on then
        ns.PaintShape(b.fill, r * 0.3, g * 0.3, bl * 0.3, 0.95)
        ns.PaintShape(b.edge, r, g, bl, 0.9)
        b.text:SetTextColor(1, 1, 1)
    else
        ns.PaintShape(b.fill, 0.1, 0.1, 0.13, 0.85)
        ns.PaintShape(b.edge, 0.4, 0.4, 0.45, 0.65)
        if on == nil then b.text:SetTextColor(r, g, bl) else b.text:SetTextColor(0.55, 0.55, 0.58) end
    end
end

-- A kind that needs Questie while it isn't there: grayed out, and its tooltip says what to do.
local function Lock(b, key)
    b.locked = key and ns.Data.QUESTIE[key] and ns.Data.NeedsQuestie() and true or nil
    if b.locked then
        b.text:SetTextColor(0.45, 0.45, 0.45)
        if b.tick then b.tick:Hide() end
    end
    if b.navLock then return end
    b.navLock = true
    b:HookScript("OnEnter", function(self)
        local _, tip = ns.Data.NeedsQuestie()
        if not (self.locked and tip) then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Needs Questie")
        GameTooltip:AddLine(tip, 1, 1, 1, true)
        GameTooltip:Show()
    end)
    b:HookScript("OnLeave", function(self) if GameTooltip:IsOwned(self) then GameTooltip:Hide() end end)
end

-- The window's own controls (Filters, My Places, Add Place): an accent outline on a dark fill with
-- the label centered in white, a little taller than the pills, so they don't read as selections.
local actions = {}
local function MakeAction(on, w, label)
    local b = MakePill(on, w)
    b:SetHeight(24)
    b.navFixed = true
    b.count:Hide()
    b.text:ClearAllPoints()
    b.text:SetPoint("LEFT", 6, 0)
    b.text:SetPoint("RIGHT", -6, 0)
    b.text:SetJustifyH("CENTER")
    b.text:SetFontObject("GameFontHighlight")
    b.SetText = function(self, t) self.text:SetText(t) end
    b:SetText(label)
    actions[#actions + 1] = b
    return b
end
local function PaintActions()
    for _, b in ipairs(actions) do
        local r, g, bl = ns.AccentFor(b)
        local docked = Game(b)
        if docked or b.navRed then ns.RedArt(b, docked) end
        ns.PaintShape(b.fill, r * 0.2, g * 0.2, bl * 0.2, docked and 0 or 0.95)
        ns.PaintShape(b.edge, r, g, bl, docked and 0 or 1)
        if docked then b.text:SetTextColor(r, g, bl) else b.text:SetTextColor(1, 1, 1) end
    end
end

-- The browse menu (and a group's kinds): pills in two columns, read down the left one and then the
-- right one; an "All ..." button goes across the top.
local OpenGroup
local function DrawMenu(list)
    local first = (list[1] and list[1].group.key == "all") and 1 or 0
    local half = math.max(1, math.ceil((#list - first) / 2))
    -- (a docked card dragged short scrolls the menu: ROWS lines of the list are as tall as ROWS pills)
    local lines = #list > 0 and half + first or 0
    local more = math.max(0, lines - ROWS)
    local skip = math.max(0, math.min(offset, more))
    local full = CARD_W - 24 - (more > 0 and 18 or 0)
    local colW = (full - PILL_GAP) / 2
    for i = 1, math.max(#menu, #list) do
        local e, b = list[i], menu[i]
        if e then
            if not b then
                b = MakePill(listView, colW)
                b:SetScript("OnClick", function(self) if self.entry and not self.locked then OpenGroup(self.entry.group) end end)
                menu[i] = b
            end
            b.entry = e
            b:ClearAllPoints()
            local line
            if i <= first then
                line = 0
                b:SetWidth(full)
                b:SetPoint("TOPLEFT", 12, skip * PILL_STEP)
            else
                local k = i - first - 1
                line = k % half + first
                b:SetWidth(colW)
                b:SetPoint("TOPLEFT", 12 + math.floor(k / half) * (colW + PILL_GAP), -(line - skip) * PILL_STEP)
            end
            b.text:SetText(e.group.short or e.name)
            b.count:SetText(e.count and tostring(e.count) or "")
            PaintPill(b)
            Lock(b, mode == "groups" and e.group.key or nil)
            if b.locked then b.count:SetText("") end
            b:SetShown(line >= skip and line < skip + ROWS)
        elseif b then
            b.entry = nil
            b:Hide()
        end
    end
    return more
end

-- The top row of buttons: Filters, Back and the order button; in My Places, Add Place takes
-- the Filters button's place.
local function Layout()
    local on = listView and listView:IsShown()
    local pl = mode == "places"
    local start = on and mode == "groups"
    filterBtn:SetShown(on and not pl)
    saveBtn:SetShown(on and pl)
    placesBtn:SetShown(start)      -- (beside Filters on the start page)
    -- (on the start page Filters and My Places are centered over the two columns)
    filterBtn:ClearAllPoints()
    if start then
        filterBtn:SetWidth(120)
        filterBtn:SetPoint("TOPLEFT", card, "TOPLEFT", (CARD_W - 228) / 2, -62)
    else
        filterBtn:SetWidth(104)
        filterBtn:SetPoint("TOPLEFT", card, "TOPLEFT", 16, -62)
    end
    PaintActions()
    backBtn:ClearAllPoints()
    backBtn:SetPoint("LEFT", pl and saveBtn or filterBtn, "RIGHT", 4, 0)
end

local function Redraw()
    Layout()
    local isMenu = mode == "groups" or mode == "sub"
    over = DrawMenu(isMenu and results or {})
    if not isMenu then over = math.max(0, #results - ROWS) end
    offset = math.max(0, math.min(offset, over))
    local width = CARD_W - (over > 0 and 46 or 28)
    if isMenu then offset = math.max(0, math.min(offset, over)) end
    for i = 1, math.max(ROWS, #rows) do
        local e, row = (not isMenu and i <= ROWS) and results[i + offset] or nil, rows[i] or MakeRow(i)
        if e then
            row.entry = e
            row:SetWidth(width)
            row.tag:SetWidth(width - 194)
            row.name:SetText(e.name)
            local tag = e.tag or ""
            row.dist:SetText(FmtDist(EntryDistance(e)))
            if e.kind == "quest" and inLog[e.id] then
                row.name:SetTextColor(1, 0.82, 0)
                tag = "Quest (in log)"
            else
                row.name:SetTextColor(0.92, 0.92, 0.92)
            end
            if e.kind == "myplace" and e.marker then row.name:SetTextColor(0.2, 0.85, 0.8) end   -- (shows on the maps)
            if e.kind == "npc" and e.sub ~= "" then tag = e.sub .. " - " .. tag end
            -- where it is (city or zone) first: the row is short, the full line is in the tooltip
            if e.place and e.place ~= "" then tag = e.place .. ": " .. tag end
            if mode == "places" then tag = e.place or "" end     -- (all of them are places: just where)
            row.tag:SetText(tag)
            row:Show()
        else
            row.entry = nil
            row:Hide()
        end
    end
    scrollBar:Set(offset, over)
    scrollDown:ClearAllPoints()
    scrollDown:SetPoint("TOPRIGHT", -12, -(ROWS * ROW_H - 15))
    scrollUp:SetShown(over > 0)
    scrollDown:SetShown(over > 0)
    scrollUp:SetEnabled(offset > 0)
    scrollDown:SetEnabled(offset < over)
    local n = #results
    backBtn:SetShown(mode ~= "groups" and listView:IsShown())
    sortBtn:SetShown(not isMenu and listView:IsShown())
    if measuring then
        status:SetText(measuring)
    elseif mode == "groups" then
        status:SetText(note or "Pick a kind of place, or type to search.")
    elseif mode == "sub" then
        status:SetText((groupLabel or "") .. ": pick a kind.")
    elseif mode == "group" then
        status:SetText(((groupLabel or "") .. ": ") .. (n == 0 and "none found."
            or ("%s (%d)."):format(ByName() and "by name" or "nearest first", n)))
    elseif mode == "places" then
        if n == 0 then
            status:SetText(strtrim(edit:GetText()) ~= "" and "No saved place matches."
                or "No saved places yet. Stand where you want one and save it.")
        else
            status:SetText(("%d saved %s, %s."):format(n, n == 1 and "place" or "places",
                ByName() and "by name" or "nearest first"))
        end
    elseif not ns.SearchKinds() then
        status:SetText("Nothing selected. Open Filters and pick what to search.")
    elseif n == 0 then
        status:SetText(ns.Data.NeedsQuestie() and "Nothing found. " .. ns.Data.NeedsQuestie() or note or "Nothing found.")
    elseif n > ROWS then
        status:SetText(("%d results. Scroll for more, or keep typing."):format(n))
    else
        status:SetText(n .. (n == 1 and " result" or " results"))
    end
end

local function GroupList(groups)
    local list = {}
    for _, g in ipairs(groups or ns.Data.GROUPS) do
        local ents = ns.Data.GroupEntries(g, inLog)
        -- (a kind that neither the flags nor NavKit's own lists tell apart: no menu entry)
        if not (g.bits and g.mask == 0 and not g.kinds) then
            list[#list + 1] = { kind = "group", name = g.label, group = g, count = ents and #ents or nil }
        end
    end
    -- (alphabetical, "All ..." first)
    table.sort(list, function(a, b)
        local aa, ba = a.group.key == "all", b.group.key == "all"
        if aa ~= ba then return aa end
        return (a.group.short or a.name) < (b.group.short or b.name)
    end)
    return list
end

-- The saved places that fit what's typed, nearest first (or by name).
local function PlacesList()
    local tokens = {}
    for w in strlower(strtrim(edit:GetText())):gmatch("%S+") do tokens[#tokens + 1] = w end
    local out = {}
    for _, e in ipairs(ns.Entrances and ns.Entrances.Places() or {}) do
        local ok = true
        for _, t in ipairs(tokens) do
            if not strfind(e.text, t, 1, true) then ok = false break end
        end
        if ok then
            EntryDistance(e)
            out[#out + 1] = e
        end
    end
    local byName = ByName()
    table.sort(out, function(a, b)
        if not byName then
            local da, db = a._d or nil, b._d or nil
            if da and db and da ~= db then return da < db end
            if (da ~= nil) ~= (db ~= nil) then return da ~= nil end
        end
        return a.lname < b.lname
    end)
    return out
end

local function ApplyFilter()
    offset = 0
    browseToken = browseToken + 1
    measuring = nil
    if inPlaces then
        mode, groupLabel = "places", "My Places"
        results = PlacesList()
        Redraw()
        return
    end
    if strtrim(edit:GetText()) == "" then
        mode, groupLabel, parent = "groups", nil, nil
        results = GroupList()
    else
        mode = "search"
        results = ns.Data.Search(edit:GetText(), filters, 300)
        if ns.db and ns.db.searchNear ~= false and #results > 1 then
            -- nearest first: measure in small steps (typing stays smooth), then sort; places with
            -- no distance (another continent) keep their order after the measured ones
            local token, list, pos = browseToken, results, 1
            for i, e in ipairs(list) do e._order = i end
            local function step()
                if token ~= browseToken then return end
                local last = math.min(pos + 39, #list)
                for i = pos, last do EntryDistance(list[i]) end
                pos = last + 1
                if pos <= #list then
                    measuring = ("Measuring distances... %d%%"):format(math.floor(pos / #list * 100))
                    C_Timer.After(0, step)
                else
                    measuring = nil
                    table.sort(list, function(a, b)
                        local da, db = a._d or nil, b._d or nil
                        if da and db then return da < db end
                        if da or db then return da ~= nil end
                        return a._order < b._order
                    end)
                end
                Redraw()
            end
            step()
            return
        end
    end
    Redraw()
end

local function SortGroup(list)
    local byName = ByName()
    table.sort(list, function(a, b)
        if byName and a.lname ~= b.lname then return a.lname < b.lname end
        return (a._d or 0) < (b._d or 0)
    end)
end

-- One browse group: measure each place's distance in small steps, then list the nearest first
-- (or by name).
OpenGroup = function(g)
    inPlaces = g.key == "myplaces"
    if inPlaces then
        parent = nil
        edit:SetText("")
        ApplyFilter()
        return
    end
    local ents = ns.Data.GroupEntries(g, inLog)
    if not ents then
        note = "Loading data..."
        Redraw()
        return
    end
    browseToken = browseToken + 1
    local token = browseToken
    shown = g
    if g.sub then
        mode, groupLabel, parent, measuring = "sub", g.label, g, nil
        offset = 0
        results = GroupList(g.sub)
        Redraw()
        return
    end
    if mode == "groups" then parent = nil end
    mode, groupLabel = "group", g.label
    offset = 0
    results = {}
    local pos, list = 1, {}
    local function step()
        if token ~= browseToken then return end
        local last = math.min(pos + 59, #ents)
        for i = pos, last do
            local d = EntryDistance(ents[i])
            if d then list[#list + 1] = ents[i] end
        end
        pos = last + 1
        if pos <= #ents then
            measuring = ("Measuring distances... %d%%"):format(math.floor(pos / #ents * 100))
            Redraw()
            C_Timer.After(0, step)
        else
            measuring = nil
            -- (the nearest 200, then in the order picked)
            table.sort(list, function(a, b) return a._d < b._d end)
            for i = #list, 201, -1 do list[i] = nil end
            if ByName() then SortGroup(list) end
            results = list
            Redraw()
        end
    end
    -- entries seen before keep their distance for a few seconds only (you move)
    for _, e in ipairs(ents) do e._d = nil end
    step()
end

-- (the Filters / Back / Nearest row belongs to the list; the detail view has its own title there)
local function ListButtons(on)
    sortBtn:SetShown(on and (mode == "search" or mode == "group" or mode == "places"))
    backBtn:SetShown(on and mode ~= "groups")
    Layout()
end

local function ShowList()
    destView:Hide()
    listView:Show()
    ListButtons(true)
    card.navNatural, card.navMin = LIST_H, 200
    card:SetHeight(LIST_H)
    if card.navDocked then ns.PlaceDocked() end
end

-- back to the main search page (the browse menu), the search box cleared
local function Home()
    -- (opened without the world map: the Trip window comes up on its own too)
    if ns.IsAlone(card) and not WorldMapFrame:IsShown() and ns.ShowTripAlone then ns.ShowTripAlone() end
    inPlaces = false
    edit:SetText("")
    edit:ClearFocus()
    ShowList()
    ApplyFilter()
end

local function ShowDestination(entry)
    local target = ns.Dest.ForEntry(entry)
    current = target
    local lines = {}
    if entry.kind == "quest" then
        local info = ns.Data.QuestInfo(entry.id)
        if info and info.level then lines[#lines + 1] = "Quest, level " .. info.level end
    elseif entry.kind == "npc" then
        lines[#lines + 1] = (entry.sub ~= "" and (entry.sub .. " - ") or "") .. entry.tag
    else
        lines[#lines + 1] = entry.tag
    end
    if target then
        if entry.kind ~= "zone" then
            lines[#lines + 1] = ns.MapName(target.mapID)
            lines[#lines + 1] = ns.Coords(target.x, target.y)
        end
        if entry.kind == "myplace" and entry.levelName then lines[#lines + 1] = "Level: " .. entry.levelName end
        local d = ns.Dest.DistanceFromPlayer(target)
        if d then
            lines[#lines + 1] = ("About %s away, roughly %d min on foot in a straight line."):format(
                ns.FmtDist(d), math.max(1, math.floor(d / 7 / 60 + 0.5)))
        end
        lines[#lines + 1] = "|cff999999Location: " .. tostring(target.source) .. "|r"
    else
        lines[#lines + 1] = "No known location for this one."
    end
    -- (Collision Routes on: a spot nobody can get to has no route)
    local walled = target and ns.WalkGrid and ns.WalkGrid.Unreachable(target)
    if walled then lines[#lines + 1] = "|cffff6060No way there: it's walled in on every side.|r" end
    if entry.kind == "myplace" and entry.saved then
        lines[#lines + 1] = "|cff999999Saved " .. date("%d %b %Y", entry.saved) .. "|r"
    end
    destTitle:SetText(entry.name)
    destInfo:SetText(table.concat(lines, "\n"))
    if filterPanel then filterPanel:Hide() end
    routeBtn:SetEnabled(target ~= nil and not walled)
    addRouteBtn:Hide()
    showBtn:SetEnabled(target ~= nil)
    listView:Hide()
    ListButtons(false)
    local mine = entry.kind == "myplace"
    renameBtn.entry = mine and entry or nil
    removeBtn.Disarm()
    renameBtn:SetShown(mine)
    removeBtn:SetShown(mine)
    markBtn:SetShown(mine)
    shapeBtn:SetShown(mine)
    colorBtn:SetShown(mine)
    if mine then markBtn.Paint(entry); shapeBtn.Paint(entry); colorBtn.Paint(entry) end
    destView:Show()
    card.navNatural = DEST_H + (mine and 100 or 0)
    card.navMin = card.navNatural
    card:SetHeight(card.navNatural)
    if card.navDocked then ns.PlaceDocked() end
end

-- How many kinds are picked and can be (without Questie, quests can't); nil when none is.
function ns.SearchKinds()
    local n, all, off = 0, 0, ns.Data.NeedsQuestie()
    for _, c in ipairs(ns.Data.CATS) do
        if not (off and ns.Data.QUESTIE[c.key]) then
            all = all + 1
            if filters[c.key] then n = n + 1 end
        end
    end
    return n > 0 and n or nil, all
end

local function UpdateFilterLabel()
    local n, all = ns.SearchKinds()
    filterBtn:SetText(("Filters (%d/%d)"):format(n or 0, all))
end

local function BuildFilterPanel()
    filterPanel = CreateFrame("Frame", nil, card, "BackdropTemplate")
    local width, half = CARD_W - 24, math.ceil(#ns.Data.CATS / 2)
    filterPanel:SetSize(width, 8 + half * PILL_STEP + 6 + 22 + 8)
    filterPanel:SetPoint("TOPLEFT", card, "TOPLEFT", 12, -90)
    filterPanel:SetFrameLevel(card:GetFrameLevel() + 10)
    filterPanel:SetBackdrop({
        bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    filterPanel:SetBackdropColor(0, 0, 0, 0.95)
    filterPanel:EnableMouse(true)
    filterPanel:Hide()

    -- one switch pill per kind, alphabetical: down the left column, then down the right
    local pills = {}
    local function Paint()
        for key, b in pairs(pills) do
            PaintPill(b, filters[key] and true or false)
            Lock(b, key)
        end
    end
    filterPanel.Repaint = Paint
    local function Sync()
        Paint()
        UpdateFilterLabel()
        ApplyFilter()
    end
    local colW = (width - 16 - PILL_GAP) / 2
    for i, c in ipairs(ns.Data.CATS) do
        local b = MakePill(filterPanel, colW)
        b:SetPoint("TOPLEFT", 8 + math.floor((i - 1) / half) * (colW + PILL_GAP), -8 - ((i - 1) % half) * PILL_STEP)
        b.text:SetText(c.label)
        b:SetScript("OnClick", function(self)
            if self.locked then return end
            filters[c.key] = (not filters[c.key]) or nil
            Sync()
        end)
        pills[c.key] = b
    end
    local done
    local function Btn(text, x, fn)
        local b = CreateFrame("Button", nil, filterPanel, "UIPanelButtonTemplate")
        b:SetSize(60, 22)
        b:SetPoint("BOTTOMLEFT", x, 8)
        b:SetText(text)
        b:SetScript("OnClick", fn)
        ns.StyleButton(b)
        return b
    end
    Btn("All", 10, function()
        for _, c in ipairs(ns.Data.CATS) do filters[c.key] = true end
        Sync()
    end)
    Btn("None", 74, function()
        for _, c in ipairs(ns.Data.CATS) do filters[c.key] = nil end
        Sync()
    end)
    done = Btn("Done", width - 68, function() filterPanel:Hide() end)
    -- (a docked card dragged wider: the same pills and buttons, spread over the new width)
    filterPanel.Refit = function(wide)
        filterPanel:SetWidth(wide)
        local col = (wide - 16 - PILL_GAP) / 2
        for i, c in ipairs(ns.Data.CATS) do
            local b = pills[c.key]
            b:SetWidth(col)
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 8 + math.floor((i - 1) / half) * (col + PILL_GAP), -8 - ((i - 1) % half) * PILL_STEP)
        end
        done:ClearAllPoints()
        done:SetPoint("BOTTOMLEFT", wide - 68, 8)
    end
    filterPanel.Sync = Sync
end

local function Build()
    local anchor = WorldMapFrame.ScrollContainer or WorldMapFrame
    card = CreateFrame("Frame", "OpenMapNavKitCard", WorldMapFrame, "BackdropTemplate")
    -- (opened on its own and then closed: back onto the map, so it doesn't pop up on the screen later)
    card:HookScript("OnHide", function()
        if ns.IsAlone(card) and ns.BackOnMap then
            C_Timer.After(0, function() if not card:IsShown() and ns.IsAlone(card) then ns.BackOnMap(card) end end)
        end
    end)
    card:SetSize(CARD_W, LIST_H)
    card.navNatural = LIST_H
    card:SetPoint("TOPLEFT", anchor, "TOPLEFT", 56, -12)
    card:SetFrameStrata("DIALOG")
    card:SetToplevel(true)
    card:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    -- separate saved spots: on the map ("searchCard") and on the screen without the map ("searchScreen")
    ns.MakeMovable(card, function() return ns.IsAlone(card) and "searchScreen" or "searchCard" end)
    card.navPlace = function(alone)
        local sv = ns.db and ns.db[alone and "searchScreen" or "searchCard"]
        if sv and sv.pos then
            card:ClearAllPoints()
            card:SetPoint(sv.pos[1], UIParent, sv.pos[2], sv.pos[3], sv.pos[4])
        end
    end
    card:Hide()

    -- (a slim title bar like the Trip window's: "Search" on the left, the close button on the right)
    ns.TitleBar(card, { h = 24 })
    local ttl = card:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    ttl:SetPoint("LEFT", card.navBar, "LEFT", 10, 0)
    ttl:SetJustifyH("LEFT")
    ttl:SetText("Search")
    card.navTitle = ttl
    local close = CreateFrame("Button", nil, card, "UIPanelCloseButton")
    close.navKind = "close"
    close:SetSize(18, 18)
    close:SetPoint("RIGHT", card.navBar, "RIGHT", -4, 0)
    if ns.StyleIcon then ns.StyleIcon(close) end
    close:SetScript("OnClick", function()
        card:Hide()
    end)
    card.navHome = function()
        local sv = ns.db and ns.db.searchCard
        card:ClearAllPoints()
        if sv and sv.pos then card:SetPoint(sv.pos[1], UIParent, sv.pos[2], sv.pos[3], sv.pos[4])
        else card:SetPoint("TOPLEFT", anchor, "TOPLEFT", 56, -12) end
    end
    card.navDockPaint = function()
        local docked = card.navDocked
        ttl:ClearAllPoints()
        if docked then ttl:SetPoint("CENTER", card.navBar, "CENTER") else ttl:SetPoint("LEFT", card.navBar, "LEFT", 10, 0) end
        close:SetShown(not docked)     -- (docked, the pane's title bar has the one X)
        if not card.navInset then
            local inset = CreateFrame("Frame", nil, card, "BackdropTemplate")
            inset:SetPoint("TOPLEFT", 8, -88)
            inset:SetPoint("BOTTOMRIGHT", -8, 8)
            inset:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
                tile = true, tileSize = 16, edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
            inset:SetBackdropColor(0, 0, 0, 0.55)
            inset:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
            card.navInset = inset
        end
        card.navInset:SetShown(Game(card))
        -- (the hint line stays clear of that panel's bottom edge)
        if status then status:SetPoint("BOTTOMLEFT", 18, Game(card) and 16 or 9) end
        card.navInset:SetFrameLevel(card:GetFrameLevel() + 1)
        if listView then listView:SetFrameLevel(card:GetFrameLevel() + 2) end
        if destView then destView:SetFrameLevel(card:GetFrameLevel() + 2) end
        Redraw()
        PaintActions()
        if filterPanel then
            filterPanel:SetFrameLevel(card:GetFrameLevel() + 10)
            if filterPanel.Repaint then filterPanel.Repaint() end
        end
    end

    edit = CreateFrame("EditBox", nil, card, "InputBoxTemplate")
    edit:SetSize(CARD_W - 58, 22)
    edit:SetPoint("TOPLEFT", 22, -34)
    edit:SetAutoFocus(false)
    edit:SetScript("OnTextChanged", function()
        if not listView:IsShown() then ShowList() end
        ApplyFilter()
    end)
    edit:SetScript("OnEnterPressed", function()
        local e = results[1]
        if e and e.kind ~= "group" then ShowDestination(e) end
    end)
    edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    -- (while you're typing, keys go to the box and not to the game's Key Bindings: the search key
    -- closes the window from here. A frame later, so the same press can't reach anything else.)
    edit:SetScript("OnKeyDown", function(self, key)
        if self:HasFocus() and ns.IsSearchKey(key) then C_Timer.After(0, function() if card.navDocked then self:ClearFocus() else card:Hide() end end) end
    end)
    -- a clear X inside the box: empties it and goes back to the start
    local clr = CreateFrame("Button", nil, edit)
    edit:SetTextInsets(0, 18, 0, 0)
    clr:SetSize(14, 14)
    clr:SetPoint("RIGHT", -4, 0)
    clr:SetNormalTexture("Interface\\FriendsFrame\\ClearBroadcastIcon")
    clr:SetHighlightTexture("Interface\\FriendsFrame\\ClearBroadcastIcon", "ADD")
    clr:SetScript("OnClick", function()
        edit:SetText("")
        edit:ClearFocus()
        ShowList()
        -- (in My Places this only empties the box and lists them all again)
        ApplyFilter()
    end)
    clr:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Clear")
        GameTooltip:AddLine("Click: empty the search and go back to the start.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    clr:SetScript("OnLeave", function() GameTooltip:Hide() end)
    clr:Hide()
    edit:HookScript("OnTextChanged", function(self) clr:SetShown((self:GetText() or "") ~= "") end)

    filterBtn = MakeAction(card, 104, "Filters")
    filterBtn:SetPoint("TOPLEFT", 16, -62)
    local saved = ns.db and ns.db.filters
    if saved then
        for k, v in pairs(saved) do filters[k] = v end
        -- (Other people is new: on for filters saved before it)
        if ns.db and not ns.db.filtersPeople then filters.people = true end
        -- (Stable Masters used to be part of Other Services: it starts as that was set)
        if ns.db and not ns.db.filtersStable then filters.stable = filters.service end
        -- (Dungeons and Raids is new in batch 57: on for filters saved before it)
        if ns.db and not ns.db.filtersDungeon then filters.dungeon = true end
        -- (My Places is new in batch 58: saved places used to be under Places)
        if ns.db and not ns.db.filtersMyPlaces then filters.myplace = true end
    else
        for _, c in ipairs(ns.Data.CATS) do filters[c.key] = true end
    end
    if ns.db then ns.db.filters = filters; ns.db.filtersPeople = true; ns.db.filtersStable = true; ns.db.filtersDungeon = true; ns.db.filtersMyPlaces = true end
    UpdateFilterLabel()
    filterBtn:SetScript("OnClick", function()
        filterPanel:SetShown(not filterPanel:IsShown())
        if filterPanel:IsShown() then filterPanel.Sync() end
    end)
    filterBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("What to Search")
        GameTooltip:AddLine("Click: pick the kinds of things to include in results.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    filterBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- My Places: the saved places, beside Filters on the start page
    placesBtn = MakeAction(card, 100, "My Places")
    placesBtn:SetPoint("LEFT", filterBtn, "RIGHT", 8, 0)
    placesBtn:SetScript("OnClick", function()
        edit:ClearFocus()
        OpenGroup({ key = "myplaces", label = "My Places" })
    end)
    placesBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("My Places")
        GameTooltip:AddLine("Click: your saved places. Search, add where you stand, rename and remove them there.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    placesBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- My Places: save the spot you're standing on (it asks for a name, at the cursor)
    saveBtn = MakeAction(card, 110, "Add Place")
    saveBtn:SetPoint("TOPLEFT", 16, -62)
    saveBtn:SetScript("OnClick", function()
        local zone = (GetMinimapZoneText and GetMinimapZoneText()) or (GetZoneText and GetZoneText()) or ""
        ns.AskName("Name This Place", zone, function(name)
            -- (with several levels here a list of them opens next: click the one)
            ns.Entrances.AddHere(name, function(how, label)
                if not how then ns.Problem(label) return end
                ns.Print(("%s \"%s\" here%s."):format(how == "moved" and "Moved" or "Saved", name,
                    label and (", " .. label) or ""))
                ApplyFilter()
            end)
            return true
        end)
    end)
    saveBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Add Place")
        GameTooltip:AddLine("Click: name the spot you're standing on and keep it. It shows up in Search and here.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    saveBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    saveBtn:Hide()

    backBtn = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
    backBtn:SetSize(80, 22)
    backBtn:SetPoint("LEFT", filterBtn, "RIGHT", 4, 0)
    backBtn:SetText("< Back")
    backBtn:SetScript("OnClick", function()
        -- (from one kind's list back to the list of kinds, from there back to the start)
        if mode == "group" and parent then
            edit:ClearFocus()
            OpenGroup(parent)
            return
        end
        inPlaces = false
        edit:SetText("")
        edit:ClearFocus()
        ShowList()
        ApplyFilter()
    end)
    backBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Back")
        GameTooltip:AddLine("Click: back to the list before this one.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    backBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    backBtn:Hide()

    -- results order: nearest first (default) or by name; shown once there are results
    sortBtn = CreateFrame("Button", nil, card, "UIPanelButtonTemplate")
    sortBtn:SetSize(84, 22)
    sortBtn:SetPoint("LEFT", backBtn, "RIGHT", 4, 0)
    local function SortLabel() sortBtn:SetText(ByName() and "By Name" or "Nearest") end
    SortLabel()
    sortBtn:SetScript("OnClick", function()
        if ns.db then ns.db.searchNear = (ns.db.searchNear == false) end
        SortLabel()
        if mode == "search" or mode == "places" then
            ApplyFilter()
        elseif mode == "group" and not measuring then
            offset = 0
            SortGroup(results)
            Redraw()
        end
    end)
    sortBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Order of Results")
        GameTooltip:AddLine("Click: switch between the two orders.", 1, 1, 1, true)
        GameTooltip:AddLine("Nearest: closest first (places on another continent come last).", 0.8, 0.8, 0.8, true)
        GameTooltip:AddLine("By Name: alphabetical in a kind's list; best name match first in search results.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    sortBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    sortBtn:Hide()

    listView = CreateFrame("Frame", nil, card)
    listView:SetPoint("TOPLEFT", 0, -90)
    listView:SetPoint("BOTTOMRIGHT")
    listView:EnableMouseWheel(true)
    listView:SetScript("OnMouseWheel", function(_, delta)
        offset = math.max(0, math.min(over, offset - delta * 3))
        Redraw()
    end)
    rows = {}
    MakeRow = function(i)
        local row = CreateFrame("Button", nil, listView)
        row:SetSize(CARD_W - 28, ROW_H)
        row:SetPoint("TOPLEFT", 14, -(i - 1) * ROW_H)
        row.name = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        row.name:SetPoint("LEFT", 4, 0)
        row.name:SetWidth(124)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.dist = row:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        row.dist:SetPoint("RIGHT", -4, 0)
        row.dist:SetWidth(54)
        row.dist:SetJustifyH("RIGHT")
        row.tag = row:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
        row.tag:SetPoint("RIGHT", -62, 0)
        row.tag:SetWidth(96)
        row.tag:SetJustifyH("RIGHT")
        row.tag:SetWordWrap(false)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        row:SetScript("OnClick", function(self)
            if self.entry then ShowDestination(self.entry) end
        end)
        row:SetScript("OnEnter", function(self)
            local e = self.entry
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_NONE")
            GameTooltip:ClearAllPoints()
            GameTooltip:SetPoint("LEFT", self, "RIGHT", 16, 0)
            GameTooltip:SetText(e.name)
            if e.place and e.place ~= "" then GameTooltip:AddLine(e.place, 1, 1, 1) end
            local t = (e.kind == "npc" and e.sub ~= "" and (e.sub .. " - ") or "") .. (e.tag or "")
            if t ~= "" then GameTooltip:AddLine(t, 0.8, 0.8, 0.8, true) end
            if e.kind == "myplace" then
                local t = ns.Dest.ForEntry(e)
                if t then GameTooltip:AddLine(ns.MapName(t.mapID) .. "  " .. ns.Coords(t.x, t.y), 0.8, 0.8, 0.8) end
            end
            if self.dist:GetText() == "" then
                GameTooltip:AddLine("No distance: not on your continent (or its place isn't known).", 0.6, 0.6, 0.6, true)
            end
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:Hide()
        rows[i] = row
        return row
    end
    for i = 1, ROWS do MakeRow(i) end
    status = listView:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    status:SetPoint("BOTTOMLEFT", 18, 9)
    status:SetWidth(CARD_W - 36)
    status:SetJustifyH("LEFT")
    -- a scroll bar with arrows beside results that don't fit
    local function Scroll(v) offset = v; Redraw() end
    scrollUp = ns.ArrowButton(listView, "up", function() Scroll(offset - 1) end, 14)
    scrollUp:SetPoint("TOPRIGHT", -12, -1)
    scrollDown = ns.ArrowButton(listView, "down", function() Scroll(offset + 1) end, 14)
    scrollDown:SetPoint("TOPRIGHT", -12, -(ROWS * ROW_H - 15))
    scrollBar = ns.MakeScrollBar(listView, Scroll)
    scrollBar:SetPoint("TOP", scrollUp, "BOTTOM", 0, -2)
    scrollBar:SetPoint("BOTTOM", scrollDown, "TOP", 0, 2)
    scrollUp:Hide()
    scrollDown:Hide()

    destView = CreateFrame("Frame", nil, card)
    destView:SetPoint("TOPLEFT", 0, -64)
    destView:SetPoint("BOTTOMRIGHT")
    destView:Hide()
    destTitle = destView:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    destTitle:SetPoint("TOPLEFT", 16, -4)
    destTitle:SetWidth(CARD_W - 32)
    destTitle:SetJustifyH("LEFT")
    destTitle:SetWordWrap(false)
    destInfo = destView:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    destInfo:SetPoint("TOPLEFT", 16, -30)
    destInfo:SetSize(CARD_W - 32, 100)
    destInfo:SetJustifyH("LEFT")
    destInfo:SetJustifyV("TOP")

    -- (the four buttons are one size, two rows of two: Add Stop and Route above, Show on Map and Back below)
    local bw = (CARD_W - 40) / 2
    local right = 16 + bw + 8
    routeBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    routeBtn:SetSize(bw, 24)
    routeBtn:SetPoint("BOTTOMLEFT", 16, 44)
    routeBtn.navFixed = true
    routeBtn:SetText("Route")
    routeBtn:SetScript("OnClick", function() ns.RouteTo(current) Home() end)

    showBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    showBtn:SetSize(bw, 24)
    showBtn:SetPoint("BOTTOMLEFT", 16, 14)
    showBtn.navFixed = true
    showBtn:SetText("Show on Map")
    showBtn:SetScript("OnClick", function()
        if not current then return end
        -- (the world map closed: open it first, so there's a map to show the spot on)
        if not WorldMapFrame:IsShown() and not InCombatLockdown() then
            if ToggleWorldMap then pcall(ToggleWorldMap) else WorldMapFrame:Show() end
        end
        if WorldMapFrame.SetMapID then pcall(WorldMapFrame.SetMapID, WorldMapFrame, current.mapID) end
        ns.SetPreview(current)
    end)

    local back = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    back:SetSize(bw, 24)
    back:SetPoint("BOTTOMLEFT", right, 14)
    back.navFixed = true
    back:SetText("Back")
    back:SetScript("OnClick", ShowList)

    BuildFilterPanel()

    -- (a saved place's page: Rename and Remove, a row above the others)
    renameBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    renameBtn:SetSize(bw, 24)
    renameBtn:SetPoint("BOTTOMLEFT", 16, 74)
    renameBtn.navFixed = true
    renameBtn:SetText("Rename")
    renameBtn:SetScript("OnClick", function()
        local e = renameBtn.entry
        if not e then return end
        ns.AskName("Rename Place", e.name, function(new)
            local ok, why = ns.Entrances.Rename(e.name, new)
            if not ok then return nil, why end
            ns.Print(("Renamed \"%s\" to \"%s\"."):format(e.name, new))
            ShowList()
            ApplyFilter()
            return true
        end)
    end)
    removeBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    removeBtn:SetSize(bw, 24)
    removeBtn:SetPoint("BOTTOMLEFT", right, 74)
    removeBtn.navFixed = true
    removeBtn:SetText("Remove")
    -- (only for the place it was clicked on: opening another one starts over)
    local armed
    function removeBtn.Disarm() armed = nil removeBtn:SetText("Remove") end
    removeBtn:SetScript("OnClick", function()
        local e = renameBtn.entry
        if not e then return end
        if not armed then
            -- (a second click within 4 seconds removes it)
            local mine = {}
            armed = mine
            removeBtn:SetText("Click Again to Remove")
            C_Timer.After(4, function() if armed == mine then removeBtn.Disarm() end end)
            return
        end
        removeBtn.Disarm()
        local name = ns.Entrances.Remove(e.name)
        if name then ns.Print(("Removed \"%s\"."):format(name)) end
        ShowList()
        ApplyFilter()
    end)
    -- (Show on Maps: this place's own marker switch; Options > My Places has the overall one)
    markBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    markBtn:SetSize(CARD_W - 32, 24)
    markBtn:SetPoint("BOTTOMLEFT", 16, 144)
    markBtn.navFixed = true
    local function PaintMark(e)
        markBtn:SetText(("Show on Maps: %s"):format(e and e.marker and "On" or "Off"))
    end
    markBtn.Paint = PaintMark
    markBtn:SetScript("OnClick", function()
        local e = renameBtn.entry
        if not e then return end
        local on = not e.marker
        ns.Entrances.SetMarker(e.name, on)
        -- (the list is rebuilt: look the place up again)
        for _, p in ipairs(ns.Entrances.Places()) do
            if p.name == e.name then renameBtn.entry = p; PaintMark(p) break end
        end
        if on and ns.db and ns.db.placeMarkers == false then
            ns.Print("This place will show on the maps once Show My Places on the Maps is on in Options > My Places.")
        end
        ApplyFilter()
    end)
    markBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Show on Maps")
        GameTooltip:AddLine("On: this place gets a marker on the world map and the minimap, when Show My Places on the Maps is on in Options > My Places.", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    markBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- (this place's own marker shape and color: "Default" follows Options > My Places)
    local function Own(btn, x, field, label, choices)
        btn:SetSize((CARD_W - 40) / 2, 24)
        btn:SetPoint("BOTTOMLEFT", x, 114)
        btn.navFixed = true
        btn.Paint = function(e) btn:SetText(("%s: %s"):format(label, e and e[field] or "Default")) end
        btn:SetScript("OnClick", function(self)
            local e = renameBtn.entry
            if not e then return end
            local list = { "Default" }
            for _, v in ipairs(choices) do list[#list + 1] = v end
            ns.PopupList(self, list, e[field] or "Default", function(v)
                -- ("Default" is nil: it follows Options > My Places)
                if v == "Default" then v = nil end
                local shape, color = e.shape, e.color
                if field == "shape" then shape = v else color = v end
                ns.Entrances.SetMarkStyle(e.name, shape, color)
                for _, p in ipairs(ns.Entrances.Places()) do
                    if p.name == e.name then renameBtn.entry = p; shapeBtn.Paint(p); colorBtn.Paint(p) break end
                end
            end)
        end)
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Marker " .. label)
            GameTooltip:AddLine("Click: pick from a list. Default uses the setting in Options > My Places.", 1, 1, 1, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
        btn:Hide()
    end
    shapeBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    Own(shapeBtn, 16, "shape", "Shape", ns.PlaceMarks and ns.PlaceMarks.SHAPES or {})
    colorBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    local names = {}
    for _, c in ipairs(ns.LINE_COLORS or {}) do names[#names + 1] = c[1] end
    Own(colorBtn, 16 + (CARD_W - 40) / 2 + 8, "color", "Color", names)
    renameBtn:Hide()
    removeBtn:Hide()
    markBtn:Hide()

    local addBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    addBtn:SetSize(bw, 24)
    addBtn:SetPoint("BOTTOMLEFT", right, 44)
    addBtn.navFixed = true
    addBtn:SetText("Add Stop")
    addBtn:SetScript("OnClick", function() ns.AddStopSmart(current) Home() end)

    addRouteBtn = CreateFrame("Button", nil, destView, "UIPanelButtonTemplate")
    addRouteBtn:SetSize(120, 24)
    addRouteBtn:SetPoint("LEFT", addBtn, "RIGHT", 8, 0)
    addRouteBtn:SetText("Add to Route")
    addRouteBtn:SetScript("OnClick", function() ns.AddToRoute(current) end)
    addRouteBtn:Hide()      -- (Add stop does both now)

    Widths = function()
        local half, x = (CARD_W - 40) / 2, 16 + (CARD_W - 40) / 2 + 8
        edit:SetWidth(CARD_W - 58)
        status:SetWidth(CARD_W - 36)
        destTitle:SetWidth(CARD_W - 32)
        destInfo:SetWidth(CARD_W - 32)
        markBtn:SetWidth(CARD_W - 32)
        for _, b in ipairs({ { routeBtn, 16, 44 }, { showBtn, 16, 14 }, { back, x, 14 }, { renameBtn, 16, 74 },
            { removeBtn, x, 74 }, { addBtn, x, 44 }, { shapeBtn, 16, 114 }, { colorBtn, x, 114 } }) do
            b[1]:SetWidth(half)
            b[1]:ClearAllPoints()
            b[1]:SetPoint("BOTTOMLEFT", b[2], b[3])
        end
        filterPanel.Refit(CARD_W - 24)
    end
    local wide, lines = CARD_W, ROWS
    card.navLayout = function(w, h)
        local n = math.max(3, math.floor((h - 115) / ROW_H))
        if w == wide and n == lines then return end
        if w ~= wide then
            wide, CARD_W = w, w
            Widths()
        end
        lines, ROWS = n, n
        Redraw()
    end

    -- (closing the window clears the search, so it opens again on the home page; the filters stay)
    local function Clear()
        inPlaces = false
        edit:SetText("")
        edit:ClearFocus()
        if filterPanel then filterPanel:Hide() end
        offset = 0
        ShowList()
        ApplyFilter()
    end
    card:HookScript("OnHide", function()
        if card:IsShown() then return end     -- (still open, only out of sight: keep the search)
        Clear()
    end)
    -- (left open on the world map as the map closes: closed with it, so it isn't there the next time)
    WorldMapFrame:HookScript("OnHide", function()
        if WorldMapFrame:IsShown() then return end     -- (the whole interface hidden, not the map closed)
        if card:IsShown() and not ns.IsAlone(card) then
            card:Hide()
            Clear()          -- (the window was already out of sight, so its own OnHide doesn't run again)
        end
    end)
    card:SetScript("OnShow", function()
        RefreshLog()
        note = "Loading data..."
        ns.Data.EnsureIndexes(function()
            note = ns.Data.NeedsQuestie() or ns.Data.Waiting()
            ApplyFilter()
        end, function(msg)
            note = msg
            ApplyFilter()
        end)
        ApplyFilter()
    end)
    -- (docked: it comes back with the map unless you closed it yourself)
    card:HookScript("OnShow", function()
        if card.navDocked and ns.db then ns.db.dockSearchOpen = true end
        if ns.PlaceDocked then ns.PlaceDocked() end
    end)
    card:HookScript("OnHide", function()
        if card.navDocked and ns.db and not card:IsShown() and WorldMapFrame:IsShown() then ns.db.dockSearchOpen = nil end
        if ns.PlaceDocked then ns.PlaceDocked() end
    end)
end

-- A small pick-one list under a button (used for a place's marker shape and color).
local popup
function ns.PopupList(anchor, list, current, onPick)
    if not popup then
        popup = CreateFrame("Frame", "OnMyWayGPSPopupList", UIParent, "BackdropTemplate")
        popup:SetFrameStrata("TOOLTIP")
        popup:SetClampedToScreen(true)
        popup:EnableMouse(true)
        popup:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
            tile = true, tileSize = 16, edgeSize = 14, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
        popup:SetBackdropColor(0.05, 0.05, 0.05, 0.97)
        popup.items = {}
        popup:SetScript("OnUpdate", function(self)
            if IsMouseButtonDown and IsMouseButtonDown("LeftButton") and not self:IsMouseOver()
                and GetTime() - (self.t or 0) > 0.3 then self:Hide() end
        end)
        popup:Hide()
    end
    for i, v in ipairs(list) do
        local b = popup.items[i]
        if not b then
            b = CreateFrame("Button", nil, popup)
            b:SetHeight(20)
            b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            b.text:SetPoint("LEFT", 6, 0)
            b.check = b:CreateTexture(nil, "OVERLAY")
            b.check:SetSize(14, 14)
            b.check:SetPoint("RIGHT", -2, 0)
            b.check:SetTexture("Interface\\Buttons\\UI-CheckBox-Check")
            b:SetScript("OnClick", function(self)
                popup:Hide()
                if popup.pick then popup.pick(self.value) end
            end)
            popup.items[i] = b
        end
        b.value = v
        b.text:SetText(v)
        b.check:SetShown(v == current)
        b:SetPoint("TOPLEFT", 8, -8 - (i - 1) * 20)
        b:SetPoint("RIGHT", popup, "RIGHT", -8, 0)
        b:Show()
    end
    for i = #list + 1, #popup.items do popup.items[i]:Hide() end
    popup.pick = onPick
    popup:SetSize(math.max(anchor:GetWidth(), 120), 16 + #list * 20)
    popup:ClearAllPoints()
    popup:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -2)
    popup.t = GetTime()
    popup:Show()
end

function ns.InitSearchCard()
    Build()
end

function ns.ToggleSearchCard()
    if not card then return end
    if card:IsShown() then
        -- (docked: only the pane's X or undocking closes it)
        if card.navDocked then edit:SetFocus() else card:Hide() end
    else
        card:Show()
        edit:SetFocus()
    end
end

function ns.ShowSearchCard()
    if not card then return end
    if not card:IsShown() then card:Show() end
    edit:SetFocus()
end
-- the search window on its own, without the world map (the minimap button's Search)
function ns.ShowSearchAlone()
    if not card then return end
    ns.ShowAlone(card)
    edit:SetFocus()
end
-- the keybind: open the search window (on the map if it's open, else on its own), or close it
function ns.KeybindSearch()
    if not card then return end
    -- (IsVisible: a window left open on a closed map still counts as shown, but isn't on the screen)
    if card:IsVisible() then
        if card.navDocked then edit:SetFocus() else card:Hide() end
    else
        local before = edit:GetText()
        if WorldMapFrame and WorldMapFrame:IsShown() then
            ns.ShowSearchCard()
        else
            ns.ShowSearchAlone()
        end
        -- The key's own letter ("s" of Alt+S) is delivered to the box right after the key press, which
        -- is after the box was focused. Next frame, anything typed by that is taken out again.
        C_Timer.After(0, function()
            if card:IsShown() and edit:GetText() ~= before then edit:SetText(before) end
        end)
    end
end
-- Is this key press (with the modifiers held) the search window's key? A key that types something
-- doesn't count without Alt or Ctrl, so the letter can still be typed in the box.
function ns.IsSearchKey(key)
    if not GetBindingKey then return false end
    local alt, ctrl, shift = IsAltKeyDown(), IsControlKeyDown(), IsShiftKeyDown()
    local length = strlenutf8 and strlenutf8(key) or #key
    if not (alt or ctrl) and (length == 1 or key == "SPACE" or key:find("^NUMPAD")) then return false end
    local chord = (alt and "ALT-" or "") .. (ctrl and "CTRL-" or "") .. (shift and "SHIFT-" or "") .. key
    local one, two = GetBindingKey("OPENMAPNAVKIT_SEARCH")
    return chord == one or chord == two
end
-- open it (or just focus it when it's already up): a double-click on the compass
function ns.OpenSearch()
    if not card then return end
    if card:IsVisible() then edit:SetFocus() return end
    if WorldMapFrame and WorldMapFrame:IsShown() then ns.ShowSearchCard() else ns.ShowSearchAlone() end
end
-- open the search window on the My Places list (Options > My Places)
function ns.OpenMyPlaces()
    ns.OpenSearch()
    if card and card:IsVisible() and OpenGroup then
        edit:ClearFocus()
        OpenGroup({ key = "myplaces", label = "My Places" })
    end
end
function OpenMapNavKit_ToggleSearch() ns.KeybindSearch() end

-- bring the lists up to date after a setting that changes what's in them (Options > General)
function ns.RefreshSearch()
    if not (card and card:IsShown()) then return end
    if (mode == "group" or mode == "sub") and shown then OpenGroup(shown) else ApplyFilter() end
end

-- names in the game's Key Bindings menu (Bindings.xml)
