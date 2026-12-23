-- double-clicks on the world map with the real MapClicks.lua: on an icon whose first click opens
-- another add-on's menu under a full-screen click catcher, and the cases that must do nothing.
-- Run with MAPS=0
local frames={}
local function stub() local o={sc={},ev={},shown=true} return setmetatable(o,{__index=function(t,k) if type(k)~='string' or not k:match('^%u') then return nil end
 if k=='SetScript' or k=='HookScript' then return function(s,w,f) s.sc[w]=f end end if k=='RegisterEvent' then return function(s,e) s.ev[e]=true end end
 if k=='Show' then return function(s) s.shown=true end end if k=='Hide' then return function(s) s.shown=false end end if k=='IsShown' then return function(s) return s.shown end end
 if k=='SetText' then return function(s,v) s.text=v end end if k=='GetParent' then return function(s) return s.parent end end if k=='GetName' then return function(s) return s.name end end
 if k=='IsMouseOver' then return function(s) return s.over or false end end if k:match('^Create') then return function() return stub() end end
 if k:match('^Get') then return function() return 10 end end if k:match('^Is') or k:match('^Does') then return function() return false end end return function() end end}) end
CreateFrame=function(_,name) local f=stub() f.name=name f.shown=name==nil frames[#frames+1]=f if name then _G[name]=f end return f end
UIParent,Minimap,GameTooltip=stub(),nil,stub() local canvas,view=stub(),stub() view.over=true canvas.parent=view
WorldMapFrame=stub() view.parent=WorldMapFrame rawset(WorldMapFrame,'ScrollContainer',view) rawset(WorldMapFrame,'GetCanvas',function() return canvas end)
local focus GetMouseFoci=function() return {focus} end local T=100 GetTime=function() return T end local X=500 GetCursorPosition=function() return X,500 end
C_Timer={NewTimer=function() return {Cancel=function() end} end,After=function() end} IsShiftKeyDown=function() return false end hooksecurefunc=function() end
local icon,catcher,window=stub(),stub(),stub() icon.parent=canvas
ns.Print=function(...) said=table.concat({tostring((...))}," ") end ns.db={tipDoubleClick=true} ns.stops={} ns.MapName=tostring ns.Coords=function() return '' end ns.SetPreview=function(t) got=t end ns.colors=ns.colors or {}
ns.Dest=setmetatable({AtMarker=function() if focus==icon then return {name='Book',mapID=1,x=.1,y=.1} end end,AtCursor=function() return {name='place',mapID=1,x=.5,y=.5} end,IsOpenMapPin=function() return false end},{__index=function() return function() end end})
setmetatable(ns,{__index=function(t,k) if type(k)=='string' and k:match('^%u') and k~='StopAtCursor' and k~='Floors' and k~='Nav' and k~='WalkGrid' and k~='HideLevelPick' then return function() return stub() end end end})
loadf(ADDONDIR..'/MapClicks.lua') local ok,e=pcall(ns.InitMapRouting) if not ok then print('init:',e) end
local ev for _,f in ipairs(frames) do if f.ev.GLOBAL_MOUSE_DOWN then ev=f end end
local function click(f1,f2,dt) focus=f1 ev.sc.OnEvent(ev,'GLOBAL_MOUSE_DOWN','LeftButton') focus=f2 ev.sc.OnEvent(ev,'GLOBAL_MOUSE_UP','LeftButton') T=T+(dt or .2) end
local function case(n,want,f) got=nil T=T+5 X=500 f() local g=got and got.name or 'nothing' print(g==want and 'ok  ' or 'BAD ',n,'->',g) end
case('icon, menu opens before the release is heard','Book',function() click(icon,catcher) click(catcher,catcher) end)
case('icon, menu opens after, closed by the second click','Book',function() click(icon,icon) click(catcher,canvas) end)
case('icon that does nothing on a click','Book',function() click(icon,icon) click(icon,icon) end)
case('icon gone after the first click','Book',function() click(icon,canvas) click(canvas,canvas) end)
case('two slow clicks','nothing',function() click(icon,catcher,1) click(catcher,catcher) end)
case('icon, then a menu row further off','nothing',function() click(icon,catcher) X=540 click(catcher,catcher) click(catcher,catcher) end)
case('double-click on a window over the map','nothing',function() click(window,window) click(window,window) end)
case('icon, then one of our own windows','nothing',function() local o=stub() o.name='OpenMapNavKitX' click(icon,icon) click(o,o) end)
case('map, then a window opens there','nothing',function() click(canvas,window) click(window,window) end)
case('empty map','place',function() ns.StopAtCursor=nil click(canvas,canvas) click(canvas,canvas) end)
-- a double-click that can't do anything says why (fix 10, 2026-12-22)
print('-- why it did nothing')
local function why(n,want,f) said=nil T=T+20 X=500 ns.HideRouteBar() for _,q in ipairs(frames) do if q.name=='OpenMapNavKitRouteBar' then q.shown=false end end f() local ok=want and said and said:find(want,1,true) or (not want and not said) print(ok and 'ok  ' or 'BAD ',n,'->',said or 'silent') end
local function dbl(f) click(f,f) click(f,f) end
why('works: silent',nil,function() dbl(canvas) end)
why('one click on a window: silent',nil,function() click(window,window) end)
window.name='SomeAddonFrame' why('another window in front','SomeAddonFrame is in front',function() dbl(window) end)
why('the same again within 10 s: silent',nil,function() T=T-19 dbl(window) end)
local trip=stub() trip.over=true _G.OpenMapNavKitTripScreen=trip why('our window behind the map','OpenMapNavKitTripScreen',function() dbl(canvas) end)
why('our window really in front: silent',nil,function() dbl(trip) end) _G.OpenMapNavKitTripScreen=nil
local at=ns.Dest.AtCursor ns.Dest.AtCursor=function() return nil end why('no position','no map position',function() dbl(canvas) end)
ns.Dest.AtCursor=function() error('boom') end why('an error','boom',function() dbl(canvas) end) ns.Dest.AtCursor=at
rawset(ns,'Nav',{World=function() return 0,1,1 end}) rawset(ns,'WalkGrid',{On=function() return true end,Has=function() return true end,Reachable=function() return false end})
why('nobody can get there','no way to walk',function() dbl(canvas) end)
C_Map={GetBestMapForUnit=function() return 1 end} C_QuestLog={} ns.Print=function(...) local t={} for i=1,select('#',...) do t[i]=tostring((select(i,...))) end print('   ',table.concat(t,' ')) end
local ok,e=pcall(ns.ProbeUI,'map') print(ok and 'ok  ' or 'BAD ','probe map',e)
