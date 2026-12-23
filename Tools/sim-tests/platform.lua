-- (batch 63) Waiting at a zeppelin tower: the compass says "On the platform" there, "On board" once you
-- step off the platform's floor onto the docked ship (beside it), back to "On the platform" when you
-- step back, and a fall off the edge isn't "On board".
-- Run: MAPS=0,1 py h.py platform.lua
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
  local a1=txt() res[#res+1]=('arrived: "%s"'):format(a1)
  if a1~='On the platform' then fails=fails+1 end
  -- the ship: the nearest spot off the platform's floor, on the side away from the platform's middle
  -- (batch B: off the platform toward where the ship lies, square to its line at the stop; any other
  -- side may be the ramp, which is not the ship)
  local P=WHERE() local best
  local sh for _,q in ipairs(ns.travel.ships) do if q.id==ride.shipId then sh=q end end
  local A=sh.stops[ride.shipFrom] local p=sh.p local bk
  for k=0,#p/3-1 do if p[k*3+3]==A.c and math.abs(p[k*3+1]-A.x)<.5 and math.abs(p[k*3+2]-A.y)<.5 then bk=k end end
  local ux,uy=p[bk*3+4]-p[bk*3+1],p[bk*3+5]-p[bk*3+2] local L=math.sqrt(ux*ux+uy*uy) ux,uy=ux/L,uy/L
  for d=3,20 do for _,sg in ipairs{1,-1} do local x,y=t.wn-uy*d*sg,t.ww+ux*d*sg
    if not best and not plat(t.wc,x,y,t.wz) then best={x,y,d} end end end
  -- walk there (on the platform's height: the tracker keeps the floor across a gap)
  local function walkTo(x,y) local P=WHERE() local d=sqrt((x-P.n)^2+(y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) own=7
    for q=1,n do PUT(P.c,P.n+(x-P.n)*q/n,P.w+(y-P.w)*q/n) tick() end own=0 end
  walkTo(best[1],best[2]) tick(10)
  if os.getenv('DBG') then local h=FL.MyHeight() local c=FL.Current() print('  dbg wait',t.waitRide,'onShip',t.onShip,'h',h,'cur',c and c.z,'wz',t.wz,'unk',FL.Unknown()) end
  local a2=txt() res[#res+1]=('onto the ship (%d yd off the spot): "%s", idx %s'):format(best[3],a2,r.idx==w and 'same' or 'MOVED')
  if a2~='On board' then fails=fails+1 end
  walkTo(t.wn,t.ww) tick(10)
  local a3=txt() res[#res+1]=('back on the platform: "%s"'):format(a3)
  if a3~='On the platform' then fails=fails+1 end
  -- a fall off the edge: 3 s in the air, then on the ground at the same spot
  walkTo(best[1],best[2]) fall=true tick(30) fall=false tick(10)
  local a4=txt() res[#res+1]=('fell off the edge: "%s"'):format(a4)
  if a4=='On board' or a4=='On the platform' then fails=fails+1 end
  print('== '..ns.OneLine(t.name)..' ('..ns.OneLine(ride.name)..')\n   '..table.concat(res,'\n   '))
end
print('FAILS '..fails)
