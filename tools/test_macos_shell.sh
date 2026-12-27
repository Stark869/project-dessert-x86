#!/bin/sh
# test_macos_shell.sh -- the parts of build.sh that run on the computer itself, with tools that behave like those of macOS: its sed takes the
# word after -i as a file ending and does not know \|, its stat has no -c, and older versions have no sha256sum.
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILED=0
check() { if [ "$1" = 0 ]; then echo "PASS $2"; else echo "FAIL $2"; FAILED=1; fi; }

mkdir "$T/mac"
SED=$(command -v sed) STAT=$(command -v stat) SUM=$(command -v sha256sum)
cat > "$T/mac/sed" <<EOF
#!/bin/sh
for a in "\$@"; do
  case \$a in
    -i) echo 'sed: -i without an ending: macOS takes the next word for it' >&2; exit 1;;
    -*|s'|'*) ;;            # s|...|: there it only means |
    *'\\|'*) echo "sed: macOS does not know \\\\|: \$a" >&2; exit 1;;
  esac
done
exec $SED "\$@"
EOF
printf '#!/bin/sh\nexit 127\n' > "$T/mac/sha256sum"
printf '#!/bin/sh\nshift 2\nexec %s "$@"\n' "$SUM" > "$T/mac/shasum"
printf '#!/bin/sh\ncase $1 in -c*) echo "stat: illegal option -- c" >&2; exit 1;; esac\nexec %s "$@"\n' "$STAT" > "$T/mac/stat"
chmod +x "$T"/mac/*
PATH=$T/mac:$PATH

(printf 'a\n' > "$T/f"; sed -i 's/a/b/' "$T/f") 2>/dev/null; [ $? = 1 ]; check $? "the test notices sed -i"
printf 'a\n' | sed 's/a\|b/c/' > /dev/null 2>&1; [ $? = 1 ]; check $? 'the test notices \|'

# the startup menu's theme (make_dessert86_image.sh)
mkdir -p "$T/stage/dessert"; cp -r "$ROOT/usb/refind" "$T/stage/dessert/"
{ echo "ROOT='$ROOT' U='$ROOT/usb' STAGE='$T/stage'"; sed -n '/^RT=\$U/,/^  echo "   rEFInd theme: \$_tn/p' "$ROOT/tools/make_dessert86_image.sh"; echo fi; } > "$T/theme.sh"
sh -e "$T/theme.sh" > /dev/null; check $? "theme"
C=$T/stage/dessert/refind/refind.conf
[ "$(head -n 1 "$C")" = "include themes/dessert-m3/theme.conf" ] && [ "$(grep -c '^ *icon  *\\EFI\\refind\\themes\\dessert-m3\\icons\\os_[a-z0-9]*\.png$' "$C")" = 2 ]
check $? "its icons are in the menu"

# settings for this computer (--host-hardware)
printf '#DENSITY=0\nMODEL=x\n' > "$T/cfg"
(. "$ROOT/tools/detect_hardware.sh"; hw_set "$T/cfg" DENSITY 240; hw_set "$T/cfg" MODEL 'A&B|C'; hw_set "$T/cfg" NEW 1)
[ "$(cat "$T/cfg")" = "DENSITY=240
MODEL=A&B|C
NEW=1" ] && [ ! -e "$T/cfg.bak" ]; check $? "settings for this computer"

if [ -d "$ROOT/usb/modules/lib" ]; then
  sh "$ROOT/tools/check_kernel_payloads.sh" "$ROOT/usb/out/BOOTX64.EFI" "$ROOT/usb" > "$T/log" 2>&1; check $? "kernel and modules belong together ($(tail -n 1 "$T/log"))"
fi
for f in build.sh tools/make_dessert86_image.sh tools/detect_hardware.sh tools/check_kernel_payloads.sh tools/module_names.sh tools/check_camera_payload.sh; do
  ! grep -nE '^[^#]*sed -i ' "$ROOT/$f"; check $? "$f: no sed -i without an ending"
done
[ $FAILED = 0 ] && echo MACOS_SHELL_TEST_PASS || { echo MACOS_SHELL_TEST_FAIL; exit 1; }
