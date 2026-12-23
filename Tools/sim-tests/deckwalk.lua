-- Walking about on a docked zeppelin: "On board" from the platform's edge all over the deck (up to 18 yd to each side of
-- the ship's middle, 30 yd along it), and back on the platform "On the platform" again. It used to be lost about 12 yd
-- from the platform. Without and with Collision Routes.  Run: MAPS=0,1 [GRID=1] py h.py deckwalk.lua
loadf('e2elib.lua') local FL,Nav,AB=ns.Floors,ns.Nav,ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local own,fall=0,false GetUnitSpeed=function() return own end IsFalling=function() return fall end IsSwimming=function() return false end
local log={} ns.Print=function(s) log[#log+1]=s end
local sqrt=math.sqrt
local function tick(n) for _=1,n or 1 do TICK() Upd() ships() end end
local function txt() return (tostring(ArrowF.dist.text):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r','')) end
local function plat(c,x,y,z) for dx=-2,2,2 do for dy=-2,2,2 do local a,r,col=FL.At(c,x+dx,y+dy) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-z)<=4 then return true end end end end return false end
local fails=0
local starts={{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280},{0,-12380,150,1,1430,-4370},{1,1430,-4370,0,-12380,150},{0,2250,280,0,-12380,150},{0,-12380,150,0,2250,280}}
for _,S in ipairs(starts) do
  Nav.Stop() AB.Clear() log={} own=0 fall=false
  PUT(S[1],S[2],S[3]) FL.Track(S[1],S[2]+500,S[3],1,.5,.5) FL.Track(S[1],S[2],S[3],ZONE(S[1],S[2],S[3]),.5,.5)
  Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) local r=Nav.Route()
  local w=r.idx local ride=r.stops[w+1]
  for _=1,300 do tick() if r.paths[w] then break end end
  local cur,ci=nil,2 local steps=0
  while not r.stops[w].waitRide and steps<12000 and r.idx==w do
    local p=r.paths[w] if p then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end own=7 end
    tick() steps=steps+1 end
  own=0 tick(10)
  local t=r.stops[w] local res={}
  local sh for _,q in ipairs(ns.travel.ships) do if q.id==ride.shipId then sh=q end end
  local A=sh.stops[ride.shipFrom] local p=sh.p local bk,bd
  for k=0,#p/3-1 do if p[k*3+3]==A.c then local d=(p[k*3+1]-A.x)^2+(p[k*3+2]-A.y)^2 if not bd or d<bd then bk,bd=k,d end end end
  local ux,uy=p[bk*3+4]-p[bk*3+1],p[bk*3+5]-p[bk*3+2] local L=math.sqrt(ux*ux+uy*uy) ux,uy=ux/L,uy/L
  local function exact(x,y) local a,r,col=FL.At(t.wc,x,y) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-t.wz)<=1 then return true end end return false end
  -- the ship's side: where the platform's cells end first going out square to its line
  local best,be for _,sg in ipairs{1,-1} do local nx,ny=-uy*sg,ux*sg for d=0,20,.5 do if not exact(t.wn+nx*d,t.ww+ny*d) then if not be or d<be then best,be={nx,ny},d end break end end end
  local nx,ny=best[1],best[2]
  local function walkTo(x,y) local P=WHERE() local d=sqrt((x-P.n)^2+(y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) own=7
    for q=1,n do PUT(P.c,P.n+(x-P.n)*q/n,P.w+(y-P.w)*q/n) tick() end own=0 end
  walkTo(t.wn,t.ww) tick(5) local bad,n=0,0 local x,y=t.wn,t.ww local first
  for k=1,60 do x,y=x+nx*.25,y+ny*.25 PUT(t.wc,x,y) tick(3) if txt()=='On board' then break end end
  local ok1=txt()=='On board' local ex,ey=x,y
  local pts={{0,0},{18,0},{18,25},{0,30},{0,-30},{18,-25},{10,0},{-6,20},{0,0}}
  for _,q in ipairs(pts) do local Ao=(A.x-t.wn)*nx+(A.y-t.ww)*ny local mo=(ex-t.wn)*nx+(ey-t.ww)*ny+1 local add=math.max(q[1],mo-Ao) local tx,ty=A.x+nx*add+ux*q[2],A.y+ny*add+uy*q[2] local P=WHERE() local d=sqrt((tx-P.n)^2+(ty-P.w)^2) local m=math.max(1,math.ceil(d/.7)) own=7
    for i=1,m do local X,Y=P.n+(tx-P.n)*i/m,P.w+(ty-P.w)*i/m if not exact(X,Y) then PUT(P.c,X,Y) tick() n=n+1 if txt()~='On board' then bad=bad+1 first=first or string.format('%s at %.0f out, %.0f along',txt(),(X-t.wn)*nx+(Y-t.ww)*ny,(X-A.x)*ux+(Y-A.y)*uy) end end end own=0 tick(20) end
  walkTo(ex,ey) walkTo(t.wn,t.ww) tick(10) local back=txt()
  local ok=ok1 and bad==0 and back=='On the platform' if not ok then fails=fails+1 end
  print((ok and 'ok   ' or 'FAIL ')..ns.OneLine(t.name)..': '..n..' steps on deck, not "On board" on '..bad..(first and ' ('..first..')' or '')..'; back: '..back)
end
print('FAILS '..fails)
