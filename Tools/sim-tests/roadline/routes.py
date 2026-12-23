"""step 3: py routes.py <WalkGrid.lua> <out.json> [N] [pref] : routes on both continents, lines + ms"""
import sys,json,time,random,re,os
import lupa.lua51 as L
R=os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","..","..",".")).replace("\\","/")+"/"
wg,out=sys.argv[1],sys.argv[2]; N=int(sys.argv[3]) if len(sys.argv)>3 else 150; pref=sys.argv[4] if len(sys.argv)>4 else 'strong'
GRID=os.environ.get('GRID',R+'OnMyWayGPS_Grid/Data')
lua=L.LuaRuntime(unpack_returned_tuples=True)
lua.execute(r'''
ns={db={walkGrid=true}} function debugprofilestop() return os.clock()*1000 end ns.Print=print
P={normal={road=.4,h=.6},strong={road=.25,h=.45},max={road=.12,h=.3}}
function lf(p) return assert(loadfile(p))('OnMyWayGPS',ns) end
function setp(k) ns.RoadPref=function() return P[k] end end
function gc() collectgarbage() collectgarbage('stop') end
function gcon() collectgarbage('restart') end
function route(c,a,b,z1,d,e,z2)
 local p,why=ns.WalkGrid.Path(c,a,b,z1,d,e,z2,{})
 if not p then return nil,why end
 local t={} for i,q in ipairs(p) do t[#t+1]=string.format('%.2f,%.2f,%s,%s',q.x,q.y,q.lift and 1 or 0,q.gap and 1 or 0) end
 return table.concat(t,';'),ns.WalkGrid.stats.ms
end''')
g=lua.globals()
for c in (0,1): g.lf(GRID+'/WalkGrid%d.lua'%c)
g.lf(R+'OnMyWayGPS/Data/NpcHeights.lua'); g.lf(wg); g.setp(pref)
named=[(0,"Deathknell-Sepulcher",1880,1590,479,1537),(0,"Brill-Agamand",2250,280,2820,870),(0,"Brill-ScarletMon",2250,280,2880,-830),(0,"Brill-UCgate",2250,280,1830,240),(0,"UCgate-Sepulcher",1830,240,479,1537),(0,"ScarletMon-UCgate",2880,-830,1830,240),
(0,"Goldshire-Eastvale",-9460,60,-9440,-1310),(0,"Goldshire-Stormwind",-9460,60,-9000,450),(0,"SentinelHill-Moonbrook",-10630,1040,-11000,1500),(0,"Goldshire-Lakeshire",-9460,60,-9250,-2150),(0,"Kharanos-Ironforge",-5600,-480,-5030,-820),(0,"Southshore-Tarren",-850,-530,-20,-900),
(1,"Crossroads-Ratchet",-450,-2650,-950,-3700),(1,"RazorHill-Orgrimmar",320,-4700,1380,-4370),(1,"Crossroads-Taurajo",-450,-2650,-2350,-1920),(1,"Bloodhoof-Crossroads",-2320,-380,-450,-2650),(1,"Astranaar-Splintertree",2750,-380,2270,-2540)]
jobs=[(c,n,x,y,None,a,b,None) for c,n,x,y,a,b in named]
rnd=random.Random(7)
for c in (0,1):
    s=list(g.ns.npcSpots[c].values()); pts=[tuple(s[i:i+3]) for i in range(0,len(s)-2,3)]; k=0
    while k<N:
        a,b=rnd.choice(pts),rnd.choice(pts); d=((a[0]-b[0])**2+(a[1]-b[1])**2)**.5
        if 150<d<2500: jobs.append((c,"r%d"%k,*a,*b)); k+=1
res=[]
g.route(0,-9460,60,None,-9000,450,None);g.route(1,-450,-2650,None,-950,-3700,None)
for j in jobs:
    g.gc(); r=g.route(j[0],*j[2:]); g.gcon()
    res.append(dict(c=j[0],n=j[1],ends=j[2:],p=r[0] and [[float(v) for v in q.split(',')] for q in r[0].split(';')] , ms=r[1] if r[0] else None, why=None if r[0] else r[1]))
json.dump(res,open(out,'w')); print(out,len(res))
