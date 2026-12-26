#!/bin/sh
# Test of build-mac.command, which finds or downloads Python and starts the builder (tools/test_build_windows.sh tests that one).
#   sh tools/test_build_mac.sh      with made-up Mac programs; runs on Linux. No real Mac has run the script yet (2026-12-26)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
for p in /opt/homebrew/bin/python3 /usr/local/bin/python3 /Library/Frameworks/Python.framework; do
  [ ! -e $p ] || { echo "SKIP: $p is here, and the script would take it"; exit 0; }
done
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$1" = 0 ]; then echo "ok   $2"; else echo "FAIL $2"; fails=$((fails + 1)); fi; }
has() { case $1 in *"$2"*) return 0;; esac; return 1; }
program() { printf '#!/bin/sh\n%s\n' "$2" > "$T/bin/$1"; chmod 755 "$T/bin/$1"; }

mkdir -p "$T/bin" "$T/copy/tools" "$T/tar/python/bin"; cp "$ROOT/build-mac.command" "$T/copy/"
echo 'import sys; print("BUILDER", sys.argv[1:]); sys.exit(7)' > "$T/copy/tools/build_windows.py"
printf '#!/bin/sh\nexec %s "$@"\n' "$(command -v python3)" > "$T/tar/python/bin/python3"; chmod 755 "$T/tar/python/bin/python3"
tar -czf "$T/python.tar.gz" -C "$T/tar" python
program curl 'for last; do :; done; echo "$last" > '"$T"'/url; while [ "$1" != -o ]; do shift; done; cp '"$T"'/python.tar.gz "$2"'
program shasum 'echo "$(cat '"$T"'/sha)  file"'
program caffeinate 'echo CAFFEINATE; shift; exec "$@"'
program uname 'cat '"$T"'/machine'; program sysctl '[ -f '"$T"'/apple ] && echo 1'
program xcode-select 'exit 2'
sha() { sed -n "s/^$1_SHA=//p" "$ROOT/build-mac.command"; }
run() { answer=$1; shift; out=$(printf '%s\n' "$answer" | PATH="$T/bin:$PATH" sh "$T/copy/build-mac.command" "$@" 2>&1); rc=$?; }

echo arm64 > "$T/machine"; sha ARM > "$T/sha"
run n; [ $rc = 1 ] && [ ! -e "$T/url" ] && has "$out" 'python.org'; check $? 'the answer no: nothing is downloaded'
run y --standard 'a b'; has "$out" "BUILDER ['--standard', 'a b']" && [ $rc = 7 ] && has "$(cat "$T/url")" aarch64-apple; check $? 'Apple processor: downloads Python, starts the builder with the options'
has "$out" CAFFEINATE; check $? 'the Mac is kept awake'
rm "$T/url"; run ''; has "$out" 'BUILDER []' && [ ! -e "$T/url" ]; check $? 'the second time Python is there'
rm -rf "$T/copy/build"; echo x86_64 > "$T/machine"; sha INTEL > "$T/sha"
run y; has "$out" BUILDER && has "$(cat "$T/url")" x86_64-apple; check $? 'Intel processor: its own Python'
rm -rf "$T/copy/build"; touch "$T/apple"; sha ARM > "$T/sha"
run y; has "$out" BUILDER && has "$(cat "$T/url")" aarch64-apple; check $? 'a terminal in Rosetta: the Python for Apple processors'
rm -rf "$T/copy/build"; echo wrong > "$T/sha"
run y; [ $rc = 1 ] && has "$out" 'not the one it should be' && [ ! -e "$T/copy/build/python" ] && [ ! -e "$T/copy/build/dl/python.tar.gz" ]; check $? 'a wrong checksum: deleted and not used'
rm -rf "$T/copy/build"; program xcode-select 'echo /Library/Developer/CommandLineTools'
if [ -x /usr/bin/python3 ]; then rm -f "$T/url"; run ''; has "$out" BUILDER && [ ! -e "$T/url" ]; check $? "with Apple's developer tools: their Python"; fi
[ $fails = 0 ] || { echo "$fails failed"; exit 1; }
echo BUILD_MAC_TEST_PASS
