#!/bin/sh
# Tests of tools/fetch_reports.sh with a fake gh and a fake open_report.sh (no network, no key). Prints FETCH_REPORTS_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT HUP INT TERM
FAILS=0
ok() { echo "ok - $*"; }
bad() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

cat > "$T/gh" <<'GH'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case "$1 $2" in
  "issue list") case "$*" in *"--label manual"*) echo '#4 [manual] Problem report from Latitude 7320 (dessert86-0123abcd) (0 comments)'; exit 0;; esac; echo '#3 [boot] boot did not finish (7eb8ef19ff33) (2 comments)';;
  "release list") printf 'reports-2026-12\nsysupdate-feed\n';;
  "release view") [ "$3" = reports-2026-12 ] && printf 'dessert86-0123abcd-20261215103000.enc\ndessert86-0123abcd-20261215110000.enc\n';;
  "release download")
    n=; d=; while [ $# -gt 0 ]; do case "$1" in --pattern) n=$2; shift;; --dir) d=$2; shift;; esac; shift; done
    mkdir -p "$d" && echo "encrypted $n" > "$d/$n";;
esac
GH
cat > "$T/open" <<'OP'
#!/bin/sh
# open FILE --key KEY --out DIR
mkdir -p "$6" && echo "report of $2" > "$6/REPORT.md" && echo "$6/REPORT.md"
OP
chmod +x "$T/gh" "$T/open"; echo key > "$T/key.pem"
export FAKE_LOG=$T/gh.log GH=$T/gh OPEN_REPORT=$T/open
F() { sh "$ROOT/tools/fetch_reports.sh" --repo Stark869/dessert-reports --key "$T/key.pem" --out "$T/out"; }
F > "$T/run1" 2>&1; r1=$?
check "fetch: exits 0" "[ $r1 = 0 ]"
check "fetch: lists open issues" "grep -q '#3 \[boot\] boot did not finish' '$T/run1' && grep -q 'issue list -R Stark869/dessert-reports --label auto --state open' '$T/gh.log'"
check "fetch: lists reports sent by users first" "grep -n -A1 'reports from users' '$T/run1' | grep -q '#4 \[manual\]'"
check "fetch: only reports-* releases are read" "! grep -q 'view sysupdate-feed' '$T/gh.log'"
check "fetch: downloads only new assets" "[ -f '$T/out/enc/dessert86-0123abcd-20261215103000.enc' ] && [ -f '$T/out/enc/dessert86-0123abcd-20261215110000.enc' ]"
check "fetch: opens each new one and prints REPORT.md" "grep -qx '$T/out/open/dessert86-0123abcd-20261215103000/REPORT.md' '$T/run1' && grep -qx '$T/out/open/dessert86-0123abcd-20261215110000/REPORT.md' '$T/run1'"
: > "$T/gh.log"; F > "$T/run2" 2>&1
check "fetch: second run downloads nothing" "! grep -q 'release download' '$T/gh.log' && grep -q 'no new reports' '$T/run2'"
check "fetch: a missing key is a clear error" "! sh '$ROOT/tools/fetch_reports.sh' --repo a/b --key '$T/nokey' --out '$T/o2' > '$T/run3' 2>&1 && grep -q 'report key' '$T/run3'"
check "fetch: the repo comes from wrangler.toml by default" "grep -q '^REPO = \"Stark869/dessert-reports\"' '$ROOT/tools/report-relay/wrangler.toml' && (cd '$T' && sh '$ROOT/tools/fetch_reports.sh' --key '$T/key.pem' --out '$T/o3' >/dev/null 2>&1) && grep -q 'Stark869/dessert-reports' '$T/gh.log'"
[ $FAILS = 0 ] && { echo FETCH_REPORTS_TEST_PASS; exit 0; }
echo "$FAILS FAILED"; exit 1
