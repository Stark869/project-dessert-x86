#!/bin/sh
# Host test for usb/selinux_enforce.sh (SELINUX_ENFORCE): when blocking must stay off, that a failed start turns it off, and that nothing
# is changed in those cases. mount and the compiler are stubs; the policy itself is tested in QEMU (docs/selinux-enforce.md).
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T" /tmp/selinux.$$' EXIT
ok=0; fail() { echo "FAIL: $*" >&2; cat "$T/log" >&2; exit 1; }; pass() { ok=$((ok + 1)); echo "ok - $*"; }
A=$T/new; G=$T/g; N=7
sed "s#/dev/.dessert-selinux#$T/work#g; s#/tmp/selinux#$T/tmpsel#g; s#/proc/mounts#$T/mounts#g" "$ROOT/usb/selinux_enforce.sh" > "$T/s.sh"
reset() {
  rm -rf "$A" "$G" "$T/param"; mkdir -p "$A/system/etc/init" "$A/system/etc/selinux" "$A/vendor/etc/selinux" "$A/vendor/etc/init" "$G/logs" "$G/update"
  printf 'service a /x\n    seclabel u:r:shell:s0\n' > "$A/system/etc/init/dessert.rc"; echo 'user=_app' > "$A/system/etc/selinux/plat_seapp_contexts"
  echo '<policy></policy>' > "$A/system/etc/selinux/plat_mac_permissions.xml"
  echo old > "$A/vendor/etc/selinux/precompiled_sepolicy"; cp "$ROOT/usb/selinux_enforce.sh" "$ROOT/usb/selinux_enforce.cil" "$G/"; echo 0 > "$T/param"; : > "$T/log"; : > "$T/mounts"
}
run() ( # $1 = SELINUX_ENFORCE, $2 = compile result
  SELINUX_ENFORCE=$1; DESSERT_ENFORCE_PARAM=$T/param; log() { echo "$*" >> "$T/log"; }; umount() { cp "$1.orig" "$1"; }
  mount() { eval "_l=\$$#"; case "$_l" in *"${BADMOUNT:-none}") return 1;; esac; cp "$_l" "$_l.orig"; echo "x $_l x" >> "$T/mounts"; eval "_l=\$$#"; case "$_l" in *precompiled_sepolicy) _f=policy;; *mac_permissions.xml) _f=mac;; *) _f=seapp;; esac; cp "$T/tmpsel/$_f" "$_l"; }
  . "$T/s.sh"; dessert_selinux_compile() { [ "${CC:-0}" = 0 ] && echo new > "$2"; }; CC=${2:-0}
  dessert_selinux_enforce "$A" )
off() { [ "$(cat "$T/param")" = 0 ] || fail "$1: blocking was turned on"; grep -q 'u:r:shell:s0' "$A/system/etc/init/dessert.rc" || fail "$1: dessert.rc changed"
        [ "$(cat "$A/vendor/etc/selinux/precompiled_sepolicy")" = old ] || fail "$1: policy replaced"; [ ! -f "$A/system/etc/init/dessert_selinux.rc" ] || fail "$1: extra rc"; pass "$1: stays off, nothing changed"; }
reset; run 0; off "option off"; [ ! -s "$T/log" ] || fail "option off logs something"
reset; run ''; off "option unset"
reset; rm "$T/param"; run 1; echo 0 > "$T/param"; off "a kernel without the switch"
reset; rm "$G/selinux_enforce.cil"; run 1; off "rules missing"
reset; FROM=stick run 1; off "running from the stick"
reset; echo phase=trying > "$G/update/state"; run 1; off "an update being tried"
reset; run 1 1; off "the policy does not compile"
for b in precompiled_sepolicy plat_seapp_contexts plat_mac_permissions.xml; do
  reset; BADMOUNT=$b run 1; ! grep -rq "dessert_app\|seinfo value" "$A/system/etc/selinux/plat_seapp_contexts" "$A/system/etc/selinux/plat_mac_permissions.xml" || fail "$b: half done"; off "$b cannot be replaced"
