-- (scratch) a saved place downstairs in the Brill inn with no level, routed from beside it downstairs
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
Trip('warmup',0,2250,280,0,2100,300,{more=1}) IsIndoors=function() return true end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
for _,g in ipairs{false,true} do ns.db.walkGrid=g or nil
 for _,P in ipairs{{2250.1,242.8,2268.2,242.8},{2262,240,2268.2,242.8}} do
  local x,y=P[1],P[2] Nav.Stop() PUT(0,x,y) local real=FL.TakeSaved FL.Track(0,x+500,y,1,.5,.5) FL.Track(0,x,y,1420,.5,.5) local me=FINDUP(FL.Track,'me') for k in pairs(me) do me[k]=nil end FL.TakeSaved=function() return nil end FL.Track(0,x,y,1420,.5,.5) FL.TakeSaved=real
  print('me', FL.Current() and FL.Current().z or 'ground', FL.Unknown())
  local s=STOP(0,P[3],P[4],'Place') s.mapID=1420 Nav.Start({s}) local rt=Nav.Route() for _=1,300 do tick() if rt.paths[1]~=nil then break end end
  local p=rt.paths[1] local t={} for _,q in ipairs(type(p)=='table' and p or {}) do t[#t+1]=string.format('%.0f,%.0f:%s',q.x,q.y,q.z and string.format('%.0f',q.z) or '-') end
  print((g and 'grid' or 'usual'),'stop level',tostring(s.below),tostring(Nav.LevelInfo and Nav.LevelInfo(s)),'| straight',math.floor(math.sqrt((x-P[3])^2+(y-P[4])^2)),'| line',type(p)=='table' and math.floor(Len(p)) or tostring(p),table.concat(t,' '))
 end end
-- the Undercity trip from the inn's ground floor (the author's spot)
ns.db.walkGrid=true Nav.Stop() PUT(0,2250.1,242.8) local me=FINDUP(FL.Track,'me') for k in pairs(me) do me[k]=nil end FL.Track(0,2250.1,242.8,1420,.5,.5)
print('me', FL.Current() and FL.Current().z or 'ground')
Nav.Start({STOP(0,1800,250,'UC gate')}) local rt=Nav.Route() for _=1,300 do TICK() Upd() if rt.paths[rt.idx]~=nil then break end end
local p=rt.paths[rt.idx] local t={} for i,q in ipairs(type(p)=='table' and p or {}) do if i<=10 then t[#t+1]=string.format('%.0f,%.0f:%s',q.x,q.y,q.z and string.format('%.0f',q.z) or '-') end end print('to UC gate first pts',table.concat(t,' '))
for _,lv in ipairs(FL.Levels(0,2268.2,242.8,1420,.618,.521,true) or {}) do print('level at Lower:',lv.ground and 'ground' or lv.z,lv.label,lv.pick) end
