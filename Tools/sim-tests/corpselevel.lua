-- Corpse run: the body's stop takes the floor you died on, so no level picker; a floor not known (just logged in)
-- still asks; a /reload as a ghost keeps it; open ground never asks. Collision Routes on.  Run: MAPS=0 py h.py corpselevel.lua
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav ns.db.walkGrid=true ns.WalkGrid.Load()
Trip('warmup',0,2250,280,0,2100,300,{more=1}) ns.Print=function() end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local ghost=false UnitIsGhost=function() return ghost end UnitName=function() return 'Test' end GetRealmName=function() return 'r' end
local later C_Timer={After=function(_,f) later=f end}
local function load() local F local CF=CreateFrame CreateFrame=function(...) local f=CF(...) F=f f.SetScript=function(_,k,h) f['h'..k]=h end return f end loadf(ADDONDIR..'/Corpse.lua') CreateFrame=CF return function(ev) F.hOnEvent(F,ev) end end
local fire=load()
local px,py,pm local PM=C_Map.GetPlayerMapPosition
C_Map.GetPlayerMapPosition=function(m,u) local p=PM(m,u) p.GetXY=function(q) return q.x,q.y end return p end
C_DeathInfo={GetCorpseMapPosition=function(m) if m==pm then return {x=px,y=py} end end}
local function die(x,y,z,known) Nav.Stop() PUT(0,x,y) FL.Track(0,x+500,y,1420,.5,.5) FL.Track(0,x,y,1420,.5,.5) if known then FL.Landed(0,x,y,z) end
 pm,px,py=Nav.PlayerPos() fire('PLAYER_DEAD') end
local function run() ghost=true PUT(0,2300,400) FL.Track(0,2300,400,1420,.5,.5) fire('PLAYER_ALIVE') if later then later() later=nil end for _=1,40 do TICK() Upd() end
 local r=Nav.Route() local s=r and r.stops[r.idx] local i=Nav.LevelInfo() ghost=false return s,i end
local function done() fire('PLAYER_UNGHOST') Nav.Stop() end
die(2265,243,41,true) local s,i=run() check(s and s.name=='Your body' and s.below and math.abs(s.below-41)<1 and not i,'died upstairs in the Brill inn: goes upstairs, no picker (level '..tostring(s and s.below)..')') done()
die(2265,243,35.5,true) s,i=run() check(s and s.below and math.abs(s.below-35.5)<2 and not i,'died on its ground floor: that floor, no picker (level '..tostring(s and s.below)..')') done()
die(2265,243,41,true) fire=load() s,i=run() check(s and s.below and not i,'/reload after dying: still known') done()
die(2265,243,nil,false) s,i=run() check(s and not s.below and i,'floor not known when you died: the picker shows') done()
die(2350,420,nil,true) s,i=run() check(s and not i,'open field: no picker') done()
print('FAILS '..fails)
