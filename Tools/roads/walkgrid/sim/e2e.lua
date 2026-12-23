-- end to end: the real Navigation.lua + Travel.lua + Floors.lua, a player walking the drawn line
local function stub() local o={shown=true,scripts={}} return setmetatable(o,{__index=function(t,k)
  if type(k)~='string' or not k:match('^%u') then return nil end
  if k=='SetScript' or k=='HookScript' then return function(s,w,f) s.scripts[w]=f end end
  if k=='Show' then return function(s) s.shown=true end end if k=='Hide' then return function(s) s.shown=false end end
  if k=='IsShown' or k=='IsVisible' then return function(s) return s.shown end end
  if k=='SetText' then return function(s,v) s.text=v end end
  if k=='GetText' then return function(s) return s.text end end
  if k:match('^Create') or k=='GetParent' then return function() return stub() end end
  if k:match('^Get') then return function() return 100,100,100,100,100 end end
  if k:match('^Is') then return function() return false end end
  return function() end end}) end
CreateFrame=function() return stub() end
UIParent,Minimap,GameTooltip,WorldMapFrame=stub(),stub(),stub(),stub()
C_Timer={After=function() end,NewTicker=function() end}
strsplit=function() end wipe=function(t) for k in pairs(t) do t[k]=nil end return t end
math.atan2=math.atan2 or math.atan
local now=1000 GetTime=function() return now end
debugprofilestop=function() return 0 end
UnitFactionGroup=function() return 'Horde' end UnitName=function() return 'x' end GetRealmName=function() return 'r' end
GetZoneText=function() return '' end GetSubZoneText=function() return '' end
CreateVector2D=function(x,y) return {x=x,y=y} end
UnitOnTaxi=function() return false end GetPlayerFacing=function() return 0 end GetUnitSpeed=function() return 7 end
-- maps: box in world yards: c, north top, west left, size
local M={[1415]={c=0,n=12000,w=12000,s=32000,t=2},[1414]={c=1,n=14000,w=12000,s=32000,t=2},
 [1420]={c=0,n=3900,w=3100,s=4600,t=3,p=1415},[1411]={c=1,n=1900,w=-1900,s=5300,t=3,p=1414},[1434]={c=0,n=-11100,w=2300,s=6400,t=3,p=1415}}
local P={c=0,n=0,w=0}
local function zoneAt(c,n,w) for id,m in pairs(M) do if m.t==3 and m.c==c and n<=m.n and n>=m.n-m.s and w<=m.w and w>=m.w-m.s then return id end end return c==0 and 1415 or 1414 end
C_Map={GetMapInfo=function(m) local i=M[m] return i and {mapID=m,parentMapID=i.p,mapType=i.t,name='m'..m} end,
 GetWorldPosFromMapPos=function(m,v) local i=M[m] return i.c,{x=i.w-v.x*i.s,y=i.n-v.y*i.s} end,
 GetMapPosFromWorldPos=function(c,v,m) m=m or zoneAt(c,v.y,v.x) local i=M[m] if i.c~=c then return nil end return m,{x=(i.w-v.x)/i.s,y=(i.n-v.y)/i.s} end,
 GetMapInfoAtPosition=function(m,x,y) local i=M[m] return {mapID=zoneAt(i.c,i.n-y*i.s,i.w-x*i.s)} end,
 GetBestMapForUnit=function() return zoneAt(P.c,P.n,P.w) end,
 GetPlayerMapPosition=function(m) local i=M[m] return {x=(i.w-P.w)/i.s,y=(i.n-P.n)/i.s} end}
