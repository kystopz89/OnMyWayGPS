-- (batch D) Durotar main road routes, Prefer Roads strong; writes the points to OUTF. MAPS=1 GRID=1
local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
ns.RoadPref=function() return {road=.12,h=.3} end
local f=io.open(os.getenv('OUTF'),'w')
for _,r in ipairs{{'gate-razor',1300,-4400,355,-4735},{'razor-river',355,-4735,313,-3795},{'razor-senjin',355,-4735,-608,-4705},{'gate-senjin',1300,-4400,-608,-4705}} do
  local p=WG.Path(1,r[2],r[3],nil,r[4],r[5],nil,{})
  f:write(r[1]) for i=1,#(p or {}) do f:write((' %.1f,%.1f'):format(p[i].x,p[i].y)) end f:write('\n')
  print(r[1], p and #p or 'no path')
end
f:close()
