-- named places: walk each line to the end; how far is left (walk and straight) when the stop ends? NP=how many per continent. MAPS=0 or 1
loadf('eventlib.lua') local FL,Nav,WG=ns.Floors,ns.Nav,ns.WalkGrid ns.db.walkGrid=true WG.Load() loadf(ADDONDIR..'/Data/Places.lua') ns.RoadPref=function() return {road=.12,h=.3} end ns.Print=function() end
IsSwimming=function() return false end local sqrt=math.sqrt math.randomseed(4) local NP=tonumber(os.getenv('NP') or 60)
Trip('warmup',ns.terrain[0] and 0 or 1,ns.terrain[0] and 2250 or 1553.6,ns.terrain[0] and 280 or -4381.9,ns.terrain[0] and 0 or 1,ns.terrain[0] and 2100 or 1560,ns.terrain[0] and 300 or -4390,{more=1})
for c=0,1 do local s=ns.placeSpots[c] if ns.terrain[c] and s then local list={} for i=1,#s,4 do list[#list+1]=i end
 local want={} for _,i in ipairs(list) do if tostring(s[i]):find('Apothec') or tostring(s[i]):find('Quarter$') then want[#want+1]=i end end while #want<NP do want[#want+1]=list[math.random(#list)] end
 local n,ended,never,none,L,D=0,0,0,0,{},{} for _,i in ipairs(want) do local X,Y=s[i+2],s[i+3] local m=ZONE(c,X,Y)
  local a=math.random()*6.28 local sx,sy=X+120*math.cos(a),Y+120*math.sin(a) local uc=s[i+1]==1497 if uc then sx,sy=1595,240 end
  Nav.Stop() PUT(c,sx,sy) FL.Track(c,sx+500,sy,m,.5,.5) FL.Landed(c,sx,sy,uc and -43 or nil) TICK() local st=STOP(c,X,Y,'P') st.area=true st.point=nil if uc then st.below=true end Nav.Start({st}) local r=Nav.Route()
  local function live() return Nav.Route() and Nav.Route().stops[1] and Nav.Route().stops[1].name=='P' and not (Nav.Route().idx>1) end
  for _=1,300 do TICK() Upd() if not live() or r.paths[r.idx] then break end end local p=live() and r.paths[r.idx]
  if type(p)~='table' or #p<2 then none=none+1 else n=n+1 local W={} for k=1,#p-1 do local u,v=p[k],p[k+1] local l=sqrt((v.x-u.x)^2+(v.y-u.y)^2) for q=0,math.floor(l/.7) do W[#W+1]={u.x+(v.x-u.x)*q*.7/math.max(l,.01),u.y+(v.y-u.y)*q*.7/math.max(l,.01),u.gapAfter} end end
   local e for k,w in ipairs(W) do if w[3] then break end PUT(c,w[1],w[2]) TICK() FL.Track(c,w[1],w[2],m,.5,.5) Upd() if not live() then e=k break end end
   if not e then for _=1,15 do TICK() Upd() if not live() then e=#W break end end end
   if e then ended=ended+1 L[#L+1]=(#W-e)*.7 local P=WHERE() D[#D+1]=sqrt((P.n-X)^2+(P.w-Y)^2) else never=never+1 end if uc then print('UC',s[i],e and string.format('ended, %.0f yd left to walk, %.0f straight',L[#L],D[#D]) or 'never ended',#p) elseif not e then print('  never',s[i],X,Y,'gap',tostring(p[#p-1].gapAfter),#p) end end end
 table.sort(L) table.sort(D) print('PLACES map',c,'walks',n,'no line',none,'ended',ended,'never',never,'left to walk median',L[math.ceil(#L/2)],'worst',L[#L],'straight worst',D[#D]) end end
