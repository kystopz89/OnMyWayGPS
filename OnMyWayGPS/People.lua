local ADDON, ns = ...

-- The people Search knows without any other add-on: a built-in list (Data\NpcPeople.lua, from the cmangos
-- classic-db) and everyone you have talked to. Whoever you talk to is saved for your whole account in
-- ns.db.metPeople[id] = { n = name, s = title, f = services, k = kinds of trainer or vendor, d = "A" or "H" (their
-- side), p = { map, x, y, map, x, y, ... } (where you stood), t = when }. Where you met someone goes before the
-- built-in spot, and before Questie's. Quests aren't in here: they come from Questie (Data.lua).
local P = {}
ns.People = P

local floor = math.floor

-- services, numbered as in the database
local TALK, QUEST, VENDOR, FLIGHT, TRAINER, SPIRIT, INN, BANK = 1, 2, 4, 8, 16, 32, 128, 256
local GUILD, BATTLE, AUCTION, STABLE, REPAIR = 512, 2048, 4096, 8192, 16384
local MAX, MAX_SPOTS = 3000, 6
local SAME, ALONE = 60, 60          -- yards: a spot of the same spawn; spawns this close count as one

local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end
local function Has(flags, bit1) return floor(flags / bit1) % 2 == 1 end
local function With(flags, bit1) return Has(flags, bit1) and flags or flags + bit1 end
P.Has, P.With = Has, With

----------------------------------------------------------------------
-- The built-in list (read once, the first time someone is looked for)
----------------------------------------------------------------------
local base
local function Base()
    if base then return base end
    base = {}
    for id, flags, side, name, sub, spots in (ns.npcPeople or ""):gmatch("(%d+);(%d+);(%u*);([^;\n]*);([^;\n]*);([^\n]*)") do
        base[tonumber(id)] = { name = name, sub = sub, flags = tonumber(flags), side = side ~= "" and side or nil, at = spots }
    end
    ns.npcPeople = nil
    return base
end
function P.Base(id) return Base()[id] end
function P.Met(id) return ns.db and ns.db.metPeople and ns.db.metPeople[id] or nil end
function P.Name(id)
    if type(id) ~= "number" then return nil end
    local e = P.Met(id)
    if e then return e.n end
    e = Base()[id]
    return e and e.name or nil
