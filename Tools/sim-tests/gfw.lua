-- (batch N) Great Father Winter (Orgrimmar 52.49, 69.18, on the city's street floor at z 15): route to him from
-- the gate and from another street, Collision Routes off and on. The stop must end about 8 yd from him.
-- (Before batch N it never ended from the gate: the tracker said "ground", his spot was a floor counted as upstairs.)
-- Run: MAPS=1 py h.py gfw.lua
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav
local GW,GM=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo C_Map.GetWorldPosFromMapPos=function(m,v) if m==1454 then return 1,{x=-3680.6-v.x*1402.6,y=2273.9-v.y*935.4} end return GW(m,v) end C_Map.GetMapInfo=function(m) if m==1454 then return {mapID=1454,parentMapID=1414,mapType=3,name='Orgrimmar'} end return GM(m) end
local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
ns.RoadPref=function() return {road=.25,h=.45} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
ns.Print=function() end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local PN,PW,ID=1625.7,-4416.7,13445
local fails=0
for _,grid in ipairs({false,true}) do
  ns.db.walkGrid=grid
  for _,st in ipairs({{'the gate',1413,-4375},{'another street',1553.6,-4381.9}}) do
    local SN,SW=st[2],st[3]
    Nav.Stop() PUT(1,SN,SW) FL.Track(1,SN+500,SW,1454,.5,.5) FL.Track(1,SN,SW,1454,.5,.5)
    local S=STOP(1,PN,PW,'Great Father Winter') S.point=nil S.npc=ID S.npcName='Great Father Winter'
    -- (on the city's own map, as Search gives it: that's the case that never ended)
    S.mapID=1454 S.x=(-3680.6-PW)/1402.6 S.y=(2273.9-PN)/935.4
    Nav.Start({S,STOP(1,PN-300,PW,'After')}) local r=Nav.Route() for _=1,400 do tick() if r.paths[r.idx]~=nil then break end end
    local p=r.paths[1] local at
    if type(p)=='table' then local ci=2 for k=1,4000 do if r.idx~=1 then break end local nx=p[ci] if not nx then break end
      local P0=WHERE() local d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) if d<.05 then ci=ci+1 else local s=math.min(d,.7) PUT(1,P0.n+(nx.x-P0.n)/d*s,P0.w+(nx.y-P0.w)/d*s) end
      tick() local P1=WHERE() if r.idx~=1 then at=math.sqrt((P1.n-PN)^2+(P1.w-PW)^2) break end
    end end
    local ok=at and at>5.5 and at<=8.6
    if not ok then fails=fails+1 end
    print(('Collision Routes %s, from %s: %s%s'):format(grid and 'on ' or 'off',st[1],at and ('ended %.1f yd from him'):format(at) or 'never ended',ok and '' or ': FAIL'))
  end
end
print('FAILS '..fails)
