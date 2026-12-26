#!/bin/busybox sh
# The first program after the kernel: /init of the start system inside it (packed by kernel/make_stage0_initramfs.py).
# Finds the Dessert volume, asks what to start when that is a USB stick, keeps the logs there, puts Google's system images and /data
# under /new, lets hook.sh fit them to this computer, and hands over to Android's init.
#
# The scripts of the volume (dessert.cfg, early_patch.sh, hwdetect.sh, install.sh, hook.sh, a11y/) are sourced and share these:
#   G     the volume's dessert folder            L, N  folder and number of this start's logs
#   DEV   the partition the volume is on         FROM  stick, or nvme for an installed system on any disk
#   STICK, SYS  the partitions labelled DESSERT and DESSERTSYS, empty when there is none
#   log, fail, shell, dmctl

export PATH=/bin:/sbin
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t tmpfs -o mode=0755 tmpfs /dev
# The basic devices come before anything that redirects to them. On an empty /dev "2>/dev/null" makes an ordinary file of that name;
# Android would inherit it, and its zygote refuses to start apps with that as standard input or output (2026-11-16).
mknod -m 666 /dev/null c 1 3
mknod -m 600 /dev/console c 5 1
mknod -m 600 /dev/kmsg c 1 11
mknod -m 620 /dev/tty0 c 4 0
mknod -m 620 /dev/tty1 c 4 1
exec < /dev/console > /dev/console 2>&1
echo 1 1 1 1 > /proc/sys/kernel/printk      # kernel messages go to the log, not over the menu

log() { echo "<7>dessert-stage0: $*" > /dev/kmsg; }
shell() { # REASON
  log "shell on the screen: $1 (exit continues the start)"
  setsid cttyhack sh < /dev/tty1 > /dev/tty1 2>&1
}
fail() { log "FATAL: $*"; shell "something went wrong"; }
# A device node, unless the kernel's list (mdev) has brought it already.
node() { # MODE PATH TYPE MAJOR MINOR
  [ -e "$2" ] || mknod -m "$1" "$2" "$3" "$4" "$5" 2>/dev/null
}

# ---------------------------------------------------------------- devices
log "=== Project Dessert x86 boot, kernel $(uname -r) ==="
mdev -s
mkdir -p /dev/block/by-name /dev/dm-user /dev/mapper /dev/pts /dev/socket
node 660 /dev/loop-control c 10 237
_i=0; while [ $_i -lt 16 ]; do node 660 /dev/loop$_i b 7 $_i; _i=$((_i+1)); done
node 600 /dev/mapper/control c 10 236       # one device-mapper, two names: Android's tools use the second
node 600 /dev/device-mapper c 10 236

# The volume can be on an eMMC disk or an SD card. Unlike NVMe, SATA and USB, their controllers have drivers outside the kernel file, and
# nothing else loads those before the volume is found.
for _m in sdhci-pci rtsx_pci_sdmmc; do modprobe -q $_m 2>/dev/null && log "$_m ready (eMMC and card readers)"; done

