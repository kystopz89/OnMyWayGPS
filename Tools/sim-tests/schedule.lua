-- (batch 63) Ship times learned from rides (Aboard.lua AB.Learn / AB.When): the times of every stop
-- after one ride, the loop's real length after two, a server restart (times that don't fit) starting
-- over, and the trip's time and the compass using them.
-- Run: MAPS=0,1 py h.py schedule.lua
loadf('e2elib.lua') local AB=ns.Aboard
local frames={} local CF=CreateFrame
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua')
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function adv(sec) for _=1,math.floor(sec*10+.5) do TICK() end end
local FR=0.37 GetServerTime=function() return math.floor(GetTime()+1.7e9+FR) end
local fails=0
local function check(name,got,want,tol) local ok=got and math.abs(got-want)<=tol if not ok then fails=fails+1 end
  print(string.format('  %-54s %s  (want %.1f, got %s)',name,ok and 'ok' or 'FAIL',want,got and string.format('%.1f',got) or 'nil')) end
-- the true loop of a ship: leaves stop 1 at tau + n*P; d/a offsets from the data, the real loop P0+extra
local function truth(sh,extra,tau)
  local n=#sh.stops local dep,arr,t={[1]=0},{},0
  for i=1,n do t=t+sh.s[i] local j=i%n+1 arr[j]=t if j~=1 then t=t+sh.d[j] dep[j]=t end end
  local P=t+sh.d[1]+extra
  return function(k,at) -- next leave of stop k at or after `at` (server clock), and its arrival
    local l=tau+dep[k] l=l+math.ceil((at-l)/P)*P return l,l-sh.d[k] end, P
end
local function ship(id) for _,sh in ipairs(ns.travel.ships) do if sh.id==id then return sh end end end
for _,case in ipairs{{302,0},{302,3},{285,-2},{11167,4}} do
  local sh=ship(case[1]) ns.db.shipTimes=nil
  local clock=function() return AB.Clock() end
  adv(1)
  local tau=clock()-500
  local T,P=truth(sh,case[2],tau)
  print(('== %s %s, loop %.0f s (data %+d s)'):format(sh.k,sh.stops[1].n..' - '..sh.stops[2].n,P,case[2]))
  -- a ride from stop 1: it leaves (learned 0.5 s late), reaches stop 2 (1 s early)
  local l1=T(1,clock()) adv(l1-clock()+2) AB.Learn({shipId=sh.id},'d',1,GetTime()-2+0.5)
  local l2,a2=T(2,clock()) adv(a2-clock()+1.5) AB.Learn({shipId=sh.id},'a',2,GetTime()-1.5-1)
  -- 3 loops later: what it says for every stop
  adv(3*P+40)
  for k=1,#sh.stops do local a,l=AB.When({shipId=sh.id,shipFrom=k}) local tl,ta=T(k,clock()+AB.MARGIN)
    check(('one ride, 3 loops on: %s leaves in'):format(sh.stops[k].n),l,tl-clock(),1.5+4.5*math.abs(case[2]))
  end
  -- another ride from stop 1, 8 loops after the first: the loop's length is learned
  local l=T(1,clock()+8*P-3*P) adv(l-clock()+2) AB.Learn({shipId=sh.id},'d',1,GetTime()-2)
  local K=ns.db.shipTimes.r[sh.id]
  check('loop length learned',K.P,P,0.3)
  adv(20*P+77)
  -- (batch H: a stop seen only by its arrival, learned 1 s early, is predicted from it: up to 3.5 s)
  for k=1,#sh.stops do local a,lv,docked=AB.When({shipId=sh.id,shipFrom=k}) local tl,ta=T(k,clock()+AB.MARGIN)
    check(('20 loops later: %s leaves in'):format(sh.stops[k].n),lv,tl-clock(),k==1 and 2.5 or 3.5)
  end
  -- a server restart: the ships start again 100 s off; the next ride's times replace the old
  local T2=truth(sh,case[2],tau+100) local l3=T2(1,clock()) adv(l3-clock()+2) AB.Learn({shipId=sh.id},'d',1,GetTime()-2)
  adv(200)
  local a,lv=AB.When({shipId=sh.id,shipFrom=2}) local tl=T2(2,clock()+AB.MARGIN)
  check('after a restart: the new times',lv,tl-clock(),1.5+math.abs(case[2]))
