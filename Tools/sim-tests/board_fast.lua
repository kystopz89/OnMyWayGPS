-- (scratch) AB.Board with other limits: false boards on foot / mounted along every ship line,
-- and with GetUnitSpeed lagging a speed change (mount up, sprint) by 0.3 s
loadf('e2elib.lua') local AB=ns.Aboard
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
local F,K=tonumber(os.getenv('BF') or 4),tonumber(os.getenv('BL') or 4)
AB.BOARD_FAST,AB.BOARD_LOOKS=F,K
local bad,n=0,0
for _,sh in ipairs(ns.travel.ships) do
  local line={} for q=1,#sh.p-2,3 do line[#line+1]={x=sh.p[q],y=sh.p[q+1],c=sh.p[q+2]} end
  local st={line=line,ride=sh.k,sail=100}
  for q=1,#line-1 do local a,b=line[q],line[q+1] if a.c==b.c then local len=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
    if len>1 and len<3000 then
      for _,case in ipairs{{7,7},{14,14},{7,14},{14,7},{0,14}} do   -- {told speed, real speed}
        AB.Clear() local t=0 local s=0
        while s<math.min(len,250) and t<60 do t=t+0.05 local real=t<0.3 and case[1] or case[2] s=s+real*0.05
          local w=((t*7)%3<0.2) and 0.3 or 0
          local told=t<0.6 and case[1] or case[2]
          n=n+1 if AB.Board(st,a.c,a.x+(b.x-a.x)*(s+w)/len,a.y+(b.y-a.y)*(s+w)/len,told,t) then bad=bad+1 break end end
      end end end end end
print(string.format('BOARD_FAST %g LOOKS %d: false boards %d (of %d readings)',F,K,bad,n))
