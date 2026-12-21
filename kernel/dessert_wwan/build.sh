#!/bin/sh
# WWAN modem drivers for the running kernel (#70, 6.18.21-dessert-whl) without a new kernel: the kernel's own sources of
#   cdc-wdm (USB_WDM), qmi_wwan, cdc_mbim, usbserial (+generic, bus), usb_wwan, option, qcserial
# built as external modules against the configured tree (dessert-ksrc /build/out: its Module.symvers has usbnet and cdc_ncm),
# signed with the tree's module key. Their .config stays as it is, so vmlinux and every other module are unchanged.
# Run:  docker run --rm -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build -v <repo>/kernel:/k -v <repo>/usb:/u dessert-kbuild sh /k/dessert_wwan/build.sh
# Output: usb/kmod/wwan/*.ko (loaded by hwdetect.sh dessert_wwan_load where a known modem is plugged in).
set -e
C=/build/inputs/clang-r584948b   # the clang kernel 70 was built with (r584948b in /proc/version)
export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
S=/build/src; W=/build/wwan
rm -rf "$W"; mkdir -p "$W"
cp $S/drivers/usb/class/cdc-wdm.c $S/drivers/net/usb/qmi_wwan.c $S/drivers/net/usb/cdc_mbim.c \
   $S/drivers/usb/serial/usb-serial.c $S/drivers/usb/serial/generic.c $S/drivers/usb/serial/bus.c \
   $S/drivers/usb/serial/usb_wwan.c $S/drivers/usb/serial/usb-wwan.h $S/drivers/usb/serial/option.c $S/drivers/usb/serial/qcserial.c "$W/"
cat > "$W/Kbuild" <<'KB'
obj-m := cdc-wdm.o qmi_wwan.o cdc_mbim.o usbserial.o usb_wwan.o option.o qcserial.o
usbserial-y := usb-serial.o generic.o bus.o
# usb-serial.c registers its generic driver only with this set (as the kernel's own build of it does)
ccflags-y += -DCONFIG_USB_SERIAL_GENERIC=1
KB
make -C $S O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$C/bin/clang-22 M=$W -j${JOBS:-$(nproc)} modules 2>&1 | grep -vE '^  (CC|LD|MODPOST)|^make' || true
mkdir -p /u/kmod/wwan
for m in cdc-wdm qmi_wwan cdc_mbim usbserial usb_wwan option qcserial; do
  [ -f "$W/$m.ko" ] || { echo "MISSING $m.ko"; exit 1; }
  $C/bin/llvm-strip --strip-debug "$W/$m.ko"
  /build/out/scripts/sign-file sha1 /build/out/certs/signing_key.pem /build/out/certs/signing_key.x509 "$W/$m.ko"
  cp "$W/$m.ko" /u/kmod/wwan/
done
for m in /u/kmod/wwan/*.ko; do printf '%s %s %s\n' "$(basename "$m")" "$(modinfo -F vermagic "$m" 2>/dev/null | cut -d' ' -f1)" "$(modinfo -F depends "$m" 2>/dev/null)"; done
echo WWAN_BUILD_DONE
