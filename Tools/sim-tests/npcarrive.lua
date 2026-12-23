-- (batch N) Every bundled NPC spawn standing on a floor counted as "upstairs" where it is the only level at
-- their spot (278 before batch N: Orgrimmar's street about 130, Darnassus about 30, inns and town halls):
-- route to each from about 25 yd off (four tries round them, the first with a walking line) and walk the line.
-- The stop must end (about 8 yd from them). Collision Routes on unless GRID=0. LIMIT=n for the first n,
-- ONLYMAP=1454 for one map. Run: MAPS=0,1 py h.py npcarrive.lua
loadf('eventlib.lua') local FL,Nav=ns.Floors,ns.Nav
loadf(ADDONDIR..'/Data/NpcHeights.lua')
local WG=ns.WalkGrid ns.db.walkGrid=os.getenv('GRID')~='0' if WG.Load then WG.Load() end
ns.RoadPref=function() return {road=.12,h=.3} end
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',1,1553.6,-4381.9,1,1560,-4390,{more=1})
ns.Print=function() end
local function tick(n) for _=1,n or 1 do TICK() Upd() end end
local list={}
for _,c in ipairs({0,1}) do if ns.terrain[c] then
  local src,ids=ns.npcSpots[c],ns.npcIds[c]
  for k=1,#src/3 do local i=(k-1)*3+1 local x,y=src[i],src[i+1]
    local p=FL.At(c,x,y) and FL.ForStop(c,x,y,nil,nil,nil,true,nil,ids[k])
    if p and p.f then local e=FL.Cells(p.a)[p.r*p.a.wd+p.col]
      if not e.iso[p.f] and (not FL.AtGroundLevel(p) or (FL.IsStreet and FL.IsStreet(e,p.f))) then
        local lv=FL.Levels(c,x,y,nil,nil,nil,true) local n=0 for _,o in ipairs(lv or {}) do if not o.outside then n=n+1 end end
        local m=e.map[p.f]
        if n<=1 and (not os.getenv('ONLYID') or tonumber(os.getenv('ONLYID'))==ids[k]) and (not os.getenv('ONLYMAP') or tonumber(os.getenv('ONLYMAP'))==m) then list[#list+1]={c=c,x=x,y=y,id=ids[k],map=m,area=e.area[p.f] or '?'} end
      end end end end end
local LIMIT=tonumber(os.getenv('LIMIT') or 1e9)
local ended,held,noline,fails={}, {}, 0, 0
local dirs={{1,0},{0,1},{-1,0},{0,-1}}
for n,q in ipairs(list) do if n>LIMIT then break end
  local res
  for _,d in ipairs(dirs) do
    local SN,SW=q.x+d[1]*25,q.y+d[2]*25
    Nav.Stop() PUT(q.c,SN,SW) FL.Track(q.c,SN+500,SW,1,.5,.5) FL.Track(q.c,SN,SW,ZONE(q.c,SN,SW),.5,.5)
    local S=STOP(q.c,q.x,q.y,'Person') S.point=nil S.npc=q.id S.npcName='Person'
    Nav.Start({S,STOP(q.c,q.x-300,q.y,'After')}) local r=Nav.Route() for _=1,300 do tick() if r.paths[r.idx]~=nil then break end end
    local p=r.paths[1]
    if type(p)=='table' and not r.straight[1] and not Nav.HasGap(p) then
      local ci,at=2,nil
      for k=1,3000 do if r.idx~=1 then break end local nx=p[ci] if not nx then break end
        local P0=WHERE() local dd=math.sqrt((nx.x-P0.n)^2+(nx.y-P0.w)^2) if dd<.05 then ci=ci+1 else local s=math.min(dd,.7) PUT(q.c,P0.n+(nx.x-P0.n)/dd*s,P0.w+(nx.y-P0.w)/dd*s) end
        tick() local P1=WHERE() if r.idx~=1 then at=math.sqrt((P1.n-q.x)^2+(P1.w-q.y)^2) break end
      end
      if not at then tick(20) if r.idx~=1 then local P1=WHERE() at=math.sqrt((P1.n-q.x)^2+(P1.w-q.y)^2) end end
      local why='' if not at then local _,w if Nav._PersonLevel then _,w=Nav._PersonLevel(r.paths[r.idx]) end why=w or ''
        if os.getenv('DBG') then local pp=r.paths[r.idx] local P1=WHERE() local c=FL.Current() print('  at end: you',P1.n,P1.w,'d',math.sqrt((P1.n-q.x)^2+(P1.w-q.y)^2),'cur',c and c.z,'mark',pp.mark and pp.mark.i,'#',#pp)
          for i=math.max(1,#pp-5),#pp do local t=pp[i] print('   pt',i,t.x,t.y,t.z,t.wg,t.fl,t.rc) end end end
      res={at=at,why=why} break
    end
  end
  if not res then noline=noline+1
  elseif res.at then ended[#ended+1]=res.at
  else fails=fails+1 held[#held+1]=('%s [%d] id %d at %.1f,%.1f (%s)'):format(q.area,q.map or 0,q.id,q.x,q.y,res.why) end
end
table.sort(ended)
print(('%d spawns: %d ended (median %.1f yd, max %.1f yd), %d held, %d with no walking line from 25 yd'):format(math.min(#list,LIMIT),#ended,ended[math.ceil(#ended/2)] or 0,ended[#ended] or 0,fails,noline))
for _,h in ipairs(held) do print('  held: '..h) end
print('FAILS '..fails)
