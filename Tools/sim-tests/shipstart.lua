-- (batch H) A trip started on a zeppelin: (a) standing on the docked zeppelin beside its platform, (b) riding
-- one between its towers. The trip's first step must be that ride, from the stop it left to its next, and
-- the rest is planned from there (it used to be a walk from wherever the ship was).
-- Run: MAPS=0,1 GRID=1 py h.py shipstart.lua
loadf('e2elib.lua') local FL,Nav,AB=ns.Floors,ns.Nav,ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local own=0 GetUnitSpeed=function() return own end IsFalling=function() return false end IsSwimming=function() return false end
ns.Print=function() end
local sqrt=math.sqrt
local function tick(n) for _=1,n or 1 do TICK() Upd() ships() end end
local function txt() return (tostring(ArrowF.dist.text):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','')) end
local function name() return (tostring(ArrowF.name.text):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''):gsub('\n',' / ')) end
local fails=0
local function ship(id) for _,sh in ipairs(ns.travel.ships) do if sh.id==id then return sh end end end
local function exact(c,x,y,z) local a,r,col=FL.At(c,x,y) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-z)<=1 then return true end end return false end
-- goals: Orgrimmar's gate for the Undercity zeppelin, Brill for the Orgrimmar one
local cases={{302,2,1,1430,-4370},{302,1,0,2250,280},{285,1,1,1430,-4370},{285,2,0,-12380,150}}
for _,C in ipairs(cases) do
  local sh=ship(C[1]) local k=C[2] local st=sh.stops[k]
  local dx,dy,dz=FL.Deck(st.c,st.x,st.y,st.z)
  -- (a) docked: on the ship's side, 3 yd past the platform's cells
  local p=sh.p local bk,bd
  for q=0,#p/3-1 do if p[q*3+3]==st.c then local d=(p[q*3+1]-st.x)^2+(p[q*3+2]-st.y)^2 if not bd or d<bd then bk,bd=q,d end end end
  local ux,uy=p[bk*3+4]-p[bk*3+1],p[bk*3+5]-p[bk*3+2] local L=sqrt(ux*ux+uy*uy) ux,uy=ux/L,uy/L
  local best,be for _,sg in ipairs{1,-1} do local nx,ny=-uy*sg,ux*sg for d=0,20,.5 do if not exact(st.c,dx+nx*d,dy+ny*d,dz) then if not be or d<be then best,be={nx,ny},d end break end end end
  Nav.Stop() AB.Clear() own=0
  PUT(st.c,dx,dy) FL.Track(st.c,dx+500,dy,1,.5,.5) FL.OnDeck(st.c,dx,dy,dz) tick(5)
  local x,y=dx+best[1]*(be+3),dy+best[2]*(be+3)
  own=7 for q=1,6 do PUT(st.c,dx+(x-dx)*q/6,dy+(y-dy)*q/6) tick() end own=0 tick(10)
  Nav.Start({STOP(C[3],C[4],C[5],'Goal')}) local r=Nav.Route() tick(20)
  local t=r.stops[r.idx]
  local ok=t.ride=='zeppelin' and t.shipFrom==k and txt()=='On board'
  print(('== %s, docked: first step %s (%s), from stop %s; "%s" / %s%s'):format(st.n,tostring(t.name),tostring(t.startedOn),tostring(t.shipFrom),txt(),name(),ok and '' or '  FAIL'))
  if not ok then fails=fails+1 end
  local n=0 for _ in ipairs(r.stops) do n=n+1 end
  -- (b) riding: 300 yd out along its line toward the next stop, carried at 12 yd/s with your own speed 0
  Nav.Stop() AB.Clear() own=0
  local line=ns.Travel.ShipLine(sh,k,k%#sh.stops+1)
  local A=AB.Arc(line)
  local function at(s) return AB.Spot(line,s) end
  local s0=250 local px,py,pc=at(s0) PUT(pc,px,py) tick(5)
  for q=1,30 do local qx,qy,qc=at(s0+q*1.2) PUT(qc,qx,qy) tick() end
  Nav.Start({STOP(C[3],C[4],C[5],'Goal')}) r=Nav.Route()
  for q=31,60 do local qx,qy,qc=at(s0+q*1.2) PUT(qc,qx,qy) tick() end
  t=r.stops[r.idx]
  ok=t.ride=='zeppelin' and t.shipFrom==k and AB.Pinned(t)
  print(('   riding: first step %s (%s), from stop %s, pinned %s; "%s" / %s%s'):format(tostring(t.name),tostring(t.startedOn),tostring(t.shipFrom),tostring(AB.Pinned(t)),txt(),name(),ok and '' or '  FAIL'))
  if not ok then fails=fails+1 end
end
print('FAILS '..fails)
