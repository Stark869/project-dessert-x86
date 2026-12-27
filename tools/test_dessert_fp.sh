#!/bin/sh
# Focused Goodix protocol and transport regression tests.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/dessertfp.XXXXXX")
trap 'chmod -R u+w "$W" 2>/dev/null; rm -rf "$W"' EXIT HUP INT TERM
fail=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fail=1; }

HOSTCC=${HOSTCC:-cc}
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -I"$ROOT/fingerprint" \
  -o "$W/goodix_test" "$ROOT/fingerprint/goodix_test.c"
"$W/goodix_test" | grep -q '^GOODIX_PROTOCOL_TEST_PASS$' \
  && ok "Goodix packet, template, runtime-config, and mock transport tests" \
  || bad "Goodix protocol tests"
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -I"$ROOT/fingerprint" \
  -o "$W/goodix_sim_test" "$ROOT/fingerprint/goodix_sim_test.c"
"$W/goodix_sim_test" | grep -q '^GOODIX_SIM_TEST_PASS$' \
  && ok "simulated sensor: stale-template cleanup policy, duplicate handling, cancel recovery" \
  || bad "Goodix simulated-sensor tests"
$HOSTCC -std=c11 -O2 -Wall -Wextra -Werror -I"$ROOT/fingerprint" \
  -o "$W/focaltech_test" "$ROOT/fingerprint/focaltech_test.c"
(cd "$W" && ./focaltech_test) | grep -q '^FOCALTECH_UNIT_TEST_PASS$' \
  && ok "FocalTech packet, descriptor, template-table and local-name tests" \
  || bad "FocalTech unit tests"

sh -n "$ROOT/usb/hook.sh" "$ROOT/usb/install.sh" "$ROOT/fingerprint/build.sh" \
  "$ROOT/fingerprint/build_image.sh" \
  "$ROOT/tools/make_dessert86_image.sh" "$ROOT/tools/deploy_stick.sh" \
  && ok "shell syntax checks" || bad "shell syntax"

awk '/^dessert_goodix_fp\(\)/ { emit=1 } emit { print } emit && /^}/ { exit }' \
  "$ROOT/usb/hook.sh" > "$W/detect.sh"
awk '/^dessert_system_log\(\)/ { emit=1 } emit { print } emit && /^}/ { exit }' \
  "$ROOT/usb/hook.sh" >> "$W/detect.sh"
awk '/^  FPRC=$/ { emit=1 } emit && /^  cat > \/tmp\/sysinit\/dessert.rc/ { exit } emit { sub(/^  /, ""); print }' \
  "$ROOT/usb/hook.sh" > "$W/service.sh"
mkdir -p "$W/usb/1-1" "$W/dessert"
printf '27c6\n' > "$W/usb/1-1/idVendor"
printf '6384\n' > "$W/usb/1-1/idProduct"
: > "$W/dessert/dessert_fp"
chmod +x "$W/dessert/dessert_fp"

run_service() (
  G="$W/dessert"
  USBDEVS="$W/usb"
  N=7
  export G USBDEVS N
  if [ "$1" = default ]; then unset FINGERPRINT; else FINGERPRINT=$1; export FINGERPRINT; fi
  log() { :; }
  findfs() { [ -n "${FAKE_DESSERTSYS:-}" ] && echo "$FAKE_DESSERTSYS"; }
  . "$W/detect.sh"
  . "$W/service.sh"
  printf '%s' "$FPRC"
)

RC=$(run_service default)
printf '%s\n' "$RC" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp' &&
  printf '%s\n' "$RC" | grep -q 'seclabel u:r:hal_fingerprint_default:s0' &&
  printf '%s\n' "$RC" | grep -q 'disabled' &&
  printf '%s\n' "$RC" | grep -q 'oneshot' &&
  printf '%s\n' "$RC" | grep -q 'interface aidl android.hardware.biometrics.fingerprint.IFingerprint/default' &&
  printf '%s\n' "$RC" | grep -q 'start dessert_fp' \
  && ok "early-start, lazy oneshot HAL service for exact Goodix USB ID" || bad "Goodix service selection"

[ -z "$(run_service 0)" ] && ok "FINGERPRINT=0 opt-out" || bad "fingerprint opt-out"

