-- (batch 52) Modeled boat and zeppelin rides along the client's own ship lines, with the real
-- Navigation.lua, Travel.lua, Floors.lua and Aboard.lua. The game gives no height on this client, so
-- the model's jumps and falls are what IsFalling would say (jump speed 7.96 yd/s up, pull 19.29 yd/s/s).
-- Run: MAPS=0,1 py h.py aboard.lua     env HEIGHT=n tries another height tolerance, KINDS=zeppelin|boat|all,
-- WHO=a list of behaviours (stand,walk,jump,drop,offstand,offrun,offmount,exit,stay)
loadf('e2elib.lua') local FL,Nav,AB=ns.Floors,ns.Nav,ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
if AB and os.getenv('HEIGHT') then AB.HEIGHT=tonumber(os.getenv('HEIGHT')) end
local own,air,swim=0,false,false
GetUnitSpeed=function() return own end IsFalling=function() return air end IsSwimming=function() return swim end
local log={} ns.Print=function(s) log[#log+1]={t=GetTime(),s=s} end
local PP=Nav.PlayerPos local blind=false Nav.PlayerPos=function() if blind then return nil end return PP() end
local G,V=19.29,7.96
local JUMP=2*V/G                                   -- a jump on a flat deck: 0.83 s in the air
local function fallT(h,jump) return jump and (V/G+math.sqrt(2*(V*V/(2*G)+h)/G)) or math.sqrt(2*h/G) end
local sqrt=math.sqrt
-- the line's arc, and the spot `s` along it with `side` yards to its right (straight on past the ends)
local function arc(L) local A={0} for k=2,#L do local a,b=L[k-1],L[k] A[k]=A[k-1]+((a.c==b.c and not a.jump) and sqrt((b.x-a.x)^2+(b.y-a.y)^2) or 0) end return A end
local function at(L,A,s,side,off)   -- (off: yards ahead on the deck, the ship held straight along its piece)
  local k=1 while k<#L-1 and (s>A[k+1] or L[k].jump or L[k].c~=L[k+1].c) do k=k+1 end
  if s<0 then k=1 end
  local a,b=L[k],L[k+1] local len=sqrt((b.x-a.x)^2+(b.y-a.y)^2) local ux,uy=(b.x-a.x)/len,(b.y-a.y)/len
  local d=s-A[k]+(off or 0) return a.x+ux*d-uy*(side or 0),a.y+uy*d+ux*(side or 0),a.c,ux,uy,k end
local function jumpsBetween(L,A,s1,s2) for k=1,#L-1 do if L[k].jump and A[k]>s1 and A[k]<=s2 then return true end end end
local DECK={zeppelin={len=24,wid=8},boat={len=40,wid=10}}
local function profile(Ltot) -- the ship's place over time: speeds up at 2.5, 27 at most, slows at 2 into the dock
  local vmax,acc,dec=27,2.5,2.0 local s,v,t,out=0,0,0,{} out[0]=0
  while s<Ltot do local stop=v*v/(2*dec) if Ltot-s<=stop+0.05 then v=math.max(0.3,v-dec*.1) else v=math.min(vmax,v+acc*.1) end s=math.min(Ltot,s+v*.1) t=t+1 out[t]=s end
  return out,t end
local goal={[0]={["Undercity"]={2250,280},["Grom'gol"]={-12380,150},["Booty Bay"]={-14290,550}},[1]={["Orgrimmar"]={1430,-4370},["Ratchet"]={-960,-3790}}}
local function tick() TICK() Upd() ships() end
local stats={}
local function stat(k,v) stats[k]=stats[k] or {} table.insert(stats[k],v) end
math.randomseed(7)
local function run(sh,si,who)
  local A_,B=sh.stops[si],sh.stops[si%#sh.stops+1]
  Nav.Stop() if AB then AB.Clear() end own,air,swim,blind=0,false,false,false
  local dx,dy,dz=FL.Deck(A_.c,A_.x,A_.y,A_.z) if not dx then dx,dy=A_.x,A_.y end
  PUT(A_.c,dx,dy) FL.Track(A_.c,dx+500,dy,1,.5,.5) if dz and FL.OnDeck then FL.OnDeck(A_.c,dx,dy,dz) end
  local g=goal[B.c][B.n] if not g then return end
  log={} Nav.Start({STOP(B.c,g[1],g[2],'Goal')}) local r=Nav.Route()
  local i=r.idx while r.stops[i] and not r.stops[i].ride do i=i+1 end local ride=r.stops[i]
  if not ride or not ride.line then print('   no ride planned',sh.k,A_.n) return end
  local L=ride.line local A=arc(L) local Ltot=A[#L] local D=DECK[sh.k]
  for _=1,300 do tick() end                    -- (standing on the platform / dock: 30 s)
  local early=r.idx>=i and AB and AB.pin and 'pinned before it left' or nil
  -- onto the deck by its middle: the ship's own point at the dock (the model's deck: +-len/2 along, +-wid/2 across)
  local p0=r.paths[r.idx] local walkIdx=r.idx
  local x0,y0=at(L,A,0,0) local P=WHERE() local d=sqrt((x0-P.n)^2+(y0-P.w)^2) own=7
  for q=1,math.ceil(d/.7) do PUT(A_.c,P.n+(x0-P.n)*q/math.ceil(d/.7),P.w+(y0-P.w)*q/math.ceil(d/.7)) tick() end own=0
  for _=1,50 do tick() end
  local replanned=r.paths[r.idx]~=p0 and r.idx==walkIdx
  if r.idx>walkIdx and r.idx<=i and not early then early='left the walk before it moved' end
  -- the ride
  local prof,T=profile(Ltot) local t0=GetTime()
  local oa,os_=0,0 local tgt,pause=nil,0 local nextJump=3 local offAt,offS,offX,offY,offC,fall=nil
  local boardT,doneT,offT,doneHow,falseOff,maxLine,stopT=nil,nil,nil,nil,nil,0,nil
  local exitDone=false local loadUntil=0 local lastS=0 local oaB=0
  local leaveS=(who:match('^off') and (os.getenv('LEAVE_LEFT') and Ltot-tonumber(os.getenv('LEAVE_LEFT')) or 0.4*Ltot)) or nil
  local function AFTER() if not os.getenv('LEAVE_LEFT') then return end local pth=r.paths[r.idx] local h=FL.Current() local st=r.stops[r.idx]
    local W=WHERE() print(string.format('   AFTER: leg %d/%d %s, floor %s, path %s, straight %s, start %.0f yd from you',r.idx,#r.stops,tostring(st and st.name),h and string.format('%.1f',h.z) or 'ground',
      type(pth)=='table' and (#pth..' pts '..math.floor(Len(pth))..' yd, z1 '..tostring(pth[1].z)) or tostring(pth),tostring(r.straight[r.idx]),
      type(pth)=='table' and math.sqrt((pth[1].x-W.n)^2+(pth[1].y-W.w)^2) or -1))
    for _,m in ipairs(log) do if m.t>=offAt-0.5 then print('   SAID: '..m.s) end end end
  for step=1,T+900 do
    local s=prof[math.min(step,T)] if step>=T and not stopT then stopT=GetTime() end
    if jumpsBetween(L,A,lastS,s) then loadUntil=GetTime()+tonumber(os.getenv("BLIND") or 4) end lastS=s
    blind=GetTime()<loadUntil and not offAt
    -- behaviour on the deck
    own,air,swim=0,false,false
    if who=='walk' or who=='stay' then
      if pause>0 then pause=pause-.1
      else if not tgt then tgt={(math.random()-.5)*D.len,(math.random()-.5)*D.wid} end
        local ex,ey=tgt[1]-oa,tgt[2]-os_ local e=sqrt(ex*ex+ey*ey)
        if e<.7 then oa,os_=tgt[1],tgt[2] tgt=nil pause=math.random()*3 else oa,os_=oa+ex/e*.7,os_+ey/e*.7 own=7 end end
    elseif who=='jump' then local tt=GetTime()-t0 if tt>=nextJump then air=true if tt>=nextJump+JUMP then nextJump=nextJump+3 air=false end end
    elseif who=='drop' then local tt=GetTime()-t0 local dur=fallT(3,true) if tt>=nextJump then air=true if tt>=nextJump+dur then nextJump=nextJump+5 air=false end end
    end
    if who=='stay' and stopT and GetTime()-stopT>20 then own=0 end
    local x,y,c,ux,uy=at(L,A,s,os_,oa)
    -- leaving mid-way: the place stays where you jumped (then you fall, stand or run along the line)
    if leaveS and s>=leaveS and not offAt and not blind then leaveS=s offAt,offX,offY,offC=GetTime(),x,y,c fall=sh.k=='zeppelin' and fallT(40,true) or fallT(6,true) end
    if offAt then
      local tt=GetTime()-offAt
      x,y,c=offX,offY,offC air=tt<fall swim=sh.k=='boat' and tt>=fall
      if tt>=fall and who~='offstand' then local sp=who=='offrun' and 7 or 14 own=sp local ox,oy=at(L,A,leaveS,0) local _,_,_,tux,tuy=at(L,A,leaveS,0)
        x,y=offX+tux*sp*(tt-fall),offY+tuy*sp*(tt-fall) end
    end
    -- leaving at the end toward the exit: walk 25 yd to the stop's spot as the ship comes in (12 yd out)
    if who=='exit' and s>=Ltot-12 then
      exitDone=exitDone or {t=0} exitDone.t=exitDone.t+.1
      local tx,ty=ride.wn,ride.ww local P1=WHERE() local ex,ey=tx-P1.n,ty-P1.w local e=sqrt(ex*ex+ey*ey)
      if e>.7 then x,y=P1.n+ex/e*.7,P1.w+ey/e*.7 own=7 else x,y=tx,ty end c=P1.c
      if P1.c~=ride.wc then x,y,c=at(L,A,s,0) end
    end
    PUT(c,x,y) tick()
    if os.getenv('DBGOFF') and offAt and GetTime()-offAt<3 then local q=AB.pin print('DBGOFF',string.format('%.1f air %s blind %s pin %s pair %s idx %d/%d',GetTime()-offAt,tostring(air),tostring(blind),tostring(q~=nil),q and tostring(q.air) or '-',r.idx,i)) end
    if AB and AB.pin and not boardT then boardT=GetTime()-t0 oaB=oa end
    -- how far the pinned line's start is from the true deck place (where you stood when it pinned)
    if AB and AB.pin and AB.pin.s==ride and not offAt and not blind and not exitDone then local px,py=AB.Deck(ride) if px then local tx,ty=at(L,A,s,0,oaB) local e=sqrt((px-tx)^2+(py-ty)^2) if e>30 and os.getenv('DBG') and not dbg1 then dbg1=1 print('DBG',string.format('s %.0f oa %.1f oaB %.1f sd %.1f off %.1f v %.1f L %.0f deck %.0f,%.0f true %.0f,%.0f me %.0f,%.0f own %s',s,oa,oaB,AB.pin.sd,AB.pin.off,AB.pin.v,Ltot,px,py,tx,ty,WHERE().n,WHERE().w,own)) end maxLine=math.max(maxLine,e) end
      -- (the drawn vehicle: its middle against the model ship's; and you, inside its bow and stern)
      local RM=ns.RideMark local m=RM and RM.Ship(ride) if m then local Z=RM.SIZE[sh.k] local tx,ty=at(L,A,s,Z.left,Z.fwd) local e=sqrt((m.x-tx)^2+(m.y-ty)^2) markMax=math.max(markMax or 0,e) if e>15 then markBad=(markBad or 0)+1 end markN=(markN or 0)+1
        local W=WHERE() local al=(W.n-m.x)*m.ux+(W.w-m.y)*m.uy if math.abs(al)>Z.len/2 then markOut=(markOut or 0)+1 end end end
    if AB and AB.pin==nil and boardT and not offT and r.idx==i then offT=GetTime() end
    if r.idx>i and not doneT then doneT=GetTime() end
    if Nav.Route()~=r then break end
    if offAt and (offT or doneT) and GetTime()-offAt>8 and not doneT then AFTER() break end
    if false then
      if os.getenv('LEAVE_LEFT') then local pth=r.paths[r.idx] local h=FL.Current() local st=r.stops[r.idx]
        local W=WHERE() print(string.format('   AFTER: leg %d/%d %s, floor %s, path %s, straight %s, start %.0f yd from you, stop spot %.0f yd away',r.idx,#r.stops,tostring(st and st.name),h and string.format('%.1f',h.z) or 'ground',
          type(pth)=='table' and (#pth..' pts '..math.floor(Len(pth))..' yd, z1 '..tostring(pth[1].z)) or tostring(pth),tostring(r.straight[r.idx]),
          type(pth)=='table' and math.sqrt((pth[1].x-W.n)^2+(pth[1].y-W.w)^2) or -1, st and st.wn and math.sqrt((st.wn-W.n)^2+(st.ww-W.w)^2) or -1))
        for _,m in ipairs(log) do if m.t>=offAt then print('   SAID: '..m.s) end end end
      break end
    if doneT and GetTime()-doneT>(os.getenv('LEAVE_LEFT') and 9 or 3) then if offAt then AFTER() end break end
  end
  local msg={} for _,m in ipairs(log) do if m.s:match('On board') or m.s:match('Off the') or m.s:match('^At ') then msg[#msg+1]=m.s end end
  local res
  if leaveS then
    local d=offT and (offT-offAt) or doneT and (doneT-offAt)
    local rp for _,m in ipairs(log) do if m.s:match('^Off the') and not rp then rp=m.t-offAt end end
    res=string.format('left mid-way: off after %s s, trip worked out again %s (landed after %.1f s)',d and string.format('%.1f',d) or 'NEVER',rp and string.format('after %.1f s',rp) or 'NEVER',fall)
    stat(who..' replan s',rp or 99)
    stat(who..' off s',d or 99)
  else
    local dl=doneT and stopT and doneT-stopT or doneT and (doneT-(t0+T*.1))
    res=string.format('arrived %s s after it stopped%s',dl and string.format('%.1f',dl) or 'NEVER',offT and ' | FALSE OFF' or '')
    if offT then stat('false off',1) res=res..' ('..tostring(AB.last and AB.last.why)..')' end stat(who..' dock s',dl or 99)
  end
  -- (batch 63) the ship times learned from this ride, against the model's own
  do local all=ns.db.shipTimes and ns.db.shipTimes[GetRealmName and GetRealmName() or '?'] local K=all and all[ride.shipId]
    local d=K and K.ev['d'..tostring(ride.shipFrom)] local a=K and K.ev['a'..tostring(ride.shipTo)]
    if d then stat('learned leave err s',math.abs(d.last.t-t0)) end
    if a and stopT then stat('learned arrive err s',math.abs(a.last.t-stopT)) end
    if not leaveS then stat('learned leave+arrive',(d and 1 or 0)+(a and 1 or 0)) end
    ns.db.shipTimes=nil end
  stat('board s',boardT or 99) if not leaveS then stat(who..' line yd',maxLine) end
  if markN then print(string.format('      vehicle drawn: middle off by %.0f yd at most, over 15 yd in %d of %d readings, you outside it in %d',markMax,markBad or 0,markN,markOut or 0)) markMax,markBad,markN,markOut=nil end
  print(string.format('   %-9s %-10s %-11s -> %-10s board %s s | %s%s%s',who,sh.k,A_.n,B.n,boardT and string.format('%.1f',boardT) or 'NEVER',res,
    early and (' | '..early) or '',(not leaveS and string.format(' | line start off by %.0f yd',maxLine) or '')..(replanned and ' | RE-PLANNED ON DECK' or '')))
end
local kinds=os.getenv('KINDS') or 'all'
local whos={} for w in (os.getenv('WHO') or 'stand,walk,jump,drop,offstand,offrun,offmount,exit,stay'):gmatch('[^,]+') do whos[#whos+1]=w end
print('height tolerance',AB and AB.HEIGHT,'yd = in the air over',AB and string.format('%.2f s',AB.AirLimit()),'; a jump on the deck lasts',string.format('%.2f s',JUMP),', 3 yd down with a jump',string.format('%.2f s',fallT(3,true)))
for _,who in ipairs(whos) do
  for _,sh in ipairs(ns.travel.ships) do if (kinds=='all' or kinds==sh.k) and (sh.k=='zeppelin' or sh.id==241) then
    for si in ipairs(sh.stops) do run(sh,si,who) end end end
end
local keys={} for k in pairs(stats) do keys[#keys+1]=k end table.sort(keys)
for _,k in ipairs(keys) do local v=stats[k] table.sort(v) local s=0 for _,x in ipairs(v) do s=s+x end print(string.format('%-16s n %d  min %.1f  median %.1f  max %.1f',k,#v,v[1],v[math.ceil(#v/2)],v[#v])) end
