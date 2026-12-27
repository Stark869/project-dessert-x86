#!/bin/sh
# Test of hook.sh's Bluetooth LE link speed: the values pass the rules of Google's le_conn_params.cc and reach vendor/build.prop.
#   sh tools/test_bt_link.sh        Prints BT_LINK_TEST_PASS.
set -u
H=$(cd "$(dirname "$0")/.." && pwd)/usb/hook.sh
fails=0; ok() { if eval "$2"; then echo "ok   $1"; else fails=$((fails+1)); echo "FAIL $1"; fi; }
eval "$(sed -n '/^# --- Bluetooth LE link speed/,/^# --- end Bluetooth LE link speed ---/p' "$H")"
P=$(dessert_bt_link_props); v() { echo "$P" | sed -n "s/^bluetooth\.core\.le\.$1_connection_interval_relaxed=//p"; }
MIN=$(v min); MAX=$(v max); AMIN=8; AMAX=16   # Google's "aggressive" defaults (build 17068098)
ok "two properties, both numbers" "[ \$(echo \"\$P\" | wc -l) = 2 ] && [ \"$MIN\" -gt 0 ] && [ \"$MAX\" -gt 0 ]"
ok "in the allowed range (6 to 3200), min <= max" "[ $MIN -ge 6 ] && [ $MAX -le 3200 ] && [ $MIN -le $MAX ]"
ok "not refused as faster than aggressive" "! { [ $AMIN -gt $MIN ] && [ $AMAX -gt $MAX ]; }"
ok "15 ms at most, a mouse's usual speed" "[ $((MAX * 125)) -le 1500 ]"
ok "written into vendor/build.prop" "sed -n '/^{ grep -v -E \"\\\$DROP\"/,/^} > \/tmp\/vendor.build.prop/p' '$H' | grep -qx '  dessert_bt_link_props'"
[ $fails = 0 ] && echo BT_LINK_TEST_PASS || exit 1
