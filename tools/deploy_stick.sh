#!/bin/sh
# deploy_stick.sh [--no-eject] [--over-set] [STICK]: bring a Dessert stick up to date with usb/, in seconds.   (on a Mac: STICK is /Volumes/DESSERT)
#
# Copies what is different, reads it back from the stick and ejects it. Then: start the laptop from it and choose 1 (Update).
# Not copied: super.img, bootdisk.img, firmware/ (build.sh makes a new stick), the kernel, and the stick's own dessert.cfg, which is the user's.
#
# A stick with dessert/system.manifest is exactly one published update, and only then can the updater add the next one to it. Such a stick is
# left alone, with a list of what differs (status 2): publish an update (docs/system-update.md), or say --over-set.
set -eu
eject=yes over_set=no
while :; do
  case ${1:-} in --no-eject) eject=no;; --over-set) over_set=yes;; *) break;; esac
  shift
done
STICK=${1:-/Volumes/DESSERT}
FROM=$(cd "$(dirname "$0")/../usb" && pwd)
TO=$STICK/dessert
[ -d "$TO" ] || { echo "$STICK is not a Dessert stick, or it is not plugged in"; exit 1; }
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
: > "$WORK/different"          # lines: file in usb/, tab, file in dessert/ on the stick

# compare FILE [NAME ON THE STICK]
compare() {
  if [ -f "$FROM/$1" ] && ! cmp -s "$FROM/$1" "$TO/${2:-$1}"; then printf '%s\t%s\n' "$1" "${2:-$1}" >> "$WORK/different"; fi
}
for f in hook.sh stick_fat.sh optimize.sh install.sh aidiag.sh native_zygote.sh early_patch.sh sensor_vendor_overlay.sh sensor_trial_diag.sh lockscreen_diag.sh device_name.sh deep_doze.sh user_defaults.sh smartspace_rebind.sh tablet_mode.sh sensordiag.sh sleepdiag.sh hwdetect.sh mask_vendor_modules.sh apex_patch.sh crossystem libkm_compat.so libnb.so berberis_vdso.so system_ext_manifest.xml soft_gk dessert_fp dessert_fp_syna dessert_fp_533c dessert_fp_cros dessert_fp_cv3 dessert_thermal_hal sysupdate.sh sysupdate.pub report.pub dessert86-updater.apk pc-cast.apk pc-cast-uinput-helper pccast_install.sh apps_install.sh phonehub_fix.sh phonehub-tool.jar ror_clear.sh display_refresh.sh wifi_resume.sh rotation_tile.sh oem_apps.sh data_checkpoint.sh data_encryption.sh appslab_gfx.sh libdessert_noccs.so system_flags.sh camera_debug.sh gfxdiag.sh dock_login.sh gamebar_prep.sh icons.sh icon-tool.jar selinux_enforce.sh selinux_enforce.cil google-ota.pub port_anchors.txt; do compare "$f"; done
# what the Updater shows as the boot options' normal values
compare dessert.cfg dessert.cfg.default
for d in patched audio installer kmod ksu a11y surface thermal camera display apps ipu6pub modem device; do
  [ ! -d "$FROM/$d" ] || (cd "$FROM" && find "$d" -type f ! -name .DS_Store) > "$WORK/folder"
  while read -r f; do compare "$f"; done < "$WORK/folder"; : > "$WORK/folder"
done
# Modules only work with the kernel they were made with, so all of them change together, when the kernel does (about 100 MB)
new_modules=
for id in "$FROM"/modules/lib/modules/*/dessert-build-id; do
  if [ -f "$id" ] && ! cmp -s "$id" "$TO/${id#"$FROM"/}"; then new_modules=$(basename "$(dirname "$id")"); fi
done

if [ -f "$TO/system.manifest" ] && [ $over_set = no ] && [ -s "$WORK/different" -o -n "$new_modules" ]; then
  echo "refusing: $STICK holds the published update seq $(sed -n 's/^seq //p' "$TO/system.manifest" | head -n 1), and these files in usb/ are different:"
  cut -f 2 "$WORK/different" | sed 's/^/  /'
  [ -z "$new_modules" ] || echo "  modules/ (kernel $new_modules)"
  echo "With them the stick could not take the next update. Publish them as an update, or run this again with --over-set."
  exit 2
fi

# ---- copy ----
if [ -s "$WORK/different" ] || [ -n "$new_modules" ]; then rm -f "$TO/system.manifest"; else echo "nothing to copy: $STICK is up to date"; fi
while IFS="$(printf '\t')" read -r file name; do
  echo "  $name"
  mkdir -p "$(dirname "$TO/$name")"
  cp "$FROM/$file" "$TO/$name.part"              # pulled out in the middle, the stick keeps the old file
  mv -f "$TO/$name.part" "$TO/$name"
done < "$WORK/different"
if [ -n "$new_modules" ]; then
  echo "  modules/ (kernel $new_modules)"
  rm -rf "$TO/modules"
  cp -R "$FROM/modules" "$TO/modules"
fi
# from earlier versions of Dessert
rm -rf "$TO/localai" "$TO/sensors/dessert-latitude7320-rotation-policy.apk"
sync

# ---- check ---- mounted anew, a Mac reads from the stick and not from its memory
about() { diskutil info "$STICK" 2> /dev/null | sed -n "s/^ *$1: *//p"; }
part=$(about 'Device Identifier') disk=$(about 'Part of Whole')
if [ -n "$part" ]; then diskutil unmount "$STICK" > /dev/null; diskutil mount "$part" > /dev/null; fi
wrong=0
while IFS="$(printf '\t')" read -r file name; do
  cmp -s "$FROM/$file" "$TO/$name" || { echo "WRONG on the stick: $name"; wrong=1; }
done < "$WORK/different"
[ -z "$new_modules" ] || diff -rq "$FROM/modules" "$TO/modules" || wrong=1
[ $wrong = 0 ] || { echo "The stick is not good. It is still plugged in: try again, or take another one."; exit 1; }
echo "$(($(wc -l < "$WORK/different"))) files copied and checked${new_modules:+, and the modules}"
[ $eject = no ] || [ -z "$disk" ] || diskutil eject "/dev/$disk" | tail -n 1
