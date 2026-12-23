-- (scratch) which rule ends each modeled ride, how far from the line's end, and the floor after
local AB0,FL0=ns.Aboard,ns.Floors local U=AB0.Update local dockT,said
AB0.Update=function(s,c,x,y,now,...) local p=AB0.pin local a,b,cc=U(s,c,x,y,now,...)
  if (a=='docked' or a=='off') and p then local q=s.line[#s.line] dockT,said=now,{} print('REASON',a,b,tostring(cc),string.format('L-sd %.0f v %.1f toEnd %.0f',p.L-p.sd,p.v,math.sqrt((q.x-x)^2+(q.y-y)^2))) end return a,b,cc end
local OD=FL0.OnDeck FL0.OnDeck=function(...) local r=OD(...) print('ONDECK',tostring(r)) return r end
local TR=FL0.Track FL0.Track=function(...) local R1,R2=TR(...) if dockT then for _,w in ipairs{0.2,2,5} do if not said[w] and GetTime()-dockT>=w then said[w]=1 local h=FL0.Current() local r=ns.Nav and ns.Nav.Route() local pth=r and r.paths[r.idx] print('FLOOR+'..w,h and string.format('%.1f',h.z) or 'ground',type(pth)=='table' and ('line starts z '..tostring(pth[1].z)) or tostring(pth)) end end end return R1,R2 end
loadf('aboard.lua')
