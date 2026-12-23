-- batch I: the walk to a flight master waits there until you're in the air; walking off draws the walk back
-- (batch M: 15 yd now, was 30: 10 yd off still waits, 18 yd off doesn't)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local FN,FW=-441.8,-2596.1 local RN,RW=-894.6,-3773.0
local TAXI=false UnitOnTaxi=function() return TAXI end
local function stops() local a=STOP(1,FN,FW,'Flight master, Crossroads') a.point=nil a.auto=true
  local b=STOP(1,RN,RW,'Fly to Ratchet') b.point=nil b.ride='flight' b.s=120 b.exact=true b.line={{c=1,x=FN,y=FW},{c=1,x=RN,y=RW}}
  return {a,b,STOP(1,RN-60,RW,'Goal')} end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local function start(n,w) TAXI=false Nav.Stop() PUT(1,n+400,w) FL.Track(1,n+500,w,1411,.5,.5) FL.Track(1,n,w,1411,.5,.5)
  local okS,err=pcall(Nav.Start,stops()) if not okS then print('start',err) end local r=Nav.Route() local S=stops() for k,v in pairs(S[1]) do r.stops[1][k]=v end r.stops[2].point=nil for k,v in pairs(S[2]) do r.stops[2][k]=v end PUT(1,n,w) r.paths={}
  for i=1,400 do tick() if DBGI and r.idx~=1 then print('advanced at tick',i,debug.traceback()) DBGI=nil end if r.paths[r.idx]~=nil then break end end return r end
local function txt() local a=ns.ArrowFrame(false) or ns.ArrowFrame() return ns.OneLine((a.name and a.name.text) or '?') end
local function lineEnd(r) local p=r.paths[r.idx] if type(p)~='table' then return tostring(p) end local e=p[#p] return string.format('%d pts ends %.0f yd from him',#p,math.sqrt((e.x-FN)^2+(e.y-FW)^2)) end
for _,st in ipairs{{'trip started 5 yd from him',FN+5,FW},{'trip started 100 yd off',FN+100,FW}} do
  print('== '..st[1]) DBGI=true local r=start(st[2],st[3])
  if st[2]-FN>50 then local p=r.paths[1] local ci=2 for _=1,2000 do local nx=p[ci] if not nx or r.route~=nil then break end local P0=WHERE() local d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) if d<.05 then ci=ci+1 else local s=math.min(d,.7) PUT(1,P0.n+(nx.x-P0.n)/d*s,P0.w+(nx.y-P0.w)/d*s) end tick() if r.stops[1].waitRide then break end end end
  tick(10)
  print('  at him: leg',r.idx,'waiting',tostring(r.stops[1].waitRide),'|',txt())
  check(r.idx==1 and r.stops[1].waitRide,'waits at the flight master')
  check(txt():find('Talk to the flight master',1,true)~=nil,'says Talk to the flight master')
  -- (batch M) 10 yd away still waits; 18 yd away doesn't
  local P0=WHERE() local s0=math.sqrt((P0.n-FN)^2+(P0.w-FW)^2) local function goTo(d) local k=0 while math.sqrt((WHERE().n-FN)^2+(WHERE().w-FW)^2)<d and k<200 do local P=WHERE() PUT(1,P.n+.7,P.w) tick() k=k+1 end end
  goTo(10) tick(10) check(r.idx==1 and r.stops[1].waitRide,'10 yd off: still waiting')
  goTo(18) tick(10) check(r.idx==1 and not r.stops[1].waitRide,'18 yd off: the wait has ended')
  -- walk 40 yd away
  P0=WHERE() for i=1,40 do PUT(1,P0.n+i*.7,P0.w) tick() end tick(30)
  print('  40 yd off: leg',r.idx,'waiting',tostring(r.stops[1].waitRide),'line',lineEnd(r),'|',txt())
  check(r.idx==1 and not r.stops[1].waitRide and type(r.paths[1])=='table','40 yd off: a walk line back to him, not the flight')
  -- back and take off
  P0=WHERE() local back=math.ceil((P0.n-FN-2)/.7) for i=1,back do PUT(1,P0.n-i*.7,P0.w) tick() end tick(10)
  check(r.idx==1 and r.stops[1].waitRide,'back at him: waiting again')
  TAXI=true tick(5) print('  in the air: leg',r.idx,'|',txt())
  check(r.idx==2,'in the air: the flight is the leg')
end
print('FAILS',fails)
