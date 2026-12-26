#!/system/bin/sh
# iptsd-run.sh N -- keeps iptsd running on Surfaces whose touch screen or touchpad sends raw pictures of the fingers (service dessert_iptsd
# in hook.sh; N is the number of this boot, the log is logs/boot-N/iptsd.txt).
#
# The kernel passes the pictures on as a /dev/hidraw device; iptsd finds the fingers and the pen in them and makes ordinary input devices.
# Its program is surface/iptsd, built by tools/build_surface_tools.sh. On a computer without such a device this script ends after WAIT seconds.
#
# Test: tools/test_iptsd_run.sh, which sets the DESSERT_ variables.
G=${DESSERT_G:-/postinstall/dessert}
SYS=${DESSERT_SYS:-/sys}
DEV=${DESSERT_DEV:-/dev}
IDC=${DESSERT_IDC:-/data/system/devices/idc}
WAIT=${DESSERT_WAIT:-120}
PAUSE=${DESSERT_SLEEP:-3}
exec >> $G/logs/boot-$1/iptsd.txt 2>&1
say() { echo "$(date +%T) $*"; }

# device_of VENDOR:PRODUCT -> kind of device and iptsd's configuration
device_of() {
  case $1 in
    045E:0C9F)           echo touchpad    iptsd.conf;;                         # Laptop 7 (Intel)
    045E:001F|1B96:001F) echo touchscreen iptsd-surface-pro-5.conf;;           # Pro 5; the second is its older name
    1B96:0979)           echo touchscreen iptsd-surface-laptop-1.conf;;        # Laptop 1
    045E:0983|045E:0984) echo touchscreen iptsd-surface-laptop-3.conf;;        # Laptop 3 (Intel)
    045E:099F)           echo touchscreen iptsd-surface-laptop-3.conf;;        # Pro 7, the same platform
    045E:0C52|045E:0C37) echo touchscreen iptsd.conf;;                         # Pro 9 (Intel), Pro 8
    *) return 1;;
  esac
}

# known UEVENT: sets id, kind and config from lines like HID_ID=0001:0000045E:00000C52
known() {
  id= phys= name= line=
  while IFS= read -r line; do
    case $line in HID_ID=*) id=${line#*=};; HID_PHYS=*) phys=${line#*=};; HID_NAME=*) name=${line#*=};; esac
  done < $1
  id=$(echo "$id" | tr a-f A-F)
  case $id in *:0000????:0000????) id=${id#*:0000}; id=${id%:0000*}:${id#*:0000};; *) id=;; esac
  found=$(device_of "$id") || case $phys/$name in
    */ithc/*|*/"Intel Touch Host Controller") found="touchscreen iptsd-surface-pro-8.conf";;       # another one behind Intel's touch controller
    *) return 1;;
  esac
  kind=${found% *} config=$G/surface/${found#* }
}

# find: sets node to the first device that iptsd accepts
accepted= refused=
find() {
  for hidraw in $SYS/class/hidraw/hidraw*; do
    [ -e $hidraw/device/uevent ] && known $hidraw/device/uevent || continue
    node=$DEV/${hidraw##*/}
    say "candidate $node ($name, $id, $kind)"
    [ "$accepted" = "$id $phys" ] && return           # back after sleep: no time for questions
    # with the configuration: some devices do not say how large they are, and iptsd refuses those without it
    if answer=$(IPTSD_CONFIG_FILE=$config $G/surface/iptsd-check-device --type $kind $node 2>&1); then accepted="$id $phys"; return; fi
    case "$refused " in *" $node "*) ;; *) echo "$answer"; refused="$refused $node";; esac
  done
  node=
  return 1
}

# Android takes an unknown touch screen for an external one, which does not turn with the picture
android_knows() {
  file=$IDC/Vendor_$(echo ${id%:*} | tr A-F a-f)_Product_$(echo ${id#*:} | tr A-F a-f).idc
  [ $kind = touchscreen ] && [ -n "$id" ] && [ -d ${IDC%/devices/idc} ] && [ ! -f $file ] || return
  mkdir -p $IDC && printf 'device.internal = 1\ntouch.deviceType = touchScreen\ntouch.orientationAware = 1\n' > $file &&
    chmod 644 $file && say "created touchscreen IDC $file"
}

for program in iptsd iptsd-check-device; do
  [ -x $G/surface/$program ] || { say "surface/$program is MISSING from this install: no touch on Surfaces that need it"; exit 0; }
done
touchpad=Vendor_045e_Product_0c9f.idc
[ -f $G/surface/$touchpad ] && [ ! -f $IDC/$touchpad ] && mkdir -p $IDC && cp $G/surface/$touchpad $IDC/ && chmod 644 $IDC/$touchpad

say "iptsd-run started"
( sleep 25; echo "== input devices (25 s after start)"; cat /proc/bus/input/devices ) &

waited=0
until find; do
  [ $waited = 0 ] && say "waiting for an IPTS hidraw"
  if [ $waited -ge $WAIT ]; then
    if [ -n "$refused" ]; then say "giving up: iptsd-check-device refused$refused"; else say "no IPTS device on this machine, giving up"; fi
    exit 0
  fi
  [ -n "${DESSERT_ONCE:-}" ] && exit 1
  sleep $PAUSE; waited=$((waited + PAUSE))
done
while :; do                                           # from here on for ever: iptsd ends when the device goes away in sleep
  if [ -n "$node" ]; then
    android_knows
    say "running iptsd on $node ($kind, config $config)"
    IPTSD_CONFIG_FILE=$config $G/surface/iptsd $node
    say "iptsd exited rc=$?"
    [ -n "${DESSERT_ONCE:-}" ] && exit 0
  fi
  sleep 0.2
  find
done
