#!/system/bin/sh
# GPU warm-up / frequency diagnostics (log logs/boot-N/gfx-freq.txt). hook.sh starts it (service dessert_gfxdiag) when
# GFX_DEBUG=1, the Toolbox's "Graphics debugging" switch. It samples the Intel GPU's requested/actual/min/max frequency
# (and RC6 idle residency where the kernel exposes it) for a short window right after boot and after each screen-on, to
# show the ramp up from the lowest clock that can make the first seconds feel sluggish and animations stutter on the i915
# fallback (issues #125, #162). No pictures, no personal data. Android's shell is mksh: no "|" inside ${...} patterns here.
#   gfxdiag.sh LOG
GX_OUT=${1:-/postinstall/dessert/logs/gfx-freq.txt}
GX_SYS=${DESSERT_SYSFS_ROOT:-/sys}
GX_POLL=${DESSERT_GFX_POLL:-1}			# seconds between samples inside a window
GX_WINDOW=${DESSERT_GFX_WINDOW:-45}		# seconds to sample after boot and after each screen-on
GX_MAX=${DESSERT_GFX_MAX_WINDOWS:-6}		# at most this many windows (boot + 5 wakes), then stop
GX_LOOPS=${DESSERT_GFX_LOOPS:-0}		# tests: stop the wake-watch loop after this many polls (0 = never)

gx_log() { echo "$*" >> "$GX_OUT"; }
gx_rd() { cat "$1" 2>/dev/null; }

# Seconds since boot (/proc/uptime is CLOCK_BOOTTIME).
gx_now() { awk '{ printf "%d\n", $1 }' "${DESSERT_PROC_UPTIME:-/proc/uptime}" 2>/dev/null; }

# PowerManager's wakefulness (Awake / Asleep / Dozing).
gx_wakefulness() { dumpsys power 2>/dev/null | sed -n 's/^ *mWakefulness=\([A-Za-z]*\).*/\1/p' | head -n 1; }

# The GT0 frequency files: the new i915/xe layout (card*/gt/gt0/rps_*) first, then the old flat one (card*/gt_*).
# Prints "DIR PREFIX" so the caller reads DIR/PREFIXcur_freq_mhz etc.
gx_find_gt() {
  for _d in "$GX_SYS"/class/drm/card*/gt/gt0; do
    [ -r "$_d/rps_cur_freq_mhz" ] && { echo "$_d rps_"; return 0; }
  done
  for _c in "$GX_SYS"/class/drm/card*; do
    [ -r "$_c/gt_cur_freq_mhz" ] && { echo "$_c gt_"; return 0; }
  done
  return 1
}

set -- $(gx_find_gt)
GX_GT=${1:-}; GX_P=${2:-}
if [ -z "$GX_GT" ]; then
  gx_log "$(date '+%H:%M:%S') no Intel GPU frequency files under $GX_SYS/class/drm (card*/gt/gt0 or card*/gt_*); nothing to sample"
  exit 0
fi
gx_log "$(date '+%H:%M:%S') GPU $GX_GT: hardware min $(gx_rd "$GX_GT/${GX_P}RPn_freq_mhz") MHz, max $(gx_rd "$GX_GT/${GX_P}RP0_freq_mhz") MHz; sampling cur/act/min/max every ${GX_POLL}s for ${GX_WINDOW}s after boot and each wake (max ${GX_MAX} windows)"

# Sample the frequency for one window. $1 = label.
gx_window() {
  _end=$(( $(gx_now) + GX_WINDOW ))
  gx_log "$(date '+%H:%M:%S') == $1"
  while [ "$(gx_now)" -lt "$_end" ]; do
    gx_log "$(date '+%H:%M:%S')  cur=$(gx_rd "$GX_GT/${GX_P}cur_freq_mhz") act=$(gx_rd "$GX_GT/${GX_P}act_freq_mhz") min=$(gx_rd "$GX_GT/${GX_P}min_freq_mhz") max=$(gx_rd "$GX_GT/${GX_P}max_freq_mhz") rc6_ms=$(gx_rd "$GX_GT/rc6_residency_ms")"
    sleep "$GX_POLL"
  done
}

# The screen is on at boot: record the first window now, then watch for each wake (Asleep/Dozing -> Awake).
gx_window "boot: first ${GX_WINDOW}s"
gx_state=Awake; gx_windows=1; gx_loop=0
while [ "$gx_windows" -lt "$GX_MAX" ]; do
  [ "$GX_LOOPS" != 0 ] && [ "$gx_loop" -ge "$GX_LOOPS" ] && break
  gx_loop=$((gx_loop + 1))
  gx_w=$(gx_wakefulness); [ -n "$gx_w" ] || gx_w=$gx_state
  if [ "$gx_w" = Awake ] && [ "$gx_state" != Awake ]; then
    gx_window "wake $gx_windows"
    gx_windows=$((gx_windows + 1))
  fi
  gx_state=$gx_w
  sleep "$GX_POLL"
done
gx_log "$(date '+%H:%M:%S') done ($gx_windows windows)"
