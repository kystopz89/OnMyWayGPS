-- height followed step by step on walks to and from people upstairs, against today's tracker (HANDOVER 131)
-- follow the height step by step everywhere (Floors.lua Climb) against today's tracker, on walks to and from people upstairs
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt loadf(ADDONDIR..'/Data/NpcHeights.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
IsFalling=function() return false end math.randomseed(3)
function GRD(c,x,y) local u=WG.NodeAt(c,x,y,nil) if not u then return nil end local _,_,z=WG.NodeXY(c,u) return z end STT={up={n=0,f=0,t=0,wf=0,wt=0,w=0,ef=0,et=0},down={n=0,f=0,t=0,wf=0,wt=0,w=0,ef=0,et=0}}
local function gz(c,x,y,near) local b,bd for _,z in ipairs(WG.CellZs(c,x,y) or {}) do local d=math.abs(z-near) if not bd or d<bd then b,bd=z,d end end return b end
local CB={up=0,down=0} local CS={up=0,down=0}
local R={up={n=0,c=0,t=0},down={n=0,c=0,t=0}} local bad={} local walks=0
for c=0,1 do local s=ns.npcSpots[c] for i=1,#s,3 do local x,y,z=s[i],s[i+1],s[i+2] local a,r,col=FL.At(c,x,y) local e=a and FL.Cells(a)[r*a.wd+col]
 local zs=WG.CellZs(c,x,y) or {} local lo=1e9 for _,q in ipairs(zs) do lo=math.min(lo,q) end
 if e and #e>=1 and #zs>=2 and z-lo>5 then local an=math.random()*6.28 local ox,oy=x+70*math.cos(an),y+70*math.sin(an)
  for _,dir in ipairs{'up','down'} do local p if dir=='up' then p=WG.Path(c,ox,oy,nil,x,y,z,{swimOff=true}) else p=WG.Path(c,x,y,z,ox,oy,nil,{swimOff=true}) end
   local gap=not p for _,q in ipairs(p or {}) do if q.gap or q.lift then gap=true end end
   if not gap and #p>3 then
    -- the walk in steps with true heights from the path's own nodes
    local W={} local lz=dir=='down' and z or nil for k=1,#p-1 do local q,w=p[k],p[k+1] local L=sqrt((w.x-q.x)^2+(w.y-q.y)^2) for t=0,L,.7 do local f=L>0 and t/L or 0 W[#W+1]={q.x+(w.x-q.x)*f,q.y+(w.y-q.y)*f,q.z and w.z and q.z+(w.z-q.z)*f} end end
    local WOB=tonumber(os.getenv('WB') or 0) if WOB>0 then local ph1,ph2=math.random()*6,math.random()*6 for k,w in ipairs(W) do w[1]=w[1]+WOB*math.sin(k*.11+ph1) w[2]=w[2]+WOB*math.sin(k*.083+ph2) end end local m=ZONE(c,W[1][1],W[1][2]) local z0=dir=='down' and z or p[2].z or gz(c,W[1][1],W[1][2],lo) or lo
    FL.Track(c,W[1][1]+400,W[1][2],m,.5,.5) FL.Landed(c,W[1][1],W[1][2],dir=='down' and z or nil)
    local ST={n=0,f=0,t=0} local tzl local div local f=dir=='down' and FL._ClimbStart(c,W[1][1],W[1][2],z0) or nil local lost=false
    for k=2,#W do TICK() 
     if f and FL._ClimbStep(f,W[k][1],W[k][2])==false and sqrt((f.x-W[k][1])^2+(f.y-W[k][2])^2)>6 then f=nil end
     if not f then local a2,r2,c2=FL.At(c,W[k][1],W[k][2]) local e2=a2 and FL.Cells(a2)[r2*a2.wd+c2] local L={} if not os.getenv('VS') then for j=1,e2 and #e2 or 0 do L[#L+1]=e2[j] end end for _,q in ipairs((os.getenv('VS') and #(WG.MainZs(c,W[k][1],W[k][2]))>0 and WG.MainZs or WG.CellZs)(c,W[k][1],W[k][2]) or {}) do local new=true for _,o in ipairs(L) do if math.abs(o-q)<=3 then new=false end end if new then L[#L+1]=q end end
      if #L>0 then local l0=1e9 for _,q in ipairs(L) do l0=math.min(l0,q) end f=FL._ClimbStart(c,W[k][1],W[k][2],l0) f.hyp={} for _,q in ipairs(L) do if (q-l0)*.4<8 then f.hyp[#f.hyp+1]={z=q,cost=(q-l0)*.4} end end end end local tz=W[k][3] if tz and f and math.abs(f.z-tz)>4 then if not div then local hs={} for _,q in ipairs(WG.CellZs(c,W[k][1],W[k][2]) or {}) do hs[#hs+1]=string.format('%.0f',q) end div=string.format('%s step %d/%d at %.0f,%.0f true %.1f got %.1f levels %s',dir,k,#W,W[k][1],W[k][2],tz,f.z,table.concat(hs,'/')) end elseif tz and f then div=nil end FL.Track(c,W[k][1],W[k][2],m,.5,.5) if tz then local cur=FL.Current() local a1=f and f.z or GRD(c,W[k][1],W[k][2]) local b1=cur and cur.z or GRD(c,W[k][1],W[k][2]) local mz=WG.CellZs(c,W[k][1],W[k][2]) or {} if #mz>1 then ST.n=ST.n+1 if a1 and math.abs(a1-tz)<=4 then ST.f=ST.f+1 end if b1 and math.abs(b1-tz)<=4 then ST.t=ST.t+1 end end ST.lf=a1 and math.abs(a1-tz)<=4 ST.lt=b1 and math.abs(b1-tz)<=4 end end do local q=STT[dir] if ST.n>0 then q.w=q.w+1 q.n=q.n+ST.n q.f=q.f+ST.f q.t=q.t+ST.t if ST.f>=ST.n*.95 then q.wf=q.wf+1 end if ST.t>=ST.n*.95 then q.wt=q.wt+1 end if ST.lf then q.ef=q.ef+1 end if ST.lt then q.et=q.et+1 end end end if div then DV=DV or {} DV[#DV+1]=string.format('%d %s',c,div) end
    walks=walks+1 local want=dir=='up' and z or nil local rr=R[dir] rr.n=rr.n+1
    local me=FL.Current() local sure=f and (not f.hyp[2] or f.hyp[2].cost>=3) local mz=me and me.z if sure then mz=f.z end local gg=dir=='up' and z or gz(c,W[#W][1],W[#W][2],p[#p-1].z or lo) if (mz and gg and math.abs(mz-gg)<=3) or (not mz and dir=='down') then CB[dir]=CB[dir]+1 end if f and sure then CS[dir]=CS[dir]+1 end local cz=f and f.z local ex,ey=W[#W][1],W[#W][2]
    if dir=='up' then if cz and math.abs(cz-z)<=3 then rr.c=rr.c+1 else bad[#bad+1]=string.format('%d:%.0f,%.0f,%.0f got %s',c,x,y,z,tostring(cz)) end if me and me.z and math.abs(me.z-z)<=3 then rr.t=rr.t+1 end
    else local g=gz(c,ex,ey,p[#p-1].z or lo) if not f or cz and g and math.abs(cz-g)<=3 then rr.c=rr.c+1 end if not me or (g and math.abs(me.z-g)<=3) then rr.t=rr.t+1 end end
 end end end end end
for d,r in pairs(R) do print('H','combined',d,CB[d],'sure',CS[d]) print('H',d,'walks',r.n,'followed right',r.c,'tracker today right',r.t) end for i=1,math.min(12,#bad) do print('HB',bad[i]) end

for _,d in ipairs(DV or {}) do print('DV',d) end

for d,q in pairs(STT) do print('S',d,'walks',q.w,string.format('places with levels right: follower %.1f%%, today %.1f%%; walks 95%% right: follower %d, today %d; right at the last known height: follower %d, today %d',100*q.f/q.n,100*q.t/q.n,q.wf,q.wt,q.ef,q.et)) end
