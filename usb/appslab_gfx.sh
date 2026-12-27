#!/system/bin/sh
# Apps Lab graphics on Intel (APPSLAB_NOCCS). Google's Apps Lab (com.google.android.desktop.lion) runs a Debian rootfs inside the app
# (libguestrun_loa, no VM), so the Linux apps' Mesa drives the host i915/xe directly. On a Galaxy Book4 Pro (Meteor Lake, Mesa 26.1.6)
# every app drew garbage until it ran with INTEL_DEBUG=noccs (2026-12-21). Mesa reads that variable only from the environment, and Apps
# Lab starts apps without a login shell, so this puts libdessert_noccs.so (sets INTEL_DEBUG=noccs unless already set) into the guest's
# /etc/ld.so.preload, for each user whose Apps Lab has a rootfs; Apps Lab may install or reset it later, so it checks again every minute.
# Flatpak apps run in their own sandbox the preload does not reach, so it also writes INTEL_DEBUG=noccs into the [Environment] group of
# each flatpak installation's global override (overrides/global), keeping every other key and an INTEL_DEBUG the user set.
# APPSLAB_NOCCS=0 (or no Intel GPU) takes it out again. It also logs, once per kind of program, what the guest programs see (preloads,
# INTEL_DEBUG), to confirm the library reaches them, and programs that stay stopped.
# Usage: appslab_gfx.sh LOG MODE LIB  (MODE auto|0; LIB = libdessert_noccs.so on the stick). Tested by tools/test_appslab_gfx.sh.
# Test hooks: DESSERT_APPSLAB_DATA (default /data/user), DESSERT_SYSFS_ROOT, DESSERT_PROC (default /proc), DESSERT_APPSLAB_ONCE=1,
# DESSERT_APPSLAB_PASSES=N, DESSERT_APPSLAB_SLEEP (seconds between passes, default 60).
LOG=${1:-/dev/null}; MODE=${2:-auto}; LIB=$3
DATA=${DESSERT_APPSLAB_DATA:-/data/user}; SYS=${DESSERT_SYSFS_ROOT:-}; PROC=${DESSERT_PROC:-/proc}
PKG=com.google.android.desktop.lion
GLIB=/usr/local/lib/x86_64-linux-gnu/libdessert_noccs.so   # path inside the guest
exec >> "$LOG" 2>&1
echo "$(date) appslab_gfx: mode $MODE"

intel=0
for v in "$SYS"/sys/class/drm/card*/device/vendor; do [ "$(cat "$v" 2>/dev/null)" = 0x8086 ] && intel=1; done
want=1
[ "$MODE" = 0 ] && want=0
[ $intel = 1 ] || want=0
echo "Intel GPU: $intel, noccs wanted: $want"
[ $want = 0 ] || [ -s "$LIB" ] || { echo "no $LIB: nothing to install"; want=0; }

# Make FILE look like its neighbour REF (owner, group, mode bits for files, SELinux label): the guest runs as the app.
like() {
  _o=$(stat -c %u:%g "$2" 2>/dev/null) && chown "$_o" "$1"
  _c=$(ls -Zd "$2" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if ($i ~ /^u:object_r:/) {print $i; exit}}')
  [ -n "$_c" ] && chcon "$_c" "$1" 2>/dev/null
  return 0
}

