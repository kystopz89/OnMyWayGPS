"""decode a WalkGrid lua: clusters -> road cells"""
import re,base64,struct,numpy as np
def load(p):
    s=open(p,encoding='ascii').read(); h=re.search(r"N1 = ([\d.-]+), W1 = ([\d.-]+), HC = (\d+), WC = (\d+), CL = (\d+), HK = (\d+), WK = (\d+)",s)
    H=dict(N1=float(h[1]),W1=float(h[2]),HC=int(h[3]),WC=int(h[4]),WK=int(h[7])); H['head']=s[:s.index('c = {')]
    H['c']={int(a):(b,c,d) for a,b,c,d in re.findall(r'\[(\d+)\]=\{"([^"]*)","([^"]*)","([^"]*)"\}',s)}
    return H
def cells(H,ci):
    """32x32 (or cut) arrays: nodes, roadnodes"""
    rl,rec,_=[base64.b64decode(x) for x in H['c'][ci]]; R0,C0=(ci//H['WK'])*32,(ci%H['WK'])*32
    h,w=min(32,H['HC']-R0),min(32,H['WC']-C0); sy=[]
    for b in rl: sy+=[b//14]*(b%14+1)
    n=np.zeros((h,w),int); r=np.zeros((h,w),bool); p=0
    for i,y in enumerate(sy):
        if not y: continue
        a,b=divmod(i,w)
        if y<17: n[a,b]=1; r[a,b]=bool((y-1)&8); continue
        k=rec[p]; p+=1; n[a,b]=k
        for j in range(k):
            f=rec[p]; p+=1; r[a,b]|=bool(f&128); p+=2 if (j==0 or f&64) else 1; p+=2 if f&32 else 1
    assert p==len(rec),(ci,p,len(rec)); return R0,C0,n,r
def road(H,box=None):
    M=np.zeros((H['HC'],H['WC']),bool); N=np.zeros((H['HC'],H['WC']),np.int16)
    for ci in H['c']:
        a,b,n,r=cells(H,ci); M[a:a+r.shape[0],b:b+r.shape[1]]=r; N[a:a+r.shape[0],b:b+r.shape[1]]=n
    return M,N
