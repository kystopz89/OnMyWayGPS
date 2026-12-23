-- My Places in the Brill inn with the real floor data: places "Lower" (ground floor 34.5) and "Up" (41)
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
IsIndoors=function() return true end
UnitPosition=function() return 0,0,0,0 end
local places={ {name='Lower',spots={0,2268.2,242.8,0,false},level=34.5,marker=true},
 {name='Up',spots={0,2262,240,0,false},level=41,marker=true},
 {name='Open',spots={0,2250,260,0,false},level='ground',marker=true} }
ns.Entrances={Places=function() return places end}
ns.db.placeMarkers=true
ns.MiniView=function(w) return w/2-4,0,0 end
ns.WorldToCanvas=function() return .5,.5 end ns.MapArtLevel=function() return 10 end
ns.COLOR_SETTINGS={} ns.ColorKey=function() return 'Auto' end ns.AccentRGB=function() return .1,.8,.7 end ns.ColorRGB=function() return 1,1,1 end
local made={} local CF=CreateFrame
CreateFrame=function(...) local f=CF(...) made[#made+1]=f return f end
loadf(ADDONDIR..'/PlaceMarks.lua')
local drv=made[#made]
local PL=FINDUP(drv.scripts.OnUpdate,'Player')
-- (batch K) markers always show, whatever the floor: every place is expected in every line below
local function show(tag)
  local c,n,w,z,g=PL() local t={} for _,e in ipairs(places) do t[#t+1]=e.name end
  print(tag, 'floor', FL.Current() and FL.Current().z or 'ground', 'shown:', table.concat(t,' '))
end
local function at(x,y,zfloor) PUT(0,x,y) local me=FINDUP(FL.Track,'me') for k in pairs(me) do me[k]=nil end FL.Track(0,x+500,y,1420,.5,.5) for k in pairs(me) do me[k]=nil end FL.TakeSaved=function() return zfloor end FL.Track(0,x,y,1420,.5,.5) end
at(2250.1,242.8,'g') show('inn ground floor')
at(2250.1,242.8,41) show('inn upstairs')
at(2200,300,'g') show('outside 70 yd')
at(2000,300,'g') show('outside 260 yd')
