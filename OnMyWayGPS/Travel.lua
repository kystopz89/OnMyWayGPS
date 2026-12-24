local ADDON, ns = ...

-- Travel: flight paths, boats, zeppelins, the Deeprun Tram, class teleports and the Hearthstone as
-- parts of a route. The planner compares walking with every mix of these by time (Dijkstra over
-- the flight masters, docks and tram stations of ns.travel, Data\Travel.lua) and turns the fastest
-- into route stops: walk to the flight master, "Fly to ...", walk on.
-- Which kinds are used: the Travel menu (round button) and the Options window (ns.db.travel).
local T = {}
ns.Travel = T

T.KINDS = {
    { key = "flight", label = "Flight Paths", tip = "Fly between flight masters you know. Talk to a flight master once so OnMyWay GPS learns which ones you know." },
    { key = "boat", label = "Boats", tip = "Ships between harbours (Menethil, Auberdine, Theramore, Booty Bay, Ratchet...)." },
    { key = "zeppelin", label = "Zeppelins", tip = "Horde zeppelins (Orgrimmar, Undercity, Grom'gol)." },
    { key = "tram", label = "Deeprun Tram", tip = "The tram under the mountains between Stormwind and Ironforge." },
    { key = "teleport", label = "Teleport Spells", tip = "Class teleports you know (mage cities, druid Moonglade) when they're ready." },
    { key = "hearth", label = "Hearthstone", tip = "Start with a Hearthstone ride to your inn when that's faster." },
    { key = "lift", label = "Lifts and Elevators", tip = "Routes inside cities may ride lifts (Undercity, Thunder Bluff...). Off: they look for stairs and ramps." },
    { key = "swim", label = "Swimming", tip = "On: walking routes may swim across lakes and rivers almost as easily as walking. Off: they keep to land, and a place you can only reach by swimming (an island) shows Route unavailable. City canals are swum only when there is no dry way or it saves a lot of walking." },
}

local WALK_DETOUR = 1.3          -- a walking way is about this much longer than the straight line
local RUN_SPEED = 7
-- a longer step (yards) in a ship's line is a jump (a loading screen, a teleport), not sea sailed
local SHIP_GAP = 3000
local BOARD = { flight = 20, boat = 30, zeppelin = 30, tram = 60, teleport = 15, hearth = 15 }
local GAIN = 30                  -- seconds a plan must save over walking to be worth the hassle
-- Close calls (2026-11-26): a plan with a flight in it and walking (or swimming) that come
-- out close: the flight wins. Close = the flight is at most `pct` of the walk's time or `sec`
-- seconds slower, whichever is more. Options > Travel Types, "Flights Win Close Calls Within"
-- (ns.db.closeCall = a key below; nil = the default). Other rides (boats, the tram, teleports,
-- the Hearthstone) still need to save GAIN seconds.
T.CLOSE_CALLS = {
    { key = "off", label = "Off", pct = 0, sec = 0 },
    { key = "10", label = "10%", pct = 0.10, sec = 30 },
    { key = "20", label = "20%", pct = 0.20, sec = 60 },
    { key = "35", label = "35%", pct = 0.35, sec = 120 },
}
T.CLOSE_DEFAULT = "20"
local ICONS = {
    flight = "Interface\\Icons\\Ability_Mount_Gryphon_01",
    boat = "Interface\\Icons\\INV_Misc_Anchor",
    zeppelin = "Interface\\Icons\\INV_Misc_Spyglass_03",
    tram = "Interface\\Icons\\INV_Gizmo_02",
    teleport = "Interface\\Icons\\Spell_Arcane_TeleportStormWind",
    hearth = "Interface\\Icons\\INV_Misc_Rune_01",
    lift = "Interface\\Icons\\INV_Misc_Gear_01",
    swim = "Interface\\Icons\\Spell_Shadow_DemonBreath",
}
T.ICONS = ICONS

local function DB() return ns.db or {} end

-- the close-call setting in use (one of T.CLOSE_CALLS)
function T.CloseCall()
    local k = DB().closeCall or T.CLOSE_DEFAULT
    for _, e in ipairs(T.CLOSE_CALLS) do if e.key == k then return e end end
    for _, e in ipairs(T.CLOSE_CALLS) do if e.key == T.CLOSE_DEFAULT then return e end end
end
function T.SetCloseCall(key)
    if not ns.db then return end
    ns.db.closeCall = key ~= T.CLOSE_DEFAULT and key or nil
    if ns.Nav and ns.Nav.Route and ns.Nav.Route() and ns.Nav.Replan then
        ns.Nav.Replan("Flights win close calls within: " .. T.CloseCall().label)
    end
end
-- how many seconds slower than a walk of `walk` seconds a flight may be and still win (0: off)
function T.Margin(walk)
    local e = T.CloseCall()
    if not e or e.pct <= 0 or not walk or walk == math.huge then return 0 end
    return math.max(e.sec, walk * e.pct)
end
-- a flight plan of `travel` seconds and a walk of `walk` seconds: close (either way)?
function T.Close(travel, walk)
    if not (travel and walk) or travel == math.huge or walk == math.huge then return false end
    local m = T.Margin(walk)
    return m > 0 and math.abs(travel - walk) <= m
end

function T.On(kind)
    -- (a ghost runs back to the body: no rides, teleports or Hearthstone; lifts still work)
    if ns.ghostRun and kind ~= "lift" and kind ~= "swim" then return false end
    if kind == "hearth" then return not (ns.db and ns.db.useHearth == false) end
    if kind == "swim" then return ns.db and ns.db.allowSwim == true or false end
    local t = ns.db and ns.db.travel
    return not (t and t[kind] == false)
end

function T.Set(kind, on)
    if not ns.db then return end
    if kind == "hearth" then
        ns.db.useHearth = on and true or false
    elseif kind == "swim" then
        ns.db.allowSwim = on and true or false
        if ns.ApplyTerrainPrefs then ns.ApplyTerrainPrefs() end
    else
        ns.db.travel = ns.db.travel or {}
        ns.db.travel[kind] = on and true or false
    end
    if ns.Nav and ns.Nav.Replan then ns.Nav.Replan(("%s %s"):format(T.Label(kind), on and "on" or "off")) end
    if ns.RefreshTravelMenu then ns.RefreshTravelMenu() end
end

function T.Label(kind)
    for _, k in ipairs(T.KINDS) do if k.key == kind then return k.label end end
    return kind
end

