-- PROTOTYPE runtime for the collision walk grid (not part of the add-on yet).
-- Data: ns.walkgrid[c] (Tools\roads\walkgrid\build_hpa.py). 4-yard cells, each with 0..8 nodes
-- (stacked floors, or two sides of a wall); node id = cell * 8 + k, cell = row * WC + col.
-- Search: two levels (HPA*): cluster entrances and the costs between them first, then cells
-- inside each cluster on that corridor, then straightening (line of sight over the cells).
local _, ns = ...
local WG = {}
ns.WalkGrid = WG

local floor, sqrt, abs, min, max = math.floor, math.sqrt, math.abs, math.min, math.max
local P2 = {}
for i = 0, 8 do P2[i] = 2 ^ i end
local function has(m, k) return m and floor(m / P2[k]) % 2 == 1 end

local ORTH, DIAG = 4, 4 * sqrt(2)
local SWIM = { [0] = 1.5, [1] = 25 }
local LIFT_COST = 150
WG.stats = {}

local G                                   -- the loaded continent

function WG.Use(c)
    local d = ns.walkgrid and ns.walkgrid[c]
    if not d then G = nil return false end
    G = { d = d, cnt = {}, Z = {}, WET = {}, EM = {}, SM = {}, done = {}, absC = {}, comp = {}, D = {}, intra = { [0] = {}, [1] = {} }, dry = {},
          lift = {}, WC = d.WC, HC = d.HC, CL = d.CL, WK = d.WK, HK = d.HK, N1 = d.N1, W1 = d.W1 }
    local L = d.lifts
    for i = 1, #L - 1, 2 do G.lift[L[i]] = L[i + 1]; G.lift[L[i + 1]] = L[i] end
    return true
end

local function clusterOfCell(cell)
    local r, c = floor(cell / G.WC), cell % G.WC
    return floor(r / G.CL) * G.WK + floor(c / G.CL)
end
WG.ClusterOf = function(u) return clusterOfCell(floor(u / 8)) end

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
        if d == 61 then
            out[n] = (c == 61) and char(x) or char(x, y)
        else
            out[n] = char(x, y, z)
        end
    end
    return table.concat(out)
end

local function decode(ci)
    G.done[ci] = true
    local blob = G.d.c[ci]
    if not blob then return end
    local t0 = debugprofilestop()
    local rl, rec, ab = unb64(blob[1]), unb64(blob[2]), unb64(blob[3])
    local CL, WC, HC = G.CL, G.WC, G.HC
    local cr, cc = floor(ci / G.WK), ci % G.WK
    local R0, C0 = cr * CL, cc * CL
    local hcl, wcl = min(CL, HC - R0), min(CL, WC - C0)
    local total = hcl * wcl
    -- compact store: one byte per cell (0 none, 1..8 one node: 1 + wet*4 + E*2 + S, 9 stacked) and
    -- for stacked cells the byte offset of their record in `rec` (count, wet bits, then 5 bytes a node)
    local parts, np_ = {}, 0
    local off = {}
    local idx, ri, pos = 0, 1, 1
    local char_ = string.char
    while idx < total do
        local b = rl:byte(ri)
        ri = ri + 1
        local sym, run = floor(b / 25), b % 25 + 1
        np_ = np_ + 1
        parts[np_] = string.rep(char_(sym), run)
        if sym == 9 then
            for i = idx, idx + run - 1 do
                off[i] = pos
                pos = pos + 2 + 5 * rec:byte(pos)
            end
        end
        idx = idx + run
    end
    G.D[ci] = { sym = table.concat(parts), rec = rec, off = off, R0 = R0, C0 = C0, wcl = wcl }
    -- abstract nodes (cluster entrances), their region in the cluster, the costs between them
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
    end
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
    if not two then G.intra[1] = G.intra[1] end
    G.dry[ci] = not two
    WG.stats.decodes = (WG.stats.decodes or 0) + 1
    WG.stats.decodeMs = (WG.stats.decodeMs or 0) + debugprofilestop() - t0
end

local function ensure(cell)
    local ci = clusterOfCell(cell)
    if not G.done[ci] then decode(ci) end
end
WG.Ensure = ensure

-- what the store says about a cell / a node
local function cellRef(cell)
    local WC, CL = G.WC, G.CL
    local r, c = floor(cell / WC), cell % WC
    local ci = floor(r / CL) * G.WK + floor(c / CL)
    if not G.done[ci] then decode(ci) end
    local D = G.D[ci]
    if not D then return 0 end
    local li = (r - D.R0) * D.wcl + (c - D.C0)
    return D.sym:byte(li + 1), D, li