# ---------------------------------------------------------------- the volume
# LABEL=DESSERT is the USB stick, LABEL=DESSERTSYS an installed system (usb/install.sh, or a persistent stick). A stick goes first, but
# USB needs seconds longer than a built-in disk to show up.
# Once DESSERTSYS is there, stop as soon as USB has settled instead of a fixed 6 s: no new USB device for STICK_SETTLE_Q quarter seconds and
# every usb-storage interface has its disk. A fixed 6 s cost every NVMe boot (and every persistent-stick boot, whose own
# volume is DESSERTSYS) ~5.7 s waiting for a stick that never comes. Still at most 6 s.
usb_settled() {
  # prints the number of USB devices; returns 1 while a usb-storage/uas interface has no SCSI disk yet
  _r=${DESSERT_SYSFS_ROOT:-/sys}
  ls "$_r/bus/usb/devices" 2>/dev/null | wc -l
  for _i in "$_r"/bus/usb/drivers/usb-storage/*:* "$_r"/bus/usb/drivers/uas/*:*; do
    [ -e "$_i" ] || continue
    ls -d "$_i"/host*/target*/*/block/* >/dev/null 2>&1 || return 1
  done
  return 0
}
# A device is in /sys only once it has answered. These two see the stick before that (Galaxy Book4 Pro behind a dock, 2026-12-20: announced at
# 3.2 s, answered at 6.1 s, disk at 7.2 s still without media; stage0 had stopped at 5.2 s and the menu never came).
usb_pending() {  # prints how many USB devices the kernel has announced ("new ... USB device") but not identified or given up on
  dmesg 2>/dev/null | awk '
    !match($0, /usb [^ ]+: /) { next }
    { d = substr($0, RSTART + 4, RLENGTH - 6); m = substr($0, RSTART + RLENGTH) }
    m ~ /^new .*USB device number/ { p[d] = 1 }
    m ~ /^New USB device found/ || m ~ /^USB disconnect/ { delete p[d] }
    m ~ /^unable to enumerate/ { if (d ~ /^usb/) { sub(/^usb/, "", d); sub(/-port/, "-", d) } else sub(/-port/, ".", d); delete p[d] }
    END { n = 0; for (d in p) n++; print n }'
}
usb_unready() {  # true while a USB disk has no readable media (a stick still starting up; also an empty card reader)
  _r=${DESSERT_SYSFS_ROOT:-/sys}
  for _b in "$_r"/block/sd*; do
    [ "$(cat "$_b/size" 2>/dev/null)" = 0 ] || continue
    case "$(readlink -f "$_b")" in */usb[0-9]*) return 0;; esac
  done
  return 1
}
log "looking for the volume: DESSERT (USB) or DESSERTSYS (installed)"
# Polled every 0.25 s once DESSERTSYS is there (n and still count quarter seconds). With whole seconds and a 2 s settle the
# check could fire at 3 s at the earliest, and a dock adding devices for ~1.5 s pushed it to 5 s (Latitude 7320 NVMe boot 16,
# 36 USB devices). Settle: no new USB device for STICK_SETTLE_Q quarter seconds (default 6 = 1.5 s) and none still connecting; at most 6 s.
# A device that takes 1 s or more to answer (slow=1) raises that to 12 s. A disk without media gets 2 s more to become readable, 5 s when slow.
STICK=; SYS=; n=0; usbn=; still=0; waited=0; pq=0; slow=0; nomedia=0
while [ $waited -lt 240 ]; do
  mdev -s
  SYS=$(findfs LABEL=DESSERTSYS 2>/dev/null); STICK=$(findfs LABEL=DESSERT 2>/dev/null)
  [ -z "$STICK" ] || break
  if [ -n "$SYS" ]; then
    n=$((n+1)); _p=$(usb_pending); _p=${_p:-0}
    if [ "$_p" -gt 0 ]; then pq=$((pq+1)); [ $pq -ge 4 ] && slow=1; else pq=0; fi
    [ $n -ge $((24+slow*24)) ] && { log "no DESSERT stick after $n polls with DESSERTSYS ($_p USB devices still connecting)"; break; }
    _u=$(usb_settled) && _ok=1 || _ok=0
    if [ "$_u" = "$usbn" ] && [ "$_p" = 0 ]; then still=$((still+1)); else still=0; usbn=$_u; fi
    usb_unready && { nomedia=$((nomedia+1)); [ $nomedia -le $((8+slow*12)) ] && _ok=0; }
    [ $_ok = 1 ] && [ $still -ge ${STICK_SETTLE_Q:-6} ] && { log "USB settled ($usbn devices, no DESSERT stick) after $((n*250)) ms with DESSERTSYS"; break; }
    sleep 0.25; waited=$((waited+1))
  else
    sleep 1; waited=$((waited+4))   # before DESSERTSYS shows up: whole seconds, 60 s in all as before
  fi
