-- /reload on the zeppelin towers: the walk up (all five), the level kept at every step of the stairs and at the top;
-- and a wrong level up there (nothing saved) put right by walking to the docking strip or the stairs. MAPS=0,1
loadf('e2elib.lua') local FL,Nav,WG=ns.Floors,ns.Nav,ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() IsFalling=function() return false end IsSwimming=function() return false end
UnitName=function() return 'T' end GetRealmName=function() return 'R' end
local own=0 GetUnitSpeed=function() return own end UnitFactionGroup=function() return 'Horde' end ns.Print=function() end
Trip('warmup',0,2250,280,0,2100,300,{more=1}) Nav.Stop()
local fails=0 local function ok(b,m) if not b then fails=fails+1 end print((b and 'ok    ' or 'FAIL  ')..m) end
local me for i=1,60 do local n,v=debug.getupvalue(FL.Track,i) if n=='me' then me=v end end
local function clear() for k in pairs(me) do me[k]=nil end end
local function z() return me.p and me.p.z end
local walks={{'Undercity (Orgrimmar side)',0,2250,280,1,1430,-4370},{'Undercity (Grom\'gol side)',0,2250,280,0,-12380,150},{'Orgrimmar (Undercity side)',1,1430,-4370,0,2250,280},{'Orgrimmar (Grom\'gol side)',1,1430,-4370,0,-12380,150},{'Grom\'gol',0,-12380,150,1,1430,-4370}}
for _,q in ipairs(walks) do clear() Nav.Stop() PUT(q[2],q[3],q[4]) FL.Track(q[2],q[3],q[4],ZONE(q[2],q[3],q[4]),.5,.5)
  Nav.Start({STOP(q[5],q[6],q[7],'Goal')}) local r=Nav.Route() local w=r.idx for _=1,400 do TICK() Upd() if r.paths[w] then break end end
  local cur,ci,n,up,bad,ex=nil,2,0,0,0,nil own=7
  local function reload() local P=WHERE() local h=z() if not h or me.unknown then return true,h,h end ns.db.lastFloor={['T-R']={c=P.c,x=P.n,y=P.w,z=h,held=me.p.held or nil}}
    local keep={} for a,b in pairs(me) do keep[a]=b end clear() FL.Track(P.c,P.n,P.w,ZONE(P.c,P.n,P.w),.5,.5) local h2,un=z(),me.unknown clear() for a,b in pairs(keep) do me[a]=b end return h2 and math.abs(h2-h)<=3 and not un,h,h2 end
  while r.idx==w and not r.stops[w].waitRide and n<9000 do local p=r.paths[w] if type(p)=='table' then if p~=cur then cur,ci=p,2 end local P=WHERE() local nx=p[math.min(ci,#p)] local d=math.sqrt((nx.x-P.n)^2+(nx.y-P.w)^2)
      while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=math.sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) end if d>.05 then local m=math.min(d,.7) PUT(P.c,P.n+(nx.x-P.n)/d*m,P.w+(nx.y-P.w)/d*m) end end TICK() Upd() n=n+1
    if z() then up=up+1 local k,a,b=reload() if not k then bad=bad+1 local P=WHERE() ex=string.format('%.0f,%.0f %.1f -> %s',P.n,P.w,a,tostring(b)) end end end own=0
  local k,a,b=reload() ok(k,q[1]..': at the top '..string.format('%.1f, after a /reload %s',a or 0,tostring(b))) ok(bad==0,'   on the way up: lost on '..bad..' of '..up..' steps '..tostring(ex or ''))
  -- up here with the level lost: walk to the ship's side, then the stairs' side
  local P0=WHERE() local s=r.stops[w] ns.db.lastFloor=nil
  local top=s.wz
  for _,t in ipairs{'strip','round'} do clear() Nav.Stop() PUT(P0.c,P0.n,P0.w) FL.Track(P0.c,P0.n,P0.w,ZONE(P0.c,P0.n,P0.w),.5,.5) Nav.Start({STOP(q[5],q[6],q[7],'Goal')}) for _=1,60 do TICK() Upd() end own=7
    local h0=z() local pts=t=='strip' and {{s.wn,s.ww}} or {} if t=='round' then for a=0,330,30 do pts[#pts+1]={s.wn+(P0.n-s.wn)*1+4*math.cos(math.rad(a)),s.ww+(P0.w-s.ww)*1+4*math.sin(math.rad(a))} end end
    local yd,right=0,nil for _,g in ipairs(pts) do local P=WHERE() local L=math.sqrt((g[1]-P.n)^2+(g[2]-P.w)^2) local m=math.max(1,math.ceil(L/.7)) for i=1,m do PUT(P.c,P.n+(g[1]-P.n)*i/m,P.w+(g[2]-P.w)*i/m) TICK() Upd() yd=yd+L/m if os.getenv('DBG') and t=='strip' then local w=me.walk local T={} for _,h in ipairs(w and w.hyp or {}) do T[#T+1]=string.format('%.0f:%.1f%s',h.z,h.cost,h.late and 'L'..h.late or '') end local C={} for _,h in ipairs(WG.CellZs(P.c,WHERE().n,WHERE().w) or {}) do C[#C+1]=string.format('%.0f',h) end local a_,r_,c_=FL.At(P.c,WHERE().n,WHERE().w) local e_=a_ and FL.Cells(a_)[r_*a_.wd+c_] local E={} for j=1,e_ and #e_ or 0 do E[j]=string.format('%.0f',e_[j]) end print(string.format('  %.1f said %s%s hint %s guess %s | %s | map %s | floors %s %s',yd,tostring(z() or 'ground'),me.unknown and '?' or '',tostring(FL.HintAt(P.c,WHERE().n,WHERE().w)),tostring(w and w.guess),table.concat(T,' '),table.concat(C,' '),e_ and e_.free and 'free' or '-',table.concat(E,' '))) end if not right and z() and math.abs(z()-top)<=6 then right=yd end end end own=0
    print(string.format('      level lost (said %s), walked %s: %s',tostring(h0 or 'ground'),t,right and string.format('right after %.0f yd',right) or 'still wrong after '..math.floor(yd)..' yd: '..tostring(z() or 'ground'))) end end
print(fails..' failed')
