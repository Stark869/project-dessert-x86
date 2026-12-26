#!/bin/sh
# Test of the docker-free image builder (tools/build_windows.py + tools/imgfs.py, what build.cmd runs on Windows): builds the
# standard and the looper image from a copy of usb/ with a fake module tree and a fake super.img, then checks them with the
# Linux tools the docker build uses: sfdisk (GPT), fsck.fat + mtools (FAT32, long names, the files), e2fsck/resize2fs (ext4).
# Also checks that CRLF that git puts in a Windows checkout is undone for stick scripts and kept for .bat files.
#   sh tools/test_build_windows.sh        (needs python3, sfdisk, fsck.fat, mtools, e2fsprogs; ~2 GB temp disk, sparse)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
for c in python3 sfdisk fsck.fat mcopy mdir e2fsck resize2fs; do
  command -v $c >/dev/null 2>&1 || { echo "FAIL: missing $c (apt install fdisk dosfstools mtools e2fsprogs)"; exit 1; }
done
T=$(mktemp -d "${TMPDIR:-/tmp}/buildwin.XXXXXX"); trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $*"; }
bad() { echo "FAIL $*"; fails=$((fails+1)); }

# a usb/ tree like the one build.sh leaves: the repository's files + downloaded modules (faked) + a stick script with CRLF
cp -R "$ROOT/usb" "$T/usb"
for d in firmware patched audio installer kmod modules surface ksu thermal display modem linux; do mkdir -p "$T/usb/$d"; done
[ -s "$T/usb/dessert86-updater.apk" ] || echo 'fake toolbox apk' > "$T/usb/dessert86-updater.apk"   # ignored by git: build.sh/build.cmd download it
M="$T/usb/modules/lib/modules/6.18.21-dessert-whl+"; mkdir -p "$M/kernel/drivers/iio/accel"
echo fake > "$M/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko"; echo dep > "$M/modules.dep"
printf '#!/bin/sh\r\necho crlf\r\n' > "$T/usb/hook.sh"
mkdir -p "$T/usb/firmware/Long Name Dir"; printf 'x%.0s' $(seq 1 5000) > "$T/usb/firmware/Long Name Dir/a_very_long_file_name.with.dots.bin"
for i in $(seq 1 40); do echo $i > "$T/usb/firmware/same_prefix_file_$i.txt"; done
dd if=/dev/urandom of="$T/super.img" bs=1M count=3 status=none; truncate -s 300M "$T/super.img"
printf 'system_a 2048 1000\r\n' > "$T/super.layout"   # as older Windows builds left it in build/ or dist/

