#!/bin/sh
# Tests for usb/sysupdate.sh errors (the automatic error reports' scanner: docs/superpowers/specs/2026-12-15-auto-error-reports-design.md)
# and the boot-completed marker hook.sh writes. No root, no laptop: a fake dessert/ folder and the stick's busybox.
#   sh tools/test_error_scan.sh       BUSYBOX=/path/busybox (default: the main checkout's kernel/out/busybox). Prints ERROR_SCAN_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BB=${BUSYBOX:-}
if [ -z "$BB" ]; then
  _c=$(git -C "$ROOT" rev-parse --git-common-dir 2>/dev/null || true)
  [ -n "$_c" ] && _m=$(cd "$ROOT" && cd "$_c/.." && pwd) && [ -x "$_m/kernel/out/busybox" ] && BB=$_m/kernel/out/busybox
  [ -n "$BB" ] || [ ! -x "$ROOT/kernel/out/busybox" ] || BB=$ROOT/kernel/out/busybox
  [ -n "$BB" ] || BB=$(command -v busybox || true)
fi
[ -n "$BB" ] && [ -x "$BB" ] || { echo "no busybox: set BUSYBOX=" >&2; exit 1; }
T=$(mktemp -d); [ -n "${KEEP:-}" ] || trap 'rm -rf "$T"' EXIT HUP INT TERM
export BUSYBOX=$BB SU_BB=$BB SYSUPDATE_TEST=1 SYSUPDATE_KMSG=/dev/null TMPDIR=$T SU_DMI_PRODUCT='Latitude 7320 Detachable'
FAILS=0
ok() { echo "ok - $*"; }
bad() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

