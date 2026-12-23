-- places reached only by lift or portal (iso floors): how the level list calls them ("underground, N yd down", underground
-- with no depth, or nothing), sampled over the floor data by map. MAPS=0 or 1
loadf('eventlib.lua') loadf('maps.lua') local FL=ns.Floors local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() math.randomseed(3)
local T,ex,t0={}, {},os.clock()
for c=0,1 do if ns.floors[c] then local seen={} for _,a in pairs(ns.floors[c].areas or ns.floors[c]) do if type(a)=='table' and a.d and not seen[a] then seen[a]=true local L={}
 for k,e in pairs(FL.Cells(a)) do for j=1,#e do if e.iso[j] then L[#L+1]={k,e[j],e.map[j] or 0} end end end
 for _=1,math.min(#L,60) do if os.clock()-t0>70 then break end local q=L[math.random(#L)] local r,col=math.floor(q[1]/a.wd),q[1]%a.wd
  local x,y if FL.CellXY then x,y=FL.CellXY(a,r,col) else x,y=a.n-(r+.5)*2,a.w-(col+.5)*2 end
  local a2,r2,c2=FL.At(c,x,y) if a2==a and r2==r and c2==col then for _,own in ipairs{true,false} do local lv=FL.SpotLevels(c,x,y,own and q[3] or 1420,.5,.5,own)
   local key=c..' map '..q[3]..(own and ' own map' or ' zone map') T[key]=T[key] or {n=0,yd=0,bare=0,none=0,single=0,lo=1e9,hi=-1e9} local t=T[key]
   if not lv then t.single=t.single+1 else for _,o in ipairs(lv) do if o.z and math.abs(o.z-q[2])<=1 then t.n=t.n+1 if type(o.under)=='number' then t.yd=t.yd+1 t.lo=math.min(t.lo,o.under) t.hi=math.max(t.hi,o.under) elseif o.under then t.bare=t.bare+1 else t.none=t.none+1 end break end end end end end end
end end end end
local K={} for k in pairs(T) do K[#K+1]=k end table.sort(K) for _,k in ipairs(K) do local t=T[k] print(k,'listed',t.n,'with depth',t.yd,t.yd>0 and (t.lo..'..'..t.hi) or '','underground only',t.bare,'nothing',t.none,'no list',t.single) end
