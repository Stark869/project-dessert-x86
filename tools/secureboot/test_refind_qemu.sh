#!/bin/sh
# Boots the dual-boot startup menu with Secure Boot (docs/secure-boot.md) in QEMU with OVMF, laid out as Setup-Boot-Menu.bat does it:
#   Boot entry -> \EFI\refind\shimx64.efi (Microsoft-signed shim) -> grubx64.efi (rEFInd, signed with the Dessert MOK) -> the menu entry.
#   \EFI\dessert86\ holds install.sh's chain: BOOTX64.EFI = shim, grubx64.efi = kernel.
# Cases:
#   dessert   Secure Boot on, key enrolled: rEFInd starts Project Dessert x86 (a second shim, then the kernel) and the kernel runs
#   bootnum   the same through a "firmware_bootnum" entry (what Windows gets when BitLocker is on): restart into that Boot#### entry
#   windows   the same, rEFInd starts Windows' own boot manager, which must end on the same screen as in "winctl" (there is no Windows
#             on the test disk, so that is its recovery screen). Only if WINBOOT (default: this PC's bootmgfw.efi under WSL) exists.
#   winctl    the control for it: the firmware starts Windows' boot manager itself
#   unsigned  a kernel without signature: rEFInd must refuse it
#   nomok     key not enrolled: shim refuses rEFInd and starts MokManager
#   off       Secure Boot off: the same chain starts the kernel
#   direct    Secure Boot off: the firmware starts refind_x64.efi itself (the layout without shim), and the kernel (alone) runs
# Each case ends as soon as its result is known (DEADLINE seconds at most); three run at a time. Logs: build/refindqemu-last/.
#
#   sh tools/secureboot/test_refind_qemu.sh [KERNEL] [CASE...]     -> REFIND_QEMU_TEST_PASS
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
K=${1:-$ROOT/usb/out/BOOTX64.EFI}; [ $# -gt 0 ] && shift
K=$(cd "$(dirname "$K")" && pwd)/$(basename "$K")
WINBOOT=${WINBOOT:-/mnt/c/Windows/Boot/EFI/bootmgfw.efi}
CASES=${*:-dessert bootnum windows winctl unsigned nomok off direct}
sh "$ROOT/tools/secureboot/sign_kernel.sh" --check "$ROOT/usb/refind/refind_x64.efi"
sh "$ROOT/tools/secureboot/sign_kernel.sh" --check "$K"
mkdir -p "$ROOT/build"; T=$(mktemp -d "$ROOT/build/refindqemu.XXXXXX"); trap 'rm -rf "$T"' EXIT
if [ -f "$WINBOOT" ]; then cp "$WINBOOT" "$T/bootmgfw.efi"; else
  CASES=$(echo " $CASES " | sed 's/ windows / /; s/ winctl / /'); echo "skip windows, winctl: no $WINBOOT"; fi
truncate -s 203M "$T/gpt.img"; echo 'start=2048, size=409600, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B' | sfdisk -q --label gpt "$T/gpt.img"
KVM=; [ -c /dev/kvm ] && KVM="--device /dev/kvm"
cat > "$T/watch.py" <<'PY'
"""watch.py CASE DEADLINE: polls the VM until the kernel runs or the serial log shows a refusal; prints kernel|refused|timeout.
For the Windows cases: "still" once the screen has not changed for 10 s (the boot manager's own screen; rEFInd's menu lasts 1 s)."""
import hashlib, json, os, re, socket, sys, time
case, deadline = sys.argv[1], time.time() + int(sys.argv[2])
p = case + '.qmp'
while not os.path.exists(p) and time.time() < deadline: time.sleep(.1)
s = socket.socket(socket.AF_UNIX); s.connect(p); f = s.makefile('rw')
def cmd(name, **a):
    f.write(json.dumps({'execute': name, 'arguments': a}) + '\n'); f.flush()
    while True:
        r = json.loads(f.readline())
        if 'return' in r or 'error' in r: return r
f.readline(); cmd('qmp_capabilities')
REFUSED = re.compile(rb'Shim UEFI key management|Verification failed|Security Violation|Secure Boot validation failure|Policy Failure', re.I)
verdict, since, shot, still = 'timeout', None, None, time.time()
while time.time() < deadline:
    regs = cmd('human-monitor-command', **{'command-line': 'info registers'}).get('return', '')
    m = re.search(r'RIP=([0-9a-f]+)', regs)
    if m and re.match(r'ffffffff[89ab]', m.group(1)): verdict = 'kernel'; break
    if case.startswith('win'):
        cmd('screendump', filename='/t/%s.ppm' % case)
        b = open(case + '.ppm', 'rb').read(); h = hashlib.sha256(b).digest()
        if h != shot or len(set(b[20:])) < 2: shot, still = h, time.time()        # changed, or still one plain colour
        elif time.time() - still > 10: verdict = 'still'; break
    log = re.sub(rb'\x1b\[[0-9;]*[A-Za-z]', b'', open(case + '.log', 'rb').read())
    if REFUSED.search(log):
        since = since or time.time()
        if time.time() - since > 8: verdict = 'refused'; break      # and the kernel has not started in the meantime
    time.sleep(.5)
cmd('screendump', filename='/t/%s.png' % case, format='png')
print(verdict); cmd('quit')
PY
docker run --rm -i $KVM -e CASES="$CASES" -e DEADLINE="${DEADLINE:-90}" -v "$K":/in/kernel.efi:ro -v "$ROOT/usb/secureboot":/in/sb:ro \
  -v "$ROOT/usb/refind":/in/refind:ro -v "$T":/t dessert-secureboot sh -s <<'IN'
set -u
cd /t
ACC="-accel tcg"; [ -c /dev/kvm ] && ACC="-accel kvm"
O=/usr/share/OVMF; G=605dab50-e046-4300-abb6-3dd810dd8b23
openssl x509 -inform DER -in /in/sb/DESSERT_MOK.cer -out mok.pem
cp /in/kernel.efi unsigned.efi; sbattach --remove unsigned.efi >/dev/null 2>&1
disk() { # CASE BOOTNUM: the EFI partition of a dual boot; BOOTNUM = Project Dessert x86's own Boot#### entry
  cp gpt.img $1.img; mkfs.fat -F 32 --offset 2048 $1.img 204800 >/dev/null 2>&1; i=$1.img@@1M
  mmd -i $i ::/EFI ::/EFI/refind ::/EFI/dessert86 ::/EFI/Microsoft ::/EFI/Microsoft/Boot
  mcopy -s -i $i /in/refind/icons ::/EFI/refind/
  mcopy -i $i /in/refind/refind_x64.efi ::/EFI/refind/refind_x64.efi
  mcopy -i $i /in/refind/refind_x64.efi ::/EFI/refind/grubx64.efi
  mcopy -i $i /in/sb/shimx64.efi /in/sb/mmx64.efi /in/sb/DESSERT_MOK.cer ::/EFI/refind/
  case $1 in
    unsigned) mcopy -i $i unsigned.efi ::/EFI/dessert86/BOOTX64.EFI;;
    direct)   mcopy -i $i /in/kernel.efi ::/EFI/dessert86/BOOTX64.EFI;;
    *)        mcopy -i $i /in/sb/shimx64.efi ::/EFI/dessert86/BOOTX64.EFI; mcopy -i $i /in/kernel.efi ::/EFI/dessert86/grubx64.efi
              mcopy -i $i /in/sb/mmx64.efi /in/sb/DESSERT_MOK.cer ::/EFI/dessert86/;;
  esac
  [ -f bootmgfw.efi ] && mcopy -i $i bootmgfw.efi ::/EFI/Microsoft/Boot/bootmgfw.efi
  sed 's/^timeout .*/timeout 1/; s/^default_selection .*/default_selection "Googlebook OS (Project Dessert x86)"/' /in/refind/refind.conf > $1.conf
  case $1 in windows|bootnum) sed -i 's/^default_selection .*/default_selection "Windows"/' $1.conf;; esac
  [ $1 = bootnum ] && sed -i 's/^\( *\)loader .*bootmgfw.efi.*/\1firmware_bootnum '$2' # BitLocker/' $1.conf
  echo "log_level 1" >> $1.conf
  mcopy -i $i $1.conf ::/EFI/refind/refind.conf && mdir -b -i $i ::/EFI/dessert86/BOOTX64.EFI >/dev/null   # the last files arrived
}
vm() { # CASE
  first='\EFI\refind\shimx64.efi'; sb="--add-mok $G mok.pem"
  case $1 in
    nomok)  sb=;;
    winctl) first='\EFI\Microsoft\Boot\bootmgfw.efi';;
    off)    sb="--set-false SecureBootEnable";;
    direct) sb="--set-false SecureBootEnable"; first='\EFI\refind\refind_x64.efi';;
  esac
  # the menu's entry first, then Project Dessert x86's own
  virt-fw-vars -i $O/OVMF_VARS_4M.ms.fd -o $1.fd $sb --append-boot-filepath "$first" >$1.vars 2>&1 \
    && virt-fw-vars --inplace $1.fd --append-boot-filepath '\EFI\dessert86\BOOTX64.EFI' >>$1.vars 2>&1 || { echo "vars failed" > $1.result; return; }
  disk $1 "$(sed -n 's/.*create variable Boot\([0-9A-F]\{4\}\)$/\1/p' $1.vars | tail -n 1)" || { echo "disk failed" > $1.result; return; }
  : > $1.log
  qemu-system-x86_64 $ACC -machine q35,smm=on -cpu max -m 1024 -display none -vga std -monitor none -qmp unix:$1.qmp,server=on,wait=off \
    -global driver=cfi.pflash01,property=secure,value=on \
    -drive if=pflash,format=raw,unit=0,readonly=on,file=$O/OVMF_CODE_4M.secboot.fd -drive if=pflash,format=raw,unit=1,file=$1.fd \
    -drive if=none,id=esp,format=raw,file=$1.img -device virtio-blk-pci,drive=esp \
    -net none -serial file:$1.log < /dev/null > $1.qemu 2>&1 &
  q=$!
  python3 watch.py $1 $DEADLINE > $1.result 2>$1.err
  kill $q 2>/dev/null; wait $q 2>/dev/null
  tr -d '\r' < $1.log | sed 's/\x1b\[[0-9;]*[A-Za-z]//g' > $1.txt
  mcopy -n -i $1.img@@1M ::/EFI/refind/refind.log $1.refind 2>/dev/null && { iconv -f UTF-16 -t UTF-8 $1.refind > $1.rlog 2>/dev/null || tr -d '\0' < $1.refind > $1.rlog; }
  rm -f $1.img $1.fd
}
set -- $CASES
while [ $# -gt 0 ]; do
  vm $1 & a=$!; shift
  b=; c=; if [ $# -gt 0 ]; then vm $1 & b=$!; shift; fi; if [ $# -gt 0 ]; then vm $1 & c=$!; shift; fi
  wait $a $b $c
done
chmod -R a+rwX /t
IN
rc=0; L=$ROOT/build/refindqemu-last; rm -rf "$L"; mkdir -p "$L"
for x in txt rlog result err qemu png conf vars; do cp "$T"/*.$x "$L/" 2>/dev/null || true; done
res() { cat "$T/$1.result" 2>/dev/null; }
menu() { grep -qi "rEFInd" "$T/$1.rlog" 2>/dev/null; }          # rEFInd itself ran (it wrote its log)
same_screen() { # less than 1 % of the bytes differ
  python3 -I -c 'import sys; a, b = (open(f, "rb").read() for f in sys.argv[1:]); sys.exit(not (len(a) == len(b) and sum(x != y for x, y in zip(a, b)) < len(a) / 100))' \
    "$T/windows.ppm" "$T/winctl.ppm"; }
for c in $CASES; do
  case $c in
    dessert) if [ "$(res $c)" = kernel ] && menu $c; then r=0; else r=1; fi; m="Secure Boot on: shim -> rEFInd -> shim -> kernel, the kernel runs";;
    bootnum) if [ "$(res $c)" = kernel ] && menu $c; then r=0; else r=1; fi; m="Secure Boot on: a firmware_bootnum entry restarts into that Boot#### entry";;
    windows)  if [ "$(res $c)" = still ] && menu $c && grep -q "Launching 'bootmgfw.efi'" "$T/$c.rlog" && same_screen; then r=0; else r=1; fi
              m="Secure Boot on: rEFInd starts Windows' boot manager, same screen as started directly";;
    winctl)   if [ "$(res $c)" = still ] && ! menu $c && ! grep -q "Interactive Shell" "$T/$c.txt"; then r=0; else r=1; fi; m="Secure Boot on: Windows' boot manager started directly (control)";;
    unsigned) if [ "$(res $c)" != kernel ] && menu $c; then r=0; else r=1; fi; m="Secure Boot on: rEFInd refuses a kernel without signature";;
    nomok) if [ "$(res $c)" = refused ] && ! menu $c; then r=0; else r=1; fi; m="Secure Boot on, key not enrolled: shim refuses rEFInd, MokManager starts";;
    off) if [ "$(res $c)" = kernel ] && menu $c; then r=0; else r=1; fi; m="Secure Boot off: the same chain starts the kernel";;
    direct) if [ "$(res $c)" = kernel ] && menu $c; then r=0; else r=1; fi; m="Secure Boot off: refind_x64.efi without shim starts the kernel";;
    *) echo "unknown case $c"; r=1; m=$c;;
  esac
  if [ $r = 0 ]; then echo "ok   $m"; else echo "FAIL $m ($(res $c))"; rc=1; fi
done
[ $rc = 0 ] && echo REFIND_QEMU_TEST_PASS || { echo "logs: $L"; echo REFIND_QEMU_TEST_FAIL; exit 1; }
