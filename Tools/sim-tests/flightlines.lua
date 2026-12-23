-- flights as drawn while you fly them (flight lines as smooth curves): how far the drawn line is from the
-- game's own path (a curve through its path points, from CURVES = a file gen_travel.py --curves wrote),
-- how much of it is dashes on a zoomed-out and a zoomed-in map, whether the dashes lie still, the cost
loadf('lines.lua') local FL,Nav=ns.Floors,ns.Nav
local UP=ArrowF.scripts.OnUpdate
local T=loadfile(os.getenv('CURVES'))()
local TAXI=false UnitOnTaxi=function() return TAXI end
local RF=FINDUP(UP,'COLORS').ride_flight local function colr() return string.format('%.2f %.2f %.2f %.2f',unpack(RF)) end   -- (set by the first look)
local function mine(o) local x,yd,COL={},0,colr() for _,s in ipairs(o) do if s[5]==COL then x[#x+1]=s yd=yd+math.sqrt((s[1]-s[3])^2+(s[2]-s[4])^2) end end return x,yd end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local fails=0 local function check(ok,what) print((ok and '   ok   ' or '   FAIL ')..what) if not ok then fails=fails+1 end end
for _,t in ipairs(T) do local N=ns.travel.nodes local a,b=N[t.a],N[t.b] local f=ns.travel.flights[t.a][t.b]
 local C,A={}, {0} for i=1,#t.p-1,2 do C[#C+1]={c=a.c,x=t.p[i],y=t.p[i+1]} end
 for i=2,#C do A[i]=A[i-1]+math.sqrt((C[i].x-C[i-1].x)^2+(C[i].y-C[i-1].y)^2) end
 C[#C+1]={c=b.c,x=b.x,y=b.y}   -- (the line ends at the flight master himself)
 MAPID=a.c==0 and 1415 or 1414
 local L={} for i=1,#f.p-1,2 do L[#L+1]={c=a.c,x=f.p[i],y=f.p[i+1]} end
 local s1=STOP(a.c,a.x,a.y,'Flight master, '..a.n) s1.point=nil s1.auto=true
 local s2=STOP(b.c,b.x,b.y,'Fly to '..b.n) s2.point=nil s2.ride='flight' s2.s=f.s s2.exact=true s2.line=L
 TAXI=false Nav.Stop() PUT(a.c,a.x,a.y) FL.Track(a.c,a.x+500,a.y,MAPID,.5,.5) FL.Track(a.c,a.x,a.y,ZONE(a.c,a.x,a.y),.5,.5)
 Nav.Start({s1,s2,STOP(b.c,b.x+60,b.y,'Goal')}) local r=Nav.Route()
 for k,v in pairs(s1) do r.stops[1][k]=v end for k,v in pairs(s2) do r.stops[2][k]=v end r.stops[2].point=nil r.stops[1].point=nil r.paths={}
 for _=1,60 do tick() end TAXI=true tick(5)
 print(string.format('== %s -> %s, %d points in the line, %.0f yd, leg %d',a.n,b.n,#L,A[#A],r.idx))
 for _,zoom in ipairs{40,8,2} do WorldMapFrame.ScrollContainer={GetCanvasScale=function() return 1/zoom end}
  local worst,lo,hi,moved,ms,most,looks,prev,mini,none=0,9,0,0,0,0,0,nil,0,0
  for q=1,40 do local s=A[#A]*q/50 local i=1 while A[i+1]<s do i=i+1 end local u=(s-A[i])/(A[i+1]-A[i])
   PUT(a.c,C[i].x+(C[i+1].x-C[i].x)*u,C[i].y+(C[i+1].y-C[i].y)*u) tick(2)
   if r.idx==2 then looks=looks+1 local t0=os.clock() local o=DrawnMap() ms=ms+os.clock()-t0 local m,yd=mine(o) most=math.max(most,#m)
    local share=yd/(A[#A]-s) if (A[#A]-s)/zoom>60 then lo,hi=math.min(lo,share),math.max(hi,share) end   -- (a few dashes say nothing)
    if zoom==8 then worst=math.max(worst,(OffLine(m,C))) end
    -- (the dashes of the last fifth of the flight: the same places at every look?)
    local set={} for k=math.max(2,#m-3),#m do set[#set+1]=string.format('%.0f,%.0f',m[k][1],m[k][2]) end local key=table.concat(set,' ')
    if prev and prev~=key then moved=moved+1 end prev=key
    local mm=mine(DrawnMini()) if #mm==0 then none=none+1 end mini=math.max(mini,(OffLine(mm,C))) end end
  print(string.format('  1 px = %d yd: %d looks, up to %d pieces, %.1f ms a look, dashes cover %.0f-%.0f%%, moved %d times%s | minimap: %.0f yd off at most, %d empty',zoom,looks,most,ms/looks*1000,lo*100,hi*100,moved,zoom==8 and string.format(', %.0f yd off at most',worst) or '',mini,none))
  check(looks==40 and lo>.5 and hi<.67 and moved==0,'dashes even and still') if zoom==8 then check(worst<=6,'on the flight') end end end
print('FAILS',fails)
