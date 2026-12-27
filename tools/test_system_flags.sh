#!/bin/sh
# usb/system_flags.sh (Toolbox > Settings > System flags) with fake setprop/getprop/device_config, and the part of hook.sh that starts it.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/p"
cat > "$T/bin/setprop" <<'X'
#!/bin/sh
[ $# = 2 ] || exit 1
echo "setprop $1=$2" >> "$CALLS"; printf %s "$2" > "$P/$1"
X
cat > "$T/bin/getprop" <<'X'
#!/bin/sh
cat "$P/$1" 2>/dev/null; echo
X
cat > "$T/bin/device_config" <<'X'
#!/bin/sh
echo "device_config $*" >> "$CALLS"; [ -z "${DC_FAIL:-}" ]
X
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" P="$T/p" CALLS="$T/calls"
fail() { echo "FAIL: $*"; cat "$T/calls" "$T/log" 2>/dev/null; exit 1; }
F() { : > "$CALLS"; _m=$1; shift; sh "$ROOT/usb/system_flags.sh" "$_m" "$T/log" "$@"; }
prop() { cat "$P/$1" 2>/dev/null || true; }
BLUR=persist.sysui.disableBlur W=persist.wm.debug.desktop
NONE="UI_BLUR= WINDOW_CORNERS= WINDOW_SHADOWS= WINDOW_LIMIT= DESK_LIMIT= CLIPBOARD_CLEAR="
DEF="UI_BLUR=1 WINDOW_CORNERS=1 WINDOW_SHADOWS=1 WINDOW_LIMIT=auto DESK_LIMIT=auto CLIPBOARD_CLEAR=auto"
ALL="UI_BLUR=0 WINDOW_CORNERS=0 WINDOW_SHADOWS=0 WINDOW_LIMIT=8 DESK_LIMIT=6 CLIPBOARD_CLEAR=never"

for a in "$NONE" "$DEF"; do for m in early late; do F $m $a; [ ! -s "$CALLS" ] || fail "$m, nothing set before: must change nothing ($a)"; done; done

printf 5 > "$P/${W}_max_task_limit"
F early $NONE; [ "$(prop ${W}_max_task_limit)" = 5 ] || fail "a value set by hand must stay while the option is not used"

F early $ALL
[ "$(prop $BLUR)" = true ] && [ "$(prop ${W}_use_rounded_corners)" = false ] && [ "$(prop ${W}_use_window_shadows)" = false ] \
  && [ "$(prop ${W}_max_task_limit)" = 8 ] && [ "$(prop ${W}_max_desk_limit)" = 6 ] || fail "early: values"
! grep -q device_config "$CALLS" || fail "early must not call device_config"
F late $ALL
grep -qx 'device_config override clipboard auto_clear_enabled false' "$CALLS" && grep -qx 'device_config clear_override clipboard auto_clear_timeout' "$CALLS" || fail "late: never"
F late CLIPBOARD_CLEAR=5min
grep -qx 'device_config override clipboard auto_clear_timeout 300000' "$CALLS" && grep -qx 'device_config clear_override clipboard auto_clear_enabled' "$CALLS" || fail "late: 5min"

# option removed (stick menu 1, or the line deleted) or back to the default: our values go away, once
for back in "$NONE" "$DEF"; do
  F early $ALL; F late $ALL
  F early $back; F late $back
  for p in $BLUR ${W}_use_rounded_corners ${W}_use_window_shadows ${W}_max_task_limit ${W}_max_desk_limit; do [ -z "$(prop $p)" ] || fail "$p not cleared ($back)"; done
  [ "$(grep -c 'device_config clear_override clipboard' "$CALLS")" = 2 ] || fail "clipboard override not cleared ($back)"
  for m in early late; do F $m $back; [ ! -s "$CALLS" ] || fail "$m: cleared twice ($back)"; done
done
F late CLIPBOARD_CLEAR=never; DC_FAIL=1 F late CLIPBOARD_CLEAR=auto && fail "a failing device_config must be reported"
F late CLIPBOARD_CLEAR=auto; grep -q clear_override "$CALLS" || fail "a failed clear must be tried again at the next start"

# values written by hand that no option allows
F early UI_BLUR=yes WINDOW_LIMIT=0 DESK_LIMIT=99 WINDOW_CORNERS=2 WINDOW_SHADOWS=; [ ! -s "$CALLS" ] || fail "bad values must change nothing"
F late CLIPBOARD_CLEAR=soon; [ ! -s "$CALLS" ] || fail "a bad clipboard value must change nothing"

# every value the app offers is one the script knows
for k in UI_BLUR WINDOW_CORNERS WINDOW_SHADOWS WINDOW_LIMIT DESK_LIMIT CLIPBOARD_CLEAR; do
  blk=$(awk -v k="$k" '/^#@option /{on=($2==k)} on' "$ROOT/usb/dessert.cfg")
  echo "$blk" | grep -qx '#@group System flags' || fail "$k is not in the group System flags"
  for v in $(echo "$blk" | sed -n -e 's/^#@o[nf]f* //p' -e '/^#@values /{s/^#@values //;s/ | /\n/g;p}' | sed 's/=.*//' | grep -E '^[A-Za-z0-9]+$'); do
    : > "$T/log"; F early "$k=$v"; F late "$k=$v"; ! grep -q ignored "$T/log" || fail "$k=$v is offered but ignored"
  done
done

# hook.sh: only letters and digits reach dessert.rc, both services are started
G=$T/g; mkdir -p "$G"; log() { :; }
sed -n '/^  DESSERT_FLAGS_ARGS= /,/^  fi$/p' "$ROOT/usb/hook.sh" > "$T/blk"; [ -s "$T/blk" ] || fail "hook.sh block not found"
UI_BLUR=0 WINDOW_LIMIT='8"; $(reboot)'; . "$T/blk"; [ -z "$DESSERT_FLAGS_EARLY$DESSERT_FLAGS_LATE" ] || fail "started without system_flags.sh"
touch "$G/system_flags.sh"; . "$T/blk"
[ "$DESSERT_FLAGS_ARGS" = " UI_BLUR=0 WINDOW_CORNERS= WINDOW_SHADOWS= WINDOW_LIMIT=8reboot DESK_LIMIT= CLIPBOARD_CLEAR=" ] || fail "args: $DESSERT_FLAGS_ARGS"
[ "$DESSERT_FLAGS_EARLY" = "    start dessert_flags_early" ] && [ "$DESSERT_FLAGS_LATE" = "    start dessert_flags_late" ] || fail "not started"
awk '/^on boot$/{b=1} /^on property:sys.boot_completed=1$/{b=2} /^service /{b=0} b==1&&/^\$DESSERT_FLAGS_EARLY$/{e=1} b==2&&/^\$DESSERT_FLAGS_LATE$/{l=1} END{exit !(e&&l)}' "$ROOT/usb/hook.sh" \
  || fail "early must be in 'on boot', late in boot_completed"
for s in early late; do grep -q "^service dessert_flags_$s /system/bin/sh /postinstall/dessert/system_flags.sh $s " "$ROOT/usb/hook.sh" || fail "no service dessert_flags_$s"; done
for f in usb/install.sh tools/deploy_stick.sh tools/build_windows.py tools/install_dualboot.sh tools/make_dessert86_image.sh; do
  grep -q 'system_flags\.sh' "$ROOT/$f" || fail "system_flags.sh missing from $f"
done
sh -n "$ROOT/usb/system_flags.sh"; sh -n "$ROOT/usb/hook.sh"
echo SYSTEM_FLAGS_TEST_PASS
