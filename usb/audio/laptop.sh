#!/bin/sh
# laptop.sh LIST TEMPLATE FOLDER ID NAME: the audio HAL's configuration for a laptop whose sound card cannot say what is what.
#
# Called by hook.sh after gen_config.sh, for the laptops with a laptop_*.txt here; tested by tools/test_audio_config.sh. ID and NAME are
# the sound card's (0 [ID ]: driver - NAME). Writes FOLDER/audio_config.xml, from TEMPLATE/audio_config.xml, and FOLDER/mixer_paths.xml.
#
# LIST has first what differs from the template, one SECTION.FIELD=VALUE per line as fields.awk wants it, with PCH for the card. Then come
# the controls, as CONTROL=VALUE below the [name] of the output or microphone that needs them. # starts a comment line.
set -eu
LIST=$1 TEMPLATE=$2 FOLDER=$3
HERE=$(dirname "$0")
export ID="$4" NAME="$5"
# the names as they are, so no sed: they may have / or & in them
card='function put(text, old, new,   at, done) {
    while (at = index(text, old)) { done = done substr(text, 1, at - 1) new; text = substr(text, at + length(old)) }
    return done text
  }
  { print put(put($0, "HDA Intel PCH", ENVIRON["NAME"]), "PCH", ENVIRON["ID"]) }'

FIELDS=$(sed '/^#/d; /^\[/,$d' "$LIST" | awk "$card")
export FIELDS
awk "$card" "$TEMPLATE/audio_config.xml" | awk -f "$HERE/fields.awk" > "$FOLDER/audio_config.xml.new"

# every output and microphone has to be named, also those that need nothing
awk '
  /^#/ || !NF { next }
  /^\[.*\]$/ { path = substr($0, 2, length($0) - 2); next }
  path { at = index($0, "="); controls[path] = controls[path] "\t\t<ctl name=\"" substr($0, 1, at - 1) "\" value=\"" substr($0, at + 1) "\" />\n" }
  END {
    print "<mixer>"
    n = split("Speaker Headphone Mic InternalMic HDMI1 HDMI2 HDMI3", name)
    for (i = 1; i <= n; i++) printf "\t<path name=\"%s\">\n%s\t</path>\n", name[i], controls[name[i]]
    print "</mixer>"
  }' "$LIST" > "$FOLDER/mixer_paths.xml.new"
for file in audio_config mixer_paths; do mv "$FOLDER/$file.xml.new" "$FOLDER/$file.xml"; done
