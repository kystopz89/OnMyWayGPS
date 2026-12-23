-- (batch B) A trip that starts on a zeppelin's platform (the ride is its first leg): "On the platform",
-- "On board" on the docked ship, "On the platform" back on it, and down the ramp the trip is worked out
-- again with the walk back up first (it used to say "On the platform" all the way down).
-- Run: MAPS=0,1 GRID=1 py h.py ridefirst.lua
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
local function plat(c,x,y,z) for dx=-2,2,2 do for dy=-2,2,2 do local a,r,col=FL.At(c,x+dx,y+dy) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-z)<=4 then return true end end end end return false end
local function walkTo(x,y) local P=WHERE() local d=sqrt((x-P.n)^2+(y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) own=7
  for q=1,n do PUT(P.c,P.n+(x-P.n)*q/n,P.w+(y-P.w)*q/n) tick() end own=0 end
local fails=0
local starts={{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280},{0,-12380,150,1,1430,-4370},{1,1430,-4370,0,-12380,150},{0,2250,280,0,-12380,150},{0,-12380,150,0,2250,280}}
for si,S in ipairs(starts) do if not os.getenv('ONLY') or tonumber(os.getenv('ONLY'))==si then
  Nav.Stop() AB.Clear() own=0
  PUT(S[1],S[2],S[3]) FL.Track(S[1],S[2]+500,S[3],1,.5,.5) FL.Track(S[1],S[2],S[3],ZONE(S[1],S[2],S[3]),.5,.5)
  Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) local r=Nav.Route()
  local w=r.idx local ride=r.stops[w+1] local walk=r.stops[w]
  for _=1,300 do tick() if r.paths[w] then break end end
  -- up to the platform along the line
  local cur,ci=nil,2 local steps=0
  while not r.stops[w].waitRide and steps<12000 and r.idx==w do
    local p=r.paths[w] if p then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end own=7 end
    tick() steps=steps+1 end
  own=0 tick(10)
  local up=r.paths[w]
  local res={}
  -- a new trip from here: the ride is its first leg
  walkTo(walk.wn,walk.ww) tick(5)
  Nav.Stop() AB.Clear()
  Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) r=Nav.Route()
  local t=r.stops[r.idx]
  for _=1,20 do tick() end
  res[#res+1]=('first leg: %s; on the platform: "%s" (%s)'):format(t.ride or 'walk',txt(),name())
  if not (t.ride=='zeppelin' and txt()=='On the platform') then fails=fails+1 res[#res+1]='  FAIL' end
  -- onto the ship
  local sh for _,q in ipairs(ns.travel.ships) do if q.id==t.shipId then sh=q end end
  local A=sh.stops[t.shipFrom] local p=sh.p local bk
  for k=0,#p/3-1 do if p[k*3+3]==A.c and math.abs(p[k*3+1]-A.x)<.5 and math.abs(p[k*3+2]-A.y)<.5 then bk=k end end
  local ux,uy=p[bk*3+4]-p[bk*3+1],p[bk*3+5]-p[bk*3+2] local L=sqrt(ux*ux+uy*uy) ux,uy=ux/L,uy/L
  local best for d=3,20 do for _,sg in ipairs{1,-1} do local x,y=walk.wn-uy*d*sg,walk.ww+ux*d*sg
    if not best and not plat(walk.wc,x,y,walk.wz) then best={x,y,d} end end end
  walkTo(best[1],best[2]) tick(10)
  res[#res+1]=('onto the ship: "%s" (%s)'):format(txt(),name())
  if txt()~='On board' then fails=fails+1 res[#res+1]='  FAIL' end
  walkTo(walk.wn,walk.ww) tick(10)
  res[#res+1]=('back on the platform: "%s"'):format(txt())
  if txt()~='On the platform' then fails=fails+1 res[#res+1]='  FAIL' end
  -- down the ramp: the way up, backwards
  local walked,seenBoard=0,false
  for i=#up-1,1,-1 do
    local P=WHERE() local q=up[i] local d=sqrt((q.x-P.n)^2+(q.y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) own=7
    for k=1,n do PUT(P.c,P.n+(q.x-P.n)*k/n,P.w+(q.y-P.w)*k/n) tick() walked=walked+d/n if txt()=='On board' then seenBoard=true end end
    if os.getenv('DBG') then local Q=WHERE() local c=FL.Current() local a,rr,col=FL.At(Q.c,Q.n,Q.w) local e=a and FL.Cells(a)[rr*a.wd+col]
      local ramp=false if e then for j=1,#e do if e[j]<walk.wz-4 and e[j]>walk.wz-12 then ramp=true end end end
      print(('    %.0f yd: qz %s cur %s plat %s ramp(own) %s down %s cell {%s} txt %s'):format(walked,tostring(q.z),tostring(c and c.z),tostring(plat(Q.c,Q.n,Q.w,walk.wz)),tostring(ramp),tostring(t.boardAt and t.boardAt.downRamp),e and table.concat(e,',') or '',txt())) end
    if r.stops[r.idx] and not r.stops[r.idx].ride then break end
    if walked>80 then break end
  end
  own=0 tick(30)
  local c=FL.Current() local nt=r.stops[r.idx]
  if os.getenv('DBG') then local np=r.paths[r.idx] local Q=WHERE() print('    at',Q.n,Q.w,'before replan z?') if type(np)=='table' then for i,q in ipairs(np) do if i<=4 or i==#np then print(('     np %d: %.1f,%.1f z %s'):format(i,q.x,q.y,tostring(q.z))) end end end end
  res[#res+1]=('down the ramp %.0f yd (floor %s): first leg now %s, "%s"'):format(walked,tostring(c and c.z or 'ground'),nt and (nt.ride or 'walk') or '?',txt())
  if seenBoard or not nt or nt.ride or txt()=='On the platform' then fails=fails+1 res[#res+1]='  FAIL' end
  print('== '..ns.OneLine(walk.name)..' ('..ns.OneLine(ride.name)..')\n   '..table.concat(res,'\n   '))
end end
print('FAILS '..fails)
