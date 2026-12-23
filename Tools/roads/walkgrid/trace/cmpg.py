"""py cmpg.py old.lua new.lua: what changed between two WalkGrid files (road cells, floors)"""
import sys,dec,numpy as np
A,B=[dec.load(p) for p in sys.argv[1:3]]
print('head same',A['head']==B['head'],len(A['c']),len(B['c']))
ks=set(A['c'])|set(B['c']); d=[k for k in ks if A['c'].get(k)!=B['c'].get(k)]; d2=[k for k in ks if (A['c'].get(k) or (0,0))[:2]!=(B['c'].get(k) or (0,0))[:2]]
print('clusters differ',len(d),'cells differ',len(d2))
ra,na=dec.road(A); rb,nb=dec.road(B); q=ra!=rb; m=na!=nb
print('road cells',ra.sum(),rb.sum(),'changed road',q.sum(),'changed floors',m.sum())
for nm,z in (('road',q),('floors',m)):
    r,c=np.nonzero(z)
    if len(r): print(nm,'x',A['N1']-r.max()*4,A['N1']-r.min()*4,'y',A['W1']-c.max()*4,A['W1']-c.min()*4); 
    import collections; print(collections.Counter(((int(A['N1']-a*4)//300*300,int(A['W1']-b*4)//300*300) for a,b in zip(r,c))).most_common(12))