G=$T/dessert; L=$G/logs
mkdir -p "$L/boot-4" "$L/boot-5" "$L/boot-6/pstore-prev"
printf 'MODEL=auto\nREPORT_URL=https://relay.example/\n' > "$G/dessert.cfg"
# a fake pm: only the bank app is installed from the Play Store
printf '#!/bin/sh\necho "$2" >> "${0%%/*}/pm.log"\ncase "$2" in com.example.bank) echo package:/data/app/~~x/com.example.bank-1/base.apk;; com.vendor.tool) echo package:/product/app/Tool/Tool.apk;; esac\n' > "$T/pm"
chmod +x "$T/pm"; export SU_PM=$T/pm
# boot 4: started (kmsg.log) and never reached boot_completed
echo 'Linux version 6.18 #76' > "$L/boot-4/kmsg.log"
# boot 5: finished; crashes of ours, of a user app, and a damaged tail
echo 'Linux version 6.18 #76' > "$L/boot-5/kmsg.log"; echo 1 > "$L/boot-5/boot-completed"
jv() { # PID PROCESS EXCEPTION_LINE FRAME
  printf '12-15 07:49:01.725  %s  %s E AndroidRuntime: FATAL EXCEPTION: main\n' "$1" "$1"
  printf '12-15 07:49:01.725  %s  %s E AndroidRuntime: Process: %s, PID: %s\n' "$1" "$1" "$2" "$1"
  printf '12-15 07:49:01.725  %s  %s E AndroidRuntime: %s\n' "$1" "$1" "$3"
  printf '12-15 07:49:01.725  %s  %s E AndroidRuntime: \tat %s\n' "$1" "$1" "$4"
  printf '12-15 07:49:01.725  %s  %s E AndroidRuntime: \tat android.os.Handler.dispatchMessage(Handler.java:99)\n' "$1" "$1"
}
nv() { # PID UID NAME SIGLINE FRAME...
  _p=$1 _u=$2 _n=$3 _s=$4; shift 4
  printf '12-15 07:50:01.943  9%s  9%s F DEBUG   : pid: %s, ppid: 1, tid: %s, name: main  >>> %s <<<\n' "$_p" "$_p" "$_p" "$_p" "$_n"
  printf '12-15 07:50:01.943  9%s  9%s F DEBUG   : uid: %s\n' "$_p" "$_p" "$_u"
  printf '12-15 07:50:01.943  9%s  9%s F DEBUG   : %s\n' "$_p" "$_p" "$_s"
  printf '12-15 07:50:01.943  9%s  9%s F DEBUG   : backtrace:\n' "$_p" "$_p"
  _i=0; for _f in "$@"; do printf '12-15 07:50:01.943  9%s  9%s F DEBUG   :       #0%s pc 0000000000075211  %s (BuildId: da49eb11)\n' "$_p" "$_p" $_i "$_f"; _i=$((_i + 1)); done
}
{
  jv 1234 com.android.systemui 'java.lang.NullPointerException: Attempt to invoke a method on jane.doe@gmail.com' 'com.android.systemui.Foo.bar(Foo.java:10)'
  jv 1240 com.android.systemui 'java.lang.NullPointerException: Attempt to invoke a method on jane.doe@gmail.com' 'com.android.systemui.Foo.bar(Foo.java:10)'
  jv 1300 com.example.bank 'java.lang.IllegalStateException: account 1234' 'com.example.bank.Main.go(Main.java:5)'
  jv 1310 com.vendor.tool:remote 'java.lang.RuntimeException' 'com.vendor.tool.Svc.run(Svc.java:1)'
  nv 51 0 /system/bin/surfaceflinger 'signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0' \
    '/apex/com.android.runtime/lib64/bionic/libc.so (abort+177)' '/system/lib64/libgui.so (android::Foo::bar(int, char const*)+12)'
  nv 52 10123 com.example.bank 'signal 6 (SIGABRT), code -1 (SI_QUEUE), fault addr --------' '/data/app/~~x/com.example.bank-1/lib/x86_64/libz.so (zz+1)'
  nv 53 10124 /system/bin/app_process64 'signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0' '/data/app/~~y/com.example.game-2/lib/x86_64/libq.so (qq+1)'
  # init's child for the service that cannot start (its pid is in kmsg.log), and another init crash that must be reported
  nv 54 2917 /system/bin/init 'signal 6 (SIGABRT), code -1 (SI_QUEUE), fault addr --------' '/system/bin/init (android::init::Service::RunService(int)+1)'
  nv 55 0 /system/bin/init 'signal 11 (SIGSEGV), code 1 (SEGV_MAPERR), fault addr 0x0' '/system/bin/init (android::init::Other()+1)'
  printf '\000\000\000\000garbage\000\n'
  printf '12-15 07:51:01.725  1400  1400 E AndroidRuntime: FATAL EXCEPTION: main\n'
} > "$L/boot-5/crash.txt"
printf "10,8604,800748843,-,caller=T54;init: /vendor/bin/snapshot_collector: cannot expand arguments': property 'vendor.desktop.snapshot_collector.user_id' doesn't exist while expanding\n" >> "$L/boot-5/kmsg.log"
# boot 6 (current): a kernel oops kept by pstore from boot 5's end
printf '<4>[  12.3] BUG: kernel NULL pointer dereference, address: 0000000000000008\n<4>[  12.3] RIP: 0010:i915_gem_foo+0x12/0x40 [i915]\n' > "$L/boot-6/pstore-prev/dmesg-efi-17000000010"
printf '<6>[  12.2] usb 1-1: new device\n' > "$L/boot-6/pstore-prev/dmesg-efi-17000000020"
echo 'Linux version 6.18 #76' > "$L/boot-6/kmsg.log"

