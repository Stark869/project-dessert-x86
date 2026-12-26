# Read by dessert.cfg, so it runs in stage0 before the system image is opened. Three things that have to happen that early: MODE=live is taken back,
# a pending update is put in place, and two of Google's libraries are replaced: dmctl, which opens the image, checks its own code first with
# instructions that some of our computers have to emulate, 2 seconds for all its calls. If this does not happen, hook.sh replaces them later.

# MODE=live is for one start (the installer's "try it from the stick"). Kernels whose stage0 does this itself find nothing left to do here.
if grep -qs '^MODE=live' "$G/dessert.cfg"; then sed -i 's/^MODE=live/MODE=ask/' "$G/dessert.cfg"; sync; fi

# System updates without the stick (usb/sysupdate.sh, docs/system-update.md). dessert.cfg sources this file in stage0 right after the log
# folder exists and before hwdetect loads modules or super.img is mounted, so an update is checked, switched in, finished or rolled back
# before anything uses those files. Only on the installed system (FROM=nvme), only in stage0 itself (PID 1), once per boot.
# The engine runs as its own process with a clean environment (env -i): nothing leaks in from the kernel command line, and nothing it
# does can change stage0's variables. While an update is pending, the copy of the engine that started it (update/engine.sh) runs, so
# the code that undoes a switch is the code that wrote its journal. Exit 10 = the kernel changed: restart at once, so the new kernel
# never runs with the old modules (or the reverse). stage0_init.sh has the same call as a fallback (in kernels built after 2026-11-20), guarded by
# DESSERT_SYSUPDATE_RAN, for a dessert.cfg that does not source this file.
dessert_sysupdate_run() { # ENGINE
  env -i PATH=/bin:/sbin sh "$1" boot "$G" "$L" "$N" --dev "$DEV"
}
dessert_sysupdate_stage0() {
  [ "$$" = 1 ] && [ -z "$DESSERT_SYSUPDATE_RAN" ] && [ "$FROM" = nvme ] && [ -n "$G" ] && [ -n "$L" ] || return 0
  DESSERT_SYSUPDATE_RAN=1
  [ -d "$G/update" ] || [ -d "$G/update.inbox" ] || [ -d "$G/update.staging" ] || return 0
  _sue=
  [ -f "$G/update/state" ] && [ -f "$G/update/engine.sh" ] && sh -n "$G/update/engine.sh" 2>/dev/null && _sue=$G/update/engine.sh
  [ -n "$_sue" ] || { [ -f "$G/sysupdate.sh" ] && sh -n "$G/sysupdate.sh" 2>/dev/null && _sue=$G/sysupdate.sh; }
  [ -n "$_sue" ] || { log "sysupdate: no usable dessert/sysupdate.sh; update folders left alone"; return 0; }
  dessert_sysupdate_run "$_sue"; _sur=$?
  # The engine died part-way (not 0 or 10) in the middle of a switch: run it once more, it undoes the journal first.
  if [ $_sur != 0 ] && [ $_sur != 10 ] && grep -qx 'phase=switching' "$G/update/state" 2>/dev/null; then
    log "sysupdate: engine exited $_sur during a switch; running it again to undo"
    dessert_sysupdate_run "$_sue"; _sur=$?
  fi
  [ $_sur = 0 ] || log "sysupdate: engine exit $_sur"
  if [ $_sur = 10 ]; then
    log "sysupdate: the kernel was changed: restarting now"; sync
    if [ -f "$G/stick_fat.sh" ] && . "$G/stick_fat.sh"; then dessert_fat_release "$DEV" /dessert "$L"; fi
    reboot -f
  fi
  unset _sue _sur
  return 0
}
# "Legacy boot screen" off (LEGACY_BOOT_SCREEN=0, Toolbox > Settings > Boot options > Display): a black screen until Android's boot
# animation. The kernel console already prints nothing here (stage0 sets printk to 1); this hides the cursor and stage0's text.
# sysupdate.sh shows its progress screen (installer/bin/dessert-splash) when an update has work to do. A stage0 failure shell still
# appears on tty1.
dessert_quiet_console() {
  [ "$$" = 1 ] || return 0
  # From the file, not the variable: dessert.cfg sources this script in its middle, and the Toolbox writes its settings at the end
  # (so the switch never worked for a start until 2026-12-25, issue 168). Same reading as sysupdate.sh.
  [ "$(sed -n 's/^LEGACY_BOOT_SCREEN=//p' "$G/dessert.cfg" 2>/dev/null | tail -n 1)" = 0 ] || return 0
  echo 0 > /sys/class/graphics/fbcon/cursor_blink 2>/dev/null
  printf '\033[?25l\033[2J\033[H' > /dev/tty1 2>/dev/null
  log "boot screen: legacy text screen off (LEGACY_BOOT_SCREEN=0)"
  return 0
}
dessert_quiet_console
dessert_sysupdate_stage0

dessert_early_patch() {
  if [ -f "$G/sensor_vendor_overlay.sh" ]; then
    . "$G/sensor_vendor_overlay.sh"
    dessert_prepare_sensor_vendor_overlay || true
  fi
  # Lines of patched/MANIFEST: early FILE SHA256-OF-GOOGLE'S OUR-FILE
  [ -f "$G/patched/MANIFEST" ] || return 0
  while read -r _epk _ept _epg _epo _epr; do
    [ "$_epk" = early ] && [ -f "$_ept" ] && [ -f "$G/$_epo" ] || continue
    case $(sha256sum "$_ept") in "$_epg "*) mount --bind "$G/$_epo" "$_ept" && log "early: patched $_ept" ;; esac
  done < "$G/patched/MANIFEST"
}
# The first thing stage0 runs inside the new system is dmctl: the last moment for it.
chroot() {
  if [ "$1$DESSERT_EARLY_DONE" = /new ]; then DESSERT_EARLY_DONE=1; dessert_early_patch; fi
  command chroot "$@"
}