end
-- (batch H) The real loop shorter than the client data's (the author's Orgrimmar - Undercity zeppelin: 354.6 s against
-- 370), the difference spread over the whole loop. Each stop predicted from its own leaving once seen; a
-- stop seen only by its arrival uses the data's docked time and says it's a guess; the docked time is
-- learned once both are seen.
do local sh=ship(302) ns.db.shipTimes=nil
  local clock=function() return AB.Clock() end
  local f=354.6/370
  local n=#sh.stops local dep,arr,t={[1]=0},{},0
  for i=1,n do t=t+sh.s[i]*f local j=i%n+1 arr[j]=t if j~=1 then t=t+sh.d[j]*f dep[j]=t end end
  local P=t+sh.d[1]*f local tau=clock()-300
  local function T(k,at) local l=tau+dep[k] l=l+math.ceil((at-l)/P)*P return l,l-sh.d[k]*f end
  print(('== real loop %.1f s (data 370), spread over the loop'):format(P))
  -- a ride 1 -> 2, and another from 1 some loops later (the loop is learned)
  local l1=T(1,clock()) adv(l1-clock()+1) AB.Learn({shipId=302},'d',1,GetTime()-1)
  local _,a2=T(2,clock()) adv(a2-clock()+1) AB.Learn({shipId=302},'a',2,GetTime()-1)
  local l=T(1,clock()+5*P) adv(l-clock()+1) AB.Learn({shipId=302},'d',1,GetTime()-1)
  check('loop learned',ns.db.shipTimes.r[302].P,P,0.3)
  adv(2*P+50)
  local a,lv,dk,_,g=AB.When({shipId=302,shipFrom=2}) local tl=T(2,clock()+AB.MARGIN)
  check('Undercity from its arrival + the data\'s docked time',lv,tl-clock(),4)
  if not g then fails=fails+1 print('  FAIL: not marked a guess') end
  -- the old way (from stop 1's leaving and the data's times inside the loop) was this far off:
  print(('  (the data\'s in-loop time for Undercity is %.1f s off the real one)'):format(math.abs((140+60)-dep[2])))
  -- a ride from Undercity: its own leaving is seen; now exact, and the docked time is learned
  local l2=T(2,clock()) adv(l2-clock()+1) AB.Learn({shipId=302},'d',2,GetTime()-1)
  adv(3*P+20)
  a,lv,dk,_,g=AB.When({shipId=302,shipFrom=2}) tl=T(2,clock()+AB.MARGIN)
  check('Undercity from its own leaving',lv,tl-clock(),1.5)
  if g then fails=fails+1 print('  FAIL: still marked a guess') end
  check('Undercity docked time learned',AB.DockTime({shipId=302,shipFrom=2}),sh.d[2]*f,1.5)
  local _,ta=T(2,clock()+AB.MARGIN) check('Undercity "here in"',a,ta-clock(),1.5)
end
-- on a trip: the compass on the way and on the platform, and the trip's time for the ride
do local FL,Nav=ns.Floors,ns.Nav local sh=ship(302) ns.db.shipTimes=nil
  local function tick(n) for _=1,n or 1 do TICK() Upd() end end
  local function name() return (tostring(ArrowF.name.text):gsub('|c%x%x%x%x%x%x%x%x',''):gsub('|r',''):gsub('\n',' / ')) end
  -- learned: it left Undercity (stop 2) 100 s ago
  AB.Learn({shipId=302},'d',2,GetTime()-100)
  local _,_,P0=0,0,370
  Trip('to the tower',0,2250,280,1,1430,-4370,{more=1}) -- (walks there; just to have it planned)
  Nav.Stop() PUT(0,2250,280) FL.Track(0,2250+500,280,1,.5,.5) FL.Track(0,2250,280,ZONE(0,2250,280),.5,.5)
  Nav.Start({STOP(1,1430,-4370,'Goal')}) local r=Nav.Route() tick(50)
  local times=Nav.Times() local ride=r.stops[r.idx+1]
  local a,l=AB.When(ride,times[r.idx])
  print('  on the way: "'..name()..'"')
  check('on the way: the ride counts the wait + its sail',times[r.idx+1],l-times[r.idx]+ride.sail,0.2)
  if not (name():match('Zeppelin leaves in %d+:%d%d') or name():match('Zeppelin here in ~?%d+:%d%d / Leaves in ~?%d+:%d%d')) then fails=fails+1 print('  FAIL: no "Zeppelin leaves in" on the way') end
  -- on the platform
  local A_=sh.stops[2] local dx,dy,dz=FL.Deck(A_.c,A_.x,A_.y,A_.z)
  Nav.Stop() PUT(A_.c,dx,dy) FL.Track(A_.c,dx+500,dy,1,.5,.5) FL.OnDeck(A_.c,dx,dy,dz)
  Nav.Start({STOP(1,1430,-4370,'Goal')}) r=Nav.Route() tick(30)
  print('  on the platform: "'..tostring(ArrowF.dist.text)..'" / "'..name()..'"')
  -- (batch 67: the two times on two lines)
  if not name():match('Zeppelin here in %d+:%d%d / Leaves in %d+:%d%d') and not name():match('Zeppelin here now / Leaves in') then fails=fails+1 print('  FAIL: no times on the platform') end
  -- (batch B) the one docked now is kept past its learned leaving, up to AB.HOLD s: "Leaving now"
  local _,l=AB.When(ride,2-AB.MARGIN) adv(l+3)
  tick(2) print('  3 s past its learned leaving: "'..name()..'"')
  if not name():match('Zeppelin here now / Leaving now') then fails=fails+1 print('  FAIL: not "Leaving now"') end
  adv(AB.HOLD) tick(2) print('  '..(AB.HOLD+3)..' s past: "'..name()..'"')
  if not name():match('Zeppelin here in %d+:%d%d / Leaves in %d+:%d%d') then fails=fails+1 print('  FAIL: not the next one') end
  -- (batch B) seen on board, still docked, 4 s past its learned leaving; it then leaves: learned as leaving
  -- then (not the boarding estimate, up to 6 s earlier)
  local A2=sh.stops[2] local K=ns.db.shipTimes.r[sh.id]
  local _,l2=AB.When(ride,0,0) adv(l2+4) AB.Still(ride,GetTime()) adv(1)
  local q={shipId=sh.id,shipFrom=2,ride='zeppelin',line={{c=0,x=0,y=0},{c=0,x=100,y=0}}}
  AB.still.s=q AB.cand={s=q,c=0,x=1,y=0,t=GetTime()-.3,hits=AB.BOARD_LOOKS-1}
  local old=GetUnitSpeed GetUnitSpeed=function() return 0 end
  local ok=AB.Board(q,0,3,0,0,GetTime()) GetUnitSpeed=old
  local e=K.ev['d2'].last
  check('learned leaving nudged to the last still reading',e.t-(AB.Clock()-GetTime()),GetTime()-1,0.6)
  AB.Clear()
