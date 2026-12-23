local ADDON, ns = ...

-- Saved places drawn as markers on the world map and the minimap (batch 59). The overall switch in
-- Options > My Places is on by default; each place starts off and has its own "Show on Maps" switch.
-- The art is Media\Place<Shape>.tga (the fill, tinted) over Media\Place<Shape>Edge.tga (white).
local PM = {}
ns.PlaceMarks = PM

-- the marker's color: Auto = the theme's accent, else a preset or the color wheel (Options > My Places)
ns.COLOR_SETTINGS.place = { key = "placeColor", rgb = "placeRGB", default = "Auto", auto = true }

-- shape: its art, and where in the art the spot is (fractions from its top left)
PM.SHAPES = { "Pin", "Diamond", "Flag", "Star" }
local ANCHOR = { Pin = { 0.5, 0.977 }, Diamond = { 0.5, 0.5 }, Flag = { 0.145, 0.977 }, Star = { 0.5, 0.53 } }
local MAP_SIZE, MINI_SIZE = 20, 15         -- (screen pixels at the default scale; Options > My Places scales them)

local function On() return not (ns.db and ns.db.placeMarkers == false) end      -- (on unless switched off)
local function Shape()
    local s = ns.db and ns.db.placeShape
    return ANCHOR[s] and s or "Pin"
end
PM.Shape = Shape
-- the size multiplier from Options (0.5 to 2)
local function Scale()
    local v = ns.db and tonumber(ns.db.placeScale) or 1
    return math.max(0.5, math.min(2, v))
end
PM.Scale = Scale
-- a place's own shape and color when it has them, else the Options ones
local function Style(e, defShape, dr, dg, db_)
    local shape = ANCHOR[e.shape] and e.shape or defShape
    local r, g, b = dr, dg, db_
    if e.color then
        for _, c in ipairs(ns.LINE_COLORS or {}) do
            if c[1] == e.color then r, g, b = c[2], c[3], c[4] break end
        end
    end
    return shape, r, g, b
end
function PM.RGB()
    if ns.ColorKey("place") == "Auto" then return ns.AccentRGB(ns.AccentKey and ns.AccentKey()) end
    return ns.ColorRGB("place")
end
local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

local function ArtPath(shape, edge)
    return "Interface\\AddOns\\OnMyWayGPS\\Media\\Place" .. shape .. (edge and "Edge" or "")
end

