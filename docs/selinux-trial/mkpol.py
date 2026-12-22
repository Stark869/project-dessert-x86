"""all.json (denials) -> dessert.cil. Own scripts' domains permissive; what apps and prefetch are denied stays denied."""
import json,re,sys
al=json.load(open(sys.argv[1])); skip={'shell','kernel','prefetch','untrusted_app','untrusted_app_all'}
src=open('pol/plat_sepolicy.cil').read()+open('pol/vendor_sepolicy.cil').read()+open('pol/system_ext_sepolicy.cil').read()+open('pol/product_sepolicy.cil').read()
types=set(re.findall(r'^\(type (\w+)\)',src,re.M)); out=['(typepermissive shell)','(typepermissive kernel)','(allow domain vfat (file (read open getattr map execute)))','(allow domain vfat (dir (search getattr read open)))','(allow ueventd tmpfs (chr_file (getattr setattr relabelfrom)))','(allow ueventd tmpfs (blk_file (getattr setattr relabelfrom)))','(allow init tmpfs (chr_file (getattr setattr relabelfrom)))','(allow init tmpfs (blk_file (getattr setattr relabelfrom)))','(allow ueventd unlabeled (dir (search)))','(allow init dev_type (chr_file (relabelto)))','(allow init dev_type (blk_file (relabelto)))','(allow init dev_type (dir (relabelto)))','(allow init tmpfs (dir (relabelfrom)))','(allow ueventd dev_type (chr_file (relabelto)))']
import collections; g=collections.defaultdict(set)
for s,t,k,v in al:
    if s in skip or t=='vfat' and k=='file' and False: continue
    g[(s,t,k)]|=set().union(*v.values())
miss=set()
fx=lambda x:x if x in types else next((x+'_'+str(n) for n in range(30,60) if x+'_'+str(n) in types),None)
for (s,t,k),q in sorted(g.items()):
    a,b=fx(s),fx(t)
    if not a or not b: miss.add((s,t)); continue
    F=k.endswith('file') and k not in('sock_file','fifo_file')
    if F and 'read' in q: q|={'open','getattr'}|({'map'} if k=='file' else {'ioctl'})
    if F and 'write' in q: q|={'open','getattr','append'}
    if k=='dir' and ('read' in q or 'search' in q): q|={'open','read','search','getattr'}
    out.append('(allow %s %s (%s (%s)))'%(a,'self' if s==t else b,k,' '.join(sorted(q))))
open('pol/dessert.cil','w').write('\n'.join(out)+'\n'); print(len(out),'rules; unknown',sorted(miss)[:20])