end
function P.Ids()
    local out = {}
    for id in pairs(Base()) do out[#out + 1] = id end
    for id in pairs(ns.db and ns.db.metPeople or {}) do
        if not base[id] then out[#out + 1] = id end
    end
    table.sort(out)
    return out
end

-- A spot of the list on its map: a city's own map inside a city, else the zone's.
local CITY = { u = 1458, i = 1455, [1519] = 1453, [1637] = 1454, [1638] = 1456, [1657] = 1457 }
local function ToMap(place, n, w)
    local c = tonumber(place) or 0
    local city = CITY[place]
    if not city and ns.AreaAt then
        local _, zone = ns.AreaAt(c, n, w)
        city = zone and CITY[zone]
    end
    if city and ns.Nav and ns.Nav.MapPos then
        local x, y = ns.Nav.MapPos(city, c, n, w)
        if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then return city, x, y end
    end
    if ns.MapFromWorld then return ns.MapFromWorld(c, n, w) end
end
local function BasePoints(id)
    local e = Base()[id]
    if not e then return {} end
    if e.points then return e.points end
    local pts = {}
    for place, n, w in e.at:gmatch("(%w) (%-?%d+) (%-?%d+)") do
        local m, x, y = ToMap(place, tonumber(n), tonumber(w))
        if m then pts[#pts + 1] = { mapID = m, x = x, y = y } end
    end
    if #pts > 0 then e.points = pts end      -- (none: the maps weren't ready, tried again)
    return pts
end

local function Near(a, b, yards)
    local c, n, w = ns.Nav.World(a.mapID, a.x, a.y)
    local c2, n2, w2 = ns.Nav.World(b.mapID, b.x, b.y)
    return c ~= nil and c == c2 and (n - n2) ^ 2 + (w - w2) ^ 2 <= yards * yards
end
P.Near = Near
-- someone with one place to be (all their spawns in one spot)
local function Alone(pts)
    for i = 2, #pts do
        if not Near(pts[1], pts[i], ALONE) then return false end
    end
    return true
end

function P.MetPoints(id)
    local e, out = P.Met(id), {}
    local p = e and e.p or out
    for i = 1, #p - 2, 3 do out[#out + 1] = { mapID = p[i], x = p[i + 1], y = p[i + 2], met = true } end
    return out
end

-- Where someone is: `pts` (Questie's spots), else the built-in ones; where you met them goes first. Someone with
-- one spot is only where you met them; of many spawns (guards), just the one you met is moved.
function P.Points(id, pts)
    if not pts or #pts == 0 then pts = BasePoints(id) end
    local met = P.MetPoints(id)
    if #met == 0 then return pts end
    if Alone(pts) then return met end
    local out = {}
    for _, q in ipairs(met) do out[#out + 1] = q end
    for _, q in ipairs(pts) do
        local moved = false
        for _, m in ipairs(met) do
            if Near(m, q, SAME) then moved = true break end
        end
        if not moved then out[#out + 1] = q end
    end
    return out
end

----------------------------------------------------------------------
-- Learning whoever you talk to
----------------------------------------------------------------------
-- the kind of trainer from the title ("Journeyman Alchemist"): first fit wins
local TITLES = {
    { "pet trainer", "pet" }, { "portal", "portal" }, { "demon", "demon" }, { "weapon master", "weapon" }, { "riding", "riding" },
    { "alchem", "alchemy" }, { "blacksmith", "blacksmithing" }, { "armorsmith", "blacksmithing" }, { "weaponsmith", "blacksmithing" },
    { "cook", "cooking" }, { "enchant", "enchanting" }, { "engineer", "engineering" }, { "first aid", "firstaid" },
    { "physician", "firstaid" }, { "fish", "fishing" }, { "angler", "fishing" }, { "herbal", "herbalism" },
    { "leatherwork", "leatherworking" }, { "mining", "mining" }, { "miner", "mining" }, { "skinn", "skinning" }, { "tailor", "tailoring" },
    { "druid", "druid" }, { "hunter", "hunter" }, { "mage", "mage" }, { "paladin", "paladin" }, { "priest", "priest" },
    { "rogue", "rogue" }, { "shaman", "shaman" }, { "warlock", "warlock" }, { "warrior", "warrior" },
}
local function TrainerKind(title)
    local t = strlower(title or "")
    for _, k in ipairs(TITLES) do
        if t:find(k[1], 1, true) then return k[2] end
    end
end
-- services that a title gives away before their window is open
local SERVICE_TITLES = {
    ["innkeeper"] = INN, ["banker"] = BANK, ["auctioneer"] = AUCTION, ["stable master"] = STABLE,
    ["flight master"] = FLIGHT, ["gryphon master"] = FLIGHT, ["hippogryph master"] = FLIGHT, ["wind rider master"] = FLIGHT, ["bat handler"] = FLIGHT,
}
-- the pictures beside a conversation's choices (Interface\GossipFrame\...)
local GOSSIP_ICONS = {
    [132050] = BANK, [132051] = BATTLE, [132052] = INN, [132054] = SPIRIT, [132055] = GUILD, [132057] = FLIGHT,
    [132058] = TRAINER, [132060] = VENDOR,
}
-- what the vendor sells: class reagents and poison supplies by id (as Tools\npcs\gen_npc_kinds.py), ammunition and food by kind
local GOODS = {}
for _, i in ipairs({ 17020, 17031, 17032, 17056, 17057, 17058, 17028, 17029, 17033, 21177, 17030, 17034, 17035, 17036, 17037,
    17038, 17021, 17026, 5565, 16583 }) do GOODS[i] = "reagent" end
for _, i in ipairs({ 2928, 2930, 5173, 8923, 8924 }) do GOODS[i] = "poison" end

local function Goods(kinds)
    local count = GetMerchantNumItems and Plain(GetMerchantNumItems()) or 0
    local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    for i = 1, count do
        local id = GetMerchantItemID and Plain(GetMerchantItemID(i))
        if not id and GetMerchantItemLink then
            local link = Plain(GetMerchantItemLink(i))
            id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        end
        if id then
            if GOODS[id] then kinds[GOODS[id]] = true end
            local _, class, sub
            if info then _, _, _, _, _, class, sub = info(id) end
            if class == 6 then kinds.ammo = true elseif class == 0 and sub == 5 then kinds.food = true end
        end
    end
end

-- The title under a name ("Weaponsmith"): only the tooltip has it, as its second line; the level is there when they have none.
local tip
local function Title(unit)
    local text
    if C_TooltipInfo and C_TooltipInfo.GetUnit then
        local info = C_TooltipInfo.GetUnit(unit)
        local line = info and info.lines and info.lines[2]
        text = line and Plain(line.leftText)
    elseif CreateFrame then
        if not tip then
            tip = CreateFrame("GameTooltip", "OnMyWayGPSScanTooltip", nil, "GameTooltipTemplate")
        end
        tip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE")
        tip:ClearLines()
        tip:SetUnit(unit)
        local line = _G.OnMyWayGPSScanTooltipTextLeft2
        text = line and Plain(line:GetText())
        tip:Hide()
    end
    if type(text) ~= "string" then return "" end
    text = strtrim((text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")))
    if text:find("%d") or text:find("??", 1, true) or (LEVEL and text:find(LEVEL, 1, true) == 1)
        or text == PVP or text == FACTION_ALLIANCE or text == FACTION_HORDE then return "" end
    return text
end

-- people a player brought along (Field Repair Bot 74A): not where they are
local CARRIED = { [14337] = true }

local function Unit()
    for _, u in ipairs({ "npc", "questnpc" }) do
        local ok, g = pcall(UnitGUID, u)
        g = ok and Plain(g) or nil
        if g then
            local key = ns.Floors and ns.Floors.GuidKey and ns.Floors.GuidKey(g)
            local id = key and tonumber(key:match("^c(%d+)$"))
            return id and u, id          -- (a quest object or another player: nobody to save)
        end
    end
end

-- Save who the open window is with. `service`: what the window shows they do (nil = just talking).
function P.Learn(service)
    if not (ns.db and ns.Nav and ns.Nav.PlayerPos and ns.Nav.World) then return end
    local unit, id = Unit()
    if not unit or CARRIED[id] then return end
    if UnitPlayerControlled and Plain(UnitPlayerControlled(unit)) then return end
    -- (on a moving ship or in the air nobody stands where you are)
    if (UnitOnTaxi and UnitOnTaxi("player")) or (ns.Aboard and ns.Aboard.Pinned and ns.Aboard.Pinned()) then return end
    local name = Plain(UnitName(unit))
    if type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT then return end
    local m, x, y = ns.Nav.PlayerPos()
    if not m or not ns.Nav.World(m, x, y) then return end       -- (inside a dungeon: no position)

    ns.db.metPeople = ns.db.metPeople or {}
    local all = ns.db.metPeople
    local e = all[id]
    if not e then
        local n = 0
        for _ in pairs(all) do n = n + 1 end
        if n >= MAX then return end
        e = { f = TALK, p = {} }
        all[id] = e
    end
    e.n, e.t = name, time and time() or 0
    local okT, title = pcall(Title, unit)
    if okT and title ~= "" then e.s = title end
    e.s = e.s or (Base()[id] and Base()[id].sub) or ""

    if service then e.f = With(e.f, service) end
    local byTitle = SERVICE_TITLES[strlower(e.s)]
    if byTitle then e.f = With(e.f, byTitle) end
    if not service and C_GossipInfo and C_GossipInfo.GetOptions then
        local ok, options = pcall(C_GossipInfo.GetOptions)
        for _, o in ipairs(ok and type(options) == "table" and options or {}) do
            local what = GOSSIP_ICONS[Plain(o.icon) or 0]
            if what then e.f = With(e.f, what) end
        end
    end
    local kinds = e.k or {}
    if service == VENDOR then
        if CanMerchantRepair and Plain(CanMerchantRepair()) then e.f = With(e.f, REPAIR) end
        pcall(Goods, kinds)
    end
    if Has(e.f, TRAINER) then
        local k = TrainerKind(e.s)
        if k then kinds[k] = true end
        local side = UnitFactionGroup and Plain(UnitFactionGroup(unit))
        e.d = (side == "Alliance" and "A") or (side == "Horde" and "H") or nil
    end
    if Has(e.f, GUILD) then kinds.guild = true end
    e.k = next(kinds) and kinds or nil

    -- where: someone with one place to be has only the newest spot; else one spot for each spawn met
    local here = { mapID = m, x = floor(x * 1e5 + 0.5) / 1e5, y = floor(y * 1e5 + 0.5) / 1e5 }
    local p = e.p
    local pts = ns.Data and ns.Data.KnownPoints and ns.Data.KnownPoints(id) or BasePoints(id)
    if #pts > 0 and Alone(pts) then
        p = {}
    else
        for i = #p - 2, 1, -3 do
            if Near(here, { mapID = p[i], x = p[i + 1], y = p[i + 2] }, SAME) then
                table.remove(p, i) table.remove(p, i) table.remove(p, i)
            end
        end
    end
    p[#p + 1], p[#p + 2], p[#p + 3] = here.mapID, here.x, here.y
    while #p > MAX_SPOTS * 3 do
        table.remove(p, 1) table.remove(p, 1) table.remove(p, 1)
    end
    e.p = p
    if ns.Data and ns.Data.PersonMet then ns.Data.PersonMet(id) end
end

do
    local EVENTS = {
        GOSSIP_SHOW = 0, QUEST_GREETING = QUEST, QUEST_DETAIL = QUEST, QUEST_PROGRESS = QUEST, QUEST_COMPLETE = QUEST,
        MERCHANT_SHOW = VENDOR, TRAINER_SHOW = TRAINER, TAXIMAP_OPENED = FLIGHT, BANKFRAME_OPENED = BANK,
        AUCTION_HOUSE_SHOW = AUCTION, PET_STABLE_SHOW = STABLE, BATTLEFIELDS_SHOW = BATTLE, CONFIRM_BINDER = INN,
        CONFIRM_XP_LOSS = SPIRIT, GUILD_REGISTRAR_SHOW = GUILD, PETITION_VENDOR_SHOW = GUILD,
    }
    local f = CreateFrame("Frame")
    for ev in pairs(EVENTS) do pcall(f.RegisterEvent, f, ev) end
    f:SetScript("OnEvent", function(_, ev)
        local what = EVENTS[ev]
        if not what then return end
        local ok, err = pcall(P.Learn, what ~= 0 and what or nil)
        if not ok and ns.LogError then ns.LogError("people met", err) end
    end)
end
