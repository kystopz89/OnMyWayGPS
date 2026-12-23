-- double-clicking a quest icon on the minimap with the real MapClicks.lua and Destination.lua: the stop is the quest's
-- own person on their level, nothing asked. Questie's icon, OpenMap's copy of one, the game's own mark (only a
-- tooltip), and somebody new only met in game. Run: MAPS=1 py h.py miniquest.lua
bit={band=function(a,b) local r,p=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+p end a,b,p=math.floor(a/2),math.floor(b/2),p*2 end return r end,bor=function(a,b) return a+b end,lshift=function(a,n) return a*2^n end}
strlower,strfind=string.lower,string.find strtrim=function(s) return (s:gsub('^%s+',''):gsub('%s+$','')) end
local frames={} local function stub() local o={sc={},ev={},shown=true} return setmetatable(o,{__index=function(t,k) if type(k)~='string' or not k:match('^%u') then return nil end
 if k=='SetScript' or k=='HookScript' then return function(s,w,f) s.sc[w]=f end end if k=='RegisterEvent' then return function(s,e) s.ev[e]=true end end
 if k=='Show' then return function(s) s.shown=true end end if k=='Hide' then return function(s) s.shown=false end end if k=='IsShown' or k=='IsVisible' then return function(s) return s.shown end end
 if k=='SetText' then return function(s,v) s.text=v end end if k=='GetText' then return function(s) return s.text end end if k=='GetParent' then return function(s) return s.parent end end if k=='GetName' then return function(s) return s.name end end
 if k=='GetCenter' then return function() return 500,500 end end if k=='GetEffectiveScale' then return function() return 1 end end if k=='GetOwner' then return function(s) return s.owner end end
 if k:match('^Create') then return function() return stub() end end if k:match('^Get') then return function() return 100 end end if k:match('^Is') or k:match('^Does') then return function() return false end end return function() end end}) end
loadf('eventlib.lua') local FL=ns.Floors local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
local Q={[97246]={Starts={NPC={268701}},startedBy={{268701}},finishedBy={{3368}},name='Meal Appeal'}} local N={[268701]={name='Thatog',spawns={[1637]={{55.66,72.14}}}},[999999]={name='Somebody New',spawns={}}}
local mods={QuestieDB={GetQuest=function(i) return Q[i] end,GetNPC=function(_,i) return N[i] end},ZoneDB={GetUiMapIdByAreaId=function(_,a) return ((a or _)==1637) and 1454 or nil end}} QuestieLoader={ImportModule=function(_,n) return mods[n] end}
C_QuestLog={GetTitleForQuestID=function(i) return Q[i] and Q[i].name end}
CreateFrame=function(_,name) local f=stub() f.name=name f.shown=name==nil frames[#frames+1]=f if name then _G[name]=f end return f end
UIParent,Minimap,GameTooltip,WorldMapFrame=stub(),stub(),stub(),stub() rawset(WorldMapFrame,'ScrollContainer',stub()) UISpecialFrames={} tinsert=table.insert hooksecurefunc=function() end IsShiftKeyDown=function() return false end
local focus GetMouseFoci=function() return {focus} end GetCursorPosition=function() return 500,500 end ns.Print=function() end ns.Coords=function() return 'xy' end ns.PointName=function() return 'pt' end ns.PlaceName=function() return 'place' end
ns.GhostStop=function() end ns.GhostTrip=ns.GhostStop loadf(ADDONDIR..'/Data.lua') loadf(ADDONDIR..'/Destination.lua') loadf(ADDONDIR..'/MapClicks.lua') local ok,e=pcall(ns.InitMapRouting) if not ok then print('init',e) end
local ev for _,f in ipairs(frames) do if f.ev.GLOBAL_MOUSE_UP and not f.ev.GLOBAL_MOUSE_DOWN then ev=f end end
local got ns.addMode=true ns.AddStopSmart=function(s) got=s end
local fails=0
local function case(what,f,tips,owner,want,wantz,x,y) focus=f got=nil GameTooltip.owner=owner GameTooltip.shown=tips~=nil for i=1,12 do local s=stub() s.shown=tips and tips[i]~=nil or false s.text=tips and tips[i] _G['GameTooltipTextLeft'..i]=s end
 ns.MinimapSpot=function() return {mapID=1454,x=x or .5566,y=y or .7214,point=true,name='Map point'} end if ns.HideLevelPick then ns.HideLevelPick() end
 for _=1,20 do TICK() end ev.sc.OnEvent(ev,'GLOBAL_MOUSE_UP','LeftButton') ev.sc.OnEvent(ev,'GLOBAL_MOUSE_UP','LeftButton')
 local z if got then local c,n,w=ns.Nav.World(got.mapID,got.x,got.y) local p=FL.ForStop(c,n,w,got.mapID,got.x,got.y,true,got.below,got.npc) z=p and FL.Cells(p.a)[p.r*p.a.wd+p.col][p.f] end
 local good=got and got.npc==want and (not wantz or z==wantz) or not got and want=='asks' if not good then fails=fails+1 end
 print((good and 'ok   ' or 'FAIL ')..what,got and got.name or 'asks the level',got and tostring(got.npc),z) end
local T={'|cff33ff33Thatog|r |TInterface\\x:0|t','Meal Appeal'}
local icon=stub() icon.data={Id=97246,Type='available'} case('Questie icon',icon,T,icon,268701,36.5)
case('Questie icon, no tooltip',icon,nil,nil,268701,36.5)
local copy=stub() copy.item={from=icon} case("OpenMap's copy",copy,T,icon,268701,36.5) case("OpenMap's copy, tooltip on the copy",copy,T,copy,268701,36.5)
case("the game's own mark",Minimap,T,Minimap,268701,36.5)
local v=stub() v.data={Id=3319,Type='manual'} case("a vendor's icon (its number isn't a quest's)",v,{'Sana'},v,3319)
local plain=stub() case('an icon nobody is known at',plain,{'Mailbox'},plain,'asks')
case('the bare minimap',Minimap,nil,nil,'asks')
ns.db.metById={[1]={c999999={1599,-4461,36.5}}} local m=stub() case('somebody new, met before',m,{'Somebody New'},m,999999,36.5)
print('FAILS '..fails)
