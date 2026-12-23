-- leave the line in five ways and count how often it's worked out again (the real Navigation.lua)
loadf('e2elib.lua') local FL,Nav=ns.Floors,ns.Nav
Trip('warmup',0,2250,280,0,2100,300,{more=1}) local JOB=FINDUP(ArrowF.scripts.OnUpdate,'Update')
local R={{'Brill to Monastery road',0,2250,280,2850,-700},{'Goldshire to Westfall',0,-9460,60,-10500,1040},{'Crossroads to Ratchet',1,-450,-2650,-950,-3700},{'Undercity bank to Apothecarium',0,1595,240,1430,390},{'Brill inn upstairs to gate',0,2264.6,245.4,1870,240}}
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local ways={
 {'12 yd beside',function(k,s) return 12 end},{'25 yd beside',function() return 25 end},{'60 yd away',function(k) return math.min(60,k*.7) end},
 {'turn round after 100 yd',function(k,s) return 0,k<143 and 1 or -1 end},{'zigzag 10 yd',function(k) return 10*math.sin(k/12) end}}
for _,r in ipairs(R) do for _,w in ipairs(ways) do
 Nav.Stop() PUT(r[2],r[3],r[4]) FL.Track(r[2],r[3]+500,r[4],1,.5,.5) FL.Track(r[2],r[3],r[4],ZONE(r[2],r[3],r[4]),.5,.5)
 Nav.Start({STOP(r[2],r[5],r[6],'Goal')}) local rt=Nav.Route() for _=1,600 do tick() if type(rt.paths[rt.idx])=='table' then break end end
 local base=rt.paths[rt.idx] if type(base)~='table' or #rt.stops>1 then print(r[1],w[1],'no plain walk',#rt.stops) else
 local A={0} for i=2,#base do A[i]=A[i-1]+math.sqrt((base[i].x-base[i-1].x)^2+(base[i].y-base[i-1].y)^2) end
 local s,plans,cur,blank,jump,ld=0,0,base,0,0,nil
 for k=1,800 do local off,dir=w[2](k,s) s=math.max(0,math.min(A[#base],s+.7*(dir or 1))) local q=1 while q<#base-1 and A[q+1]<s do q=q+1 end local a,b=base[q],base[q+1] local L=math.max(.01,A[q+1]-A[q]) local t=(s-A[q])/L
  PUT(r[2],a.x+(b.x-a.x)*t-(b.y-a.y)/L*off,a.y+(b.y-a.y)*t+(b.x-a.x)/L*off) tick()
  if Nav.Route()~=rt then break end
  local p=rt.paths[rt.idx] if p==nil then blank=blank+1 elseif p~=cur then plans=plans+1 cur=p end
  if rt.dist and ld then jump=math.max(jump,math.abs(ld-rt.dist)) end ld=rt.dist end
 print(string.format('%-32s %-24s worked out again %d times, biggest change of distance left %.0f yd, steps without a line %d%s',r[1],w[1],plans,jump,blank,Nav.Route()~=rt and ' (arrived)' or '')) end end end
