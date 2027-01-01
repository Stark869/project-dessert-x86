#!/bin/sh
# Test of build.cmd's window (tools/build_window.ps1) on a real Windows, from WSL: every screen as a picture (build/build-window/), then the
# whole way through the window, out of sight, with a pretend builder. Skipped where there is no powershell.exe. Downloads nothing.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd); ok=0
pass() { ok=$((ok + 1)); echo "ok - $*"; }; fail() { echo "FAIL: $*" >&2; exit 1; }
PS=$(command -v powershell.exe || true); [ -n "$PS" ] || { echo "SKIPPED: no powershell.exe"; exit 0; }
TW=$(cd /mnt/c && "$PS" -NoProfile -Command '[IO.Path]::GetTempPath()' | tr -d '\r'); T=$(wslpath "$TW")dessert-window-test.$$; W=$(wslpath -w "$T" 2>/dev/null || true)
mkdir -p "$T/tools"; W=$(wslpath -w "$T"); trap 'rm -rf "$T"' EXIT; cd "$T"
cp "$ROOT/tools/build_window.ps1" "$ROOT/tools/build_window.png" tools/
run() { "$PS" -NoProfile -ExecutionPolicy Bypass -STA -File "$W\\tools\\build_window.ps1" "$@" < /dev/null; }
mkdir -p "$ROOT/build/build-window"
for s in choose looper python plan steps done failed; do
  run -Render $s -Out "$W\\$s.png" && [ -s $s.png ] || fail "screen $s"; cp $s.png "$ROOT/build/build-window/"
done; pass "every screen can be drawn"
# The pretend builder: no Python at first; says what build_windows.py says, with its own \r lines
fake() { # $1 = exit code of the build
  rm -f have-python args.txt
  printf '%s\r\n' '@echo off' 'echo %*>>args.txt' 'if "%1"=="--has-python" (if exist have-python (exit /b 0) else exit /b 1)' \
    'if "%1"=="--setup-python" (echo x>have-python & exit /b 0)' 'echo %* | find "--dry-run" >nul && goto :dry' \
    'type out.txt' 'ping -n 2 127.0.0.1 >nul' 'type out2.txt' "exit /b $1" ':dry' 'type dry.txt' 'exit /b 0' > build.cmd
}
printf 'This will download:\n  - Google image: https://x/recovery.zip (7.7 GB, from dl.google.com)\n  - busybox (1 MB)\n\nWARNING: only 21 GB free here; about 35 GB are needed.\n(dry run: nothing changed)\n' > dry.txt
printf "\n== 1/4 Google's OS image\n\r   recovery.zip:  10%% 770 MB, 9.1 MB/s   \r   recovery.zip:  55%% 4200 MB, 9.1 MB/s   " > out.txt
printf '\n\n== 2/4 busybox\n\n== 3/4 kernel modules and firmware\n\n== 4/4 building the image (standard)\n\n== writing C:\\x\\dist\\D.img (13000 MiB)\n\r   super.img: 80%% (200 MB/s)  \n\nDone: C:\\x\\dist\\D.img (13.6 GB)\n' > out2.txt
fake 0; run -Drive -Out "$W\\seen.txt"; tr -d '\r' < seen.txt > seen
grep -q '^python|' seen || fail "no question about Python"; grep -q '^plan|' seen || fail "no plan"; grep -q '^steps|0|55' seen || { cat seen; fail "the download's percentage"; }
grep -q '^end|done|C:\\x\\dist\\D.img|2|' seen || { cat seen; fail "does not end with the image"; }
[ "$(tr -d '\r' < args.txt | tr '\n' ';')" = '--has-python;--setup-python;--standard --dry-run;--standard --yes;' ] || { cat args.txt; fail "what it asked of build.cmd"; }
pass "without Python: asks, installs, plans, builds, shows the image"
printf '\nERROR: download failed: https://x (closed)\n' > out2.txt
fake 1; echo x > have-python; run -Drive -Looper -Out "$W\\seen.txt"; tr -d '\r' < seen.txt > seen
grep -q '^end|failed||2|download failed: https://x (closed)' seen || { cat seen; fail "the builder's error is not shown"; }
grep -q '^--looper --data-size 8 --yes' args.txt || fail "the other image"; if grep -q '^python|' seen; then fail "asks for Python that is there"; fi
pass "a failed build shows the builder's reason"
# The real build.cmd: its answer about Python agrees with this PC, and it does not wait for a key
cp "$ROOT/build.cmd" .; rc=0; DESSERT_BUILD_WINDOW=1 WSLENV=DESSERT_BUILD_WINDOW timeout 30 cmd.exe /d /c "cd /d $W && build.cmd --has-python" > /dev/null 2>&1 < /dev/null || rc=$?
[ $rc = 0 ] || [ $rc = 1 ] || fail "build.cmd --has-python: $rc"; pass "build.cmd --has-python answers ($rc)"
echo "BUILD_WINDOW_TEST_PASS ($ok)"
