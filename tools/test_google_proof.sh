#!/bin/sh
# Tests of the Google OTA proof check (docs/google-direct-update-study.md, phase 1): usb/sysupdate.sh google-proof (root, busybox)
# and the app's core/GoogleProof.java must accept and refuse the same files and read the same partitions.
# Fixtures: payload metadata made here and signed with throwaway keys (RSA-2048 e=3 like Google's, RSA-4096 e=65537), then broken in
# every way that matters. When Google's real delta is on this PC (build/ota/pkg-*.zip of the main checkout, never in git), its proof
# is checked against usb/google-ota.pub too, and the signed system hash against lapis/parts/system_a.img when that is the same build.
#   sh tools/test_google_proof.sh        BUSYBOX=/path/busybox (default: the main checkout's kernel/out/busybox)  -> GOOGLE_PROOF_TEST_PASS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MAIN=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)/.." && pwd)
BB=${BUSYBOX:-$MAIN/kernel/out/busybox}
[ -x "$BB" ] || BB=$(command -v busybox || true)
[ -n "$BB" ] && [ -x "$BB" ] || { echo "no busybox: set BUSYBOX=" >&2; exit 1; }
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
for c in javac java python3 openssl; do command -v $c >/dev/null || { echo "needs $c" >&2; exit 1; }; done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
FAILS=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }

openssl genrsa -3 -out "$T/k3.pem" 2048 2>/dev/null && openssl genrsa -out "$T/k65537.pem" 4096 2>/dev/null && openssl genrsa -3 -out "$T/other.pem" 2048 2>/dev/null \
  || { echo "openssl genrsa failed" >&2; exit 1; }
