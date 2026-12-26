#!/bin/sh
# The sound configuration: usb/audio/ and the sound part of usb/hook.sh.   sh tools/test_audio_config.sh   (needs python3)
#   tools/test_audio_cards.py   the scripts of usb/audio on many sound cards
#   the rest, here              which card hook.sh takes, waiting for one that comes late, speaker profiles, volumes, the diagnostics
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
H=$ROOT/usb/hook.sh TPL=$ROOT/usb/audio/dessert-hda-pch
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
fail=0 n=0
ok() { n=$((n + 1)); echo "ok   $*"; }
bad() { n=$((n + 1)); fail=$((fail + 1)); echo "FAIL $*"; }
chk() { if grep -qF -- "$3" "$2"; then ok "$1"; else bad "$1: no '$3' in ${2##*/}"; fi; }                     # chk TITLE FILE TEXT
nochk() { if grep -qF -- "$3" "$2"; then bad "$1: '$3' is in ${2##*/}"; else ok "$1"; fi; }
wellformed() { python3 -c 'import sys, xml.dom.minidom as m; [m.parse(f) for f in sys.argv[1:]]' "$@" && ok "is XML: ${1##*/}" || bad "is not XML: $1"; }

python3 "$ROOT/tools/test_audio_cards.py" && ok "all cards" || bad "test_audio_cards.py"
for f in "$ROOT"/usb/audio/*.sh "$H"; do sh -n "$f" || bad "syntax of $f"; done

# ---- hook.sh ------------------------------------------------------------------------------------------------------------------
chk "PCH takes the files as they are"             "$H" 'ASRC=$G/audio/dessert-hda-pch; ADEF=$G/audio/audio_default.xml'
chk "any other card gets its own"                 "$H" 'sh $G/audio/gen_config.sh'
chk "no card: Google's files stay"                "$H" 'hook: no ALSA card; leaving vendor audio configuration untouched'
# /tmp is gone once Android runs, so the files have to be copied out of it
chk "the files are copied, not mounted"           "$H" 'cp -r $ASRC/. $A/$AC/'
nochk "  from a /tmp that goes away"              "$H" 'mount --bind $ASRC $A/$AC'
chk "new device nodes for a card that came back"  "$H" 'mknod -m 0660 "/dev/snd/$_snd_name" c "$_snd_major" "$_snd_minor"'
# other laptops have a card with the same id as these two
chk "the Surface's controls only for the Surface" "$H" "grep -qi 'Surface Laptop.*7th Edition' /sys/class/dmi/id/product_name"
chk "the Latitude's only for that board"          "$H" "grep -qi '0TNW0H' /sys/class/dmi/id/board_name"

# ---- mixdiag.sh: amixer comes with its own C library and its own configuration ------------------------------------------------
D=$W/diag
mkdir -p "$D/a11y/lib" "$D/a11y/bin" "$D/logs/boot-7"
printf '#!/bin/sh\necho "loader $1 $2"; shift 2; exec "$@"\n' > "$D/a11y/lib/ld-musl-x86_64.so.1"
printf '#!/bin/sh\necho "amixer $* with $ALSA_CONFIG_PATH in $ALSA_CONFIG_DIR"\n' > "$D/a11y/bin/amixer"
chmod +x "$D/a11y/lib/ld-musl-x86_64.so.1" "$D/a11y/bin/amixer"
DESSERT_AUDIO_DIAG_ROOT=$D sh "$ROOT/usb/audio/mixdiag.sh" 7
chk "diagnostics: amixer runs with its own library" "$D/logs/boot-7/mixer.txt" "loader --library-path $D/a11y/lib"
chk "  for the first card, with its own settings" "$D/logs/boot-7/mixer.txt" "amixer -D hw:0 contents with $D/a11y/share/alsa/alsa.conf in $D/a11y/share/alsa"

# ---- which card? The first one that is more than the sound of an HDMI output --------------------------------------------------
sed -n '/^# --- audio card selection/,/^# --- end audio card selection ---/p' "$H" > "$W/cardsel.sh"
. "$W/cardsel.sh"
# takes TITLE WANTED-ID FOLDER
takes() {
  got=$(ASOUND=$3 dessert_audio_card | sed 's/^[^[]*\[//; s/ *\].*//')
  [ "$got" = "$2" ] && ok "card: $1" || bad "card: $1: '$got' instead of $2"
}
# card ID NAME CODEC...: one more card in $W/as
card() {
  c=$(ls -d "$W"/as/card[0-9]* 2>/dev/null | wc -l); mkdir -p "$W/as/card$c"
  printf ' %d [%-15s]: HDA-Intel - %s\n                      %s at 0xf000 irq 30\n' "$c" "$1" "$2" "$2" >> "$W/as/cards"
  shift 2; k=0
  for codec in "$@"; do printf 'Codec: %s\nAddress: %d\n' "$codec" $k > "$W/as/card$c/codec#$k"; k=$((k + 1)); done
}
new() { rm -rf "$W/as"; mkdir "$W/as"; }
new; card Generic 'HD-Audio Generic' 'ATI R6xx HDMI'; card Generic_1 'HD-Audio Generic' 'Realtek ALC255'
takes "AMD: both have the same name" Generic_1 "$W/as"
new; card NVidia 'HDA NVidia' 'Nvidia GPU 8c HDMI/DP'; card PCH 'HDA Intel PCH' 'Realtek ALC295' 'Intel Kabylake HDMI'
takes "NVIDIA comes first" PCH "$W/as"
new; card PCH 'HDA Intel PCH' 'Realtek ALC3254' 'Intel Skylake HDMI'
takes "Intel, one card" PCH "$W/as"
new; card sofhdadsp sof-hda-dsp 'Intel MeteorLake HDMI' 'Realtek ALC287'
takes "the HDMI codec comes first" sofhdadsp "$W/as"
new; card sofsoundwire sof-soundwire; card HDMI 'HDA Intel HDMI' 'Intel HDMI'
takes "SoundWire has no codec files: by name" sofsoundwire "$W/as"
new; card NVidia 'HDA NVidia'; card PCH 'HDA Intel PCH'
takes "no codec files at all: by name" PCH "$W/as"

