# step 2: how far each 1-yd spot on a road is from its edge, and the road's half width there -> dt<c>.npz (90 s)
import numpy as np,time
K=20
def sh(a,k,ax,fill):
    o=np.full_like(a,fill)
    if k==0: return a.copy()
    s=[slice(None)]*2; d=[slice(None)]*2
    if k>0: s[ax]=slice(0,-k); d[ax]=slice(k,None)
    else: s[ax]=slice(-k,None); d[ax]=slice(0,k)
    o[tuple(d)]=a[tuple(s)]; return o
for c in (0,1):
    t0=time.time(); t=np.load('truth%d.npz'%c); m=t['M']>=102; H,W=m.shape
    # close pinholes: 3x3 cross closing
    d=m.copy()
    for ax in (0,1):
        for k in (1,-1): d|=sh(m,k,ax,False)
    e=d.copy()
    for ax in (0,1):
        for k in (1,-1): e&=sh(d,k,ax,False)
    m=m|e
    DT=np.zeros((H,W),np.float32); HWI=np.zeros((H,W),np.float32); B=1000; P=45
    for r0 in range(0,H,B):
        a0,a1=max(0,r0-P),min(H,r0+B+P); q=m[a0:a1]
        if not q.any(): continue
        cols=np.nonzero(q.any(0))[0]; c0,c1=max(0,cols[0]-P),min(W,cols[-1]+P+1); q=q[:,c0:c1]
        g=np.where(q,K+1,0).astype(np.int32)
        for k in range(1,K+1):
            for s in (k,-k): 
                z=~sh(q,s,1,True); g=np.where(z&(g>k),k,g)
        best=g*g
        for k in range(1,K+1):
            for s in (k,-k): best=np.minimum(best,sh(g,s,0,K+1)**2+k*k)
        dt=np.sqrt(np.minimum(best,(K+1)**2)).astype(np.float32); dt[~q]=0
        hw=dt.copy()
        for ax in (0,1):
            b=hw.copy()
            for k in range(1,8):
                for s in (k,-k): b=np.maximum(b,sh(hw,s,ax,0))
            hw=b
        i0=r0-a0; n=min(B,H-r0); DT[r0:r0+n,c0:c1]=dt[i0:i0+n]; HWI[r0:r0+n,c0:c1]=hw[i0:i0+n]
    np.savez_compressed('dt%d.npz'%c,dt=DT,hw=HWI,N1=t['N1'],W1=t['W1']); print(c,time.time()-t0,[round(float(x),1) for x in np.percentile(HWI[(DT>0)],[5,25,50,75,95])],flush=True)
