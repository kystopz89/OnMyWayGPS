-- a fall down a zeppelin or flight tower: which level the tracker says after landing, when the jump key was heard (FL.Jumped) or a jump was never heard at all. MAPS=0 or 1
loadf('eventlib.lua') local FL=ns.Floors local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() math.randomseed(2) local sqrt=math.sqrt local g,v=19.29,7.96
local function T1(h) return sqrt(2*h/g) end local function T2(h) return (v+sqrt(v*v+2*g*h))/g end
local now=1000 GetTime=function() return now end local fall=false IsFalling=function() return fall end IsSwimming=function() return false end UnitOnTaxi=function() return false end UnitBuff=nil
for _,t in ipairs{{'Orgrimmar tower',1,1331,-4649,22,1411},{'Orgrimmar 2',1,1345,-4640,22,1411},{'Thunder Bluff FM',1,-1197,29.7,20,1412},{'Undercity tower',0,2062,270,25,1420}} do if ns.terrain[t[2]] then
 for _,heard in ipairs{false,true} do local n,ok,lost=0,0,0 now=now+1000 local c,m=t[2],t[6]
 if heard and FL.Jumped then FL.Jumped() now=now+100 end
 for _=1,2500 do if n>=150 then break end local a,b=math.random()*6.28,t[5]*sqrt(math.random()) local x,y=t[3]+b*math.cos(a),t[4]+b*math.sin(a) local zs=WG.CellZs(c,x,y) or {}
  if #zs>=3 then table.sort(zs) local top,lo=zs[#zs],zs[math.random(#zs-1)] local h=top-lo if h>=4 then
   n=n+1 fall=false now=now+100 FL.Track(c,x+500,y,m,.5,.5) FL.Landed(c,x,y,top) for _=1,3 do now=now+.05 FL.Track(c,x,y,m,.5,.5) end
   local jump=math.random()<.5 local s=jump and T2(h) or T1(h) if jump and heard and FL.Jumped then FL.Jumped() end fall=true local e=now+s while now<e do now=now+.05 if now<e then FL.Track(c,x,y,m,.5,.5) end end fall=false FL.Track(c,x,y,m,.5,.5) for _=1,3 do now=now+.05 FL.Track(c,x,y,m,.5,.5) end
   local cur=FL.Current() local z=cur and cur.z if not z then z=zs[1] end if FL.Unknown and FL.Unknown() then lost=lost+1 elseif z and math.abs(z-lo)<=4 then ok=ok+1 end end end end
 print('JK',t[1],heard and 'jump key heard' or 'never heard','falls',n,'right level',ok,'not known',lost) end end end
