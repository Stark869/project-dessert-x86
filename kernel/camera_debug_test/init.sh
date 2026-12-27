#!/busybox sh
# /init of the test: the real camera_debug.sh, probe, kernel and v4l2loopback; only Android's own commands are stand-ins.
export PATH=/bin
/busybox mkdir -p /bin /proc /sys /tmp /log /data/tombstones; /busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sysfs /sys; mount -t devtmpfs dev /dev 2>/dev/null || mdev -s
mount -t tracefs tracefs /sys/kernel/tracing
uname -v
insmod /v4l2loopback.ko devices=1 video_nr=42 card_label=Test exclusive_caps=0 || echo "T insmod failed"
[ -e /dev/video42 ] || mdev -s
/producer /dev/video42 & sleep 1
echo "T probe"; /g/installer/bin/camera-v4l2-probe --grab 15 /dev/video42; echo "T probe rc=$?"
for c in logcat dumpsys getprop; do printf '#!/busybox sh\ncat /fake.%s 2>/dev/null\n' $c > /bin/$c; chmod 755 /bin/$c; done
echo 'Number of camera devices: 0' > /fake.dumpsys
echo 'I/CameraService( 8): CameraService::connect call (PID 5 "com.app", camera ID 0) and Camera API version 2' > /fake.logcat
CAMDBG_G=/g CAMDBG_SETTLE=0 CAMDBG_OPEN_WAIT=0 CAMDBG_WATCHES=1 CAMDBG_RETRY=0 sh /g/camera_debug.sh /log 2>&1 | sed 's/^/T stdout: /'
I=/sys/kernel/tracing/instances/dessert_camera
echo "T i2c filter: $(cat $I/events/i2c/i2c_result/filter) enabled: $(cat $I/events/i2c/i2c_result/enable) regulator: $(cat $I/events/regulator/enable) gpio: $(cat $I/events/gpio/enable)"
echo "T dev_debug: $(cat /sys/class/video4linux/video42/dev_debug) uvc trace: $(cat /sys/module/uvcvideo/parameters/trace) vb2: $(cat /sys/module/videobuf2_common/parameters/debug)"
/g/installer/bin/camera-v4l2-probe /dev/video42 > /dev/null; echo "T ioctl lines in the kernel log: $(dmesg | grep -c VIDIOC_)"
echo "T debugfs left mounted: $(grep -c debugfs /proc/mounts)"
ls -l /log | sed 's/^/T /'; sed 's/^/L /' /log/camera-debug.txt | head -n 120; sed 's/^/S /' /log/camera-session-1.txt | head -n 60
echo "T END"; poweroff -f
