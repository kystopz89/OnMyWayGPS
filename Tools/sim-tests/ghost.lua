-- 1.0.0: no new trips or stops as a ghost, the held trip comes back; the compass after a stopped route; a picked level's name.
-- Run: py h.py ghost.lua
loadf('eventlib.lua') local Nav=ns.Nav local bad=0 local function chk(n,v) if not v then bad=bad+1 end print((v and 'ok   ' or 'FAIL ')..n) end
local T={} C_Timer={After=function(s,f) T[#T+1]=f end} local function run() for k=1,3 do local q=T T={} for _,f in ipairs(q) do f() end end end
UnitName=function() return 'Tester' end GetRealmName=function() return 'R' end
loadf(ADDONDIR..'/Stops.lua')
local f=io.open(ADDONDIR..'/Core.lua') local src=f:read('*a'):gsub('\r','') f:close()
local a,b=src:find('function ns.RouteMulti',1,true),src:find('function ns.ClearRoute()',1,true)
ns.OneLine=function(s) return s end ns.MapName=function() return 'Map' end
assert(loadstring('local ns=... '..src:sub(a,b-1)))(ns)
local GHOST,said=false,nil UnitIsGhost=function() return GHOST end ns.Problem=function(s) said=s end ns.Print=function() end
ns.PointName=function(m,x,y,l) return 'Map point, '..(l or 'plain') end
C_DeathInfo={GetCorpseMapPosition=function(m) if m==1420 then local s=STOP(0,2150,300,'c') return {x=s.x,y=s.y} end end}
C_Map.GetBestMapForUnit=C_Map.GetBestMapForUnit or function() return 1420 end
loadf(ADDONDIR..'/Corpse.lua')
local function S(n,x,y,m) local s=STOP(0,x,y,n) s.point=nil for k,v in pairs(m or {}) do s[k]=v end return s end
PUT(0,2250,280) TICK()
ns.RouteTo(S('A',2100,300)) chk('alive: a trip starts',Nav.Route() and Nav.Route().stops[1].name=='A' and not said)
ns.AddStopSmart(S('x',2000,300,{point=true,placeLabel='Bridge'})) local l=Nav.Route().stops chk('added stop keeps its level name',l[#l].name=='Map point, Bridge' and l[#l].placeLabel=='Bridge')
GHOST=true FIRE('PLAYER_ALIVE') run()
chk('ghost: way to the body',ns.CorpseRunActive() and Nav.Route() and Nav.Route().stops[1].name=='Your body' and ns.CorpseRunHeld()==2)
local body=Nav.Route()
said=nil ns.RouteTo(S('B',2000,300)) chk('Route Here refused, and says why',Nav.Route()==body and said and said:find('ghost'))
said=nil ns.AddStopSmart(S('C',2000,300)) chk('Add Stop refused',#body.stops==1 and said)
said=nil ns.AddToRoute(S('C',2000,300)) chk('Add to Route refused',#body.stops==1 and said)
ns.stops={S('P',2000,300)} said=nil ns.GoStops() chk('Go refused, the planned stops stay',Nav.Route()==body and #ns.stops==1 and said) ns.stops={}
GHOST=false FIRE('PLAYER_UNGHOST') run()
chk('alive again: the trip is back',Nav.Route() and Nav.Route().stops[1].name=='A' and #Nav.Route().stops==2)
said=nil ns.RouteTo(S('D',2000,300)) chk('and new trips work',Nav.Route().stops[1].name=='D' and not said)
ns.RouteTo(nil)
-- planned stop names
Nav.Stop() ns.AddStop(S('x',2000,300,{point=true,placeLabel='Bridge'})) chk('planned stop keeps its level name',ns.stops[1].name=='Map point, Bridge') ns.stops={}
-- the compass
ns.db.arrowAlways=true Nav.Start({S('E',2100,300)}) local arrow for _,x in ipairs(ALLF) do if rawget(x,'tripBtn') then arrow=x end end
if not arrow then print('no compass in this stub') else
 arrow.stopped={t=GetTime()} arrow.stoppedAt=GetTime() Nav.Start({S('F',2100,300)}) chk('a new trip ends the Route stopped notice',arrow.stopped==nil and arrow.stoppedAt==nil) end
print('FAILS',bad)
