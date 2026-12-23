-- Stayed on the zeppelin past the stop: docked (ride done), then carried on along the ship's line.
-- Every ship, the wrong ship, and a portal to the other continent. MAPS=0,1
loadf('e2elib.lua') local FL,Nav,AB=ns.Floors,ns.Nav,ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local own=0 GetUnitSpeed=function() return own end IsFalling=function() return false end IsSwimming=function() return false end ns.Print=function(s) print('      SAID '..s) end
local function tick() TICK() Upd() ships() end
local function show(tag) local r=Nav.Route() local t={} for i,s in ipairs(r.stops) do t[#t+1]=(i==r.idx and '>' or '')..ns.OneLine(s.name) end local P=WHERE()
  print(string.format('   %-22s you c%d %.0f,%.0f | %s | arrow: %s | plans %d',tag,P.c,P.n,P.w,table.concat(t,' ; '),ns.OneLine(tostring(A and A.name.text)),plans or 0)) end
local PT=Nav.PlanTravel Nav.PlanTravel=function(...) plans=(plans or 0)+1 return PT(...) end
local function sail(L) local A_=AB.Arc(L) local T=A_[#L] local s,v=0,0 local n=0
  while s<T do v=(T-s<v*v/4) and math.max(.4,v-.2) or math.min(27,v+.25) s=math.min(T,s+v*.1) local x,y,c=AB.Spot(L,s) PUT(c,x,y) tick() n=n+1 if MID and s>T*MID then MID=nil show('mid-ride')  end end
  for _=1,60 do tick() end end
local fails=0 local function ok(b,m) if not b then fails=fails+1 end print((b and '   ok    ' or '   FAIL  ')..m) end
local function names() local r=Nav.Route() local t={} for i=r.idx,#r.stops do t[#t+1]=ns.OneLine(r.stops[i].name) end return table.concat(t,' ; ') end
local GOAL={["Undercity"]={2250,280},["Grom'gol"]={-12380,150},["Booty Bay"]={-14290,550},["Orgrimmar"]={1430,-4370},["Ratchet"]={-850,-3700}}
local function board(sh,k,goalAt)
  Nav.Stop() AB.Clear() AB.last=nil for _=1,100 do TICK() ships() end plans=0
  local st=sh.stops[k] local x,y,z=st.x,st.y if sh.k=='zeppelin' then x,y,z=FL.Deck(st.c,st.x,st.y,st.z) end
  PUT(st.c,x,y) FL.Track(st.c,x+500,y,1,.5,.5) if z then FL.OnDeck(st.c,x,y,z) end
  local g=GOAL[goalAt.n] or {goalAt.x+60,goalAt.y+60} Nav.Start({STOP(goalAt.c,g[1],g[2],'Goal')}) A=ns.ArrowFrame() for _=1,20 do tick() end
end
local function on(sh,k) local L=ns.Travel.ShipLine(sh,k,k%#sh.stops+1) PUT(L[1].c,L[1].x,L[1].y) for _=1,30 do tick() end show('on the ship, docked') return L end
for _,sh in ipairs(ns.travel.ships) do for k,st in ipairs(sh.stops) do
  local nxt=k%#sh.stops+1 local to,fac=sh.stops[nxt],nil
  for _,f in ipairs{'Horde','Alliance'} do local a=f:sub(1,1) if st.f:find(a) and to.f:find(a) then fac=fac or f end end
  if fac then UnitFactionGroup=function() return fac end
    print('== '..sh.k..' '..sh.id..' '..st.n..' -> '..to.n..', stayed on') board(sh,k,to)
    local r=Nav.Route() local planned=r.stops[r.idx+1] and r.stops[r.idx+1].shipId==sh.id or r.stops[r.idx].shipId==sh.id
    if not planned then print('   (the trip goes another way: '..names()..')') else
      sail(on(sh,k)) local n0=plans show('docked') plans=0 for _=1,540 do tick() end ok(plans==0,'nothing worked out again while it stands ('..plans..')')
      local far=nxt%#sh.stops+1 MIDTXT=nil
      sail(on(sh,nxt)) show('back / further on') ok(plans==1,'worked out again once ('..plans..')')
      ok(Nav.Route().stops[Nav.Route().idx].shipId or Nav.Route().stops[Nav.Route().idx+1].shipId or #Nav.Route().stops>0 and sh.stops[far].c==to.c,'the way back: '..names())
      ok(not tostring(A.name.text):find('unavailable'),'arrow: '..ns.OneLine(tostring(A.name.text)))
      for _=1,300 do tick() end ok(plans==1,'30 s later still ('..plans..')')
    end end end end
UnitFactionGroup=function() return 'Horde' end
local Z={} for _,x in ipairs(ns.travel.ships) do Z[x.id]=x end
print('== got on the wrong zeppelin: wants Undercity, takes the one to Grom\'gol') board(Z[302],1,Z[302].stops[2]) plans=0
sail(on(Z[285],2)) show('at Grom\'gol') ok(plans>=1 and plans<=2,'worked out again ('..plans..')')
print('== a portal to the other continent on the walk') board(Z[302],1,{n='x',c=1,x=1360,y=-4300}) plans=0 PUT(0,2250,280) for _=1,100 do tick() end show('10 s later') ok(plans==1,'worked out again once ('..plans..')')
PUT(1,1400,-4400) for _=1,100 do tick() end show('and back') ok(plans<=2,'plans '..plans)
print('== zeppelins and boats off: no way back') ns.Travel.Set=ns.Travel.Set local on_=ns.Travel.On ns.Travel.On=function(k) return false end board(Z[302],1,{n='x',c=1,x=1360,y=-4300}) plans=0 PUT(0,2250,280) for _=1,900 do tick() end show('90 s later') ok(plans==1,'worked out again once ('..plans..')') ns.Travel.On=on_
print(fails..' failed')
