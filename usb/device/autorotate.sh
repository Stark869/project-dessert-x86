#!/system/bin/sh
N=${1:-0}
G=/postinstall/dessert
L=$G/logs/boot-$N; [ -d "$L" ] || L=/data/local/tmp
[ -f $G/dessert.cfg ] && eval "$(grep -E '^(AUTOROTATE[A-Z_]*|TABLET_KEYBOARD)=[A-Za-z0-9_,+-]*$' $G/dessert.cfg)"
BIN=${0%/*}/dessert-autorotate; [ -x "$BIN" ] || BIN=$G/device/dessert-autorotate
[ -x "$BIN" ] || exit 0
case "$AUTOROTATE" in 0) MODE=off;; always) MODE=always;; *) MODE=tablet;; esac
[ "$MODE" = off ] && [ "$TABLET_KEYBOARD" = 0 ] && exit 0
IME=; [ "$TABLET_KEYBOARD" = 0 ] && IME=--no-ime
exec $BIN --mode $MODE $IME ${AUTOROTATE_MAP:+--map $AUTOROTATE_MAP} >> $L/autorotate.txt 2>&1
