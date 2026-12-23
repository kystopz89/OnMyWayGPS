local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
local b={1,1338.5,-5083.2,2273.9,-3680.6}
local cnt,ex,seen=0,{},{}
local hist={}
for i=0,100 do for j=0,100 do
  local mx,my=i/100,j/100
  local n,w=b[4]-my*(b[4]-b[2]),b[5]-mx*(b[5]-b[3])
  local lv=ns.Floors.Levels(1,n,w,1454,mx,my)
  if lv then
    local keep={}
    for _,o in ipairs(lv) do if WG.Reachable(1,(o.surface and o.x) or n,(o.surface and o.y) or w,(not o.ground) and o.z or nil)~=false then keep[#keep+1]=o end end
    hist[#keep]=(hist[#keep] or 0)+1
    local base=false for _,o in ipairs(keep) do if o.label and o.label:find("Basement") then base=true end end
    if base or #keep>=3 then
      cnt=cnt+1
      local s={} for _,o in ipairs(keep) do s[#s+1]=(o.label or (o.ground and 'ground') or o.area or '?')..(o.z and ('@%.0f'):format(o.z) or '')..(o.story and ('/st'..o.story) or '') end
      local key=table.concat(s,'|'):gsub('@%-?%d+','')
      if not seen[key] then seen[key]=true ex[#ex+1]=('%.0f,%.0f: %s'):format(mx*100,my*100,table.concat(s,' | ')) end
    end
  end
end end
local h={} for k,v in pairs(hist) do h[#h+1]=k..' levels: '..v end table.sort(h) print(table.concat(h,'; '))
print('spots with 3+ levels or a basement:',cnt)
for _,e in ipairs(ex) do print(e) end
