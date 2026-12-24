local ADDON, ns = ...

-- Everything that touches Questie lives here, so a Questie change only breaks
-- this file. Questie is optional: without it Search has the people of People.lua (a built-in list and
-- whoever you've talked to), and the rest of the add-on uses the game's own quest data. Questie's internals differ between versions, so each call tries
-- both the dot and the colon calling style and every access is guarded.
local Data = {}
ns.Data = Data

local function Import(name)
    if not QuestieLoader then return nil end
    local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
    if ok and type(mod) == "table" then return mod end
end

local function Call(mod, fname, ...)
    local f = mod and mod[fname]
    if type(f) ~= "function" then return nil end
    local ok, r = pcall(f, ...)
    if ok and r ~= nil then return r end
    ok, r = pcall(f, mod, ...)
    if ok then return r end
end

-- Search's quests come from Questie. Without it: what to do about that (one line for the window, one for a
-- tooltip); nil when it's there.
function Data.NeedsQuestie()
    if QuestieLoader then return nil end
    local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
    local ok, name, _, _, _, why = pcall(function() return info("Questie") end)
    if ok and name ~= nil and why ~= "MISSING" then
        return "Quests need the Questie addon turned on.",
            "Questie is installed but turned off. Turn it on in the AddOns list, then /reload."
    end
    return "Quests need the free Questie addon (CurseForge).",
        "Install the free Questie addon from CurseForge to search for these."
end
-- the kinds that don't work without it (Data.CATS and Data.GROUPS)
Data.QUESTIE = { quest = true, log = true }
local STILL = "Questie is still loading. Reopen this in a moment."
-- Questie is there, but its quests can't be read yet
function Data.Waiting() return QuestieLoader and not Data.Index() and STILL or nil end

