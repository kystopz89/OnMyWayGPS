-- Standing on a docked boat (Nav.OnDockedBoat): on board and the boat drawn on its deck; never on the pier,
-- in the water, falling, or as a ghost. Every boat stop. MAPS=0,1
loadf('e2elib.lua') local FL,Nav,AB,RM=ns.Floors,ns.Nav,ns.Aboard,ns.RideMark
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
Trip('warmup',0,2250,280,1,1430,-4370,{more=1})
local own,air,swim,dead=0,false,false,false
GetUnitSpeed=function() return own end IsFalling=function() return air end IsSwimming=function() return swim end UnitIsDeadOrGhost=function() return dead end ns.Print=function() end
local fails=0 local function ok(b,m) if not b then fails=fails+1 end print((b and '   ok    ' or '   FAIL  ')..m) end
local function floorAt(c,x,y) local a,r,col=FL.At(c,x,y) local e=a and FL.Cells(a)[r*a.wd+col] return e and #e>0 end
local function go(c,x,y,n) PUT(c,x,y) for _=1,n or 1 do TICK() Upd() end end
-- walked at running speed, as a player does (moving with no speed of your own means carried)
local function walk(c,x,y) local P=WHERE() local d=math.sqrt((x-P.n)^2+(y-P.w)^2) local n=math.max(1,math.ceil(d/.7)) local x0,y0=P.n,P.w own=7 for i=1,n do go(c,x0+(x-x0)*i/n,y0+(y-y0)*i/n) end own=0 end
local A
local function txt() return ns.OneLine(tostring(A and A.dist.text)) end
for _,sh in ipairs(ns.travel.ships) do if sh.k=='boat' then for k,st in ipairs(sh.stops) do
  local nxt=k%#sh.stops+1 local to,fac=sh.stops[nxt],nil
  for _,f in ipairs{'Horde','Alliance'} do local a=f:sub(1,1) if st.f:find(a) and to.f:find(a) then fac=fac or f end end
  if fac then UnitFactionGroup=function() return fac end
  print('== '..sh.id..' '..st.n..' -> '..to.n)
  Nav.Stop() AB.Clear() AB.last=nil RM.docked=nil for _=1,30 do TICK() end
  local s={ride='boat',line=ns.Travel.ShipLine(sh,k,nxt)} local m=RM.AtStop(s)
  local function at(f,l) return m.x+m.ux*f-m.uy*l,m.y+m.uy*f+m.ux*l end
  -- the pier spot nearest the hull; without mapped pier: the boarding spot
  local px,py,pd for f=-60,60,2 do for l=-60,60,2 do local x,y=at(f,l) if floorAt(m.c,x,y) then local d=f*f+l*l if not pd or d<pd then px,py,pd=x,y,d end end end end
  local mapped=px and true px,py=px or st.x,py or st.y
  -- planned from the pier
  go(m.c,px,py) FL.Track(m.c,px+500,py,1,.5,.5) Nav.Start({STOP(to.c,to.x+60,to.y+60,'Goal')}) A=ns.ArrowFrame() go(m.c,px,py,20)
  local r=Nav.Route() local R for _,q in ipairs(r.stops) do if q.shipId==sh.id then R=q end end
  if not R then print('   (the trip goes another way)') else
    if mapped then ok(not RM.Docked(R),'on the pier: '..txt()) end
    -- every mapped pier cell within 60 yd
    local bad,n=0,0 for f=-60,60,3 do for l=-60,60,3 do local x,y=at(f,l) if floorAt(m.c,x,y) then n=n+1 local t={} Nav.OnDockedBoat(t,R,m.c,x,y) t.boatAt=-1e9 if Nav.OnDockedBoat(t,R,m.c,x,y) then bad=bad+1 end end end end
    -- and the last yards before the hull, mapped or not: not on board from there
    local e=0 for f=-50,36,2 do for _,l in ipairs{11,12,14,16,-11,-12,-14,-16} do local x,y=at(f,l) local t={boatAt=-1e9} if Nav.OnDockedBoat(t,R,m.c,x,y) then e=e+1 end end end ok(e==0,'beside the hull: '..e..' taken for the boat')
    ok(bad==0,n..' pier spots: '..bad..' taken for the boat')
    walk(m.c,m.x,m.y) go(m.c,m.x,m.y,15)
    ok(txt():find('On board') and RM.Docked(R) and RM.mini and RM.mini.shown,'amidships: '..txt())
    for _,q in ipairs{{34,0},{-48,0},{0,10},{0,-10},{0,11},{0,-11}} do local x,y=at(q[1],q[2]) walk(m.c,x,y) go(m.c,x,y,15) ok(txt():find('On board') and RM.Docked(R),string.format('deck %d ahead %d left: %s',q[1],q[2],txt())) end
    walk(m.c,m.x,m.y) air=true go(m.c,m.x,m.y,7) ok(RM.Docked(R),'jumping on the deck') air=false go(m.c,m.x,m.y,3)
    swim=true go(m.c,m.x,m.y,20) ok(not RM.Docked(R) and not txt():find('On board'),'swimming under it: '..txt()) swim=false
    dead=true go(m.c,m.x,m.y,20) ok(not RM.Docked(R),'ghost on the water') dead=false
    -- a water-walking effect
    local buff,secret C_UnitAuras={GetPlayerAuraBySpellID=function(id) if secret then error('secret') end return id==buff and {} or nil end} C_Secrets={ShouldAurasBeSecret=function() return secret or false end}
    local W0,when=AB.When,nil AB.When=function() if when then return -5,40,when[1],10,when[2] end end
    local function berth(n) walk(m.c,px,py) go(m.c,px,py,20) walk(m.c,m.x,m.y) go(m.c,m.x,m.y,n or 20) return RM.Docked(R)~=nil and txt():find('On board')~=nil end
    for _,id in ipairs{546,11319,1706} do buff=id ok(not berth(),'water walking ('..id..'), times not known: '..txt()) end
    secret=true ok(not berth(),'   the same while the game hides effects') secret=false
    when={false} ok(not berth(),'   times say it is away') when={true,true} ok(not berth(),'   times only a guess') when={true} ok(berth(),'   times say it is in: '..txt())
    when={false} go(m.c,m.x,m.y,20) ok(not RM.Docked(R),'   and it left without you') when=nil buff=nil
    ok(berth(),'effect gone, on the deck: '..txt()) buff=546 go(m.c,m.x,m.y,30) ok(RM.Docked(R),'effect cast on board: still '..txt()) buff=nil AB.When=W0
    go(m.c,m.x,m.y,20) ok(RM.Docked(R),'back on deck: '..txt())
    walk(m.c,px,py) go(m.c,px,py,25) if mapped then ok(not RM.Docked(R) and not txt():find('On board'),'back on the pier: '..txt()) end
    -- started on the deck
    Nav.Stop() RM.docked=nil go(m.c,m.x,m.y,5) Nav.Start({STOP(to.c,to.x+60,to.y+60,'Goal')}) go(m.c,m.x,m.y,30)
    ok(txt():find('On board') and RM.docked and RM.Docked(RM.docked),'trip started on the deck: '..txt()..' | '..ns.OneLine(tostring(A.name.text)):sub(1,90))
    -- and it leaves
    local R2 for _,q in ipairs(Nav.Route().stops) do if q.shipId==sh.id then R2=q end end
    if R2 then local L=R2.line for d=0,300,1.5 do local x,y,c=AB.Spot(L,d+.01) go(c,x,y) end ok(RM.Ship(R2) and AB.pin and AB.pin.s==R2,'under way: riding, boat drawn') end
  end end end end end
print(fails..' failed') 
