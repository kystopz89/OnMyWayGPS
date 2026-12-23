-- 1.0.0: hearth cooldowns, saved settings under the new name, Remove on a saved place's page.
-- Run: py h.py release1.lua
local bad=0 local function chk(n,v) if not v then bad=bad+1 end print((v and 'ok   ' or 'FAIL ')..n) end
-- the settings' block out of Core.lua, run as at login
local f=io.open((ADDONDIR or '../../OnMyWayGPS')..'/Core.lua') local src=f:read('*a'):gsub('\r','') f:close()
local blk=src:match('(        if type%(OnMyWayGPSDB%) == "table".-ns%.db = OnMyWayGPSDB\n)')
local function login(new,old) OnMyWayGPSDB,OpenMapNavKitDB=new,old local n={} local fr=assert(loadstring('local ns=... '..blk..' return firstRun'))(n) return n.db,fr end
local db,fr=login(nil,nil) chk('fresh install: first run, empty settings',fr and db==OnMyWayGPSDB and next(db)==nil and OpenMapNavKitDB==nil)
local mine={a=1} db,fr=login(nil,mine) chk('old settings taken over',not fr and db==mine and OnMyWayGPSDB==mine)
chk('old name still saved too (game not restarted yet)',OpenMapNavKitDB==mine)
db=login(nil,OpenMapNavKitDB) chk('only the old name came back: still there',db.a==1)
db,fr=login({a=2},{a=1}) chk('both back: the new one counts, the old one goes',db.a==2 and not fr and OpenMapNavKitDB==nil)
db,fr=login({},{a=1}) chk('empty new table: old settings taken over',db.a==1 and not fr)
-- hearth
local cd={0,0} local now=1000 GetTime=function() return now end
C_Item=nil C_Container={GetItemCooldown=function(id) if id==6948 then return cd[1],cd[2] end return 0,0 end}
ns.db=ns.db or {} loadf((ADDONDIR or '../../OnMyWayGPS')..'/Hearth.lua') local H=ns.Hearth
chk('stone ready: not just used',not H.JustUsed()) cd={999.5,1.5} chk('global cooldown on the stone: not a hearth',not H.JustUsed())
cd={999,3600} chk('real hearth seen',H.JustUsed()) cd={900,3600} chk('hearth long ago: not just used',not H.JustUsed())
print('FAILS',bad)
