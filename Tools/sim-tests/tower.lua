-- walk up each zeppelin tower (Orgrimmar, Undercity) along the first line, the body pushed OUT yards out from the tower's middle (the real ramp is wider than the line); logs the distance left shown against the truth. OUT=0..5, ONLY=n, TR=1 traces. Batch 55.
loadf('e2elib.lua') local FL,Nav,PR=ns.Floors,ns.Nav,ns.Progress
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local T={
 {'Org (to Grom)',1,1345.5,-4651, 1,1360.9-110,-4631.3+60, 0,-12380,150},
 {'Org (to UC)',1,1345.5,-4651, 1,1318.1-60,-4658.0+110, 0,2250,280},
 {'UC (to Org)',0,2062,262, 0,2062.4-100,293.0-80, 1,1430,-4370},
 {'UC (to Grom)',0,2062,262, 0,2062.6-100,235.3-80, 0,-12380,150},
}
local OUT=tonumber(os.getenv('OUT') or '3') local RAD=tonumber(os.getenv('RAD') or '12')
local function fl() local h=FL.Current() return (h and string.format('%.1f',h.z) or 'gnd')..(FL.Unknown() and '?' or '') end
for ei,e in ipairs(T) do if not os.getenv('ONLY') or tonumber(os.getenv('ONLY'))==ei then
 Nav.Stop() PUT(e[5],e[6],e[7]) FL.Track(e[5],e[6]+500,e[7],1,.5,.5) FL.Track(e[5],e[6],e[7],1,.5,.5)
 Nav.Start({STOP(e[8],e[9],e[10],'Goal')}) local r=Nav.Route()
 for _=1,400 do TICK() Upd() if type(r.paths[r.idx])=='table' then break end end
 local p=r.paths[r.idx]
 for k,sp in ipairs(PR.Spirals(p)) do print(string.format('  spiral %d: points %d-%d middle %.1f,%.1f r %.1f dir %d',k,sp.i,sp.j,sp.cx,sp.cy,sp.r,sp.dir)) end
 local A={0} for i=2,#p do A[i]=A[i-1]+math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) end local tot=A[#p]
 local function at(s) local k=1 while k<#p-1 and A[k+1]<s do k=k+1 end local a,b=p[k],p[k+1] local L=A[k+1]-A[k] local t=L>0 and math.max(0,math.min(1,(s-A[k])/L)) or 0 return a.x+(b.x-a.x)*t,a.y+(b.y-a.y)*t end
 local s,last,nre,cp=0,nil,0,p local ups,downs,worst,gw=0,0,0,0 local lines={} local fls={}
 while s<tot do s=math.min(tot,s+.7) local x,y=at(s) local rx,ry=x-e[3],y-e[4] local rd=math.sqrt(rx*rx+ry*ry)
  if rd<RAD and rd>.5 then x,y=x+rx/rd*OUT,y+ry/rd*OUT end
  PUT(e[2],x,y) TICK() Upd()
  if r.paths[r.idx]~=cp and type(r.paths[r.idx])=='table' then nre=nre+1 cp=r.paths[r.idx] end
  local d=r.dist local f=fl() if os.getenv('TR') then local m=(r.paths[r.idx] or {}).mark print(string.format('   s %.1f pos %.1f,%.1f shown %s floor %s sp %s mark %.1f off %.1f', s,x,y,tostring(d and math.floor(d)),f,tostring(m and m.sp),m and m.s or -1,m and m.off or -1)) end if fls[#fls]~=f then fls[#fls+1]=f end
  if d and last then local j=d-last if j>1.5 then ups=ups+1 if j>worst then worst=j end end if j<-3 then downs=downs+1 if -j>gw then gw=-j end end
   if (j>1.5 or j<-3) and #lines<tonumber(os.getenv('SHOW') or '14') then lines[#lines+1]=string.format('   %+5.1f  shown %.0f -> %.0f, truly %.0f left, floor %s',j,last,d,tot-s,f) end end
  if d then last=d end
 end
 print(string.format('== %s OUT %s: line %.0f yd, new lines %d, rises %d (biggest %.0f), drops over 3 yd %d (biggest %.0f)',e[1],OUT,tot,nre,ups,worst,downs,gw))
 for _,l in ipairs(lines) do print(l) end
 print('   floor seen: '..table.concat(fls,' '))
end end
