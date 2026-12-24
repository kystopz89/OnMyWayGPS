-- OpenMap NavKit: walking routes over the walk grid (on by default since batch 51; /omw grid off).
-- Data: the add-on OnMyWayGPS_Grid, loaded only while the setting is on (WalkGrid0.lua / WalkGrid1.lua, Tools\roads\walkgrid: gen_world.py, build_world.py), made
-- from the game client's own collision: the ground, water, buildings with their furniture, and props.
-- 4-yard cells, each with 0..8 nodes (stacked floors, or the two sides of a wall through the cell);
-- node id = cell * 8 + k, cell = row * WC + col. 32 x 32-cell clusters with their entrances and the
-- walking cost between entrances. A search goes over the entrances first (HPA*), then over the cells
-- inside each cluster on that way, then straightens the line on the 2-yard columns (a straight line
-- must stay on its node's columns and step only over links). Pieces that don't join (an island, a
-- yard walled in) are known from the data, so such a search ends at once.
local _, ns = ...
local WG = {}
ns.WalkGrid = WG

local floor, sqrt, abs, min, max = math.floor, math.sqrt, math.abs, math.min, math.max
local P2 = {}
for i = 0, 8 do P2[i] = 2 ^ i end
local function has(m, k) return m and floor(m / P2[k]) % 2 == 1 end

local ORTH, DIAG = 4, 4 * sqrt(2)
local SWIM = { [0] = 1.5, [1] = 25 }     -- a swim step counts this much (Swimming on / off)
-- City canals (Undercity's and Stormwind's; boxes in world yards: x, x, y, y): the clusters there count a swim step
-- as with Swimming off, so a walk takes the bridge. A swim is still taken when it saves CANAL_YD yards and
-- CANAL_SHARE of the walk, or when there is no dry way.
local CITY = { [0] = { { 1290, 1850, -10, 490 }, { -9100, -8330, 330, 1130 } } }
local CANAL_YD, CANAL_SHARE = 60, 0.3
local LIFT_COST = 150                    -- a lift ride (waiting included), as yards walked
local MAX_DECODED = 600                  -- clusters kept unpacked between searches (memory)
WG.stats = {}

local GS = {}                            -- per continent
local G                                  -- the one in use
local ceder                              -- (job time check of the running search, or nil)
local cityOn = true                      -- city canals cost a lot (false during the search that may swim them)
local yieldCount = 0
local function Pause()
    yieldCount = yieldCount + 1
    if ceder and yieldCount % 128 == 0 and coroutine.running() and ceder() then
        local g, city = G, cityOn        -- (a click on the map may look up another continent meanwhile)
        cityOn = true
        coroutine.yield()
        G, cityOn = g, city
    end
end

function WG.On() return ns.db and ns.db.walkGrid and true or false end
-- The data is its own add-on, loaded on demand: at login with the setting on, or when it's switched
-- on. Without it (missing, switched off in the AddOns list) the usual routes are used.
local loadTried = false
function WG.Load()
    if ns.walkgrid then return true end
    if loadTried then return false end
    loadTried = true
    local load = C_AddOns and C_AddOns.LoadAddOn or LoadAddOn
    local ok, loaded, reason
    if load then ok, loaded, reason = pcall(load, "OnMyWayGPS_Grid") end
    ns.walkgrid = OpenMapNavKitGridData and OpenMapNavKitGridData.walkgrid or nil
    if ns.walkgrid then return true end
    ns.Problem(("Collision Routes is on, but its map data didn't load (%s), so the usual routes are used. Check that \"OnMyWay GPS: Collision Routes\" is switched on in the AddOns list.")
        :format(tostring(not ok and loaded or reason or "not found")))
    return false
end
function WG.Set(on)
    if not ns.db then return end
    ns.db.walkGrid = on and true or nil
    loadTried = false
    if on then WG.Load() end
    -- (the walks of the route you're on are worked out again, as with Prefer Roads)
    if ns.Nav and ns.Nav.ResetAllPaths then ns.Nav.ResetAllPaths() end
end
function WG.Has(c)
    if WG.On() and not ns.walkgrid then WG.Load() end
    return ns.walkgrid and ns.walkgrid[c] and true or false
end

local function Use(c)
    local d = ns.walkgrid and ns.walkgrid[c]
    if not d then G = nil return false end
    local S = GS[c]
    if not S or S.nDecoded > MAX_DECODED then
        S = { d = d, done = {}, D = {}, absC = {}, comp = {}, doneA = {}, part = {}, aflag = {}, alist = {}, intra = { [0] = {}, [1] = {} }, dry = {}, lift = {},
              WC = d.WC, HC = d.HC, CL = d.CL, WK = d.WK, HK = d.HK, N1 = d.N1, W1 = d.W1, nDecoded = 0 }
        local L = d.lifts
        for i = 1, #L - 1, 2 do S.lift[L[i]] = L[i + 1]; S.lift[L[i + 1]] = L[i] end
        -- (batch X) both ends of the links that are no lift but a short climb too steep to walk, the only way
        -- up to a hilltop or ledge (build_world.py climbs): used with lifts off too, drawn dotted
        S.climb = {}
        for _, u in ipairs(d.climb or {}) do S.climb[u] = true end
        S.pc, S.pcn = {}, 0                      -- (PieceOf's answers)
        S.unreach = {}
        for _, k in ipairs(d.unreach or {}) do S.unreach[k] = true end
        S.cut = {}
        for _, k in ipairs(d.cut or {}) do S.cut[k] = true end
        S.city = {}
        for _, b in ipairs(CITY[c] or {}) do
            local size = S.CL * 4
            for r = floor((S.N1 - b[2]) / size), floor((S.N1 - b[1]) / size) do
                for k = floor((S.W1 - b[4]) / size), floor((S.W1 - b[3]) / size) do S.city[r * S.WK + k] = true end
            end
        end
        GS[c] = S
    end
    G = S
    return true
end

local function clusterOfCell(cell)
    local r, c = floor(cell / G.WC), cell % G.WC
    return floor(r / G.CL) * G.WK + floor(c / G.CL)
end
-- the swim mode (SWIM) that counts in cluster ci
local function modeIn(ci, mode) return (cityOn and G.city[ci]) and 1 or mode end

local B64 = {}
do
    local A = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for i = 1, 64 do B64[A:byte(i)] = i - 1 end
end
local char = string.char
local function unb64(s)
    local out, n = {}, 0
    for i = 1, #s - 3, 4 do
        local a, b, c, d = s:byte(i, i + 3)
        local v = B64[a] * 262144 + B64[b] * 4096 + (B64[c] or 0) * 64 + (B64[d] or 0)
        local x, y, z = floor(v / 65536), floor(v / 256) % 256, v % 256
        n = n + 1
        if d == 61 then out[n] = (c == 61) and char(x) or char(x, y)
        else out[n] = char(x, y, z) end
    end
    return table.concat(out)
end

-- length of one node's part of a stacked cell record, from its flag byte
local function nodeLen(rec, p, first)
    local fl = rec:byte(p)
    local zlen = (first or fl % 128 >= 64) and 2 or 1
    local mlen = (fl % 64 >= 32) and 2 or 1
    return 1 + zlen + mlen
end

-- a cluster's cells (unpacked only where a search walks)
local function decode(ci)
    G.done[ci] = true
    local blob = G.d.c[ci]
    if not blob then return end
    local t0 = debugprofilestop()
    G.nDecoded = G.nDecoded + 1
    local rl, rec = unb64(blob[1]), unb64(blob[2])
    local CL, WC, HC = G.CL, G.WC, G.HC
    local cr, cc = floor(ci / G.WK), ci % G.WK
    local R0, C0 = cr * CL, cc * CL
    local hcl, wcl = min(CL, HC - R0), min(CL, WC - C0)
    local total = hcl * wcl
    -- one byte per cell (0 none, 1..16 one node: 1 + road*8 + wet*4 + E*2 + S, 17 stacked) and, for stacked
    -- cells, where their record starts
    local parts, np_ = {}, 0
    local off = {}
    local idx, ri, pos = 0, 1, 1
    while idx < total do
        local b = rl:byte(ri)
        ri = ri + 1
        local sym, run = floor(b / 14), b % 14 + 1
        np_ = np_ + 1
        parts[np_] = string.rep(char(sym), run)
        if sym == 17 then
            for i = idx, idx + run - 1 do
                off[i] = pos
                local k = rec:byte(pos)
                local p = pos + 1
                for j = 0, k - 1 do p = p + nodeLen(rec, p, j == 0) end
                pos = p
            end
        end
        idx = idx + run
    end
    G.D[ci] = { sym = table.concat(parts), rec = rec, off = off, R0 = R0, C0 = C0, wcl = wcl }
    WG.stats.decodes = (WG.stats.decodes or 0) + 1
    WG.stats.decodeMs = (WG.stats.decodeMs or 0) + debugprofilestop() - t0
end

-- a cluster's entrances: region and piece, wet / road, the entrances across the border each one
-- joins, the costs between them inside the cluster (all the long-range search needs)
local function decodeAbs(ci)
    G.doneA[ci] = true
    local blob = G.d.c[ci]
    if not blob then return end
    local ab = unb64(blob[3])
    local CL, WC, WK = G.CL, G.WC, G.WK
    local R0, C0 = floor(ci / WK) * CL, (ci % WK) * CL
    local pos = 1
    local function varint()
        local v, m = 0, 1
        while true do
            local b = ab:byte(pos)
            pos = pos + 1
            if b < 128 then return v + b * m end
            v = v + (b - 128) * m
            m = m * 128
        end
    end
    local na = varint()
    local list, reg = {}, {}
    for i = 1, na do
        local v = ab:byte(pos) + ab:byte(pos + 1) * 256
        reg[i] = ab:byte(pos + 2)
        pos = pos + 3
        local lc8, k = floor(v / 8), v % 8
        local lr, lc = floor(lc8 / CL), lc8 % CL
        local u = ((R0 + lr) * WC + C0 + lc) * 8 + k
        list[i] = u
        G.absC[u] = ci
        G.comp[u] = varint()
        G.aflag[u] = ab:byte(pos)
        local np = ab:byte(pos + 1)
        pos = pos + 2
        local pl = {}
        for j = 1, np do
            local dr, lo, hi = ab:byte(pos, pos + 2)
            pos = pos + 3
            local cj = ci + (dr == 0 and 1 or dr == 1 and -1 or dr == 2 and WK or -WK)
            local lid = lo + hi * 256
            local lc8, kk = floor(lid / 8), lid % 8
            local R1, C1 = floor(cj / WK) * CL, (cj % WK) * CL
            pl[j] = ((R1 + floor(lc8 / CL)) * WC + C1 + lc8 % CL) * 8 + kk
        end
        G.part[u] = pl
    end
    G.alist[ci] = list
    local two = ab:byte(pos) == 1
    pos = pos + 1
    for mode = 0, (two and 1 or 0) do
        local T = G.intra[mode]
        for x = 1, na do
            for y = x + 1, na do
                if reg[x] == reg[y] then
                    local v = varint()
                    if v > 0 then
                        v = v - 1
                        local a, b = list[x], list[y]
                        T[a] = T[a] or {}
                        T[b] = T[b] or {}
                        local ta, tb = T[a], T[b]
                        ta[#ta + 1] = b; ta[#ta + 1] = v
                        tb[#tb + 1] = a; tb[#tb + 1] = v
                    end
                end
            end
        end
    end
    G.dry[ci] = not two
end

local function cellRef(cell)
    local WC, CL = G.WC, G.CL
    local r, c = floor(cell / WC), cell % WC
    if r < 0 or r >= G.HC or c < 0 then return 0 end
    local ci = floor(r / CL) * G.WK + floor(c / CL)
    if not G.done[ci] then decode(ci) end
    local D = G.D[ci]
    if not D then return 0 end
    local li = (r - D.R0) * D.wcl + (c - D.C0)
    return D.sym:byte(li + 1) or 0, D, li
end
local function Cnt(cell)
    local s, D, li = cellRef(cell)
    if s == 0 then return 0 elseif s <= 16 then return 1 end
    return D.rec:byte(D.off[li])
end
-- node info: E mask, S mask, wet, height (nil on a one-node cell), its 2-yd columns (nil = all four), road
local function Info(u)
    local s, D, li = cellRef(floor(u / 8))
    if s == 0 then return 0, 0, false end
    local k = u % 8
    if s <= 16 then
        if k > 0 then return 0, 0, false end
        local v = s - 1
        return floor(v / 2) % 2, v % 2, floor(v / 4) % 2 == 1, nil, nil, v >= 8
    end
    local rec, o = D.rec, D.off[li]
    local n = rec:byte(o)
    if k >= n then return 0, 0, false end
    local p, z = o + 1, nil
    for j = 0, k do
        local fl = rec:byte(p)
        local longz = j == 0 or fl % 128 >= 64
        local longm = fl % 64 >= 32
        p = p + 1
        if longz then
            local lo, hi = rec:byte(p, p + 1)
            local zq = lo + hi * 256
            if zq >= 32768 then zq = zq - 65536 end
            z = zq / 4
            p = p + 2
        else
            local d = rec:byte(p)
            if d >= 128 then d = d - 256 end
            z = z + d / 2
            p = p + 1
        end
        if j == k then
            local e, sm
            if longm then e, sm = rec:byte(p, p + 1) else local b = rec:byte(p); e, sm = b % 16, floor(b / 16) end
            local q = fl % 16
            return e, sm, fl % 32 >= 16, z, q ~= 15 and q or nil, fl >= 128
        end
        p = p + (longm and 2 or 1)
    end
end
local function Wet(u) local _, _, w = Info(u) return w end
local function Road(u) local _, _, _, _, _, r = Info(u) return r end
local function Zof(u) local _, _, _, z = Info(u) return z end
local function Qm(u) local _, _, _, _, q = Info(u) return q end
local function Em(u) local e = Info(u) return e end
local function Sm(u) local _, s = Info(u) return s end

-- straight neighbours of u into `out` (count returned)
local function orth(u, out, n)
    local cell, k = floor(u / 8), u % 8
    local WC = G.WC
    local m, sm = Info(u)
    if m and m > 0 then
        if m == 1 then n = n + 1; out[n] = (cell + 1) * 8
        else for j = 0, 7 do if has(m, j) then n = n + 1; out[n] = (cell + 1) * 8 + j end end end
    end
    m = sm
    if m and m > 0 then
        if m == 1 then n = n + 1; out[n] = (cell + WC) * 8
        else for j = 0, 7 do if has(m, j) then n = n + 1; out[n] = (cell + WC) * 8 + j end end end
    end
    if cell % WC > 0 then
        local cw = cell - 1
        for j = 0, Cnt(cw) - 1 do
            if has(Em(cw * 8 + j), k) then n = n + 1; out[n] = cw * 8 + j end
        end
    end
    if cell >= WC then
        local cn = cell - WC
        for j = 0, Cnt(cn) - 1 do
            if has(Sm(cn * 8 + j), k) then n = n + 1; out[n] = cn * 8 + j end
        end
    end
    return n
end

-- neighbours remembered for the running search (cleared by each search)
local OC, NC = {}, {}
local noLifts = false
local function orthList(u)
    local l = OC[u]
    if not l then
        l = {}
        orth(u, l, 0)
        OC[u] = l
    end
    return l
end
-- all neighbours with step lengths: straight, diagonal (both corner ways open), lift (-1)
local function nbrs(u, outV, outL)
    local cached = NC[u]
    if cached then
        local n = #cached / 2
        for i = 1, n do outV[i] = cached[2 * i - 1]; outL[i] = cached[2 * i] end
        return n
    end
    local tmpA = orthList(u)
    local na = #tmpA
    local n = 0
    for i = 1, na do n = n + 1; outV[n] = tmpA[i]; outL[n] = ORTH end
    local cu = floor(u / 8)
    local seenV, seenD = {}, {}
    for i = 1, na do
        local m = tmpA[i]
        local d1 = floor(m / 8) - cu
        local tmpB = orthList(m)
        for j = 1, #tmpB do
            local v = tmpB[j]
            local d2 = floor(v / 8) - floor(m / 8)
            if d2 ~= d1 and d2 ~= -d1 then
                local prev = seenD[v]
                if prev == nil then seenD[v] = d1
                elseif prev ~= d1 and not seenV[v] then
                    seenV[v] = true
                    n = n + 1; outV[n] = v; outL[n] = DIAG
                end
            end
        end
    end
    local L = (not noLifts or G.climb[u]) and G.lift[u]
    if L then n = n + 1; outV[n] = L; outL[n] = -1 end
    local c = {}
    for i = 1, n do c[2 * i - 1] = outV[i]; c[2 * i] = outL[i] end
    NC[u] = c
    return n
end

local ROAD, HSCALE = 1, 1           -- (set per search from ns.RoadPref(): Prefer Roads)
local CORRIDOR_EXP = 30000          -- most cells one corridor search may open
local USE_CORRIDOR = false          -- (off: entrances on roads with road costs keep the walk on roads, faster)
-- What a yard on node u counts: 1 on open ground, ROAD on a road, and at a road's edge EDGE of the way
-- from ROAD back to 1, so the walk keeps to the middle of the road and off the grass beside it. The data
-- has no road width: an edge is a road node with at least 2 fewer road nodes round it than one beside it
-- (a trail one or two cells wide has no edge).
local EDGE = 0.7
local RC, WT = {}, {}               -- (remembered for the running search, like OC and NC)
local rV, rL, eV, eL = {}, {}, {}, {}
local function roadsRound(u)
    local k = RC[u]
    if not k then
        k = 0
        for i = 1, nbrs(u, rV, rL) do if rL[i] > 0 and Road(rV[i]) then k = k + 1 end end
        RC[u] = k
    end
    return k
end
-- A spot with a wall or a drop beside it (fewer than 8 ways on): what it counts more, while the chosen walk is
-- moved to the middle (middle, below); nil = nothing, as while the way is looked for.
local WALL
local WALL_MORE, WALL_ROAD = 0.5, 0.2             -- (a road, which keeps to its own middle: a fifth of it)
local function tight(u)
    local k = 0
    for i = 1, nbrs(u, eV, eL) do if eL[i] > 0 then k = k + 1 end end
    return k < 8
end
local function weight(u, mode)
    local w = WT[u]
    if w then return w end
    local _, _, wet, _, _, road = Info(u)
    w = wet and SWIM[modeIn(clusterOfCell(floor(u / 8)), mode)] or 1
    if road and not wet and ROAD < 1 then
        w = ROAD
        local k = roadsRound(u)
        if k <= 6 then
            for i = 1, nbrs(u, eV, eL) do
                if eL[i] > 0 and Road(eV[i]) and roadsRound(eV[i]) >= k + 2 then
                    w = ROAD + EDGE * (1 - ROAD)
                    break
                end
            end
        end
    end
    if WALL and not wet and tight(u) then w = w + WALL * ((road and ROAD < 1) and WALL_ROAD or 1) end
    WT[u] = w
    return w
end
local function stepCost(u, v, len, mode)
    if len < 0 then return LIFT_COST end
    local wu, wv = weight(u, mode), weight(v, mode)
    if wu > 1 or wv > 1 then return len * max(wu, wv) end
    return len * (wu + wv) / 2
end

local QX, QY = { [0] = 1, 1, -1, -1 }, { [0] = 1, -1, 1, -1 }
local function XY(u)
    local cell = floor(u / 8)
    local r, c = floor(cell / G.WC), cell % G.WC
    local x, y = G.N1 - (r + 0.5) * 4, G.W1 - (c + 0.5) * 4
    local qm = Qm(u)
    if qm then                                   -- the middle of the 2-yd columns this node covers
        local n, dx, dy = 0, 0, 0
        for q = 0, 3 do if has(qm, q) then n = n + 1; dx = dx + QX[q]; dy = dy + QY[q] end end
        if n > 0 then x, y = x + dx / n, y + dy / n end
    end
    return x, y, Zof(u)
end

-- A spot's piece (nodes that join up): a walk inside its cluster to the nearest entrance (every
-- region has one).
-- (The answer is kept for every node the walk passed (G.pc, PC_MOST at most): looking for a way on from a
-- ledge asks for hundreds of spots beside each other, and each used to walk its own way to the entrance.
-- That was half a second and more of the slowest searches.)
local PC_MOST = 40000
local function PieceOf(u)
    local PC = G.pc
    local known = PC[u]
    if known ~= nil then return known or nil end
    local ci = clusterOfCell(floor(u / 8))
    if not G.doneA[ci] then decodeAbs(ci) end
    local seen, q, qi = { [u] = true }, { u }, 1
    local tmp = {}
    while qi <= #q and qi < 20000 do
        local x = q[qi]
        qi = qi + 1
        local k = G.comp[x]
        if k == nil and PC[x] then k = PC[x] end
        if k then
            if G.pcn > PC_MOST then PC = {} G.pc, G.pcn = PC, 0 end
            for i = 1, #q do PC[q[i]] = k end
            G.pcn = G.pcn + #q
            return k
        end
        local n = orth(x, tmp, 0)
        local L = G.lift[x]
        if L then n = n + 1; tmp[n] = L end
        for i = 1, n do
            local v = tmp[i]
            if not seen[v] and clusterOfCell(floor(v / 8)) == ci then seen[v] = true; q[#q + 1] = v end
        end
    end
    if qi <= #q then return nil end              -- (gave up: nothing known)
    for i = 1, #q do PC[q[i]] = false end
    G.pcn = G.pcn + #q
end

-- How far node u is from height z. The data leaves out the height of a cell with one node: there,
-- the nearest node it joins that has one, give or take what the ground may climb on the way.
local function OffZ(u, z)
    local zu = Zof(u)
    if zu then return abs(zu - z) end
    local seen, q, depth, qi = { [u] = 0 }, { u }, 0, 1
    local tmp = {}
    while qi <= #q and qi <= 60 do
        local x = q[qi]
        qi = qi + 1
        for i = 1, orth(x, tmp, 0) do
            local v = tmp[i]
            if not seen[v] then
                seen[v] = seen[x] + 1
                local zv = Zof(v)
                if zv then return max(0, abs(zv - z) - 2.4 * seen[v]) end
                q[#q + 1] = v
            end
        end
    end
    return 3
end

-- The node for a world spot. z: the height to match, here or up to 4 cells away when nothing at that
-- height is in the spot's own cell. nil: the cell's ground, else its highest floor, but first one on
-- the continent's main piece (the ground under Orgrimmar's streets isn't where you stand).
-- (batch A) nil, with `fz` = the heights of the floor data's floors round the spot that aren't at the
-- ground's own level (Floors.lua; nil = no floor data there): before, the highest floor was taken: the
-- top of the Orgrimmar zeppelin tower at its foot, the Brill inn's upstairs on its ground floor, and the
-- line went up and down again. Now, with more than one node on the main piece:
--   1. the cell's ground node (stored first: it's surely the ground when it is lower than the next one)
--      when it's on the main piece;
--   2. the ground under a city (Orgrimmar's, which nobody stands on): the lowest node at one of the
--      floor data's levels (the street, not the tower's ramp over it, nor a tunnel under it);
--   3. else the first node at none of those levels (the inn's ground floor, under its upstairs), else
--      the lowest one.
local function GroundNode(cell, fz)
    local n = Cnt(cell)
    if n <= 1 then return nil end
    local main = G.d.main
    local cand = {}
    for j = 0, n - 1 do
        local u = cell * 8 + j
        if Zof(u) and (not main or PieceOf(u) == main) then cand[#cand + 1] = u end
    end
    if #cand <= 1 then return cand[1] end
    local z0, z1 = Zof(cell * 8), Zof(cell * 8 + 1)
    local ter = z0 and z1 and z0 < z1
    if ter and cand[1] == cell * 8 then return cand[1] end
    if not (fz and #fz > 0) then return cand[1] end
    local function atFloor(u)
        local zu = Zof(u)
        for _, h in ipairs(fz) do if abs(h - zu) <= 2.5 then return true end end
        return false
    end
    local low, lowF, free
    for _, u in ipairs(cand) do
        local f = atFloor(u)
        if not low or Zof(u) < Zof(low) then low = u end
        if f and (not lowF or Zof(u) < Zof(lowF)) then lowF = u end
        if not f and not free then free = u end
    end
    if ter then return lowF or low end
    return free or low
end

local function NodeAt(x, y, z, fz)
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    if not z and R >= 0 and R < G.HC and C >= 0 and C < G.WC then
        local g = GroundNode(R * G.WC + C, fz)
        if g then return g end
    end
    local best, bs
    for rad = 0, 4 do
        if z and bs and bs <= 1.5 * rad then break end
        for dr = -rad, rad do
            for dc = -rad, rad do
                if max(abs(dr), abs(dc)) == rad then
                    local r, c = R + dr, C + dc
                    if r >= 0 and r < G.HC and c >= 0 and c < G.WC then
                        local cell = r * G.WC + c
                        for j = 0, Cnt(cell) - 1 do
                            local u = cell * 8 + j
                            local s
                            if z then s = OffZ(u, z) + 1.5 * rad
                            else s = j + ((G.d.main and PieceOf(u) ~= G.d.main) and 10 or 0) end
                            if not bs or s < bs then best, bs = u, s end
                        end
                    end
                end
            end
        end
        if best and not z then return best end
    end
    return best
end

-- The nearest node of a piece round a spot, up to SNAP cells away, for an end that stands in a small
-- closed pocket (a shopkeeper walled in by the counter). Returns the node and how far it is.
local SNAP = 6
local function Snap(x, y, z, piece)
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    local best, bs, bd
    for rad = 0, SNAP do
        if bs and bs <= 4 * (rad - 1) then break end
        for dr = -rad, rad do
            for dc = -rad, rad do
                local r, c = R + dr, C + dc
                if max(abs(dr), abs(dc)) == rad and r >= 0 and r < G.HC and c >= 0 and c < G.WC then
                    local cell = r * G.WC + c
                    for j = 0, Cnt(cell) - 1 do
                        local u = cell * 8 + j
                        local ux, uy = XY(u)
                        local d = sqrt((ux - x) ^ 2 + (uy - y) ^ 2)
                        -- (another height counts as further away: the floor the spot is on comes first)
                        local off = z and OffZ(u, z) or 0
                        local s = d + (z and 3 * max(0, off - 1) or 2 * j)
                        if off <= 8 and (not bs or s < bs) and PieceOf(u) == piece then best, bs, bd = u, s, d end
                    end
                end
            end
        end
    end
    return best, bd
end

-- (batch X) The same for an end on a ledge or a hilltop the map has no way to (all round it is ground too steep
-- to walk): the nearest spot of the piece, up to LEDGE cells away, up and down counted like sideways. The line
-- runs to it and the rest is drawn dotted (PathOnce: gap).
local LEDGE = 60
local function SnapFar(u0, piece, dryOnly)
    local x, y = XY(u0)
    local z = Zof(u0)
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    local best, bs
    for rad = 1, LEDGE do
        if bs and bs <= 4 * (rad - 1) then break end
        Pause()
        for dr = -rad, rad do
            local step = (abs(dr) == rad) and 1 or 2 * rad
            for dc = -rad, rad, step do
                local r, c = R + dr, C + dc
                if r >= 0 and r < G.HC and c >= 0 and c < G.WC then
                    local cell = r * G.WC + c
                    for j = 0, Cnt(cell) - 1 do
                        local u = cell * 8 + j
                        local ux, uy = XY(u)
                        local s = sqrt((ux - x) ^ 2 + (uy - y) ^ 2)
                        if not bs or s < bs then
                            local zu = z and Zof(u)
                            if zu then s = s + abs(zu - z) end
                            if (not bs or s < bs) and PieceOf(u) == piece and not (dryOnly and Wet(u)) then best, bs = u, s end
                        end
                    end
                end
            end
        end
    end
    return best, bs
end

-- binary heap
local function hpush(H, k, v)
    local n = H.n + 1
    H.n = n
    local K, V = H.k, H.v
    while n > 1 do
        local p = floor(n / 2)
        if K[p] <= k then break end
        K[n], V[n] = K[p], V[p]
        n = p
    end
    K[n], V[n] = k, v
end
local function hpop(H)
    local K, V = H.k, H.v
    local n = H.n
    if n == 0 then return nil end
    local tk, tv = K[1], V[1]
    local lk, lv = K[n], V[n]
    K[n], V[n] = nil, nil
    n = n - 1
    H.n = n
    local i = 1
    while true do
        local c = 2 * i
        if c > n then break end
        if c < n and K[c + 1] < K[c] then c = c + 1 end
        if K[c] >= lk then break end
        K[i], V[i] = K[c], V[c]
        i = c
    end
    if n > 0 then K[i], V[i] = lk, lv end
    return tv, tk
end
local function newHeap() return { n = 0, k = {}, v = {} } end

local NV, NL = {}, {}
-- cell-level A* (inCluster: only nodes of that cluster)
local function astar(s, t, mode, inCluster, maxExp, hscale)
    local tx, ty = XY(t)
    local HS = hscale or HSCALE
    local g, prev, closed = { [s] = 0 }, {}, {}
    local H = newHeap()
    local function h(u)
        local x, y = XY(u)
        local dx, dy = abs(x - tx), abs(y - ty)
        return HS * ((dx > dy) and (dx + 0.41421356 * dy) or (dy + 0.41421356 * dx))
    end
    hpush(H, h(s), s)
    local exp = 0
    while true do
        local u = hpop(H)
        if not u then break end
        if not closed[u] then
            closed[u] = true
            exp = exp + 1
            Pause()
            if u == t or exp > (maxExp or 1e9) then break end
            local gu = g[u]
            local n = nbrs(u, NV, NL)
            for i = 1, n do
                local v = NV[i]
                local cv_ = inCluster and clusterOfCell(floor(v / 8))
                if not closed[v] and (not inCluster or cv_ == inCluster or (type(inCluster) == "table" and inCluster[cv_])) then
                    local ng = gu + stepCost(u, v, NL[i], mode)
                    if ng < (g[v] or 1e18) then
                        g[v] = ng
                        prev[v] = u
                        hpush(H, ng + h(v), v)
                    end
                end
            end
        end
    end
    WG.stats.exp = (WG.stats.exp or 0) + exp
    if not g[t] or not closed[t] then return nil end
    local p, u = {}, t
    while u do p[#p + 1] = u; u = prev[u] end
    local q = {}
    for i = #p, 1, -1 do q[#q + 1] = p[i] end
    return q, g[t]
end

-- Dijkstra inside one cluster from s: dist and prev tables
local function localDijkstra(s, mode, other)
    local ci = clusterOfCell(floor(s / 8))
    if not G.doneA[ci] then decodeAbs(ci) end
    local g, prev, closed = { [s] = 0 }, {}, {}
    local H = newHeap()
    hpush(H, 0, s)
    -- (done once every entrance of the cluster, and the other end if it is in it, is reached)
    local want = {}
    local left = 0
    for _, v in ipairs(G.alist[ci] or {}) do want[v] = true; left = left + 1 end
    if other and clusterOfCell(floor(other / 8)) == ci and not want[other] then want[other] = true; left = left + 1 end
    while left > 0 do
        local u, du = hpop(H)
        if not u then break end
        if not closed[u] then
            closed[u] = true
            if want[u] then left = left - 1 end
            Pause()
            local n = nbrs(u, NV, NL)
            for i = 1, n do
                local v = NV[i]
                if not closed[v] and clusterOfCell(floor(v / 8)) == ci then
                    local ng = du + stepCost(u, v, NL[i], mode)
                    if ng < (g[v] or 1e18) then
                        g[v] = ng
                        prev[v] = u
                        hpush(H, ng, v)
                    end
                end
            end
        end
    end
    return g, prev, ci
end

local function chain(prev, s, t)
    local p, u = {}, t
    while u and u ~= s do p[#p + 1] = u; u = prev[u] end
    if u ~= s then return nil end
    p[#p + 1] = s
    local q = {}
    for i = #p, 1, -1 do q[#q + 1] = p[i] end
    return q
end

-- line of sight from node a to node b over the 2-yd columns (see the top of the file). most: what the
-- line may count at most (weight), or nil
local function los(a, b, mode, allowWet, most)
    local sum, last = 0, 0                   -- (counted so far, and up to what part of the line)
    local ax, ay = XY(a)
    local bx, by = XY(b)
    local WC = G.WC
    local fr, fc = (G.N1 - ax) / 2, (G.W1 - ay) / 2
    local gr, gc = (G.N1 - bx) / 2, (G.W1 - by) / 2
    local dr, dc = gr - fr, gc - fc
    fr, fc = fr + dr * 1e-6, fc + dc * 1e-6               -- (off the column corner, toward b)
    local r, c = floor(fr), floor(fc)
    local cellB = floor(b / 8)
    if abs(dr) + abs(dc) > 240 then return false end
    local sr, sc = dr > 0 and 1 or -1, dc > 0 and 1 or -1
    local tdr = dr ~= 0 and abs(1 / dr) or 1e18
    local tdc = dc ~= 0 and abs(1 / dc) or 1e18
    local nr = dr ~= 0 and ((dr > 0) and (r + 1 - fr) or (fr - r)) * tdr or 1e18
    local nc = dc ~= 0 and ((dc > 0) and (c + 1 - fc) or (fc - c)) * tdc or 1e18
    local len = 2 * sqrt(dr * dr + dc * dc)
    local cur = a
    local guard = 0
    while floor(cur / 8) ~= cellB do
        guard = guard + 1
        if guard > 600 then return false end
        local at = min(nr, nc)
        if abs(nr - nc) < 1e-9 then r, c = r + sr, c + sc; nr, nc = nr + tdr, nc + tdc
        elseif nr < nc then r = r + sr; nr = nr + tdr
        else c = c + sc; nc = nc + tdc end
        local target = floor(r / 2) * WC + floor(c / 2)
        if target ~= floor(cur / 8) then
            local n_ = nbrs(cur, NV, NL)
            local best, bz
            local zc = Zof(cur)
            local q = (r % 2) * 2 + c % 2
            for i = 1, n_ do
                local v = NV[i]
                if NL[i] > 0 and floor(v / 8) == target then
                    local _, _, _, zv, qv = Info(v)
                    if not qv or has(qv, q) then
                        local dz = (zc and zv) and abs(zv - zc) or 0
                        if not best or dz < bz then best, bz = v, dz end
                    end
                end
            end
            if not best then return false end
            if not allowWet and Wet(best) and modeIn(clusterOfCell(target), mode) == 1 then return false end
            if most then
                sum = sum + (at - last) * len * weight(cur, mode)
                last = at
                if sum > most then return false end
            end
            cur = best
        else
            local qm = Qm(cur)
            if qm and not has(qm, (r % 2) * 2 + c % 2) then return false end
        end
    end
    if most and sum + max(0, 1 - last) * len * weight(cur, mode) > most then return false end
    return cur == b
end

-- With Prefer Roads on, a straight line may count no more (weight) than the walk it replaces plus SLACK,
-- so it keeps to the road the walk follows, and to its middle. (SLACK 0: more, smaller corners. It was 2: small
-- bends, such as the ring round the statue in the Ruins of Lordaeron, were cut.)
local SLACK = 1
local function smooth(path, mode)
    local n = #path
    if n <= 2 then return path end
    local wetBefore, cost = { [0] = 0 }, { 0 }
    for i = 1, n do
        wetBefore[i] = wetBefore[i - 1] + (Wet(path[i]) and 1 or 0)
        if i > 1 then
            local d = abs(floor(path[i] / 8) - floor(path[i - 1] / 8))
            cost[i] = cost[i - 1] + stepCost(path[i - 1], path[i], (d == 1 or d == G.WC) and ORTH or DIAG, mode)
        end
    end
    -- never straighten across a lift: the last point before the next lift ride
    local upTo = {}
    local lim = n
    for k = n, 2, -1 do
        upTo[k] = lim
        if G.lift[path[k - 1]] == path[k] then lim = k - 1 end
    end
    upTo[1] = lim
    local out = { path[1] }
    local i = 1
    while i < n do
        local L = math.max(i + 1, upTo[i + 1] or n)
        if G.lift[path[i]] == path[i + 1] then L = i + 1 end
        local function ok(j)
            Pause()
            local allowWet = wetBefore[j] - wetBefore[i - 1] > 0
            return los(path[i], path[j], mode, allowWet, (ROAD < 1 or WALL) and cost[j] - cost[i] + SLACK or nil)
        end
        -- the farthest point a straight line reaches: steps doubling until a line fails, then
        -- halving between the last good one and the failed one
        local lo, hi, step = i + 1, nil, 1
        while lo < L do
            local j = math.min(i + 1 + step, L)
            if ok(j) then lo = j; step = step * 2 else hi = j break end
        end
        if hi then
            while hi - lo > 1 do
                local m = floor((lo + hi) / 2)
                if ok(m) then lo = m else hi = m end
            end
        end
        out[#out + 1] = path[lo]
        i = lo
    end
    return out
end

-- The walk is put together from pieces that meet at entrances, and an entrance can sit at a road's edge:
-- there, the walk from SEAM cells before the border to SEAM cells after it is searched again in one go.
local SEAM = 8
local function seams(cells, mode)
    local i = #cells - 1
    while i >= 1 do
        local a, b = cells[i], cells[i + 1]
        if (Road(a) or Road(b)) and clusterOfCell(floor(a / 8)) ~= clusterOfCell(floor(b / 8)) then
            local i0, i1 = max(1, i - SEAM + 1), min(#cells, i + SEAM)
            local lift = false
            for k = i0, i1 - 1 do lift = lift or G.lift[cells[k]] == cells[k + 1] end
            local part = not lift and astar(cells[i0], cells[i1], mode, nil, 400)
            if part then
                local out = {}
                for k = 1, i0 - 1 do out[k] = cells[k] end
                for k = 1, #part do out[#out + 1] = part[k] end
                for k = i1 + 1, #cells do out[#out + 1] = cells[k] end
                cells, i = out, i0
            end
        end
        i = i - 1
    end
    return cells
end

-- The walk's stretches beside a wall or a drop (stairs, ramps, landings, doors) are looked for once more, with
-- such spots counting WALL_MORE more: from MID_ROUND cells before to MID_ROUND after, on the walk's own cells
-- and those beside them. So it goes down the middle of a staircase and not along its inner corner. The way
-- itself stays; not over a lift, a climb or water.
local MID_ROUND = 3
local function middle(cells, mode)
    local n = #cells
    local t, fixed = {}, {}
    for i = 1, n do
        if Wet(cells[i]) then fixed[i] = true end
        if G.lift[cells[i]] and G.lift[cells[i]] == cells[i + 1] then fixed[i], fixed[i + 1] = true, true end
    end
    for i = 1, n do
        if tight(cells[i]) then for k = max(1, i - MID_ROUND), min(n, i + MID_ROUND) do t[k] = not fixed[k] or nil end end
    end
    WALL, WT = WALL_MORE, {}
    local out, vV, vL = {}, {}, {}
    local i = 1
    while i <= n do
        local j = i
        while t[i] and t[j + 1] do j = j + 1 end
        local goal, back = cells[j], nil
        if j - i >= 2 then
            local on = {}
            for k = i, j do
                on[cells[k]] = true
                for q = 1, nbrs(cells[k], vV, vL) do if vL[q] > 0 and not Wet(vV[q]) then on[vV[q]] = true end end
            end
            local D, H, closed = { [cells[i]] = 0 }, newHeap(), {}
            back = {}
            hpush(H, 0, cells[i])
            while true do
                local u = hpop(H)
                if not u or u == goal then break end
                if not closed[u] then
                    closed[u] = true
                    Pause()
                    for q = 1, nbrs(u, vV, vL) do
                        local v = vV[q]
                        if vL[q] > 0 and on[v] and not closed[v] then
                            local d = D[u] + stepCost(u, v, vL[q], mode)
                            if d < (D[v] or 1e18) then D[v], back[v] = d, u; hpush(H, d, v) end
                        end
                    end
                end
            end
        end
        if back and back[goal] then
            local r, u = {}, goal
            while u do r[#r + 1] = u; u = back[u] end
            for k = #r, 1, -1 do out[#out + 1] = r[k] end
        else
            for k = i, j do out[#out + 1] = cells[k] end
        end
        i = j + 1
    end
    return out
end

local END_NEAR, END_GAP = 4, 12
-- Everything that can be walked to from node u, when that is fewer than POCKET spots and `other` isn't one of them; else nil
local POCKET, OUT_CELLS = 300, 20
local pV, pL = {}, {}
local function Pocket(u, other)
    local seen, todo, n = { [u] = true }, { u }, 1
    while todo[1] do
        local q = table.remove(todo)
        if q == other then return nil end
        for i = 1, nbrs(q, pV, pL) do
            local v = pV[i]
            if not seen[v] then
                seen[v], n = true, n + 1
                if n > POCKET then return nil end
                todo[#todo + 1] = v
            end
        end
    end
    return seen
end
-- the spot nearest u (up and down counted like sideways) that is outside its pocket and in none itself
local function Outside(u, inside)
    local x, y = XY(u)
    local z = Zof(u) or 0
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    local list = {}
    for r = max(0, R - OUT_CELLS), min(G.HC - 1, R + OUT_CELLS) do
        for c = max(0, C - OUT_CELLS), min(G.WC - 1, C + OUT_CELLS) do
            local cell = r * G.WC + c
            for j = 0, Cnt(cell) - 1 do
                local v = cell * 8 + j
                if not inside[v] then
                    local vx, vy = XY(v)
                    list[#list + 1] = { v, sqrt((vx - x) ^ 2 + (vy - y) ^ 2) + abs((Zof(v) or z) - z) }
                end
            end
        end
    end
    table.sort(list, function(p, q) if p[2] ~= q[2] then return p[2] < q[2] end return p[1] < q[1] end)
    local piece, bad = PieceOf(u), {}
    for i = 1, #list do
        local v = list[i][1]
        if not bad[v] and PieceOf(v) == piece then
            local p = Pocket(v)
            if not p then return v end
            for q in pairs(p) do bad[q] = true end
        end
    end
end
local NEAR_EXP = 16000               -- most cells the direct search between two near ends may open (was 40000)
-- The walk from (x1, y1, z1) to (x2, y2, z2) on continent c: points { x, y, z, node, wet, lift },
-- or nil and why ("no data", "not connected", ...). opts: swimOff, noLifts, ceder (job time check),
-- fz1 / fz2 (an end with no height: the floor data's levels there, NodeAt).
local function PathOnce(c, x1, y1, z1, x2, y2, z2, opts)
    local t0 = debugprofilestop()
    if not Use(c) then return nil, "no data" end
    local mode = opts.swimOff and 1 or 0
    ceder, noLifts = opts.ceder, opts.noLifts and true or false
    local pr = (not opts.noRoads) and ns.RoadPref and ns.RoadPref() or nil
    ROAD = pr and pr.road or 1
    HSCALE = pr and math.min(1, math.max(pr.h or ROAD, ROAD)) or 1
    WG.stats.exp, WG.stats.why = 0, nil
    OC, NC, RC, WT, WALL = {}, {}, {}, {}, nil
    local function done(res, why)
        WG.stats.ms = debugprofilestop() - t0
        WG.stats.why = why
        OC, NC, RC, WT, WALL, ceder = {}, {}, {}, {}, nil, nil
        return res, why
    end
    local s, t = NodeAt(x1, y1, z1, opts.fz1), NodeAt(x2, y2, z2, opts.fz2)
    if not s or not t then return done(nil, "off the grid") end
    -- the two ends on different pieces: an end in a small pocket starts (or ends) at the nearest spot
    -- of the other end's piece, or both at the main piece's. Not a yard nobody can get into.
    local c1, c2 = PieceOf(s), PieceOf(t)
    if c1 ~= c2 then
        if G.unreach[c1] or G.unreach[c2] then return done(nil, "not connected") end
        local t2, dt = Snap(x2, y2, z2, c1)
        local s2, ds = Snap(x1, y1, z1, c2)
        if t2 and (not s2 or dt <= ds) then t = t2
        elseif s2 then s = s2
        else
            -- (batch X: farther off for an end on a ledge: the way to the nearest spot, the rest dotted)
            local m = G.d.main
            local dry = opts.swimOff
            local function End(x, y, z, u, piece) return Snap(x, y, z, piece) or SnapFar(u, piece, dry) end
            if m and c1 ~= m and c2 ~= m then
                s2, t2 = End(x1, y1, z1, s, m), End(x2, y2, z2, t, m)
                if s2 and t2 then s, t = s2, t2 else return done(nil, "not connected") end
            elseif c1 == m or not m then
                t2 = SnapFar(t, c1, dry)
                if t2 then t = t2 else return done(nil, "not connected") end
            else
                s2 = SnapFar(s, c2, dry)
                if s2 then s = s2 else return done(nil, "not connected") end
            end
        end
    end
    -- an end in a small place nothing leads out of, though it counts as the same piece (a stair missing from the
    -- data): the way goes to the nearest spot outside it, the last bit dotted. The search for a way in used to
    -- run over the whole continent and end in a straight line.
    local s0, t0_ = s, t
    local inS, inT = Pocket(s, t), Pocket(t, s)
    if inT then t = Outside(t, inT) or t end
    if inS then s = Outside(s, inS) or s end
    local cs, ct = clusterOfCell(floor(s / 8)), clusterOfCell(floor(t / 8))
    if not G.doneA[cs] then decodeAbs(cs) end
    if not G.doneA[ct] then decodeAbs(ct) end
    local WK = G.WK
    local cells
    if abs(floor(cs / WK) - floor(ct / WK)) <= 1 and abs(cs % WK - ct % WK) <= 1 then
        cells = astar(s, t, mode, nil, NEAR_EXP)
    end
    local ph = { loc = 0, abs = 0, ref = 0, sm = 0 }
    WG.stats.ph = ph
    local tp = debugprofilestop()
    if not cells then
        local gs, ps = localDijkstra(s, mode, t)
        local gt, pt = localDijkstra(t, mode, s)
        local compS, compT
        for v in pairs(gs) do if G.comp[v] then compS = G.comp[v] break end end
        for v in pairs(gt) do if G.comp[v] then compT = G.comp[v] break end end
        if (compS and compT and compS ~= compT) or (not compS and not gs[t]) or (not compT and not gt[s]) then
            return done(nil, "not connected")
        end
        ph.loc = debugprofilestop() - tp; tp = debugprofilestop()
        local H = newHeap()
        local tx, ty = XY(t)
        local hs = WG.ABS_H or math.max(HSCALE, 0.7)
        local function h(u) local x, y = XY(u) return hs * sqrt((x - tx) ^ 2 + (y - ty) ^ 2) end
        local g, prev, closed = { [s] = 0 }, {}, {}
        hpush(H, h(s), s)
        local found = false
        while true do
            local u = hpop(H)
            if not u then break end
            if not closed[u] then
                closed[u] = true
                Pause()
                if u == t then found = true break end
                local gu = g[u]
                local function relax(v, c_)
                    if closed[v] then return end
                    local ng = gu + c_
                    if ng < (g[v] or 1e18) then g[v] = ng; prev[v] = u; hpush(H, ng + h(v), v) end
                end
                if u == s then
                    for v, d in pairs(gs) do if G.absC[v] then relax(v, d) end end
                    if gs[t] then relax(t, gs[t]) end
                end
                if u ~= s or G.absC[s] then             -- (an end that is an entrance itself goes on from there too)
                    local cu = G.absC[u]
                    local T = G.intra[(cu and G.dry[cu]) and 0 or (cu and modeIn(cu, mode) or mode)][u]
                    if T then for i = 1, #T - 1, 2 do relax(T[i], T[i + 1]) end end
                    if cu == ct and gt[u] then relax(t, gt[u]) end
                    -- across the border to the entrances there (from the data: no cells unpacked)
                    local fu = G.aflag[u] or 0
                    for _, v in ipairs(G.part[u] or {}) do
                        local cv = clusterOfCell(floor(v / 8))
                        if not G.doneA[cv] then decodeAbs(cv) end
                        local fv = G.aflag[v] or 0
                        local c_
                        if fu % 2 == 1 or fv % 2 == 1 then c_ = ORTH * SWIM[max(cu and modeIn(cu, mode) or mode, modeIn(cv, mode))]
                        elseif fu >= 2 and fv >= 2 then c_ = ORTH * ROAD
                        elseif fu >= 2 or fv >= 2 then c_ = ORTH * (1 + ROAD) / 2
                        else c_ = ORTH end
                        relax(v, c_)
                    end
                    local L = (not noLifts or G.climb[u]) and G.lift[u]
                    if L then
                        local cv = clusterOfCell(floor(L / 8))
                        if not G.doneA[cv] then decodeAbs(cv) end
                        relax(L, LIFT_COST)
                    end
                end
            end
        end
        if not found then return done(nil, "no way found (entrances)") end
        ph.abs = debugprofilestop() - tp; tp = debugprofilestop()
        local ab, u = {}, t
        while u do ab[#ab + 1] = u; u = prev[u] end
        local seq = {}
        for i = #ab, 1, -1 do seq[#seq + 1] = ab[i] end
        -- with Prefer Roads on, the cells are searched in one go over the clusters the entrance way
        -- passes (entrances sit on roads where roads cross cluster borders, and their costs count
        -- roads as Strong), so the walk can keep to a road between entrances; if that runs long,
        -- cluster by cluster between the entrances as below
        if ROAD < 1 and USE_CORRIDOR then
            local corr = {}
            for _, u in ipairs(seq) do
                local ci = clusterOfCell(floor(u / 8))
                corr[ci] = true
            end
            cells = astar(s, t, mode, corr, CORRIDOR_EXP)
            WG.stats.corridor = cells and #cells or false
        end
        if not cells then cells = {} end
        for i = 1, (#cells > 0 and 0 or #seq - 1) do
            local a, b = seq[i], seq[i + 1]
            local part
            local ca, cb = clusterOfCell(floor(a / 8)), clusterOfCell(floor(b / 8))
            if G.lift[a] == b or ca ~= cb then part = { a, b }
            elseif a == s then part = chain(ps, s, b)
            elseif b == t then
                local p2 = chain(pt, t, a)
                if p2 then part = {} for k = #p2, 1, -1 do part[#part + 1] = p2[k] end end
            else part = astar(a, b, mode, ca, nil, WG.REF_H or math.max(HSCALE, 0.7)) end   -- (guess no lower than 0.7: the entrances already keep to the roads)
            if not part then return done(nil, ("no way found (cells, step %d of %d)"):format(i, #seq - 1)) end
            for k = (#cells > 0 and 2 or 1), #part do cells[#cells + 1] = part[k] end
        end
        if ROAD < 1 then cells = seams(cells, mode) end
    end
    ph.ref = debugprofilestop() - tp; tp = debugprofilestop()
    if not WG.NO_MIDDLE then cells = middle(cells, mode) end
    WG.stats.cells = #cells
    WG.stats.cellPath = cells
    -- (how much of the walk swims: its share, and the longest swim in yards)
    local wet, run, longest = 0, 0, 0
    for i = 1, #cells do
        if Wet(cells[i]) then
            wet, run = wet + 1, run + 1
            if run > longest then longest = run end
        else run = 0 end
    end
    local sm = smooth(cells, mode)
    ph.sm = debugprofilestop() - tp
    local out = {}
    for i, u in ipairs(sm) do
        local x, y, z = XY(u)
        out[i] = { x = x, y = y, z = z, node = u, wet = Wet(u) or nil, road = Road(u) or nil }
        if i > 1 and G.lift[sm[i - 1]] == u then
            if G.climb[u] and G.climb[sm[i - 1]] then out[i - 1].gap, out[i - 1].climb = true, true
            else out[i].lift = true end
        end
    end
    -- the ends are the spots themselves; a node more than END_NEAR yards off stays in the line, and
    -- past END_GAP yards that last bit is a guess (gap: drawn dotted)
    local function far(q, x, y) return sqrt((q.x - x) ^ 2 + (q.y - y) ^ 2) end
    local d1, d2 = far(out[1], x1, y1), far(out[#out], x2, y2)
    if d1 > END_NEAR or #out < 2 or s ~= s0 then table.insert(out, 1, { gap = d1 > END_GAP or s ~= s0 or nil }) end
    out[1].x, out[1].y = x1, y1
    if d2 > END_NEAR or #out < 2 or t ~= t0_ then
        if d2 > END_GAP or t ~= t0_ then out[#out].gap = true end
        out[#out + 1] = {}
    end
    out[#out].x, out[#out].y = x2, y2
    out.swim = { share = #cells > 0 and wet / #cells or 0, yd = longest > 1 and longest * 4 or 0 }
    return done(out)
end

local function yards(p)
    local L = 0
    for i = 2, #p do L = L + sqrt((p[i].x - p[i - 1].x) ^ 2 + (p[i].y - p[i - 1].y) ^ 2) end
    return L
end
function WG.Path(c, x1, y1, z1, x2, y2, z2, opts)
    opts = opts or {}
    cityOn = not opts.canals
    local p, why = PathOnce(c, x1, y1, z1, x2, y2, z2, opts)
    cityOn = true
    if not p or opts.swimOff or opts.canals then return p, why end
    -- with Swimming on, a walk through a canal city: would the swim save enough? (Not when even a straight
    -- line wouldn't.)
    local L = yards(p)
    local most = min(L - CANAL_YD, L * (1 - CANAL_SHARE))
    if sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2) > most then return p end
    local city = false
    for _, u in ipairs(WG.stats.cellPath or {}) do
        if G.city[clusterOfCell(floor(u / 8))] then city = true break end
    end
    if not city then return p end
    local st = {}
    for k, v in pairs(WG.stats) do st[k] = v end
    local ms = WG.stats.ms or 0
    cityOn = false
    local q = PathOnce(c, x1, y1, z1, x2, y2, z2, opts)
    cityOn = true
    if q and yards(q) <= most then
        WG.stats.ms = (WG.stats.ms or 0) + ms
        return q
    end
    st.ms = ms + (WG.stats.ms or 0)
    WG.stats = st
    return p
end

-- Floors.lua / Navigation.lua glue: the search between two ends {c, x, y} with their places
-- (Floors places: the floor height is taken from them). Returns points {c, x, y, fl} as the old
-- search does, or { Gap(a), b } when there is no way (drawn dotted), or nil without data.
-- A point on one of the floor data's floors gets `fl` and that floor's height, as the old search's
-- points have: the map line's levels, the place along the path (TR.Ahead) and arriving go by them.
-- `g2`: the line isn't rounded there (its corners stand at wall ends).
local FLOOR_NEAR = 2.5
local function FloorAt(FL, c, q)
    local a, r, col = FL.At(c, q.x, q.y)
    local e = a and FL.Cells(a)[r * a.wd + col]
    if not e or #e == 0 then return nil end
    if not q.z then return #e == 1 and not e.free and e[1] or nil end
    local b, bd
    for j = 1, #e do
        local d = abs(e[j] - q.z)
        if d <= FLOOR_NEAR and (not bd or d < bd) then b, bd = e[j], d end
    end
    return b
end
-- (batch A) the heights of the floor data's floors at a spot that aren't at the ground's own level (a
-- floor that steps up from the ground through a door is), for NodeAt; with none in its own 2-yd cell,
-- the ones within 4 yd. nil without floor data.
local function UpperZs(FL, c, x, y)
    if not (FL and FL.At and FL.Cells) then return nil end
    local out, seen = {}, {}
    for k = 0, 1 do
        if #out > 0 then break end
        for dx = -4 * k, 4 * k, 2 do
        for dy = -4 * k, 4 * k, 2 do
            local a, r, col = FL.At(c, x + dx, y + dy)
            local e = a and FL.Cells(a)[r * a.wd + col]
            for j = 1, e and #e or 0 do
                if not e.door[j] and not seen[e[j]] then seen[e[j]] = true; out[#out + 1] = e[j] end
            end
        end
        end
    end
    return #out > 0 and out or nil
end
function WG.Search(a, b, pa, pb, job)
    if not (a and b and a.c == b.c and WG.Has(a.c)) then return nil end
    local FL = ns.Floors
    local function zOf(pl)
        if not (pl and FL and FL.Cells) then return nil end
        local e = FL.Cells(pl.a)[pl.r * pl.a.wd + pl.col]
        return e and e[pl.f]
    end
    local T = ns.Travel
    local za, zb = zOf(pa), zOf(pb)
    -- (batch A) on the ground by the floor tracker, but on a Collision Routes line: its height under you
    -- (the line goes on from your own level, e.g. halfway up the Orgrimmar tower's ramp)
    if not za and not pa and FL and FL.HintAt then za = FL.HintAt(a.c, a.x, a.y) end
    local p = WG.Path(a.c, a.x, a.y, za, b.x, b.y, zb, {
        swimOff = not (ns.db and ns.db.allowSwim),
        noLifts = T and T.On and not T.On("lift"),
        ceder = job,
        fz1 = not za and UpperZs(FL, a.c, a.x, a.y) or nil,
        fz2 = not zb and UpperZs(FL, b.c, b.x, b.y) or nil,
    })
    if not p then
        local Gap = FL and FL.Gap or function(q) return q end
        return { Gap({ c = a.c, x = a.x, y = a.y }), { c = b.c, x = b.x, y = b.y } }
    end
    local out = {}
    -- (the buildings on the way, unpacked over a few frames when this is a route's own search)
    if job and FL and FL.Warm and coroutine.running() then
        local function pause() if job() then coroutine.yield() end end
        for _, q in ipairs(p) do FL.Warm(a.c, q.x, q.y, 0, pause) end
    end
    for i, q in ipairs(p) do
        local z
        if i == 1 then z = za elseif i == #p then z = zb
        elseif FL and FL.At and FL.Cells then z = FloorAt(FL, a.c, q) end
        out[i] = { c = a.c, x = q.x, y = q.y, z = z or q.z, fl = z and true or nil, g2 = true, wg = true, gapAfter = q.gap, climb = q.climb, lift = q.lift }
    end
    out.swim = p.swim
    return out
end

function WG.Command(arg)
    arg = (arg or ""):lower()
    if arg == "on" or arg == "off" then
        WG.Set(arg == "on")
        ns.Print("Collision Routes: " .. (arg == "on" and "On" or "Off") .. ".")
        return
    end
    local cs = {}
    for c in pairs(ns.walkgrid or {}) do cs[#cs + 1] = tostring(c) end
    ns.Print(("Collision Routes: %s. Map data: %s. Last search: %s ms%s."):format(
        WG.On() and "On" or "Off", #cs > 0 and "Loaded" or "Not Loaded",
        WG.stats.ms and ("%.0f"):format(WG.stats.ms) or "-", WG.stats.why and (", " .. WG.stats.why) or ""))
    ns.Print("/omw grid on | off  uses the finer map made from the game's walls and props for walking routes (on is recommended).")
end

-- Spots you can't get to at all (a yard walled in on every side, like the Ruins of Lordaeron's
-- outer yard): build_world.py lists those pieces (ns.walkgrid[c].unreach); a piece you could swim,
-- drop or scramble into, or that has a flight master, lift or someone standing in it, isn't listed.
-- false only when the spot is surely out of reach; true or nil (don't know) otherwise
function WG.Reachable(c, x, y, z)
    if not Use(c) or not next(G.unreach) then return nil end
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    if R < 0 or R >= G.HC or C < 0 or C >= G.WC then return nil end
    local cell = R * G.WC + C
    local n = Cnt(cell)
    if n == 0 then return nil end
    local u
    if not z then u = cell * 8
    else
        local bd
        for j = 0, n - 1 do
            local zu = Zof(cell * 8 + j)
            local d = zu and abs(zu - z) or (n == 1 and 0 or nil)
            if d and d <= 6 and (not bd or d < bd) then u, bd = cell * 8 + j, d end
        end
        if not u then return nil end
    end
    local p = PieceOf(u)
    if p == nil then return nil end
    return not G.unreach[p]
end
-- (batch T) The walkable piece at a spot and height (nil z: the lowest entry), and what it is: "main" (the
-- continent's main piece), "cut" (a big piece with no walking way known to the main one and nobody and
-- nothing known on it: cliff tops, buried ground under a city; build_world.py's `cut` list) or "other".
-- Weaker than Reachable: a drop or a scramble may lead there. Used to leave a level out when another level
-- at the same spot is on the main piece, never to refuse a spot.
function WG.PieceKind(c, x, y, z)
    if not Use(c) then return nil end
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    if R < 0 or R >= G.HC or C < 0 or C >= G.WC then return nil end
    local cell = R * G.WC + C
    local main, kind, piece, bd = G.d.main, nil, nil, nil
    for j = 0, Cnt(cell) - 1 do
        local u = cell * 8 + j
        local zu = Zof(u)
        local d = z and zu and abs(zu - z) or (not z and j or nil)
        if d and (not z or d <= 4) and (not bd or d < bd) then
            local p = PieceOf(u)
            if p then
                bd, piece = d, p
                kind = p == main and "main" or G.cut[p] and "cut" or "other"
            end
        end
    end
    return kind, piece
end
-- a stop, search result or map spot ({mapID, x, y, below, npc}) that surely can't be reached
-- (only with Collision Routes on: the test that carries this data)
function WG.Unreachable(t)
    if not (t and t.mapID and t.x and t.y and WG.On() and ns.Nav and ns.Nav.World) then return false end
    local c, n, w = ns.Nav.World(t.mapID, t.x, t.y)
    if not (c and n and w and WG.Has(c)) then return false end
    local z
    if type(t.below) == "number" then z = t.below
    elseif t.below == nil and ns.Floors and ns.Floors.ForStop and ns.Floors.Cells then
        local pl = ns.Floors.ForStop(c, n, w, t.mapID, t.x, t.y, t.npc and true or nil, nil, type(t.npc) == "number" and t.npc or nil)
        if pl then
            local e = ns.Floors.Cells(pl.a)[pl.r * pl.a.wd + pl.col]
            z = e and e[pl.f]
        end
    end
    return WG.Reachable(c, n, w, z) == false
end

-- (batch R) The heights of the walkable spots in the 4-yard cell at x, y, any piece (nil when it has none).
-- One alone has no height in the data: the lowest one within 8 yards stands in for it. (Floors.lua, Climb)
function WG.CellZs(c, x, y)
    if not Use(c) then return nil end
    local function list(px, py)
        local R, C = floor((G.N1 - px) / 4), floor((G.W1 - py) / 4)
        if R < 0 or R >= G.HC or C < 0 or C >= G.WC then return {}, 0 end
        local cell, out = R * G.WC + C, {}
        local n = Cnt(cell)
        for j = 0, n - 1 do out[#out + 1] = Zof(cell * 8 + j) end
        return out, n
    end
    local zs, n = list(x, y)
    if n == 0 then return nil end
    if #zs == 0 then
        local lo
        for dx = -8, 8, 4 do
            for dy = -8, 8, 4 do
                for _, z in ipairs(list(x + dx, y + dy)) do if not lo or z < lo then lo = z end end
            end
        end
        if lo then zs[1] = lo end
        return zs, true
    end
    return zs, false
end

-- (for the offline checks and /omw probes)
function WG.NodeAt(c, x, y, z, fz) if Use(c) then return NodeAt(x, y, z, fz) end end
function WG.PieceAt(c, u) if Use(c) then return PieceOf(u) end end
function WG.IsWet(c, u) if Use(c) then return Wet(u) and true or false end end
function WG.NodeXY(c, u) if Use(c) then return XY(u) end end
function WG._Debug(c) Use(c) return { astar = astar, G = G, clusterOfCell = clusterOfCell, decode = decode, decodeAbs = decodeAbs, nbrs = nbrs, NV = NV, NL = NL } end
function WG.IsRoad(c, u) if Use(c) then return Road(u) and true or false end end
-- (batch O) the heights of the walkable spots at a world spot that are on the continent's main piece (not the
-- ground buried under a city), lowest first, and which of them are water (swum, not walked)
function WG.MainZs(c, x, y)
    local out, wet = {}, {}
    if not Use(c) then return out, wet end
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    if R < 0 or R >= G.HC or C < 0 or C >= G.WC then return out, wet end
    local cell = R * G.WC + C
    local main = G.d.main
    local list = {}
    for j = 0, Cnt(cell) - 1 do
        local u = cell * 8 + j
        local z = Zof(u)
        if z and (not main or PieceOf(u) == main) then list[#list + 1] = { z = z, w = Wet(u) and true or false } end
    end
    table.sort(list, function(p, q) return p.z < q.z end)
    for i, o in ipairs(list) do out[i], wet[i] = o.z, o.w end
    return out, wet
end
-- The links of node u for following your height (Floors.lua Follow): out[1..n] = the nodes a step away, straight
-- or diagonal, then the other end of a lift here (second result), if any. Kept for LINKS_MOST nodes.
local LINKS_MOST = 4000
local links = { n = 0 }
function WG.Links(c, u)
    if not Use(c) then return {} end
    if links.c ~= c or links.n > LINKS_MOST then links = { n = 0, c = c } end
    local e = links[u]
    if e then return e, e.lift end
    e = {}
    local near = {}
    orth(u, near, 0)
    local cu = floor(u / 8)
    local seen, from = {}, {}
    for i = 1, #near do e[i] = near[i] end
    for i = 1, #near do
        local m = near[i]
        local d1 = floor(m / 8) - cu
        local far = {}
        orth(m, far, 0)
        for j = 1, #far do
            local v = far[j]
            local d2 = floor(v / 8) - floor(m / 8)
            if d2 ~= d1 and d2 ~= -d1 then
                if from[v] == nil then from[v] = d1
                elseif from[v] ~= d1 and not seen[v] then seen[v] = true e[#e + 1] = v end
            end
        end
    end
    e.lift = G.lift[u]
    links[u], links.n = e, links.n + 1
    return e, e.lift
end
function WG.CellNodes(c, x, y)
    if not Use(c) then return {} end
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    local cell = R * G.WC + C
    local out = {}
    for j = 0, Cnt(cell) - 1 do out[#out + 1] = cell * 8 + j end
    return out
end
-- The road cells of cluster ci as a set of (row * CL + col) inside it, or nil. Reads the data by itself: the
-- searches' unpacked clusters are left alone. (Debug.lua)
function WG.RoadCells(c, ci)
    local d = ns.walkgrid and ns.walkgrid[c]
    local blob = d and d.c[ci]
    if not blob then return nil end
    local rl, rec = unb64(blob[1]), nil
    local CL = d.CL
    local hcl, wcl = min(CL, d.HC - floor(ci / d.WK) * CL), min(CL, d.WC - ci % d.WK * CL)
    local total = hcl * wcl
    local out, any = {}, false
    local idx, ri, pos = 0, 1, 1
    while idx < total do
        local b = rl:byte(ri)
        ri = ri + 1
        local sym, run = floor(b / 14), b % 14 + 1
        for i = idx, idx + run - 1 do
            local road = sym >= 9 and sym <= 16
            if sym == 17 then
                rec = rec or unb64(blob[2])
                local k = rec:byte(pos)
                pos = pos + 1
                for j = 0, k - 1 do
                    if rec:byte(pos) >= 128 then road = true end
                    pos = pos + nodeLen(rec, pos, j == 0)
                end
            end
            if road then out[floor(i / wcl) * CL + i % wcl], any = true, true end
        end
        idx = idx + run
    end
    return any and out or nil
end
-- What can be walked to from a spot (height z, nil = its ground) without leaving the square of `yd` yards round it:
-- { N, W (its north-west corner), size (yards a cell), n (cells a side), g[i] = 1 walkable, 2 water, nil blocked or
-- not reached, v[i] / h[i] = a wall on the cell's east / south side, z (your node's height), kind (PieceKind's
-- word), loose = no node here: every known cell counts }, i = row * n + col. `pause` may yield. (Debug.lua)
function WG.Near(c, x, y, z, yd, pause)
    if not Use(c) then return nil end
    local g = G
    local function rest() if pause then pause() end G = g end
    local WC = g.WC
    local k = floor(yd / 4)
    local n = 2 * k + 1
    local top, left = floor((g.N1 - x) / 4) - k, floor((g.W1 - y) / 4) - k
    local out = { N = g.N1 - top * 4, W = g.W1 - left * 4, size = 4, n = n, g = {}, v = {}, h = {} }
    local at = {}
    local function put(u)
        local cell = floor(u / 8)
        local r, col = floor(cell / WC) - top, cell % WC - left
        if r < 0 or col < 0 or r >= n or col >= n then return false end
        local i = r * n + col
        at[i] = at[i] or {}
        at[i][#at[i] + 1] = u
        return true
    end
    local s = NodeAt(x, y, z, not z and UpperZs(ns.Floors, c, x, y) or nil)
    if s then
        out.z, out.kind = Zof(s), WG.PieceKind(c, x, y, Zof(s))
        G = g
        local seen, q, tmp, i = { [s] = true }, { s }, {}, 1
        put(s)
        while q[i] do
            if i % 64 == 0 then rest() end
            for j = 1, orth(q[i], tmp, 0) do
                local v = tmp[j]
                if not seen[v] then
                    seen[v] = true
                    if put(v) then q[#q + 1] = v end
                end
            end
            i = i + 1
        end
    else
        out.loose = true
        for r = max(0, top), min(g.HC - 1, top + n - 1) do
            rest()
            for col = max(0, left), min(WC - 1, left + n - 1) do
                local cell = r * WC + col
                for j = 0, Cnt(cell) - 1 do put(cell * 8 + j) end
            end
        end
    end
    rest()
    for i, list in pairs(at) do
        local wet, e, so = true, false, false
        for _, u in ipairs(list) do
            local em, sm, w = Info(u)
            if not w then wet = false end
            if em > 0 then e = true end
            if sm > 0 then so = true end
        end
        out.g[i] = wet and 2 or 1
        if not e and i % n < n - 1 and at[i + 1] then out.v[i] = true end
        if not so and at[i + n] then out.h[i] = true end
    end
    return out
end
