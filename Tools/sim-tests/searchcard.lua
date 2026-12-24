-- The real SearchCard.lua and Data.lua on stub frames: what Search shows without Questie, with it turned off, still loading
-- and there; and Remove on a saved place. Run: py h.py searchcard.lua
local bad=0 local function chk(n,v,x) if not v then bad=bad+1 end print((v and 'ok   ' or 'FAIL ')..n,x or '') end
strlower,strfind,strtrim=string.lower,string.find,function(s) return (s:gsub('^%s+',''):gsub('%s+$','')) end
bit={band=function(a,b) local r,p=0,1 while a>0 and b>0 do if a%2==1 and b%2==1 then r=r+p end a,b,p=math.floor(a/2),math.floor(b/2),p*2 end return r end}
local all={}
local function stub(parent)
 local o={sc={},shown=true,parent=parent,w=200,h=20} all[#all+1]=o
 local M={} function M.SetScript(s,k,f) s.sc[k]=f and {f} or nil end function M.HookScript(s,k,f) s.sc[k]=s.sc[k] or {} table.insert(s.sc[k],f) end
 function M.GetScript(s,k) return s.sc[k] and s.sc[k][1] end
 function M.Fire(s,k,...) for _,f in ipairs(s.sc[k] or {}) do f(s,...) end end
 function M.Show(s) if not s.shown then s.shown=true s:Fire('OnShow') end end function M.Hide(s) if s.shown then s.shown=false s:Fire('OnHide') end end
 function M.SetShown(s,v) if v then s:Show() else s:Hide() end end function M.IsShown(s) return s.shown end
 function M.IsVisible(s) local p=s while p do if not p.shown then return false end p=p.parent end return true end
 function M.SetText(s,t) s.text_=t s:Fire('OnTextChanged') end function M.GetText(s) return s.text_ or '' end function M.SetTextColor(s,...) s.col={...} end
 function M.GetParent(s) return s.parent end function M.GetWidth(s) return s.w end function M.GetHeight(s) return s.h end function M.SetWidth(s,v) s.w=v end function M.SetHeight(s,v) s.h=v end function M.SetSize(s,a,b) s.w,s.h=a,b end
 function M.GetFrameLevel() return 1 end function M.GetStringWidth() return 50 end function M.GetStringHeight() return 12 end function M.HasFocus() return false end function M.IsMouseOver() return false end function M.IsEnabled() return true end
 function M.SetOwner(s,f) s.owner=f end function M.IsOwned(s,f) return s.owner==f end function M.AddLine(s,t) s.lines=(s.lines or '')..'|'..tostring(t) end
 function M.CreateFontString(s) return stub(s) end M.CreateTexture=M.CreateFontString M.GetHighlightTexture=M.CreateFontString M.GetNormalTexture=M.CreateFontString M.GetPushedTexture=M.CreateFontString M.GetDisabledTexture=M.CreateFontString
 return setmetatable(o,{__index=function(t,k) if M[k] then return M[k] end if type(k)=='string' and k:match('^%u') then return function() end end end})
end
UIParent,WorldMapFrame,GameTooltip,Minimap=stub(),stub(),stub(),stub() WorldMapFrame.ScrollContainer=stub(WorldMapFrame) UISpecialFrames={} tinsert,wipe=table.insert,function(t) for k in pairs(t) do t[k]=nil end return t end
CreateFrame=function(_,n,p) local f=stub(p) if n then _G[n]=f end return f end hooksecurefunc=function() end GetTime=function() return 0 end
local Q C_Timer={After=function(s,f) if s<1 then Q[#Q+1]=f end end} local function run() for i=1,500 do if #Q==0 then break end local q=Q Q={} for _,f in ipairs(q) do f() end end end
C_Map={GetMapChildrenInfo=function() return {{mapID=1411,mapType=3,name='Durotar'}} end,GetMapInfo=function(m) return {mapID=m,name='Durotar'} end,GetAreaInfo=function() return 'Doras Rest' end}
C_QuestLog={GetNumQuestLogEntries=function() return 0 end,GetInfo=function() end}
local STATE='missing' C_AddOns={GetAddOnInfo=function(n) if STATE=='missing' then return n,nil,nil,false,'MISSING' end return n,n,'',false,'DISABLED' end}
local removed
local function open(questie,state)
 QuestieLoader,STATE,Q,all,removed=questie,state or 'missing',{},{},nil
 ns={db={},LINE={1,1,1}} setmetatable(ns,{__index=function(_,k) if type(k)=='string' and k:match('^[%u_]+$') then return {} end if type(k)=='string' and k:match('^%u%l') and k~='SearchKinds' and k~='Data' then return function() return stub() end end end})
 ns.AccentFor=function() return 1,.8,0 end ns.WindowStyle=function() return 'classic' end ns.DockedFrame=function() return false end ns.IsAlone=function() return false end ns.PaintShape=function() end ns.FmtDist=function(d) return d..' yd' end ns.LogError=function() end ns.Print=function() end
 ns.placeSpots={[1]={1,0,100,100}} ns.Coords=function() return 'xy' end ns.MapName=ns.Coords ns.Nav={} ns.WalkGrid={Unreachable=function() end} ns.PlaceMarks=setmetatable({SHAPES={},COLORS={}},{__index=function() return function() return nil end end})
 local mine={} for i,n in ipairs{'Home','Bank Alt'} do mine[i]={kind='myplace',id=n,name=n,lname=n:lower(),text=n:lower(),cats={myplace=true},tag='My place',sub='',place='Durotar'} end
 ns.Entrances=setmetatable({Places=function() return mine end,Instances=function() return {{kind='dungeon',id=1,name='Ragefire Chasm',lname='ragefire chasm',text='ragefire chasm',cats={dungeon=true},tag='Dungeon',sub='',place=''}} end,List=function() return {} end,Remove=function(e) removed=type(e)=='table' and e.name or e end,RemovePlace=function(e) removed=type(e)=='table' and e.name or e end},{__index=function() return function() return nil end end})
 ns.Dest={ForEntry=function(e) return {name=e.name,mapID=1411,x=.5,y=.5} end,DistanceFromPlayer=function() return 10 end}
 ns.npcPeople='6929;135;;Innkeeper Gryshka;Innkeeper;1 1634 -4439\n' ns.MapFromWorld=function() return 1411,.5,.5 end ns.AreaAt=function() end
 for _,f in ipairs{'People.lua','Data.lua','SearchCard.lua'} do assert(loadfile(ADDONDIR..'/'..f))('X',ns) end
 ns.InitSearchCard() ns.ShowSearchCard() for _,f in ipairs(all) do if f.sc.OnShow and #f.sc.OnShow>=2 then f:Fire('OnShow') end end run()
end
local function find(t) for _,f in ipairs(all) do if type(f)=='table' and rawget(f,'text') and f.text.text_==t and f.sc.OnClick and f:IsVisible() then return f end end end
local function has(t) for _,f in ipairs(all) do if f.text_ and tostring(f.text_):find(t,1,true) and f:IsVisible() then return f.text_ end end end
local function box() for _,f in ipairs(all) do if f.sc.OnTextChanged then return f end end end
local function tip(b) GameTooltip.text_,GameTooltip.lines=nil,nil b:Fire('OnEnter') return tostring(GameTooltip.text_)..tostring(GameTooltip.lines) end
for _,c in ipairs{{'missing','Install the free Questie addon from CurseForge','Quests need the free Questie addon'},{'disabled','Turn it on in the AddOns list','Quests need the Questie addon turned on'}} do
 open(nil,c[1]) local n,g=0,0 for _,k in ipairs(ns.Data.GROUPS) do local b=find(k.label) n=n+1 if b and b.locked then g=g+1 end if not b then print('no pill',k.label) end end
 chk(c[1]..': only Quests in Your Log is gray',n==20 and g==1 and find('Quests in Your Log').locked,g..' of '..n)
 local b=find('Quests in Your Log') chk(c[1]..': the tooltip says what to do',tip(b):find(c[2],1,true),tip(b)) chk(c[1]..': no tooltip on a kind that works',tip(find('Dungeons and Raids'))=='nilnil')
 chk(c[1]..': the hint line',has(c[3]),has(c[3])) chk(c[1]..': nothing says Loading',not has('Loading')) b:Fire('OnClick') run() chk(c[1]..': a click on a gray kind does nothing',not has('Loading') and find('Innkeepers')) find('Innkeepers'):Fire('OnClick') run() chk(c[1]..': Innkeepers lists the built-in one',has('Innkeeper Gryshka')) box():SetText('x') run() box():SetText('') run()
 chk(c[1]..': Filters counts what works',has('Filters (11/11)'),has('Filters'))
 box():SetText('doras') run() chk(c[1]..': a place is still found',has('Doras Rest')) box():SetText('thrall') run() chk(c[1]..': nobody found: says so, with the hint',has('Nothing found. ') and has(c[3])) box():SetText('gryshka') run() chk(c[1]..': a built-in person is found',has('Innkeeper Gryshka')) box():SetText('') run()
 find('Filters (11/11)'):Fire('OnClick') local f1=find('Quests') chk(c[1]..': in Filters, Quests is gray with the tooltip and stays as it is',f1 and f1.locked and tip(f1):find(c[2],1,true) and (f1:Fire('OnClick') or ns.db.filters.quest)) find('Places'):Fire('OnClick') chk(c[1]..': and Places still switches',not ns.db.filters.zone and has('Filters (10/11)')) find('Places'):Fire('OnClick') find('Filters (11/11)'):Fire('OnClick')
 find('Dungeons and Raids'):Fire('OnClick') run() chk(c[1]..': Dungeons and Raids opens',has('Ragefire Chasm'))
end
open({ImportModule=function() return {} end}) chk('still loading: says so',has('still loading'),has('still loading')) chk('still loading: nothing gray',find('Innkeepers') and not find('Innkeepers').locked)
local npc={[1]={name='Innkeeper Gryshka',npcFlags=0,spawns={}}} ns=nil
open({ImportModule=function(_,n) return n=='QuestieDB' and {QuestPointers={[5]=1},QueryQuestSingle=function(i) return 'A Quest' end,npcPointers={[1]=1},npcFlags={FLIGHT_MASTER=8,INNKEEPER=65536,GOSSIP=1,QUEST_GIVER=2},QueryNPCSingle=function(i,f) return ({name='Innkeeper Gryshka',npcFlags=65536,subName='Innkeeper',zoneID=0,spawns={}})[f] end} or {} end})
chk('Questie there: nothing gray, all filters',find('Innkeepers') and not find('Innkeepers').locked and has('Filters (12/12)'),has('Filters')) box():SetText('gryshka') run() chk('Questie there: a person is found',has('Innkeeper Gryshka'))
open(nil)
local function page(n) box():SetText('') run() for _,f in ipairs(all) do if f.text_=='My Places' and f.parent and f.parent.sc.OnClick then f.parent:Fire('OnClick') break end end run() for _,f in ipairs(all) do if f.entry and f.entry.name==n and f.shown and f.sc.OnClick then f:Fire('OnClick') return true end end end
local function rem() for _,f in ipairs(all) do if rawget(f,'Disarm') then return f end end end
chk('My Places: a place opens',page('Home') and rem():IsVisible()) rem():Fire('OnClick') chk('Remove: asks for a second click',not removed and rem().text_=='Click Again to Remove')
chk('another place: starts over',page('Bank Alt') and rem().text_=='Remove') rem():Fire('OnClick') chk('one click there removes nothing',not removed) rem():Fire('OnClick') chk('the second removes that place',removed=='Bank Alt',removed)
print('FAILS '..bad)
