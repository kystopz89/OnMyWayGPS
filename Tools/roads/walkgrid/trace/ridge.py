"""score(img, L): how much each pixel looks like a narrow strip; trace(score, (row,col), (row,col)): the path between two ends.
Pick the ends (and a point at sharp bends) by eye on the picture. L 45, or 21 for short bent paths."""
import numpy as np,sys,math,json
from PIL import Image,ImageDraw
def conv(F,k,shape):
    K=np.zeros(shape); h=k.shape[0]//2; K[:k.shape[0],:k.shape[1]]=k; K=np.roll(K,(-h,-h),(0,1)); return np.fft.irfft2(F*np.fft.rfft2(K),s=shape)
def score(img,L=45,n=16):
    a=np.asarray(img.convert('RGB')).astype(float); H,W=a.shape[:2]; best=np.zeros((H,W)); 
    F=[np.fft.rfft2(a[:,:,i]) for i in range(3)]; F2=[np.fft.rfft2(a[:,:,i]**2) for i in range(3)]
    R=L//2+12; yy,xx=np.mgrid[-R:R+1,-R:R+1]
    for q in range(n):
        t=math.pi*q/n; u=xx*math.cos(t)+yy*math.sin(t); v=-xx*math.sin(t)+yy*math.cos(t); al=abs(u)<=L/2
        ks=[(al&(abs(v)<=2.5)),(al&(v>=6)&(v<=11)),(al&(v<=-6)&(v>=-11))]; ks=[k/k.sum() for k in ks]
        m=[[conv(f,k,(H,W)) for f in F] for k in ks]; s2=[[conv(f,k,(H,W)) for f in F2] for k in ks]
        mn=None
        for side in (1,2):
            num=sum((m[0][i]-m[side][i])**2 for i in range(3)); var=sum((s2[0][i]-m[0][i]**2)+(s2[side][i]-m[side][i]**2) for i in range(3))
            z=np.sqrt(num/np.maximum(var,30)); mn=z if mn is None else np.minimum(mn,z)
        dot=sum((m[0][i]-m[1][i])*(m[0][i]-m[2][i]) for i in range(3)); mn[dot<=0]=0
        best=np.maximum(best,mn)
    return best
def trace(S,p,q,g=0.02):
    import heapq; H,W=S.shape; c=1/(g+S); d={p:0}; pr={}; h=[(0,p)]
    while h:
        dd,u=heapq.heappop(h)
        if u==q: break
        if dd>d[u]: continue
        for a,b,l in((1,0,1),(-1,0,1),(0,1,1),(0,-1,1),(1,1,1.414),(1,-1,1.414),(-1,1,1.414),(-1,-1,1.414)):
            v=(u[0]+a,u[1]+b)
            if 0<=v[0]<H and 0<=v[1]<W:
                nd=dd+l*c[v]
                if nd<d.get(v,1e18): d[v]=nd; pr[v]=u; heapq.heappush(h,(nd,v))
    o=[q]
    while o[-1]!=p: o.append(pr[o[-1]])
    return o[::-1]
