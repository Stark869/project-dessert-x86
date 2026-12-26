#!/bin/sh
# HDA_PINS of dessert.cfg (dessert_hda_pins in usb/hwdetect.sh) on made-up sound chips.   sh tools/test_hda_pins.sh
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1; trap 'rm -rf "${T:?}"' EXIT
sed -n '/^# ---- HDA_PINS ----$/,/^# ---- end HDA_PINS ----$/p' "$ROOT/usb/hwdetect.sh" > "$T/pins.sh"
. "$T/pins.sh"
log() { echo "$*" >> "$T/log"; }
sleep() { waited=$((waited + 1)); }
# instead of the driver: writes down who got what. BUSY is a file that it refuses to take, as chip/file
dessert_hda_write() {
  file=${1#"$DESSERT_HDA_SYS/"}
  [ "$file" != "$BUSY" ] && echo "$file $2" >> "$T/written"
}
failed=0 computer=0

# chips NAME=ID...: a new computer with these
chips() {
  computer=$((computer + 1)); DESSERT_HDA_SYS=$T/$computer/sound DESSERT_HDA_STATE=$T/$computer/dev BUSY= waited=0
  mkdir -p "$DESSERT_HDA_SYS" "$DESSERT_HDA_STATE"
  for chip in "$@"; do
    mkdir "$DESSERT_HDA_SYS/${chip%=*}"; echo "${chip#*=}" > "$DESSERT_HDA_SYS/${chip%=*}/vendor_id"; : > "$DESSERT_HDA_SYS/${chip%=*}/user_pin_configs"
  done
}
# pins TITLE HDA_PINS LOG [WRITTEN...]: LOG is a word that must be in the log, - for an empty log
pins() {
  title=$1 HDA_PINS=$2 word=$3; shift 3
  : > "$T/log"; : > "$T/written"; dessert_hda_pins
  want=$(for line in "$@"; do echo "$line"; done)
  if [ "$(cat "$T/written")" != "$want" ]; then echo "FAIL $title: written:"; cat "$T/written" "$T/log"; failed=1
  elif [ "$word" = - ] && [ -s "$T/log" ]; then echo "FAIL $title: log:"; cat "$T/log"; failed=1
  elif [ "$word" != - ] && ! grep -qF -- "$word" "$T/log"; then echo "FAIL $title: no '$word' in the log:"; cat "$T/log"; failed=1
  else echo "ok   $title"; fi
}
REALTEK=hwC0D0=0x10ec0269 HDMI=hwC0D2=0x8086280b

chips $REALTEK $HDMI
pins "not set" "" -
pins "two pins: the Realtek chip, not HDMI" "0x14=0x411111f0 0x1b=0x90170110" "hwC0D0 (0x10ec0269) started anew with 0x14=0x411111f0 0x1b=0x90170110" \
  "hwC0D0/user_pin_configs 0x14 0x411111f0" "hwC0D0/user_pin_configs 0x1b 0x90170110" "hwC0D0/reconfig 1"
pins "hook.sh comes a second time: nothing to do" "0x14=0x411111f0 0x1b=0x90170110" -
pins "HDMI only when named" "hwC0D2:0x05=0x18560010" "hwC0D2" "hwC0D2/user_pin_configs 0x05 0x18560010" "hwC0D2/reconfig 1"
for other in 0x100200e8 0x10de0084; do
  chips $REALTEK hwC1D0=$other; pins "nor AMD's or NVIDIA's HDMI ($other)" "33=0x0321101f" started "hwC0D0/user_pin_configs 33 0x0321101f" "hwC0D0/reconfig 1"
done
chips $REALTEK hwC1D0=0x10ec0257
pins "one of two chips" "hwC1D0:0x1b=0x90170110" hwC1D0 "hwC1D0/user_pin_configs 0x1b 0x90170110" "hwC1D0/reconfig 1"
chips $HDMI; pins "only HDMI there" "0x1b=0x90170110" -

for wrong in 0x1b 0x1b= =0x90170110 0x1b=90170110 0x1b=0x9017011g 0x1b=0x901701100 zz=0x90170110 1b=0x90170110 '0x1b;reboot=0x1'; do
  chips $REALTEK; pins "nonsense: $wrong" "$wrong" ignored
done
chips $REALTEK
pins "nonsense between good ones" "0x1b=0x90170110 what 0x14=0x411111f0" "'what' ignored" \
  "hwC0D0/user_pin_configs 0x1b 0x90170110" "hwC0D0/user_pin_configs 0x14 0x411111f0" "hwC0D0/reconfig 1"

chips $REALTEK; BUSY=hwC0D0/reconfig
pins "the card is in use" "0x1b=0x90170110" "could not start anew" "hwC0D0/user_pin_configs 0x1b 0x90170110"
BUSY=; pins "  tried again the next time" "0x1b=0x90170110" started "hwC0D0/user_pin_configs 0x1b 0x90170110" "hwC0D0/reconfig 1"
chips $REALTEK; BUSY=hwC0D0/user_pin_configs; pins "the driver refuses a pin" "0x1b=0x90170110" "refused 0x1b=0x90170110"
chips $REALTEK; rm "$DESSERT_HDA_SYS/hwC0D0/user_pin_configs"; pins "a kernel without this" "0x1b=0x90170110" "no user_pin_configs"
chips; pins "no chip" "0x1b=0x90170110" "no HD-audio codec"
[ $waited = 10 ] && echo "ok   it waited 10 s for one" || { echo "FAIL waited $waited s"; failed=1; }

[ $failed = 0 ] && echo HDA_PINS_TEST_PASS
exit $failed
