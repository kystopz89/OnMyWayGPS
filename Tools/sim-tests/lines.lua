-- what is really drawn on the minimap and the world map while you walk (or ride): how far each drawn
-- piece is from the route's own line, in yards. KIND=walk (default) or ride
local frames0={} local lf=loadf loadf=function(f,...) if not f:match('Navigation.lua$') then return lf(f,...) end
 local cf=CreateFrame CreateFrame=function(...) local q=cf(...) frames0[#frames0+1]=q return q end lf(f,...) CreateFrame=cf end
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local NL=0
local function newline(tag) return setmetatable({tag=tag},{__index=function(t,k) return ({Show=function(s) s.on=true end,Hide=function(s) s.on=false end,
  SetStartPoint=function(s,_,_,x,y) s.x1,s.y1=x,y end,SetEndPoint=function(s,_,_,x,y) s.x2,s.y2=x,y end,
  SetColorTexture=function(s,r,g,b,a) s.col=string.format('%.2f %.2f %.2f %.2f',r,g,b,a or 1) end})[k] or function() end end}) end
local mini,map={},{}
local CF=CreateFrame CreateFrame=function(...) local f=CF(...) rawset(f,'CreateLine',function(s) local l=newline() local host=MAPDRAW and map or mini host[#host+1]=l return l end) return f end
rawset(Minimap,'GetZoom',function() return 0 end) rawset(Minimap,'GetNumPoints',function() return 2 end)
C_Minimap={GetViewRadius=function() return 200 end}
MAPID=1415
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local canvas=CF() rawset(canvas,'GetWidth',function() return 32000 end) rawset(canvas,'GetHeight',function() return 32000 end) rawset(canvas,'GetFrameLevel',function() return 1 end) rawset(canvas,'GetChildren',function() end)
WorldMapFrame=setmetatable({},{__index=function(t,k) return ({IsShown=function() return true end,GetCanvas=function() return canvas end,GetMapID=function() return MAPID end,IsVisible=function() return true end})[k] end})
local Overlay for _,f in ipairs(frames0) do local u=f.scripts.OnUpdate Overlay=Overlay or u and FINDUP(u,'Overlay',3) end assert(Overlay,'no Overlay')
local up=FINDUP(ArrowF.scripts.OnUpdate,'UpdateMini') assert(up,'no UpdateMini')
TOP={[1415]={12000,12000},[1414]={14000,12000}}
function DrawnMini() local P=WHERE() local o={} for _,l in ipairs(mini) do if l.on and l.x1 then local k=200/50 o[#o+1]={P.n+l.y1*k,P.w-l.x1*k,P.n+l.y2*k,P.w-l.x2*k,l.col} end end return o end
function DrawnMap() MAPDRAW=true Overlay() MAPDRAW=nil local T=TOP[MAPID] local o={} for _,l in ipairs(map) do if l.on and l.x1 then o[#o+1]={T[1]+l.y1,T[2]-l.x1,T[1]+l.y2,T[2]-l.x2,l.col} end end return o end
local function seg(px,py,a,b) local vx,vy=b.x-a.x,b.y-a.y local l=vx*vx+vy*vy local t=l>0 and math.max(0,math.min(1,((px-a.x)*vx+(py-a.y)*vy)/l)) or 0 return math.sqrt((px-a.x-vx*t)^2+(py-a.y-vy*t)^2) end
-- furthest a drawn line gets from the points L, and the yards of it more than 5 yd off L
function OffLine(o,L) local worst,yd=0,0 for _,s in ipairs(o) do local len=math.sqrt((s[1]-s[3])^2+(s[2]-s[4])^2) local n=math.max(1,math.ceil(len/4))
  for q=0,n do local x,y=s[1]+(s[3]-s[1])*q/n,s[2]+(s[4]-s[2])*q/n local d=1e9 for i=1,#L-1 do if not L[i].jump and (L[i].c or 0)==(L[i+1].c or 0) then d=math.min(d,seg(x,y,L[i],L[i+1])) end end worst=math.max(worst,d) if d>5 then yd=yd+len/n end end end return worst,yd end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
if (os.getenv('KIND') or 'walk')=='walk' then
local R={{'Brill to Monastery road',0,2250,280,2850,-700},{'Goldshire to Westfall',0,-9460,60,-10500,1040},{'Crossroads to Ratchet',1,-450,-2650,-950,-3700},{'Undercity bank to Apothecarium',0,1595,240,1430,390},{'Brill inn upstairs to gate',0,2264.6,245.4,1870,240}}
for _,r in ipairs(R) do for _,side in ipairs{0,4,12} do MAPID=r[2]==0 and 1415 or 1414
 Nav.Stop() PUT(r[2],r[3],r[4]) FL.Track(r[2],r[3]+500,r[4],1,.5,.5) FL.Track(r[2],r[3],r[4],ZONE(r[2],r[3],r[4]),.5,.5)
 Nav.Start({STOP(r[2],r[5],r[6],'Goal')}) local rt=Nav.Route() for _=1,600 do tick() if type(rt.paths[rt.idx])=='table' then break end end
 local base=rt.paths[rt.idx] if type(base)~='table' or #rt.stops>1 then print(r[1],'no plain walk') else
 local A={0} for i=2,#base do A[i]=A[i-1]+math.sqrt((base[i].x-base[i-1].x)^2+(base[i].y-base[i-1].y)^2) end
 local w1,w2,y1,y2,n,none=0,0,0,0,0,0
 for k=1,900 do local s=k*.7 if s>A[#base]-20 then break end local q=1 while q<#base-1 and A[q+1]<s do q=q+1 end local a,b=base[q],base[q+1] local L=math.max(.01,A[q+1]-A[q]) local t=(s-A[q])/L
  PUT(r[2],a.x+(b.x-a.x)*t-(b.y-a.y)/L*side,a.y+(b.y-a.y)*t+(b.x-a.x)/L*side) tick()
  if Nav.Route()~=rt then break end
  if rt.paths[rt.idx]==base and k%5==0 then n=n+1 local o=DrawnMini() if #o==0 then none=none+1 end local w,y=OffLine(o,base) w1=math.max(w1,w) y1=y1+y
   w,y=OffLine(DrawnMap(),base) w2=math.max(w2,w) y2=y2+y end end
 print(string.format('%-31s %2d yd beside | minimap: furthest from the line %.0f yd, %.1f yd of it >5 off on average | world map: %.0f yd, %.1f | %d looks, %d empty',r[1],side,w1,y1/math.max(1,n),w2,y2/math.max(1,n),n,none)) end end end
end
if os.getenv('KIND')=='ride' then
local goal={[0]={["Undercity"]={2250,280},["Grom'gol"]={-12380,150}},[1]={["Orgrimmar"]={1430,-4370}}}
for _,sh in ipairs(ns.travel.ships) do if sh.k=='zeppelin' then for si,A in ipairs(sh.stops) do local B=sh.stops[si%#sh.stops+1]
 Nav.Stop() local dx,dy,dz=FL.Deck(A.c,A.x,A.y,A.z) PUT(A.c,dx,dy) FL.Track(A.c,dx+500,dy,1,.5,.5) FL.OnDeck(A.c,dx,dy,dz)
 local g=goal[B.c][B.n] Nav.Start({STOP(B.c,g[1],g[2],'Goal')}) local r=Nav.Route() for _=1,300 do tick() end
 local i=r.idx while r.stops[i] and not r.stops[i].ride do i=i+1 end local ride=r.stops[i]
 print('==',sh.id,A.n,'->',B.n,'waiting at the tower: pieces on the minimap',#DrawnMini())
 local L=ride.line local n,none,w1,w2,y1,y2,back,lastd=0,0,0,0,0,0,0,nil
 -- the line the drawing may follow: the ride, then the walks after it
 for k=1,#L-1 do local a,b=L[k],L[k+1] if not a.jump and a.c==b.c then MAPID=a.c==0 and 1415 or 1414 local d=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) local N=math.max(1,math.ceil(d/1.8))
  for q=1,N do local o=3 PUT(a.c,a.x+(b.x-a.x)*q/N-(b.y-a.y)/math.max(d,.01)*o,a.y+(b.y-a.y)*q/N+(b.x-a.x)/math.max(d,.01)*o) tick()
   if r.idx==i and q%5==0 and (r.aboard==ride or (ns.Aboard and ns.Aboard.Pinned(ride))) then local key={} n=n+1
    local all={} for _,z in ipairs(L) do all[#all+1]=z end all[#all].jump=all[#all].jump
    local function ridesonly(o) local x={} for _,s in ipairs(o) do if s[5]==RC then x[#x+1]=s end end return x end
    RC=string.format('%.2f %.2f %.2f %.2f',unpack(FINDUP(Overlay,'COLORS').ride_zeppelin))
    local m=ridesonly(DrawnMini()) if #m==0 then none=none+1 end
    local goalp={c=B.c,x=ride.wn or B.x,y=ride.ww or B.y} local LL={} for _,z in ipairs(L) do LL[#LL+1]=z end LL[#LL+1]=goalp
    local w,y=OffLine(m,LL) w1=math.max(w1,w) y1=y1+y
    w,y=OffLine(ridesonly(DrawnMap()),LL) w2=math.max(w2,w) y2=y2+y
    end end end end
 print(string.format('    on board: %d looks, %d with no ride line on the minimap | furthest off the ride line: minimap %.0f yd (%.1f), world map %.0f yd (%.1f)',n,none,w1,y1/math.max(1,n),w2,y2/math.max(1,n)))
 for _=1,60 do tick() end print('    docked: leg',r.idx,'of',#r.stops,'pieces on the minimap',#DrawnMini()) if r.idx==i then local p=ns.Aboard.pin print('    still on board after 3 s:',p and string.format('deck %.0f of %.0f, speed %.1f',p.sd,p.L,p.v) or 'no pin') for _=1,100 do tick() end print('    after 8 s: leg',r.idx) end
 end end end
end
