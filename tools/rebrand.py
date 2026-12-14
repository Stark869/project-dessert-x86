import os, re, subprocess, sys
if sys.argv[1] != '-': os.chdir(sys.argv[1])    # '-' = filter stdin (lab patches)
NEW_REPO = 'https://github.com/Stark869/project-dessert-x86'
DOMAIN = 'TODO-DOMAIN'          # main domain not chosen yet: fill in later
# Same keys as the lab updates: their file names stay, so the scripts find them.
KEEP = [r'gbos86-(?:sysupdate|google-ota|report)-key']
rules = [
    (r'gbos86\.com', DOMAIN),
    (r'https://github\.com/linuxkid473/gbos-x86', NEW_REPO),
    (r'(?i)Stark869/gbos86-lab', 'Stark869/project-dessert-x86'),
    (r'gbos86-lab', 'project-dessert-x86'),
    (r'(?i)gbos-x86', 'project-dessert-x86'),
    (r'GBOS-', 'DSRT-'),                                   # fingerprint names: 5 chars
    (r'gbos soft gatekeeper', 'dsrt soft gatekeeper'),     # uint8_t[32] keys: same length
    (r'(?<=[-_/A-Za-z0-9])gbOS86|gbOS86(?=[-_/A-Za-z0-9]|\.[A-Za-z0-9])', 'Dessert86'),
    (r'gbOS86', 'Project Dessert x86'),
    (r'GBOS86', 'DESSERT86'),
    (r'Gbos86|GbOS86', 'Dessert86'),
    (r'gbos86', 'dessert86'),
    (r'gbOS', 'Dessert'),
    (r'GBOS', 'DESSERT'),
    (r'Gbos|GbOS', 'Dessert'),
    (r'(?i)gbos', 'dessert'),
]
rules = [(re.compile(a), b) for a, b in rules]
keep = re.compile('|'.join(KEEP))

def mangled(s):
    # Itanium C++ names carry each identifier's length (_ZTVN9libcamera18GbosIpu6CameraDataE): rename the
    # identifier and fix its length, or the name no longer matches the symbol in the rebuilt library.
    out, i = [], 0
    for m in re.finditer(r'(?<=[A-Za-z_])\d+(?=[A-Za-z_])', s):
        if m.start() < i:
            continue
        n = int(m.group(0))
        ident = s[m.end():m.end() + n]
        if len(ident) == n and re.fullmatch(r'\w+', ident) and re.search(r'(?i)gbos', ident):
            new = rename(ident)
            out.append(s[i:m.start()] + str(len(new)) + new)
            i = m.end() + n
    return ''.join(out) + s[i:]

def rename(s):
    for r, n in rules:
        s = r.sub(n, s)
    return s

def tr(s):
    s = mangled(s)
    held = []
    def hold(m):
        held.append(m.group(0)); return '\0%d\0' % (len(held) - 1)
    s = keep.sub(hold, s)                     # park kept names, rename the rest
    for r, n in rules:
        s = r.sub(n, s)
    return re.sub('\0(\\d+)\0', lambda m: held[int(m.group(1))], s)

if sys.argv[1] == '-':                    # rename a patch: rebrand.py - < lab.patch
    sys.stdout.write(tr(sys.stdin.read())); sys.exit()

files = [f for f in subprocess.run(['git', 'ls-files', '-z'], capture_output=True,
         check=True).stdout.decode().split('\0') if f]
changed, binaries = 0, []
for f in files:
    if os.path.islink(f) or not os.path.isfile(f):
        continue
    b = open(f, 'rb').read()
    try:
        if b'\0' in b: raise UnicodeDecodeError('x', b'', 0, 1, 'binary')
        s = b.decode('utf-8')
    except UnicodeDecodeError:
        if re.search(rb'(?i)gbos', b): binaries.append(f)
        continue
    t = tr(s)
    if f == 'website/app.py':                 # seeded admin user name: no spaces
        t = t.replace("'Project Dessert x86'", "'Dessert86'")
    if t != s:
        open(f, 'w', encoding='utf-8', newline='').write(t); changed += 1

renamed = 0
for f in sorted(files, key=lambda p: -p.count('/')):   # deepest first
    nf = tr(f)
    if nf != f and os.path.lexists(f):
        os.makedirs(os.path.dirname(nf) or '.', exist_ok=True)
        subprocess.run(['git', 'mv', f, nf], check=True); renamed += 1
for d, _, _ in sorted(os.walk('.', topdown=False), key=lambda x: -len(x[0])):
    if not d.startswith('./.git'):
        try: os.rmdir(d)
        except OSError: pass

open(os.environ.get('BINLIST', 'stale-bins.txt'), 'w').write(
    '\n'.join(tr(b) for b in binaries) + '\n')
print('text files changed:', changed, '| paths renamed:', renamed,
      '| binaries to rebuild:', len(binaries))