# ---- 7b. IdeaPad 5 Pro 14ACN6 (82L7, Ryzen 7 5800U), report d5e1f2bf: the ALC257 card is re-probed to get the id "Generic" and comes back
# a moment after "bind" returned; until then only the microphone card "acp" is there ---------------------------------------------------
L7=$W/l7; mkdir -p $L7/sys/card2 $L7/pci/0000:04:00.6 $L7/pci/acp $L7/as/card2; ln -s $L7/pci/acp $L7/sys/card2/device
printf ' 2 [acp            ]: acp - acp\n                      LENOVO-82L7-IdeaPad5Pro14ACN6-LNVNB161216\n' > $L7/as/cards
echo '02-00: DMIC capture dmic-hifi-0 :  : capture 1' > $L7/as/pcm
takes "82L7 right after bind: only the microphone card is there (what the old loop took)" acp $L7/as
( sleep 0.3; mkdir -p $L7/as/card0 $L7/sys/card0; ln -s $L7/pci/0000:04:00.6 $L7/sys/card0/device
  printf ' 0 [Generic        ]: HDA-Intel - HD-Audio Generic\n                      HD-Audio Generic at 0xd05c0000 irq 62\n 2 [acp            ]: acp - acp\n                      LENOVO-82L7\n' > $L7/as/cards.n; mv $L7/as/cards.n $L7/as/cards
  printf 'Codec: Realtek ALC257\nAddress: 0\n' > "$L7/as/card0/codec#0"; sleep 0.3
  printf '00-00: ALC257 Analog : ALC257 Analog : playback 1 : capture 1\n02-00: DMIC capture dmic-hifi-0 :  : capture 1\n' > $L7/as/pcm.n; mv $L7/as/pcm.n $L7/as/pcm ) &
