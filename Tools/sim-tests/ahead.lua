-- needs "Nav.RA_=RideAhead" added before "local function Overlay()" in a copy of Navigation.lua (ADDON=that copy)
loadf('e2elib.lua') Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local Nav,FL=ns.Nav,ns.Floors GetUnitSpeed=function() return 0 end
local RA=Nav.RA_
local r=Nav.Route() print('idx',r.idx,r.stops[r.idx].name) local ride=r.stops[r.idx] local L=ride.line
print('waiting on the platform: first point drawn',RA(ride),'of',#L)
local bad,n=0,0 for k=1,#L-1 do local a,b=L[k],L[k+1] if not a.jump and a.c==b.c then local d=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) local m=math.max(1,math.ceil(d/1.8)) for q=1,m do PUT(a.c,a.x+(b.x-a.x)*q/m,a.y+(b.y-a.y)*q/m) TICK() Upd() if r.stops[r.idx]==ride and r.aboard then n=n+1 local g=RA(ride) if math.abs(g-(k+1))>1 then bad=bad+1 if bad<6 then print('at',k,'draws from',g) end end end end else PUT(b.c,b.x,b.y) end end
print('steps on board',n,'line starting elsewhere than just ahead',bad)
