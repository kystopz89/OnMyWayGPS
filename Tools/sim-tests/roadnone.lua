-- (batch 63) Prefer Roads "None": walks are no longer than with Strong, and none longer than ~2% over
-- the shortest found. Run: MAPS=0,1 py h.py roadnone.lua   (GRID=1 for Collision Routes)
loadf('e2elib.lua')
Trip('warmup',0,-600,-500,0,-650,-520,{more=1})
math.randomseed(7)
local function walk(a,b)
  ns.Nav.Stop() PUT(a.c,a.x,a.y) ns.Floors.Track(a.c,a.x+500,a.y,1,.5,.5) ns.Floors.Track(a.c,a.x,a.y,ZONE(a.c,a.x,a.y),.5,.5)
  ns.Nav.Start({STOP(b.c,b.x,b.y,'Goal')}) local r=ns.Nav.Route()
  for _=1,800 do if r.paths[r.idx]~=nil then break end Upd() TICK() end
  local p=r.paths[r.idx] return type(p)=='table' and Len(p) or nil
end
local zones={{0,-9000,400},{0,-600,-500},{1,300,-4700},{1,-2300,-400},{0,2000,300},{1,6500,600}}
local n,shorter,longer,sumS,sumN=0,0,0,0,0
for k=1,36 do local z=zones[(k-1)%#zones+1]
  local a={c=z[1],x=z[2]+math.random(-300,300),y=z[3]+math.random(-300,300)}
  local b={c=a.c,x=a.x+math.random(-500,500),y=a.y+math.random(-500,500)}
  ns.SetRoadPref('strong') local ls=walk(a,b)
  ns.SetRoadPref('none') local ln=walk(a,b)
  ns.db.roads='normal' local lo=ns.RoadPref().key
  if ls and ln then n=n+1 sumS,sumN=sumS+ls,sumN+ln if ln<ls-1 then shorter=shorter+1 elseif ln>ls+1 then longer=longer+1 print(('  longer with None: #%d %.0f vs %.0f'):format(k,ln,ls)) end end
end
print(('%d walks: None shorter in %d, longer in %d; total %.0f yd (Strong) vs %.0f yd (None); saved "normal" reads as %s'):format(n,shorter,longer,sumS,sumN,ns.RoadPref().key))
