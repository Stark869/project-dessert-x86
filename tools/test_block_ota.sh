#!/bin/sh
# BLOCK_OTA in usb/hook.sh: one hosts bind mount (a merge once ran the block twice, and the second copy emptied localhost),
# and the dessert_gservices_ota init service rendered for BLOCK_OTA=1 / 0 (empty overrides / null = delete, no "$" left for init).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
H=$ROOT/usb/hook.sh
fails=0
ok() { echo "ok - $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

n=$(grep -c 'dessert_over /tmp/hosts /new/system/etc/hosts ' "$H")
[ "$n" = 1 ] && ok "hosts file bound once" || bad "hosts file bound $n times"

sel=$(sed -n '/^if \[ "${BLOCK_OTA:-1}" != 0 \]; then DESSERT_GSERVICES_OTA_BIND=/,/; fi$/p' "$H")
svc=$(grep '^service dessert_gservices_ota ' "$H")
[ -n "$sel" ] && [ -n "$svc" ] || { echo "FAIL: selector or service line not found"; exit 1; }
grep -q '^    start dessert_gservices_ota$' "$H" && ok "service started at boot_completed" || bad "no start line"

render() { # $1 = BLOCK_OTA value ("" = unset); prints the service line as init sees it
  ( if [ -n "$1" ]; then BLOCK_OTA=$1; else unset BLOCK_OTA; fi
    N=7; eval "$sel"
    eval "cat <<EOF
$svc
EOF" )
}
for b in "" 1 0; do
  line=$(render "$b")
  case "$line" in *'$'*) bad "BLOCK_OTA=${b:-unset}: a \$ is left for init: $line" ;; *) ok "BLOCK_OTA=${b:-unset}: no \$ left" ;; esac
  case "$b" in
    0) want='--bind update_url:n: --bind update_required_setup:n: ' ;;
    *) want='--bind update_url:s: --bind update_required_setup:s: ' ;;
  esac
  case "$line" in *"content update --uri content://com.google.android.gsf.gservices/override $want"*) ok "BLOCK_OTA=${b:-unset}: binds" ;;
    *) bad "BLOCK_OTA=${b:-unset}: binds: $line" ;; esac
  case "$line" in *'/postinstall/dessert/logs/boot-7/gservices-ota.txt'*) ok "BLOCK_OTA=${b:-unset}: log path" ;; *) bad "log path: $line" ;; esac
done

# The command itself, run by a shell with a fake content that fails twice (GSF not up yet) then works.
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
cat > "$T/bin/content" <<'EOF'
#!/bin/sh
c=$(cat "$CNT" 2>/dev/null || echo 0); c=$((c + 1)); echo $c > "$CNT"; echo "content $*" >> "$ARGS"
[ $c -ge 3 ]
EOF
printf '#!/bin/sh\n:\n' > "$T/bin/sleep"; printf '#!/bin/sh\necho DATE\n' > "$T/bin/date"
chmod +x "$T/bin/"*
cmd=$(render 1 | sed -n 's|^service dessert_gservices_ota /system/bin/sh -c "\(.*\)"$|\1|p' | sed "s|/postinstall/dessert/logs/boot-7/gservices-ota.txt|$T/log|")
CNT=$T/cnt ARGS=$T/args PATH=$T/bin:$PATH sh -c "$cmd"
[ "$(cat "$T/cnt")" = 3 ] && grep -qx ok "$T/log" && ok "retries until the provider answers, then stops" || bad "retry loop: $(cat "$T/cnt") calls, log: $(cat "$T/log")"

# sysupdate.sh ota-hosts open|close (the Updater's Google-delta download): the hosts file hook.sh builds, rewritten in place.
hb=$(sed -n '/^if \[ "${BLOCK_OTA:-1}" != 0 \] && \[ -f \/new\/system\/etc\/hosts \]; then$/,/^fi$/p' "$H" | grep -v 'mount --bind\|chmod 644')
mkdir -p "$T/new/system/etc"; printf '127.0.0.1 localhost\n::1 ip6-localhost\n' > "$T/new/system/etc/hosts"
( BLOCK_OTA=1; dessert_over() { :; }; log() { :; }; eval "$(echo "$hb" | sed "s|/new/|$T/new/|g; s|/tmp/hosts|$T/hosts|g")" )
cp "$T/hosts" "$T/hosts.blocked"; ln "$T/hosts" "$T/hosts.link"   # same inode: the bind mount must keep pointing at it
su() { SU_HOSTS=$T/hosts SU_HOSTSREC=$T/rec/ota-hosts-open SU_KMSG=/dev/null sh "$ROOT/usb/sysupdate.sh" ota-hosts "$@"; }
[ "$(grep -c googlezip "$T/hosts")" = 8 ] && ok "hook's hosts file blocks 4 hosts (v4 + v6)" || bad "hook hosts: $(cat "$T/hosts")"
su open >/dev/null 2>&1 && ! grep -q googlezip "$T/hosts" && grep -qx '127.0.0.1 localhost' "$T/hosts" && ok "open: block lines gone, localhost kept" || bad "open: $(cat "$T/hosts")"
cmp -s "$T/hosts" "$T/hosts.link" && ok "open: rewritten in place (same inode)" || bad "open replaced the file"
su open 2>&1 | grep -q "not blocked" && [ -f "$T/rec/ota-hosts-open" ] && ok "open twice: no-op, record kept" || bad "open twice"
su close >/dev/null 2>&1 && cmp -s "$T/hosts" "$T/hosts.blocked" && [ ! -f "$T/rec/ota-hosts-open" ] && ok "close: exactly the blocked file again" || bad "close: $(diff "$T/hosts.blocked" "$T/hosts")"
su close 2>&1 | grep -q "nothing to restore" && cmp -s "$T/hosts" "$T/hosts.blocked" && ok "close twice: no-op" || bad "close twice"
printf '127.0.0.1 localhost\n' > "$T/hosts"; su open 2>&1 | grep -q "not blocked" && [ ! -f "$T/rec/ota-hosts-open" ] && ok "BLOCK_OTA=0 (no lines): open does nothing" || bad "BLOCK_OTA=0 open"
su close 2>&1 | grep -q "nothing to restore" && [ "$(cat "$T/hosts")" = "127.0.0.1 localhost" ] && ok "BLOCK_OTA=0: close adds nothing" || bad "BLOCK_OTA=0 close"
grep -q '^    ota-open|ota-close)$' "$ROOT/usb/sysupdate.sh" && grep -q '"ota-open"' "$ROOT/updater-app/src/org/dessert86/updater/Updater.java" \
  && grep -q '"ota-close"' "$ROOT/updater-app/src/org/dessert86/updater/Updater.java" && ok "app requests ota-open/ota-close" || bad "request actions"

[ $fails = 0 ] && echo BLOCK_OTA_TEST_PASS || { echo "$fails FAILED"; exit 1; }
