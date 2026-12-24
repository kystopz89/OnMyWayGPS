local ADDON, ns = ...

-- The Hearthstone: where it takes you (your bound inn) and whether you can use it now.
-- The inn's position is learned from you: when you bind, when you arrive by hearth, or by hand.
local H = {}
ns.Hearth = H

local ITEM, SPELL = 6948, 8690

-- Other items and toys that take you to your bound inn, tried after the Hearthstone. Most only
-- exist in later versions of the game; whichever of them you don't have are simply never found.
-- (Garrison and other "go somewhere else" stones are left out on purpose.)
local EXTRA = {
    { 54452, "Ethereal Portal" },
    { 64488, "The Innkeeper's Daughter" },
    { 93672, "Dark Portal" },
    { 162973, "Greatfather Winter's Hearthstone" },
    { 163045, "Headless Horseman's Hearthstone" },
    { 165669, "Lunar Elder's Hearthstone" },
    { 165670, "Peddlefeet's Lovely Hearthstone" },
    { 165802, "Noble Gardener's Hearthstone" },
    { 166746, "Fire Eater's Hearthstone" },
    { 166747, "Brewfest Reveler's Hearthstone" },
}
H.EXTRA = EXTRA

function H.Enabled() return not (ns.db and ns.db.useHearth == false) end
function H.UseItems() return not (ns.db and ns.db.hearthItems == false) end

-- Wait for a Hearthstone that is nearly ready (minutes; 0 = don't wait).
H.WAITS = { 0, 2, 5, 10 }
function H.WaitMinutes() return (ns.db and tonumber(ns.db.hearthWait)) or 0 end

-- (the game may also show the short cooldown every spell starts on an item: not the item's own)
local SHORT_CD = 5
local function ItemCooldown(id)
    local start, dur
    if C_Item and C_Item.GetItemCooldown then
        start, dur = C_Item.GetItemCooldown(id)
    elseif C_Container and C_Container.GetItemCooldown then
        start, dur = C_Container.GetItemCooldown(id)
    elseif GetItemCooldown then
        start, dur = GetItemCooldown(id)
    end
    if start and start > 0 and dur and dur > SHORT_CD then return math.max(0, start + dur - GetTime()) end
    return 0
end

local function Have(id)
    local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id)) or (GetItemCount and GetItemCount(id)) or 0
    if n > 0 then return true end
    return PlayerHasToy and PlayerHasToy(id) or false
end

