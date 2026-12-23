-- (batch M) Waiting for a ride, step off in 8 directions at the stop's height, then walk back.
-- Zeppelins (all six tower platforms): "On the platform" only on the strip (the platform's own cells within
-- 12 yd of the boarding spot); the wait ends within 8 yd past the strip (or "On board" on the ship's side);
-- the floor tracker keeps the platform's height, the new line starts up there and is under 40 yd; walking
-- back onto the boarding spot says "On the platform" again. Boats: the wait ends 20 yd from the dock's spot, or On board over the berth (the spot itself is in it).
-- Run: MAPS=0,1 py h.py sidestep.lua   (ONLY=n for one start, DBG=1 for more)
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
local function follow(r,w,maxSteps)
  local cur,ci=nil,2 local steps=0
  while not r.stops[w].waitRide and steps<maxSteps and r.idx==w do
    local p=r.paths[w] if p then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end own=7 end
    tick() steps=steps+1
  end
  own=0 tick(10)
end
local function onStrip(t,P) local a,rr,col=FL.At(P.c,P.n,P.w) local e=a and FL.Cells(a)[rr*a.wd+col]
  if (P.n-t.wn)^2+(P.w-t.ww)^2>144 then return false end
  for j=1,e and #e or 0 do if math.abs(e[j]-t.wz)<=1 then return true end end return false end
local starts={{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280},{0,-12380,150,1,1430,-4370},{1,1430,-4370,0,-12380,150},{0,2250,280,0,-12380,150},{0,-12380,150,0,2250,280},
  {1,-956,-3754,0,-14297,530,'boat'},{0,-14297,530,1,-956,-3754,'boat'}}
local fails=0
local function F(msg) fails=fails+1 return msg..': FAIL' end
for si,S in ipairs(starts) do if not os.getenv('ONLY') or tonumber(os.getenv('ONLY'))==si then
  local head
  local res={}
  for ang=0,315,45 do
    Nav.Stop() AB.Clear() own=0
    PUT(S[1],S[2],S[3]) FL.Track(S[1],S[2]+500,S[3],1,.5,.5) FL.Track(S[1],S[2],S[3],ZONE(S[1],S[2],S[3]),.5,.5)
    Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) local r=Nav.Route()
    local w=r.idx
    for _=1,300 do tick() if r.paths[w] then break end end
    follow(r,w,12000)
    local t=r.stops[w] local ride=r.stops[w+1]
    head=head or ('== '..ns.OneLine(t.name)..' ('..ns.OneLine(ride and ride.name or '?')..')')
    local boat=S[7]=='boat'
    local P0=WHERE()
    local a0=txt()
    local line=('ang %3d: arrive "%s" %.1f yd from the spot'):format(ang,a0,sqrt((P0.n-t.wn)^2+(P0.w-t.ww)^2))
    if a0~=(boat and 'At the dock' or 'On the platform') then line=line..' '..F('arrival') end
    if not boat and sqrt((P0.n-t.wn)^2+(P0.w-t.ww)^2)>12.5 then line=line..' '..F('arrived off the strip') end
    local dx,dy=math.cos(math.rad(ang)),math.sin(math.rad(ang))
    local walked,endAt,lastStrip=0,nil,{n=P0.n,w=P0.w}
    for k=1,60 do
      local P=WHERE() PUT(P.c,P.n+dx*.7,P.w+dy*.7) own=7 tick() walked=walked+.7
      local P2=WHERE()
      if not boat and onStrip(t,P2) then lastStrip={n=P2.n,w=P2.w} end
      if not t.waitRide then local c=FL.Current()
        local past=sqrt((P2.n-lastStrip.n)^2+(P2.w-lastStrip.w)^2)
        local fromSpot=sqrt((P2.n-t.wn)^2+(P2.w-t.ww)^2)
        endAt=('wait ended %.1f yd out (%s), floor %s'):format(walked,boat and ('%.1f yd from the dock spot'):format(fromSpot) or ('%.1f yd past the strip'):format(past),tostring(c and c.z or 'ground'))
        if boat and (fromSpot>21.5 or fromSpot<18) then endAt=endAt..' '..F('not at 20 yd') end
        if not boat and past>8 then endAt=endAt..' '..F('8 yd or more past the strip') end
        if not boat and not (c and c.z and math.abs(c.z-t.wz)<=6) then endAt=endAt..' '..F('tracker not up top') end
        break end
      if txt()=='On board' then endAt=('On board after %.1f yd'):format(walked) break end
    end
    own=0 tick(40)
    local np=r.paths[w]
    local more=''
    if endAt and endAt:sub(1,4)=='wait' then
      if type(np)=='table' then
        local L=0 for i=2,#np do L=L+sqrt((np[i].x-np[i-1].x)^2+(np[i].y-np[i-1].y)^2) end
        more=(' | new line %.0f yd, starts z %s'):format(L,tostring(np[1].z))
        if not boat and (L>40 or not (np[1].z and math.abs(np[1].z-t.wz)<=6)) then more=more..' '..F('new line not from up top or 40+ yd') end
      elseif boat and np==false then more=' | no line (stepped off the pier into the sea: no walking way, as before)'
      else more=' | '..F('no new line ('..tostring(np)..')') end
      for k=1,80 do local P=WHERE() local d=sqrt((t.wn-P.n)^2+(t.ww-P.w)^2) if d<.5 then break end local m=math.min(d,.7) PUT(P.c,P.n+(t.wn-P.n)/d*m,P.w+(t.ww-P.w)/d*m) own=7 tick() end
      own=0 tick(30)
      more=more..(' | back on the spot: "%s"'):format(txt())
      if txt()~=(boat and 'On board' or 'On the platform') then more=more..' '..F('back') end
    elseif not endAt then endAt=F('no end in 42 yd') end
    res[#res+1]=line..'\n      '..endAt..more
  end
  print(head..'\n   '..table.concat(res,'\n   '))
end end
print('FAILS '..fails)