-- One marker frame: the white outline, the tinted fill, a tooltip with the place's name.
local function NewMark(host)
    local f = CreateFrame("Frame", nil, host)
    f:EnableMouse(true)
    f.edge = f:CreateTexture(nil, "OVERLAY", nil, 1)
    f.edge:SetAllPoints()
    f.fill = f:CreateTexture(nil, "OVERLAY", nil, 2)
    f.fill:SetAllPoints()
    f:SetScript("OnEnter", function(self)
        local e = self.navPlace
        if not e then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(e.name)
        if e.place and e.place ~= "" then GameTooltip:AddLine(e.place, 1, 1, 1) end
        if e.levelName then GameTooltip:AddLine(e.levelName, 0.8, 0.8, 0.8) end
        GameTooltip:AddLine("My place. Double-click: Route Here or Add Stop.", 0.6, 0.6, 0.6, true)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f:Hide()
    return f
end
local function Paint(f, shape, size, r, g, b)
    if f.shape ~= shape then
        f.shape = shape
        f.edge:SetTexture(ArtPath(shape, true))
        f.fill:SetTexture(ArtPath(shape, false))
    end
    f:SetSize(size, size)
    f.fill:SetVertexColor(r, g, b, 1)
    f.edge:SetVertexColor(1, 1, 1, 1)
end

-- (batch K) A place's marker always shows on both maps, whatever floor you're on (a
-- marker over the wrong room is better than a place that vanishes).

-- The places to draw: switched on here, and the global switch on.
local function Marked()
    local out = {}
    if not (On() and ns.Entrances) then return out end
    for _, e in ipairs(ns.Entrances.Places()) do
        if e.marker then out[#out + 1] = e end
    end
    return out
end

local function Player()
    if not (ns.Nav and ns.Nav.PlayerPos and ns.Nav.World) then return end
    local pm, px, py = ns.Nav.PlayerPos()
    if not pm then return end
    local c, n, w = ns.Nav.World(pm, px, py)
    if not c then return end
    -- (batch A) your height from the floor tracker (your floor's, or the route line's under you); the
    -- game's own reading only when it gives one (0 here means not known)
    local FL, ground, z = ns.Floors, true, nil
    if FL and FL.Current and FL.AtGroundLevel then
        local me = FL.Current()
        ground = (not me) or FL.AtGroundLevel(me)
        z = FL.MyHeight and FL.MyHeight() or nil
    end
    if not z then
        local ok, _, _, uz = pcall(UnitPosition, "player")
        uz = ok and Plain(uz) or nil
        if uz and uz ~= 0 then z = uz end
    end
    return c, n, w, z, ground
end

----------------------------------------------------------------------
-- World map
----------------------------------------------------------------------
local worldHost, worldMarks = nil, {}
local function HideAll(list) for _, f in ipairs(list) do f:Hide() end end

local function UpdateWorld(marked, pc, pn, pw, pz, pground)
    if not (WorldMapFrame and WorldMapFrame:IsShown()) or #marked == 0 then HideAll(worldMarks) return end
    local canvas = WorldMapFrame:GetCanvas()
    if not (canvas and ns.WorldToCanvas) then return end
    if not worldHost then
        worldHost = CreateFrame("Frame", nil, canvas)      -- (not flagged as ours: a double-click on a marker is an icon's)
        worldHost:SetAllPoints(canvas)
    end
    local top = ns.MapArtLevel and ns.MapArtLevel(canvas) or canvas:GetFrameLevel()
    worldHost:SetFrameLevel(math.min(top + 4, 9990))
    local cw, ch = canvas:GetWidth(), canvas:GetHeight()
    local sc = WorldMapFrame.ScrollContainer
    local scale = (sc and sc.GetCanvasScale and sc:GetCanvasScale()) or 1
    if not scale or scale <= 0 then scale = 1 end
    local defShape = Shape()
    local dr, dg, db_ = PM.RGB()
    local size = MAP_SIZE * Scale() / scale
    local n = 0
    for _, e in ipairs(marked) do
        local s = e.spots
        local cx, cy = ns.WorldToCanvas(s[1], s[2], s[3])
        if cx and cy and cx >= 0 and cx <= 1 and cy >= 0 and cy <= 1 then
            n = n + 1
            local shape, r, g, b = Style(e, defShape, dr, dg, db_)
            local ax, ay = ANCHOR[shape][1], ANCHOR[shape][2]
            local f = worldMarks[n]
            if not f then f = NewMark(worldHost); worldMarks[n] = f end
            f.navPlace = e
            Paint(f, shape, size, r, g, b)
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", worldHost, "TOPLEFT", cx * cw - ax * size, -cy * ch + ay * size)
            f:Show()
        end
    end
    for i = n + 1, #worldMarks do worldMarks[i]:Hide() end
end

----------------------------------------------------------------------
-- Minimap
----------------------------------------------------------------------
local miniHost, miniMarks = nil, {}
local function ViewRadius()
    if C_Minimap and C_Minimap.GetViewRadius then
        local ok, r = pcall(C_Minimap.GetViewRadius)
        if ok and type(r) == "number" and r > 0 then return r end
    end
    local D = { [0] = 466.67, [1] = 400, [2] = 333.33, [3] = 266.67, [4] = 200, [5] = 133.33 }
    return (D[Minimap:GetZoom() or 0] or 400) / 2
end

local function UpdateMini(marked, pc, pn, pw, pz, pground)
    if not Minimap or not Minimap:IsVisible() or #marked == 0 or not pc then HideAll(miniMarks) return end
    local w = Minimap:GetWidth()
    if not (type(w) == "number" and w >= 4 and ns.MiniView) then HideAll(miniMarks) return end
    if not miniHost then
        miniHost = CreateFrame("Frame", nil, Minimap:GetParent() or UIParent)
        miniHost:SetAllPoints(Minimap)
    end
    miniHost:SetFrameStrata(Minimap:GetFrameStrata())
    miniHost:SetFrameLevel(Minimap:GetFrameLevel() + 5)
    local radius, ox, oy = ns.MiniView(w)
    local rotate = GetCVar and GetCVar("rotateMinimap") == "1"
    local facing = (GetPlayerFacing and Plain(GetPlayerFacing())) or 0
    local pxPerYd = (w / 2) / ViewRadius()
    local cf, sf = math.cos(facing), math.sin(facing)
    local defShape = Shape()
    local dr, dg, db_ = PM.RGB()
    local MS = MINI_SIZE * Scale()
    local n = 0
    for _, e in ipairs(marked) do
        local s = e.spots
        local shape, r, g, b = Style(e, defShape, dr, dg, db_)
        local ax, ay = ANCHOR[shape][1], ANCHOR[shape][2]
        if s[1] == pc then
            local east, north = -(s[3] - pw), s[2] - pn
            local right, up = east, north
            if rotate then right, up = east * cf + north * sf, -east * sf + north * cf end
            local rx, ry = right * pxPerYd, up * pxPerYd
            if (rx - ox) ^ 2 + (ry - oy) ^ 2 <= radius * radius then
                n = n + 1
                local f = miniMarks[n]
                if not f then f = NewMark(miniHost); miniMarks[n] = f end
                f.navPlace = e
                Paint(f, shape, MS, r, g, b)
                f:ClearAllPoints()
                f:SetPoint("TOPLEFT", Minimap, "CENTER", rx - ax * MS, ry + ay * MS)
                f:Show()
            end
        end
    end
    for i = n + 1, #miniMarks do miniMarks[i]:Hide() end
end

----------------------------------------------------------------------
-- Driver
----------------------------------------------------------------------
local acc, force = 0, false
function PM.Refresh() force = true end
local driver = CreateFrame("Frame")
driver:SetScript("OnUpdate", function(_, dt)
    acc = acc + dt
    if acc < 0.1 and not force then return end
    acc, force = 0, false
    local marked = Marked()
    if #marked == 0 then
        if #worldMarks > 0 then HideAll(worldMarks) end
        if #miniMarks > 0 then HideAll(miniMarks) end
        return
    end
    local pc, pn, pw, pz, pground = Player()
    UpdateWorld(marked, pc, pn, pw, pz, pground)
    UpdateMini(marked, pc, pn, pw, pz, pground)
end)
