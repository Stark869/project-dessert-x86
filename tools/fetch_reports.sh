#!/bin/sh
# fetch_reports.sh: the maintainer's side of the automatic error reports (tools/report-relay, docs/system-update.md). Lists the open
# issues (reports users sent, then automatic ones) in the private reports repository, downloads the encrypted reports not fetched before and opens each one.
#   sh tools/fetch_reports.sh [--repo OWNER/NAME] [--key report-private.pem] [--out DIR]
# Defaults: REPO from tools/report-relay/wrangler.toml, the key ~/.config/gbos86/lab-key/report/report-private.pem (the private half
# of usb/report.pub), out build/reports (enc/ the downloads, open/<name>/ the opened reports). Needs gh, logged in with access to it.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
REPO=$(sed -n 's/^REPO = "\(.*\)"$/\1/p' "$ROOT/tools/report-relay/wrangler.toml" 2>/dev/null | head -n 1)
KEY=$HOME/.config/gbos86/lab-key/report/report-private.pem
OUT=$ROOT/build/reports
while [ $# -gt 0 ]; do case "$1" in --repo) REPO=$2; shift 2;; --key) KEY=$2; shift 2;; --out) OUT=$2; shift 2;;
  *) echo "usage: sh tools/fetch_reports.sh [--repo OWNER/NAME] [--key PEM] [--out DIR]" >&2; exit 2;; esac; done
GH=${GH:-gh}
OPEN_REPORT=${OPEN_REPORT:-"sh $ROOT/tools/open_report.sh"}
[ -f "$KEY" ] || { echo "fetch_reports: no report key at $KEY (--key report-private.pem)" >&2; exit 1; }
echo "$REPO" | grep -qE '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || { echo "fetch_reports: bad repo '$REPO'" >&2; exit 1; }
mkdir -p "$OUT/enc" "$OUT/open"

echo "== open reports from users in $REPO"
$GH issue list -R "$REPO" --label manual --state open --limit 100 \
  --json number,title,comments --jq '.[] | "#\(.number) \(.title) (\(.comments | length) comments)"'

echo "== open automatic issues in $REPO"
$GH issue list -R "$REPO" --label auto --state open --limit 100 \
  --json number,title,comments --jq '.[] | "#\(.number) \(.title) (\(.comments | length) comments)"'

echo "== new reports"
new=0
for tag in $($GH release list -R "$REPO" --limit 100 --json tagName --jq '.[].tagName' | grep '^reports-[0-9]\{4\}-[0-9]\{2\}$' || true); do
  for name in $($GH release view "$tag" -R "$REPO" --json assets --jq '.assets[].name' | grep '^dessert86-[0-9a-f]\{8\}-[0-9]\{14\}\.enc$' || true); do
    [ -f "$OUT/enc/$name" ] && continue
    $GH release download "$tag" -R "$REPO" --pattern "$name" --dir "$OUT/enc" >/dev/null
    new=$((new + 1))
    $OPEN_REPORT open "$OUT/enc/$name" --key "$KEY" --out "$OUT/open/${name%.enc}" || echo "fetch_reports: could not open $name" >&2
  done
done
[ $new = 0 ] && echo "no new reports"
exit 0
