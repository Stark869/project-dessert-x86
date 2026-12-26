#!/bin/sh
# gen_config.sh TEMPLATE DEFAULT_XML OUT NAME ID CARD_NAME: the audio HAL's configuration for the sound card of this computer.
#
# Called by hook.sh for every card but "PCH", for which the template itself was written; tested by tools/test_audio_config.sh.
#   TEMPLATE     audio/dessert-hda-pch: audio_config.xml (which device does what), mixer_paths.xml (the card's controls), volume_curves.xml
#   DEFAULT_XML  audio/audio_default.xml, which names the card and the folder
#   OUT, NAME    writes OUT/NAME/ and OUT/audio_default.xml
#   ID, NAME     as in /proc/asound/cards: 0 [ID ]: driver - CARD_NAME
# ASOUND and INPUTS are other places to look in than /proc/asound and /proc/bus/input/devices, for the test.
#
# What the card's PCM devices are for can only be seen from their names in /proc/asound/pcm:
#   00-00: HDA Analog (*) :  : playback 1 : capture 1     headphones; speakers too, if none is called "Speaker"; the headset's microphone
#   00-02: Speaker (*) :  : playback 1                    chips on SoundWire
#   00-03: HDMI1 (*) :  : playback 1
#   00-06: DMIC (*) :  : capture 1                        the microphones in the lid; without this, they are on the analog device
#   00-31: HDA Analog Deep Buffer (*) :  : playback 1     another way into the first one: not for us
# Where that says nothing, the numbers of the template stay.
set -eu
TEMPLATE=$1 DEFAULT_XML=$2 OUT=$3 NAME=$4 ID=$5 CARD_NAME=$6
HERE=$(dirname "$0")
ASOUND=${ASOUND:-/proc/asound}
FOLDER=$OUT/$NAME

# ---- the card's names instead of the template's ----
export ID CARD_NAME NAME
rename='
  function xml(text) { gsub(/&/, "\\&amp;", text); gsub(/</, "\\&lt;", text); return text }
  # not gsub: the names may have an & in them
  { rest = $0; done = ""
    while (match(rest, /HDA Intel PCH|dessert-hda-pch|PCH/)) {
      word = substr(rest, RSTART, RLENGTH)
      done = done substr(rest, 1, RSTART - 1) (word == "PCH" ? xml(ENVIRON["ID"]) : word == "HDA Intel PCH" ? xml(ENVIRON["CARD_NAME"]) : ENVIRON["NAME"])
      rest = substr(rest, RSTART + RLENGTH)
    }
    print done rest }'
rm -rf "$FOLDER"
mkdir -p "$OUT"
cp -r "$TEMPLATE" "$FOLDER"
for file in "$TEMPLATE"/*.xml; do awk "$rename" "$file" > "$FOLDER/${file##*/}"; done
awk "$rename" "$DEFAULT_XML" > "$OUT/audio_default.xml"

