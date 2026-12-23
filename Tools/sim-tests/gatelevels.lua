-- (batch Q) The Orgrimmar gate bridge: the double-click popup and the Trip window's level strip use one list
-- (FL.SpotLevels / FL.StopLevels); a level with nowhere to stand isn't on it; the water under the deck only with
-- Swimming on, and that pick ends in the water. Collision Routes on.  Run: MAPS=1 py h.py gatelevels.lua
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
ns.MapName=function(m) return m==1454 and 'Orgrimmar' or tostring(m) end
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1}) ns.Print=function() end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local P={1685.4,-3893.8,1675.4,-3878.4,1668.0,-3868.8,1659.7,-3858.7,1649.7,-3848.8,1644.1,-3840.5}
for _,sw in ipairs{false,true} do ns.db.allowSwim=sw
 local n,differ,two,sample=0,0,0
 for i=1,#P-3,2 do for t=0,.99,.25 do local ax,ay,bx,by=P[i],P[i+1],P[i+2],P[i+3] local L=math.sqrt((bx-ax)^2+(by-ay)^2)
  for _,o in ipairs{-4,-2,0,2,4} do local x,y=ax+(bx-ax)*t-(by-ay)/L*o,ay+(by-ay)*t+(bx-ax)/L*o local mx,my=(-3680.6-y)/1402.6,(2273.9-x)/935.4
   local pop,strip=FL.SpotLevels(1,x,y,1454,mx,my) or {},FL.StopLevels(1,x,y,nil,1454,mx,my) or {} n=n+1
   if (#pop>=2)~=(#strip>=2) then differ=differ+1 end if #pop>=2 then two=two+1 for _,q in ipairs(pop) do if (q.label or ''):find('water',1,true) and o==0 then sample={x,y,mx,my,pop} end end end end end end
 print(('swimming %s: %d spots, popup and strip differ on %d, two levels on %d'):format(sw and 'on' or 'off',n,differ,two))
 check(differ==0,'one list') check(sw and sample or not sw and two<=n/10,sw and 'the water under the bridge is offered' or 'only the bridge on most of it')
 if sw and sample then local x,y=sample[1],sample[2] local g for _,o in ipairs(sample[5]) do print('   ',o.ground and 'ground' or o.z,o.label) if o.ground then g=o end end
  local SN,SW=2273.9-.60*935.4,-3680.6-.18*1402.6 Nav.Stop() PUT(1,SN,SW) FL.Track(1,SN+500,SW,1454,.5,.5) FL.Track(1,SN,SW,1454,.5,.5)
  local st=STOP(1,x,y,'water') st.mapID=1454 st.x=sample[3] st.y=sample[4] st.below=g.pick Nav.Start({st}) local r=Nav.Route() for _=1,600 do TICK() Upd() if r.paths[1]~=nil then break end end
  local p=r.paths[1] local e=type(p)=='table' and p[#p] local q=type(p)=='table' and p[#p-1] print('    water pick: line ends z',e and e.z,q and q.z) check(e and (e.z or q.z or 99)<30,'the water pick ends in the water') end end
print('FAILS '..fails)
