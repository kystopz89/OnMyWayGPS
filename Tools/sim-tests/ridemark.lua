-- The vehicle drawn on both maps (RideMark.lua): size, turn, level under your own marker, hidden off
-- the ride; the Deeprun Tram by UnitPosition alone. Run: MAPS=0,1 py h.py ridemark.lua
loadf('e2elib.lua') local FL,Nav,AB,RM=ns.Floors,ns.Nav,ns.Aboard,ns.RideMark
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
local fails=0 local function ok(b,s) if not b then fails=fails+1 end print((b and 'ok    ' or 'FAIL  ')..s) end
local function rec() local o={shown=true} return setmetatable(o,{__index=function(t,k)
  if k=='Show' then return function(s) s.shown=true end end if k=='Hide' then return function(s) s.shown=false end end
  if k=='SetSize' then return function(s,a) s.size=a end end if k=='SetRotation' then return function(s,a) s.rot=a end end
  if k=='SetFrameLevel' then return function(s,a) s.level=a end end if k=='GetFrameLevel' then return function(s) return s.level or 1 end end
  if k=='SetPoint' then return function(s,...) s.pt={...} end end if k=='SetTexture' then return function(s,a) s.tx=a end end
  if k=='CreateTexture' or k=='CreateMaskTexture' then return function() return rec() end end
  if type(k)=='string' and k:match('^%u') then return function() end end end}) end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local CF=CreateFrame CreateFrame=function() return rec() end
