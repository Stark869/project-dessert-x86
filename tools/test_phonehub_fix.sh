#!/bin/sh
# Host test for usb/phonehub_fix.sh and phonehub-tool (PbFix): a mock phenotype.db (Play services' tables, two accounts),
# stub Android commands on PATH (app_process runs the db commands with python3's sqlite3 and pbfix with the real Java class).
#   tools/test_phonehub_fix.sh          needs python3, javac/java and phonehub-tool/build.sh's build/phonehub-tool/classes
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail() { echo "test_phonehub_fix: FAIL: $*" >&2; exit 1; }

# PbFix compiled on its own (no Android classes needed).
mkdir -p "$T/classes"
javac -nowarn -d "$T/classes" "$ROOT/phonehub-tool/src/org/dessert86/phonehub/PbFix.java"

D=$T/data; GMS=$D/user/10/com.google.android.gms
mkdir -p "$GMS/databases" "$GMS/files/phenotype/shared" "$GMS/files/multidevice/settings" "$D/local/tmp" "$T/g/logs" "$T/bin"
cp "$ROOT/usb/phonehub-tool.jar" "$T/g/phonehub-tool.jar"
touch "$GMS/files/phenotype/shared/com.google.android.gms.multidevice#com.google.android.gms.pb" "$GMS/files/phenotype/shared/other.pb"
# Quick Access (9) off, App Cast (10) off, an unrelated key 11 off: only 9 and 10 change.
printf '\012\002ab\032\004\010\011\020\002\032\004\010\012\020\002\032\004\010\013\020\002' > "$GMS/files/multidevice/settings/MultideviceSettings.pb"

python3 -I - "$GMS/databases/phenotype.db" <<'EOF'
import sqlite3, sys
c = sqlite3.connect(sys.argv[1])
c.executescript("""
CREATE TABLE config_packages (config_package_id INTEGER PRIMARY KEY, name TEXT);
CREATE TABLE experiment_states (experiment_state_id INTEGER PRIMARY KEY, config_package_id INTEGER REFERENCES config_packages, account_id INTEGER);
CREATE TABLE flag_overrides (override_id INTEGER PRIMARY KEY, config_package_id INTEGER REFERENCES config_packages, account_id INTEGER, active INTEGER, name TEXT, type INTEGER, value, source INTEGER);
CREATE TABLE experiment_states_to_overrides (experiment_state_id INTEGER REFERENCES experiment_states, override_id INTEGER REFERENCES flag_overrides);
CREATE TABLE flag_overrides_to_commit (override_id INTEGER REFERENCES flag_overrides, config_package_id INTEGER, account_id INTEGER);
INSERT INTO config_packages VALUES (1, 'com.google.ambient.streaming#com.google.ambient.streaming'), (2, 'com.google.android.gms.multidevice#com.google.android.gms'), (3, 'other');
INSERT INTO experiment_states VALUES (1, 1, 7), (2, 1, 7), (3, 1, 8), (4, 2, 7), (5, 2, 8), (6, 3, 7);
-- a stale override with the wrong value, and one for an unrelated package that must survive
INSERT INTO flag_overrides VALUES (1, 1, 7, 1, '45832059', 2, 1, 0), (2, 3, 7, 1, '45832059', 2, 1, 0);
INSERT INTO experiment_states_to_overrides VALUES (1, 1), (6, 2);
""")
c.commit()
EOF

# Stubs. app_process: CLASSPATH=... app_process /system/bin org.dessert86.phonehub.Main CMD ...
cat > "$T/bin/app_process" <<EOF
#!/bin/sh
shift 2
case "\$1" in
  db) exec python3 -I "$T/db.py" "\$2" "\$3" "\$4" ;;
  pbfix) exec java -cp "$T/classes" org.dessert86.phonehub.PbFix "\$2" "\$3" ;;
  restrict) f="$T/restrict"; if [ "\$2" = get ]; then echo "\$4 user \$3 = \$(cat \$f 2>/dev/null || echo true)"; else echo "\$5" > \$f; echo "set \$4=\$5 for user \$3"; fi ;;
esac
EOF
cat > "$T/db.py" <<'EOF'
import sqlite3, sys
db, mode, arg = sys.argv[1:4]
c = sqlite3.connect(db)
if mode == "query":
    cur = c.execute(arg); print("\t".join(d[0] for d in cur.description))
    for r in cur: print("\t".join(str(x) for x in r))
