local ADDON, ns = ...

-- Where you are along a walking path (batch 45; approved 2026-12-17). The place on the line
-- only moves with you: each update looks a little ahead of and behind the last place, never at the
-- whole line. The nearest piece of the whole line could be a later one (the next flight of a
-- stairway, the other side of a switchback), and the distance left jumped.
-- All lengths are yards along the path, all times seconds.
local TR = ns.Terrain
local PR = {
    STEP = 1.5, SLACK = 2,          -- each update: up to STEP x the yards you moved + SLACK further on
    BACK = 15,                      -- how far back behind the furthest place reached it may go
    WINDOW = 45,                    -- cutting a corner: how far ahead a nearer piece is looked for
    CATCH_OFF = 5, CATCH_GAIN = 3,  -- ...only when you're this far off the line and it's this much nearer
    CATCH_T = 0.5,                  -- ...for this long
    CHECK_NEAR = 8,                 -- a checkpoint is passed only within this of it
    START_NEAR = 20,                -- a path that starts within this of you is begun at its start
    GAP_YD = 15,                    -- moved further than this between two updates: look that far on
    REJOIN_OFF = 6,                 -- back on the line somewhere else: within this of it
    LEVEL_GAP = 4,                  -- ...and not further than this above or below it
    OFF_IN = 10, OFF_OUT = 12,      -- off the line (in buildings and cities / outside)
    OFF_BIG = 40,                   -- far off it: the whole leg is worked out again
    HOLD = 1, HOLD_BIG = 0.5,       -- off the line for this long before anything is worked out again (was 2.5 and 1)
    WAIT = 1.5, WAIT_MAX = 3,       -- at least this long between two of those; doubled each time...
    WAIT_RESET = 3,                 -- ...until you've been on the line this long
    -- (batch 55) spirals: a zeppelin tower's ramp
    SP_BOX = 30,                    -- a spiral fits in a box this wide
    SP_TURN = 5.6,                  -- ...goes this far round (radians, about 320 degrees) or more
    SP_CLIMB = 8,                   -- ...and climbs or drops this much
    SP_MIDDLE = 1.5,                -- ...and never comes this close to its middle
    SP_OUT = 10,                    -- on it: up to this much further from its middle than the line
    SP_STEP = 1,                    -- the most it goes round in one update (radians)
}
ns.Progress = PR
local sqrt, abs, max, min = math.sqrt, math.abs, math.max, math.min
local atan2, pi = math.atan2 or math.atan, math.pi

-- length of the path up to each point
local function Arc(path)
    local A = path.arc
    if A and #A == #path then return A end
    A = { 0 }
    for i = 2, #path do
        A[i] = A[i - 1] + sqrt((path[i].x - path[i - 1].x) ^ 2 + (path[i].y - path[i - 1].y) ^ 2)
    end
    path.arc = A
    return A
end

