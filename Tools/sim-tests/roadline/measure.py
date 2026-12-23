"""step 4: py measure.py old.json new.json : both against the road textures (NAMED=1: each named route)"""
import sys,json,math,numpy as np,os
D={}
for c in (0,1):
    D[c]=np.load('dt%d.npz'%c); D[c]={k:D[c][k] for k in D[c].files}
def samp(p):
    o=[]
    for a,b in zip(p,p[1:]):
        if b[2]: continue
        L=math.hypot(b[0]-a[0],b[1]-a[1]); n=max(1,int(L))
        for i in range(n): o.append((a[0]+(b[0]-a[0])*i/n,a[1]+(b[1]-a[1])*i/n))
    return o
def meas(r):
    d=D[r['c']]; s=np.array(samp(r['p'])); R=(d['N1']-s[:,0]).astype(int).clip(0,d['dt'].shape[0]-1); C=(d['W1']-s[:,1]).astype(int).clip(0,d['dt'].shape[1]-1)
    dt,hw=d['dt'][R,C],d['hw'][R,C]; L=len(s)
    near=hw>=2.5                                      # beside or on a real road (5+ yd wide)
    on=dt>0
    edge=near&on&(dt<=1.5); off=near&~on; wide=near&(hw<=9)   # (town squares have no centre line)
    rel=np.where(wide,np.maximum(0,hw-dt),np.nan)      # yards from the middle
    corners=0
    for a,b,e in zip(r['p'],r['p'][1:],r['p'][2:]):
        h=abs((math.degrees(math.atan2(e[1]-b[1],e[0]-b[0])-math.atan2(b[1]-a[1],b[0]-a[0]))+180)%360-180)
        if h>25: corners+=1
    return dict(L=L,near=near.sum(),edge=edge.sum(),off=off.sum(),on=on.sum(),rel=np.nansum(rel),wide=wide.sum(),cor=corners,pts=len(r['p']))
files=sys.argv[1:]; X=[json.load(open(f)) for f in files]
ok=[i for i in range(len(X[0])) if all(x[i]['p'] for x in X)]
for f,x in zip(files,X):
    M={i:meas(x[i]) for i in range(len(x)) if x[i]['p']}
    for lab,sel in (('named',[i for i in ok if x[i]['n'][0]!='r' ]),('random EK',[i for i in ok if x[i]['n'][0]=='r' and x[i]['c']==0]),('random Kal',[i for i in ok if x[i]['n'][0]=='r' and x[i]['c']==1])):
        S=lambda k:sum(M[i][k] for i in sel); ms=sorted(x[i]['ms'] for i in sel)
        print('%-14s %-10s n%3d none %d | %7d yd | on road %.1f%% | of road part: edge %.1f%% beside %.1f%% | from middle %.2f yd | corners/km %.1f pts/km %.1f | ms med %.0f 90%% %.0f max %.0f'%(f[:-5],lab,len(sel),sum(1 for r in x if not r['p']),S('L'),100*S('on')/S('L'),100*S('edge')/S('near'),100*S('off')/S('near'),S('rel')/S('wide'),1000*S('cor')/S('L'),1000*S('pts')/S('L'),ms[len(ms)//2],ms[int(len(ms)*.9)],ms[-1]))
    if os.environ.get('NAMED'):
        for i in ok:
            if x[i]['n'][0]!='r': m=M[i]; print('   %-24s %6d yd on %3.0f%% edge %3.0f%% beside %3.0f%% mid %.2f ms %.0f'%(x[i]['n'],m['L'],100*m['on']/m['L'],100*m['edge']/max(1,m['near']),100*m['off']/max(1,m['near']),m['rel']/max(1,m['wide']),x[i]['ms']))
