#!/bin/sh
# Tests of the PC Cast shared core (pc-cast/common/src/org/dessert86/pccast): the LAN wire protocol (Proto), coordinate scaling
# (Coord) and the uinput event sequence (UinputEvents). The core is pure Java with no android.* imports, so this runs on a
# plain JDK with no Android SDK and no network.
#   sh tools/test_pccast_core.sh      prints PCCAST_CORE_TEST_PASS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
command -v javac >/dev/null && command -v java >/dev/null || { echo "needs javac/java (JDK 17+)" >&2; exit 1; }
SRC=$ROOT/pc-cast/common/src
TST=$ROOT/pc-cast/common/test
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT HUP INT TERM

javac -d "$OUT" $(find "$SRC" "$TST" -name '*.java') || { echo "FAIL: javac" >&2; exit 1; }

fails=0
for cls in $(cd "$TST" && find . -name '*Test.java' | sed 's#^\./##; s#\.java$##; s#/#.#g'); do
  echo "== $cls"
  java -cp "$OUT" "$cls" || fails=$((fails + 1))
done

if [ "$fails" -eq 0 ]; then echo PCCAST_CORE_TEST_PASS; else echo "PCCAST_CORE_TEST_FAIL $fails"; exit 1; fi
