-- OpenMap calls a spot in the outer quarter of a city's rectangle its zone (S.ChainAtRaw CITY_EDGE). Where the
-- zone's own rectangle ends before the city's, Dest.AtCursor reads x or y outside 0..1 and gives nothing.
-- Share of each city's known people there, and with the city's own map asked instead. MAPS=0,1
loadf('eventlib.lua') loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua')
local f=assert(io.open('../roads/build/diag_maps.txt')) local rect={}
for l in f:lines() do local m=l:match("'UiMapID': '(%d+)'") local a,b,d,e=l:match("'Region_0': '([^']+)'"),l:match("'Region_1': '([^']+)'"),l:match("'Region_3': '([^']+)'"),l:match("'Region_4': '([^']+)'") if m and e then rect[tonumber(m)]={s=tonumber(a),e=tonumber(b),n=tonumber(d),w=tonumber(e)} end end f:close()
for _,q in ipairs{{'Stormwind',0,1453,1429},{'Ironforge',0,1455,1426},{'Undercity',0,1458,1420},{'Orgrimmar',1,1454,1411},{'Thunder Bluff',1,1456,1412},{'Darnassus',1,1457,1438}} do
 local C,Z=rect[q[3]],rect[q[4]] if not (C and Z) then print(q[1],'no rectangle in the data',C and 'city ok' or 'city missing',Z and 'zone ok' or 'zone missing') else
 local function at(R,n,w) return (R.w-w)/(R.w-R.e),(R.n-n)/(R.n-R.s) end
 local function dead(n,w) local x,y=at(C,n,w) if math.min(x,1-x)>=.25 and math.min(y,1-y)>=.25 then return false end local a,b=at(Z,n,w) return a<0 or a>1 or b<0 or b>1 end
 local s,n,d=ns.npcSpots[q[2]],0,0 for i=1,#s,3 do local x,y=at(C,s[i],s[i+1]) if x>=0 and x<=1 and y>=0 and y<=1 then n=n+1 if dead(s[i],s[i+1]) then d=d+1 end end end
 local g,gd=0,0 for i=0,99 do for j=0,99 do g=g+1 if dead(C.n-(C.n-C.s)*(i+.5)/100,C.w-(C.w-C.e)*(j+.5)/100) then gd=gd+1 end end end
 print(q[1],('dead: %.0f%% of its map, %d of %d known people'):format(100*gd/g,d,n)) end end
