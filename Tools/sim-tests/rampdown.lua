-- (batch B) Waiting at a zeppelin's tower: walk back down the ramp from the platform. "On the platform"
-- goes once you're more than 8 yd under it, a new line is worked out back up, it never says "On board"
-- on the way down, and walking that new line up says "On the platform" again.
-- (batch M) the strip (platform cells within 12 yd of the boarding spot) instead of all its cells.
-- (batch H) also: the yards walked past the platform's own cells (a floor within 1 yd of its height in your
-- own 2-yd cell) before the wait ends; the target is under 8.
-- Run: MAPS=0,1 py h.py rampdown.lua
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
local fails=0
local starts={{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280},{0,-12380,150,1,1430,-4370},{1,1430,-4370,0,-12380,150},{0,2250,280,0,-12380,150},{0,-12380,150,0,2250,280}}
local function follow(r,w,maxSteps)
  local cur,ci=nil,2 local steps=0
  while not r.stops[w].waitRide and steps<maxSteps and r.idx==w do
    local p=r.paths[w] if p then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end own=7 end
    tick() steps=steps+1
    if TRACEUP and steps%5==0 then local P=WHERE() local c=FL.Current() local a,rr,col=FL.At(P.c,P.n,P.w) local e=a and FL.Cells(a)[rr*a.wd+col] print(('     up %d: %.1f,%.1f cur %s cell {%s} idx %d nextPt %s'):format(steps,P.n,P.w,tostring(c and c.z),e and table.concat(e,',') or '',ci,tostring(r.nextPt))) end
  end
  own=0 tick(10)
end
for si,S in ipairs(starts) do if not os.getenv('ONLY') or tonumber(os.getenv('ONLY'))==si then
  Nav.Stop() AB.Clear() own=0
  PUT(S[1],S[2],S[3]) FL.Track(S[1],S[2]+500,S[3],1,.5,.5) FL.Track(S[1],S[2],S[3],ZONE(S[1],S[2],S[3]),.5,.5)
  Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) local r=Nav.Route()
  local w=r.idx local ride=r.stops[w+1]
  for _=1,300 do tick() if r.paths[w] then break end end
  follow(r,w,12000)
  local t=r.stops[w] local res={}
  local a1=txt() res[#res+1]=('arrived: "%s"'):format(a1)
  if a1~='On the platform' then fails=fails+1 end
  -- back down the line it came up, point by point (it ends on the platform)
  local p=r.paths[w] local seenBoard,endAt=false,nil
  local walked=0 local edgeAt
  -- (batch M: the strip, the platform's own cells within 12 yd of the boarding spot)
  local function onPlat() local P=WHERE() if (P.n-t.wn)^2+(P.w-t.ww)^2>144 then return false end local a,rr,col=FL.At(P.c,P.n,P.w) local e=a and FL.Cells(a)[rr*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-t.wz)<=1 then return true end end return false end
  for i=#p-1,1,-1 do
    local P=WHERE() local q=p[i] local d=sqrt((q.x-P.n)^2+(q.y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) own=7
    for k=1,n do PUT(P.c,P.n+(q.x-P.n)*k/n,P.w+(q.y-P.w)*k/n) tick() walked=walked+d/n
      if txt()=='On board' then seenBoard=true end
      if not edgeAt and not onPlat() then edgeAt=walked end
      if os.getenv('DBG') and k==n then local P=WHERE() local c=FL.Current() local a,rr,col=FL.At(P.c,P.n,P.w) local e=a and FL.Cells(a)[rr*a.wd+col]
        print(('    %.0f yd: %.1f,%.1f d %.1f cur %s h %s ramp %s wait %s qz %s cell {%s}'):format(walked,P.n,P.w,sqrt((t.wn-P.n)^2+(t.ww-P.w)^2),tostring(c and c.z),tostring(FL.MyHeight()),tostring(t.downRamp),tostring(t.waitRide),tostring(q.z),e and table.concat(e,',') or '')) end
      if not endAt and not t.waitRide then local c=FL.Current() endAt={walked,c and c.z or 'ground',txt(),edgeAt and walked-edgeAt} end
      if endAt then break end
    end
    -- (batch H: stop where the wait ends, so the new line starts where you stand, as it does in game)
    if endAt then break end
    if walked>80 then break end
  end
  own=0 tick(30)
  if seenBoard then fails=fails+1 res[#res+1]='"On board" on the way down: FAIL' end
  if not endAt then fails=fails+1 res[#res+1]='wait never ended in 80 yd: FAIL'
  else res[#res+1]=('wait ended after %.0f yd down (%s yd past the platform\'s cells), floor %s (platform %.1f), text then "%s"; now "%s"'):format(endAt[1],endAt[4] and string.format('%.1f',endAt[4]) or '?',tostring(endAt[2]),t.wz,endAt[3],txt())
    if not endAt[4] or endAt[4]>=8 then fails=fails+1 res[#res+1]='  8 yd or more past the platform: FAIL' end end
  local np=r.paths[w]
  if os.getenv('DBG') and type(np)=='table' then for i,q in ipairs(np) do print(('     np %d: %.1f,%.1f z %s fl %s'):format(i,q.x,q.y,tostring(q.z),tostring(q.fl))) end print('     straight',r.straight[w]) end
  if type(np)=='table' and np~=p then local P=WHERE() local e=np[#np]
    res[#res+1]=('new line: %d points, starts %.0f yd from you, ends z %s at %.0f yd from the spot'):format(#np,sqrt((np[1].x-P.n)^2+(np[1].y-P.w)^2),tostring(e.z),sqrt((e.x-t.wn)^2+(e.y-t.ww)^2))
  else res[#res+1]='no new line: FAIL' fails=fails+1 end
  TRACEUP=os.getenv('DBG') follow(r,w,4000) TRACEUP=nil
  local a3=txt() res[#res+1]=('back up the new line: "%s"'):format(a3)
  if os.getenv('DBG') then local P=WHERE() local c=FL.Current() local np=r.paths[w] res[#res+1]=('  dbg end: d %.1f cur %s h %s unk %s wait %s path %s last z %s'):format(sqrt((t.wn-P.n)^2+(t.ww-P.w)^2),tostring(c and c.z),tostring(FL.MyHeight()),tostring(FL.Unknown()),tostring(t.waitRide),tostring(np and #np),tostring(np and np[#np] and np[#np].z)) end
  if a3~='On the platform' then fails=fails+1 end
  print('== '..ns.OneLine(t.name)..' ('..ns.OneLine(ride.name)..')\n   '..table.concat(res,'\n   '))
  end
end
print('FAILS '..fails)
