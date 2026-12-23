-- City canals with Swimming on (WalkGrid.lua CITY): a walk takes the bridge unless the swim saves 60 yd and 30% of it, or
-- there is no dry way. The Magic Quarter to Kaal Soulreaper (2026-12-21), random walks in Undercity and Stormwind,
-- and lakes outside the cities, which are swum as before.  Run: MAPS=0 GRID=1 py h.py canal.lua
loadf('e2elib.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() ns.Print=function() end
math.randomseed(7) local fails=0 local function check(ok,t) print((ok and 'ok   ' or 'FAIL ')..t) if not ok then fails=fails+1 end end
local ROADS=nil ns.RoadPref=function() return ROADS end
local function P(a,b,o) local p=WG.Path(0,a[1],a[2],a[3],b[1],b[2],b[3],o) if not p then return end local L=0 for k=2,#p do L=L+math.sqrt((p[k].x-p[k-1].x)^2+(p[k].y-p[k-1].y)^2) end return L,p.swim.yd,p.swim.share*L end
for _,r in ipairs{false,true} do ROADS=r and {road=.12,h=.3} or nil
 local L,w=P({1701.9,159.4,-60.5},{1776,46.1,-61.4},{}) check(w==0 and L<175,string.format('Magic Quarter to Kaal Soulreaper%s: %.0f yd, swims %.0f',r and ', roads strong' or '',L,w)) end
local function run(name,x0,x1,y0,y1,lo,hi,N,city) local pts={} local tries=0
 while #pts<N*2 and tries<20000 do tries=tries+1 local x,y=x0+math.random()*(x1-x0),y0+math.random()*(y1-y0) for _,u in ipairs(WG.CellNodes(0,x,y)) do local X,Y,z=WG.NodeXY(0,u) if z and z>lo and z<hi and not WG.IsWet(0,u) then pts[#pts+1]={X,Y,z} break end end end
 local n,was,now,forced,bad,worst,ms,most,same=0,0,0,0,0,0,0,0,0
 for i=1,#pts-1,2 do local a,b=pts[i],pts[i+1] local L,w=P(a,b,{}) local t=WG.stats.ms or 0 ms=ms+t most=math.max(most,t) local L1,w1=P(a,b,{canals=true}) local L2,w2=P(a,b,{swimOff=true})
  if L and L1 and L2 then n=n+1 if w1>0 then was=was+1 end if math.abs(L-L1)<.5 then same=same+1 end
   if w>0 then now=now+1 if w2>0 then forced=forced+1 elseif L2-L<59 or L>L2*.71 then bad=bad+1 print('   swims for little',L,L2) end
   elseif w1>0 then worst=math.max(worst,L-L1) if L-L1>=61 and L1<=L*.69 then bad=bad+1 print('   should swim',L1,L) end end end end
 print(string.format('   %s: %d walks, %d swam, %d swim now (%d with no dry way), dry way at most %.0f yd longer; %d the same as before',name,n,was,now,forced,worst,same)) return n,was,now,forced,bad,same end
local n,was,now,forced,bad=run('Undercity',1400,1800,20,440,-75,-35,120,true) check(bad==0 and now<was/3,'Undercity: canal swum only when it saves enough')
n,was,now,forced,bad=run('Stormwind',-9050,-8350,350,1100,70,130,100,true) check(bad==0 and now<was/2,'Stormwind: canal swum only when it saves enough')
local a,b,c,d,e,same=run('Elwynn and Westfall lakes',-9900,-9150,-900,900,-1e9,1e9,60) 
ROADS={road=.12,h=.3} n,was,now,forced,bad=run('Undercity, roads strong',1400,1800,20,440,-75,-35,60,true) check(bad<=3,'Undercity with roads strong')
print('FAILS '..fails)
