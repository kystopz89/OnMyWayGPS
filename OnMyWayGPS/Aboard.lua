-- OnMyWay GPS: on board a boat or zeppelin (batch 52).
--
-- A boat or zeppelin ride starts only when you're on board: your place follows the ride's line, in its
-- direction, clearly faster than your own feet. Until then the walk to the dock or platform stays your
-- leg. On board the ride is pinned: the line starts at the deck, and walking about the deck doesn't
-- move it. The deck is followed along the line by its own speed (read while you stand still, and worked
-- out from your own speed while you walk), so leaving the ship shows as falling behind it.
--
-- You're off the ship when:
--   1. you're in the air longer than a jump on the deck can last (the game gives no height on this
--      client, so the time in the air says how far down you went: HEIGHT yards under the deck),
--   2. you swim,
--   3. you're further from the deck than the ship's size allows (WANDER, by kind) for LEAVE_HOLD.
-- The ship has docked when the deck stops moving along the line near the stop's end, or you leave it
-- there toward the exit once it's nearly still. The expected arrival time (the ride's seconds by the
-- share of the line left) is the backup. Every limit is in the table at the top.
-- (batch 59) A loading screen (the jump across the sea): the ship flies on while the screen loads, so
-- afterwards the deck is looked for along the whole rest of the line, and for SETTLE seconds a fall or
-- being off to the side doesn't count (the game often drops you onto the deck as the world appears).
-- Nowhere near the line LOAD_GIVEUP seconds after it: off.
local ADDON, ns = ...
local AB = {}
ns.Aboard = AB

local sqrt, abs, min, max = math.sqrt, math.abs, math.min, math.max

-- how far from the deck you can be on board (yards along the line, and to its side), by kind
AB.WANDER = { zeppelin = { along = 35, side = 20 }, boat = { along = 55, side = 25 } }
AB.HEIGHT = 5                     -- yards under the deck before you count as off it (from the time in the air)
AB.JUMP_V, AB.GRAVITY = 7.96, 19.29   -- a jump's speed up (yards/s) and the fall's pull (yards/s/s)
AB.AIR_SLACK = 0.1                -- seconds on top (readings come 20 a second, frame times vary)
AB.LEAVE_HOLD = 1                 -- seconds further off than WANDER before you count as off
AB.DT = 0.25                      -- seconds between two readings while not on board yet
AB.V_SMOOTH = 0.5                 -- seconds the deck's speed is smoothed over (for "it has stopped")
AB.BOARD_FAST = 2                 -- yards/s faster than your own speed along the line: carried
AB.BOARD_LOOKS = 3                -- readings in a row (DT apart) for "on board"
AB.VMAX = 45                      -- a faster reading is a jump of position, not the ship
AB.JUMP_YD = 150                  -- moved further than this between readings: a loading screen
AB.REST_NEAR = 60                 -- yards along the line from its stop: on the ship while it's docked
AB.KEEP = 90                      -- seconds without a position (a loading screen) still on board
AB.DOCK_NEAR = 60                 -- yards of line left: "near its stop"
AB.DOCK_SLOW, AB.DOCK_HOLD = 1, 1 -- the deck under this speed (yards/s) for this long there: docked
AB.EXIT_NEAR, AB.EXIT_SLOW = 6, 2 -- near its stop, the deck under EXIT_SLOW yd/s, and walking within EXIT_NEAR
                                  -- of the stop's spot: off, toward the exit
AB.DOCK_LATE, AB.DOCK_FAR, AB.LATE_SLOW = 20, 60, 1   -- backup: this long past the expected arrival, this close
                                  -- and slower than LATE_SLOW: docked
