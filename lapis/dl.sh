#!/bin/sh
# dl.sh: download the recovery image named in lapis/BUILD to lapis/recovery.zip. Run it again to go on after an interruption.
set -e
cd "$(dirname "$0")"
. ./BUILD
exec curl --fail --location --continue-at - --retry 100 --retry-delay 5 --retry-all-errors --output recovery.zip "$URL"