done
[ -n "$STICK$SYS" ] || fail "no DESSERT or DESSERTSYS volume in 60 s; the disks and partitions here: $(ls /sys/class/block | grep -v '^loop' | tr '\n' ' ')"
mkdir -p /dessert /tmp

# ---------------------------------------------------------------- what to start
# The stage0 screen reader needs a sound card the kernel brings up by itself: a legacy HDA controller (PCI class 0x0403).
# SOF/SoundWire-only laptops (class 0x0401, e.g. Latitude 7320) never get one this early; there the copy to RAM (~2 s) and
# the card wait (~3 s) only delayed every boot before ending in "no sound card".
has_hda_controller() {
  for _p in ${DESSERT_SYSFS_ROOT:-/sys}/bus/pci/devices/*/class; do
    case "$(cat "$_p" 2>/dev/null)" in 0x0403*) return 0;; esac
  done
  return 1
}
# A setting from the stick's dessert.cfg, before the file itself is read further down.
cfg_value() { sed -n "s/^$1=//p" /dessert/dessert/dessert.cfg 2>/dev/null | tail -n 1 | tr -d '\r"'; }

boot_menu() { # SECONDS: sets START
  _last=2; _default=live
  [ -n "$SYS" ] && { _last=3; _default=installed; }
  chvt 1 2>/dev/null
  sleep 1
  while read -r -t 1 _key; do :; done < /dev/tty1        # keys left over from the firmware's or another boot menu
  {
    clear
    printf '\n   Project Dessert x86\n\n'
    printf '   1) Try it from this USB stick (nothing is saved)\n'
    printf '   2) Install or update it on this computer\n'
    [ $_last = 3 ] && printf '   3) Start the installed system\n'
    printf '\n   Your choice, 1 to %s (%s starts after %s seconds): ' $_last "$([ $_last = 3 ] && echo 3 || echo 1)" "$1"
  } > /dev/tty1
  _key=; read -r -t "$1" _key < /dev/tty1
  echo > /dev/tty1
  START=$_default
  case $_key in
    1) START=live ;;
    2) START=install ;;
  esac
  log "boot menu: '$_key', so $START"
}

START=installed
if [ -n "$STICK" ]; then
  START=ask; _wait=15
  if mount -t vfat -o ro "$STICK" /dessert 2>/dev/null; then
    case $(cfg_value MODE) in
      install) START=install ;;
      live) START=live ;;
      boot) START=installed ;;
    esac
    case $(cfg_value BOOT_FROM) in stick*) START=live ;; esac
    # The screen reader runs from memory, because the stick is mounted again later. It gives the menu more time.
    if [ -f /dessert/dessert/a11y/start.sh ] && [ "$(cfg_value A11Y)" != 0 ]; then
      if ! has_hda_controller; then
        log "a11y: no HDA sound controller (SOF/SoundWire audio only), no early speech; skipping the screen reader"
      elif mkdir -p /a11y && cp -a /dessert/dessert/a11y/. /a11y/; then
        _speak=$(cfg_value A11Y_MENU_TIMEOUT)
        case $_speak in ''|*[!0-9]*) _speak=60 ;; esac
      fi
    fi
    umount /dessert
  fi
  if [ -f /a11y/start.sh ]; then
    log "a11y: starting the screen reader"
    . /a11y/start.sh
    [ -f /a11y/active ] && _wait=${_speak:-60}
  fi
  [ $START = ask ] && boot_menu $_wait
  [ $START = installed ] && [ -z "$SYS" ] && START=live
fi
if [ $START = installed ]; then DEV=$SYS; FROM=nvme; else DEV=$STICK; FROM=stick; fi
log "found dessert volume on $FROM at $DEV (stick=${STICK:-none} nvme=${SYS:-none}), starting: $START"
mount -t vfat -o rw,flush,umask=000 "$DEV" /dessert || fail "mount $DEV failed"
G=/dessert/dessert

# ---------------------------------------------------------------- logs
# Only when it differs: the volume is mounted with flush, and rewriting this 2 MB file on every boot cost ~5 s on a USB stick
# (boot-5 2026-11-22: 9.6 s mount -> 14.7 s first log line).
cmp -s /bin/busybox /dessert/busybox 2>/dev/null || { cp /bin/busybox /dessert/busybox 2>/dev/null && log "busybox copied to the volume (it changed)"; }
N=1
while [ -e $G/logs/boot-$N ]; do N=$((N+1)); done
L=$G/logs/boot-$N
mkdir -p $L
log "logging to $L"
# These two outlive this script and keep running beside Android, so they use the volume's busybox. "cat" gives up when it was too slow
# and the kernel has thrown messages away: start it again. Without the volume "sleep" fails too, which ends both.
# stick_fat.sh looks for the copier by its command line, "/dessert/busybox cat".
copy_kernel_log() {
  while /dessert/busybox cat >> $L/kmsg.log || /dessert/busybox sleep 1; do continue; done
}
copy_kernel_log < /dev/kmsg &
while /dessert/busybox sleep 5; do /dessert/busybox sync; done &

# ---------------------------------------------------------------- settings
SHELL_AT=none LOAD_I915=auto EXTRA_SLEEP=0
[ -f $G/dessert.cfg ] && . $G/dessert.cfg && log "dessert.cfg read (SHELL_AT=$SHELL_AT LOAD_I915=$LOAD_I915)"
# From here on MODE has two values. What was chosen above counts, not the file's word.
if [ $START = install ]; then MODE=install; else MODE=boot; fi
# "Try it once" in the installer writes MODE=live: the next start asks again.
[ $FROM = stick ] && grep -qs '^MODE=live' $G/dessert.cfg && sed -i 's/^MODE=live/MODE=ask/' $G/dessert.cfg
# System updates (docs/system-update.md): early_patch.sh, sourced by dessert.cfg above, normally did this already (DESSERT_SYSUPDATE_RAN).
# Fallback for a dessert.cfg without that line: the same function from early_patch.sh, before hwdetect and super.img.
if [ $FROM = nvme ] && [ -z "$DESSERT_SYSUPDATE_RAN" ] && [ -f $G/early_patch.sh ] && sh -n $G/early_patch.sh 2>/dev/null; then
  . $G/early_patch.sh
fi

# What this computer is made of, before any driver of the volume is loaded.
list_hardware() {
  echo "== cmdline"; cat /proc/cmdline
  echo "== cpu"; grep -m1 '^model name' /proc/cpuinfo; grep -m1 '^flags' /proc/cpuinfo
  echo "== mem"; grep -E '^(MemTotal|MemFree|MemAvailable):' /proc/meminfo
  echo "== pci (address class vendor:device driver)"
  for _p in /sys/bus/pci/devices/*; do
    [ -e $_p/driver ] && _drv=$(basename "$(readlink $_p/driver)") || _drv=-
    echo "${_p##*/} $(cat $_p/class $_p/vendor $_p/device | tr '\n' ' ' | sed 's/ \(0x[0-9a-f]*\) $/:\1/') $_drv"
  done
  echo "== block (name, 512-byte sectors)"
  for _p in /sys/class/block/*; do echo "${_p##*/} $(cat $_p/size)"; done
  echo "== graphics"; ls /sys/class/graphics /sys/class/drm
}
list_hardware > $L/hw.txt 2>&1
# What the kernel saved when it crashed the last time.
mount -t pstore pstore /sys/fs/pstore 2>/dev/null
[ -n "$(ls /sys/fs/pstore 2>/dev/null)" ] && cp -r /sys/fs/pstore $L/pstore-prev
[ "$SHELL_AT" = early ] && shell "SHELL_AT=early"

