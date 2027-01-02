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
# Helpers for a start that tries an update (dessert/update/state, docs/system-update.md "When a try goes wrong"). They are here, not in
# sysupdate.sh, because the update's own copy of the engine is the previous version's: this file is already the new one.
dessert_update_value() { sed -n "s/^$1=//p" "$G/update/state" 2>/dev/null | head -n 1; }
# A message in place of the start screen: TITLE TEXT SECONDS
dessert_update_notice() {
  log "sysupdate: $1: $2"
  if [ "$(sed -n 's/^LEGACY_BOOT_SCREEN=//p' "$G/dessert.cfg" 2>/dev/null | tail -n 1)" != 1 ] && cp "$G/installer/bin/dessert-splash" /tmp/notice 2>/dev/null; then
    chmod 755 /tmp/notice
    printf 'mode=error\nfrom=0\nto=0\ntitle=%s\nfooter=\ntext=%s\n' "$1" "$2" > /tmp/notice.status
    /tmp/notice run /tmp/notice.status > /dev/null 2>&1 & _unp=$!
    sleep "$3"; kill $_unp 2>/dev/null; wait $_unp 2>/dev/null
    rm -f /tmp/notice /tmp/notice.status
  else
    printf '\n  %s\n  %s\n' "$1" "$2" > /dev/tty1 2>/dev/null; sleep "$3"
  fi
  return 0
}
# The update replaced the kernel, but the computer started another one, such as an old copy somewhere else on the disk. The new drivers do not
# fit it ("modprobe: can't load module video ...: Invalid argument"), so there is no picture. Prints both versions when that is so. Not with
# a USB stick plugged in: its menu starts the installed system with the stick's kernel.
dessert_update_wrong_kernel() {
  [ "$(dessert_update_value phase)" = trying ] && [ "$(dessert_update_value kernel)" = 1 ] && [ -z "${STICK:-}" ] && [ ! -f "$G/update/boot-ok" ] || return 1
  _uwk=$(head -n 1 "$G/kmod/intel-ipu6-psys.ko.kernel" 2>/dev/null)      # "6.18.70-dessert-whl #143"
  case $_uwk in *' #'[0-9]*) ;; *) return 1 ;; esac
  _uwr=$(${DESSERT_UNAME:-uname} -r)\ $(${DESSERT_UNAME:-uname} -v | cut -d' ' -f1)
  [ "$_uwr" != "$_uwk" ] || return 1
  echo "${_uwr##* } instead of ${_uwk##* }"
}
# Did the engine leave the update's state exactly as it was? Every start of a try changes it (it counts them), so the volume takes no changes, and
# without this the same start would repeat for ever. Read from the disk again, not from memory.
dessert_update_stuck() { # STATE_BEFORE
  sync; echo 3 2>/dev/null > /proc/sys/vm/drop_caches
  [ -n "$1" ] && [ "$(cat "$G/update/state" 2>/dev/null)" = "$1" ] || return 1
  case "$(dessert_update_value phase)" in trying|switching|rollingback|committing) ;; *) return 1 ;; esac
  [ "$(dessert_update_value held)" != 1 ]
}
# On a full volume the try can be neither counted nor undone. The oldest logs go, the last three stay.
dessert_update_room() {
  [ -f "$G/update/state" ] && [ "$(df -k "$G" | awk 'END { print $(NF - 2) }')" -lt 4096 ] || return 0
  ls "$G/logs" | sed -n 's/^boot-\([0-9][0-9]*\)$/\1/p' | sort -n | head -n -3 | while read -r _uub; do
    [ "$_uub" = "$N" ] || rm -rf "$G/logs/boot-$_uub"
  done
  sync
  log "sysupdate: the volume was full: old logs deleted, now $(df -k "$G" | tail -n 1)"
}
# The state could not be saved although there is room: repair the file system and start again, or say what to do.
dessert_update_unstick() {
  log "sysupdate: the update's state could not be saved: $(df -k "$G" | tail -n 1)"
  _uuf=2
  if [ -f "$G/stick_fat.sh" ] && . "$G/stick_fat.sh"; then dessert_fat_repair "$DEV" /dessert "$L"; _uuf=$?; fi
  if [ $_uuf = 0 ]; then
    dessert_update_notice "Disk repaired" "The system partition was damaged and could not be changed. It is repaired now; the computer starts again." 5
    reboot -f
  fi
  dessert_update_notice "The update cannot finish" "The system partition cannot be changed, and a repair did not help. If the computer does not start, use the USB stick: Install or update, then Update. Apps and files stay." 20
}
# For the report: what the firmware starts, and every copy of our kernel on the EFI partitions.
dessert_boot_files() {
  mount -t efivarfs efivarfs /sys/firmware/efi/efivars 2>/dev/null
  "$G/installer/lib/ld-musl-x86_64.so.1" --library-path "$G/installer/lib" "$G/installer/bin/efibootmgr" -v
  mkdir -p /mnt/bootfiles
  for _bf in $("$G/installer/lib/ld-musl-x86_64.so.1" --library-path "$G/installer/lib" "$G/installer/bin/blkid" | sed -n 's/^\([^:]*\):.* TYPE="vfat".*/\1/p'); do
    [ "$_bf" != "$DEV" ] && mount -t vfat -o ro "$_bf" /mnt/bootfiles 2>/dev/null || continue
    echo "== $_bf"
    find /mnt/bootfiles -iname '*.efi' -size +20000k | while read -r _bk; do
      echo "${_bk#/mnt/bootfiles} $(stat -c %s "$_bk") $(strings "$_bk" | grep -m1 -o 'dessert-whl (.*#[0-9]* SMP.*')"
    done
    umount /mnt/bootfiles
  done
  umount /sys/firmware/efi/efivars 2>/dev/null
}
dessert_sysupdate_stage0() {
  [ "$$" = 1 ] && [ -z "$DESSERT_SYSUPDATE_RAN" ] && [ "$FROM" = nvme ] && [ -n "$G" ] && [ -n "$L" ] || return 0
  DESSERT_SYSUPDATE_RAN=1
  [ -d "$G/update" ] || [ -d "$G/update.inbox" ] || [ -d "$G/update.staging" ] || return 0
  _sue=
  [ -f "$G/update/state" ] && [ -f "$G/update/engine.sh" ] && sh -n "$G/update/engine.sh" 2>/dev/null && _sue=$G/update/engine.sh
  [ -n "$_sue" ] || { [ -f "$G/sysupdate.sh" ] && sh -n "$G/sysupdate.sh" 2>/dev/null && _sue=$G/sysupdate.sh; }
  [ -n "$_sue" ] || { log "sysupdate: no usable dessert/sysupdate.sh; update folders left alone"; return 0; }
  dessert_update_room
  _suw=$(dessert_update_wrong_kernel) && {
    log "sysupdate: the computer started kernel $_suw: going back to the previous system"
    echo "the computer started kernel $_suw, from another copy on the disk" > "$G/update/rollback-request"
    dessert_boot_files > "$L/boot-files.txt" 2>&1
  }
  _sub=$(cat "$G/update/state" 2>/dev/null)
  dessert_sysupdate_run "$_sue"; _sur=$?
  if dessert_update_stuck "$_sub"; then dessert_update_unstick; fi
  if [ -n "$_suw" ] && [ ! -f "$G/update/state" ]; then
    printf '%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ) boot $N" "rolled back to the previous set: the computer started kernel $_suw. There is an older copy of Dessert's kernel on the disk, and the computer starts that one. Please send a report." > "$G/update/status.txt"
    dessert_update_notice "Update undone" "This computer starts an older copy of Dessert's kernel ($_suw), so the update cannot work. The previous system is back." 12
  fi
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
  unset _sue _sur _suw _sub
  return 0
}
# "Start screen" (Toolbox > Settings > Display; LEGACY_BOOT_SCREEN) Dessert, the default since 2026-12-31, or black: no text until Android's
# boot animation. The kernel console already prints nothing here (stage0 sets printk to 1); this hides the cursor and stage0's text.
# sysupdate.sh shows its progress screen (installer/bin/dessert-splash) when an update has work to do. A stage0 failure shell still
# appears on tty1.
dessert_quiet_console() {
  [ "$$" = 1 ] || return 0
  # From the file, not the variable: dessert.cfg sources this script in its middle, and the Toolbox writes its settings at the end
  # (so the switch never worked for a start until 2026-12-25, issue 168). Same reading as sysupdate.sh.
  # A USB stick keeps its text unless the file says 0: its menu and the installer (which asks for a serial number) need text and cursor.
  case "$(sed -n 's/^LEGACY_BOOT_SCREEN=//p' "$G/dessert.cfg" 2>/dev/null | tail -n 1)" in
    1) return 0 ;; 0|2) ;; *) [ "${FROM:-}" != stick ] || return 0 ;;
  esac
  echo 0 > /sys/class/graphics/fbcon/cursor_blink 2>/dev/null
  printf '\033[?25l\033[2J\033[H' > /dev/tty1 2>/dev/null
  log "boot screen: legacy text screen off"
  return 0
}
# The Dessert start screen: installer/bin/dessert-splash draws until Android does and ends by itself (tools/bootsplash/dessert_splash.c). It
# stays when stage0 hands over to Android, so it runs from a copy in memory, and not as a child stage0 could wait for. If it is missing
# or fails, the screen is black, as with 2.
dessert_start_screen() {
  [ "$$" = 1 ] && [ "${FROM:-}" != stick ] && [ -z "${DESSERT_START_SCREEN:-}" ] || return 0
  case "$(sed -n 's/^LEGACY_BOOT_SCREEN=//p' "$G/dessert.cfg" 2>/dev/null | tail -n 1)" in 1|2) return 0 ;; esac
  [ -f "$G/installer/bin/dessert-splash" ] || { log "boot screen: no dessert-splash"; return 0; }
  DESSERT_START_SCREEN=1
  cp "$G/installer/bin/dessert-splash" /dessert-start && chmod 755 /dessert-start || return 0
  ( /dessert-start start < /dev/null > /dev/null 2> /dev/kmsg & )
  log "boot screen: Dessert start screen"
  return 0
}
dessert_quiet_console
dessert_sysupdate_stage0
dessert_start_screen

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
