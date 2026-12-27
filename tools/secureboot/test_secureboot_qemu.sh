#!/bin/sh
# Boots the Secure Boot chain (docs/secure-boot.md) in QEMU with OVMF, in the dessert-secureboot image:
#   EFI/BOOT/BOOTX64.EFI = usb/secureboot/shimx64.efi (Fedora shim 16.1, Microsoft-signed), grubx64.efi = the kernel, mmx64.efi.
# Cases (each must hold, else SECUREBOOT_QEMU_TEST_FAIL):
#   on+mok      Secure Boot on (Microsoft's keys, OVMF_VARS_4M.ms.fd), DESSERT_MOK.cer in MokList, signed kernel: shim logs
#               "Verification succeeded" and the kernel runs.
#   on+nomok    the same without the key enrolled: shim refuses the kernel and starts MokManager ("Shim UEFI key management"),
#               where the owner enrols the key.
#   on+unsigned key enrolled, kernel signature removed: shim refuses it.
#   off         Secure Boot off (OVMF_CODE_4M.fd): shim starts the kernel anyway.
# "The kernel runs": the kernel prints nothing on the serial port (its built-in command line has console=tty0 loglevel=4), so the test
# asks QEMU for the CPU's instruction pointer after the wait: a kernel address (0xffffffff80000000-0xffffffffbfffffff, randomised by KASLR) means the kernel took over from the
# firmware and shim, which run at low addresses.
#
#   sh tools/secureboot/test_secureboot_qemu.sh [KERNEL]      (default usb/out/BOOTX64.EFI)  -> SECUREBOOT_QEMU_TEST_PASS
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
K=$(cd "$(dirname "${1:-$ROOT/usb/out/BOOTX64.EFI}")" && pwd)/$(basename "${1:-$ROOT/usb/out/BOOTX64.EFI}")
T=$(mktemp -d "$ROOT/build/sbqemu.XXXXXX"); trap 'rm -rf "$T"' EXIT
KVM=; [ -c /dev/kvm ] && KVM="--device /dev/kvm"
docker run --rm -i $KVM -v "$K":/in/kernel.efi:ro -v "$ROOT/usb/secureboot":/in/sb:ro -v "$T":/t dessert-secureboot sh -s <<'IN'
set -u
cd /t
ACC="-accel tcg"; [ -c /dev/kvm ] && ACC="-accel kvm"
openssl x509 -inform DER -in /in/sb/DESSERT_MOK.cer -out mok.pem
cp /in/kernel.efi signed.efi; cp /in/kernel.efi unsigned.efi; sbattach --remove unsigned.efi >/dev/null 2>&1
esp() { # NAME KERNEL: a FAT disk with the chain
  mkfs.fat -C -F 32 $1.img 102400 >/dev/null
  mmd -i $1.img ::/EFI ::/EFI/BOOT
  mcopy -i $1.img /in/sb/shimx64.efi ::/EFI/BOOT/BOOTX64.EFI
  mcopy -i $1.img /in/sb/mmx64.efi /in/sb/DESSERT_MOK.cer ::/EFI/BOOT/
  mcopy -i $1.img $2 ::/EFI/BOOT/grubx64.efi
}
esp signed signed.efi; esp unsigned unsigned.efi
O=/usr/share/OVMF; G=605dab50-e046-4300-abb6-3dd810dd8b23
virt-fw-vars -i $O/OVMF_VARS_4M.ms.fd -o vars-mok.fd --add-mok $G mok.pem --set-shim-verbose >/dev/null 2>&1 || echo "virt-fw-vars --add-mok failed"
virt-fw-vars -i $O/OVMF_VARS_4M.ms.fd -o vars-nomok.fd --set-shim-verbose >/dev/null 2>&1 || cp $O/OVMF_VARS_4M.ms.fd vars-nomok.fd
virt-fw-vars -i $O/OVMF_VARS_4M.fd -o vars-off.fd --set-shim-verbose >/dev/null 2>&1 || cp $O/OVMF_VARS_4M.fd vars-off.fd
cat > rip.py <<'PY'
import json, socket, sys, time
s = socket.socket(socket.AF_UNIX); s.connect(sys.argv[1]); f = s.makefile('rw')
def cmd(c):
    f.write(json.dumps(c) + '\n'); f.flush()
    while True:
        r = json.loads(f.readline())
        if 'return' in r or 'error' in r: return r
f.readline(); cmd({'execute': 'qmp_capabilities'})
r = cmd({'execute': 'human-monitor-command', 'arguments': {'command-line': 'info registers'}}).get('return', '')
rip = [l for l in r.splitlines() if 'RIP=' in l]
print(rip[0].split('RIP=')[1].split()[0] if rip else 'none')
cmd({'execute': 'quit'})
PY
run() { # NAME CODE VARS DISK SECONDS: the serial log in NAME.txt, the instruction pointer after SECONDS in NAME.rip
  ( sleep $5; python3 rip.py /t/$1.qmp > $1.rip 2>/dev/null || echo none > $1.rip ) &
  timeout $(( $5 + 30 )) qemu-system-x86_64 $ACC -machine q35,smm=on -cpu max -m 2048 -nographic -no-reboot -qmp unix:/t/$1.qmp,server=on,wait=off \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=$2 -drive if=pflash,format=raw,unit=1,file=$3 \
    -drive if=none,id=esp,format=raw,file=$4.img -device virtio-blk-pci,drive=esp,bootindex=1 \
    -net none -serial stdio < /dev/null > $1.log 2>&1
  wait
  tr -d '\r' < $1.log | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' > $1.txt
}
S=${SB_TEST_SECONDS:-45}
run on_mok      $O/OVMF_CODE_4M.secboot.fd vars-mok.fd   signed   $S
run on_nomok    $O/OVMF_CODE_4M.secboot.fd vars-nomok.fd signed   $S
run on_unsigned $O/OVMF_CODE_4M.secboot.fd vars-mok.fd   unsigned $S
run off         $O/OVMF_CODE_4M.fd         vars-off.fd   signed   $S
IN
rc=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1"; rc=1; }
has() { grep -q "$2" "$T/$1.txt"; }
kernel_runs() { _r=$(cat "$T/$1.rip" 2>/dev/null); echo "     $1: RIP=$_r"; case $_r in ffffffff[89ab]*) return 0;; *) return 1;; esac; }
has on_mok "Verification succeeded" && has on_mok "dessert86, 1, Project Dessert x86" && ! has on_mok "Verification failed" && kernel_runs on_mok \
  && ok "Secure Boot on, key enrolled: shim checks .sbat and the MOK signature, and the kernel runs" || bad "on+mok"
has on_nomok "Verification failed" && has on_nomok "Shim UEFI key management" && ! kernel_runs on_nomok \
  && ok "Secure Boot on, no key: shim refuses the kernel and starts MokManager (key enrolment)" || bad "on+nomok"
has on_unsigned "Verification failed" && ! kernel_runs on_unsigned && ok "Secure Boot on, key enrolled, unsigned kernel: refused" || bad "on+unsigned"
! has off "Verification failed" && kernel_runs off && ok "Secure Boot off: shim starts the kernel" || bad "off"
if [ $rc = 0 ]; then echo SECUREBOOT_QEMU_TEST_PASS; else
  for c in on_mok on_nomok on_unsigned off; do echo "---- $c (last lines)"; tail -n 25 "$T/$c.txt"; done
  mkdir -p "$ROOT/build/sbqemu-last" && cp "$T"/*.txt "$T"/*.rip "$ROOT/build/sbqemu-last/" 2>/dev/null
  echo SECUREBOOT_QEMU_TEST_FAIL; exit 1; fi
