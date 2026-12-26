#!/bin/sh
# volmax.sh CARD MIXER_PATHS.XML: how loud is "all the way up" on this sound chip?
#
# Called by hook.sh and gen_config.sh; tested by tools/test_audio_config.sh. CARD is /proc/asound/card0 or so, whose codec#0 describes every
# amplifier of the chip. Our mixer_paths.xml was written for the usual Realtek chip. Three things in it are different on others:
#   output volume 87   A chip with 127 steps is far too quiet then (ALC298 in Samsung's Galaxy Books, issues 31, 32), and one with fewer
#                      steps refuses the 87 and stays silent. Becomes the number of steps that this output has.
#   microphone 39      Meant is +12 dB. Where the chip says which step is 0 dB and how big a step is, +12 dB is worked out, or the most
#                      it can do (Conexant CX8200 in the HP Elite x2: 39 was -35 dB there, and nobody could hear the user).
#   how many numbers   One per channel, or the HAL ignores the line. "Master" has one, except where the only output of a chip is called that.
# Only the numbers 87 and 39 are replaced, so files made for one laptop stay as they are. Prints a line for the log. Status 0: file changed.
set -u
CARD=$1 MIXER=$2
[ -f "$MIXER" ] || { echo "volmax: no $MIXER"; exit 1; }
set -- "$CARD"/codec#*
[ -f "$1" ] || { echo "volmax: no playback volume controls in $CARD/codec*; volumes left at 87"; exit 1; }

# The part of a codec file that matters. A Control belongs to the amplifier of its Node; the amplifier's description comes after it:
#   Node 0x02 [Audio Output] wcaps 0x41d: Stereo Amp-Out
#     Control: name="Speaker Playback Volume", index=0, device=0
#       ControlAmp: chs=3, dir=Out, idx=0, ofs=0
#     Amp-Out caps: ofs=0x57, nsteps=0x57, stepsize=0x02, mute=1
found=$(awk -v out="$MIXER.new" '
  # the number after "word=", decimal or 0x...; -1 without one
  function number(word,   text, i, sum) {
    if (!match($0, "[ ,]" word "=[0-9a-fA-Fx]+")) return -1
    text = tolower(substr($0, RSTART + length(word) + 2, RLENGTH - length(word) - 2))
    if (text !~ /^0x/) return text + 0
    for (i = 3; i <= length(text); i++) sum = sum * 16 + index("0123456789abcdef", substr(text, i, 1)) - 1
    return sum + 0
  }
  # all controls of a node are known, and its amplifiers
  function node_ends(   i, way, top, step) {
    for (i = 1; i <= controls; i++) {
      way = side[i]
      if (steps[way] <= 0) continue
      if (name[i] ~ /. Playback Volume$/) {
        top = steps[way] > lowest[i] ? steps[way] - lowest[i] : steps[way]
        if (!(name[i] in most) || top < most[name[i]]) most[name[i]] = top
      }
      if (name[i] == "Capture Volume" && mic == "" && steps["In"] > 0 && zero["In"] >= 0 && size["In"] >= 0) {
        step = (size["In"] + 1) / 4                                    # dB
        top = zero["In"] + int(12 / step + 0.5)
        if (top > steps["In"]) top = steps["In"]
        if (top >= lowest[i]) { mic = top - lowest[i]; mic_db = (top - zero["In"]) * step }
      }
    }
    controls = 0; steps["In"] = steps["Out"] = 0
  }
  !xml && /^(Codec:|Node 0x)/ { node_ends() }
  !xml && /^  Control: name="/ {
    split($0, part, "\""); amp_of = part[2]
    if (/, index=0,/) { name[++controls] = amp_of; side[controls] = amp_of ~ /Capture/ ? "In" : "Out"; lowest[controls] = 0; first = 1 } else first = 0
    next
  }
  !xml && /^    ControlAmp:/ && amp_of != "" {
    if (!(amp_of in channels)) channels[amp_of] = number("chs") == 3 ? 2 : 1       # one bit for left, one for right
    if (first) { side[controls] = /dir=In/ ? "In" : "Out"; lowest[controls] = number("ofs") }
  }
  !xml { amp_of = "" }
  !xml && /^  Amp-(In|Out) caps:/ { way = /Amp-In/ ? "In" : "Out"; zero[way] = number("ofs"); steps[way] = number("nsteps"); size[way] = number("stepsize") }

  xml && !ready {
    node_ends(); ready = 1
    # "Master" is made up by the driver and turns all outputs together: it has as many steps as the smallest of them
    for (n in most) {
      if (most[n] > 255) { delete most[n]; continue }
      if (n ~ /^(Front|Surround|Center|LFE|Side|Headphone|Speaker|Mono|Line Out|CLFE|Bass Speaker|PCM)[ +]/ && (!master || most[n] < master)) master = most[n]
    }
    if (master && !("Master Playback Volume" in most)) most["Master Playback Volume"] = master
    for (n in most) print "most " n "=" most[n]
    if (mic != "") printf "mic %d (%+g dB)\n", mic, mic_db
    for (n in channels) any = 1
    if (any) print "any"
  }
  xml && match($0, /<ctl name="[^"]*" value="[0-9][0-9 ]*"/) {
    before = substr($0, 1, RSTART - 1); after = substr($0, RSTART + RLENGTH)
    split(substr($0, RSTART, RLENGTH), part, "\""); n = part[2]
    had = split(part[4], number_of, " ")
    is = n in most ? 87 : n == "Capture Volume" && mic != "" ? 39 : -1
    for (i = 1; i <= had; i++) if (number_of[i] != is) is = -1
    if (is == 87) for (i = 1; i <= had; i++) number_of[i] = most[n]
    if (is == 39) for (i = 1; i <= had; i++) number_of[i] = mic
    want = n in channels ? channels[n] : had
    text = number_of[1]; for (i = 2; i <= want; i++) text = text " " (want == had ? number_of[i] : number_of[1])
    if (want != had && !(n in told)) { told[n] = 1; print "channels " n " (" had "->" want ")" }
    $0 = before "<ctl name=\"" n "\" value=\"" text "\"" after
  }
  xml { print > out }
' "$@" xml=1 "$MIXER")

if [ -z "$found" ]; then
  rm -f "$MIXER.new"; echo "volmax: no playback volume controls in $CARD/codec*; volumes left at 87"; exit 1
fi
lines() { echo "$found" | sed -n "s/^$1 //p"; }
most=$(lines most | sort | sed 's/ Playback Volume=/=/' | tr '\n' ' ')
channels=$(lines channels | sed 's/$/,/' | tr '\n' ' ')
mic=$(lines mic)
text="volmax: volume maxima ${most:-none }"
text=${text% }${channels:+; values per channel: ${channels%, }}${mic:+; mic level Capture=$mic}
if cmp -s "$MIXER" "$MIXER.new"; then rm -f "$MIXER.new"; echo "$text; nothing to change"; exit 1; fi
mv "$MIXER.new" "$MIXER"
echo "$text; set in ${MIXER##*/}"
