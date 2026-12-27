#!/bin/sh
# Unit test of the user's own CPU limits (CPU_MAX_, CPU_TURBO_, CPU_EPP_ with BATTERY or AC): optimize.sh dessert_cpu_limits and hook.sh
# dessert_cpu_limits_config, against a fake /sys. No root, nothing on this machine is touched. Prints CPU_LIMITS_TEST_PASS.
#   sh tools/test_cpu_limits.sh        (also: busybox sh tools/test_cpu_limits.sh)
set -u
U=$(cd "$(dirname "$0")/.." && pwd)/usb
T=$(mktemp -d "${TMPDIR:-/tmp}/cpulim.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { fails=$((fails+1)); echo "FAIL $1"; }
is() { [ "$2" = "$3" ] && ok "$1" || bad "$1: got '$2', want '$3'"; }
block() { sed -n "/^# --- $2/,/^# --- end $3 ---/p" "$1" > "$T/b.sh"; [ -s "$T/b.sh" ] || { echo "FAIL: no block '$2' in $1"; exit 1; }; . "$T/b.sh"; }
block "$U/optimize.sh" "cpu limits" "cpu limits"
block "$U/optimize.sh" "power mode" "power mode"
block "$U/hook.sh" "cpu limits" "cpu limits"
log() { echo "$*" >> "$T/log"; }
PROPS=$T/props
getprop() { sed -n "s/^$1=//p" "$PROPS" | tail -n 1; }
setprop() { echo "$1=$2" >> "$PROPS"; }
CPUSYS=$T/cpu; CPUFREQ=$T/cpu/cpufreq; PSUPPLY=$T/ps; CPUSTATE=$T/st; KMSG=$T/kmsg
supply() { mkdir -p "$PSUPPLY/$1"; echo "$2" > "$PSUPPLY/$1/type"; [ "$3" = - ] || echo "$3" > "$PSUPPLY/$1/online"; [ -z "${4:-}" ] || echo "$4" > "$PSUPPLY/$1/scope"; }
mk() { # an Intel hybrid laptop on battery: policy0 up to 4.8 GHz, policy4 up to 3.6 GHz
  rm -rf "$T/cpu" "$T/ps" "$T/st"; : > "$PROPS"; : > "$KMSG"
  mkdir -p "$CPUFREQ" "$CPUSYS/intel_pstate"; echo 0 > "$CPUSYS/intel_pstate/no_turbo"
  for x in 0:4800000 4:3600000; do p=$CPUFREQ/policy${x%:*}; mkdir -p "$p"; f=${x#*:}
    echo $f > "$p/cpuinfo_max_freq"; echo $f > "$p/scaling_max_freq"; echo 400000 > "$p/cpuinfo_min_freq"; echo balance_performance > "$p/energy_performance_preference"; done
  supply BAT0 Battery -; supply AC Mains 0
}
limits() { setprop ro.dessert.cpu_limits_battery "$1"; setprop ro.dessert.cpu_limits_ac "$2"; }
now() { echo "$(cat "$CPUFREQ/policy0/scaling_max_freq") $(cat "$CPUFREQ/policy4/scaling_max_freq") $(cat "$CPUSYS/intel_pstate/no_turbo" 2>/dev/null) $(cat "$CPUFREQ/policy0/energy_performance_preference" 2>/dev/null)"; }
plug() { echo "$1" > "$PSUPPLY/AC/online"; dessert_cpu_limits; }
STOCK="4800000 3600000 0 balance_performance"

mk; limits "50 off power" "auto auto auto"; dessert_cpu_limits force
is "battery: half speed for each core type, no turbo, saving power" "$(now)" "2400000 1800000 1 power"
is "one line in the kernel log" "$(cat "$KMSG")" "dessert-cpu-limits: battery: wanted max 50, turbo off, EPP power; now 1800000 kHz/power, 2400000 kHz/power, turbo off"
plug 1; is "charger in, its set on auto: everything as it was" "$(now)" "$STOCK"
plug 0; is "charger out: the battery set again" "$(now)" "2400000 1800000 1 power"
: > "$KMSG"; dessert_cpu_limits; dessert_cpu_limits; is "other battery events do nothing" "$(cat "$KMSG")" ""

mk; limits "40 auto balance_power" "80 off performance"; dessert_cpu_limits force; is "both sets: battery" "$(now)" "1920000 1440000 0 balance_power"
plug 1; is "both sets: charger" "$(now)" "3840000 2880000 1 performance"
# without turbo intel_pstate reports a lower top speed: the share must stay one of the real top speed
echo 1900000 > "$CPUFREQ/policy0/cpuinfo_max_freq"; plug 0; is "the share is of the speed with turbo" "$(now)" "1920000 1440000 0 balance_power"

mk; limits "auto auto auto" "auto off auto"; dessert_cpu_limits force; is "battery set on auto: nothing written" "$(now) $(ls "$CPUSTATE" | grep -v top)" "$STOCK "
mk; echo 1 > "$CPUSYS/intel_pstate/no_turbo"; limits "auto off auto" "auto auto auto"; dessert_cpu_limits force; plug 1
is "turbo was already off before us (BIOS): not turned on" "$(cat "$CPUSYS/intel_pstate/no_turbo")" 1
mk; echo 2000000 > "$CPUFREQ/policy0/cpuinfo_min_freq"; limits "30 auto auto" "auto auto auto"; dessert_cpu_limits force; is "never under the CPU's lowest speed" "$(cat "$CPUFREQ/policy0/scaling_max_freq")" 2000000

mk; rm -r "$CPUSYS/intel_pstate"; echo 1 > "$CPUFREQ/boost"; limits "auto off auto" "auto auto auto"; dessert_cpu_limits force; is "AMD: boost off" "$(cat "$CPUFREQ/boost")" 0; plug 1; is "AMD: boost on again" "$(cat "$CPUFREQ/boost")" 1
mk; rm -r "$CPUSYS/intel_pstate" "$CPUFREQ"/policy*/energy_performance_preference; limits "50 off power" "auto auto auto"; dessert_cpu_limits force
grep -q 'now 1800000 kHz/no EPP, 2400000 kHz/no EPP, turbo: no switch' "$KMSG" && ok "CPU without turbo switch and EPP: the cap still works, and the log says so" || bad "old CPU: $(cat "$KMSG")"
mk; rm -r "$CPUFREQ"/policy*; limits "50 off power" "auto auto auto"; dessert_cpu_limits force; grep -q 'no cpufreq' "$KMSG" && ok "no cpufreq at all: no error" || bad "no cpufreq"

src() { dessert_on_ac && echo ac || echo battery; }
mk; is "on battery" "$(src)" battery
supply usb1 USB 1; is "USB-C charger" "$(src)" ac
supply usb1 USB 2; is "USB-C charger, programmable voltage" "$(src)" ac
supply usb1 USB 0; supply mouse Battery 1 Device; supply pad USB 1 Device; is "a mouse's own battery and cable don't count" "$(src)" battery
rm -r "$PSUPPLY"; mkdir "$PSUPPLY"; is "desktop without a battery" "$(src)" ac
supply mouse Battery - Device; is "desktop with a wireless mouse" "$(src)" ac

# with POWER_MODE: it sets the EPP too, and touches the laptop's profile
mk; PPSYS=$T/pp; d=$T/pp/class/platform-profile/platform-profile-0; mkdir -p "$d"; echo dell-pc > "$d/name"; echo "balanced cool quiet performance" > "$d/choices"; echo balanced > "$d/profile"
limits "50 auto performance" "auto auto auto"; dessert_cpu_limits force; dessert_power_mode quiet
is "POWER_MODE=quiet: the user's own EPP stays on top" "$(cat "$d/profile") $(now)" "quiet 2400000 1800000 0 performance"
plug 1; is "charger in: back to the EPP of POWER_MODE" "$(now)" "4800000 3600000 0 balance_power"
mk; echo balanced > "$d/profile"; dessert_power_mode quiet; is "no limits set: POWER_MODE as before" "$(now) $(ls "$T/st" 2>/dev/null)" "4800000 3600000 0 balance_power "

# hook.sh
: > "$T/log"; dessert_cpu_limits_config; is "all auto: no service, no property, no log" "$DESSERT_CPU_LIMITS_RC$(dessert_cpu_limits_props)$(cat "$T/log")" ""
CPU_MAX_BATTERY=60; CPU_TURBO_AC=off; CPU_EPP_AC='power; reboot'; dessert_cpu_limits_config
is "properties, with a bad value refused" "$(dessert_cpu_limits_props | tr '\n' ' ')" "ro.dessert.cpu_limits_battery=60 auto auto ro.dessert.cpu_limits_ac=auto off auto "
echo "$DESSERT_CPU_LIMITS_RC" | grep -q '^    seclabel u:r:shell:s0$' && ! echo "$DESSERT_CPU_LIMITS_RC" | grep -q '\$' && ok "init service: explicit seclabel, no \$" || bad "init service"
for k in MAX TURBO EPP; do for x in BATTERY AC; do
  for v in $(sed -n "/^#@option CPU_${k}_$x\$/,/^#CPU_/s/^#@values //p" "$U/dessert.cfg" | tr '|' '\n' | sed 's/=.*//; s/ //g'); do
    case $k in MAX) g=$(dessert_cpu_limits_set $v x x); g=${g%% *} ;; TURBO) g=$(dessert_cpu_limits_set x $v x); g=${g#* }; g=${g% *} ;; EPP) g=$(dessert_cpu_limits_set x x $v); g=${g##* } ;; esac
    [ "$g" = "$v" ] || bad "dessert.cfg offers CPU_${k}_$x=$v, hook.sh makes it $g"
  done
  sed -n "/^#@option CPU_${k}_$x\$/,/^#CPU_/p" "$U/dessert.cfg" | grep -qx '#@default auto' || bad "CPU_${k}_$x is not off by default"
done; done; ok "every choice in Toolbox is one hook.sh knows"
grep -q '^  dessert_cpu_limits_config$' "$U/hook.sh" && grep -q '^\$DESSERT_CPU_LIMITS_RC$' "$U/hook.sh" && grep -q '^  dessert_cpu_limits_props$' "$U/hook.sh" && ok "hook.sh: wired" || bad "hook.sh wiring"
sh -n "$U/hook.sh" && sh -n "$U/optimize.sh" && ok "sh -n" || bad "sh -n"
[ $fails = 0 ] && echo CPU_LIMITS_TEST_PASS || { echo "$fails FAILED"; exit 1; }
