#!/system/bin/sh
# mixdiag.sh BOOT: how the first sound card's controls stand, into logs/boot-BOOT/mixer.txt. For reports about sound; hook.sh's service
# dessert_audiodiag runs it a minute after the start. With audio/tinymix if that was built (tools/build_surface_tools.sh), or else the
# amixer that the screen reader comes with, which needs its own C library and settings.
N=$1
G=${DESSERT_AUDIO_DIAG_ROOT:-/postinstall/dessert}
L=${DESSERT_AUDIO_DIAG_LOG_ROOT:-$G/logs/boot-$N}
exec > "$L/mixer.txt" 2>&1
echo "== controls of card 0"
if [ -x "$G/audio/tinymix" ]; then
  "$G/audio/tinymix" -D 0 contents
elif [ -x "$G/a11y/bin/amixer" ]; then
  export ALSA_CONFIG_DIR="$G/a11y/share/alsa" ALSA_CONFIG_PATH="$G/a11y/share/alsa/alsa.conf"
  "$G/a11y/lib/ld-musl-x86_64.so.1" --library-path "$G/a11y/lib" "$G/a11y/bin/amixer" -D hw:0 contents
else
  echo "nothing here that can read them"
fi
echo "== its files"
ls -R /proc/asound/card0 | head -n 80
echo "== files for SoundWire cards in Android"
find /vendor /system /system_ext /product -maxdepth 7 \( -iname '*sof-soundwire*' -o -iname '*ucm*' \) 2> /dev/null | head -n 60
