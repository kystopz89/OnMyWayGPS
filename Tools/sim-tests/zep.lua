loadf('eventlib.lua') local AB=ns.Aboard for _,sh in ipairs(ns.travel.ships) do if sh.id==302 then local n=0 for i=1,#sh.stops do n=n+(sh.s[i] or 0)+(sh.d[i] or 0) print('stop',i,sh.stops[i].n,'s',sh.s[i],'d',sh.d[i]) end print('loop by the data',n) end end
local function E(k,n,t) return {kind=k,k=n,t=t} end local function ev(a,b) return {first=a,last=b or a} end
local last=1797964151.595 local clock GetRealmName=function() return 'R' end AB.Clock=function() return clock end
-- what was known before the last ride (his saved times without it): P not timed yet, P2 as saved
for _,P2 in ipairs{356.2449105249511,false} do ns.db.shipTimes={R={[302]={at=1797916347.491,P2=P2 or nil,ev={d2=ev(E('d',2,1797903582.674221)),a1=ev(E('a',1,1797903686.469)),d1=ev(E('d',1,1797916218.389)),a2=ev(E('a',2,1797916347.491))}}}}
 clock=last-100 local a,l=AB.When({shipId=302,shipFrom=2}) print('P2',P2,string.format('predicted leaving %.1f s before the real one',100-l)) end
