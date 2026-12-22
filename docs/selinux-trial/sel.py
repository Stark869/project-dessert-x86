"""Throwaway trial driver: boots the looper image; mode 'permissive', 'early' (blocking from init on) or 'late' (after boot)."""
import sys,os,time,socket,subprocess,re
R='/home/david/project-dessert-x86-selinux'; sys.path.insert(0,'/home/david/project-dessert-x86-fbe/tools')
import qemu_boot_test as q, qemu_encryption_test as t
q.W=R+'/build/run'; q.NAME='dessert-selinux'; os.makedirs(q.W,exist_ok=True)
SYM={l.split()[2]:int(l.split()[0],16) for l in open(R+'/build/System.map') if l.split()[2] in('selinux_state','dessert_permissive')}
class Gdb:
    def __init__(s,port=5699):
        s.s=socket.create_connection(('127.0.0.1',port),10); s.s.settimeout(10)
    def cmd(s,c,reply=True):
        s.s.sendall(b'$'+c.encode()+b'#%02x'%(sum(c.encode())&255))
        if not reply: return
        b=b''
        while not re.search(rb'\$([^#]*)#..',b): b+=s.s.recv(4096)
        s.s.sendall(b'+'); return re.search(rb'\$([^#]*)#..',b)[1].decode()
    def close(s): s.s.sendall(b'$D#44'); time.sleep(.3); s.s.close()
def poke(w):
    g=Gdb(); r={}
    for n,a in SYM.items(): r[n]=g.cmd('m%x,2'%a)
    for a,v in w: r['w%x'%a]=g.cmd('M%x,1:%s'%(a,v))
    for n,a in SYM.items(): r[n+"'"]=g.cmd('m%x,2'%a)
    g.close(); return r
class Guest(t.Guest):
    def __init__(self,disk,n,limit,mode):
        orig=q.run
        def run(cmd,**kw):
            if cmd[:2]==['docker','run']:
                cmd=list(cmd); i=cmd.index('dessert-qemu'); cmd[i:i]=['-p','127.0.0.1:5699:1234']
                cmd[cmd.index('-append')+1]+=' nokaslr'; cmd+=['-gdb','tcp:0.0.0.0:1234']
            r=orig(cmd,**kw)
            if cmd[:2]==['docker','run'] and mode=='early':
                for k in range(60):
                    time.sleep(.5)
                    try:
                        s=open(q.W+'/serial%d.log'%n,errors='replace').read()
                    except OSError: continue
                    if 'dessert-stage0' in s or 'Run /init' in s or 'Freeing unused kernel' in s: break
                print('poke',poke([(SYM['dessert_permissive'],'00')]),flush=True)
            return r
        q.run=run
        try: super().__init__(disk,n,limit)
        finally: q.run=orig
def disk(name='run.img'):
    d=q.W+'/'+name; src=sorted(R+'/build/img/'+f for f in os.listdir(R+'/build/img') if f.endswith('.img'))[-1]
    subprocess.run(['cp','--sparse=always',src,d],check=True)
    subprocess.run(['cp',R+'/build/tree/out/BOOTX64.EFI',q.W+'/'],check=True); return d
