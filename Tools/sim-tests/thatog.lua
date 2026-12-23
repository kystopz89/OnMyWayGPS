-- (batch Q) Meal Appeal's icon in Orgrimmar (55.66, 72.14): Thatog, new to Forever, had no known height (in Data\NpcHeights.lua since 2026-12-22) and Sana, a
-- vendor on the floor under him, stands 7 yd away. The stop must be for Thatog, on their own level (it was "not known" before that), with a list to
-- pick from, and walking to its spot on the ground floor must not end it. Collision Routes on.
-- Run: MAPS=1 py h.py thatog.lua
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav
loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
local said={} ns.Print=function(s) said[#said+1]=s end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local X,Y=2273.9-.7214*935.4,-3680.6-.5566*1402.6
ns.Data=ns.Data or {} ns.Data.NPCName=function(i) return ({[3319]='Sana',[268701]='Thatog'})[i] end
ns.Data.QuestInfo=function(q) if q==97246 then return {starters={{npc=268701,name='Thatog',points={{mapID=1454,x=.5566,y=.7214}}}},finishers={}} end end
loadf(ADDONDIR..'/Destination.lua')
local s=STOP(1,X,Y,'Meal Appeal') s.point=nil s.questID=97246 s.mapID=1454 s.x=.5566 s.y=.7214
ns.Dest.PersonAt(s,'Meal Appeal')
check(s.npc==268701 and s.npcName=='Thatog','the icon is for Thatog (got '..tostring(s.npc)..' '..tostring(s.npcName)..')')
local _,how=FL.ForStop(1,X,Y,1454,.5566,.7214,true,nil,268701) local L=FL.StopLevels(1,X,Y,nil,1454,.5566,.7214)
check(how=='known' and L and #L>=2,'level '..tostring(how)..', '..tostring(L and #L)..' levels to pick from')
for i,o in ipairs(L or {}) do print('   ',i,o.ground and 'ground' or o.z,o.label) end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local SN,SW=1553.6,-4381.9 Nav.Stop() PUT(1,SN,SW) FL.Track(1,SN+500,SW,1454,.5,.5) FL.Track(1,SN,SW,1454,.5,.5)
Nav.Start({s,STOP(1,X-300,Y,'After')}) local r=Nav.Route() for _=1,400 do tick() if r.paths[r.idx]~=nil then break end end
local p=r.paths[1] local ci=2
for k=1,6000 do if r.idx~=1 then break end local nx=p[ci] if not nx then break end local P0=WHERE() local d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) if d<.05 then ci=ci+1 else local q=math.min(d,.7) PUT(1,P0.n+(nx.x-P0.n)/d*q,P0.w+(nx.y-P0.w)/d*q) end tick() end
tick(30) local P1=WHERE() print(('stands %.1f yd from the spot'):format(math.sqrt((P1.n-X)^2+(P1.w-Y)^2)))
check(r.idx==1,'the stop holds on the ground floor') Nav.Why() print('   '..said[#said])
print('FAILS '..fails)
