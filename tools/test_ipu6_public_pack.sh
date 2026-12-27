#!/bin/sh
# Check of the public IPU6 camera pack (tools/ipu6hal/build_public_pack.sh) and of what it must agree with:
#   tools/test_ipu6_public_pack.sh [PACK_DIR]      (default build/ipu6hal-public; the pack checks are skipped without it)
# Source checks: our platform table (usb/hwdetect.sh dessert_ipu6_platform) maps every PCI id Intel's HAL adaptor knows to the
# same plugin; the build script never reads Windows drivers or make_config.py. Pack checks: the three platform plugins and
# configs, Intel's licences and the Debian copyright files, no Windows tuning, the firmware for each platform, SHA256SUMS.
# Prints IPU6_PUBLIC_PACK_TEST_PASS.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); ROOT=$HERE/..
PACK=${1:-$ROOT/build/ipu6hal-public}
n=0; fails=0
ok()  { n=$((n+1)); echo "ok   $1"; }
bad() { n=$((n+1)); fails=$((fails+1)); echo "FAIL $1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/ipu6pub.XXXXXX"); trap 'rm -rf "$T"' EXIT

# Our table against Intel's adaptor (HalAdaptor.cpp: strstr(gPciId, "0x465d") ... libName += "ipu6ep").
ADP=$ROOT/build/intel/ipu6-camera-hal/src/hal/hal_adaptor/HalAdaptor.cpp
if [ -f "$ADP" ]; then
  awk '/strstr\(gPciId, "0x[0-9a-f]+"\)/ { match($0, /0x[0-9a-f]+/); ids = ids " " substr($0, RSTART + 2, RLENGTH - 2) }
       /libName \+= "/ { match($0, /"[a-z0-9]+"/); v = substr($0, RSTART + 1, RLENGTH - 2); n = split(ids, a, " ");
                         for (i = 1; i <= n; i++) print a[i], v; ids = "" }' "$ADP" > "$T/intel"
  sed -n '/^dessert_ipu6_platform() {/,/^}/p' "$ROOT/usb/hwdetect.sh" | grep -oE '0x[0-9a-f]+(\|0x[0-9a-f]+)*\) echo "[a-z0-9]+' |
    sed 's/) echo "/ /' | while read -r ids v; do for i in $(echo "$ids" | tr '|' ' '); do echo "${i#0x} $v"; done; done > "$T/ours"
  # Intel's ipu7x / ipu75xa are "ipu7" in ours (not in this pack); ipu6sepla is Jasper Lake.
  sed -E 's/ ipu7[0-9a-z]*$/ ipu7/' "$T/intel" | sort > "$T/intel.n"; sort "$T/ours" > "$T/ours.n"
  [ -s "$T/intel.n" ] && cmp -s "$T/intel.n" "$T/ours.n" && ok "platform table = Intel's adaptor ($(wc -l < "$T/intel.n") PCI ids)" \
    || bad "platform table differs from HalAdaptor.cpp: $(diff "$T/intel.n" "$T/ours.n" | grep '^[<>]' | tr '\n' ' ')"
else echo "skip platform table (no build/intel/ipu6-camera-hal)"; fi
B=$ROOT/tools/ipu6hal/build_public_pack.sh; H=$ROOT/tools/ipu6hal/build_hal_public.sh
grep -vh '^\s*#' "$B" "$H" | grep -qE 'make_config|DriverStore|FileRepository|\.inf_amd64' && bad "the public build reads Windows drivers" || ok "the public build never reads Windows drivers or make_config.py"
grep -q 'GIT_NO_LAZY_FETCH=1 git' "$B" && ok "bins exported from local objects only (no hidden download)" || bad "bins export may fetch"
grep -q 'IPU_VERSIONS="ipu6;ipu6ep;ipu6epmtl"' "$H" && grep -q 'BUILD_CAMHAL_ADAPTOR=ON' "$H" && ok "HAL built for the three platforms behind the adaptor" || bad "HAL build flags"
grep -q 'DESSERT_NO_CAMERA_SHM' "$H" && ok "same Android camera-lock patch as the 7320 build" || bad "no CameraShm patch"