# ---------------------------------------------------------------- drivers, installer
if [ "$HWDETECT" != 0 ] && [ -f $G/hwdetect.sh ] && [ -d $G/modules/lib/modules ]; then
  . $G/hwdetect.sh
  dessert_hwdetect 5
elif [ "$LOAD_I915" = 1 ]; then
  modprobe i915 && log "i915 loaded, without hardware detection" || log "i915 does not load"
  sleep 2; mdev -s
fi
if [ $MODE = install ]; then
  log "starting the installer"
  [ -f $G/install.sh ] && . $G/install.sh      # ends with a restart
  fail "the installer ended or is missing ($G/install.sh)"
fi

# ---------------------------------------------------------------- Google's system
# super.img holds all partitions; super.layout says where: "name first_sector sectors" (usb/make_super.py), system_a first. Each one is
# mounted through a loop device of its own, and also made as the device-mapper device that Android's own programs expect.
[ -f $G/super.img ] && [ -f $G/super.layout ] || fail "$G/super.img or super.layout is missing"
CR=$(printf '\r')  # a super.layout written on Windows had CRLF: dmctl refuses the size "2221608\r" (rc=234) and vold reboots
mkdir -p /new
dmctl() { LD_LIBRARY_PATH=/system/lib64/bootstrap:/system/lib64 chroot /new /system/bin/bootstrap/linker64 /system/bin/dmctl "$@"; }
mount_partitions() {
  _i=0
  while read -r _name _first _len; do
    case $_name in system_a) _to=/new ;; *) _to=/new/${_name%_a} ;; esac
    if losetup -r -o $((_first * 512)) /dev/loop$_i $G/super.img && mount -t erofs -o ro /dev/loop$_i $_to; then
      log "$_name on $_to"
    else
      log "$_name could not be mounted on $_to"
      [ $_name = system_a ] && fail "no system"
    fi
    _i=$((_i+1))
  done < $G/super.layout
}
map_partitions() {
  while read -r _name _first _len; do
    dmctl create $_name -ro linear 0 "${_len%"$CR"}" /dev/block/loop7 $_first > /dev/null 2>&1
    log "device-mapper $_name: rc=$?"
  done < $G/super.layout
}
losetup -r /dev/loop7 $G/super.img || fail "no loop device for super.img"
node 600 /dev/block/loop7 b 7 7
ln -sf /dev/block/loop7 /dev/block/by-name/super
mount_partitions
for _d in dev proc sys; do mount --bind /$_d /new/$_d; done      # dmctl is Android's and runs inside it
map_partitions
for _d in sys proc dev; do umount /new/$_d; done
mdev -s

