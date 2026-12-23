local ADDON, ns = ...
local LV_H = 24          -- (batch J, batch Q: one row) the Level strip: its words, then its four buttons

-- The Trip window: one list for your stops, whether you're still planning them or traveling.
--   planning (stops added, no route yet): Go / Order / Clear
--   traveling (a route is running): done stops ticked, the current one with the distance left,
--   and Travel Types / Order / Clear Route
-- The X closes it until a stop is added, moved or removed, or the round Trip button opens it again.
-- The Order button switches between Auto (the shortest way through the stops) and Manual (your order);
-- moving or dragging a stop switches it to Manual.
-- Two of these windows are made from the same code (Make below): the one on the world map, and the
-- trip list at the compass (it opens from the +/- button on the compass, toward the side picked in
-- Options > Windows). Each has its own place, size and X; the Undo is shared.
local undo              -- the stop removed last: { kind, i or ord, st, t } (Undo puts it back)
local UNDO_TIME = 5     -- (seconds the Undo strip stays after a stop is removed)
local Make
local ROW_H, TOP = 24, 32
local MAX_STRETCH = 1           -- (a row grows to fill the window, up to this many times its normal height)
-- (the space under the rows: the buttons at BTN_Y, the hint line just above them)
local BAR_H, FOOT_H = 24, 20   -- (the slim title bar on top and the footer strip, which holds the status line)
local BTN_Y, HINT_Y, BOTTOM = 8 + FOOT_H, 34 + FOOT_H, 40 + FOOT_H
local HINT_PAD = 5     -- (room kept above the hint line; the hint sits right over the buttons so a fourth row fits sooner)
local BTN_W, BTN_H = 112, 24    -- (every button in the window is this size)

-- what the window shows: "trip" (route running) or "plan" (planned stops), the list, the current index
local function State()
    local r = ns.Nav and ns.Nav.Route()
    if r then return "trip", r.stops, r.idx, r end
    if ns.stops and #ns.stops > 0 then return "plan", ns.stops, 1, nil end
end

local function Dist(d)
    return ns.FmtDist(d)
end

