-- the level saved when you talk to someone (FL.RememberHere) after walking to them: right, wrong or not saved.
-- Everyone with a known height at a spot with more than one level. Run: MAPS=0 (and 1) py h.py metlevel.lua
loadf('eventlib.lua') local FL,WG=ns.Floors,ns.WalkGrid local sqrt=math.sqrt loadf(ADDONDIR..'/Data/NpcHeights.lua') ns.db.walkGrid=true WG.Load()
ns.RoadPref=function() return {road=.25,h=.45} end IsFalling=function() return false end math.randomseed(3)
local R={} local function add(k) R[k]=(R[k] or 0)+1 end local bad={}
for c in pairs(ns.npcSpots) do if WG.Has(c) then local s,ids=ns.npcSpots[c],ns.npcIds[c] for i=1,#s,3 do local x,y,z=s[i],s[i+1],s[i+2] local m=ZONE(c,x,y)
 local zs=WG.CellZs(c,x,y) or {} local e=#zs>=2 and FL.Stacked(c,x,y,m,.5,.5)
 if e then local an=math.random()*6.28 local p=WG.Path(c,x+70*math.cos(an),y+70*math.sin(an),nil,x,y,z,{swimOff=true}) local gap=not p for _,q in ipairs(p or {}) do if q.gap or q.lift then gap=true end end
  if not gap and #p>3 and WG.PieceKind(c,p[2].x,p[2].y,p[2].z or 0)~='cut' then FL.Track(c,p[1].x+400,p[1].y,m,.5,.5) FL.Landed(c,p[1].x,p[1].y,nil)
   for k=1,#p-1 do local q,w=p[k],p[k+1] local L=sqrt((w.x-q.x)^2+(w.y-q.y)^2) for t=0,L,.7 do local f=L>0 and t/L or 0 TICK() PUT(c,q.x+(w.x-q.x)*f,q.y+(w.y-q.y)*f) FL.Track(c,q.x+(w.x-q.x)*f,q.y+(w.y-q.y)*f,m,.5,.5) end end
   PUT(c,x,y) ns.db.metById=nil FL.RememberHere('c1') local t=ns.db.metById and ns.db.metById[c] and ns.db.metById[c].c1 local v=t and t[3]
   local low=1e9 for _,q in ipairs(zs) do if WG.PieceKind(c,x,y,q)~='cut' then low=math.min(low,q) end end
   if not v then add('not saved') else local h=v=='g' and low or v if math.abs(h-z)<=4 then add('right') else add('WRONG') bad[#bad+1]=string.format('%d %.0f,%.0f true %.0f saved %s',ids[(i-1)/3+1],x,y,z,tostring(v)) end end
  end end end end end
for k,v in pairs(R) do print('MET',k,v) end for i=1,math.min(8,#bad) do print('  ',bad[i]) end
