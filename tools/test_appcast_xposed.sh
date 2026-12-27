#!/bin/sh
# Host test for the App Cast LSPosed module's pure hook-selection logic (appcast-xposed/). Needs only javac/java, no
# Android and no Xposed: it compiles HookPolicy + PolicyTest and runs the asserts. Finishes in a few seconds.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
[ -n "${JAVA_HOME:-}" ] && PATH=$JAVA_HOME/bin:$PATH
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
javac -d "$T" \
  "$ROOT/appcast-xposed/src/org/dessert86/appcastbridge/HookPolicy.java" \
  "$ROOT/appcast-xposed/test/org/dessert86/appcastbridge/PolicyTest.java"
java -cp "$T" org.dessert86.appcastbridge.PolicyTest | tee "$T/out"
grep -q APPCAST_XPOSED_POLICY_TEST_PASS "$T/out"
