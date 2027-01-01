#!/bin/sh
# Every file and folder usb/install.sh puts on an internal disk must also be put there, or on the stick, by the
# other three copies: tools/make_dessert86_image.sh (build.sh's USB image), tools/install_dualboot.sh (build.sh
# --dualboot) and tools/deploy_stick.sh (quick stick updates). A file added to one list only was how camera/ and
# thermal/ went missing on installs (2026-11-19).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
# install.sh's lists, as it builds them (FILES, dessert_fp, DIRS and the optional folders), on a fake stick with everything.
G=$T/dessert; mkdir -p "$G"
for d in sensors camera thermal display ipu6hal apps modem linux device; do mkdir -p "$G/$d"; done
: > "$G/dessert_fp"; : > "$G/dessert_fp_syna"; : > "$G/dessert_fp_533c"; : > "$G/dessert_fp_cros"; : > "$G/dessert_fp_cv3"; : > "$G/dessert_thermal_hal"
# and every other file that install.sh copies when it is there. berberis17.tar.gz is the user's own and in no list of ours.
for f in $(sed -n 's/^\[ -f "\$G\/\([^"]*\)" \] && FILES=.*/\1/p' "$ROOT/usb/install.sh"); do [ "$f" = berberis17.tar.gz ] || : > "$G/$f"; done
[ -f "$G/google-ota.pub" ] || { echo "FAIL: the optional files of usb/install.sh were not found"; exit 1; }
sed -n '/^FILES="/,/^for d in \$DIRS; do \[ -d/p' "$ROOT/usb/install.sh" | grep -v -e '^for d in \$DIRS' -e '^for f in \$FILES' > "$T/lists.sh"
FILES=; DIRS=; . "$T/lists.sh"
[ -n "$FILES" ] && [ -n "$DIRS" ] || { echo "FAIL: could not read FILES/DIRS from usb/install.sh"; exit 1; }
# Items each tool gets elsewhere: super.img/super.layout are built separately by make_dessert86_image.sh and
# install_dualboot.sh; deploy_stick.sh never copies the big items (super.img, bootdisk.img, firmware/) and replaces
# modules/ by build id; there sensors/ comes from the experimental sensor payload (image_payload.sh stage).
# ipu6hal/ is never in usb/: make_dessert86_image.sh --model latitude-7320 builds it from the IPU6 HAL pack (build/ipu6hal-pack).
skip() { case " $2 " in *" $1 "*) return 0;; esac; return 1; }
fail=0
check() { # tool, items it gets elsewhere
  tool=$1; elsewhere=$2
  for i in $FILES $DIRS; do
    skip "$i" "$elsewhere" && continue
    grep -Eq "(^|[ \"])$i([ \";]|$)" "$ROOT/$tool" || { echo "FAIL: $tool does not copy $i (usb/install.sh does)"; fail=1; }
  done
}
# Everything hook.sh runs or reads from /postinstall/dessert/ must be in those lists (optimize.sh was in none: its
# dessert_optimize service exited 127 on every boot, 2026-11-25). logs/ is made at boot.
for i in $(grep -o '/postinstall/dessert/[A-Za-z0-9_.-]*' "$ROOT/usb/hook.sh" | sed 's#.*/##' | sort -u); do
  [ "$i" = logs ] && continue
  case " $FILES $DIRS " in *" $i "*) ;; *) echo "FAIL: hook.sh uses /postinstall/dessert/$i but usb/install.sh does not copy it"; fail=1;; esac
done
# "$G/dessert.cfg.default" is written with its folder there, so the pattern above does not see it
for t in make_dessert86_image install_dualboot; do grep -q '^cp "$U/dessert.cfg" "$G/dessert.cfg.default"' "$ROOT/tools/$t.sh" || { echo "FAIL: tools/$t.sh does not make dessert.cfg.default"; fail=1; }; done
# The Windows build has its own list, in Python. super.img and super.layout are made there, dessert.cfg.default has a line of its own, and
# sensors/ and ipu6hal/ only come with the Linux and macOS build. An image without a file of $FILES does not install at all.
for i in $FILES $DIRS; do
  skip "$i" "super.img super.layout sensors ipu6hal" && continue
  grep -qF "'$i'" "$ROOT/tools/build_windows.py" || { echo "FAIL: tools/build_windows.py does not copy $i (usb/install.sh does)"; fail=1; }