local function Tip(b, title, lines)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(type(title) == "function" and title() or title)
        for _, l in ipairs(type(lines) == "function" and lines() or lines) do GameTooltip:AddLine(l, 1, 1, 1, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

-- A row's text: "3. Name" (in a color, with a suffix such as "(done)"), and the coordinates of a map
-- point after it, in grey.
-- `shownNum` (trip mode) maps a list position to the number the map shows: only your own stops count,
-- not the walks, flights, boats and Hearthstone the route adds, which have no number.
local shownNum
local function RowText(i, name, color, suffix)
    local first, rest = tostring(name or ""):match("^([^\n]*)\n?(.*)$")
    local label = i
    if shownNum then label = shownNum[i] end
    local t = (color or "") .. (label and (label .. ". ") or "") .. first .. (suffix or "") .. (color and "|r" or "")
    if rest and rest ~= "" then t = t .. "  " .. (rest:gsub("\n", "  ")) end
    return t
end

-- the pill look: a dark rounded strip; the border says the stop's state
local PILL_GAP = 3
local PILL_PAD = 6      -- (a stop pill's distance from the window's left and right edges)
local PILL = {
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = false, edgeSize = 8,
    insets = { left = 2, right = 2, top = 2, bottom = 2 },
}
local PILL_COLORS = {
    normal = { 0.55, 0.55, 0.6, 0.9, 0.12 },   -- border r, g, b, a; background alpha
    current = { 1, 0.82, 0.1, 1, 0.22 },
    done = { 0.35, 0.35, 0.35, 0.6, 0.06 },
    unreachable = { 1, 0.35, 0.35, 0.95, 0.15 },
    ride = { 0.5, 0.75, 1, 0.9, 0.12 },
}
-- the accent color as a text color code
local function AccentHex(f)
    local r, g, b = 1, 0.82, 0
    if ns.AccentFor then r, g, b = ns.AccentFor(f) end
    return ("|cff%02x%02x%02x"):format(math.floor(r * 255), math.floor(g * 255), math.floor(b * 255))
end
local FLAT_ROW = { bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", tile = false, edgeSize = 1,
    insets = { left = 1, right = 1, top = 1, bottom = 1 } }
local function Pill(row, state)
    local c = PILL_COLORS[state] or PILL_COLORS.normal
    if state == "current" and ns.AccentRGB then          -- (the current stop wears the accent color)
        local r, g, b = ns.AccentFor(row)
        c = { r, g, b, 1, 0.22 }
    end
    -- (themes other than Classic and Borderless: flat rows; Meter fills them with color, no edge)
    local look = ns.LookFor and ns.LookFor(row)
    local flat = look and look.row and true or false
    if row.navFlat ~= flat then
        row.navFlat = flat
        row:SetBackdrop(flat and FLAT_ROW or PILL)
    end
    if flat then
        local a = state == "current" and 0.55 or state == "done" and 0.15 or 0.32
        if look.rowFill then
            if state == "normal" then row:SetBackdropColor(look.row[1], look.row[2], look.row[3], a)
            else row:SetBackdropColor(c[1] * 0.6, c[2] * 0.6, c[3] * 0.6, a) end
            row:SetBackdropBorderColor(0, 0, 0, 0)
        else
            row:SetBackdropColor(look.row[1], look.row[2], look.row[3], 0.5 + c[5])
            row:SetBackdropBorderColor(c[1], c[2], c[3], c[4] * 0.8)
        end
        return
    end
    row:SetBackdropBorderColor(c[1], c[2], c[3], c[4])
    if state == "current" then row:SetBackdropColor(c[1] * 0.35, c[2] * 0.35, c[3] * 0.35, c[5] * 2)
    else row:SetBackdropColor(0.08, 0.08, 0.1, 0.55 + c[5]) end
end

Make = function(cfg)
local api = {}
local top = TOP     -- (rows start here: under the title bar)
local panel, rows, title, status, acc, more, bar, b1, b2, b3, undoBar, dragHint, lvBar
local DragStart, DragEnd, MakeRow
local spin = {}                    -- (the turning arrows before "Recalculating...": spin.tex, spin.on)
local clearArmed                   -- (Clear Route was clicked once: the next click within 4 seconds clears)
local function Disarm()
    clearArmed = nil
    if b3 then b3:SetText(panel and panel.mode == "plan" and "Clear" or "Clear Route") end
end
local rowH = ROW_H                 -- (a row's height: it grows to fill a window sized by hand)
local offset, followIdx = 0, nil
local closed = false
local asked = false            -- (opened with its key while there are no stops: shown as an empty list)
local rowsFit = 10             -- (rows that fit the window's height; the rest scroll)

-- a row's Alt button: shown with `text`, the distance and time just left of it; nil hides it
local function SetAlt(row, text)
    if not row.alt then return end
    local was = row.alt:IsShown() and row.alt.text:GetText() or nil
    if was == text then return end
    row.dist:ClearAllPoints()
    if text then
        row.alt.text:SetText(text)
        row.alt:SetWidth(row.alt.text:GetStringWidth() + 10)
        row.alt:Show()
        row.dist:SetPoint("RIGHT", row.alt, "LEFT", -4, 0)
    else
        row.alt:Hide()
        row.dist:SetPoint("RIGHT", row.up, "LEFT", -4, 0)
    end
end

local function Refresh()
    if not panel then return end
    local mode, list, idx, r = State()
    if mode or closed then asked = false end
    if not mode and undo and GetTime() - undo.t < UNDO_TIME and not closed then
        -- (nothing left but the Undo strip)
        mode, list, idx = "plan", {}, 1
    end
    -- (the on-screen one: per Options > Windows, and never while the map is open)
    local atArrow = cfg.arrow and ns.HideScreenTrip()
    if cfg.arrow and not atArrow and api.placed ~= (ns.db.screenTrip == "dock" and "dock" or "float") then api.Place() end
    -- (Options > Windows: the on-screen one can stay up with no trip, as an empty list)
    if not mode and not atArrow and not closed and (asked or panel.navDocked or (cfg.arrow and ns.db and ns.db.tripAlways)) then
        mode, list, idx = "plan", {}, 1
    end
    if not mode or closed or atArrow or (not cfg.arrow and mode == "trip" and ns.db and ns.db.showRoutePanel == false) then
        panel.selfHide = true
        panel:Hide()
        panel.selfHide = nil
        return
    end
    if cfg.arrow and panel.navUnder then panel.navUnder(WorldMapFrame:IsShown()) end
    panel:Show()
    if panel.navCombat then panel.navCombat() end     -- (the setting may have changed in Options)
    local n = #list
    -- a window sized by hand shows the rows that fit and scrolls the rest
    local sized = not panel.navDocked and ns.db and ns.db[cfg.key] and ns.db[cfg.key].size
    local undoOn = undo and GetTime() - undo.t < UNDO_TIME
    -- (the Level strip: the stop you're on the way to is on a level NavKit can only guess)
    local lvOn = mode == "trip" and ns.Nav and ns.Nav.LevelInfo and ns.Nav.LevelInfo() and true or false
    -- (batch 32: no "Which floor are you on?" here any more: an unknown floor settles on your first step)
    local strips = (undoOn and 26 or 0) + (lvOn and LV_H + 2 or 0)
    local chrome = top + BOTTOM + HINT_PAD + strips
    if sized then
        -- (as many rows as the window's height holds, then the rows stretch to fill what's left)
        local avail = panel:GetHeight() - chrome
        rowsFit = math.max(1, math.floor(avail / ROW_H))
        local shown = math.max(1, math.min(n, rowsFit))
        rowH = ROW_H     -- (rows keep one compact height whatever the window's size)
    else
        -- (an unsized window grows to hold every stop, up to most of the screen's height)
        local room = UIParent:GetHeight() * UIParent:GetEffectiveScale() / panel:GetEffectiveScale() * 0.85
        -- (docked: no taller than the map, less the Search window above it)
        if panel.navDocked then room = panel.navRoom or (chrome + 4 * ROW_H) end
        rowsFit = math.max(1, math.floor((room - chrome) / ROW_H))
        rowH = ROW_H
    end
    shownNum = nil
    if mode == "trip" then
        local walk = 0
        shownNum = {}
        for k, s in ipairs(list) do
            if not (s.hearth or s.auto) then
                walk = walk + 1
                shownNum[k] = walk
            end
        end
        local times, total, dists, exact
        if ns.Nav.Times then times, total, dists, exact = ns.Nav.Times() end
        api.times, api.dists = times, dists
        title:SetText(("Trip  |cff999999(%d %s)|r%s"):format(walk, walk == 1 and "stop" or "stops",
            (total and total > 0 and ns.ShortTime) and ("  " .. AccentHex(panel) .. ns.ShortTime(total, exact) .. "|r") or ""))
        if followIdx ~= idx then                    -- (keep the current stop in view as you go)
            followIdx = idx
            if idx <= offset or idx > offset + rowsFit then offset = idx - 2 end
        end
    else
        title:SetText(("Trip  |cff999999(planning %d %s)|r"):format(n, n == 1 and "stop" or "stops"))
        followIdx = nil
    end
    -- the status line: working out the route, ready, or unavailable (and what to turn on)
    if mode == "trip" then
        local text, cr, cg, cb = ns.Nav.Status()
        status:SetText(text or "")
        status:SetTextColor(cr or 1, cg or 1, cb or 1)
        spin.on = ns.Nav.Recalculating and ns.Nav.Recalculating() or false
    else
        status:SetText(n == 0 and "No stops yet. Double-click the map, or use Search." or "Planning. Press Go to start the trip.")
        status:SetTextColor(0.7, 0.7, 0.7)
        spin.on = false
    end
    top = TOP     -- (the rows start right under the title bar)
    -- (in the map window's or the game theme's metal frame the border is thicker: everything sits further in)
    local framed = not panel.navDocked and ns.WindowStyle and ns.WindowStyle() == "game"
    local padL, padR = framed and 11 or PILL_PAD, framed and 9 or PILL_PAD
    local bx = framed and 11 or 6
    local bw = framed and 110 or BTN_W
    if panel.navDocked then bw = math.min(BTN_W, math.floor((panel:GetWidth() - 2 * bx - 12) / 3)) end     -- (a narrow pane)
    for i, b in ipairs({ b1, b2, b3 }) do
        b:SetWidth(bw)
        b:ClearAllPoints()
        b:SetPoint("BOTTOMLEFT", bx + (i - 1) * (bw + 6), BTN_Y)
    end
    undoBar:ClearAllPoints()
    undoBar:SetPoint("BOTTOMLEFT", padL, BTN_Y + BTN_H + 2)
    undoBar:SetPoint("BOTTOMRIGHT", -padR, BTN_Y + BTN_H + 2)
    offset = math.max(0, math.min(offset, n - rowsFit))
    for k = 1, math.max(#rows, math.min(n, rowsFit)) do
        local i = k + offset
        local s = k <= rowsFit and list[i] or nil
        local row = rows[k] or (s and MakeRow(k))
        if not row then break end
        row.i = i
        row:SetHeight(rowH - PILL_GAP)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", padL, -top - (k - 1) * rowH)
        row:SetPoint("TOPRIGHT", n > rowsFit and -(padR + 18) or -padR, -top - (k - 1) * rowH)
        if s and mode == "plan" then
            SetAlt(row, nil)
            row.label:SetText(RowText(i, s.name))
            row.dist:SetText("")
            Pill(row, "normal")
            row.x:Show(); row.up:Show(); row.down:Show()
            row.redo:Hide()
            row.up:SetEnabled(i > 1)
            row.down:SetEnabled(i < n)
            row:Show()
        elseif s then
            local name = s.name
            local ride = (s.ride or s.hearth) and "|cff99ccff" or nil
            Pill(row, i < idx and "done" or s.unreachable and "unreachable" or i == idx and "current"
                or ride and "ride" or "normal")
            if i < idx then
                row.label:SetText(RowText(i, name, "|cff777777", "  (done)"))
                row.dist:SetText("")
            elseif s.unreachable then
                row.label:SetText(RowText(i, name, i == idx and AccentHex(panel) or nil))
                row.dist:SetText("|cffff6060unavailable|r")
            elseif i == idx then
                row.label:SetText(RowText(i, name, AccentHex(panel)))
                local eta = api.times and api.times[i] and ns.ShortTime(api.times[i], s.exact) or ""
if r.onBoard == i then
                    -- (batch C: while the zeppelin or boat is docked, when it leaves, from the compass)
                    local lv = r.leaveText and r.leaveT and GetTime() - r.leaveT < 3 and ("  |cffcccccc" .. r.leaveText .. "|r") or ""
                    row.dist:SetText("|cff99ccffOn board|r" .. lv .. (eta ~= "" and ("  |cffcccccc" .. eta .. "|r") or ""))
                else
                    row.dist:SetText((r.dist and Dist(r.dist) or "") .. (eta ~= "" and ("  |cffcccccc" .. eta .. "|r") or ""))
                end
            else
                row.label:SetText(RowText(i, name, ride))
                local eta = api.times and api.times[i] and ns.ShortTime(api.times[i], s.exact) or ""
                local d = api.dists and api.dists[i]
                row.dist:SetText((d and ("|cffbbbbbb" .. Dist(d) .. "|r") or "") .. (eta ~= "" and ((d and "  " or "") .. "|cffaaaaaa" .. eta .. "|r") or ""))
            end
            local movable = i >= idx and not (s.hearth or s.auto)
            row.up:SetShown(movable); row.down:SetShown(movable)
            row.x:SetShown(i >= idx and not s.auto)
            row.redo:SetShown(i < idx and not s.auto)
            row.up:SetEnabled(movable and i > idx)
            row.down:SetEnabled(movable and i < n)
            -- (a close call between a flight and walking: the other plan's button)
            local alt = i >= idx and not s.auto and not s.unreachable and ns.Nav.AltLabel and ns.Nav.AltLabel(s)
            SetAlt(row, alt)
            row:Show()
        else
            row:Hide()
        end
    end
    if bar then
        bar:ClearAllPoints()
        bar:SetPoint("TOPRIGHT", -padR, -top - 2)
        bar:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", -padR, -top + 2 - math.min(n, rowsFit) * rowH)
        bar:Set(offset, n - rowsFit)
    end
    -- the Undo strip, for a while after a stop is removed
    local showUndo = undo and GetTime() - undo.t < UNDO_TIME
    if not showUndo then undo = nil end
    undoBar:SetShown(showUndo and true or false)
    if showUndo then undoBar.text:SetText("Removed: " .. ns.OneLine(undo.st.name or "stop")) end
    lvBar:SetShown(lvOn)
    if lvOn then
        lvBar:ClearAllPoints()
        lvBar:SetPoint("BOTTOMLEFT", padL, BTN_Y + BTN_H + 2 + (showUndo and 26 or 0))
        lvBar:SetPoint("BOTTOMRIGHT", -padR, BTN_Y + BTN_H + 2 + (showUndo and 26 or 0))
        local cur = r and r.stops[r.idx]
        local li = ns.Nav.LevelInfo and ns.Nav.LevelInfo()
        lvBar.text:SetText(cur and cur.atSpot and "Here?" or (li and li.how == "guess") and "|cffaaaaaaLevel Not Known|r"
            or (li and li.how == "pick") and "Level Picked" or "Level Unsure")
    end
    local stripY = (showUndo and 26 or 0) + (lvOn and LV_H + 2 or 0)
    more:ClearAllPoints()
    more:SetPoint("BOTTOMRIGHT", -18, HINT_Y + stripY)
    if n > rowsFit then
        more:SetText(("%d-%d of %d"):format(offset + 1, offset + rowsFit, n))
        more:Show()
    else
        more:Hide()
    end
    -- (a small reminder that the stops can be dragged into another order)
    dragHint:ClearAllPoints()
    dragHint:SetPoint("BOTTOMLEFT", 18, HINT_Y + stripY)
    dragHint:SetShown(n >= 2)
    local need = top + BOTTOM + math.min(n, rowsFit) * ROW_H - PILL_GAP + ((n > rowsFit or n >= 2) and HINT_PAD or 0) + stripY
    if not sized then
        panel:SetHeight(need)
        if panel.navDocked then ns.PlaceDocked() end     -- (the column fills the map's height)
    elseif panel:GetHeight() < top + BOTTOM + ROW_H + HINT_PAD then
        panel:SetHeight(top + BOTTOM + ROW_H + HINT_PAD)
    end
    -- the buttons follow the state of the trip
    if panel.mode ~= mode then
        panel.mode = mode
        b1:SetText(mode == "plan" and "Go" or "Travel Types")
        Disarm()
    end
    -- (the order button says which order is in use)
    local manual
    if mode == "trip" then manual = r.manual else manual = ns.stopsManual end
    b2:SetText(manual and "Order: Manual" or "Order: Auto")
    -- (no stops planned: Go and Clear have nothing to act on, so they grey out)
    local empty = mode == "plan" and n == 0
    b1:SetEnabled(not empty)
    b3:SetEnabled(not empty)
end
api.Refresh = Refresh

-- (re)open the window: after any change to the stops, or from the round Trip button.
-- empty = show it even with no stops (its key)
function api.Show(empty)
    closed = false
    if empty then asked = true end
    Refresh()
end
-- the Trip window on its own, without the world map
function api.ShowAlone(empty)
    if not panel then return end
    closed = false
    if empty then asked = true end
    Refresh()
    if panel:IsShown() or State() then ns.ShowAlone(panel) Refresh() end
end
function api.Toggle()
    if panel and panel:IsShown() then
        -- (docked: only the pane's X or undocking closes it)
        if panel.navDocked then return end
        closed = true
        panel:Hide()
    elseif ns.db and ns.db.dockMap and not cfg.arrow and WorldMapFrame:IsShown() then
        api.Show(true)          -- (back into the pane, with or without stops)
    elseif not State() and not undo then
        ns.Problem("No trip yet. Double-click the map and choose Route here or Add stop.")
    else
        if ns.db and ns.db.showRoutePanel == false then ns.db.showRoutePanel = true end
        ns.ShowTripWindow()
    end
end
function api.ScrollToEnd() offset = 1e6 end

-- After a stop was removed (ns.RemoveWithUndo): show the Undo strip.
function api.AfterRemove()
    closed = false
    Refresh()
    -- (the map's window stays open for the Undo even when that was the last stop)
    if not cfg.arrow and panel and not panel:IsShown() then panel:Show(); undoBar:Show() end
end
local function DoUndo()
    if undo and (ns.GhostStop() or not (ns.Nav and ns.Nav.Route()) and undo.kind ~= "plan" and ns.GhostTrip()) then return end
    local u = undo
    undo = nil
    if not u then return end
    if u.kind == "plan" then
        if ns.Nav and ns.Nav.Route() then ns.AddStopSmart(u.st) else ns.InsertStop(u.i, u.st) end
    elseif ns.Nav and ns.Nav.Route() then
        ns.Nav.InsertStop(u.ord, u.st)
    else
        ns.RouteMulti({ u.st })
    end
    ns.ShowTripWindow()
end

----------------------------------------------------------------------
-- Dragging a stop to a new place in the list
----------------------------------------------------------------------
local DRAG_START = 6               -- pixels the mouse must move before a press becomes a drag
local drag                         -- { i, y0, on, gap }
local dropLine

local function CursorY()
    local _, y = GetCursorPosition()
    return y / panel:GetEffectiveScale()
end

-- Can stop i be dragged? (planning: any; traveling: one still to do, not a travel leg)
local function Draggable(i)
    local mode, list, idx = State()
    local s = list and list[i]
    if not s then return false end
    if mode == "plan" then return #list > 1 end
    return i >= idx and not (s.auto or s.hearth or s.ride)
end

-- The gap under the cursor: 0 = before the first stop, n = after the last (kept to where the
-- stop may go: on a trip, not before the stop you're heading to).
local function GapAtCursor()
    local mode, list, idx = State()
    local n = list and #list or 0
    local shown = math.min(n - offset, rowsFit)
    local rel = (panel:GetTop() - CursorY() - top) / rowH
    -- (near the top or bottom edge: scroll)
    if not drag.scrollAt or GetTime() - drag.scrollAt > 0.15 then
        if rel < 0.2 and offset > 0 then offset = offset - 1; drag.scrollAt = GetTime(); Refresh()
        elseif rel > shown - 0.2 and offset + rowsFit < n then offset = offset + 1; drag.scrollAt = GetTime(); Refresh() end
    end
    local vis = math.max(0, math.min(shown, math.floor(rel + 0.5)))
    local gap = offset + vis
    if mode == "trip" then gap = math.max(gap, idx - 1) end
    return math.max(0, math.min(gap, n)), vis
end

DragStart = function(row)
    if not row.i or not Draggable(row.i) then return end
    drag = { i = row.i, y0 = CursorY() }
end

local function DragUpdate()
    if not drag then return end
    if not IsMouseButtonDown("LeftButton") then DragEnd() return end
    if not drag.on then
        if math.abs(CursorY() - drag.y0) < DRAG_START then return end
        drag.on = true
    end
    local gap = GapAtCursor()
    drag.gap = gap
    local vis = gap - offset
    if vis < 0 or vis > rowsFit then dropLine:Hide() return end
    dropLine:ClearAllPoints()
    dropLine:SetPoint("TOPLEFT", panel, "TOPLEFT", PILL_PAD, -top - vis * rowH + 2)
    dropLine:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -30, -top - vis * rowH + 2)
    dropLine:Show()
    for _, r in ipairs(rows) do r.hl:SetShown(r.i == drag.i) end
end

DragEnd = function()
    local d = drag
    drag = nil
    if dropLine then dropLine:Hide() end
    for _, r in ipairs(rows) do r.hl:Hide() end
    if not (d and d.on and d.gap) then return end
    -- the gap before stop g+1 is place g+1 for a stop coming from below, place g from above
    local k = d.gap < d.i and d.gap + 1 or d.gap
    if k == d.i then return end
    local mode = State()
    if mode == "plan" then ns.MoveStopTo(d.i, k)
    elseif mode == "trip" then ns.Nav.MoveStopTo(d.i, k) end
    ns.ShowTripWindow()
end

local function RowAction(fnPlan, fnTrip)
    return function(i, d)
        local mode = State()
        if mode == "plan" then fnPlan(i, d) elseif mode == "trip" then fnTrip(i, d) end
        ns.ShowTripWindow()
    end
end

function api.Init()
    local anchor = WorldMapFrame.ScrollContainer or WorldMapFrame
    panel = CreateFrame("Frame", cfg.name, cfg.arrow and UIParent or WorldMapFrame, "BackdropTemplate")
    panel:SetSize(350, 120)
    panel:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -52, -12)
    panel:SetFrameStrata(cfg.arrow and "MEDIUM" or "DIALOG")
    -- (the on-screen one never comes to the front on a click: it stays under the map and the docked pane)
    panel:SetToplevel(not cfg.arrow)
    panel:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 16,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    ns.MakeMovable(panel, cfg.key, { resizable = true, minW = 380, minH = 150, maxW = 4000, maxH = 4000 })
    panel:EnableMouseWheel(true)
    panel:SetScript("OnMouseWheel", function(_, d)
        offset = offset - d
        Refresh()
    end)
    more = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    more:SetPoint("BOTTOMRIGHT", -18, HINT_Y)
    dragHint = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    dragHint:SetPoint("BOTTOMLEFT", 18, HINT_Y)
    dragHint:SetText("Drag a stop to reorder")
    dragHint:Hide()

    -- (slim title bar: the Trip line on the left, the close button on the right; footer: the status line)
    ns.TitleBar(panel, { h = BAR_H, foot = FOOT_H })
    title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("LEFT", panel.navBar, "LEFT", 10, 0)
    title:SetPoint("RIGHT", panel.navBar, "RIGHT", -28, 0)
    title:SetJustifyH("LEFT")
    title:SetWordWrap(false)
    panel.navTitle = title
    status = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    status:SetPoint("LEFT", panel.navFoot, "LEFT", 10, 0)
    status:SetPoint("RIGHT", panel.navFoot, "RIGHT", -22, 0)     -- (clear of the resize corner)
    status:SetJustifyH("LEFT")
    status:SetWordWrap(false)
    status:SetMaxLines(1)
    spin.tex = panel:CreateTexture(nil, "OVERLAY")
    spin.tex:SetSize(14, 14)
    spin.tex:SetPoint("LEFT", panel.navFoot, "LEFT", 9, 0)
    spin.tex:SetTexture("Interface\\Buttons\\UI-RefreshButton")
    spin.tex:SetDesaturated(true)     -- (the art is gold: greyed first, so the accent is its true color)
    spin.tex:Hide()
    -- (a status line too long for the strip shows in full when you point at it)
    local statusHit = CreateFrame("Frame", nil, panel)
    statusHit:SetAllPoints(status)
    statusHit:EnableMouse(true)
    statusHit:SetScript("OnEnter", function(self)
        local t = status:GetText()
        if t and t ~= "" and status:GetStringWidth() > status:GetWidth() then
            GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
            GameTooltip:SetText(t, 1, 1, 1, 1, true)
            GameTooltip:Show()
        end
    end)
    statusHit:SetScript("OnLeave", function() GameTooltip:Hide() end)

    -- Undo strip: "Removed: <stop>  [Undo]"
    undoBar = CreateFrame("Frame", nil, panel)
    undoBar:SetHeight(24)
    undoBar:SetPoint("BOTTOMLEFT", PILL_PAD, BTN_Y + BTN_H + 2)
    undoBar:SetPoint("BOTTOMRIGHT", -PILL_PAD, BTN_Y + BTN_H + 2)
    local ubg = undoBar:CreateTexture(nil, "BACKGROUND")
    ubg:SetAllPoints()
    ubg:SetColorTexture(1, 0.82, 0.1, 0.12)
    local ub = CreateFrame("Button", nil, undoBar, "UIPanelButtonTemplate")
    ub:SetSize(70, 22)
    ub.navFixed = true
    if ns.StyleButton then ns.StyleButton(ub) end
    ub:SetPoint("RIGHT", -2, 0)
    ub:SetText("Undo")
    ub:SetScript("OnClick", DoUndo)
    Tip(ub, "Undo", { "Click: put the stop you just removed back where it was." })
    undoBar.text = undoBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    undoBar.text:SetPoint("LEFT", 6, 0)
    undoBar.text:SetPoint("RIGHT", ub, "LEFT", -6, 0)
    undoBar.text:SetJustifyH("LEFT")
    undoBar.text:SetWordWrap(false)
    undoBar:Hide()

    -- Level strip (batch 25, batch J): "Level Not Known" or "Level Unsure", then [Pick Level] [Above] [Below] [Found] in one row, while
    -- the stop you're on the way to is on a level NavKit can only guess (see Navigation.lua)
    lvBar = CreateFrame("Frame", nil, panel)
    lvBar:SetHeight(LV_H)
    local lbg = lvBar:CreateTexture(nil, "BACKGROUND")
    lbg:SetAllPoints()
    lbg:SetColorTexture(0.5, 0.75, 1, 0.12)
    local function LvBtn(text, w, fn, tipTitle, tipLines)
        local b = CreateFrame("Button", nil, lvBar, "UIPanelButtonTemplate")
        b:SetSize(w, 22)
        b.navFixed = true
        if ns.StyleButton then ns.StyleButton(b) end
        b:SetText(text)
        b:SetScript("OnClick", fn)
        Tip(b, tipTitle, tipLines)
        return b
    end
    local lf = LvBtn("Found", 52, function() if ns.Nav.Found then ns.Nav.Found(true) end Refresh() end, "Found",
        { "Click: this stop is done; the trip goes on to the next one.",
          "OnMyWay GPS isn't sure which level this stop is on, so reaching its spot doesn't finish it. Talking to someone there, or targeting or pointing at the one it's named after, does too." })
    lf:SetPoint("BOTTOMRIGHT", -2, 1)
    local ld = LvBtn("Below", 52, function()
            if ns.Nav.TryLevel then ns.Nav.TryLevel(-1) end
            Refresh()
        end, "Try Level Below",
        { "Click: route to the level under the one the route goes to now (a ground floor, a cellar, a city level below)." })
    ld:SetPoint("RIGHT", lf, "LEFT", -4, 0)
    local la = LvBtn("Above", 52, function()
            if ns.Nav.TryLevel then ns.Nav.TryLevel(1) end
            Refresh()
        end, "Try Level Above",
        { "Click: route to the level over the one the route goes to now (a floor up, the street over a city below)." })
    la:SetPoint("RIGHT", ld, "LEFT", -4, 0)
    -- (batch J) the list of levels there, as for a map click ("Did you mean...")
    local lp = LvBtn("Pick Level", 72, function()
            if ns.Nav.PickLevel then ns.Nav.PickLevel() end
        end, "Pick Level",
        { "Click: list the levels at this stop's spot and pick the one to route to.",
          "OnMyWay GPS doesn't know which level this stop is on (a book, a quest object, a spot where floors are stacked), so the route may end on the wrong one." })
    lp:SetPoint("RIGHT", la, "LEFT", -4, 0)
    lvBar.la, lvBar.ld, lvBar.lf, lvBar.lp = la, ld, lf, lp
    lvBar.text = lvBar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    lvBar.text:SetPoint("LEFT", 6, 0)
    lvBar.text:SetPoint("RIGHT", lp, "LEFT", -4, 0)
    lvBar.text:SetJustifyH("LEFT")
    lvBar.text:SetWordWrap(false)
    lvBar:Hide()
    bar = ns.MakeScrollBar(panel, function(v) offset = v; Refresh() end)

    local close = CreateFrame("Button", nil, panel, "UIPanelCloseButton")
    close.navKind = "close"
    close:SetSize(18, 18)
    close:SetPoint("RIGHT", panel.navBar, "RIGHT", -3, 0)
    if ns.StyleIcon then ns.StyleIcon(close) end
    close:SetScript("OnClick", function() closed = true; panel:Hide() end)
    -- (docked to the map: the title in the middle and a bigger X, as on the map window)
    panel.navTrip = true
    panel.navHome = function()
        local sv = not cfg.arrow and ns.db and ns.db[cfg.key]
        panel:ClearAllPoints()
        if sv and sv.pos then panel:SetPoint(sv.pos[1], UIParent, sv.pos[2], sv.pos[3], sv.pos[4])
        else panel:SetPoint("TOPRIGHT", anchor, "TOPRIGHT", -52, -12) end
    end
    panel.navDockPaint = function()
        local docked = panel.navDocked
        title:SetJustifyH(docked and "CENTER" or "LEFT")
        -- (docked, the pane's title bar has the one X, and Search is already there)
        if panel.navDockButtons then panel.navDockButtons(docked) end
        spin.shown = nil
    end
    Tip(close, "Close", { "Click: hide the Trip window.", "It opens again when you add, move or remove a stop, or from the round Trip button." })

    -- (a small gear just left of the X: opens the add-on's settings; on both Trip windows)
    local gear = CreateFrame("Button", nil, panel)
    gear.navKind = "gear"
    gear:SetSize(18, 18)
    gear:SetPoint("RIGHT", close, "LEFT", -4, 0)
    if ns.StyleIcon then ns.StyleIcon(gear) end
    gear:SetScript("OnClick", function() if ns.ToggleOptions then ns.ToggleOptions() end end)
    Tip(gear, "Settings", { "Click: open the OnMyWay GPS options window." })

    -- (a small "C" button just left of the gear that hides the window in combat, its letter
    -- colored when on; the same setting as Options > Windows. On the on-screen Trip window only)
    do
    local cb
    if cfg.arrow then
        cb = CreateFrame("Button", nil, panel)
        cb.navKind = "c"
        cb.navActive = false
        cb:SetSize(18, 18)
        cb:SetPoint("RIGHT", gear, "LEFT", -4, 0)
        if ns.StyleIcon then ns.StyleIcon(cb) end
        local function IsOn() return ns.db and ns.db.tripHideCombat and true or false end
        panel.navCombat = function()
            local on = IsOn()
            if cb.navActive ~= on then
                cb.navActive = on
                if ns.StyleIcon then ns.StyleIcon(cb) end
            end
        end
        panel.navCombat()
        Tip(cb, function() return "Hide In Combat: " .. (IsOn() and "On" or "Off") end, function()
            local on = IsOn()
            return { on and "This window hides while you're in combat and comes back when the fight ends."
                    or "This window stays up while you're in combat.",
                on and "Click: turn it off, so the window stays up in combat."
                    or "Click: turn it on, so the window hides while you're in combat.",
                "The compass stays up either way. The same switch is in Options > Windows." }
        end)
        cb:SetScript("OnClick", function(self)
            if ns.db then ns.db.tripHideCombat = (not ns.db.tripHideCombat) or nil end
            panel.navCombat()
            if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
            if ns.SyncOptions then ns.SyncOptions() end
            if ns.RefreshRoutePanel then ns.RefreshRoutePanel() end
        end)
        panel:HookScript("OnShow", panel.navCombat)
    end

        -- (a second small button left of that one: Prefer Roads, cycling None, Strong and Roads
        -- Whenever Possible; its three bars show which one is on; the same setting as Options > General)
        local rb = CreateFrame("Button", nil, panel)
        rb.navKind = "road"
        rb:SetSize(18, 18)
        rb:SetPoint("RIGHT", cb or gear, "LEFT", -4, 0)
        local function RoadLevel()
            local cur = ns.RoadPref().key
            for i, p in ipairs(ns.ROAD_PREFS) do if p.key == cur then return i end end
            return 2
        end
        rb.navLevel = RoadLevel()
        if ns.StyleIcon then ns.StyleIcon(rb) end
        panel.navRoads = function()
            local lv = RoadLevel()
            if rb.navLevel ~= lv then
                rb.navLevel = lv
                if ns.StyleIcon then ns.StyleIcon(rb) end
            end
        end
        panel.navRoadsBtn = rb
        Tip(rb, function() return "Prefer Roads: " .. ns.RoadPref().label end, function()
            return { "Click: switch between None, Strong and Roads Whenever Possible.",
                "Stronger: routes keep to roads even when cutting across would be shorter.",
                "The same setting is in Options > Travel Types." }
        end)
        rb:SetScript("OnClick", function(self)
            local list, cur = ns.ROAD_PREFS, ns.RoadPref().key
            for i, p in ipairs(list) do
                if p.key == cur then ns.SetRoadPref(list[i % #list + 1].key) break end
            end
            if GameTooltip:IsOwned(self) then self:GetScript("OnEnter")(self) end
        end)
        panel:HookScript("OnShow", panel.navRoads)
        ns.roadButtons = ns.roadButtons or {}
        ns.roadButtons[#ns.roadButtons + 1] = panel.navRoads
        -- (a small magnifier left of the roads button: opens the Search window, or closes it when it is open)
        local sb = CreateFrame("Button", nil, panel)
        sb.navKind = "search"
        sb:SetSize(18, 18)
        sb:SetPoint("RIGHT", rb, "LEFT", -4, 0)
        if ns.StyleIcon then ns.StyleIcon(sb) end
        Tip(sb, "Search", { "Click: open the Search window, or close it when it is open." })
        sb:SetScript("OnClick", function() if ns.KeybindSearch then ns.KeybindSearch() elseif ns.OpenSearch then ns.OpenSearch() end end)
        title:ClearAllPoints()
        title:SetPoint("LEFT", panel.navBar, "LEFT", 10, 0)
        title:SetPoint("RIGHT", sb, "LEFT", -6, 0)
        if not cfg.arrow then
            panel.navDockButtons = function(docked)
                close:SetShown(not docked)
                sb:SetShown(not docked)
                gear:ClearAllPoints()
                if docked then gear:SetPoint("RIGHT", panel.navBar, "RIGHT", -3, 0)
                else gear:SetPoint("RIGHT", close, "LEFT", -4, 0) end
                title:ClearAllPoints()
                if docked then
                    title:SetPoint("LEFT", panel.navBar, "LEFT", 50, 0)
                    title:SetPoint("RIGHT", panel.navBar, "RIGHT", -50, 0)
                else
                    title:SetPoint("LEFT", panel.navBar, "LEFT", 10, 0)
                    title:SetPoint("RIGHT", sb, "LEFT", -6, 0)
                end
            end
        end
    end
    if not cfg.arrow then
        panel:HookScript("OnShow", function() if ns.PlaceDocked then ns.PlaceDocked() end end)
        panel:HookScript("OnHide", function() if ns.PlaceDocked then ns.PlaceDocked() end end)
    end

    local remove = function(i)
        local mode = State()
        if mode then ns.RemoveWithUndo(mode, i) end
    end
    local move = RowAction(ns.MoveStop, function(i, d) ns.Nav.MoveStop(i, d) end)
    rows = {}
    MakeRow = function(i)
        -- each stop is a "pill": a rounded, bordered strip (border color = its state, see Pill)
        local r = CreateFrame("Frame", nil, panel, "BackdropTemplate")
        r:SetHeight(ROW_H - PILL_GAP)
        r:SetPoint("TOPLEFT", PILL_PAD, -top - (i - 1) * ROW_H)
        r:SetPoint("TOPRIGHT", -PILL_PAD, -top - (i - 1) * ROW_H)
        r:SetBackdrop(PILL)
        r.hl = r:CreateTexture(nil, "BACKGROUND", nil, 2)
        r.hl:SetPoint("TOPLEFT", 3, -3)
        r.hl:SetPoint("BOTTOMRIGHT", -3, 3)
        r.hl:SetColorTexture(1, 0.82, 0.1, 0.18)
        r.hl:Hide()
        -- (one compact line: the name, and after it the coordinates of a map point)
        r.label = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.label:SetPoint("TOPLEFT", 8, -2)
        r.label:SetPoint("BOTTOMLEFT", 8, 2)
        r.label:SetJustifyH("LEFT")
        r.label:SetJustifyV("MIDDLE")
        r.label:SetMaxLines(1)
        r.label:SetWordWrap(false)
        r.dist = r:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        r.dist:SetJustifyH("RIGHT")
        r.dist:SetWordWrap(false)
        r.x = CreateFrame("Button", nil, r, "UIPanelCloseButton")
        r.x.navKind = "close"
        r.x:SetSize(14, 14)
        if ns.StyleIcon then ns.StyleIcon(r.x) end
        r.x:SetPoint("RIGHT", -9, 0)
        r.x:SetScript("OnClick", function() remove(r.i) end)
        Tip(r.x, "Remove stop", { "Click: take this stop out of the trip.", "Undo at the bottom of the window puts it back." })
        -- (a done stop put back as the one you're on: sits where the X sits on the other rows)
        r.redo = CreateFrame("Button", nil, r)
        r.redo.navKind = "redo"
        r.redo:SetSize(14, 14)
        if ns.StyleIcon then ns.StyleIcon(r.redo) end
        r.redo:SetPoint("RIGHT", -9, 0)
        r.redo:SetScript("OnClick", function()
            if ns.Nav.Reactivate then ns.Nav.Reactivate(r.i) end
            ns.ShowTripWindow()
        end)
        Tip(r.redo, "Make This Stop Current", { "Click: this stop was not really finished, so make it the stop you are on again.", "The stops after it become pending again." })
        r.redo:Hide()
        r.down = ns.ArrowButton(r, "down", function() move(r.i, 1) end, 14)
        r.down:SetPoint("RIGHT", r.x, "LEFT", -2, 0)
        r.up = ns.ArrowButton(r, "up", function() move(r.i, -1) end, 14)
        r.up:SetPoint("RIGHT", r.down, "LEFT", -2, 0)
        -- (close calls: "Alt: Walk ~4 min" switches the stop to its other plan, and back; see
        -- Navigation.lua Nav.SwitchAlt)
        r.alt = CreateFrame("Button", nil, r, "BackdropTemplate")
        r.alt:SetHeight(14)
        r.alt:SetBackdrop(FLAT_ROW)
        r.alt:SetBackdropColor(0.5, 0.75, 1, 0.12)
        r.alt:SetBackdropBorderColor(0.5, 0.75, 1, 0.55)
        r.alt.text = r.alt:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        r.alt.text:SetPoint("CENTER", 0, 0)
        r.alt.text:SetTextColor(0.75, 0.88, 1)
        r.alt:SetHighlightTexture("Interface\\Buttons\\WHITE8X8", "ADD")
        local ah = r.alt:GetHighlightTexture()
        if ah then ah:SetVertexColor(1, 1, 1, 0.12) end
        r.alt:SetPoint("RIGHT", r.up, "LEFT", -4, 0)
        r.alt:SetScript("OnClick", function()
            if ns.Nav.SwitchAlt then ns.Nav.SwitchAlt(r.i) end
            Refresh()
        end)
        Tip(r.alt, "Other Plan", function()
            local _, list = State()
            local s = list and list[r.i]
            local a = s and s.alt
            if not a then return { "" } end
            if a.kind == "walk" then
                return { "Flying and walking to this stop come out close, so the route flies.",
                    "Click: walk there instead. Click again to fly.",
                    "How close counts: Options > Travel Types, Flights Win Close Calls Within." }
            end
            return { "You picked walking to this stop.", "Click: " .. (a.kind == "fly" and "fly" or "travel") .. " there instead. Click again to walk." }
        end)
        r.alt:Hide()
        -- (the distance and time sit just left of the buttons, and the name stops short of them)
        r.dist:SetPoint("RIGHT", r.up, "LEFT", -4, 0)
        r.label:SetPoint("RIGHT", r.dist, "LEFT", -6, 0)
        -- drag a row up or down to put the stop somewhere else (a plain click does nothing new)
        r:EnableMouse(true)
        r:SetScript("OnMouseDown", function(self, button) if button == "LeftButton" then DragStart(self) end end)
        r:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then DragEnd() end end)
        r:Hide()
        rows[i] = r
        if ns.StyleButtonsIn then pcall(ns.StyleButtonsIn, r) end
        return r
    end
    for i = 1, 10 do MakeRow(i) end
    dropLine = panel:CreateTexture(nil, "OVERLAY")
    dropLine:SetColorTexture(1, 0.82, 0.1, 0.9)
    dropLine:SetHeight(2)
    dropLine:Hide()

    local function Btn(fn)
        local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
        b:SetSize(BTN_W, BTN_H)
        b.navFixed = true
        if ns.StyleButton then ns.StyleButton(b) end
        b:SetScript("OnClick", fn)
        return b
    end
    -- (three buttons of one size, side by side in the middle: Go or Travel Types, Order, Clear)
    b2 = Btn(function()
        local mode, _, _, r = State()
        local manual
        if mode == "plan" then
            if ns.stopsManual then ns.OrderStops() else ns.stopsManual = true end
            manual = ns.stopsManual
        elseif mode == "trip" then
            if r.manual then ns.Nav.OrderRemaining() else r.manual = true end
            manual = r.manual
        else     -- (no stops yet: just the choice)
            ns.stopsManual = not ns.stopsManual
            manual = ns.stopsManual
        end
        if ns.db then ns.db.orderManual = manual and true or false end
        if mode ~= "trip" then ns.stopsManual = manual and true or false end
        ns.ShowTripWindow()
        Refresh()
    end)
    b2:SetPoint("BOTTOMLEFT", 6 + BTN_W + 6, BTN_Y)     -- (the row hugs the left, clear of the resize corner)
    b2:SetText("Order: Manual")
    Tip(b2, "Order", function()
        local mode, _, _, r = State()
        local manual
        if mode == "trip" then manual = r.manual else manual = ns.stopsManual end
        if manual then
            return { "Now: Manual. The stops stay in your order.", "Click: Auto, which puts the stops left to do in the shortest order.",
                "Moving or dragging a stop switches to Manual." }
        end
        return { "Now: Auto. The stops left to do are in the shortest order, and new stops go in where they fit.",
            "Click: Manual, which keeps the stops as they are.", "Moving or dragging a stop switches to Manual." }
    end)
    b1 = Btn(function(self)
        if State() == "plan" then ns.GoStops() elseif ns.ToggleTravelMenu then ns.ToggleTravelMenu(self) end
    end)
    b1:SetPoint("RIGHT", b2, "LEFT", -6, 0)
    Tip(b1, "Go / Travel Types", function()
        if State() == "plan" then
            if #ns.stops == 0 then return { "Add a stop first: double-click the map, or use Search." } end
            return { "Click: start the route through these stops." }
        end
        return { "Click: pick what routes may use (flight paths, boats, zeppelins, the tram, teleports, the Hearthstone, lifts, swimming).",
            "The route you're on is planned again." }
    end)
    b3 = Btn(function()
        if State() == "plan" then ns.ClearStops() return end
        -- (a second click within 4 seconds ends the route, as Remove does in My Places)
        if not clearArmed then
            local mine = {}
            clearArmed = mine
            b3:SetText("Click Again")
            C_Timer.After(4, function() if clearArmed == mine then Disarm() end end)
            return
        end
        Disarm()
        ns.ClearRoute()
    end)
    b3:SetPoint("LEFT", b2, "RIGHT", 6, 0)
    Tip(b3, "Clear", function()
        if State() == "plan" then
            if #ns.stops == 0 then return { "Nothing to clear: no stops are planned." } end
            return { "Click: remove all planned stops." }
        end
        return { "Click twice: end the route and remove the compass and the map pin. The first click asks, the second one within 4 seconds clears it." }
    end)

    -- any change to a running route opens the window again
    for _, name in ipairs({ "Start", "Append", "RemoveStop", "MoveStop", "MoveStopTo", "OrderRemaining", "InsertStop" }) do
        local orig = ns.Nav and ns.Nav[name]
        if type(orig) == "function" then
            ns.Nav[name] = function(...)
                local a, b, c = orig(...)
                closed = false
                return a, b, c
            end
        end
    end

    -- the row under the mouse: lit up here and on the map; a stop with no way there says why
    local hover
    local function Hover()
        local now
        -- (IsVisible: a hidden window, e.g. with the map closed, still answers IsMouseOver)
        if panel:IsVisible() and panel:IsMouseOver() then
            for _, r in ipairs(rows) do
                if r:IsVisible() and r:IsMouseOver() then now = r break end
            end
        end
        if drag and drag.on then return end      -- (while dragging, the dragged row stays lit)
        if now == hover then return end
        if hover then hover.hl:Hide() end
        hover = now
        if not now then
            if ns.HighlightStop then ns.HighlightStop(nil) end
            if GameTooltip:GetOwner() == panel then GameTooltip:Hide() end
            return
        end
        now.hl:Show()
        local _, list = State()
        local st = list and list[now.i]
        if st and ns.HighlightStop then ns.HighlightStop({ mapID = st.mapID, x = st.x, y = st.y, num = shownNum and shownNum[now.i] or (not shownNum and now.i or nil) }) end
        if st and st.unreachable then
            GameTooltip:SetOwner(panel, "ANCHOR_NONE")
            GameTooltip:ClearAllPoints()
            GameTooltip:SetPoint("TOPLEFT", now, "BOTTOMLEFT", 0, -2)
            GameTooltip:SetText("Route unavailable", 1, 0.4, 0.4)
            GameTooltip:AddLine(ns.Nav.NeedsText(st), 1, 1, 1, true)
            GameTooltip:Show()
        elseif GameTooltip:GetOwner() == panel then
            GameTooltip:Hide()
        end
    end
    acc = 0
    panel:SetScript("OnUpdate", function(_, e)
        pcall(DragUpdate)
        pcall(Hover)
        -- (a new line is on its way: the arrows turn, the word beside them)
        if spin.on ~= spin.shown then
            spin.shown = spin.on
            spin.tex:SetShown(spin.on)
            status:SetPoint("LEFT", panel.navFoot, "LEFT", spin.on and 27 or 10, 0)
            if spin.on and ns.AccentFor then spin.tex:SetVertexColor(ns.AccentFor(panel)) end
        end
        if spin.on then spin.tex:SetRotation(-(GetTime() * 4) % (2 * math.pi)) end
        acc = acc + e
        if acc > 0.5 then acc = 0; Refresh() end
    end)
    -- closing the map (or the window) takes its tooltip and highlights with it at once
    panel:HookScript("OnHide", function()
        -- (Escape on the window on its own: it stays closed like the X, until the stops change)
        if not panel.selfHide and ns.IsAlone(panel) and not ns.IsKept(panel) and UIParent:IsShown() then
            closed = true
        end
        -- (the map's window shown on its own goes back onto the map once it's closed, so a later
        -- change to the stops doesn't pop it up on the screen next to the on-screen one)
        if not cfg.arrow and ns.IsAlone(panel) and ns.BackOnMap then
            C_Timer.After(0, function()
                if not panel:IsShown() and ns.IsAlone(panel) then ns.BackOnMap(panel) end
            end)
        end
        -- (an open Travel Types menu that came from this window's button goes with it)
        local tm = _G.OpenMapNavKitTravelMenu
        if tm and tm:IsShown() and tm.anchor and tm.anchor.GetParent and tm.anchor:GetParent() == panel then tm:Hide() end
        if hover then hover.hl:Hide(); hover = nil end
        if ns.HighlightStop then pcall(ns.HighlightStop, nil) end
        if GameTooltip:GetOwner() == panel then GameTooltip:Hide() end
        if drag then pcall(DragEnd) end
    end)
    if cfg.arrow then
        -- (while the map is open: one strata below the map's, so the map and the docked pane cover it)
        local ORDER = { "BACKGROUND", "LOW", "MEDIUM", "HIGH", "DIALOG", "FULLSCREEN", "FULLSCREEN_DIALOG", "TOOLTIP" }
        panel.navUnder = function(mapOpen)
            local strata = "MEDIUM"
            if mapOpen then
                local ms = WorldMapFrame.GetFrameStrata and WorldMapFrame:GetFrameStrata()
                for i, n in ipairs(ORDER) do
                    if n == ms then strata = ORDER[math.max(1, math.min(i - 1, 2))] break end
                end
            end
            panel:SetFrameStrata(strata)
        end
        WorldMapFrame:HookScript("OnShow", function() panel.navUnder(true) end)
        WorldMapFrame:HookScript("OnHide", function() panel.navUnder(false) end)
    end
    WorldMapFrame:HookScript("OnHide", function()
        if GameTooltip:GetOwner() == panel then GameTooltip:Hide() end
        if ns.Nav and ns.Nav.HoverTip then pcall(ns.Nav.HoverTip) end      -- (the map's own "Route unavailable" tip)
    end)
    -- (the window hides itself when there's nothing to show; this keeps it updating while hidden)
    local ticker = CreateFrame("Frame")
    local acc2 = 0
    ticker:SetScript("OnUpdate", function(_, e)
        acc2 = acc2 + e
        if acc2 > 0.5 then acc2 = 0; if not panel:IsShown() then Refresh() end end
    end)
    panel:Hide()
    if cfg.arrow then
        -- (docked: it hangs off the arrow and isn't dragged on its own)
        panel:SetScript("OnDragStart", function(self) if self:IsMovable() then self:StartMoving() end end)
        local stop = panel:GetScript("OnDragStop")
        panel:SetScript("OnDragStop", function(self, ...) if self:IsMovable() and stop then stop(self, ...) end end)
        api.Place()
    end
end

-- the on-screen one: docked on the side of the arrow picked in Options, or on its own where you put it
function api.Place()
    local a = ns.ArrowFrame and ns.ArrowFrame(ns.db and ns.db.tripAlways)
    local dock = ns.db and ns.db.screenTrip == "dock"
    if not panel or (dock and not a) then return end
    api.placed = dock and "dock" or "float"
    panel:ClearAllPoints()
    if dock then
        panel:SetMovable(false)
        local dir = ns.db.arrowTripDir or "down"
        if dir == "up" then panel:SetPoint("BOTTOM", a, "TOP", 0, 4)
        elseif dir == "left" then panel:SetPoint("TOPRIGHT", a, "TOPLEFT", -4, 0)
        elseif dir == "right" then panel:SetPoint("TOPLEFT", a, "TOPRIGHT", 4, 0)
        else panel:SetPoint("TOP", a, "BOTTOM", 0, -4) end
    else
        panel:SetMovable(true)
        local sv = ns.db and ns.db[cfg.key]
        if sv and sv.pos then
            panel:SetPoint(sv.pos[1], UIParent, sv.pos[2], sv.pos[3], sv.pos[4])
        else
            panel:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -220, -220)
        end
    end
end
function api.IsClosed() return closed end
function api.Close() closed = true; if panel then panel:Hide() end end
function api.Panel() return panel end
return api
end

local map = Make({ name = "OpenMapNavKitRoute", key = "routePanel" })
local atArrow = Make({ name = "OpenMapNavKitTripScreen", key = "tripScreen", arrow = true })

function ns.InitRoutePanel()
    map.Init()
    atArrow.Init()
end
function ns.RefreshRoutePanel() map.Refresh(); atArrow.Refresh() end
-- the on-screen Trip window can hide in combat (Options > Windows) and returns when it ends
do
    local f = CreateFrame("Frame")
    f:RegisterEvent("PLAYER_REGEN_DISABLED")
    f:RegisterEvent("PLAYER_REGEN_ENABLED")
    f:SetScript("OnEvent", function(_, ev)
        ns.inCombat = (ev == "PLAYER_REGEN_DISABLED")
        if ns.db and ns.db.tripHideCombat then pcall(atArrow.Refresh) end
    end)
end
-- (re)open the windows: after any change to the stops, or from the round Trip button
function ns.ShowTripWindow() map.Show(); atArrow.Show() end
-- (the docked pane: the map's window even with no stops, and closing it)
function ns.ShowMapTrip() map.Show(true) end
function ns.CloseMapTrip() map.Close() end
-- the map's Trip window on its own, without the world map (the minimap button)
function ns.ShowTripAlone()
    -- (the on-screen one when it's turned on, else the map's window on its own)
    if ns.db and ns.db.screenTrip and not WorldMapFrame:IsShown() then
        if ns.db.screenTrip == "dock" then ns.db.tripOpenAtArrow = true end
        atArrow.Show()
        local p = atArrow.Panel()
        if p and p:IsShown() then return end
    end
    map.ShowAlone()
end
function ns.ToggleTripWindow() map.Toggle() end

-- The Trip key: with the world map open, show or hide the map's Trip window. Else hide whichever Trip
-- window is on the screen, or bring up the one you play with (Options > Windows; if that is Off,
-- the map's window on its own). With no stops it comes up empty.
function ns.KeybindTrip()
    local screen, own = atArrow.Panel(), map.Panel()
    if not (screen and own) then return end
    local function ShowMapOwn()
        if ns.db and ns.db.showRoutePanel == false then ns.db.showRoutePanel = true end
    end
    if WorldMapFrame and WorldMapFrame:IsShown() then
        if not own:IsVisible() then ShowMapOwn(); map.Show(true) elseif not own.navDocked then map.Close() end
        return
    end
    if screen:IsVisible() or own:IsVisible() then
        if screen:IsVisible() then
            -- (docked to the compass: remembered, like its +/- button)
            if ns.db and ns.db.screenTrip == "dock" then ns.db.tripOpenAtArrow = false end
            atArrow.Close()
        end
        if own:IsVisible() then map.Close() end
        return
    end
    if ns.db and ns.db.screenTrip then
        if ns.db.tripHideCombat and (ns.inCombat or InCombatLockdown()) then
            ns.Problem("The Trip window is set to hide in combat (Options > Windows).")
            return
        end
        if ns.db.screenTrip == "dock" then ns.db.tripOpenAtArrow = true end
        atArrow.Show(true)
        if screen:IsVisible() then return end
    end
    ShowMapOwn()
    map.ShowAlone(true)
end
function OpenMapNavKit_ToggleTrip() if ns.KeybindTrip then ns.KeybindTrip() end end
function ns.TripScrollToEnd() map.ScrollToEnd(); atArrow.ScrollToEnd() end

-- Remove a stop and offer Undo in the strip at the bottom of the window.
local function Copy(st)
    return { name = st.name, point = st.point, mapID = st.mapID, x = st.x, y = st.y, area = st.area, below = st.below, npc = st.npc, npcName = st.npcName, quest = st.quest,
        placeLabel = st.placeLabel, levelLabel = st.levelLabel }
end
function ns.RemoveWithUndo(kind, i)
    if kind == "plan" then
        local st = ns.stops[i]
        if not st then return end
        ns.RemoveStop(i)
        undo = { kind = "plan", i = i, st = st, t = GetTime() }
    else
        local r = ns.Nav and ns.Nav.Route()
        local st = r and r.stops[i]
        if not st or st.auto then return end
        local ord = ns.Nav.StopOrdinal(i)
        ns.Nav.RemoveStop(i)
        undo = { kind = "trip", ord = ord, st = Copy(st), t = GetTime() }
    end
    map.AfterRemove()
    atArrow.AfterRemove()
end

-- The on-screen Trip window (Options > Windows): off, docked to the compass (its +/- button opens or
-- closes it, remembered), or on its own. Hidden while the world map is open, unless it's kept on the
-- screen with no trip: then it stays up behind the map.
function ns.HideScreenTrip()
    local how = ns.db and ns.db.screenTrip
    if not how then return true end
    -- (kept on the screen with no trip: opening the map doesn't hide it; it stays behind the map)
    if WorldMapFrame:IsShown() and not ns.db.tripAlways then return true end
    if ns.db.tripHideCombat and (ns.inCombat or InCombatLockdown()) then return true end   -- (Options > Windows)
    if how == "dock" then
        local a = ns.ArrowFrame and ns.ArrowFrame(ns.db.tripAlways)
        local r = ns.Nav and ns.Nav.Route()
        return not (ns.db.tripOpenAtArrow and a and (a:IsShown() or (ns.db.tripAlways and not r)))
    end
    return false
end
function ns.ToggleArrowTrip()
    if not (ns.db and ns.db.screenTrip) then return false end
    if ns.db.screenTrip == "dock" then
        local p = atArrow.Panel()
        ns.db.tripOpenAtArrow = not (p and p:IsShown())
        atArrow.Show()
    else
        local p = atArrow.Panel()
        if p and p:IsShown() then atArrow.Close() else atArrow.Show() end
    end
    return true
end
function ns.TripScreenShown() local p = atArrow.Panel() return p and p:IsShown() end
function ns.PlaceScreenTrip() atArrow.Place(); atArrow.Show() end
