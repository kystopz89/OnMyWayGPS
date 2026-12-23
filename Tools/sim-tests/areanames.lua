-- (batch P) Map points are named after their area and zone from Data\Areas<c>.lua: Razor Hill and
-- Sen'jin Village in Durotar, the Valley of Strength in Orgrimmar, Brill in Tirisfal Glades, open sea
-- (no area: the map's name). Run: MAPS=0,1 py h.py areanames.lua
loadf('e2elib.lua')
local D=ADDONDIR..'/Data/' loadf(D..'Areas0.lua') loadf(D..'Areas1.lua')
-- (Core.lua's area lookup, without its frames: the chunk of it from "(batch P)" to ns.PointName)
local src=io.open(ADDONDIR..'/Core.lua'):read('*a')
local a=src:find('%-%- %(batch P%) The area a world spot is in') local b=src:find('\nfunction ns%.OneLine')
assert(a and b,'Core.lua batch P block not found')
assert(loadstring(src:sub(a,b),'CoreP'))('OnMyWayGPS',ns)
local AN={[362]="Razor Hill",[14]="Durotar",[367]="Sen'jin Village",[1637]="Orgrimmar",[85]="Tirisfal Glades",[159]="Brill",[1617]="Valley of Strength"}
C_Map.GetAreaInfo=function(id) return AN[id] or ('area '..id) end
local fails=0 local function check(ok,w) print((ok and 'ok   ' or 'FAIL ')..w) if not ok then fails=fails+1 end end
local function at(c,n,w) local a,z=ns.AreaAt(c,n,w) return tostring(a)..'/'..tostring(z) end
-- world spots (x north, y west)
local cases={
  {'Razor Hill',1,300,-4700,"Razor Hill, Durotar"},
  {"Sen'jin Village",1,-815,-5011,"Sen'jin Village, Durotar"},
  {'Valley of Strength',1,1633,-4374,"Orgrimmar"},
  {'Brill',0,2260,270,"Brill, Tirisfal Glades"},
}
for _,k in ipairs(cases) do
  local a,z=ns.AreaAt(k[2],k[3],k[4])
  local nm=ns.PlaceName and (function() local W=ns.Nav ns.Nav={World=function() return k[2],k[3],k[4] end} local r=ns.PlaceName(1,.5,.5) ns.Nav=W return r end)()
  print(('%s: area %s, zone %s, name %s'):format(k[1],tostring(a),tostring(z),tostring(nm)))
  check(nm and (nm==k[5] or nm:find(k[5]:match('^[^,]+'),1,true)),k[1]..' named '..tostring(nm))
end
-- the open sea east of Durotar's coast: a sea area of its own (named by the game too)
local a=ns.AreaAt(1,-2000,-6500) print('sea:',a)
-- a street's level name first, Orgrimmar added
ns.Nav={World=function() return 1,1633,-4374 end}
local nm=ns.PlaceName(1454,.5,.5,'Valley of Strength') check(nm=='Valley of Strength, Orgrimmar','street label: '..tostring(nm))
nm=ns.PlaceName(1454,.5,.5,'Upstairs, Level 2') check(nm and not nm:find('Upstairs'),'generic floor label left out: '..tostring(nm))
nm=ns.PlaceName(1454,.5,.5,'Orgrimmar (bridge)') check(nm=='Orgrimmar (bridge)','zone already in the label: '..tostring(nm))
ns.Coords=function(x,y) return ('%.1f, %.1f'):format(x*100,y*100) end
print(ns.PointName(1454,.5,.5))
print('FAILS '..fails)
