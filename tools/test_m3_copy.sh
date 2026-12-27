#!/bin/sh
# Dessert Linux apps (linux/compositor-app) draws its screens with the Updater's Material 3 helpers, copied as org.dessert86.ui:
# the copies must equal the Updater's files but for the two header lines, the package and R. Prints M3_COPY_TEST_PASS.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
fails=0
for f in M3Theme M3; do
  a=$ROOT/updater-app/src/org/dessert86/updater/ui/$f.java; b=$ROOT/linux/compositor-app/src/org/dessert86/ui/$f.java
  if sed -e 's/^package org.dessert86.updater.ui;/package org.dessert86.ui;/' -e 's/^import org.dessert86.updater.R;/import org.lineageos.pcwayland.R;/' "$a" \
      | cmp -s - "$(sed -n '3,$p' "$b" > "${TMPDIR:-/tmp}/m3copy.$$"; echo "${TMPDIR:-/tmp}/m3copy.$$")"; then
    echo "ok   $f.java matches the Updater's"
  else
    echo "FAIL $f.java differs from updater-app's (re-copy it, see its header)"; fails=$((fails+1))
  fi
  rm -f "${TMPDIR:-/tmp}/m3copy.$$"
done
for d in ic_check_circle ic_error ic_warning ic_arrow_back; do
  cmp -s "$ROOT/updater-app/res/drawable/$d.xml" "$ROOT/linux/compositor-app/res/drawable/$d.xml" && echo "ok   $d.xml" || { echo "FAIL $d.xml differs"; fails=$((fails+1)); }
done
[ "$fails" = 0 ] && echo M3_COPY_TEST_PASS || { echo M3_COPY_TEST_FAIL; exit 1; }
