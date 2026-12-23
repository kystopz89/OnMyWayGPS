-- real Undercity and Orgrimmar map boxes over e2elib's fake ones
local GW,GM,GP=C_Map.GetWorldPosFromMapPos,C_Map.GetMapInfo,C_Map.GetMapPosFromWorldPos
BOX={[1458]={c=0,w=873.193,n=1877.945,sx=959.375,sy=640.104,p=1420,name='Undercity'},[1454]={c=1,w=-3680.6,n=2273.9,sx=1402.6,sy=935.4,p=1414,name='Orgrimmar'}}
C_Map.GetWorldPosFromMapPos=function(m,v) local b=BOX[m] if b then return b.c,{x=b.w-v.x*b.sx,y=b.n-v.y*b.sy} end return GW(m,v) end
C_Map.GetMapPosFromWorldPos=function(c,v,m) local b=m and BOX[m] if b then return m,{x=(b.w-v.x)/b.sx,y=(b.n-v.y)/b.sy} end return GP(c,v,m) end
C_Map.GetMapInfo=function(m) local b=BOX[m] if b then return {mapID=m,parentMapID=b.p,mapType=3,name=b.name} end return GM(m) end
ns.MapName=function(m) return BOX[m] and BOX[m].name or m==1420 and 'Tirisfal Glades' or tostring(m) end
function XY(m,x,y) local b=BOX[m] return b.n-y/100*b.sy,b.w-x/100*b.sx end
