-- batch I: arriving at people: 8 yd flat, talk/target within 40 yd by id or name; a quest dialog alone doesn't count
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local PN,PW=-380,-2700 local ID=99999
local G={} UnitGUID=function(u) return G[u] end local NM={} UnitName=function(u) return NM[u] or 'x' end
local function person() local S=STOP(1,PN,PW,'Quest Title') S.point=nil S.npc=ID S.npcName='Test Person' S.quest=1 return S end
local function start(n,w,keep) if not keep then ns.db.metById=nil end Nav.Stop() PUT(1,n,w) FL.Track(1,n+500,w,1411,.5,.5) FL.Track(1,n,w,1411,.5,.5)
  Nav.Start({person(),STOP(1,PN-300,PW,'After')}) local r=Nav.Route() for _=1,400 do tick() if r.paths[r.idx]~=nil then break end end return r end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
-- 1. walk the line in: where does it end?
local r=start(PN+150,PW+40) local p=r.paths[1] local at
if type(p)=='table' then local ci=2 for _=1,3000 do if r.idx~=1 then break end local nx=p[ci] if not nx then break end
  local P0=WHERE() local d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) if d<.05 then ci=ci+1 else local s=math.min(d,.7) PUT(1,P0.n+(nx.x-P0.n)/d*s,P0.w+(nx.y-P0.w)/d*s) end
  tick() if r.idx~=1 then local P1=WHERE() at=math.sqrt((P1.n-PN)^2+(P1.w-PW)^2) end end end
print(string.format('walked in: stop ended %s yd from the person',at and string.format('%.1f',at) or 'never'))
check(at and at>6 and at<=8.5,'ends about 8 yd from the person')
-- 2. standing 7 yd beside, still
r=start(PN,PW+7) tick(20) check(r.idx==2,'7 yd beside the person: arrived')
r=start(PN,PW+11) tick(20) check(r.idx==1,'11 yd beside: not yet')
-- 3. 30 yd off: a quest dialog alone doesn't end it; targeting them does
r=start(PN+30,PW) tick(5) check(r.idx==1,'30 yd off: still on')
G.npc='Creature-0-1-2-3-'..ID..'-0' FIRE('QUEST_DETAIL') tick() check(r.idx==1,'quest dialog alone: still on')
FIRE('GOSSIP_SHOW') tick() check(r.idx==2,'talking (gossip) to them 30 yd off: done')
G.npc=nil
r=start(PN+30,PW) tick(5) G.target='Creature-0-1-2-3-'..ID..'-0' FIRE('PLAYER_TARGET_CHANGED') tick() check(r.idx==2,'targeting them 30 yd off: done')
-- 4. by name: another id on this server
r=start(PN+30,PW) tick(5) G.target='Creature-0-1-2-3-12345-0' NM.target='Somebody Else' FIRE('PLAYER_TARGET_CHANGED') tick() check(r.idx==1,'someone else targeted: still on')
NM.target='Test Person' FIRE('PLAYER_TARGET_CHANGED') tick() check(r.idx==2,'same name, other id: done')
G.target=nil NM.target=nil
-- 5. too far: 50 yd
r=start(PN+50,PW) tick(5) G.target='Creature-0-1-2-3-'..ID..'-0' FIRE('PLAYER_TARGET_CHANGED') tick() check(r.idx==1,'targeting them 50 yd off: still on') G.target=nil
-- 6. remembered where you met them: the next stop for them ends there
r=start(PN+30,PW) tick(5) G.target='Creature-0-1-2-3-'..ID..'-0' FIRE('PLAYER_TARGET_CHANGED') tick() G.target=nil
local m=ns.db.metById and ns.db.metById[1] and ns.db.metById[1]['c'..ID]
print('remembered', m and table.concat(m,' ') or 'nothing')
r=start(PN+150,PW+40,true) local s=r.stops[1] print(string.format('stop now at %.1f,%.1f (data %d,%d)',s.wn,s.ww,PN,PW))
check(math.abs(s.wn-(PN+30))<1 and math.abs(s.ww-PW)<1,'stop moved to where you met them')
-- 7. a map point keeps its own rule
Nav.Stop() PUT(1,PN,PW+7) Nav.Start({STOP(1,PN,PW,'Pt'),STOP(1,PN-300,PW,'After')}) r=Nav.Route() for _=1,400 do tick() if r.paths[r.idx]~=nil then break end end tick(20)
print('map point, 7 yd beside: idx',r.idx)
print('FAILS',fails)