pub() { # KEY.pem OUT
  _m=$(openssl rsa -in "$1" -noout -modulus 2>/dev/null | sed 's/^Modulus=//'); _e=$(openssl rsa -in "$1" -noout -text 2>/dev/null | sed -n 's/^publicExponent: \([0-9]*\) .*/\1/p')
  printf 'gbos86-google-ota-key 1\nrsa %d %s %s\n# test key\n' $(( ${#_m} * 4 )) "$_e" "$_m" > "$2"
}
pub "$T/k3.pem" "$T/k3.pub"; pub "$T/k65537.pem" "$T/k65537.pub"

# cases: T/cases/NAME.bin + NAME.key (which .pub) + NAME.want ("ok" + the parts lines, or "refuse")
python3 -I - "$T" <<'PY' || { echo "fixtures failed" >&2; exit 1; }
import hashlib, os, struct, subprocess, sys
T = sys.argv[1]; C = os.path.join(T, 'cases'); os.makedirs(C)
def varint(v):
    o = b''
    while True:
        c = v & 127; v >>= 7
        if v: o += bytes([c | 128])
        else: return o + bytes([c])
def fld(n, wt, v):
    t = varint(n << 3 | wt)
    if wt == 0: return t + varint(v)
    if wt == 2: return t + varint(len(v)) + v
    if wt == 5: return t + struct.pack('<I', v)
def info(size, h): return fld(1, 0, size) + fld(2, 2, h)
def part(name, new, old=None, ops=3):
    b = fld(1, 2, name.encode())
    if old: b += fld(6, 2, info(*old))
    b += fld(7, 2, info(*new))
    for i in range(ops):  # operations (field 8) the check must skip
        b += fld(8, 2, fld(1, 0, 4) + fld(2, 0, i * 4096) + fld(3, 0, 4096) + fld(8, 2, os.urandom(32)))
    return b
H = lambda s: hashlib.sha256(s.encode()).digest()
PARTS = [('system', (1137463296, H('sys-new')), (1136693248, H('sys-old'))), ('vendor', (473870336, H('ven-new')), (475643904, H('ven-old'))),
         ('boot', (67108864, H('boot-new')), None)]
def manifest(parts=PARTS, bs=4096, mt=1796059079, extra=b''):
    m = fld(3, 0, bs) + fld(4, 0, 119562738) + fld(5, 0, 523)
    for n, new, old in parts: m += fld(13, 2, part(n, new, old))
    return m + fld(12, 0, 9) + fld(14, 0, mt) + extra
def sign(key, data):
    return subprocess.run(['openssl', 'dgst', '-sha256', '-sign', key], input=data, capture_output=True, check=True).stdout
def sigmsg(sigs):  # [(data, unpadded or None)]
    out = b''
    for d, u in sigs:
        s = fld(1, 0, 2) + fld(2, 2, d)
        if u is not None: s += fld(3, 5, u)
        out += fld(1, 2, s)
    return out
def proof(man, sigf, version=2, magic=b'CrAU'):
    hdr = magic + struct.pack('>QQ', version, len(man))
    sig = sigf(hdr + struct.pack('>I', 0)[:0], hdr, man)
    hdr = hdr + struct.pack('>I', len(sig))
    return hdr + man + sig
def write(name, data, key, want):
    open(os.path.join(C, name + '.bin'), 'wb').write(data)
    open(os.path.join(C, name + '.key'), 'w').write(key)
    open(os.path.join(C, name + '.want'), 'w').write(want)
def lines(parts=PARTS):
    o = ''
    for n, new, old in parts:
        o += '%s %d %s %s\n' % (n, new[0], new[1].hex(), ('%d %s' % (old[0], old[1].hex())) if old else '- -')
    return o
k3, k4, ko = (os.path.join(T, k) for k in ('k3.pem', 'k65537.pem', 'other.pem'))
# the header's signature-size field is part of what is signed, so build it in two steps
def build(man, key, mode='plain', version=2, magic=b'CrAU', extra_sig=None):
    def sigs_for(sigdata):
        return sigdata
    # size of the Signatures message is known before signing: data lengths are fixed per key
    klen = 512 if key == k4 else 256
    dummy = [(b'\0' * (512 if mode == 'padded' else klen), klen if mode in ('padded', 'unpadded') else None)]
    if extra_sig: dummy = [(b'\0' * klen, None)] + dummy
    ssz = len(sigmsg(dummy))
    hdr = magic + struct.pack('>QQI', version, len(man), ssz)
    s = sign(key, hdr + man)
    d = s + (os.urandom(256) if mode == 'padded' else b'')
    lst = [(d, klen if mode in ('padded', 'unpadded') else None)]
    if extra_sig: lst = [(extra_sig(klen), None)] + lst
    sm = sigmsg(lst); assert len(sm) == ssz
    return hdr + man + sm
M = manifest()
OK = 'ok\n' + lines()
write('good_e3', build(M, k3), 'k3', OK)
write('good_e65537_4096', build(M, k4), 'k65537', OK)
write('good_padded_like_google', build(M, k3, 'padded'), 'k3', OK)
write('good_second_signature', build(M, k3, extra_sig=lambda n: b'\x01' * n), 'k3', OK)
write('wrong_key', build(M, ko), 'k3', 'refuse\n')
g = bytearray(build(M, k3)); g[200] ^= 1; write('manifest_changed', bytes(g), 'k3', 'refuse\n')
g = bytearray(build(M, k3)); g[-5] ^= 1; write('signature_changed', bytes(g), 'k3', 'refuse\n')
g = bytearray(build(M, k3)); g[23] ^= 1; write('header_sig_size_changed', bytes(g), 'k3', 'refuse\n')
write('cut_off', build(M, k3)[:-1], 'k3', 'refuse\n')
write('one_byte_more', build(M, k3) + b'\0', 'k3', 'refuse\n')
write('version_3', build(M, k3, version=3), 'k3', 'refuse\n')
write('bad_magic', build(M, k3, magic=b'CrAV'), 'k3', 'refuse\n')
write('e3_key_e65537_sig', build(M, k3), 'k65537', 'refuse\n')
write('dup_partition', build(manifest(PARTS + [PARTS[0]]), k3), 'k3', 'refuse\n')
write('bad_name', build(manifest([('Sys/../x', PARTS[0][1], None)]), k3), 'k3', 'refuse\n')
write('short_hash', build(manifest([('system', (5, b'\1' * 31), None)]), k3), 'k3', 'refuse\n')
write('no_partitions', build(manifest([]), k3), 'k3', 'refuse\n')
write('no_max_timestamp', build(manifest().replace(fld(14, 0, 1796059079), b''), k3), 'k3', 'refuse\n')
write('unknown_fields_skipped', build(manifest(extra=fld(99, 2, b'x' * 70000) + fld(98, 5, 7) + fld(97, 1 if False else 0, 1 << 40)), k3), 'k3', OK)
PY

# Google's real delta, when it is on this PC: its proof, cut out at the offset ota-property-files names
REAL=$(ls "$MAIN"/build/ota/pkg-*.zip 2>/dev/null | head -n 1)
if [ -n "$REAL" ]; then
  python3 -I - "$REAL" "$T/cases" <<'PY' && cp "$ROOT/usb/google-ota.pub" "$T/google.pub"
import re, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
meta = z.read('META-INF/com/android/metadata').decode()
off, size = map(int, re.search(r'payload_metadata\.bin:(\d+):(\d+)', meta).group(1, 2))
f = open(sys.argv[1], 'rb'); f.seek(off)
open(sys.argv[2] + '/google_real.bin', 'wb').write(f.read(size))
open(sys.argv[2] + '/google_real.key', 'w').write('google')
open(sys.argv[2] + '/google_real.want', 'w').write('ok-any\n')
print('real proof: %s (%d bytes at %d), %s' % (sys.argv[1].rsplit('/', 1)[1], size, off, re.search(r'post-build=(.*)', meta).group(1)))
PY
else
  echo "skip Google's real delta (no build/ota/pkg-*.zip here)"
fi

mkdir -p "$T/cls"
javac -encoding UTF-8 --release 8 -Xlint:-options -d "$T/cls" "$ROOT"/updater-app/src/org/dessert86/updater/core/*.java \
  "$ROOT/updater-app/test/org/dessert86/updater/core/GoogleProofTest.java" || { echo "javac failed"; exit 1; }

for b in "$T"/cases/*.bin; do
  n=$(basename "$b" .bin); k=$(cat "$T/cases/$n.key"); want=$(head -n 1 "$T/cases/$n.want")
  SU_BB=$BB "$BB" sh "$ROOT/usb/sysupdate.sh" google-proof "$b" --pub "$T/$k.pub" --out "$T/o-$n" > "$T/sh-$n" 2>&1; rs=$?
  java -cp "$T/cls" org.dessert86.updater.core.GoogleProofTest "$b" "$T/$k.pub" > "$T/j-$n" 2>&1; rj=$?
  shparts=$(tail -n +2 "$T/sh-$n"); jparts=$(tail -n +2 "$T/j-$n")
  case $want in
    ok) wp=$(tail -n +2 "$T/cases/$n.want")
        if [ $rs = 0 ] && [ $rj = 0 ] && [ "$shparts" = "$wp" ] && [ "$jparts" = "$wp" ]; then ok "$n: accepted, same partitions (shell, Java)"
        else bad "$n: shell rc=$rs, java rc=$rj: $(head -n 1 "$T/sh-$n") / $(head -n 1 "$T/j-$n")"; fi;;
    ok-any)
        if [ $rs = 0 ] && [ $rj = 0 ] && [ "$shparts" = "$jparts" ] && [ "$(sed -n 1p "$T/sh-$n" | cut -d, -f1)" = "$(sed -n 1p "$T/j-$n" | cut -d, -f1)" ]; then
          ok "$n: Google's signature good, $(echo "$shparts" | wc -l) partitions, shell and Java agree ($(head -n 1 "$T/sh-$n"))"
          s=$(echo "$shparts" | awk '$1 == "system" { print $3 }'); img=$MAIN/lapis/parts/system_a.img
          if [ -f "$img" ] && [ "$(stat -c %s "$img")" = "$(echo "$shparts" | awk '$1 == "system" { print $2 }')" ]; then
            [ "$(sha256sum "$img" | cut -c1-64)" = "$s" ] && ok "$n: Google's signed system hash = lapis/parts/system_a.img" || bad "$n: lapis/parts/system_a.img is not the signed system"
          fi
        else bad "$n: shell rc=$rs, java rc=$rj: $(head -n 1 "$T/sh-$n") / $(head -n 1 "$T/j-$n")"; fi;;
    refuse)
        if [ $rs != 0 ] && [ $rj != 0 ]; then ok "$n: refused by both ($(tail -n 1 "$T/sh-$n" | sed 's/^sysupdate: ERROR: //') / $(head -n 1 "$T/j-$n"))"
        else bad "$n: shell rc=$rs, java rc=$rj (both must refuse)"; fi;;
  esac
done
[ -f "$ROOT/usb/google-ota.pub" ] && grep -qx 'gbos86-google-ota-key 1' "$ROOT/usb/google-ota.pub" && ok "usb/google-ota.pub present" || bad "usb/google-ota.pub missing"
grep -q 'google-ota.pub' "$ROOT/usb/install.sh" && ok "install.sh carries google-ota.pub" || bad "install.sh does not carry google-ota.pub"
[ $FAILS = 0 ] && echo GOOGLE_PROOF_TEST_PASS || { echo "$FAILS FAILED"; exit 1; }