-- The points you can't skip: the far end of a lift, a way in or out of a building, cave or city
-- (where the path gets on or off a floor), the top of stairs or a ramp, and the end of a gap.
-- A list of point indexes.
local STAIR, FLAT, CLIMBED, SCRAP = 0.3, 0.15, 3, 10
local function Checkpoints(path)
    if path.checks and path.checks.n == #path then return path.checks end
    local out, A = { n = #path }, Arc(path)
    -- on a floor or not, point by point; a stretch under SCRAP yards of either is a hole in the floor
    -- data, not a way in or out
    local on, i = {}, 1
    while i <= #path do
        local f, j = path[i].fl and true or false, i
        while path[j + 1] and (path[j + 1].fl and true or false) == f do j = j + 1 end
        if i > 1 and j < #path and A[j] - A[i] < SCRAP then f = on[i - 1] end
        for q = i, j do on[q] = f end
        i = j + 1
    end
    local climb = 0
    for i = 2, #path - 1 do
        local a, b, c = path[i - 1], path[i], path[i + 1]
        local d1, d2 = A[i] - A[i - 1], A[i + 1] - A[i]
        local hit = a.gapAfter
        if on[i - 1] ~= on[i] then hit = true end
        if a.fl and b.fl and a.z and b.z then
            local dz = b.z - a.z
            if abs(dz) > 6 + d1 then hit, climb = true, 0                    -- (too steep to walk: a lift)
            elseif abs(dz) > STAIR * d1 then climb = climb + dz
            else climb = 0 end
            if abs(climb) >= CLIMBED and c.z and abs(c.z - b.z) < FLAT * d2 then hit, climb = true, 0 end
        else
            climb = 0
        end
        if hit then out[#out + 1] = i end
    end
    path.checks = out
    return out
end
PR.Checkpoints = Checkpoints

-- (batch 55) Spirals. A zeppelin tower's ramp goes round and round in a small space: the line's laps
-- lie on top of each other, and on the Orgrimmar tower the line is a loop about 8 yards wide on a
-- ramp about 17 wide. Running up it you're a few yards off the line, the nearest piece of it was
-- often a corner or another lap, and the distance left stalled, caught up or jumped a lap. On a
-- spiral your place goes by how far round its middle you've gone, counting the laps.
local function Wrap(a) return (a + pi) % (2 * pi) - pi end
local function Fit(path, i, j)
    local a, b = i, j
    local cx, cy, R
    for pass = 1, 3 do
        -- its middle: first the middle x and y of its points (the way to it and away are few),
        -- then the middle of the box round what's left
        if pass == 1 then
            local xs, ys = {}, {}
            for k = a, b do xs[#xs + 1], ys[#ys + 1] = path[k].x, path[k].y end
            table.sort(xs) table.sort(ys)
            cx, cy = xs[math.ceil(#xs / 2)], ys[math.ceil(#ys / 2)]
        else
            local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
            for k = a, b do
                local p = path[k]
                x0, x1, y0, y1 = min(x0, p.x), max(x1, p.x), min(y0, p.y), max(y1, p.y)
            end
            cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
        end
        R = {}
        for k = a, b do R[k] = sqrt((path[k].x - cx) ^ 2 + (path[k].y - cy) ^ 2) end
        local s = {}
        for k = a, b do s[#s + 1] = R[k] end
        table.sort(s)
        -- its laps: the longest run of points about as far from the middle as most are (the way to
        -- it and away, and a stair across its middle like the Undercity tower's, are not)
        local mid = s[math.ceil(#s / 2)]
        local lo, hi = 0.5 * mid, 1.6 * mid + 1
        local ba, bb, k = nil, nil, a
        while k <= b do
            if R[k] >= lo and R[k] <= hi then
                local e = k
                while e < b and R[e + 1] >= lo and R[e + 1] <= hi do e = e + 1 end
                if not ba or e - k > bb - ba then ba, bb = k, e end
                k = e + 1
            else
                k = k + 1
            end
        end
        if not ba or bb - ba < 4 then return nil end
        a, b = ba, bb
    end
    local za, zb = path[a].z, path[b].z
    if not (za and zb and abs(zb - za) >= PR.SP_CLIMB) then return nil end
    local ang, sweep, rmax = { [a] = atan2(path[a].y - cy, path[a].x - cx) }, 0, 0
    for k = a, b do
        if R[k] < PR.SP_MIDDLE then return nil end
        rmax = max(rmax, R[k])
        if k > a then
            local d = Wrap(atan2(path[k].y - cy, path[k].x - cx) - ang[k - 1])
            ang[k] = ang[k - 1] + d
            sweep = sweep + d
        end
    end
    if abs(sweep) < PR.SP_TURN then return nil end
    local dir = sweep > 0 and 1 or -1
    for k = a + 1, b do                                     -- (only ever on round)
        if (ang[k] - ang[k - 1]) * dir < 0 then ang[k] = ang[k - 1] end
    end
    return { i = a, j = b, cx = cx, cy = cy, r = rmax, dir = dir, ang = ang }
end
local function Spirals(path)
    if path.spirals and path.spirals.n == #path then return path.spirals end
    local out, i = { n = #path }, 1
    while i < #path - 4 do
        local x0, x1, y0, y1 = path[i].x, path[i].x, path[i].y, path[i].y
        local j = i
        while path[j + 1] do
            local q = path[j + 1]
            local nx0, nx1, ny0, ny1 = min(x0, q.x), max(x1, q.x), min(y0, q.y), max(y1, q.y)
            if nx1 - nx0 > PR.SP_BOX or ny1 - ny0 > PR.SP_BOX or path[j].gapAfter then break end
            x0, x1, y0, y1, j = nx0, nx1, ny0, ny1, j + 1
        end
        local sp = j - i >= 4 and Fit(path, i, j)
        if sp then out[#out + 1] = sp i = sp.j else i = i + 1 end
    end
    path.spirals = out
    return out
end
PR.Spirals = Spirals
-- length along the path at angle g on spiral sp, and the angle at length s
local function SpArc(path, sp, g)
    local A, G = Arc(path), sp.ang
    if (g - G[sp.i]) * sp.dir <= 0 then return A[sp.i], sp.i end
    for k = sp.i, sp.j - 1 do
        if (g - G[k + 1]) * sp.dir <= 0 then
            local span = G[k + 1] - G[k]
            local t = span ~= 0 and (g - G[k]) / span or 1
            return A[k] + (A[k + 1] - A[k]) * t, k
        end
    end
    return A[sp.j], sp.j - 1
end
local function SpAng(path, sp, s)
    local A, G = Arc(path), sp.ang
    if s <= A[sp.i] then return G[sp.i] end
    for k = sp.i, sp.j - 1 do
        if s <= A[k + 1] then
            local len = A[k + 1] - A[k]
            return G[k] + (G[k + 1] - G[k]) * (len > 0 and (s - A[k]) / len or 1)
        end
    end
    return G[sp.j]
end
local function OnSpiral(sp, pos)
    return (pos.x - sp.cx) ^ 2 + (pos.y - sp.cy) ^ 2 <= (sp.r + PR.SP_OUT) ^ 2
end
-- your place on spiral k: round by the angle you've gone since the last update
local function SpiralStep(path, m, k, pos)
    local sp, A = Spirals(path)[k], Arc(path)
    local dx, dy = pos.x - sp.cx, pos.y - sp.cy
    if dx * dx + dy * dy >= PR.SP_MIDDLE ^ 2 then
        local d = Wrap(atan2(dy, dx) - m.ang)
        m.ang = m.ang + max(-PR.SP_STEP, min(PR.SP_STEP, d))
    end
    local s, i = SpArc(path, sp, m.ang)
    m.ang = SpAng(path, sp, s)
    local a, b = path[i], path[i + 1]
    local len = A[i + 1] - A[i]
    local t = len > 0 and (s - A[i]) / len or 0
    m.s, m.i = s, i
    m.off = sqrt((pos.x - a.x - (b.x - a.x) * t) ^ 2 + (pos.y - a.y - (b.y - a.y) * t) ^ 2)
    m.catch, m.stuck = nil, nil
    for _, c in ipairs(Checkpoints(path)) do
        if A[c] <= s + 0.01 and A[c] > (m.seen or 0) then m.seen = A[c] end
    end
    if s >= A[sp.j] - 0.01 then m.sp, m.spEnd = nil, A[sp.j]          -- (at the top, or the bottom
    elseif s <= A[sp.i] + 0.01 and sp.i > 1 then m.sp = nil end        -- going back down: off it)
end
-- the next spiral further on than s that you haven't been round (its start; nil: none)
local function NextSpiral(path, s, m)
    local A = Arc(path)
    for k, sp in ipairs(Spirals(path)) do
        if A[sp.j] > s + 0.5 and A[sp.j] > (m.spEnd or 0) then return k, sp end
    end
end

-- How much further away piece i counts because it's on another level than you (the rules of TR.Ahead)
local function LevelCost(path, L, i, z, upFar)
    if L and L.lo[i] and L.lo[i + 1] then
        local gap = max(min(L.lo[i], L.lo[i + 1]) - z, z - max(L.hi[i], L.hi[i + 1]))
        if gap > 6 then return 60 elseif gap > 3 then return (gap - 3) * 10 end
    elseif not z and upFar and upFar(path[i]) and upFar(path[i + 1]) then
        return 60
    end
    return 0
end

-- the nearest place on the path between lengths lo and hi: its length, distance, piece, score.
-- `lean`: yards a place counts further away per yard along the path from `from`.
local function Nearest(path, pos, lo, hi, z, upFar, lean, from)
    local A, L = Arc(path), z and TR.Levels(path)
    local bs, bd, bi, best
    for i = 1, #path - 1 do
        if A[i] > hi then break end
        if A[i + 1] >= lo then
            local a, b = path[i], path[i + 1]
            local len = A[i + 1] - A[i]
            local t = 0
            if len > 0 then
                t = ((pos.x - a.x) * (b.x - a.x) + (pos.y - a.y) * (b.y - a.y)) / (len * len)
                t = max(max(0, (lo - A[i]) / len), min(min(1, (hi - A[i]) / len), t))
            end
            local s = A[i] + len * t
            local d = sqrt((pos.x - a.x - (b.x - a.x) * t) ^ 2 + (pos.y - a.y - (b.y - a.y) * t) ^ 2)
            local score = d + LevelCost(path, L, i, z, upFar) + (lean and abs(s - from) * lean or 0)
            if not best or score < best then bs, bd, bi, best = s, d, i, score end
        end
    end
    return bs, bd, bi, best
end

-- the furthest length you may skip to from length s: up to the next checkpoint you're not at
-- (m.seen: the last one you were at)
local function Limit(path, s)
    local A = Arc(path)
    local seen = path.mark and path.mark.seen or 0
    for _, i in ipairs(Checkpoints(path)) do
        if A[i] > s + 0.5 and A[i] > seen then return A[i] end
    end
    return A[#path]
end
-- notes the checkpoints you're at, in their order
local function Touch(path, pos, z, upFar)
    local A, m = Arc(path), path.mark
    for _, i in ipairs(Checkpoints(path)) do
        if A[i] > max(m.s, m.seen or 0) then
            local p = path[i]
            if A[i] > m.s + PR.WINDOW or (pos.x - p.x) ^ 2 + (pos.y - p.y) ^ 2 > PR.CHECK_NEAR ^ 2 then return end
            if z and p.z and abs(p.z - z) > PR.LEVEL_GAP or not z and upFar and upFar(p) then return end
            m.seen = A[i]
        end
    end
end

-- Moves your place on the path to where you are now (pos {x, y}; z: your floor's height, nil on the
-- ground or not known; upFar as in TR.Ahead) and returns what TR.Ahead does: the point `look` yards
-- further on (x, y), the yards left, how far off the line you are and the next point's index.
function PR.Update(path, pos, look, z, upFar, now)
    local A = Arc(path)
    local total = A[#path]
    local m = path.mark
    if not m then
        m = { hi = 0 }
        path.mark = m
        local near = (pos.x - path[1].x) ^ 2 + (pos.y - path[1].y) ^ 2 <= PR.START_NEAR ^ 2
        if near then
            m.s, m.off, m.i = Nearest(path, pos, 0, PR.START_NEAR, z, upFar)
        else
            local _, _, left, off, nx = TR.Ahead(path, pos, 0, nil, z, upFar)
            m.s, m.off, m.i = total - left, off, nx - 1
        end
        m.hi = m.s
    elseif m.sp and Spirals(path)[m.sp] and OnSpiral(Spirals(path)[m.sp], pos) then
        if not (m.x == pos.x and m.y == pos.y) then SpiralStep(path, m, m.sp, pos) end
    elseif not (m.x == pos.x and m.y == pos.y and m.z == z and m.t == now) then
        m.sp = nil
        local moved = sqrt((pos.x - m.x) ^ 2 + (pos.y - m.y) ^ 2)
        local reach = moved * PR.STEP + PR.SLACK
        local lo, hi = max(m.hi - PR.BACK, m.s - reach, 0), min(total, m.s + reach)
        if moved > PR.GAP_YD then hi = min(total, max(hi, Limit(path, m.s))) hi = min(hi, m.s + reach + PR.WINDOW) end
        lo = min(lo, m.s)
        -- (batch 55) a spiral's laps are only reached by going round it, and once you're at its top
        -- (or past it) its laps are behind you
        local nk, nsp = NextSpiral(path, m.s, m)
        local cap = nsp and A[nsp.i] + PR.SLACK >= m.s and A[nsp.i] + PR.SLACK or total
        if m.spEnd then lo = max(lo, min(m.spEnd, m.s)) end
        hi = max(min(hi, cap), lo)
        Touch(path, pos, z, upFar)
        local score
        m.s, m.off, m.i, score = Nearest(path, pos, lo, hi, z, upFar, moved > PR.GAP_YD and 0.02 or nil, m.s)
        -- a corner cut: a piece further on is clearly nearer, and no checkpoint is in between
        if m.off > PR.CATCH_OFF then
            local far = min(m.s + PR.WINDOW, Limit(path, m.s), max(cap, m.s))
            local s, d, i, sc = Nearest(path, pos, m.s, far, z, upFar)
            if s and sc < score - PR.CATCH_GAIN then
                m.catch = m.catch or now
                if now - m.catch >= PR.CATCH_T then m.s, m.off, m.i, m.catch = s, d, i, nil end
            else
                m.catch = nil
            end
            -- held up: the line runs nearer you past a checkpoint you never came to
            local _, _, _, best = Nearest(path, pos, m.s, total, z, upFar)
            m.stuck = best and best < score - PR.CATCH_GAIN and (m.stuck or now) or nil
        else
            m.catch, m.stuck = nil, nil
        end
        -- (batch 55) at a spiral's start and on it: from now on by how far round you go
        if nsp and m.s >= A[nsp.i] - 1 and OnSpiral(nsp, pos) then
            m.sp, m.ang = nk, SpAng(path, nsp, max(m.s, A[nsp.i]))
            SpiralStep(path, m, nk, pos)
        end
    end
    if m.s > m.hi then m.hi = m.s end
    m.x, m.y, m.z, m.t = pos.x, pos.y, z, now
    local at = min(total, m.s + (look or 0))
    local k = m.i
    while k < #path - 1 and A[k + 1] < at do k = k + 1 end
    local a, b, len = path[k], path[k + 1], A[k + 1] - A[k]
    local t = len > 0 and max(0, min(1, (at - A[k]) / len)) or 1
    return a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, total - m.s, m.off, m.i + 1
end

-- the height of a Collision Routes line at your place on it (nil: another line, or not known)
function PR.Height(path)
    local m, A = path.mark, Arc(path)
    local a, b = m and path[m.i], m and path[m.i + 1]
    if not (a and b and a.wg and b.wg and a.z and b.z) or a.gapAfter then return nil end
    local len = A[m.i + 1] - A[m.i]
    return a.z + (b.z - a.z) * (len > 0 and (m.s - A[m.i]) / len or 1)
end

-- Off the line: are you back on it somewhere else (a shortcut that meets it further on, or you
-- turned round and walk back along it)? Then that's your place, and nothing is worked out again.
-- Further on only up to the next checkpoint, or past it on a level known to be yours.
-- `strict` (your floor guess just changed): only a piece known to be on your level.
function PR.Rejoin(path, pos, z, upFar, strict)
    local m = path.mark
    if not m then return false end
    -- (batch 55) going round a spiral: that's where you are, whatever the floor guess says
    local sp = m.sp and Spirals(path)[m.sp]
    if sp and OnSpiral(sp, pos) then return true end
    local A, total = Arc(path), Arc(path)[#path]
    local stop = Limit(path, m.s)
    local L = z and TR.Levels(path)
    local s, d, i, sc = Nearest(path, pos, m.s, stop, z, upFar, 0.02, m.s)
    if not (s and sc - abs(s - m.s) * 0.02 <= PR.REJOIN_OFF) then s = nil end
    if not s and L and stop < total then
        local q, qd, qi = Nearest(path, pos, stop, total, z, upFar, 0.02, stop)
        if q and qd <= PR.REJOIN_OFF and path[qi].fl and path[qi + 1].fl
            and max(min(L.lo[qi], L.lo[qi + 1]) - z, z - max(L.hi[qi], L.hi[qi + 1])) <= PR.LEVEL_GAP then
            s, d, i = q, qd, qi
        end
    end
    if not s then
        local q, qd, qi, qs = Nearest(path, pos, 0, m.s, z, upFar, 0.02, m.s)
        if q and qs - abs(q - m.s) * 0.02 <= PR.REJOIN_OFF then s, d, i = q, qd, qi end
    end
    if not s then return false end
    if strict then
        if L then
            if not (L.lo[i] and L.lo[i + 1]) or max(min(L.lo[i], L.lo[i + 1]) - z, z - max(L.hi[i], L.hi[i + 1])) > PR.LEVEL_GAP then return false end
        elseif path[i].fl and path[i + 1].fl then
            return false
        end
    end
    m.s, m.off, m.i, m.hi, m.catch, m.seen, m.stuck = s, d, i, s, nil, nil, nil
    return true
end

-- The next checkpoint (point index) at least `ahead` yards further on, or nil: only the way there is
-- worked out again when you've drifted a little.
function PR.NextCheck(path, ahead)
    local m = path.mark
    if not m then return nil end
    local A = Arc(path)
    for _, i in ipairs(Checkpoints(path)) do
        if A[i] >= m.s + ahead and path[i + 1] then return i end
    end
end

-- (batch 55) Going round a spiral: its middle, how far from it you can be on it, and the line's
-- height at your place (the floor tracker keeps to the lap you're on by it). Nil: not on one.
function PR.SpiralHint(path)
    local m = path and path.mark
    local sp = m and m.sp and Spirals(path)[m.sp]
    if not sp then return nil end
    local A, a, b = Arc(path), path[m.i], path[m.i + 1]
    local z
    if a and b and a.z and b.z then
        local len = A[m.i + 1] - A[m.i]
        z = a.z + (b.z - a.z) * (len > 0 and (m.s - A[m.i]) / len or 0)
    else
        z = a and a.z or b and b.z
    end
    if not z then return nil end
    return sp.cx, sp.cy, sp.r + PR.SP_OUT, z
end
