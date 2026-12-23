-- (batch 52) The walk to a zeppelin tower or boat dock waits there for the ride: arriving, standing on
-- the platform, stepping onto the docked ship and walking away and back don't move the trip on or make a
-- new line; the ship moving off with you on it does. Then a trip started on the platform itself.
-- Run: MAPS=0,1 py h.py wait.lua
loadf('e2elib.lua') local FL,Nav,AB=ns.Floors,ns.Nav,ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local own=0 GetUnitSpeed=function() return own end IsFalling=function() return false end IsSwimming=function() return false end
local log={} ns.Print=function(s) log[#log+1]=s end
local sqrt=math.sqrt
local function tick(n) for _=1,n or 1 do TICK() Upd() ships() end end
local function walkTo(c,x,y) own=7 local P=WHERE() local d=sqrt((x-P.n)^2+(y-P.w)^2) local n=math.max(1,math.ceil(d/.7))
  for q=1,n do PUT(c,P.n+(x-P.n)*q/n,P.w+(y-P.w)*q/n) tick() end own=0 end
local starts={{0,2250,280,1,1430,-4370},{1,1430,-4370,0,2250,280},{0,-12380,150,1,1430,-4370},{1,1430,-4370,0,-12380,150},{0,2250,280,0,-12380,150},{0,-12380,150,0,2250,280}}
for _,S in ipairs(starts) do
  Nav.Stop() AB.Clear() log={} own=0
  PUT(S[1],S[2],S[3]) FL.Track(S[1],S[2]+500,S[3],1,.5,.5) FL.Track(S[1],S[2],S[3],ZONE(S[1],S[2],S[3]),.5,.5)
  Nav.Start({STOP(S[4],S[5],S[6],'Goal')}) local r=Nav.Route()
  local w=r.idx local ride=r.stops[w+1]
  if not (ride and ride.ride=='zeppelin') then print('no zeppelin next',S[2],S[3]) else
  -- walk the line to its end
  for _=1,300 do tick() if r.paths[w] then break end end
  local cur,ci=nil,2 local steps=0
  while not r.stops[w].waitRide and steps<12000 and r.idx==w do
    local p=r.paths[w] if p then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end own=7 end
    tick() steps=steps+1 end
  own=0
  local t=r.stops[w]
  local res={string.format('%-26s walked %4.0f yd, waiting %s',ns.OneLine(t.name),steps*.7,tostring(t.waitRide))}
  -- standing on the platform 30 s, onto the docked zeppelin (its own point), 30 s there
  local p0=r.paths[w] tick(300)
  res[#res+1]=string.format('platform 30 s: idx %s, new line %s',r.idx==w and 'same' or 'MOVED',r.paths[w]~=p0 and 'YES' or 'no')
  local L=ride.line walkTo(L[1].c,L[1].x,L[1].y) local P=WHERE() local dd=sqrt((P.n-t.wn)^2+(P.w-t.ww)^2) tick(300)
  res[#res+1]=string.format('on deck (%.0f yd off) 30 s: idx %s, new line %s, waiting %s',dd,r.idx==w and 'same' or 'MOVED',r.paths[w]~=p0 and 'YES' or 'no',tostring(t.waitRide))
  -- walk 80 yd off and back
  local bx,by=t.wn+80,t.ww walkTo(L[1].c,bx,by) tick(80)
  local off={wait=t.waitRide,line=r.paths[w]~=p0}
  walkTo(L[1].c,t.wn,t.ww) tick(60)
  res[#res+1]=string.format('80 yd away: waiting %s, new line %s; back: waiting %s',tostring(off.wait),off.line and 'yes' or 'NO',tostring(t.waitRide))
  -- onto the deck again, then it leaves with you on it
  walkTo(L[1].c,L[1].x,L[1].y) tick(20)
  local A={0} for k=2,#L do A[k]=A[k-1]+((L[k-1].c==L[k].c and not L[k-1].jump) and sqrt((L[k].x-L[k-1].x)^2+(L[k].y-L[k-1].y)^2) or 0) end
  local v,s,k,t0,bt=0,0,1,GetTime(),nil
  for _=1,200 do v=math.min(27,v+.25) s=s+v*.1 while k<#L-1 and s>A[k+1] do k=k+1 end local a,b=L[k],L[k+1] local len=A[k+1]-A[k]
    if not a.jump and len>0 then PUT(a.c,a.x+(b.x-a.x)*(s-A[k])/len,a.y+(b.y-a.y)*(s-A[k])/len) end tick() if r.idx>w and not bt then bt=GetTime()-t0 end end
  res[#res+1]=string.format('it leaves: on board after %s s, pinned %s',bt and string.format('%.1f',bt) or 'NEVER',tostring(AB.Pinned(ride)))
  local said={} for _,m in ipairs(log) do if m:match('^At ') or m:match('On board') then said[#said+1]=m end end
  print('== '..table.concat(res,'\n   ')) print('   said: '..table.concat(said,' / ')) end
end
-- a trip started on the platform: the ride is the first leg, the compass points at where it leaves
Nav.Stop() AB.Clear()
local Z=ns.travel.ships for _,sh in ipairs(Z) do if sh.k=='zeppelin' then local A_=sh.stops[1] local dx,dy,dz=FL.Deck(A_.c,A_.x,A_.y,A_.z)
  Nav.Stop() PUT(A_.c,dx,dy) FL.Track(A_.c,dx+500,dy,1,.5,.5) FL.OnDeck(A_.c,dx,dy,dz)
  local B=sh.stops[2] Nav.Start({STOP(B.c,B.x+(B.c==1 and 60 or -60),B.y,'Goal')}) local r=Nav.Route() tick(20)
  local a=ns.ArrowFrame(false) print(string.format('== on the platform at %s: leg 1 %s | compass "%s" / "%s"',A_.n,ns.OneLine(r.stops[r.idx].name),
    tostring(a.dist.text),ns.OneLine(tostring(a.name.text))))
  walkTo(A_.c,dx+150,dy+40) tick(10) print(string.format('   150 yd off: leg 1 now %s (%d stops)',ns.OneLine(r.stops[r.idx].name),#r.stops))
end end
