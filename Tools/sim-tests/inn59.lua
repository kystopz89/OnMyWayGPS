local FL=ns.Floors
for y=232,262,3 do local line={} for x=2250,2285,3 do
  local lv=FL.Levels(0,x,y,nil,nil,nil,true)
  local c=lv and #lv or 0
  local zs={} for _,o in ipairs(lv or {}) do zs[#zs+1]=o.ground and 'g' or string.format('%.0f',o.z) end
  line[#line+1]=string.format('%-8s',c==0 and '.' or table.concat(zs,'/'))
end print(y,table.concat(line,' ')) end
