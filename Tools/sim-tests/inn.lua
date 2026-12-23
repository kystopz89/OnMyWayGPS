-- upstairs in the Brill inn to Innkeeper Renee and back up, the real Navigation.lua, body on the real stairs
loadf('e2elib.lua') local FL,Nav,WG=ns.Floors,ns.Nav,ns.WalkGrid loadf(ADDONDIR.."/Data/NpcHeights.lua") loadf(ADDONDIR.."/Data/ObjectHeights.lua")
Trip('warmup',0,2250,280,0,2100,300,{more=1}) IsIndoors=function() return true end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local function at(x,y,z) local a,r,col=FL.At(0,x,y) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-z)<1.6 then return {a=a,r=r,col=col,f=j} end end end
local function go(title,x,y,z,nx,ny,npc,bodypath)
 Nav.Stop() PUT(0,x,y) local real=FL.TakeSaved FL.Track(0,x+500,y,1,.5,.5) FL.Track(0,x,y,1420,.5,.5) local me=FINDUP(FL.Track,'me') for k in pairs(me) do me[k]=nil end FL.TakeSaved=function() return z end FL.Track(0,x,y,1420,.5,.5) FL.TakeSaved=real
 local s=STOP(0,nx,ny,'Goal') s.point=nil s.npc=npc s.mapID=1420 Nav.Start({s}) local rt=Nav.Route() for _=1,300 do tick() if type(rt.paths[1])=='table' then break end end
 local p=rt.paths[1] local b=bodypath or p local plans,cur,drop,ld,n=0,p,0,nil,0
 for i=2,#b do local a,q=b[i-1],b[i] local L=math.sqrt((q.x-a.x)^2+(q.y-a.y)^2) local m=math.max(1,math.ceil(L/.35)) for k=1,m do PUT(0,a.x+(q.x-a.x)*k/m,a.y+(q.y-a.y)*k/m) tick() n=n+1
   if Nav.Route()~=rt then local h=FL.Current() print(title,string.format('arrived %.1f yd from the goal, floor %s, after %.0f of %.0f yd, worked out again %d, biggest drop %.0f',math.sqrt((P0().n-nx)^2+(P0().w-ny)^2),h and h.z or 'ground',n*.35,Len(b),plans,drop)) return end
   local c=rt.paths[1] if c and c~=cur then plans=plans+1 cur=c end if rt.dist and ld then drop=math.max(drop,ld-rt.dist) end ld=rt.dist end end
 print(title,'NOT ARRIVED, left',rt.dist,'floor',FL.Current() and FL.Current().z,'worked out again',plans) end
P0=WHERE
local ren=FL.ForStop(0,2269.5,244.9,1420,0,0,true,nil,5688)
for _,g in ipairs{false,true} do ns.db.walkGrid=g or nil for _,s in ipairs{{2264.6,245.4},{2256,240},{2252,234},{2260,250}} do local body=Route(0,s[1],s[2],2269.5,244.9,at(s[1],s[2],41),ren)
  if at(s[1],s[2],41) then go((g and 'grid ' or 'usual ')..'down, own line',s[1],s[2],41,2269.5,244.9,5688) go((g and 'grid ' or 'usual ')..'down, real stairs',s[1],s[2],41,2269.5,244.9,5688,body) end end
 go((g and 'grid ' or 'usual ')..'up to Marion',2269.5,244.9,34.5,2271,243,2130) end