Minimap=setmetatable({GetFrameLevel=function() return 4 end,GetWidth=function() return 140 end,GetNumPoints=function() return 0 end,IsVisible=function() return true end,GetFrameStrata=function() return 'LOW' end},{__index=getmetatable(Minimap).__index})
C_Minimap={GetViewRadius=function() return 200 end}
-- a modeled ride, straight along the line, for every ship
local own=0 GetUnitSpeed=function() return own end
for _,sh in ipairs(ns.travel.ships) do
  local line=ns.Travel.ShipLine(sh,1,2) local s={ride=sh.k,line=line,sail=100,wc=1,wn=0,ww=0}
  AB.pin={s=s,sd=300,off=5,k=1,L=AB.Arc(line)[#line],v=20,rest=10}
  local x,y,c,k=AB.Spot(line,300) AB.pin.k=k local m=RM.Ship(s)
  local Z=RM.SIZE[sh.k] local good=m and m.c==c and math.sqrt((m.x-x)^2+(m.y-y)^2)<=30
  ok(good,string.format('%d %s: middle %.0f yd from the deck spot',sh.id,sh.k,m and math.sqrt((m.x-x)^2+(m.y-y)^2) or -1))
  for _,ppy in ipairs{0.35,1,2} do
    RM.Mini(rec(),m,function(n,w) return -(w-y)*ppy,(n-x)*ppy end,{1,1,1},66,0,0,false,0)
    local f=RM.mini local want=math.max(RM.MIN,Z.len*ppy)/RM.MARGIN
    ok(f.shown and math.abs(f.size-want)<.01 and math.abs(f.fill.rot-math.atan2(m.uy,m.ux))<1e-6 and f.level==5 and f.me.level>f.level and f.me.shown,
      string.format('   minimap at %.2f px a yard: %.0f px long, turned %.0f degrees from north, level %d under your arrow %d',ppy,f.size*RM.MARGIN,math.deg(f.fill.rot),f.level,f.me.level)) end
  RM.Mini(rec(),m,function(n,w) return -(w-y),(n-x) end,{1,1,1},66,0,0,true,0) ok(not RM.mini.me.shown,'   minimap add-on zoomed out: its own arrow, not a second one')
  RM.HideMini() ok(not RM.mini.shown,'   hidden')
  -- the world map: a zone 5000 yards across on a canvas 1000 wide, north up
  local canvas={GetWidth=function() return 1000 end,GetHeight=function() return 667 end}
  local host=rec() host.level=60 local pinL=2000 WorldMapFrame.EnumeratePinsByTemplate=function() local d return function() if not d then d=1 return {GetFrameLevel=function() return pinL end} end end end
  local function conv(_,n,w) return .5-(w-y)/5000,.5-(n-x)/3335 end
  RM.World(host,canvas,m,conv,{1,1,1},1,{.5,.5}) local f=RM.world
  ok(math.abs(f.size*RM.MARGIN-math.max(14,Z.len/5))<.05 and math.abs(f.fill.rot-math.atan2(m.uy,m.ux))<.01 and f.level<pinL and not(f.me and f.me.shown),
    string.format('   world map: %.1f px long, turned %.0f, under your pin (%d < %d)',f.size*RM.MARGIN,math.deg(f.fill.rot),f.level,pinL))
  pinL=10 RM.World(host,canvas,m,conv,{1,1,1},1,{.5,.5}) ok(RM.world.me.shown and RM.world.me.level>RM.world.level,'   world map, pin not above: your arrow on top') RM.HideWorld() AB.pin=nil
end
-- the drawn line: through the hull's middle all the way, from its nose, and docked before it leaves
for _,sh in ipairs(ns.travel.ships) do for k=1,#sh.stops do
  local s={ride=sh.k,line=ns.Travel.ShipLine(sh,k,k%#sh.stops+1),sail=100} local L,A=s.line,AB.Arc(s.line) local Z=RM.SIZE[sh.k] local T=A[#L]
  local D=RM.Line(s) local worst,kink,nd,back=0,0,0,0
  for a=0,T,5 do local x,y,c,p=AB.Spot(L,a+.01) AB.pin={s=s,sd=a,off=0,k=p,L=T,v=20,rest=0} local m=RM.Ship(s) if m then
    -- the middle against the drawn line
    local best=1e9 for i=1,#D-1 do local q,r=D[i],D[i+1] if q.c==m.c and r.c==m.c and not q.jump then local vx,vy=r.x-q.x,r.y-q.y local l=vx*vx+vy*vy if l>0 then local t=math.max(0,math.min(1,((m.x-q.x)*vx+(m.y-q.y)*vy)/l)) best=math.min(best,math.sqrt((q.x+vx*t-m.x)^2+(q.y+vy*t-m.y)^2)) end end end
    if a>10 and a<T-20 and not m.jump then worst=math.max(worst,best) end
    if m.done then nd=nd+1 elseif not m.jump then local q=D[m.next] local f=(q.x-m.sx)*(m.sx-m.x)+(q.y-m.sy)*(m.sy-m.y) if f<-1 then back=back+1 end end end end
  AB.pin=nil RM.SetDocked(s) local m=RM.Ship(s) local e=m and math.sqrt((m.x-L[1].x)^2+(m.y-L[1].y)^2) or -1
  ok(worst<6 and back==0 and nd<=14 and m and e<12 and RM.Docked({ride='boat',line=L})==nil,string.format('%d %s from %s: line %.1f yd beside the middle at most, starts backwards %d times, none left the last %d yd, docked middle %.0f yd from the stop point',sh.id,sh.k,sh.stops[k].n,worst,back,nd*5,e)) end end
for _=1,12 do TICK() end ok(RM.Docked(RM.docked)==nil,'docked: gone a second after the last look')
ns.db.rideMark=false do local sh=ns.travel.ships[2] local s={ride=sh.k,line=ns.Travel.ShipLine(sh,1,2)} RM.SetDocked(s) local m=RM.Ship(s) ok(m.sx==m.x and m.sy==m.y,'switched off: the line starts at the middle') RM.Mini(rec(),m,function(n,w) return -(w-m.y),n-m.x end,{1,1,1},66,0,0,false,0) ok(not RM.mini.shown and RM.miniDot.shown,'   no vehicle on the minimap, the dot stays')
  local canvas={GetWidth=function() return 1000 end,GetHeight=function() return 667 end} local function conv(_,n,w) return .5-(w-m.y)/5000,.5-(n-m.x)/3335 end
  RM.World(rec(),canvas,m,conv,{1,1,1},1,{.5,.5}) ok(not RM.world.shown and RM.worldDot.shown,'   nor on the world map, the dot stays') RM.HideWorld() RM.HideMini() ok(not RM.worldDot.shown and not RM.miniDot.shown,'   off the ride: no dot') end ns.db.rideMark=nil
ns.db.rideMarkAlpha=5 ok(RM.Alpha()==1,'alpha kept in range') ns.db.rideMarkAlpha=nil ok(RM.Alpha()==.25,'default '..RM.Alpha())
ns.db.rideMarkColor='Red' ok(RM.RGB({0,0,1})==1,'own color') ns.db.rideMarkColor=nil ok(RM.RGB({0,.5,1})==0,'the line\'s color')
ok(RM.Ship({ride='flight',line={{c=0,x=0,y=0},{c=0,x=9,y=9}}})==nil,'no vehicle for a flight')
-- the tram: standing on the train at Stormwind's end, 12 yd behind its middle, then carried to Ironforge
local d=ns.travel.tram local s={ride='tram',wc=d.b.c,wn=d.b.x,ww=d.b.y,name='Deeprun Tram',toName=d.b.n}
local uy=8.4-12 UnitPosition=function() return 4.5,uy,7,369 end
for _=1,10 do RM.Tram(s) TICK(.1) end local v=0 local worst=0
for _=1,800 do v=math.min(44,v+1.2) uy=math.min(2492.8-12,uy+v*.1) TICK(.1) local m=RM.Tram(s) worst=math.max(worst,math.abs(m.y-(uy+12))) end
local m=RM.Tram(s) ok(worst<3 and m.uy==1 and math.abs(m.y-2492.8)<3,string.format('tram: middle off by %.1f yd at most, heading to Ironforge, ends at %.0f',worst,m.y))
s.wc,s.wn,s.ww=d.a.c,d.a.x,d.a.y ok(RM.Tram(s).uy==-1,'tram the other way')
UnitPosition=function() return 30,uy,7,369 end ok(RM.Tram(s)==nil,'on the tram platform: none')
UnitPosition=function() return nil end ok(RM.Tram(s)==nil,'no position from the game: none')
-- through the real Update: on the tram leg, with no map
UnitPosition=function() return 4.5,1200,7,369 end local PP=Nav.PlayerPos Nav.PlayerPos=function() return nil end
local r=Nav.Route() s.wc,s.wn,s.ww=d.b.c,d.b.x,d.b.y s.mapID,s.x,s.y=1415,.5,.5 for i=#r.stops,1,-1 do r.stops[i]=nil end r.stops[1]=s r.stops[2]={name='Goal',mapID=1415,x=.5,y=.5,wc=0,wn=0,ww=0} r.idx=1
RM.HideMini() for _=1,5 do TICK(.3) Upd() end
ok(not Nav.miniWarned and RM.mini.shown and RM.mini.kind=='tram' and math.abs(RM.mini.size-57.9*.35/.92)<.5,'tram on the minimap through the trip, size '..tostring(RM.mini.size)..' '..tostring(RM.mini.kind))
Nav.PlayerPos=PP Nav.Stop() AB.Clear()
for _,q in ipairs{{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280}} do
  local sh for _,x in ipairs(ns.travel.ships) do if x.id==302 then sh=x end end local st=sh.stops[q[1]==1 and 1 or 2] local x,y,z=FL.Deck(st.c,st.x,st.y,st.z)
  PUT(st.c,x,y) FL.Track(st.c,x+500,y,1,.5,.5) FL.OnDeck(st.c,x,y,z) Nav.Start({STOP(q[4],q[5],q[6],'Goal')}) for _=1,20 do TICK() Upd() end
  local r=Nav.Route() local R=r.stops[r.idx].ride and r.stops[r.idx] or r.stops[r.idx+1]
  RM.docked=nil RM.HideMini() local L=RM.Line(R) local s2={ride='zeppelin',line=R.line} RM.SetDocked(s2) local m=RM.Ship(s2) RM.docked=nil
  local n=0 for d=0,12,.5 do PUT(st.c,x+(m.x-x)*d/12,y+(m.y-y)*d/12) for _=1,2 do TICK() Upd() end end for _=1,5 do TICK() Upd() end
  ok(RM.Docked(R)~=nil and RM.mini.shown and not Nav.miniWarned,st.n..': on the docked ship (arrow "'..ns.OneLine(tostring(ArrowF.dist.text))..'"): marker shown')
  for d=12,0,-.5 do PUT(st.c,x+(m.x-x)*d/12,y+(m.y-y)*d/12) for _=1,2 do TICK() Upd() end end for _=1,15 do TICK() Upd() end
  ok(not RM.Docked(R) and not RM.mini.shown,'   back on the platform ("'..ns.OneLine(tostring(ArrowF.dist.text))..'"): gone') Nav.Stop() end
print(fails..' failed')