end
local function Cnt(cell)
    local s, D, li = cellRef(cell)
    if s == 0 then return 0 elseif s <= 8 then return 1 end
    return D.rec:byte(D.off[li])
end
-- node info: E mask, S mask, wet, height (nil on a one-node cell), 2-yd columns mask (nil = all)
local function Info(u)
    local s, D, li = cellRef(floor(u / 8))
    if s == 0 then return 0, 0, false end
    local k = u % 8
    if s <= 8 then
        if k > 0 then return 0, 0, false end
        local v = s - 1
        return floor(v / 2) % 2, v % 2, v >= 4
    end
    local rec, o = D.rec, D.off[li]
    if k >= rec:byte(o) then return 0, 0, false end
    local wb = rec:byte(o + 1)
    local p = o + 2 + 5 * k
    local lo, hi, e, sm, qm = rec:byte(p, p + 4)
    local zq = lo + hi * 256
    if zq >= 32768 then zq = zq - 65536 end
    return e, sm, has(wb, k), zq / 4, qm ~= 15 and qm or nil
end
local function Wet(u) local _, _, w = Info(u) return w end
local function Zof(u) local _, _, _, z = Info(u) return z end
local function Qm(u) local _, _, _, _, q = Info(u) return q end
local function Em(u) local e = Info(u) return e end
local function Sm(u) local _, s = Info(u) return s end
WG.Info, WG.Cnt = Info, Cnt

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

-- straight neighbours, remembered for the current search (cleared by WG.Path)
local OC = {}
local function orthList(u)
    local l = OC[u]
    if not l then
        l = {}
        orth(u, l, 0)
        OC[u] = l
    end
    return l
end
local NC = {}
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
    -- diagonals: v reached by two different first steps
    local seenV, seenD = {}, {}
    for i = 1, na do
        local m = tmpA[i]
        local d1 = floor(m / 8) - cu
        local tmpB = orthList(m)
        local nb = #tmpB
        for j = 1, nb do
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
    local L = G.lift[u]
    if L then n = n + 1; outV[n] = L; outL[n] = -1 end
    local c = {}
    for i = 1, n do c[2 * i - 1] = outV[i]; c[2 * i] = outL[i] end
    NC[u] = c
    return n
end
WG.Nbrs = nbrs

local function stepCost(u, v, len, mode)
    if len < 0 then return LIFT_COST end
    if Wet(u) or Wet(v) then return len * SWIM[mode] end
    return len
end

-- quadrant offsets (2-yd columns of a 4-yd cell: 0 NW, 1 NE... in grid terms row 0 col 0 / col 1 / row 1)
local QX, QY = { [0] = 1, 1, -1, -1 }, { [0] = 1, -1, 1, -1 }
function WG.XY(u)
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
local XY = WG.XY

