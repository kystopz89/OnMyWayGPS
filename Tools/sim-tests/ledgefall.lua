loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt math.randomseed(5)
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
local IND=false IsIndoors=function() return IND end
local fall=false IsFalling=function() return fall end IsSwimming=function() return false end ns.Print=function() end
local c,M=1,1454
local X,Y,X1,Y1=1677.6,-4315.7,1560,-4390
local p=WG.Path(c,X,Y,61.2,X1,Y1,nil,{}) or error('no path') p=p.pts or p
local W={} for i=1,#p-1 do local a,b=p[i],p[i+1] local L=sqrt((b.x-a.x)^2+(b.y-a.y)^2) local n=math.max(1,math.floor(L/.7)) for k=0,n-1 do local t=k/n W[#W+1]={a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t,a.z and b.z and a.z+(b.z-a.z)*t} end end
local function inr(z,x,y) return z and z<60 and (x-1674)^2+(y+4335)^2<18*18 end
local function step(x,y,z) PUT(c,x,y) IND=inr(z,x,y) and true or false TICK() FL.Track(c,x,y,M,.5,.5) if Nav.Route() then Upd() end end
local function s() local h=FL.Current() local w=FL._Walk() return (h and string.format('%.1f',h.z or -99) or 'GROUND')..(FL.Unknown() and '?' or '')..'/w'..(w and string.format('%.0f',w.z) or '-') end
local cnt={}
local function add(k,v) cnt[k]=cnt[k] or {} cnt[k][v]=(cnt[k][v] or 0)+1 end
for _,how in ipairs{'walked up, no trip','walked up, trip to Doras','flew in','reload up top'} do for n=1,12 do
 Nav.Stop() local e=W[#W]
 if how:find('walked') then for _=1,3 do step(e[1]+500,e[2],0) end FL.Landed(c,e[1],e[2],nil) for _=1,3 do step(e[1],e[2],0) end
  if how:find('trip') then Nav.Start({STOP(c,X,Y,'Doras')}) for _=1,300 do step(e[1],e[2],0) if Nav.Route() and Nav.Route().paths[Nav.Route().idx] then break end end end
  for i=#W,1,-1 do step(W[i][1],W[i][2],W[i][3]) end
 elseif how=='flew in' then for _=1,3 do step(X+500,Y,99) end UnitOnTaxi=function() return true end for _=1,3 do step(X+1,Y,99) end UnitOnTaxi=function() return false end step(X,Y,61.2)
 else for _=1,3 do step(X+500,Y,99) end end
 for _=1,5 do step(X,Y,61.2) end local a=s()
 Nav.Stop() Nav.Start({STOP(c,X1,Y1,'Goal')}) for _=1,300 do step(X,Y,61.2) if Nav.Route().paths[Nav.Route().idx] then break end end
 local m={1664+math.random()*8,-4322-math.random()*10} local P={{X,Y},m,{1674.1,-4330.1}}
 for i=1,2 do local A,B=P[i],P[i+1] for k=0,20 do step(A[1]+(B[1]-A[1])*k/20,A[2]+(B[2]-A[2])*k/20,61.2) end end for _=1,10 do step(1674.1,-4330.1,61.2) end local b=s()
 local jump=n%2==0 local secs=jump and 1.29 or .74 local steps=math.floor(secs*10+.5)
 if jump and FL.Jumped then FL.Jumped() end fall=true for k=1,steps do step(1674.1+5.6*k/steps,-4330.1-1.4*k/steps,58) end fall=false for _=1,5 do step(1679.7,-4331.5,55.5) end local d=s()
 for _=1,60 do step(1679.7,-4331.5,55.5) end local r=Nav.Route() local q=r and r.paths[r.idx] local len=type(q)=='table' and math.floor(Len(q)) or -1
 add(how..(jump and ' jump' or ' step'),'top '..a..' ledge '..b..' landed '..d..' line '..len)
end end
for k,v in pairs(cnt) do for t,n in pairs(v) do print(k,n,t) end end
print('full way from top',math.floor(Len(p)))
local a=WG.Path(c,1679.7,-4331.5,55.5,X1,Y1,nil,{}) a=a and (a.pts or a) print('from the ramp at 55.5',a and math.floor(Len(a)))
