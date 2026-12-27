#!/system/bin/sh
# Puts our libraries over Google's inside the APEXes (service in hook.sh; init runs it when the APEXes have been opened and before any app
# starts). Google's use processor instructions that not all of our computers have.
# patched/MANIFEST, written by tools/port_build.py, has a line for each: apex PATH-IN-THE-APEX SHA256-OF-GOOGLE'S OUR-FILE
# A file with another checksum comes from a Google build we do not know: it stays, and the log says so.
cd /postinstall/dessert || exit 0
note() { log -t dessert "apex_patch: $*"; }
sum_of() { set -- $(sha256sum "$1"); echo "$1"; }

[ -f patched/MANIFEST ] || { note "no patched/MANIFEST"; exit 0; }
grep '^apex ' patched/MANIFEST | while read -r kind inside google our rest; do
  if [ ! -f "$our" ]; then note "$our is missing"; continue; fi
  our_sum=$(sum_of "$our")
  for target in /apex/*/"$inside"; do
    case $target in /apex/*@*) continue ;; esac      # NAME@VERSION is the same APEX as NAME
    [ -f "$target" ] || continue
    sum=$(sum_of "$target")
    case $sum in
      "$our_sum") ;;                                 # an earlier line has done it: ours stands for more than one of Google's
      "$google") if mount -o bind "$PWD/$our" "$target"; then note "patched $target"; else note "bind FAILED $target"; fi ;;
      *) note "$target left alone (sha256 $sum, patch is for $google)" ;;
    esac
  done
done
