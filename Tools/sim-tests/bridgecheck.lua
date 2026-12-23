-- (batch E) Every bridge or stair marked in Tools\roads\walkgrid\bridges.txt: does a Collision Routes line
-- from 4 yd past one end to 4 yd past the other cross it, rather than going round or down under it?
-- Needs a list in world yards (continent;zone;name;n,w n,w ...): BRIDGES_WORLD=<file>.
-- Run: MAPS=0,1 GRID=1 BRIDGES_WORLD=<file> py h.py bridgecheck.lua
-- The list has no heights, so each end is tried at every floor height within a cell of it (and with none):
-- the best route counts. (A mesa top over a canyon has two heights at one spot, and in game you stand on one.)
local WG=ns.WalkGrid ns.db.walkGrid=true if WG.Load then WG.Load() end
ns.RoadPref=nil
local sqrt=math.sqrt
-- the grid's private Zof, found through the upvalues
local function up(f,name,seen) seen=seen or {} if seen[f] then return end seen[f]=true
  for i=1,200 do local n,v=debug.getupvalue(f,i) if not n then break end
    if n==name then return v end
    if type(v)=='function' then local r=up(v,name,seen) if r then return r end end end end
local Zof=up(WG.Path,'Zof')
local function heights(c,x,y)
  local hs,seen={false},{}
  for dx=-4,4,4 do for dy=-4,4,4 do for _,u in ipairs(WG.CellNodes(c,x+dx,y+dy)) do local z=Zof(u)
    if z then local k=math.floor(z/3+0.5) if not seen[k] then seen[k]=true hs[#hs+1]=z end end end end end
  return hs
end
local fails,n=0,0
for line in io.lines(os.getenv('BRIDGES_WORLD')) do
  local c,zone,name,rest=line:match('^(%d+);(%d+);([^;]*);(.*)$') c=tonumber(c)
  local P={} for a,b in rest:gmatch('(%-?[%d%.]+),(%-?[%d%.]+)') do P[#P+1]={x=tonumber(a),y=tonumber(b)} end
  if #P>=2 then n=n+1
    -- the line's length and 4 yd past each end
    local L=0 for i=2,#P do L=L+sqrt((P[i].x-P[i-1].x)^2+(P[i].y-P[i-1].y)^2) end
    local function past(a,b) local d=sqrt((a.x-b.x)^2+(a.y-b.y)^2) if d<0.01 then return {x=a.x,y=a.y} end return {x=a.x+(a.x-b.x)/d*4,y=a.y+(a.y-b.y)/d*4} end
    local A,B=past(P[1],P[2]),past(P[#P],P[#P-1])
    local best,bestOk,bestLen
    for _,za in ipairs(heights(c,A.x,A.y)) do for _,zb in ipairs(heights(c,B.x,B.y)) do
    local p,why=WG.Path(c,A.x,A.y,za or nil,B.x,B.y,zb or nil,{swimOff=true})
    local res,ok,len
    -- how far the line strays from the marked line, its length, and its lowest point in the middle third
    local function distToLine(q) local best=1e9 for i=2,#P do local a,b=P[i-1],P[i] local dx,dy=b.x-a.x,b.y-a.y local l2=dx*dx+dy*dy
      local t=l2>0 and math.max(0,math.min(1,((q.x-a.x)*dx+(q.y-a.y)*dy)/l2)) or 0 local d=sqrt((q.x-a.x-t*dx)^2+(q.y-a.y-t*dy)^2) if d<best then best=d end end return best end
    local res
    if not p then res=('NO PATH (%s)'):format(tostring(why)) ok=false
    else
      len=0 local stray,gap=0,false
      for i=1,#p do if i>1 then len=len+sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) end
        if p[i].gap then gap=true end
        -- (sample the segment, not only its corners)
        if i>1 then for k=0,4 do local q={x=p[i-1].x+(p[i].x-p[i-1].x)*k/4,y=p[i-1].y+(p[i].y-p[i-1].y)*k/4} stray=math.max(stray,distToLine(q)) end end end
      local z1,z2=p[2] and p[2].z or p[1].z,p[#p-1] and p[#p-1].z or p[#p].z
      local mid=1e9 local acc=0
      for i=2,#p do acc=acc+sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) if p[i].z and acc>len/3 and acc<2*len/3 then mid=math.min(mid,p[i].z) end end
      local lo=math.min(z1 or 1e9,z2 or 1e9)
      local dip=(mid<1e9 and lo<1e9) and lo-mid or 0
      ok=not gap and stray<=8 and len<=1.4*(L+8)+10 and dip<=5
      res=('%s  line %.0f yd, route %.0f yd, strays %.0f yd, dips %.1f yd%s'):format(ok and 'ok  ' or 'FAIL',L,len,stray,dip,gap and ', dotted part' or '')
    end
    if ok and not bestOk or (ok==bestOk and (len or 1e9)<(bestLen or 1e9)) or not best then best,bestOk,bestLen=res,ok,len end
    end end
    local res=best if not bestOk then fails=fails+1 end
    print(('%-4s %-48s %s'):format(zone,name,res))
  end
end
print(('FAILS %d of %d'):format(fails,n))
