#!/bin/sh
# surface-webcam with a made-up camera, on any PC.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
${CC:-cc} -O2 -g -fsanitize=address,undefined -Wall -Wextra -Werror webcam_test.c -o "$work/test" -lm
ASAN_OPTIONS=detect_leaks=0 "$work/test"
