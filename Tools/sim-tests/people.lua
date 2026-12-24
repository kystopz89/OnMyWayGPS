-- People.lua and Data.lua for real: the built-in list, learning whoever you talk to, and one entry each with and without
-- Questie. Run: MAPS=1 py h.py people.lua
local bad=0 local function chk(n,v,x) if not v then bad=bad+1 end print((v and 'ok   ' or 'FAIL ')..n,x or '') end
strfind=string.find bit={band=function(a,b) local r,p=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+p end a,b,p=math.floor(a/2),math.floor(b/2),p*2 end return r end}
local frames={} CreateFrame=function() local f={sc={}} frames[#frames+1]=f return setmetatable(f,{__index=function(_,k) if k=='SetScript' then return function(s,n,g) s.sc[n]=g end end return function() end end}) end
local Q={} C_Timer={After=function(_,f) Q[#Q+1]=f end} local function run() for _=1,2000 do if #Q==0 then break end local q=Q Q={} for _,f in ipairs(q) do f() end end end
-- maps as flat boxes: { continent, north edge, west edge, height, width }
local M={[1411]={1,1900,-1900,3500,5300,'Durotar'},[1454]={1,2273.9,-3680.6,935.4,1402.6,'Orgrimmar'},[1420]={0,3837,3033,3012,4518,'Tirisfal Glades'},[1458]={0,1877.9,873.2,640.1,959.4,'Undercity'},[1455]={0,-4569.2,-713.6,527.6,790.6,'Ironforge'},[1426]={0,-3877,1802,3283,4925,'Dun Morogh'},[1429]={0,-7939,1535,2315,3470,'Elwynn Forest'},[1453]={0,-7995,1380,1170,1750,'Stormwind City'}}
C_Map={GetMapInfo=function(m) return M[m] and {mapID=m,name=M[m][6],parentMapID=947,mapType=3} end,GetMapChildrenInfo=function() return {} end,GetAreaInfo=function() end,GetBestMapForUnit=function() return 1411 end}
local me={1411,.5,.5} ns.Nav={World=function(m,x,y) local b=M[m] if not b then return end return b[1],b[2]-y*b[4],b[3]-x*b[5] end,PlayerPos=function() return me[1],me[2],me[3] end}
ns.Nav.MapPos=function(m,c,n,w) local b=M[m] if b[1]~=c then return end return (b[3]-w)/b[5],(b[2]-n)/b[4] end
ns.MapFromWorld=function(c,n,w) for _,m in ipairs{1411,1420,1426,1429} do local x,y=ns.Nav.MapPos(m,c,n,w) if x and x>=0 and x<=1 and y>=0 and y<=1 then return m,x,y end end return c==0 and 1415 or 1414,.5,.5 end
ns.areaGrid=nil ns.AreaAt=function(c,n,w) if c==1 and n>1380 and w<-3900 and w>-4900 then return 1,1637 end if c==0 and n<-8300 and n>-9100 and w>300 and w<1200 then return 1,1519 end end
ns.LogError=function(a,b) print('LOGERROR',a,b) bad=bad+1 end ns.Print=print
local text=(function() local a={} assert(loadfile(ADDONDIR..'/Data/NpcPeople.lua'))('x',a) return a.npcPeople end)()
loadf(ADDONDIR..'/Data/NpcKinds.lua')
local NOW=100 time=function() return NOW end
local U={} UnitGUID=function(u) return u=='npc' and U.id and ((U.kind or 'Creature')..'-0-1-2-3-'..U.id..'-0') or nil end UnitName=function() return U.name end UnitFactionGroup=function(u) return u=='player' and 'Horde' or U.side end
C_TooltipInfo={GetUnit=function() return {lines={{leftText=U.name},{leftText=U.title or 'Level 10'}}} end}
LEVEL='Level' UnitPlayerControlled=function() return U.owned end UnitOnTaxi=function() return U.air end
local goods={} GetMerchantNumItems=function() return #goods end GetMerchantItemID=function(i) return goods[i][1] end GetItemInfoInstant=function(id) for _,g in ipairs(goods) do if g[1]==id then return id,'','','',0,g[2],g[3] end end end CanMerchantRepair=function() return U.repairs end
local E local function fresh(questie,db)
 QuestieLoader=questie frames={} ns.db=db or {} ns.npcPeople=text NOW=100
 loadf(ADDONDIR..'/People.lua') E=frames[#frames] loadf(ADDONDIR..'/Data.lua') loadf(ADDONDIR..'/Destination.lua')
end
local function build() local n=0 ns.Data.BuildNpcIndex(function() n=n+1 end) run() return n end
local function find(q) return ns.Data.Search(q,nil,300) end
local function one(name) local n,e=0 for _,x in ipairs(find(name)) do if x.name==name then n=n+1 e=x end end return e,n end
local function talk(ev,t) U=t NOW=NOW+1 E.sc.OnEvent(E,ev) end
local function at(c,n,w,m) m=m or ns.MapFromWorld(c,n,w) local x,y=ns.Nav.MapPos(m,c,n,w) me={m,x,y} end
local function spot(e) local t=ns.Dest.ForEntry(e) if not t then return end local _,n,w=ns.Nav.World(t.mapID,t.x,t.y) return n,w,t end
ns.Travel=nil
fresh() local t0=os.clock() chk('own list built, told once',build()==1) print('build seconds',os.clock()-t0,'people',#ns.People.Ids())
-- (ns.Dest.DistanceFromPlayer is Navigation's: a flat stand-in)
local function flat() ns.Dest.DistanceFromPlayer=function(t) local c,n,w=ns.Nav.World(t.mapID,t.x,t.y) local c2,a,b=ns.Nav.World(me[1],me[2],me[3]) return c and c==c2 and math.sqrt((n-a)^2+(w-b)^2) or nil end end flat()
local e,n=one('Innkeeper Gryshka') chk('an innkeeper, once, in her city',n==1 and e.place=='Orgrimmar' and e.cats.inn and e.sub=='Innkeeper',e and e.place)
e=one('Innkeeper Renee') chk('Renee: in Tirisfal, not Undercity',e.place=='Tirisfal Glades',e.place) e=one('Innkeeper Norman') chk('Norman: Undercity',e and e.place=='Undercity' and spot(e) and select(3,spot(e)).mapID==1458) e=one('Innkeeper Firebrew') chk('Firebrew: Ironforge',e and e.place=='Ironforge') e=one('Innkeeper Allison') chk('Allison: Stormwind',e and e.place=='Stormwind City',e and e.place)
chk('by service words',#find('orgrimmar mage trainer')>=3,#find('orgrimmar mage trainer')) chk('other side\'s trainers left out',#find('stormwind mage trainer')==0) ns.db.showOtherTrainers=true chk('...unless the option shows them',#find('stormwind mage trainer')>0) ns.db.showOtherTrainers=nil
for _,g in ipairs(ns.Data.GROUPS) do if g.key~='log' and g.key~='dungeons' then local l=ns.Data.GroupEntries(g) io.write(g.key,'=',#l,' ') if #l==0 then chk('group '..g.key,false) end end end print()
e=one('Spirit Healer') chk('a spirit healer: the nearest',e and spot(e)~=nil)
local seen,dup={},0 for _,x in ipairs(find('e')) do local k=x.id if seen[k] then dup=dup+1 end seen[k]=true end chk('no id twice',dup==0)
-- learning
at(1,1500,-4300,1454) talk('GOSSIP_SHOW',{id=6929,name='Innkeeper Gryshka',title='Innkeeper'})
e,n=one('Innkeeper Gryshka') local a,b,t=spot(e) chk('talked to at a new spot: that spot, still one entry',n==1 and math.abs(a-1500)<1 and math.abs(b+4300)<1 and t.source=='where you last talked to them',string.format('%.1f %.1f',a,b))
at(1,1400,-4200,1454) talk('GOSSIP_SHOW',{id=6929,name='Innkeeper Gryshka',title='Innkeeper'}) a=spot(e) chk('moved again: only the newest',math.abs(a-1400)<1 and #ns.db.metPeople[6929].p==3)
at(1,300,-4700) goods={{2512,6,2},{159,0,5},{17020,5,0}} talk('MERCHANT_SHOW',{id=260001,name='Zugra Newtrader',title='General Goods',repairs=true})
e,n=one('Zugra Newtrader') chk('someone new: found by name',n==1 and e.cats.vendor and e.place=='Durotar' and e.sub=='General Goods',e and e.tag) chk('...what they sell',e.kinds.ammo and e.kinds.food and e.kinds.reagent and #find('zugra ammunition')==1 and e.tag=='Vendor, repair')
talk('TRAINER_SHOW',{id=260002,name='Maga New',title='Journeyman Alchemist',side='Horde'}) e=one('Maga New') chk('a new trainer: kind from the title',e and e.kinds.alchemy and e.cats.trainer) local inG=false for _,g in ipairs(ns.Data.GROUPS) do if g.key=='prof' then for _,x in ipairs(ns.Data.GroupEntries(g)) do inG=inG or x==e end end end chk('...in Profession Trainers',inG)
C_GossipInfo={GetOptions=function() return {{icon=132052},{icon=132060}} end} talk('GOSSIP_SHOW',{id=260003,name='Inna New'}) e=one('Inna New') chk('a new innkeeper from the gossip pictures, no title kept',e and e.cats.inn and e.cats.vendor and e.sub=='',e and e.tag) C_GossipInfo=nil
talk('GOSSIP_SHOW',{id=260004,name='Bot',owned=true}) talk('GOSSIP_SHOW',{id=14337,name='Repair Bot'}) talk('GOSSIP_SHOW',{id=5,name='Someplayer',kind='Player'}) talk('GOSSIP_SHOW',{id=7,name='Crate',kind='GameObject'}) talk('GOSSIP_SHOW',{id=260005,name='Flyer',air=true}) chk('pets, bots, players, objects, in the air: nobody saved',not one('Bot') and not one('Repair Bot') and not one('Someplayer') and not one('Crate') and not one('Flyer'))
local keep=me me={9999,.5,.5} talk('GOSSIP_SHOW',{id=260006,name='Inside'}) chk('no position (a dungeon): not saved',not one('Inside')) me=keep
-- a guard: only the one met moves
e=one('Orgrimmar Grunt') local before=#ns.Data.NPCPoints(3296) local p=ns.Data.NPCPoints(3296)[1] me={p.mapID,p.x+.005,p.y} talk('GOSSIP_SHOW',{id=3296,name='Orgrimmar Grunt'}) local after=ns.Data.NPCPoints(3296) chk('a guard: the others stay',#after>before-6 and #after<=before and after[1].met,before..' -> '..#after)
-- the same person under a new id at the same spot
at(1,1634,-4439,1454) talk('GOSSIP_SHOW',{id=260010,name='Innkeeper Gryshka',title='Innkeeper'}) at(1,1400,-4200,1454) e,n=one('Innkeeper Gryshka') chk('same name, new id, over 100 yd from the other: both kept',n==2,n)
e=one('Innkeeper Norman') local x,y,tt=spot(e) me={tt.mapID,tt.x+.004,tt.y} talk('GOSSIP_SHOW',{id=260011,name='Innkeeper Norman',title='Innkeeper'}) e,n=one('Innkeeper Norman') chk('same name, new id, same spot: the one you met',n==1 and e.id==260011,n)
-- saved: a new session, without and with Questie
local db=ns.db fresh(nil,db) flat() build() e,n=one('Innkeeper Norman') chk('after a reload: still one',n==1 and e.id==260011) e=one('Zugra Newtrader') chk('...and the new ones',e and e.kinds.ammo)
chk('names of people met or built in',ns.Data.NPCName(260001)=='Zugra Newtrader' and ns.Data.NPCName(6929)=='Innkeeper Gryshka' and ns.Data.NPCName(1)==nil)
local NP={[6929]={name='Innkeeper Gryshka',npcFlags=65536+128,subName='Innkeeper',zoneID=1637,spawns={[1637]={{54,68}}}},[3139]={name='Gar\'Thok',npcFlags=2,subName='',zoneID=14,spawns={[14]={{52,43}}}},[5]={name='A Quest Boar',npcFlags=0,spawns={}}}
local ready=true local QDB={QuestPointers={[5]=1},QueryQuestSingle=function() return 'A Quest' end,npcFlags={FLIGHT_MASTER=8192,INNKEEPER=65536,VENDOR=128,GOSSIP=1,QUEST_GIVER=2,TRAINER=16,REPAIR=4096},QueryNPCSingle=function(i,f) return NP[i] and NP[i][f] end,GetNPC=function(i) return NP[i] end}
setmetatable(QDB,{__index=function(_,k) if k=='npcPointers' and ready then return NP end end})
local L={ImportModule=function(_,n) if n=='QuestieDB' then return QDB end if n=='ZoneDB' then return {GetUiMapIdByAreaId=function(_,a) return ({[1637]=1454,[14]=1411})[a] end} end return {} end}
fresh(L,db) flat() ready=false build() chk('Questie still loading: our own list for now',select(2,one('Innkeeper Norman'))==1) ready=true build() chk('Questie ready: its people, and none of our built-in ones',one("Gar'Thok") and not one('Innkeeper Allison'))
e=one("Gar'Thok") a=spot(e) chk('...at its spot, not met',math.abs(a-(1900-.43*3500))<1)
n=0 for _,x in ipairs(find('innkeeper gryshka')) do if x.id==6929 then n=n+1 e=x end end a,b,t=spot(e) chk('met: where you talked to her, before Questie',n==1 and math.abs(a-1400)<1 and t.source=='where you last talked to them') e=one('Zugra Newtrader') chk('someone new is there with Questie too',e and e.cats.vendor)
chk('quests stay Questie\'s',(function() ns.Data.BuildIndex(function() end) run() return #find('a quest')>=1 end)())
print('FAILS '..bad)