# ---- its devices ----
number=$(ID=$ID awk '{ line = $0; if (sub(/^ *[0-9]+ \[/, "", line) && sub(/ *\]:.*/, "", line) && line == ENVIRON["ID"]) { print $1; exit } }' "$ASOUND/cards" 2>/dev/null) || number=
# lines "USE CARD DEVICE"
devices=$(awk -v ours="${number:-none}" '
  /^[0-9]+-[0-9]+:/ {
    split($1, id, /[-:]/); card = id[1] + 0; device = id[2] + 0
    text = tolower($0); sub(/^[^ ]* */, "", text)
    plays = text ~ / : playback [1-9]/; records = text ~ / : capture [1-9]/
    sub(/ : (playback|capture) [0-9].*/, "", text)
    dmic = records && !plays && text ~ /dmic/
    if (card "" != ours) { if (dmic) print "other_dmic", card, device; next }
    if (text ~ /deep ?buffer|echo|loopback|bluetooth|offload|reference|(^| )(sco|hfp|a2dp)( |$)/) next
    if (dmic) use = text ~ /16 *k/ ? "dmic_16k" : "dmic"             # 16 kHz is for speech recognition: second choice
    else if (plays && text ~ /hdmi|displayport|idisp/) use = "hdmi"
    else if (plays && text ~ /(^| )speaker/ && !speaker++) use = "speaker"
    else { if (plays) print "play", card, device; if (!records) next; use = "record" }
    print use, card, device
  }' "$ASOUND/pcm" 2>/dev/null) || devices=
all() { echo "$devices" | sed -n "s/^$1 [0-9]* //p"; }
first() { all "$1" | head -n 1; }
play=$(first play) speaker=$(first speaker) record=$(first record) dmic=$(first dmic) hdmi=$(all hdmi | xargs)
[ -n "$dmic" ] || dmic=$(first dmic_16k)
speaker=${speaker:-$play}
play=${play:-$speaker}
mic_card=$ID mic=${dmic:-$record}
# AMD: the microphones in the lid are a sound card of their own, one without an HD audio codec
if [ -z "$dmic" ] && [ -n "$number" ]; then
  for other in $(echo "$devices" | sed -n 's/^other_dmic \([0-9]*\) /\1-/p'); do
    set -- "$ASOUND/card${other%-*}"/codec#*
    [ ! -e "$1" ] || continue
    other_id=$(sed -n "s/^ *${other%-*} \[\([^] ]*\) *\]:.*/\1/p" "$ASOUND/cards")
    if [ -n "$other_id" ]; then mic_card=$other_id dmic=${other#*-} mic=${other#*-}; break; fi
  done
fi

if [ -n "$play" ]; then
  FIELDS="Speaker.PlaybackPCM=hw:$ID,$speaker
Headphone.PlaybackPCM=hw:$ID,$play"
  [ -z "$mic" ] || FIELDS="$FIELDS
InternalMic.CapturePCM=hw:$mic_card,$mic"
  [ -z "$record" ] || FIELDS="$FIELDS
Mic.CapturePCM=hw:$ID,$record"
  set -- $hdmi
  for section in HDMI1 HDMI2 HDMI3; do
    if [ $# = 0 ]; then FIELDS="$FIELDS
$section="; continue; fi
    FIELDS="$FIELDS
$section.PlaybackPCM=hw:$ID,$1
$section.JackDev=$CARD_NAME HDMI/DP,pcm=$1"
    shift
  done
  export FIELDS
  awk -f "$HERE/fields.awk" "$FOLDER/audio_config.xml" > "$FOLDER/new" && mv "$FOLDER/new" "$FOLDER/audio_config.xml"
  unset FIELDS
fi
jacks=$(sh "$HERE/jacks.sh" "$FOLDER/audio_config.xml" "$CARD_NAME")

# ---- its controls ----
# The driver names them after the pins that the BIOS lists. Some cards have two pairs of speakers, no "Master" volume (ALC245, issue 10), or
# a switch for each microphone. The HAL passes over names that are not there, so all are listed.
awk '
  function also(name, value,   line) {
    line = $0; sub(/name="[^"]*"/, "name=\"" name "\"", line)
    if (value) sub(/value="[^"]*"/, "value=\"" value "\"", line)
    print line
  }
  { print }
  /name="Master Playback Volume"/ { also("Speaker Playback Volume", "87 87"); also("Headphone Playback Volume", "87 87") }
  /name="Speaker Playback Switch"/ { also("Bass Speaker Playback Switch") }
  /name="Capture Switch"/ { also("Mic Capture Switch"); also("Headset Mic Capture Switch") }
' "$FOLDER/mixer_paths.xml" > "$FOLDER/new" && mv "$FOLDER/new" "$FOLDER/mixer_paths.xml"

echo "pcm map: card=${number:-?} playback-default=${play:--} speaker-playback=${speaker:--} headphone-playback=${play:--} analog-capture=${record:--} dmic=${dmic:--} internal-mic=${mic:+$mic_card,}${mic:--} hdmi=${hdmi:--}; $jacks"
[ -z "$number" ] || sh "$HERE/volmax.sh" "$ASOUND/card$number" "$FOLDER/mixer_paths.xml" || true
