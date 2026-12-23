local TR, FL, WG = ns.Terrain, ns.Floors, ns.WalkGrid
loadf(ADDONDIR.."/Data/NpcHeights.lua") loadf(ADDONDIR.."/Data/ObjectHeights.lua")
ns.Print=print
local rp={road=.12,h=.3} TR.road,TR.hscale=.12,.3 ns.RoadPref=function() return rp end
IsIndoors=function() return true end
GetSubZoneText=function() return "Gallows' End Tavern" end GetZoneText=function() return "Tirisfal Glades" end
local function upv(f,n) for i=1,60 do local k,v=debug.getupvalue(f,i) if not k then break end if k==n then return v end end end
local me=upv(FL.Track,'me')
local real=FL.TakeSaved
local function settle(x,y,z) for k in pairs(me) do me[k]=nil end FL.TakeSaved=function() return z end FL.Track(0,x,y,1420,.5,.5) FL.TakeSaved=real return me.p and me.p.z end
local function at(x,y,z) local a,r,col=FL.At(0,x,y) local e=a and FL.Cells(a)[r*a.wd+col] for j=1,e and #e or 0 do if math.abs(e[j]-z)<1.6 then return {a=a,r=r,col=col,f=j} end end end
local up=function(p) return FL.PointKind(0,p.x,p.y,p.z,p.fl)=="floor" end
local pb=FL.ForStop(0,2269.5,244.9,1420,0,0,true,nil,5688)
local L0=TR.Levels
-- variant: use the grid's own heights
local FIX=false
local function path(grid,x,y)
 ns.db.walkGrid=grid or nil local pa=at(x,y,41)
 local p=grid and WG.Search({c=0,x=x,y=y},{c=0,x=2269.5,y=244.9},pa,pb) or Route(0,x,y,2269.5,244.9,pa,pb)
 if false then end
 return p end
local function walk(p,x0,y0,verbose)
 settle(x0,y0,41)
 local np,arc,T,bad,first=2,0,Len(p),0,nil
 for i=2,#p do local a,b=p[i-1],p[i] local l=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) local n=math.max(1,math.ceil(l/.7))
  for k=1,n do local x,y=a.x+(b.x-a.x)*k/n,a.y+(b.y-a.y)*k/n local h,ch=FL.Track(0,x,y,1420,.5,.5)
   local _,_,left,off,nn=TR.Ahead(p,{x=x,y=y},25,np-1,h and h.z,not h and up or nil)
   local tr=T-arc-l*k/n local w=math.abs(left-tr)>6 if w then bad=bad+1 first=first or string.format('%.1f,%.1f floor %s left %.0f true %.0f next %d of %d',x,y,h and h.z or 'ground',left,tr,nn,#p) end
   if verbose and (k==n or nn~=np) then print('   ',i,string.format('%.1f,%.1f floor %s left %.0f true %.0f next %d %s',x,y,h and h.z or 'ground',left,tr,nn,w and '<<<' or '')) end np=nn end arc=arc+l end
 return bad,first end

-- the body walks the real stairs (the usual route), the line is the grid's
local function body(line,b,verbose,z0,x2,y2)
 settle(b[1].x,b[1].y,z0 or 41) local np,f=2,nil
 for i=2,#b do local a,c=b[i-1],b[i] local l=math.sqrt((a.x-c.x)^2+(a.y-c.y)^2) local n=math.max(1,math.ceil(l/.5))
  for k=1,n do local x,y=a.x+(c.x-a.x)*k/n,a.y+(c.y-a.y)*k/n local h=FL.Track(0,x,y,1420,.5,.5)
   local _,_,left,off,nn=TR.Ahead(line,{x=x,y=y},25,np-1,h and h.z,not h and up or nil)
   if verbose and (k==n or nn~=np) then print('   ',string.format('%.1f,%.1f floor %s left %.0f off %.1f next %d of %d',x,y,h and h.z or 'ground',left,off,nn,#line)) end
   if nn==#line and np<#line and h and h.z and h.z>36.5 and not f then f=string.format('%.1f,%.1f floor %s: line jumps to its last piece, %.0f yd left, next %d -> %d of %d',x,y,h.z,left,np,nn,#line) end np=nn end end
 return f end
local b=path(false,2264.6,245.4)
for _,fx in ipairs{false,true} do FIX=fx print('body on the real stairs, grid line, own heights',fx) local g=path(true,2264.6,245.4) for i,q in ipairs(g) do io.write(string.format(' %.1f,%.1f z%s%s',q.x,q.y,tostring(q.z),q.fl and 'f' or '')) end print() print(body(g,b,true)) end
for _,fx in ipairs{false,true} do FIX=fx local n,bad,ex=0,0
 for x=2249,2262,2 do for y=227,255,2 do if at(x,y,41) then local bb,g=path(false,x,y),path(true,x,y) if bb and g and #bb>3 and #g>2 and Len(bb)>25 then n=n+1 local f=body(g,bb) if f then bad=bad+1 ex=ex or f end end end end end
 print('own heights',fx,'starts',n,'jump to Renee while on the stairs/upstairs',bad,ex) end
-- exactly the author's spot
for _,g in ipairs{false,true} do for _,s in ipairs{{2262,238},{2264.6,245.4},{2256,240},{2252,234}} do FIX=false local p=path(g,s[1],s[2]) settle(s[1],s[2],41)
 local _,_,l0,_,n0=TR.Ahead(p,{x=2262,y=238},25,1,41) local _,_,left,off,nn=TR.Ahead(p,{x=2264.2,y=237.3},25,n0-1,40)
 print('test spot, grid',g,'from',s[1],s[2],string.format('left %.0f (at top %.0f) next %d of %d off %.1f',left,l0,nn,#p,off)) end end
