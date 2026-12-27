#!/system/bin/sh
# What Google's AI services on this computer say about themselves, for "Gemini is not available", Magic Pointer and the like.
#   aidiag.sh OUT       (service dessert_aidiag in hook.sh, with DEBUG_LOGS=1)
# Once when the start is over and there is a network, and again two minutes later: they fetch their models and settings in between.
out=$1

packages="com.google.android.aicore com.google.android.as com.google.android.as.oss com.google.android.desktop.gpointer.app
  com.google.android.googlequicksearchbox com.google.android.apps.bard com.google.android.apps.pixel.psi"

section() { printf '\n== %s\n' "$*"; }

look() {
  section "$1, $(date)"
  section "features of this computer"; pm list features | grep -iE 'aicore|npu|gemini|genai|ondevice|intelligence|pointer'
  section "running"; ps -A -o PID,USER,NAME | grep -iE 'aicore|android\.as|gpointer|quicksearch|bard'
  section "network"; ip addr show wlan0; ip route
  # Their servers' names: when these do not resolve, or an app has no network of its own, nothing else matters.
  for host in www.google.com ondevicesafety-pa.googleapis.com; do ping -c 1 -W 5 $host | head -n 2; done
  uids=
  for p in $packages; do
    section "$p"
    dumpsys package $p | grep -E '^ *(appId|userId|versionName|lastUpdateTime|flags|privateFlags|User [0-9]+)[=:]|permission.INTERNET'
    id=$(pm list packages -U $p | sed -n "s/^package:$p uid:\([0-9]*\).*/\1/p"); [ -z "$id" ] || uids="$uids|$id"
  done
  section "network rules of these apps (${uids#|})"
  for service in connectivity netpolicy; do dumpsys $service | grep -E "${uids#|}" | head -n 40; done
  for service in on_device_intelligence pcc_sandbox_manager; do section "$service"; dumpsys $service | head -n 80; done
  for p in com.google.android.aicore com.google.android.as.oss; do section "services of $p"; dumpsys activity services $p | head -n 80; done
  section "properties"; getprop | grep -iE 'aicore|gemini|npu|persist.device_config|ro.product|fingerprint'
}

sleep 90
tries=0
until ping -c 1 -W 2 www.google.com > /dev/null 2>&1 || [ $tries = 60 ]; do sleep 5; tries=$((tries + 1)); done
{ echo "waited $((tries * 5)) s for the network"; look first; sleep 120; look second; } > "$out" 2>&1
