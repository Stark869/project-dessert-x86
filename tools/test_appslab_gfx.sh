#!/bin/sh
# Host test for usb/appslab_gfx.sh (APPSLAB_NOCCS) and usb/libdessert_noccs.so: the library goes into the Apps Lab guest's
# /etc/ld.so.preload on Intel only, once, next to Google's own preload; 0 / no Intel takes it out again; guest programs are logged.
#   tools/test_appslab_gfx.sh
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_appslab_gfx: FAIL: $*" >&2; exit 1; }
S=$ROOT/usb/appslab_gfx.sh; LIB=$ROOT/usb/libdessert_noccs.so
GLIB=/usr/local/lib/x86_64-linux-gnu/libdessert_noccs.so
sh -n "$S"
[ -s "$LIB" ] || fail "usb/libdessert_noccs.so missing (tools/appslab_noccs/build.sh)"

# The library itself: sets INTEL_DEBUG=noccs, keeps a value the program already has, passes other variables through.
cat > "$T/p.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
int main(void) { const char *v = getenv("INTEL_DEBUG"); puts(v ? v : "-"); return 0; }
EOF
# Mimics Chromium (Naver Whale): wipe environ after startup, THEN read INTEL_DEBUG the way Mesa does. A constructor-only setenv is
# gone by now; the getenv interposer must still answer noccs (report dessert86-28528af3).
cat > "$T/wipe.c" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
extern char **environ;
int main(void) { environ = NULL; const char *v = getenv("INTEL_DEBUG"); puts(v ? v : "-"); return 0; }
EOF
if command -v gcc >/dev/null 2>&1; then
  gcc -o "$T/p" "$T/p.c"; gcc -o "$T/wipe" "$T/wipe.c"
  [ "$(env -u INTEL_DEBUG LD_PRELOAD="$LIB" "$T/p")" = noccs ] || fail "library does not set INTEL_DEBUG=noccs"
  [ "$(INTEL_DEBUG=perf LD_PRELOAD="$LIB" "$T/p")" = perf ] || fail "library overrides INTEL_DEBUG"
  [ -z "$(INTEL_DEBUG= LD_PRELOAD="$LIB" "$T/p")" ] || fail "library overrides an empty INTEL_DEBUG"
  [ "$(env -u INTEL_DEBUG LD_PRELOAD="$LIB" "$T/wipe")" = noccs ] || fail "library loses noccs when the program rebuilds its environ"
  [ "$(INTEL_DEBUG=perf LD_PRELOAD="$LIB" "$T/wipe")" = noccs ] || fail "interposer should still answer noccs after an environ wipe"
fi

PKG=com.google.android.desktop.lion
R=$T/data/10/$PKG/files/rootfs
mkdir -p "$R/etc" "$R/usr/lib/x86_64-linux-gnu" "$T/data/0/$PKG/files" "$T/sys/sys/class/drm/card1/device" "$T/proc/4242"
: > "$R/usr/lib/x86_64-linux-gnu/libc.so.6"; echo penguin > "$R/etc/hostname"
echo /usr/lib/x86_64-linux-gnu/liblinuxd_sysvipc.so > "$R/etc/ld.so.preload"
echo 0x8086 > "$T/sys/sys/class/drm/card1/device/vendor"
printf '7f00 r-xp 0 fe:00 1 /data/user/10/%s/files/rootfs/usr/lib/x86_64-linux-gnu/liblinuxd_sysvipc.so\n7f01 r-xp 0 fe:00 2 /data/user/10/%s/files/rootfs%s\n7f02 r-xp 0 fe:00 3 /data/user/10/%s/files/rootfs/usr/lib/x86_64-linux-gnu/libgallium-26.1.6.so\n' \
  $PKG $PKG $GLIB $PKG > "$T/proc/4242/maps"
echo vlc > "$T/proc/4242/comm"; printf 'HOME=/home/user\0LD_PRELOAD=liblinuxd_sysvipc.so\0' > "$T/proc/4242/environ"
mkdir -p "$T/proc/1"; echo 'x /system/bin/init' > "$T/proc/1/maps"; echo init > "$T/proc/1/comm"
run() { DESSERT_APPSLAB_DATA=$T/data DESSERT_SYSFS_ROOT=$T/sys DESSERT_PROC=$T/proc DESSERT_APPSLAB_ONCE=1 sh "$S" "$T/log" "$1" "$LIB"; }

run auto
cmp -s "$LIB" "$R$GLIB" || fail "library not copied into the guest"
[ "$(grep -c . "$R/etc/ld.so.preload")" = 2 ] && grep -qx "$GLIB" "$R/etc/ld.so.preload" && grep -qx '.*liblinuxd_sysvipc.so' "$R/etc/ld.so.preload" \
  || fail "ld.so.preload: $(cat "$R/etc/ld.so.preload")"
