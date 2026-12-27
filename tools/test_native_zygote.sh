#!/bin/sh
# Android's second zygote: usb/native_zygote.sh with pretended Android commands and a pretended /proc; its service in hook.sh; and /dev/null, which
# was an ordinary file once, so that no child of that zygote lived (HANDOFF.md, 2026-11-16).
# Run: sh tools/test_native_zygote.sh
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
check() { # WHAT COMMAND...
  what=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   $what"; else echo "FAIL $what"; failed=$((failed + 1)); fi
}

# --- the script ---
mkdir -p "$T/bin" "$T/proc/1/fd"
cat > "$T/bin/device_config" <<P
#!/bin/sh
[ ! -e $T/starting ] || exit 1                  # Android is not up yet
case \$1 in
  get) cat $T/\$2.\$3 2>/dev/null || echo null ;;
  put) echo \$4 > $T/\$2.\$3; echo "\$*" >> $T/puts ;;
esac
P
echo "echo \"\$1=\$2\" >> $T/properties" > "$T/bin/setprop"
echo "cat $T/running 2>/dev/null" > "$T/bin/pidof"
echo "echo '[zygote.zygote_next.server_ready]: [true]'" > "$T/bin/getprop"
chmod +x "$T"/bin/*
process() { # PID: a zygote_next that has /dev/null open as file 7
  p=$T/proc/$1; mkdir -p "$p/fd" "$p/fdinfo" "$p/attr"
  printf 'zygote_next\000--socket\000' > "$p/cmdline"; echo u:r:zygote_next:s0 > "$p/attr/current"
  printf 'Name:\tzygote_next\nUmask:\t0077\nPPid:\t1\nUid:\t0\t0\t0\t0\nFDSize:\t128\n' > "$p/status"
  ln -sf /dev/null "$p/fd/7"; printf 'pos:\t0\nflags:\t02\nmnt_id:\t9\n' > "$p/fdinfo/7"
}
FLAG=$T/android_os.native_framework_prototype
LOG=$T/log/native-zygote.txt
rounds() { # N: a new start of the script that ends after N rounds
  rm -f "$LOG" "$T/puts"
  PATH="$T/bin:$PATH" DESSERT_NZ_LOGDIR="$T/log" DESSERT_NZ_PROC="$T/proc" DESSERT_NZ_SLEEP=0 DESSERT_NZ_TICKS=$1 sh usb/native_zygote.sh 1
}
count() { grep -c "$1" "$LOG"; }

touch "$T/starting"; rounds 20
check "Android is not up: tried again, and at most 5 lines about it" test "$(count failed)" -ge 1 -a "$(count failed)" -le 5
check "it is not started with the system" grep -qx 'persist.zygote.zygote_next.start_on_boot=false' "$T/properties"
rm "$T/starting"; rounds 2
check "Android is up: the setting is false" grep -qx false "$FLAG"
rounds 30
check "it stays as it is when it is false" test ! -e "$T/puts"
echo true > "$FLAG"; rounds 1
check "somebody has switched it on: off again" grep -qx false "$FLAG"
check "... once, with a line in the log" test "$(wc -l < "$T/puts"):$(count "was 'true', set to false")" = 1:1
# Switched on while the script runs: after the round in which pidof is asked for the third time.
cat > "$T/bin/pidof" <<P
echo x >> $T/asked
[ \$(wc -l < $T/asked) != 3 ] || echo true > $FLAG
P
rounds 13
check "... also while it runs, within a minute (12 rounds)" test "$(cat "$FLAG"):$(count "was 'true', set to false")" = false:1
echo "cat $T/running 2>/dev/null" > "$T/bin/pidof"

process 4242; echo 4242 > "$T/running"; rounds 6
check "it runs all the same: written down once" test "$(count '^== zygote_next pid 4242')" = 1
for line in '^SELinux: u:r:zygote_next:s0' '^PPid:' '^FDSize:' '^-- ls -l .*/4242/fd' ' 7 -> /dev/null' '^fd 7: .*flags: 02' '^-- ls -l /proc/1/fd' 'zygote_next.server_ready'; do
  check "... with $line" grep -q -e "$line" "$LOG"
done
process 4243; echo "4242 4243" > "$T/running"; rounds 3
check "started again: the new one as well" test "$(count '^== zygote_next pid 4243')" = 1
for pid in $(seq 5001 5012); do process $pid; done; seq 5001 5012 > "$T/running"; rounds 3
check "it ends and starts all the time: 8 of them are enough" test "$(count '^== zygote_next pid')" = 8

# --- the service ---
service=$(sed -n '/^service dessert_nativezygote /,/^$/p' usb/hook.sh)
has() { echo "$service" | grep -q "$1"; }
check "hook.sh: the service gets the number of this start" has '^service dessert_nativezygote /system/bin/sh /postinstall/dessert/native_zygote.sh $N'
for line in 'user root' 'seclabel u:r:shell:s0' disabled oneshot; do check "hook.sh: ... $line" has "^ *$line$"; done
on_boot() { awk '/^on / { here = $0 == "on boot" } here' usb/hook.sh | grep -q 'start dessert_nativezygote'; }
check "hook.sh: started early (on boot)" on_boot
for f in usb/install.sh tools/deploy_stick.sh tools/make_dessert86_image.sh tools/install_dualboot.sh; do
  check "$f copies the script" grep -q 'native_zygote\.sh' $f
done
check "shell syntax" sh -n usb/native_zygote.sh

# --- /dev/null ---
# In stage0's empty /dev a "> /dev/null" makes a file. So nothing may write to /dev before the devices are made.
before=$(sed '/^mknod .*\/dev\/null c 1 3/,$d' usb/stage0_init.sh | sed '/^ *#/d')
check "stage0_init.sh makes it a device" grep -q '^mknod .*-m 666 /dev/null c 1 3' usb/stage0_init.sh
check "stage0_init.sh: nothing uses it before that" test "$(echo "$before" | grep -c '> */dev/\|/dev/null')" = 0
# hook.sh puts it right for kernels whose stage0 did it wrong, before anything else.
check "hook.sh: that is its first command" test "$(sed '/^ *#/d; /^ *$/d' usb/hook.sh | head -n 1)" = 'if [ ! -c /dev/null ]; then'
sed -n '/^if \[ ! -c \/dev\/null \]; then$/,/^fi$/p' usb/hook.sh | sed "s,/dev/,$T/dev/,g" > "$T/repair.sh"
mkdir "$T/dev"; echo file > "$T/dev/null"
(log() { echo "$*" >> "$T/repair.log"; }; . "$T/repair.sh") 2>/dev/null
if [ "$(id -u)" = 0 ]; then
  check "hook.sh: the file is replaced by the device" test -c "$T/dev/null"
else      # only root can make a device
  check "hook.sh: it could not be made: the file stays, nothing is left over" test -f "$T/dev/null" -a ! -e "$T/dev/.dessert-null"
  check "hook.sh: ... and the log says so" grep -q 'could not be recreated' "$T/repair.log"
fi

echo "$failed failed"
[ $failed = 0 ] && echo NATIVE_ZYGOTE_PASS