end
-- (batch F) learned times in the plan: the ride is exact (no "~"), its length the learned one, and the
-- plan's time follows the wait for the one you'd catch
do local T,Nav,FL=ns.Travel,ns.Nav,ns.Floors local sh=ship(302) ns.db.shipTimes=nil
  local q={shipId=302,shipFrom=2,shipTo=1,sail=nil}
  local from={c=0,x=2250,y=280} local to={c=1,x=1430,y=-4370}
  local st0=T.Plan(from,to,{}) local r0 for _,x in ipairs(st0 or {}) do if x.ride=='zeppelin' then r0=x end end
  print(('  not learned: zeppelin step exact %s, sail %s'):format(tostring(r0 and r0.exact),tostring(r0 and r0.sail)))
  if not r0 or r0.exact then fails=fails+1 print('  FAIL: not learned yet but exact') end
  AB.Learn({shipId=302},'d',2,GetTime()-100)
  AB.LearnRide({shipId=302,shipFrom=2,shipTo=1,sail=r0.sail},r0.sail+7)
  local st1,tot1=T.Plan(from,to,{}) local r1 for _,x in ipairs(st1 or {}) do if x.ride=='zeppelin' then r1=x end end
  print(('  learned: zeppelin step exact %s, sail %s (data %s), plan %.0f s'):format(tostring(r1 and r1.exact),tostring(r1 and r1.sail),tostring(r1 and r1.dataSail),tot1 or -1))
  if not (r1 and r1.exact and math.abs(r1.sail-(r0.sail+7))<0.01) then fails=fails+1 print('  FAIL: learned ride not exact or not its learned length') end
  -- the same plan 60 s later: the wait is 60 s shorter (or a whole loop longer once it's gone)
  local _,tot2=T.Plan(from,to,{at=60})
  print(('  planned to start 60 s later: %.0f s'):format(tot2 or -1))
  if not (tot2 and tot1 and (math.abs((tot1-tot2)-60)<2 or tot2>tot1)) then fails=fails+1 print('  FAIL: the wait does not follow the times') end
  -- a trip: its zeppelin row in the Trip window has no "~"
  PUT(0,2250,280) FL.Track(0,2250+500,280,1,.5,.5) FL.Track(0,2250,280,ZONE(0,2250,280),.5,.5)
  Nav.Stop() Nav.Start({STOP(1,1430,-4370,'Goal')}) local r=Nav.Route() for _=1,30 do TICK() Upd() end
  local times=Nav.Times() local row
  for i,x in ipairs(r.stops) do if x.ride=='zeppelin' then row=ns.ShortTime(times[i],x.exact) end end
  print('  Trip row time for the zeppelin: "'..tostring(row)..'"')
  if not row or row:find('~') then fails=fails+1 print('  FAIL: "~" on a learned zeppelin') end
  -- a ride timed by you (left, then docked): its length is learned
  ns.db.shipTimes=nil
  local s2={shipId=302,shipFrom=2,shipTo=1,sail=r0.sail,ride='zeppelin',line={{c=0,x=0,y=0},{c=0,x=100,y=0}}}
  AB.pin={s=s2,dep=GetTime()-(r0.sail-3),L=100,sd=100,t=GetTime(),loads={}} AB.Docked('stopped',GetTime())
  print(('  timed ride: learned %.1f s (data %.1f)'):format(AB.RideTime(s2) or -1,r0.sail))
  if not AB.RideTime(s2) or math.abs(AB.RideTime(s2)-(r0.sail-3-AB.DOCK_LAG))>0.1 then fails=fails+1 print('  FAIL: ride length not learned') end
  AB.Clear() Nav.Stop()
end
-- no times known: nil
ns.db.shipTimes=nil check('nothing learned: no times',AB.When({shipId=302,shipFrom=1}) and 1 or 0,0,0)
print('FAILS '..fails)