[ -f $G/hook.sh ] && { log "running hook.sh"; . $G/hook.sh; }
[ "$SHELL_AT" = pre_android ] && shell "SHELL_AT=pre_android, Android's files are under /new"

# ---------------------------------------------------------------- /data and /metadata
# An installed system has ext4 partitions for them, found by label or, since other systems' partition tools drop the label, by the name
# in the partition table. Nothing is ever formatted here. The live stick keeps both in memory.
# Prints "DEVICE HOW". The system disk's own partitions come first, read directly (an ext4 label is 16 bytes at offset 1144, after the
# magic EF53 at 1080): busybox findfs reads every block device, ~50 loop devices here, 0.37 s per call (NVMe boot 30: 0.74 s for
# the data and metadata lookups). findfs over all devices stays as the fallback, except for DESSERT_META when dessert/metadata.img exists
# (dual boot: there is no such partition, the image is used). DESSERT_SYSFS_ROOT=, DESSERT_DEV_ROOT= and blk() are for tests.
blk() { [ -b "$1" ]; }
ext4_label() { [ "$(dd if="$1" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 53ef ] && dd if="$1" bs=1 skip=1144 count=16 2>/dev/null | tr -d '\000'; }
find_part() {
  _s=${DESSERT_SYSFS_ROOT:-/sys}; _d=${DESSERT_DEV_ROOT:-/dev}
  _pd=$(basename "$(readlink -f $_s/class/block/$(basename $DEV)/.. 2>/dev/null)" 2>/dev/null)
  if [ -n "$_pd" ]; then
    for _q in $_s/class/block/$_pd/*/partition; do
      [ -e "$_q" ] || continue; _n=${_q%/partition}; _n=${_n##*/}
      blk $_d/$_n && [ "$(ext4_label $_d/$_n)" = "$1" ] && { echo "$_d/$_n label"; return; }
    done
    for _q in $_s/class/block/$_pd/*/partition; do
      [ -e "$_q" ] || continue; _n=${_q%/partition}; _n=${_n##*/}
      grep -qx "PARTNAME=$1" $_s/class/block/$_n/uevent 2>/dev/null && blk $_d/$_n && { echo "$_d/$_n GPT name"; return; }
    done
  fi
  [ "$1" = DESSERT_META ] && [ -f $G/metadata.img ] && return
  _p=$(findfs LABEL=$1 2>/dev/null); [ -n "$_p" ] && echo "$_p label (other disk)"
}
tmp_data() { mount -t tmpfs -o mode=0771 tmpfs /new/data; }
tmp_metadata() { mount -t tmpfs tmpfs /new/metadata; }
check_ext4() { # DEVICE
  _tools=$G/installer
  [ -x $_tools/bin/e2fsck ] || return 0
  $_tools/lib/ld-musl-x86_64.so.1 --library-path $_tools/lib $_tools/bin/e2fsck -p "$1" >> $L/fsck.txt 2>&1
  log "e2fsck $1: rc=$?"
}
DATA= META=
if [ $FROM = nvme ]; then
  DATA=$(find_part DESSERT_DATA)
  META=$(find_part DESSERT_META)
  log "partition for /data: ${DATA:-none, no ext4 label or partition name DESSERT_DATA}; for /metadata: ${META:-none}"
  DATA=${DATA%% *} META=${META%% *}
  # Beside Windows the installer makes one partition less: /metadata is a file on the volume. Loops 0 to 5 and 7 are super.img's, 6 is
  # hook.sh's boot disk.
  if [ -n "$DATA" ] && [ -z "$META" ] && losetup /dev/loop12 $G/metadata.img 2>/dev/null; then
    META=/dev/loop12
    log "/metadata: $G/metadata.img on loop12"
  fi
