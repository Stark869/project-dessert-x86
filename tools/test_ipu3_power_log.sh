#!/bin/sh
# ipu3_power_log (usb/device/ipu3-camera.sh): saves the camera's GPIO/regulator/clock/pad state once, when a sensor streams black at full
# gain; nothing for a normal picture, a first frame, or gain that is still rising.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
awk '/^ipu3_power_(log|state)\(\) \{/{c=1} c{print} c&&/^}/{c=0}' "$ROOT/usb/device/ipu3-camera.sh" > "$T/f.sh"
[ -s "$T/f.sh" ] || { echo "FAIL: ipu3_power_log missing"; exit 1; }
grep -q 'ipu3_power_log $L/camera-$_c.txt $_c &' "$ROOT/usb/device/ipu3-camera.sh" || { echo "FAIL: ipu3_power_log not started"; exit 1; }
. "$T/f.sh"
fail() { echo "FAIL: $*"; exit 1; }
tail() { shift 3; cat "$1"; }   # the log ends here instead of being followed
L=$T/log; IPU3_SYS=$T/sys; IPU3_DBG=$T/dbg
mkdir -p "$L" "$IPU3_SYS/class/leds/INT3479_00::privacy_led" "$IPU3_DBG/regulator" "$IPU3_DBG/clk" "$IPU3_DBG/pinctrl/INT344B:00"
echo 1 > "$IPU3_SYS/class/leds/INT3479_00::privacy_led/brightness"
printf 'gpiochip0: 152 GPIOs\n gpio-10 (|avdd) out hi\n gpio-11 (|Wacom) in lo\n' > "$IPU3_DBG/gpio"
echo 'INT3472:02-avdd 1 enabled' > "$IPU3_DBG/regulator/regulator_summary"
printf 'clock enable_cnt\nINT3472:02-clk 1\nother 0\n' > "$IPU3_DBG/clk/clk_summary"
echo 'pin 10 GPP_A mode 0' > "$IPU3_DBG/pinctrl/INT344B:00/pins"
B=$L/camera-front.txt
p='[ 1.0] frames'
for line in "$p 1: mean R/G/B 0/0/0 clip 0.0% | exp 1240 again 128 dgain 1024 vblank 616 sw 8.00 | wb" \
            "$p 107: mean R/G/B 1/1/1 clip 0.0% | exp 1240 again 128 dgain 1024 vblank 616 sw 2.00 | wb" \
            "$p 107: mean R/G/B 60/90/70 clip 0.0% | exp 5685 again 2048 dgain 4095 vblank 4762 sw 8.00 | wb"; do
  echo "$line" > "$B"; [ -z "$(ipu3_power_log "$B" front)" ] && [ ! -e "$L/camera-power.txt" ] || fail "saved for: $line"
done
echo "$p 107: mean R/G/B 1/1/1 clip 0.0% | exp 5685 again 2048 dgain 4095 vblank 4762 sw 8.00 | wb 1.80/1.60 (no lens)" >> "$B"
[ "$(ipu3_power_log "$B" front)" = "front: black picture at full gain, power state saved as camera-power.txt" ] || fail "message"
for w in 'privacy_led/brightness: 1' 'gpiochip0' 'avdd) out hi' 'INT3472:02-avdd 1' 'INT3472:02-clk 1' '== pads INT344B:00/pins' 'pin 10 GPP_A'; do
  grep -Fq "$w" "$L/camera-power.txt" || fail "missing: $w"; done
! grep -Eq 'Wacom|^other' "$L/camera-power.txt" || fail "unrelated lines kept"
echo old > "$L/camera-power.txt"; [ -z "$(ipu3_power_log "$B" front)" ] && [ "$(cat "$L/camera-power.txt")" = old ] || fail "second capture in one boot folder"
# the real tail: saved while the log is idle after the black line (nothing else is written that would end the pipe)
unset -f tail; rm "$L/camera-power.txt"; echo "$p 1: mean R/G/B 0/0/0 clip 0.0% | exp 1 sw 1.00 | wb" > "$B"
ipu3_power_log "$B" front > "$T/live" & P=$!
echo "$p 107: mean R/G/B 1/1/1 clip 0.0% | exp 5685 sw 8.00 | wb 1.80/1.60 (no lens)" >> "$B"
i=0; while ! grep -q 'saved as' "$T/live" 2>/dev/null; do i=$((i + 1)); [ $i -le 100 ] || fail "not saved while the log was idle"; sleep 0.1; done
grep -Fq 'pin 10 GPP_A' "$L/camera-power.txt" || fail "live capture incomplete"
echo "[ 2.0] reader gone" >> "$B"; echo "[ 2.1] end" >> "$B"; kill $P 2>/dev/null || true
echo IPU3_POWER_LOG_TEST_PASS