----------------------------------------------------------------------
-- Quest name index (built once, in small slices so the game doesn't hitch)
----------------------------------------------------------------------
local index, building
local pending = {}

local function QuestName(db, id)
    local name = Call(db, "QueryQuestSingle", id, "name")
    if type(name) ~= "string" then
        local q = Call(db, "GetQuest", id)
        name = q and q.name
    end
    return type(name) == "string" and name or nil
end

function Data.Index() return index end

function Data.BuildIndex(onDone, onFail)
    if index then onDone() return end
    local db = Import("QuestieDB")
    local ptrs = db and (db.QuestPointers or db.questPointers or db.questData)
    if type(ptrs) ~= "table" or next(ptrs) == nil then
        if onFail then
            onFail(Data.NeedsQuestie() or STILL)
        end
        return
    end
    pending[#pending + 1] = onDone
    if building then return end
    building = true

    local ids = {}
    for id in pairs(ptrs) do
        if type(id) == "number" then ids[#ids + 1] = id end
    end
    table.sort(ids)

    local list, pos = {}, 1
    local function step()
        local last = math.min(pos + 399, #ids)
        for i = pos, last do
            local name = QuestName(db, ids[i])
            if name and name ~= "" then
                list[#list + 1] = { kind = "quest", id = ids[i], name = name, lname = strlower(name),
                    text = strlower(name), cats = { quest = true }, tag = "Quest", sub = "" }
            end
        end
        pos = last + 1
        if pos <= #ids then
            C_Timer.After(0, step)
        else
            table.sort(list, function(a, b) return a.lname < b.lname end)
            index, building = list, false
            local callbacks = pending
            pending = {}
            for _, cb in ipairs(callbacks) do cb() end
        end
    end
    step()
end

----------------------------------------------------------------------
-- Locations
----------------------------------------------------------------------
local mapCache = {}
local function AreaToMap(areaId)
    if mapCache[areaId] ~= nil then return mapCache[areaId] or nil end
    local zdb = Import("ZoneDB")
    local result
    local f = zdb and zdb.GetUiMapIdByAreaId
    if type(f) == "function" then
        local ok, r = pcall(f, zdb, areaId)
        if ok and type(r) == "number" then
            result = r
        else
            ok, r = pcall(f, areaId)
            if ok and type(r) == "number" then result = r end
        end
    end
    mapCache[areaId] = result or false
    return result
end

local function SpawnsToPoints(spawns)
    local pts = {}
    if type(spawns) ~= "table" then return pts end
    for areaId, list in pairs(spawns) do
        local mapID = AreaToMap(areaId)
        if mapID and type(list) == "table" then
            for _, xy in ipairs(list) do
                local x, y = xy[1], xy[2]
                if type(x) == "number" and type(y) == "number" and x >= 0 and y >= 0 then
                    pts[#pts + 1] = { mapID = mapID, x = x / 100, y = y / 100 }
                end
            end
        end
    end
    return pts
end

local function Resolve(db, refs)
    local out = {}
    for _, ref in ipairs(refs) do
        local ent = Call(db, ref.kind == "npc" and "GetNPC" or "GetObject", ref.id)
        if type(ent) == "table" then
            local points = SpawnsToPoints(ent.spawns)
            if #points > 0 then
                out[#out + 1] = { name = ent.name or "?", points = points, npc = ref.kind == "npc" and ref.id or (ref.id and ("o" .. ref.id)) or nil }
            end
        end
    end
    return out
end

local function AddIds(dst, kind, list)
    if type(list) == "table" then
        for _, id in ipairs(list) do dst[#dst + 1] = { kind = kind, id = id } end
    end
end

-- Returns { name, level, starters = {{name, points}}, finishers = {...} } or nil.
function Data.QuestInfo(questId)
    local db = Import("QuestieDB")
    local q = Call(db, "GetQuest", questId)
    if type(q) ~= "table" then return nil end

    local starters, finishers = {}, {}
    local s = q.Starts
    if type(s) == "table" then
        AddIds(starters, "npc", s.NPC)
        AddIds(starters, "object", s.GameObject)
    end
    local sb = q.startedBy
    if type(sb) == "table" then
        AddIds(starters, "npc", sb[1])
        AddIds(starters, "object", sb[2])
    end
    local fin = q.Finisher
    if type(fin) == "table" and fin.Id then
        local kind = (fin.Type == "object" or fin.Type == "gameobject") and "object" or "npc"
        AddIds(finishers, kind, { fin.Id })
    end
    local fb = q.finishedBy
    if type(fb) == "table" then
        AddIds(finishers, "npc", fb[1])
        AddIds(finishers, "object", fb[2])
    end

    return {
        name = q.name,
        level = q.questLevel or q.level,
        starters = Resolve(db, starters),
        finishers = Resolve(db, finishers),
    }
end

----------------------------------------------------------------------
-- /omw probe: shows what this Questie install actually exposes
----------------------------------------------------------------------
local function Short(v, depth)
    depth = depth or 0
    if type(v) ~= "table" then return tostring(v) end
    if depth >= 2 then return "{...}" end
    local parts, n = {}, 0
    for k, val in pairs(v) do
        n = n + 1
        if n > 8 then
            parts[#parts + 1] = "..."
            break
        end
        parts[#parts + 1] = tostring(k) .. "=" .. Short(val, depth + 1)
    end
    return "{" .. table.concat(parts, ", ") .. "}"
end

local function ListModule(label, mod)
    if not mod then
        ns.Print(label .. ": not found")
        return
    end
    local names = {}
    for k, v in pairs(mod) do
        names[#names + 1] = tostring(k) .. (type(v) == "table" and "*" or "")
    end
    table.sort(names)
    ns.Print(label .. " has " .. #names .. " entries (* = table):")
    local line = {}
    for i, n in ipairs(names) do
        line[#line + 1] = n
        if #line == 6 or i == #names then
            print("  " .. table.concat(line, ", "))
            line = {}
        end
    end
end

function Data.Probe(arg)
    arg = strlower(strtrim(arg or ""))
    local db = Import("QuestieDB")
    local id = arg:match("^quest%s+(%d+)$")
    if id then
        local q = Call(db, "GetQuest", tonumber(id))
        if type(q) ~= "table" then
            ns.Print("GetQuest returned nothing for " .. id)
            return
        end
        ns.Print("Quest " .. id .. ": " .. tostring(q.name))
        for _, key in ipairs({ "Starts", "startedBy", "Finisher", "finishedBy", "questLevel", "level" }) do
            print("  " .. key .. " = " .. Short(q[key]))
        end
        return
    end
    ListModule("QuestieDB", db)
    ListModule("ZoneDB", Import("ZoneDB"))
    local ptrs = db and (db.QuestPointers or db.questPointers or db.questData)
    if type(ptrs) == "table" then
        local n = 0
        for _ in pairs(ptrs) do n = n + 1 end
        ns.Print("Quest pointer table has " .. n .. " entries.")
    else
        ns.Print("No quest pointer table found.")
    end
    ns.Print("Try: /omw probe quest 1  (shows how one quest is stored)")
end

----------------------------------------------------------------------
-- Services (vendors, trainers, flight masters ...), places, combined search
----------------------------------------------------------------------
local band = bit.band
-- The NPC flag bits. The quest database numbers them differently from one game version to the next
-- (retail: flight master 8192, stable master 4194304; Classic and Forever: flight master 8, stable
-- master 8192), so they are read from the database's own table (`Enum.npcFlags`) when it is there, and
-- these retail numbers are only the fallback. Kinds the database doesn't separate (class and
-- profession trainers, food, ammo, poison and reagent vendors on Classic) come out as 0: no bits.
local F = {
    TRAINER = 16, CLASS = 32, PROF = 64, VENDOR = 128, AMMO = 256, FOOD = 512, POISON = 1024,
    REAGENT = 2048, REPAIR = 4096, FLIGHT = 8192, SPIRIT = 16384, INN = 65536, BANK = 131072,
    BATTLE = 1048576, AH = 2097152, STABLE = 4194304, GOSSIP = 1, QUEST = 2,
}
local VENDOR_MASK, TRAINER_MASK, SERVICE_MASK

-- Kinds of trainer and vendor (Data\NpcKinds.lua, from the NPC database: the quest database's flags
-- don't tell them apart on this client). { kind, one-line search words, menu label }
local CLASS_KINDS = {
    { "druid", "druid trainer", "Druid Trainers" }, { "hunter", "hunter trainer", "Hunter Trainers" },
    { "mage", "mage trainer", "Mage Trainers" }, { "paladin", "paladin trainer", "Paladin Trainers" },
    { "priest", "priest trainer", "Priest Trainers" }, { "rogue", "rogue trainer", "Rogue Trainers" },
    { "shaman", "shaman trainer", "Shaman Trainers" }, { "warlock", "warlock trainer", "Warlock Trainers" },
    { "warrior", "warrior trainer", "Warrior Trainers" },
}
local CLASS_EXTRA = {
    { "pet", "pet trainer", "Pet Trainers (Hunter)" }, { "portal", "portal trainer", "Portal Trainers (Mage)" },
    { "demon", "demon trainer", "Demon Trainers (Warlock)" },
}
local PROF_KINDS = {
    { "alchemy", "alchemy trainer", "Alchemy Trainers" }, { "blacksmithing", "blacksmithing trainer", "Blacksmithing Trainers" },
    { "cooking", "cooking trainer", "Cooking Trainers" }, { "enchanting", "enchanting trainer", "Enchanting Trainers" },
    { "engineering", "engineering trainer", "Engineering Trainers" }, { "firstaid", "first aid trainer", "First Aid Trainers" },
    { "fishing", "fishing trainer", "Fishing Trainers" }, { "herbalism", "herbalism trainer", "Herbalism Trainers" },
    { "leatherworking", "leatherworking trainer", "Leatherworking Trainers" }, { "mining", "mining trainer", "Mining Trainers" },
    { "skinning", "skinning trainer", "Skinning Trainers" }, { "tailoring", "tailoring trainer", "Tailoring Trainers" },
}
local OTHER_KINDS = {
    { "weapon", "weapon master" }, { "riding", "riding trainer" }, { "food", "food and drink vendor" },
    { "reagent", "reagent vendor" }, { "ammo", "ammunition vendor" }, { "poison", "poison vendor" },
    { "guild", "guild master" },
}
local KIND_WORDS = {}
for _, list in ipairs({ CLASS_KINDS, CLASS_EXTRA, PROF_KINDS, OTHER_KINDS }) do
    for _, k in ipairs(list) do KIND_WORDS[k[1]] = k[2] end
end

-- (`short`: the label on its button in the list of kinds, where the heading already says "Trainers")
local function SubGroups(allLabel, main, extra)
    local all, out = {}, {}
    for _, k in ipairs(main) do all[#all + 1] = k[1] end
    out[1] = { key = "all", label = allLabel, kinds = all }
    for _, list in ipairs({ main, extra }) do
        for _, k in ipairs(list) do
            out[#out + 1] = { key = k[1], label = k[3], short = (k[3]:gsub(" Trainers", "")), kinds = { k[1] } }
        end
    end
    return out, all
end
local classSub, classAll = SubGroups("All Class Trainers", CLASS_KINDS, CLASS_EXTRA)
local profSub, profAll = SubGroups("All Profession Trainers", PROF_KINDS)
-- which kinds are trainers (for hiding the other faction's)
local TRAINER_KINDS = { weapon = true, riding = true }
for _, list in ipairs({ CLASS_KINDS, CLASS_EXTRA, PROF_KINDS }) do
    for _, k in ipairs(list) do TRAINER_KINDS[k[1]] = true end
end
local function IsTrainer(flags, kinds)
    if F.TRAINER ~= 0 and band(flags, F.TRAINER) ~= 0 then return true end
    for k in pairs(kinds or {}) do
        if TRAINER_KINDS[k] then return true end
    end
    return false
end
-- A trainer who only serves the other faction, left out of Search unless Options > General shows them.
-- (e.side is the quest database's "A", "H", "AH" or nothing; nothing = anyone's.)
local function OtherFaction(e)
    if not (e.trainer and (e.side == "A" or e.side == "H")) then return false end
    if ns.db and ns.db.showOtherTrainers then return false end
    local mine = UnitFactionGroup and UnitFactionGroup("player")
    return (e.side == "A" and mine == "Horde") or (e.side == "H" and mine == "Alliance")
end

-- Browse menu groups (`kinds` picks NPCs by kind; `bits` names service flags, summed into a mask;
-- `sub` opens a second list of groups).
Data.GROUPS = {
    { key = "log", label = "Quests in Your Log" },
    { key = "inn", label = "Innkeepers", bits = { "INN" } },
    { key = "flight", label = "Flight Masters", bits = { "FLIGHT" } },
    { key = "vendor", label = "Vendors (All)", bits = { "VENDOR", "AMMO", "FOOD", "POISON", "REAGENT", "REPAIR" } },
    { key = "repair", label = "Repair Vendors", bits = { "REPAIR" } },
    { key = "food", label = "Food and Drink Vendors", bits = { "FOOD" }, kinds = { "food" } },
    { key = "reagent", label = "Reagent Vendors", bits = { "REAGENT" }, kinds = { "reagent" } },
    { key = "ammo", label = "Ammunition Vendors", bits = { "AMMO" }, kinds = { "ammo" } },
    { key = "poison", label = "Poison Vendors", bits = { "POISON" }, kinds = { "poison" } },
    { key = "class", label = "Class Trainers", kinds = classAll, sub = classSub },
    { key = "prof", label = "Profession Trainers", kinds = profAll, sub = profSub },
    { key = "weapon", label = "Weapon Masters", kinds = { "weapon" } },
    { key = "riding", label = "Riding Trainers", kinds = { "riding" } },
    { key = "bank", label = "Banks", bits = { "BANK" } },
    { key = "ah", label = "Auction Houses", bits = { "AH" } },
    { key = "stable", label = "Stable Masters", bits = { "STABLE" } },
    { key = "guild", label = "Guild Masters", kinds = { "guild" } },
    { key = "battle", label = "Battlemasters", bits = { "BATTLE" } },
    { key = "spirit", label = "Spirit Healers", bits = { "SPIRIT" } },
    { key = "dungeons", label = "Dungeons and Raids" },
}

local kindOf
local function KindsOf(id)
    if not kindOf then
        kindOf = {}
        for k, ids in pairs(ns.npcKinds or {}) do
            for n in ids:gmatch("%d+") do
                n = tonumber(n)
                kindOf[n] = kindOf[n] or {}
                kindOf[n][k] = true
            end
        end
    end
    return kindOf[id]
end
-- a trainer the data doesn't have (new in this game): its kind from its title ("Mage Trainer")
local function KindFromTitle(title)
    local t = strlower(title)
    for k, words in pairs(KIND_WORDS) do
        if t == words then return { [k] = true } end
    end
end

local function Masks()
    VENDOR_MASK = F.VENDOR + F.AMMO + F.FOOD + F.POISON + F.REAGENT + F.REPAIR
    TRAINER_MASK = F.TRAINER + F.CLASS + F.PROF
    SERVICE_MASK = VENDOR_MASK + TRAINER_MASK + F.FLIGHT + F.SPIRIT + F.INN + F.BANK + F.BATTLE + F.AH + F.STABLE
    for _, g in ipairs(Data.GROUPS) do
        if g.bits then
            g.mask = 0
            for _, b in ipairs(g.bits) do g.mask = g.mask + F[b] end
        end
    end
end
Masks()

local flagsRead
local function ReadFlags()
    if flagsRead then return end
    local db = Import("QuestieDB")
    local en = db and db.npcFlags
    if type(en) ~= "table" then
        local lib = _G.LibQuestieDB
        en = lib and lib.Enum and lib.Enum.npcFlags
    end
    if type(en) ~= "table" or type(en.FLIGHT_MASTER) ~= "number" then return end    -- (not loaded yet: try again later)
    flagsRead = true
    local function n(k) return type(en[k]) == "number" and en[k] or 0 end
    F.GOSSIP, F.QUEST = n("GOSSIP"), n("QUEST_GIVER")
    F.VENDOR, F.TRAINER = n("VENDOR"), n("TRAINER")
    F.FLIGHT, F.SPIRIT, F.INN, F.BANK = n("FLIGHT_MASTER"), n("SPIRIT_HEALER"), n("INNKEEPER"), n("BANKER")
    F.BATTLE, F.AH, F.STABLE, F.REPAIR = n("BATTLEMASTER"), n("AUCTIONEER"), n("STABLEMASTER"), n("REPAIR")
    -- (only the retail numbering tells these apart)
    F.CLASS, F.PROF = n("CLASS_TRAINER"), n("PROFESSION_TRAINER")
    F.AMMO, F.FOOD, F.POISON, F.REAGENT = n("VENDOR_AMMO"), n("VENDOR_FOOD"), n("VENDOR_POISON"), n("VENDOR_REAGENT")
    Masks()
end

-- (in alphabetical order, as the Filters panel shows them)
Data.CATS = {
    { key = "bank", label = "Banks and Auctions" },
    { key = "dungeon", label = "Dungeons and Raids" },
    { key = "flight", label = "Flight Masters" },
    { key = "inn", label = "Innkeepers" },
    { key = "myplace", label = "My Places" },
    { key = "people", label = "Other People" },
    { key = "service", label = "Other Services" },
    { key = "zone", label = "Places" },
    { key = "quest", label = "Quests" },
    { key = "stable", label = "Stable Masters" },
    { key = "trainer", label = "Trainers" },
    { key = "vendor", label = "Vendors" },
}

local function FlagInfo(flags)
    local cats, tags = {}, {}
    local function add(cat, tag) cats[cat] = true; tags[#tags + 1] = tag end
    local function has(bits) return bits ~= 0 and band(flags, bits) ~= 0 end
    if has(VENDOR_MASK) then add("vendor", has(F.REPAIR) and "Vendor, repair" or "Vendor") end
    if has(TRAINER_MASK) then add("trainer", "Trainer") end
    if has(F.FLIGHT) then add("flight", "Flight master") end
    if has(F.INN) then add("inn", "Innkeeper") end
    if has(F.BANK) then add("bank", "Banker") end
    if has(F.AH) then add("bank", "Auctioneer") end
    if has(F.STABLE) then add("stable", "Stable master") end
    if has(F.BATTLE) then add("service", "Battlemaster") end
    if has(F.SPIRIT) then add("service", "Spirit healer") end
    -- (everyone else worth finding: quest givers, city leaders, people who talk to you)
    if not next(cats) then add("people", has(F.QUEST) and "Quest giver" or "Person") end
    return cats, table.concat(tags, ", ")
end

local function NpcField(db, id, key)
    local v = Call(db, "QueryNPCSingle", id, key)
    if v ~= nil then return v end
    local n = Call(db, "GetNPC", id)
    return type(n) == "table" and n[key] or nil
end

-- The zone or city an NPC is in ("Undercity", "Orgrimmar"...), from Questie's zone, else its first spawn.
local placeNames = {}
local function PlaceOf(db, id)
    local m
    local z = NpcField(db, id, "zoneID")
    if type(z) == "number" and z > 0 then m = AreaToMap(z) end
    if not m then
        local sp = NpcField(db, id, "spawns")
        if type(sp) == "table" then
            for areaId in pairs(sp) do
                m = AreaToMap(areaId)
                if m then break end
            end
        end
    end
    if not m then return "" end
    if placeNames[m] == nil then
        local info = C_Map.GetMapInfo(m)
        placeNames[m] = info and info.name or ""
    end
    return placeNames[m]
end

local npcIndex, npcBuilding, npcSource      -- (npcSource: "questie" or "own")
local npcPending = {}

-- What an entry shows and is found by, from its name, title, flags, kinds and place.
local function Finish(e)
    e.cats, e.tag = FlagInfo(e.flags)
    e.trainer = IsTrainer(e.flags, e.kinds)
    local words = ""
    for k in pairs(e.kinds or {}) do words = words .. " " .. (KIND_WORDS[k] or k) end
    e.lname = strlower(e.name)
    e.text = strlower(e.name .. " " .. e.sub .. " " .. e.tag .. " " .. e.place .. words)
    e._d = nil
    return e
end

-- the services of People.lua (the database's numbering) in the numbering used here
local OWN_FLAGS = { { 1, "GOSSIP" }, { 2, "QUEST" }, { 4, "VENDOR" }, { 8, "FLIGHT" }, { 16, "TRAINER" }, { 32, "SPIRIT" },
    { 64, "SPIRIT" }, { 128, "INN" }, { 256, "BANK" }, { 2048, "BATTLE" }, { 4096, "AH" }, { 8192, "STABLE" }, { 16384, "REPAIR" } }
local function AddFlags(flags, own)
    for _, o in ipairs(OWN_FLAGS) do
        local bit1 = F[o[2]]
        if bit1 ~= 0 and band(own, o[1]) ~= 0 and band(flags, bit1) == 0 then flags = flags + bit1 end
    end
    return flags
end
local function BothKinds(a, b)
    if not (a and b) then return a or b end
    local out = {}
    for k in pairs(a) do out[k] = true end
    for k in pairs(b) do out[k] = true end
    return out
end
local function PlaceOfPoints(pts)
    local m = pts[1] and pts[1].mapID
    if not m then return "" end
    if placeNames[m] == nil then
        local info = C_Map.GetMapInfo(m)
        placeNames[m] = info and info.name or ""
    end
    return placeNames[m]
end

-- Someone from People.lua: the built-in list and what was seen when you talked to them.
local function OwnEntry(id)
    local b, met = ns.People.Base(id), ns.People.Met(id)
    if not (b or met) then return nil end
    local e = { kind = "npc", id = id, name = met and met.n or b.name,
        sub = met and met.s ~= "" and met.s or b and b.sub or "",
        flags = AddFlags(AddFlags(0, b and b.flags or 0), met and met.f or 0),
        kinds = BothKinds(KindsOf(id), met and met.k), side = b and b.side or met and met.d or nil,
        place = PlaceOfPoints(ns.People.Points(id)) }
    return Finish(e)
end

-- Someone you've met, put into a finished list: what you saw is added to their entry, or they get one. The same
-- person listed under another id at the same spot goes out (new people here can have new ids).
local function PutMet(list, id)
    local met = ns.People.Met(id)
    if not met then return end
    local mine
    for _, e in ipairs(list) do
        if e.id == id then mine = e break end
    end
    if mine then
        mine.flags = AddFlags(mine.flags, met.f)
        mine.kinds = BothKinds(mine.kinds, met.k)
        if mine.sub == "" then mine.sub = met.s end
        local place = PlaceOfPoints(Data.NPCPoints(id))
        if place ~= "" then mine.place = place end
        Finish(mine)
    else
        mine = OwnEntry(id)
        list[#list + 1] = mine
    end
    local spots = ns.People.MetPoints(id)
    for i = #list, 1, -1 do
        local e = list[i]
        if e ~= mine and e.lname == mine.lname then
            local pts, same = Data.NPCPoints(e.id), 0
            for _, p in ipairs(pts) do
                for _, q in ipairs(spots) do
                    if ns.People.Near(p, q, 100) then same = same + 1 break end
                end
            end
            if #pts > 0 and same == #pts then table.remove(list, i) end
        end
    end
end
-- (People.lua: you've just talked to someone)
function Data.PersonMet(id)
    if npcIndex then PutMet(npcIndex, id) end
end

local function NpcListDone(list, source)
    -- (oldest first: of two at the same spot, the one met last stays)
    local met = {}
    for id, e in pairs(ns.db and ns.db.metPeople or {}) do met[#met + 1] = { id = id, t = e.t or 0 } end
    table.sort(met, function(a, b) if a.t ~= b.t then return a.t < b.t end return a.id < b.id end)
    npcIndex = list
    for _, o in ipairs(met) do
        local ok, err = pcall(PutMet, list, o.id)
        if not ok and ns.LogError then ns.LogError("people list", err) end
    end
    npcBuilding, npcSource = false, source
    local callbacks = npcPending
    npcPending = {}
    for _, cb in ipairs(callbacks) do cb() end
end

local function BuildOwnPeople()
    local ids, list, pos = ns.People.Ids(), {}, 1
    local function step()
        local last = math.min(pos + 99, #ids)
        for i = pos, last do
            local ok, e = pcall(OwnEntry, ids[i])
            if ok and e then list[#list + 1] = e end
        end
        pos = last + 1
        if pos <= #ids then C_Timer.After(0, step) else NpcListDone(list, "own") end
    end
    step()
end

-- The people of Search: Questie's when it's there and ready, else our own (built again once Questie is ready).
function Data.BuildNpcIndex(onDone)
    local db = Import("QuestieDB")
    local ptrs = db and (db.npcPointers or db.NPCPointers or db.npcData or db.NPCData)
    local ready = type(ptrs) == "table" and next(ptrs) ~= nil
    if npcIndex and (npcSource == "questie" or not ready) then onDone() return end
    npcPending[#npcPending + 1] = onDone
    if npcBuilding then return end
    npcBuilding = true
    if not ready then BuildOwnPeople() return end
    ReadFlags()                  -- (the database's own numbering of the NPC flags, before any are read)

    local ids = {}
    for id in pairs(ptrs) do
        if type(id) == "number" then ids[#ids + 1] = id end
    end
    table.sort(ids)

    local list, pos = {}, 1
    local function step()
        local last = math.min(pos + 299, #ids)
        for i = pos, last do
            local id = ids[i]
            local flags = NpcField(db, id, "npcFlags")
            flags = type(flags) == "number" and flags or 0
            -- services, and anyone else who talks to you or is friendly to a faction (Lady Sylvanas,
            -- quest givers, guards) and stands somewhere; not the monsters
            local kinds = KindsOf(id)
            local keep = band(flags, SERVICE_MASK) ~= 0 or kinds ~= nil
            if not keep and (band(flags, F.GOSSIP + F.QUEST) ~= 0 or NpcField(db, id, "friendlyToFaction")) then
                local sp = NpcField(db, id, "spawns")
                keep = type(sp) == "table" and next(sp) ~= nil
            end
            if keep then
                local name = NpcField(db, id, "name")
                if type(name) == "string" and name ~= "" then
                    local sub = NpcField(db, id, "subName")
                    sub = type(sub) == "string" and sub or ""
                    if not kinds and F.TRAINER ~= 0 and band(flags, F.TRAINER) ~= 0 then kinds = KindFromTitle(sub) end
                    list[#list + 1] = Finish({
                        kind = "npc", id = id, name = name, sub = sub, flags = flags, place = PlaceOf(db, id), kinds = kinds,
                        side = IsTrainer(flags, kinds) and NpcField(db, id, "friendlyToFaction") or nil,
                    })
                end
            end
        end
        pos = last + 1
        if pos <= #ids then
            C_Timer.After(0, step)
        else
            NpcListDone(list, "questie")
        end
    end
    step()
end

local zoneIndex
function Data.BuildZones()
    if zoneIndex then return end
    zoneIndex = {}
    local seen = {}
    for _, root in ipairs({ 946, 947 }) do
        local ok, kids = pcall(C_Map.GetMapChildrenInfo, root, nil, true)
        if ok and type(kids) == "table" then
            for _, m in ipairs(kids) do
                local t = m.mapType
                if (t == 3 or t == 4) and m.name and not seen[m.mapID] then
                    seen[m.mapID] = true
                    local tag = (t == 4) and "Dungeon" or "Zone"
                    zoneIndex[#zoneIndex + 1] = {
                        kind = "zone", id = m.mapID, mapID = m.mapID, name = m.name, sub = tag, tag = tag,
                        cats = { zone = true }, lname = strlower(m.name),
                        text = strlower(m.name .. " place " .. tag),
                    }
                end
            end
        end
    end
end

-- Named places inside the zones (batch 26): Northshire Abbey, Goldshire, a mine, an inn, Undercity's
-- quarters. Data\Places.lua (Tools\roads\gen_places.py) has ns.placeSpots[c] = { id or name, zone
-- id, x, y, ... }: an id is an area the game names (C_Map.GetAreaInfo, in the client's language),
-- a name is a place named only inside a building. The zone's name is searched too ("abbey elwynn").
-- Each place is a spot on its map (the route goes there like to a quest's area: within 40 yards).
local placeIndex
local areaNames = {}
local function AreaName(id)
    if areaNames[id] == nil then
        local ok, nm = pcall(C_Map.GetAreaInfo, id)
        areaNames[id] = ok and type(nm) == "string" and nm or ""
    end
    return areaNames[id]
end
function Data.BuildPlaces()
    if placeIndex then return end
    placeIndex = {}
    if not (ns.placeSpots and C_Map and C_Map.GetAreaInfo) then return end
    for c, L in pairs(ns.placeSpots) do
        for i = 1, #L - 3, 4 do
            local key, zone = L[i], L[i + 1]
            local nm = type(key) == "number" and AreaName(key) or key
            if type(nm) == "string" and nm ~= "" then
                local zn = zone and zone > 0 and AreaName(zone) or ""
                placeIndex[#placeIndex + 1] = {
                    kind = "place", id = key, name = nm, sub = zn, tag = "Place", place = zn,
                    cats = { zone = true }, c = c, wx = L[i + 2], wy = L[i + 3], lname = strlower(nm),
                    text = strlower(nm .. " place " .. zn),
                }
            end
        end
    end
end

-- Builds every index in the background; onChange runs after each one finishes.
function Data.EnsureIndexes(onChange, onMessage)
    Data.BuildZones()
    Data.BuildPlaces()
    onChange()
    Data.BuildIndex(onChange, onMessage)
    Data.BuildNpcIndex(onChange)
end

local function Matches(e, set)
    if not set then return true end
    for k in pairs(e.cats) do
        if set[k] then return true end
    end
    return false
end

function Data.Search(query, catKey, limit)
    query = strlower(strtrim(query or ""))
    if query == "" then return {} end
    local tokens = {}
    for w in query:gmatch("%S+") do tokens[#tokens + 1] = w end
    local out = {}
    local function scan(list)
        if not list then return end
        for _, e in ipairs(list) do
            if #out >= 600 then return end
            if Matches(e, catKey) and not OtherFaction(e) then
                local ok = true
                for _, t in ipairs(tokens) do
                    if not strfind(e.text, t, 1, true) then ok = false break end
                end
                if ok then
                    e._rank = (strfind(e.lname, tokens[1], 1, true) == 1) and 0 or 1
                    out[#out + 1] = e
                end
            end
        end
    end
    scan(zoneIndex)
    scan(placeIndex)
    -- (dungeon and raid entrances, and places you saved: Entrances.lua)
    if ns.Entrances then scan(ns.Entrances.List()) end
    scan(npcIndex)
    scan(index)
    table.sort(out, function(a, b)
        if a._rank ~= b._rank then return a._rank < b._rank end
        if #a.name ~= #b.name then return #a.name < #b.name end
        return a.lname < b.lname
    end)
    for i = #out, (limit or 300) + 1, -1 do out[i] = nil end
    return out
end

-- (batch N) a creature's name from the quest database add-on, else from People.lua, or nil
function Data.NPCName(id)
    local db = Import("QuestieDB")
    local ent = db and Call(db, "GetNPC", id)
    return type(ent) == "table" and type(ent.name) == "string" and ent.name or ns.People.Name(id)
end

-- Questie's spots of someone (nil without any), and its entry for them.
function Data.KnownPoints(id)
    local ent = Call(Import("QuestieDB"), "GetNPC", id)
    if type(ent) ~= "table" then return nil end
    local pts = SpawnsToPoints(ent.spawns)
    return #pts > 0 and pts or nil, ent
end

-- Where someone is: where you talked to them, else Questie's spots, else the built-in ones.
function Data.NPCPoints(id)
    local pts, ent = Data.KnownPoints(id)
    return ns.People.Points(id, pts), ent
end

local baseProbe = Data.Probe
function Data.Probe(arg)
    arg = strlower(strtrim(arg or ""))
    if arg == "npcs" then
        local db = Import("QuestieDB")
        for _, k in ipairs({ "npcPointers", "NPCPointers", "npcData", "NPCData", "questPointers", "QuestPointers" }) do
            local t = db and db[k]
            if type(t) == "table" then
                local n = 0
                for _ in pairs(t) do n = n + 1 end
                ns.Print(k .. ": " .. n .. " entries")
            else
                ns.Print(k .. ": " .. type(t))
            end
        end
        ns.Print("QueryNPCSingle:", type(db and db.QueryNPCSingle), " GetNPC:", type(db and db.GetNPC))
        ns.Print("Services indexed:", npcIndex and #npcIndex or "not built yet (open the Search card first)")
        return
    end
    local id = arg:match("^npc%s+(%d+)$")
    if id then
        local pts, ent = Data.NPCPoints(tonumber(id))
        ns.Print("NPC " .. id .. ":", ent and tostring(ent.name) or ns.People.Name(tonumber(id)) or "not found",
            " flags:", ent and tostring(ent.npcFlags) or "?", " spawn points:", #pts)
        return
    end
    return baseProbe(arg)
end

-- Hearthstone support: innkeepers whose area is named like the place you're bound to.
function Data.InnCandidates(bound)
    local out = {}
    if not npcIndex or not bound then return out end
    local db = Import("QuestieDB")
    local b = strlower(bound)
    for _, e in ipairs(npcIndex) do
        if e.cats.inn then
            local z = NpcField(db, e.id, "zoneID")
            local zn = (type(z) == "number" and C_Map.GetAreaInfo) and C_Map.GetAreaInfo(z) or nil
            if zn and strlower(zn) == b then out[#out + 1] = e end
        end
    end
    return out
end

-- Entries of one browse group (nil while the NPC list is still loading). inLog: set of quest IDs in the log.
function Data.GroupEntries(g, inLog)
    local out = {}
    if g.key == "log" then
        for _, e in ipairs(index or {}) do
            if inLog and inLog[e.id] then out[#out + 1] = e end
        end
        return out
    end
    if g.key == "myplaces" then return ns.Entrances and ns.Entrances.Places() or {} end
    if g.key == "dungeons" then return ns.Entrances and ns.Entrances.Instances() or {} end
    if not npcIndex then return nil end
    for _, e in ipairs(npcIndex) do
        local fits = e.flags and (g.mask or 0) ~= 0 and band(e.flags, g.mask) ~= 0
        if not fits and g.kinds and e.kinds then
            for _, k in ipairs(g.kinds) do
                if e.kinds[k] then fits = true break end
            end
        end
        if fits and not OtherFaction(e) then out[#out + 1] = e end
    end
    return out
end

-- Every spot where a quest's targets are (creatures, objects, and what drops the items), as map points.
-- The map of the quest's own zone in the quest database (its zone, when it has one), or nil.
function Data.QuestZoneMap(questId)
    local q = Call(Import("QuestieDB"), "GetQuest", questId)
    local z = type(q) == "table" and q.zoneOrSort
    if type(z) == "number" and z > 0 then return AreaToMap(z) end
end

function Data.QuestObjectivePoints(questId)
    local db = Import("QuestieDB")
    local q = Call(db, "GetQuest", questId)
    local pts = {}
    if type(q) ~= "table" then return pts end
    local function addEnt(kind, id)
        local ent = Call(db, kind == "npc" and "GetNPC" or "GetObject", id)
        if type(ent) == "table" then
            for _, p in ipairs(SpawnsToPoints(ent.spawns)) do pts[#pts + 1] = p end
        end
    end
    local function addItem(id)
        local item = Call(db, "GetItem", id)
        if type(item) ~= "table" then return end
        for i, n in ipairs(type(item.npcDrops) == "table" and item.npcDrops or {}) do
            if i > 40 then break end
            addEnt("npc", n)
        end
        for i, o in ipairs(type(item.objectDrops) == "table" and item.objectDrops or {}) do
            if i > 20 then break end
            addEnt("object", o)
        end
    end
    local done = false
    if type(q.ObjectiveData) == "table" then
        for _, o in ipairs(q.ObjectiveData) do
            local t, id = o.Type, o.Id
            if type(id) == "number" then
                if t == "monster" then addEnt("npc", id); done = true
                elseif t == "object" then addEnt("object", id); done = true
                elseif t == "item" then addItem(id); done = true end
            end
        end
    end
    if not done and type(q.objectives) == "table" then
        for _, o in ipairs(q.objectives[1] or {}) do if type(o) == "table" and o[1] then addEnt("npc", o[1]) end end
        for _, o in ipairs(q.objectives[2] or {}) do if type(o) == "table" and o[1] then addEnt("object", o[1]) end end
        for _, o in ipairs(q.objectives[3] or {}) do if type(o) == "table" and o[1] then addItem(o[1]) end end
    end
    return pts
end