apply() { # ROOTFS
  _r=$1; _p=$_r/etc/ld.so.preload; _l=$_r$GLIB
  if [ $want = 1 ]; then
    if ! cmp -s "$LIB" "$_l"; then
      mkdir -p "${_l%/*}" && cp "$LIB" "$_l.new" && chmod 644 "$_l.new" && mv -f "$_l.new" "$_l" || { echo "$_r: copy failed"; return; }
      _d=${_l%/*}; while [ "$_d" != "$_r/usr" ] && [ "$_d" != "$_r" ]; do like "$_d" "$_r/usr/lib"; _d=${_d%/*}; done
      like "$_l" "$_r/usr/lib/x86_64-linux-gnu/libc.so.6"
      echo "$_r: library installed"
    fi
    if ! grep -qx "$GLIB" "$_p" 2>/dev/null; then
      [ -f "$_p" ] && echo "$_r: ld.so.preload before: $(tr '\n' ' ' < "$_p")" || echo "$_r: no ld.so.preload before"
      echo "$GLIB" >> "$_p" || { echo "$_r: cannot write ld.so.preload"; return; }
      if [ -e "$_r/etc/hostname" ]; then like "$_p" "$_r/etc/hostname"; else like "$_p" "$_r/etc"; fi
      chmod 644 "$_p"
      echo "$_r: added to ld.so.preload"
    fi
  else
    if grep -qx "$GLIB" "$_p" 2>/dev/null; then
      grep -vx "$GLIB" "$_p" > "$_p.new"; if [ -s "$_p.new" ]; then cat "$_p.new" > "$_p"; else rm -f "$_p"; fi; rm -f "$_p.new"
      echo "$_r: taken out of ld.so.preload"
    fi
    [ -e "$_l" ] && rm -f "$_l" && echo "$_r: library removed"
  fi
}

# Flatpak reads environment overrides only from its override files, so put INTEL_DEBUG=noccs into the [Environment] group of each
# installation's global override. fp_add keeps every other key and an INTEL_DEBUG the user already set; fp_del removes only our
# "INTEL_DEBUG=noccs" line, and drops an [Environment] group it empties. Both read FILE (may be /dev/null) and write the result to stdout.
# Simple awk only (no functions or arrays): the guest's /system/bin/sh awk is limited. Flatpak writes keys as "key=value", so match that.
fp_add() {
  awk '
    /^\[/ { if (ingrp && !have) print "INTEL_DEBUG=noccs"; ingrp = ($0 == "[Environment]"); if (ingrp) seen = 1; print; next }
    { if (ingrp && $0 ~ /^INTEL_DEBUG=/) have = 1; print }
    END { if (ingrp && !have) print "INTEL_DEBUG=noccs"; else if (!seen) { print "[Environment]"; print "INTEL_DEBUG=noccs" } }
  ' "$1"
}
fp_del() {
  awk '
    /^\[/ {
      if (env) { if (keys) printf "%s", buf; env = 0; buf = ""; keys = 0 }
      if ($0 == "[Environment]") { env = 1; buf = $0 "\n"; next }
      print; next
    }
    {
      if (env) {
        if ($0 == "INTEL_DEBUG=noccs") next
        buf = buf $0 "\n"; if ($0 ~ /=/ && $0 !~ /^#/ && $0 != "") keys++
        next
      }
      print
    }
    END { if (env && keys) printf "%s", buf }
  ' "$1"
}

flatpak_env() { # ROOTFS: set/take out INTEL_DEBUG=noccs in every flatpak installation already present under it
  for _b in "$1/var/lib/flatpak" "$1"/home/*/.local/share/flatpak "$1/root/.local/share/flatpak"; do
    [ -d "$_b" ] || continue
    _g=$_b/overrides/global; _src=$_g; [ -f "$_g" ] || _src=/dev/null
    if [ $want = 1 ]; then
      mkdir -p "$_b/overrides" || { echo "$1: flatpak overrides dir failed ($_b)"; continue; }
      like "$_b/overrides" "$_b"
      fp_add "$_src" > "$_g.new" || { echo "$1: flatpak override failed ($_g)"; rm -f "$_g.new"; continue; }
      if ! cmp -s "$_g" "$_g.new" 2>/dev/null; then
        mv -f "$_g.new" "$_g" && chmod 644 "$_g" && like "$_g" "$_b" && echo "$1: flatpak override set ($_g)"
      else rm -f "$_g.new"; fi
    else
      [ -f "$_g" ] || continue
      fp_del "$_g" > "$_g.new" || { rm -f "$_g.new"; continue; }
      if ! cmp -s "$_g" "$_g.new"; then
        if [ -s "$_g.new" ]; then mv -f "$_g.new" "$_g" && chmod 644 "$_g"; else rm -f "$_g" "$_g.new"; fi
        echo "$1: flatpak override removed ($_g)"
      else rm -f "$_g.new"; fi
    fi
  done
}

# Log what the guest programs see, each kind once: which preloads they carry and the INTEL_DEBUG they started with. Programs with Mesa
# loaded have their own room (40), so the guest's daemons (20) cannot use it up (Galaxy Book4 Pro boot-12: no line for Whale's GPU
# process or GIMP). A kind = name + Chromium process type + Mesa. Of the command line only graphics switches are logged (no files, URLs).
SEEN=" "; NGFX=0; NOTHER=0
# Programs stopped by a tracer or a signal ("t"/"T" in ps) for two passes in a row: who traces them, and the system call they are in.
# For Bottles: Wine's first 32-bit process (rundll32.exe ... Wow64Install) stays in "t" there and the new bottle never finishes.
STOPPED=" "; SLOGGED=" "; NSTOP=0
field() { awk -v k="$2:" '$1 == k {print $2; exit}' "$1/status" 2>/dev/null; }
probe() {
  _now=" "
  for m in "$PROC"/[0-9]*/maps; do
    grep -q "$PKG/files/rootfs/" "$m" 2>/dev/null || continue
    _d=${m%/maps}; _pid=${_d##*/}; _c=$(cat "$_d/comm" 2>/dev/null)
    case $(field "$_d" State) in t|T)
      _now="$_now$_pid "
      case $STOPPED in *" $_pid "*) case $SLOGGED in *" $_pid "*) ;; *)
        if [ $NSTOP -lt 20 ]; then
          NSTOP=$((NSTOP + 1)); SLOGGED="$SLOGGED$_pid "; _t=$(field "$_d" TracerPid)
          echo "STOPPED guest $_c (pid $_pid): traced by $(cat "$PROC/$_t/comm" 2>/dev/null || echo nobody) (pid ${_t:-?}), wchan $(cat "$_d/wchan" 2>/dev/null), syscall $(cat "$_d/syscall" 2>/dev/null)"
        fi ;;
      esac ;; esac ;;
    esac
    _args=$(tr '\0' '\n' < "$_d/cmdline" 2>/dev/null)
    _type=$(echo "$_args" | sed -n 's/^--type=\([a-z-]*\)$/\1/p' | head -n 1)
    _gfx=no; grep -qE 'libgallium|iris_dri|libvulkan_intel' "$m" && _gfx=yes
    case $SEEN in *" $_c/$_type/$_gfx "*) continue ;; esac
    if [ $_gfx = yes ]; then [ $NGFX -lt 40 ] || continue; NGFX=$((NGFX + 1))
    else [ $NOTHER -lt 20 ] || continue; NOTHER=$((NOTHER + 1)); fi
    SEEN="$SEEN$_c/$_type/$_gfx "
    _pre=$(grep -o '[^/ ]*\.so[^ ]*$' "$m" | grep -E 'linuxd_sysvipc|dessert_noccs' | sort -u | tr '\n' ' ')
    _env=$(tr '\0' '\n' < "$_d/environ" 2>/dev/null | grep -E '^(LD_PRELOAD|INTEL_DEBUG|LIBGL_ALWAYS_SOFTWARE|DISPLAY|WAYLAND_DISPLAY|GDK_BACKEND)=' | tr '\n' ' ')
    _flags=$(echo "$_args" | grep -E '^--(use-gl|use-angle|ozone-platform|ozone-platform-hint|disable-gpu|disable-gpu-compositing|render-node-override)(=[A-Za-z0-9_/-]*)?$' | tr '\n' ' ')
    echo "guest $_c (pid $_pid): preloads [${_pre% }] env [${_env% }] Mesa loaded $_gfx${_type:+ type $_type}${_flags:+ flags [${_flags% }]}"
  done
  STOPPED=$_now
}

PASS=0; PASSES=${DESSERT_APPSLAB_PASSES:-0}; [ "${DESSERT_APPSLAB_ONCE:-0}" = 1 ] && PASSES=1
while :; do
  for r in "$DATA"/*/$PKG/files/rootfs; do
    [ -d "$r/etc" ] && [ -d "$r/usr/lib" ] || continue
    apply "$r"
    flatpak_env "$r"
  done
  [ $want = 1 ] && probe
  PASS=$((PASS + 1)); [ $PASS = "$PASSES" ] && break
  [ $want = 1 ] || break   # nothing to keep up: one pass took it out
  sleep "${DESSERT_APPSLAB_SLEEP:-60}"
done
exit 0