build() { # type data_size -> image path
  ( cd "$T" && python3 -c '
import sys, types; sys.path.insert(0, sys.argv[1] + "/tools"); import build_windows as b
b.ROOT = sys.argv[2]; import os; os.makedirs(sys.argv[2] + "/kernel/out", exist_ok=True)
open(sys.argv[2] + "/kernel/out/busybox", "wb").write(b"\x7fELFfake")
a = types.SimpleNamespace(type=sys.argv[3], data_size=int(sys.argv[4]), debug_logs=False, camera_bridge=False, set=["DENSITY=160"])
print(b.make_image(sys.argv[2] + "/usb", a, sys.argv[2] + "/super.img", sys.argv[2] + "/super.layout"))' "$ROOT" "$T" "$1" "$2" ) > "$T/build-$1.log" 2>&1
}

part() { # image n out: copy partition n out of the image (sparse)
  _l=$(sfdisk -d "$1" | grep "^$1$2 ") ; _s=$(echo "$_l" | sed 's/.*start= *\([0-9]*\).*/\1/'); _n=$(echo "$_l" | sed 's/.*size= *\([0-9]*\).*/\1/')
  dd if="$1" of="$3" bs=512 skip="$_s" count="$_n" conv=sparse status=none
}

check_fat() { # fatfile label what
  fsck.fat -n "$1" > "$T/fsck.out" 2>&1 && ok "$3: fsck.fat clean" || { bad "$3: fsck.fat"; cat "$T/fsck.out"; }
  mdir -i "$1" ::/ 2>/dev/null | grep -q "Volume in drive : is $2" && ok "$3: label $2" || bad "$3: label is not $2"
}

# ---- standard image
if build standard 0; then
  IMG=$(tail -1 "$T/build-standard.log")
  sfdisk --verify "$IMG" >/dev/null 2>&1 && ok "standard: GPT verifies" || bad "standard: sfdisk --verify"
  sfdisk -d "$IMG" | grep -q 'name="Project Dessert x86 EFI"' && sfdisk -d "$IMG" | grep -q 'start= *526336, size= *12582912, type=EBD0A0A2' \
    && ok "standard: partitions as make_dessert86_image.sh lays them out" || { bad "standard: partition table"; sfdisk -d "$IMG"; }
  part "$IMG" 1 "$T/p1.fat"; part "$IMG" 2 "$T/p2.fat"
  check_fat "$T/p1.fat" EFI "standard p1"; check_fat "$T/p2.fat" DESSERT "standard p2"
  # Secure Boot chain (docs/secure-boot.md): shim as BOOTX64.EFI starts the kernel, grubx64.efi
  mcopy -n -i "$T/p1.fat" ::/EFI/BOOT/grubx64.efi "$T/efi" && cmp -s "$T/efi" "$ROOT/usb/out/BOOTX64.EFI" \
    && ok "standard: kernel on the EFI partition (grubx64.efi)" || bad "standard: grubx64.efi differs"
  mcopy -n -i "$T/p1.fat" ::/EFI/BOOT/BOOTX64.EFI "$T/efi" && cmp -s "$T/efi" "$ROOT/usb/secureboot/shimx64.efi" \
    && mcopy -n -i "$T/p1.fat" ::/EFI/BOOT/mmx64.efi "$T/mm" && cmp -s "$T/mm" "$ROOT/usb/secureboot/mmx64.efi" \
    && ok "standard: shim and MokManager on the EFI partition" || bad "standard: shim chain missing"
  rm -rf "$T/out"; mkdir "$T/out"; mcopy -s -n -i "$T/p2.fat" ::/ "$T/out/" 2>"$T/mcopy.err" || { bad "mcopy -s"; cat "$T/mcopy.err"; }
  for d in "$T/out/refind" "$T/out/dessert/refind"; do   # the startup menu next to Windows; install.sh takes the second one
    [ -s "$d/refind_x64.efi" ] && [ -s "$d/themes/dessert-m3/theme.conf" ] && head -n 1 "$d/refind.conf" | grep -qx 'include themes/dessert-m3/theme.conf' \
      && [ "$(grep -c '^ *icon .*themes.dessert-m3.icons.os_\(win\|dessert86\)\.png$' "$d/refind.conf")" = 2 ] \
      && ok "standard: ${d#"$T/out/"}: startup menu with the theme" || bad "standard: ${d#"$T/out/"}: startup menu"
  done
  cmp -s "$T/out/dessert/super.img" "$T/super.img" && ok "standard: super.img intact (300 MB, mostly holes)" || bad "super.img differs"
  [ "$(od -An -c "$T/out/dessert/super.layout" | tr -d ' \n')" = 'system_a20481000\n' ] \
    && ok "standard: CRLF super.layout converted to LF" || bad "super.layout still has CR"
  cmp -s "$T/out/EFI/BOOT/BOOTX64.EFI" "$ROOT/usb/out/BOOTX64.EFI" && ok "standard: DESSERT/EFI/BOOT copy" || bad "DESSERT/EFI/BOOT copy"
  grep -qx 'MODE=install' "$T/out/dessert/dessert.cfg" || grep -qx 'MODE=ask' "$T/out/dessert/dessert.cfg" \
    && ok "standard: MODE=ask/install" || bad "standard: MODE"
  grep -qx 'DENSITY=160' "$T/out/dessert/dessert.cfg" && ok "standard: --set DENSITY=160 applied" || bad "--set not applied"
  cmp -s "$T/out/dessert/dessert.cfg.default" "$ROOT/usb/dessert.cfg" && ok "standard: dessert.cfg.default as shipped" || bad "dessert.cfg.default"
  cmp -s "$T/out/dessert/dessert86-updater.apk" "$T/usb/dessert86-updater.apk" && ok "standard: Dessert Toolbox app on the stick" || bad "standard: no Dessert Toolbox app"
  [ "$(od -An -c "$T/out/dessert/hook.sh" | grep -c '\\r')" = 0 ] && grep -qx 'echo crlf' "$T/out/dessert/hook.sh" \
    && ok "standard: CRLF stick script converted to LF" || bad "hook.sh still has CR"
  grep -q "$(printf '\r')" "$T/out/Setup-Boot-Menu.bat" && cmp -s "$T/out/Setup-Boot-Menu.bat" "$ROOT/usb/Setup-Boot-Menu.bat" \
    && ok "standard: .bat kept byte-identical (CRLF)" || bad ".bat changed"
  V='dessert/a11y/share/espeak-ng-data/voices/!v/Alicia'
  if [ -f "$T/usb/${V#dessert/}" ]; then
    cmp -s "$T/out/$V" "$T/usb/${V#dessert/}" && ok "standard: data committed with CRLF (espeak voice) unchanged" || bad "$V changed"
  fi
  [ -f "$T/out/dessert/firmware/Long Name Dir/a_very_long_file_name.with.dots.bin" ] && \
    [ "$(wc -c < "$T/out/dessert/firmware/Long Name Dir/a_very_long_file_name.with.dots.bin")" = 5000 ] \
    && ok "standard: long names with spaces and dots" || bad "long file name"
  [ "$(ls "$T/out/dessert/firmware" | grep -c '^same_prefix_file_')" = 40 ] && ok "standard: 40 names sharing a prefix (~N aliases)" \
    || bad "short-name aliases collide"
  [ -f "$T/out/dessert/modules/lib/modules/6.18.21-dessert-whl/kernel/drivers/iio/accel/hid-sensor-accel-3d.ko" ] && \
    [ -f "$T/out/dessert/modules/lib/modules/6.18.21-dessert-whl+/modules.dep" ] && ok "standard: module tree under both release names" \
    || bad "module tree alias"
  [ -d "$T/out/dessert/logs" ] && [ -f "$T/out/busybox" ] && [ -f "$T/out/README.txt" ] && ok "standard: logs/, busybox, README.txt" \
    || bad "top-level files"
  # every repository file the image script copies is there, unchanged (apart from the CRLF fix and dessert.cfg)
  n=0; for f in install.sh stage0_init.sh apex_patch.sh soft_gk dessert_fp bootdisk.img libkm_compat.so; do
    [ -f "$T/usb/$f" ] || continue
    case $f in stage0_init.sh) continue;; esac  # in the initramfs, not copied to the stick
    cmp -s "$T/out/dessert/$f" "$T/usb/$f" || { bad "dessert/$f differs"; n=1; }
  done; [ $n = 0 ] && ok "standard: payload files byte-identical"
  diff -r "$T/usb/installer" "$T/out/dessert/installer" >/dev/null && diff -r "$T/usb/patched" "$T/out/dessert/patched" >/dev/null \
    && ok "standard: installer/ and patched/ trees identical" || bad "installer/patched trees differ"
  rm -f "$IMG" "$T/p1.fat" "$T/p2.fat"; rm -rf "$T/out"
