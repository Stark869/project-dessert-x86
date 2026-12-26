#!/bin/sh
# hwdetect.sh's setting for Synaptics touchpads, with a made-up /sys: only the ThinkPad whose kernel crashes gets it, or who asks for it.
HERE=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d) || exit 1; trap 'rm -rf "${T:?}"' EXIT
sed -n '/^dessert_synaptics_intertouch() {/,/^}/p' "$HERE/usb/hwdetect.sh" > "$T/part.sh"; . "$T/part.sh"
log() { echo "$*" >> "$T/log"; }
DESSERT_SYSFS_ROOT=$T bad=0
FILE=$T/module/psmouse/parameters/synaptics_intertouch
mkdir -p "$T/class/dmi/id" "${FILE%/*}"
is() { # WANTED MAKER MODEL MODOPTS      -1 is what the driver starts with
  echo "$2" > "$T/class/dmi/id/sys_vendor"; echo "$3" > "$T/class/dmi/id/product_version"; echo -1 > "$FILE"; : > "$T/log"
  MODOPTS=$4; dessert_synaptics_intertouch
  lines=1; [ "$1" != -1 ] || lines=0
  if [ "$(cat "$FILE")" = "$1" ] && [ "$(wc -l < "$T/log")" = $lines ]; then echo "PASS $2 $3 ${4:+($4) }gets $1"
  else echo "FAIL $2 $3 ($4): $(cat "$FILE") instead of $1; $(cat "$T/log")"; bad=1; fi
}
X1="ThinkPad X1 Extreme 2nd"
is 0 LENOVO "$X1" ""
is 1 LENOVO "$X1" "a.b=1 psmouse.synaptics_intertouch=1"
is 0 LENOVO "$X1" "a.b=1"
is -1 LENOVO "ThinkPad T480" "a.b=1"
is -1 "Dell Inc." "$X1" ""
is 0 "Dell Inc." "Latitude" "psmouse.synaptics_intertouch=0"
is 1 LENOVO "ThinkPad T480" "psmouse.synaptics_intertouch=0 psmouse.synaptics_intertouch=1"
DESSERT_SYSFS_ROOT=$T/old-kernel; mkdir -p "$DESSERT_SYSFS_ROOT/module/psmouse/parameters"; cp -r "$T/class" "$DESSERT_SYSFS_ROOT/"; : > "$T/log"
MODOPTS="psmouse.synaptics_intertouch=0"; dessert_synaptics_intertouch
if [ -z "$(ls "$DESSERT_SYSFS_ROOT/module/psmouse/parameters")" ] && [ "$(wc -l < "$T/log")" = 1 ]; then echo "PASS a kernel without the setting"
else echo "FAIL a kernel without the setting"; bad=1; fi
order=$(sed -n '/^dessert_hwdetect() {/,/^}/p' "$HERE/usb/hwdetect.sh" | grep -oE '(dessert_modopts|dessert_synaptics_intertouch|dessert_coldplug)\b' | xargs)
if [ "$order" = "dessert_modopts dessert_synaptics_intertouch dessert_coldplug" ]; then echo "PASS before coldplug"; else echo "FAIL order: $order"; bad=1; fi
[ $bad = 0 ] && echo SYNAPTICS_INTERTOUCH_TEST_PASS || { echo SYNAPTICS_INTERTOUCH_TEST_FAIL; exit 1; }