elif mode == "backup":
    c.execute("VACUUM INTO ?", (arg,)); print("backup written: " + arg)
elif mode == "file":
    c.execute("PRAGMA foreign_keys=ON")
    stmts = [s.strip() for s in open(arg).read().split(";\n") if s.strip() and not s.strip().startswith("--")]
    with c:
        for s in stmts: c.execute(s)
    print("committed %d statements" % len(stmts))
EOF
for s in settings cmd sleep; do printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' "$s" "$T" > "$T/bin/$s"; done
cat > "$T/bin/settings" <<EOF
#!/bin/sh
echo "settings \$*" >> "$T/calls"; [ "\$3" = get ] && cat "$T/locmode" 2>/dev/null; [ "\$3" = put ] && echo "\$6" > "$T/locmode"; true
EOF
cat > "$T/bin/am" <<EOF
#!/bin/sh
echo "am \$*" >> "$T/calls"; [ "\$1" = get-current-user ] && cat "$T/curuser" 2>/dev/null; true
EOF
# content: Play services' partner settings, one file per user (nlp-U = the network_location_opt_in value; no file = no row).
cat > "$T/bin/content" <<EOF
#!/bin/sh
echo "content \$*" >> "$T/calls"; f="$T/nlp-\$3"
case "\$1" in
  query) if [ -f "\$f" ]; then echo "Row: 0 _id=4, name=network_location_opt_in, value=\$(cat "\$f")"; else echo "No result found."; fi ;;
  update) echo 1 > "\$f" ;;
  insert) [ -f "\$f" ] && exit 1; echo 1 > "\$f" ;;
esac
EOF
cat > "$T/bin/pm" <<EOF
#!/bin/sh
echo "pm \$*" >> "$T/calls"; [ "\$1" = grant ] && touch "$T/granted"; [ "\$1" = list ] && echo package:com.google.ambient.streaming; true
EOF
cat > "$T/bin/dumpsys" <<EOF
#!/bin/sh
g=false; [ -f "$T/granted" ] && g=true; echo "  android.permission.ACCESS_LOCAL_NETWORK: granted=\$g"
EOF
chmod +x "$T/bin/"*

run() { PATH=$T/bin:$PATH DESSERT_PH_DATA=$D DESSERT_PH_WAIT=${1:-120} DESSERT_PH_POLL=60 sh "$ROOT/usb/phonehub_fix.sh" "$T/g" "$T/g/logs/phonehub-fix.txt"; }
q() { python3 -I -c 'import sqlite3,sys; print("\n".join("|".join(map(str,r)) for r in sqlite3.connect(sys.argv[1]).execute(sys.argv[2])))' "$GMS/databases/phenotype.db" "$1"; }

run
L=$T/g/logs/phonehub-fix.txt
cat "$L"
grep -q 'phonehub_fix: all set' "$L" || fail "did not finish"
[ "$(cat "$T/restrict")" = false ] || fail "no_share_location not cleared"
[ "$(cat "$T/locmode")" = 3 ] || fail "location_mode not 3"
grep -q 'pm grant --user 10 com.google.ambient.streaming android.permission.ACCESS_LOCAL_NETWORK' "$T/calls" || fail "permission not granted"
got=$(q "SELECT c.name, o.account_id, o.name, o.value FROM flag_overrides o JOIN config_packages c USING(config_package_id) ORDER BY 1,2,3")
want='com.google.ambient.streaming#com.google.ambient.streaming|7|45815550|1
com.google.ambient.streaming#com.google.ambient.streaming|7|45832059|0
com.google.ambient.streaming#com.google.ambient.streaming|8|45815550|1
com.google.ambient.streaming#com.google.ambient.streaming|8|45832059|0
com.google.android.gms.multidevice#com.google.android.gms|7|45742359|1
com.google.android.gms.multidevice#com.google.android.gms|8|45742359|1
other|7|45832059|1'
[ "$got" = "$want" ] || fail "overrides: $got"
# linked to each account's newest experiment state, queued for commit
[ "$(q "SELECT count(*) FROM experiment_states_to_overrides e JOIN flag_overrides o USING(override_id) WHERE o.config_package_id=1 AND e.experiment_state_id IN (2,3)")" = 4 ] || fail "state links"
[ "$(q "SELECT count(*) FROM experiment_states_to_overrides WHERE experiment_state_id=1")" = 0 ] || fail "stale link kept"
[ "$(q "SELECT count(*) FROM flag_overrides_to_commit")" = 6 ] || fail "commit queue"
ls "$D/local/tmp/dessert-phonehub/"phenotype-u10-*.db >/dev/null || fail "no db backup"
[ -f "$GMS/files/phenotype/shared/other.pb" ] || fail "moved an unrelated snapshot"
[ ! -f "$GMS/files/phenotype/shared/com.google.android.gms.multidevice#com.google.android.gms.pb" ] || fail "shadow snapshot not moved"
od -An -tx1 "$GMS/files/multidevice/settings/MultideviceSettings.pb" | tr -d ' \n' | grep -q '1a04080910011a04080a10011a04080b1002' || fail "pb not patched as expected"
grep -q 'am force-stop --user 10 com.google.android.gms' "$T/calls" || fail "gms not stopped before the pb write"

