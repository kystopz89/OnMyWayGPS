-- The level after a /reload (FL.TakeSaved) and after a guess (me.unknown): walks from spots with stacked levels, both
-- continents, on every level there, true heights from the walk itself. 1: at places along the walk everything known
-- is dropped and only the saved height comes back. 2: the walk is started with nothing saved. MAPS=0,1
loadf('e2elib.lua') local FL,WG=ns.Floors,ns.WalkGrid loadf(ADDONDIR..'/Data/NpcHeights.lua') ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.25,h=.45} end
hooksecurefunc=nil IsFalling=function() return false end IsSwimming=function() return false end UnitName=function() return 'T' end GetRealmName=function() return 'R' end
math.randomseed(5) local sqrt=math.sqrt
local me for i=1,60 do local n,v=debug.getupvalue(FL.Track,i) if n=='me' then me=v end end
local function clear() for k in pairs(me) do me[k]=nil end end
local function save() local z=me.p and me.p.z or 'g' ns.db.lastFloor={['T-R']=not me.unknown and {c=me.c,x=me.x,y=me.y,z=z,held=me.p and me.p.held or nil} or nil} end
local function ground(c,x,y) local u=WG.NodeAt(c,x,y,nil) return u and select(3,WG.NodeXY(c,u)) end
local function now(c,x,y) local p=me.p return p and p.z or ground(c,x,y) end
local function step(c,q) TICK() FL.Track(c,q[1],q[2],ZONE(c,q[1],q[2]),.5,.5) end
local R={n=0,ok=0,lost=0} local G={walks=0,steps=0,wrong=0,fixed=0,startwrong=0,broke=0,endwrong=0} local ex={}
local N=tonumber(os.getenv('N') or 1)
for c=0,1 do local s=ns.npcSpots[c] for i=1,#s,3*N do local x,y=s[i],s[i+1]
  local zs=WG.CellZs(c,x,y) or {}
  if #zs>=2 then for _,z in ipairs(zs) do
    local an=math.random()*6.28 local ox,oy=x+50*math.cos(an),y+50*math.sin(an) local p=WG.Path(c,x,y,z,ox,oy,nil,{swimOff=true})
    local gap=not p for _,q in ipairs(p or {}) do if q.gap or q.lift then gap=true end end
    if not gap and #p>2 then
      local W={} for k=1,#p-1 do local a,b=p[k],p[k+1] local L=sqrt((b.x-a.x)^2+(b.y-a.y)^2) for t=0,L,.7 do local f=L>0 and t/L or 0 local za,zb=a.z or k==1 and z or nil,b.z W[#W+1]={a.x+(b.x-a.x)*f,a.y+(b.y-a.y)*f,za and zb and za+(zb-za)*f} end end
      -- only the height the walk really is at: near one of the map's there
      local function true_(q) local b if q[3] then for _,h in ipairs(WG.CellZs(c,q[1],q[2]) or {}) do if math.abs(h-q[3])<=3 then b=h end end end return b end
      -- 1: known from the start, /reload at a few places
      clear() FL.Track(c,W[1][1]+400,W[1][2],ZONE(c,W[1][1],W[1][2]),.5,.5) FL.Landed(c,W[1][1],W[1][2],z)
      local at={} for _=1,3 do at[math.random(2,math.max(2,#W))]=true end
      for k=2,#W do step(c,W[k]) local t=true_(W[k]) local h=now(c,W[k][1],W[k][2])
        if at[k] and t and h and math.abs(h-t)<=4 and not me.unknown then save() local keep={} for a,b in pairs(me) do keep[a]=b end clear() step(c,W[k]) local h2=now(c,W[k][1],W[k][2]) R.n=R.n+1
          if h2 and math.abs(h2-t)<=4 and not me.unknown then R.ok=R.ok+1 else R.lost=R.lost+1 if R.lost<=20 then local a,r,col=FL.At(c,W[k][1],W[k][2]) local e=a and FL.Cells(a)[r*a.wd+col] local L={} for j=1,e and #e or 0 do L[j]=string.format('%.1f',e[j]) end print(string.format('  lost c%d %.0f,%.0f true %.1f was %s%s, now %s%s | floors %s %s',c,W[k][1],W[k][2],t,tostring(keep.p and keep.p.z or 'ground'),keep.p and keep.p.held and ' held' or '',tostring(me.p and me.p.z or 'ground'),me.unknown and ' unknown' or '',e and e.free and 'free' or '-',table.concat(L,' '))) end end clear() for a,b in pairs(keep) do me[a]=b end end end
      -- 2: nothing saved
      ns.db.lastFloor=nil clear() step(c,W[1]) local t=true_(W[1]) local h=now(c,W[1][1],W[1][2])
      if me.unknown and t and h then G.walks=G.walks+1 local wrong=math.abs(h-t)>4 if wrong then G.startwrong=G.startwrong+1 end local last,was=wrong,wrong
        for k=2,#W do step(c,W[k]) local t=true_(W[k]) local h=now(c,W[k][1],W[k][2]) if t and h then G.steps=G.steps+1 last=math.abs(h-t)>4 if last then G.wrong=G.wrong+1 if not was then G.broke=G.broke+1 if #ex<6 then ex[#ex+1]=string.format('c%d %.0f,%.0f true %.0f said %.0f (walk from %.0f,%.0f at %.0f)',c,W[k][1],W[k][2],t,h,x,y,z) end end elseif was then G.fixed=G.fixed+1 end was=last end end
        if last then G.endwrong=G.endwrong+1 end end
    end end end end end
print(string.format('/reload at %d places along walks: level kept %d, lost %d',R.n,R.ok,R.lost))
print(string.format('nothing saved: %d walks, first guess wrong on %d; steps on the wrong level %.1f%% of %d; put right %d times, went wrong %d times; wrong at the end %d',G.walks,G.startwrong,G.wrong/math.max(1,G.steps)*100,G.steps,G.fixed,G.broke,G.endwrong)) for _,e in ipairs(ex) do print('  '..e) end
