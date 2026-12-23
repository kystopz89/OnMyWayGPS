-- batch A: the rise safety net: walk the line, then back along it; a re-plan comes after about 5 s.
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local sn,sw=1677.6-(0.76-0.639)*935.4,-4315.7-(0.505-0.451)*1402.6
Nav.Stop() PUT(1,sn,sw) FL.Track(1,sn+500,sw,1454,.5,.5)
local S=STOP(1,1677.6,-4315.7,'FM') Nav.Start({S}) local r=Nav.Route()
for _=1,600 do TICK() Upd() if type(r.paths[1])=='table' then break end end
local p=r.paths[1]
local A={0} for i=2,#p do A[i]=A[i-1]+math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) end
local function at(s) local k=1 while k<#p-1 and A[k+1]<s do k=k+1 end local a,b=p[k],p[k+1] local L=A[k+1]-A[k] local t=L>0 and math.max(0,math.min(1,(s-A[k])/L)) or 0 return a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t end
local s=0
for i=1,100 do s=s+.7 PUT(1,at(s)) TICK() Upd() end
print('forward to',s,'dist',r.dist)
for i=1,100 do s=s-.7 PUT(1,at(s)) TICK() Upd() if r.paths[1]~=p then print(string.format('re-planned after %.1f yd back (%.1f s), dist %s',(i)*.7,i*.1,tostring(r.dist))) break end end