----------------------------------------------------------------------
-- What this character knows: flight masters (seen on the flight map) and its riding speed
----------------------------------------------------------------------
local function CharKey() return (UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?") end

local function Own()
    local db = DB()
    db.taxiKnown = db.taxiKnown or {}
    local k = CharKey()
    db.taxiKnown[k] = db.taxiKnown[k] or {}
    return db.taxiKnown[k]
end
-- The flight masters this character has learned: the ones NavKit saw on a flight map, plus the ones
-- OpenMap saw (it keeps the same list per character, often from before NavKit was installed). Read only.
local function OpenMapKnown()
    local c = type(OpenMapCharDB) == "table" and OpenMapCharDB.worldmap
    local k = type(c) == "table" and c.flightsKnown
    return type(k) == "table" and k or nil
end
local function Known()
    local own, om = Own(), OpenMapKnown()
    if not om then return own end
    return setmetatable({}, { __index = function(_, name) return own[name] or om[name] end })
end
-- how many are known, from both lists
local function KnownCount()
    local seen, n = {}, 0
    for name in pairs(Own()) do if not seen[name] then seen[name] = true; n = n + 1 end end
    for name in pairs(OpenMapKnown() or {}) do if not seen[name] then seen[name] = true; n = n + 1 end end
    return n
end
T.Known = Known

local function LearnTaxi()
    if not (NumTaxiNodes and TaxiNodeName) then return end
    local known, n = Own(), 0
    -- (learned: CURRENT, REACHABLE, UNREACHABLE. DISTANT is one a flight only passes over: not learned)
    for i = 1, NumTaxiNodes() do
        local name, kind = TaxiNodeName(i), TaxiNodeGetType and TaxiNodeGetType(i)
        if name and (kind == "CURRENT" or kind == "REACHABLE" or kind == "UNREACHABLE") then
            if not known[name] then n = n + 1 end
            known[name] = true
        end
    end
    if n > 0 then
        ns.Print(("Learned %d flight point%s for routes."):format(n, n == 1 and "" or "s"))
        if ns.Nav and ns.Nav.Route() and ns.Nav.Replan then ns.Nav.Replan("New flight points") end
    end
end

-- No riding speed seen on this character yet: a first guess from its riding skill (the approved
-- plan, TODO "TRIP TIME"): 75 = the 60% mount (1.6 x running), 150 = the 100% one (2 x).
-- The skill is per race in this game (Horse Riding, Ram Riding, Undead Horsemanship,
-- Mechanostrider Piloting...): any skill line with one of these words counts. Read again when the
-- skill list changes.
local RIDING_WORDS = { "riding", "horsemanship", "piloting", "reiten", "monte", "equitaci", "pilotage", "езда" }
local ridingGuess
local function RidingGuess()
    if ridingGuess ~= nil then return ridingGuess or nil end
    if not (GetNumSkillLines and GetSkillLineInfo) then return nil end
    local n = GetNumSkillLines() or 0
    if n == 0 then return nil end                   -- (not loaded yet: ask again later)
    ridingGuess = false
    local best = 0
    for i = 1, n do
        local name, header, _, rank = GetSkillLineInfo(i)
        if name and not header and type(rank) == "number" then
            local low = name:lower()
            for _, w in ipairs(RIDING_WORDS) do
                if low:find(w, 1, true) then best = math.max(best, rank) break end
            end
        end
    end
    if best >= 150 then ridingGuess = RUN_SPEED * 2 elseif best >= 75 then ridingGuess = RUN_SPEED * 1.6 end
    return ridingGuess or nil
end
T.RidingGuess = RidingGuess

function T.Speed()
    local db = DB()
    local s = db.mountSpeed and db.mountSpeed[CharKey()]
    if s and s > RUN_SPEED then return s end
    return RidingGuess() or RUN_SPEED
end

local function Faction()
    local f = UnitFactionGroup and UnitFactionGroup("player")
    return f == "Horde" and "H" or "A"
end

----------------------------------------------------------------------
-- The planner
----------------------------------------------------------------------
local function D(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local function SpellReady(id)
    if not (IsSpellKnown and IsSpellKnown(id)) then return false end
    local start, dur = 0, 0
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, id)
        if ok and type(info) == "table" then start, dur = info.startTime or 0, info.duration or 0 end
    elseif GetSpellCooldown then
        start, dur = GetSpellCooldown(id)
    end
    return not (start and start > 0 and dur and dur > 1.5)
end

local function SpellName(id)
    if C_Spell and C_Spell.GetSpellName then
        local ok, n = pcall(C_Spell.GetSpellName, id)
        if ok and n then return n end
    end
    return GetSpellInfo and GetSpellInfo(id) or ("spell " .. id)
end

-- from, to: { c, x (north), y (west) }. opts: { first = true when `from` is you (Hearthstone and
-- teleports allowed), inn = { c, x, y, name } }.
-- Returns steps (a list) and the seconds it takes, plus the walking time; steps = nil: just walk.
-- A step: { walk = true, c, x, y, name, kind } (go there: a flight master, a dock...) or
-- { ride = kind, c, x, y, name, line = {{c,x,y}...}, s = seconds }.
-- A trip that can't be made with the travel switched on: which switched-off kinds would make it possible?
T.MORE_FLIGHTS = "*flights"
-- "Turn on Boats or Zeppelins in Travel types. Or learn more flight paths..." (needs: from WouldHelp)
function T.NeedsText(needs, short)
    local kinds, more = {}, false
    for _, n in ipairs(needs or {}) do
        if n == T.MORE_FLIGHTS then more = true else kinds[#kinds + 1] = n end
    end
    local out = {}
    if #kinds > 0 then out[#out + 1] = "Turn on " .. table.concat(kinds, " or ") .. (short and "" or " in Travel types") .. "." end
    if more then
        out[#out + 1] = (#kinds > 0 and "Or learn" or "Learn") .. " more flight paths (talk to flight masters on the way)."
    end
    if #out == 0 then return "No way there is known yet. Talk to flight masters so OnMyWay GPS learns their flights." end
    return table.concat(out, " ")
end

function T.WouldHelp(from, to, opts)
    local function try(on, allFlights)
        local o = {}
        for k, v in pairs(opts or {}) do o[k] = v end
        o.on, o.allFlights = on, allFlights
        local steps = T.Plan(from, to, o)
        return steps
    end
    -- each switched-off kind on its own: which of them would do it?
    local need = {}
    for _, k in ipairs(T.KINDS) do
        if k.key ~= "lift" and k.key ~= "swim" and not T.On(k.key) then
            if try(function(x) return x == k.key or T.On(x) end) then need[#need + 1] = k.label end
        end
    end
    -- flight paths this character hasn't learned yet (another character may know them)
    if try(function(x) return x == "flight" or T.On(x) end, true) and not try(function(x) return x == "flight" or T.On(x) end) then
        need[#need + 1] = T.MORE_FLIGHTS
    end
    if #need > 0 then return need end
    -- nothing on its own: what everything together would use ("Boats and Zeppelins")
    local steps = try(function() return true end, true)
    local both, seen = {}, {}
    for _, st in ipairs(steps or {}) do
        local k = st.ride
        if k and not seen[k] and not T.On(k) then
            seen[k] = true
            both[#both + 1] = T.Label(k)
        end
    end
    if #both > 0 then need[1] = table.concat(both, " and ") end
    return need
end

-- The ship's line from its stop `from` to its stop `to`: the stretch of its loop between them, as points
-- { c, x, y, jump } (batch 39: jump = from this point the ship is moved to the next one: drawn fainter).
function T.ShipLine(sh, from, to)
    local p, line = {}, {}
    for i = 1, #sh.p - 2, 3 do p[#p + 1] = { x = sh.p[i], y = sh.p[i + 1], c = sh.p[i + 2] } end
    for i, q in ipairs(p) do
        local nx = p[i % #p + 1]
        q.jump = (q.c ~= nx.c or D(q, nx) >= SHIP_GAP) or nil
    end
    local function near(st)
        local bi, bd
        for i, q in ipairs(p) do
            if q.c == st.c then
                local d = D(q, st)
                if not bd or d < bd then bi, bd = i, d end
            end
        end
        return bi
    end
    local i1, i2 = near(sh.stops[from]), near(sh.stops[to])
    if i1 and i2 then
        local i = i1
        for _ = 1, #p do
            line[#line + 1] = p[i]
            if i == i2 then break end
            i = i % #p + 1
        end
    end
    return line
end

-- (batch H) A trip started on a boat or zeppelin: the ride from its stop `from` to the next stop of
-- your faction it calls at, as a step of T.Plan (the docked time at stops on the way counted in).
function T.ShipStep(sh, from)
    local fac = Faction()
    local n = #sh.stops
    local t, j, docks, via = 0, from, 0, 0
    for _ = 1, n - 1 do
        t = t + (sh.s[j] or 0)
        j = j % n + 1
        local st = sh.stops[j]
        if st.f:find(fac, 1, true) then
            local kind = sh.k
            local name = (kind == "zeppelin" and "Zeppelin to " or "Boat to ") .. (st.n or "the next stop")
            local q = { shipId = sh.id, shipFrom = from, shipTo = j }
            local sail = (ns.Aboard and ns.Aboard.RideTime and ns.Aboard.RideTime(q)) or (t + docks)
            return { ride = kind, c = st.c, x = st.x, y = st.y, z = st.z, name = name, line = T.ShipLine(sh, from, j),
                s = sail, sail = sail, dataSail = t + docks, via = via, toName = st.n,
                shipId = sh.id, shipFrom = from, shipTo = j }
        end
        docks, via = docks + (sh.d[j] or 0), via + 1
    end
end

function T.Plan(from, to, opts)
    local data = ns.travel
    opts = opts or {}
    local On = opts.on or (opts.all and function() return true end) or T.On   -- (all: what would work with everything on)
    local speed = T.Speed()
    -- (opts.detour(v): how much longer than the straight line the walk from v to `to` really is, where
    -- a path from about there was found already; a lake or a mountain in between is more than
    -- WALK_DETOUR. nil: not measured. Navigation.lua)
    local function toGoal(v) return math.max(WALK_DETOUR, opts.detour and opts.detour(v) or 0) end
    local walkOnly = (from.c == to.c) and D(from, to) * toGoal(from) / speed or math.huge
    if not data then return nil, walkOnly, walkOnly end
    local fac = Faction()
    local known = Known()
    local V = {}
    local function add(v) V[#V + 1] = v; v.i = #V; return v end
    local S = add({ c = from.c, x = from.x, y = from.y, kind = "start" })
    local G = add({ c = to.c, x = to.x, y = to.y, kind = "goal" })
    local board = {}          -- vertices you walk to (and from): flight masters, docks, tram stations
    local rides = {}          -- rides[v] = { { to, seconds, ride info }, ... }
    local function ride(a, b, s, info) rides[a] = rides[a] or {}; table.insert(rides[a], { b, s, info }) end
    -- (batch F) a boat or zeppelin whose times are learned from your rides (Aboard.lua): the wait for the
    -- one you'd catch, getting to its stop du seconds after the plan's start (opts.at seconds from now),
    -- and its ride (its learned length, else the data's), in place of the average wait. nil: not learned.
    local AB = ns.Aboard
    local function Learned(info, du)
        if not (type(info) == "table" and info.ship and AB and AB.When) then return nil end
        local q = { shipId = info.ship.id, shipFrom = info.from, shipTo = info.to }
        local _, leave = AB.When(q, (opts.at or 0) + du)
        if not leave then return nil end
        local sail = AB.RideTime and AB.RideTime(q) or info.sail
        return math.max(0, leave - (opts.at or 0) - du) + sail, sail
    end

    local fm = {}
    if On("flight") then
        for id, n in pairs(data.nodes or {}) do
            if n.f:find(fac, 1, true) and (known[n.n] or opts.allFlights) then
                fm[id] = add({ c = n.c, x = n.x, y = n.y, z = n.z, kind = "flight", name = n.n, id = id })
                board[#board + 1] = fm[id]
            end
        end
        -- (a flight time seen in game beats the one worked out from the flight's length; a flight
        -- seen that the data only has with a stop on the way is a ride of its own)
        local lt = DB().flightTimes or {}
        for a, to_ in pairs(data.flights or {}) do
            for b, f in pairs(to_) do
                if fm[a] and fm[b] then ride(fm[a], fm[b], (lt[a .. ">" .. b] or f.s) + BOARD.flight, { kind = "flight", p = f.p, exact = lt[a .. ">" .. b] ~= nil }) end
            end
        end
        for key, sec in pairs(lt) do
            local a, b = key:match("^(%d+)>(%d+)$")
            a, b = tonumber(a), tonumber(b)
            if a and b and fm[a] and fm[b] and type(sec) == "number" and not (data.flights and data.flights[a] and data.flights[a][b]) then
                ride(fm[a], fm[b], sec + BOARD.flight, { kind = "flight", learned = true, exact = true })
            end
        end
    end
    for _, sh in ipairs(data.ships or {}) do
        if On(sh.k) then
            local vs = {}
            for k, st in ipairs(sh.stops) do
                if st.f:find(fac, 1, true) then
                    vs[k] = add({ c = st.c, x = st.x, y = st.y, z = st.z, kind = sh.k, name = st.n, ship = sh, k = k })
                    board[#board + 1] = vs[k]
                end
            end
            local n = #sh.stops
            for k = 1, n do
                if vs[k] then
                    local t, j, docks, via = 0, k, 0, 0
                    for _ = 1, n - 1 do
                        t = t + (sh.s[j] or 0)
                        j = j % n + 1
                        -- (sail: the seconds to there, docked at stops on the way included; batch 59: via, those stops)
                        if vs[j] then ride(vs[k], vs[j], t + docks + (sh.w or 0) + BOARD[sh.k],
                            { kind = sh.k, ship = sh, from = k, to = j, sail = t + docks, via = via }) end
                        docks, via = docks + (sh.d[j] or 0), via + 1
                    end
                end
            end
        end
    end
    if On("tram") and data.tram and fac == "A" then
        local a = add({ c = data.tram.a.c, x = data.tram.a.x, y = data.tram.a.y, z = data.tram.a.z, kind = "tram", name = data.tram.a.n })
        local b = add({ c = data.tram.b.c, x = data.tram.b.x, y = data.tram.b.y, z = data.tram.b.z, kind = "tram", name = data.tram.b.n })
        board[#board + 1], board[#board + 1] = a, b
        ride(a, b, data.tram.s + BOARD.tram, { kind = "tram" })
        ride(b, a, data.tram.s + BOARD.tram, { kind = "tram" })
    end
    if opts.first then
        local inn = opts.inn
        if inn and On("hearth") then
            local v = add({ c = inn.c, x = inn.x, y = inn.y, kind = "arrive", name = inn.name })
            ride(S, v, 10 + BOARD.hearth + (inn.wait or 0), { kind = "hearth", name = inn.name })
        end
        if On("teleport") then
            for _, tp in ipairs(data.teleports or {}) do
                local n = data.nodes[tp.node]
                if n and SpellReady(tp.spell) then
                    local v = add({ c = n.c, x = n.x, y = n.y, z = n.z, kind = "arrive", name = n.n })
                    ride(S, v, 10 + BOARD.teleport, { kind = "teleport", spell = tp.spell, name = SpellName(tp.spell) })
                end
            end
        end
    end

    -- Dijkstra: from any place you can walk to the goal or to anywhere you board something.
    -- (close calls, 2026-11-26: over states "at v, ridden yet or not", and the goal only after a ride:
    -- walking is walkOnly, weighed below, so this finds the best plan WITH a ride, even when it's a
    -- bit slower than walking. Before, a walk that was faster simply won here.)
    local st = {}
    local function state(v, r)
        st[v] = st[v] or {}
        if not st[v][r] then st[v][r] = { v = v, r = r } end
        return st[v][r]
    end
    local s0, goal = state(S, 0), state(G, 1)
    local dist, prev, how, done = { [s0] = 0 }, {}, {}, {}
    while true do
        local u, du
        for q, d in pairs(dist) do
            if not done[q] and (not du or d < du) then u, du = q, d end
        end
        if not u or u == goal then break end
        done[u] = true
        local function relax(q, cost, info)
            local nd = du + cost
            if not dist[q] or nd < dist[q] then dist[q], prev[q], how[q] = nd, u, info end
        end
        local uv = u.v
        if u.r == 1 and uv.c == G.c then relax(goal, D(uv, G) * toGoal(uv) / speed, "walk") end
        for _, b in ipairs(board) do
            if b ~= uv and b.c == uv.c and not done[state(b, u.r)] then relax(state(b, u.r), D(uv, b) * WALK_DETOUR / speed, "walk") end
        end
        for _, r in ipairs(rides[uv] or {}) do relax(state(r[1], 1), Learned(r[3], du) or r[2], r[3]) end
    end
    local total = dist[goal]
    -- the edges back from the goal, then as steps; flights in a row are one flight (the game flies on)
    local edges = {}
    local q = goal
    while total and prev[q] do
        table.insert(edges, 1, { from = prev[q].v, to = q.v, how = how[q] })
        q = prev[q]
    end
    -- (seconds from the start to each place on the plan, for the steps below)
    local at = { [S] = 0 }
    do
        local qq, chain = goal, {}
        while qq do table.insert(chain, 1, qq); qq = prev[qq] end
        for _, x in ipairs(chain) do at[x.v] = dist[x] end
    end
    -- (a plan with a flight in it wins close calls: T.Margin)
    local fly = false
    for _, e in ipairs(edges) do if type(e.how) == "table" and e.how.kind == "flight" then fly = true end end
    local slack = fly and T.Margin(walkOnly) or 0
    -- (opts.close, batch 32: a plan up to that much slower than the walk counts too: Navigation.lua tries
    -- it and measures its walks against the measured walk. opts.force: any plan with a ride, the one
    -- you picked with the Alt button)
    local wins
    if not total or total == math.huge then wins = false
    elseif opts.force then wins = true
    elseif opts.close then wins = total <= walkOnly * opts.close + slack
    else wins = total + GAIN < walkOnly or (slack > 0 and total <= walkOnly + slack) end
    if not wins then
        return nil, math.min(total or math.huge, walkOnly), walkOnly, fly
    end

    -- (only walks, e.g. to a zeppelin tower and on from there: that's walking. It can only look faster
    -- when the straight walk got a measured detour and the one from the tower didn't.)
    local nRides = 0
    for _, e in ipairs(edges) do if e.how ~= "walk" then nRides = nRides + 1 end end
    if nRides == 0 then return nil, walkOnly, walkOnly, false end
    local steps = {}
    for _, e in ipairs(edges) do
        local last = steps[#steps]
        if e.how == "walk" then
            if e.to ~= G then
                local label = e.to.kind == "flight" and ("Flight master, " .. e.to.name)
                    or e.to.kind == "tram" and e.to.name
                    or ((e.to.kind == "zeppelin" and "Zeppelin tower" or "Boat dock") .. (e.to.name and (", " .. e.to.name) or ""))
                steps[#steps + 1] = { walk = true, kind = e.to.kind, c = e.to.c, x = e.to.x, y = e.to.y, z = e.to.z, name = label }
            end
        else
            local info = e.how
            local line = {}
            local flown = info.kind == "flight" and T.FlownLine(e.from.id, e.to.id, e.to.c)
            if flown then
                line = flown
            elseif info.kind == "flight" and info.p then
                for i = 1, #info.p - 1, 2 do line[#line + 1] = { c = e.to.c, x = info.p[i], y = info.p[i + 1] } end
            elseif info.ship then
                line = T.ShipLine(info.ship, info.from, info.to)
            end
            if info.kind == "flight" and last and last.ride == "flight" and not last.walkedAfter then
                for _, q in ipairs(line) do last.line[#last.line + 1] = q end
                last.c, last.x, last.y, last.z, last.name = e.to.c, e.to.x, e.to.y, e.to.z, "Fly to " .. e.to.name
                last.toName = e.to.name
                last.s = last.s + (at[e.to] - at[e.from]) - BOARD.flight
                last.exact = last.exact and info.exact or nil
                -- (the game flies it as one flight: a time learned for the whole of it wins)
                local through = DB().flightTimes and DB().flightTimes[tostring(last.fromId) .. ">" .. tostring(e.to.id)]
                if through then last.s, last.exact = through, true end
                last.line = T.FlownLine(last.fromId, e.to.id, e.to.c) or last.line
            else
                local name
                if info.kind == "flight" then name = "Fly to " .. e.to.name
                elseif info.kind == "boat" then name = "Boat to " .. (e.to.name or "the other harbour")
                elseif info.kind == "zeppelin" then name = "Zeppelin to " .. (e.to.name or "the other tower")
                elseif info.kind == "tram" then name = "Deeprun Tram to " .. (e.to.name or ""):gsub("^Deeprun Tram %((.-)%)$", "%1")
                elseif info.kind == "teleport" then name = (info.name or "Teleport") .. " (" .. (e.to.name or "") .. ")"
                elseif info.kind == "hearth" then name = "Hearthstone to " .. (info.name or "your inn")
                end
                -- (batch F: a ship whose times are learned is exact, with its learned ride length)
                local lt, ls = Learned(info, at[e.from] or 0)
                steps[#steps + 1] = { ride = info.kind, spell = info.spell, c = e.to.c, x = e.to.x, y = e.to.y, z = e.to.z, name = name,
                    line = line, s = at[e.to] - at[e.from] - (info.kind == "flight" and BOARD.flight or 0),
                    fromId = e.from.id, exact = (info.kind == "flight" and info.exact) or (lt and true) or nil,
                    sail = ls or info.sail, dataSail = info.sail,
                    via = info.via, toName = e.to.name,
                    -- (batch 63: which ship and its stops, for its times learned from your rides)
                    shipId = info.ship and info.ship.id, shipFrom = info.ship and info.from, shipTo = info.ship and info.to }
            end
        end
    end
    return steps, total, walkOnly, fly
end

-- "about 12 min"
function T.Minutes(s)
    if not s or s == math.huge then return "?" end
    local m = math.floor(s / 60 + 0.5)
    return m < 1 and "under a minute" or ("about %d min"):format(m)
end

-- Real flight times (batch 25, TODO "TRIP TIME"): from the moment you take off to landing, per
-- pair of flight masters (the nearest one where you took off and where you landed), saved for the
-- account in db.flightTimes["from>to"] (seconds; a new flight is averaged with the last one).
-- Routes use them instead of the time worked out from the flight's length.
local flying
local function NearestNode(maxd)
    if not (ns.Nav and ns.Nav.PlayerPos) then return nil end
    -- (the call on its own: behind an "and" only its first value came through, so no flight master was
    -- ever found this way and only flights picked on the flight map were timed)
    local m, px, py = ns.Nav.PlayerPos()
    if not m then return nil end
    local c, x, y = ns.Nav.World(m, px, py)
    if not c then return nil end
    local best, bd
    local fac = Faction()
    for id, n in pairs(ns.travel and ns.travel.nodes or {}) do
        if n.c == c and n.f:find(fac, 1, true) then
            local d = math.sqrt((n.x - x) ^ 2 + (n.y - y) ^ 2)
            if d <= maxd and (not bd or d < bd) then best, bd = id, d end
        end
    end
    return best
end
local function NodeByName(name)
    local fac = Faction()
    for id, n in pairs(ns.travel and ns.travel.nodes or {}) do
        if n.n == name and n.f:find(fac, 1, true) then return id end
    end
end
-- seconds from one flight master to another: learned (exact), else from the flight's length,
-- else the quickest chain of flights in the data
local function FlightSeconds(a, b)
    local lt = DB().flightTimes or {}
    if lt[a .. ">" .. b] then return lt[a .. ">" .. b], true end
    local data = ns.travel
    if not (data and data.flights) then return nil end
    local dist, done = { [a] = 0 }, {}
    while true do
        local u, du
        for v, d in pairs(dist) do if not done[v] and (not du or d < du) then u, du = v, d end end
        if not u then return nil end
        if u == b then return du end
        done[u] = true
        for v, f in pairs(data.flights[u] or {}) do
            local nd = du + (lt[u .. ">" .. v] or f.s)
            if not dist[v] or nd < dist[v] then dist[v] = nd end
        end
    end
end
-- the flight picked on the flight map: from where, to where
local picked
local function PickTaxi(slot)
    if not (TaxiNodeName and NumTaxiNodes) then return end
    local from
    for i = 1, NumTaxiNodes() do
        if TaxiNodeGetType and TaxiNodeGetType(i) == "CURRENT" then from = TaxiNodeName(i) end
    end
    picked = { t = GetTime(), from = from and NodeByName(from), name = TaxiNodeName(slot) }
    picked.to = picked.name and NodeByName(picked.name)
end
-- (batch 32) the last flight NavKit watched and what came of it, for /omw travel times
local lastFlight
-- (batch 32) a landing whose flight master isn't found at once (your position can be unreadable for
-- a moment as you land) is looked for again for LAND_TRY seconds; then the flight you picked on the
-- flight map is taken as where you landed.
local LAND_TRY = 10
local landing
-- The way a flight really goes, from your own flights: your place every REC_DT seconds in the air,
-- thinned to REC_TOL yards, saved for the account in db.flightPaths["from>to"] = "x y x y ..." (world
-- yards, whole numbers) when the flight is complete: it starts and ends at its flight masters and has no
-- gap. The lines on the maps use it instead of the game data's path points. The newest flight wins.
local REC_DT, REC_TOL, REC_GAP, REC_END = 0.25, 2, 150, 150
local rec                        -- the flight being recorded: { c, x1, y1, x2, y2, ..., bad = why it won't be saved }
local lastPath                   -- what came of the last recording, for /omw travel paths
local function Record()
    local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
    if onTaxi and rec and rec.done then rec = nil end          -- (a new flight)
    if not onTaxi and (not rec or rec.done) then return end
    if not (ns.Nav and ns.Nav.PlayerPos) then return end
    local m, px, py = ns.Nav.PlayerPos()
    if not m then return end                                  -- (a moment without a place: REC_GAP judges it)
    local c, x, y = ns.Nav.World(m, px, py)
    if not (c and x and y) then return end
    if not rec then rec = { c = c } end
    if not onTaxi then rec.done = true end                     -- (landed: this last place, then no more)
    local n = #rec
    if c ~= rec.c then rec.bad = "it changed continent" return end
    if n > 0 then
        local d = math.sqrt((x - rec[n - 1]) ^ 2 + (y - rec[n]) ^ 2)
        if d < 1 then return end
        if d > REC_GAP then rec.bad = "a gap in it" end
    end
    rec[n + 1], rec[n + 2] = x, y
end
-- the points of P (x, y pairs) that keep the line within `tol` yards of all of them (Douglas-Peucker)
local function Thin(P, tol)
    local n = #P / 2
    local keep, stack = { [1] = true, [n] = true }, { { 1, n } }
    while #stack > 0 do
        local s = table.remove(stack)
        local a, b = s[1], s[2]
        local ax, ay = P[a * 2 - 1], P[a * 2]
        local vx, vy = P[b * 2 - 1] - ax, P[b * 2] - ay
        local l2 = vx * vx + vy * vy
        local bi, bd = nil, tol * tol
        for i = a + 1, b - 1 do
            local wx, wy = P[i * 2 - 1] - ax, P[i * 2] - ay
            local t = l2 > 0 and math.max(0, math.min(1, (wx * vx + wy * vy) / l2)) or 0
            local d = (wx - vx * t) ^ 2 + (wy - vy * t) ^ 2
            if d > bd then bi, bd = i, d end
        end
        if bi then
            keep[bi] = true
            stack[#stack + 1], stack[#stack + 2] = { a, bi }, { bi, b }
        end
    end
    local out = {}
    for i = 1, n do
        if keep[i] then out[#out + 1] = ("%d %d"):format(math.floor(P[i * 2 - 1] + 0.5), math.floor(P[i * 2] + 0.5)) end
    end
    return out
end
local function SavePath(r, a, b)
    local N = ns.travel and ns.travel.nodes or {}
    local na, nb = N[a], N[b]
    local why = not r and "nothing recorded" or r.bad or (#r < 20 and "too short") or nil
    if not why and not (na and nb and na.c == r.c and nb.c == r.c) then why = "a flight master not found" end
    if not why and (r[1] - na.x) ^ 2 + (r[2] - na.y) ^ 2 > REC_END * REC_END then why = "its start is missing" end
    if not why and (r[#r - 1] - nb.x) ^ 2 + (r[#r] - nb.y) ^ 2 > REC_END * REC_END then why = "its end is missing" end
    if why then lastPath = "not saved (" .. why .. ")" return end
    local P = Thin(r, REC_TOL)
    local db = DB()
    db.flightPaths = db.flightPaths or {}
    db.flightPaths[a .. ">" .. b] = table.concat(P, " ")
    lastPath = ("saved (%d points)"):format(#P)
end
-- the line of a flight you have flown, as a ride's line, or nil
function T.FlownLine(a, b, c)
    local s = a and b and DB().flightPaths and DB().flightPaths[a .. ">" .. b]
    if type(s) ~= "string" then return nil end
    local line = {}
    for x, y in s:gmatch("(%-?%d+) (%-?%d+)") do line[#line + 1] = { c = c, x = tonumber(x), y = tonumber(y) } end
    return #line >= 2 and line or nil
end

local function SaveFlight(f0, to, sec, how)
    local name = function(id) local n = id and ns.travel and ns.travel.nodes and ns.travel.nodes[id] return n and n.n or "?" end
    if f0.from and to and to ~= f0.from and sec > 15 and sec < 3600 then
        local db = DB()
        db.flightTimes = db.flightTimes or {}
        local k = f0.from .. ">" .. to
        local old = db.flightTimes[k]
        db.flightTimes[k] = math.floor((type(old) == "number" and (old + sec) / 2 or sec) + 0.5)
        lastFlight = ("%s to %s, %d s: saved (%s)."):format(name(f0.from), name(to), math.floor(sec + 0.5), how)
        SavePath(f0.path, f0.from, to)
    else
        lastFlight = ("%s to %s, %d s: not saved (%s)."):format(name(f0.from), name(to), math.floor(sec + 0.5),
            not f0.from and "no flight master found where it took off" or not to and "no flight master found where it landed"
            or to == f0.from and "landed where it took off" or "too short or too long")
        lastPath = "not saved"
    end
end
local groundAt
local function WatchFlight()
    local onTaxi = UnitOnTaxi and UnitOnTaxi("player")
    if onTaxi and not flying then
        local p = picked and GetTime() - picked.t < 15 and picked or nil
        picked = nil
        landing = nil
        -- (where you took off: the flight master by you, else the one the flight map said you're at)
        flying = { t = GetTime(), from = NearestNode(80) or (p and p.from), name = p and p.name, to = p and p.to }
        -- (a /reload in the air loses which flight was picked: it's kept in the saved settings while it lasts)
        local kept, wall = DB().inFlight, time and time() or 0
        if not p and type(kept) == "table" and kept.who == CharKey() and wall - (kept.at or 0) < 1800 then
            flying.from, flying.to, flying.name = kept.from, kept.to, kept.name
            flying.t, flying.resumed = GetTime() - (wall - kept.at), true
        end
        DB().inFlight = flying.to and { who = CharKey(), at = wall - math.floor(GetTime() - flying.t), from = flying.from, to = flying.to, name = flying.name } or nil
        if flying.to and flying.from then flying.total, flying.exact = FlightSeconds(flying.from, flying.to) end
    elseif not onTaxi and flying then
        flying.path, rec = rec, nil
        DB().inFlight = nil
        landing = { f0 = flying, sec = GetTime() - flying.t, t = GetTime() }
        flying = nil
    end
    if not onTaxi and not flying and DB().inFlight then        -- (landed while logged out)
        groundAt = groundAt or GetTime()
        if GetTime() - groundAt > 10 then DB().inFlight = nil end
    else groundAt = nil end
    if landing and not onTaxi then
        local to = NearestNode(150)
        if to then
            SaveFlight(landing.f0, to, landing.sec, "landed by its flight master")
            landing = nil
        elseif GetTime() - landing.t > LAND_TRY then
            SaveFlight(landing.f0, landing.f0.to, landing.sec, "the flight you picked")
            landing = nil
        end
    end
end
-- The flight you're on, for the trip: { t, from, to, name, total } (from and to: flight master ids, nil when
-- not known), or nil when not in the air (or not seen yet: this runs a moment after take-off).
function T.Flying() return UnitOnTaxi and UnitOnTaxi("player") and flying or nil end
-- ...and as a step of a plan, like T.Plan's, whatever flight it is: from the flight master it left to the one
-- it lands at, with the line and time a planned flight there has. nil when where it lands isn't known.
function T.FlightStep(here)
    local f = T.Flying()
    local N = ns.travel and ns.travel.nodes or {}
    local a, b = f and N[f.from], f and N[f.to]
    if not b then return nil end
    local step
    if a and a.c == b.c then
        for _, st in ipairs(T.Plan({ c = a.c, x = a.x, y = a.y }, { c = b.c, x = b.x, y = b.y },
            { allFlights = true, force = true, on = function(k) return k == "flight" end }) or {}) do
            if st.ride == "flight" and st.toName == b.n and st.fromId == f.from then step = st end
        end
    end
    step = step or { ride = "flight", c = b.c, x = b.x, y = b.y, z = b.z, name = "Fly to " .. b.n, toName = b.n, fromId = f.from }
    if not (step.line and step.line[2]) then
        local o = a and a.c == b.c and a or here
        step.line = f.from and T.FlownLine(f.from, f.to, b.c) or o and { { c = o.c, x = o.x, y = o.y }, { c = b.c, x = b.x, y = b.y } } or nil
    end
    step.s, step.exact = f.total or step.s or 0, f.exact or nil
    return step, a and { c = a.c, x = a.x, y = a.y, z = a.z } or here
end
-- seconds since you took off (nil when not on a flight NavKit saw start)
function T.FlightElapsed() return flying and (GetTime() - flying.t) or nil end

----------------------------------------------------------------------
-- In transit: on a flight, boat or zeppelin, where to and how long is left, with or without a trip.
-- A flight is UnitOnTaxi. A boat or zeppelin gives no sign on this client, so: you move clearly
-- faster than your own speed, along a ship's line and in its direction. Its time left is the
-- ship's time to its next stop, by the share of that stretch still ahead.
----------------------------------------------------------------------
local SHIP_NEAR, SHIP_COS, SHIP_FAST, SHIP_JUMP, SHIP_HOLD, SHIP_DOCKED = 150, 0.5, 4, 150, 6, 3
-- (batch 50: looked at every SHIP_DT seconds, was 1, and sure after this many looks in a row: fewer
-- when your trip has such a ride now or next. It used to take 3 to 4 seconds from when it moved.)
local SHIP_DT, SHIP_SURE, SHIP_TRIP = 0.5, 4, 2
local lastPos, sailing
local paths = {}
local function ShipPath(sh)
    local p = paths[sh]
    if p then return p end
    p = { stop = {} }
    for i = 1, #sh.p - 2, 3 do p[#p + 1] = { x = sh.p[i], y = sh.p[i + 1], c = sh.p[i + 2] } end
    for k, st in ipairs(sh.stops) do
        local bi, bd
        for i, q in ipairs(p) do
            if q.c == st.c then
                local d = D(q, st)
                if not bd or d < bd then bi, bd = i, d end
            end
        end
        if bi then p.stop[bi] = k end
    end
    paths[sh] = p
    return p
end
-- the stretch of a ship's line you're on, heading (hx, hy): the point index, how far along it
-- (0 to 1) and how far from it you are
local function OnShip(sh, c, x, y, hx, hy)
    local p = ShipPath(sh)
    local bi, bt, bd
    for i = 1, #p do
        local a, b = p[i], p[i % #p + 1]
        if a.c == c and b.c == c then
            local dx, dy = b.x - a.x, b.y - a.y
            local len = math.sqrt(dx * dx + dy * dy)
            if len > 0 and len < SHIP_GAP and (dx * hx + dy * hy) / len >= SHIP_COS then
                local t = math.max(0, math.min(1, ((x - a.x) * dx + (y - a.y) * dy) / (len * len)))
                local d = D({ x = a.x + dx * t, y = a.y + dy * t }, { x = x, y = y })
                if d <= SHIP_NEAR and (not bd or d < bd) then bi, bt, bd = i, t, d end
            end
        end
    end
    return bi, bt, bd
end
-- seconds to the next stop and that stop's name
local function ShipLeft(sh, i, t)
    local p = ShipPath(sh)
    local n = #p
    local function step(k)
        local a, b = p[k], p[k % n + 1]
        local d = a.c == b.c and D(a, b) or 0
        return d < SHIP_GAP and d or 0              -- (no distance across a loading screen)
    end
    local ahead, j, to = step(i) * (1 - t), i % n + 1, nil
    for _ = 1, n do
        if p.stop[j] then to = p.stop[j] break end
        ahead = ahead + step(j)
        j = j % n + 1
    end
    if not to then return nil end
    local from = (to - 2) % #sh.stops + 1
    local whole, k = 0, i
    for _ = 1, n do                                    -- (back to the stop it left)
        if p.stop[k] == from then break end
        k = (k - 2) % n + 1
    end
    for _ = 1, n do
        whole = whole + step(k)
        k = k % n + 1
        if p.stop[k] == to then break end
    end
    if whole <= 0 or not sh.s[from] then return nil end
    return sh.s[from] * math.min(1, ahead / whole), sh.stops[to].n, to
end
local function WatchShip()
    local now = GetTime()
    -- (batch 44) a zeppelin that has stopped at a tower: you're on its platform, not on the ground
    -- (batch 65: not after you fell or swam off your trip's zeppelin: you landed where you fell)
    local AL = ns.Aboard and ns.Aboard.last
    local fell = AL and (AL.why == "fall" or AL.why == "swim") and AL.t and now - AL.t < 30
    if sailing and sailing.sh.k == "zeppelin" and not sailing.docked and now - sailing.seen > SHIP_DOCKED and lastPos then
        sailing.docked = true

        local FL = ns.Floors
        for _, st in ipairs(sailing.sh.stops) do
            if not fell and st.c == lastPos.c and D(st, lastPos) <= 45 and FL and FL.Deck and not (FL.Current() and not FL.Unknown()) then
                local x, y, z = FL.Deck(st.c, st.x, st.y, st.z)
                if x then FL.OnDeck(st.c, x, y, z) end
            end
        end
    end
    if sailing and now - sailing.seen > SHIP_HOLD then sailing = nil end
    if UnitOnTaxi and UnitOnTaxi("player") then lastPos, sailing = nil, nil return end
    local m, px, py
    if ns.Nav and ns.Nav.PlayerPos then m, px, py = ns.Nav.PlayerPos() end
    if not m then lastPos = nil return end
    local c, x, y = ns.Nav.World(m, px, py)
    if not c then lastPos = nil return end
    local was = lastPos
    lastPos = { c = c, x = x, y = y, t = now }
    if not was or was.c ~= c or now - was.t <= 0 then return end
    local moved = D(was, lastPos)
    local own = GetUnitSpeed and GetUnitSpeed("player")
    if issecretvalue and issecretvalue(own) then own = nil end
    if moved > SHIP_JUMP or moved / (now - was.t) <= (own or RUN_SPEED) + SHIP_FAST then return end
    local hx, hy = (x - was.x) / moved, (y - was.y) / moved
    local best, bi, bt, bd
    for _, sh in ipairs(ns.travel and ns.travel.ships or {}) do
        local i, t, d = OnShip(sh, c, x, y, hx, hy)
        -- (the ship you were on is kept while it still fits: lines run together near the docks)
        if d and sailing and sailing.sh == sh then d = d - SHIP_NEAR / 2 end
        if d and (not bd or d < bd) then best, bi, bt, bd = sh, i, t, d end
    end
    if not best then return end
    local hits = sailing and sailing.sh == best and sailing.hits + 1 or 1
    local left, name, to = ShipLeft(best, bi, bt)
    if left then sailing = { sh = best, hits = hits, seen = now, left = left, name = name, to = to } end
end

-- (batch H) the boat or zeppelin you're riding (no trip needed), once sure: its ship and the stop it left
-- and is heading for. nil: not riding one.
function T.Sailing()
    local sg = sailing
    -- (seen carried within the last 1.5 s: WatchShip looks every SHIP_DT seconds)
    if not (sg and sg.hits >= SHIP_TRIP and GetTime() - sg.seen <= 1.5 and sg.to) then return nil end
    return sg.sh, (sg.to - 2) % #sg.sh.stops + 1, sg.to
end

local function TripRide(kind)
    local r = ns.Nav and ns.Nav.Route and ns.Nav.Route()
    for j = r and r.idx or 1, r and r.idx + 1 or 0 do
        if r.stops[j] and r.stops[j].ride == kind then return true end
    end
    return false
end

-- nil, or { kind = "flight"|"boat"|"zeppelin", title, time }
function T.InTransit()
    if UnitOnTaxi and UnitOnTaxi("player") then
        local time = ""
        if flying and flying.total then
            time = "Lands in " .. ns.ShortTime(math.max(1, flying.total - (GetTime() - flying.t)), flying.exact)
        elseif flying then
            time = ns.ShortTime(GetTime() - flying.t, true) .. " so far"
        end
        return { kind = "flight", title = flying and flying.name and ("In Flight to " .. flying.name) or "In Flight", time = time }
    end
    if sailing and sailing.hits >= (TripRide(sailing.sh.k) and SHIP_TRIP or SHIP_SURE) and GetTime() - sailing.seen <= SHIP_HOLD then
        local left = math.max(1, sailing.left - (GetTime() - sailing.seen))
        return { kind = sailing.sh.k, title = ("On the %s to %s"):format(sailing.sh.k == "zeppelin" and "Zeppelin" or "Boat", sailing.name),
            time = "Arrives in " .. ns.ShortTime(left), left = left }
    end
end

-- With no trip and no compass up: one slim line where the compass sits
local pill
local function ShowPill()
    local tr = T.InTransit()
    local arrow = ns.ArrowFrame and ns.ArrowFrame(false)
    if not tr or (ns.Nav and ns.Nav.Route and ns.Nav.Route()) or (arrow and arrow:IsShown()) then
        if pill then pill:Hide() end
        return
    end
    arrow = arrow or (ns.ArrowFrame and ns.ArrowFrame(true))
    if not arrow then return end
    if not pill then
        pill = CreateFrame("Frame", "OpenMapNavKitTransit", UIParent)
        pill:SetFrameStrata("MEDIUM")
        pill:SetHeight(22)
        pill:SetPoint("TOP", arrow, "TOP", 0, -16)
        pill.edge = ns.RoundShape(pill, -7, 0, 0, 0)
        pill.fill = ns.RoundShape(pill, -6, 1, 0, 0)
        pill.text = pill:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        pill.text:SetPoint("CENTER")
    end
    local ar, ag, ab = ns.AccentRGB()
    local look = ns.ThemeLook and ns.ThemeLook()
    local bg = look and look.bg
    ns.PaintShape(pill.fill, 0.04, 0.04, 0.05, bg and math.max(0.45, bg[4]) or 0.6)
    ns.PaintShape(pill.edge, ar, ag, ab, 0.45)
    local hex = ("|cff%02x%02x%02x"):format(ar * 255, ag * 255, ab * 255)
    pill.text:SetText(tr.title .. (tr.time ~= "" and ("   " .. hex .. tr.time .. "|r") or ""))
    pill:SetWidth(pill.text:GetStringWidth() + 24)
    pill:Show()
end

----------------------------------------------------------------------
-- Events: learn flight points from the flight map, riding speed while mounted
----------------------------------------------------------------------
function ns.InitTravel()
    local f = CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "TAXIMAP_OPENED")
    pcall(f.RegisterEvent, f, "SKILL_LINES_CHANGED")
    f:SetScript("OnEvent", function(_, ev)
        if ev == "SKILL_LINES_CHANGED" then ridingGuess = nil return end
        pcall(LearnTaxi)
    end)
    if hooksecurefunc and TakeTaxiNode then
        hooksecurefunc("TakeTaxiNode", function(slot) pcall(PickTaxi, slot) end)
    end
    local acc, shipAcc, recAcc = 0, 0, 0
    f:SetScript("OnUpdate", function(_, e)
        acc, shipAcc, recAcc = acc + e, shipAcc + e, recAcc + e
        if recAcc >= REC_DT then
            recAcc = 0
            pcall(Record)
        end
        if shipAcc >= SHIP_DT then
            shipAcc = 0
            pcall(WatchShip)
        end
        if acc < 1 then return end
        acc = 0
        pcall(WatchFlight)
        pcall(ShowPill)
        if IsMounted and IsMounted() and not (UnitOnTaxi and UnitOnTaxi("player")) and GetUnitSpeed then
            local s = GetUnitSpeed("player")
            if issecretvalue and issecretvalue(s) then s = nil end
            if s and s > RUN_SPEED + 0.5 and s < 30 and not (IsSwimming and IsSwimming()) then
                local db = DB()
                db.mountSpeed = db.mountSpeed or {}
                local k = CharKey()
                if not db.mountSpeed[k] or s > db.mountSpeed[k] then db.mountSpeed[k] = s end
            end
        end
    end)
end

-- /omw travel why: for the leg you're on, the walk, the flight masters near each end, and the best
-- plan with what you know against the best with every flight master learned
function T.Why()
    local from, to, name = nil, nil, nil
    if ns.Nav and ns.Nav.LegEnds then from, to, name = ns.Nav.LegEnds() end
    if not (from and to) then ns.Print("No route, or your position can't be read here.") return end
    local known = Known()
    local fac = Faction()
    local speed = T.Speed()
    local function nearest(p)
        local best, bd
        for _, n in pairs(ns.travel and ns.travel.nodes or {}) do
            if n.c == p.c and n.f:find(fac, 1, true) then
                local d = D(n, p)
                if not bd or d < bd then best, bd = n, d end
            end
        end
        return best, bd
    end
    ns.Print(("Travel for the leg to %s:"):format(ns.OneLine and ns.OneLine(name or "the stop") or (name or "the stop")))
    local own = DB().mountSpeed and DB().mountSpeed[CharKey()]
    local src = (own and own > RUN_SPEED) and "your mount, as last seen" or (RidingGuess() and "a guess from your riding skill") or "running"
    ns.Print(("1. Flight paths %s. Walking speed %.1f yd/s (%s). Walking there: %s."):format(T.On("flight") and "on" or "off",
        speed, src, from.c == to.c and T.Minutes(D(from, to) * WALK_DETOUR / speed) or "not possible"))
    local a, da = nearest(from)
    local b, db = nearest(to)
    if a then ns.Print(("2. Nearest flight master to you: %s, %s away, %s."):format(a.n, ns.FmtDist(da), known[a.n] and "learned" or "NOT learned")) end
    if b then ns.Print(("3. Nearest flight master to the stop: %s, %s away, %s."):format(b.n, ns.FmtDist(db), known[b.n] and "learned" or "NOT learned")) end
    local steps, total, walk = T.Plan(from, to, {})
    local steps2, total2 = T.Plan(from, to, { allFlights = true })
    local function desc(st, tot)
        if not st then return "walk (" .. T.Minutes(walk) .. ")" end
        local r = {}
        for _, x in ipairs(st) do if x.ride then r[#r + 1] = x.name end end
        return table.concat(r, ", then ") .. " (" .. T.Minutes(tot) .. ")"
    end
    ns.Print("4. Best with what you know: " .. desc(steps, total) .. ".")
    ns.Print("5. Best with every flight master learned: " .. desc(steps2, total2) .. ".")
    local cc = T.CloseCall()
    ns.Print(("6. A plan with a flight is used when it is faster than walking, or close: %s. Other plans must save %d seconds over walking. Flight masters known: %d (OnMyWay GPS and OpenMap)."):format(
        (cc and cc.pct > 0) and ("at most %d%% or %d seconds slower, whichever is more (Options > Travel Types)"):format(math.floor(cc.pct * 100 + 0.5), cc.sec)
            or "close calls are off, so it must save " .. GAIN .. " seconds too",
        GAIN, KnownCount()))
end

-- /omw travel
function T.Command(rest)
    rest = strlower(strtrim(rest or ""))
    local kind, onoff = rest:match("^(%S+)%s+(%S+)$")
    if kind and (onoff == "on" or onoff == "off") then
        for _, k in ipairs(T.KINDS) do
            if k.key == kind then T.Set(kind, onoff == "on") return end
        end
    end
    if rest == "why" and ns.Debug and ns.Debug.On() then T.Why() return end
    if rest == "times" then
        -- (batch 32) the flights NavKit has timed, and what came of the last one it watched
        local lt = DB().flightTimes or {}
        local nodes = ns.travel and ns.travel.nodes or {}
        local list = {}
        for k, sec in pairs(lt) do
            local a, b = k:match("^(%d+)>(%d+)$")
            local na, nb = nodes[tonumber(a)], nodes[tonumber(b)]
            list[#list + 1] = ("%s to %s: %d s"):format(na and na.n or a or "?", nb and nb.n or b or "?", tonumber(sec) or 0)
        end
        table.sort(list)
        if #list == 0 then ns.Print("No flights timed yet. Take a flight with OnMyWay GPS loaded and it's timed from take-off to landing.") end
        for _, l in ipairs(list) do ns.Print(l) end
        ns.Print("Last flight watched: " .. (lastFlight or "none since you logged in or reloaded."))
        return
    end
    if rest == "paths" or rest == "paths clear" then
        local db = DB()
        if rest == "paths clear" then
            db.flightPaths = nil
            ns.Print("Your flown paths are forgotten. Flight lines are drawn from the game's data again.")
            return
        end
        local nodes, list = ns.travel and ns.travel.nodes or {}, {}
        for k in pairs(db.flightPaths or {}) do
            local a, b = k:match("^(%d+)>(%d+)$")
            local na, nb = nodes[tonumber(a)], nodes[tonumber(b)]
            list[#list + 1] = ("%s to %s"):format(na and na.n or a or "?", nb and nb.n or b or "?")
        end
        table.sort(list)
        ns.Print(#list == 0 and "No flight paths learned yet. Take a flight from start to end and its line is drawn the way you flew."
            or ("Flight paths learned from your flights: %d."):format(#list))
        for _, l in ipairs(list) do ns.Print(l) end
        ns.Print("Last flight's path: " .. (lastPath or "none since you logged in or reloaded") .. ".  /omw travel paths clear  forgets them all.")
        return
    end
    local n = KnownCount()
    local parts = {}
    for _, k in ipairs(T.KINDS) do parts[#parts + 1] = k.key .. " " .. (T.On(k.key) and "on" or "off") end
    ns.Print("Travel in routes: " .. table.concat(parts, ", ") .. ".")
    ns.Print(("Flight points known: %d. Speed used for walking: %.1f yd/s%s."):format(n, T.Speed(),
        T.Speed() > RUN_SPEED and " (your mount)" or ""))
    if not ns.travel then ns.Print("|cffff5555Travel data missing|r (Data\\Travel.lua).") end
    ns.Print("/omw travel <flight|boat|zeppelin|tram|teleport|hearth|lift|swim> <on|off>.  /omw travel times  lists the flights OnMyWay GPS has timed.  /omw travel paths  lists the flight paths learned from your flights.")
end

----------------------------------------------------------------------
-- The Travel menu: a small checkbox list (round button, Route window, Options)
----------------------------------------------------------------------
local menu
local function BuildMenu()
    menu = CreateFrame("Frame", "OpenMapNavKitTravelMenu", UIParent, "BackdropTemplate")
    -- (above the map, and a strata under the tooltips, so its tips draw over the check boxes)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetToplevel(true)
    menu:SetClampedToScreen(true)
    menu:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 14,
        insets = { left = 4, right = 4, top = 4, bottom = 4 },
    })
    menu:SetSize(250, 140 + #T.KINDS * 24)
    menu:EnableMouse(true)
    ns.TitleBar(menu, { h = 24 })
    local t = menu:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("LEFT", menu.navBar, "LEFT", 8, 0)
    t:SetText("Travel Types")
    menu.boxes = {}
    for i, k in ipairs(T.KINDS) do
        local b = CreateFrame("CheckButton", nil, menu, "UICheckButtonTemplate")
        b:SetSize(24, 24)
        b:SetPoint("TOPLEFT", 10, -28 - (i - 1) * 24)
        local ic = b:CreateTexture(nil, "OVERLAY")
        ic:SetSize(16, 16)
        ic:SetPoint("LEFT", b, "RIGHT", 2, 0)
        ic:SetTexture(ICONS[k.key] or "Interface\\Icons\\INV_Misc_QuestionMark")
        ic:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        local l = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        l:SetPoint("LEFT", ic, "RIGHT", 4, 0)
        l:SetText(k.label)
        b:SetScript("OnClick", function(self) T.Set(k.key, self:GetChecked() and true or false) end)
        b:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText(k.label)
            GameTooltip:AddLine(k.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b.key = k.key
        menu.boxes[#menu.boxes + 1] = b
    end
    -- how strongly walking routes keep to roads: click to switch
    local rl = menu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    rl:SetPoint("TOPLEFT", 14, -36 - #T.KINDS * 24)
    rl:SetText("Prefer Roads:")
    local rb = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
    rb:SetSize(222, 22)                -- (on its own line, the full width: the longest choice fits)
    rb:SetPoint("TOPLEFT", rl, "BOTTOMLEFT", -2, -4)
    rb:SetScript("OnClick", function()
        local list, cur = ns.ROAD_PREFS, ns.RoadPref().key
        for i, p in ipairs(list) do
            if p.key == cur then ns.SetRoadPref(list[i % #list + 1].key) break end
        end
    end)
    rb:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Prefer Roads")
        GameTooltip:AddLine("Click: switch between None, Strong and Roads whenever possible.", 1, 1, 1, true)
        GameTooltip:AddLine("Stronger: routes keep to roads even when cutting across would be shorter.", 0.8, 0.8, 0.8, true)
        GameTooltip:Show()
    end)
    rb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    menu.roads = rb
    -- waiting for a Hearthstone on cooldown: click to cycle Off / 2 / 5 / 10 min (same setting as Options > Travel)
    local H = ns.Hearth
    if H then
        local wl = menu:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        wl:SetPoint("TOPLEFT", rb, "BOTTOMLEFT", 2, -8)
        wl:SetText("Wait For Hearthstone:")
        local wb = CreateFrame("Button", nil, menu, "UIPanelButtonTemplate")
        wb:SetSize(222, 22)
        wb:SetPoint("TOPLEFT", wl, "BOTTOMLEFT", -2, -4)
        wb:SetScript("OnClick", function()
            local cur = H.WaitMinutes()
            local list = H.WAITS
            local nxt = list[1]
            for i, m in ipairs(list) do if m == cur then nxt = list[i % #list + 1] break end end
            if ns.db then ns.db.hearthWait = nxt end
            if ns.RefreshTravelMenu then ns.RefreshTravelMenu() end
            if ns.SyncOptions then ns.SyncOptions() end
        end)
        wb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Wait For the Hearthstone If Under")
            GameTooltip:AddLine("Click: switch between Off, 2, 5 and 10 minutes.", 1, 1, 1, true)
            GameTooltip:AddLine("If the Hearthstone has less cooldown left than this, the route waits for it instead of walking or flying. Off: it is never waited for.", 0.8, 0.8, 0.8, true)
            GameTooltip:Show()
        end)
        wb:SetScript("OnLeave", function() GameTooltip:Hide() end)
        menu.wait = wb
    end
    local x = CreateFrame("Button", nil, menu, "UIPanelCloseButton")
    x.navKind = "close"
    x:SetSize(18, 18)
    x:SetPoint("RIGHT", menu.navBar, "RIGHT", -3, 0)
    if ns.StyleIcon then ns.StyleIcon(x) end
    if UISpecialFrames then tinsert(UISpecialFrames, "OpenMapNavKitTravelMenu") end
    -- (closes by itself a while after the mouse leaves it)
    local idle = 0
    menu:SetScript("OnUpdate", function(self, e)
        if self:IsMouseOver() or (self.anchor and self.anchor:IsMouseOver()) then idle = 0 return end
        idle = idle + e
        if idle > 3 then self:Hide() end
    end)
    menu:Hide()
    if ns.HookWindowAlpha then ns.HookWindowAlpha() end
end

function ns.RefreshTravelMenu()
    if not menu then return end
    for _, b in ipairs(menu.boxes) do b:SetChecked(T.On(b.key)) end
    if menu.roads and ns.RoadPref then menu.roads:SetText(ns.RoadPref().label) end
    if menu.wait and ns.Hearth then
        local m = ns.Hearth.WaitMinutes()
        menu.wait:SetText(m == 0 and "Off" or (m .. " Min"))
    end
end

function ns.ToggleTravelMenu(anchor)
    if not menu then BuildMenu() end
    if menu:IsShown() and menu.anchor == anchor then menu:Hide() return end
    menu.anchor = anchor
    menu:ClearAllPoints()
    if anchor then ns.PlacePopup(menu, anchor) else menu:SetPoint("CENTER") end
    ns.RefreshTravelMenu()
    menu:Show()
    menu:Raise()      -- (over the menu it was opened from)
end
