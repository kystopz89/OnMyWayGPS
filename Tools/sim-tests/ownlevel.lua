-- does a level someone or something known stands on go missing from the list (fix 6 leaves out levels nobody can stand on)? With the
-- spot's own known height hidden from the add-on (FL.Someone says no), so the rule itself is tested. MAPS=0 or 1
loadf('eventlib.lua') loadf(ADDONDIR..'/Data/NpcHeights.lua') loadf(ADDONDIR..'/Data/ObjectHeights.lua') local FL=ns.Floors local WG=ns.WalkGrid ns.db.walkGrid=true WG.Load()
FL.Someone=function() return false end
local C=tonumber(os.getenv('MAPS')) for _,w in ipairs{'npcSpots','objSpots','objectSpots'} do local s=ns[w] and ns[w][C] if s then local n,has,miss=0,0,{} local t0=os.clock()
 for i=1,#s,3 do if os.clock()-t0>38 then break end local x,y,z=s[i],s[i+1],s[i+2] local a,r,col=FL.At(C,x,y) local e=a and FL.Cells(a)[r*a.wd+col] local own for j=1,e and #e or 0 do if math.abs(e[j]-z)<=3 then own=e[j] end end
  if own then local lv=FL.SpotLevels(C,x,y,ZONE(C,x,y),.5,.5) if lv then n=n+1 local hit for _,o in ipairs(lv) do if o.z and math.abs(o.z-own)<=3 or o.ground and (not o.z) and math.abs((WG.CellZs(C,x,y) or {})[1] or 1e9-own)<=4 then hit=true end end if hit then has=has+1 else miss[#miss+1]=string.format('%.0f,%.0f,%.0f(%s)',x,y,z,table.concat(WG.CellZs(C,x,y) or {},'/')) end end end end
 print('OL',w,C,'spots with a list',n,'own level in it',has,'missing',#miss,table.concat(miss,' ',1,math.min(#miss,14))) end end
