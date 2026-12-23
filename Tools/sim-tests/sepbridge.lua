-- (batch E) Brill to south of the Sepulcher (Silverpine): over the bridge at 49.7, 29.6 (world 838, 1361,
-- deck 55.7), not through the stream east of it. Run: MAPS=0 GRID=1 py h.py sepbridge.lua
local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
for _,mode in ipairs{{'roads off',nil},{'roads strong',{road=.12,h=.3}}} do
  ns.RoadPref=mode[2] and function() return mode[2] end or nil
  for _,goal in ipairs{{'Sepulcher south',480,1640},{'bridge south bank',800,1361}} do
    local p=WG.Path(0,2250,280,nil,goal[2],goal[3],nil,{})
    local best,bz=1e9,nil
    for i=2,#(p or {}) do local a,b=p[i-1],p[i] for k=0,10 do local x,y=a.x+(b.x-a.x)*k/10,a.y+(b.y-a.y)*k/10
      local d=math.sqrt((x-838)^2+(y-1361)^2) if d<best then best,bz=d,b.z end end end
    print(('%-12s to %-18s: %s, nearest the bridge middle %.0f yd (z %s)'):format(mode[1],goal[1],p and #p..' points' or 'no path',best,tostring(bz)))
  end
end
