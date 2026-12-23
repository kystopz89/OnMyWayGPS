-- OnMyWay GPS: the vehicle you're riding, drawn on both maps where the ride's line starts: a zeppelin,
-- a boat or the Deeprun Tram's train seen from above, as big as the real one at the map's zoom and
-- turned the way it goes. Not for flights. It lies under your own marker, and see-through.
--
-- The sizes are the vehicles' own models' (yards; Tools/ui/gen_ride_marks.py draws the art to them):
--   len   bow to stern (the art's height), wid   side to side
--   fwd   how far the hull's middle is ahead of the point that follows the ship's line
--   left  ...and to the left of it (a zeppelin hangs beside its line, so its deck meets the tower)
local ADDON, ns = ...
local RM = {}
ns.RideMark = RM

local sqrt, max, min, abs = math.sqrt, math.max, math.min, math.abs

RM.SIZE = {
    zeppelin = { len = 77.7, wid = 37.9, fwd = 7.65, left = 7.85, art = "RideZeppelin" },
    boat = { len = 103.1, wid = 31.2, fwd = 7.05, left = 0, art = "RideBoat" },
    tram = { len = 57.9, wid = 11.4, fwd = 0, left = 0, art = "RideTram" },
}
RM.MARGIN = 0.92          -- the part of the picture's height the vehicle fills
RM.MIN = 14               -- pixels: never drawn shorter than this (a whole continent on the map)
RM.INSIDE = 4             -- yards: you're at least this far inside its bow and stern
RM.DOT, RM.DOT_ALPHA = 7, 0.7   -- the dot where the line starts: pixels, how solid
RM.ARROW = 26             -- your own arrow on the minimap (the game's size)

-- Settings (Options): ns.db.rideMark = false: no vehicle (the dot where
-- the line starts stays: it belongs to the line, in the line's color). ns.db.rideMarkColor (rideMarkRGB for
-- "Custom"): a key of ns.LINE_COLORS, nil or "Auto" = the ride line's color (ns.COLOR_SETTINGS.rideMark).
-- ns.db.rideMarkAlpha: how solid it is, 0.1 to 1 (the outline; the inside is RM.FILL of it).
RM.ALPHA = 0.25
RM.FILL = 0.36
-- a boat's deck, from its hull's middle: yards ahead and back, to each side to
-- count as on it, and to stay so (every mapped pier starts 12 to 16 yards from that middle, and its edge is
-- only known to a yard or two)
RM.DECK = { ahead = 36, back = 51, side = 10.5, keep = 14 }
function RM.On() return not (ns.db and ns.db.rideMark == false) end
function RM.Alpha() return max(0.1, min(1, ns.db and tonumber(ns.db.rideMarkAlpha) or RM.ALPHA)) end
function RM.RGB(col)
    if ns.ColorKey and ns.ColorKey("rideMark") ~= "Auto" then return ns.ColorRGB("rideMark") end
    return col[1], col[2], col[3]
end

-- The line of ride s as it's drawn: through the hull's middle (a zeppelin's own line runs `left` yards
-- beside it). The same points, one for one; tracking keeps to s.line.
function RM.Line(s)
    local line = s and s.line
    local Z = line and RM.SIZE[s.ride]
    if not (Z and Z.left ~= 0 and #line >= 2) then return line end
    if s.midOf == line then return s.mid end
    local mid = {}
    for i, q in ipairs(line) do
        local a = i > 1 and line[i - 1].c == q.c and not line[i - 1].jump and line[i - 1] or q
        local b = i < #line and line[i + 1].c == q.c and not q.jump and line[i + 1] or q
        local dx, dy = b.x - a.x, b.y - a.y
        local d = sqrt(dx * dx + dy * dy)
        if d < 0.01 then dx, dy, d = 0, 0, 1 end
        mid[i] = { c = q.c, x = q.x - dy / d * Z.left, y = q.y + dx / d * Z.left, jump = q.jump }
    end
    s.midOf, s.mid = line, mid
    return mid
end

-- The ship of ride s with its hull's middle m yards along s.line, on the side of a loading screen that piece
-- k is on: { x, y, c, ux, uy (its middle and its way), sx, sy (where the drawn line starts: at its nose; its
-- middle with the vehicle switched off), next (the line's first point after that), jump (that is across a loading
-- screen), done (its nose is past the end: no line left) }
local function Put(s, m, k)
    local AB, Z = ns.Aboard, RM.SIZE[s.ride]
    local line, A = s.line, AB.Arc(s.line)
    k = max(1, min(#line - 1, k or 1))
    local a, b = k, k
    while a > 1 and line[a - 1].c == line[a].c and not line[a - 1].jump do a = a - 1 end
    while b < #line - 1 and not line[b + 1].jump and line[b + 1].c == line[b + 2].c do b = b + 1 end
    local lo, hi = A[a] + 0.01, A[b + 1]
    local at = max(lo, min(hi, m))
    local x, y, c = AB.Spot(line, at)
    local x1, y1 = AB.Spot(line, max(lo, at - 15))
    local x2, y2 = AB.Spot(line, min(hi, at + 15))
    local d = sqrt((x2 - x1) ^ 2 + (y2 - y1) ^ 2)
    if d < 0.01 then return nil end
    local ux, uy = (x2 - x1) / d, (y2 - y1) / d
    local r = { x = x + ux * (m - at) - uy * Z.left, y = y + uy * (m - at) + ux * Z.left, c = c, ux = ux, uy = uy, kind = s.ride }
    -- where the way ahead leaves the hull (an oval as long and wide as it is): its nose going straight, its
    -- shoulder or side in a sharp turn
    local D = RM.Line(s)
    local function drawn(q)
        local _, _, _, i = AB.Spot(line, q)
        local l = A[i + 1] - A[i]
        local t = l > 0 and max(0, min(1, (q - A[i]) / l)) or 0
        return D[i].x + (D[i + 1].x - D[i].x) * t, D[i].y + (D[i + 1].y - D[i].y) * t
    end
    r.sx, r.sy = r.x, r.y
    local out = max(lo, m)
    if RM.On() then
        out = nil
        for q = max(lo, m), hi, 1 do
            local px, py = drawn(q)
            local f, l = (px - r.x) * ux + (py - r.y) * uy, (py - r.y) * ux - (px - r.x) * uy
            if (f / (Z.len / 2)) ^ 2 + (l / (Z.wid / 2)) ^ 2 >= 1 then
                out, r.sx, r.sy = q, px, py
                break
            end
        end
    end
    r.next = b + 2
    if out then
        for i = b + 1, a, -1 do if A[i] > out then r.next = i end end
    else
        r.sx, r.sy = r.x + ux * Z.len / 2, r.y + uy * Z.len / 2
    end
    if r.next > b + 1 then
        r.jump = r.next <= #line or nil
        r.done = r.next > #line or nil
    end
    return r
end

-- On board while it's still docked (Navigation.lua says so at each look): the ship at its stop.
function RM.SetDocked(s) RM.docked, RM.dockedAt = s, GetTime() end
function RM.Docked(s)
    if RM.docked ~= s or not s or GetTime() - RM.dockedAt > 1 then return nil end
    return RM.AtStop(s)
end
-- the ship of ride s as it lies at the stop it leaves from
function RM.AtStop(s)
    if not (RM.SIZE[s.ride] and s.line and #s.line >= 2) then return nil end
    return Put(s, RM.SIZE[s.ride].fwd, 1)
end

-- The ship of ride s: docked with you on board, or pinned (riding); else nil.
function RM.Ship(s)
    local AB = ns.Aboard
    local p = AB and AB.pin
    local Z = s and RM.SIZE[s.ride]
    if not (p and p.s == s and Z and s.line) then return RM.Docked(s) end
    -- (p.rest: how far along the line you stood while it was still at its stop, so the rest of the way is
    -- the ship's own; else the deck's place stands for its middle. You're always inside it.)
    local m = p.rest and p.sd - p.rest + Z.fwd or p.sd
    local me = p.sd + (p.off or 0)
    local half = Z.len / 2 - RM.INSIDE
    return Put(s, max(me - half, min(me + half, m)), p.k)
end

-- The Deeprun Tram: a place of its own with no map, but the game tells where you are in it. Two straight
-- tracks; each train's middle car stops at MID (Stormwind's end, Ironforge's end).
RM.TRAM = { map = 369, tracks = { 4.5, -45.4 }, by = 8, mid = { 8.4, 2492.8 } }
local tram = {}
-- the train you're on, for ride s: as RM.Ship, with `line` to its end; nil when you aren't on one
function RM.Tram(s)
    local ok, n, w, _, inst = pcall(UnitPosition, "player")
    local T = RM.TRAM
    if issecretvalue and (issecretvalue(n) or issecretvalue(w) or issecretvalue(inst)) then n = nil end
    if not ok or type(n) ~= "number" or type(w) ~= "number" or inst ~= T.map then tram.t = nil return nil end
    local track
    for _, x in ipairs(T.tracks) do if abs(n - x) <= T.by then track = x end end
    if not track then tram.t = nil return nil, n, w end
    local now, half = GetTime(), RM.SIZE.tram.len / 2
    if not tram.t or tram.track ~= track or now - tram.t > 2 then
        tram.track, tram.t, tram.w, tram.off, tram.moving = track, now, w, nil, false
    elseif now - tram.t >= 0.25 then
        local own = GetUnitSpeed and GetUnitSpeed("player") or 0
        tram.moving = abs(w - tram.w) / (now - tram.t) > own + 2
        tram.t, tram.w = now, w
    end
    if not tram.moving then           -- (standing at a stop: where on the train you are)
        for _, m in ipairs(T.mid) do if abs(w - m) <= half then tram.off = w - m end end
    end
    local d = ns.travel and ns.travel.tram
    local toB = d and s.wc == d.b.c and (s.wn - d.b.x) ^ 2 + (s.ww - d.b.y) ^ 2 < (s.wn - d.a.x) ^ 2 + (s.ww - d.a.y) ^ 2
    local last = T.mid[toB and 2 or 1]
    local mid = w - (tram.off or 0)
    return { x = track, y = mid, c = T.map, ux = 0, uy = toB and 1 or -1, kind = "tram",
        sx = track, sy = mid + (toB and 1 or -1) * (RM.On() and min(half, abs(last - mid)) or 0), done = abs(last - mid) <= half or nil,
        line = { { c = T.map, x = track, y = mid + (toB and 1 or -1) * (RM.On() and min(half, abs(last - mid)) or 0) },
            { c = T.map, x = track, y = last } } }, n, w
end

local function Make(parent)
    local f = CreateFrame("Frame", nil, parent)
    f.fill = f:CreateTexture(nil, "ARTWORK", nil, 0)
    f.edge = f:CreateTexture(nil, "ARTWORK", nil, 1)
    f.fill:SetAllPoints(f)
    f.edge:SetAllPoints(f)
    return f
end
local function Dress(f, kind, size, rot, col)
    if f.kind ~= kind then
        f.kind = kind
        local art = "Interface\\AddOns\\OnMyWayGPS\\Media\\" .. RM.SIZE[kind].art
        f.fill:SetTexture(art .. ".tga")
        f.edge:SetTexture(art .. "Edge.tga")
    end
    f:SetSize(size, size)
    local r, g, b = RM.RGB(col)
    local a = RM.Alpha()
    f.fill:SetVertexColor(r, g, b, a * RM.FILL)
    f.edge:SetVertexColor(r, g, b, a)
    f.fill:SetRotation(rot)
    f.edge:SetRotation(rot)
end

-- the small dot where the ride's line starts, `key` = "miniDot" or "worldDot": there with the vehicle switched off too
local function Dot(key, host, anchor, point, x, y, size, col)
    local d = RM[key]
    if not d then
        d = CreateFrame("Frame", nil, host)
        d.tex = d:CreateTexture(nil, "OVERLAY")
        d.tex:SetAllPoints(d)
        if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo("WhiteCircle-RaidBlips") then
            d.tex:SetAtlas("WhiteCircle-RaidBlips")
        else
            d.tex:SetTexture("Interface\\COMMON\\Indicator-Gray")
        end
        RM[key] = d
    end
    d.tex:SetVertexColor(col[1], col[2], col[3], RM.DOT_ALPHA)
    d:SetFrameLevel(host:GetFrameLevel() + 1)
    d:SetSize(size, size)
    d:ClearAllPoints()
    d:SetPoint("CENTER", anchor, point, x, y)
    d:Show()
end

-- your own arrow again, on top: only where the game's own can't be above the vehicle
local function Me(f, key, parent, anchor, point, x, y, size, level, rot)
    local me = f[key]
    if not me then
        me = CreateFrame("Frame", nil, parent)
        me.tex = me:CreateTexture(nil, "OVERLAY")
        me.tex:SetAllPoints(me)
        me.tex:SetTexture("Interface\\Minimap\\MinimapArrow")
        f[key] = me
    end
    me:SetFrameLevel(level)
    me:SetSize(size, size)
    me:ClearAllPoints()
    me:SetPoint("CENTER", anchor, point, x, y)
    me.tex:SetRotation(rot)
    me:Show()
end

local function HideShip(f) if f then f:Hide() if f.me then f.me:Hide() end end end
function RM.HideMini() HideShip(RM.mini) if RM.miniDot then RM.miniDot:Hide() end end
function RM.HideWorld() HideShip(RM.world) if RM.worldDot then RM.worldDot:Hide() end end

-- On the minimap. host: the line's frame. m = RM.Ship's answer (nil: hidden). proj: world yards to the
-- minimap's units from its middle. radius, ox, oy, far = the shown circle (Navigation.lua MiniView;
-- far: a minimap add-on's bigger map, with an arrow of its own above ours).
function RM.Mini(host, m, proj, col, radius, ox, oy, far, facing)
    if not m then return RM.HideMini() end
    local tx, ty = proj(m.sx, m.sy)
    if not m.done and (tx - ox) ^ 2 + (ty - oy) ^ 2 < radius * radius then
        Dot("miniDot", host, Minimap, "CENTER", tx, ty, RM.DOT, col)
    elseif RM.miniDot then
        RM.miniDot:Hide()
    end
    if not RM.On() then return HideShip(RM.mini) end
    local Z = RM.SIZE[m.kind]
    local x, y = proj(m.x, m.y)
    local x2, y2 = proj(m.x + m.ux * 100, m.y + m.uy * 100)
    local px = sqrt((x2 - x) ^ 2 + (y2 - y) ^ 2) / 100
    local size = max(RM.MIN, Z.len * px) / RM.MARGIN
    if (x - ox) ^ 2 + (y - oy) ^ 2 > (radius + size / 2) ^ 2 then return HideShip(RM.mini) end
    local f = RM.mini
    if not f then
        f = Make(host)
        RM.mini = f
        -- (cut off at the minimap's edge)
        if f.CreateMaskTexture then
            f.mask = f:CreateMaskTexture()
            f.mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            f.fill:AddMaskTexture(f.mask)
            f.edge:AddMaskTexture(f.mask)
        end
    end
    Dress(f, m.kind, size, math.atan2(-(x2 - x), y2 - y), col)
    if f.mask then
        f.mask:SetSize(radius * 2, radius * 2)
        f.mask:ClearAllPoints()
        f.mask:SetPoint("CENTER", Minimap, "CENTER", ox, oy)
    end
    f:SetFrameStrata(Minimap:GetFrameStrata())
    f:SetFrameLevel(Minimap:GetFrameLevel() + 1)
    f:ClearAllPoints()
    f:SetPoint("CENTER", Minimap, "CENTER", x, y)
    f:Show()
    -- (the game's own arrow is part of the minimap, under every frame on it: shown again on top)
    if far then
        if f.me then f.me:Hide() end
    else
        Me(f, "me", host, Minimap, "CENTER", 0, 0, RM.ARROW, Minimap:GetFrameLevel() + 7, facing)
    end
end

-- On the world map. conv: continent, north, west to the canvas (0..1). scale: the canvas's zoom.
-- pin: where you are on the canvas { x, y (0..1) }.
function RM.World(host, canvas, m, conv, col, scale, pin)
    local x, y, x2, y2
    if m then
        x, y = conv(m.c, m.x, m.y)
        if x and x >= 0 and x <= 1 and y >= 0 and y <= 1 then
            x2, y2 = conv(m.c, m.x + m.ux * 100, m.y + m.uy * 100)
        end
    end
    if not x2 then return RM.HideWorld() end
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    local dx, dy = (x2 - x) * cw, (y - y2) * ch             -- (right, up)
    local d = sqrt(dx * dx + dy * dy)
    if d <= 0 then return RM.HideWorld() end
    local tx, ty = conv(m.c, m.sx, m.sy)
    if tx and not m.done then
        Dot("worldDot", host, canvas, "TOPLEFT", tx * cw, -ty * ch, RM.DOT / scale, col)
    elseif RM.worldDot then
        RM.worldDot:Hide()
    end
    if not RM.On() then return HideShip(RM.world) end
    local f = RM.world
    if not f then
        f = Make(host)
        RM.world = f
    end
    Dress(f, m.kind, max(RM.MIN / scale, RM.SIZE[m.kind].len * d / 100) / RM.MARGIN, math.atan2(-dx, dy), col)
    -- under your own marker: the map's pin for you and your group. Where its level can't be told, or it's
    -- no higher than the map's art, your arrow is drawn again on top.
    local level, mine = max(1, host:GetFrameLevel() - 2), nil
    if WorldMapFrame.EnumeratePinsByTemplate then
        pcall(function()
            for q in WorldMapFrame:EnumeratePinsByTemplate("GroupMembersPinTemplate") do mine = q:GetFrameLevel() end
        end)
    end
    f:SetFrameLevel(level)
    f:ClearAllPoints()
    f:SetPoint("CENTER", canvas, "TOPLEFT", x * cw, -y * ch)
    f:Show()
    if type(mine) == "number" and mine > level then
        if f.me then f.me:Hide() end
    elseif pin then
        local facing = GetPlayerFacing and GetPlayerFacing()
        Me(f, "me", host, canvas, "TOPLEFT", pin[1] * cw, -pin[2] * ch, RM.ARROW / scale, host:GetFrameLevel() + 1,
            type(facing) == "number" and facing or 0)
    end
end
