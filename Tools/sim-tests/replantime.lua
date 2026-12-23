-- how long after leaving the line a new one comes, six times in a row (HANDOVER 131)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt local V=os.getenv('V')
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() IsFalling=function() return false end IsSwimming=function() return false end
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local PT=ns.Travel.Plan ns.Travel.Plan=function() return nil,0,0 end
local DT=0 do local a=GetTime() TICK() DT=GetTime()-a end
-- leave the line sideways again and again: how long until a new line
for _,Z in ipairs{{'Tirisfal road',0,2250,600,2000,-500},{'Barrens',1,-450,-2650,-1500,-2500}} do
 PUT(Z[2],Z[3],Z[4]) for _=1,5 do TICK() end Nav.Start({STOP(Z[2],Z[5],Z[6],'Goal')}) local r=Nav.Route() for _=1,200 do TICK() Upd() if r.paths[r.idx] then break end end
 for _=1,30 do TICK() Upd() end
 local o={}
 for k=1,6 do local p=r.paths[r.idx] if type(p)~='table' then o[#o+1]='none' break end
  -- 3 s along the line, then straight away from it
  local ci=2 for _=1,math.floor(3/DT) do local P=WHERE() local nx=p[ci] if not nx then break end local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) local s=math.min(d,7*DT) if d<.05 then ci=ci+1 else PUT(Z[2],P.n+(nx.x-P.n)/d*s,P.w+(nx.y-P.w)/d*s) end TICK() Upd() end
  p=r.paths[r.idx] local P=WHERE() local nx=p[math.min(#p,ci+1)] local dx,dy=nx.x-P.n,nx.y-P.w local L=sqrt(dx*dx+dy*dy) dx,dy=-dy/L,dx/L if k%2==0 then dx,dy=-dx,-dy end
  local t0=GetTime() local got for i=1,math.floor(60/DT) do local Q=WHERE() if i*DT<15 then PUT(Z[2],Q.n+dx*7*DT,Q.w+dy*7*DT) end TICK() Upd() if r.paths[r.idx]~=p and type(r.paths[r.idx])=='table' then got=GetTime()-t0 break end end
  o[#o+1]=got and string.format('%.1f s',got) or '60+ s' end
 print('W',V,Z[1],table.concat(o,', ')) end
