#!/bin/sh
# Test of build-linux.sh, which finds or installs Python and starts the builder (tools/test_build_windows.sh tests that one).
#   sh tools/test_build_linux.sh             with made-up package programs: which command it chooses, and what it says
#   sh tools/test_build_linux.sh --docker    also in Debian, Ubuntu, Fedora and Alpine without Python (downloads their Python)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fails=0
check() { if [ "$1" = 0 ]; then echo "ok   $2"; else echo "FAIL $2"; fails=$((fails + 1)); fi; }
has() { case $1 in *"$2"*) return 0;; esac; return 1; }

# A folder that is the whole PATH: the few programs the script uses, and what each case adds
mkdir "$T/copy" "$T/copy/tools"; cp "$ROOT/build-linux.sh" "$T/copy/"
echo 'import sys; print("BUILDER", sys.argv[1:]); sys.exit(7)' > "$T/copy/tools/build_windows.py"
real=$(command -v python3)
path() { # PROGRAM...: a new PATH with made-up programs that write down how they were called
  rm -rf "$T/bin"; mkdir "$T/bin"; : > "$T/calls"
  for p in dirname cat chmod; do ln -s "$(command -v $p)" "$T/bin/$p"; done
  printf '#!/bin/sh\necho %s\n' "${uid:-1000}" > "$T/bin/id"
  printf '#!/bin/sh\n"$@"\n' > "$T/bin/sudo"
  for p in "$@"; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\ncase "$*" in *%s*) printf "#!/bin/sh\\nexec %s \\"\\$@\\"\\n" > "%s/bin/%s"; chmod 755 "%s/bin/%s";; esac\n' \
      "$p" "$T" "${gives:-python}" "$real" "$T" "${name:-python3}" "$T" "${name:-python3}" > "$T/bin/$p"
  done
  chmod 755 "$T/bin/id" "$T/bin/sudo"; for p in "$@"; do chmod 755 "$T/bin/$p"; done
}
sh_=$(command -v sh)
run() { answer=$1; shift; out=$(printf '%s\n' "$answer" | env -i PATH="$T/bin" "$sh_" "$T/copy/build-linux.sh" "$@" 2>&1); rc=$?; }

path; ln -s "$real" "$T/bin/python3"; run '' --standard 'a b'
has "$out" "BUILDER ['--standard', 'a b']" && [ $rc = 7 ]; check $? "Python is there: the builder starts at once, with the options and its exit code"
for p in apt-get dnf zypper pacman apk xbps-install; do
  path $p; run y
  has "$out" 'BUILDER []' && [ $rc = 7 ] && [ -s "$T/calls" ]; check $? "$p: $(tail -n 1 "$T/calls")"
done
path apt-get; run n; [ $rc = 1 ] && [ ! -s "$T/calls" ] && has "$out" 'Install Python 3.8 or newer'; check $? 'the answer no: nothing is installed'
path apt-get; run ''; [ $rc = 1 ] && [ ! -s "$T/calls" ]; check $? 'no answer is a no'
path; run y; [ $rc = 1 ] && has "$out" 'Install Python 3.8 or newer' && ! has "$out" 'for you'; check $? 'an unknown system: says what to do'
gives=python311 name=python3.11 path zypper; run y
has "$out" 'BUILDER' && has "$(cat "$T/calls")" 'install python311'; check $? 'a python3 that is too old: the newer package'
path apt-get; rm "$T/bin/sudo"; run y; [ $rc = 1 ] && [ ! -s "$T/calls" ]; check $? 'no sudo: nothing is tried'
uid=0 path apt-get; rm "$T/bin/sudo"; run y; has "$out" BUILDER; check $? 'root needs no sudo'
# from a file manager: no terminal, but a screen
path; ln -s "$real" "$T/bin/python3"; ln -s "$sh_" "$T/bin/sh"
printf '#!/bin/sh\necho "TERMINAL $*"; shift; exec "$@"\n' > "$T/bin/konsole"; chmod 755 "$T/bin/konsole"
out=$(env -i PATH="$T/bin" DISPLAY=:0 "$sh_" "$T/copy/build-linux.sh" < /dev/null 2>&1); rc=$?
has "$out" 'TERMINAL -e sh ./build-linux.sh' && has "$out" 'BUILDER []' && has "$out" 'Press Enter' && [ $rc = 7 ]; check $? 'a double-click opens a terminal, which stays open'

if [ "${1:-}" = --docker ]; then
  one() { # IMAGE [COMMAND THAT TAKES PYTHON AWAY]
    timeout 300 docker run --rm -v "$ROOT:/r:ro" "$1" sh -c "${2:-:}; ! command -v python3 > /dev/null || exit 9
      cd /tmp && { echo y; } | sh /r/build-linux.sh --standard --dry-run" > "$T/out.$3" 2>&1
    echo $? > "$T/rc.$3"
  }
  one debian:trixie-slim : debian & one ubuntu:24.04 : ubuntu &
  one registry.fedoraproject.org/fedora:43 'rpm -e --nodeps python3 2> /dev/null; rm -f /usr/bin/python3*' fedora & one alpine:latest : alpine &
  wait
  for d in debian ubuntu fedora alpine; do
    [ "$(cat "$T/rc.$d")" = 0 ] && grep -q 'Python is ready' "$T/out.$d" && grep -q 'dry run: nothing changed' "$T/out.$d"; rc=$?
    check $rc "$d without Python: installs it and starts the builder"; [ $rc = 0 ] || tail -n 15 "$T/out.$d"
  done
fi
[ $fails = 0 ] || { echo "$fails failed"; exit 1; }
echo BUILD_LINUX_TEST_PASS