got=$(ASOUND=$L7/as SND_SYS=$L7/sys dessert_audio_wait 0000:04:00.6)
grep -q '^00-00: ALC257' $L7/as/pcm && done7=1 || done7=0; wait
case "$done7:$got" in "1: 0 [Generic "*"HD-Audio Generic") ok "82L7: waits for the speaker card and its PCM";; *) bad "82L7: got '$got' (pcm there: $done7)";; esac
got=$(ASOUND=$L7/as SND_SYS=$L7/sys dessert_audio_wait 0000:09:00.9) && bad "a card that never comes back: got '$got'" || ok "a card that never comes back: gives up after 3 s"
grep -q 'CARD=$(dessert_audio_wait "$MDEV") ||' "$H" && ok "hook.sh waits for the re-probed card" || bad "hook.sh does not use dessert_audio_wait"
cat > $L7/inputs <<'EOF2'
N: Name="HD-Audio Generic Mic"
N: Name="HD-Audio Generic Headphone"
EOF2
ASOUND=$L7/as INPUTS=$L7/inputs sh "$ROOT/usb/audio/gen_config.sh" "$ROOT/usb/audio/dessert-hda-pch" "$ROOT/usb/audio/audio_default.xml" $L7/out dessert-gen Generic "HD-Audio Generic" >/dev/null
C=$L7/out/dessert-gen/audio_config.xml
chk "82L7: speakers on the ALC257" "$C" "<PlaybackPCM>hw:Generic,0</PlaybackPCM>"
chk "82L7: built-in microphone on the acp card" "$C" "<CapturePCM>hw:acp,0</CapturePCM>"
chk "82L7: headset microphone on the ALC257" "$C" "<CapturePCM>hw:Generic,0</CapturePCM>"
chk "82L7: headphone jack" "$C" "<JackDev>HD-Audio Generic Headphone</JackDev>"
grep -q '<soundcard>Generic<' $L7/out/audio_default.xml && ok "82L7: dras looks for the card Generic" || bad "82L7: audio_default.xml"

