"""minimap pictures of an area as one image, 1 px = 1 yd: mosaic(client, map, (N0,N1,W0,W1)); read only"""
import sys,os; OUT=os.getcwd()
sys.path.insert(0,os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import numpy as np, road_probe as rp
from PIL import Image,ImageFilter
gn=rp.gn; O,T=rp.TOPO,rp.TILE
def mosaic(c,m,b):
    N0,N1,W0,W1=b; t=gn.maid_all(c.le(rp.pt.WDT[m])); H,W=int(N1-N0),int(W1-W0); M=Image.new('RGB',(W,H)); sz=set()
    for k,ids in t.items():
        n1,w1=O-k[0]*T,O-k[1]*T
        if n1<N0 or n1-T>N1 or w1<W0 or w1-T>W1: continue
        d=c.le(ids[7]) if ids[7] else None; r=rp.pt.blp_to_rgba(d) if d else None
        if not r: print('none',k); continue
        w,h,px=r; sz.add((w,h)); im=Image.frombytes('RGBA',(w,h),bytes(px)).convert('RGB'); x0,y0=round(W1-w1),round(N1-n1)
        M.paste(im.resize((round(W1-w1+T)-x0,round(N1-n1+T)-y0),Image.BICUBIC),(x0,y0))
    print(m,b,M.size,'tile px',sz); return M
