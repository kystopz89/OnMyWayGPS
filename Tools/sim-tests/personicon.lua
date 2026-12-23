-- (batch N) Dest.PersonAt: a quest icon double-clicked on the map keeps its quest and gets the person standing
-- within 15 yd (Great Father Winter's quest icon); a minimap icon whose tooltip names someone there gets them
-- by name; a mailbox-like icon with no quest and no matching name stays a spot.
-- Run: MAPS=1 py h.py personicon.lua
loadf('e2elib.lua')
loadf(ADDONDIR..'/Data/NpcHeights.lua')
local GW=C_Map.GetWorldPosFromMapPos C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end
-- (batch Q: the quest's own people, from the quest data; without it nobody, never the nearest)
ns.Data=ns.Data or {} ns.Data.QuestInfo=function(q) if q==7022 then return {starters={},finishers={{npc=13445,name='Great Father Winter',points={{mapID=1454,x=(-3680.6+4416.7)/1402.6,y=(2273.9-1625.7)/935.4}}}}} end end ns.Data.NPCName=function(id) return ({[13445]='Great Father Winter'})[id] end
loadf(ADDONDIR..'/Destination.lua')
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local PN,PW=1625.7,-4416.7
local function spot(dn,dw) return {mapID=1454,x=(-3680.6-(PW+dw))/1402.6,y=(2273.9-(PN+dn))/935.4,name='x'} end
local s=spot(3,2) s.questID=7022 ns.Dest.PersonAt(s)
check(s.quest==7022 and s.npc==13445 and s.npcName=='Great Father Winter','quest icon 3.6 yd off: quest kept, Great Father Winter (got npc '..tostring(s.npc)..')')
s=spot(4,0) ns.Dest.PersonAt(s,'Great Father Winter')
check(s.npc==13445 and not s.quest,'minimap icon named Great Father Winter: him by name')
s=spot(4,0) ns.Dest.PersonAt(s,'Mailbox')
check(not s.npc and not s.quest,'an icon named Mailbox: stays a spot')
s=spot(40,0) s.questID=7022 ns.Dest.PersonAt(s)
check(s.quest==7022 and s.npc~=13445,'quest icon 40 yd off: quest kept, not him (the nearest within 15 yd, if any: '..tostring(s.npc)..')')
s=spot(3,2) s.questID=99999 ns.Dest.PersonAt(s)
check(s.quest==99999 and not s.npc,'a quest with no data: quest kept, nobody borrowed (got '..tostring(s.npc)..')')
print('FAILS '..fails)