UnitPosition=function() return P.n,P.w,0,0 end
IsIndoors=function() return false end
local said={} ns.Print=function(s) said[#said+1]=s end
ns.LogError=function(a,b) print('LOGERROR',a,b) end
ns.OneLine=function(s) return (tostring(s):gsub('\n',' ')) end ns.PointName=function() return 'pt' end ns.MapName=tostring
ns.db={floors=true,useHearth=false,walkGrid=os.getenv('GRID')=='1' or nil,allowSwim=os.getenv('SWIM')=='1' or nil}
ns.RefreshRoutePanel=nil
loadf(ADDONDIR..'/Data/Travel.lua')
for _,f in ipairs{'Navigation.lua','Gates.lua','Travel.lua'} do loadf(ADDONDIR..'/'..f) end
local FL,TR,Nav=ns.Floors,ns.Terrain,ns.Nav
local function up(f,name,d,seen) seen=seen or {} if seen[f] or (d or 0)>4 then return end seen[f]=true for i=1,80 do local n,v=debug.getupvalue(f,i) if not n then break end if n==name then return v end if type(v)=='function' then local r=up(v,name,(d or 0)+1,seen) if r~=nil then return r end end end end
local function tick(dt) now=now+(dt or .1) local a=ns.ArrowFrame(false) or ArrowF a.scripts.OnUpdate(a,1) end
-- arrow's frame and the job step
local Step
local function setup() ArrowF=ns.ArrowFrame() Step=up(ArrowF.scripts.OnUpdate,'StepJob') Upd=up(ArrowF.scripts.OnUpdate,'Update') end
local function put(c,n,w) P.c,P.n,P.w=c,n,w end
local function stopAt(c,n,w,name) local m=zoneAt(c,n,w) local i=M[m] return {name=name,mapID=m,x=(i.w-w)/i.s,y=(i.n-n)/i.s,point=true} end
local function flush(tag) for _,s in ipairs(said) do print('   '..tag..s) end said={} end
function Trip(title,sc,sn,sw,dc,dn,dw,opt)
  opt=opt or {}
  print('== '..title) put(sc,sn,sw)
  -- settle the floor first
  if FL.Track then FL.Track(sc,sn+200,sw,zoneAt(sc,sn,sw),.5,.5) end
  local ok,note=Nav.Start({stopAt(dc,dn,dw,'Goal')}) if not ArrowF then setup() end
  local r=Nav.Route()
  for i,s in ipairs(r.stops) do print(string.format('   stop %d %s  %.0f,%.0f z %s deck %s',i,ns.OneLine(s.name),s.wn or 0,s.ww or 0,tostring(s.wz),tostring(s.deck))) end
  flush('say: ')
  local steps,last=0,nil local curp,ci
  for _=1,400 do Upd() now=now+.1 if r.paths[r.idx] then break end end
  while r==Nav.Route() and r.idx==1 and steps<9000 do
    local p=r.paths[1]
    if p then
      if p~=curp then if curp and steps>0 then print(string.format('   (re-planned at %.0f,%.0f)',P.n,P.w)) end curp,ci=p,2 end
      local nx=p[ci] local d=math.sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=math.sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end
      if d>0.05 then local s=math.min(d,.7) P.n,P.w=P.n+(nx.x-P.n)/d*s,P.w+(nx.y-P.w)/d*s end
      local here=FL.Current() last={P.n,P.w,here and here.z,r.dist}
    end
    steps=steps+1 now=now+.1
    Upd()
  end
  if r.idx==1 then print('   NEVER ARRIVED') end
  print(string.format('   left stop 1 after %.0f yd at %.0f,%.0f, floor %s, line left %s',steps*.7,last and last[1] or P.n,last and last[2] or P.w,last and last[3] and string.format('%.1f',last[3]) or 'ground',last and last[4] and string.format('%.0f',last[4]) or '?'))
  for _=1,opt.more or 400 do Upd() now=now+.1 end
  local p=r.paths[3] if type(p)=='table' then print(string.format('   walk after the ride: %.0f yd, starts z %s',Len(p),p[1].fl and tostring(p[1].z) or 'ground')) end
  flush('say: ')
  return r
end
Trip('Brill to Orgrimmar',0,2250,280,1,1430,-4370)
Trip('Brill to Grom gol',0,2250,280,0,-12420,150)
Trip('Orgrimmar gate to Brill',1,1430,-4370,0,2250,280)
Trip('Orgrimmar gate to Grom gol',1,1430,-4370,0,-12420,150)
Trip('Grom gol to Brill',0,-12380,150,0,2250,280)
Trip('Grom gol to Orgrimmar',0,-12380,150,1,1430,-4370)