# ---- speaker profiles (dsp.ini) --------------------------------------------------------------------------------------------
# The rules dras (Google's audio HAL, libdras EQ2/DRCParams::new_from_ini_sequence) applies: eq2 takes stages of 8 values, at
# most 80; drc exactly 25; sections source -> eq2 -> drc -> sink, device=speaker. A file that breaks them is silently ignored.
for f in "$ROOT"/usb/audio/dsp/*.ini; do
  if python3 - "$f" > "$W/ini.out" 2>&1 <<'EOF'
import sys, re
secs, cur = {}, None
for line in open(sys.argv[1]):
    line = line.split(';')[0].strip()
    if not line: continue
    m = re.match(r'\[(.+)\]$', line)
    if m: cur = m.group(1); secs[cur] = {}; continue
    k, v = line.split('=', 1); secs[cur][k.strip()] = v.strip()
labels = [d.get('label') for d in secs.values()]
assert labels == ['source', 'eq2', 'drc', 'sink'], labels
for d in secs.values():
    if d['label'] in ('source', 'sink'): assert d.get('device') == 'speaker', d
    else:
        vals = [float(d['input_%d' % i]) for i in range(4, 4 + sum(1 for k in d if re.match(r'input_\d+$', k) and int(k[6:]) >= 4))]
        if d['label'] == 'eq2':
            assert len(vals) % 8 == 0 and 0 < len(vals) <= 80, ('eq2 values', len(vals))
            for j in range(0, len(vals), 4):
                t, f, q, g = vals[j:j + 4]
                assert int(t) in (1, 2, 3, 4, 5, 6, 7, 8) and 20 <= f <= 20000 and abs(g) <= 12, (t, f, q, g)
        else:
            assert len(vals) == 25, ('drc values', len(vals))
            assert vals[1] == 0 and 0 < vals[9] < vals[17] < 20000, 'crossovers'
            for b in range(3):
                en, thr, knee, ratio, att, rel, post = vals[2 + 8 * b:9 + 8 * b]
                assert en in (0, 1) and -60 <= thr <= 0 and ratio >= 1 and 0 < att < 1 and 0 < rel < 2 and abs(post) <= 6
# the wiring between sections: source -> eq -> comp -> sink
w = lambda s, k: secs[s][k]
assert w('src', 'output_0') == w('eq', 'input_0') and w('eq', 'output_2') == w('comp', 'input_0') and w('comp', 'output_2') == w('snk', 'input_0')
EOF
  then ok "dsp.ini format: ${f##*/}"; else bad "dsp.ini format ${f##*/}: $(tail -n 2 "$W/ini.out")"; fi
done
python3 "$ROOT/tools/gen_speaker_dsp.py" > /dev/null && git -C "$ROOT" diff --quiet -- usb/audio/dsp && ok "latitude_7320_*.ini are what gen_speaker_dsp.py writes" \
  || bad "usb/audio/dsp differs from tools/gen_speaker_dsp.py (run it and commit)"
sed -n '/^# --- speaker profile/,/^# --- end speaker profile ---/p' "$ROOT/usb/hook.sh" > "$W/sp.sh"; . "$W/sp.sh"
SPD=$W/spcard; mkdir -p "$SPD"; LAT="Latitude 7320 Detachable"
r=$(dessert_speaker_dsp auto "$ROOT/usb/audio" "$SPD" "$LAT"); cmp -s "$SPD/dsp.ini" "$ROOT/usb/audio/dsp/latitude_7320_balanced.ini" && [ "$r" = "speaker profile balanced (latitude_7320_balanced.ini)" ] \
  && ok "speaker profile auto on the 7320: balanced" || bad "7320 auto: $r"
dessert_speaker_dsp bass "$ROOT/usb/audio" "$SPD" "$LAT" >/dev/null; cmp -s "$SPD/dsp.ini" "$ROOT/usb/audio/dsp/latitude_7320_bass.ini" && ok "speaker profile bass on the 7320" || bad "7320 bass"
r=$(dessert_speaker_dsp flat "$ROOT/usb/audio" "$SPD" "$LAT"); [ ! -e "$SPD/dsp.ini" ] && [ "$r" = "speaker profile flat (no dsp.ini)" ] && ok "speaker profile flat: no dsp.ini" || bad "flat: $r"
r=$(dessert_speaker_dsp auto "$ROOT/usb/audio" "$SPD" "HP EliteBook 840"); [ ! -e "$SPD/dsp.ini" ] && [ -z "$r" ] && ok "other laptops, auto: nothing, nothing logged" || bad "other auto: $r"
echo keep > "$SPD/dsp.ini"; r=$(dessert_speaker_dsp auto "$ROOT/usb/audio" "$SPD" "Surface Laptop, 7th Edition"); [ "$(cat "$SPD/dsp.ini")" = keep ] && ok "Surface, auto: its own dsp.ini kept" || bad "surface keep: $r"
dessert_speaker_dsp vocal "$ROOT/usb/audio" "$SPD" "Surface Laptop, 7th Edition" >/dev/null; cmp -s "$SPD/dsp.ini" "$ROOT/usb/audio/dsp/dsp_vocal.ini" && ok "Surface, vocal: its dsp_vocal.ini" || bad "surface vocal"
rm -f "$SPD/dsp.ini"; r=$(dessert_speaker_dsp loud "$ROOT/usb/audio" "$SPD" "$LAT"); [ ! -e "$SPD/dsp.ini" ] && case "$r" in *unknown*) true ;; *) false ;; esac && ok "unknown profile: nothing changed, logged" || bad "unknown: $r"
r=$(dessert_speaker_dsp balanced "$ROOT/usb/audio" "$SPD" "HP EliteBook 840"); [ ! -e "$SPD/dsp.ini" ] && case "$r" in *"none for this laptop"*) true ;; *) false ;; esac && ok "a profile on a laptop without profiles: nothing" || bad "no profiles: $r"
grep -q 'SPMSG=$(dessert_speaker_dsp "${SPEAKER_PROFILE:-auto}" $G/audio /tmp/dessert-audio/$AC ' "$ROOT/usb/hook.sh" && ok "hook.sh: speaker profile into the generated card dir" || bad "hook.sh: speaker profile call"