# Second boot: nothing to change, no restarts, no new backup.
: > "$T/calls"; : > "$L"
n=$(ls "$D/local/tmp/dessert-phonehub/"phenotype-u10-*.db | wc -l)
run
grep -q 'phonehub_fix: all set' "$L" || fail "second run did not finish"
grep -q 'already on' "$L" || fail "location not seen as done"
! grep -q 'force-stop\|pm grant' "$T/calls" 2>/dev/null || { cat "$T/calls"; fail "second run restarted or granted"; }
[ "$(ls "$D/local/tmp/dessert-phonehub/"phenotype-u10-*.db | wc -l)" = "$n" ] || fail "second run made a backup"

# 1b. Network location consent: copied to user 0 only from a current user who agreed; once per boot.
: > "$L"; : > "$T/calls"; rm -f "$T"/nlp-*
run
! grep -q 'content insert\|content update' "$T/calls" || fail "nlp: wrote with no current user"
echo 10 > "$T/curuser"; echo 0 > "$T/nlp-10"; : > "$L"; : > "$T/calls"
run
grep -q "1b. user 10 has not agreed to Google's network location (value '0')" "$L" || { cat "$L"; fail "nlp: refusal not logged"; }
[ ! -f "$T/nlp-0" ] || fail "nlp: copied a refusal to user 0"
rm -f "$T/nlp-10"; : > "$L"; run
grep -q "(value '')" "$L" || fail "nlp: missing row not logged"
[ ! -f "$T/nlp-0" ] || fail "nlp: copied a missing row"
echo 1 > "$T/nlp-10"; : > "$L"; run
grep -q "1b. user 0 network location consent: copied from user 10 (was '', now '1')" "$L" || { cat "$L"; fail "nlp: insert"; }
echo 0 > "$T/nlp-0"; : > "$L"; : > "$T/calls"; run
grep -q "copied from user 10 (was '0', now '1')" "$L" || { cat "$L"; fail "nlp: update"; }
grep -q 'content update --user 0' "$T/calls" || fail "nlp: existing row not updated"
: > "$L"; : > "$T/calls"; run
grep -q '1b. user 0 network location consent: already on' "$L" || fail "nlp: second boot"
! grep -q 'content insert\|content update' "$T/calls" || fail "nlp: rewrote an existing consent"
[ "$(grep -c '1b\.' "$L")" = 1 ] || fail "nlp: logged more than once"
rm -f "$T/curuser" "$T"/nlp-*

# No signed-in user: waits, then gives up quietly.
rm -rf "$D/user/10"; : > "$L"
run 60
grep -q 'no signed-in user' "$L" || fail "no-user case"
# The jar must hold the class phonehub_fix.sh starts (the rename to org.dessert86 once left the old package's classes in the
# compressed jar: ClassNotFoundException at every boot, NVMe boot-1 2026-12-15).
CLS=$(sed -n 's/.*app_process \/system\/bin \([A-Za-z0-9_.]*\).*/\1/p' "$ROOT/usb/phonehub_fix.sh" | head -n 1)
[ -n "$CLS" ] || fail "no class name in phonehub_fix.sh"
python3 -I - "$ROOT/usb/phonehub-tool.jar" "$CLS" <<'EOF' || fail "phonehub-tool.jar has no class $CLS (rebuild: sh phonehub-tool/build.sh)"
import sys, zipfile
dex = zipfile.ZipFile(sys.argv[1]).read("classes.dex")
sys.exit(0 if ("L" + sys.argv[2].replace(".", "/") + ";").encode() in dex else 1)
EOF
echo "test_phonehub_fix: PASS"
