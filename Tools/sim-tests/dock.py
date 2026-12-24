"""Smoke test of Dock to Map: Core, the Trip window and Search over stub widgets. py dock.py"""
import os, lupa.lua51 as L
A = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "OnMyWayGPS").replace("\\", "/") + "/"
lua = L.LuaRuntime()
lua.globals().A = A
lua.execute(r'''
local M = {}
local function new(kind, name, parent)
  local f = { kind = kind, name = name, parent = parent, shown = true, w = 100, h = 20, pts = {}, scripts = {}, hooks = {}, level = 3 }
  setmetatable(f, M)
  if name then _G[name] = f end
  return f
end
local function fire(f, k, ...) if f.scripts[k] then f.scripts[k](f, ...) end for _, h in ipairs(f.hooks[k] or {}) do h(f, ...) end end
local methods = {
  SetScript = function(f, k, fn) f.scripts[k] = fn; f.hooks[k] = nil end, GetScript = function(f, k) return f.scripts[k] end,
  HookScript = function(f, k, fn) f.hooks[k] = f.hooks[k] or {}; table.insert(f.hooks[k], fn) end,
  Show = function(f) local was = f.shown; f.shown = true; if not was then fire(f, "OnShow") end end,
  Hide = function(f) local was = f.shown; f.shown = false; if was then fire(f, "OnHide") end end,
  SetShown = function(f, v) if v then f:Show() else f:Hide() end end, IsShown = function(f) return f.shown end,
  IsVisible = function(f) local p = f while p do if not p.shown then return false end p = p.parent end return true end,
  SetSize = function(f, w, h) f.w, f.h = w, h end, GetSize = function(f) return f.w, f.h end,
  SetWidth = function(f, w) f.w = w end, SetHeight = function(f, h) f.h = h end,
  GetWidth = function(f) return f.w end, GetHeight = function(f) return f.h end,
  SetPoint = function(f, ...) table.insert(f.pts, { ... }) end, ClearAllPoints = function(f) f.pts = {} end,
  GetPoint = function(f) return unpack(f.pts[1] or {}) end, GetNumPoints = function(f) return #f.pts end,
  GetName = function(f) return f.name end, GetParent = function(f) return f.parent end, SetParent = function(f, p) f.parent = p end,
  GetObjectType = function(f) return f.kind end, GetFrameLevel = function(f) return f.level end, SetFrameLevel = function(f, l) f.level = l end,
  GetFrameStrata = function(f) return f.strata or "HIGH" end, SetFrameStrata = function(f, v) f.strata = v end, GetEffectiveScale = function() return 1 end, SetClampRectInsets = function(f, ...) f.insets = { ... } end, GetClampRectInsets = function(f) return unpack(f.insets or { 0, 0, 0, 0 }) end, SetClampedToScreen = function(f, v) f.clamped = v end, IsClampedToScreen = function(f) return f.clamped end, SetScale = function(f, k) f.scale = k end, GetScale = function(f) return f.scale or 1 end,
  GetLeft = function() return 100 end, GetRight = function() return 900 end, GetTop = function() return 700 end,
  GetCenter = function() return 500, 400 end, GetStringWidth = function() return 40 end,
  GetText = function(f) return f.text or "" end, SetText = function(f, t) f.text = t end,
  SetBackdrop = function(f, b) f.bd = b end, GetBackdrop = function(f) return f.bd end,
  GetChildren = function(f) local t = {} for _, c in ipairs(f.kids or {}) do t[#t + 1] = c end return unpack(t) end,
  GetRegions = function() end, GetVerticalScrollRange = function() return 0 end, GetVerticalScroll = function() return 0 end,
  CreateTexture = function(f) return new("Texture", nil, f) end, CreateFontString = function(f) return new("FontString", nil, f) end,
  GetNormalTexture = function(f) f.nt = f.nt or new("Texture", nil, f) return f.nt end,
  GetHighlightTexture = function(f) f.ht = f.ht or new("Texture", nil, f) return f.ht end,
  IsMouseOver = function() return false end, IsEnabled = function() return true end,
}
methods.GetPushedTexture, methods.GetDisabledTexture, methods.GetThumbTexture = methods.GetNormalTexture, methods.GetNormalTexture, methods.GetNormalTexture
M.__index = function(_, k)
  if methods[k] then return methods[k] end
  if type(k) == "string" and k:match("^[A-Z][a-z]") and not ({ Left=1, Middle=1, Right=1, Center=1, CloseButton=1, ScrollBar=1, ScrollContainer=1 })[k] then return function() end end
end
frames = {}
function CreateFrame(kind, name, parent, template)
  local f = new(kind, name, parent)
  if parent then parent.kids = parent.kids or {}; table.insert(parent.kids, f) end
  if template == "UIPanelButtonTemplate" then f.Left, f.Middle = new("Texture"), new("Texture") end
  table.insert(frames, f)
  return f
end
UIParent = new("Frame", "UIParent"); UIParent.w, UIParent.h = 1600, 900
WorldMapFrame = new("Frame", "WorldMapFrame", UIParent); WorldMapFrame.w, WorldMapFrame.h = 800, 560; WorldMapFrame.shown = false
GameTooltip = new("Frame", "GameTooltip", UIParent)
NineSliceUtil = { GetLayout = function() return {} end, ApplyLayoutByName = function() end }
timers = {}
C_Timer = { After = function(_, fn) table.insert(timers, fn) end }
function GetTime() return os.clock() end
function UnitClass() return "Mage", "MAGE" end
RAID_CLASS_COLORS = { MAGE = { r = .4, g = .8, b = .9 } }
UISpecialFrames, SlashCmdList = {}, {}
tinsert, wipe = table.insert, function(t) for k in pairs(t) do t[k] = nil end return t end
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
strlower, date = string.lower, os.date
function InCombatLockdown() return false end
C_Map = { GetMapInfo = function() end }
hooksecurefunc = function() end
ns = {}
function hooksecurefunc(o, m, fn) end
for _, f in ipairs({ "Core.lua", "RoutePanel.lua", "SearchCard.lua", "Buttons.lua" }) do assert(loadfile(A .. f))("OnMyWayGPS", ns) end
local function run() while #timers > 0 do local t = timers; timers = {}; for _, fn in ipairs(t) do fn() end end end
ns.db = { winStyle = "minimal", accent = "class" }
ns.Data = { CATS = { { key = "quest", label = "Quests" } }, GROUPS = {}, GroupEntries = function() return {} end,
  EnsureIndexes = function(done) done() end, NeedsQuestie = function() end, QUESTIE = {}, Waiting = function() end, Search = function() return {} end }
ns.ROAD_PREFS = { { key = "strong", label = "Strong" } }; ns.RoadPref = function() return ns.ROAD_PREFS[1] end
ns.stops = { { name = "A", mapID = 1, x = .5, y = .5 } }
for _, f in ipairs(frames) do if f.scripts.OnEvent then pcall(f.scripts.OnEvent, f, "PLAYER_LOGIN") end end
ns.InitSearchCard(); ns.InitRoutePanel(); ns.HookWindowAlpha(); ns.ApplyWindowStyle()
local card, trip = OpenMapNavKitCard, OpenMapNavKitRoute
local function at(f) local p = f.pts[1] or {} return tostring(p[1]) .. " of " .. tostring(p[2] and p[2].name) end
local function state(label)
  print(label, "card", card.shown, card.navDocked, at(card), card.w, "| trip", trip.shown, trip.navDocked, at(trip), trip.w, "| dockedSearch", ns.db.dockSearchOpen)
end
WorldMapFrame:Show(); run(); ns.ShowTripWindow(); state("map open   ")
ns.ToggleDock(); run(); state("docked     ")
assert(card.navDocked and trip.navDocked and card.shown and OnMyWayGPSDockPane)
assert( trip.pts[1][2] == card and card.pts[1][2] == OnMyWayGPSDockPane)
local pane = OnMyWayGPSDockPane
local function total() return 24 + card.h + 8 + trip.h + 4 end
assert(pane.shown and pane.h == 560 and pane.w == 370 and total() == 560, "sections fill the pane: " .. total())
assert(WorldMapFrame.clamped and (WorldMapFrame.insets[2] == 372 or WorldMapFrame.insets[1] == -372), "map clamped with the pane")
assert(not trip.navMapSkin or not trip.navMapSkin.shown, "no frame of its own")
assert(pane.navMapSkin and pane.navMapSkin.shown and ns.DockedFrame(trip))
ns.db.dockTheme = true; ns.ApplyWindowStyle(); assert(not pane.navMapSkin.shown and not ns.DockedFrame(trip) and not ns.DockedFrame(pane.navX))
ns.db.dockTheme = nil; ns.ApplyWindowStyle(); assert(pane.navMapSkin.shown and ns.DockedFrame(trip))
ns.NextDockSide(); assert(ns.db.dockSide == "left" and pane.pts[1][1] == "TOPRIGHT")
ns.NextDockSide(); assert(pane.pts[1][1] == "TOPLEFT"); ns.NextDockSide()
ns.db.dockW, ns.db.dockSplit = 420, 250; ns.PlaceDocked()
assert(card.w == 420 and trip.w == 420 and pane.w == 430 and card.h == 250 and total() == 560)
ns.db.dockW = 100; ns.PlaceDocked(); assert(card.w == 300)
ns.db.dockSplit = 5000; ns.PlaceDocked(); assert(trip.h == 140 and total() == 560)
ns.db.dockW, ns.db.dockSplit = nil, nil; ns.PlaceDocked(); assert(card.w == 360 and card.h == 346)
ns.db.dockTheme = true; ns.db.winAlpha = { search = 0.3 }; ns.ApplyWindowStyle(); ns.ApplyWindowAlpha()
assert(pane.bd and pane.navBacking.shown, "themed pane is solid"); ns.db.dockTheme, ns.db.winAlpha = nil, nil; ns.ApplyWindowStyle()
-- the buttons and keys don't close a docked window; clearing the route keeps the Trip section
ns.ToggleSearchCard(); ns.ToggleTripWindow(); ns.KeybindSearch(); ns.KeybindTrip(); run()
assert(card.shown and trip.shown, "docked windows stay open")
local keep = ns.stops; ns.stops = {}; ns.RefreshRoutePanel(); assert(trip.shown, "trip stays with no stops"); ns.stops = keep; ns.RefreshRoutePanel()
-- a full-screen map's strata: the Trip window must not be left under the pane
WorldMapFrame.strata, card.strata, trip.strata = "FULLSCREEN", "FULLSCREEN", "DIALOG"; ns.PlaceDocked()
assert(trip.strata == "FULLSCREEN_DIALOG" and card.strata == trip.strata and pane.strata == trip.strata, "one strata")
WorldMapFrame.strata = nil; ns.PlaceDocked()
-- the pane's X closes it all, and the round button brings it back without undocking
pane.navX.scripts.OnClick(pane.navX); run(); ns.PlaceDocked(); assert(not pane.shown and not card.shown and not trip.shown and ns.db.dockMap)
ns.ToggleDock(); run(); assert(ns.db.dockMap and pane.shown and card.shown and trip.shown)
-- full screen: the map shrinks and moves right of the pane; all of it back on leaving
WorldMapFrame.w, WorldMapFrame.h = 1500, 900; WorldMapFrame.pts = { { "CENTER", UIParent, "CENTER", 0, 0 } }
WorldMapFrame.IsMaximized = function() return full end; full = true; ns.PlaceDocked()
assert(math.abs(WorldMapFrame.scale - 1600 / 1872) < 1e-6 and WorldMapFrame.pts[1][4] == 186 and pane.pts[1][1] == "TOPRIGHT")
assert(total() == 900 and not WorldMapFrame.clamped)
ns.ToggleDock(); run(); assert(WorldMapFrame.scale == 1 and WorldMapFrame.pts[1][4] == 0 and not pane.shown, "undock puts the map back")
ns.ToggleDock(); run(); full = false; ns.PlaceDocked(); assert(WorldMapFrame.scale == 1); WorldMapFrame.w, WorldMapFrame.h = 800, 560; ns.PlaceDocked()
WorldMapFrame:Hide(); run(); state("map closed ")
WorldMapFrame:Show(); run(); state("map again  ")
assert(card.shown, "search comes back with the docked map")
WorldMapFrame:Hide(); run(); ns.ShowSearchAlone(); run(); state("alone      ")
assert(not card.navDocked and card.parent == UIParent)
WorldMapFrame:Show(); run(); state("back on map")
assert(card.navDocked)
card:Hide(); run(); state("search shut")
assert(trip.parent == OnMyWayGPSDockPane)
assert(trip.pts[1][2] == OnMyWayGPSDockPane and not ns.db.dockSearchOpen and trip.h == 560 - 28)
ns.InitButtons()
ns.ApplyWindowStyle(); ns.RefreshRoutePanel()
ns.ToggleDock(); run(); state("undocked   ")
assert(not WorldMapFrame.clamped and not OnMyWayGPSDockPane.shown and card.w == 360)
assert(trip.parent == WorldMapFrame and card.parent == WorldMapFrame)
assert(not trip.navDocked and not card.navDocked and trip.bd)
-- the Blizzard theme: gold whatever the accent, and Search repaints both ways
ns.db.accent = 'class'; ns.db.winStyle = 'game'; ns.ApplyWindowStyle(); card:Show(); ns.ApplyWindowStyle()
local r, g, b = ns.AccentRGB(); assert(r == 1 and g == 0.82 and b == 0)
ns.ToggleDock(); run(); ns.db.winStyle = 'minimal'; ns.ApplyWindowStyle(); ns.db.winStyle = 'game'; ns.ApplyWindowStyle()
ns.ToggleDock(); run()
print("OK")
''')
