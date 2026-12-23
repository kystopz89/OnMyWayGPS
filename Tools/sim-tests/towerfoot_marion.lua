-- batch A: from the Orgrimmar zeppelin tower foot to Marion Call: where the line starts (was the top of the tower).
loadf('e2elib.lua') local FL,Nav,PR=ns.Floors,ns.Nav,ns.Progress
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local sn,sw=1667.9,-4338.7
Nav.Stop() PUT(1,sn,sw) FL.Track(1,sn+500,sw,1454,.5,.5) local me=FINDUP(FL.Track,'me') if me then for k in pairs(me) do me[k]=nil end end FL.Track(1,sn,sw,1454,.5,.5)
Nav.Start({STOP(0,2250,280,'Marion')}) local r=Nav.Route()
for _=1,800 do TICK() Upd() if type(r.paths[r.idx])=='table' then break end end
local p=r.paths[r.idx]
local t={} for i,q in ipairs(p) do if i<=24 then t[#t+1]=string.format('%.0f,%.0f:%s',q.x,q.y,q.z and string.format('%.0f',q.z) or '-') end end
print('leg 1 '..#p..' pts '..math.floor(Len(p))..' yd: '..table.concat(t,' '))
for k,sp in ipairs(PR.Spirals(p)) do print(string.format('spiral %d: %d-%d',k,sp.i,sp.j)) end
-- walk from the tower foot along the line's street part (after the spiral)
local sp=PR.Spirals(p)[1] local i0=sp and sp.j+1 or 2
local W={{sn,sw}} for i=i0,#p do W[#W+1]={p[i].x,p[i].y} end
local k,x,y,s=2,sn,sw,0
while k<=#W and s<400 do local d=math.sqrt((W[k][1]-x)^2+(W[k][2]-y)^2) if d<.7 then k=k+1 else x,y=x+(W[k][1]-x)/d*.7,y+(W[k][2]-y)/d*.7 s=s+.7 end
 PUT(1,x,y) TICK() Upd()
 local np=r.paths[r.idx] if np~=p then print(string.format('s %.0f new line %s',s,type(np)=='table' and (#np..' pts '..math.floor(Len(np))..' yd') or tostring(np))) p=np end
 if math.floor(s*10)%250<7 and type(np)=='table' then local m=np.mark print(string.format('s %.0f pos %.0f,%.0f floor %s mark.i %s off %s dist %s',s,x,y,tostring(FL.Current() and FL.Current().z),tostring(m and m.i),tostring(m and m.off and math.floor(m.off)),tostring(r.dist and math.floor(r.dist)))) end
end