grep -q 'guest vlc (pid 4242): preloads \[libdessert_noccs.so liblinuxd_sysvipc.so\] env \[LD_PRELOAD=liblinuxd_sysvipc.so\] Mesa loaded yes' "$T/log" \
  || fail "probe line: $(grep guest "$T/log")"
grep -q 'guest init' "$T/log" && fail "logged a non-guest process"
[ ! -e "$T/data/0/$PKG/files/rootfs" ] || fail "made a rootfs for a user without one"

run ''; [ "$(grep -c . "$R/etc/ld.so.preload")" = 2 ] || fail "second run added the line again"
[ "$(grep -c 'added to ld.so.preload' "$T/log")" = 1 ] || fail "second run logged a change"

run 0
[ "$(cat "$R/etc/ld.so.preload")" = /usr/lib/x86_64-linux-gnu/liblinuxd_sysvipc.so ] || fail "0 left: $(cat "$R/etc/ld.so.preload")"
[ ! -e "$R$GLIB" ] || fail "0 left the library"

rm "$R/etc/ld.so.preload"; run auto
[ "$(cat "$R/etc/ld.so.preload")" = "$GLIB" ] || fail "no Google preload: file not created"
echo 0x1002 > "$T/sys/sys/class/drm/card1/device/vendor"; run auto
[ ! -e "$R/etc/ld.so.preload" ] && [ ! -e "$R$GLIB" ] || fail "AMD GPU: not taken out"
grep -q 'Intel GPU: 0, noccs wanted: 0' "$T/log" || fail "AMD not logged"

# The probe on a busy guest (Galaxy Book4 Pro boot-12): 25 daemons must not use up the room for a graphics program; a Chromium's GPU
# process is a line of its own; of the command line only the graphics switches are logged; a program stopped by a tracer (a hung
# 32-bit Wine process) is logged with its tracer when it is still stopped one pass later, one that only stops for a moment is not.
P=$T/proc2; GUEST=/data/user/10/$PKG/files/rootfs
prog() { # PID COMM STATE TRACER CMDLINE-FORMAT [LIB]
  mkdir -p "$P/$1"; echo "$2" > "$P/$1/comm"; printf 'X=1\0' > "$P/$1/environ"; printf "$5" > "$P/$1/cmdline"
  printf 'Name:\t%s\nState:\t%s (x)\nTracerPid:\t%s\n' "$2" "$3" "$4" > "$P/$1/status"
  printf '7f00 r-xp 0 fe:00 1 %s/usr/lib/x86_64-linux-gnu/%s\n' "$GUEST" "${6:-libc.so.6}" > "$P/$1/maps"
}
i=100; while [ $i -lt 125 ]; do prog $i "daemon$i" S 0 "daemon$i\\0"; i=$((i + 1)); done
prog 300 whale S 0 'whale\0https://private.example/\0'
prog 301 whale S 0 'whale\0--type=gpu-process\0--ozone-platform=x11\0--user-data-dir=/home/secret\0' libgallium-26.1.6.so
prog 302 gimp S 0 'gimp\0/home/secret.xcf\0' libgallium-26.1.6.so
prog 400 rundll32.exe t 401 'rundll32.exe\0'; echo ptrace_stop > "$P/400/wchan"; echo '243 0x1 0x2 0x7b000000 0x7bc01234' > "$P/400/syscall"
prog 401 wineserver S 0 'wineserver\0'
prog 402 blip t 401 'blip\0'
echo 0x8086 > "$T/sys/sys/class/drm/card1/device/vendor"
( sleep 1; prog 402 blip S 0 'blip\0' ) &
DESSERT_APPSLAB_DATA=$T/data DESSERT_SYSFS_ROOT=$T/sys DESSERT_PROC=$P DESSERT_APPSLAB_PASSES=3 DESSERT_APPSLAB_SLEEP=2 timeout 30 sh "$S" "$T/log2" auto "$LIB" \
  || fail "probe run"
wait
grep -q 'guest whale (pid 301): .*Mesa loaded yes type gpu-process flags \[--ozone-platform=x11\]' "$T/log2" || fail "GPU process: $(grep whale "$T/log2")"
grep -q 'guest gimp (pid 302): .*Mesa loaded yes' "$T/log2" || fail "graphics program lost behind the daemons"
[ "$(grep -c 'guest daemon' "$T/log2")" -le 20 ] || fail "too many other programs logged"
grep -qE 'private|secret' "$T/log2" && fail "logged private command line parts"
[ "$(grep -c 'STOPPED guest rundll32.exe (pid 400): traced by wineserver (pid 401), wchan ptrace_stop, syscall 243 ' "$T/log2")" = 1 ] \
  || fail "stopped program: $(grep STOPPED "$T/log2")"
