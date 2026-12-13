#!/bin/sh
# Tests of the laptop's port check (usb/sysupdate.sh port-check, phase 1 of docs/google-direct-update-study.md): is a new Google build one
# where only hashes change, so it can be installed straight from Google?
#   sh tools/test_port_check.sh      BUSYBOX=/path/busybox (default: the main checkout's kernel/out/busybox)  -> PORT_CHECK_TEST_PASS
# Always: usb/port_anchors.txt names every path tools/port_build.py's anchors() checks (the two lists stay in step).
# With Google's builds on this PC (never in git): the trees of build/ota/e2e/new/super.img (17068098, the build usb/patched/MANIFEST is
# for) and build/ota/e2e/old/super.img (16833189), extracted once into build/port-check-trees/ (system, vendor, system_ext; ~2 GB each):
#   17068098 over a pretend older install: hash-only; 16833189 as the "new" build: stopped by the libcrypto originals and the fstab
#   Google changed (the real 16833189 -> 17068098 port needed phase 2); then copies of the 17068098 tree with one thing changed each.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MAIN=$(cd "$ROOT" && cd "$(git rev-parse --git-common-dir)/.." && pwd)
BB=${BUSYBOX:-$MAIN/kernel/out/busybox}
[ -x "$BB" ] || { echo "no busybox: set BUSYBOX=" >&2; exit 1; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
FAILS=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; FAILS=$((FAILS + 1)); }

# the anchor lists
python3 -I - "$ROOT" <<'PY' && ok "port_anchors.txt names every path of port_build.py anchors()" || bad "port_anchors.txt and port_build.py anchors() differ"
import re, sys
root = sys.argv[1]
src = open(root + '/tools/port_build.py').read()
a = src[src.index('def anchors(root):'):src.index('def isa_scan')]
want = set()
# not anchors: tuples of tree names, the GPU pins (sysupdate.sh reads them from hook.sh), gscd.rc (optional: INFO only)
for tree, rel in re.findall(r"'(system|vendor|system_ext)', '([^']+)'", a):
    if '*' not in rel and not rel.startswith('lib64/') and rel not in ('system', 'vendor', 'system_ext', 'etc/init/gscd.rc'):
        want.add('/%s/%s' % (tree, rel))
for svc in re.findall(r"for svc in \('([^']+)',\)", a):
    want.add('service:' + svc)
have = set()
for l in open(root + '/usb/port_anchors.txt'):
    if l.startswith('#') or not l.strip(): continue
    f = l.rstrip('\n').split('\t')
    have.add('service:' + f[1] if f[0] == 'service' else f[1])
missing = sorted(w for w in want if w not in have)
if missing:
    print('missing in usb/port_anchors.txt:', missing); sys.exit(1)
PY

PC() { SU_BB=$BB "$BB" sh "$ROOT/usb/sysupdate.sh" port-check "$@"; }
TR=$MAIN/build/port-check-trees
extract() { # NAME SUPER LAYOUT
  [ -f "$TR/$1/.done" ] && return 0
  [ -f "$2" ] && [ -f "$3" ] || return 1
  rm -rf "$TR/$1"; mkdir -p "$TR/$1"
  while read -r n s l; do
    case $n in system_a) d=$TR/$1;; vendor_a|system_ext_a) d=$TR/$1/${n%_a}; rm -rf "$d"; mkdir -p "$d";; *) continue;; esac
    docker run --rm --user "$(id -u):$(id -g)" -v "$(dirname "$2"):/s:ro" -v "$d:/o" dessert-erofs \
      fsck.erofs --offset=$((s * 512)) --extract=/o --overwrite --no-preserve -d0 "/s/$(basename "$2")" || return 1
  done < "$3"
  touch "$TR/$1/.done"
}
NEW=$MAIN/build/ota/e2e/new; OLD=$MAIN/build/ota/e2e/old
if ! extract 17068098 "$NEW/super.img" "$NEW/super.layout" || ! extract 16833189 "$OLD/super.img" "$OLD/super.layout"; then
  echo "skip the build checks (no build/ota/e2e/{new,old}/super.img here)"
  grep -q 'port_anchors.txt' "$ROOT/usb/install.sh" && ok "install.sh carries port_anchors.txt" || bad "install.sh does not carry port_anchors.txt"
[ $FAILS = 0 ] && echo PORT_CHECK_TEST_PASS || { echo "$FAILS FAILED"; exit 1; }
  exit 0
fi
N=$TR/17068098; O=$TR/16833189
grep -q '^ro.system.build.fingerprint=.*/17068098:' "$N/system/build.prop" && grep -q '/16833189:' "$O/system/build.prop" || { bad "extracted trees are not the expected builds"; exit 1; }
RUN="--running 17 CL3B.260622 1790000000"

# 1. the build usb/patched/MANIFEST was made for, over an older install: nothing to re-make
PC --tree "$N" --out "$T/a" $RUN > "$T/a.log" 2>&1; r=$?
if [ $r = 0 ] && grep -q '^port-check: hash-only' "$T/a.log" && ! grep -q '^STOP' "$T/a.log" && cmp -s "$T/a/MANIFEST" "$ROOT/usb/patched/MANIFEST"; then
  ok "17068098: hash-only, $(grep -c '^OK' "$T/a.log") checks OK, new MANIFEST = the shipped one"
else bad "17068098: rc=$r: $(grep -E '^STOP|^port-check' "$T/a.log" | head -5)"; cat "$T/a.log"; fi

