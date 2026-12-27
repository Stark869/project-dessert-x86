#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
# usb/surface/sleep-guard.sh on a made-up Surface: folders instead of /sys, /proc and /data, and scripts instead of Android's commands.
#   tools/test_sleep_guard.sh [SCRIPT]
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT=${1:-$HERE/usb/surface/sleep-guard.sh}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
is() { # is "what" FOUND EXPECTED
  if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: '$2' instead of '$3'"; failed=1; fi
}

# ---- Android's commands ----
mkdir -p "$T/bin" "$T/settings"
cat > "$T/bin/settings" <<'S'
#!/bin/bash
[ "$1" = --user ] && { u=$2; shift 2; } || u=0
f=$T/settings/$u.$2.$3
case $1 in put) echo "$4" > "$f";; get) cat "$f" 2>/dev/null || echo null;; delete) rm -f "$f";; esac
S
echo 'echo 10' > "$T/bin/am"; echo 'echo "$*" >> $T/cmd.log' > "$T/bin/cmd"; echo : > "$T/bin/chcon"; echo 'cat $T/pids 2>/dev/null' > "$T/bin/pidof"
chmod +x "$T"/bin/*; export T; export PATH=$T/bin:$PATH

R=$T/root
C=$R/sys/devices/system/cpu
APP=$R/data/user/10/com.dessert.surfacepower
L=$R/sys/class/backlight/intel_backlight
new() { # new MODEL
  rm -rf "$R" "$T"/settings/* "$T/cmd.log" "$T/pids"
  mkdir -p "$R"/{sys/class/dmi/id,sys/power,sys/firmware/acpi,sys/class/input/input3,sys/class/power_supply/BAT1,proc/acpi/button/lid/LID0,data/local/tmp} \
    "$C"/{cpu0,cpu1}/cpufreq "$C/intel_pstate" "$L" "$APP" "$R/sys/class/drm/card0-eDP-1" "$R/sys/bus/serial/devices/serial0-0" "$R/sys/bus/serial/drivers/surface_serial_hub"
  echo "$1" > "$R/sys/class/dmi/id/product_name"; : > "$R/sys/power/wake_lock"
  for c in cpu0 cpu1; do for f in scaling_governor scaling_max_freq energy_performance_preference; do echo x > "$C/$c/cpufreq/$f"; done; done
  echo 1500000 > "$C/cpu0/cpufreq/scaling_cur_freq"; echo 2500000 > "$C/cpu1/cpufreq/scaling_cur_freq"
  echo x > "$C/intel_pstate/no_turbo"; echo x > "$C/intel_pstate/max_perf_pct"; echo x > "$R/sys/firmware/acpi/platform_profile"
  echo "state:      open" > "$R/proc/acpi/button/lid/LID0/state"; echo On > "$R/sys/class/drm/card0-eDP-1/dpms"
  echo 30000 > "$L/brightness"; echo 0 > "$L/bl_power"; echo 1 > "$R/sys/class/input/input3/inhibited"
  echo 77 > "$R/sys/class/power_supply/BAT1/capacity"; echo "Not charging" > "$R/sys/class/power_supply/BAT1/status"
  echo "acpi:MSHW0084:MSHW0084:" > "$R/sys/bus/serial/devices/serial0-0/modalias"; : > "$R/sys/bus/serial/drivers/surface_serial_hub/bind"
}
# go ROUNDS [COMMANDS]: run the script; the commands are run before round 2
go() {
  if [ $# = 2 ]; then export CHANGE=$2; else export CHANGE=:; fi
  printf '#!/bin/bash\nn=$(cat $T/slept 2>/dev/null || echo 0); echo $((n+1)) > $T/slept; [ $n = 0 ] && eval "$CHANGE"; exit 0\n' > "$T/bin/sleep"; chmod +x "$T/bin/sleep"
  rm -f "$T/slept"
  ROOT=$R ROUNDS=$1 SLEEP=$T/bin/sleep ${SHELL_UNDER_TEST:-sh} "$SCRIPT"
}
cpu() { echo $(cat "$C"/cpu0/cpufreq/{energy_performance_preference,scaling_governor,scaling_max_freq} "$C"/intel_pstate/{no_turbo,max_perf_pct} "$R/sys/firmware/acpi/platform_profile"); }
export R C APP L

new "Latitude 7320"; go 1
is "another laptop: nothing is touched" "$(cpu)" "x x x x x x"

new "Surface Laptop, 7th Edition"; go 1
is "the usual profile at first" "$(cpu)" "balance_performance powersave 3800000 0 85 balanced"
is "it is kept awake" "$(cat "$R/sys/power/wake_lock")" dessert_nos2idle
is "all processors" "$(cat "$C/cpu1/cpufreq/scaling_max_freq")" 3800000
is "the app learns the profile" "$(cat "$APP/files/desired_profile.txt")" balance_performance
is "the app's state file" "$(cat "$APP/files/status.prop")" "active_profile=balance_performance
applied_epp=balance_performance
governor=powersave
cpu0_freq_mhz=2000
max_core_freq_mhz=2500
scaling_max_freq_mhz=3800
lid_state=open
sleep_guard=active
battery_capacity=77
battery_status=Not charging"
is "nothing is left over" "$(ls "$APP/files")" "desired_profile.txt
status.prop"
is "the keyboard's driver is asked again" "$(cat "$R/sys/bus/serial/drivers/surface_serial_hub/bind")" serial0-0
is "the lid switch is Android's" "$(cat "$T/settings/0.global.lid_behavior")" 1

new "Surface Pro 8"; go 1
is "Surface Pro 8: may sleep" "$(cat "$R/sys/power/wake_lock")" ""

for want in "power powersave 1200000 1 30 low-power" "balance_power powersave 2200000 1 55 balanced" "performance performance 4900000 0 100 performance"; do
  new "Surface Laptop"; go 2 "echo ${want%% *} > \$APP/files/desired_profile.txt"
  is "chosen in the app: ${want%% *}" "$(cpu)" "$want"
  is "  and remembered" "$(cat "$R/data/local/tmp/dessert_surface_power_profile")" "${want%% *}"
done
echo balance_power > "$APP/files/desired_profile.txt"; go 1
is "chosen while the script did not run" "$(cpu | cut -d' ' -f1)" balance_power
new "Surface Laptop"; go 2 'echo nonsense > $APP/files/desired_profile.txt'
is "nonsense is ignored" "$(cpu | cut -d' ' -f1)" balance_performance
new "Surface Laptop"; go 2 'echo 120 > $APP/files/desired_refresh.txt'
is "refresh rate chosen in the app" "$(cat "$T/settings/10.system.peak_refresh_rate" "$T/settings/0.system.peak_refresh_rate" | xargs)" "120.0 120.0"

# Battery Saver
new "Surface Laptop"; echo 1 > "$T/settings/0.global.low_power"; go 1
is "Battery Saver: lowest profile" "$(cpu | cut -d' ' -f1)" power
is "Battery Saver: 60 Hz" "$(cat "$T/settings/10.system.peak_refresh_rate")" 60.0
is "Battery Saver is not the choice" "$(cat "$R/data/local/tmp/dessert_surface_power_profile")" balance_performance
go 1; is "started again meanwhile: still not the choice" "$(cat "$R/data/local/tmp/dessert_surface_power_profile")" balance_performance
new "Surface Laptop"; echo 1 > "$T/settings/0.global.low_power"; echo 120.0 > "$T/settings/10.system.peak_refresh_rate"
go 2 'echo 0 > $T/settings/0.global.low_power'
is "Battery Saver off: profile back" "$(cpu | cut -d' ' -f1)" balance_performance
is "Battery Saver off: refresh rate back" "$(cat "$T/settings/10.system.peak_refresh_rate")" 120.0
new "Surface Laptop"; echo 1 > "$T/settings/0.global.low_power"; go 2 'echo 0 > $T/settings/0.global.low_power'
is "Battery Saver off: Android's own refresh rate back" "$(ls "$T/settings" | grep -c peak)" 0
new "Surface Laptop"; echo 1 > "$T/settings/0.global.low_power"; go 2 'echo null > $T/settings/0.global.low_power'
is "Battery Saver: a failed question changes nothing" "$(cpu | cut -d' ' -f1)" power

# lid
new "Surface Laptop"; go 2 'echo "state: closed" > $R/proc/acpi/button/lid/LID0/state'
is "lid closed: lowest profile" "$(cpu | cut -d' ' -f1)" power
is "lid closed: the choice stays" "$(grep active_ "$APP/files/status.prop")" "active_profile=balance_performance"
new "Surface Laptop"; echo Off > "$R/sys/class/drm/card0-eDP-1/dpms"; go 1
is "screen off is like lid closed" "$(cpu | cut -d' ' -f1)" power
echo "state: closed" > "$R/proc/acpi/button/lid/LID0/state"
go 2 'echo On > $R/sys/class/drm/card0-eDP-1/dpms; echo "state: open" > $R/proc/acpi/button/lid/LID0/state; echo 0 > $L/brightness; echo 4 > $L/bl_power; echo 1 > $R/sys/class/input/input3/inhibited'
is "lid opens: profile, input, light" "$(cpu | cut -d' ' -f1) $(cat "$R/sys/class/input/input3/inhibited" "$L/bl_power" "$L/brightness" | xargs)" "balance_performance 0 0 30000"
is "lid opens: Android wakes up" "$(cat "$T/cmd.log")" "power wakeup"

# touch: a process that still has the old device open is ended, another one is not
new "Surface Laptop"
/bin/sleep 60 & a=$!; /bin/sleep 60 & b=$!; echo $a $b > "$T/pids"
mkdir -p "$R/proc/$a/fd" "$R/proc/$b/fd"; ln -s "/dev/hidraw0 (deleted)" "$R/proc/$a/fd/5"; ln -s /dev/hidraw1 "$R/proc/$b/fd/5"
go 1; /bin/sleep 0.1
is "iptsd with a lost device is ended, the other stays" "$(kill -0 $a 2>/dev/null && echo a)$(kill -0 $b 2>/dev/null && echo b)" b
kill $b 2>/dev/null; wait 2>/dev/null

[ $failed = 0 ] && echo SLEEP_GUARD_TEST_PASS || echo SLEEP_GUARD_TEST_FAIL
exit $failed
