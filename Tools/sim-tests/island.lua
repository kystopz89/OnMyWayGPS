-- entrances whose stored piece is the main one but that the entrance graph can't reach from the main hub
loadf('eventlib.lua') loadf('maps.lua') local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load() local C=tonumber(os.getenv('MAPS')) local D=WG._Debug(C) local G=D.G local clk=os.clock local t0=clk()
local h=C==1 and WG.NodeAt(1,1600,-4400,nil) or WG.NodeAt(0,2250,300,nil)
-- seed: entrances reached by cells from the hub
local st,seen={h},{[h]=true} local q={} local n=0 while #st>0 and n<3000 do local u=table.remove(st) n=n+1 local ci=D.clusterOfCell(math.floor(u/8)) if not G.doneA[ci] then D.decodeAbs(ci) end if G.absC[u] then q[#q+1]=u end for _,v in ipairs((WG.Links(C,u))) do if not seen[v] then seen[v]=true st[#st+1]=v end end end
local R={} for _,u in ipairs(q) do R[u]=true end local i=1 local function add(v) if not R[v] then R[v]=true q[#q+1]=v end end
while q[i] and clk()-t0<55 do local u=q[i] i=i+1 local ci=D.clusterOfCell(math.floor(u/8)) if not G.doneA[ci] then D.decodeAbs(ci) end local cu=G.absC[u] local T=G.intra[(cu and G.dry[cu]) and 0 or 0][u] if T then for k=1,#T-1,2 do add(T[k]) end end for _,v in ipairs(G.part[u] or {}) do add(v) end if G.lift[u] then add(G.lift[u]) end end
print('reached',#q,'done',q[i]==nil,string.format('%.0fs',clk()-t0)) local bad,main={},0 for u,k in pairs(G.comp) do if k==G.d.main then main=main+1 if not R[u] then local x,y,z=WG.NodeXY(C,u) bad[#bad+1]=string.format('%.0f,%.0f,%s',x,y,tostring(z)) end end end print('map',C,'main entrances',main,'not reachable',#bad,table.concat(bad,' ',1,math.min(#bad,30)))
