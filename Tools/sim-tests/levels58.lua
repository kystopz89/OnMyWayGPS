-- batch 58: the levels at a spot, which one a height matches (My Places save), and what a saved level routes to
local FL=ns.Floors
dofile = nil
local function Show(title,x,y,zs)
  local lv=FL.Levels(0,x,y,nil,nil,nil,true)
  print(title, lv and #lv or 0, 'levels')
  if not lv then return end
  for i,o in ipairs(lv) do print('  ',i,o.ground and ('ground '..tostring(o.pick)) or ('floor z='..string.format('%.1f',o.z)), o.label or o.area) end
  -- E.NearestLevel needs Entrances; reproduce its rule via the add-on file
  for _,z in ipairs(zs) do
    local o=ns.Entrances.NearestLevel(lv,z)
    local below=o and (o.pick or o.z)
    local p,how=FL.ForStop(0,x,y,nil,nil,nil,false,below)
    print('   height',z,'-> level',o and (o.ground and 'ground' or string.format('floor %.1f',o.z)) or 'ask', '-> ForStop', p and string.format('floor %.1f',p.a and FL.Cells(p.a)[p.r*p.a.wd+p.col][p.f]) or 'ground/nil', how)
  end
end
ns.Nav={PlayerPos=function() end,World=function() end}
CreateFrame=CreateFrame C_Timer={After=function()end,NewTicker=function()end}
IsInInstance=function() return false end UnitPosition=function() return 0,0,0 end time=os.time date=os.date
loadf(ADDONDIR.."/Entrances.lua")
Show('Brill inn', 2264.6,245.4,{41,34.5,50,10})
Show('Tirisfal tower (Zapetta)',2064,289,{97,60,35,-5})
Show('Stormwind ground + floors',-8900,496,{94,65.5,60,30})
