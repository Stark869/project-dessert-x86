#!/bin/sh
# dessert_init_write_rc (usb/hook.sh): the init "write" line must give back the file's content (less comment and empty lines)
# after init's tokenizer (system/core/init/tokenizer.cpp, ported below) and property expansion ("$$" -> "$").
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
eval "$(sed -n '/^dessert_init_write_rc()/,/^}/p' "$ROOT/usb/hook.sh")"
fail=0
roundtrip() { # NAME FILE
  dessert_init_write_rc "$2" /data/x > "$T/rc"
  sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]*$//' -e '/^$/d' "$2" > "$T/want"
  python3 - "$T/rc" "$T/want" <<'PY' && echo "ok: $1" || { echo "FAIL: $1"; exit 1; }
import sys
def tokens(line):
    # init tokenizer, TEXT state: backslash escapes n r t \\ and any other char literally; quotes toggle; # starts a comment
    out=[]; i=0; n=len(line)
    while i<n:
        c=line[i]
        if c in ' \t\r': i+=1; continue
        if c=='#': break
        tok=''; quoted=False
        while i<n:
            c=line[i]
            if c=='"': quoted=not quoted; i+=1; continue
            if c=='\\':
                i+=1
                if i>=n: break
                e=line[i]; tok+={'n':'\n','r':'\r','t':'\t'}.get(e,e); i+=1; continue
            if not quoted and c in ' \t\r': break
            tok+=c; i+=1
        out.append(tok)
    return out
rc=open(sys.argv[1]).read()
assert rc.count('\n')==1, 'not one line'
t=tokens(rc.rstrip('\n'))
assert t[:2]==['write','/data/x'] and len(t)==3, t[:4]
content=t[2].replace('$$','$')
want=open(sys.argv[2]).read()
assert content==want, (content[:200], want[:200])
PY
}
printf '# comment\ndevice.internal = 1\n\ntouch.deviceType = touchPad\ngestureProp.Change_Timeout = 0.02\n' > "$T/a.idc"
roundtrip "touchpad IDC" "$T/a.idc" || fail=1
printf 'key 1     ESCAPE\nkey 142\tSLEEP   WAKE  # inline\nkey 2 "1" \\ $x $$y\n' > "$T/b.kl"
roundtrip "key layout with tabs, quotes, backslash, \$" "$T/b.kl" || fail=1
[ -n "${GENERIC_KL:-}" ] && { roundtrip "Generic.kl" "$GENERIC_KL" || fail=1; }
roundtrip "Surface IDC" "$ROOT/usb/surface/Vendor_045e_Product_0c9f.idc" || fail=1
if grep -n "^ *copy /postinstall" "$ROOT/usb/hook.sh"; then echo "FAIL: hook.sh still copies from the FAT partition"; fail=1; else echo "ok: no init copy from /postinstall"; fi
[ $fail = 0 ] && echo INIT_WRITE_RC_TEST_PASS || exit 1