ER() { "$BB" sh "$ROOT/usb/sysupdate.sh" errors "$G" "$@"; }
ER --init > "$T/init" 2>"$T/init.err"; ER > "$T/all" 2>"$T/all.err"; ER --since 5 > "$T/since5" 2>&1
check "errors: --init prints current, report_url and model only" "[ \$(wc -l < '$T/init') = 3 ] && grep -qx 'current=6' '$T/init' && grep -qx 'report_url=https://relay.example/' '$T/init' && grep -qx 'model=Latitude 7320 Detachable' '$T/init'"
check "errors: a boot without boot-completed is reported" "grep -Eqx 'error boot=4 kind=boot sig=[0-9a-f]{12} title=boot did not finish' '$T/all'"
check "errors: the current boot is never a failed boot" "! grep -q 'boot=6 kind=boot' '$T/all'"
check "errors: java crash, once per boot" "[ \$(grep -c 'title=com.android.systemui crashed' '$T/all') = 1 ] && grep -Eq '^error boot=5 kind=app sig=[0-9a-f]{12} title=com.android.systemui crashed: java.lang.NullPointerException at com.android.systemui.Foo.bar$' '$T/all'"
check "errors: no exception message in a title" "! grep -q 'jane\|Attempt\|account' '$T/all'"
check "errors: user app crashes are skipped" "! grep -q 'com.example.bank\|libz' '$T/all'"
check "errors: an app on a system partition counts (pm path)" "grep -q 'title=com.vendor.tool:remote crashed: java.lang.RuntimeException at com.vendor.tool.Svc.run$' '$T/all'"
check "errors: native crash title skips libc frames" "grep -Eq '^error boot=5 kind=native sig=[0-9a-f]{12} title=surfaceflinger crashed: SIGSEGV in libgui.so\(android::Foo::bar\)$' '$T/all'"
check "errors: Google's snapshot_collector that cannot start is no error, by its pid in kmsg.log" "! grep -q 'RunService' '$T/all'"
check "errors: any other init crash is reported" "grep -q 'kind=native .*title=init crashed: SIGSEGV in init(android::init::Other)$' '$T/all'"
check "errors: without that kmsg line the same crash is reported" "cp '$L/boot-5/kmsg.log' '$T/km' && sed -i '/snapshot_collector/d' '$L/boot-5/kmsg.log' && ER | grep -q 'title=init crashed: SIGABRT in init(android::init::Service::RunService)$'; _r=\$?; cp '$T/km' '$L/boot-5/kmsg.log'; [ \$_r = 0 ]"
check "errors: kernel oops from pstore" "grep -Eq '^error boot=6 kind=kernel sig=[0-9a-f]{12} title=kernel oops in i915_gem_foo$' '$T/all'"
check "errors: NULs and a truncated block give no bad line" "[ \$(grep -c '^error ' '$T/all') = 6 ] && ! grep '^error ' '$T/all' | grep -Evq '^error boot=[0-9]+ kind=(app|native|kernel|boot) sig=[0-9a-f]{12} title=[A-Za-z0-9._:\$<>() /+-]{1,120}$'"
check "errors: --since 5 leaves boot 4 out" "! grep -q 'boot=4' '$T/since5' && grep -q 'boot=5' '$T/since5'"
_s=$(printf 'boot|boot did not finish' | sha256sum | cut -c1-12)
check "errors: sig is sha256(kind|title) first 12 hex" "grep -qx 'error boot=4 kind=boot sig=$_s title=boot did not finish' '$T/all'"
check "errors: an app-uid process with a system path is judged by its package" "! grep -q 'app_process64\|libq' '$T/all'"
check "errors: one kernel line per boot (a dump split over pstore records)" "[ \$(grep -c 'kind=kernel' '$T/all') = 1 ]"
check "errors: pm is asked once per package in a run" ": > '$T/pm.log' && ER >/dev/null && [ \$(grep -cx com.example.bank '$T/pm.log') = 1 ]"
check "errors: only the newest 3 boots are scanned" "mkdir -p '$L/boot-3' && echo x > '$L/boot-3/kmsg.log' && ! ER --since 0 | grep -q 'boot=3' && rm -r '$L/boot-3'"
# the report a sent error carries holds that error's boot: --last N = the newest boot to include
RP() { SU_PI=$T/rp SU_DMESG=true "$BB" sh "$ROOT/usb/sysupdate.sh" report "$G" "$T/ro" --desc "$T/desc" --id-file "$T/rid" "$@"; }
mkdir -p "$T/rp" "$T/ro"; echo 'Automatic error report' > "$T/desc"
printf 'P6\n1 1\n255\nabc' > "$L/boot-5/rear-1x1.ppm"
check "report: --last 5 takes boots 4 and 5, not the newest" "RP --last 5 > '$T/rp1' 2>&1 && mkdir -p '$T/rx' && tar -C '$T/rx' -xzf '$T/ro'/*.tar.gz && [ -d \$(echo '$T/rx'/dessert86-report-*)/logs/boot-5 ] && [ -d \$(echo '$T/rx'/dessert86-report-*)/logs/boot-4 ] && [ ! -e \$(echo '$T/rx'/dessert86-report-*)/logs/boot-6 ] && grep -q 'boots: \[boot-5 (previous), boot-4 (previous)\]' '$T/rx'/dessert86-report-*/REPORT.md"
check "report: an automatic error report (--last) carries no camera picture" "[ -z \"\$(find '$T/rx' -name '*.ppm')\" ] && grep -q '^pictures_left_out: boot-5/rear-1x1.ppm' '$T/rx'/dessert86-report-*/REPORT.md"
# kernel crash records (pstore-prev) travel with the report: the Latitude 7420 "kernel panic" reports came without them (2026-12-23)
rm -rf "$T/rx" "$T/ro"/*; mkdir -p "$T/rx" "$T/ro"
printf 'x' > "$L/boot-6/pstore-prev/dmesg-efi-17000000030.enc.z"; printf 'mail jane.doe@gmail.com\n' > "$L/boot-6/pstore-prev/dmesg-efi-17000000040"
RP --boots 2 > "$T/rp.out" 2>&1; tar -xzf "$T/ro"/dessert86-report-*.tar.gz -C "$T/rx"
check "report: carries the kernel crash records" "grep -q 'RIP: 0010:i915_gem_foo' '$T/rx'/dessert86-report-*/logs/boot-6/pstore-prev/dmesg-efi-17000000010"
check "report: crash records are redacted too, unreadable compressed ones left out" "! grep -rq 'jane.doe' '$T/rx' && [ -z \"\$(find '$T/rx' -name '*.enc.z')\" ]"
check "report: REPORT.md counts them" "grep -q 'crash records found at the start of boot-6 .*: 3, in logs/boot-6/pstore-prev/' '$T/rx'/dessert86-report-*/REPORT.md"
check "report: the request takes last N" "grep -q \"s/^last \" '$ROOT/usb/sysupdate.sh' && grep -q -- '--last \"\$_rlast\"' '$ROOT/usb/sysupdate.sh'"
check "errors: no stderr noise" "[ ! -s '$T/all.err' ] && [ ! -s '$T/init.err' ]"
check "errors: REPORT_URL=off and no dessert.cfg" "printf 'REPORT_URL=off\r\n' > '$G/dessert.cfg' && ER --init | grep -qx 'report_url=off' && rm '$G/dessert.cfg' && ER --init | grep -qx 'report_url='"
check "errors: is a request action (since, init)" "grep -q '^    errors)' '$ROOT/usb/sysupdate.sh' && grep -q \"s/^since \" '$ROOT/usb/sysupdate.sh' && grep -q \"s/^init \" '$ROOT/usb/sysupdate.sh'"
check "report: the request takes boots 1|2" "grep -q \"s/^boots \" '$ROOT/usb/sysupdate.sh' && grep -q -- '--boots \"\$_rbt\"' '$ROOT/usb/sysupdate.sh'"
check "hook.sh writes the boot-completed marker (N expanded by the hook)" "grep -q '^    write /postinstall/dessert/logs/boot-\$N/boot-completed 1\$' '$ROOT/usb/hook.sh'"

[ $FAILS = 0 ] && { echo ERROR_SCAN_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