# 2. 16833189 as the "new" build: the real port between the two changed only the MANIFEST's build line and the fstab Google edited
#    (errors=panic dropped; a person accepted it on the PC). Phase 1 stops on the watched fstab; every patch still fits.
PC --tree "$O" --out "$T/b" --running 17 CL3B.260622 1700000000 > "$T/b.log" 2>&1; r=$?
if [ $r = 3 ] && [ "$(grep -c '^STOP' "$T/b.log")" = 1 ] && grep -q '^STOP watch: Google changed vendor:etc/fstab.android-desktop' "$T/b.log" \
   && [ "$(grep -c '^OK patch: .* unchanged' "$T/b.log")" = 5 ]; then
  ok "16833189: needs a port, for one thing only: the watched fstab Google changed (all 5 patches still fit)"
else bad "16833189: rc=$r"; grep -E '^STOP|^port-check' "$T/b.log"; fi

# 3. one thing changed at a time, on a copy of the 17068098 tree (hard links; a changed file is replaced, never edited in place)
C=$TR/.work-$$; trap 'rm -rf "$T" "$C" "$C.old"' EXIT HUP INT TERM   # same file system as the trees (hard links)
case_tree() { rm -rf "$C"; cp -al "$N" "$C"; }
repl() { # FILE: replace FILE with a private copy (stdin)
  rm -f "$1"; cat > "$1"
}
expect() { # NAME RC GREP [args]
  _n=$1; _rc=$2; _g=$3; shift 3
  PC --tree "$C" --out "$T/o" "$@" > "$T/c.log" 2>&1; _r=$?
  if [ $_r = "$_rc" ] && grep -q -- "$_g" "$T/c.log"; then ok "$_n"; else bad "$_n: rc=$_r, wanted $_rc and '$_g'"; grep -E '^(STOP|WARN)|^port-check' "$T/c.log" | head -5; fi
}
case_tree; rm -f "$C/vendor/etc/init/android.hardware.gatekeeper-service.trusty.rc"
expect "a hidden service's rc renamed: stop" 3 '^STOP anchor gone: Trusty Gatekeeper rc' $RUN
case_tree; f=$C/vendor/etc/fstab.android-desktop; cat "$N/vendor/etc/fstab.android-desktop" | sed 's/voldmanaged=usb/voldmanaged=usbx/' | repl "$f"
expect "fstab changed (watched, and its voldmanaged=usb rule gone): stop" 3 '^STOP watch: Google changed vendor:etc/fstab.android-desktop' $RUN
case_tree; f=$C/system/lib64/libz.so; { cat "$N/system/lib64/libz.so"; printf x; } | repl "$f"
expect "libz.so changed: stop (its patch must be re-made)" 3 '^STOP patch: Google changed /new/system/lib64/libz.so' $RUN
case_tree; f=$C/system/etc/init/hw/init.rc; { cat "$N/system/etc/init/hw/init.rc"; echo '    wait_for_prop apexd.status activated'; } | repl "$f"
expect "init.rc has the apexd line twice: stop" 3 "^STOP anchor gone: init.rc's apexd line" $RUN
case_tree; f=$C/vendor/etc/selinux/precompiled_sepolicy; sed 's/hal_thermal_default/hal_thermal_xxxxxxx/g' "$N/vendor/etc/selinux/precompiled_sepolicy" | repl "$f"
expect "SELinux type gone: stop" 3 '^STOP anchor gone: SELinux type hal_thermal_default' $RUN
case_tree; f=$C/vendor/lib64/hw/vulkan.intel.so; { cat "$N/vendor/lib64/hw/vulkan.intel.so"; printf x; } | repl "$f"
expect "new vulkan.intel.so, real GPU: only INFO" 0 '^INFO software rendering: vendor/lib64/hw/vulkan.intel.so is new' $RUN --gpu-sw 0
expect "new vulkan.intel.so, software rendering: stop" 3 '^STOP software rendering: vendor/lib64/hw/vulkan.intel.so' $RUN --gpu-sw 1
case_tree
expect "Android 18 installed: stop" 3 '^STOP build: Android 17, the installed system is 18' --running 18 CL3B.260622 1790000000
expect "another branch installed: stop" 3 '^STOP build: branch CL3B.260622' --running 17 BP2A.250605 1790000000
expect "not newer than the installed build: stop" 3 '^STOP build: not newer' --running 17 CL3B.260622 1796059079
expect "same build (=DATE, keep-google): OK" 0 '^OK build: the installed one (1796059079)' --running 17 CL3B.260622 =1796059079
expect "same-build mode, another build installed: stop" 3 '^STOP build: not the installed one' --running 17 CL3B.260622 =1790000000
a=$(cd "$C" && ls system/apex/*.apex | head -n 1); for d in system system_ext vendor; do mkdir -p "$C.old/$d/apex"; cp -al "$N/$d/apex/." "$C.old/$d/apex/"; done
rm -f "$C.old/$a"; printf 'other' > "$C.old/$a"
expect "a changed APEX: warning only" 0 "^WARN APEX: 1 changed ($(basename "$a")" $RUN --old "$C.old"
case_tree; rm -f "$C/system/build.prop"
PC --tree "$C" --out "$T/o" $RUN > "$T/c.log" 2>&1 && bad "no build.prop must fail" || ok "not an Android root: refused (rc $?)"

grep -q 'port_anchors.txt' "$ROOT/usb/install.sh" && ok "install.sh carries port_anchors.txt" || bad "install.sh does not carry port_anchors.txt"
[ $FAILS = 0 ] && echo PORT_CHECK_TEST_PASS || { echo "$FAILS FAILED"; exit 1; }
