# Speech for the stick's menu and the installer. Part of stage0_init.sh, which has copied this folder to /a11y (memory) and taken the stick
# off again. Whatever goes wrong here, the start goes on without speech.
#
# The way of a word: text on the screen -> Speakup, in the kernel -> /dev/softsynth -> espeakup with eSpeak NG -> ALSA -> the sound card.
# That needs a card the kernel starts without firmware: Intel HD Audio, which most laptops have. Tested by tools/test_a11y_start.sh and,
# with a sound card that records, by kernel/isa_emu_test/run_a11y_qemu.py.
# In dessert.cfg: A11Y=0 for no speech, A11Y_MENU_TIMEOUT for how long the menu waits.
SPEECH=/a11y

# the programs bring their own C library
speech_run() { "$SPEECH/lib/ld-musl-x86_64.so.1" --library-path "$SPEECH/lib" "$@"; }

# speech_find_card SECONDS: speech_card = the number of the first card that is more than a monitor's sound
speech_find_card() {
  speech_left=$1
  while :; do
    for speech_file in /proc/asound/card[0-9]*/id; do
      speech_id=$(cat "$speech_file" 2>/dev/null) || continue
      case $speech_id in *HDMI* | *hdmi* | *DP* | *NVidia*) continue ;; esac
      speech_card=${speech_file%/id}; speech_card=${speech_card##*/card}
      return 0
    done
    [ "$speech_left" -gt 0 ] || return 1
    speech_left=$((speech_left - 1)); sleep 1
  done
}

speech_unmount() { umount "$1" 2>/dev/null || umount -l "$1" 2>/dev/null; }

# On newer Intel laptops the sound controller waits for the graphics driver, because both talk to the monitor's sound. That driver would come
# after the menu. So it is loaded now, with the stick's modules and firmware: the kernel file has neither all of its modules nor the
# sound chip's. They have to stay in reach until the card is there.
speech_card_after_gpu() {
  speech_waits= speech_gpus=
  for speech_dev in /sys/bus/pci/devices/*; do
    case $(cat "$speech_dev/class" 2>/dev/null) in
      0x0403*) [ -e "$speech_dev/driver" ] || speech_waits=yes ;;
      0x03*) speech_gpus="$speech_gpus $speech_dev" ;;
    esac
  done
  [ -n "$speech_waits" ] && [ -n "$speech_gpus" ] && [ -n "$STICK" ] || return 1
  mount -t vfat -o ro "$STICK" /dessert 2>/dev/null || return 1
  if [ "$(cfg_value LOAD_I915)" = 0 ]; then
    log "a11y: the sound card needs the graphics driver, which LOAD_I915=0 keeps out"
    speech_unmount /dessert
    return 1
  fi

  speech_modules=/lib/modules/$(uname -r) speech_from="the stick" speech_bound=
  if ! { [ -f "/dessert/dessert/modules$speech_modules/modules.dep" ] && mkdir -p "$speech_modules" &&
         mount --bind "/dessert/dessert/modules$speech_modules" "$speech_modules" 2>/dev/null; }; then
    speech_modules= speech_from="the kernel file"
  fi
  speech_firmware=/sys/module/firmware_class/parameters/path
  printf /dessert/dessert/firmware > "$speech_firmware" 2>/dev/null
  log "a11y: the sound card waits for the graphics driver, loading that now"
  speech_said=$(for speech_dev in $speech_gpus; do modprobe "$(cat "$speech_dev/modalias")" 2>&1; done)
  for speech_dev in $speech_gpus; do [ ! -e "$speech_dev/driver" ] || speech_bound=yes; done
  if [ -n "$speech_bound" ]; then
    speech_find_card 25
  else      # then no card will come either: do not wait for it
    log "a11y: no graphics driver (modules from $speech_from):" $(echo "$speech_said" | head -n 3)
  fi
  printf '' > "$speech_firmware" 2>/dev/null
  [ -z "$speech_modules" ] || speech_unmount "$speech_modules"
  speech_unmount /dessert
  [ -n "$speech_card" ]
}

# Speakers are often muted, or as good as, until an operating system says otherwise. Microphones are left alone.
speech_turn_up() {
  speech_run "$SPEECH/bin/amixer" -c "$speech_card" scontrols 2>/dev/null | cut -d "'" -f 2 | grep -vE 'Capture|Mic|Boost|Beep|Auto-Mute' |
    while read -r speech_control; do
      speech_run "$SPEECH/bin/amixer" -q -c "$speech_card" sset "$speech_control" 85% unmute < /dev/null > /dev/null 2>&1
    done
}

speech_start() {
  speech_card=
  [ -d /sys/accessibility/speakup ] || { log "a11y: no speech: the kernel has no Speakup"; return; }
  mdev -s
  if [ ! -c /dev/softsynth ] && speech_node=$(cat /sys/class/misc/softsynth/dev 2>/dev/null); then
    mknod -m 660 /dev/softsynth c "${speech_node%:*}" "${speech_node#*:}"
  fi
  [ -c /dev/softsynth ] || { log "a11y: no speech: /dev/softsynth is missing"; return; }
  grep -qx soft /sys/accessibility/speakup/synth 2>/dev/null || echo soft > /sys/accessibility/speakup/synth

  speech_find_card 3 || speech_card_after_gpu || { log "a11y: no speech: no sound card"; return; }
  mdev -s
  # "plug" fits rate and format to the card. The usual mixing of several programs needs more than there is this early.
  mkdir -p /etc /var/run
  cat > /etc/asound.conf <<EOF
pcm.!default { type plug; slave.pcm "hw:$speech_card,0" }
ctl.!default { type hw; card $speech_card }
EOF
  export ALSA_CONFIG_PATH=$SPEECH/share/alsa/alsa.conf ESPEAK_DATA_PATH=$SPEECH/share
  speech_turn_up

  # The kernel's own messages are not to be read out. stop.sh undoes this.
  if [ -f "$SPEECH/printk.sh" ]; then . "$SPEECH/printk.sh"; a11y_console_quiet "$SPEECH/printk.saved"; fi

  speech_run "$SPEECH/bin/espeakup" -V en > "$SPEECH/espeakup.log" 2>&1      # goes to the background by itself
  for speech_left in 9 8 7 6 5 4 3 2 1 0; do
    if [ -s /var/run/espeakup.pid ]; then
      : > "$SPEECH/active"      # the menu waits longer
      log "a11y: espeakup running (pid $(cat /var/run/espeakup.pid)) on sound card $speech_card ($(cat /proc/asound/card$speech_card/id))"
      return
    fi
    sleep 1
  done
  log "a11y: no speech: espeakup did not start:" $(head -c 200 "$SPEECH/espeakup.log")
}
speech_start
