-- batch A: Orgrimmar gate tunnel, valley and tower foot to the flight master: floor, line levels (Nav._Levels), re-plans. ONLY=n, TR=1 traces.
-- scratch: the author's 0.16.0 Orgrimmar reports. Walks the line from a start to a goal; prints floor guess,
-- the line's dotted share (Off copy), straight/gap state and re-plans.
loadf('e2elib.lua') local FL,Nav,PR=ns.Floors,ns.Nav,ns.Progress
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local function W(mx,my) return 1677.6-(my-0.639)*935.4, -4315.7-(mx-0.451)*1402.6 end
local function Off(p)
  local myz=FL.MyHeight and FL.MyHeight()
  if p.z and myz then return math.abs(p.z-myz)>3 end
  local me=FL.Current()
  if p.fl then if not me then return true end return p.z~=nil and me.z~=nil and math.abs(p.z-me.z)>3 end
  return me~=nil
end
local function fl() local h=FL.Current() return (h and string.format('%.1f',h.z) or 'gnd')..(FL.Unknown() and '?' or '') end
local CASES={
 {'gate tunnel to FM', 0.505,0.76, 'fm'},
 {'valley to FM', 0.49,0.685, 'fm'},
 {'tower foot to FM', 0.469,0.648, 'fm'},
}
local ONLY=tonumber(os.getenv('ONLY') or '0')
for ci,cs in ipairs(CASES) do if ONLY==0 or ONLY==ci then
 local sn,sw=W(cs[2],cs[3])
 Nav.Stop() PUT(1,sn,sw) FL.Track(1,sn+500,sw,1454,.5,.5) local me=FINDUP(FL.Track,'me') if me then for k in pairs(me) do me[k]=nil end end FL.Track(1,sn,sw,1454,.5,.5)
 local S=STOP(1,1677.6,-4315.7,'Flight master') S.point=nil S.npc=3310
 Nav.Start({S}) local r=Nav.Route()
 for _=1,600 do TICK() Upd() if r.paths[r.idx]~=nil then break end end
 local p=r.paths[r.idx]
 print(string.format('== %s: start %.0f,%.0f floor %s, path %s, straight %s', cs[1], sn,sw, fl(), type(p)=='table' and (#p..' pts '..math.floor(Len(p))..' yd') or tostring(p), tostring(r.straight[r.idx])))
 if type(p)=='table' then
  local t={} local blocked=0
  for i,q in ipairs(p) do t[#t+1]=string.format('%.0f,%.0f:%s%s%s',q.x,q.y,q.z and string.format('%.0f',q.z) or '-',q.fl and 'f' or '',q.gapAfter and 'G' or '')
   if i>1 and FL.SegmentBlocked and FL.SegmentBlocked(1,p[i-1].x,p[i-1].y,q.x,q.y) then blocked=blocked+1 end end
  if os.getenv('ZS') then print('   '..table.concat(t,' ')) end
  local offs=0 for _,q in ipairs(p) do if Off(q) then offs=offs+1 end end
  print(string.format('   wall-blocked segments %d; dotted points at start %d of %d (myz %s)',blocked,offs,#p,tostring(FL.MyHeight())))
  for k,sp in ipairs(PR.Spirals(p)) do print(string.format('   spiral %d: pts %d-%d mid %.1f,%.1f r %.1f',k,sp.i,sp.j,sp.cx,sp.cy,sp.r)) end
  -- walk it
  local A={0} for i=2,#p do A[i]=A[i-1]+math.sqrt((p[i].x-p[i-1].x)^2+(p[i].y-p[i-1].y)^2) end local tot=A[#p]
  local function at(s) local k=1 while k<#p-1 and A[k+1]<s do k=k+1 end local a,b=p[k],p[k+1] local L=A[k+1]-A[k] local tt=L>0 and math.max(0,math.min(1,(s-A[k])/L)) or 0 return a.x+(b.x-a.x)*tt,a.y+(b.y-a.y)*tt end
  local s,cp,fls,lastlog=0,p,{},-99
  while s<tot and r==Nav.Route() and r.idx==1 do s=math.min(tot,s+.7) local x,y=at(s) PUT(1,x,y) TICK() Upd()
   local np=r.paths[r.idx]
   if np~=cp then print(string.format('   s %.0f: new line %s straight %s floor %s', s, type(np)=='table' and (#np..' pts '..math.floor(Len(np))..' yd') or tostring(np), tostring(r.straight[r.idx]), fl())) cp=np
     if type(np)=='table' then local t={} for _,q in ipairs(np) do t[#t+1]=string.format('%.0f,%.0f:%s',q.x,q.y,q.z and string.format('%.0f',q.z) or '-') end print('     '..table.concat(t,' ')) for k,sp in ipairs(PR.Spirals(np)) do print(string.format('     spiral %d: pts %d-%d',k,sp.i,sp.j)) end end end
   if os.getenv('TR2') and s>130 and type(np)=='table' and math.floor(s*10)%70<7 then local m=np.mark print(string.format('     s %.0f pos %.1f,%.1f floor %s sp %s mark.i %s off %s hint %s',s,x,y,fl(),tostring(m and m.sp),tostring(m and m.i),tostring(m and m.off and math.floor(m.off)),tostring(PR.SpiralHint(np)))) end
   local f=fl() if not fls.l or fls.l~=f then fls.l=f fls[#fls+1]=f..'@'..math.floor(s) end
   if type(np)=='table' and s-lastlog>=15 then lastlog=s local o=0 for _,q in ipairs(np) do if Off(q) then o=o+1 end end
     local L=Nav._Levels(np,math.max(1,(r.nextPt or 2)-1)) local o2,t2=0,{} for _,e in ipairs(L) do if e.off and not e.near then o2=o2+1 end t2[#t2+1]=(e.kind=='floor' and 'F' or e.kind=='inside' and 'i' or 'g')..(e.z and string.format('%.0f',e.z) or '')..(e.near and '' or (e.off and 'x' or 'o')) end
     if os.getenv('TR') then print(string.format('   s %.0f pos %.0f,%.0f floor %s myz %s dotted %d/%d dist %s | %s',s,x,y,f,tostring(FL.MyHeight() and math.floor(FL.MyHeight())),o2,#L,tostring(r.dist and math.floor(r.dist)),table.concat(t2,' '))) end end
  end
  print('   floor seen: '..table.concat(fls,' ')..(r.idx>1 and '  (arrived)' or ''))
 end
end end
