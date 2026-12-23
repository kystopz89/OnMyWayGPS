-- (batch O) Ataeric's book by the Sepulcher (Silverpine 43.4, 41.2): the floor data's cells there flip between
-- "the ground and the tomb's floor at 105" and "the tomb's floor only" every few yards. A stop on any spot within
-- 4 yd of the book (an icon's spot can be a yard or two off) must get the "Level not known" note (two or more
-- levels, a guessed level) and Pick Level must list both levels.
-- Run: MAPS=0 py h.py ataeric.lua
-- (batch Q: with the people's and objects' heights loaded, as in game: Sarah Goode stands over the book, 2 yd off)
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
local n0,w0=1666.67-.412*2800, 3450-.434*4200
local fails,tot=0,0
for dy=-4,4,1 do for dx=-4,4,1 do if dx*dx+dy*dy<=16 then
  tot=tot+1
  local x,y=n0+dx,w0+dy
  local lv=FL.StopLevels(0,x,y,nil,1421,.434,.412)
  local p,how=FL.ForStop(0,x,y,1421,.434,.412,true,nil,nil)
  local nl=FL.NearLevels(0,x,y,1421,.434,.412)
  local ok=lv and #lv>=2 and how=='guess' and nl and #nl>=2
  if not ok then fails=fails+1 print(('%+d,%+d: levels %s, level %s, Pick Level list %s: FAIL'):format(dx,dy,tostring(lv and #lv),how,tostring(nl and #nl))) end
end end end
print(('%d spots within 4 yd, %d without the note'):format(tot,fails))
-- the compass and Pick Level for an icon stop (not a map point) a yard or two off the book, where the cell itself has no floor
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local function txt() local a=ns.ArrowFrame(false) or ns.ArrowFrame() return ns.OneLine((a.name and a.name.text) or '?') end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local listed
ns.PickLevel=function(spot,go,title) local c,n,w=Nav.World(spot.mapID,spot.x,spot.y) local L=FL.SpotLevels(c,n,w,spot.mapID,spot.x,spot.y,true,true) listed=L and #L or 0
  local o=L and L[#L] if o then spot.below=o.pick or o.z spot.levelLabel=o.label or ('z '..tostring(o.z)) end go(spot) end
for _,d in ipairs({{-2,-2},{0,0}}) do
  Nav.Stop() PUT(0,n0+60,w0) FL.Track(0,n0+560,w0,1,.5,.5) FL.Track(0,n0+60,w0,1421,.5,.5)
  local st=STOP(0,n0+d[1],w0+d[2],"Ataeric's book") st.point=nil
  Nav.Start({st}) local r=Nav.Route() for _=1,300 do tick() if r.paths[1]~=nil then break end end tick(3)
  local hasNote=txt():find('Level not known',1,true)~=nil
  listed=nil Nav.PickLevel() for _=1,300 do tick() if r.paths[1]~=nil then break end end tick(3)
  local p1=r.paths[1] local e1=type(p1)=='table' and p1[#p1]
  local ok=hasNote and listed and listed>=2
  if not ok then fails=fails+1 end
  print(('icon stop %+d,%+d: note %s, Pick Level lists %s levels, after picking: below %s, line ends z %s%s'):format(d[1],d[2],tostring(hasNote),tostring(listed),tostring(r.stops[1].below),tostring(e1 and e1.z),ok and '' or ': FAIL'))
end
print('FAILS '..fails)