done
reset; FROM=nvme run 1; [ "$(cat "$T/param")" = 1 ] || fail "on: not turned on"; grep -q 'u:r:dessert:s0' "$A/system/etc/init/dessert.rc" || fail "on: label"
grep -q 'seinfo=dessert isPrivApp=false name=org.dessert86.updater domain=dessert_app' "$A/system/etc/selinux/plat_seapp_contexts" || fail "on: Toolbox domain"; grep -q 'seinfo=dessert isPrivApp=false name=org.dessert86.gamebar domain=dessert_app' "$A/system/etc/selinux/plat_seapp_contexts" || fail "on: Game Bar domain"; grep -q 'seinfo=dessert isPrivApp=false name=org.dessert86.pccast domain=dessert_app' "$A/system/etc/selinux/plat_seapp_contexts" || fail "on: PC Cast domain"; [ "$(grep -o '<signer signature="[0-9a-f]*"><seinfo value="dessert"/></signer>' "$A/system/etc/selinux/plat_mac_permissions.xml" | sort -u | wc -l)" = 2 ] || fail "on: two certificates"; grep -q "^trying .* 7$" "$G/selinux.state" || fail "on: state"; pass "on: everything in place"
again() { cp "$G/selinux.state" "$T/st"; cp -r "$G/logs" "$T/l"; reset; cp "$T/st" "$G/selinux.state"; rm -rf "$G/logs"; mv "$T/l" "$G/logs"; }
mkdir -p "$G/logs/boot-7"; echo 1 > "$G/logs/boot-7/boot-completed"; again; N=8; run 1; [ "$(cat "$T/param")" = 1 ] || fail "after a good start: off"; pass "after a finished start: on again"
mkdir -p "$G/logs/boot-8"; echo 1 > "$G/logs/boot-8/boot-completed"; echo 'name: main  >>> system_server <<<' > "$G/logs/boot-8/crash.txt"
cp -r "$G" "$T/keep"; again; N=9; run 1; [ "$(cat "$T/param")" = 1 ] || fail "one crash: off"; pass "one crash of system_server: still on"
rm -rf "$G"; cp -r "$T/keep" "$G"; echo '>>> system_server <<<' >> "$G/logs/boot-8/crash.txt"; again; N=9; run 1; off "after a start that kept crashing"
rm -rf "$G"; mv "$T/keep" "$G"; rm -r "$G/logs/boot-8"; mkdir -p "$G/logs/boot-8"; again; N=9; run 1; off "after a start that did not finish"; grep -q '^failed' "$G/selinux.state" || fail "state not failed"
again; N=10; run 1; off "and the start after that"
again; echo ';; changed' >> "$G/selinux_enforce.cil"; run 1; [ "$(cat "$T/param")" = 1 ] || fail "changed rules: still off"; pass "new rules: tried again"
reset; echo "failed x 1" > "$G/selinux.state"; run 0; [ ! -f "$G/selinux.state" ] || fail "state kept"; pass "option off for one start clears the failure"
grep -q '^#SELINUX_ENFORCE=1' "$ROOT/usb/dessert.cfg" || fail "dessert.cfg: not off by default"
for f in tools/deploy_stick.sh tools/build_windows.py tools/install_dualboot.sh tools/make_dessert86_image.sh usb/install.sh; do for n in selinux_enforce.sh selinux_enforce.cil; do grep -q "$n" "$ROOT/$f" || fail "$f does not carry $n"; done; done
if grep -E '^\(allow (untrusted_app[a-z0-9_]*|isolated_app|untrusted_app_all) ' "$ROOT/usb/selinux_enforce.cil"; then fail "a rule for untrusted apps"; fi
if [ -f "$ROOT/usb/dessert86-updater.apk" ]; then
  grep -q "^DESSERT_SELINUX_CERT=$(python3 "$ROOT/tools/apk_cert.py" "$ROOT/usb/dessert86-updater.apk")$" "$ROOT/usb/selinux_enforce.sh" || fail "the Toolbox APK has another certificate"; pass "the Toolbox APK's certificate"
fi
grep -q "^DESSERT_SELINUX_CERT=$(python3 "$ROOT/tools/apk_cert.py" "$ROOT/usb/apps/dessert-gamebar.apk")$" "$ROOT/usb/selinux_enforce.sh" || fail "the Game Bar APK has another certificate"; pass "the Game Bar APK's certificate is the one in the rules"
if [ -f "$ROOT/usb/pc-cast.apk" ]; then
  grep -q "^DESSERT_SELINUX_CERT_CAST=$(python3 "$ROOT/tools/apk_cert.py" "$ROOT/usb/pc-cast.apk")$" "$ROOT/usb/selinux_enforce.sh" || fail "the PC Cast APK has another certificate"; pass "the PC Cast APK's certificate"
fi
echo "SELINUX_ENFORCE_TEST_PASS ($ok)"