-- the node for a world spot (z: the height to match, nil = the cell's main node)
function WG.IsWet(u) return Wet(u) and true or false end
function WG.NodeAt(x, y, z)
    local R, C = floor((G.N1 - x) / 4), floor((G.W1 - y) / 4)
    for rad = 0, 4 do
        local best, bs
        for dr = -rad, rad do
            for dc = -rad, rad do
                if max(abs(dr), abs(dc)) == rad then
                    local r, c = R + dr, C + dc
                    if r >= 0 and r < G.HC and c >= 0 and c < G.WC then
                        local cell = r * G.WC + c
                        ensure(cell)
                        for j = 0, Cnt(cell) - 1 do
                            local u = cell * 8 + j
                            local s
                            local zu = Zof(u)
                            if z and zu then s = abs(zu - z) elseif z then s = 50 + j else s = j end
                            s = s + rad
                            if not bs or s < bs then best, bs = u, s end
                        end
                    end
                end
            end
        end
        if best then return best end
    end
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

-- cell-level A* (inCluster: only nodes of that cluster; goals: node -> true, or a single node)
local NV, NL = {}, {}
local function astar(s, t, mode, inCluster, maxExp)
    local tx, ty = XY(t)
    local g, prev, closed = { [s] = 0 }, {}, {}
    local H = newHeap()
    local function h(u)
        local x, y = XY(u)
        local dx, dy = abs(x - tx), abs(y - ty)
        return (dx > dy) and (dx + 0.41421356 * dy) or (dy + 0.41421356 * dx)
    end
    hpush(H, h(s), s)
    local exp = 0
    while true do
        local u = hpop(H)
        if not u then break end
        if not closed[u] then
            closed[u] = true
            exp = exp + 1
            if u == t or exp > (maxExp or 1e9) then break end
            local gu = g[u]
            local n = nbrs(u, NV, NL)
            for i = 1, n do
                local v = NV[i]
                if not closed[v] and (not inCluster or clusterOfCell(floor(v / 8)) == inCluster) then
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

-- Dijkstra inside one cluster from s to that cluster's abstract nodes: dist table, prev table
local function local_dijkstra(s, mode)
    local ci = clusterOfCell(floor(s / 8))
    local g, prev, closed = { [s] = 0 }, {}, {}
    local H = newHeap()
    hpush(H, 0, s)
    local exp = 0
    while true do
        local u, du = hpop(H)
        if not u then break end
        if not closed[u] then
            closed[u] = true
            exp = exp + 1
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
    WG.stats.exp = (WG.stats.exp or 0) + exp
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

-- line of sight from node a to node b: walk the 2-yd columns the straight line passes; crossing
-- into the next 4-yd cell needs a link from the node you're on (a corner needs a diagonal step);
-- inside a cell split by a wall the column must belong to your node (no lifts; swim rule)
local function los(a, b, mode, allowWet)
    local ax, ay = XY(a)
    local bx, by = XY(b)
    local WC = G.WC
    local N1, W1 = G.N1, G.W1
    local fr, fc = (N1 - ax) / 2, (W1 - ay) / 2          -- fine grid coordinates (rows south, cols east)
    local gr, gc = (N1 - bx) / 2, (W1 - by) / 2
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
    local cur = a
    local guard = 0
    while floor(cur / 8) ~= cellB do
        guard = guard + 1
        if guard > 600 then return false end
        local pr, pc = r, c
        if abs(nr - nc) < 1e-9 then r, c = r + sr, c + sc; nr, nc = nr + tdr, nc + tdc
        elseif nr < nc then r = r + sr; nr = nr + tdr
        else c = c + sc; nc = nc + tdc end
        local R, C = floor(r / 2), floor(c / 2)
        local cell = floor(cur / 8)
        local target = R * WC + C
        if target ~= cell then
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
            if Wet(best) and not allowWet and mode == 1 then return false end
            cur = best
        else
            local qm = Qm(cur)
            if qm and not has(qm, (r % 2) * 2 + c % 2) then return false end
        end
    end
    return cur == b
end

WG._los = function(...) return los(...) end
local function smooth(path, mode)
    local n = #path
    if n <= 2 then return path end
    local wetBefore = { [0] = 0 }
    for i = 1, n do wetBefore[i] = wetBefore[i - 1] + (Wet(path[i]) and 1 or 0) end
    local out = { path[1] }
    local i = 1
    while i < n do
        local best = i + 1
        local fails = 0
        local j = i + 2
        while j <= n and fails < 4 do
            -- never straighten across a lift
            local lift = false
            if G.lift[path[j - 1]] == path[j] then lift = true end
            if lift then break end
            local allowWet = wetBefore[j] - wetBefore[i - 1] > 0
            if los(path[i], path[j], mode, allowWet) then best = j; fails = 0 else fails = fails + 1 end
            j = j + 1
        end
        out[#out + 1] = path[best]
        i = best
    end
    return out
end

-- the route from (x1, y1, z1) to (x2, y2, z2): list of { x, y, z }, or nil
function WG.Path(c, x1, y1, z1, x2, y2, z2, swimOff)
    local t0 = debugprofilestop()
    if not G or G.c ~= c then WG.Use(c); G.c = c end
    local mode = swimOff and 1 or 0
    WG.stats.exp = 0
    WG.stats.why = nil
    OC, NC = {}, {}
    local s, t = WG.NodeAt(x1, y1, z1), WG.NodeAt(x2, y2, z2)
    if not s or not t then return nil end
    local cs, ct = clusterOfCell(floor(s / 8)), clusterOfCell(floor(t / 8))
    local WK = G.WK
    local near = abs(floor(cs / WK) - floor(ct / WK)) <= 1 and abs(cs % WK - ct % WK) <= 1
    local cells
    if near then
        cells = astar(s, t, mode, nil, 40000)
    end
    if not cells then
        -- abstract search
        local gs, ps = local_dijkstra(s, mode)
        local gt, pt = local_dijkstra(t, mode)
        -- different connected pieces (walled in, an island): no way, don't search the whole map
        local compS, compT
        for v in pairs(gs) do if G.comp[v] then compS = G.comp[v] break end end
        for v in pairs(gt) do if G.comp[v] then compT = G.comp[v] break end end
        if (compS and compT and compS ~= compT) or (not compS and not gs[t]) or (not compT and not gt[s]) then
            WG.stats.ms = debugprofilestop() - t0
            WG.stats.why = "not connected"
            return nil
        end
        local H = newHeap()
        local tx, ty = XY(t)
        local function h(u) local x, y = XY(u) return sqrt((x - tx) ^ 2 + (y - ty) ^ 2) end
        local g, prev, closed = { [s] = 0 }, {}, {}
        hpush(H, h(s), s)
        local START, GOAL = s, t
        local aexp = 0
        local found = false
        while true do
            local u = hpop(H)
            if not u then break end
            if not closed[u] then
                closed[u] = true
                aexp = aexp + 1
                if u == GOAL then found = true break end
                local gu = g[u]
                local function relax(v, c_)
                    if closed[v] then return end
                    local ng = gu + c_
                    if ng < (g[v] or 1e18) then g[v] = ng; prev[v] = u; hpush(H, ng + h(v), v) end
                end
                if u == START then
                    for v, d in pairs(gs) do if G.absC[v] then relax(v, d) end end
                    if gs[GOAL] then relax(GOAL, gs[GOAL]) end
                else
                    local cu = G.absC[u]
                    if cu and not G.done[cu] then decode(cu) end
                    local T = G.intra[(cu and G.dry[cu]) and 0 or mode][u]
                    if T then for i = 1, #T - 1, 2 do relax(T[i], T[i + 1]) end end
                    -- to the goal from its own cluster
                    if cu == ct and gt[u] then relax(GOAL, gt[u]) end
                    -- across a cluster border (or a lift) to the abstract node there
                    local n_ = nbrs(u, NV, NL)
                    for i = 1, n_ do
                        local v = NV[i]
                        local cv = clusterOfCell(floor(v / 8))
                        if not G.done[cv] then decode(cv) end
                        if (cv ~= cu or NL[i] < 0) and G.absC[v] then relax(v, stepCost(u, v, NL[i], mode)) end
                    end
                end
            end
        end
        WG.stats.aexp = aexp
        if not found then WG.stats.ms = debugprofilestop() - t0 WG.stats.why = "abstract search found nothing" return nil end
        local ab, u = {}, GOAL
        while u do ab[#ab + 1] = u; u = prev[u] end
        local seq = {}
        for i = #ab, 1, -1 do seq[#seq + 1] = ab[i] end
        WG.stats.abstract = #seq
        -- refine
        cells = {}
        local function add(list) for i = (#cells > 0 and 2 or 1), #list do cells[#cells + 1] = list[i] end end
        for i = 1, #seq - 1 do
            local a, b = seq[i], seq[i + 1]
            local part
            local ca, cb = clusterOfCell(floor(a / 8)), clusterOfCell(floor(b / 8))
            if G.lift[a] == b or (a ~= START and ca ~= cb) then part = { a, b }
            elseif a == START then part = chain(ps, s, b)
            elseif b == GOAL then
                local p2 = chain(pt, t, a)
                if p2 then part = {} for k = #p2, 1, -1 do part[#part + 1] = p2[k] end end
            else part = astar(a, b, mode, ca) end
            if not part then
                WG.stats.ms = debugprofilestop() - t0
                WG.stats.why = ("refine failed at step %d of %d (%s -> %s, clusters %s %s)"):format(i, #seq, tostring(a), tostring(b), tostring(G.absC[a]), tostring(G.absC[b]))
                return nil
            end
            add(part)
        end
    end
    WG.stats.cells = #cells
    local sm = smooth(cells, mode)
    local out = {}
    for i, u in ipairs(sm) do
        local x, y, z = XY(u)
        out[i] = { x = x, y = y, z = z, node = u, wet = Wet(u) }
    end
    -- the real ends
    out[1].x, out[1].y = x1, y1
    out[#out].x, out[#out].y = x2, y2
    WG.stats.ms = debugprofilestop() - t0
    WG.stats.cellPath = cells
    return out
end