# ---- mic level: volmax.sh sets "Capture Volume" to +12 dB on each codec's own scale --------------------------------------
# The template's 39 is +12 dB on Realtek ADCs (0 dB at step 0x17, 0.75 dB steps). The Conexant CX8200 of the HP Elite x2 1012 G2 (14f12008,
# report boot-94) has 0 dB at 0x4a in 1 dB steps, so 39 was -35 dB there ("she couldn't hear me"); its maximum is +6 dB.
vmcard() { # vmcard NAME "amp-in caps of the ADC" [ctl ofs]: a codec file with a Speaker output and a Capture Volume on ADC 0x14
  mkdir -p "$W/vm-$1"; cat > "$W/vm-$1/codec#0" <<EOF
Codec: Test $1
Address: 0
Node 0x02 [Audio Output] wcaps 0x41d: Stereo Amp-Out
  Control: name="Speaker Playback Volume", index=0, device=0
    ControlAmp: chs=3, dir=Out, idx=0, ofs=0
  Amp-Out caps: ofs=0x57, nsteps=0x57, stepsize=0x02, mute=0
Node 0x14 [Audio Input] wcaps 0x100d1b: Stereo Amp-In R/L
  Control: name="Capture Volume", index=0, device=0
    ControlAmp: chs=3, dir=In, idx=0, ofs=${3:-0}
  Control: name="Capture Switch", index=0, device=0
    ControlAmp: chs=3, dir=In, idx=0, ofs=0
  Amp-In caps: $2
  Amp-In vals:  [0x4a 0x4a] [0x4a 0x4a] [0x4a 0x4a]
EOF
  cp "$TPL/mixer_paths.xml" "$W/vm-$1/mixer_paths.xml"; sh "$ROOT/usb/audio/volmax.sh" "$W/vm-$1" "$W/vm-$1/mixer_paths.xml" > "$W/vm-$1/msg"; }
vmcard cx8200 "ofs=0x4a, nsteps=0x50, stepsize=0x03, mute=1"
chk "mic level: Conexant CX8200 at its maximum +6 dB (80), not -35 dB" "$W/vm-cx8200/mixer_paths.xml" '<ctl name="Capture Volume" value="80 80" />'
chk "mic level: logged" "$W/vm-cx8200/msg" 'mic level Capture=80 (+6 dB)'
vmcard alc "ofs=0x17, nsteps=0x3f, stepsize=0x02, mute=1"
chk "mic level: Realtek ADC keeps 39 (+12 dB)" "$W/vm-alc/mixer_paths.xml" '<ctl name="Capture Volume" value="39 39" />'
vmcard fine "ofs=0x20, nsteps=0x7f, stepsize=0x01, mute=1"
chk "mic level: 0.5 dB steps, 0 dB at 0x20: 32 + 24" "$W/vm-fine/mixer_paths.xml" '<ctl name="Capture Volume" value="56 56" />'
vmcard ctlofs "ofs=0x4a, nsteps=0x50, stepsize=0x03, mute=1" 10
chk "mic level: the control's own offset is taken off (80 - 10)" "$W/vm-ctlofs/mixer_paths.xml" '<ctl name="Capture Volume" value="70 70" />'
vmcard nodb "ofs=0x00, nsteps=0x00, stepsize=0x00, mute=1"
chk "mic level: an amp without steps leaves the template value" "$W/vm-nodb/mixer_paths.xml" '<ctl name="Capture Volume" value="39 39" />'
cp "$W/vm-cx8200/codec#0" "$W/vm-own.codec"; mkdir -p "$W/vm-own"; cp "$W/vm-own.codec" "$W/vm-own/codec#0"
sed 's/name="Capture Volume" value="39 39"/name="Capture Volume" value="50 50"/' "$TPL/mixer_paths.xml" > "$W/vm-own/mixer_paths.xml"
sh "$ROOT/usb/audio/volmax.sh" "$W/vm-own" "$W/vm-own/mixer_paths.xml" > /dev/null
chk "mic level: a value other than the template's 39 is left alone" "$W/vm-own/mixer_paths.xml" '<ctl name="Capture Volume" value="50 50" />'
wellformed "$W/vm-cx8200/mixer_paths.xml"

echo "$n checks, $fail failed"
[ $fail = 0 ] && echo AUDIO_CONFIG_TEST_PASS
exit $fail