-- What you own that takes you to your inn: { id, name, cd } sorted by the shortest wait first.
function H.Owned()
    local list = {}
    if Have(ITEM) then list[#list + 1] = { id = ITEM, name = "Hearthstone", cd = ItemCooldown(ITEM) } end
    if H.UseItems() then
        for _, e in ipairs(EXTRA) do
            if Have(e[1]) then list[#list + 1] = { id = e[1], name = e[2], cd = ItemCooldown(e[1]) } end
        end
    end
    table.sort(list, function(a, b) if a.cd ~= b.cd then return a.cd < b.cd end return a.id == ITEM and b.id ~= ITEM end)
    return list
end

function H.Best() return H.Owned()[1] end
-- The name to show on the arrow ("Hearthstone", or the toy you'd use)
function H.ItemName() local b = H.Best() return b and b.name or "Hearthstone" end

function H.Cooldown()
    local b = H.Best()
    return b and b.cd or 0
end

-- true when a way to your inn can be used now (or soon enough to wait for, per Options).
-- Returns ok, why, seconds to wait.
function H.Available()
    local b = H.Best()
    if not b then return false, "no Hearthstone in your bags" end
    local cd = b.cd
    if cd > 0 then
        if cd <= H.WaitMinutes() * 60 then return true, nil, cd end
        return false, ("Hearthstone is on cooldown (%d min)"):format(math.ceil(cd / 60))
    end
    return true
end

-- Did one of those items just go on cooldown? (a toy's own spell is unknown to us, so we ask the items)
function H.JustUsed()
    local now = GetTime()
    local function Fresh(id)
        local start, dur
        if C_Item and C_Item.GetItemCooldown then start, dur = C_Item.GetItemCooldown(id)
        elseif C_Container and C_Container.GetItemCooldown then start, dur = C_Container.GetItemCooldown(id)
        elseif GetItemCooldown then start, dur = GetItemCooldown(id) end
        return start and start > 0 and dur and dur > SHORT_CD and now - start < 3
    end
    if Fresh(ITEM) then return true end
    if H.UseItems() then
        for _, e in ipairs(EXTRA) do if Fresh(e[1]) then return true end end
    end
    return false
end

local function Bind() return GetBindLocation and GetBindLocation() or nil end

local function Store(name, mapID, x, y, src)
    if not ns.db then return end
    ns.db.hearth = { bind = Bind(), name = name or Bind() or "your inn", mapID = mapID, x = x, y = y, src = src }
end

function H.SetHere(src)
    local pm, px, py = ns.Nav.PlayerPos()
    if not pm then return false end
    Store(Bind() and (Bind() .. " inn") or "your inn", pm, px, py, src or "here")
    return true
end

-- From the quest database (when there is one): an innkeeper in the subzone you're bound to, when there's exactly one.
function H.AutoDetect(verbose)
    local bind = Bind()
    if not bind or H.detecting or not ns.Data or not QuestieLoader then return end
    H.detecting = true
    ns.Data.BuildNpcIndex(function()
        H.detecting = false
        local cands = ns.Data.InnCandidates(bind)
        if #cands == 1 then
            local pts = ns.Data.NPCPoints(cands[1].id)
            local t = ns.Dest.Nearest(pts)
            if t then
                Store(cands[1].name .. " (" .. bind .. ")", t.mapID, t.x, t.y, "auto")
                if verbose then ns.Print("Found your hearth inn: " .. cands[1].name .. ".") end
                return
            end
        end
        if verbose then
            ns.Problem((#cands > 1 and "Several inns match your Hearthstone location. " or "Couldn't tell where your hearth inn is. ")
                .. "Use your Hearthstone once (I learn it), or stand in your inn and type /omw hearth here.")
        end
    end, function()
        H.detecting = false
    end)
end

-- The saved inn. One picked by hand in Search (a button NavKit no longer has) could be any inn,
-- not the one you're bound to, so it's forgotten.
local function Saved()
    local h = ns.db and ns.db.hearth
    if h and h.src == "picked" then
        ns.db.hearth = nil
        return nil
    end
    return h
end

function H.Inn()
    local h = Saved()
    local bind = Bind()
    if h and (not h.bind or h.bind == bind) then return h end
    H.AutoDetect(false)
    return nil, "I don't know where your hearth inn is yet (use your Hearthstone once)"
end

-- After the stone is used: wait for the jump, then remember where you landed.
local watch
local function StartWatch()
    local pm, px, py = ns.Nav.PlayerPos()
    local sc, sn, sw
    if pm then sc, sn, sw = C_Map.GetWorldPosFromMapPos(pm, CreateVector2D(px, py)) end
    if watch then watch:Cancel() end
    local waited = 0
    watch = C_Timer.NewTicker(1, function(t)
        waited = waited + 1
        local m, x, y = ns.Nav.PlayerPos()
        local moved = false
        if m and sc then
            local c, wp = C_Map.GetWorldPosFromMapPos(m, CreateVector2D(x, y))
            if c and wp then
                moved = (c ~= sc) or (math.abs(wp.x - sn.x) + math.abs(wp.y - sn.y) > 300)
            end
        end
        if moved then
            t:Cancel()
            watch = nil
            C_Timer.After(2, function() H.SetHere("learned") end)
        elseif waited >= 45 then
            t:Cancel()
            watch = nil
        end
    end, 45)
end

function H.Command(rest)
    rest = strlower(strtrim(rest or ""))
    if rest == "on" then ns.Nav.SetHearth(true)
    elseif rest == "off" then ns.Nav.SetHearth(false)
    elseif rest == "here" then
        ns.Print(H.SetHere("here") and "Saved your position as your hearth inn." or "Couldn't read your position.")
    elseif rest == "clear" then
        if ns.db then ns.db.hearth = nil end
        ns.Print("Forgot your hearth inn.")
    elseif rest == "detect" then H.AutoDetect(true)
    else
        local inn = ns.db and ns.db.hearth
        ns.Print("Hearthstone in routes:", H.Enabled() and "on" or "off", " bound to:", tostring(Bind()))
        ns.Print("Hearth inn:", inn and (inn.name .. " (" .. tostring(inn.src) .. ")") or "unknown", " usable:", tostring((H.Available())))
        ns.Print("/omw hearth on | off | here (you're standing in your inn) | clear | detect")
    end
end

-- Standing in the place you're bound to (the subzone is named like the bind location): that's your inn.
local function LearnIfInInn()
    local bind, sub = Bind(), GetSubZoneText and GetSubZoneText()
    if not bind or bind == "" or sub ~= bind then return end
    local pm, px, py = ns.Nav.PlayerPos()
    if not pm then return end
    local h = ns.db and ns.db.hearth
    if h and h.bind == bind and h.mapID == pm then
        local d = ns.Nav.Dist({ mapID = pm, x = px, y = py }, h)
        if d and d < 30 then return end
    end
    H.SetHere("inn")
end

function ns.InitHearth()
    local g = CreateFrame("Frame")
    for _, ev in ipairs({ "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "PLAYER_ENTERING_WORLD", "HEARTHSTONE_BOUND" }) do
        pcall(g.RegisterEvent, g, ev)
    end
    g:SetScript("OnEvent", function() C_Timer.After(1.5, LearnIfInInn) end)
    local f = CreateFrame("Frame")
    f:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
    f:SetScript("OnEvent", function(_, _, unit, _, spellID)
        if unit == "player" and (spellID == SPELL or H.JustUsed()) then StartWatch() end
    end)
    pcall(function()
        hooksecurefunc("ConfirmBinder", function() C_Timer.After(3, function() H.SetHere("bound") end) end)
    end)
    Saved()
    C_Timer.After(8, function()
        local h = Saved()
        if H.Enabled() and not (h and (not h.bind or h.bind == Bind())) then H.AutoDetect(false) end
    end)
end
