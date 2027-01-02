#!/system/bin/sh
# What Google's setup leaves out for a new user, once per user:
# - notification_sound_enabled is not there, and Google's NotificationSoundSetting then takes it as "off" and sets the ringer to silent at
#   every start: no notification ever makes a sound. Written only while it is not there; the switch in Settings is the same setting.
# - "Settings Services" draws the Batteries widget but has no permission to see Bluetooth devices, so earbuds are missing in it. Given
#   once: who takes it away later keeps it that way.
#   user_defaults.sh STATE_FILE LOG
# dessert_user_defaults in hook.sh, from boot_completed, as root. Test: tools/test_user_defaults.sh
state=$1; exec >> "${2:-/dev/null}" 2>&1
pkg=com.google.android.settings.intelligence; perm=android.permission.BLUETOOTH_CONNECT
i=0
until users=$(pm list users 2>/dev/null | sed -n 's/.*UserInfo{\([0-9]*\):.*/\1/p') && [ -n "$users" ]; do
  i=$((i + 1)); [ $i -lt 30 ] || { echo "user defaults: no list of users"; exit 1; }
  sleep "${DESSERT_DEFAULTS_WAIT:-2}"
done
for u in $users; do
  [ "$u" -ge 10 ] || continue      # user 0 has no desktop
  [ "$(settings --user "$u" get system notification_sound_enabled 2>/dev/null)" != null ] ||
    { settings --user "$u" put system notification_sound_enabled 1 && echo "user $u: notification sounds on"; }
  grep -qx "battery-widget $u" "$state" 2>/dev/null ||
    { pm grant --user "$u" $pkg $perm && echo "battery-widget $u" >> "$state" && echo "user $u: the Batteries widget may see Bluetooth devices"; }
done
exit 0
