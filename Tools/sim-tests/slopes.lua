-- steep ground (section 127): the way in to Northwatch Hold, the Stonetalon tunnel, dotted climbs, no-way spots
loadf('e2elib.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.Print=function() end
ns.RoadPref=function() return {road=.12,h=.3} end
local function go(c,x1,y1,z1,x2,y2,z2) local p,why=WG.Path(c,x1,y1,z1,x2,y2,z2,{swimOff=true}) local L,g=0,0 if p then for i=2,#p do local d=math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) L=L+d if p[i-1].gap then g=g+d end end end return p,L,g,why end
local bad=0 local function ok(n,v,...) if not v then bad=bad+1 end print(v and 'ok  ' or 'FAIL',n,...) end
-- Northwatch Hold: routes pass the road's ramp foot (-1972, -3685); from the south there is a gentle way up at -2415, -3706
for _,s in ipairs{{'Gold Road',-1700,-2700},{'Crossroads',-442,-2598},{'Ratchet',-956,-3755},{'Camp Taurajo',-2352,-1922},{'south',-3200,-2200,true},{'Dustwallow',-2870,-2880,true},{'Fray Island coast',-1390,-3880}} do
 local p,L,g=go(1,s[2],s[3],nil,-2110,-3625,60) local near=1e9
 for i=2,p and #p or 0 do for k=0,20 do local t=k/20 local x,y=p[i-1].x+(p[i].x-p[i-1].x)*t,p[i-1].y+(p[i].y-p[i-1].y)*t near=math.min(near,math.sqrt((x+1972)^2+(y+3685)^2)) end end
 ok('Northwatch from '..s[1],p and (near<30 or s[4]) and g==0,string.format('%.0f yd, %.0f yd from the ramp foot',L,near)) end
local p,L,g=go(1,1980,-735,nil,1484,-514) ok('Ashenvale to Stonetalon tunnel',p and L<800 and g==0,math.floor(L))
p,L,g=go(0,-5600,-500,nil,-5360,-2950) ok('Kharanos to Thelsamar',p and g==0,math.floor(L))
for _,v in ipairs{{-3007,362},{-2297,442},{-1924,-1300},{-1272,-1380},{-472,-1140}} do p,L,g=go(1,-2300,-400,nil,v[1],v[2]) ok('Mulgore vein '..v[1],p and g>0 and g<20,math.floor(L)..' yd, dotted '..math.floor(g)) end
p,L,g=go(0,-5600,-500,nil,-4754,-1644,503) ok('Ironforge airfield',p and g<20,math.floor(L)..' yd, dotted '..math.floor(g))
print(bad..' failures')
