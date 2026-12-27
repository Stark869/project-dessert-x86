#!/system/bin/sh
# install.sh N [MANAGER] -- KernelSU's two parts outside the kernel, from dessert/ksu/ to /data (service dessert_ksu in hook.sh, which runs this
# before /data is used and once more when Android is up; N is the number of this start, the log is logs/boot-N/ksu.txt).
#   ksud         the program the kernel starts for apps that may be root; it has to be there early
#   manager.apk  the app that says which ones may. The kernel accepts only the one signed by KernelSU's makers, as in their releases.
#                Installing needs Android's package manager, so only the second run gets it done.
# MANAGER=0 (KSU_MANAGER in dessert.cfg): neither.
# Test: tools/test_ksu.sh
G=/postinstall/dessert
N=$1
APP=me.weishu.kernelsu
MARK=/data/adb/dessert-ksu-manager.sha256      # checksum of the APK that was installed last
mkdir -p $G/logs/boot-$N /data/local/tmp
exec > $G/logs/boot-$N/ksu.txt 2>&1

put_daemon() {
  if [ ! -f $G/ksu/ksud ]; then echo "ksud: not on the stick"; return; fi
  if cmp -s $G/ksu/ksud /data/adb/ksud; then echo "ksud: already in place"; return; fi
  mkdir -p /data/adb
  cp $G/ksu/ksud /data/adb/ksud && chmod 755 /data/adb/ksud && echo "ksud: copied"
}

# A new APK comes with a new kernel and goes over the old app, whose settings stay. If its owner has a newer one already, Android refuses the
# older one; the mark is then set as well, or this would be tried at every start.
put_manager() {
  if [ ! -f $G/ksu/manager.apk ]; then echo "manager: not on the stick"; return; fi
  sum=$(sha256sum < $G/ksu/manager.apk); sum=${sum%% *}
  if pm path $APP > /dev/null 2>&1 && [ "$(cat $MARK 2>/dev/null)" = "$sum" ]; then echo "manager: already installed"; return; fi
  cp $G/ksu/manager.apk /data/local/tmp/ksu-manager.apk      # the package manager cannot read the stick
  answer=$(pm install -r -g /data/local/tmp/ksu-manager.apk 2>&1)
  rm -f /data/local/tmp/ksu-manager.apk
  echo "manager: pm install: $answer"
  case $answer in *Success*|*DOWNGRADE*) mkdir -p /data/adb; echo $sum > $MARK ;; esac
}

if [ "${2:-1}" = 0 ]; then
  echo "manager: not wanted (KSU_MANAGER=0)"
else
  put_daemon
  put_manager
fi
echo "kernel: $(dmesg 2>/dev/null | grep -iE 'kernelsu|ksu' | head -n 3)"
