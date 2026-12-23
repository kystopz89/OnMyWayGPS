-- learning a flight's path from your own flight (Travel.lua Record, SavePath, FlownLine): a flight flown
-- along a made-up wavy way, saved, thinned, used by the plan; a flight with a gap or a missing start isn't
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local frames={} local CF=CreateFrame CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() CreateFrame=CF
strlower,strtrim=string.lower,function(s) return (s:gsub("^%s+",""):gsub("%s+$","")) end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local T=ns.Travel local out={} ns.Print=function(s) out[#out+1]=s end
local TAXI=false UnitOnTaxi=function() return TAXI end
local function run(dt) for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,dt) end end end
local function key(a,b) for i,n in pairs(ns.travel.nodes) do if n.n:find(a,1,true)==1 and n.f:find('H',1,true) and n.c==1 then a=i end end return a end
local id={} for i,n in pairs(ns.travel.nodes) do if n.f:find('H',1,true) then id[n.n:match('^[^,]+')]=i end end
local A,B,C=id['Thunder Bluff'],id['Orgrimmar'],id['Everlook'] local N=ns.travel.nodes
-- fly a to b (seconds), 100 yd waves beside the straight line; skip = share of the way with no position
local function way(a,b,u) local x,y=a.x+(b.x-a.x)*u,a.y+(b.y-a.y)*u local L=math.sqrt((b.x-a.x)^2+(b.y-a.y)^2) local s=100*math.sin(u*L/300) return x-(b.y-a.y)/L*s,y+(b.x-a.x)/L*s end
local function fly(a,b,from,skip) local L=math.sqrt((b.x-a.x)^2+(b.y-a.y)^2) local steps=math.floor(L/32/.05) PUT(1,a.x,a.y) TAXI=false for _=1,30 do TICK() run(.1) end TAXI=true
 local true_={} for i=math.floor(steps*(from or 0)),steps do local u=i/steps local x,y=way(a,b,u) if not (skip and u>.4 and u<.4+skip) then PUT(1,x,y) end true_[#true_+1]={x=x,y=y} TICK() run(.05) end
 TAXI=false for _=1,30 do TICK() run(.1) end return true_ end
local function off(P,L) local w=0 for _,p in ipairs(P) do local d=1e9 for i=1,#L-1 do local a,b=L[i],L[i+1] local vx,vy=b.x-a.x,b.y-a.y local t=math.max(0,math.min(1,((p.x-a.x)*vx+(p.y-a.y)*vy)/(vx*vx+vy*vy))) d=math.min(d,(p.x-a.x-vx*t)^2+(p.y-a.y-vy*t)^2) end w=math.max(w,d) end return math.sqrt(w) end
check(not T.FlownLine(A,B,1),'nothing learned at first')
local P=fly(N[A],N[B]) for _=1,5 do table.remove(P,1) end   -- (the first quarter second isn't on it)
local L=T.FlownLine(A,B,1) check(L,'a whole flight is saved') local w=L and off(P,L) or 999
print('     ',L and #L,'points,',string.format('%.1f yd off at most,',w),#(ns.db.flightPaths[A..'>'..B] or ''),'bytes') check(w<3,'within 3 yd of the way flown')
ns.db.flightPaths=nil fly(N[A],N[B],0,.2) check(not T.FlownLine(A,B,1),'a gap of a fifth of the way: not saved')
ns.db.flightPaths=nil fly(N[A],N[B],.3) check(not T.FlownLine(A,B,1),'joined a third of the way in: not saved')
-- the plan uses it, for one flight and for one the game flies through (its own whole path wins)
local ok
ns.db.travel=nil ns.db.flightTimes=nil
local from,to={c=1,x=N[A].x,y=N[A].y},{c=1,x=N[C].x,y=N[C].y}
local function ride(f,t) local st=T.Plan(f,t,{allFlights=true,force=true}) for _,s in ipairs(st or {}) do if s.ride=='flight' then return s end end end
fly(N[A],N[B]) L=T.FlownLine(A,B,1) local s=ride(from,{c=1,x=N[B].x,y=N[B].y}) check(s and #s.line==#L and s.line[5].x==L[5].x,'the plan draws the learned path')
s=ride(from,to) local n0=s and #s.line print('     ',s and s.name,n0,'points')
fly(N[A],N[C]) L=T.FlownLine(A,C,1) s=ride(from,to) check(s and L and #s.line==#L and s.line[#L].x==L[#L].x,'a flight straight through draws its own learned path')
out={} T.Command('paths') for _,l in ipairs(out) do print('      '..l) end check(#out>=3,'/omw travel paths lists them')
T.Command('paths clear') check(not T.FlownLine(A,B,1),'/omw travel paths clear forgets them')
print('FAILS',fails)
