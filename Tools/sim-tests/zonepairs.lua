-- 20 random routes in each hand-traced zone (PAIRS in the TRACES file), written out to compare two sets of map data (GRIDDIR). Run: TRACES=file OUT=file GRIDDIR=dir/ MAPS=0,1 py h.py zonepairs.lua
loadf('eventlib.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
loadf(os.getenv('TRACES')) local out=io.open(os.getenv('OUT'),'w')
for i,q in ipairs(PAIRS) do local t0=os.clock() local p=WG.Path(q.c,q[1],q[2],nil,q[3],q[4],nil,{swimOff=false}) local ms=(os.clock()-t0)*1000
 out:write(i,' ',q.z,' ',q.c,' ',string.format('%.0f',ms)) for _,v in ipairs(p or {}) do out:write(string.format(' %.1f,%.1f%s',v.x,v.y,v.gapAfter and 'g' or '')) end out:write('\n') end out:close()
print('\nMEM',collectgarbage('count')/1024)
