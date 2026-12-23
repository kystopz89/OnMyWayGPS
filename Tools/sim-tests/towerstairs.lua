-- (batch R) Zeppelin tower stairs, the floor tracker with no trip: walks down, part way down and back, and falls and
-- jumps off the platform, against the height really walked (steps on the 2-yard floors that keep off the pillar).
-- /omw stairs off: today's method.  Run: MAPS=0,1 GRID=1 py h.py towerstairs.lua   (OFF=1 for today's)
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
if os.getenv('OFF')=='1' then ns.db.towerFollow=false end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel() Trip('warmup',0,2250,280,0,2100,300,{more=1}) ns.Print=function(s) print('  say '..s) end
local fall=false IsFalling=function() return fall end IsSwimming=function() return false end local sqrt=math.sqrt
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local function F(c,x,y) local a,r,col=FL.At(c,x,y) return a and FL.Cells(a)[r*a.wd+col] end
local towers={{0,2062.4,293,115,'Undercity'},{1,1318.1,-4658,71.9,'Orgrimmar'},{1,1360.9,-4631.3,71.9,'Orgrimmar 2'},{0,-12464,231.6,49.5,"Grom'gol"},{0,2062.6,235.3,117.7,'Undercity 2'},{0,-12406.9,211.8,49.7,"Grom'gol 2"}}
TG={Undercity={2110,250},Orgrimmar={1340,-4600},['Orgrimmar 2']={1340,-4600},["Grom'gol"]={-12420,200},['Undercity 2']={2110,250},["Grom'gol 2"]={-12420,200}}
local function near(c,x,y,z,t) local e=F(c,x,y) local b,bd for j=1,e and #e or 0 do local d=math.abs(e[j]-z) if d<=t and (not bd or d<bd) then b,bd=e[j],d end end return b end
function WAY(T) local c=T[1] local dx,dy,dz=FL.Deck(T[1],T[2],T[3],T[4]) local z0=near(c,dx,dy,dz,3)
 local lo=1e9 for _,u in ipairs(WG.CellNodes(c,dx,dy)) do local _,_,z=WG.NodeXY(c,u) if z and z<lo then lo=z end end
 local open={{x=dx,y=dy,z=z0,g=0}} local seen={} local key=function(x,y,z) return math.floor(x/2)..','..math.floor(y/2)..','..math.floor(z/3) end local lowest=open[1]
 local n=0 while #open>0 and n<60000 do n=n+1 local bi=1 for i=2,#open do if open[i].g<open[bi].g then bi=i end end local u=table.remove(open,bi) local k=key(u.x,u.y,u.z)
  if not seen[k] then seen[k]=true if u.z<lowest.z-.5 then lowest=u end if u.z<=lo+5 then break end
   for ax=-2,2,2 do for ay=-2,2,2 do if ax~=0 or ay~=0 then local x,y=u.x+ax,u.y+ay local st=sqrt(ax*ax+ay*ay) local z=near(c,x,y,u.z,.9*st) local pil=false if z and z<(z0 or 0)-2 then for bx=-2,2,2 do for by=-2,2,2 do local E=F(c,x+bx,y+by) if (not E or #E==0) then pil=true end end end end if z and not pil and (x-dx)^2+(y-dy)^2<60^2 then
     local wall=0 for bx=-2,2,2 do for by=-2,2,2 do if not near(c,x+bx,y+by,z,2.2) then wall=wall+1 end end end
     open[#open+1]={x=x,y=y,z=z,g=u.g+st*(1+.5*wall),p=u} end end end end end end
 if lowest.z>(z0 or 0)-15 or #open==0 and lowest.z>z0-25 then local g=TG[T[5]] local raw=WG.Path(c,dx,dy,dz,g[1],g[2],nil,{}) local pts=raw.pts or raw local r={} for _,q in ipairs(pts) do local Z=q.z or q[3] if Z then r[#r+1]={x=q.x or q[1],y=q.y or q[2],z=Z} end end return r,-9,r[#r].z,-9 end
 local r={} local u=lowest while u do table.insert(r,1,u) u=u.p end
 -- smooth twice
 for _=1,2 do local s={r[1]} for i=2,#r-1 do s[i]={x=(r[i-1].x+2*r[i].x+r[i+1].x)/4,y=(r[i-1].y+2*r[i].y+r[i+1].y)/4,z=(r[i-1].z+2*r[i].z+r[i+1].z)/4} end s[#r]=r[#r] r=s end
 return r,z0,lowest.z,lo end
function MAKE(body,kind,o,jit,sp) -- list of x,y,z steps
 local p={} local bk=tonumber(kind:match('%d+')) if bk then local e=math.max(2,math.floor(#body*bk/100)) for i=1,e do p[#p+1]=body[i] end for i=e-1,1,-1 do p[#p+1]=body[i] end else for i=1,#body do p[i]=body[kind=='down' and i or #body+1-i] end end
 math.randomseed(o*10+jit*7+50) local out={} local jx=0 local acc=0
 for i=2,#p do local a,b=p[i-1],p[i] local L=sqrt((b.x-a.x)^2+(b.y-a.y)^2) if L>.01 then local m=math.ceil(L/sp) for k=1,m do jx=jx*.8+(math.random()-.5)*2*jit local q=o+jx
   out[#out+1]={a.x+(b.x-a.x)*k/m-(b.y-a.y)/L*q,a.y+(b.y-a.y)*k/m+(b.x-a.x)/L*q,a.z+(b.z-a.z)*k/m} end end end return out end

local function H(c,x,y) local p=FL.Current() if p then return p.z end local lo for _,z in ipairs(WG.CellZs and WG.CellZs(c,x,y) or {}) do if not lo or z<lo then lo=z end end return lo end
local function top(T,x,y,z) Nav.Stop() fall=false PUT(T[1],x,y) TICK() FL.Track(T[1],x+500,y,1420,.5,.5) FL.Landed(T[1],x,y,z) for _=1,3 do TICK() FL.Track(T[1],x,y,1420,.5,.5) end end
for _,T in ipairs(towers) do local body=WAY(T) local bad,tot=0,0
 for _,kind in ipairs{'down','back30','back60','back90'} do for _,o in ipairs{-1,0,1} do for _,jit in ipairs{0,.4,.8} do local W=MAKE(body,kind,o,jit,.7) top(T,W[1][1],W[1][2],W[1][3]) local w=0
   for _,q in ipairs(W) do TICK() FL.Track(T[1],q[1],q[2],1420,.5,.5) local z=H(T[1],q[1],q[2]) if z and math.abs(z-q[3])>5.5 then w=w+1 end end tot=tot+1 if w>5 then bad=bad+1 end end end end
 check(bad<=6,string.format('%-12s lost on %d of %d walks',T[5],bad,tot))
 -- fall from a spot part way down (0 = the platform) for as long as it takes to each level under it, stepped off and jumped
 local n,wrong,best=0,0,0 for _,part in ipairs{0,.3,.6} do local W=MAKE(body,'down',0,0,.7) local k=math.max(1,math.floor(#W*part)) local q=W[k]
  for _,o in ipairs(WG.CellZs and WG.CellZs(T[1],q[1],q[2]) or {}) do if q[3]-o>5 then for _,v in ipairs{0,7.96} do top(T,W[1][1],W[1][2],W[1][3]) for i=1,k do TICK() FL.Track(T[1],W[i][1],W[i][2],1420,.5,.5) end
    local secs=(v+sqrt(v*v+2*19.29*(q[3]-o)))/19.29 fall=true for _=1,math.floor(secs*10+.5) do TICK() FL.Track(T[1],q[1],q[2],1420,.5,.5) end fall=false for _=1,3 do TICK() FL.Track(T[1],q[1],q[2],1420,.5,.5) end
    local z=H(T[1],q[1],q[2]) n=n+1 local f=FL._Climbing and FL._Climbing() local kept=false for _,h in ipairs(f and f.hyp or {}) do if math.abs(h.z-o)<=5 then kept=true end end if z and math.abs(z-o)<=5 then best=best+1 elseif not kept then wrong=wrong+1 print(string.format('    fell %.0f to %.0f (%.1f s, %s): says %s',q[3],o,secs,v>0 and 'jumped' or 'stepped off',tostring(z))) end end end end end
 check(wrong==0,string.format('%-12s falls: %d, right at once %d, right level given up %d',T[5],n,best,wrong))
 -- a jump on the spot half way down changes nothing
 local W=MAKE(body,'back60',0,0,.7) local k=math.floor(#W*.45) top(T,W[1][1],W[1][2],W[1][3]) for i=1,k do TICK() FL.Track(T[1],W[i][1],W[i][2],1420,.5,.5) end local z0=H(T[1],W[k][1],W[k][2]) fall=true for _=1,8 do TICK() FL.Track(T[1],W[k][1],W[k][2],1420,.5,.5) end fall=false for _=1,3 do TICK() FL.Track(T[1],W[k][1],W[k][2],1420,.5,.5) end
 local z1=H(T[1],W[k][1],W[k][2]) check(z0 and z1 and math.abs(z0-z1)<1,string.format('%-12s a jump in place: %.1f, still %.1f',T[5],z0 or -1,z1 or -1)) end
if FL.FallReport then FL.FallReport() FL.StairsCommand('') end
print('FAILS '..fails)
