#!/bin/sh
# usb/surface/iptsd-run.sh, which starts iptsd on Surface touch screens and touchpads: with a pretended /sys and pretended iptsd programs.
# Run: sh tools/test_iptsd_run.sh
set -u
cd "$(dirname "$0")/.." || exit 1
TOP=$PWD
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
check() { # WHAT COMMAND...
  what=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   $what"; else echo "FAIL $what"; [ ! -f "$LOG" ] || sed 's/^/     /' "$LOG"; failed=$((failed + 1)); fi
}
not() { ! "$@"; }

# computer NAME: an empty one, with a stick whose iptsd accepts everything (REFUSE=1: nothing, as when the size of the screen is unknown)
computer() {
  C=$T/$1; STICK=$C/stick; LOG=$STICK/logs/boot-1/iptsd.txt
  mkdir -p "$C/sys/class/hidraw" "$STICK/surface" "${LOG%/*}"
  cat > "$STICK/surface/iptsd-check-device" <<P
#!/bin/sh
echo "\$* with \${IPTSD_CONFIG_FILE##*/}" >> $C/asked
[ ${REFUSE:-0} = 0 ] || { echo "[error] apps: InvalidScreenSize"; exit 1; }
P
  cat > "$STICK/surface/iptsd" <<P
#!/bin/sh
echo "\$* with \${IPTSD_CONFIG_FILE##*/}" >> $C/started
P
  chmod +x "$STICK/surface/iptsd" "$STICK/surface/iptsd-check-device"
}
device() { # hidrawN BUS:VENDOR:PRODUCT NAME, as the kernel writes them
  mkdir -p "$C/sys/class/hidraw/$1/device"
  printf 'DRIVER=x\nHID_ID=%s\nHID_NAME=%s\n' "$2" "$3" > "$C/sys/class/hidraw/$1/device/uevent"
}
go() { # [VARIABLE=VALUE...]
  env DESSERT_G="$STICK" DESSERT_SYS="$C/sys" DESSERT_DEV=/dev DESSERT_IDC="$C/idc" DESSERT_SLEEP=0 "$@" sh usb/surface/iptsd-run.sh 1
  result=$?
}

# --- one line for each Surface: what it has besides, its touch device, and what iptsd has to be started with ---
other() { case $1 in
  camera)   device "$2" 0003:000004F2:0000B6B7 "USB Camera" ;;
  cover)    device "$2" 0003:0000045E:000007E8 "Microsoft Surface Type Cover" ;;
  keyboard) device "$2" 0019:0000045E:000009AE "Microsoft Surface 045E:09AE" ;;
  touchpad) device "$2" 0019:0000045E:000009AF "Microsoft Surface 045E:09AF" ;;
  sensors)  device "$2" 0019:0000045E:0000005D "Microsoft Surface 045E:005D" ;;
esac; }
while IFS='|' read -r name others id hidname kind config; do
  [ -n "$name" ] || continue
  computer "$(echo "$name" | tr -d ' ()')"
  n=0
  for o in $others; do
    if [ $o = TOUCH ]; then device hidraw$n "$id" "$hidname"; node=/dev/hidraw$n; else other $o hidraw$n; fi
    n=$((n + 1))
  done
  go DESSERT_ONCE=1
  check "$name: iptsd runs on $node with $config" test "$result:$(cat "$C/started")" = "0:$node with $config"
  check "$name: asked about that device only, as a $kind, with the same configuration" test "$(cat "$C/asked")" = "--type $kind $node with $config"
  check "$name: the log has iptsd's result" grep -q 'iptsd exited rc=0' "$LOG"
  check "$name: $config is on the stick" test -f usb/surface/$config
