#!/bin/sh
# Shell unit test of the CPU power / temperature pieces (ported from itakosu55/gbos-x86-dynabook cba560b, HANDOFF.md 2026-11-30), against fake sysfs trees (no root, nothing touches the machine):
#   dessert_long_modaliases (usb/hwdetect.sh)   modules that busybox modprobe cannot match on a long modalias (x86_pkg_temp_thermal, dell_laptop)
#   dessert_cpu_power       (usb/optimize.sh)   governor/EPP hand-back to Google's powertool, software-rendering "performance"
#   dessert_thermal_config  (usb/hook.sh)       the thermal HAL config, only with an x86_pkg_temp zone
# plus the packaging and dessert.rc wiring around them.
#   sh tools/test_power.sh        (also: busybox sh tools/test_power.sh)
# Each function is pulled out of its script between its marker comments, so what is tested is what boots. Prints POWER_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
U=$HERE/../usb
T=$(mktemp -d "${TMPDIR:-/tmp}/power.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0; n=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
block() { # file start-marker end-marker
  sed -n "/^# --- $2/,/^# --- $3 ---/p" "$1" > "$T/block.sh"
  [ -s "$T/block.sh" ] || { echo "FAIL: marker block '$2' not found in $1"; exit 1; }
  . "$T/block.sh"
}

# ---------------------------------------------------------------- long modaliases
block "$U/hwdetect.sh" "long modaliases" "end long modaliases"
# Alias lines as depmod writes them for kernel 6.18.21-dessert-whl (usb/modules/.../modules.alias).
cat > "$T/modules.alias" <<'EOF'
alias cpu:type:x86,ven0000fam*mod*:feature:*01C6* x86_pkg_temp_thermal
alias cpu:type:x86,ven0000fam0006mod00BA:feature:* intel_rapl_common
alias cpu:type:x86,ven0000fam0006mod008C:feature:* intel_rapl_common
alias dmi:*:[bs]vnD[Ee][Ll][Ll]*:* dcdbas
alias dmi*:svn*DellInc.*:ct*10*: dell_laptop
alias dmi*:svn*DellInc.*:ct*31*: dell_laptop
alias pci:v00008086d0000A0E8sv*sd*bc*sc*i* intel_lpss_pci
alias acpi*:INT3400:* int3400_thermal
EOF
MODALIASES_FILE=$T/modules.alias
feat=",0000"; i=1; while [ $i -lt 120 ]; do feat="$feat,$(printf '%04X' $i)"; i=$((i+1)); done
CPU_RPL="cpu:type:x86,ven0000fam0006mod00BA:feature:$feat,01C6,01C7,"   # Raptor Lake-P, ~650 characters
CPU_NOPTS="cpu:type:x86,ven0000fam0006mod008C:feature:$feat,"           # Tiger Lake without package thermal status (test only)
DMI_DELL="dmi:bvnDellInc.:bvr1.31.0:bd06/05/2024:br1.31:svnDellInc.:pnVostro3400:pvr:rvnDellInc.:rn0ABCDE:rvrA00:cvnDellInc.:ct10:cvr:sku0A20:"
PCI="pci:v00008086d0000A0E8sv00001179sd00000001bc0Csc80i00"
ACPI="acpi:INT3400:"
got=$(printf '%s\n' "$CPU_RPL" "$DMI_DELL" "$PCI" "$ACPI" | dessert_long_modaliases | tr '\n' ' ')
[ "$got" = "intel_rapl_common x86_pkg_temp_thermal " ] && ok "long CPU modalias -> $got(DMI left to dessert_dmi_modules)" || bad "long CPU + DMI modaliases: got '$got'"
got=$(printf '%s\n' "$CPU_NOPTS" | dessert_long_modaliases | tr '\n' ' ')
[ "$got" = "intel_rapl_common " ] && ok "CPU without feature 01C6 -> $got(no x86_pkg_temp_thermal)" || bad "CPU without 01C6: got '$got'"
got=$(printf '%s\n' "$PCI" "$ACPI" | dessert_long_modaliases)
[ -z "$got" ] && ok "short modaliases are left to busybox modprobe" || bad "short modaliases: got '$got'"
[ ${#PCI} -le 55 ] && [ ${#CPU_RPL} -gt 55 ] && ok "fixture lengths (pci ${#PCI}, cpu ${#CPU_RPL} characters)" || bad "fixture lengths"
grep -q 'dessert_long_modaliases' "$U/hwdetect.sh" && grep -q 'modprobe -a -q -b \$DESSERT_LONG_MODS' "$U/hwdetect.sh" \
  && ok "dessert_coldplug_pass loads them by name, blacklist applied (-b)" || bad "dessert_coldplug_pass does not use dessert_long_modaliases"
# dessert_hwdetect runs "dessert_coldplug && dessert_wait_devices": a trailing "[ -n ... ] && log" would return 1 when nothing matched.
for fn in dessert_coldplug; do
  sed -n "/^$fn() {/,/^}/p" "$U/hwdetect.sh" | tail -n 2 | head -n 1 | grep -q '^  return 0$' \
    && ok "$fn ends with return 0" || bad "$fn does not end with return 0 (dessert_wait_devices would be skipped)"
done

# ---------------------------------------------------------------- CPU governor / EPP
block "$U/optimize.sh" "cpu power" "end cpu power"
KMSG=$T/kmsg
# fake cpufreq: $1 = driver, $2 = governor, $3 = EPP ("-" = the driver has no EPP), $4 = available governors, $5 = number of policies
mkcpu() {
  rm -rf "$T/cpufreq" "$KMSG"; i=0
  while [ $i -lt ${5:-4} ]; do
    p=$T/cpufreq/policy$i; mkdir -p "$p"
    echo "$1" > "$p/scaling_driver"; echo "$2" > "$p/scaling_governor"; echo "$4" > "$p/scaling_available_governors"
    [ "$3" = - ] || echo "$3" > "$p/energy_performance_preference"
    i=$((i+1))
  done
  CPUFREQ=$T/cpufreq
}
state() { # every policy's governor/EPP, de-duplicated
  for p in "$T"/cpufreq/policy*; do echo "$(cat "$p/scaling_governor")/$(cat "$p/energy_performance_preference" 2>/dev/null || echo -)"; done | sort -u | tr '\n' ' '
}
cpu() { # name mode driver gov epp avail expected
  mkcpu "$3" "$4" "$5" "$6"
  dessert_cpu_power "$2"
  got=$(state)
  if [ "$got" = "$7 " ]; then ok "$1: $2 -> $got"; else bad "$1: $2: wanted '$7', got '$got'"; fi
}
PST="performance powersave"; ACPIG="conservative ondemand userspace powersave performance schedutil"
cpu "intel_pstate after boot"       balanced    intel_pstate performance performance         "$PST"   "powersave/balance_performance"
cpu "intel_pstate already balanced" balanced    intel_pstate powersave   balance_power       "$PST"   "powersave/balance_power"
cpu "intel_pstate, EPP only"        balanced    intel_pstate powersave   performance         "$PST"   "powersave/balance_performance"
cpu "intel_pstate after powertool"  guard       intel_pstate powersave   balance_performance "$PST"   "powersave/balance_performance"
cpu "intel_pstate, user chose perf" guard       intel_pstate performance performance         "$PST"   "performance/performance"
cpu "software rendering"            performance intel_pstate powersave   balance_performance "$PST"   "performance/performance"
cpu "amd-pstate-epp after boot"     balanced    amd-pstate-epp performance performance       "$PST"   "powersave/balance_performance"
cpu "acpi-cpufreq after boot"       balanced    acpi-cpufreq performance -                   "$ACPIG" "schedutil/-"
cpu "acpi-cpufreq, powersave"       guard       acpi-cpufreq powersave   -                   "$ACPIG" "schedutil/-"
cpu "acpi-cpufreq, performance"     guard       acpi-cpufreq performance -                   "$ACPIG" "performance/-"
cpu "acpi-cpufreq, no schedutil"    balanced    acpi-cpufreq performance -                   "ondemand powersave performance" "ondemand/-"
cpu "intel_cpufreq (passive)"       balanced    intel_cpufreq powersave  -                   "$ACPIG" "schedutil/-"
cpu "acpi-cpufreq, software"        performance acpi-cpufreq schedutil   -                   "$ACPIG" "performance/-"
mkcpu intel_pstate performance performance "$PST" 16; dessert_cpu_power balanced
grep -q '^dessert-cpu: balanced: 16 cpufreq policies: intel_pstate powersave/balance_performance$' "$KMSG" \
  && ok "kernel log line: $(cat "$KMSG")" || bad "kernel log line: '$(cat "$KMSG" 2>/dev/null)'"
# hybrid CPU with one policy left alone (EPP changed by someone else): both settings named
mkcpu intel_pstate performance performance "$PST" 3; echo power > "$T/cpufreq/policy2/energy_performance_preference"; echo powersave > "$T/cpufreq/policy2/scaling_governor"
dessert_cpu_power balanced
grep -q '^dessert-cpu: balanced: 3 cpufreq policies: intel_pstate powersave/balance_performance, intel_pstate powersave/power$' "$KMSG" \
  && ok "kernel log line, mixed policies: $(cat "$KMSG")" || bad "kernel log line, mixed: '$(cat "$KMSG" 2>/dev/null)'"
rm -rf "$T/cpufreq"; mkdir -p "$T/cpufreq"; dessert_cpu_power balanced
grep -q '^dessert-cpu: balanced: 0 cpufreq policies' "$KMSG" && ok "no cpufreq at all: nothing written, logged" || bad "no cpufreq: '$(cat "$KMSG")'"

# ---------------------------------------------------------------- power mode (platform profile)
block "$U/optimize.sh" "cpu limits" "end cpu limits"   # (dessert_power_mode calls it)
block "$U/optimize.sh" "power mode" "end power mode"
PROPS=$T/props; : > "$PROPS"
getprop() { sed -n "s/^$1=//p" "$PROPS" | tail -n 1; }
setprop() { echo "$1=$2" >> "$PROPS"; }
KMSG=$T/pmk; export KMSG
pp_tree() { # dell choices
  rm -rf "$T/pp"; mkdir -p "$T/pp/class/platform-profile/platform-profile-0" "$T/pp/class/platform-profile/platform-profile-1" "$T/pp/firmware/acpi" "$T/ppcpu/policy0" "$T/ppcpu/policy1"
  d=$T/pp/class/platform-profile/platform-profile-0; echo "SoC Power Slider" > "$d/name"; echo "low-power balanced performance" > "$d/choices"; echo balanced > "$d/profile"
  d=$T/pp/class/platform-profile/platform-profile-1; echo dell-pc > "$d/name"; echo "${1:-balanced cool quiet performance}" > "$d/choices"; echo "${2:-balanced}" > "$d/profile"
  for c in 0 1; do echo balance_performance > "$T/ppcpu/policy$c/energy_performance_preference"; done
  : > "$PROPS"; : > "$KMSG"
}
DP=$T/pp/class/platform-profile/platform-profile-1
PPSYS=$T/pp; CPUFREQ=$T/ppcpu
prof() { cat "$DP/profile"; }
epp() { cat "$T/ppcpu/policy1/energy_performance_preference"; }
pp_tree
dessert_power_mode quiet; [ "$(prof)" = quiet ] && [ "$(epp)" = balance_power ] && [ "$(cat "$T/pp/class/platform-profile/platform-profile-0/profile")" = balanced ] \
  && ok "power mode quiet: dell-pc set (not the SoC slider), EPP balance_power" || bad "power mode quiet ($(prof), $(epp))"
grep -q '^dessert-power: quiet: dell-pc balanced -> quiet, EPP balance_power (choices: balanced cool quiet performance)$' "$KMSG" && ok "power mode: one kernel log line" || bad "power mode log: $(cat "$KMSG")"
dessert_power_mode performance; [ "$(prof)" = performance ] && [ "$(epp)" = performance ] && ok "power mode performance" || bad "power mode performance"
dessert_power_mode balanced; [ "$(prof)" = balanced ] && [ "$(epp)" = balance_performance ] && ok "power mode balanced" || bad "power mode balanced"
pp_tree "balanced low-power performance"; dessert_power_mode cool; [ "$(prof)" = low-power ] && ok "power mode cool falls back to low-power" || bad "cool fallback ($(prof))"
pp_tree "balanced performance"; dessert_power_mode quiet; [ "$(prof)" = balanced ] && ok "power mode quiet without quiet/cool: balanced" || bad "quiet fallback ($(prof))"
pp_tree "low-power performance" performance; dessert_power_mode balanced; [ "$(prof)" = performance ] && grep -q "none of 'balanced' in 'low-power performance', performance kept" "$KMSG" \
  && ok "a mode the laptop lacks entirely: profile kept, logged" || bad "missing mode: $(cat "$KMSG")"
pp_tree; echo performance > "$DP/profile"; echo 'ro.dessert.cpu_performance=1' > "$PROPS"; dessert_power_mode quiet; [ "$(epp)" = balance_performance ] && [ "$(prof)" = quiet ] \
  && ok "CPU_PERFORMANCE=1: EPP left alone" || bad "CPU_PERFORMANCE EPP ($(epp))"
pp_tree; dessert_power_mode off; [ "$(prof)" = balanced ] && [ ! -s "$KMSG" ] && ok "power mode off: nothing" || bad "power mode off"
# auto: Battery Saver only
pp_tree "balanced cool quiet performance" performance
SLIDER="balanced 1 4" dessert_power_mode auto; [ "$(prof)" = performance ] && [ "$(epp)" = balance_performance ] && [ ! -s "$KMSG" ] && ok "auto, default slider: the laptop's profile and EPP stay, nothing logged" || bad "auto default"
SLIDER=performance dessert_power_mode auto; [ "$(prof)" = performance ] && [ ! -s "$KMSG" ] && ok "auto, launch boost: ignored, nothing logged" || bad "auto boost"
SLIDER="balanced 4 2" dessert_power_mode auto; [ "$(prof)" = quiet ] && [ "$(epp)" = balance_power ] && [ "$(getprop persist.sys.dessert.pp_normal)" = performance ] \
  && ok "auto, Battery Saver (balanced 4 2): quiet, the previous profile saved" || bad "auto saver ($(prof))"
: > "$KMSG"; SLIDER="balanced 4 2" dessert_power_mode auto; [ ! -s "$KMSG" ] && ok "auto, Battery Saver again: already done, nothing logged" || bad "auto saver repeat"
SLIDER=performance dessert_power_mode auto; [ "$(prof)" = quiet ] && ok "auto, boost during Battery Saver: stays quiet" || bad "auto boost in saver"
SLIDER="balanced 1 4" dessert_power_mode auto; [ "$(prof)" = performance ] && [ "$(epp)" = performance ] && [ "$(getprop persist.sys.dessert.pp_low)" = 0 ] \
  && ok "auto, Battery Saver off: back to the saved profile" || bad "auto restore ($(prof))"
# shut down during Battery Saver: the firmware keeps quiet; the next boot (default slider) restores
SLIDER="low-power" dessert_power_mode auto; [ "$(prof)" = quiet ] || bad "auto low-power"
sed -i '/^vendor/d' "$PROPS"   # a restart: persist.* stay, the profile stays quiet in the firmware
SLIDER="balanced 1 4" dessert_power_mode auto; [ "$(prof)" = performance ] && ok "auto after a shutdown in Battery Saver: profile restored at the next boot" || bad "auto after restart ($(prof))"
# a user change while not in Battery Saver is respected next time
echo cool > "$DP/profile"; SLIDER="balanced 4 2" dessert_power_mode auto; SLIDER="balanced 1 4" dessert_power_mode auto
[ "$(prof)" = cool ] && ok "auto: a profile changed outside Battery Saver is the one restored" || bad "auto user change ($(prof))"
# legacy file only, and no profile at all
rm -rf "$T/pp/class"; echo "quiet balanced performance" > "$T/pp/firmware/acpi/platform_profile_choices"; echo balanced > "$T/pp/firmware/acpi/platform_profile"
dessert_power_mode quiet; [ "$(cat "$T/pp/firmware/acpi/platform_profile")" = quiet ] && ok "legacy /sys/firmware/acpi/platform_profile" || bad "legacy platform_profile"
rm -rf "$T/pp/firmware"; : > "$KMSG"; dessert_power_mode quiet; grep -q 'no platform profile on this laptop' "$KMSG" && ok "no platform profile: logged, nothing else" || bad "no platform profile"
# The profile is a firmware call on Dell (18 s freezes, Latitude 7400): count every access over a series of Android's slider moves.
sed -n 's/^dessert_pp_\([gs]et\)() {/real_dessert_pp_\1() {/p' "$U/optimize.sh" > "$T/real.sh"; . "$T/real.sh"
dessert_pp_get() { echo get >> "$T/acc"; real_dessert_pp_get "$@"; }
dessert_pp_set() { echo set >> "$T/acc"; real_dessert_pp_set "$@"; }
moves() { # POWER_MODE: 50 app launches (boost, back to normal), as init starts optimize.sh mode
  echo "ro.dessert.power_mode=$1" >> "$PROPS"; i=0
  while [ $i -lt 50 ]; do for v in performance "balanced 1 4"; do echo "vendor.powerhal.socslider=$v" >> "$PROPS"; dessert_power_mode; done; i=$((i+1)); done
}
unset SLIDER
for m in quiet cool balanced performance auto off; do
  pp_tree; : > "$T/acc"; echo vendor.powertool.init=1 >> "$PROPS"; moves $m
  case $m in quiet|cool|performance) w=1;; *) w=0;; esac
  n_s=$(grep -c set "$T/acc"); n_g=$(grep -c get "$T/acc")
  [ "$n_s" = $w ] && [ "$n_g" -le 2 ] && [ "$(wc -l < "$KMSG")" -le 1 ] && ok "POWER_MODE=$m, 100 slider moves: profile written $n_s times, read $n_g" || bad "POWER_MODE=$m: $n_s writes, $n_g reads, $(wc -l < "$KMSG") log lines"
done
pp_tree; : > "$T/acc"; echo ro.dessert.power_mode=quiet >> "$PROPS"; dessert_power_mode; echo balanced > "$DP/profile"; echo vendor.powertool.init=1 >> "$PROPS"; dessert_power_mode
[ "$(prof)" = quiet ] && ok "set before powertool's boot default overwrote it: applied again after it" || bad "boot order ($(prof))"
pp_tree "balanced cool quiet performance" performance; : > "$T/acc"; printf '%s\n' vendor.powertool.init=1 "vendor.powerhal.socslider=balanced 4 2" >> "$PROPS"; i=0
while [ $i -lt 20 ]; do dessert_power_mode; i=$((i+1)); done
[ "$(prof)" = quiet ] && [ "$(grep -c set "$T/acc")" = 1 ] && [ "$(grep -c get "$T/acc")" = 2 ] && ok "auto, Battery Saver: applied once, then left alone" || bad "auto saver accesses: $(tr '\n' ' ' < "$T/acc")"
echo "vendor.powerhal.socslider=balanced 1 4" >> "$PROPS"; dessert_power_mode; [ "$(prof)" = performance ] || bad "auto saver off ($(prof))"
echo "vendor.powerhal.socslider=balanced 4 2" >> "$PROPS"; dessert_power_mode; [ "$(prof)" = quiet ] && ok "auto, Battery Saver off and on again: follows" || bad "auto saver again ($(prof))"
# powertool only for Intel's slider
POWERTOOL=$T/powertool; printf '#!/bin/sh\nprintf "%%s|" "$@" >> "%s"\n' "$T/pt" > "$POWERTOOL"; chmod +x "$POWERTOOL"; export POWERTOOL
pp_tree; : > "$T/pt"; dessert_soc_slider "balanced 1 4"; [ "$(cat "$T/pt")" = "set-soc-slider|balanced 1 4|" ] && ok "Intel's slider first: powertool runs with the same argument" || bad "slider present: '$(cat "$T/pt")'"
echo dell-pc > "$T/pp/class/platform-profile/platform-profile-0/name"; : > "$T/pt"; dessert_soc_slider performance; dessert_soc_slider "balanced 1 4"
[ ! -s "$T/pt" ] && [ "$(grep -c "powertool kept off" "$KMSG")" = 1 ] && ok "the laptop's own profile first: powertool not run, logged once" || bad "dell-pc first: '$(cat "$T/pt")' / $(cat "$KMSG")"
rm -rf "$T/pp/class"; : > "$T/pt"; dessert_soc_slider performance; [ ! -s "$T/pt" ] && ok "no platform profile: powertool not run" || bad "no profile: powertool ran"
unset -f getprop setprop; unset PPSYS CPUFREQ KMSG POWERTOOL
# Google's powertool.rc, the lines as in the image (Google build 17068098)
sed -n '/^dessert_powertool_rc() {/,/^}/p' "$U/hook.sh" > "$T/block.sh"; . "$T/block.sh"
cat > "$T/pt.rc" <<'EOF'
on property:sys.boot_completed=1
    exec - root system -- /vendor/bin/powertool set-default-power-preference
    setprop vendor.powertool.init 1

on property:vendor.powerhal.epp=*
    exec_background - root system -- /vendor/bin/powertool set-epp ${vendor.powerhal.epp}

on property:vendor.powerhal.socslider=*
    exec_background - root system -- /vendor/bin/powertool set-soc-slider ${vendor.powerhal.socslider}
EOF
dessert_powertool_rc "$T/pt.rc" "$T/pt.out" && [ "$(grep -vxF -f "$T/pt.rc" "$T/pt.out" | wc -l)" = 1 ] && [ "$(wc -l < "$T/pt.rc")" = "$(wc -l < "$T/pt.out")" ] \
  && grep -qxF '    exec_background u:r:shell:s0 root root -- /system/bin/sh /postinstall/dessert/optimize.sh slider ${vendor.powerhal.socslider}' "$T/pt.out" \
  && ok "powertool.rc: only the slider action goes through optimize.sh" || bad "powertool.rc: $(diff "$T/pt.rc" "$T/pt.out")"
echo 'on boot' > "$T/pt2.rc"; ! dessert_powertool_rc "$T/pt2.rc" "$T/pt.out" && ok "another powertool.rc without that action: kept" || bad "unknown powertool.rc accepted"
grep -q '^service dessert_powermode /system/bin/sh /postinstall/dessert/optimize.sh mode$' "$U/hook.sh" && grep -q '^on property:vendor.powerhal.socslider=\*$' "$U/hook.sh" \
  && grep -q '^on property:vendor.powertool.init=1$' "$U/hook.sh" && grep -q 'echo "ro.dessert.power_mode=' "$U/hook.sh" && ok "dessert.rc: dessert_powermode after powertool and on each slider move" || bad "power mode wiring"

# ---------------------------------------------------------------- thermal HAL config
block "$U/hook.sh" "thermal HAL config" "end thermal HAL config"
mktz() { rm -rf "$T/thermal"; i=0; for t in "$@"; do mkdir -p "$T/thermal/thermal_zone$i"; echo "$t" > "$T/thermal/thermal_zone$i/type"; i=$((i+1)); done; THERMAL=$T/thermal; }
mktz acpitz acpitz iwlwifi_1 x86_pkg_temp
if dessert_thermal_config > "$T/tc.json"; then
  if command -v python3 >/dev/null 2>&1; then
    chk=$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); s=d["Sensors"]; assert len(s)==1, s; s=s[0]
