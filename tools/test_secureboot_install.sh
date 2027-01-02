#!/bin/sh
# usb/install.sh's Secure Boot handling (docs/secure-boot.md), run as install.sh's own code on fake EFI partitions:
#   - with Secure Boot on (the firmware's SecureBoot variable, or SECURE_BOOT=1) the kernel's folder gets the shim chain:
#     BOOTX64.EFI = shim, grubx64.efi = kernel, mmx64.efi, DESSERT_MOK.cer; off (or SECURE_BOOT=0) the kernel alone as BOOTX64.EFI
#   - a plain install becomes the chain and back without ever holding two kernels; efi_chain sees an existing chain
#   - Secure Boot on without dessert/secureboot/ on the stick stops the install
#   - the stick's kernel is grubx64.efi next to shim, never shim itself
# Usage: tools/test_secureboot_install.sh  -> test_secureboot_install: PASS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
G=$T/stick/dessert; L=$T/log; I=$T/none; mkdir -p "$G/secureboot" "$L" "$T/fw/efivars"
# the Secure Boot block (SBDIR= ... efi_check_boot), with the EFI paths moved into $T
awk '/^SBDIR=\$G\/secureboot$/ { on = 1 } on { print } on && /^efi_check_boot\(\) \{/ { last = 1 } last && /^}$/ { exit }' "$ROOT/usb/install.sh" \
  | sed -e "s#/mnt/nefi#$T/nefi#g" -e "s#/sys/firmware/efi#$T/fw#g" > "$T/sb.sh"
grep -q '^efi_put_boot() {' "$T/sb.sh" && grep -q '^efi_check_boot() {' "$T/sb.sh" || { echo "FAIL: the Secure Boot block was not found in usb/install.sh"; exit 1; }
# the stick's kernel lookup (KERNEL="" ... done)
mk_kernel() { { head -c 514 /dev/zero; printf 'HdrS %s' "$2"; } > "$1"; }
eval "$(grep '^is_kernel() {' "$ROOT/usb/install.sh")"
awk '/^KERNEL=""$/ { on = 1 } on { print } on && /^done$/ { exit }' "$ROOT/usb/install.sh" | sed -e "s#/mnt/stickefi#$T/stickefi#g" -e "s#/dessert/EFI#$T/nodessert/EFI#g" > "$T/kl.sh"
grep -q 'grubx64.efi' "$T/kl.sh" || { echo "FAIL: the stick kernel lookup was not found in usb/install.sh"; exit 1; }
echo shim > "$G/secureboot/shimx64.efi"; echo mokmanager > "$G/secureboot/mmx64.efi"; echo cert > "$G/secureboot/DESSERT_MOK.cer"
echo kernel-new > "$T/kernel"; KERNEL=$T/kernel
say() { echo "$*" >> "$T/said"; }
die() { echo "DIE: $*" >> "$T/said"; exit 3; }
check() { cmp -s "$1" "$2" || die "verify failed: $2"; }
modprobe() { :; }; mount() { return 1; }
# Like busybox on the real efivarfs, where files cannot be positioned: "od -j N FILE" shows the first bytes, and there is no error.
od() { case " $* " in *" -j"*efivars*) for _a; do shift; case $_a in -j*) ;; *) set -- "$@" "$_a";; esac; done;; esac; command od "$@"; }
fw_sb() { printf '\007\000\000\000\00'"$1" > "$T/fw/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"; }
fail=0
ok()  { echo "ok $1"; }
bad() { echo "FAIL $1"; [ -f "$T/said" ] && sed 's/^/    /' "$T/said"; fail=1; }
f() { cat "$T/nefi/$1" 2>/dev/null; }
# run SECURE_BOOT FIRMWARE(0|1) COMMANDS: the block sourced in a subshell, then COMMANDS
run() { rm -f "$T/said"; ( SECURE_BOOT=$1; fw_sb "$2"; . "$T/sb.sh"; eval "$3" ); }

rm -rf "$T/nefi"
run auto 1 'efi_put_boot EFI/BOOT $SB_CHAIN; efi_check_boot EFI/BOOT $SB_CHAIN' \
  && [ "$(f EFI/BOOT/BOOTX64.EFI)" = shim ] && [ "$(f EFI/BOOT/grubx64.efi)" = kernel-new ] && [ "$(f EFI/BOOT/mmx64.efi)" = mokmanager ] && [ "$(f EFI/BOOT/DESSERT_MOK.cer)" = cert ] \
  && ok "Secure Boot on (firmware): clean install gets shim -> grubx64.efi (kernel), MokManager and the certificate" || bad "Secure Boot on: chain"
