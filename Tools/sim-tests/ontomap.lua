-- fix "dead spots": Dest.OnItsMap moves a spot past a zone map's edge to the map that covers it. For known people in a
-- city, their spot on the zone's map (past its edge or not) must come out at the same place in the world. MAPS=0,1
loadf('eventlib.lua') loadf('maps.lua') loadf(ADDONDIR..'/Data/NpcHeights.lua')
if not (ns.Dest and ns.Dest.OnItsMap) then loadf(ADDONDIR..'/Destination.lua') end
local Nav=ns.Nav local D=ns.Dest
for _,q in ipairs{{'Stormwind',0,1453,1429},{'Orgrimmar',1,1454,1411},{'Undercity',0,1458,1420},{'Ironforge',0,1455,1426}} do
 local c,n0,w0=Nav.World(q[4],0,0) local _,n1,w1=Nav.World(q[4],1,1) local s=ns.npcSpots[q[2]] local n,past,ok,bad,maps=0,0,0,0,{}
 for i=1,#s,3 do local cx,cy=Nav.MapPos(q[3],q[2],s[i],s[i+1]) if cx and cx>0 and cx<1 and cy>0 and cy<1 then n=n+1
  local x,y=(s[i+1]-w0)/(w1-w0),(s[i]-n0)/(n1-n0) local out=x<0 or x>1 or y<0 or y>1 if out then past=past+1 end
  local m,mx,my=D.OnItsMap(q[4],x,y) local c2,a,b if m then c2,a,b=Nav.World(m,mx,my) end
  if out then maps[m or 'none']=(maps[m or 'none'] or 0)+1 end
  if a and math.abs(a-s[i])<1 and math.abs(b-s[i+1])<1 then ok=ok+1 else bad=bad+1 end end end
 local t={} for k,v in pairs(maps) do t[#t+1]=k..':'..v end
 print(q[1],'people',n,"past the zone map's edge",past,'right place',ok,'wrong or none',bad,'went to map',table.concat(t,' ')) end
