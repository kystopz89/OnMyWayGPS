-- jumping off the Undercity tower's stairs at many spots: a line kept or planned from up the stairs with you on the ground (HANDOVER 130; before the fix some are)
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav local sqrt=math.sqrt
local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,0,2100,300,{more=1})
local fall=false IsFalling=function() return fall end IsSwimming=function() return false end local said ns.Print=function(s) if s:find('No walk') then said=true end end
local dx,dy,dz=FL.Deck(0,2062.4,293,115)
local tot,bad=0,0
for _,JZ in ipairs{92,89} do for lx=2026,2050,6 do for ly=240,280,8 do
 fall=false said=false Nav.Stop() PUT(0,dx,dy) FL.Track(0,dx+500,dy,1420,.5,.5) FL.Landed(0,dx,dy,dz) for _=1,3 do TICK() FL.Track(0,dx,dy,1420,.5,.5) end
 Nav.Start({STOP(0,2269,245,'Marion Call')}) local r=Nav.Route() local air=0
 local last local function tick(n) for _=1,n or 1 do TICK() local P=WHERE() FL.Track(0,P.n,P.w,1420,.5,.5) Upd() local p=r.paths[r.idx] if type(p)=='table' and p~=last then if last and fall then air=air+1 end last=p end end end
 for _=1,400 do tick() if r.paths[r.idx] then break end end
 local p,ci=r.paths[r.idx],2
 for _=1,900 do local P=WHERE() local nx=p[ci] if not nx then break end local d=sqrt((nx.x-P.n)^2+(nx.y-P.w)^2) if d<.05 then ci=ci+1 else local s=math.min(d,.7) PUT(0,P.n+(nx.x-P.n)/d*s,P.w+(nx.y-P.w)/d*s) end tick() local h=FL.Current() if h and h.z<=JZ then break end end
 local P=WHERE() fall=true for k=1,24 do PUT(0,P.n+(lx-P.n)*k/24,P.w+(ly-P.w)*k/24) tick() end fall=false tick(60)
 local q=r.paths[r.idx] local h=FL.Current() local on=h and h.z
 local L=type(q)=='table' and Len(q) or -1 tot=tot+1
 local g=false for i=1,type(q)=="table" and #q or 0 do if q[i].gapAfter and i<5 then g=true end end local far=L>400 if far then Nav.Stop() Nav.Start({STOP(0,2269,245,"Marion Call")}) r=Nav.Route() for _=1,900 do tick() if r.paths[r.idx] then break end end local f=r.paths[r.idx] far=not (type(f)=="table" and Len(f)>L*.9) end if (far or g) and not on then bad=bad+1 print(string.format('STAIRS from '..JZ..' land %d,%d floor now %s line %.0f yd starts %.0f,%.0f:%s gap %s, planned in the air %d, said %s; to %s',lx,ly,tostring(on),L,q[1].x,q[1].y,tostring(q[1].z),tostring(q[1].gapAfter),air,tostring(said),FL.LevelNow and tostring(FL.LevelNow(0,lx,ly,1420,.5,.5)))) end
end end end print('TOTAL',tot,'bad',bad)
