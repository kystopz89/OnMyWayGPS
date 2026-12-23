local WG=ns.WalkGrid ns.Print=print ns.db.walkGrid=true local PR={road=.25,h=.45} ns.RoadPref=function() return PR end
assert(WG.Has(0)) local bad,y,mx=0,0,0 math.randomseed(3)
local function str(p) local t={} for _,q in ipairs(p) do t[#t+1]=string.format('%.1f,%.1f,%s,%s',q.x,q.y,tostring(q.z),tostring(q.gapAfter)) end return table.concat(t,' ') end
for k=1,40 do local a={c=0,x=math.random(-12000,2500),y=math.random(-3500,1000)} local b={c=0,x=a.x+math.random(-2500,2500),y=a.y+math.random(-2000,2000)}
 local d=str(WG.Search(a,b)) local r local co=coroutine.create(function() r=WG.Search(a,b,nil,nil,function() return true end) end)
 local last=os.clock()
 while coroutine.status(co)~='dead' do local t=os.clock() assert(coroutine.resume(co)) mx=math.max(mx,os.clock()-t) y=y+1 if y%3==0 then WG.Reachable(1,1500,-4400) WG.Reachable(0,1729,69,61.7) end end
 if str(r)~=d then bad=bad+1 end end
print('40 routes in slices with map lookups between: different',bad,'slices',y,string.format('longest slice %.1f ms',mx*1000))
print('Ruins yard reachable',tostring(WG.Reachable(0,1729,69,61.7)),'courtyard',tostring(WG.Reachable(0,1790,250,59.7)))
-- data add-on missing
ns.walkgrid=nil OpenMapNavKitGridData=nil C_AddOns.LoadAddOn=function() return false,'DISABLED' end WG.Set(true) print('without data: Has',tostring(WG.Has(0)),tostring(WG.Has(0)))
