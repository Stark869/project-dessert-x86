#!/bin/sh
# jacks.sh AUDIO_CONFIG.XML NAME: which input devices report that a headphone or a headset microphone was plugged in?
#
# Called by hook.sh and gen_config.sh; tested by tools/test_audio_config.sh. NAME is the sound card's name, with which its input devices
# begin: "HDA Intel PCH Front Headphone". Google's audio HAL opens the device in <JackDev>, and with one that does not exist there is no
# sound at all, not even from the speakers (Dell OptiPlex 3020, issue 88). So the file gets names that are there. INPUTS is another file
# to look in, for the test. Prints what was found; "-" means the file keeps what it had.
set -eu
CONFIG=$1 CARD=$2

# first_of NAME...: the first of these that is there
first_of() {
  for try in "$@"; do
    if grep -qxF "N: Name=\"$CARD $try\"" "${INPUTS:-/proc/bus/input/devices}" 2>/dev/null; then echo "$CARD $try"; return; fi
  done
}

# one socket for both; "Jack" is what the driver of the CS42L43 calls it
headphone=$(first_of 'Headphone Mic' 'Headset Jack' Headset Jack)
mic=$headphone
if [ -z "$headphone" ]; then
  # two sockets. The HD audio driver adds where they are, when the BIOS tells
  headphone=$(first_of Headphone Headphones 'Front Headphone')
  mic=$(first_of 'Headset Mic' Mic 'Front Mic')
  mic=${mic:-$headphone}                      # no wire for the microphone: any device that exists will do
fi

if [ -n "$headphone$mic" ]; then
  FIELDS="${headphone:+Headphone.JackDev=$headphone}
${mic:+Mic.JackDev=$mic}" awk -f "$(dirname "$0")/fields.awk" "$CONFIG" > "$CONFIG.new"
  mv "$CONFIG.new" "$CONFIG"
fi
echo "jacks: headphone='${headphone:--}' mic='${mic:--}'"
