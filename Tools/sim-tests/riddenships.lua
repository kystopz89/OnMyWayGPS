-- (batch S) the author's two rides on 2026-12-21, Undercity to Orgrimmar and back 13 loops later, on the server's clock.
-- The arrival at Undercity must fit the times learned on the first ride (it used to be 178 s off, so they were thrown
-- away), and the loop must be timed from the two (356.4 s).  Run: MAPS=0,1 py h.py riddenships.lua
loadf('e2elib.lua') local AB=ns.Aboard
hooksecurefunc=nil loadf(ADDONDIR..'/Travel.lua') ns.InitTravel()
local fails=0 local function check(ok,what) print((ok and 'ok   ' or 'FAIL ')..what) if not ok then fails=fails+1 end end
local C=0 AB.Clock=function() return C end
local function at(kind,k,t) C=t AB.Learn({shipId=302},kind,k,GetTime()) end
ns.db.shipTimes=nil
at('d',2,1797893962.146) at('a',1,1797894066.792)
C=1797898761.415-60 local a,l=AB.When({shipId=302,shipFrom=1},0) print(('a minute before the second ride: Orgrimmar there in %.0f s, leaves in %.0f s (it left 60 s later)'):format(a,l))
check(l and math.abs(l-60)<=15,'one ride, 13 loops on: the leaving within 15 s')
at('d',1,1797898761.415) at('a',2,1797898889.586)
local K=ns.db.shipTimes[next(ns.db.shipTimes)][302]
local n=0 for _ in pairs(K.ev) do n=n+1 end check(n==4,'the first ride\'s times are kept ('..n..' events)')
check((K.P or K.P2) and math.abs((K.P or K.P2)-356.4)<1,'loop timed: '..tostring(K.P or K.P2))
AB.ShipsReport() print('FAILS '..fails)
