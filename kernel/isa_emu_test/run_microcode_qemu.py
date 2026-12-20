#!/usr/bin/env python3
"""run_microcode_qemu.py KERNEL VMLINUX -- the CPU microcode built into the kernel (kernel/microcode.sha256) is found and loaded early.

QEMU emulates (TCG) CPUs with the identity of real ones and without the hypervisor bit, which would switch the loader off. The gdb stub
stops the first CPU where the kernel writes the "load microcode" register (0x79 on Intel, 0xc0010020 on AMD); the test reads the
address it was given and compares the revision and CPU signature there with the file. QEMU ignores the write, as a CPU that refuses the
microcode would. Cases: an old BIOS (loads), a BIOS that is as new as the file, on AMD newer (must not load), a CPU with no file (must not load).
VMLINUX is the unstripped build of the same kernel (/build/out/vmlinux in the dessert-ksrc volume); needs nm and objdump.
Prints MICROCODE_QEMU_TEST_PASS."""
import concurrent.futures, os, pathlib, re, shlex, socket, struct, subprocess, sys, tempfile, time
repo = pathlib.Path(__file__).resolve().parents[2]
kernel, vmlinux = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
ucode = repo / 'kernel/microcode'

syms = {}
for l in subprocess.run(['nm', '-n', str(vmlinux)], check=True, capture_output=True, text=True).stdout.splitlines():
    f = l.split()
    if len(f) == 3 and f[1] in 'tT': syms[f[2]] = int(f[0], 16)
names = [n for n in syms if re.search('microcode|ucode', n) and not n.startswith('__pfx')]
wrmsr = set()
for n in names:
    d = subprocess.run(['objdump', '-d', '--no-show-raw-insn', f'--disassemble={n}', str(vmlinux)], check=True, capture_output=True, text=True).stdout
    wrmsr |= {int(m[1], 16) for m in re.finditer(r'^\s*([0-9a-f]{16}):\s+wrmsr', d, re.M)}
# start_kernel comes after the early loading on the first CPU.
end = syms['start_kernel']
assert wrmsr, 'no wrmsr in the microcode loader'

class Gdb:
    def __init__(self, path):
        for _ in range(200):
            try: self.s = socket.socket(socket.AF_UNIX); self.s.connect(path); break
            except OSError: time.sleep(0.1)
        self.s.settimeout(150); self.b = b''
    def send(self, p):
        self.s.sendall(b'$' + p + b'#%02x' % (sum(p) & 255))
    def recv(self):
        while True:
            m = re.search(rb'\$([^#]*)#..', self.b, re.S)
            if m: self.b = self.b[m.end():]; self.s.sendall(b'+'); return m[1]
            d = self.s.recv(65536)
            if not d: raise EOFError
            self.b += d
    def cmd(self, p):
        self.send(p); return self.recv()
    def regs(self):
        r = self.cmd(b'g'); r = re.sub(rb'x', b'0', r)
        return struct.unpack('<17Q', bytes.fromhex(r[:17 * 16].decode()))
    def mem(self, a, n):
        r = self.cmd(b'm%x,%x' % (a, n)); assert not r.startswith(b'E'), (hex(a), r); return bytes.fromhex(r.decode())