assert s["Name"]=="x86_pkg_temp" and s["Type"]=="CPU" and s["Multiplier"]==0.001 and s["Monitor"] is False, s
assert s["HotThreshold"]==["NAN"]*7, s["HotThreshold"]; print("valid JSON, 1 sensor, 7 NAN thresholds")' "$T/tc.json" 2>&1) \
      && ok "x86_pkg_temp zone present: $chk" || bad "thermal config: $chk"
  else
    grep -q '"Name": "x86_pkg_temp"' "$T/tc.json" && ok "x86_pkg_temp zone present: config written (no python3 for the JSON check)" || bad "thermal config content"
  fi
else bad "x86_pkg_temp zone present but no config"; fi
mktz acpitz iwlwifi_1
dessert_thermal_config > "$T/tc.json" && bad "no x86_pkg_temp zone, but a config was written" || { [ -s "$T/tc.json" ] && bad "output without the zone" || ok "no x86_pkg_temp zone (AMD, old kernel): nothing, Google's file kept"; }
rm -rf "$T/thermal"; mkdir -p "$T/thermal"
dessert_thermal_config > /dev/null && bad "no thermal zones at all, but a config" || ok "no thermal zones at all: nothing"

# ---------------------------------------------------------------- wiring
if grep -q 'cpu[0-9]/cpufreq/scaling_governor performance' "$U/hook.sh"; then bad "dessert.rc still writes performance at boot_completed"; else ok "dessert.rc no longer forces performance at boot_completed"; fi
grep -q '^    \$CPURC$' "$U/hook.sh" && grep -q 'CPURC="exec u:r:shell:s0 root root -- /system/bin/sh /postinstall/dessert/optimize.sh cpu balanced"' "$U/hook.sh" \
  && ok "dessert.rc: hand-back is an exec with a seclabel at boot_completed" || bad "dessert.rc: CPURC wiring missing"
