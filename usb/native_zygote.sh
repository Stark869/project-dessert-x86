#!/system/bin/sh
# Keeps Android 17's second zygote switched off, and writes down what it has open if it runs all the same.
#   native_zygote.sh N       N = number of this start. Runs until Android ends (service dessert_nativezygote in hook.sh). Log: native-zygote.txt
#
# Google is trying out a second program that starts apps' helper processes: /system/bin/zygote_next ("Native Framework Prototype"). In kernels
# up to #46 none of its children lived, so Chrome and every web view stayed empty (why: see the first lines of hook.sh). That is repaired, and
# this is the second lock on the door:
#   - Android starts it with the system only when persist.zygote.zygote_next.start_on_boot is true;
#   - Android uses it only when the setting android_os/native_framework_prototype is true. Google can change settings from afar (Play services),
#     so it is looked at again every minute.
# An app that asks for such a helper by name can still start it (Chrome 157 can). What it had open then is what one needs to find a mistake.
# For tests (tools/test_native_zygote.sh): DESSERT_NZ_LOGDIR, DESSERT_NZ_PROC, DESSERT_NZ_SLEEP (seconds per round), DESSERT_NZ_TICKS (rounds).
dir=${DESSERT_NZ_LOGDIR:-/postinstall/dessert/logs/boot-$1}
proc=${DESSERT_NZ_PROC:-/proc}
out=$dir/native-zygote.txt
seen=" " dumps=0 failures=0 round=0 settled=

say() { echo "$(date +%T) $*" >> "$out"; }

switch_off() {
  now=$(device_config get android_os native_framework_prototype 2>/dev/null)
  [ "$now" = false ] && return 0
  if device_config put android_os native_framework_prototype false >/dev/null 2>&1; then
    say "the setting was '${now:-unknown}', set to false"
    return 0
  fi
  failures=$((failures + 1))
  [ $failures -gt 5 ] || say "the setting could not be changed yet, failed ($failures)"
  return 1
}

show() { # PID
  p=$proc/$1
  echo "== zygote_next pid $1, $(date +%T): $(tr '\0' ' ' < "$p/cmdline")"
  echo "SELinux: $(cat "$p/attr/current")"
  sed -n '/^Name:/p; /^PPid:/p; /^Uid:/p; /^FDSize:/p' "$p/status"
  echo "-- ls -l $p/fd"; ls -l "$p/fd"
  for info in "$p"/fdinfo/*; do
    [ -f "$info" ] && echo "fd ${info##*/}: $(tr '\n\t' '  ' < "$info")"
  done
  echo "-- ls -l /proc/1/fd (every service gets from init what is open there)"; ls -l "$proc/1/fd"
  getprop | grep zygote
}

mkdir -p "$dir"
say "started; /dev/null is $(ls -l /dev/null)"      # it has to be a device: "crw-rw-rw-", 1, 3
setprop persist.zygote.zygote_next.start_on_boot false
while :; do
  # every round until it has worked once, then each twelfth: a minute
  if [ -z "$settled" ] || [ $((round % 12)) = 0 ]; then switch_off && settled=1; fi
  for pid in $(pidof zygote_next); do
    case $seen in *" $pid "*) continue ;; esac
    [ $dumps -lt 8 ] || break                       # one that ends and starts all the time must not fill the volume
    seen="$seen$pid " dumps=$((dumps + 1))
    show "$pid" >> "$out" 2>&1
  done
  round=$((round + 1))
  [ "$round" != "${DESSERT_NZ_TICKS:-}" ] || break
  sleep "${DESSERT_NZ_SLEEP:-5}"
done
