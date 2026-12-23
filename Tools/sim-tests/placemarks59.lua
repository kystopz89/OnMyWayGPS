local made = {}
local function Frame()
  local f = { shown = false, pts = {}, scripts = {} }
  setmetatable(f, { __index = function(t, k)
    if k == "SetPoint" then return function(self, ...) self.pts[#self.pts + 1] = { ... } end end
    if k == "ClearAllPoints" then return function(self) self.pts = {} end end
    if k == "Show" then return function(self) self.shown = true end end
    if k == "Hide" then return function(self) self.shown = false end end
    if k == "IsVisible" or k == "IsShown" then return function() return true end end
    if k == "GetWidth" or k == "GetHeight" then return function() return 140 end end
    if k == "GetCanvas" then return function(self) return self end end
    if k == "CreateTexture" then return function() return Frame() end end
    if k == "GetZoom" or k == "GetFrameLevel" or k == "GetNumPoints" then return function() return 1 end end
    if k == "GetFrameStrata" then return function() return "LOW" end end
    if k == "SetScript" then return function(self, n, fn) self.scripts[n] = fn end end
    return function() end
  end })
  made[#made + 1] = f
  return f
end
CreateFrame = function() return Frame() end
Minimap = Frame(); WorldMapFrame = Frame(); WorldMapFrame.ScrollContainer = Frame(); UIParent = Frame(); GameTooltip = Frame()
function GetCVar() return "0" end
GetPlayerFacing = function() return 0 end
UnitPosition = function() return 0, 0, 40 end
C_Minimap = { GetViewRadius = function() return 100 end }
ns = { db = { placeMarkers = true }, COLOR_SETTINGS = {},
  ColorKey = function() return "Auto" end, AccentRGB = function() return .1, .8, .7 end, ColorRGB = function() return 1, 1, 1 end,
  Nav = { PlayerPos = function() return 1, .5, .5 end, World = function() return 0, 1000, 500 end },
  MiniView = function(w) return w / 2 - 4, 0, 0 end,
  WorldToCanvas = function() return .5, .5 end, MapArtLevel = function() return 10 end,
  Entrances = { Places = function() return {
    { name = "Near", spots = { 0, 1010, 490, 40, false }, marker = true },
    { name = "Far", spots = { 0, 2000, 490, 40, false }, marker = true },
    { name = "Up", spots = { 0, 1005, 495, 50, false }, level = 50, marker = true },
    { name = "Off", spots = { 0, 1010, 490, 40, false } } } end } }
assert(loadfile("PlaceMarks.lua"))("x", ns)
local drv = made[#made]
drv.scripts.OnUpdate(drv, 1)
local shown = 0
for _, f in ipairs(made) do if f.navPlace and f.shown then shown = shown + 1; print("shown", f.navPlace.name, f.pts[1] and table.concat({ tostring(f.pts[1][1]), tostring(f.pts[1][3]), string.format("%.1f", f.pts[1][4]), string.format("%.1f", f.pts[1][5]) }, " ")) end end
print("shown total", shown)
