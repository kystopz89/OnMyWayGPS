local WG=ns.WalkGrid ns.Print=print ns.db.walkGrid=true WG.Has(0)
local PR={road=.25,h=.45} ns.RoadPref=function() return PR end
local function mb() collectgarbage() collectgarbage() return collectgarbage('count')/1024 end
local m=mb() math.randomseed(5)
for _,c in ipairs{0,1} do local k=0 while k<60 do local x,y=c==0 and math.random(-14000,3000) or math.random(-8000,8000),c==0 and math.random(-4000,1500) or math.random(-5000,3000) local X,Y=x+math.random(-1500,1500),y+math.random(-1500,1500) if WG.NodeAt(c,x,y) and WG.NodeAt(c,X,Y) then WG.Path(c,x,y,nil,X,Y,nil) k=k+1
 if k%10==0 then local G=WG._Debug(c).G local a=0 for _ in pairs(G.doneA) do a=a+1 end local M=mb()-m print(c,k,string.format('+%.1f MB, cells unpacked %d, entrances unpacked %d',M,G.nDecoded,a)) end end end end
