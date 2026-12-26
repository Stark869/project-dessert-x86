#!/bin/sh
# Checks that everything in a system set that is tied to one kernel build belongs to the kernel the set ships, so a
# kernel update can never quietly switch something off on the laptop. It happened with kernel #76 (2026-12-15): the
# Intel camera HAL's PSYS driver was still stamped "#74", the camera script refused it and both cameras lost
# Intel's ISP and the Windows tuning, with no error anywhere but one line in camera-bridge-setup.txt.
#
#   tools/check_kernel_payloads.sh KERNEL < LIST        LIST: "path<TAB>source file" lines (make_system_update's set list)
#   tools/check_kernel_payloads.sh KERNEL DESSERTDIR    a stick-like dessert/ folder (images, deploys)
#
# Checks, against the kernel's own version string (bzImage setup header: "RELEASE (builder) #N ..."):
#   modules/lib/modules/RELEASE/ exists, and its dessert-build-id is module_build_id.sh of this kernel and that tree;
#   every kmod/**.ko (and ipu6hal/*.ko, the image-only camera pack) has vermagic RELEASE (out-of-tree modules: Bluetooth, volume keys, v4l2loopback, wwan, PSYS);
#   every kmod/**.ko.kernel stamp (read by the camera script) says "RELEASE #N", and its .ko is in the set;
#   kmod/kmod.kernel (tools/build_kmods.sh: CRCs checked against Module.symvers) names this kernel and lists every kmod .ko.
# Prints one line per problem and exits 1 if there is any; prints "kernel payloads: ok (RELEASE #N, ...)" otherwise.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ $# -ge 1 ] && [ -s "$1" ] || { echo "usage: $0 KERNEL [DESSERTDIR] (else a set list on stdin)" >&2; exit 2; }
KERNEL=$1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
if [ $# -ge 2 ]; then
  [ -d "$2" ] || { echo "no such folder: $2" >&2; exit 2; }
  (cd "$2" && find modules kmod ipu6hal -type f 2>/dev/null) | sort | while read -r p; do printf '%s\t%s\n' "$p" "$2/$p"; done > "$T/list"
else
  cat > "$T/list"
fi

# "6.18.21-dessert-whl (root@x) #76 SMP PREEMPT ..." at 0x200 + the 16-bit pointer at 0x20E (x86 boot protocol).
_o=$(od -An -tu2 -j 526 -N 2 "$KERNEL" | tr -d ' ')
VER=$(dd if="$KERNEL" bs=1 skip=$((_o + 512)) count=200 2>/dev/null | tr '\0' '\n' | head -n 1)
REL=${VER%% *}
NUM=$(echo "$VER" | sed -n 's/.*\(#[0-9][0-9]*\).*/\1/p')
[ -n "$REL" ] && [ -n "$NUM" ] || { echo "kernel payloads: cannot read the version string of $KERNEL"; exit 1; }
WANT="$REL $NUM"

src() { awk -F '\t' -v p="$1" '$1 == p { print $2; exit }' "$T/list"; }
bad=0
no() { echo "kernel payloads: $*"; bad=1; }

# The module tree: named after this release, and its build id made from this kernel image.
_dep=$(src "modules/lib/modules/$REL/modules.dep")
if [ -z "$_dep" ]; then
  no "the set has no modules/lib/modules/$REL/ (the module tree is for another kernel release, or missing)"
else
  _md=$(dirname "$_dep"); _id=$(src "modules/lib/modules/$REL/dessert-build-id")
  if [ -z "$_id" ]; then no "modules/lib/modules/$REL/dessert-build-id is missing"
  elif [ "$(head -n 1 "$_id")" != "$(sh "$ROOT/kernel/module_build_id.sh" "$KERNEL" "$_md")" ]; then
    no "modules/lib/modules/$REL/ was not built with this kernel image (dessert-build-id differs: copy usb/modules from the same kernel build)"
  fi
fi

# Out-of-tree modules and their stamps.
_nk=0; _ns=0
grep -E '^(kmod|ipu6hal)/[^	]*\.ko	' "$T/list" > "$T/ko" || true
while IFS="$(printf '\t')" read -r p s; do
  _nk=$((_nk + 1))
  vm=$(tr '\0' '\n' < "$s" | sed -n 's/^vermagic=//p' | head -n 1)
  [ "${vm%% *}" = "$REL" ] || no "$p: vermagic '${vm:-none}' is not $REL (rebuild it for this kernel)"
done < "$T/ko"
grep -E '^(kmod|ipu6hal)/[^	]*\.ko\.kernel	' "$T/list" > "$T/st" || true
while IFS="$(printf '\t')" read -r p s; do
  _ns=$((_ns + 1))
  got=$(head -n 1 "$s" | tr -d '\r')
  [ "$got" = "$WANT" ] || no "$p says '$got', the kernel is '$WANT': the device refuses that module (rebuild: tools/build_ipu6_psys.sh)"
  [ -n "$(src "${p%.kernel}")" ] || no "$p has no $(basename "${p%.kernel}") next to it in the set"
done < "$T/st"

# kmod/kmod.kernel (tools/build_kmods.sh): written only after every kmod .ko's symbol CRCs matched this kernel's
# Module.symvers. The vermagic above cannot tell two builds of the same release apart (#76 and #78 are both 6.18.21-dessert-whl).
if [ "$_nk" -gt 0 ] || [ -n "$(src kmod/kmod.kernel)" ]; then
  _km=$(src kmod/kmod.kernel)
  if [ -z "$_km" ]; then
    no "kmod/kmod.kernel is missing: run tools/build_kmods.sh (it checks every kmod module against the kernel build)"
  else
    got=$(head -n 1 "$_km" | tr -d '\r')
    [ "$got" = "$WANT" ] || no "kmod/kmod.kernel was written for '$got', the kernel is '$WANT': run tools/build_kmods.sh"
    grep -E '^kmod/[^	]*\.ko	' "$T/list" | while IFS="$(printf '\t')" read -r p s; do
      h=$({ sha256sum "$s" 2>/dev/null || shasum -a 256 "$s"; } | cut -d' ' -f1)      # macOS: shasum
      grep -qxF "$h  $p" "$_km" || echo "$p is not the module tools/build_kmods.sh checked for this kernel (rebuild: tools/build_kmods.sh)"
    done > "$T/kmbad"
    if [ -s "$T/kmbad" ]; then sed 's/^/kernel payloads: /' "$T/kmbad"; bad=1; fi
  fi
fi

[ $bad = 0 ] || exit 1
echo "kernel payloads: ok ($WANT; module tree, $_nk out-of-tree modules, $_ns stamps)"
