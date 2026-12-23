-- how long after a zeppelin starts moving "Arrives in" shows, with a trip and without; and whether
-- walking or riding along under a ship's line ever counts as being on board
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local own=0 GetUnitSpeed=function() return own end
local goal={[0]={["Undercity"]={2250,280},["Grom'gol"]={-12380,150}},[1]={["Orgrimmar"]={1430,-4370}}}
local function leave(sh,si,trip,acc)
 local A,B=sh.stops[si],sh.stops[si%#sh.stops+1] Nav.Stop() local dx,dy,dz=FL.Deck(A.c,A.x,A.y,A.z) PUT(A.c,dx,dy) FL.Track(A.c,dx+500,dy,1,.5,.5) FL.OnDeck(A.c,dx,dy,dz)
 local g=goal[B.c][B.n] Nav.Start({STOP(B.c,g[1],g[2],'Goal')}) local r=Nav.Route() local i=r.idx while r.stops[i] and not r.stops[i].ride do i=i+1 end local L=r.stops[i].line
 if not trip then Nav.Stop() end
 for _=1,200 do TICK() Upd() ships() end
 local k,d,v=1,0,0 PUT(L[1].c,L[1].x,L[1].y) for _=1,80 do TICK() Upd() ships() end
 for s=1,400 do v=math.min(18,v+acc*.1) d=d+v*.1 local a,b=L[k],L[k+1] local len=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
  while d>len do d=d-len k=k+1 a,b=L[k],L[k+1] len=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
  PUT(a.c,a.x+(b.x-a.x)*d/len,a.y+(b.y-a.y)*d/len) TICK() Upd() ships()
  if ns.Travel.InTransit() then return s*.1 end end end
for _,acc in ipairs{3,50} do for _,trip in ipairs{true,false} do local t={} for _,sh in ipairs(ns.travel.ships) do if sh.k=='zeppelin' then for si in ipairs(sh.stops) do t[#t+1]=string.format('%.1f',leave(sh,si,trip,acc) or -1) end end end
 print(acc==3 and 'slow start' or 'full speed at once',trip and 'with a trip   ' or 'without a trip','seconds until known:',table.concat(t,'  ')) end end
-- on the ground along each ship's line at your own speed (7 and 14 yd/s), with small position hiccups
for _=1,100 do TICK() ships() end
local bad=0 for _,sp in ipairs{7,14} do own=sp for _,sh in ipairs(ns.travel.ships) do for q=1,#sh.p-5,3 do local a,b={sh.p[q],sh.p[q+1],sh.p[q+2]},{sh.p[q+3],sh.p[q+4],sh.p[q+5]} if a[3]==b[3] then
 local len=math.sqrt((a[1]-b[1])^2+(a[2]-b[2])^2) if len>1 and len<3000 then for s=0,math.min(len,200),sp*.1 do local w=(s*7)%3<1 and .3 or 0 PUT(a[3],a[1]+(b[1]-a[1])*(s+w)/len,a[2]+(b[2]-a[2])*(s+w)/len) TICK() ships() if ns.Travel.InTransit() then bad=bad+1 end end end end end end end
print('on foot or mounted along the ships\' lines: counted as on board',bad,'times')
