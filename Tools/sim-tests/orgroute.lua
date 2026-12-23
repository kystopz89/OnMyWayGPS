local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
if os.getenv('STRONG') then ns.RoadPref=function() return {road=.12,h=.3} end end
local f=io.open(os.getenv('OUTF'),'w')
for _,r in ipairs{{'gate-drag',1553.6,-4381.9,1833.3,-4516.6},{'gate-cleft',1553.6,-4381.9,1775,-4240},{'drag-honor',1833.3,-4516.6,2050,-4600},{'gate-spirits',1553.6,-4381.9,1500,-4150}} do
  local p=WG.Path(1,r[2],r[3],nil,r[4],r[5],nil,{})
  f:write(r[1]) for i=1,#(p or {}) do f:write((' %.1f,%.1f'):format(p[i].x,p[i].y)) end f:write('\n')
  print(r[1], p and #p or 'no path')
end
f:close()
