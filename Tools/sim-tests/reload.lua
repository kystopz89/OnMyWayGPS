-- fix 9: a trip saved as the game closes the add-on and brought back after the loading screen (TripSave.lua)
loadf('eventlib.lua') local Nav=ns.Nav loadf(ADDONDIR..'/Stops.lua') local T={} C_Timer={After=function(s,f) T[#T+1]=f end} local function run() local q=T T={} for _,f in ipairs(q) do f() end end
UnitName=function() return 'Tester' end GetRealmName=function() return 'R' end time=function() return NOWT end NOWT=1000
local good,n=0,0 local function chk(what,v) n=n+1 if v then good=good+1 else print('RL FAIL',what) end end
local said ns.Print=function(s) said=s end
loadf(ADDONDIR..'/TripSave.lua') local TS=ns.TripSave
local function S(name,x,y,more) local s=STOP(0,x,y,name) s.point=nil for k,v in pairs(more or {}) do s[k]=v end return s end
chk('runs before restoring do not save',(function() FIRE('PLAYER_LOGOUT') return ns.db.trips==nil end)())
FIRE('PLAYER_ENTERING_WORLD',false,true) run()
PUT(0,2250,280) TICK()
chk('start',Nav.Start({S('A',2100,300,{npc=5,npcName='Ann',below=12.5,quest=7}),S('B',2000,300,{area=true}),S('C',1900,250)},true))
local r=Nav.Route() r.idx=2 table.insert(r.stops,3,{auto=true,name='Fly',mapID=1420,x=.1,y=.1,ride='fly'})
FIRE('PLAYER_LOGOUT') local sv=ns.db.trips['Tester-R'] chk('two left, no ride',sv and #sv.stops==2 and sv.stops[1].name=='B' and sv.stops[1].area and sv.manual)
Nav.Stop() chk('back after a reload',TS.Restore(true)) r=Nav.Route() chk('same stops',r and #r.stops==2 and r.stops[2].name=='C' and r.manual) chk('said',said and said:find('2 stops')) chk('used once',ns.db.trips['Tester-R']==nil)
Nav.Stop() chk('fields',(function() Nav.Start({S('A',2100,300,{npc=5,npcName='Ann',below=12.5,quest=7})}) TS.Save() Nav.Stop() TS.Restore(true) local a=Nav.Route().stops[1] return a.npc==5 and a.npcName=='Ann' and a.below==12.5 and a.quest==7 end)())
TS.Save() Nav.Stop() NOWT=NOWT+4000 chk('fresh login: not back',not TS.Restore(false) and not Nav.Route())
Nav.Start({S('A',2100,300)}) TS.Save() Nav.Stop() NOWT=NOWT+600 chk('quick login: not back either',not TS.Restore(false) and not Nav.Route())
Nav.Start({S('A',2100,300)})
TS.Save() chk('a new trip stays',not TS.Restore(true) and Nav.Route())
Nav.Stop() TS.Save() chk('nothing to save',ns.db.trips['Tester-R']==nil)
ns.stops={S('P',2100,300),S('Q',2000,300)} ns.stopsManual=false TS.Save() ns.stops={} ns.stopsManual=true chk('planned back',TS.Restore(true) and #ns.stops==2 and ns.stopsManual==false and not Nav.Route()) ns.stops={}
local act,held=true,nil ns.CorpseRunActive=function() return act end ns.CorpseHeld=function() return held end ns.CorpseHold=function(q) held=q end
held={stops={S('H',2000,300)},idx=1,manual=true} Nav.Start({S('Your body',2100,300)}) TS.Save() held=nil chk('ghost: held trip back on hold',TS.Restore(true) and held and held.stops[1].name=='H' and Nav.Route().stops[1].name=='Your body')
held=nil TS.Save() chk('ghost with no held trip: body not saved',ns.db.trips['Tester-R']==nil)
print('RL checks',n,'ok',good)
