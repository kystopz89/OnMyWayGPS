-- ride every zeppelin from its tower to the next along its real line, then step off and walk down the line
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
local frames={} local CF=CreateFrame CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') CreateFrame=CF
CreateFrame=function(...) local f=CF(...) frames[#frames+1]=f return f end ns.InitTravel() CreateFrame=CF
local function ships() for _,f in ipairs(frames) do local u=f.scripts.OnUpdate if u then u(f,.1) end end end
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local own=0 GetUnitSpeed=function() return own end
local function t(n) n=n or 1 for _=1,n do TICK() Upd() ships() end end
local function fl() local h=FL.Current() return (h and string.format('%.1f',h.z) or 'ground')..(FL.Unknown() and '?' or '') end
local goal={[0]={["Undercity"]={2250,280},["Grom'gol"]={-12380,150}},[1]={["Orgrimmar"]={1430,-4370}}}
for _,sh in ipairs(ns.travel.ships) do if sh.k=='zeppelin' then for si,A in ipairs(sh.stops) do local B=sh.stops[si%#sh.stops+1]
 Nav.Stop() local dx,dy,dz=FL.Deck(A.c,A.x,A.y,A.z) PUT(A.c,dx,dy) FL.Track(A.c,dx+500,dy,1,.5,.5)
 if FL.OnDeck then FL.OnDeck(A.c,dx,dy,dz) end
 local g=goal[B.c][B.n] Nav.Start({STOP(B.c,g[1],g[2],'Goal')}) local r=Nav.Route() for _=1,300 do t() end
 local i=r.idx while r.stops[i] and not r.stops[i].ride do i=i+1 end local ride=r.stops[i]
 print('==',sh.id,A.n,'->',B.n,'idx',r.idx,'ride at',i,ride and ride.name)
 if ride then
  -- along the line, 18 yd/s, slowing in the last 40 yd
  local L=ride.line local s0=r.idx local adv,last,tot0,worst=nil,nil,nil,0
  local _,T0=Nav.Times()
  for k=1,#L-1 do local a,b=L[k],L[k+1] if not a.jump and a.c==b.c then local d=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) local n=math.max(1,math.ceil(d/1.8)) if k==#L-1 then n=n*2 end
   for q=1,n do PUT(a.c,a.x+(b.x-a.x)*q/n,a.y+(b.y-a.y)*q/n) t()
     local _,T=Nav.Times() T=T or 0 if last and T>last+1 then worst=math.max(worst,T-last) end last=T
     if not adv and r.idx>i then adv=string.format('ride done %.0f yd out',math.sqrt((a.x+(b.x-a.x)*q/n-B.x)^2+(a.y+(b.y-a.y)*q/n-B.y)^2)) end end
  else PUT(b.c,b.x,b.y) t() end end
  local _,T1=Nav.Times() local lbl=ArrowF and ArrowF.dist and ArrowF.dist.text
  for _=1,60 do t() if not adv and r.idx>i then adv='ride done while docked' end end
  local p=r.paths[r.idx] print('   ',adv,'| trip total at start',T0 and math.floor(T0),'at dock',T1 and math.floor(T1),'biggest rise',math.floor(worst),'| floor',fl(),'line',type(p)=='table' and math.floor(Len(p)),'starts z',type(p)=='table' and tostring(p[1].z),'compass',tostring(lbl))
  -- step off and walk the line to the goal
  if type(p)=='table' then own=7 local rep,cp,ci,jump,ld,far=0,nil,2,0,nil,0
   for s=1,3000 do p=r.paths[r.idx] if Nav.Route()~=r then print('    arrived after',math.floor(far),'yd, re-plans',rep,'biggest drop of distance left',math.floor(jump)) break end
    if type(p)=='table' then if p~=cp then if cp then rep=rep+1 end cp,ci,ld=p,2,nil end local P0=WHERE() local nx=p[ci] local d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2)
     while d<.05 and ci<#p do ci=ci+1 nx=p[ci] d=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) end
     if d>.05 then local m=math.min(d,.7) PUT(P0.c,P0.n+(nx.x-P0.n)/d*m,P0.w+(nx.y-P0.w)/d*m) far=far+m end end
    t() if r.dist and ld then jump=math.max(jump,ld-r.dist) end ld=r.dist
    if s==3000 then print('    not there; floor',fl(),'left',r.dist) end end own=0 end
 end end end end
