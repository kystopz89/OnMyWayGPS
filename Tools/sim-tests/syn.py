import os,lupa.lua51 as L,re
lua=L.LuaRuntime(); R=os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))),".")
chk=lua.eval('function(p) local f,e=loadfile(p) return e end')
dump=lua.eval('''function(p) local f=loadfile(p) local s=string.dump(f) return (s:gsub(".",function(c) return string.format("%02x",c:byte()) end)) end''')
import struct
def globs(b):
    # walk Lua 5.1 bytecode: collect GETGLOBAL(5)/SETGLOBAL(7)
    pos=[12]; out=set()
    isz,ssz,insz,nsz=b[7],b[8],b[9],b[10]
    def i(): v=int.from_bytes(b[pos[0]:pos[0]+isz],'little'); pos[0]+=isz; return v
    def st():
        n=int.from_bytes(b[pos[0]:pos[0]+ssz],'little'); pos[0]+=ssz; v=b[pos[0]:pos[0]+n-1] if n else b''; pos[0]+=n; return v.decode('latin1')
    def fn():
        st(); i(); i(); pos[0]+=4
        n=i(); code=[int.from_bytes(b[pos[0]+k*4:pos[0]+k*4+4],'little') for k in range(n)]; pos[0]+=n*4
        ks=[]
        for _ in range(i()):
            t=b[pos[0]]; pos[0]+=1
            if t==0: ks.append(None)
            elif t==1: ks.append(b[pos[0]]); pos[0]+=1
            elif t==3: ks.append(0); pos[0]+=8
            else: ks.append(st())
        for c in code:
            if c&63 in(5,7): out.add(('SET ' if c&63==7 else 'get ')+ks[c>>14])
        for _ in range(i()): fn()
        n=i(); pos[0]+=n*isz
        for _ in range(i()): st(); i(); i()
        for _ in range(i()): st()
    fn(); return out
base=os.environ["OLD"]  # a copy of the add-on before the change
new,old=set(),set(); n=0
for root,tgt in((R,new),(base,old)):
    for d,_,fs in os.walk(root):
        for f in fs:
            if f.endswith('.lua'):
                p=os.path.join(d,f); e=chk(p)
                if e: print('SYNTAX',e); continue
                if root==R: n+=1
                if not d.endswith('Data'): tgt|=globs(bytes.fromhex(dump(p)))
print(n,'files ok; new globals:',sorted(new-old),'gone:',sorted(old-new))