done
check tools/make_dessert86_image.sh "super.img super.layout dessert.cfg.default sensors ipu6hal"
grep -q 'cp -R "$U/sensors" "$G/sensors"' "$ROOT/tools/make_dessert86_image.sh" || { echo "FAIL: make_dessert86_image.sh does not include sensors/ of its source"; fail=1; }
check tools/install_dualboot.sh "super.img super.layout dessert.cfg.default"
check tools/deploy_stick.sh "super.img super.layout bootdisk.img firmware modules sensors ipu6hal"
# build.sh must build what the stick runs on the Latitude 7320: cameras on and the sensor sub-HAL from the prepared
# inputs when present (usb/dessert.cfg keeps CAMERA_BRIDGE=0 on purpose), for the USB image and the dual-boot install.
grep -q 'DESSERT_IPU6_CAMERA_BRIDGE=${DESSERT_IPU6_CAMERA_BRIDGE:-1}' "$ROOT/build.sh" || { echo "FAIL: build.sh does not turn the cameras on by default"; fail=1; }
grep -q 'build/sensor-hal-inputs/INPUTS' "$ROOT/build.sh" || { echo "FAIL: build.sh does not use the prepared sensor inputs"; fail=1; }
grep -q 'DESSERT_IPU6_CAMERA_BRIDGE="$DESSERT_IPU6_CAMERA_BRIDGE" DESSERT_SENSOR_PAYLOAD="$SENSOR_PAYLOAD" sh tools/install_dualboot.sh' "$ROOT/build.sh" || { echo "FAIL: build.sh --dualboot drops the camera/sensor settings"; fail=1; }
grep -q 'image_payload.sh" stage "$DESSERT_SENSOR_PAYLOAD"' "$ROOT/tools/install_dualboot.sh" || { echo "FAIL: install_dualboot.sh does not stage the sensor sub-HAL"; fail=1; }
grep -q 'CAMERA_BRIDGE=1' "$ROOT/tools/install_dualboot.sh" || { echo "FAIL: install_dualboot.sh cannot turn the cameras on"; fail=1; }
grep -q '"$U/camera"' "$ROOT/tools/make_dessert86_image.sh" || { echo "FAIL: make_dessert86_image.sh does not include usb/camera/"; fail=1; }
# DESSERT_CFG_SET: per-image dessert.cfg settings, validated, applied to the staged copy only.
sed -n '/^dessert_image_cfg_set() {/,/^}/p' "$ROOT/tools/make_dessert86_image.sh" > "$T/cfgset.sh"
[ -s "$T/cfgset.sh" ] || { echo "FAIL: dessert_image_cfg_set missing from make_dessert86_image.sh"; fail=1; }
printf 'MODE=ask\nDEBUG_LOGS=0\nCAMERA_LIBCAMERA=0\n' > "$T/img.cfg"
( . "$T/cfgset.sh"; dessert_image_cfg_set "$T/img.cfg" CAMERA_LIBCAMERA=both DEBUG_LOGS=1 CAMERA_SIZE=1920x1080 ) >/dev/null 2>&1 || { echo "FAIL: dessert_image_cfg_set rejected valid settings"; fail=1; }
grep -qx 'CAMERA_LIBCAMERA=both' "$T/img.cfg" && grep -qx 'DEBUG_LOGS=1' "$T/img.cfg" && grep -qx 'CAMERA_SIZE=1920x1080' "$T/img.cfg" && grep -qx 'MODE=ask' "$T/img.cfg" ||
  { echo "FAIL: dessert_image_cfg_set did not apply the settings"; fail=1; }
[ "$(grep -c '^CAMERA_LIBCAMERA=' "$T/img.cfg")" = 1 ] || { echo "FAIL: dessert_image_cfg_set duplicated a key"; fail=1; }
for bad in 'lower=1' 'NOVALUE' 'MODE=a;b' 'MODE=$(x)' 'MODE=a/b'; do
  ( . "$T/cfgset.sh"; dessert_image_cfg_set "$T/img.cfg" "$bad" ) >/dev/null 2>&1 && { echo "FAIL: dessert_image_cfg_set accepted '$bad'"; fail=1; }
done
grep -q 'dessert_image_cfg_set "$G/dessert.cfg" $DESSERT_CFG_SET' "$ROOT/tools/make_dessert86_image.sh" || { echo "FAIL: make_dessert86_image.sh does not apply DESSERT_CFG_SET"; fail=1; }
[ $fail = 0 ] && echo "test_build_lists: PASS"
exit $fail