fi
if [ -n "$DATA" ] && [ -n "$META" ]; then
  check_ext4 $META
  check_ext4 $DATA
  mount -t ext4 -o noatime,nosuid,nodev $META /new/metadata || { log "/metadata: $META does not mount, using memory"; tmp_metadata; }
  if mount -t ext4 -o noatime,nosuid,nodev $DATA /new/data; then
    log "/data: $DATA, $(df -h /new/data | awk 'END { print $(NF-2) }') free"
    if [ ! -e /new/data/.dessert_init ]; then      # just made by the installer: Android's owner (system) and mode
      chown 1000:1000 /new/data && chmod 0771 /new/data && : > /new/data/.dessert_init
    fi
  else
    log "/data: $DATA does not mount, using memory: nothing is kept"
    tmp_data
  fi
else
  tmp_data; tmp_metadata
  log "/data and /metadata: in memory, nothing is kept"
fi

# ---------------------------------------------------------------- devices Android expects
mount -t devpts -o mode=0620,ptmxmode=0666 devpts /dev/pts
node 666 /dev/ptmx c 5 2
node 666 /dev/zero c 1 5
node 666 /dev/random c 1 8
node 666 /dev/urandom c 1 9

# ---------------------------------------------------------------- hand over
[ -f /a11y/stop.sh ] && . /a11y/stop.sh
dmesg > $L/stage0-dmesg.txt
sync
sleep ${EXTRA_SLEEP:-0}
for _d in dev proc sys; do mount --move /$_d /new/$_d; done
mount -t selinuxfs selinuxfs /new/sys/fs/selinux
for _d in mnt debug_ramdisk second_stage_resources; do mount -t tmpfs -o mode=0755 tmpfs /new/$_d; done
echo "dessert-stage0: starting Android" > /new/dev/kmsg
exec switch_root /new /system/bin/init selinux_setup
