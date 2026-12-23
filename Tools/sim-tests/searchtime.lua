-- search time of walking routes by area, swimming on and off (HANDOVER 131)
local clock=os.clock loadf('eventlib.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() local V=os.getenv('V') debugprofilestop=function() return clock()*1000 end
ns.RoadPref=function() return {road=.25,h=.45} end math.randomseed(7)
local set={
 {'Undercity city',0,1450,1700,100,380,-50,150,400},{'Ruins and Tirisfal',0,1700,2300,0,600,nil,200,700},{'Tirisfal long',0,1700,2600,-600,1300,nil,900,2000},{'Silverpine long',0,-200,1200,900,1700,nil,700,1600},
 {'Orgrimmar',1,1400,2050,-4800,-4200,nil,150,500},{'Durotar',1,-400,1300,-5000,-4200,nil,500,1500},{'Barrens long',1,-2600,900,-3400,-1400,nil,1500,3500},{'Mulgore',1,-2700,-600,-1100,200,nil,600,1600}}
for _,s in ipairs(set) do for _,sw in ipairs{true,false} do local ms,no,n={},0,0 local tries=0 while n<24 and tries<400 do tries=tries+1
 local x,y=s[3]+math.random()*(s[4]-s[3]),s[5]+math.random()*(s[6]-s[5]) local x2,y2=s[3]+math.random()*(s[4]-s[3]),s[5]+math.random()*(s[6]-s[5]) local d=math.sqrt((x-x2)^2+(y-y2)^2)
 if d>=s[8] and d<=s[9] then n=n+1 local t0=clock() local p=WG.Path(s[2],x,y,s[7],x2,y2,s[7],{swimOff=sw}) local t=(clock()-t0)*1000 if n>4 then ms[#ms+1]=t end if not p then no=no+1 end end end
 table.sort(ms) if #ms>0 then local sum=0 for _,v in ipairs(ms) do sum=sum+v end print(string.format('T %s|%s|swim %s|median %.0f|p90 %.0f|max %.0f|mean %.0f|no way %d',V,s[1],sw and 'off' or 'on',ms[math.ceil(#ms/2)],ms[math.ceil(#ms*.9)],ms[#ms],sum/#ms,no)) end end end
