-- batch J: a map point where floors are stacked and nothing is known of its level: grey "Level not known"
-- note in the compass, and Pick Level (the "Did you mean..." list) sets the stop's level and works the leg out again
loadf("e2elib.lua") local FL,Nav=ns.Floors,ns.Nav loadf(ADDONDIR.."/Data/NpcHeights.lua") loadf(ADDONDIR.."/Data/ObjectHeights.lua")
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local function txt() local a=ns.ArrowFrame(false) or ns.ArrowFrame() return ns.OneLine((a.name and a.name.text) or '?') end
local GX,GY=2269.5,244.9          -- Brill inn: ground floor and upstairs
local lv=FL.Levels(0,GX,GY,1420,0,0) print('levels here',lv and #lv) for i,o in ipairs(lv or {}) do print('',i,o.ground,o.z,o.pick,o.label) end
local picked
ns.PickLevel=function(spot,go,title) print('picker:',title,spot.name) local o=picked spot.below=o.pick or o.z spot.levelLabel=o.label or ('z '..tostring(o.z)) spot.name='Map point, '..spot.levelLabel go(spot) end
Nav.Stop() PUT(0,GX+60,GY) FL.Track(0,GX+560,GY,1,.5,.5) FL.Track(0,GX+60,GY,1420,.5,.5)
local s=STOP(0,GX,GY,'Map point, Brill') s.mapID=1420 s.x,s.y=0,0
-- (e2elib's STOP gives map 1420 coordinates)
s=STOP(0,GX,GY,'Map point, Brill')
Nav.Start({s}) local r=Nav.Route() for _=1,300 do tick() if type(r.paths[1])=='table' then break end end tick(3)
local info=Nav.LevelInfo() print('level info',info and info.how,info and #info.levels,info and info.cur)
print('compass:',txt())
check(info and info.how=='guess','nothing known: a guess')
check(txt():find('Level not known. Not here? Use Pick Level',1,true)~=nil,'grey note in the compass')
local p0=r.paths[1] local e0=p0[#p0]
print(string.format('line ends z %s',tostring(e0.z)))
-- pick the other level
local want for _,o in ipairs(lv) do if (o.z or 0)~=(e0.z or 0) and not (o.ground and not e0.z) then want=o end end
picked=want
Nav.PickLevel() for _=1,300 do tick() if type(r.paths[1])=='table' then break end end tick(3)
local p1=r.paths[1] local e1=type(p1)=='table' and p1[#p1]
print(string.format('after the pick: below %s, label %s, name %s, line ends z %s',tostring(r.stops[1].below),tostring(r.stops[1].levelLabel),ns.OneLine(r.stops[1].name),e1 and tostring(e1.z)))
check(p1~=p0 and e1 and tostring(e1.z)~=tostring(e0.z),'the line goes to the level picked')
info=Nav.LevelInfo() print('compass:',txt())
check(txt():find('Level not known',1,true)==nil and txt():find('Level unsure',1,true)==nil,'no level note once picked')
-- a person with a known height: no note
Nav.Stop() local q=STOP(0,GX,GY,'Renee') q.point=nil q.npc=5688 Nav.Start({q}) r=Nav.Route() for _=1,300 do tick() if type(r.paths[1])=='table' then break end end tick(3)
print('Renee:',Nav.LevelInfo() and Nav.LevelInfo().how,'|',txt())
check(txt():find('Level not known',1,true)==nil,'someone whose height is known: no note')
print('FAILS',fails)
