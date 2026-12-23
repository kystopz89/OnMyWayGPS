loadf('e2elib.lua')
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local FAC='Horde' UnitFactionGroup=function() return FAC end
local out=io.open(os.getenv('OUT'),'w')
math.randomseed(41)
ns.db.taxiKnown={['x-r']={}} for _,n in pairs(ns.travel.nodes) do ns.db.taxiKnown['x-r'][n.n]=true end
local function rnd(c) if c==0 then return {c=0,x=math.random(-14500,3000),y=math.random(-4500,1500)} end return {c=1,x=math.random(-9000,9000),y=math.random(-5000,3500)} end
local NP,NW=tonumber(os.getenv('NP')),tonumber(os.getenv('NW'))
for k=1,NP do FAC=k%2==0 and 'Horde' or 'Alliance'
 local walk=k<=NW
 local a=rnd(math.random(0,1)) local b=rnd(math.random(0,1))
 if walk and k%3>0 then b={c=a.c,x=a.x+math.random(-900,900),y=a.y+math.random(-900,900)} end
 ns.Nav.Stop() PUT(a.c,a.x,a.y) ns.Floors.Track(a.c,a.x+500,a.y,1,.5,.5) ns.Floors.Track(a.c,a.x,a.y,ZONE(a.c,a.x,a.y),.5,.5)
 local ok=ns.Nav.Start({STOP(b.c,b.x,b.y,'Goal')}) local r=ns.Nav.Route()
 if walk and r then for _=1,400 do local all=true for i=r.idx,#r.stops do local s=r.stops[i] if not (s.ride or s.hearth) and r.paths[i]==nil then all=false end end if all then break end Upd() TICK() end end
 out:write('#',k,' ',FAC,' idx ',r and r.idx or '-') local zs=false
 for i,s in ipairs(r and r.stops or {}) do if s.boardKind=='zeppelin' then zs=true end end
 out:write(zs and ' ZEP' or '') 
 for i,s in ipairs(r and r.stops or {}) do local p=r.paths[i]
  out:write(string.format(' | %s %s %.1f %.1f z%s s%s b%s',s.name,tostring(s.ride),s.wn or 0,s.ww or 0,tostring(s.wz),tostring(s.s),tostring(s.boardKind)))
  if s.unreachable then out:write(' UNREACH') end if r.straight[i] then out:write(' STRAIGHT') end if type(p)=='table' then if ns.Nav.HasGap(p) then out:write(' GAP') end out:write(string.format(' L%.0f',Len(p))) out:write(' P') for _,q in ipairs(p) do out:write(string.format(' %.1f,%.1f,%s',q.x,q.y,tostring(q.z))) end else out:write(' P',tostring(p)) end end
 out:write('\n') end
out:close()
