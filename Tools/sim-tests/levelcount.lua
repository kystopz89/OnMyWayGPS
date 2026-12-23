-- level lists at every known person's spot: how long, and is the person's own level in it (HANDOVER 131)
loadf('eventlib.lua') local FL=ns.Floors loadf(ADDONDIR..'/Data/NpcHeights.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.db.allowSwim=false
local n,miss,tot,hist,multi=0,0,0,{},0 local missl={}
for c=0,1 do local s=ns.npcSpots[c] for i=1,#s,3 do local x,y,z=s[i],s[i+1],s[i+2] local lv=FL.SpotLevels(c,x,y,ZONE(c,x,y),.5,.5,true,true)
 if lv and #lv>=2 then n=n+1 tot=tot+#lv hist[#lv]=(hist[#lv] or 0)+1 local ok=false for _,o in ipairs(lv) do if o.z and math.abs(o.z-z)<=4 or o.street and math.abs(o.street-z)<=4 then ok=true end end
  if not ok then for _,o in ipairs(lv) do if o.ground and not o.street then for _,g in ipairs((WG.MainZs(c,x,y))) do if math.abs(g-z)<=5 then ok=true end end if #(WG.MainZs(c,x,y))==0 then ok=true end end end end
  if not ok then miss=miss+1 missl[#missl+1]=string.format('%d:%.0f,%.0f,%.0f',c,x,y,z) end end end end
local h={} for k=2,8 do h[#h+1]=k..':'..(hist[k] or 0) end print('LV',os.getenv('L1') or 'now','people with 2+ levels',n,'levels in all',tot,'by count',table.concat(h,' '),'own level missing',miss) print('MISS',table.concat(missl,' '))