grep -q 'echo "ro.dessert.cpu_performance=1"' "$U/hook.sh" && grep -q 'getprop ro.dessert.cpu_performance' "$U/optimize.sh" \
  && ok "ro.dessert.cpu_performance: written by hook.sh, read by optimize.sh" || bad "ro.dessert.cpu_performance wiring"
grep -q '^    start dessert_powerdiag$' "$U/hook.sh" && grep -q '^service dessert_powerdiag ' "$U/hook.sh" && ok "dessert_powerdiag defined and started" || bad "dessert_powerdiag wiring"
if sed -n '/^service dessert_powerdiag /p' "$U/hook.sh" | sed 's/boot-\$N//' | grep -q '[$`\\]'; then bad "dessert_powerdiag: \$, \` or \\ in the rc line besides boot-\$N"; else ok "dessert_powerdiag: no runtime shell variable in the rc line"; fi
for f in "$U/install.sh:^FILES=" "$HERE/deploy_stick.sh:^for f in hook.sh" "$HERE/make_dessert86_image.sh:^for f in hook.sh" "$HERE/install_dualboot.sh:^for f in hook.sh"; do
  file=${f%%:*}; pat=${f#*:}
  grep "$pat" "$file" | grep -qw optimize.sh && ok "optimize.sh shipped by ${file##*/}" || bad "optimize.sh missing from ${file##*/} ($pat)"
done

echo "$n checks, $fails failed"
[ $fails = 0 ] && echo POWER_TEST_PASS || exit 1