else bad "standard build"; cat "$T/build-standard.log"; fi

# ---- looper image (2 GB /data)
if build looper 2; then
  IMG=$(tail -1 "$T/build-looper.log")
  sfdisk --verify "$IMG" >/dev/null 2>&1 && ok "looper: GPT verifies" || bad "looper: sfdisk --verify"
  for nm in DESSERT_EFI DESSERTSYS DESSERT_META DESSERT_DATA; do sfdisk -d "$IMG" | grep -q "name=\"$nm\"" || bad "looper: no partition $nm"; done
  sfdisk -d "$IMG" | grep -q 'size= *25165824, type=EBD0A0A2.*name="DESSERTSYS"' && ok "looper: DESSERTSYS 12 GiB (as install.sh; room for a second super.img)" \
    || bad "looper: DESSERTSYS is not 12 GiB"
  part "$IMG" 1 "$T/p1.fat"; part "$IMG" 2 "$T/p2.fat"; part "$IMG" 3 "$T/p3"; part "$IMG" 4 "$T/p4"
  check_fat "$T/p1.fat" DESSERT_EFI "looper p1"; check_fat "$T/p2.fat" DESSERTSYS "looper p2"
  mcopy -n -i "$T/p2.fat" ::/dessert/dessert.cfg "$T/cfg" && grep -qx 'MODE=boot' "$T/cfg" && ok "looper: MODE=boot" || bad "looper: MODE"
  if [ -f "$ROOT/usb/installer/bin/resize2fs" ]; then
    mcopy -n -i "$T/p2.fat" ::/dessert/installer/bin/resize2fs "$T/rz" && cmp -s "$T/rz" "$ROOT/usb/installer/bin/resize2fs" \
      && ok "looper: resize2fs on the stick (hook.sh DATA_GROW)" || bad "looper: resize2fs missing from dessert/installer/bin"
  fi
  e2fsck -fn "$T/p3" >/dev/null 2>&1 && ok "looper: DESSERT_META e2fsck clean" || { bad "DESSERT_META e2fsck"; e2fsck -fn "$T/p3"; }
  e2fsck -fn "$T/p4" >/dev/null 2>&1 && ok "looper: DESSERT_DATA e2fsck clean" || { bad "DESSERT_DATA e2fsck"; e2fsck -fn "$T/p4"; }
  [ "$(dd if="$T/p4" bs=1 skip=1144 count=12 status=none)" = DESSERT_DATA ] && ok "looper: ext4 label DESSERT_DATA (stage0 ext4_label)" \
    || bad "DESSERT_DATA label"
  dumpe2fs -h "$T/p4" 2>/dev/null | grep -q 'features:.*has_journal.*extent.*verity' && ok "looper: journal, extents, verity" \
    || bad "DESSERT_DATA features"
  dumpe2fs -h "$T/p4" 2>/dev/null | grep -q '^Reserved block count: *0$' && ok "looper: -m 0 on /data" || bad "reserved blocks"
  truncate -s 5G "$T/p4" && resize2fs "$T/p4" >/dev/null 2>&1 && e2fsck -fn "$T/p4" >/dev/null 2>&1 \
    && ok "looper: /data grows with resize2fs (hook.sh DATA_GROW)" || bad "resize2fs grow"
  [ "$(du -k "$IMG" | cut -f1)" -lt 2000000 ] && ok "looper: image file sparse" || bad "looper image not sparse"
  rm -f "$IMG"
