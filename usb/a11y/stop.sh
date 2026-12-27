# The end of the speech that start.sh began. Part of stage0_init.sh, just before Android, which has TalkBack (ACCESSIBILITY in dessert.cfg).
if speech_pid=$(cat /var/run/espeakup.pid 2>/dev/null) && kill $speech_pid 2>/dev/null; then log "a11y: espeakup stopped"; fi
# also when nothing was ever spoken: Speakup would go on collecting the console's text for a reader that is not there
if [ -w /sys/accessibility/speakup/synth ]; then echo none > /sys/accessibility/speakup/synth; fi 2>/dev/null
# the kernel's messages again as the command line wants them
if [ -f /a11y/printk.sh ]; then . /a11y/printk.sh; a11y_console_restore /a11y/printk.saved; fi
