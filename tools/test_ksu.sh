#!/bin/sh
# KernelSU: usb/ksu/install.sh with its paths in a temporary folder and a pretended package manager; the signature of the manager app, which
# the kernel compares; the service in hook.sh; the kernel's options.
# Run: sh tools/test_ksu.sh
set -u
cd "$(dirname "$0")/.." || exit 1
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
failed=0
check() { # WHAT COMMAND...
  what=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   $what"; else echo "FAIL $what"; failed=$((failed + 1)); fi
}
not() { ! "$@"; }

# --- the script ---
mkdir -p "$T/stick/ksu" "$T/bin"
echo daemon > "$T/stick/ksu/ksud"; echo app-1 > "$T/stick/ksu/manager.apk"
sed -e "s,^G=.*,G=$T/stick," -e "s,/data/,$T/data/,g" usb/ksu/install.sh > "$T/install.sh"
check "install.sh: shell syntax" sh -n usb/ksu/install.sh
printf '#!/bin/sh\necho "KernelSU: version 1"\n' > "$T/bin/dmesg"
cat > "$T/bin/pm" <<PM
#!/bin/sh
echo "\$*" >> $T/calls
case \$1 in
  path) [ -f $T/installed ] ;;
  install) cat $T/answer; grep -q Success $T/answer && touch $T/installed ;;
esac
PM
chmod +x "$T/bin/pm" "$T/bin/dmesg"
start() { : > "$T/calls"; PATH="$T/bin:$PATH" sh "$T/install.sh" 1 "$@"; }
log() { grep -q "$1" "$T/stick/logs/boot-1/ksu.txt"; }
installs() { [ "$(grep -c '^install' "$T/calls")" = "$1" ]; }
MARK=$T/data/adb/dessert-ksu-manager.sha256

echo "Error: no package service" > "$T/answer"
start
check "early run: ksud is in place and can be started" test -x "$T/data/adb/ksud"
check "early run, no package manager yet: not marked as installed" test ! -e "$MARK"
echo Success > "$T/answer"; start
check "Android is up: the app is installed" installs 1
check "... with its settings kept and its permissions given" grep -q '^install -r -g ' "$T/calls"
check "... and nothing is left in /data/local/tmp" test ! -e "$T/data/local/tmp/ksu-manager.apk"
check "... and marked" test "$(cat "$MARK")" = "$(sha256sum < "$T/stick/ksu/manager.apk" | cut -d' ' -f1)"
start
check "next start: nothing to install" installs 0
check "next start: ksud stays" log "ksud: already in place"
echo daemon-2 > "$T/stick/ksu/ksud"; echo app-2 > "$T/stick/ksu/manager.apk"; start
check "an update brings another APK: installed once" installs 1
check "... and another ksud" cmp "$T/stick/ksu/ksud" "$T/data/adb/ksud"
start; check "... and not again" installs 0
echo app-0 > "$T/stick/ksu/manager.apk"; echo "Failure [INSTALL_FAILED_VERSION_DOWNGRADE]" > "$T/answer"; start
check "the owner has a newer app: Android refuses ours" log DOWNGRADE
start; check "... and it is not tried again" installs 0
echo app-3 > "$T/stick/ksu/manager.apk"; echo "Failure [INSTALL_FAILED_INSUFFICIENT_STORAGE]" > "$T/answer"; start
start; check "another failure is tried again" installs 1
rm "$T/installed" "$T/data/adb/ksud"; echo Success > "$T/answer"; start 0
check "KSU_MANAGER=0: no app, no ksud" test ! -s "$T/calls" -a ! -e "$T/data/adb/ksud"
check "KSU_MANAGER=0: the log says so" log "KSU_MANAGER=0"
check "the log has the kernel's line" log "KernelSU: version 1"

# --- the app's signature: kernel/manager/apk_sign.c wants a certificate of 827 bytes with this SHA-256 ---
if [ -f usb/ksu/manager.apk ]; then
  check "manager.apk has the certificate the kernel wants" python3 - usb/ksu/manager.apk <<'P'
import hashlib, struct, sys
data = open(sys.argv[1], 'rb').read()
directory, = struct.unpack_from('<I', data, data.rindex(b'PK\5\6') + 16)          # where the ZIP's directory starts; the signatures end there
assert data[directory - 16:directory] == b'APK Sig Block 42'
size, = struct.unpack_from('<Q', data, directory - 24)
pos, end, scheme = directory - size, directory - 24, {}
while pos < end:                                                                 # length, id, value
    length, ident = struct.unpack_from('<QI', data, pos)
    scheme[ident] = data[pos + 12:pos + 8 + length]; pos += 8 + length
def first(b):      # the first of the pieces in b, each with its length in front, and what comes after it
    n, = struct.unpack_from('<I', b)
    return b[4:4 + n], b[4 + n:]
signer = first(first(scheme[0x7109871A])[0])[0]                                    # APK Signature Scheme v2: signers > signer
digests, rest = first(first(signer)[0])                                          # > signed data: digests, certificates
certificate = first(first(rest)[0])[0]
sys.exit((len(certificate), hashlib.sha256(certificate).hexdigest()) != (827, 'c371061b19d8c7d7d6133c6a9bafe198fa944e50c1b31c9d8daa8d7f1fc2d2d6'))
P
else
  echo "skip manager.apk is not here (build.sh fetches it)"
fi

# --- the service and the kernel ---
check "hook.sh has the service" grep -q '^service dessert_ksu ' usb/hook.sh
check "hook.sh starts it twice" test "$(grep -c 'start dessert_ksu' usb/hook.sh)" = 2
check "kernel: KernelSU is a needed option" grep -Eq '^y: .*!KSU( |$)' kernel/options.txt
check "kernel: with its way into the system calls of x86-64" grep -Eq '^y: .*KSU_X86_PATCH_SYSCALL_DISPATCHER' kernel/options.txt
check "kernel: its sources are put into the tree" grep -q inputs/KernelSU kernel/small_changes.py

echo "$failed failed"
[ $failed = 0 ] && echo KSU_TEST_PASS
