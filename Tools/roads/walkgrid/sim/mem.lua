-- memory and road share; then 200 routes to see the working memory
local WG=ns.WalkGrid ns.Print=print ns.db.walkGrid=true
collectgarbage() collectgarbage() local m=collectgarbage('count')
local t=os.clock() WG.Has(0) t=os.clock()-t collectgarbage() collectgarbage() print(string.format('load %.2f s, data %.1f MB',t,(collectgarbage('count')-m)/1024))
local PR={road=.25,h=.45} ns.RoadPref=function() return PR end
local function share(c,p) local on,all=0,0 for i=2,#p do local a,b=p[i-1],p[i] local L=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) local n=math.max(1,math.floor(L/4)) for k=1,n do local u=WG.NodeAt(c,a.x+(b.x-a.x)*k/n,a.y+(b.y-a.y)*k/n,nil) all=all+1 if u and WG.IsRoad(c,u) then on=on+1 end end end return 100*on/all end
local TR,FL=ns.Terrain,ns.Floors TR.road,TR.hscale=.25,.45
for _,q in ipairs{{'test spot to UC tower',0,2000,-0,2064,293,97},{'Brill to Scarlet Monastery',0,2250,280,2880,-830},{'Goldshire to Stormwind',0,-9460,60,-9000,450},{'Goldshire to Eastvale',0,-9460,60,-9440,-1310},{'Sentinel Hill to Moonbrook',0,-10630,1040,-11000,1500},{'Deathknell to Brill',0,1880,1600,2250,280},{'Crossroads to Ratchet',1,-450,-2650,-950,-3700},{'Razor Hill to Orgrimmar',1,320,-4700,1380,-4370}} do
 local pb=q[7] and FL.ForTravel(q[2],q[5],q[6],q[7])
 local o=Route(q[2],q[3],q[4],q[5],q[6],nil,pb) local t=os.clock() local n=WG.Search({c=q[2],x=q[3],y=q[4]},{c=q[2],x=q[5],y=q[6]},nil,pb) t=os.clock()-t
 print(string.format('%-28s usual %5.0f yd %3.0f%% road | grid %5.0f yd %3.0f%% road %3.0f ms%s',q[1],Len(o),share(q[2],o),Len(n),share(q[2],n),t*1000,WG.stats.why or '')) end
for _,c in ipairs{0,1} do math.randomseed(5) local k=0 while k<150 do local x,y=c==0 and math.random(-14000,3000) or math.random(-8000,8000),c==0 and math.random(-4000,1500) or math.random(-5000,3000) local X,Y=x+math.random(-1500,1500),y+math.random(-1500,1500) if WG.NodeAt(c,x,y) and WG.NodeAt(c,X,Y) then WG.Path(c,x,y,nil,X,Y,nil) k=k+1 end end collectgarbage() collectgarbage() print('after routes on',c,string.format('%.1f MB over start, decodes %d',(collectgarbage('count')-m)/1024,WG.stats.decodes)) end
