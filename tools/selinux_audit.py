"""selinux_audit.py POLICY STOCK DIR...: refusals logged by laptops (opened reports, build/reports/open) that POLICY would really block.
POLICY: Google's policy compiled with usb/selinux_enforce.cil; STOCK: Google's precompiled_sepolicy. Needs python3-setools (docker image
dessert-setools). Permissive domains are left out. Run it before shipping rules: the emulator has no Wi-Fi, camera or real GPU."""
import re,sys,os,collections,gzip,setools
P=setools.SELinuxPolicy(sys.argv[1]); S=setools.SELinuxPolicy(sys.argv[2])
rx=re.compile(r'avc: +denied +\{ ([^}]*)\} for (.*?)scontext=u:\w+:(\w+):\S+ tcontext=u:\w+:(\w+):\S* tclass=(\w+)(?: permissive=(\d))?')
seen=collections.defaultdict(lambda:[set(),0,'']); files=0
for root in sys.argv[3:]:
    for d,_,fs in os.walk(root):
        for f in fs:
            p=os.path.join(d,f)
            try: b=(gzip.open if f.endswith('.gz') else open)(p,'rb').read()
            except OSError: continue
            if b'avc:' not in b: continue
            files+=1; lap=(re.search(r'dessert86-(?:report-)?([0-9a-f]{4})',p) or ['','-'])[1]
            for m in rx.finditer(b.decode('utf8','replace')):
                for perm in m[1].split():
                    e=seen[(m[3],m[4],m[5],perm)]; e[0].add(lap); e[1]+=1; e[2]=e[2] or re.sub(r'\s+',' ',m[2])[:140]
def index(pol):
    at=collections.defaultdict(set); r=collections.defaultdict(set)
    for a in pol.typeattributes():
        for x in a.expand(): at[str(x)].add(str(a))
    for x in pol.terules():
        if x.ruletype==setools.TERuletype.allow: r[str(x.source),str(x.target),str(x.tclass)]|={str(y) for y in x.perms}
    return at,r
IX={id(P):index(P),id(S):index(S)}
def allowed(pol,s,t,c,p,cache={}):
    k=(id(pol),s,t,c)
    if k not in cache:
        at,r=IX[id(pol)]; q=set()
        for a in at[s]|{s}:
            for b in at[t]|{t}: q|=r.get((a,b,c),set())
            if s==t: q|=r.get((a,'self',c),set())
        cache[k]=q
    return cache[k]
perm={str(t) for t in P.types() if t.ispermissive}
print(files,'files with denials;',len(seen),'distinct; permissive',sorted(perm))
out=collections.defaultdict(lambda:[set(),set(),0,'']); mls=[]
for (s,t,c,p),(laps,n,ex) in seen.items():
    if s in perm or s in('shell','su','ksu','magisk'): continue
    a=allowed(P,s,t,c,p)
    if p in a:
        if p in allowed(S,s,t,c,p): mls.append((s,t,c,p,sorted(laps),n,ex))
        continue
    o=out[(s,t,c)]; o[0].add(p); o[1]|=laps; o[2]+=n; o[3]=o[3] or ex
print('== still blocked',len(out))
for k,o in sorted(out.items(),key=lambda x:(-len(x[1][1]),x[0])): print(*k,'{%s}'%' '.join(sorted(o[0])),'laptops',','.join(sorted(o[1])),'n',o[2],'|',o[3])
print('== allowed by type but refused anyway (levels/ioctl/constraints)',len(mls))
for m in mls: print(*m)
