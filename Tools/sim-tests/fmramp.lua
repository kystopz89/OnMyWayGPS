-- Orgrimmar flight master's ramp: jumps from the top to a lower lap, is the distance left right afterwards (HANDOVER 130)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
local fall=false IsFalling=function() return fall end IsSwimming=function() return false end ns.Print=function(s) print('  say '..s) end
local c,X,Y,Z=1,1677.6,-4315.7,61.2
local function begin(gx,gy) Nav.Stop() PUT(c,X,Y) FL.Track(c,X+500,Y,1454,.5,.5) FL.Landed(c,X,Y,Z) for _=1,3 do TICK() FL.Track(c,X,Y,1454,.5,.5) end Nav.Start({STOP(c,gx,gy,'Goal')}) return Nav.Route() end
for _,G in ipairs{{1560,-4390,'Valley south'},{1900,-4550,'north-east'}} do
local r=begin(G[1],G[2]) for _=1,600 do TICK() Upd() if r.paths[r.idx] then break end end local p=r.paths[r.idx] local full=Len(p)
local o={} for i=1,math.min(#p,26) do o[#o+1]=string.format('%.0f,%.0f:%s',p[i].x,p[i].y,tostring(p[i].z and math.floor(p[i].z))) end print('PATH',G[3],math.floor(full),table.concat(o,' '))
local W={} for i=1,#p-1 do local a,b=p[i],p[i+1] local L=sqrt((b.x-a.x)^2+(b.y-a.y)^2) for k=0,math.floor(L/.7) do local t=k*.7/L W[#W+1]={a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z and b.z and a.z+(b.z-a.z)*t,L=true} end end
-- jumps: from step i to a later step j within 6 yd sideways, 5 to 30 yd lower
local J={} for i=1,math.min(#W,160),6 do if W[i][3] then for j=i+8,math.min(#W,i+260) do if W[j][3] and W[i][3]-W[j][3]>=5 and W[i][3]-W[j][3]<=30 and (W[i][1]-W[j][1])^2+(W[i][2]-W[j][2])^2<=36 then J[#J+1]={i,j} break end end end end
table.insert(J,1,{0,0})
for _,q in ipairs(J) do local i,j=q[1],q[2] local r=begin(G[1],G[2]) for _=1,600 do TICK() Upd() if r.paths[r.idx] then break end end
 local function tick(n) for _=1,n or 1 do TICK() local P=WHERE() FL.Track(c,P.n,P.w,1454,.5,.5) Upd() end end
 for k=1,(i>0 and i or 1) do PUT(c,W[k][1],W[k][2]) tick() end
 local bad,worst,n=0,0,0
 if i>0 then local h=W[i][3]-W[j][3] local secs=math.floor(sqrt(2*h/19.29)*10+.5) fall=true for k=1,secs do PUT(c,W[i][1]+(W[j][1]-W[i][1])*k/secs,W[i][2]+(W[j][2]-W[i][2])*k/secs) tick() end fall=false tick(3) end
 local foot,nf for k=math.max(1,j),math.min(#W,330) do PUT(c,W[k][1],W[k][2]) tick() local truth=(#W-k)*.7*full/(#W*.7) local d=r.dist and r.dist-truth or 0 n=n+1 if d>12 then bad=bad+1 worst=math.max(worst,d) end if not W[k][3] and not foot then foot=d end end
 print(string.format('  jump %s->%s: distance left too long on %d of %d steps, by up to %.0f yd; at the foot %s',i>0 and math.floor(W[i][3]) or '-',i>0 and math.floor(W[j][3]) or '-',bad,n,worst,foot and math.floor(foot) or '?')) end end
