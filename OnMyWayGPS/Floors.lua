local ADDON, ns = ...

-- Floors: upper floors, bridges, undergrounds and city levels the ground grid can't describe.
-- Data from Tools\roads\gen_floors.py (Data\Floors0/1.lua): per "area" (a building or a group of
-- them) a box of 2-yard cells; a cell either uses the ground grid (plain) or lists its floors
-- (height, door = a ground spot you can step to is next to it, isolated = not reached on foot,
-- e.g. Undercity, reached by lifts). The ground under a floor may also be free (under a bridge).
--
-- Routing: a leg that starts on a floor walks this 2-yard grid to the nearest door that leads
-- towards the goal, then the ground grid takes over (and the other way round at the end).
-- The player's floor is guessed (addons get no height) and corrected as you move:
-- continuity, indoor/outdoor changes, map changes, and "no such floor here" all re-guess.

local FL = {}
ns.Floors = FL

local RES, CLIMB = 2, 1.6
-- Liquid on floors (Undercity's slime canals, fountains, pools, sewers): this deep or more is swum,
-- at FLOOR_SWIM times a step whatever the Travel menu says about swimming (that switch is for lakes
-- and rivers outdoors: a city's canal is never the way). WADE_DEEP: knee-deep or more; WADE: a puddle.
local SWIM_DEPTH, FLOOR_SWIM = 1.5, 25
local KNEE, WADE_DEEP, WADE = 0.75, 4, 1.25
-- A dry floor right beside such liquid (a canal's walkway edge) costs EDGE times a step, so a route
-- keeps to the middle of a walkway instead of drawing along the brink (or over it on the map).
local EDGE, EDGE_DZ = 1.4, 6
local LIFT_COST = 150             -- a lift ride (waiting included) counts like walking this many yards
local TILE = 1600 / 3
local TOPO = 32 * TILE
local floor, sqrt, abs = math.floor, math.sqrt, math.abs
local SQ2 = sqrt(2)
local DIRS = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 }, { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }
-- walls: a floor's mask has bit 1 = no way to row-1, 2 = row+1, 4 = col-1, 8 = col+1.
-- WOUT[d] = bits that stop leaving by direction d, WIN[d] = bits on the arriving floor that stop it.
local WOUT = { 1, 2, 4, 8, 1 + 4, 1 + 8, 2 + 4, 2 + 8 }
local WIN = { 2, 1, 8, 4, 2 + 8, 2 + 4, 1 + 8, 1 + 4 }
-- (a lookup table: is any of `bits` set in the mask `m`? Both are 0-15.)
local HASTAB = {}
for m = 0, 15 do
    for b = 0, 15 do
        local any = false
        for _, v in ipairs({ 1, 2, 4, 8 }) do
            if b % (v * 2) >= v and m % (v * 2) >= v then any = true end
        end
        HASTAB[m * 16 + b] = any
    end
end
local function Has(m, bits)
    if not m or m == 0 then return false end
    return HASTAB[(m % 16) * 16 + bits]
end

----------------------------------------------------------------------
-- Data
----------------------------------------------------------------------
local index = {}          -- [c] = { [tileKey] = { area, ... } }

local function TileKey(x, y) return floor((TOPO - x) / TILE) * 64 + floor((TOPO - y) / TILE) end

local function Index(c)
    if index[c] ~= nil then return index[c] end
    local list = ns.floors and ns.floors[c]
    if not list then index[c] = false return false end
    local idx = {}
    for _, a in ipairs(list) do
        local s, e = a.n - a.h * RES, a.w - a.wd * RES          -- south and east edges
        for tr = floor((TOPO - a.n) / TILE), floor((TOPO - s) / TILE) do
            for tc = floor((TOPO - a.w) / TILE), floor((TOPO - e) / TILE) do
                local k = tr * 64 + tc
                idx[k] = idx[k] or {}
                table.insert(idx[k], a)
            end
        end
    end
    index[c] = idx
    return idx
end

-- cells of an area, decoded on first use: cells[k] = { z1, z2, ..., free = bool, door = {..}, iso = {..},
-- map = {..}, wet = {..}, bg, bk } (bg = what the free ground is, bk[j] = what floor j is in a building
-- (batch 40, gen_floors "bf" and "bg"): kind + 4 x name, see Story; nil = not in a building) (wet[j] = yards of water or other liquid over floor j, 0 = dry) (map[j] = the game map, uiMapID, that floor j is on, from the client's tables; nil = not known)
-- Unpacked areas are kept while they are in use: past KEEP_BYTES in all, the ones not used for the longest
-- time are packed away again (Trim) and unpack once more when they are needed.
-- `pause` (Warm): called every so often while a big area unpacks, so the work can be spread over frames.
local KEEP_BYTES, KEEP_SEC = 40 * 1048576, 60
local opened, openBytes, clock = {}, 0, 0           -- [area] = its size in memory, about
local function Cells(a, pause)
    if a.cells then a.used = clock return a.cells end
    local d, cells = a.d, {}
    local i, k, n = 1, 0, #d
    local t, ti, tleft, tmap = a.t, 1, 0, nil        -- map tags: pairs (count, index into a.m)
    local wb, bi, bleft, bmask = a.b, 1, 0, 0          -- walls: pairs (count, mask)
    local function NextWall()
        if not wb then return 0 end
        if bleft == 0 then
            if bi > #wb then return 0 end
            bleft, bmask = wb:byte(bi), wb:byte(bi + 1)
            bi = bi + 2
        end
        bleft = bleft - 1
        return bmask
    end
    local function NextMap()
        if not t then return nil end
        if tleft == 0 then
            if ti > #t then return nil end
            tleft = t:byte(ti)
            local x = t:byte(ti + 1)
            tmap = x > 0 and a.m and a.m[x] or nil
            ti = ti + 2
        end
        tleft = tleft - 1
        return tmap
    end
    local qb, qi, qleft, qdepth = a.q, 1, 0, 0         -- liquid depth over each floor: pairs (count, quarter yards)
    local function NextWet()
        if not qb then return 0 end
        if qleft == 0 then
            if qi > #qb then return 0 end
            qleft, qdepth = qb:byte(qi), qb:byte(qi + 1) / 4
            qi = qi + 2
        end
        qleft = qleft - 1
        return qdepth
    end
    local zs, zi, zleft, zarea = a.z, 1, 0, nil       -- game areas: pairs (count, index into a.ar)
    local function NextArea()
        if not zs then return nil end
        if zleft == 0 then
            if zi > #zs then return nil end
            zleft = zs:byte(zi)
            local x = zs:byte(zi + 1)
            zarea = x > 0 and a.ar and a.ar[x] or nil
            zi = zi + 2
        end
        zleft = zleft - 1
        return zarea
    end
    local function Stories(s)                        -- building floors: pairs (count, value)
        local si, left, val = 1, 0, 0
        return function()
            if not s then return nil end
            if left == 0 then
                if si > #s then return nil end
                left, val = s:byte(si), s:byte(si + 1)
                si = si + 2
            end
            left = left - 1
            return val > 0 and val or nil
        end
    end
    local NextStory, NextGround = Stories(a.bf), Stories(a.bg)
    -- (most cells are like many others: cells with the same floors share one table, and cells whose
    -- floors differ only in height share everything but their heights, so nobody may write to a cell)
    local areas, where, kinds, chain, like, same, made = {}, {}, {}, {}, {}, {}, {}
    local na, nw, nk, nc, nm = 0, 0, 0, 300, 2 ^ 24
    local zr, dv, mv, wv, av, qv, sv = {}, {}, {}, {}, {}, {}, {}
    local turns, filled, sorts = 0, 0, 0
    while i <= n do
        turns = turns + 1
        if pause and turns % 128 == 0 then
            pause()
            if a.cells then a.used = clock return a.cells end     -- (needed meanwhile, and unpacked in one go)
        end
        local b = d:byte(i)
        if b == 0 then
            k = k + 1 + d:byte(i + 1)
            i = i + 2
        else
            local cnt = b % 128
            local free = b >= 128
            local bg = free and NextGround() or nil
            -- what this cell's floors are like, as a number: `kid` stands for the list so far
            local kid = free and 2 + (bg or 0) or 1
            for j = 1, cnt do
                local lo, hi = d:byte(i + 2 * j - 1), d:byte(i + 2 * j)
                local v = lo + hi * 256
                zr[j] = v % 16384
                dv[j] = floor(v / 16384)                 -- 2 = door, 1 = iso
                mv[j], wv[j], av[j], qv[j], sv[j] = NextMap() or 0, NextWall(), NextArea() or false, NextWet(), NextStory() or 0
                local ar = areas[av[j]]                  -- (an area is an id or a name)
                if not ar then na = na + 1 ar = na areas[av[j]] = ar end
                local pk = mv[j] * 65536 + ar
                local w = where[pk]
                if not w then nw = nw + 1 w = nw where[pk] = w end
                local fk = (((dv[j] * 256 + wv[j]) * 256 + qv[j] * 4) * 256 + sv[j]) * 65536 + w
                local f = kinds[fk]
                if not f then nk = nk + 1 f = nk kinds[fk] = f end
                local ck = kid * 65536 + f
                kid = chain[ck]
                if not kid then nc = nc + 1 kid = nc chain[ck] = kid end
            end
            local mt = like[kid]
            if not mt then
                local t = { free = free, bg = bg, door = {}, iso = {}, map = {}, wall = {}, area = {}, wet = {} }
                for j = 1, cnt do
                    t.door[j] = dv[j] >= 2
                    t.iso[j] = dv[j] % 2 == 1
                    if mv[j] > 0 then t.map[j] = mv[j] end
                    t.wall[j] = wv[j]
                    if av[j] then t.area[j] = av[j] end
                    t.wet[j] = qv[j]
                    if sv[j] > 0 then
                        t.bk = t.bk or {}
                        t.bk[j] = sv[j]
                    end
                end
                mt = { __index = t }
                sorts = sorts + 1
                like[kid] = mt
            end
            local id = kid
            for j = 1, cnt do
                local ck = id * 16384 + zr[j]
                id = same[ck]
                if not id then nm = nm + 1 id = nm same[ck] = id end
            end
            local e = made[id]
            if not e then
                e = {}
                for j = 1, cnt do e[j] = (zr[j] - 8192) / 2 end
                setmetatable(e, mt)
                made[id] = e
            end
            cells[k] = e
            filled = filled + 1
            k = k + 1
            i = i + 1 + 2 * cnt
        end
    end
    a.cells, a.used = cells, clock
    opened[a] = filled * 56 + (nm - 2 ^ 24) * 80 + sorts * 800
    openBytes = openBytes + opened[a]
    -- the ground's walls (batch 28, gen_floors "gw"): pairs (count, mask) over every cell of the box;
    -- a.gwall[k] = mask (bits 1-8 as a floor's walls, 16 = ground you can't stand on), nonzero only
    local gwb = a.gw
    if gwb then
        local gw, k2 = {}, 0
        for i = 1, #gwb - 1, 2 do
            local cnt, m = gwb:byte(i), gwb:byte(i + 1)
            if m ~= 0 then for j = k2, k2 + cnt - 1 do gw[j] = m end end
            k2 = k2 + cnt
        end
        a.gwall = gw
    end
    -- lifts: bottom and top landings as nodes (cell*16 + floor; floor 0 = the ground)
    local L = a.lifts
    a.landings = nil
    if L then
        local function node(r, col, z)
            local k = r * a.wd + col
            if not z then return k * 16 end
            local e = cells[k]
            for j = 1, e and #e or 0 do if math.abs(e[j] - z) <= 0.75 then return k * 16 + j end end
        end
        a.lift = {}
        for i = 1, #L - 5, 6 do
            local b, t = node(L[i], L[i + 1], L[i + 2]), node(L[i + 3], L[i + 4], L[i + 5] or nil)
            if b and t then
                a.lift[b], a.lift[t] = t, b
                a.landings = a.landings or {}
                table.insert(a.landings, b)
                table.insert(a.landings, t)
            end
        end
    end
    -- steep steps (batch 25, gen_floors "st"): stairs steeper than the usual rule on the way to a
    -- floor where someone you talk to or a quest object stands; walked like any step, both ways
    local S = a.st
    if S then
        local function node(r, col, z)
            local k = r * a.wd + col
            local e = cells[k]
            for j = 1, e and #e or 0 do if math.abs(e[j] - z) <= 0.4 then return k * 16 + j end end
        end
        a.steps = {}
        for i = 1, #S - 5, 6 do
            local p, q = node(S[i], S[i + 1], S[i + 2]), node(S[i + 3], S[i + 4], S[i + 5])
            if p and q then
                a.steps[p] = a.steps[p] or {}
                a.steps[q] = a.steps[q] or {}
                table.insert(a.steps[p], q)
                table.insert(a.steps[q], p)
            end
        end
    end
    return cells
end

-- the area and cell at a world point (x north, y west), or nil
local function At(c, x, y)
    if not (c and x and y) then return nil end
    local idx = Index(c)
    if not idx then return nil end
    -- (area boxes can overlap: a small building's box inside a city's. Prefer the one that has
    -- floors at this spot, else the first whose box holds it.)
    local fa, fr, fc
    for _, a in ipairs(idx[TileKey(x, y)] or {}) do
        local r, col = floor((a.n - x) / RES), floor((a.w - y) / RES)
        if r >= 0 and col >= 0 and r < a.h and col < a.wd then
            if Cells(a)[r * a.wd + col] then return a, r, col end
            if not fa then fa, fr, fc = a, r, col end
        end
    end
    return fa, fr, fc
end
FL.At = At
FL.Cells = Cells

-- Pack away the areas not used for the longest time, down to `keep` bytes; none used in the last `sec` seconds.
function FL.Trim(keep, sec)
    clock = GetTime()
    if openBytes <= (keep or KEEP_BYTES) then return end
    local list = {}
    for a in pairs(opened) do if clock - a.used >= (sec or KEEP_SEC) then list[#list + 1] = a end end
    table.sort(list, function(p, q) return p.used < q.used end)
    for _, a in ipairs(list) do
        if openBytes <= (keep or KEEP_BYTES) then break end
        a.cells, a.gwall, a.edge, a.lift, a.landings, a.steps = nil, nil, nil, nil, nil, nil
        openBytes = openBytes - opened[a]
        opened[a] = nil
    end
end
-- Unpack the areas at a world spot (or within `near` yards of it) ahead of time, pausing in between.
function FL.Warm(c, x, y, near, pause)
    local idx = c and x and y and Index(c)
    if not idx then return end
    near = near or 0
    for tr = floor((TOPO - x - near) / TILE), floor((TOPO - x + near) / TILE) do
        for tc = floor((TOPO - y - near) / TILE), floor((TOPO - y + near) / TILE) do
            for _, a in ipairs(idx[tr * 64 + tc] or {}) do
                if x <= a.n + near and x >= a.n - a.h * RES - near and y <= a.w + near and y >= a.w - a.wd * RES - near then
                    Cells(a, pause)
                end
            end
        end
    end
end
-- (for the offline checks) about how much memory the unpacked areas take
function FL.OpenBytes() return openBytes end

-- Ground-grid cells with a walkable floor (bridges): NavTerrain treats water there as land.
function FL.BridgeCells(c)
    local s = ns.floorCells and ns.floorCells[c]
    if not s then return nil end
    local set = {}
    for i = 1, #s - 3, 4 do
        local b1, b2, b3, b4 = s:byte(i, i + 3)
        set[b1 + b2 * 256 + b3 * 65536 + b4 * 16777216] = true
    end
    return set
end

-- Links of the ground grid that walls cut (batch 28, gen_floors): { [row*2048+col] = mask } (bit d-1 =
-- NavTerrain's direction d), for TR.SetCuts.
function FL.GroundCuts(c)
    local s = ns.groundCuts and ns.groundCuts[c]
    if not s then return nil end
    local set = {}
    for i = 1, #s - 4, 5 do
        local b1, b2, b3, b4, m = s:byte(i, i + 4)
        set[b1 + b2 * 256 + b3 * 65536 + b4 * 16777216] = m
    end
    return set
end

----------------------------------------------------------------------
-- Search on the 2-yard grid of one area
----------------------------------------------------------------------
-- A node is cell*16 + f: f = 0 the ground, f = 1.. the cell's floors (low to high).
-- Cells outside the area's box are plain ground.
local function Pos(a, k)
    local r, col = floor(k / a.wd), k % a.wd
    return a.n - (r + 0.5) * RES, a.w - (col + 0.5) * RES
end

-- Is floor j of cell k a dry floor beside liquid knee-deep or more, at about its height (within
-- EDGE_DZ yards)? Worked out on first use and kept (a.edge[node] = true/false).
local function Edge(a, cells, k, j)
    local node = k * 16 + j
    local ed = a.edge
    if not ed then ed = {} a.edge = ed end
    local v = ed[node]
    if v ~= nil then return v end
    v = false
    local e = cells[k]
    local z = e and e[j]
    if z and e.wet[j] == 0 then
        local r, col = floor(k / a.wd), k % a.wd
        for d = 1, 8 do
            local nr, nc = r + DIRS[d][1], col + DIRS[d][2]
            local ne = nr >= 0 and nc >= 0 and nr < a.h and nc < a.wd and cells[nr * a.wd + nc]
            if ne then
                for i = 1, #ne do
                    if ne.wet[i] >= KNEE and abs(ne[i] - z) <= EDGE_DZ then v = true break end
                end
            end
            if v then break end
        end
    end
    ed[node] = v
    return v
end

-- Search from node `s`. With `goal` (a node): the way to it. Without: the way to the first ground
-- spot, aiming for world point (tx, ty) (ties broken by distance to it). Returns a list of nodes.
-- With `want` (no goal): keeps going after the first way out and returns up to `want` ways out at
-- least EXIT_APART yards apart, each { nodes = list, g = cost inside }, in the order found.
local EXIT_APART, EXIT_MORE = 60, 700  -- (and gives up on more once they cost this much more inside)
local function Search(a, s, goal, tx, ty, ceder, maxExp, want)
    local cells = Cells(a)
    local H, Wd = a.h, a.wd
    local gx, gy
    if goal then gx, gy = Pos(a, floor(goal / 16)) else gx, gy = tx, ty end
    local q = ns.Terrain.NewQueue()
    local g, came, closed = { [s] = 0 }, {}, {}
    local an, aw = a.n, a.w
    local function hRC(r, col)
        local x, y = an - (r + 0.5) * RES, aw - (col + 0.5) * RES
        return sqrt((x - gx) ^ 2 + (y - gy) ^ 2)
    end
    local function h(k)
        local kk = floor(k / 16)
        return hRC(floor(kk / Wd), kk % Wd)
    end
    -- (one function for every neighbor: made once per search, not once per step)
    local function try(nn, ng, from, hn)
        if closed[nn] then return end
        local old = g[nn]
        if not old or ng < old then
            g[nn], came[nn] = ng, from
            q.poe(ng + hn, nn)
        end
    end
    q.poe(h(s), s)
    local exp, found = 0, nil
    local porFuncao = type(ceder) == "function"
    local exits = want and {}
    local function Trace(n)
        local out = {}
        while n do
            table.insert(out, 1, n)
            n = came[n]
        end
        return out
    end
    -- a way out found: the only one, or one more (unless it's next to one found already)
    local function Exit(n)
        if not exits then found = n return true end
        local x, y = Pos(a, floor(n / 16))
        for _, e in ipairs(exits) do
            if (e.x - x) ^ 2 + (e.y - y) ^ 2 < EXIT_APART * EXIT_APART then return false end
        end
        exits[#exits + 1] = { nodes = Trace(n), g = g[n], x = x, y = y }
        return #exits >= want
    end
    local liftsOn = a.lift and not (ns.Travel and not ns.Travel.On("lift"))
    local gwall = a.gwall
    -- (the ground of cell nk can be stood on: under floors when they leave room (free), else unless the
    -- data says it can't (a hole, a low roof). And no ground wall on its side `bits`.)
    local function groundIn(nk, ne, bits)
        if ne then if not ne.free then return false end
        elseif gwall and (gwall[nk] or 0) >= 16 then return false end
        return not (gwall and Has(gwall[nk], bits))
    end
    local STEPD = RES * SQ2
    local LIMD = CLIMB * SQ2
    while not q.vazia() do
        local node = q.tira()
        if not closed[node] then
            closed[node] = true
            local k, f = floor(node / 16), node % 16
            local gn = g[node]
            if exits and exits[1] and gn > exits[1].g + EXIT_MORE then break end
            if goal and node == goal then found = node break end
            if not goal and f == 0 and node ~= s then
                if Exit(node) then break end
            else
                exp = exp + 1
                if exp > (maxExp or 60000) then break end
                if porFuncao and exp % 256 == 0 and coroutine.running() and ceder() then coroutine.yield() end
                local r, col = floor(k / Wd), k % Wd
                local e = cells[k]
                local up = liftsOn and a.lift[node]
                if up and not closed[up] then                       -- ride the lift
                    try(up, gn + LIFT_COST, node, h(up))
                end
                local steep = a.steps and a.steps[node]
                if steep then                                       -- a steep step (stairs)
                    for _, sn in ipairs(steep) do
                        if not closed[sn] then try(sn, gn + RES * 1.5, node, h(sn)) end
                    end
                end
                local z = f > 0 and e and e[f]
                local isDoor = f > 0 and e and e.door[f]
                local myWall = f > 0 and e and e.wall and e.wall[f] or 0
                if f == 0 and gwall then myWall = (gwall[k] or 0) % 16 end
                local stepOut, done = false, false
                for d = 1, 8 do
                    local dd = DIRS[d]
                    local nr, nc = r + dd[1], col + dd[2]
                    -- (outside the box only as ground, and only a few cells out)
                    if nr >= -2 and nc >= -2 and nr < H + 2 and nc < Wd + 2 and not Has(myWall, WOUT[d]) then
                        if nr >= 0 and nc >= 0 and nr < H and nc < Wd then
                            local nk = nr * Wd + nc
                            local ng = gn + (d > 4 and STEPD or RES)
                            local hn = hRC(nr, nc)
                            local ne = cells[nk]
                            if f == 0 then
                                if groundIn(nk, ne, WIN[d]) then try(nk * 16, ng, node, hn) end
                                if ne then
                                    for j = 1, #ne do if ne.door[j] and not Has(ne.wall[j], WIN[d]) then try(nk * 16 + j, ng, node, hn) end end
                                end
                            else
                                if ne then
                                    local lim = d > 4 and LIMD or CLIMB
                                    for j = 1, #ne do
                                        if abs(ne[j] - z) <= lim and not Has(ne.wall[j], WIN[d]) then
                                            local w = ne.wet[j]
                                            local st = d > 4 and STEPD or RES
                                            if w > 0 then
                                                -- (a canal bed, a pool: only when there's no dry way at all)
                                                try(nk * 16 + j, gn + st * (w >= SWIM_DEPTH and FLOOR_SWIM or w >= KNEE and WADE_DEEP or WADE), node, hn)
                                            elseif Edge(a, cells, nk, j) then
                                                try(nk * 16 + j, gn + st * EDGE, node, hn)
                                            else
                                                try(nk * 16 + j, ng, node, hn)
                                            end
                                        end
                                    end
                                end
                                if isDoor and groundIn(nk, ne, WIN[d]) then try(nk * 16, ng, node, hn) end
                            end
                        elseif f > 0 and isDoor and not goal and not stepOut then
                            stepOut = true    -- a door at the box edge: step out here
                            if Exit(node) then done = true end
                        end
                    end
                end
                if found or done then break end
            end
        end
    end
    -- (no way: also what was reached, how much and how to trace back to it, for SearchSnap)
    if exits then
        if exits[1] then return exits end
        return nil, closed, exp, Trace
    end
    if not found then return nil, closed, exp, Trace end
    return Trace(found)
end

-- Floor nodes near node `n` of area `a`: within SNAP cells, at most SNAP_DZ yards above or below
-- it, nearest first (yards apart plus the height between), those `keep(node)` says yes to.
local SNAP, SNAP_DZ, SNAP_TRIES = 4, 6, 4
local function Near(a, n, keep)
    local cells = Cells(a)
    local k, f = floor(n / 16), n % 16
    local e0 = cells[k]
    local z = f > 0 and e0 and e0[f]
    if not z then return {} end
    local r, col = floor(k / a.wd), k % a.wd
    local out = {}
    for dr = -SNAP, SNAP do
        for dc = -SNAP, SNAP do
            local nr, nc = r + dr, col + dc
            if nr >= 0 and nc >= 0 and nr < a.h and nc < a.wd then
                local nk = nr * a.wd + nc
                local e = cells[nk]
                for j = 1, e and #e or 0 do
                    local dz = abs(e[j] - z)
                    local node = nk * 16 + j
                    if dz <= SNAP_DZ and node ~= n and keep(node) then
                        out[#out + 1] = { node = node, d = sqrt(dr * dr + dc * dc) * RES + dz }
                    end
                end
            end
        end
    end
    table.sort(out, function(p, q) return p.d < q.d end)
    return out
end

-- Search, and when it finds no way: the floor guess or the stop may sit on a scrap of floor the data
-- cut off from the rest (a table top, a ledge, a step too high for it) though you walk off it in game.
-- 1. Start again from a spot beside the start (a few yards away, about the same height) that the
--    failed search didn't reach, up to SNAP_TRIES times.
-- 2. Still none and there's a goal: the way to the spot beside the goal that a search did reach.
-- Returns what Search returns (the start's or the goal's spot changed: the caller puts the real
-- start and end points on the path anyway).
local function SearchSnap(a, s, goal, tx, ty, ceder, maxExp, want)
    local res, closed, n, trace = Search(a, s, goal, tx, ty, ceder, maxExp, want)
    if res or not closed then return res end
    local seen, best = { closed }, { closed = closed, n = n or 0, trace = trace }
    local function Unseen(node)
        for _, c in ipairs(seen) do if c[node] then return false end end
        return true
    end
    local tries = 0
    for _, cand in ipairs(Near(a, s, Unseen)) do
        if tries >= SNAP_TRIES then break end
        if Unseen(cand.node) then
            tries = tries + 1
            local r2, c2, n2, t2 = Search(a, cand.node, goal, tx, ty, ceder, maxExp, want)
            if r2 then return r2 end
            if not c2 then break end
            seen[#seen + 1] = c2
            if (n2 or 0) > best.n then best = { closed = c2, n = n2 or 0, trace = t2 } end
        end
    end
    if goal then
        local bc = best.closed
        local spot = Near(a, goal, function(node) return bc[node] end)[1]
        if spot then return best.trace(spot.node) end
    end
    return nil
end

-- Node list -> points {c, x, y, fl}; straight runs on one layer are merged.
local function Points(c, a, nodes)
    local pts = {}
    for i, node in ipairs(nodes) do
        local k, f = floor(node / 16), node % 16
        local x, y = Pos(a, k)
        local e = f > 0 and Cells(a)[k]
        pts[#pts + 1] = { c = c, x = x, y = y, fl = f > 0 or nil, k = k, z = e and e[f] or nil, door = e and e.door[f] or nil }
    end
    local out = { pts[1] }
    for i = 2, #pts - 1 do
        local p, q, r = out[#out], pts[i], pts[i + 1]
        local same = (p.fl == q.fl) and (q.fl == r.fl)
        local d1r, d1c = floor(q.k / a.wd) - floor(p.k / a.wd), q.k % a.wd - p.k % a.wd
        local d2r, d2c = floor(r.k / a.wd) - floor(q.k / a.wd), r.k % a.wd - q.k % a.wd
        if not same or d1r * d2c ~= d1c * d2r or d1r * d2r + d1c * d2c < 0 then out[#out + 1] = q end
    end
    if #pts > 1 then out[#out + 1] = pts[#pts] end
    for _, p in ipairs(out) do p.k = nil end
    return out
end

----------------------------------------------------------------------
-- Which floor: guesses
----------------------------------------------------------------------
-- A place: { a = area, r = row, col = column, f = floor index } (f = 0: the ground), or nil = the
-- ground grid. Guess for a point when nothing else is known: `under` = prefer a floor not reached
-- on foot (a lift/portal place such as Undercity) when there is one.
-- `mapID` = the game map you're on: floors tagged with another map are left out, and a floor not
-- reached on foot that is tagged with your map (Undercity under Tirisfal) is taken first.
-- (a floor tagged with a map above or below yours fits too: a floor tagged Eastern Kingdoms fits
-- Tirisfal. One tagged with a map beside yours doesn't: Undercity's floors don't fit Tirisfal.)
local lineage = {}
local function Within(child, parent)
    local key = child * 100000 + parent
    if lineage[key] ~= nil then return lineage[key] end
    local m, n, ok = child, 0, false
    while m and m ~= 0 and n < 8 do
        if m == parent then ok = true break end
        local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(m)
        m, n = info and info.parentMapID, n + 1
    end
    lineage[key] = ok
    return ok
end

local function Fits(e, j, mapID)
    local m = e.map and e.map[j]
    return not (mapID and m) or m == mapID or Within(mapID, m) or Within(m, mapID)
end

-- The floors here that the place name the game shows (the subzone over the minimap) points at,
-- or nil when it doesn't tell them apart. Each floor has the name the game shows there (e.g.
-- Undercity's "Trade Quarter"; "" = not known). A floor with your subzone's name wins; else
-- floors with no name or your zone's name beat floors named after another place (in the Ruins of
-- Lordaeron, Undercity's halls below are not where you are).
local function NamedFloors(c, e)
    if not (e.area and next(e.area)) then return nil end
    local sub = GetSubZoneText and GetSubZoneText() or ""
    local zone = GetZoneText and GetZoneText() or ""
    if sub == "" then sub = zone end                 -- (only the zone: it can pick, not rule out)
    local score, best, worst = {}, 0, 9
    for j = 1, #e do
        local nm = e.area[j]
        local s = (not nm or nm == "") and 1 or nm == sub and 3 or (nm == zone or sub == zone) and 1 or 0
        score[j] = s
        if s > best then best = s end
        if s < worst then worst = s end
    end
    if best == worst then return nil end              -- (all alike: no help)
    local only = {}
    for j = 1, #e do if score[j] == best then only[j] = true end end
    return only
end
FL.NamedFloors = NamedFloors

-- `walked` = you got here on foot from the ground or a floor reached on foot: then a floor not
-- reached on foot (a lift/portal place) can't be yours (Undercity's level under the Ruins).
-- `here` = it's for the player: the subzone name can then pick among stacked floors.
local function Guess(c, x, y, indoors, under, mapID, walked, here)
    local a, r, col = At(c, x, y)
    if not a then return nil end
    local e = Cells(a)[r * a.wd + col]
    if not e then return nil end
    local only = here and #e > 1 and NamedFloors(c, e) or nil
    if only then
        local fit = false
        for j = 1, #e do if only[j] and Fits(e, j, mapID) then fit = true end end
        if not fit then only = nil end
    end
    if only then
        -- the name says which floors: the highest of them reached on foot, else the highest
        for j = #e, 1, -1 do if only[j] and not e.iso[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
        for j = #e, 1, -1 do if only[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
    end
    local any = false
    for j = 1, #e do
        if Fits(e, j, mapID) then any = true end
        if mapID and e.map[j] == mapID and e.iso[j] then under = true end
    end
    if not any then
        if e.free then return nil end
        mapID = nil                                   -- (no floor of this map and no ground: the old guess)
    end
    -- (batch 32: where you stand, on a spot with open ground and no place reached by lift or portal,
    -- the ground floor: a house's ground floor is plain ground in the data, its kept floors upstairs)
    local groundFloor = here and e.free and not under
    if groundFloor then for j = 1, #e do if e.iso[j] then groundFloor = false end end end
    if walked then
        local found = false
        for j = 1, #e do if not e.iso[j] then found = true end end
        if found or e.free then
            under = false
            if e.free and (not indoors or groundFloor) then
                -- (the ground, unless the only floors you could have walked onto are above it)
                return nil
            end
            for j = 1, #e do if not e.iso[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
            for j = 1, #e do if not e.iso[j] then return { a = a, r = r, col = col, f = j } end end
            return nil
        end
    end
    if under then
        -- the highest such floor: places under the ground are entered from above, and the deeper
        -- levels (sewers, canal beds) are the rarer place to be (Undercity's Trade Quarter ring
        -- at -41 stands over a level at -62)
        for j = #e, 1, -1 do if e.iso[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
    end
    if e.free and (not indoors or groundFloor) then return nil end
    if indoors or not e.free then
        -- indoors: the lowest floor reached on foot, else the lowest
        for j = 1, #e do if not e.iso[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
        for j = 1, #e do if Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j } end end
        return { a = a, r = r, col = col, f = 1 }
    end
end
FL.Guess = Guess

-- Is `mapID` a level of its own under or inside another zone (Undercity under Tirisfal's Ruins)?
-- The map type can't tell on this client (Undercity is a plain zone), so look at the continent
-- map: at that spot it shows another zone (Tirisfal) when this map is a level below it.
-- (mx, my) = a point on `mapID` (0-1). Answers are kept for the session.
local subCache = {}
local function ContinentOf(mapID)
    local m, n = mapID, 0
    local T = Enum and Enum.UIMapType
    while m and n < 6 do
        local info = C_Map.GetMapInfo(m)
        if not info then return nil end
        if T and info.mapType == T.Continent then return m end
        m, n = info.parentMapID, n + 1
    end
end

-- Maps known to be under the ground (the game gives no other sign for these: Undercity reports
-- "outdoors", is a plain zone, and the continent map shows it at its own spot). More can be marked
-- in game with /omw floor below (saved per account).
local BELOW = { [1458] = true }        -- Undercity

local function IsSubMap(mapID, mx, my)
    local info = mapID and C_Map.GetMapInfo(mapID)
    if not info then return false end
    if BELOW[mapID] or (ns.db and ns.db.belowMaps and ns.db.belowMaps[mapID]) then return true end
    local T = Enum and Enum.UIMapType
    if T and (info.mapType == T.Dungeon or info.mapType == T.Micro) then return true end
    if subCache[mapID] ~= nil then return subCache[mapID] end
    if not (mx and my and C_Map.GetWorldPosFromMapPos and C_Map.GetMapInfoAtPosition and CreateVector2D) then
        local parent = info.parentMapID and C_Map.GetMapInfo(info.parentMapID)
        return T and parent and parent.mapType == T.Zone or false
    end
    local cont = ContinentOf(mapID)
    if not cont then return false end
    local ok, ci, wp = pcall(C_Map.GetWorldPosFromMapPos, mapID, CreateVector2D(mx, my))
    if not (ok and ci and wp) then return false end
    local ok2, _, cp = pcall(C_Map.GetMapPosFromWorldPos, ci, wp, cont)
    if not (ok2 and cp) then return false end
    local ok3, at = pcall(C_Map.GetMapInfoAtPosition, cont, cp.x, cp.y)
    if not (ok3 and at and at.mapID) then return false end
    local sub = at.mapID ~= mapID
    subCache[mapID] = sub
    return sub
end
FL.IsSubMap = IsSubMap

-- The floor of a stop (a quest giver, a vendor...): Undercity-like maps go to the floor below.
-- Who you met and on which floor (batch 35): when you talk to someone (quests, gossip, a vendor, a
-- flight master...) or use a quest object, the floor you're on is remembered for THAT creature or
-- object (its id from the game's GUID), account-wide in ns.db.metById[c]["c<id>" or "o<id>"] =
-- { x, y, z or "g", ... } (one entry per spawn spot, newest kept). A later stop for the same one
-- (stop.npc = the creature id, or "o<id>" for an object) ends on that level. It is never tied to a
-- spot: before batch 35 it was (ns.db.metFloors, 4-yard spots, whoever stood there), so talking to
-- Innkeeper Renee on the ground sent Marion Call's stop, standing over her, to the ground. That old
-- table is no longer read or written. A person's own known height (Data/NpcHeights.lua) still wins.
local MET_ID_NEAR, MET_SPOTS, MET_MAX = 30, 6, 3000
-- the key of a creature or object GUID: "c<id>" / "o<id>", or nil (a player, a pet, nothing)
local function GuidKey(guid)
    if type(guid) ~= "string" then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if not kind then return nil end
    if kind == "Creature" or kind == "Vehicle" then return "c" .. id end
    if kind == "GameObject" then return "o" .. id end
    return nil
end
FL.GuidKey = GuidKey
-- the key of a stop's id: stop.npc = a creature id (number), or "o<id>" for a quest object
local function StopKey(id)
    if type(id) == "number" then return "c" .. id end
    if type(id) == "string" and id:match("^o%d+$") then return id end
    return nil
end
local function SafeGuid(unit)
    if not UnitGUID then return nil end
    local ok, g = pcall(UnitGUID, unit)
    if not ok or (issecretvalue and issecretvalue(g)) then return nil end
    return g
end
-- who the dialog is with: the "npc" unit (gossip, quests, vendors, flight masters, trainers, the
-- bank; quest objects too), else your target when it is a creature or object
local function MetWho()
    return GuidKey(SafeGuid("npc")) or GuidKey(SafeGuid("target"))
end
FL.MetWho, FL.StopKey = MetWho, StopKey
function FL.RememberHere(key)
    if not (ns.db and ns.Nav and ns.Nav.PlayerPos and ns.Nav.World) then return end
    key = key or MetWho()
    if not key then return end                        -- (nobody we can name: nothing is remembered)
    local m, px, py = ns.Nav.PlayerPos()
    if not m then return end
    local c, x, y = ns.Nav.World(m, px, py)
    if not c then return end
    local p = FL.Track(c, x, y, m, px, py)
    -- (not while the floor is a guess: a wrong guess saved here would outlive every fix)
    if FL.Unknown and FL.Unknown() then return end
    -- (where levels are stacked, only when the height followed step by step says the same: a lap of a stair lost on
    -- the way up a tower saved Thatog, on its top floor, as standing on the ground)
    local v = (p and p.f > 0 and p.z) or "g"
    if FL.Stacked(c, x, y, m, px, py) then v = FL.SureLevel(c, x, y, p) end
    if not v then return end
    ns.db.metById = ns.db.metById or {}
    local t = ns.db.metById[c] or {}
    ns.db.metById[c] = t
    local list = t[key]
    if not list then
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        if n >= MET_MAX then return end
        list = {}
        t[key] = list
    end
    -- the same spawn (within 10 yd): replaced; else a new spot, the oldest dropped past MET_SPOTS
    for i = 1, #list - 2, 3 do
        if (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2 <= 100 then
            table.remove(list, i) table.remove(list, i) table.remove(list, i)
            break
        end
    end
    list[#list + 1], list[#list + 2], list[#list + 3] = floor(x * 10 + 0.5) / 10, floor(y * 10 + 0.5) / 10, v
    while #list > MET_SPOTS * 3 do
        table.remove(list, 1) table.remove(list, 1) table.remove(list, 1)
    end
end
-- what was remembered for this creature or object near a spot: a height, "g" (the ground) or nil
local function Met(c, x, y, id)
    local key = StopKey(id)
    local t = key and ns.db and ns.db.metById and ns.db.metById[c]
    local list = t and t[key]
    if not list then return nil end
    local best, bd
    for i = 1, #list - 2, 3 do
        local d = (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2
        if d <= MET_ID_NEAR * MET_ID_NEAR and (not bd or d < bd) then best, bd = list[i + 2], d end
    end
    return best
end
FL.Met = Met
-- (batch I) where you met this creature or object nearest a spot, within far yards: x, y (or nil).
-- Someone who stands away from the data's spot gets their stop moved there (Navigation.lua StopWorld).
function FL.MetSpot(c, x, y, id, far)
    local key = StopKey(id)
    local t = key and ns.db and ns.db.metById and ns.db.metById[c]
    local list = t and t[key]
    if not list then return nil end
    local bx, by, bd
    for i = 1, #list - 2, 3 do
        local d = (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2
        if d <= far * far and (not bd or d < bd) then bx, by, bd = list[i], list[i + 1], d end
    end
    return bx, by
end

-- Known heights of the people you talk to and of quest objects (Data/NpcHeights.lua and
-- Data/ObjectHeights.lua, from the cmangos classic-db): ns.npcSpots[c], ns.objectSpots[c] and
-- ns.serviceSpots[c] (mailboxes, meeting stones, forges and anvils, herb and ore nodes on floors) =
-- { x, y, z, x, y, z, ... }. KnownZ = the height of the nearest one within `near` (4) yards of a
-- spot, or nil. Indexed in 8-yard squares on first use.
local spotIndex, spotList, idSpots, spotPeople = {}, {}, {}, {}
-- (batch 32) a person's own spawns by creature id (Data/NpcHeights.lua ns.npcIds): their height
-- wins over anyone else's nearby. The quest database's spot can be a few yards off the spawn.
local ID_NEAR = 30
local function ByIdZ(c, x, y, id)
    local byId = idSpots[c]
    if byId == nil then
        byId = {}
        local src, ids = ns.npcSpots and ns.npcSpots[c], ns.npcIds and ns.npcIds[c]
        if src and ids then
            for k = 1, #ids do
                local i = (k - 1) * 3 + 1
                local t = byId[ids[k]]
                if not t then t = {} byId[ids[k]] = t end
                t[#t + 1] = i
            end
        end
        idSpots[c] = byId
    end
    local list = byId[id]
    if not list then return nil end
    local src = ns.npcSpots[c]
    local bi, bd
    for _, i in ipairs(list) do
        local d = (src[i] - x) ^ 2 + (src[i + 1] - y) ^ 2
        if d <= ID_NEAR * ID_NEAR and (not bd or d < bd) then bi, bd = i, d end
    end
    if bi then return src[bi + 2], src[bi], src[bi + 1] end
end
-- `own` (batch Q): only quest objects, mailboxes and the like count, not people. Sarah Goode, on the ground 2 yd from Ataeric's book, gave the
-- book in the tomb under her feet her height, and the stop said its level was known.
local function KnownZ(c, x, y, near, npcId, own)
    if npcId then
        local z = ByIdZ(c, x, y, npcId)
        if z then return z end
    end
    local list = spotList[c]
    if list == nil then
        list = {}
        for k, spots in ipairs({ ns.npcSpots or {}, ns.objectSpots or {}, ns.serviceSpots or {} }) do
            local src = spots[c] or {}
            for i = 1, #src - 2, 3 do
                list[#list + 1], list[#list + 2], list[#list + 3] = src[i], src[i + 1], src[i + 2]
            end
            if k == 1 then spotPeople[c] = #list end
        end
        if #list == 0 then list = false end
        spotList[c] = list
    end
    if not list then return nil end
    local lim = (near or 4) ^ 2
    local idx = spotIndex[c]
    if not idx then
        idx = {}
        for i = 1, #list - 2, 3 do
            local k = floor(list[i] / 8) * 100000 + floor(list[i + 1] / 8)
            local b = idx[k]
            if not b then b = {} idx[k] = b end
            b[#b + 1] = i
        end
        spotIndex[c] = idx
    end
    local bx, by = floor(x / 8), floor(y / 8)
    local bz, bd
    local zs = {}
    for dx = -1, 1 do
        for dy = -1, 1 do
            for _, i in ipairs(idx[(bx + dx) * 100000 + by + dy] or {}) do
                local d = (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2
                if d <= lim and not (own and i <= (spotPeople[c] or 0)) then
                    zs[#zs + 1] = list[i + 2]
                    if not bd or d < bd then bz, bd = list[i + 2], d end
                end
            end
        end
    end
    -- (batch 32: two known heights a floor apart within reach, and nothing says whose stop it is:
    -- neither. The stop's level is then a guess, which shows Level Unsure)
    for _, z in ipairs(zs) do
        if bz and abs(z - bz) > 3 then return nil end
    end
    return bz
end
FL.KnownZ = KnownZ
-- is a person or thing known to be at (c, x, y), within 4 yd, at about height z?
function FL.Someone(c, x, y, z)
    KnownZ(c, x, y)                                 -- (makes the index)
    local list, idx = spotList[c], spotIndex[c]
    if not (list and idx) then return false end
    local bx, by = floor(x / 8), floor(y / 8)
    for dx = -1, 1 do
        for dy = -1, 1 do
            for _, i in ipairs(idx[(bx + dx) * 100000 + by + dy] or {}) do
                if (list[i] - x) ^ 2 + (list[i + 1] - y) ^ 2 <= 16 and abs(list[i + 2] - z) <= 4 then return true end
            end
        end
    end
    return false
end

-- Only the ground and levels you reach by lift or portal here (Undercity's halls under the hills)?
-- A spot clicked there on the map means the level below.
function FL.OnlyBelow(c, x, y)
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    if not (e and #e > 0) then return false end
    for j = 1, #e do if not e.iso[j] then return false end end
    return e.map and e.map[#e] or true
end

-- Is the ground at a spot (cell `e`) off the map `mapID` ((mx, my) = the spot on it)? Yes when that
-- map is a level of its own under or inside another zone (IsSubMap: Undercity, a cave or dungeon
-- map) and one of its floors here is reached only by lift or portal: the open ground over it is on
-- the zone above (Tirisfal's ground over Undercity), so it gets its own label and check (Surface).
-- A cellar or crypt tagged with the zone's own map keeps its ground: it is on that map.
local function GroundOff(e, mapID, mx, my)
    if not (e and e.free and mapID) then return false end
    local tagged = false
    for j = 1, #e do
        if e.iso[j] and e.map[j] == mapID then tagged = true break end
    end
    return tagged and IsSubMap(mapID, mx, my) or false
end
FL.GroundOff = GroundOff

-- Is the ground at world spot (x, y) walled in (batch 28): a yard or a courtyard you can only get to
-- through a building's floors (the Ruins of Lordaeron's east yard, inside Undercity's outer wall)?
-- One walk over the ground only, in 2-yard steps, obeying the ground walls of every area whose box
-- holds the spot (a yard's walls can belong to the next area: the city wall round a ruined tower),
-- looking for a spot no walled area's box holds: not reached = walled in. A spot with no walled area,
-- and walks that grow past ENCLOSED_EXP steps, count as open. Kept per spot.
local ENCLOSED_EXP = 40000
local enclosedCache = {}
local function Enclosed(c, x, y)
    local idx = Index(c)
    if not idx then return false end
    local function areasAt(px, py)
        local out
        for _, a in ipairs(idx[TileKey(px, py)] or {}) do
            if a.gw then
                local r, col = floor((a.n - px) / RES), floor((a.w - py) / RES)
                if r >= 0 and col >= 0 and r < a.h and col < a.wd then
                    out = out or {}
                    out[#out + 1] = { a = a, k = r * a.wd + col, r = r, col = col }
                end
            end
        end
        return out
    end
    local R0, C0 = floor((TOPO - x) / RES), floor((TOPO - y) / RES)
    local key0 = R0 * 100000 + C0
    local cc = enclosedCache[c]
    if not cc then cc = setmetatable({}, { __mode = "v" }) enclosedCache[c] = cc end
    local hit = cc[key0]
    if hit ~= nil then return hit.v end
    if not areasAt(x, y) then return false end
    local seen, q, i = { [key0] = true }, { key0 }, 1
    local open = false
    while q[i] do
        local key = q[i]
        i = i + 1
        if i > ENCLOSED_EXP then open = true break end
        local R, C = floor(key / 100000), key % 100000
        local px, py = TOPO - (R + 0.5) * RES, TOPO - (C + 0.5) * RES
        local here = areasAt(px, py)
        if not here then open = true break end
        for d = 1, 8 do
            local nR, nC = R + DIRS[d][1], C + DIRS[d][2]
            local nkey = nR * 100000 + nC
            if not seen[nkey] then
                local nx, ny = TOPO - (nR + 0.5) * RES, TOPO - (nC + 0.5) * RES
                local ok = true
                for _, h in ipairs(here) do
                    local a = h.a
                    local gw = a.gwall or {}
                    local r2, c2 = floor((a.n - nx) / RES), floor((a.w - ny) / RES)
                    local dr, dc = r2 - h.r, c2 - h.col
                    if r2 >= 0 and c2 >= 0 and r2 < a.h and c2 < a.wd and (dr ~= 0 or dc ~= 0) then
                        local nk = r2 * a.wd + c2
                        local ne = Cells(a)[nk]
                        gw = a.gwall or gw
                        if ne then ok = ne.free else ok = (gw[nk] or 0) < 16 end
                        if ok then
                            local dd
                            for j = 1, 8 do if DIRS[j][1] == dr and DIRS[j][2] == dc then dd = j end end
                            if dd and (Has((gw[h.k] or 0) % 16, WOUT[dd]) or Has(gw[nk], WIN[dd])) then ok = false end
                        end
                    end
                    if not ok then break end
                end
                if ok then
                    seen[nkey] = true
                    q[#q + 1] = nkey
                end
            end
        end
    end
    local v = { v = not open }
    for j = 1, #q do cc[q[j]] = v end        -- (every spot of the same walk has the same answer)
    return v.v
end
FL.Enclosed = Enclosed

-- Over a level of its own (GroundOff): is the open ground at a spot a short walk from the level
-- under it, and which part of that map's own surface is? One search on foot (lifts included) from
-- the level under the spot (its highest floor reached by lift or portal) toward the open ground
-- there, at most SURF_EXP steps. Returns "joined" when it gets there (the ground is a courtyard
-- of the place over the city: a walk away). Else the nearest floor it reached (within SURF_R
-- yards) that is the map's own and walked on from the open ground (not by lift or portal, not a
-- doorway, dry, SURF_DZ yards or more over the level under the spot: not a sewer the back way
-- in): { x, y, z, area, map, dist } (the Ruins of Lordaeron over Undercity), or false.
-- (A stop on the ground over Undercity's canals at 61.6, 53.3 is on the hills behind the Ruins,
-- outside the back wall: the only way there on foot is out of the Ruins' front gate and round
-- the wall, about 800 yards each way. The Ruins over the lifts are 41 yards away.)
local SURF_EXP, SURF_R, SURF_DZ = 40000, 120, 20
local surfCache = setmetatable({}, { __mode = "k" })
local function Surface(c, a, r, col, mapID)
    local k = r * a.wd + col
    local byArea = surfCache[a]
    if not byArea then byArea = {} surfCache[a] = byArea end
    local key = k .. "/" .. tostring(mapID)
    if byArea[key] ~= nil then return byArea[key] end
    local cells = Cells(a)
    local e = cells[k]
    local top
    for j = #e, 1, -1 do if e.iso[j] and (not mapID or e.map[j] == mapID) then top = j break end end
    local res = false
    if top then
        local nodes, closed = Search(a, k * 16 + top, k * 16, nil, nil, nil, SURF_EXP)
        if nodes then
            res = "joined"
        elseif closed then
            local x0, y0 = Pos(a, k)
            local bd
            for n in pairs(closed) do
                local kk, f = floor(n / 16), n % 16
                local q = f > 0 and cells[kk]
                if q and not q.iso[f] and not (q.door and q.door[f]) and (not mapID or q.map[f] == mapID)
                    and (q.wet[f] or 0) < 0.75 and q[f] >= e[top] + SURF_DZ then
                    local x, y = Pos(a, kk)
                    local d = (x - x0) ^ 2 + (y - y0) ^ 2
                    if d <= SURF_R * SURF_R and (not bd or d < bd) then
                        bd = d
                        res = { x = x, y = y, z = q[f], area = q.area and q.area[f] or "", map = q.map[f], dist = sqrt(d) }
                    end
                end
            end
        end
    end
    byArea[key] = res
    return res
end
function FL.Surface(c, x, y, mapID)
    local a, r, col = At(c, x, y)
    if not (a and Cells(a)[r * a.wd + col]) then return nil end
    return Surface(c, a, r, col, mapID)
end

-- What a level is in its building (batch 40): value `v` of area `a` -> "ground" / "up" / "down" and the
-- building's name (nil = the game has none), or nil when it isn't in a building (a bridge, a street, a
-- cave, a city under the ground, open ground).
local KINDS = { "ground", "up", "down" }
local function Story(a, v)
    if not v then return nil end
    local nm = floor(v / 4)
    return KINDS[v % 4], nm > 0 and a.bn and a.bn[nm] or nil
end
FL.Story = Story

-- Names the levels of one spot that are in a building: o.label = "Gallows' End Tavern (Ground Floor)",
-- "... (Upstairs)", "... (Basement)", or only "Ground Floor" ... for a building with no name. Several
-- floors up (or down) at the spot are counted from the ground floor: "Upstairs, Level 2".
local function NameLevels(a, list)
    local by = { ground = {}, up = {}, down = {} }    -- kind -> building name ("" = none) -> its levels
    for _, o in ipairs(list) do
        local kind, nm = Story(a, o.story)
        if kind and not o.surface then
            o.building = nm
            local t = by[kind][nm or ""]
            if not t then t = {} by[kind][nm or ""] = t end
            t[#t + 1] = o
        end
    end
    local function low(p, q) return (p.z or -math.huge) < (q.z or -math.huge) end
    local function high(p, q) return (p.z or -math.huge) > (q.z or -math.huge) end
    local function set(kind, order, what, part)
        for _, t in pairs(by[kind]) do
            table.sort(t, order)
            for i, o in ipairs(t) do
                local s = #t > 1 and part(i) or what
                o.label = o.building and ("%s (%s)"):format(o.building, s) or s
            end
        end
    end
    set("ground", low, "Ground Floor", function(i) return i == 1 and "Ground Floor" or "Ground Floor, Raised Part" end)
    set("up", low, "Upstairs", function(i) return ("Upstairs, Level %d"):format(i) end)
    set("down", high, "Basement", function(i) return ("Basement, Level %d"):format(i) end)
end

-- The levels you can stand on at a spot, for "Did you mean...": the ground (when it's walkable
-- there) first, then each floor from the top down (doorways left out, floors within 4 yards of
-- each other counted once). Each: { ground = true, pick } or { z, f, area (the name the game
-- shows), map }, and for one in a building `label` (NameLevels). `pick` = what a stop saves as its level ("ground", or "open": see below).
-- `mapID` = the map the spot was given on. Over a level of its own (GroundOff: Undercity) the open
-- ground is on the zone above: it is listed (`outside` = not a short walk from the level below,
-- Surface), saved as "open", and when it is outside, the nearest part of the map's own surface
-- joined to the level below is listed before it as { surface = true, x, y, z, area, dist } (a spot
-- of its own nearby: the Ruins of Lordaeron), unless a floor of the map's surface is here already.
-- (Floors aren't sorted by their map tags here: the Ruins of Lordaeron carry Undercity's tag, and
-- they are on Tirisfal's map too.)
-- Cities built as one street level on the city's model, over ground buried under it (batch D:
-- Orgrimmar). The areas there (Valley of Strength, The Drag, Cleft of Shadow ...) are named parts of
-- that one street, not levels over or under each other as in Undercity. So at a spot in one: the
-- street (the lowest floor tagged with the city's map, see below) and the buried ground are one level, kept as the ground and named after the street's area; and floors in
-- the open air with no walkable spot within 6 yd (Collision Routes' map: the rims of the city's
-- walls and roofs) are left out.
local STREET_CITY = { [1454] = true }
-- (batch O) the bridges in those cities (world x, y pairs along each deck, continent 1: the author's yellow marks,
-- 2026-12-20): within BRIDGE_NEAR yards of one, a floor with walkable ground more than BRIDGE_UNDER yards
-- under it is a bridge, not part of the street (Orgrimmar's cliff tops over its streets aren't bridges)
local CITY_BRIDGES = { [1] = {
    { 1674.3, -4348.2, 1675.2, -4332.8, 1670.1, -4314.7, 1668.8, -4308.4, 1668.8, -4298.7, 1671.0, -4286.8, 1672.1, -4257.1 },  -- Valley of Strength
    { 1685.4, -3893.8, 1675.4, -3878.4, 1668.0, -3868.8, 1659.7, -3858.7, 1649.7, -3848.8, 1644.1, -3840.5 },  -- the gate
} }
local BRIDGE_UNDER, BRIDGE_NEAR = 6, 8
local function NearCityBridge(c, x, y)
    for _, L in ipairs(CITY_BRIDGES[c] or {}) do
        for i = 1, #L - 3, 2 do
            local ax, ay, bx, by = L[i], L[i + 1], L[i + 2], L[i + 3]
            local dx, dy = bx - ax, by - ay
            local t = ((x - ax) * dx + (y - ay) * dy) / (dx * dx + dy * dy)
            t = t < 0 and 0 or t > 1 and 1 or t
            local ex, ey = ax + dx * t - x, ay + dy * t - y
            if ex * ex + ey * ey <= BRIDGE_NEAR * BRIDGE_NEAR then return true end
        end
    end
    return false
end
local function NoWalkSpot(c, x, y, z)
    local WG = ns.WalkGrid
    if not (WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.CellNodes and WG.NodeXY) then return false end
    local nodes = WG.CellNodes(c, x, y)
    if #nodes == 0 then return false end
    for _, u in ipairs(nodes) do
        local _, _, zu = WG.NodeXY(c, u)
        if not zu or abs(zu - z) <= 6 then return false end
    end
    return true
end
local function StreetCity(c, x, y, out)
    local city
    for _, o in ipairs(out) do
        if not o.ground and not o.iso and o.map and STREET_CITY[o.map] then city = true break end
    end
    if not city then return end
    for i = #out, 1, -1 do
        local o = out[i]
        if not o.ground and not o.surface and not o.story and not o.iso and NoWalkSpot(c, x, y, o.z) then table.remove(out, i) end
    end
    local g = out[1]
    if not (g and g.ground and g.pick == "ground") then return end
    -- the street: the lowest city floor here, also where the game counts it as part of a building
    -- (the street under a bridge: "Basement"); a building's basement more than 30 yd under the
    -- next city floor up is a real one (under The Drag), not the street
    local cand = {}
    for i, o in ipairs(out) do
        if not o.ground and not o.surface and not o.iso and o.map and STREET_CITY[o.map] then cand[#cand + 1] = i end
    end
    table.sort(cand, function(p, q) return out[p].z < out[q].z end)
    local st, si
    for k, i in ipairs(cand) do
        local o, up = out[i], cand[k + 1] and out[cand[k + 1]]
        if not (o.story and o.story % 4 == 3 and up and up.z - o.z > 30) then st, si = o, i break end
    end
    if not st then return end
    -- ("Valley of Strength, Orgrimmar"; the city's name alone where the area is the city)
    local nm = st.area ~= "" and st.area or nil
    local city = ns.MapName and ns.MapName(st.map) or nil
    local full = (nm and city and nm ~= city) and (nm .. ", " .. city) or nm or city
    -- (batch O) a bridge: the merge is only for ground buried under the city. Where Collision Routes' map has
    -- walkable ground on the main piece more than BRIDGE_UNDER yards under a city floor that is walkable too
    -- (a node within 2.5 yd of it), not an upstairs room, both show: "<area> (bridge)" (the highest such floor)
    -- and "<area> (under the bridge)" (the ground entry, which routes to the lowest walkable spot); city floors
    -- walkable in between are "(ramp, N yd up)". At the gate bridge the street floor is the deck itself, with
    -- the canyon floor 46 yd under it: merged, routes went under the bridge and looped back.
    local WG = ns.WalkGrid
    local zs, wet = {}, {}
    if WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.MainZs then zs, wet = WG.MainZs(c, x, y) end
    local function walkable(z) for _, h in ipairs(zs) do if abs(h - z) <= 2.5 then return true end end return false end
    local under = NearCityBridge(c, x, y) and zs[1] or nil
    local bridge
    if under then
        for _, o in ipairs(out) do
            if not o.ground and not o.surface and not o.iso and o.map and STREET_CITY[o.map] and o.z - under > BRIDGE_UNDER
                and not (o.story and o.story % 4 == 2) and walkable(o.z) and (not bridge or o.z > bridge.z) then bridge = o end
        end
    end
    local nm2 = nm or city
    -- (water under the bridge, nothing dry to stand on: only the deck, so a pick there never routes into the water)
    local dry
    local swim = ns.db and ns.db.allowSwim        -- (batch Q: the water under it too, with Swimming on)
    for i, h in ipairs(zs) do if not wet[i] and bridge and h < bridge.z - BRIDGE_UNDER then dry = true end end
    local water = swim and not dry and bridge and true or false
    dry = dry or water
    if bridge and not dry then
        bridge.label, bridge.story, bridge.bridge = (nm2 or "Bridge") .. " (bridge)", nil, true
        for i = #out, 1, -1 do
            local o = out[i]
            if o.ground or (o ~= bridge and not o.surface and not o.iso and o.map and STREET_CITY[o.map] and o.z < bridge.z - 2) then table.remove(out, i) end
        end
        return
    end
    if bridge then
        g.story = nil
        g.label = (nm2 or "Ground") .. (water and " (water under the bridge)" or " (under the bridge)")
        bridge.label, bridge.story, bridge.bridge = (nm2 or "Bridge") .. " (bridge)", nil, true
        if bridge ~= st then
            table.remove(out, si)
            g.street = st.z
        end
        for _, o in ipairs(out) do
            if not o.ground and o ~= bridge and not o.surface and not o.iso and o.map and STREET_CITY[o.map]
                and o.z > under + BRIDGE_UNDER / 2 and o.z < bridge.z - 2 then
                o.label, o.story = ("%s (ramp, %s up)"):format(nm2 or "Bridge", ns.FmtDist(o.z - under + 0.5)), nil
            end
        end
        return
    end
    table.remove(out, si)
    g.street, g.story = st.z, nil
    g.label = full
end

-- `look`: a table kept over one look at a spot and the cells round it (FL.SpotLevels): the long search over the ground
-- (Surface) is done once for them all. One search is a tenth of a second and more; one double-click in Undercity
-- used to do up to 18.
function FL.Levels(c, x, y, mapID, mx, my, here, look)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y) then return nil end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    if not (e and #e > 0) then return nil end
    local off = e.free and GroundOff(e, mapID, mx, my)
    local fl, onTop = {}, false
    for j = 1, #e do
        if not (e.door and e.door[j]) then
            local dup
            for _, o in ipairs(fl) do if abs(o.z - e[j]) <= 4 then dup = true break end end
            if not dup then
                fl[#fl + 1] = { z = e[j], f = j, area = e.area and e.area[j], map = e.map and e.map[j], story = e.bk and e.bk[j], iso = e.iso[j] }
            end
            if not e.iso[j] and (not mapID or e.map[j] == mapID) then onTop = true end
        end
    end
    table.sort(fl, function(p, q) return p.z > q.z end)
    local out = {}
    if off then
        local s = look and look.a == a and look.s
        if s == nil or s == false then
            s = Surface(c, a, r, col, mapID)
            if look then look.a, look.s = a, s or "none" end
        end
        local outside = s ~= "joined"
        if outside and type(s) == "table" and not onTop and not here then
            out[1] = { surface = true, x = s.x, y = s.y, z = s.z, area = s.area, map = s.map, dist = s.dist }
        end
        out[#out + 1] = { ground = true, pick = "open", outside = outside }
    elseif e.free and not (#fl > 0 and Enclosed(c, x, y)) then
        -- (walled-in ground with floors at the spot is part of the building or city there, not a level
        -- of its own: the Ruins' yards over Undercity)
        out[1] = { ground = true, pick = "ground", story = e.bg }
    end
    for _, o in ipairs(fl) do out[#out + 1] = o end
    StreetCity(c, x, y, out)
    NameLevels(a, out)
    return out
end

-- Is there floor data at this spot (a building, a city level)?
function FL.HasCell(c, x, y)
    local a, r, col = At(c, x, y)
    return a and Cells(a)[r * a.wd + col] and true or false
end

-- The floor of a stop. `npc`: the stop is someone to talk to (a quest giver, a turn-in), not a spot
-- on the map or a quest's area: someone standing where a building has a floor over open ground is
-- taken to be inside it (a crypt under a graveyard, a house's ground floor) unless that floor is
-- only a doorway or a bridge deck you step onto. A remembered meeting there wins over both.
-- The floor of a flight master, boat dock or other travel stop the route adds itself. With its
-- height from the game's tables (`z`, Data\Travel.lua): the floor it stands on (the highest one at
-- or a little under that height: a door's trigger sits above the floor). Without, or no such floor:
-- on the ground where there is some, else on the highest floor (Undercity's bat handler is on the
-- upper ring, over the canals). (Ironforge's tram door and flight master are inside the mountain,
-- with its slopes above them: taking the ground there sent the walk over the mountain.)
local TRAVEL_UP, TRAVEL_DOWN = 3, 12
function FL.ForTravel(c, x, y, z)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y) then return nil end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    if not e or #e == 0 then return nil end
    if z then
        for j = #e, 1, -1 do
            if e[j] <= z + TRAVEL_UP and e[j] >= z - TRAVEL_DOWN and not e.iso[j] then return { a = a, r = r, col = col, f = j } end
        end
        for j = #e, 1, -1 do
            if e[j] <= z + TRAVEL_UP and e[j] >= z - TRAVEL_DOWN then return { a = a, r = r, col = col, f = j } end
        end
    end
    if e.free then return nil end
    return { a = a, r = r, col = col, f = #e }
end

-- (batch 41) The platform a zeppelin docks at: x, y and height of the nearest dry floor within
-- DECK_NEAR yards of the zeppelin's own point (c, x, y, z) and DECK_LOW to DECK_HIGH yards under its
-- height (the point in the game's tables is the ship's middle, 17.7 to 18.4 yards over the platform
-- at all six stops, and up to 17 yards beside it). nil: no platform in the floor data.
local DECK_NEAR, DECK_LOW, DECK_HIGH = 24, 21, 15
function FL.Deck(c, x, y, z)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y and z) then return nil end
    local bd, bx, by, bz
    for dx = -DECK_NEAR, DECK_NEAR, RES do
        for dy = -DECK_NEAR, DECK_NEAR, RES do
            local d = dx * dx + dy * dy
            if d <= DECK_NEAR * DECK_NEAR and (not bd or d < bd) then
                local a, r, col = At(c, x + dx, y + dy)
                local e = a and Cells(a)[r * a.wd + col]
                for j = 1, e and #e or 0 do
                    if e[j] >= z - DECK_LOW and e[j] <= z - DECK_HIGH and not e.iso[j]
                        and not (e.door and e.door[j]) and (e.wet[j] or 0) < KNEE then
                        bd, bx, by, bz = d, x + dx, y + dy, e[j]
                    end
                end
            end
        end
    end
    return bx, by, bz
end

-- Also returns how the level was chosen: "pick" (picked by hand: "Did you mean...", Try Level
-- Above/Below), "met" (remembered from talking to someone there), "known" (the height of the NPC
-- or quest object is known), "guess" (nothing known: the level is a guess) or "none" (one level).
-- A spot on the map (not someone to talk to) uses a known height only within POINT_NEAR yards.
local POINT_NEAR = 2.5
function FL.ForStop(c, x, y, mapID, mx, my, npc, below, npcId)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y) then return nil, "none" end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    -- (batch X) someone whose own spawn is known, but the stop's spot is on a cell without that floor (a cave's
    -- edge, a quest marker a few yards off: Apothecary Zamah in the Pools of Vision showed "Level not known"):
    -- the floor they stand on, from their own spot or the cells round it
    local function OwnFloor()
        local z, sx, sy = ByIdZ(c, x, y, npcId)
        if not z then return nil end
        for k = 0, 1 do
            for dx = -RES * k, RES * k, RES do
                for dy = -RES * k, RES * k, RES do
                    local a2, r2, c2 = At(c, sx + dx, sy + dy)
                    local e2 = a2 and Cells(a2)[r2 * a2.wd + c2]
                    local bj, bd
                    for j = 1, e2 and #e2 or 0 do
                        local d = abs(e2[j] - z)
                        if d <= 3 and (not bd or d < bd) then bj, bd = j, d end
                    end
                    if bj then return { a = a2, r = r2, col = c2, f = bj } end
                end
            end
        end
        -- (not on a floor of the floor data: on the ground, when that is the lowest walkable height there)
        local WG = ns.WalkGrid
        local lo
        for _, h in ipairs(WG and WG.CellZs and WG.On and WG.On() and WG.Has(c) and WG.CellZs(c, sx, sy) or {}) do
            if not lo or h < lo then lo = h end
        end
        return nil, lo and abs(lo - z) <= 3 or false
    end
    local byId = npc and type(npcId) == "number"
    if not (e and #e > 0) then
        if byId and not below then
            local p, ground = OwnFloor()
            if p or ground then return p, "known" end
        end
        -- (batch O) no floor at the spot itself, but someone or something (an icon, a quest object) within
        -- NEAR_LEVELS yards of more than one level (a building's edge): a level picked is that floor's cell
        -- nearby; else the ground, as a guess, so the "Level not known" note and Pick Level show
        if npc and FL.NearLevels then
            if type(below) == "number" then
                for dx = -RES, RES, RES do
                    for dy = -RES, RES, RES do
                        local a2, r2, c2 = At(c, x + dx, y + dy)
                        local e2 = a2 and Cells(a2)[r2 * a2.wd + c2]
                        for j = 1, e2 and #e2 or 0 do
                            if abs(e2[j] - below) <= 4 then return { a = a2, r = r2, col = c2, f = j }, "pick" end
                        end
                    end
                end
            end
            if below then return nil, "pick" end
            if FL.Stacked(c, x, y, mapID, mx, my) then return nil, "guess" end
        end
        return nil, "none"
    end
    -- a level picked from "Did you mean..." or Try Level Above/Below: the ground, or the floor at that height
    -- ("open" = the open ground over a level of its own, picked as such. A "ground" saved there
    -- before batch 26 was labelled with the city's name: it goes to the city's level, as a guess)
    if below == "open" then return nil, "pick" end
    if below == "ground" then
        if not GroundOff(e, mapID, mx, my) then return nil, "pick" end
        below = nil
    end
    if type(below) == "number" then
        local bj, bd
        for j = 1, #e do
            local d = abs(e[j] - below)
            if d <= 4 and (not bd or d < bd) then bj, bd = j, d end
        end
        if bj then return { a = a, r = r, col = col, f = bj }, "pick" end
        -- (batch Q) a level listed from a cell beside it: that cell's floor
        for dx = -RES, RES, RES do
            for dy = -RES, RES, RES do
                local a2, r2, c2 = At(c, x + dx, y + dy)
                local e2 = a2 and Cells(a2)[r2 * a2.wd + c2]
                for j = 1, e2 and #e2 or 0 do
                    if abs(e2[j] - below) <= 4 then return { a = a2, r = r2, col = c2, f = j }, "pick" end
                end
            end
        end
    end
    -- a spot clicked on the map over a city below the ground: the city's highest level there
    if below then
        for j = #e, 1, -1 do if e.iso[j] and not FL.NoStand(c, x, y, e[j]) then return { a = a, r = r, col = col, f = j }, "guess" end end
        for j = #e, 1, -1 do if e.iso[j] then return { a = a, r = r, col = col, f = j }, "guess" end end
    end
    -- someone whose height is known: the floor at that height, else the ground when there is some
    -- (a floor the data doesn't keep, a ground floor, a porch: all walked like the ground)
    local function AtZ(kz, how)
        local bj, bd
        for j = 1, #e do
            local d = abs(e[j] - kz)
            if d <= 3 and (not bd or d < bd) then bj, bd = j, d end
        end
        if bj then return { a = a, r = r, col = col, f = bj }, how end
        if e.free then return nil, how end
        return false
    end
    -- (batch 35) the order: the person's own known height (their spawn by creature id), then the
    -- floor you were on when you last talked to that same person or used that object, then anyone's
    -- known height right at the spot, then a guess. Nothing remembered is tied to a spot.
    local own = byId and ByIdZ(c, x, y, npcId)
    if own then
        local p, how = AtZ(own, "known")
        if not p then
            local q, ground = OwnFloor()
            if q or ground then return q, "known" end
        end
        if p ~= false then return p, how end
    end
    -- (nil, not false, for a spot on the map: nobody to remember there)
    local met = npc and Met(c, x, y, npcId) or nil
    if met ~= nil then
        if met == "g" then
            if e.free then return nil, "met" end
        else
            local bj, bd
            for j = 1, #e do
                local d = abs(e[j] - met)
                if d <= 4 and (not bd or d < bd) then bj, bd = j, d end
            end
            if bj then return { a = a, r = r, col = col, f = bj }, "met" end
        end
    end
    -- (batch Q) where levels are stacked, someone else's height never says which one this stop is on: only
    -- a quest object's or mailbox's height right at the spot, and for someone we know by id (a new person) none at all
    local kz
    if not own then
        if npc and FL.Stacked(c, x, y, mapID, mx, my) then
            kz = type(npcId) ~= "number" and KnownZ(c, x, y, POINT_NEAR, nil, true) or nil
        else
            kz = KnownZ(c, x, y, not npc and POINT_NEAR or nil)
        end
    end
    if kz then
        local p, how = AtZ(kz, "known")
        if p ~= false then return p, how end
    end
    local sub = IsSubMap(mapID, mx, my)
    local p = Guess(c, x, y, sub, sub, mapID)
    if not p and e.free and Enclosed(c, x, y) then
        -- (walled-in ground: the building's or city's own level there, whatever map it is tagged with)
        p = Guess(c, x, y, sub, true, nil)
    end
    if not p and npc and e.free then
        for j = 1, #e do
            if not e.iso[j] and not e.door[j] and Fits(e, j, mapID) then return { a = a, r = r, col = col, f = j }, "guess" end
        end
    end
    -- (a roof or a shell nobody can stand on, over The Apothecarium in Undercity: the highest level there that can be)
    if p and p.f and FL.NoStand(c, x, y, e[p.f]) then
        local bj
        for j = 1, #e do
            if not e.door[j] and (not mapID or Fits(e, j, mapID)) and FL.NoStand(c, x, y, e[j]) == false and (not bj or e[j] > e[bj]) then bj = j end
        end
        if bj then p = { a = a, r = r, col = col, f = bj } end
    end
    return p, "guess"
end

-- The levels at a stop's spot from the lowest to the highest, for Try Level Above/Below:
-- { { ground = true } or { z, f, area, map }, ... } and the index of `place` (the stop's level now,
-- nil = the ground) in it, or nil when there's only one level. The ground counts as the lowest
-- level, except over places reached only by lift or portal (a city under the ground): there the
-- ground is the top.
-- (batch O) The levels at a spot and the cells round it within NEAR_LEVELS yards, as FL.Levels lists them
-- (the ground first, then the floors from the top), each level once (floors within 4 yd of each other count
-- once; the spot's own cell first). A stop at a building's edge (Ataeric's book by the Sepulcher) sits on
-- cells that flip between "the ground and the tomb's floor" and "the tomb's floor only" every few yards,
-- and an icon's spot can easily be a yard or two off: its own cell alone often showed one level. Not the
-- open ground outside a place over a city below (`outside`): a long way round, never someone's level.
local NEAR_LEVELS = 3
function FL.NearLevels(c, x, y, mapID, mx, my, look)
    look = look or {}
    local out, ground = {}, nil
    local offs = { { 0, 0 } }
    for dx = -RES, RES, RES do
        for dy = -RES, RES, RES do
            if (dx ~= 0 or dy ~= 0) and dx * dx + dy * dy <= NEAR_LEVELS * NEAR_LEVELS then offs[#offs + 1] = { dx, dy } end
        end
    end
    for _, d in ipairs(offs) do
        local lv = FL.Levels(c, x + d[1], y + d[2], mapID, mx, my, true, look)
        for _, o in ipairs(lv or {}) do
            if not o.outside then
                if o.ground then
                    if not ground then ground = o end
                elseif not o.surface then
                    local dup
                    for _, q in ipairs(out) do if abs(q.z - o.z) <= 4 then dup = true break end end
                    if not dup then out[#out + 1] = o end
                end
            end
        end
    end
    table.sort(out, function(p, q) return p.z > q.z end)
    if ground then table.insert(out, 1, ground) end
    return #out > 0 and out or nil
end

-- (batch Q) The one list of levels at a spot, for the double-click popup, Pick Level and the Trip window's
-- level strip (they used to differ: at the Orgrimmar gate bridge the strip offered a "ground" under the deck
-- that the popup didn't, and where there is only water). The spot's own levels (FL.Levels), plus the ones of
-- the cells within NEAR_LEVELS yards that are a level of their own: more than SAME_LEVEL yards from the ones
-- already listed (and from the ground's walkable height), and with somewhere to stand there by Collision
-- Routes' map (water only with Swimming on). `person`: a stop for someone or something, also listed
-- where its own cell has no floor data.
local SAME_LEVEL, SAME_GROUND = 4, 6
local function StandZs(c, x, y)          -- walkable heights at and round a spot (main piece), or nil: not known
    local WG = ns.WalkGrid
    if not (WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.MainZs) then return nil end
    local swim = ns.db and ns.db.allowSwim
    local out = {}
    for dx = -RES, RES, RES do
        for dy = -RES, RES, RES do
            local zs, wet = WG.MainZs(c, x + dx, y + dy)
            for i, z in ipairs(zs) do if swim or not wet[i] then out[#out + 1] = z end end
        end
    end
    return out
end
-- (batch T) Leaves out a level on a piece of the map with no walking way known to it (a cliff top over the
-- Cleft of Shadow, WalkGrid.lua PieceKind "cut") when another level here is on the main piece. Not the
-- piece you're on yourself. list.cut = true when one was left out.
local function DropCut(c, x, y, list)
    local WG = ns.WalkGrid
    if #list < 2 or not (WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.PieceKind) then return list end
    local cut, main
    for _, o in ipairs(list) do
        if not (o.surface or o.outside) then
            local z = o.z or o.street
            local kind, piece
            if z then kind, piece = WG.PieceKind(c, x, y, z)
            else
                local zs = WG.MainZs(c, x, y)
                kind = zs[1] and "main" or nil
            end
            if kind == "main" then main = true
            elseif kind == "cut" and o.z then cut = cut or {} cut[o] = piece end
        end
    end
    if not (cut and main) then return list end
    local mine
    local Nav = ns.Nav
    if Nav and Nav.PlayerPos and Nav.World then
        local m, px, py = Nav.PlayerPos()
        local pc, pn, pw
        if m then pc, pn, pw = Nav.World(m, px, py) end
        if pc == c then
            local me = FL.Current()
            local e = me and Cells(me.a)[me.r * me.a.wd + me.col]
            local _, p = WG.PieceKind(c, pn, pw, e and e[me.f] or nil)
            mine = p
        end
    end
    for i = #list, 1, -1 do
        local p = cut[list[i]]
        if p and p ~= mine then table.remove(list, i) list.cut = true end
    end
    return list
end
-- Is height z at a spot somewhere nobody can stand: a roof or the shell of a city's model, with nothing walkable by
-- Collision Routes' map within ROOF_DZ yards of it in the cell or the ones round it, while other heights there
-- are? nil: not known (no data there).
local ROOF_DZ = 6
local function NoStand(c, x, y, z)
    local WG = ns.WalkGrid
    if not (z and WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.CellZs) then return nil end
    local any
    for dx = -4, 4, 4 do
        for dy = -4, 4, 4 do
            for _, h in ipairs(WG.CellZs(c, x + dx, y + dy) or {}) do
                if abs(h - z) <= ROOF_DZ then return false end
                any = true
            end
        end
    end
    return any
end
FL.NoStand = NoStand
-- ...such a level is left out when another one here can be stood on, unless someone is known to be on it
local function DropRoofs(c, x, y, list)
    if #list < 2 then return list end
    local roof, other
    for _, o in ipairs(list) do
        if o.ground then other = other or not o.outside
        elseif not o.surface and not o.bridge and o.z and NoStand(c, x, y, o.z) and not FL.Someone(c, x, y, o.z) then
            roof = roof or {}
            roof[o] = true
        elseif not o.surface then other = true end
    end
    if not (roof and other) then return list end
    for i = #list, 1, -1 do if roof[list[i]] then table.remove(list, i) list.cut = true end end
    return list
end
-- The height of the open ground over a place reached only by lift or portal, where none is known right at the spot (a
-- cliff over the city): the highest walkable one more than UNDER_CITY yards over z on the nearest ring round it that
-- has one, up to GROUND_SEEK yards off. nil when something walkable is under z here (then it's up, not under) or
-- there's none.
local UNDER_CITY, GROUND_SEEK = 14, 120
local function GroundOver(c, x, y, z, list)
    local WG = ns.WalkGrid
    if not (WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.MainZs) then return nil end
    for _, h in ipairs((WG.MainZs(c, x, y))) do
        if h < z - UNDER_CITY then
            local listed = false
            for _, o in ipairs(list) do if o.z and abs(o.z - h) <= ROOF_DZ then listed = true break end end
            if not listed then return nil end
        end
    end
    for rad = 8, GROUND_SEEK, 8 do
        local top
        for k = 0, 15 do
            local px, py = x + rad * math.cos(k * math.pi / 8), y + rad * math.sin(k * math.pi / 8)
            local zs = WG.MainZs(c, px, py)
            local h = zs[#zs]
            if h and h > z + UNDER_CITY and (not top or h > top) then top = h end
        end
        if top then return top end
    end
end
-- Floors under the ground at the spot get o.under = how many yards down (true: not known how far, a city
-- reached by lift under another zone). The ground's height: the lowest walkable one on the main piece here
-- that is no floor of the list says whether a floor is under it, the highest one how far (a dais in a city hall is
-- not the mountain over the city).
local UNDER_MIN = 4
local function MarkUnder(c, x, y, list)
    local ground, deep = nil, {}
    for _, o in ipairs(list) do if o.ground then ground = o end end
    do  -- (a place reached only by lift or portal is underground whichever map was clicked, and with a cliff
        -- over it too: the label must not go by what else is known at the spot)
        local low
        for _, o in ipairs(list) do if o.iso and o.z and not o.surface and (not low or o.z < low) then low = o.z end end
        local over = low and GroundOver(c, x, y, low, list)
        if over then
            for _, o in ipairs(list) do
                if o.iso and o.z and not o.surface and over - o.z > UNDER_CITY then
                    deep[o] = floor(over - o.z + 0.5)
                    o.under = deep[o]
                end
            end
        end
    end
    if not ground then return list end
    local gz = ground.street
    local hz = gz
    if not gz then
        local WG = ns.WalkGrid
        local on = WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.MainZs
        for _, zs in ipairs(on and { (WG.MainZs(c, x, y)), StandZs(c, x, y) or {} } or {}) do
            for _, z in ipairs(zs) do
                local floorZ = false
                for _, o in ipairs(list) do if o.z and abs(o.z - z) <= SAME_LEVEL then floorZ = true break end end
                if not floorZ then gz, hz = math.min(gz or z, z), math.max(hz or z, z) end
            end
            if gz then break end
        end
    end
    local a = At(c, x, y)
    for _, o in ipairs(list) do
        -- (a building's ground floor and upstairs keep those names, also when dug into a slope)
        local kind = o.story and a and Story(a, o.story)
        if o.z and not o.surface and (not kind or kind == "down") then
            o.under = gz and o.z < gz - UNDER_MIN and (hz - o.z > 14 or not ground.outside) and floor(hz - o.z + 0.5) or o.under
                or ((not gz or o.z < gz - UNDER_MIN) and ground.outside and o.iso and true) or nil
            -- (a few yards under a dais or another hall of the same city says nothing: the hill over it does)
            if deep[o] and type(o.under) == "number" then o.under = math.max(o.under, deep[o]) end
        end
    end
    return list
end
function FL.SpotLevels(c, x, y, mapID, mx, my, person, here)
    local look = {}
    local own = FL.Levels(c, x, y, mapID, mx, my, here, look)
    if not own and not person then return nil end
    local near = FL.NearLevels(c, x, y, mapID, mx, my, look)
    if not own then return near and DropRoofs(c, x, y, near) end
    local ground
    for _, o in ipairs(own) do if o.ground then ground = o end end
    -- (a level from beside the spot between the spot's own lowest and highest is a landing of the stairs that join
    -- them, not a level to pick, unless someone or something is known to stand there)
    local lowZ, highZ
    local function own_(z) lowZ, highZ = math.min(lowZ or z, z), math.max(highZ or z, z) end
    for _, q in ipairs(own) do if q.z or q.street then own_(q.z or q.street) end end
    if ground and not ground.street and not ground.outside and near then
        local WG = ns.WalkGrid
        if WG and WG.On and WG.On() and WG.Has and WG.Has(c) and WG.MainZs then
            for _, z in ipairs((WG.MainZs(c, x, y))) do own_(z) end
        end
    end
    local zs
    for _, o in ipairs(near or {}) do
        local new = true
        if o.z and lowZ and o.z > lowZ and o.z < highZ and not FL.Someone(c, x, y, o.z) then
            new = false
        elseif o.ground then
            new = not ground
        else
            for _, q in ipairs(own) do
                if q.z and abs(q.z - o.z) <= SAME_LEVEL or q.street and abs(q.street - o.z) <= SAME_LEVEL then new = false break end
            end
        end
        if new then
            zs = zs or StandZs(c, x, y) or false
            if zs then
                local stand = false
                for _, z in ipairs(zs) do
                    if o.ground then
                        -- (ground of its own: walkable, and not at the height of a floor listed here)
                        local apart = true
                        for _, q in ipairs(near) do if q.z and abs(q.z - z) <= SAME_GROUND then apart = false break end end
                        if apart then stand = true break end
                    elseif abs(z - o.z) <= SAME_LEVEL then
                        stand = true break
                    end
                end
                new = stand
                -- (next to ground at the same height: a doorstep, a bridge's end)
                if new and not o.ground and ground and not ground.street then
                    local only = ns.WalkGrid.MainZs(c, x, y)
                    for _, z in ipairs(only) do if abs(z - o.z) <= SAME_LEVEL then new = false break end end
                end
            end
        end
        if new then own[#own + 1] = o end
    end
    -- the ground (and a surface beside it) first, then the floors from the top, as FL.Levels lists them
    local rank = {}
    for i, o in ipairs(own) do rank[o] = (o.surface and -2e6 or o.ground and -1e6 or -(o.z or 0)) + i * 1e-6 end
    table.sort(own, function(p, q) return rank[p] < rank[q] end)
    return MarkUnder(c, x, y, DropRoofs(c, x, y, DropCut(c, x, y, own)))
end
-- Are there two or more levels at (or within a few yards of) a spot? Kept for STACK_KEEP seconds.
local STACK_KEEP = 5
local stackC = {}
function FL.Stacked(c, x, y, mapID, mx, my)
    local k = ("%d/%.1f/%.1f/%s"):format(c, x, y, tostring(mapID))
    local e = stackC[k]
    local now = GetTime()
    if e and now - e.t < STACK_KEEP then return e.v end
    local lv = FL.StopLevels(c, x, y, nil, mapID, mx, my)
    local v = lv ~= nil
    if (stackC.n or 0) > 200 then stackC = {} end
    if not stackC[k] then stackC.n = (stackC.n or 0) + 1 end
    stackC[k] = { t = now, v = v }
    return v
end

function FL.StopLevels(c, x, y, place, mapID, mx, my)
    -- (the levels at the spot and within NEAR_LEVELS yards of it, batch O; not the open ground outside a
    -- place over a city below: a long way round, never the level someone there is on)
    local lv = FL.SpotLevels(c, x, y, mapID, mx, my, true, true)
    for i = #(lv or {}), 1, -1 do if lv[i].outside or lv[i].surface then table.remove(lv, i) end end
    if not (lv and #lv >= 2) then return nil end
    local ground, floors, allIso = nil, {}, true
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    for _, o in ipairs(lv) do
        if o.ground then ground = o else
            floors[#floors + 1] = o
            if not o.iso then allIso = false end
        end
    end
    local out = {}
    if ground and not allIso then out[1] = ground end
    for i = #floors, 1, -1 do out[#out + 1] = floors[i] end         -- (Levels lists them from the top)
    if ground and allIso then out[#out + 1] = ground end
    local cur
    local pz = place and e and e[place.f]
    for i, o in ipairs(out) do
        if (not pz and o.ground) or (pz and o.z and abs(o.z - pz) <= 4) then cur = i break end
    end
    return out, cur
end

do
    local f = CreateFrame("Frame")
    for _, ev in ipairs({ "GOSSIP_SHOW", "QUEST_GREETING", "QUEST_DETAIL", "QUEST_PROGRESS", "QUEST_COMPLETE",
        "MERCHANT_SHOW", "TAXIMAP_OPENED", "TRAINER_SHOW", "BANKFRAME_OPENED", "LOOT_OPENED" }) do
        pcall(f.RegisterEvent, f, ev)
    end
    f:SetScript("OnEvent", function(_, e)
        if e == "LOOT_OPENED" then
            -- (a quest object you loot: a chest, a crate. Not a creature's corpse: that isn't who
            -- a stop is for)
            local ok, g = pcall(function() return GetLootSourceInfo and GetLootSourceInfo(1) end)
            local key = ok and not (issecretvalue and issecretvalue(g)) and GuidKey(g)
            if key and key:sub(1, 1) == "o" then pcall(FL.RememberHere, key) end
            return
        end
        pcall(FL.RememberHere)
    end)
end

-- The player's floor, kept up to date (call often). Returns the place or nil (the ground grid),
-- and true when it changed from a floor to another (the route should be worked out again).
local me = {}

-- within a few cells of a lift landing (a lift ride changes your height with no walking)
-- Returns true and the landing's height (nil = it's on the ground) for the nearest landing.
local function NearLanding(a, r, col)
    local cells = Cells(a)
    local best, bd, bz
    for _, node in ipairs(a.landings or {}) do
        local k, f = floor(node / 16), node % 16
        local lr, lc = floor(k / a.wd), k % a.wd
        local d = abs(lr - r) + abs(lc - col)
        if abs(lr - r) <= 5 and abs(lc - col) <= 5 and (not bd or d < bd) then
            best, bd = node, d
            bz = f > 0 and cells[k] and cells[k][f] or nil
        end
    end
    return best ~= nil, bz
end
-- (batch 30) walking in from the ground, a spot with no ground and no floor stepping up from it is
-- a gap in the data for up to GROUND_GAP yards. The floor stays unknown after a login or teleport
-- until a spot with one level, or UNKNOWN_GIVEUP yards walked.
local GROUND_GAP, UNKNOWN_GIVEUP = 8, 60
local SAVED_UP = 3                                    -- (logging in: a floor this near the height saved is the one you were on)
-- (batch M) longer in the air than this (seconds) is a fall, not a jump
local FALL_FAR = 1.2
local function AnyIso(e)
    for j = 1, #e do if e.iso[j] then return true end end
    return false
end
-- The levels you could stand on at a spot, lowest first: { { f = j, z = height } or { ground = true } }.
-- Floors within 4 yd of each other (a step, a landing's edge) count once; places reached by lift
-- or portal are left out (they have their own rules).
local function Choices(e)
    local out = {}
    if e.free then out[1] = { ground = true } end
    local list = {}
    for j = 1, #e do if not e.iso[j] then list[#list + 1] = j end end
    table.sort(list, function(a, b) return e[a] < e[b] end)
    local lastZ
    for _, j in ipairs(list) do
        -- (a floor that steps up from the ground is the ground's own level)
        if e.door[j] and not lastZ then
            if not e.free then out[#out + 1] = { f = j, z = e[j], ground = true } end
            lastZ = e[j]
        elseif not lastZ or e[j] - lastZ > 4 then
            out[#out + 1] = { f = j, z = e[j] }
            lastZ = e[j]
        end
    end
    return out
end
local function Sig(q) return q and (q.a.n .. "/" .. q.a.w .. (Cells(q.a)[q.r * q.a.wd + q.col].iso[q.f] and "i" or "")) or "ground" end

-- (batch 44) You've just been carried to a zeppelin's platform (c, x, y, height z: FL.Deck's spot).
-- Nothing on this client says so, and from the ship's own deck the floor guess took you to be on the
-- ground under the tower. Until you step onto a floor of the tower (or go DECK_LEAVE yards off),
-- you're on the platform.
local DECK_LEAVE, DECK_STEP = 40, 6
-- (batch M) The platform of a zeppelin tower near (c, x, y) at about height z: its boarding spot's
-- x, y, height (FL.Deck of the zeppelin's stop), within TOWER_NEAR yards and TOWER_DZ yards of height.
-- The floor data of a tower top can stop short of the real platform (Undercity's is a 9 by 14 yd strip):
-- stepping off it there, not falling, you're still up top, not on the ground under the tower.
local TOWER_NEAR, TOWER_DZ = 30, 6
local towerSpots
local function TowerTop(c, x, y, z)
    if not (c and x and y and z) then return nil end
    if not towerSpots then
        towerSpots = {}
        for _, sh in ipairs(ns.travel and ns.travel.ships or {}) do
            if sh.k == "zeppelin" then
                for _, st in ipairs(sh.stops or {}) do
                    local dx, dy, dz = FL.Deck(st.c, st.x, st.y, st.z)
                    if dx then towerSpots[#towerSpots + 1] = { c = st.c, x = dx, y = dy, z = dz } end
                end
            end
        end
        if #towerSpots == 0 and not (ns.travel and ns.travel.ships) then towerSpots = nil return nil end
    end
    for _, k in ipairs(towerSpots) do
        if k.c == c and (k.x - x) ^ 2 + (k.y - y) ^ 2 <= TOWER_NEAR * TOWER_NEAR and abs(k.z - z) <= TOWER_DZ then
            return k.x, k.y, k.z
        end
    end
end
FL.TowerTop = TowerTop
function FL.OnDeck(c, x, y, z)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y and z) then return end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    for j = 1, e and #e or 0 do
        if abs(e[j] - z) <= 2.5 then
            local p = { a = a, r = r, col = col, f = j, z = e[j], iso = e.iso[j] }
            me.deck = { c = c, x = x, y = y, z = z, p = p }
            me.p, me.unknown = p, nil
            return true
        end
    end
end

-- (batch 65) You've landed at (c, x, y) about height z (nil: on the ground or in the water), e.g. off a
-- zeppelin: the floor of this spot nearest to z (within LAND_NEAR yards), else the ground. Before, the
-- tracker kept to the floor nearest the one you were on, and a fall from the deck left you on the platform.
local LAND_NEAR = 5
function FL.Landed(c, x, y, z)
    if not (ns.db and ns.db.floors ~= false) or not (c and x and y) then return end
    if me.climb and me.climb.c == c and abs(me.climb.z - me.climb.top) > 3 then return end      -- (batch R: followed on a tower, it knows better)
    me.climb, me.walk, me.walkFrom = nil, nil, nil          -- (the level is known here: followed on from it)
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    local p
    if z then
        local bj, bd
        for j = 1, e and #e or 0 do
            local d = abs(e[j] - z)
            if d <= LAND_NEAR and (not bd or d < bd) then bj, bd = j, d end
        end
        if bj then p = { a = a, r = r, col = col, f = bj, z = e[bj], iso = e.iso[bj] } end
    end
    local before = me.p
    me.deck, me.unknown, me.spiral = nil, nil, nil
    me.p, me.x, me.y, me.c, me.lx, me.ly = p, x, y, c, x, y
    if not p then me.gx, me.gy = x, y end
    if Sig(before) ~= Sig(p) then me.changed = true end
end
-- (batch 65) Your height when it's known: the floor you're on, or (on the ground) the Collision Routes
-- line's height under you (FL.Hint). nil when not known.
function FL.MyHeight()
    if me.p and me.p.z then return me.p.z end
    local h = me.hint
    if h and me.x and h.c == me.c and (h.x - me.x) ^ 2 + (h.y - me.y) ^ 2 <= 3 * 3 then return h.z end
    return nil
end

-- The level you're on, as a stop's level (ForStop's `below`): a floor's height, "ground", or "open" (the
-- open ground over a city below). nil when not known: just logged in, in the air, not at (c, x, y).
function FL.LevelNow(c, x, y, mapID, mx, my)
    if me.unknown or me.c ~= c or not me.x or (me.x - x) ^ 2 + (me.y - y) ^ 2 > 10 * 10 then return nil end
    if me.airT and GetTime() - me.airT > 1 or UnitOnTaxi and UnitOnTaxi("player") then return nil end
    if me.p then return me.p.z end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    return e and #e > 0 and GroundOff(e, mapID, mx, my) and "open" or "ground"
end

-- (batch 45) The height of the route line under you (a Collision Routes line), or nil.
-- all: every height the line has within a few yards of you (a switchback stair passes twice, one leg over the other)
function FL.Hint(c, x, y, z, all)
    me.hint = z and { c = c, x = x, y = y, z = z, all = all } or nil
    if me.hint then me.lastHint = me.hint end
end
-- (batch A) On the ground: the line's height where you last were on it (a few yards off it now, e.g.
-- going round someone), within `yd` of there; nil on a floor or when not known. For drawing the line:
-- Orgrimmar's streets stay your level when you step off the line for a moment.
function FL.LineHeight(yd)
    local h = me.lastHint
    if me.p or not (h and me.x and h.c == me.c) then return nil end
    if (h.x - me.x) ^ 2 + (h.y - me.y) ^ 2 > yd * yd then return nil end
    return h.z
end
-- (batch 55) Going round a spiral (a zeppelin tower's ramp) on the route: its middle, how far from it
-- it reaches, and the line's height at your place. Its laps lie on top of each other, a few yards
-- apart; the tracker used to lose count of them (to the ground, or a lap or two up). There it keeps
-- to the floor nearest the line's height. Kept for SPIRAL_KEEP seconds.
local SPIRAL_NEAR, SPIRAL_KEEP = 5, 2
function FL.Spiral(c, cx, cy, r, z)
    me.spiral = cx and { c = c, x = cx, y = cy, r = r, z = z, t = GetTime() } or nil
end
local function HintAt(c, x, y)
    local h = me.hint
    return h and h.c == c and (h.x - x) ^ 2 + (h.y - y) ^ 2 <= 3 * 3 and h.z or nil
end
FL.HintAt = HintAt                                   -- (batch A: WalkGrid.lua, a route's start height)

-- (batch 55) the route line's height hz is a stair the data has no floor for here: no floor of this
-- spot within CLIMB of it, and it's within reach of the height you were at
local function LineStair(e, hz, before)
    if not (hz and e and #e > 0 and before.z) or abs(hz - before.z) > CLIMB * 3 then return false end
    for j = 1, #e do if abs(e[j] - hz) <= CLIMB then return false end end
    return true
end

-- (batch R) Your height followed step by step on a zeppelin tower (Climb), from a height that's known (the
-- platform). Every level your steps can have led to is kept with a cost; one that ends (the platform's floor at
-- the hole the stairs go down through) drops out, so taking the wrong one at a branch puts itself right.
-- Levels: the 2-yard floor data's floors at the spot, and the walk map's heights where that has none.
local CLIMB_RATE, CLIMB_SLACK, CLIMB_FAR, CLIMB_COST, CLIMB_KEEP, CLIMB_GAP = 0.9, 0.6, 3, 2, 8, 6
local function ClimbLevels(c, x, y)
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    local out = {}
    for j = 1, e and #e or 0 do out[#out + 1] = { z = e[j], cost = 0 } end
    local WG = ns.WalkGrid
    local zs = WG.CellZs(c, x, y)
    for _, z in ipairs(zs or {}) do
        local new = true
        for _, o in ipairs(out) do if abs(o.z - z) <= 3 then new = false break end end
        if new then out[#out + 1] = { z = z, cost = 0.3 } end
    end
    return out
end
local function ClimbStart(c, x, y, z) return { c = c, x = x, y = y, z = z, hyp = { { z = z, cost = 0 } } } end
-- a step to x, y. false: no level leads there (f.gap: yards since one did)
local function ClimbStep(f, x, y)
    local yd = sqrt((f.x - x) ^ 2 + (f.y - y) ^ 2)
    if yd < 0.5 then return f.z end
    local new = {}
    for _, o in ipairs(ClimbLevels(f.c, x, y)) do
        local best, first
        for i, h in ipairs(f.hyp) do
            local over = abs(o.z - h.z) - CLIMB_RATE * yd - CLIMB_SLACK
            if over <= CLIMB_FAR then
                local cost = h.cost + o.cost * yd + math.max(0, over) * CLIMB_COST
                if not best or cost < best then best, first = cost, i end
            end
        end
        if best then new[#new + 1] = { z = o.z, cost = best, from = first } end
    end
    if #new == 0 then
        f.gap = yd
        return false
    end
    table.sort(new, function(p, q)
        if abs(p.cost - q.cost) > 0.01 then return p.cost < q.cost end
        if p.from ~= q.from then return p.from < q.from end
        return abs(p.z - f.z) < abs(q.z - f.z)
    end)
    local least = new[1].cost
    for i = #new, 1, -1 do
        new[i].cost = new[i].cost - least
        if new[i].cost > CLIMB_KEEP or i > 8 then table.remove(new, i) end
    end
    f.hyp, f.x, f.y, f.z, f.gap = new, x, y, new[1].z, 0
    return f.z
end
FL._ClimbStart, FL._ClimbStep, FL._Climbing = ClimbStart, ClimbStep, function() return me.climb end          -- (for the offline checks)

local function ClimbOn(c)
    local WG = ns.WalkGrid
    return ns.db and ns.db.floors ~= false and ns.db.towerFollow ~= false and WG and WG.On and WG.On() and WG.Has and WG.Has(c)
        and WG.CellZs and true or false
end
-- a place at height z that has no floor at its own cell: the floor nearest that height within 4 cells stands for it
local function NearFloor(a, r, col, z)
    local best, bd
    for dr = -4, 4 do
        for dc = -4, 4 do
            local e = r + dr >= 0 and col + dc >= 0 and col + dc < a.wd and Cells(a)[(r + dr) * a.wd + col + dc]
            for j = 1, e and #e or 0 do
                local d = abs(e[j] - z) + (dr * dr + dc * dc) * 0.05
                if not bd or d < bd then best, bd = { a = a, r = r + dr, col = col + dc, f = j, z = z, iso = e.iso[j], held = true }, d end
            end
        end
    end
    return best
end
local function TrackFloor(c, x, y, mapID, mx, my)
    if not (ns.db and ns.db.floors ~= false) then me.p = nil return nil, false end
    if not (c and x and y) then return me.p, false end          -- (position unavailable: keep the last guess)
    -- (batch 35) on a flight you're over the floors, not on them: following them on the way down
    -- into Undercity left you on the -66.5 level under the flight master (-43). Nothing is
    -- followed in the air; the landing counts as a jump and is guessed afresh.
    if UnitOnTaxi and UnitOnTaxi("player") then
        me.p, me.unknown, me.c = nil, nil, false
        return nil, false
    end
    local indoors = IsIndoors and IsIndoors() or false
    local a, r, col = At(c, x, y)
    -- (batch M) a fall longer than a jump while kept up on a tower top (me.deck): off the edge, so the
    -- platform is no longer kept; the floor is guessed again where you land
    local fellFar = false
    if IsFalling and IsFalling() then
        me.airT = me.airT or GetTime()
    elseif me.airT then
        if GetTime() - me.airT > FALL_FAR and me.deck then me.deck, fellFar = nil, true end
        me.airT = nil
    end
    local k = me.deck
    if k then                                                -- (batch 44, FL.OnDeck)
        if k.c == c and (k.x - x) ^ 2 + (k.y - y) ^ 2 <= DECK_LEAVE * DECK_LEAVE then
            local e = a and Cells(a)[r * a.wd + col]
            local bj, bd
            for j = 1, e and #e or 0 do
                local d = abs(e[j] - k.z)
                if d <= DECK_STEP and (not bd or d < bd) then bj, bd = j, d end
            end
            local p = k.p
            if bj then
                p = { a = a, r = r, col = col, f = bj, z = e[bj], iso = e.iso[bj] }
                me.deck = nil
            end
            me.p, me.x, me.y, me.c, me.map, me.indoors = p, x, y, c, mapID, indoors
            me.lx, me.ly, me.unknown = x, y, nil
            return p, false
        end
        me.deck = nil
    end
    local before = me.p
    local moved = me.x and ((me.x - x) ^ 2 + (me.y - y) ^ 2) or math.huge
    local sh = me.spiral
    if sh and sh.c == c and me.c == c and moved <= 15 * 15 and GetTime() - sh.t <= SPIRAL_KEEP
        and (sh.x - x) ^ 2 + (sh.y - y) ^ 2 <= sh.r * sh.r then
        local e = a and Cells(a)[r * a.wd + col]
        local bj, bd
        for j = 1, e and #e or 0 do
            local d = abs(e[j] - sh.z)
            if d <= SPIRAL_NEAR and (not bd or d < bd) then bj, bd = j, d end
        end
        local p
        if bj then
            p = { a = a, r = r, col = col, f = bj, z = e[bj], iso = e.iso[bj] }
        elseif before then                                   -- (a gap in the ramp's data: the line's height)
            p = { a = before.a, r = before.r, col = before.col, f = before.f, z = sh.z, iso = before.iso, held = true }
        end                                                  -- (else: the ground, at the ramp's foot)
        me.p, me.x, me.y, me.c, me.map, me.indoors = p, x, y, c, mapID, indoors
        me.lx, me.ly, me.unknown = x, y, nil
        if not p then me.gx, me.gy = x, y end
        return p, false
    end
    -- hard: a jump (teleport, login, flight): guess again. soft: another map, or going in/out:
    -- guess again only when what we know (the floor we're walking on) doesn't fit any more.
    local hard = fellFar or moved > 15 * 15 or me.c ~= c
    local jump = hard                                -- (teleport, login, flight, lift: anything goes)
    local soft = me.map ~= mapID or me.indoors ~= indoors
    if soft and before and mapID then
        local be = Cells(before.a)[before.r * before.a.wd + before.col]
        local bm = be and be.map[before.f]
        if bm and bm ~= mapID then hard = true end        -- the floor we were on belongs to another map
    end
    local p
    -- (login or /reload, batch 30: the floor you were on when you logged out, if you're on that spot)
    local saved, savedHeld
    if me.x == nil then saved, savedHeld = FL.TakeSaved(c, x, y) end
    local restored = false
    if a then
        local e = Cells(a)[r * a.wd + col]
        if saved == "g" then
            -- (no ground in the data here, and no floor near the ground's own height: still the ground)
            local g = not (e and e.free) and ClimbOn(c) and ns.WalkGrid.NodeAt(c, x, y, nil)
            local gz = g and select(3, ns.WalkGrid.NodeXY(c, g))
            local near = not gz
            for j = 1, gz and e and #e or 0 do if abs(e[j] - gz) <= SAVED_UP then near = true end end
            if e and e.free or not near then p, restored = nil, true end
        elseif saved ~= nil then
            do
                -- (the nearest floor: the height saved can be the route line's, on the last steps to a platform)
                local bj, bd
                for j = 1, e and #e or 0 do
                    local d = abs(e[j] - saved)
                    if not bd or d < bd then bj, bd = j, d end
                end
                if bj and bd <= SAVED_UP then
                    p, restored = { a = a, r = r, col = col, f = bj }, true
                else
                    -- (a stair the data has no floor for: that height itself, when it's the height kept up on a
                    -- stair or the walk map has it here. It hangs on the nearest floor within 4 cells)
                    local real = savedHeld
                    for _, h in ipairs(not real and ClimbOn(c) and ns.WalkGrid.CellZs(c, x, y) or {}) do
                        if abs(h - saved) <= SAVED_UP + 1 then real = true end
                    end
                    if real then p = NearFloor(a, r, col, saved) restored = p ~= nil end
                end
            end
        end
        if restored then
            hard, jump = false, false
            me.unknown = nil
            me.lx, me.ly = x, y
        elseif not hard and before and LineStair(e, HintAt(c, x, y), before) then
            -- (batch 55) a stair on a Collision Routes line where the data has a floor only at its foot
            -- or top (the one across the middle of the Undercity zeppelin tower): the line's height
            p = { a = before.a, r = before.r, col = before.col, f = before.f, z = HintAt(c, x, y), iso = before.iso, held = true }
            me.lx, me.ly = x, y
        elseif not hard and before then
            -- on a floor: keep to the floor nearest the height we were at
            local bj, bd
            for j = 1, e and #e or 0 do
                local d = abs(e[j] - before.z)
                if d <= CLIMB * 3 and (not bd or d < bd) and Fits(e, j, mapID) then bj, bd = j, d end
            end
            -- (batch 30: no floor of your map within reach: the nearest floor of any map. Walking on
            -- you're still on the same floor whatever map its data was tagged with: the Tirisfal
            -- zeppelin tower's ramp is tagged Western Plaguelands)
            if not bj then
                for j = 1, e and #e or 0 do
                    local d = abs(e[j] - before.z)
                    if d <= CLIMB * 3 and (not bd or d < bd) then bj, bd = j, d end
                end
            end
            if bj then
                p = { a = a, r = r, col = col, f = bj }
                me.lx, me.ly = x, y
            elseif e and NearLanding(a, r, col) then
                -- got off a lift: take the floor at the height of the landing you're beside
                local _, lz = NearLanding(a, r, col)
                local lj, ld
                for j = 1, #e do
                    local d = lz and abs(e[j] - lz) or math.huge
                    if d <= 6 and (not ld or d < ld) then lj, ld = j, d end
                end
                if lj then
                    p = { a = a, r = r, col = col, f = lj }
                    me.lx, me.ly = x, y
                elseif not lz and e.free then
                    p = nil                                  -- (a landing on the open ground)
                else
                    hard, jump = true, true
                end
            elseif not (e and #e > 0) and HintAt(c, x, y) and abs(HintAt(c, x, y) - before.z) <= CLIMB * 3 then
                -- (batch 45) stairs the data has no floor for, on a Collision Routes line: its height
                p = { a = before.a, r = before.r, col = before.col, f = before.f, z = HintAt(c, x, y), iso = before.iso, held = true }
                me.lx, me.ly = x, y
            elseif not (e and #e > 0) and before.z and not (IsFalling and IsFalling()) and TowerTop(c, x, y, before.z) then
                -- (batch M) off the floor data's edge of a zeppelin tower's platform, not falling: still up
                -- top (the data's platform is smaller than the real one). Kept as after a ride (FL.OnDeck)
                -- until you step onto a floor near that height, fall, or go DECK_LEAVE yards off.
                local kx, ky, kz = TowerTop(c, x, y, before.z)
                p = { a = before.a, r = before.r, col = before.col, f = before.f, z = before.z, iso = before.iso, held = true }
                me.deck = { c = c, x = kx, y = ky, z = kz, p = p }
            elseif me.lx and (me.lx - x) ^ 2 + (me.ly - y) ^ 2 <= 8 * 8 then
                p = before                                   -- a gap in the data (a pillar, a ledge): carry on
            elseif before.iso or (e and not e.free) then
                hard = true                                  -- an underground floor doesn't end on the ground
            end                                              -- else: walked off onto the ground
        elseif not hard and not before and e and e.free and soft and me.map == mapID then
            -- walked in or out through a door on the ground: still on the ground. (A house's ground
            -- floor is at ground height, so the data leaves it out and keeps only the floor upstairs.)
            p = nil
        elseif not hard and not before and e and not e.free and me.map == mapID and not AnyIso(e) then
            -- walking in from the ground onto a spot with no ground (batch 30): only a floor that
            -- steps up from the ground (marked as a door to it). Any other floor here is overhead (the
            -- Brill inn's doorway has only the 41.5 floor above it in the data): a gap in the data,
            -- like a door jamb, so you're still on the ground for a few steps.
            local dj
            for j = 1, #e do if e.door[j] and Fits(e, j, mapID) then dj = j break end end
            if not dj then for j = 1, #e do if e.door[j] then dj = j break end end end
            if dj then
                p = { a = a, r = r, col = col, f = dj }
                me.lx, me.ly = x, y
            elseif me.gx and (me.gx - x) ^ 2 + (me.gy - y) ^ 2 <= GROUND_GAP * GROUND_GAP then
                p = nil
            else
                hard = true
            end
        elseif not hard and e and (not e.free or soft) then
            hard = true                                      -- no ground here, or went in/out over floors
        elseif not hard and e and mapID then
            -- on the ground, but your map is a level of its own here (Undercity): guess again
            for j = 1, #e do if e.map[j] == mapID and e.iso[j] then hard = true break end end
        end
        if hard and not jump and before and before.z then
            -- Walking (no teleport, no lift ride): if there's still a floor at the height you were at,
            -- you're on it. A new map or going in/out must not drop you onto another level (the Ruins
            -- of Lordaeron count as Undercity's map near the lifts: that used to send you to the city
            -- below for a few steps, and the route with you).
            -- (past a gap in the data, e.g. down a stairway it has no floor for, the height may have
            -- changed by about as much as you walked since the last floor it knew: still the
            -- nearest level to where you were, not the top one of a stack, which used to put you on
            -- Undercity's ring above the Apothecarium and the route with you)
            local e = Cells(a)[r * a.wd + col]
            local walkedOn = me.lx and sqrt((me.lx - x) ^ 2 + (me.ly - y) ^ 2) or 0
            local lim = CLIMB * 3 + math.min(20, walkedOn)
            local bj, bd
            for j = 1, e and #e or 0 do
                local d = abs(e[j] - before.z)
                if d <= lim and (not bd or d < bd) then bj, bd = j, d end
            end
            if bj then
                p = { a = a, r = r, col = col, f = bj }
                hard = false
                me.lx, me.ly = x, y
            end
        end
        if hard then
            local walked = not jump and not (before and before.iso)
            p = Guess(c, x, y, indoors, IsSubMap(mapID, mx, my), mapID, walked, true)
            me.lx, me.ly = x, y
            -- (batch 30: logged in, teleported or landed where you could be on more than one level,
            -- e.g. either floor of an inn: nothing says which, so the floor is unknown until you step
            -- onto a spot only one level has, or say which in the Trip window. The guess is kept
            -- for drawing.)
            me.unknown = jump and e and #Choices(e) >= 2 and { x = x, y = y } or nil
        elseif me.unknown then
            -- walking while the floor is unknown: a spot with only one level settles it
            local ch = e and Choices(e) or { { ground = true } }
            if #ch == 1 then
                p = ch[1].f and { a = a, r = r, col = col, f = ch[1].f } or nil
                me.unknown, hard = nil, true
            else
                -- (batch 35: yards walked, not the straight line from where it began: inside the
                -- Brill inn every spot has two levels and you never get 60 yd from the start)
                me.unknown.walked = (me.unknown.walked or 0) + (moved < math.huge and sqrt(moved) or 0)
                if me.unknown.walked > UNKNOWN_GIVEUP then
                    me.unknown = nil                         -- (walked a long way on: keep the guess)
                end
            end
        end
        if not p and (not e or e.free) then me.gx, me.gy = x, y end
    elseif me.unknown then
        p, me.unknown, hard = nil, nil, true                 -- (out of the floor data: the ground)
    end
    if not a and not p then me.gx, me.gy = x, y end
    local reguess = hard
    if p and p ~= before and not p.held then
        local e = Cells(p.a)[p.r * p.a.wd + p.col]
        p.z, p.iso = e[p.f], e.iso[p.f]
    end
    me.p, me.x, me.y, me.c, me.map, me.indoors = p, x, y, c, mapID, indoors
    local changed = (reguess and Sig(before) ~= Sig(p)) or false
    if changed then me.changed = true end
    return p, changed
end

-- (batch R) The floor tracker, with your height followed on a zeppelin tower (Climb above) from its platform
-- down (and back up): the 2-yard data alone took the floor nearest your last one, a lap or the ground too low.
-- On the platform the tracker's own answer stands while it's at that height; near the ground it takes over
-- again. Off: /omw stairs off. Needs Collision Routes' map.
local TOWER_FAR, FALL_KNOWN, FOOT = 45, 0.88, 6
local SLOW = { 130, 1706, 11 }                          -- Slow Fall, Levitate, ...
local function SlowFalling()
    local get = C_UnitAuras and C_UnitAuras.GetPlayerAuraBySpellID
    for _, id in ipairs(SLOW) do
        local ok, a = pcall(function() return get and get(id) end)
        if ok and a then return true end
    end
    return false
end
-- the floor data's place at x, y nearest to height z (within 3 yd), else the last place with that height
local function PlaceAt(c, x, y, z)
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    local bj, bd
    for j = 1, e and #e or 0 do
        local d = abs(e[j] - z)
        if d <= 3 and (not bd or d < bd) then bj, bd = j, d end
    end
    if bj then return { a = a, r = r, col = col, f = bj, z = e[bj], iso = e.iso[bj] } end
    local b = me.p
    return b and { a = b.a, r = b.r, col = b.col, f = b.f, z = z, iso = b.iso, held = true } or nil
end
-- landed after `secs` in the air from height z0: the levels here (for Climb), the likeliest first: the ones whose
-- fall takes about that long, stepped off (t1) or jumped (t2). A near miss stays in with a cost, so your next
-- steps settle it.
-- (jumped: true / false when it's known whether you jumped or stepped off, me.jumped: then that time counts and the
-- other only as a dearer guess. A zeppelin tower's laps are so far apart that a jump onto one lap takes as long as a
-- step off onto the next)
local JUMP_SLACK, JUMP_OTHER = 0.1, 4
local function FallTo(c, x, y, z0, secs, jumped)
    local AB = ns.Aboard
    local g, v = AB and AB.GRAVITY or 19.29, AB and AB.JUMP_V or 7.96
    local out = {}
    for _, o in ipairs(ClimbLevels(c, x, y)) do
        if o.z <= z0 + 2 and not (ns.WalkGrid.PieceKind and ns.WalkGrid.PieceKind(c, x, y, o.z) == "cut") then
            local h = math.max(0, z0 - o.z)
            local t1, t2 = sqrt(2 * h / g), (v + sqrt(v * v + 2 * g * h)) / g
            local cost = math.max(0, t1 - secs, secs - t2) * 20 + math.min(abs(secs - t1), abs(secs - t2)) * 2
            if jumped ~= nil then
                local d = abs(secs - (jumped and t2 or t1))
                cost = math.min(math.max(0, d - JUMP_SLACK) * 20 + d * 2, cost + JUMP_OTHER)
            end
            out[#out + 1] = { z = o.z, cost = cost }
        end
    end
    table.sort(out, function(p, q) return p.cost < q.cost end)
    for k = #out, 1, -1 do
        out[k].cost = out[k].cost - out[1].cost
        if out[k].cost > CLIMB_KEEP then table.remove(out, k) end
    end
    return out[1] and out or nil
end
-- Your height followed everywhere (not only on the zeppelin towers), along the links of Collision Routes' map: every
-- spot you can have come to keeps a cost, and one your steps can't have led to drops out. A wrong one (upstairs
-- while you're in the room below) ends at the first wall or stairhead it doesn't have. Only when one level is left,
-- or the others cost WALK_SURE more, does it correct the tracker above; else that one's answer stands.
-- (a level only guessed, me.unknown: all levels start even, the line (worked out from the guess) says nothing, and
-- only walls count: one place the guessed level has no way through and another has settles it)
local WALK_EVEN, WALK_TOLD = 0.5, 1
local WALK_LATE = 1.5                                         -- (a level with no link on: kept this much dearer for WALK_MISS steps)
local WALK_HOPS, WALK_HOP, WALK_KEEP, WALK_MISS, WALK_SURE, WALK_SEED, WALK_LIFT, WALK_SAME = 2, 2, 8, 6, 3, 4, 2, 4
-- (the route line's height: a level this near it fits; one this much further off than the nearest costs so much a yard)
local WALK_LINE, WALK_NEARER, WALK_OFF = 2.5, 1.5, 2
local LINE_NEW, LINE_RISE, LINE_MOST = 20, 1.5, 6                          -- (yards after which a height that jumped counts again)
local function WalkCell(x, y) return floor(x / 4) * 1e5 + floor(y / 4) end
local function WalkSort(w, list)
    table.sort(list, function(p, q)
        if abs(p.cost - q.cost) > 0.01 then return p.cost < q.cost end
        if p.from ~= q.from then return p.from < q.from end
        return p.u < q.u
    end)
    local least = list[1].cost
    for i = #list, 1, -1 do
        list[i].cost = list[i].cost - least
        if list[i].cost > WALK_KEEP or i > 10 then table.remove(list, i) end
    end
    w.hyp, w.z = list, list[1].z
end
-- start at x, y: the level the tracker says (z, nil: the ground), the others possible. `zs` (after a fall): levels
-- with their costs instead
local function Buried(c, x, y, h)
    return h and ns.WalkGrid.PieceKind and ns.WalkGrid.PieceKind(c, x, y, h) == "cut" or false
end
local function LowReal(c, x, y)
    local lo
    for _, h in ipairs(ns.WalkGrid.CellZs(c, x, y) or {}) do if (not lo or h < lo) and not Buried(c, x, y, h) then lo = h end end
    return lo
end
local function WalkStart(c, x, y, z, zs, guess)
    if z and Buried(c, x, y, z) and LowReal(c, x, y) then z = nil end
    local WG = ns.WalkGrid
    local list = {}
    if not z and not zs then
        local g = WG.NodeAt(c, x, y, nil)
        if g then z = select(3, WG.NodeXY(c, g)) end
    end
    for i, u in ipairs(WG.CellNodes(c, x, y)) do
        local _, _, h = WG.NodeXY(c, u)
        if h and not (Buried(c, x, y, h) and LowReal(c, x, y)) then
            local cost
            if zs then
                for _, o in ipairs(zs) do if abs(o.z - h) <= 3 and (not cost or o.cost < cost) then cost = o.cost end end
            else
                cost = z and abs(h - z) <= WALK_SAME and 0 or guess and WALK_EVEN or WALK_SEED
            end
            if cost then list[#list + 1] = { u = u, z = h, cost = cost, from = i } end
        end
    end
    if #list == 0 then return nil end
    local w = { c = c, x = x, y = y, cell = WalkCell(x, y), guess = guess and #list > 1 or nil }
    WalkSort(w, list)
    return w
end
-- a step to x, y; false: lost
local function WalkStep(w, x, y)
    local cell = WalkCell(x, y)
    w.x, w.y = x, y
    if cell == w.cell then return true end
    w.cell = cell
    local WG, c = ns.WalkGrid, w.c
    local goal = {}
    for _, u in ipairs(WG.CellNodes(c, x, y)) do goal[u] = true end
    local new = {}
    local late = {}
    for i, h in ipairs(w.hyp) do
        local any = false
        local starts = { { h.u, h.cost } }
        local _, lift = WG.Links(c, h.u)
        if lift then starts[2] = { lift, h.cost + WALK_LIFT } end
        for _, s in ipairs(starts) do
            local seen, front = { [s[1]] = true }, { s[1] }
            if s[1] ~= h.u and goal[s[1]] and not new[s[1]] then new[s[1]], any = { cost = s[2], from = i, was = h.z }, true end
            for hop = 1, WALK_HOPS + (h.late or 0) do
                local nx = {}
                for _, u in ipairs(front) do
                    for _, v in ipairs((WG.Links(c, u))) do
                        if not seen[v] then
                            seen[v] = true
                            nx[#nx + 1] = v
                            if goal[v] then
                                any = true
                                local cost, o = s[2] + (w.guess and 0 or (hop - 1) * WALK_HOP), new[v]
                                if not o or cost < o.cost then new[v] = { cost = cost, from = i, was = h.z } end
                            end
                        end
                    end
                end
                front = nx
            end
        end
        if not any and (h.late or 0) < WALK_MISS then
            late[#late + 1] = { u = h.u, z = h.z, cost = h.cost + WALK_LATE, from = i, late = (h.late or 0) + 1 }
        end
    end
    local list = late
    for u, o in pairs(new) do
        o.u, o.z = u, select(3, WG.NodeXY(c, u)) or o.was
        list[#list + 1] = o
    end
    if #list == 0 then return false end
    WalkSort(w, list)
    return true
end
-- the height, when it's sure
local function WalkZ(w)
    if w.hyp[1].late then return nil end
    for i = 2, #w.hyp do
        local o = w.hyp[i]
        if o.cost < (w.guess and WALK_TOLD or WALK_SURE) and abs(o.z - w.z) > WALK_SAME then return nil end
    end
    w.guess = nil
    return w.z
end
local function Follow(c, x, y, p, changed, landed)
    local w = me.walk
    local guessed = me.unknown ~= nil or w and w.guess or false
    -- (off a tower's own following: on from its levels, not from a new guess)
    if me.climb and c and x and y then me.walkFrom = { c = c, x = x, y = y, z = me.climb.z, hyp = me.climb.hyp } end
    if not (c and x and y) or not ClimbOn(c) or me.climb or me.deck or UnitOnTaxi and UnitOnTaxi("player")
        or not ns.WalkGrid.Links then
        me.walk = nil
        return p, changed
    end
    if me.airT then return p, changed end                      -- (in the air: the landing says)
    if w and (w.c ~= c or (w.x - x) ^ 2 + (w.y - y) ^ 2 > 15 * 15) then w = nil end
    if w and landed and landed > FALL_KNOWN then
        local to = not SlowFalling() and FallTo(c, x, y, me.fallZ or w.z, me.short or landed, me.jumped)
        w = to and WalkStart(c, x, y, nil, to) or nil
        if not w then me.walk = nil end
    elseif w and not WalkStep(w, x, y) then
        w = nil
    end
    if not w then
        local k = me.walkFrom
        me.walkFrom = nil
        if k and k.c == c and (k.x - x) ^ 2 + (k.y - y) ^ 2 <= 8 * 8 then w = WalkStart(c, x, y, nil, k.hyp) end
        me.walk = w or WalkStart(c, x, y, p and p.z, nil, guessed and p ~= nil)
        return p, changed
    end
    me.walk = w
    -- (on the route's line its height says which of two levels you're on, a stair or the room under it: every yard
    -- walked along it makes the ones clearly further from it dearer. Not a height that jumped: that is the line's
    -- other part over or under you, picked by a wrong level)
    local hz = not w.guess and HintAt(c, x, y) or nil
    if hz then
        local l = w.line
        local yd = l and sqrt((l.x - x) ^ 2 + (l.y - y) ^ 2) or 0
        if not l or yd > LINE_NEW or abs(hz - l.z) <= LINE_RISE * (math.min(yd, 2) + 1) then
            w.line = { x = x, y = y, z = hz }
            if yd > 0 and #w.hyp > 1 then
                local near
                for _, o in ipairs(w.hyp) do near = math.min(near or 1e9, abs(o.z - hz)) end
                if near <= WALK_LINE then
                    local function OnLine(z)               -- (the line's other leg passes here at that height)
                        for _, h in ipairs(me.hint.all or {}) do if abs(h - z) <= WALK_LINE then return true end end
                        return false
                    end
                    for _, o in ipairs(w.hyp) do
                        if abs(o.z - hz) > near + WALK_NEARER and not OnLine(o.z) then o.cost = math.max(o.cost, math.min(o.cost + WALK_OFF * math.min(yd, 4), LINE_MOST)) end
                    end
                    WalkSort(w, w.hyp)
                end
            end
        end
    end
    local z = WalkZ(w)
    if not z and landed and landed > FALL_KNOWN and w.hyp[1] and p and p.z then
        -- (just landed, and the height the tracker has is none you can have fallen to: the likeliest one for now)
        z = w.z
        for _, o in ipairs(w.hyp) do if abs(o.z - p.z) <= WALK_SAME then z = nil break end end
    end
    if not z or p and p.z and abs(p.z - z) <= WALK_SAME then return p, changed end
    local WG = ns.WalkGrid
    local g = WG.NodeAt(c, x, y, nil)
    local gz = g and select(3, WG.NodeXY(c, g))
    if not p and gz and abs(gz - z) <= WALK_SAME then return p, changed end
    -- it's another level than the tracker's
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    local bj, bd
    for j = 1, e and #e or 0 do
        local d = abs(e[j] - z)
        if d <= 3 and (not bd or d < bd) then bj, bd = j, d end
    end
    local q
    if bj then q = { a = a, r = r, col = col, f = bj, z = e[bj], iso = e.iso[bj] }
    elseif gz and abs(gz - z) <= WALK_SAME then q = nil
    elseif p then q = { a = p.a, r = p.r, col = p.col, f = p.f, z = z, iso = p.iso, held = true }
    else return p, changed end                                -- (no floor in the data there to be on)
    me.p, me.unknown = q, nil
    me.lx, me.ly = x, y
    if not q then me.gx, me.gy = x, y end
    if Sig(p) ~= Sig(q) then changed, me.changed = true, true end
    return q, changed
end
-- The level to remember for someone at x, y where levels are stacked: a floor's height, "g" (the ground), or nil when
-- it isn't sure. The tracker (p, nil: the ground) and the height followed step by step agree: that. They don't, and
-- the followed one is sure: its level, when there's a floor or the ground at that height here.
function FL.SureLevel(c, x, y, p)
    local v = p and p.f > 0 and p.z or "g"
    local w = me.walk
    if me.climb or not ClimbOn(c) or not ns.WalkGrid.Links or not w then return v end
    for i = 2, #w.hyp do
        if w.hyp[i].cost < WALK_SURE and abs(w.hyp[i].z - w.z) > WALK_SAME then return nil end
    end
    local g = ns.WalkGrid.NodeAt(c, x, y, nil)
    local gz = g and select(3, ns.WalkGrid.NodeXY(c, g))
    local at = v ~= "g" and v or gz
    if at and abs(at - w.z) <= WALK_SAME then return v end
    if w.hyp[1].late then return nil end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    for j = 1, e and #e or 0 do if abs(e[j] - w.z) <= 3 then return e[j] end end
    return gz and abs(gz - w.z) <= WALK_SAME and "g" or nil
end
FL._Walk = function() return me.walk end                      -- (for the offline checks)

-- the jump key (or the button on screen): heard after the game's own function ran. Until it has been heard once
-- this session it isn't trusted to say "stepped off".
local jumpAt
local JUMP_NEAR = 0.4
function FL.Jumped() jumpAt = GetTime() end
if type(JumpOrAscendStart) == "function" and hooksecurefunc then pcall(hooksecurefunc, "JumpOrAscendStart", FL.Jumped) end
local function ShortFall(c, x, y, secs, z0)
    if secs > FALL_KNOWN then return true end
    if secs < 0.45 or not z0 then return false end
    if me.jumped then return false end
    if me.jumped == false then return true end
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    if not (e and #e > 0) then return false end
    for j = 1, #e do if abs(e[j] - z0) <= 3 then return false end end
    return true
end
function FL.Track(c, x, y, mapID, mx, my)
    local now = GetTime()
    local falling = IsFalling and IsFalling() or false
    local airT = me.airT
    if falling and not airT then me.fallZ = me.climb and me.climb.z or me.p and me.p.z or me.walk and me.walk.z or nil
        me.jumped = nil
        if jumpAt then me.jumped = now - jumpAt <= JUMP_NEAR end
    end
    local landed = airT and not falling and now - airT or nil
    if landed and landed <= FALL_KNOWN and c and x and ClimbOn(c) and ShortFall(c, x, y, landed, me.fallZ) then me.short = landed landed = FALL_KNOWN + 0.001 else me.short = nil end
    local f = me.climb
    if f and (not (c and x and y) or f.c ~= c or not ClimbOn(c) or UnitOnTaxi and UnitOnTaxi("player")
        or me.x and (me.x - x) ^ 2 + (me.y - y) ^ 2 > 15 * 15 or (f.tx - x) ^ 2 + (f.ty - y) ^ 2 > TOWER_FAR * TOWER_FAR
        or landed and landed > FALL_KNOWN and SlowFalling()) then
        f, me.climb = nil, nil
    end
    local z
    if f then
        if landed and landed > FALL_KNOWN then
            local to = FallTo(c, x, y, me.fallZ or f.z, me.short or landed, me.jumped)
            if to then
                z = to[1].z
                f.hyp, f.x, f.y, f.z, f.gap = to, x, y, z, 0
            else
                f, me.climb = nil, nil
            end
        elseif falling and now - (airT or now) > FALL_KNOWN then
            z = false                                       -- (falling: where you land says how far)
        else
            z = ClimbStep(f, x, y)
        end
    end
    local p, changed
    if f and z and abs(z - f.top) > 3 then
        -- on the stairs, or down from them
        local before = me.p
        p = PlaceAt(c, x, y, z)
        me.deck, me.unknown, me.spiral = nil, nil, nil
        me.airT = falling and (airT or now) or nil
        me.p, me.x, me.y, me.c, me.map, me.indoors = p, x, y, c, mapID, IsIndoors and IsIndoors() or false
        me.lx, me.ly = x, y
        changed = Sig(before) ~= Sig(p)
        if changed then me.changed = true end
        local lo
        for _, h in ipairs(ns.WalkGrid.CellZs(c, x, y) or {}) do if not lo or h < lo then lo = h end end
        if lo and z <= lo + FOOT then
            if not f.hyp[2] then me.climb, me.walkFrom = nil, { c = c, x = x, y = y, hyp = f.hyp } end                             -- (no other level it could be)
            if z <= lo + 2 then
                me.p, p = nil, nil
                me.gx, me.gy = x, y
                if Sig(before) ~= Sig(nil) then changed, me.changed = true, true end     -- (on the ground)
            end
        end
    elseif f and not z and abs(f.z - f.top) > 3 and (falling or (f.gap or 0) <= CLIMB_GAP) then
        -- in the air, or a few yards with nothing in the data: the level you were on
        me.airT = falling and (airT or now) or nil
        me.x, me.y, me.c, me.map = x, y, c, mapID
        p, changed = me.p, false
    else
        if f and not z then me.climb, f = nil, nil end
        p, changed = TrackFloor(c, x, y, mapID, mx, my)
        if f and z and not (p and p.z and abs(p.z - z) <= 3) and not me.deck then
            p = PlaceAt(c, x, y, z)                         -- (still up top)
            me.p, me.unknown = p, nil
        end
        if not me.climb and p and p.z and not me.unknown and c and ClimbOn(c) then
            local tx, ty, tz = TowerTop(c, x, y, p.z)
            if tx and abs(tz - p.z) <= 3 then
                f = ClimbStart(c, x, y, p.z)
                f.tx, f.ty, f.top = tx, ty, tz
                me.climb = f
            end
        end
    end
    p, changed = Follow(c, x, y, p, changed, landed)
    -- (any real fall, wherever: the route is worked out again from where you landed, Navigation.lua Update)
    if landed and landed > FALL_KNOWN and not (UnitOnTaxi and UnitOnTaxi("player")) then me.fell = true end
    if landed and landed > 0.5 then
        me.lastFall = { secs = me.short or landed, from = me.fallZ, to = me.p and me.p.z or z or nil, t = now, tower = f and true or false, jumped = me.jumped }
    end
    return p, changed
end
-- /omw fall: the last time in the air: how long, and the heights before and after
function FL.FallReport()
    local L = me.lastFall
    if not IsFalling then ns.Print("Fall: this client has no falling reading.") return end
    if not L then ns.Print("Fall: nothing yet. Jump or step off something, land, then type /omw fall again.") return end
    local function h(v) return v and ("%.1f"):format(v) or "the ground" end
    ns.Print(("Fall: %.2f seconds in the air, %d s ago. Height before: %s. After: %s. A jump in place is about 0.8 s.%s"):format(
        L.secs, math.floor(GetTime() - L.t), h(L.from), h(L.to), L.tower and " Followed on a tower." or ""))
end
-- /omw stairs [on | off]: follow your height on the zeppelin towers' stairs
function FL.StairsCommand(rest)
    rest = (rest or ""):lower():match("%a+")
    if ns.db and (rest == "on" or rest == "off") then
        ns.db.towerFollow = rest == "on"
        me.climb, me.walk, me.walkFrom = nil, nil, nil
    end
    local on = ns.db and ns.db.towerFollow ~= false
    ns.Print(("Following your height step by step is %s%s. /omw stairs on | off"):format(on and "on" or "off",
        me.climb and (", now at %.1f"):format(me.climb.z) or ""))
end

function FL.Current() return me.p end
-- Landed after a real fall (over FALL_KNOWN seconds) that the route hasn't been worked out again for yet?
function FL.Fell() return me.fell or false end
function FL.ClearFell() me.fell = nil end
-- (batch 32) Did a re-guess change your floor since the last call? (The floor is followed by the
-- tracker below as well as by the route's own update; the route asks this so it re-plans either way.)
function FL.TakeChanged()
    local ch = me.changed or false
    me.changed = nil
    return ch
end

-- (batch 32) Your floor is followed all the time, about TRACK_DT apart: with or without a trip, and
-- while the world map is open (the full-screen map hides the game's UI, and the compass's own update
-- with it). Before this, coming back after more than 15 yards counted as a teleport and the floor
-- was guessed again (inside the Brill inn: upstairs).
local TRACK_DT, trackAcc = 0.1, 0
do
    local tf = CreateFrame("Frame")
    local told                    -- (its first fault goes in /omw report)
    tf:SetScript("OnUpdate", function(_, e)
        trackAcc = trackAcc + e
        if trackAcc < TRACK_DT then return end
        trackAcc = 0
        local Nav = ns.Nav
        if not (ns.db and Nav and Nav.PlayerPos and Nav.World) then return end
        local ok, m, px, py = pcall(Nav.PlayerPos)
        if not (ok and m) then return end
        local ok2, c, x, y = pcall(Nav.World, m, px, py)
        if ok2 and c and x and y then
            local ok3, err = pcall(FL.Track, c, x, y, m, px, py)
            if not ok3 and not told and ns.LogError then
                told = true
                ns.LogError("floor tracker", err)
            end
        end
    end)
    -- Buildings and cities you come near are unpacked a little each frame before you reach them, and the
    -- ones you left behind are packed away.
    local WARM_YD, WARM_DT, WARM_MS, TRIM_DT = 80, 0.5, 2, 10
    local wf = CreateFrame("Frame")
    local warmAcc, trimAcc, co, t0 = 0, 0, nil, 0
    local function pause()
        if debugprofilestop() - t0 > WARM_MS then coroutine.yield() end
    end
    wf:SetScript("OnUpdate", function(_, e)
        warmAcc, trimAcc = warmAcc + e, trimAcc + e
        if co then
            t0 = debugprofilestop()
            if not coroutine.resume(co) or coroutine.status(co) == "dead" then co = nil end
            return
        end
        if trimAcc >= TRIM_DT then trimAcc = 0 FL.Trim() end
        if warmAcc < WARM_DT then return end
        warmAcc = 0
        local Nav = ns.Nav
        if not (ns.db and Nav and Nav.PlayerPos and Nav.World) or (UnitOnTaxi and UnitOnTaxi("player")) then return end
        local ok, m, px, py = pcall(Nav.PlayerPos)
        if not (ok and m) then return end
        local ok2, c, x, y = pcall(Nav.World, m, px, py)
        if ok2 and c and x and y then
            co = coroutine.create(function() FL.Warm(c, x, y, WARM_YD, pause) end)
        end
    end)
end

-- (batch 30) Is your floor unknown (logged in, teleported or landed where there's more than one
-- level, and you haven't stepped onto a spot with only one yet)?
function FL.Unknown() return me.unknown ~= nil end
-- The floor you're on is saved when you log out or reload (per character, in NavKit's own saved
-- settings), and used again if you log back in on that spot (within SAVED_NEAR yards).
local SAVED_NEAR = 1.5
local function CharKey() return (UnitName and UnitName("player") or "?") .. "-" .. (GetRealmName and GetRealmName() or "?") end
function FL.TakeSaved(c, x, y)
    local t = ns.db and ns.db.lastFloor
    local k = CharKey()
    local s = t and t[k]
    if not s then return nil end
    t[k] = nil
    if s.c ~= c or (s.x - x) ^ 2 + (s.y - y) ^ 2 > SAVED_NEAR * SAVED_NEAR then return nil end
    return s.z, s.held
end
do
    local f = CreateFrame("Frame")
    pcall(f.RegisterEvent, f, "PLAYER_LOGOUT")
    f:SetScript("OnEvent", function()
        if not (ns.db and me.c and me.x) or me.unknown then return end
        ns.db.lastFloor = ns.db.lastFloor or {}
        ns.db.lastFloor[CharKey()] = { c = me.c, x = me.x, y = me.y, z = me.p and me.p.z or "g", held = me.p and me.p.held or nil }
    end)
end

-- (batch 30) A floor at the ground's own level: one that steps up from the ground through a door,
-- here or within 3 cells, at the same height (within 2 yd). The Brill inn's ground floor is
-- plain ground in most spots and a kept floor at 34.5 in others (where Innkeeper Renee stands):
-- standing on either is standing on the same level.
-- (batch N) A city's street (STREET_CITY: the lowest floor tagged with the city's map at the spot, over
-- ground buried under the city's model, batch D) is the ground's level too: it was "upstairs" to the floor
-- tracker and the arrival check, so someone standing on Orgrimmar's street was never reached from the ground.
local function IsStreet(e, j)
    local m = e.map and e.map[j]
    if not (m and STREET_CITY[m]) or e.iso[j] then return false end
    for k = 1, #e do
        if k ~= j and e[k] < e[j] and not e.iso[k] and e.map and STREET_CITY[e.map[k] or 0] then
            -- (a lower city floor here: this one is over it, unless that one is a deep basement, as in StreetCity)
            local deep = e.bk and e.bk[k] and e.bk[k] % 4 == 3 and e[j] - e[k] > 30
            if not deep then return false end
        end
    end
    return true
end
FL.IsStreet = IsStreet
function FL.AtGroundLevel(q)
    if not (q and q.a) then return true end
    local a = q.a
    local cells = Cells(a)
    local e0 = cells[q.r * a.wd + q.col]
    local z = e0 and e0[q.f]
    if not z or e0.iso[q.f] then return false end
    if IsStreet(e0, q.f) then return true end
    for dr = -3, 3 do
        for dc = -3, 3 do
            local rr, cc = q.r + dr, q.col + dc
            local e = rr >= 0 and cc >= 0 and cc < a.wd and cells[rr * a.wd + cc]
            if e then
                for j = 1, #e do
                    if e.door[j] and not e.iso[j] and abs(e[j] - z) <= 2 then return true end
                end
            end
        end
    end
    return false
end

-- (batch 32) What a route point stands on, for drawing the map line: "floor" (a building's or city's
-- own level), "ground" (the open ground, or a floor at the ground's own level, like a doorway), or
-- "inside" (the ground inside a building's walls: its ground floor). A city reached by lift or portal
-- under the ground (Undercity) makes the ground over it plain "ground".
function FL.PointKind(c, x, y, z, fl)
    local a, r, col = At(c, x, y)
    local e = a and Cells(a)[r * a.wd + col]
    if fl then
        if e and z then
            for j = 1, #e do
                if abs(e[j] - z) <= 0.3 then
                    if e.iso[j] or not FL.AtGroundLevel({ a = a, r = r, col = col, f = j }) then return "floor" end
                    return "inside"
                end
            end
        end
        return "floor"
    end
    if e and #e > 0 then
        for j = 1, #e do if e.iso[j] then return "ground" end end
        return "inside"
    end
    return "ground"
end

----------------------------------------------------------------------
-- A walking leg with floors at either end
----------------------------------------------------------------------
-- Ways out of a building or city: the floor search finds up to 3 (at least 60 yd apart) and each
-- is weighed by the whole walk: inside, plus the ground search from it to where you're going
-- (roads cost less there, as everywhere). A way out with no road near it (within ROAD_NEAR yards
-- of walking: a sewer pipe, a back tunnel, a hole in a wall) is a side way: when another way out
-- reaches a road, the side way must be clearly faster to win (its cost x SIDE_X + SIDE_PLUS).
-- `ground(p)` = the ground search between the way out `p` and the far end, or nil (`inward`: the
-- search runs from the far end to `p`, on the way in).
-- Returns the floor points (from the place out) and that ground search's points.
local WAYS, ROAD_NEAR, SIDE_X, SIDE_PLUS = 3, 100, 1.25, 75
local function BestWay(c, place, tx, ty, ground, ceder, inward)
    local a = place.a
    local exits = SearchSnap(a, (place.r * a.wd + place.col) * 16 + place.f, nil, tx, ty, ceder, nil, WAYS)
    if not exits then return nil end
    if #exits == 1 then
        local pts = Points(c, a, exits[1].nodes)
        return pts, ground(pts[#pts])
    end
    local list, anyRoad = {}, false
    for i, ex in ipairs(exits) do
        local pts = Points(c, a, ex.nodes)
        local gp = ground(pts[#pts])
        local w = { pts = pts, gp = gp, cost = ex.g + (gp and gp.cost or 1e9),
            road = false }
        local near = gp and (inward and gp.roadEnd or (not inward and gp.roadAt))
        w.road = near and near <= ROAD_NEAR or false
        if w.road then anyRoad = true end
        list[i] = w
    end
    local best
    for _, w in ipairs(list) do
        w.score = (anyRoad and not w.road) and (w.cost * SIDE_X + SIDE_PLUS) or w.cost
        if not best or w.score < best.score then best = w end
    end
    FL.lastWays = list          -- (for /omw floor ways: what was weighed)
    return best.pts, best.gp
end

-- Walled ground (batch 28): a spot on the ground inside an area whose ground has walls (a building,
-- ruins: gen_floors "gw"), with a wall within GROUND_NEAR cells: a place on that area's 2-yard grid
-- ({ a, r, col, f = 0 }), so the way to it goes through the doorway. nil = plain ground.
local GROUND_NEAR = 8
local function GroundPlace(c, p)
    if not (p and p.x and p.y) then return nil end
    local idx = Index(c)
    if not idx then return nil end
    for _, a in ipairs(idx[TileKey(p.x, p.y)] or {}) do
        local r, col = floor((a.n - p.x) / RES), floor((a.w - p.y) / RES)
        if a.gw and r >= 0 and col >= 0 and r < a.h and col < a.wd then
            local cells = Cells(a)
            local gw = a.gwall or {}
            local k = r * a.wd + col
            local e = cells[k]
            if (e and e.free) or (not e and (gw[k] or 0) < 16) then
                for dr = -GROUND_NEAR, GROUND_NEAR do
                    for dc = -GROUND_NEAR, GROUND_NEAR do
                        local nr, nc = r + dr, col + dc
                        local m = nr >= 0 and nc >= 0 and nr < a.h and nc < a.wd and gw[nr * a.wd + nc]
                        if m and m % 16 > 0 then return { a = a, r = r, col = col, f = 0 } end
                    end
                end
            end
        end
    end
    return nil
end
FL.GroundPlace = GroundPlace

-- The stretch of the ground path `pts` next to its start (atEnd: its end), when that end is walled
-- ground (place g): redone on the 2-yard grid, from the end's spot to the farthest point of the path
-- within SPLICE_YD yards of walking that is still in the area's box on open ground.
local SPLICE_YD, SPLICE_EXP = 80, 40000
local function Splice(c, g, pts, atEnd, ceder)
    if not (pts and #pts >= 2) then return pts end
    local a = g.a
    local cells = Cells(a)
    local gw = a.gwall or {}
    local n = #pts
    local seq = {}
    for i = 1, n do seq[i] = atEnd and pts[n - i + 1] or pts[i] end
    local walked, best = 0, nil
    for i = 2, #seq do
        local p, q = seq[i - 1], seq[i]
        if p.fl or q.fl or q.span or p.c ~= q.c then break end
        local L = sqrt((q.x - p.x) ^ 2 + (q.y - p.y) ^ 2)
        local steps = math.max(1, floor(L / RES))
        local stop = false
        for st = 1, steps do
            local x, y = p.x + (q.x - p.x) * st / steps, p.y + (q.y - p.y) * st / steps
            local r, col = floor((a.n - x) / RES), floor((a.w - y) / RES)
            if r < 0 or col < 0 or r >= a.h or col >= a.wd then stop = true break end
            walked = walked + L / steps
            if walked > SPLICE_YD then stop = true break end
            local k = r * a.wd + col
            local e = cells[k]
            if (e and e.free) or (not e and (gw[k] or 0) < 16) then best = { r = r, col = col, x = x, y = y, i = i } end
        end
        if stop then break end
    end
    if not best or (best.r == g.r and best.col == g.col) then return pts end
    local nodes = Search(a, (g.r * a.wd + g.col) * 16, (best.r * a.wd + best.col) * 16, nil, nil, ceder, SPLICE_EXP)
    if not nodes then return pts end
    local mid = Points(c, a, nodes)
    local out = { seq[1] }
    for i = 2, #mid - 1 do mid[i].g2 = true out[#out + 1] = mid[i] end
    out[#out + 1] = { c = c, x = best.x, y = best.y, g2 = true }
    for i = best.i, #seq do out[#out + 1] = seq[i] end
    if atEnd then
        local rev = {}
        for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
        out = rev
    end
    for k2, v in pairs(pts) do if type(k2) ~= "number" then out[k2] = v end end
    return out
end

-- (batch 35) a copy of a path point marked "the stretch after it is no known way" (gapAfter)
local function Gap(p)
    local q = {}
    for k, v in pairs(p) do q[k] = v end
    q.gapAfter = true
    return q
end
FL.Gap = Gap
-- `from`/`to` = {c,x,y}; `pa`/`pb` = their places (nil = ground). `terrain(a, b)` = the ground
-- search. Returns points ({c,x,y,fl}) or nil (no way found: the caller shows a straight line).
local SAME_GROUND = 250
function FL.Path(from, to, pa, pb, terrain, ceder)
    if not (from and to and from.x and to.x) then return terrain(from, to) end
    local c = from.c
    -- (an end on the ground among walls: a place on that area's 2-yard grid)
    local ga = not (pa and pa.f > 0) and from.c == c and GroundPlace(c, from) or nil
    local gb = not (pb and pb.f > 0) and to.c == c and GroundPlace(c, to) or nil
    local A = (pa and pa.f > 0) and pa or ga
    local B = (pb and pb.f > 0) and pb or gb
    -- both in the same area (on its floors or its walled ground): one search on its grid
    if A and B and A.a == B.a and (A.f > 0 or B.f > 0
        or (from.x - to.x) ^ 2 + (from.y - to.y) ^ 2 <= SAME_GROUND * SAME_GROUND) then
        local a = A.a
        local nodes = SearchSnap(a, (A.r * a.wd + A.col) * 16 + A.f, (B.r * a.wd + B.col) * 16 + B.f,
            nil, nil, ceder, 120000)
        if nodes then
            local pts = Points(c, a, nodes)
            -- (batch M) both ends in one cell (kept up on a tower top past the data's edge): a line of two points
            if #pts == 1 then pts[2] = { c = c, x = pts[1].x, y = pts[1].y, fl = pts[1].fl, z = pts[1].z } end
            for i = 2, #pts - 1 do if not pts[i].fl then pts[i].g2 = true end end
            pts[1] = { c = c, x = from.x, y = from.y, fl = A.f > 0 or nil, z = pts[1].z }
            pts[#pts] = { c = c, x = to.x, y = to.y, fl = B.f > 0 or nil, z = pts[#pts].z }
            return pts
        end
        if A.f > 0 and B.f > 0 then return nil end
    end
    if not (pa and pa.f > 0) and not (pb and pb.f > 0) then
        local p = terrain(from, to)
        if p and ga then p = Splice(c, ga, p, false, ceder) end
        if p and gb then p = Splice(c, gb, p, true, ceder) end
        return p
    end
    local head, tail, mid = nil, nil, nil
    local a2, b2 = from, to
    local both = pa and pa.f > 0 and pb and pb.f > 0
    if pa and pa.f > 0 then
        local pts, gp
        if both then
            local nodes = SearchSnap(pa.a, (pa.r * pa.a.wd + pa.col) * 16 + pa.f, nil, to.x, to.y, ceder)
            pts = nodes and Points(c, pa.a, nodes)
        else
            pts, gp = BestWay(c, pa, to.x, to.y, function(p) return terrain(p, to) end, ceder)
        end
        if pts then
            head = pts
            head[1] = { c = c, x = from.x, y = from.y, fl = true, z = head[1].z }
            a2, mid = head[#head], gp
        end
    end
    if pb and pb.f > 0 then
        local back, gp
        if both then
            local nodes = SearchSnap(pb.a, (pb.r * pb.a.wd + pb.col) * 16 + pb.f, nil, a2.x, a2.y, ceder)
            back = nodes and Points(c, pb.a, nodes)
        else
            back, gp = BestWay(c, pb, a2.x, a2.y, function(p) return terrain(a2, p) end, ceder, true)
        end
        if back then
            tail = {}
            for i = #back, 1, -1 do tail[#tail + 1] = back[i] end
            tail[#tail] = { c = c, x = to.x, y = to.y, fl = true, z = tail[#tail].z }
            b2, mid = tail[1], gp
        end
    end
    -- (batch 35) no ground way found between the building's way out and in: that stretch is a
    -- straight guess, marked as one (gapAfter: drawn dotted, "no known way" on the arrow), never a
    -- normal-looking piece of route
    if not mid or both then mid = terrain(a2, b2) or { Gap(a2), b2, failed = true } end
    -- (a way out of a building can land on ground still among its walls, a yard or a room the floors
    -- don't cover: the ground stretch from there is redone on the 2-yard grid too)
    if head and #mid >= 2 then
        local g = GroundPlace(c, a2)
        if g then mid = Splice(c, g, mid, false, ceder) end
    end
    if tail and #mid >= 2 then
        local g = GroundPlace(c, b2)
        if g then mid = Splice(c, g, mid, true, ceder) end
    end
    local out = {}
    if head then for i = 1, #head do out[#out + 1] = head[i] end else out[1] = from end
    -- (mid's first point is dropped below, as out's last point is the same spot: keep its mark)
    if mid[1] and mid[1].gapAfter then out[#out] = Gap(out[#out]) end
    for i = 2, #mid - 1 do out[#out + 1] = mid[i] end
    if tail then for i = 1, #tail do out[#out + 1] = tail[i] end else out[#out + 1] = to end
    -- (the ground end among walls: its last stretch on the 2-yard grid)
    if ga and not head then out = Splice(c, ga, out, false, ceder) end
    if gb and not tail then out = Splice(c, gb, out, true, ceder) end
    return out
end

----------------------------------------------------------------------
-- /omw floor: what the addon thinks (for checking in game), on/off
----------------------------------------------------------------------
function FL.Command(rest)
    local arg = strlower(strtrim(rest or ""))
    if arg == "below" then
        local m = ns.Nav.PlayerPos()
        if not (m and ns.db) then ns.Print("Can't read your map here.") return end
        ns.db.belowMaps = ns.db.belowMaps or {}
        ns.db.belowMaps[m] = not ns.db.belowMaps[m] or nil
        ns.Print(("%s is %s a level under the ground."):format(ns.MapName(m), ns.db.belowMaps[m] and "now marked as" or "no longer marked as"))
        me.x = nil                     -- guess again
        return
    end
    if arg == "ways" then
        local list = FL.lastWays
        if not list then ns.Print("No ways in or out weighed yet (they're weighed when a route leaves or enters a place with more than one).") return end
        for i, w in ipairs(list) do
            local p = w.pts[#w.pts]
            ns.Print(("%d. Way at %.0f, %.0f: %s, cost %.0f%s."):format(i, p.x, p.y,
                w.road and "main (a road near it)" or "side (no road near it)", w.cost,
                w.score ~= w.cost and (" (counted as %.0f)"):format(w.score) or ""))
        end
        return
    end
    if arg == "off" or arg == "on" then
        if ns.db then ns.db.floors = (arg == "on") end
        ns.Print("Building floors in routes: " .. (arg == "on" and "on" or "off (the ground grid only)") .. ". Applies to the next route.")
        return
    end
    local m, px, py = ns.Nav.PlayerPos()
    local c, x, y
    if m then c, x, y = ns.Nav.World(m, px, py) end
    if not (c and x and y) then ns.Print("Can't read your position here.") return end
    local a, r, col = At(c, x, y)
    if not a then
        -- (still where you are and which map: handy for reporting a building that's missing)
        ns.Print("No floor data here: the ground grid only.")
        ns.Print(("Map: %s (%s). Zone: %s / %s. Position: %.1f, %.1f (map %.1f, %.1f). Indoors: %s."):format(
            ns.MapName(m), tostring(m), GetZoneText and GetZoneText() or "?", GetSubZoneText and GetSubZoneText() or "?",
            x, y, (px or 0) * 100, (py or 0) * 100, tostring(IsIndoors and IsIndoors() or false)))
        ns.Print("Building Floors in Routes: " .. ((ns.db and ns.db.floors == false) and "Off" or "On") .. ".")
        return
    end
    local e = Cells(a)[r * a.wd + col]
    local list = {}
    for j = 1, e and #e or 0 do
        list[#list + 1] = ("%.1f%s%s%s"):format(e[j], e.door[j] and " door" or "", e.iso[j] and " (lift/portal place)" or "",
            e.map[j] and (" [" .. (ns.MapName(e.map[j]) or e.map[j]) .. "]") or "")
    end
    -- (batch 32: what NavKit follows now; the tracker keeps it up to date, so no guess of its own here)
    local p = me.p
    if not me.x or (me.x - x) ^ 2 + (me.y - y) ^ 2 > 15 * 15 then p = FL.Track(c, x, y, m, px, py) end
    local only = e and FL.NamedFloors(c, e)
    for j = 1, e and #e or 0 do
        local id = e.area and e.area[j]
        local kind, nm = Story(a, e.bk and e.bk[j])
        if kind then list[j] = list[j] .. (" <%s%s>"):format(kind, nm and (": " .. nm) or "") end
        if id or (only and only[j]) then list[j] = list[j] .. (" {%s%s}"):format(id or "", only and only[j] and "*" or "") end
    end
    local gkind, gname = Story(a, e and e.bg)
    ns.Print(("Area %s. Floors in this spot: %s. Ground here: %s%s. Your guess: %s. Indoors: %s.")
        :format(a.name or "?", #list > 0 and table.concat(list, ", ") or "none",
            (not e or e.free) and "yes" or "no",
            gkind and (" <inside: %s%s>"):format(gkind, gname and (", " .. gname) or "") or "",
            p and ("floor at %.1f"):format(p.z or 0) or "the ground", tostring(IsIndoors and IsIndoors() or false)))
    -- (batch 30: is the floor known, and does the game give a height here? On most Classic clients
    -- the third value is always 0; if it changes between floors, NavKit could use it)
    local okU, _, _, uz = pcall(UnitPosition, "player")
    if okU and uz ~= nil and issecretvalue and issecretvalue(uz) then uz = "hidden in combat" end
    ns.Print(("Floor known: %s. Game height reading: %s."):format(me.unknown and "no (take a step)" or "yes",
        okU and tostring(uz) or "none"))
    ns.Print(("Map: %s (%s), a level below another zone: %s. Zone: %s / %s / %s."):format(ns.MapName(m), tostring(m),
        IsSubMap(m, px, py) and "yes" or "no", GetZoneText and GetZoneText() or "?",
        GetSubZoneText and GetSubZoneText() or "?", GetMinimapZoneText and GetMinimapZoneText() or "?"))
    -- where you are in world yards, and the nearest lift landings the data has (for checking)
    local best, bd = nil, nil
    local idx = Index(c)
    local seen = {}
    for _, ar in ipairs(idx and idx[TileKey(x, y)] or {}) do
        if ar.lifts and not seen[ar] then
            seen[ar] = true
            local Lf = ar.lifts
            for i = 1, #Lf - 5, 6 do
                for _, o in ipairs({ { Lf[i], Lf[i + 1], Lf[i + 2], "bottom" }, { Lf[i + 3], Lf[i + 4], Lf[i + 5], "top" } }) do
                    local lx, ly = ar.n - (o[1] + 0.5) * RES, ar.w - (o[2] + 0.5) * RES
                    local d = sqrt((lx - x) ^ 2 + (ly - y) ^ 2)
                    if not bd or d < bd then best, bd = ("%s landing at %.0f, %.0f (height %s)"):format(o[4], lx, ly, o[3] and ("%.0f"):format(o[3]) or "ground"), d end
                end
            end
        end
    end
    ns.Print(("Position: %.1f, %.1f (map %.1f, %.1f). Nearest lift in the data: %s."):format(x, y, (px or 0) * 100, (py or 0) * 100,
        best and ("%s, %.0f yd away"):format(best, bd) or "none here"))
    ns.Print("Building Floors in Routes: " .. ((ns.db and ns.db.floors == false) and "Off" or "On") .. ".")
    ns.Print("/omw floor on | off  turns building floors in routes on or off. /omw floor below  marks the map you're on as under the ground (or unmarks it). /omw floor ways  shows how the last route chose its way in or out.")
end