RC=$(FINGERPRINT_REPLACE_FOREIGN=1 run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp .*--replace-foreign --log ' \
  && ok "FINGERPRINT_REPLACE_FOREIGN=1 passes --replace-foreign" || bad "replace-foreign flag"
! run_service default | grep -q -- '--replace-foreign' \
  && ok "no --replace-foreign by default" || bad "replace-foreign default"
grep -q '"--replace-foreign"' "$ROOT/fingerprint/dessert_fp.c" \
  && grep -q 'delete_foreign' "$ROOT/fingerprint/dessert_fp_policy.h" \
  && ok "HAL parses --replace-foreign" || bad "HAL ignores --replace-foreign"

# usb/ror_clear.sh rides with the HAL: started at boot_completed as root, only when the script is on the volume.
: > "$W/dessert/ror_clear.sh"
RC=$(run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_ror_clear /system/bin/sh /postinstall/dessert/ror_clear.sh /postinstall/dessert/logs/boot-7/ror.txt$' &&
  printf '%s\n' "$RC" | grep -q '^on property:sys.boot_completed=1$' &&
  printf '%s\n' "$RC" | grep -q '^ *start dessert_ror_clear$' &&
  printf '%s\n' "$RC" | grep -A1 'service dessert_ror_clear' | grep -q 'user root' \
  && ok "resume-on-reboot clearer queued with the HAL" || bad "resume-on-reboot clearer service"
rm -f "$W/dessert/ror_clear.sh"
! run_service default | grep -q dessert_ror_clear && ok "no clearer service without ror_clear.sh" || bad "clearer service without its script"

RC=$(run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp.* --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' &&
  ! printf '%s\n' "$RC" | grep -q 'dessert_fp_log' &&
  grep -q '"--log"' "$ROOT/fingerprint/dessert_fp.c" && grep -q 'O_APPEND' "$ROOT/fingerprint/dessert_fp.c" \
  && ok "dessert_fp appends its own lines to fingerprint.txt (no logcat -f)" || bad "fingerprint log"

# logs/boot-N root-only (tools/test_postinstall_ro.sh): the HAL (uid system) gets fingerprint.txt through /dev/dessert-system-log, a bind
# of logs/boot-7/fingerprint.txt (real mounts: test_postinstall_ro.sh); if the bind fails it keeps the logs path (logcat only then)
mkdir -p "$W/dessert/logs/boot-7" "$W/dev"
RC=$(L="$W/dessert/logs/boot-7" DESSERT_DEV="$W/dev" DESSERT_LOGS_PRIVATE=1; export L DESSERT_DEV DESSERT_LOGS_PRIVATE
  mount() { echo "mount $*" >> "$W/mounts"; }; chown() { :; }; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp.* --log /dev/dessert-system-log/fingerprint.txt$' &&
  grep -qx "mount --bind $W/dessert/logs/boot-7/fingerprint.txt $W/dev/dessert-system-log/fingerprint.txt" "$W/mounts" &&
  [ -f "$W/dessert/logs/boot-7/fingerprint.txt" ] \
  && ok "root-only logs: --log /dev/dessert-system-log/fingerprint.txt, bound to logs/boot-7/fingerprint.txt" || bad "system log path: $RC"
RC=$(L="$W/dessert/logs/boot-7" DESSERT_DEV="$W/nodev/x" DESSERT_LOGS_PRIVATE=1; export L DESSERT_DEV DESSERT_LOGS_PRIVATE
  mount() { return 1; }; chown() { :; }; run_service default 2>/dev/null)
printf '%s\n' "$RC" | grep -q -- '--log /postinstall/dessert/logs/boot-7/fingerprint.txt$' && ok "system log bind fails: logs path kept" || bad "bind failure: $RC"

# --no-dessert-install only when neither stage0 ($SYS) nor findfs sees a DESSERTSYS install
RC=$(unset SYS FAKE_DESSERTSYS; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp --no-dessert-install --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' \
  && ok "no install anywhere: HAL may clean up earlier live boots' templates" || bad "no-install flag missing"
RC=$(SYS=/dev/nvme0n1p2; FAKE_DESSERTSYS=; export SYS FAKE_DESSERTSYS; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' \
  && ok "install seen by stage0: no --no-dessert-install" || bad "no-install flag despite stage0 install"
RC=$(unset SYS; FAKE_DESSERTSYS=/dev/nvme0n1p2; export FAKE_DESSERTSYS; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' \
  && ok "install appearing after stage0: no --no-dessert-install" || bad "no-install flag despite late install"
# --installed only when stage0 booted the NVMe install (FROM=nvme)
RC=$(SYS=/dev/nvme0n1p2; FROM=nvme; FAKE_DESSERTSYS=/dev/nvme0n1p2; export SYS FROM FAKE_DESSERTSYS; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp --installed --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' \
  && ok "NVMe boot: HAL told it is the install" || bad "--installed missing on an NVMe boot"
RC=$(SYS=/dev/nvme0n1p2; FROM=stick; FAKE_DESSERTSYS=/dev/nvme0n1p2; export SYS FROM FAKE_DESSERTSYS; run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp --log /postinstall/dessert/logs/boot-7/fingerprint.txt$' \
  && ok "live boot with an install: neither flag" || bad "flags on a live boot with an install"
grep -q '"--no-dessert-install"' "$ROOT/fingerprint/dessert_fp.c" &&
  grep -q '"--installed"' "$ROOT/fingerprint/dessert_fp.c" \
  && ok "HAL parses --no-dessert-install and --installed" || bad "HAL ignores its flags"

printf '6383\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "unmatched USB product does not start HAL" || bad "USB product scoping"

printf '6f94\n' > "$W/usb/1-1/idProduct"
RC=$(run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp' &&
  printf '%s\n' "$RC" | grep -q 'exact USB sensor 27c6:6f94' \
  && ok "Goodix 27c6:6f94 (MagicBook 14 2026) selects the same HAL" || bad "Goodix 6f94 selection"

printf '2808\n' > "$W/usb/1-1/idVendor"
printf 'a99a\n' > "$W/usb/1-1/idProduct"
printf '%s\n' "$(run_service 1)" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp' \
  && ok "FocalTech 2808:a99a starts HAL" || bad "FocalTech service selection"
printf '6553\n' > "$W/usb/1-1/idProduct"
printf '%s\n' "$(run_service 1)" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp' \
  && ok "FocalTech 2808:6553 (Galaxy Book4) starts HAL" || bad "FocalTech 6553 service selection"
printf 'a999\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "unmatched FocalTech product does not start HAL" || bad "FocalTech USB product scoping"

# Validity 9x (ThinkPad T470 138a:0097): the main HAL, with the DMI key material in a file only uid 1000 reads
mkdir -p "$W/dmi" "$W/dev"; printf '20HD000000\n' > "$W/dmi/product_name"; printf 'PF0TEST1\n' > "$W/dmi/product_serial"
printf '138a\n' > "$W/usb/1-1/idVendor"; printf '0097\n' > "$W/usb/1-1/idProduct"
RC=$(DESSERT_DMI="$W/dmi" DESSERT_DEV="$W/dev"; export DESSERT_DMI DESSERT_DEV; run_service 1)
printf '%s\n' "$RC" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp ' \
  && [ "$(cat "$W/dev/dessert-fp-dmi" 2>/dev/null)" = "$(printf '20HD000000\nPF0TEST1')" ] \
  && [ "$(stat -c %a "$W/dev/dessert-fp-dmi")" = 400 ] \
  && ok "Validity 138a:0097 starts the HAL with its DMI file (0400)" || bad "Validity selection or DMI file"
printf '0092\n' > "$W/usb/1-1/idProduct"; rm -f "$W/dev/dessert-fp-dmi"
RC=$(DESSERT_DMI="$W/dmi" DESSERT_DEV="$W/dev"; export DESSERT_DMI DESSERT_DEV; run_service 1)
printf '%s\n' "$RC" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp ' && [ -s "$W/dev/dessert-fp-dmi" ] \
  && ok "Validity 138a:0092 (HP) starts the HAL with its DMI file" || bad "Validity 0092 selection"
grep -q '"/dev/dessert-fp-dmi"' "$ROOT/fingerprint/validity.h" && ok "HAL reads the same DMI file" || bad "DMI file path differs"

# Goodix 27c6:533c (XPS 13 9310) runs dessert_fp_533c, only when it is on the stick
printf '27c6\n' > "$W/usb/1-1/idVendor"; printf '533c\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "Goodix 533c without dessert_fp_533c does not start a HAL" || bad "533c started without its binary"
cp "$W/dessert/dessert_fp" "$W/dessert/dessert_fp_533c"
printf '%s\n' "$(run_service 1)" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp_533c ' \
  && ok "Goodix 533c starts dessert_fp_533c" || bad "533c service selection"
rm -f "$W/dessert/dessert_fp_533c"
grep -q '"dsrt soft gatekeeper authtoken "' "$ROOT/fingerprint/gm168sec/dessert_fp_533c.c" \
  && ok "533c HAL checks tokens with soft_gk's key" || bad "533c HAL auth key differs from soft_gk"

# Synaptics Prometheus 06cb:00c4 runs the synaptics.h build, and only when it is on the stick
printf '06cb\n' > "$W/usb/1-1/idVendor"
printf '00c4\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "Synaptics 06cb:00c4 without dessert_fp_syna does not start a HAL" || bad "Synaptics started without its binary"
cp "$W/dessert/dessert_fp" "$W/dessert/dessert_fp_syna"
printf '%s\n' "$(run_service 1)" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp_syna ' \
  && ok "Synaptics 06cb:00c4 starts dessert_fp_syna" || bad "Synaptics service selection"
printf '00c5\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "unmatched Synaptics product does not start HAL" || bad "Synaptics USB product scoping"
rm -f "$W/dessert/dessert_fp_syna"
grep -q 'DDESSERT_FP_SYNAPTICS' "$ROOT/fingerprint/build.sh" && grep -q '#include "synaptics.h"' "$ROOT/fingerprint/dessert_fp.c" \
  && ok "Synaptics HAL build wiring" || bad "Synaptics HAL build wiring"

# Broadcom ControlVault 3 0a5c:5843 (Latitude 5420) runs the controlvault.h build, and only when it is on the stick
printf '0a5c\n' > "$W/usb/1-1/idVendor"
printf '5843\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "ControlVault 0a5c:5843 without dessert_fp_cv3 does not start a HAL" || bad "ControlVault started without its binary"
cp "$W/dessert/dessert_fp" "$W/dessert/dessert_fp_cv3"
printf '%s\n' "$(run_service 1)" | grep -q 'service dessert_fp /postinstall/dessert/dessert_fp_cv3 ' \
  && ok "ControlVault 0a5c:5843 starts dessert_fp_cv3" || bad "ControlVault service selection"
[ -z "$(run_service 0)" ] && ok "FINGERPRINT=0 keeps ControlVault off" || bad "ControlVault ignores FINGERPRINT=0"
printf '5842\n' > "$W/usb/1-1/idProduct"
[ -z "$(run_service 1)" ] && ok "unmatched Broadcom product does not start HAL" || bad "Broadcom USB product scoping"
rm -f "$W/dessert/dessert_fp_cv3"
grep -q 'DDESSERT_FP_CONTROLVAULT' "$ROOT/fingerprint/build.sh" && grep -q '#include "controlvault.h"' "$ROOT/fingerprint/dessert_fp.c" \
  && ok "ControlVault HAL build wiring" || bad "ControlVault HAL build wiring"

printf '27c6\n' > "$W/usb/1-1/idVendor"
printf '6384\n' > "$W/usb/1-1/idProduct"
mv "$W/dessert/dessert_fp" "$W/dessert/dessert_fp.missing"
[ -z "$(run_service 1)" ] && ok "missing HAL binary does not start service" || bad "missing binary handling"

grep -q 'FINGERPRINT=1' "$ROOT/usb/dessert.cfg" &&
  grep -q 'fingerprint/build_image.sh lapis/parts' "$ROOT/build.sh" &&
  grep -q 'dessert_fp' "$ROOT/tools/make_dessert86_image.sh" &&
  grep -q 'dessert_fp' "$ROOT/tools/deploy_stick.sh" &&
  grep -q 'dessert_fp' "$ROOT/usb/install.sh" \
  && ok "build, image, deploy, and install packaging" || bad "HAL packaging wiring"

grep -q 'sensor initialization attempt %d/12' "$ROOT/fingerprint/dessert_fp.c" &&
  grep -q 'no usable %s sensor after 12 attempts' "$ROOT/fingerprint/dessert_fp.c" \
  && ok "bounded Goodix startup probe reports each result" || bad "Goodix probe diagnostics"

awk '
  /^if \[ "\$\{DESSERT_IPU6_CAMERA_BRIDGE:-0\}" = 1 \]; then/ { camera=1 }
  camera && /FINGERPRINT\)/ { found = ($0 ~ /value=1/) }
  END { exit !found }
' "$ROOT/tools/make_dessert86_image.sh" \
  && ok "Latitude camera diagnostic image keeps Goodix HAL enabled" \
  || bad "camera image disables Goodix HAL"

# ChromeOS fingerprint MCU (no USB reader): dessert_fp_cros takes the same service, with /dev/cros_fp made system's
cc -std=gnu11 -O2 -Wall -Wextra -Werror -o "$W/crosfp_sim_test" "$ROOT/fingerprint/crosfp_sim_test.c"
"$W/crosfp_sim_test" | grep -q '^CROSFP_SIM_TEST_PASS$' \
  && ok "simulated ChromeOS FPMCU: seed, enroll, match, template update, delete, MCU reboot, cancel" \
  || bad "CrosFP simulated-MCU tests"
mkdir -p "$W/cros_fp_sys"
: > "$W/dessert/dessert_fp_cros"; chmod +x "$W/dessert/dessert_fp_cros"
printf '0000\n' > "$W/usb/1-1/idProduct"
RC=$(DESSERT_CROS_FP_SYS="$W/cros_fp_sys" run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp_cros' &&
  printf '%s\n' "$RC" | grep -q '^ *chown system system /dev/cros_fp$' &&
  printf '%s\n' "$RC" | grep -q '^ *chmod 0660 /dev/cros_fp$' &&
  printf '%s\n' "$RC" | grep -q 'interface aidl android.hardware.biometrics.fingerprint.IFingerprint/default' &&
  printf '%s\n' "$RC" | grep -q 'start dessert_fp' \
  && ok "ChromeOS FPMCU: dessert_fp_cros service with /dev/cros_fp permissions" || bad "CrosFP service selection"
RC=$(DESSERT_CROS_FP_SYS="$W/cros_fp_sys" FINGERPRINT_CROSFP=0 run_service default)
[ -z "$RC" ] && ok "FINGERPRINT_CROSFP=0 leaves Google's CrosFP HAL" || bad "FINGERPRINT_CROSFP=0 still starts a HAL"
RC=$(DESSERT_CROS_FP_SYS="$W/cros_fp_sys" run_service 0)
[ -z "$RC" ] && ok "FINGERPRINT=0 also disables the CrosFP HAL" || bad "FINGERPRINT=0 starts the CrosFP HAL"
rm -f "$W/dessert/dessert_fp_cros"
RC=$(DESSERT_CROS_FP_SYS="$W/cros_fp_sys" run_service default)
[ -z "$RC" ] && ok "missing dessert_fp_cros does not start a service" || bad "service without dessert_fp_cros"
printf '27c6\n' > "$W/usb/1-1/idVendor"; printf '6384\n' > "$W/usb/1-1/idProduct"
: > "$W/dessert/dessert_fp"; chmod +x "$W/dessert/dessert_fp"	# moved away by the missing-binary check above
: > "$W/dessert/dessert_fp_cros"; chmod +x "$W/dessert/dessert_fp_cros"
RC=$(DESSERT_CROS_FP_SYS="$W/cros_fp_sys" run_service default)
printf '%s\n' "$RC" | grep -q '^service dessert_fp /postinstall/dessert/dessert_fp ' &&
  ! printf '%s\n' "$RC" | grep -q 'cros_fp' \
  && ok "a USB reader wins over a ChromeOS FPMCU" || { bad "USB/CrosFP precedence"; printf "%s\n" "$RC" | head -3 >&2; }
rm -f "$W/dessert/dessert_fp_cros"

[ "$fail" = 0 ] && echo DESSERT_FP_TEST_PASS
exit "$fail"
