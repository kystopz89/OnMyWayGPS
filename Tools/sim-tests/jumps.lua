-- walks many routes and measures how the distance left moves from one update to the next: the old way (TR.Ahead) and the marker (Progress.lua)
io.stdout:setvbuf("no")
local TR,FL,WG=ns.Terrain,ns.Floors,ns.WalkGrid ns.Print=print
local D=ADDONDIR..'/Data/' loadf(D..'NpcHeights.lua') loadf(D..'ObjectHeights.lua')
if not ns.Progress then loadf(PROG or ADDONDIR..'/Progress.lua') end local PR=ns.Progress
local RP={road=.25,h=.45} ns.RoadPref=function() return RP end TR.road,TR.hscale=.25,.45 TR.swim=25 ns.db.walkGrid=true
local c=tonumber(os.getenv('CONT') or '0') local N=tonumber(os.getenv('N') or '200')
math.randomseed(11) local s,ids=ns.npcSpots[c],ns.npcIds[c] local all={}
for k=1,#ids do local i=(k-1)*3+1 local q={x=s[i],y=s[i+1],z=s[i+2],id=ids[k]} q.p=FL.ForStop(c,q.x,q.y,nil,0,0,true,nil,q.id) all[#all+1]=q end
local function kind(p) if p.kind==nil then p.kind=FL.PointKind(p.c or c,p.x,p.y,p.z,p.fl) end return p.kind end
local function UpFar(p) return kind(p)=='floor' end
local function zAt(x,y,z) local a,r,col=FL.At(c,x,y) local e=a and FL.Cells(a)[r*a.wd+col] local b,bd for j=1,e and #e or 0 do local d=math.abs(e[j]-z) if not bd or d<bd then b,bd=e[j],d end end if bd and bd<5 then return b end return z end
-- the body's track: along the path (beside it by jit), or cutting corners by aiming `cut` yards ahead
local function track(path,jit,cut) local T={} local A={0} for i=2,#path do A[i]=A[i-1]+math.sqrt((path[i].x-path[i-1].x)^2+(path[i].y-path[i-1].y)^2) end
 local function at(s) local k=1 while k<#path-1 and A[k+1]<s do k=k+1 end local a,b=path[k],path[k+1] local L=A[k+1]-A[k] local t=L>0 and math.max(0,math.min(1,(s-A[k])/L)) or 0 return a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a,b,t,L end
 local s,tot=0,A[#path] local X,Y=path[1].x,path[1].y
 while s<tot do s=math.min(tot,s+.7) local x,y,a,b,t,L=at(s) local z if a.fl and b.fl and a.z and b.z then z=zAt(x,y,a.z+(b.z-a.z)*t) end
  if cut then local ax,ay,q=at(math.min(tot,s+cut)) local d=math.sqrt((ax-X)^2+(ay-Y)^2) local u=math.min(d,.7) if d>0 then X,Y=X+(ax-X)/d*u,Y+(ay-Y)/d*u end x,y=X,Y
  elseif jit~=0 and L>0 then x,y=x-(b.y-a.y)/L*jit,y+(b.x-a.x)/L*jit end
  T[#T+1]={x=x,y=y,z=z,left=tot-s} end return T end
local S={} local function stat(n) S[n]=S[n] or {j={},routes=0,steps=0,astray=0,off=0} return S[n] end
local function run(name,path,T,f) local st=stat(name) local last,w=nil,0 st.routes=st.routes+1 local bad
 for k,p in ipairs(T) do local left,off=f(p,k) st.steps=st.steps+1 local e=math.abs(left-p.left) if e>15 then st.astray=st.astray+1 if os.getenv('DBG') and name:find('new') and w==0 then w=1 DBGN=(DBGN or 0)+1 if DBGN<=tonumber(os.getenv('DBG')) then local A,m=path.arc,path.mark print(string.format('%s route len %.0f: true left %.0f, marker %.0f, off %.1f at %.1f,%.1f z %s',name,A[#A],p.left,left,off,p.x,p.y,tostring(p.z))) for q=math.max(1,m.i-2),math.min(#path,m.i+6) do local g=path[q] local ck='' for _,c in ipairs(PR.Checkpoints(path)) do if c==q then ck=' CHECK' end end print(string.format('     %d%s arc %.0f  %.1f,%.1f z %s fl %s%s%s',q,q==m.i and '*' or '',A[q],g.x,g.y,tostring(g.z),tostring(g.fl),g.gapAfter and ' GAP' or '',ck)) end end end end if off>10 then st.off=st.off+1 end
  if last then local j=math.abs(last-left)-.7 if j>5 then st.j[#st.j+1]=j bad=true end end last=left end if bad then st.bad=(st.bad or 0)+1 end end
for i=1,N do local a=all[math.random(#all)] local b repeat b=all[math.random(#all)] local d=(a.x-b.x)^2+(a.y-b.y)^2 until d>9 and d<900^2
 for m,path in pairs{usual=Route(c,a.x,a.y,b.x,b.y,a.p,b.p) or false,grid=WG.Search({c=c,x=a.x,y=a.y},{c=c,x=b.x,y=b.y},a.p,b.p) or false} do if path and #path>=2 then
  for wn,w in pairs{['beside 0']={0},['beside 1.5']={1.5},['beside -1.5']={-1.5},['cuts corners']={0,8}} do local T=track(path,w[1],w[2])
   for hn,h in pairs{['height known']=true,['height unknown']=false} do
    local np=2 run(m..' | '..hn..' | old',path,T,function(p) local z=h and p.z or nil local _,_,l,o,n=TR.Ahead(path,p,25,np-1,z,not z and h and UpFar or nil) np=n return l,o end)
    path.mark=nil run(m..' | '..hn..' | new',path,T,function(p,k) local z=h and p.z or nil local _,_,l,o=PR.Update(path,p,25,z,not z and h and UpFar or nil,k*.1) return l,o end)
   end end end end end
if os.getenv('DBG') then return end
local K={} for k in pairs(S) do K[#K+1]=k end table.sort(K)
for _,k in ipairs(K) do local s=S[k] table.sort(s.j) local n=#s.j print(string.format('%-32s walks %d with a jump %d, jumps %d, median %.0f, 90%% %.0f, biggest %.0f yd, steps >15 yd wrong %.2f%%, >10 yd off line %.2f%%',k,s.routes,s.bad or 0,n,s.j[math.max(1,math.ceil(n/2))] or 0,s.j[math.max(1,math.ceil(n*.9))] or 0,s.j[n] or 0,100*s.astray/s.steps,100*s.off/s.steps)) end