if [ -f "$PACK/root.tgz" ]; then
  tar -tzf "$PACK/root.tgz" > "$T/list"
  for v in ipu6 ipu6ep ipu6epmtl; do
    grep -q "usr/lib/ipu6/libcamhal/plugins/$v.so$" "$T/list" || bad "no plugin $v.so"
    grep -q "etc/camera/$v/libcamhal_profile.xml$" "$T/list" || bad "no etc/camera/$v config"
    grep -q "usr/lib/ipu6/libia_aiq-$v.so.0$" "$T/list" || bad "no Intel libraries for $v"
    [ -f "$PACK/firmware/intel/ipu/${v}_fw.bin" ] || bad "no firmware ${v}_fw.bin"
  done; ok "plugins, configs, Intel libraries and firmware for ipu6, ipu6ep, ipu6epmtl"
  grep -q "usr/lib/ipu6/libcamhal.so" "$T/list" && grep -q "usr/bin/ipu6hal_feeder$" "$T/list" && ok "adaptor libcamhal.so and the feeder" || bad "adaptor/feeder missing"
  grep -q "etc/camera/ipu6ep/OV02C10_1BG203N3_ADL.aiqb$" "$T/list" && grep -q "etc/camera/ipu6epmtl/OV08X40_BBG802N3_RG_MTL.aiqb$" "$T/list" \
    && ok "Intel's tuning (OV02C10 on Alder Lake, OV08X40 on Meteor Lake)" || bad "tuning files missing"
  grep -iE "0BF501T3|0BA801T3|ov5678" "$T/list" && bad "Windows tuning names in the public pack" || ok "no Windows (7320) module names"
  if [ -d "$ROOT/build/intel/ipu6-camera-hal/config/linux" ]; then
    mkdir -p "$T/r" && tar -xzf "$PACK/root.tgz" -C "$T/r" ./etc/camera
    for v in ipu6 ipu6ep ipu6epmtl; do diff -rq "$T/r/etc/camera/$v" "$ROOT/build/intel/ipu6-camera-hal/config/linux/$v" > /dev/null || bad "etc/camera/$v differs from Intel's"; done
    ok "every config and tuning file is byte-identical to intel/ipu6-camera-hal"
  fi
  grep -q 'plugins/.*\.a$' "$T/list" && bad "static plugin archives in the root" || ok "no static archives"
  for f in LICENSE.ipu6-camera-bins LICENSE.ipu6-camera-hal system-libraries.txt README.txt; do
    grep -q "usr/share/doc/dessert-ipu6-pack/$f$" "$T/list" || bad "root lacks $f"; done
  grep -q "usr/share/doc/dessert-ipu6-pack/copyright.libc6$" "$T/list" && ok "licences in the root: Intel's two, Debian's (libc6 ...), the library list" || bad "no Debian copyright files"
  [ -f "$PACK/firmware/intel/ipu/LICENSE" ] && [ -f "$PACK/LICENSE.ipu6-camera-bins" ] && ok "firmware and pack carry Intel's notice" || bad "notice missing"
  (cd "$PACK" && sha256sum -c --quiet SHA256SUMS) && ok "SHA256SUMS verify" || bad "SHA256SUMS"
  tar -tf "$PACK"/dessert-ipu6-camera-pack-*.tar > "$T/tar" 2>/dev/null && grep -q '^root.tgz$' "$T/tar" && grep -q '^README.txt$' "$T/tar" \
    && ok "single-file pack $(ls "$PACK"/dessert-ipu6-camera-pack-*.tar | sed 's#.*/##')" || bad "no single-file pack"
else echo "skip pack checks (no $PACK/root.tgz: run tools/ipu6hal/build_public_pack.sh)"; fi
echo "$n checks, $fails failed"; [ $fails = 0 ] && echo IPU6_PUBLIC_PACK_TEST_PASS || exit 1
