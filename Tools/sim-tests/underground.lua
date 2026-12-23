-- the "underground" name at every known person's spot, and map clicks over places under the ground (HANDOVER 132)
loadf('eventlib.lua') local FL=ns.Floors loadf(ADDONDIR..'/Data/NpcHeights.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.db.allowSwim=false
local n,u,wrong,all=0,0,0,0 local ex={}
for c=0,1 do local s=ns.npcSpots[c] for i=1,#s,3 do local x,y,z=s[i],s[i+1],s[i+2] local lv=FL.SpotLevels(c,x,y,ZONE(c,x,y),.5,.5,true,true)
 if lv and #lv>=2 then local g,f for _,o in ipairs(lv) do if o.ground then g=o else f=(f or 0)+1 end end
  if g and f then n=n+1 local top for _,o in ipairs(lv) do if o.z then all=all+1 if not top then top=o end if o.under then u=u+1 end end end
   if top and top.under then ex[#ex+1]=string.format('%d:%.0f,%.0f z%.0f %s yd %s',c,x,y,top.z,tostring(top.under),top.label or top.area or '?') end end end end end

print('UG','spots with ground and floors',n,'floors',all,'underground',u,'highest floor underground',#ex)
for _,e in ipairs(ex) do local yd=tonumber(e:match(' (%d+) yd')) if yd and yd<14 then print('UGX',e) end end
-- map clicks: over people under the ground with nothing walked on foot there but the ground
if not ns.Dest then loadf(ADDONDIR..'/Destination.lua') end
ns.MapFromWorld=nil local Nav=ns.Nav local W,sp=Nav.World,nil local clicks,down=0,0
for c=0,1 do local s=ns.npcSpots[c] for i=1,#s,3 do local x,y=s[i],s[i+1] if FL.OnlyBelow(c,x,y) then clicks=clicks+1 Nav.World=function() return c,x,y end local t=ns.Dest.Deeper({point=true,mapID=1420,x=.5,y=.5,name='p'},true) if t.below then down=down+1 end end end end Nav.World=W
print('UG','clicks over places only reached from below',clicks,'sent down',down)
