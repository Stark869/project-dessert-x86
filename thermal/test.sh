#!/bin/sh
# The part of the temperature service that reads the kernel's files, on a PC with any C++20 compiler.
set -eu
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
${CXX:-c++} -std=c++20 -O1 -g -fsanitize=address,undefined -Wall -Wextra -Werror sensors.cpp sensors_test.cpp -o "$work/test"
"$work/test" "$work/zones"
