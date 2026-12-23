-- routes between known people: usual search vs walk grid through WG.Search (the add-on's own glue)
local TR,FL,WG=ns.Terrain,ns.Floors,ns.WalkGrid ns.Print=print
local D=ADDONDIR..'/Data/' loadf(D..'NpcHeights.lua') loadf(D..'ObjectHeights.lua')
local PR={road=.25,h=.45} ns.RoadPref=function() return PR end TR.road,TR.hscale=.25,.45
local SW=os.getenv('SWIM')=='1' ns.db.allowSwim=SW or nil TR.swim=SW and 2.5 or 25
ns.db.walkGrid=true
local c=tonumber(os.getenv('CONT') or '0') local N=tonumber(os.getenv('N') or '300') assert(WG.Has(c))
math.randomseed(11)
local s,ids=ns.npcSpots[c],ns.npcIds[c] local all={}
for k=1,#ids do local i=(k-1)*3+1 local q={x=s[i],y=s[i+1],z=s[i+2],id=ids[k]} q.p=FL.ForStop(c,q.x,q.y,nil,0,0,true,nil,q.id) all[#all+1]=q end
local function kind(p) if p.kind==nil then p.kind=FL.PointKind(p.c or c,p.x,p.y,p.z,p.fl) end return p.kind end
local function UpFar(p) return kind(p)=='floor' end
local function zAt(x,y,z) local a,r,col=FL.At(c,x,y) local e=a and FL.Cells(a)[r*a.wd+col] local b,bd for j=1,e and #e or 0 do local d=math.abs(e[j]-z) if not bd or d<bd then b,bd=e[j],d end end if bd and bd<5 then return b end return z end
local function replay(path,jit) local tot,np,flips,steps,arc=Len(path),2,0,0,0
 for i=1,#path-1 do local a,b=path[i],path[i+1] local L=math.sqrt((b.x-a.x)^2+(b.y-a.y)^2) local n=math.max(1,math.ceil(L/1.4))
  for k=1,n do local t=k/n local x,y=a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t if L>0 then x,y=x-(b.y-a.y)/L*jit,y+(b.x-a.x)/L*jit end
   local z if a.fl and b.fl and a.z and b.z then z=zAt(x,y,a.z+(b.z-a.z)*t) end
   local _,_,left,off,nn=TR.Ahead(path,{x=x,y=y},25,np-1,z,not z and UpFar or nil) np=nn steps=steps+1
   if math.abs(left-(tot-arc-L*t))>12 then flips=flips+1 end end arc=arc+L end return flips,steps end
local function gap(p) if not p then return true end for _,q in ipairs(p) do if q.gapAfter then return true end end return false end
local st={o={f=0,ms={},sk=0,ast=0,st=0,sw=0},n={f=0,ms={},sk=0,ast=0,st=0,sw=0}} local lo,ln,both=0,0,0 local fails={}
for i=1,N do local a=all[math.random(#all)] local b repeat b=all[math.random(#all)] local d=(a.x-b.x)^2+(a.y-b.y)^2 until d>9 and d<1500^2
 local A,Bb={c=c,x=a.x,y=a.y},{c=c,x=b.x,y=b.y}
 local t=os.clock() local p=Route(c,a.x,a.y,b.x,b.y,a.p,b.p) st.o.ms[i]=(os.clock()-t)*1000
 t=os.clock() local q=WG.Search(A,Bb,a.p,b.p) st.n.ms[i]=(os.clock()-t)*1000 local why=WG.stats.why
 local gp,gq=gap(p),gap(q) if gp then st.o.f=st.o.f+1 end if gq then st.n.f=st.n.f+1 fails[#fails+1]=string.format('%d %.1f,%.1f,%.1f -> %d %.1f,%.1f,%.1f %s old %s',a.id,a.x,a.y,a.z,b.id,b.x,b.y,b.z,tostring(why),gp and 'fails too' or string.format('%.0f yd',Len(p))) end
 if not gp and not gq then both=both+1 lo=lo+Len(p) ln=ln+Len(q) end
 for k,pp in pairs{o=(not gp) and p or nil,n=(not gq) and q or nil} do local f=0 for _,j in ipairs{0,1.5,-1.5} do local x,y=replay(pp,j) f=f+x st[k].st=st[k].st+y end st[k].ast=st[k].ast+f if f>0 then st[k].sk=st[k].sk+1 if k=='n' then SK=SK or {} SK[#SK+1]=string.format('%d %.1f,%.1f,%.1f -> %d %.1f,%.1f,%.1f len %.0f astray %d',a.id,a.x,a.y,a.z,b.id,b.x,b.y,b.z,Len(pp),f) end end
  if not SW and (TR.SwimsTooMuch(ns.terrain,pp) or TR.SwimRun(ns.terrain,pp)>=2) then st[k].sw=st[k].sw+1 end end end
for _,k in ipairs{'o','n'} do local S=st[k] table.sort(S.ms) print(k=='o' and 'usual' or 'grid ',string.format('no full way %d/%d, swim rule rejects %d, ms median %.0f 90%% %.0f max %.0f, routes with a skip %d, steps astray %d of %d',S.f,N,S.sw,S.ms[math.ceil(N/2)],S.ms[math.ceil(N*.9)],S.ms[N],S.sk,S.ast,S.st)) end
print(string.format('both found %d: usual %.0f yd, grid %.0f yd (%+.1f%%)',both,lo,ln,100*(ln/lo-1)))
for _,f in ipairs(fails) do print('FAIL',f) end for _,f in ipairs(SK or {}) do print('SKIP',f) end
