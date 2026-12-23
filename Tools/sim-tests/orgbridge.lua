-- (batch O) Orgrimmar's two bridges (the gate bridge, Orgrimmar 11 to 15, 63 to 67, and the Valley of Strength
-- bridge, 41 to 47, 64): a double-click on the middle lists "<area> (bridge)" and "<area> (under the bridge)"
-- (only the bridge where the ground under it is water: the gate bridge);
-- each pick routes to its own height: the bridge pick ends on the deck without going under it and back up (the
-- loop seen in game), the under pick ends on the ground under it. Also: a spot in the city away from the bridges
-- keeps one street level. Collision Routes on.  Run: MAPS=1 py h.py orgbridge.lua
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
ns.MapName=function(m) return m==1454 and 'Orgrimmar' or tostring(m) end
local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
ns.Print=function() end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local function W(mx,my) return 2273.9-my/100*935.4, -3680.6-mx/100*1402.6 end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
for _,B in ipairs({{'gate bridge',13.42,64.77,18,60,'water'},{'Valley of Strength bridge',44.07,64.69,48,70}}) do
  local n,w=W(B[2],B[3])
  local lv=FL.Levels(1,n,w,1454,B[2]/100,B[3]/100) or {}
  local labels={} local br,un for _,o in ipairs(lv) do labels[#labels+1]=tostring(o.label) if o.bridge then br=o end if o.ground then un=o end end
  print('== '..B[1]..': '..table.concat(labels,' | '))
  if B[6] then check(br and not un and #lv==1,B[1]..': water under it: only the bridge')
  else check(br and un and br.label:find('(bridge)',1,true) and un.label:find('(under the bridge)',1,true),B[1]..': both picks listed') end
  for _,o in ipairs({br,un}) do if o then
    local SN,SW=W(B[4],B[5])
    Nav.Stop() PUT(1,SN,SW) FL.Track(1,SN+500,SW,1454,.5,.5) FL.Track(1,SN,SW,1454,.5,.5)
    local S=STOP(1,n,w,'Map point, '..o.label) S.mapID=1454 S.x=B[2]/100 S.y=B[3]/100 S.below=o.pick or o.z
    Nav.Start({S}) local r=Nav.Route() for _=1,400 do tick() if r.paths[1]~=nil then break end end
    local p=r.paths[1]
    if type(p)=='table' then
      local e=p[#p] local L=0 local low=1e9
      for i=2,#p do L=L+math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) end
      -- (the last 40 yd of line: how far under the end it dips)
      local acc=0 for i=#p,2,-1 do acc=acc+math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) if p[i].z and p[i].z<low then low=p[i].z end if acc>40 then break end end
      local want=o.ground and nil or o.z
      print(('   %s: line %.0f yd, ends z %s, lowest in its last 40 yd %s'):format(o.label,L,tostring(e.z),tostring(low)))
      local lowAll=1e9 for i=1,#p do if p[i].z and p[i].z<lowAll then lowAll=p[i].z end end
      if o.bridge then check(e.z and math.abs(e.z-o.z)<=3 and lowAll>=math.min(p[1].z or o.z,o.z)-5,'   the bridge pick ends on the deck, never under it (lowest '..tostring(lowAll)..', start '..tostring(p[1].z)..')')
      else check(e.z and br and e.z<br.z-6,'   the under pick ends under the bridge') end
    else check(false,'   '..o.label..': no line ('..tostring(p)..', unreachable '..tostring(r.stops[1].unreachable)..', below '..tostring(S.below)..')') end
  end end
end
-- away from the bridges: one level as before
local n,w=W(30,60) local lv=FL.Levels(1,n,w,1454,.3,.6)
check(lv and #lv==1 and lv[1].ground,'Orgrimmar 30, 60 (no bridge): one street level ('..tostring(lv and lv[1] and lv[1].label)..')')
print('FAILS '..fails)
