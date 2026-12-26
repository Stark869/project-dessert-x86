#!/system/bin/sh
# sleep-guard.sh -- runs all the time on Microsoft Surface laptops (service dessert_sleep_guard in hook.sh). Once a second:
#
#   sleep        The Surface Laptop 7 does not wake up from deep sleep, so it is kept awake, and saves power with the lid closed instead.
#                (The Surface Pro 8 sleeps properly and is left alone.)
#   lid          When it opens: screen, brightness and input devices are brought back.
#   power        One of four power profiles, chosen in the "Surface Power" app (com.dessert.surfacepower, a separate download).
#   battery saver   Android's Battery Saver also means the lowest profile and 60 Hz, and everything back afterwards.
#   touch        iptsd is ended when the touch screen's device was replaced during sleep; iptsd-run.sh starts it again.
#
# The app and this script talk through files in the app's folder: desired_profile.txt and desired_refresh.txt (both sides write them, the
# app reads them back to show what is chosen), and status.prop, which only this script writes.
#
# Tests: tools/test_sleep_guard.sh, with ROOT as a made-up / and ROUNDS as the number of rounds.
ROOT=${ROOT:-}
CPU=$ROOT/sys/devices/system/cpu
LIGHT=$ROOT/sys/class/backlight/intel_backlight
APPS="$ROOT/data/user/10/com.dessert.surfacepower $ROOT/data/user/0/com.dessert.surfacepower"

model=$(cat $ROOT/sys/class/dmi/id/product_name 2>/dev/null)
case $model in *[Ss][Uu][Rr][Ff][Aa][Cc][Ee]*) ;; *) exit 0;; esac

# first word of a file, or nothing
first() { [ -r "$1" ] && read -r first_ _ < "$1" 2>/dev/null; echo "${first_:-}"; first_=; }
# write VALUE FILE...: to every one of them that is there
write() { value=$1; shift; for file; do [ -e "$file" ] && echo "$value" > "$file"; done 2>/dev/null; }

# ---- the app's files ----

# put NAME TEXT: into the folder of every user who has the app, owned by the app and with its SELinux label. By renaming, so that the app
# never reads half a file.
put() {
  for app in $APPS; do
    [ -d $app ] || continue
    mkdir -p $app/files
    echo "$2" > $app/files/$1.new
    chmod 666 $app/files/$1.new; chmod 777 $app/files
    chown "$(stat -c %u:%g $app)" $app/files $app/files/$1.new
    chcon --reference=$app $app/files $app/files/$1.new
    mv -f $app/files/$1.new $app/files/$1
  done 2>/dev/null
}
# what somebody chose in the app and is not NOW yet
asked() { # asked NAME NOW ALLOWED...
  name=$1 now=$2; shift 2
  for app in $APPS; do
    wish=$(first $app/files/$name)
    for allowed; do [ "$wish" = "$allowed" ] && [ "$wish" != "$now" ] && { echo "$wish"; return; }; done
  done
}

# ---- power profiles: named after the processor's own "energy performance preference" ----

PROFILES="power balance_power balance_performance performance"

# highest frequency in kHz, turbo off, percent of full speed, governor, the firmware's profile
settings_of() {
  case $1 in
    power)         echo 1200000 1 30 powersave low-power;;
    balance_power) echo 2200000 1 55 powersave balanced;;
    performance)   echo 4900000 0 100 performance performance;;
    *)             echo 3800000 0 85 powersave balanced;;
  esac
}
in_force=
use_profile() {
  in_force=$1
  set -- $(settings_of $1)
  write $4 $CPU/cpu*/cpufreq/scaling_governor
  # turbo has to be on before a frequency above the normal ones is accepted, and may only go off after they are lowered
  [ $2 = 0 ] && write 0 $CPU/intel_pstate/no_turbo
  write $3 $CPU/intel_pstate/max_perf_pct
  write $1 $CPU/cpu*/cpufreq/scaling_max_freq
  [ $2 = 1 ] && write 1 $CPU/intel_pstate/no_turbo
  write $in_force $CPU/cpu*/cpufreq/energy_performance_preference     # after the governor, which resets it
  write $5 $ROOT/sys/firmware/acpi/platform_profile
}

# where the choice survives a restart: the KernelSU module's file, if somebody still has that
SAVED=$ROOT/data/adb/modules/dessert_surface_touchpad_fix/active_profile
[ -f $SAVED ] || SAVED=$ROOT/data/local/tmp/dessert_surface_power_profile
choose_profile() {
  profile=$1
  echo $1 > $SAVED; chmod 666 $SAVED
  put desired_profile.txt $1
} 2>/dev/null

# ---- refresh rate ----

android_user() { user=$(am get-current-user 2>/dev/null | tr -dc 0-9); echo ${user:-10}; }
# use_refresh 60|120, or "" for Android's own choice
use_refresh() {
  refresh=$1
  user=$(android_user)
  for u in $user $([ $user = 0 ] || echo 0); do
    if [ -n "$1" ]; then settings --user $u put system peak_refresh_rate $1.0
    else settings --user $u delete system peak_refresh_rate; fi
  done > /dev/null 2>&1
  if [ -n "$1" ]; then put desired_refresh.txt $1
  else for app in $APPS; do rm -f $app/files/desired_refresh.txt; done; fi
}
# as set in Android's settings
refresh_now() {
  case $(settings --user $(android_user) get system peak_refresh_rate 2>/dev/null) in 60|60.*) echo 60;; 120|120.*) echo 120;; esac
}

