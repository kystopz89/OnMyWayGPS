-- routes to people upstairs, both continents: how much of the way runs right beside one edge (a wall or a drop within
-- 1.5 yd on one side only), all of it and on stairs and ramps; bends, length and time (HANDOVER 136)
-- Run: MAPS=0,1 py h.py stairmiddle.lua   (NOMID=1: without the middle rule; RD, HS: Prefer Roads' numbers)
loadf('eventlib.lua') loadf(ADDONDIR..'/Data/NpcHeights.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() local RD,HS=tonumber(os.getenv('RD') or .25),tonumber(os.getenv('HS') or .45) ns.RoadPref=function() return {road=RD,h=HS} end
WG.NO_MIDDLE=os.getenv('NOMID')=='1' local floor=math.floor local fails=0
for c=0,1 do math.randomseed(3) local s=ns.npcSpots[c] local dbg=WG._Debug(c) local G=dbg.G local tot,one,walks,slopeN,slope1,ms,worst,len,pts,none,gone=0,0,0,0,0,0,0,0,0,0,0 local V,LL={},{}
 local function cov(u,cell,q) -- does u, or a node beside it, stand on 2-yd column q of the cell?
  local function h(v) if floor(v/8)~=cell then return false end local x,y=WG.NodeXY(c,v) local r,cc=floor(cell/G.WC),cell%G.WC local cx,cy=G.N1-(r+.5)*4,G.W1-(cc+.5)*4 if math.abs(x-cx)<.01 and math.abs(y-cy)<.01 then return true end local qx,qy=q<=1 and 1 or -1,(q==0 or q==2) and 1 or -1 return (x-cx)*qx>=-.01 and (y-cy)*qy>=-.01 end
  if h(u) then return true end for i=1,dbg.nbrs(u,V,LL) do if LL[i]>0 and h(V[i]) then return true end end return false end
 for i=1,#s,3 do local x,y,z=s[i],s[i+1],s[i+2] local zs=WG.CellZs(c,x,y) or {} local lo=1e9 for _,q in ipairs(zs) do lo=math.min(lo,q) end
  if #zs>=2 and z-lo>5 then local an=math.random()*6.28 local ox,oy=x+70*math.cos(an),y+70*math.sin(an) local t0=os.clock() local p=WG.Path(c,ox,oy,nil,x,y,z,{swimOff=true}) local el=(os.clock()-t0)*1000 local cp=WG.stats.cellPath
   if not p then none=none+1 elseif cp then walks=walks+1 ms=ms+el worst=math.max(worst,el) pts=pts+#p local at=1
    -- the walk's cells hang together (each a step from the one before)
    for j=2,#cp do local ok=false for q=1,dbg.nbrs(cp[j-1],V,LL) do if V[q]==cp[j] then ok=true end end if not ok then gone=gone+1 end end
    for k=2,#p-2 do local a,b=p[k],p[k+1] local dx,dy=b.x-a.x,b.y-a.y local L=math.sqrt(dx*dx+dy*dy) if L>.1 and not b.lift and not b.gap and not a.gap then len=len+L for t=0,L,1 do local X,Y=a.x+dx*t/L,a.y+dy*t/L
      local best,bd for j=at,math.min(#cp,at+40) do local nx,ny=WG.NodeXY(c,cp[j]) local d=(nx-X)^2+(ny-Y)^2 if not bd or d<bd then best,bd=j,d end end at=math.max(1,best-2) local u=cp[best]
      local side=0 for sg=-1,1,2 do local PX,PY=X-dy/L*1.5*sg,Y+dx/L*1.5*sg local r2,c2=floor((G.N1-PX)/2),floor((G.W1-PY)/2) if not cov(u,floor(r2/2)*G.WC+floor(c2/2),(r2%2)*2+c2%2) then side=side+1 end end
      local z1,z2 for j=math.max(1,best-2),math.min(#cp,best+2) do local _,_,zz=WG.NodeXY(c,cp[j]) if zz then z1=math.min(z1 or zz,zz) z2=math.max(z2 or zz,zz) end end
      tot=tot+1 if side==1 then one=one+1 end if z1 and z2-z1>2.5 then slopeN=slopeN+1 if side==1 then slope1=slope1+1 end end end end end end end end
 if gone>0 then fails=fails+1 end
 print('EDGE',c,'walks',walks,'no way',none,'broken steps',gone,string.format('beside one edge %.1f%%, on stairs %.1f%% of %d yd | yd %.1f bends %.1f | ms %.1f worst %.0f',100*one/tot,100*slope1/slopeN,slopeN,len/walks,pts/walks,ms/walks,worst)) end
print('FAILS '..fails)
