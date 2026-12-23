-- The same trips with floor maps kept, and with every one packed away between steps: the routes and floors must match.
-- Run: MAPS=0,1 GRID=1 py h.py evict.lua
loadf('e2elib.lua') local FL,WG=ns.Floors,ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
local function mb() collectgarbage() collectgarbage() return collectgarbage('count')/1024 end
local T={{1,1500,-4400,-450,-2650},{1,-450,-2650,-1200,100},{1,-450,-2650,-7100,-3700},{0,1600,240,-200,1300},{0,-8900,600,-10500,1000},{0,-9400,70,-4900,-1000}}
local function run(mode)
 local out,top={},0
 for _,q in ipairs(T) do
  local r
  if mode then
   local co=coroutine.create(function() return WG.Search({c=q[1],x=q[2],y=q[3]},{c=q[1],x=q[4],y=q[5]},nil,nil,function() return true end) end)
   while true do local ok,v=coroutine.resume(co) if not ok then error(v) end if coroutine.status(co)=='dead' then r=v break end if mode==2 then FL.Trim(0,-1) end end
  else r=WG.Search({c=q[1],x=q[2],y=q[3]},{c=q[1],x=q[4],y=q[5]}) end
  for i=2,#r do local a,b=r[i-1],r[i] out[#out+1]=string.format('%.1f %.1f %s %s',b.x,b.y,tostring(b.z),tostring(b.fl))
   local a1,rr,cc=FL.At(q[1],b.x,b.y) out[#out+1]=a1 and (a1.n..'/'..rr..'/'..cc) or '-' 
   if mode==2 then FL.Trim(0,-1) end end
  top=math.max(top,FL.OpenBytes()) if mode==1 then FL.Trim(nil,-1) end
 end
 return out,top
end
local a=run() local m1=mb() local e1=FL.OpenBytes()/1048576 local b=run(1) FL.Trim(nil,-1) local m1b,e1b=mb(),FL.OpenBytes()/1048576 local c=run(2) FL.Trim(0,-1) local m2=mb()
local function same(p,q) if #p~=#q then return 'length' end for i=1,#p do if p[i]~=q[i] then return i..': '..p[i]..' | '..q[i] end end return 'same' end
print(#a,'sliced:',same(a,b),'packed away each step:',same(a,c))
print(string.format('memory kept %.0f MB (floors about %.0f), trimmed %.0f (%.0f), all packed away %.0f',m1,e1,m1b,e1b,m2))