grep -q 'STOPPED guest blip' "$T/log2" && fail "logged a program stopped only for a moment"

# Flatpak overrides: INTEL_DEBUG=noccs goes into the [Environment] group of each installation's global override, keeping every other
# key and a user's own INTEL_DEBUG; 0 takes only our line back out, dropping an [Environment] it empties. (Whether flatpak then honours
# the override is not tested here — these check the file we write.) grp() prints the group our noccs line ended up in.
grp() { awk '/^\[/{g=$0} $0=="INTEL_DEBUG=noccs"{print g; exit}' "$1"; }
echo 0x8086 > "$T/sys/sys/class/drm/card1/device/vendor"
FR=$T/data/11/$PKG/files/rootfs
mkdir -p "$FR/etc" "$FR/usr/lib" "$FR/var/lib/flatpak/overrides" "$FR/root/.local/share/flatpak/overrides" \
  "$FR/home/pat/.local/share/flatpak" "$FR/home/kim/.local/share/flatpak/overrides" "$FR/home/noflat"
SG=$FR/var/lib/flatpak/overrides/global          # system install, [Environment] last
printf '[Context]\nshared=network\n\n[Environment]\nFOO=bar\n' > "$SG"
RG=$FR/root/.local/share/flatpak/overrides/global # [Environment] first, another group after
printf '[Environment]\nBAR=1\n\n[Context]\nx=y\n' > "$RG"
PG=$FR/home/pat/.local/share/flatpak/overrides/global  # no override yet
KG=$FR/home/kim/.local/share/flatpak/overrides/global  # user set INTEL_DEBUG themselves
printf '[Environment]\nINTEL_DEBUG=perf\n' > "$KG"

run auto
[ "$(grp "$SG")" = '[Environment]' ] && grep -qx 'FOO=bar' "$SG" && grep -qx 'shared=network' "$SG" || fail "flatpak system: $(cat "$SG")"
[ "$(grep -c '^\[Environment\]$' "$SG")" = 1 ] || fail "flatpak: duplicate [Environment] in $SG"
[ "$(grp "$RG")" = '[Environment]' ] && grep -qx 'BAR=1' "$RG" && grep -qx 'x=y' "$RG" || fail "flatpak root: $(cat "$RG")"
[ "$(grp "$PG")" = '[Environment]' ] || fail "flatpak user install not covered: $(cat "$PG" 2>&1)"
[ ! -e "$FR/home/noflat/.local/share/flatpak/overrides/global" ] || fail "flatpak: made an override where none installed"
[ "$(cat "$KG")" = "$(printf '[Environment]\nINTEL_DEBUG=perf')" ] || fail "flatpak changed a user's INTEL_DEBUG: $(cat "$KG")"

: > "$T/log"; run auto; grep -q 'flatpak override set' "$T/log" && fail "flatpak: second run changed it again"

run 0
grep -q INTEL_DEBUG "$SG" && fail "flatpak system: noccs not removed: $(cat "$SG")"
grep -qx 'FOO=bar' "$SG" && grep -q '^\[Environment\]$' "$SG" || fail "flatpak system: removal dropped keys: $(cat "$SG")"
grep -q INTEL_DEBUG "$RG" && fail "flatpak root: noccs not removed: $(cat "$RG")"
grep -qx 'BAR=1' "$RG" || fail "flatpak root: removal dropped keys: $(cat "$RG")"
[ ! -e "$PG" ] || fail "flatpak user: emptied override not removed: $(cat "$PG")"
[ "$(cat "$KG")" = "$(printf '[Environment]\nINTEL_DEBUG=perf')" ] || fail "flatpak: 0 touched a user's INTEL_DEBUG: $(cat "$KG")"

grep -q '^service dessert_appslab_gfx .*appslab_gfx.sh .*appslab-gfx.txt .\$APPSLAB_NOCCS. /postinstall/dessert/libdessert_noccs.so' "$ROOT/usb/hook.sh" \
  || fail "hook.sh service"
grep -q '^    start dessert_appslab_gfx$' "$ROOT/usb/hook.sh" || fail "hook.sh does not start it"
grep -q '^FILES=.* appslab_gfx.sh libdessert_noccs.so' "$ROOT/usb/install.sh" || fail "install.sh FILES"
echo APPSLAB_GFX_TEST_PASS
