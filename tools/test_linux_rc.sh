#!/bin/sh
# Shell unit test of Dessert Linux's wiring in usb/hook.sh (dessert_linux_select, between "# --- dessert linux" markers): when
# dessert-linuxd is queued, its dessert.rc block (socket, data folders, client packages, seclabel, no "$"), LINUX_APPS=0, and
# the file lists that put linux/ and the app on the stick. Prints LINUX_RC_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/linuxrc.XXXXXX"); trap 'rm -rf "$T"' EXIT
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
sed -n '/^# --- dessert linux/,/^# --- end dessert linux ---/p' "$U/hook.sh" > "$T/f.sh"; [ -s "$T/f.sh" ] || { echo "FAIL: no dessert linux block"; exit 1; }
. "$T/f.sh"
log() { echo "$*" >> "$T/log"; }
G=$T/g; mkdir -p "$G/linux" "$G/apps"; printf '#!/bin/sh\n' > "$G/linux/dessert-linuxd"; chmod +x "$G/linux/dessert-linuxd"
echo "#" > "$G/linux/linux_check.sh"; echo apk > "$G/apps/dessert-linux.apk"; N=7

unset LINUX_APPS; : > "$T/log"; dessert_linux_select
printf '%s\n' "$DESSERT_LINUX_RC" > "$T/rc"
grep -q '^service dessert_linuxd /postinstall/dessert/linux/dessert-linuxd --client-package org.dessert86.linux --compositor-package org.dessert86.wayland$' "$T/rc" \
  && ok "no compositor APK: daemon trusts the terminal only" || bad "service line: $(grep '^service' "$T/rc")"
echo apk > "$G/apps/dessert-wayland.apk"; dessert_linux_select; printf '%s\n' "$DESSERT_LINUX_RC" > "$T/rc2"
grep -q '^service dessert_linuxd /postinstall/dessert/linux/dessert-linuxd --client-package org.dessert86.linux --client-package org.dessert86.wayland --compositor-package org.dessert86.wayland$' "$T/rc2" \
  && ok "compositor APK on the stick: daemon trusts it too" || bad "service line with compositor: $(grep '^service dessert_linuxd' "$T/rc2")"
rm -f "$G/apps/dessert-wayland.apk"
grep -q '^    socket dessert-linuxd stream 0666 root system$' "$T/rc" && ok "init makes /dev/socket/dessert-linuxd (0666: the daemon checks the uid)" || bad "socket"
grep -q '^    seclabel u:r:shell:s0$' "$T/rc" && ok "explicit seclabel" || bad "seclabel"
grep -q '^    user root$' "$T/rc" && ok "daemon runs as root" || bad "user"
# The daemon trusts a package name, so it starts only once linux_check.sh found the stick's own APK installed under it.
sed -n '/^service dessert_linuxd /,/^[^ ]/p' "$T/rc" | grep -q '^    disabled$' && ! grep -q '^    class main$' "$T/rc" \
  && ok "daemon is disabled until the check starts it" || bad "daemon not gated"
grep -q '^on property:sys.dessert86.linux=start$' "$T/rc" && sed -n '/^on property:sys.dessert86.linux=start$/,/^[^ ]/p' "$T/rc" | grep -q '^    start dessert_linuxd$' \
  && ok "sys.dessert86.linux=start starts it" || bad "start trigger"
grep -q '^service dessert_linux_check /postinstall/busybox sh /postinstall/dessert/linux/linux_check.sh /postinstall/dessert [0-9]*$' "$T/rc" \
  && sed -n '/^service dessert_linux_check /,/^[^ ]/p' "$T/rc" | grep -q '^    seclabel u:r:shell:s0$' \
  && sed -n '/^service dessert_linux_check /,/^[^ ]/p' "$T/rc" | grep -q '^    oneshot$' \
  && ok "check service (busybox sh, shell seclabel, oneshot)" || bad "check service"
sed -n '/^on property:sys.boot_completed=1$/,/^[^ ]/p' "$T/rc" | grep -q '^    start dessert_linux_check$' && ok "check starts at boot_completed" || bad "check start"
grep -q '^    stdio_to_kmsg$' "$T/rc" && ok "daemon messages go to kmsg.log" || bad "stdio_to_kmsg"
grep -q '^    mkdir /data/linux 0711 root root$' "$T/rc" && grep -q '^    mkdir /data/misc/dessert-wayland 0711 root root$' "$T/rc" \
  && ok "post-fs-data makes /data/linux and /data/misc/dessert-wayland" || bad "data folders"
grep -q '\$' "$T/rc" && bad "a \$ in the rc block (init reads it as a property)" || ok "no \$ in the rc block"
grep -q 'dessert-linuxd queued' "$T/log" && ok "logged" || bad "log: $(cat "$T/log")"

LINUX_APPS=0; : > "$T/log"; dessert_linux_select
[ -z "$DESSERT_LINUX_RC" ] && grep -q 'LINUX_APPS=0' "$T/log" && ok "LINUX_APPS=0: no service, logged" || bad "LINUX_APPS=0"
unset LINUX_APPS; rm "$G/apps/dessert-linux.apk"; : > "$T/log"; dessert_linux_select
[ -z "$DESSERT_LINUX_RC" ] && grep -q 'missing' "$T/log" && ok "app missing: no service, logged" || bad "missing app"
echo apk > "$G/apps/dessert-linux.apk"; rm "$G/linux/dessert-linuxd"; : > "$T/log"; dessert_linux_select
[ -z "$DESSERT_LINUX_RC" ] && grep -q 'missing' "$T/log" && ok "binary missing: no service, logged" || bad "missing binary"

grep -q 'dessert_linux_select' "$U/hook.sh" && [ "$(grep -c '^\$DESSERT_LINUX_RC$' "$U/hook.sh")" = 1 ] && ok "hook.sh calls it and emits the block once" || bad "hook.sh wiring"
for f in "$U/install.sh" "$HERE/deploy_stick.sh" "$HERE/make_dessert86_image.sh" "$HERE/install_dualboot.sh"; do
  grep -E '^for d in .* linux( |;)' "$f" >/dev/null && ok "${f##*/} copies linux/" || bad "${f##*/} does not copy linux/"
done
[ -f "$U/linux/linux_check.sh" ] && ok "usb/linux/linux_check.sh is there" || bad "usb/linux/linux_check.sh"
[ -x "$U/linux/dessert-linuxd" ] && ok "usb/linux/dessert-linuxd is there, executable" || bad "usb/linux/dessert-linuxd"
[ -s "$U/apps/dessert-linux.apk" ] && ok "usb/apps/dessert-linux.apk is there" || bad "usb/apps/dessert-linux.apk"
[ -s "$U/apps/dessert-wayland.apk" ] && ok "usb/apps/dessert-wayland.apk is there" || bad "usb/apps/dessert-wayland.apk"
grep -q '^#LINUX_APPS=0' "$U/dessert.cfg" && ok "dessert.cfg documents LINUX_APPS" || bad "dessert.cfg"

[ "$fails" = 0 ] && echo "LINUX_RC_TEST_PASS ($n checks)" || { echo "LINUX_RC_TEST_FAIL ($fails of $n)"; exit 1; }