def run(cpu):
    """The (msr, address, first 4 KB) given to the first load instruction, or None when early loading ended without one."""
    with tempfile.TemporaryDirectory() as tmp:
        t = pathlib.Path(tmp); os.chmod(t, 0o777); (t / 'kernel').write_bytes(kernel.read_bytes())
        q = subprocess.Popen(shlex.split(os.environ.get('QEMU', '')) + ['qemu-system-x86_64', '-machine', 'pc,accel=tcg', '-cpu', cpu, '-m', '512',
            '-display', 'none', '-no-reboot', '-S', '-gdb', f'unix:{t}/gdb,server=on,wait=off', '-kernel', str(t / 'kernel'), '-append', 'nokaslr'],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            g = Gdb(str(t / 'gdb'))
            for a in wrmsr | {end}: assert g.cmd(b'Z1,%x,1' % a) == b'OK'
            while True:
                stop = g.cmd(b'c'); assert stop[:1] in b'TS', stop
                r = g.regs(); rip = r[16]
                if rip == end: return None
                if r[2] & 0xffffffff in (0x79, 0xc0010020):
                    return r[2] & 0xffffffff, (r[3] << 32 | r[0] & 0xffffffff), g.mem((r[3] << 32 | r[0] & 0xffffffff) - (48 if r[2] & 0xffffffff == 0x79 else 0), 64)
                assert g.cmd(b'z1,%x,1' % rip) == b'OK'; g.cmd(b's'); assert g.cmd(b'Z1,%x,1' % rip) == b'OK'
        finally:
            q.kill(); q.wait()

def intel_revs(name):
    """(signature, platform mask, revision) of every microcode in the file"""
    d = (ucode / 'intel-ucode' / name).read_bytes(); o = 0; out = []
    while o < len(d):
        _, rev, _, sig, _, _, pf, _, total = struct.unpack_from('<9I', d, o); out.append((sig, pf, rev)); o += total or 2048
    return out

fails = 0
def check(ok, what):
    global fails
    print(('ok   ' if ok else 'FAIL ') + what, flush=True); fails += not ok

I = 'Skylake-Client,vendor=GenuineIntel,-hypervisor,family=6,model={m},stepping={s},ucode-rev={r}'
A = 'EPYC,vendor=AuthenticAMD,-hypervisor,family={f},model={m},stepping={s},ucode-rev={r}'
cases = []   # label, QEMU CPU, (register, revision, signature) or None: nothing may be loaded
# QEMU's platform ID is 0, so only files whose microcode is for platform 0 (mask bit 0) can be loaded here.
for name, label in (('06-97-02', 'Alder Lake-S'), ('06-be-00', 'Alder Lake-N'), ('06-7a-01', 'Gemini Lake'), ('06-9c-00', 'Jasper Lake')):
    f, m, st = (int(x, 16) for x in name.split('-'))
    sig = (m >> 4) << 16 | f << 8 | (m & 15) << 4 | st
    want = max(rev for g, pf, rev in intel_revs(name) if g == sig and pf & 1)
    cases.append((f'{label} {name}, old BIOS: microcode {want:#x} loaded', I.format(m=m, s=st, r='0x100000000'), (0x79, want, sig)))
    if name == '06-97-02': cases.append((f'{label}, BIOS already at {want:#x}: left alone', I.format(m=m, s=st, r=hex(want << 32)), None))
cases.append(('Haswell (no file): left alone', I.format(m=0x3c, s=3, r='0x100000000'), None))
for f, m, st, base, want, label in ((0x17, 0x60, 1, 0x8600100, 0x860010d, 'Ryzen 4000U'), (0x19, 0x50, 0, 0xa500001, 0xa500012, 'Ryzen 5000U'),
                                    (0x19, 0x44, 1, 0xa404001, 0xa404108, 'Ryzen 6000/7035')):
    cases.append((f'{label}, old BIOS: microcode {want:#x} loaded', A.format(f=f, m=m, s=st, r=hex(base)), (0xc0010020, want, None)))
    # AMD: the same revision is loaded again on purpose (the second thread of a core may need it), only a newer BIOS is left alone.
    if m == 0x60: cases.append((f'{label}, BIOS newer than {want:#x}: left alone', A.format(f=f, m=m, s=st, r=hex(want + 1)), None))

def one(case):
    try: got = run(case[1])
    except Exception as e: return f'{type(e).__name__}: {e}'
    if got is None: return None
    msr, _, hdr = got; w = struct.unpack_from('<4I', hdr)
    return (msr, w[1], w[3] if msr == 0x79 else None)
with concurrent.futures.ThreadPoolExecutor(3) as pool:
    for case, got in zip(cases, pool.map(one, cases)): check(got == case[2], f'{case[0]}' + ('' if got == case[2] else f' (got {got})'))
if fails: raise SystemExit(f'{fails} failed')
print('MICROCODE_QEMU_TEST_PASS')
