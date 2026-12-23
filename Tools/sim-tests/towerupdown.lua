-- zeppelin towers: down the stairs and back up, is the height and the new line right (HANDOVER 130)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,0,2100,300,{more=1})
IsFalling=function() return false end IsSwimming=function() return false end ns.Print=function(s) print('  say '..s) end
if os.getenv('OFF') then ns.db.towerFollow=false end
local TW={{'Undercity',0,2062.4,293,115,1420,2269,245},{'Orgrimmar',1,1318.1,-4658,71.9,1411,300,-4700},{'Orgrimmar 2',1,1360.9,-4631.3,71.9,1411,300,-4700}}
for _,T in ipairs(TW) do for _,share in ipairs{.5,1,1.6} do local c=T[2] local dx,dy,dz=FL.Deck(c,T[3],T[4],T[5])
 Nav.Stop() PUT(c,dx,dy) FL.Track(c,dx+500,dy,T[6],.5,.5) FL.Landed(c,dx,dy,dz) for _=1,3 do TICK() FL.Track(c,dx,dy,T[6],.5,.5) end
 Nav.Start({STOP(c,T[7],T[8],'Goal')}) local r=Nav.Route() local news=0 local last
 local function tick(n) for _=1,n or 1 do TICK() local P=WHERE() FL.Track(c,P.n,P.w,T[6],.5,.5) Upd() local p=r.paths[r.idx] if type(p)=='table' and p~=last then news=news+1 last=p end end end
 for _=1,400 do tick() if r.paths[r.idx] then break end end
 local p=r.paths[r.idx] local full=Len(p)
 -- the way down as steps, to `share` of the tower's height (1 = the foot, more = on along the street)
 local W={} local low for i=1,#p-1 do local a,b=p[i],p[i+1] local L=sqrt((b.x-a.x)^2+(b.y-a.y)^2) for k=0,math.floor(L/.7) do local t=k*.7/L W[#W+1]={a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z and b.z and a.z+(b.z-a.z)*t} end if b.z and p[1].z-b.z>=45 or not b.z then low=low or #W end end
 low=low or #W local N=math.min(#W,math.floor(low*share))
 for i=1,N do PUT(c,W[i][1],W[i][2]) tick() end local z1=FL.Current() and FL.Current().z d1=r.dist local n1=news
 for i=N,1,-1 do PUT(c,W[i][1],W[i][2]) tick() end tick(50) local q=r.paths[r.idx]
 local h=FL.Current() and FL.Current().z
 print(string.format('%-12s down %3d%% (%d yd) and back up: at the turn floor %s, left %s; up top floor %s (platform %.0f), left %s, whole trip %.0f, new lines down %d up %d, mark at %.0f of %.0f, drawn line starts z %s',T[1],share*100,N*.7,tostring(z1),tostring(d1 and math.floor(d1)),tostring(h),dz,tostring(r.dist and math.floor(r.dist)),full,n1-1,news-n1,q.mark and q.mark.s or -1,Len(q),tostring(q[1].z))) end end
