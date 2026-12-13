#!/bin/busybox sh
# PID 1 of modem/qemu_test.sh's guest (after thermal/qemu_init.sh): mounts Google's system, vendor and runtime APEX read-only,
# declares the GNSS HAL with hook.sh's own dessert_gps_mounts (gps.sh here), runs Android's servicemanager, our HAL and a client.
# Case fake: fake_modemd feeds NMEA. Case real: the real dessert_modemd (no modem in QEMU). Prints QEMU_* markers.
export PATH=/bin:/sbin
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t tmpfs tmpfs /dev
mknod /dev/console c 5 1
exec >/dev/console 2>&1
mdev -s
echo "QEMU_BOOT $(uname -r) $(sed 's/.*#/#/' /proc/version | cut -d' ' -f1)"
fail() { echo "QEMU_SETUP_FAIL $*"; poweroff -f; sleep 60; }
n=0; while [ ! -d /sys/block/nvme2n1 ] && [ $n -lt 60 ]; do sleep 1; n=$((n+1)); done
mdev -s
for c in /sys/class/nvme/nvme*; do
  case "$(tr -d ' ' < $c/serial)" in sys0) SYS=/dev/${c##*/}n1;; ven0) VEN=/dev/${c##*/}n1;; apx0) APX=/dev/${c##*/}n1;; esac
done
R=/sysroot; mkdir -p $R
mount -t erofs -o ro $SYS $R || fail system
mount -t erofs -o ro $VEN $R/vendor || fail vendor
mount -t tmpfs tmpfs $R/apex || fail apex-tmpfs
mkdir $R/apex/com.android.runtime; mount -t erofs -o ro $APX $R/apex/com.android.runtime || fail runtime-apex
mkdir -p /dev/binderfs && mount -t binder binder /dev/binderfs || echo "QEMU_NOTE no binderfs"
for d in binder hwbinder vndbinder; do ln -sf /dev/binderfs/$d /dev/$d; done
mount --rbind /dev $R/dev; mount -t proc proc $R/proc; mount -t sysfs sysfs $R/sys
mount -t selinuxfs selinuxfs $R/sys/fs/selinux 2>&1 || echo "QEMU_NOTE no selinuxfs"
mount -t tmpfs tmpfs $R/data || fail data
mkdir -p $R/dev/socket
cp /dessert_gnss /dessert_modemd /gnss_test_client /gnss_test_props /fake_modemd $R/data/ && chmod 755 $R/data/*
echo "QEMU_SYSTEM_READY"

# hook.sh's GPS block, as the laptop runs it on /new
log() { echo "QEMU_HOOKLOG $*"; }
. /gps.sh
DESSERT_GPS_RC=queued
grep -c 'unavailable-feature name="android.hardware.location.gps"' $R/system/etc/permissions/features.xml | sed 's/^/QEMU_FEATURE_UNAVAILABLE_BEFORE /'
dessert_gps_mounts $R /tmp/dessert-vintf; echo "QEMU_MOUNTS_RC $?"
ls $R/vendor/etc/vintf/manifest | wc -l | sed 's/^/QEMU_VINTF_FILES /'
grep -c 'unavailable-feature name="android.hardware.location.gps"' $R/system/etc/permissions/features.xml | sed 's/^/QEMU_FEATURE_UNAVAILABLE_AFTER /'
grep -c '<feature name="android.hardware.location.gps" />' $R/system/etc/permissions/features.xml | sed 's/^/QEMU_FEATURE_GPS /'

P=$R/vendor/etc/selinux/precompiled_sepolicy
dd if=$P of=$R/sys/fs/selinux/load bs=$(wc -c < $P) count=1 2>/dev/null && echo "QEMU_POLICY_LOADED" || echo "QEMU_NOTE policy load failed"
chroot $R /data/gnss_test_props && echo "QEMU_PROPS_OK" || echo "QEMU_NOTE property helper failed"
chroot $R /system/bin/servicemanager &
sleep 3
kill -0 $! 2>/dev/null && echo "QEMU_SERVICEMANAGER_UP" || fail "servicemanager exited"
chroot $R /data/dessert_gnss &
HAL=$!

echo "QEMU_CASE_BEGIN fake"
chroot $R /data/fake_modemd /dev/socket/pc_modemd &
D=$!
sleep 1
GNSS_TEST_SECONDS=6 timeout 60 chroot $R /data/gnss_test_client
echo "QEMU_CLIENT_EXIT $?"
sleep 2; kill $D; wait $D 2>/dev/null
echo "QEMU_CASE_END fake"

echo "QEMU_CASE_BEGIN real"
rm -f $R/dev/socket/pc_modemd
chroot $R /data/dessert_modemd &
D=$!
sleep 2
kill -0 $D 2>/dev/null && echo "QEMU_MODEMD_UP" || echo "QEMU_MODEMD_DIED"
GNSS_TEST_SECONDS=3 timeout 60 chroot $R /data/gnss_test_client
echo "QEMU_CLIENT_EXIT $?"
timeout 20 chroot $R /data/dessert_modemd --report | sed 's/^/REPORT /'
kill $D; wait $D 2>/dev/null
echo "QEMU_CASE_END real"
kill -0 $HAL 2>/dev/null && echo "QEMU_HAL_ALIVE" || echo "QEMU_HAL_DIED"
echo "QEMU_ALL_DONE"
poweroff -f
sleep 60
