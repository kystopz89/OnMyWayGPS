# step 1: the road textures of both continents at 1 yd, from the client (read only) -> truth<c>.npz in the current folder (30 s)
import sys,os,math,time
OUT=os.getcwd()  # (gen_walkgrid changes the folder)
sys.path.insert(0,os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","..","roads","walkgrid"))
import numpy as np
def work(a):
    global S
    try: S
    except NameError:
        import gen_world as gw
        S={}
        S['gw']=gw; S['c']=gw.g.pt.open_client(gw.g.pt.DEFAULT_WOW,None); S['names']=gw.rp.gn.load_names(); S['rules']=gw.rp.gn.road_rules()
    cid,t,ids=a; gw=S['gw']; T=gw.g.TILE; O=gw.g.TOPO
    box=(O-(t[0]+1)*T,O-t[0]*T,O-(t[1]+1)*T,O-t[1]*T)
    n=int(math.ceil(T)); 
    w,(h,ww)=gw.rp.tex_weights(S['c'],{t:ids},box,1.0)
    m=np.zeros((h,ww),np.float32)
    for f,A in w.items():
        if gw.rp.gn.is_road(S['names'].get(f,""),S['rules']): m=np.maximum(m,A)
    return t,(m*255).astype(np.uint8) if m.any() else None
if __name__=="__main__":
    import gen_world as gw
    from multiprocessing import Pool
    for cid in (0,1):
        t0=time.time(); c=gw.g.pt.open_client(gw.g.pt.DEFAULT_WOW,None); tiles,box=gw.continent_box(c,cid)
        N0,N1,W0,W1=box; M=np.zeros((int(N1-N0)+2,int(W1-W0)+2),np.uint8); O,T=gw.g.TOPO,gw.g.TILE
        with Pool(8) as p:
            for t,m in p.imap_unordered(work,[(cid,t,i) for t,i in tiles.items()]):
                if m is None: continue
                r=int(round(N1-(O-t[0]*T))); k=int(round(W1-(O-t[1]*T))); M[r:r+m.shape[0],k:k+m.shape[1]]=np.maximum(M[r:r+m.shape[0],k:k+m.shape[1]],m)
        np.savez_compressed(os.path.join(OUT,"truth%d.npz"%cid),M=M,N1=N1,W1=W1); print(cid,len(tiles),(M>=102).sum(),time.time()-t0,flush=True)
