#!/bin/sh
# usb/hook.sh makes its own copy of Google's vendor/build.prop. Here: the computer's name (DEVICE_MODEL), the size of everything on the
# screen (DENSITY), and a line that always goes. That part of hook.sh runs on a small file.   Prints DEVICE_MODEL_TEST_PASS.
set -u
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
bad=0
check() { # TEXT COMMAND...
  _text=$1; shift
  if "$@"; then echo "ok   $_text"; else echo "FAIL $_text"; bad=$((bad + 1)); fi
}

echo 'dessert_cpu_limits_props() { :; }' > "$T/part"        # has a test of its own (test_power.sh)
sed -n '/^case "\$DENSITY" in/,/^} > \/tmp\/vendor.build.prop/p' usb/hook.sh |
  sed "s,/new/vendor/build.prop,$T/google,g; s,/tmp/vendor.build.prop,$T/ours,g; s/ && mount --bind.*//" >> "$T/part"
check "the part of hook.sh is there" grep -q DEVICE_MODEL "$T/part"
cat > "$T/google" <<'PROPS'
ro.product.vendor.brand=google
ro.product.vendor.model=Lapis
ro.product.vendor.marketname=Lapis Googlebook
ro.sf.lcd_density=260
ro.boot.hypervisor.protected_vm.supported=1
PROPS
# value NAME: what the new file says, all lines of that name in one
value() { sed -n "s/^$1=//p" "$T/ours" | tr '\n' ';'; }
is() { check "$1 is '$2'" [ "$(value "$1")" = "$2" ]; }     # NAME VALUES

echo "-- a name, Google's size"
DEVICE_MODEL='Surface Laptop 7' DENSITY= GPU_SW=0 sh "$T/part"
for name in model marketname vendor.model vendor.marketname; do is ro.product.$name 'Surface Laptop 7;'; done
is ro.product.vendor.brand 'google;'
is ro.sf.lcd_density '260;'
is ro.boot.hypervisor.protected_vm.supported ''

echo "-- no name, another size"
DEVICE_MODEL= DENSITY=180 GPU_SW=0 sh "$T/part"
is ro.product.vendor.model 'Lapis;'
is ro.product.vendor.marketname 'Lapis Googlebook;'
is ro.product.model ''
is ro.sf.lcd_density '180;'

echo "-- a size that is no number"
DEVICE_MODEL= DENSITY=big GPU_SW=0 sh "$T/part"
is ro.sf.lcd_density '260;'

echo "-- the name in Android's settings"
check "a service writes it" grep -q '^service dessert_devname .*/device_name.sh' usb/hook.sh
check "the service is started" grep -qF 'start dessert_devname' usb/hook.sh
[ $bad = 0 ] && echo DEVICE_MODEL_TEST_PASS
exit $bad
