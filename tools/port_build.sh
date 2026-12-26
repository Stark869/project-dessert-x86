#!/bin/sh
# port_build.sh [PARTS] [--write] [--isa] [--product]      see porting.md
#
# Fit Project Dessert x86 to the Google build whose partitions are in PARTS (default lapis/parts). Unpacks them in the dessert-erofs
# container (made here if it is missing) and runs tools/port_build.py on the result.
#   --write     save the new patched files and lists in this checkout; without it nothing is changed
#   --isa       also look for instructions the kernel emulator does not know (takes minutes)
#   --product   unpack the product partition too, so that --isa covers it
# PORT_KEEP=1 keeps the unpacked build (docker volume dessert-port-work) and uses it again next time.
set -eu
repo=$(cd "$(dirname "$0")/.." && pwd)
usage() { sed -n '2,/^set /{/^set /d;s/^# \{0,1\}//;p;}' "$0"; }

parts=$repo/lapis/parts mode=ro unpack= check=
for arg; do
  case $arg in
    --write) mode=rw check="$check --write" ;;
    --isa) check="$check --isa" ;;
    --product) unpack=--product ;;
    -h | --help) usage; exit 0 ;;
    -*) usage >&2; exit 2 ;;
    *) parts=$(cd "$arg" && pwd) ;;
  esac
done
for part in system vendor system_ext; do
  [ -f "$parts/${part}_a.img" ] || { echo "no ${part}_a.img in $parts (./build.sh or tools/fetch_google_parts.py puts it there)" >&2; exit 1; }
done
if [ -f "$parts/kernel.config" ]; then check="$check --kernel-config=/in/kernel.config"; fi

docker image inspect dessert-erofs >/dev/null 2>&1 || docker build -t dessert-erofs "$repo/tools/erofs-docker"
# with SELinux enforcing (Fedora, RHEL) a container may only read folders that docker has labelled
label=
if [ "$(getenforce 2>/dev/null || true)" = Enforcing ]; then label=,z; fi

if [ "${PORT_KEEP:-0}" = 1 ]; then
  work=dessert-port-work
else
  work=dessert-port-work-$$
  trap 'docker volume rm "$work" >/dev/null 2>&1 || true' EXIT
fi
docker volume create "$work" >/dev/null
in_container() { docker run --rm -v "$work:/work" -v "$repo:/host:$mode$label" -v "$parts:/in:ro$label" dessert-erofs "$@"; }

in_container test -f /work/.done || {
  in_container find /work -mindepth 1 -delete
  in_container python3 -I /host/tools/extract_build.py /in /work $unpack
}
# shellcheck disable=SC2086  # $check is a list of options
in_container python3 -I /host/tools/port_build.py /work $check
if [ "$mode" = rw ]; then sh "$repo/tools/pin_parts.sh" "$parts"; fi   # the partitions ./build.sh accepts from now on
