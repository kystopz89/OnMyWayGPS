-- Clear Route in the Trip window: the first click asks, the second within 4 seconds clears (HANDOVER 132)
loadf('eventlib.lua') local BT={} local CF=CreateFrame
CreateFrame=function(kind,...) local f=CF(kind,...) ALLF2=ALLF2 or {} ALLF2[#ALLF2+1]=f f.CreateTexture=function() local t=CF('Texture') t.SetRotation=function() ROT=(ROT or 0)+1 end t.SetTexture=function(s,p) s.p=p end t.SetShown=function(s,v) if s.p and s.p:find('Refresh') then SHOWN=v end end return t end if kind=='Button' then local st=f.SetText f.SetText=function(s,t) s._t=t end f.GetText=function(s) return s._t end f.SetScript=function(s,k,fn) s.scripts=s.scripts or {} s.scripts[k]=fn end BT[#BT+1]=f end return f end
local tm={} C_Timer=C_Timer or {} C_Timer.After=function(s,f) tm[#tm+1]=f end
local ok,e=pcall(function() loadf(ADDONDIR..'/RoutePanel.lua') for k,v in pairs(ns) do if tostring(k):find('InitRoute') or tostring(k):find('ShowTrip') then print('has',k) end end end) print('load',ok,e)
do local o=CreateFrame CreateFrame=function(...) local f=o(...) f.GetHighlightTexture=function() return CF() end f.GetNormalTexture=f.GetHighlightTexture f.GetPushedTexture=f.GetHighlightTexture return f end end ns.TitleBar=function(p) p.navBar=CF() p.navFoot=CF() p.navClose=CF() end ns.AccentRGB=function() return 1,1,1 end ns.AccentFor=ns.AccentRGB for _,k in ipairs{'MakeMovable','StyleIcon','StyleButton','HighlightStop','ThemeLook','PlaceScreenTrip','ArrowButton','MakeScrollBar','KeybindTrip','KeybindSearch','IsAlone','IsKept','ShortTime','HookWindowAlpha','TripScreenShown'} do if not ns[k] then ns[k]=function() return CF() end end end local n=0 ns.ClearRoute=function() n=n+1 ns.Nav.Stop() end
Trip('warmup',0,2250,280,0,2100,300,{more=1}) PUT(0,2250,280) ns.Nav.Start({STOP(0,2100,300,'A')})
for _,k in ipairs{'InitRoutePanel','InitRoutePanel','ShowTripWindow','RefreshRoutePanel'} do if ns[k] then print(k,pcall(ns[k])) end end
local b for _,x in ipairs(BT) do if x._t=='Clear Route' then b=x end end print('button',b and b._t)
if b then local c=b.scripts.OnClick c(b) print('1st click',n,b._t) for _,f in ipairs(tm) do pcall(f) end tm={} print('after 4 s',n,b._t) c(b) c(b) print('two clicks',n,b._t) end
-- the turning arrows in its status line (HANDOVER 133)
local on=false ns.Nav.Recalculating=function() return on end
local function run() ROT,SHOWN=0,nil for _,f in ipairs(ALLF2) do local u=f.scripts and f.scripts.OnUpdate if u then u(f,.6) u(f,.05) end end return ROT,tostring(SHOWN) end
print('at rest',run()) on=true print('recalculating',run()) on=false print('after',run())