else bad "looper build"; cat "$T/build-looper.log"; fi

# ---- download helpers: tar extraction (symlinks, and copies where Windows refuses symlinks) and busybox out of a .deb
cat > "$T/helpers.py" <<'PYEOF'
import io, os, sys, tarfile, tempfile, lzma
sys.path.insert(0, sys.argv[1] + '/tools'); import build_windows as b
t = tempfile.mkdtemp(dir=sys.argv[2])
def mk(path):
    with tarfile.open(path, 'w:xz') as tf:
        def add(name, data=None, link=None, d=False):
            ti = tarfile.TarInfo(name)
            if d: ti.type = tarfile.DIRTYPE
            elif link is not None: ti.type, ti.linkname = tarfile.SYMTYPE, link
            else: ti.size = len(data)
            tf.addfile(ti, io.BytesIO(data) if data is not None else None)
        add('firmware', d=True); add('firmware/intel', d=True)
        add('firmware/intel/a.bin', b'AAA'); add('firmware/b.bin', link='intel/a.bin')
        add('firmware/c.bin', link='b.bin')               # chain
        add('firmware/dirlink', link='intel')             # link to a directory
        add('firmware/abs', link='/etc/passwd')           # outside: skipped
        add('firmware/up', link='../../outside')          # outside: skipped
