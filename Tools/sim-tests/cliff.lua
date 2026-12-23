-- (batch T) The cliff top over the Cleft of Shadow (Orgrimmar 47.3, 53.1): a double-click there means the Cleft, the
-- only level with a known way; picked anyway (saved stop), the trip never says "Route ready". Upper floors of places
-- people stand in stay listed. Collision Routes on.  Run: MAPS=1 py h.py cliff.lua
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
ns.MapName=function(m) return m==1454 and 'Orgrimmar' or tostring(m) end
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
local said={} ns.Print=function(s) said[#said+1]=s end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local mx,my=.473,.531 local X,Y=2273.9-my*935.4,-3680.6-mx*1402.6
local L=FL.SpotLevels(1,X,Y,1454,mx,my) or {} for _,o in ipairs(L) do print('   ',o.ground and 'ground' or o.z,o.label) end
check(#L==1 and L.cut and (L[1].label or ''):find('Cleft') and true,'the cliff spot: only the Cleft of Shadow')
check(WG.PieceKind(1,X,Y,90.5)=='cut','the cliff top is a piece with no way to it')
local function go(below) said={} Nav.Stop() PUT(1,1553.6,-4381.9) FL.Track(1,1000,-4381.9,1454,.5,.5) FL.Track(1,1553.6,-4381.9,1454,.5,.5)
 local s=STOP(1,X,Y,'Map point') s.mapID=1454 s.x=mx s.y=my s.below=below Nav.Start({s}) local r=Nav.Route() for _=1,900 do TICK() Upd() if r.paths[r.idx]~=nil then break end end for _=1,5 do TICK() Upd() end
 local ready for _,t in ipairs(said) do if t:find('Route ready') then ready=true end print('    chat: '..t) end return (Nav.Status()),ready end
local st,rd=go(L[1].pick or L[1].z) check(st=='Route ready' and rd,'to the Cleft: '..tostring(st))
st,rd=go(90.5) check(st~='Route ready' and not rd,'to the cliff top: '..tostring(st))
-- how many upper levels are left out over Orgrimmar and Durotar
local n,cut=0,0 for i=0,60 do for j=0,60 do local a,b=i/60,j/60 local x,y=2273.9-b*935.4,-3680.6-a*1402.6 local l=FL.SpotLevels(1,x,y,1454,a,b) if l then n=n+1 if l.cut then cut=cut+1 end end end end
print(('   Orgrimmar scan: %d spots with levels, %d with one left out'):format(n,cut)) check(cut>0 and cut<n/4,'only some spots lose a level')
print('FAILS '..fails)