AB.SETTLE = 2                     -- seconds after a loading screen a fall or being off to the side doesn't count
AB.LOAD_GIVEUP = 5                -- seconds after a loading screen still nowhere near the line: off
AB.LOST_LATE = 90                 -- this long past it and nowhere near: off the ship
-- (batch 63) ship times learned from your rides
AB.LEFT_NEAR = 40                 -- on board within this many yards of its stop: it has just left (a departure)
AB.LEFT_LAG = 6                   -- seconds back to its leaving, at most
AB.DOCK_LAG = 1.5                 -- seconds from its stopping to "docked" (DOCK_HOLD and the speed's smoothing)
AB.SAME_PHASE = 30                -- seconds off the times known: the ships were started again (a server restart)
AB.DRIFT, AB.DRIFT_TIMED = 0.012, 0.002   -- and this share of the time since, before / after the loop is timed
AB.PAIR_LOOPS = 4                    -- (batch S) loops between two different events that time the loop
AB.PERIOD_OK = 0.05               -- a loop time learned may differ from the client data's by this share
AB.MARGIN = 5                     -- seconds before it leaves you need to be at the stop to catch it
AB.HOLD = 30                      -- (batch B) seconds past its learned leaving that the one there now is kept,
                                  -- while you're on it or on its platform ("Leaving now"): the learned
                                  -- time can be a few seconds early
AB.STILL_KEEP = 60                -- (batch B) seconds a "still docked, you on it" reading counts when it leaves

-- seconds in the air before you're more than HEIGHT under where you jumped (a jump goes up first)
function AB.AirLimit(h)
    h = h or AB.HEIGHT
    local g, v = AB.GRAVITY, AB.JUMP_V
    local up = v / g
    local apex = v * v / (2 * g)
    return up + sqrt(2 * (apex + h) / g) + AB.AIR_SLACK
end

-- yards along the line at each of its points (the step across a ship's jump counts 0)
local function Arc(line)
    if line.arc then return line.arc end
    local A, s = { 0 }, 0
    for k = 2, #line do
        local a, b = line[k - 1], line[k]
        if a.c == b.c and not a.jump then s = s + sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2) end
        A[k] = s
    end
    line.arc = A
    return A
end
AB.Arc = Arc

-- your place by the line on continent c: { k, t, d (yards to the side), a (yards along), ux, uy (its
-- way) }. With `near` (yards along) a piece far from it only wins when clearly nearer; with `from`
-- (yards along), pieces that end before it don't count.
-- (At the line's two ends, and on both sides of a jump, the line goes on straight for up to END_EXT
-- yards: the line ends where the ship's middle stops, and you may stand ahead of it on the deck.)
local END_EXT = 60
local function Place(line, c, x, y, near, from)
    local A = Arc(line)
    local bk, bt, bd, be
    for k = 1, #line - 1 do
        local a, b = line[k], line[k + 1]
        if a.c == c and b.c == c and not a.jump and not (from and A[k + 1] < from) then
            local vx, vy = b.x - a.x, b.y - a.y
            local l2 = vx * vx + vy * vy
            if l2 > 0 then
                local ext = END_EXT / sqrt(l2)
                local lo = (k == 1 or line[k - 1].jump) and -ext or 0
                local hi = (k == #line - 1 or b.jump) and 1 + ext or 1
                local t = max(lo, min(hi, ((x - a.x) * vx + (y - a.y) * vy) / l2))
                local d = (x - a.x - vx * t) ^ 2 + (y - a.y - vy * t) ^ 2
                local e = d
                if near then
                    local far = abs(A[k] + (A[k + 1] - A[k]) * t - near) - 200
                    if far > 0 then e = d + far * far end
                end
                if not be or e < be then bk, bt, bd, be = k, t, d, e end
            end
        end
    end
    if not bk then return nil end
    local a, b = line[bk], line[bk + 1]
    local len = sqrt((b.x - a.x) ^ 2 + (b.y - a.y) ^ 2)
    return { k = bk, t = bt, d = sqrt(bd), a = A[bk] + (A[bk + 1] - A[bk]) * bt,
        ux = (b.x - a.x) / len, uy = (b.y - a.y) / len }
end
AB.Place = Place

-- the spot `s` yards along the line: x, y, c and the piece it's on
function AB.Spot(line, s)
    local A = Arc(line)
    for k = 1, #line - 1 do
        local a, b = line[k], line[k + 1]
        if s <= A[k + 1] and a.c == b.c and not a.jump then
            local len = A[k + 1] - A[k]
            local t = len > 0 and max(0, min(1, (s - A[k]) / len)) or 0
            return a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.c, k
        end
    end
    local q = line[#line]
    return q.x, q.y, q.c, #line - 1
end

local function Ship(s) return s and (s.ride == "boat" or s.ride == "zeppelin") and s.line and #s.line >= 2 end

-- Not on board yet: is your place following the line of ride s? Call it each update; true once sure
-- (the ride is then pinned: AB.pin).
function AB.Board(s, c, x, y, own, now)
    if not (Ship(s) and c) then AB.cand = nil return false end
    local W = AB.WANDER[s.ride]
    local q = AB.cand
    if not q or q.s ~= s or q.c ~= c then
        AB.cand = { s = s, c = c, x = x, y = y, t = now, hits = 0 }
        return false
    end
    local dt = now - q.t
    if dt < AB.DT then return false end
    local dx, dy = x - q.x, y - q.y
    q.x, q.y, q.t = x, y, now
    local P = dt <= 2 and Place(s.line, c, x, y) or nil
    local along = P and (dx * P.ux + dy * P.uy) / dt
    if P and P.d <= W.side and along >= (own or 0) + AB.BOARD_FAST and along <= AB.VMAX then
        q.hits = q.hits + 1
    else
        q.hits = 0
        -- (not carried: the ship is still at its stop, and this is where you are along it, for RideMark.lua)
        q.rest = P and P.d <= W.side and P.a <= AB.REST_NEAR and P.a or nil
    end
    if q.hits < AB.BOARD_LOOKS then return false end
    AB.cand = nil
    local L = Arc(s.line)[#s.line]
    AB.pin = { s = s, c = c, x = x, y = y, t = now, seen = now, sd = P.a, pa = P.a, k = P.k, off = 0, rest = q.rest, v = along, L = L, since = now,
        eta = s.sail and L > 0 and now + s.sail * max(0, L - P.a) / L or nil, loads = {} }
    -- (batch 63) it left its stop just before: from standing still to this speed over P.a yards
    -- (speeding up evenly, that took 2 * P.a / speed seconds)
    -- (batch B) and not before you were last seen on it while it stood still (AB.Still): that nudges
    -- the learned time later when it left late
    if P.a <= AB.LEFT_NEAR then
        local at = now - min(AB.LEFT_LAG, 2 * P.a / max(2, along))
        local st = AB.still
        if st and st.s == s and st.t > at and now - st.t <= AB.STILL_KEEP then at = st.t end
        AB.Learn(s, "d", s.shipFrom, at)
        AB.pin.dep = at                  -- (batch F: when it left, for the ride's length)
    end
    AB.still = nil
    return true
end

-- The pinned ride s, each update. c is nil while there is no position (a loading screen).
-- Returns "aboard", "docked" (with why: "stopped", "exit", "late") or "off" (with why: "fall", "swim",
-- "wander", "late", "lost", and whether it was near the stop's end). `stop` = { c, x, y }: the stop's spot.
function AB.Update(s, c, x, y, now, own, falling, swimming, stop)
    local p = AB.pin
    if not (p and p.s == s) then return nil end
    local W = AB.WANDER[s.ride] or AB.WANDER.boat
    if not c then
        if now - p.seen > AB.KEEP then return AB.Off("lost", false) end
        p.t, p.pa, p.air = now, nil, nil
        return "aboard"
    end
    local function nearEnd(P)
        if P then return p.L - P.a <= AB.DOCK_NEAR end
        local q = s.line[#s.line]
        return q.c == c and (q.x - x) ^ 2 + (q.y - y) ^ 2 <= AB.DOCK_NEAR * AB.DOCK_NEAR
    end
    local dx, dy = x - p.x, y - p.y
    local gap = c ~= p.c or dx * dx + dy * dy > AB.JUMP_YD * AB.JUMP_YD or now - p.seen > 1
    if gap or p.lost then
        -- (after a loading screen, the ship's jump across the sea: it flew on while the screen loaded, so
        -- the deck is looked for along the whole rest of the line; it's where you are now, less where you
        -- stood on it)
        if gap then
            p.loads[#p.loads + 1] = { secs = now - p.seen, found = false }
            p.lost = p.lost or now
        end
        local P = Place(s.line, c, x, y, nil, p.sd - W.along)
        if P and P.d <= W.side then
            local A, k = Arc(s.line), P.k
            while k > 1 and s.line[k - 1].c == c and not s.line[k - 1].jump do k = k - 1 end
            local off = max(-W.along, min(W.along, p.off or 0))
            p.sd, p.air, p.out, p.slow, p.lost = max(A[k] + 0.01, P.a - off), nil, nil, nil, nil
            p.c, p.x, p.y, p.t, p.seen, p.pa, p.k, p.load = c, x, y, now, now, P.a, P.k, now
            local l = p.loads[#p.loads]
            if l then l.found = true end
            return "aboard"
        end
        p.c, p.x, p.y, p.t, p.seen = c, x, y, now, now
        if now - p.lost > AB.LOAD_GIVEUP then return AB.Off("lost", nearEnd(P)) end
        return "aboard"
    end
    -- (just after a loading screen: a fall onto the deck, or a deck not quite where the line says)
    local settling = p.load and now - p.load < AB.SETTLE
    if settling then p.air, p.out = nil, nil end
    -- (1) the height: longer in the air than a jump on the deck lasts (not just after a loading screen)
    if falling and not settling then
        p.air = p.air or now
        if now - p.air > AB.AirLimit() then return AB.Off("fall", nearEnd(Place(s.line, c, x, y, p.sd))) end
    else
        p.air = nil
    end
    -- (2) in the water
    if swimming then return AB.Off("swim", nearEnd(Place(s.line, c, x, y, p.sd))) end
    -- The deck's move along the line since the last update (20 a second, so a start or stop of your
    -- own falls between two of them): standing still, all of your move along the line is the deck's;
    -- walking, the deck's speed is the one that leaves your own speed for the rest of your move (of its
    -- two answers, the nearer to the deck's last speed); in the air, it goes on at its last speed.
    own = own or 0
    local dt = now - p.t
    if dt < 0.02 then return "aboard" end
    local P = Place(s.line, c, x, y, p.sd)
    local v = p.v
    -- (your own move along the line over the ground, smoothed: for the check under (3))
    if P then
        local ga = (dx * P.ux + dy * P.uy) / dt
        p.gs = (p.gs or ga) + (ga - (p.gs or ga)) * min(1, dt / AB.V_SMOOTH)
    end
    if P and not p.air and not falling then
        if own < 0.5 then
            local da = P.a - (p.pa or P.a)
            p.sd = p.sd + da
            v = da / dt
        else
            local gx, gy = dx / dt, dy / dt
            local ga = gx * P.ux + gy * P.uy
            v = ga
            local disc = ga * ga - (gx * gx + gy * gy) + own * own
            if gx * gx + gy * gy < 0.25 then
                -- (batch 59) walking yet not moving over the ground: against a rail on a deck that has
                -- stopped (a deck carrying you back at just your speed lasts a moment at most)
                v = 0
            elseif disc >= 0 then
                local r = sqrt(disc)
                v = abs(ga - r - p.v) <= abs(ga + r - p.v) and ga - r or ga + r
            end
            v = max(0, min(AB.VMAX, v))
            p.sd = p.sd + v * dt
        end
    else
        p.sd = p.sd + p.v * dt
    end
    p.sd = min(p.L + W.along, p.sd)
    p.v = max(0, min(AB.VMAX, p.v + (max(0, min(AB.VMAX, v)) - p.v) * min(1, dt / AB.V_SMOOTH)))
    if P then p.off, p.pa, p.k = P.a - p.sd, P.a, P.k end
    p.c, p.x, p.y, p.t, p.seen = c, x, y, now, now
    local near = p.L - p.sd <= AB.DOCK_NEAR
    -- docked: the deck has stopped near the end of the line
    if near and p.v <= AB.DOCK_SLOW then
        p.slow = p.slow or now
        if now - p.slow >= AB.DOCK_HOLD then return AB.Docked("stopped", now) end
    else
        p.slow = nil
    end
    -- off toward the exit: walking, near the end, at the stop's spot (a zeppelin's platform)
    if near and own >= 0.5 and p.v <= AB.EXIT_SLOW and stop and stop.c == c and s.ride == "zeppelin"
        and (stop.x - x) ^ 2 + (stop.y - y) ^ 2 <= AB.EXIT_NEAR * AB.EXIT_NEAR then
        return AB.Docked("exit", now)
    end
    -- (3) further from the deck than the ship's size allows
    if not P or P.d > W.side or abs(P.a - p.sd) > W.along then
        -- (but still carried along the line, clearly faster than your own feet: it's the deck's place
        -- that is off, not you, e.g. the game told a speed of your own while you stood. Start it again here.)
        if P and P.d <= W.side and not falling and (p.gs or 0) >= own + AB.BOARD_FAST then
            p.sd, p.off, p.v, p.out, p.rest = P.a, 0, p.gs, nil, nil
            p.fixes = (p.fixes or 0) + 1
            return "aboard"
        end
        p.out = not settling and (p.out or now) or nil
        if p.out and now - p.out >= AB.LEAVE_HOLD then return AB.Off("wander", nearEnd(P) or near) end
    else
        p.out = nil
    end
    -- the backup: the expected arrival time
    if p.eta and now > p.eta + AB.DOCK_LATE then
        local q = s.line[#s.line]
        if q.c == c and p.v <= AB.LATE_SLOW and (q.x - x) ^ 2 + (q.y - y) ^ 2 <= AB.DOCK_FAR * AB.DOCK_FAR then
            return AB.Docked("late", now)
        end
        if now > p.eta + AB.LOST_LATE then return AB.Off("late", false) end
    end
    return "aboard"
end

-- how the last ride ended, for /omw ride
local function Ended(why, near, now)
    local p = AB.pin
    AB.last = { why = why, near = near and true or false, t = now or (p and p.t), s = p and p.s,
        since = p and p.since, loads = p and p.loads, v = p and p.v, left = p and (p.L - p.sd),
        air = p and p.air }                                  -- (batch 65: when the fall began)
end
-- docked: the pin stays until the next stop takes over (AB.Clear). Returns "docked", why
function AB.Docked(why, now)
    Ended(why, true, now)
    AB.last.docked = true
    -- (batch 63) it stopped at its stop: learned (not just after a loading screen: it may have docked
    -- during it)
    local p = AB.pin
    if why == "stopped" and p and not (p.load and now - p.load < AB.LOAD_GIVEUP) then
        AB.Learn(p.s, "a", p.s.shipTo, now - AB.DOCK_LAG)
    end
    -- (batch F) the ride's length, from when it left with you on it to its stop (a loading screen on the
    -- way counts: it's time that passes)
    if p and p.dep and (why == "stopped" or why == "exit") and AB.LearnRide then
        AB.LearnRide(p.s, now - (why == "stopped" and AB.DOCK_LAG or 0) - p.dep)
    end
    return "docked", why
end
-- off the ship: the pin goes. Returns "off", why, near its stop's end
function AB.Off(why, near)
    Ended(why, near)
    AB.pin = nil
    return "off", why, near and true or false
end

function AB.Clear() AB.pin, AB.cand = nil, nil end
-- (batch B) you're on ride s's ship while it's docked and standing still, at `now`: it hasn't left yet
function AB.Still(s, now) AB.still = { s = s, t = now } end
function AB.Pinned(s) return AB.pin ~= nil and (s == nil or AB.pin.s == s) end

-- where the pinned ride's line starts: the deck's place (x, y, c, piece), whatever you do on the deck
function AB.Deck(s)
    local p = AB.pin
    if not (p and p.s == s) then return nil end
    local sd = max(0, min(p.L, p.sd))
    -- (not across the ship's jump before you are: the loading screen takes the whole ship over)
    local line, k = s.line, p.k
    if k then
        while k < #line - 1 and not line[k + 1].jump and line[k + 1].c == line[k + 2].c do k = k + 1 end
        sd = min(sd, Arc(line)[k + 1])
    end
    return AB.Spot(line, sd)
end

-- seconds to the stop, by the share of the line still ahead of the deck (nil when not pinned)
function AB.TimeLeft(s)
    local p = AB.pin
    if not (p and p.s == s and s.sail and p.L > 0) then return nil end
    return max(1, s.sail * max(0, p.L - p.sd) / p.L)
end

-- /omw ride: what it thinks of the ride you're on
function AB.Report(now)
    local p = AB.pin
    if not p then
        local l = AB.last
        ns.Print("Not on board a boat or zeppelin of your trip.")
        if l then
            local how = ({ fall = "off: in the air too long", swim = "off: swimming", wander = "off: too far from the deck",
                late = l.docked and "docked: long past its arrival time" or "off: long past its arrival time",
                lost = "off: the deck wasn't found again after a loading screen", stopped = "docked: it stopped",
                exit = "docked: you walked off toward the exit" })[l.why] or l.why
            local loads = {}
            for _, q in ipairs(l.loads or {}) do
                loads[#loads + 1] = ("%.0f s%s"):format(q.secs, q.found and "" or " (deck not found)")
            end
            ns.Print(("Last ride (%s): %s%s, %s after boarding, the deck at %.1f yd/s with %.0f yd of its line left.%s")
                :format(ns.OneLine(l.s and l.s.name or "ride"), how, (not l.docked and l.near) and ", near its stop" or "",
                    l.since and l.t and ns.ShortTime(max(1, l.t - l.since)) or "?", l.v or 0, max(0, l.left or 0),
                    #loads > 0 and (" Loading screens: " .. table.concat(loads, ", ") .. ".") or ""))
        end
        return
    end
    ns.Print(("On board: %s. Deck %.0f of %.0f yd along its line, moving %.1f yd/s; you're %.0f yd from it along the line.")
        :format(ns.OneLine(p.s.name or "ride"), p.sd, p.L, p.v, p.off or 0)
        .. ((p.fixes or 0) > 0 and (" The deck's place was put right %d times."):format(p.fixes) or ""))
    ns.Print(("Off the deck after: %.2f s in the air (%d yd down), or %d yd along / %d yd to the side for %d s.")
        :format(AB.AirLimit(), AB.HEIGHT, (AB.WANDER[p.s.ride] or AB.WANDER.boat).along,
            (AB.WANDER[p.s.ride] or AB.WANDER.boat).side, AB.LEAVE_HOLD))
    if p.eta then ns.Print(("Expected at its stop in %d s."):format(math.floor(max(0, p.eta - (now or p.t))))) end
end

----------------------------------------------------------------------
-- (batch 63) Ship times, learned from your own rides
--
-- Every boat and zeppelin runs the same loop over and over: s[i] seconds from stop i to the next,
-- d[i] seconds docked at stop i (Data\Travel.lua, from the client's own tables). Nothing on this client
-- says where a ship is now. But a ride of yours shows when it left a stop (when it carried you off) and
-- when it reached the next (when it stopped), on the server's clock. From one of those and the loop the
-- times of every stop follow, until the ships are started again (a server restart): a later ride that
-- doesn't fit says so, and the old times go. Two rides some loops apart give the loop's real length. Kept per realm in the saved settings.
----------------------------------------------------------------------
local clockBase
-- seconds on the server's clock, to within a frame (GetServerTime counts whole seconds)
function AB.Clock()
    local now = GetTime()
    local st = GetServerTime and GetServerTime()
    if not st then return now end
    local b = st - now
    if not clockBase or b > clockBase or clockBase - b > 2 then clockBase = b end
    return now + clockBase
end
local function ShipById(id)
    for _, sh in ipairs(ns.travel and ns.travel.ships or {}) do if sh.id == id then return sh end end
end
-- the loop: when it leaves (dep) and reaches (arr) each stop, seconds after leaving stop 1; its length
local function Loop(sh)
    local n, dep, arr, t = #sh.stops, { [1] = 0 }, {}, 0
    for i = 1, n do
        t = t + (sh.s[i] or 0)
        local j = i % n + 1
        arr[j] = t
        if j ~= 1 then
            t = t + (sh.d[j] or 0)
            dep[j] = t
        end
    end
    return dep, arr, t + (sh.d[1] or 0)
end
-- The loop's length to go by: timed on one event seen twice (P), else worked out from two different events (P2),
-- but only when that is further from the data's (P0) than its own error: the data's times inside a loop are a few
-- seconds off (PAIR_OFF), spread over the loops between the two (P2n, saved since fix 8; PAIR_LOOPS at least). A
-- loop 0.05 s short was 6 s early after 134 loops.
AB.PAIR_OFF = 8
local function Period(K, P0)
    if K.P then return K.P end
    if K.P2 and math.abs(K.P2 - P0) > AB.PAIR_OFF / (K.P2n or AB.PAIR_LOOPS) then return K.P2 end
    return P0
end
local function Known(create)
    local db = ns.db
    if not db then return nil end
    local realm = GetRealmName and GetRealmName() or "?"
    if create then
        db.shipTimes = db.shipTimes or {}
        db.shipTimes[realm] = db.shipTimes[realm] or {}
    end
    return db.shipTimes and db.shipTimes[realm]
end
-- when it leaves stop 1 (some loop), by the event ev (kind "d" left / "a" reached its stop k, at time t)
local function Start(dep, arr, ev)
    return ev.t - ((ev.kind == "d") and dep[ev.k] or arr[ev.k])
end
local function Fold(x, P) return (x + P / 2) % P - P / 2 end

-- the ship of ride stop s left (kind "d") or reached ("a") its stop k at `at` (GetTime)
function AB.Learn(s, kind, k, at)
    local sh = s and s.shipId and ShipById(s.shipId)
    if not (sh and k and sh.stops[k]) then return end
    local all = Known(true)
    if not all then return end
    local t = at + (AB.Clock() - GetTime())
    local dep, arr, P0 = Loop(sh)
    local K = all[sh.id] or {}
    all[sh.id] = K
    K.ev = K.ev or {}
    local P = Period(K, P0)
    local ev = { kind = kind, k = k, t = t }
    local start = Start(dep, arr, ev)
    -- (batch H) the same event seen before: the loop length it gives (within PERIOD_OK of the data's) is
    -- used for the check below. A loop a few % shorter than the data's (354.6 s against 370) drifted out
    -- of the check's slack after a few loops, and the times were thrown away as if the ships had restarted.
    -- (not once the loop is timed: then a shift is a restart)
    local e0 = K.ev[kind .. k]
    if e0 and not K.P then
        local n = math.floor((t - e0.first.t) / P + 0.5)
        if n >= 1 then
            local Pn = (t - e0.first.t) / n
            if math.abs(Pn - P0) <= AB.PERIOD_OK * P0 then P = Pn end
        end
    end
    -- (the times known still fit? Else the ships were started again: forget them. The game's loop time
    -- may be a little off, so more is allowed the longer ago they were, less once the loop is timed)
    local fits = true
    for _, o in pairs(K.ev) do
        local tol = math.min(P / 3, AB.SAME_PHASE + (K.P and AB.DRIFT_TIMED or AB.DRIFT) * math.abs(t - o.last.t))
        if math.abs(Fold(Start(dep, arr, o.last) - start, P)) > tol then fits = false end
    end
    if not fits then K.ev, K.P, K.P2, K.P2n = {}, nil, nil, nil end
    local key = kind .. k
    local e = K.ev[key]
    if e then
        e.last = ev
        local n = math.floor((t - e.first.t) / P + 0.5)
        if n >= 1 then
            local Pn = (t - e.first.t) / n
            if math.abs(Pn - P0) <= AB.PERIOD_OK * P0 then K.P = Pn end
        end
    else
        K.ev[key] = { first = ev, last = ev }
    end
    -- (batch S) the loop from two different events (rides from opposite ends, as the author's were), PAIR_LOOPS or more
    -- loops apart: the data's times between the two stops are a few seconds off at most, spread over the
    -- loops between. Used until the same event is seen twice (K.P)
    if not K.P then
        local old
        for ok, o in pairs(K.ev) do
            if ok ~= key and (not old or o.first.t < old.t) then old = o.first end
        end
        if old then
            local gap = start - Start(dep, arr, old)
            local n = math.floor(gap / P + 0.5)
            if n >= AB.PAIR_LOOPS and math.abs(gap / n - P0) <= AB.PERIOD_OK * P0 then K.P2, K.P2n = gap / n, n end
        end
    end
    K.at = t
end

-- (batch H) The docked time at stop k: learned when both its arrival ("a k") and its leaving ("d k") were
-- seen (some loops apart is fine: the loop is known), else the client data's. Second value: learned.
AB.DOCK_MIN, AB.DOCK_MAX = 5, 240
local function DockTime(sh, K, k, P)
    local a, d = K.ev["a" .. k], K.ev["d" .. k]
    if a and d then
        local dt = (d.last.t - a.last.t) % P
        if dt >= AB.DOCK_MIN and dt <= AB.DOCK_MAX then return dt, true end
    end
    return sh.d[k] or 0, false
end
AB.DockTime = function(s)
    local sh = s and s.shipId and ShipById(s.shipId)
    local all = Known(false)
    local K = sh and all and all[sh.id]
    if not (K and K.ev and s.shipFrom) then return nil end
    local _, _, P0 = Loop(sh)
    return DockTime(sh, K, s.shipFrom, Period(K, P0))
end

-- For ride stop s (a boat or zeppelin you board at its stop shipFrom), for someone at that stop `ready`
-- seconds from now (default 0): seconds from now until the ship next reaches it and leaves it (the
-- first time it leaves with MARGIN seconds to get on), whether it is there already (docked), how
-- long ago its times were learned, and whether they're a guess (5th value). nil when nothing is known.
-- (batch B) hold: you're on it or on its platform. The one there now is kept up to `hold` seconds past
-- its learned leaving (it may not have left yet): its leaving is then 0 or less ("Leaving now").
-- (batch H) From that stop's own leaving when it was seen (else its own arrival), with the learned loop:
-- the client data's times inside the loop (ride and docked times) are used only for a stop never seen,
-- from the latest event at another stop, and then the times are a guess (shown with "~").
function AB.When(s, ready, hold)
    local sh = s and s.shipId and ShipById(s.shipId)
    local k = s and s.shipFrom
    local all = Known(false)
    local K = sh and all and all[sh.id]
    if not (K and K.ev and k and sh.stops[k]) then return nil end
    local dep, arr, P0 = Loop(sh)
    local P = Period(K, P0)
    local dock, dockLearned = DockTime(sh, K, k, P)
    local own, guess = K.ev["d" .. k], false
    local ownKey = own and ("d" .. k) or nil
    local base                                      -- (some time it left stop k)
    local latest, latestKey
    for key, e in pairs(K.ev) do
        if not latest or e.last.t > latest.t then latest, latestKey = e.last, key end
    end
    if not latest then return nil end
    if not own and K.ev["a" .. k] then
        own, ownKey = K.ev["a" .. k], "a" .. k
        guess = not dockLearned
    end
    if own then
        local shift = ownKey:sub(1, 1) == "a" and dock or 0
        base = own.last.t + shift
        -- (a newer event at another stop: the gap between the two stops is taken from a pair of their
        -- events close together in time, and carried to the newer one, so an error in the loop's length
        -- adds up over that gap only)
        local X = K.ev[latestKey]
        if latestKey ~= ownKey and X and latest.t > own.last.t + 1 then
            local bo, bx, bd
            for _, o in ipairs({ own.first, own.last }) do
                for _, x in ipairs({ X.first, X.last }) do
                    local d = math.abs(o.t - x.t)
                    if not bd or d < bd then bo, bx, bd = o, x, d end
                end
            end
            if bd and bd <= 2 * P then base = latest.t + (bo.t + shift - bx.t) % P end
        end
    else
        base = Start(dep, arr, latest) + dep[k]
        guess = true
    end
    local clock = AB.Clock()
    local at = clock + (ready or 0) + AB.MARGIN
    local leave = base + math.ceil((at - base) / P) * P
    if hold and leave - P >= clock - hold then leave = leave - P end
    local arrive = leave - dock
    return arrive - clock, leave - clock, arrive <= clock, clock - (K.at or base), guess or nil
end

-- (batch F) Ride lengths learned from your rides: seconds from leaving its stop shipFrom to docking at
-- shipTo, per realm and ship (shipTimes[realm][id].ride["1>2"]). A reading off the client data's by more
-- than RIDE_OFF of it is not kept (a ride that wasn't timed right); one off the known by RIDE_NEW or
-- more replaces it, else the two are averaged.
AB.RIDE_OFF, AB.RIDE_NEW = 0.5, 0.2
local function RideKey(s) return s and s.shipFrom and s.shipTo and (s.shipFrom .. ">" .. s.shipTo) end
function AB.RideTime(s)
    local sh = s and s.shipId and ShipById(s.shipId)
    local all = Known(false)
    local K = sh and all and all[sh.id]
    local key = RideKey(s)
    return K and K.ride and key and K.ride[key] or nil
end
function AB.LearnRide(s, secs)
    local sh = s and s.shipId and ShipById(s.shipId)
    local key = RideKey(s)
    local data = s and (s.dataSail or s.sail)
    if not (sh and key and secs and secs > 5) then return end
    if data and math.abs(secs - data) > AB.RIDE_OFF * data then return end
    local all = Known(true)
    if not all then return end
    local K = all[sh.id] or {}
    all[sh.id] = K
    K.ride = K.ride or {}
    local old = K.ride[key]
    K.ride[key] = (old and math.abs(old - secs) < AB.RIDE_NEW * secs) and (old + secs) / 2 or secs
end

-- "1:05"
function AB.Clock2(sec)
    sec = max(0, math.floor(sec + 0.5))
    return ("%d:%02d"):format(math.floor(sec / 60), sec % 60)
end

-- /omw ships: the times learned on this realm
function AB.ShipsReport()
    local all = Known(false)
    local any = false
    for _, sh in ipairs(ns.travel and ns.travel.ships or {}) do
        local K = all and all[sh.id]
        if K and K.ev and next(K.ev) then
            any = true
            local _, _, P0 = Loop(sh)
            local names, parts = {}, {}
            for k, st in ipairs(sh.stops) do
                names[#names + 1] = st.n
                local a, l, docked, _, guess = AB.When({ shipId = sh.id, shipFrom = k })
                if l then
                    local g = guess and "~" or ""
                    parts[#parts + 1] = docked and ("%s: there now, leaves in %s%s"):format(st.n, g, AB.Clock2(l))
                        or ("%s: there in %s%s, leaves in %s%s"):format(st.n, g, AB.Clock2(a), g, AB.Clock2(l))
                end
            end
            ns.Print(("%s %s: %s. Loop %d s %s; learned %s ago.")
                :format(sh.k == "zeppelin" and "Zeppelin" or "Boat", table.concat(names, " - "), table.concat(parts, "; "),
                    math.floor(Period(K, P0) + 0.5), Period(K, P0) ~= P0 and "(timed on your rides)" or "(the game's data)",
                    ns.ShortTime(max(1, AB.Clock() - (K.at or 0)), true)))
        end
    end
    if not any then ns.Print("No boat or zeppelin times learned on this realm yet: ride one and its times are learned.") end
end
