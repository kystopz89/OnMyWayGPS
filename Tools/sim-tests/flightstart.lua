-- a route set in flight: what the trip starts with (HANDOVER 130)
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local frames={} local CF=CreateFrame CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end
local HK={} hooksecurefunc=function(n,f) HK[n]=f end TakeTaxiNode=function() end loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() CreateFrame=CF hooksecurefunc=nil
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local T=ns.Travel ns.Print=function(s) end
local TAXI=false UnitOnTaxi=function() return TAXI end
local function run(dt) for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,dt) end end end
local id={} for i,n in pairs(ns.travel.nodes) do if n.f:find('H',1,true) then id[n.n:match('^[^,]+')]=i end end
local N=ns.travel.nodes local a,b=N[id['Thunder Bluff']],N[id['Orgrimmar']]
local P0=T.Plan T.Plan=function(f,t,o) o=o or {} o.allFlights=true return P0(f,t,o) end
local function show(w) local o={} for i,s in ipairs(Nav.Route().stops) do o[#o+1]=(i==Nav.Route().idx and '>' or '')..(s.ride or 'walk')..':'..(s.name or ''):gsub('\n',' ') end print('FLT',w,table.concat(o,' | ')) end
-- 1: no trip, fly, set a route halfway
PUT(1,a.x,a.y) for _=1,30 do TICK() run(.1) end TAXI=true for _=1,30 do TICK() run(.1) end
local x,y=a.x+(b.x-a.x)*.6,a.y+(b.y-a.y)*.6 PUT(1,x,y) for _=1,5 do TICK() run(.1) end
Nav.Start({STOP(1,1560,-4390,'Valley')}) show('set in flight, no trip before') for _=1,20 do TICK() Upd() run(.1) end show('2 s later')
-- 2: a trip with a flight, then add a stop / start again in the air
Nav.Stop() TAXI=false PUT(1,a.x+40,a.y) for _=1,30 do TICK() run(.1) end Nav.Start({STOP(1,1560,-4390,'Valley')}) show('set on the ground') TAXI=true for _=1,30 do TICK() Upd() run(.1) end show('took off')
PUT(1,x,y) for _=1,5 do TICK() Upd() run(.1) end Nav.PlanTravel() show('worked out again in the air') Nav.Start({STOP(1,1560,-4390,'Valley')}) show('new route set in the air')

-- 3 (HANDOVER 132): the flight picked on the flight map, then a route set, changed, or another flight taken than the trip's own
local tn={} NumTaxiNodes=function() return #tn end TaxiNodeName=function(i) return tn[i] end TaxiNodeGetType=function(i) return i==1 and 'CURRENT' or 'REACHABLE' end
local function fly(from,to,share) TAXI=false PUT(1,from.x+5,from.y) for _=1,120 do TICK() run(.1) if Nav.Route() then Upd() end end tn={from.n,to.n} if HK.TakeTaxiNode then HK.TakeTaxiNode(2) end TAXI=true for _=1,5 do TICK() run(.1) if Nav.Route() then Upd() end end PUT(1,from.x+(to.x-from.x)*share,from.y+(to.y-from.y)*share) for _=1,5 do TICK() run(.1) if Nav.Route() then Upd() end end end
local cr=N[id['Crossroads']] Nav.Stop() print('hook',HK.TakeTaxiNode~=nil)
fly(a,b,.6) Nav.Start({STOP(1,1560,-4390,'Valley')}) show('picked: set in flight') for _=1,20 do TICK() Upd() run(.1) end show('picked: 2 s later') Nav.PlanTravel() show('picked: worked out again')
local r=Nav.Route() local s1=r.stops[r.idx] print('FLT','line points',s1.line and #s1.line,'secs',s1.s) PUT(1,b.x,b.y) TAXI=false for _=1,20 do TICK() run(.1) Upd() end show('landed')
Nav.Stop() PUT(1,a.x+40,a.y) for _=1,30 do TICK() run(.1) end Nav.Start({STOP(1,1560,-4390,'Valley')}) show('trip by Orgrimmar') fly(a,cr,.5) show('took the Crossroads flight instead')
PUT(1,cr.x,cr.y) TAXI=false for _=1,20 do TICK() run(.1) Upd() end show('landed at the Crossroads')
Nav.Stop() Nav.Start({STOP(1,cr.x+60,cr.y+60,'near the Crossroads')}) fly(cr,a,.5) show('a walk, then a flight by hand') PUT(1,a.x,a.y) TAXI=false for _=1,20 do TICK() run(.1) Upd() end show('landed at Thunder Bluff')
