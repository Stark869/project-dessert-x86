#!/bin/sh
# The three places that put a changed library over Google's (usb/early_patch.sh, dessert_bind_patches in usb/hook.sh, usb/apex_patch.sh):
# only over the exact file it was made for. Run by the stick's own busybox shell in a container, with made-up files; mount only writes
# down what it is asked.   sh tools/test_port_scripts.sh
if [ "${1:-}" != inside ]; then
  cd "$(dirname "$0")/.." || exit 1
  [ -x kernel/out/busybox ] || { echo "kernel/out/busybox is missing: tools/fetch_busybox.sh"; exit 1; }
  BOX=$(readlink -f kernel/out/busybox)
  exec docker run --rm --platform linux/amd64 -v "$PWD:/repo:ro" -v "$BOX:/busybox:ro" alpine /busybox sh /repo/tools/test_port_scripts.sh inside
fi
failed=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1"; echo "  found:    $2"; echo "  expected: $3"; failed=1; fi; }
has() { case $2 in *"$3"*) echo "ok   $1";; *) echo "FAIL $1: no '$3' in:"; echo "$2"; failed=1;; esac; }
sum() { sha256sum "$1" | cut -d' ' -f1; }

T=/tmp/t LIB=/tmp/t/new/system/lib64
G=$T/dessert
mkdir -p $G/patched $LIB
for name in one two; do echo "Google's $name" > $LIB/$name.so; echo "our $name" > $G/patched/$name.so; done
ONE=$(sum $LIB/one.so) TWO=$(sum $LIB/two.so) OTHER=$(echo something else | sha256sum | cut -d' ' -f1)
log() { shift $(( $# > 2 ? 2 : 0 )); echo "$*" >> $T/log; }                          # apex_patch.sh calls Android's: log -t dessert TEXT
mount() { [ ! -e $T/mount-fails ] && echo "$*" >> $T/mounts; }
# try LINES COMMAND: with this MANIFEST; sets log and mounts
try() { printf '# a comment\n%s\n' "$1" > $G/patched/MANIFEST; again "$2"; }
again() { : > $T/log; : > $T/mounts; $1; log=$(cat $T/log) mounts=$(cat $T/mounts); }

echo "== hook.sh"
sed -n '/^dessert_bind_patches() {/,/^}/p' /repo/usb/hook.sh > $T/bind.sh
. $T/bind.sh
hook=dessert_bind_patches
try "early $LIB/one.so $ONE patched/one.so
watch vendor:x $OTHER
apex lib64/one.so $ONE patched/one.so
bind $LIB/two.so $TWO patched/two.so" $hook
is "early and bind lines are done, others not" "$mounts" "--bind $G/patched/one.so $LIB/one.so
--bind $G/patched/two.so $LIB/two.so"
has "  the count" "$log" "PATCH-STATUS 2 applied, 0 not applied"
try "early $LIB/one.so $OTHER patched/one.so
bind $LIB/two.so $TWO patched/two.so" $hook
is "a file of another build is left alone, the next one is still done" "$mounts" "--bind $G/patched/two.so $LIB/two.so"
has "  both sums are in the log" "$log" "$LIB/one.so NOT patched (original is $ONE, patch was made for $OTHER"
has "  the count" "$log" "PATCH-STATUS 1 applied, 1 not applied"
try "early $LIB/one.so $ONE patched/none.so" $hook; is "our file is missing" "$mounts" ""; has "  it says so" "$log" "missing patched/none.so"
try "early $LIB/none.so $ONE patched/one.so" $hook; is "Google's file is missing" "$mounts" ""; has "  it says so" "$log" "not in this Google build"
try "early /etc/hosts $ONE patched/one.so" $hook                            # docker has mounted something there
is "already done: not twice" "$mounts" ""; has "  but it counts" "$log" "PATCH-STATUS 1 applied, 0 not applied"
: > $T/mount-fails; try "early $LIB/one.so $ONE patched/one.so" $hook; rm $T/mount-fails
has "mount does not work" "$log" "PATCH-STATUS 0 applied, 1 not applied"
rm $G/patched/MANIFEST; again $hook; has "no MANIFEST" "$log" "MANIFEST missing"

echo "== early_patch.sh"
# it waits for the first chroot into Android; busybox would run its own for "command chroot"
sed 's/command chroot/ran_chroot/' /repo/usb/early_patch.sh > $T/early_patch.sh
ran_chroot() { echo "$*" >> $T/chroots; }
. $T/early_patch.sh
twice() { : > $T/chroots; DESSERT_EARLY_DONE=; chroot /elsewhere x; chroot /new dmctl a; chroot /new dmctl b; }
try "early $LIB/one.so $ONE patched/one.so
early $LIB/two.so $OTHER patched/two.so
bind $LIB/two.so $TWO patched/two.so" twice
is "early lines only, once, and only the exact file" "$mounts" "--bind $G/patched/one.so $LIB/one.so"
is "every chroot still happens" "$(cat $T/chroots)" "/elsewhere x
/new dmctl a
/new dmctl b"
rm $G/patched/MANIFEST; again twice; is "no MANIFEST: the same" "$mounts$(wc -l < $T/chroots)" 3

echo "== apex_patch.sh"
A=$T/apex P=$T/dessert/patched
for apex in a b other a@1; do mkdir -p $A/$apex/lib64; cp $LIB/one.so $A/$apex/lib64/x.so; done
cp $LIB/two.so $A/other/lib64/x.so; mkdir $A/without
sed "s#/postinstall/dessert#$T/dessert#g; s#/apex/\*#$A/*#g" /repo/usb/apex_patch.sh > $T/apex_patch.sh
apex() { ( . $T/apex_patch.sh ); }
try "early $LIB/two.so $TWO patched/two.so
apex lib64/x.so $ONE patched/one.so" apex
is "every copy of that file, but not the folders with a version" "$mounts" "-o bind $P/one.so $A/a/lib64/x.so
-o bind $P/one.so $A/b/lib64/x.so"
has "another file is left alone" "$log" "$A/other/lib64/x.so left alone (sha256 $TWO, patch is for $ONE)"
cp $P/one.so $A/b/lib64/x.so
try "apex lib64/x.so $ONE patched/one.so
apex lib64/x.so $TWO patched/one.so" apex
is "one library of ours for two of Google's; where it already is, nothing happens" "$(echo "$mounts" | sort)" "-o bind $P/one.so $A/a/lib64/x.so
-o bind $P/one.so $A/other/lib64/x.so"
case $log in *"$A/b/"*) is "  and nothing is said about it" "$log" "";; *) echo "ok     and nothing is said about it";; esac
try "apex lib64/x.so $ONE patched/none.so" apex; is "our file is missing" "$mounts" ""
rm $G/patched/MANIFEST; again apex; has "no MANIFEST" "$log" "no patched/MANIFEST"

[ $failed = 0 ] && echo PORT_SCRIPTS_PASS || echo PORT_SCRIPTS_FAIL
exit $failed
