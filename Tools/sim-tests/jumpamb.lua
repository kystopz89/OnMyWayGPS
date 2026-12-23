-- after a fall of known length from a known height: how often is the first guess (FallTo's rule) the right level, and with knowing whether you jumped or stepped off
loadf('eventlib.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() math.randomseed(2) local sqrt=math.sqrt local g,v=19.29,7.96
local function T1(h) return sqrt(2*h/g) end local function T2(h) return (v+sqrt(v*v+2*g*h))/g end
for _,t in ipairs{{'Orgrimmar tower',1,1331,-4649,22},{'Orgrimmar 2',1,1345,-4640,22},{'Thunder Bluff FM',1,-1197,29.7,20},{'Undercity tower',0,2062,270,25}} do if ns.terrain[t[2]] then local n,ok,ok2,amb=0,0,0,0
 for _=1,6000 do local a,b=math.random()*6.28,t[5]*sqrt(math.random()) local zs=WG.CellZs(t[2],t[3]+b*math.cos(a),t[4]+b*math.sin(a)) or {} local top for _,z in ipairs(zs) do if not top or z>top then top=z end end if #zs>=3 then local lo=zs[math.random(#zs)] local z0=top+(math.random()*2-1) local h=z0-lo if h>=3 then local jump=math.random()<.5 local s=(jump and T2(h) or T1(h))+(math.random()-.5)*.1 n=n+1
  local function best(f) local c,cz for _,z in ipairs(zs) do if z<=z0+2 then local k=f(math.max(0,z0-z)) if not c or k<c then c,cz=k,z end end end return cz end
  local b1=best(function(q) local a1,a2=T1(q),T2(q) return math.max(0,a1-s,s-a2)*20+math.min(math.abs(s-a1),math.abs(s-a2))*2 end) local b2=best(function(q) return math.abs(s-(jump and T2(q) or T1(q))) end)
  if math.abs(b1-lo)<=2 then ok=ok+1 end if math.abs(b2-lo)<=2 then ok2=ok2+1 end end end end
 print(t[1],'falls',n,string.format('right first guess now %.0f%%, knowing jump or step %.0f%%',100*ok/math.max(1,n),100*ok2/math.max(1,n))) end end