fails = 0
for win in (False, True):
    d = os.path.join(t, 'win' if win else 'posix'); os.makedirs(d)
    mk(d + '.tar.xz')
    if win:
        real = os.symlink
        def nosym(*a, **k): raise OSError('A required privilege is not held by the client')
        os.symlink = nosym
    b.safe_extract(d + '.tar.xz', d)
    if win: os.symlink = real
    f = lambda p: open(os.path.join(d, p), 'rb').read()
    ok = f('firmware/b.bin') == b'AAA' and f('firmware/c.bin') == b'AAA' and f('firmware/dirlink/a.bin') == b'AAA' \
        and not os.path.lexists(os.path.join(d, 'firmware/abs')) and not os.path.lexists(os.path.join(d, 'firmware/up'))
    if win:
        ok = ok and not os.path.islink(os.path.join(d, 'firmware/b.bin')) and os.path.isdir(os.path.join(d, 'firmware/dirlink'))
    print(('ok  ' if ok else 'FAIL') + ' safe_extract (%s)' % ('no symlinks: copies, like Windows' if win else 'symlinks'))
    fails += not ok
# a path escaping the destination is refused
bad = os.path.join(t, 'bad.tar')
with tarfile.open(bad, 'w') as tf:
    ti = tarfile.TarInfo('../evil'); ti.size = 1; tf.addfile(ti, io.BytesIO(b'x'))
try:
    b.safe_extract(bad, os.path.join(t, 'badout')); print('FAIL ../ accepted'); fails += 1
except SystemExit:
    print('ok   ../evil refused')
# busybox out of a .deb (ar archive: debian-binary, control.tar.xz, data.tar.xz with ./usr/bin/busybox)
def ar(members):
    out = b'!<arch>\n'
    for n, d in members:
        out += ('%-16s%-12s%-6s%-6s%-8s%-10s' % (n, 0, 0, 0, 100644, len(d))).encode() + b'`\n' + d + (b'\n' if len(d) & 1 else b'')
    return out
def txz(name, data):
    bio = io.BytesIO()
    with tarfile.open(fileobj=bio, mode='w:xz') as tf:
        ti = tarfile.TarInfo(name); ti.size = len(data); tf.addfile(ti, io.BytesIO(data))
    return bio.getvalue()
elf = b'\x7fELF' + b'\x02' * 1001
deb = ar([('debian-binary', b'2.0\n'), ('control.tar.xz', txz('./control', b'Package: busybox-static\n')),
          ('data.tar.xz', txz('./usr/bin/busybox', elf))])
ok = b.busybox_from_deb(deb) == elf
print(('ok  ' if ok else 'FAIL') + ' busybox from a .deb (odd-sized ar members, ./usr/bin/busybox)'); fails += not ok
sys.exit(fails)
PYEOF
python3 "$T/helpers.py" "$ROOT" "$T" 2>/dev/null || fails=$((fails+1))

# without the Dessert Toolbox app the build stops (Galaxy Book4 Pro, 2026-12-20: an image built without it never got an update)
mv "$T/usb/dessert86-updater.apk" "$T/toolbox.apk"
if build standard 0; then bad "no Toolbox app: the build went on"; else
  grep -q 'missing .*dessert86-updater.apk: the Dessert Toolbox app' "$T/build-standard.log" && ok "no Toolbox app: the build stops and says why" \
    || { bad "no Toolbox app: wrong error"; tail -3 "$T/build-standard.log"; }
fi
mv "$T/toolbox.apk" "$T/usb/dessert86-updater.apk"

[ $fails = 0 ] && echo "PASS: docker-free image builder" || { echo "FAIL: $fails check(s)"; exit 1; }