done <<'LIST'
Surface Laptop 7|camera TOUCH|0018:0000045E:00000C9F|MSHW0264:00 045E:0C9F|touchpad|iptsd.conf
Surface Pro 5|cover camera TOUCH|0000:0000045E:0000001F|IPTS 045E:001F|touchscreen|iptsd-surface-pro-5.conf
Surface Pro 5 (older id, small letters)|TOUCH|0044:00001b96:0000001f|IPTS 1B96:001F|touchscreen|iptsd-surface-pro-5.conf
Surface Laptop 1|TOUCH|0000:00001B96:00000979|IPTS 1B96:0979 Touchscreen|touchscreen|iptsd-surface-laptop-1.conf
Surface Laptop 3|TOUCH keyboard touchpad|0000:0000045E:00000984|IPTS 045E:0984|touchscreen|iptsd-surface-laptop-3.conf
Surface Laptop 3 (0983)|TOUCH|0000:0000045E:00000983|IPTS 045E:0983|touchscreen|iptsd-surface-laptop-3.conf
Surface Pro 7|TOUCH|0000:0000045E:0000099F|IPTS 045E:099F|touchscreen|iptsd-surface-laptop-3.conf
Surface Pro 8|cover TOUCH|0001:0000045E:00000C37|Intel Touch Host Controller|touchscreen|iptsd.conf
Surface Pro 9|TOUCH sensors|0001:0000045E:00000C52|Intel Touch Host Controller|touchscreen|iptsd.conf
LIST

# --- when it must not start ---
computer longer-id; device hidraw0 0044:00001B96:0000001F0 "something else"; go DESSERT_WAIT=0
check "an id that only begins like a known one is another device" test ! -e "$C/asked" -a ! -e "$C/started"

computer another; other camera hidraw0; go DESSERT_WAIT=0
check "another computer: ends by itself, without an error" test "$result" = 0 -a ! -e "$C/started"
check "... and says so" grep -q 'giving up' "$LOG"

REFUSE=1; computer refused; device hidraw2 0000:0000045E:0000001F "IPTS 045E:001F"; go DESSERT_ONCE=1
check "iptsd refuses the device: not started, an error" test "$result" = 1 -a ! -e "$C/started"
check "... with iptsd's reason in the log" grep -q InvalidScreenSize "$LOG"
computer refused-again; device hidraw2 0000:0000045E:0000001F "IPTS 045E:001F"; go DESSERT_WAIT=6 DESSERT_SLEEP=3; REFUSE=0
check "refused again and again: asked more than once" test "$(wc -l < "$C/asked")" -gt 1
check "... the reason is in the log once" test "$(grep -c InvalidScreenSize "$LOG")" = 1
check "... and at the end which device it was" grep -q 'giving up: iptsd-check-device refused /dev/hidraw2' "$LOG"
check "... without an error" test "$result" = 0

computer no-programs; rm "$STICK/surface/iptsd" "$STICK/surface/iptsd-check-device"; go DESSERT_WAIT=0
check "iptsd is not on the stick: no error, and the log says so" test "$result:$(grep -c 'MISSING from this install' "$LOG")" = 0:1

# --- what goes with it ---
LOG=
for f in iptsd iptsd-check-device; do      # they were missing from updates until 2026-12-24, and no Surface had touch
  check "usb/surface/$f can be started" test -x "$TOP/usb/surface/$f"
  check "usb/surface/$f is in git" git ls-files --error-unmatch usb/surface/$f
done
service=$(sed -n '/^service dessert_iptsd /,/^$/p' usb/hook.sh)
check "hook.sh: the service runs once; init does not start it again where there is no Surface" test "$(echo "$service" | grep -c '^ *oneshot$')" = 1
check "hook.sh: it is started" grep -q 'start dessert_iptsd' usb/hook.sh
check "hook.sh: Android takes the first Surface Laptop's device for a touch screen" grep -q 'dessert_idc $L/touchscreen.idc 1b96 0979' usb/hook.sh
check "hook.sh: ... by this line" grep -q 'touch.deviceType = touchScreen' usb/hook.sh
check "shell syntax" sh -n usb/surface/iptsd-run.sh

echo "$failed failed"
[ $failed = 0 ] && echo IPTSD_RUN_TEST_PASS
