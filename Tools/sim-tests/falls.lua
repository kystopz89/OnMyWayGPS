-- falls from upper floors, ledges and bridges anywhere (HANDOVER 132): after landing, is the route worked out from where you are, and never in the air?
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt loadf(ADDONDIR..'/Data/NpcHeights.lua')
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
local fall=false IsFalling=function() return fall end IsSwimming=function() return false end ns.Print=function() end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local tot,bad,airp,skip=0,0,0,0 local seed=7 local function rnd(n) seed=(seed*16807)%2147483647 return seed%n end
for c=0,1 do local s=ns.npcSpots[c] local cnt=#s/3 local tries=0 local got=0
 while got<60 and tries<3000 do tries=tries+1 local i=rnd(cnt)*3+1 local x,y,z=s[i],s[i+1],s[i+2] local a=rnd(628)/100
  -- (a drop of 6 to 40 yd: a walkable spot 8 to 16 yd away, that far under a person's floor)
  local d=8+rnd(9) local lx,ly=x+math.cos(a)*d,y+math.sin(a)*d local zs=WG.MainZs(c,lx,ly) local own=WG.MainZs(c,x,y) local up=false for _,h in ipairs(own) do if math.abs(h-z)<3 then up=true end end
  local lz for _,h in ipairs(zs) do if h<z-6 and h>z-40 then lz=h end end
  if up and lz and zs[#zs]==lz then got=got+1
   local mp=ZONE(c,x,y) local gx,gy=x+150*math.cos(a+2),y+150*math.sin(a+2)
   fall=false Nav.Stop() PUT(c,x,y) FL.Landed(c,x,y,z) for _=1,3 do TICK() FL.Track(c,x,y,mp,.5,.5) end
   Nav.Start({STOP(c,gx,gy,'Goal')}) local r=Nav.Route() local last
   local function tick(n) for _=1,n or 1 do TICK() local P=WHERE() FL.Track(c,P.n,P.w,mp,.5,.5) Upd() local p=r.paths[r.idx] if type(p)=='table' and p~=last then if last and fall then airp=airp+1 end last=p end end end
   for _=1,400 do tick() if r.paths[r.idx] then break end end
   if type(r.paths[r.idx])~='table' then skip=skip+1 else
    local before=r.paths[r.idx] local secs=sqrt(2*(z-lz)/19.3) local k=math.max(4,math.floor(secs/.1)) fall=true for j=1,k do PUT(c,x+(lx-x)*j/k,y+(ly-y)*j/k) tick() end fall=false IsSwimming=function() local u=WG.NodeAt(c,lx,ly,nil) return u and WG.IsWet(c,u) or false end local same=r.paths[r.idx]==before tick(50)
    tot=tot+1 local q=r.paths[r.idx] local ok=type(q)=='table' and (q~=before) and sqrt((q[1].x-lx)^2+(q[1].y-ly)^2)<12 or secs<.95
    if not ok then bad=bad+1 print(string.format('FALL %d:%.0f,%.0f from z%.0f to z%.0f (%.1f s): line kept %s, starts %s',c,x,y,z,lz,secs,tostring(q==before),type(q)=='table' and string.format('%.0f yd off',sqrt((q[1].x-lx)^2+(q[1].y-ly)^2)) or tostring(q))) end end end end end
print('FALLS',tot,'not worked out again',bad,'worked out in the air',airp,'no route to begin with',skip)
