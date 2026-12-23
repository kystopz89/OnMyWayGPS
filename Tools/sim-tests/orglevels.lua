local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
for _,p in ipairs{{1568.0,-4319.8},{1567.9,-4304.9},{1500,-4400},{1450,-4390},{1420,-4380}} do
  local lv=ns.Floors.Levels(1,p[1],p[2],1411)
  local s={}
  for _,o in ipairs(lv or {}) do s[#s+1]=(o.ground and 'ground' or ('%.1f %s'):format(o.z,tostring(o.area)))..' reach='..tostring(WG.Reachable(1,p[1],p[2],(not o.ground) and o.z or nil)) end
  print(p[1],p[2],table.concat(s,' | '))
end
