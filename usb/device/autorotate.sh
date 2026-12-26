#!/system/bin/sh
# autorotate.sh BOOT -- start dessert-autorotate (kernel/dessert-autorotate.c) with what dessert.cfg says. Service dessert_autorotate, usb/hook.sh.
#   AUTOROTATE=0|tablet|always   AUTOROTATE_MAP=-y,-x,+y,+x   TABLET_KEYBOARD=0: leave both keyboards alone
G=/postinstall/dessert
LOG=$G/logs/boot-${1:-0}; [ -d "$LOG" ] || LOG=/data/local/tmp
[ ! -f $G/dessert.cfg ] || eval "$(grep -E '^(AUTOROTATE|AUTOROTATE_MAP|TABLET_KEYBOARD)=[A-Za-z0-9_,+-]*$' $G/dessert.cfg)"

case $AUTOROTATE in
  0) set -- --mode off;;
  always) set -- --mode always;;
  *) set -- --mode tablet;;
esac
if [ "$TABLET_KEYBOARD" = 0 ]; then
  [ "$AUTOROTATE" != 0 ] || exit 0          # nothing left to do
  set -- "$@" --no-ime
fi
[ -z "$AUTOROTATE_MAP" ] || set -- "$@" --map "$AUTOROTATE_MAP"
exec $G/device/dessert-autorotate "$@" >> "$LOG/autorotate.txt" 2>&1
