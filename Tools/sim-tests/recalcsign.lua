-- the turning arrows in the compass and "Recalculating..." in the Trip window's status line: from off the line until the new line is there (HANDOVER 133)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end IsFalling=function() return false end IsSwimming=function() return false end
Trip('warmup',0,2250,280,0,2100,300,{more=1}) ns.Print=function() end
local a=ns.ArrowFrame(false) or ns.ArrowFrame() local fails=0 local function check(ok,w) print((ok and 'ok   ' or 'FAIL ')..w) if not ok then fails=fails+1 end end
PUT(0,2250,600) for _=1,5 do TICK() end Nav.Start({STOP(0,2000,-500,'Goal')}) local r=Nav.Route() local first for _=1,200 do TICK() Upd() Nav.RecalcSign() if Nav.Recalculating() then first=true end if r.paths[1] then break end end
check(not first,'not shown for the first line') local p=r.paths[1] local ci=2 local DT=0 do local t=GetTime() TICK() DT=GetTime()-t end
local on=false for _=1,30 do local P=WHERE() local n=p[ci] local d=sqrt((n.x-P.n)^2+(n.y-P.w)^2) if d<.7 then ci=ci+1 else PUT(0,P.n+(n.x-P.n)/d*.7,P.w+(n.y-P.w)/d*.7) end TICK() Upd() Nav.RecalcSign() on=on or Nav.Recalculating() end check(not on,'not shown on the line')
local P=WHERE() local n=p[ci] local dx,dy=n.x-P.n,n.y-P.w local L=sqrt(dx*dx+dy*dy) dx,dy=-dy/L,dx/L local shownSeen local t0,seen,txt,st,gone=GetTime()
for i=1,300 do local Q=WHERE() PUT(0,Q.n+dx*7*DT,Q.w+dy*7*DT) TICK() Upd() Nav.RecalcSign() local new=r.paths[1]~=p and type(r.paths[1])=='table' if Nav.Recalculating() then if not seen then seen=GetTime()-t0 shownSeen=a.recalc~=nil st=Nav.Status() end elseif seen and not gone then gone=GetTime()-t0 check(new,'goes when the new line is there') break end end
print(string.format('shown %.1f s after leaving the line, gone at %.1f s',seen or -1,gone or -1)) check(shownSeen,'compass sign') check(st=='Recalculating...','Trip window status: '..tostring(st)) TICK() Upd() Nav.RecalcSign() check(not Nav.Recalculating(),'sign gone') check(Nav.Status()~='Recalculating...','status back: '..tostring(Nav.Status())) print('FAILS',fails)