rm -rf "$T/nefi"
run auto 0 'efi_put_boot EFI/dessert86 $SB_CHAIN; efi_check_boot EFI/dessert86 $SB_CHAIN' \
  && [ "$(f EFI/dessert86/BOOTX64.EFI)" = kernel-new ] && [ ! -e "$T/nefi/EFI/dessert86/grubx64.efi" ] && [ ! -e "$T/nefi/EFI/dessert86/mmx64.efi" ] \
  && ok "Secure Boot off: the kernel alone as BOOTX64.EFI, as before" || bad "Secure Boot off: plain"
run 1 0 'efi_put_boot EFI/dessert86 $SB_CHAIN; efi_check_boot EFI/dessert86 $SB_CHAIN' \
  && [ "$(f EFI/dessert86/BOOTX64.EFI)" = shim ] && [ "$(f EFI/dessert86/grubx64.efi)" = kernel-new ] \
  && ok "SECURE_BOOT=1: a plain install becomes the chain (old kernel removed first)" || bad "plain -> chain"
run auto 0 'efi_chain EFI/dessert86' && ok "efi_chain sees the installed chain" || bad "efi_chain"
echo kernel-newer > "$T/kernel"
run auto 0 'efi_put_boot EFI/dessert86 1; efi_check_boot EFI/dessert86 1' \
  && [ "$(f EFI/dessert86/grubx64.efi)" = kernel-newer ] && [ "$(f EFI/dessert86/BOOTX64.EFI)" = shim ] \
  && ok "update of a chain install: only grubx64.efi changes" || bad "chain update"
run 0 1 'efi_put_boot EFI/dessert86 $SB_CHAIN; efi_check_boot EFI/dessert86 $SB_CHAIN' \
  && [ "$(f EFI/dessert86/BOOTX64.EFI)" = kernel-newer ] && [ ! -e "$T/nefi/EFI/dessert86/grubx64.efi" ] && [ ! -e "$T/nefi/EFI/dessert86/mmx64.efi" ] \
  && ok "SECURE_BOOT=0: the chain goes back to the kernel alone (no shim files left for the updater)" || bad "chain -> plain"
mv "$G/secureboot" "$G/secureboot.off"
run auto 1 'echo SB_CHAIN=$SB_CHAIN' >/dev/null; [ $? = 3 ] && grep -q "no shim" "$T/said" \
  && ok "Secure Boot on without dessert/secureboot/ on the stick: stops" || bad "missing shim"
mv "$G/secureboot.off" "$G/secureboot"
mkdir -p "$T/stickefi/EFI/BOOT"; cp "$G/secureboot/shimx64.efi" "$T/stickefi/EFI/BOOT/BOOTX64.EFI"; mk_kernel "$T/stickefi/EFI/BOOT/grubx64.efi" stick
( . "$T/kl.sh"; [ "$KERNEL" = "$T/stickefi/EFI/BOOT/grubx64.efi" ] ) && ok "the stick's kernel is grubx64.efi next to shim" || bad "stick kernel lookup (chain)"
echo "a boot menu" > "$T/stickefi/EFI/BOOT/BOOTX64.EFI"; mkdir -p "$T/stickefi/EFI/dessert"; cp "$T/stickefi/EFI/BOOT/BOOTX64.EFI" "$T/stickefi/EFI/dessert/"
( . "$T/kl.sh"; [ "$KERNEL" = "$T/stickefi/EFI/BOOT/grubx64.efi" ] ) && ok "a boot menu is never taken for the kernel" || bad "stick kernel lookup (boot menu)"
rm "$T/stickefi/EFI/dessert/BOOTX64.EFI"; cp "$G/secureboot/shimx64.efi" "$T/stickefi/EFI/BOOT/BOOTX64.EFI"
rm "$T/stickefi/EFI/BOOT/grubx64.efi"; mkdir -p "$T/stick/EFI/BOOT"; mk_kernel "$T/stick/EFI/BOOT/BOOTX64.EFI" copy
( . "$T/kl.sh"; [ "$KERNEL" = "$G/../EFI/BOOT/BOOTX64.EFI" ] ) && ok "shim alone on the stick's EFI partition is never taken for the kernel" || bad "stick kernel lookup (shim skipped)"
[ $fail = 0 ] && echo "test_secureboot_install: PASS"
exit $fail