# ---- one round ----

battery_saver() {
  case $(settings get global low_power 2>/dev/null) in   # anything else is a failed question, not an answer
    1) [ $saving = 1 ] && return
       saving=1 profile_before=$profile refresh_before=${refresh:-$(refresh_now)}
       profile=power; put desired_profile.txt power
       use_refresh 60;;
    0) [ $saving = 1 ] || return
       saving=0
       profile=$profile_before; put desired_profile.txt $profile
       use_refresh "$refresh_before";;
  esac
}

app_wishes() {
  wish=$(asked desired_refresh.txt "$refresh" 60 120)
  [ -n "$wish" ] && { use_refresh $wish; refresh_before=$wish; }
  wish=$(asked desired_profile.txt $profile $PROFILES)
  [ -n "$wish" ] && { choose_profile $wish; profile_before=$wish; }
  for app in $APPS; do [ -d $app ] && [ ! -f $app/files/desired_profile.txt ] && put desired_profile.txt $profile; done
}

lid() {
  now=open
  grep -q closed $ROOT/proc/acpi/button/lid/*/state 2>/dev/null && now=closed
  for screen in $ROOT/sys/class/drm/card*-eDP-*/dpms; do [ "$(first $screen)" = Off ] && now=closed; break; done
  level=$(first $LIGHT/brightness)
  [ "${level:-0}" -gt 100 ] && brightness=$level
  if [ $now = closed ]; then
    [ $in_force = power ] || use_profile power
  elif [ $lid = closed ]; then
    use_profile $profile
    write 0 $ROOT/sys/class/input/input*/inhibited
    cmd power wakeup > /dev/null 2>&1
    write 0 $LIGHT/bl_power
    [ "$(first $LIGHT/brightness)" = 0 ] && write $brightness $LIGHT/brightness
  elif [ $in_force != $profile ] || [ "$(first $CPU/cpu0/cpufreq/energy_performance_preference)" != $profile ]; then
    use_profile $profile          # another choice, or somebody else changed it
  fi
  lid=$now
}

lost_touch() {
  for pid in $(pidof iptsd 2>/dev/null); do
    case $(ls -l $ROOT/proc/$pid/fd 2>/dev/null) in *"/dev/hidraw"*"(deleted)"*) kill -9 $pid;; esac
  done
}

status() {
  sum=0 count=0 highest=0
  for file in $CPU/cpu*/cpufreq/scaling_cur_freq; do
    mhz=$(first $file); mhz=$(( ${mhz:-0} / 1000 ))
    [ $mhz -gt 0 ] || continue
    sum=$((sum + mhz)) count=$((count + 1))
    [ $mhz -gt $highest ] && highest=$mhz
  done
  limit=$(first $CPU/cpu0/cpufreq/scaling_max_freq)
  for battery in $ROOT/sys/class/power_supply/BAT*; do break; done
  charge=$(first $battery/capacity)
  charging=$(cat $battery/status 2>/dev/null)
  put status.prop "active_profile=$profile
applied_epp=$(first $CPU/cpu0/cpufreq/energy_performance_preference)
governor=$(first $CPU/cpu0/cpufreq/scaling_governor)
cpu0_freq_mhz=$((sum / (count ? count : 1)))
max_core_freq_mhz=$highest
scaling_max_freq_mhz=$(( ${limit:-0} / 1000 ))
lid_state=$lid
sleep_guard=active
battery_capacity=${charge:-100}
battery_status=${charging:-Unknown}"
}

# ---- start ----

# the app reads some of these itself
chmod 644 $CPU/cpu*/cpufreq/energy_performance_preference $CPU/cpu*/cpufreq/scaling_* $CPU/intel_pstate/* $ROOT/sys/firmware/acpi/platform_profile \
  $ROOT/sys/class/power_supply/*/capacity $ROOT/sys/class/power_supply/*/status $ROOT/sys/class/power_supply/*/*_now 2>/dev/null

# After a restart without power off the Surface Aggregator (keyboard, battery) sometimes answers too late, and its driver has given up.
HUB=$ROOT/sys/bus/serial/drivers/surface_serial_hub/bind
for device in $ROOT/sys/bus/serial/devices/*; do
  [ -w $HUB ] && [ ! -e $device/driver ] || continue
  case $(first $device/modalias) in
    acpi:MSHW0084:*) for try in 1 2 3; do echo ${device##*/} 2>/dev/null > $HUB && break; sleep 2; done;;
  esac
done

settings put global lid_behavior 1 > /dev/null 2>&1

lid=open saving=0 brightness=26786 refresh= refresh_before= profile_before=
profile=$(first $SAVED)
# what was chosen in the app while this script was not running; not with Battery Saver on, whose profile would be in there
[ "$(settings get global low_power 2>/dev/null)" = 1 ] || profile=$(asked desired_profile.txt "$profile" $PROFILES | grep . || echo "$profile")
case " $PROFILES " in *" ${profile:-none} "*) ;; *) profile=balance_performance;; esac
choose_profile $profile
use_profile $profile

while [ "${ROUNDS:-1}" -gt 0 ]; do
  [ "$model" = 'Surface Pro 8' ] || echo dessert_nos2idle 2>/dev/null > $ROOT/sys/power/wake_lock
  battery_saver
  lost_touch
  app_wishes
  lid
  status
  [ -n "${ROUNDS:-}" ] && ROUNDS=$((ROUNDS - 1))
  [ "${ROUNDS:-1}" = 0 ] || ${SLEEP:-sleep} 1
done
