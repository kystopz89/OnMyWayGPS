-- Memory over a long session: 80 trips across both continents, each ridden with the floor tracker, floor maps
-- packed away as in the game. Run: MAPS=0,1 GRID=1 py h.py longmem.lua
loadf('e2elib.lua') local FL,WG=ns.Floors,ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
local function mb() collectgarbage() collectgarbage() return collectgarbage('count')/1024 end
print('start',string.format('%.0f MB',mb())) math.randomseed(7) local NOW=0 GetTime=function() return NOW end local top=0
for i=1,80 do local c=i%2 local x,y=(c==0 and -11000 or -7000)+math.random()*12000,(c==0 and -3500 or -4500)+math.random()*5000
 local r=WG.Search({c=c,x=x,y=y},{c=c,x=x+math.random(-2500,2500),y=y+math.random(-1500,1500)})
 for k=2,r and #r or 0 do local a,b=r[k-1],r[k] local d=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) for s=0,d,5 do FL.At(c,a.x+(b.x-a.x)*s/d,a.y+(b.y-a.y)*s/d) NOW=NOW+.7 if math.floor(NOW/10)~=math.floor((NOW-.7)/10) and FL.Trim then FL.Trim() end end end
 if i%10==0 then local m=mb() top=math.max(top,m) print(i..' trips',string.format('%.0f MB  floors %.0f MB',m,FL.OpenBytes and FL.OpenBytes()/1048576 or -1)) end end
print('most',string.format('%.0f MB',top))
