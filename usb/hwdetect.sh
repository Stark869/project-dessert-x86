# Finds and starts the drivers for the computer it runs on. Sourced by stage0_init.sh and again by hook.sh; dessert_hwdetect at the end
# does everything. Needs G (the volume's dessert folder) and log; with L (this start's logs) it writes hwdetect.txt there.
#
# There is no udev here, and the kernel cannot call modprobe by itself. So every device's "modalias" is read from /sys and given to
# modprobe, again and again while new drivers bring new devices (dessert_coldplug). What a driver asks the kernel for by name, or what
# needs another one first, is loaded by the functions above that. A step that fails leaves a computer with fewer drivers, never without
# a start.
#
# Folders: dessert/modules (all drivers of this kernel), dessert/firmware (the files they load).
# For tests: DESSERT_SYSFS_ROOT= instead of /sys, DESSERT_PROC_MODULES= instead of /proc/modules, and more at the functions.
DESSERT_FWPATH=/sys/module/firmware_class/parameters/path

# The kernel file has only the drivers needed to find the volume; from here on modprobe sees all of them.
dessert_modules_mount() {
  _mr=$(uname -r)
  grep -qs " /lib/modules/$_mr " /proc/mounts && return 0
  for _md in "$G/modules/lib/modules/$_mr" "$G/modules/lib/modules/$_mr+"; do
    [ -f "$_md/modules.dep" ] || continue
    mkdir -p "/lib/modules/$_mr"
    if mount --bind "$_md" "/lib/modules/$_mr"; then log "hwdetect: $(grep -c . "$_md/modules.dep") drivers in $_md"
    else log "hwdetect: $_md cannot be mounted on /lib/modules"; fi
    return 0
  done
  # Drivers are bound to the exact kernel they were built with. The only thing a user sees is that nothing works, so say why.
  log "hwdetect: no drivers for kernel $_mr on this volume, only for: $(ls "$G/modules/lib/modules" 2>/dev/null | tr '\n' ' ')- kernel and modules must be from the same build"
  return 1
}

# dessert_need WHY MODULE...: loads those that are not loaded yet.
dessert_need() {
  _nw=$1; shift
  for _nm in "$@"; do
    grep -qs "^$_nm " "${DESSERT_PROC_MODULES:-/proc/modules}" && continue
    if modprobe -q "$_nm"; then log "hwdetect: loaded $_nm ($_nw)"; else log "hwdetect: $_nm FAILED to load ($_nw)"; fi
  done
}

# iwlwifi reads its firmware and then wants a second driver for that kind of card (iwlmvm, iwlmld, iwldvm). It asks the kernel to load it,
# which cannot, so there would be no Wi-Fi. Its message in the kernel log has the name.
dessert_load_opmodes() {
  grep -qs '^iwlwifi ' "${DESSERT_PROC_MODULES:-/proc/modules}" || return 0
  dessert_need "for the Intel Wi-Fi card" $(dessert_dmesg | sed -n 's/.* op_mode \(iwl[a-z]*\).*/\1/p' | sort -u)
}

# IPU6 creates its ISYS capture pipeline on the auxiliary bus after the PCI core probes.
# Explicitly request it once the core is loaded, rather than relying on auxiliary-bus
# modalias coldplug ordering in the Android init environment.
dessert_load_ipu6_isys() {
  PROC_MODULES=${DESSERT_PROC_MODULES:-/proc/modules}
  grep -q '^intel_ipu6 ' "$PROC_MODULES" 2>/dev/null || return 0
  grep -q '^intel_ipu6_isys ' "$PROC_MODULES" 2>/dev/null && return 0
  if modprobe -q intel_ipu6_isys; then
    log "hwdetect: loaded intel_ipu6_isys (IPU6 ISYS capture pipeline)"
  else
    log "hwdetect: modprobe intel_ipu6_isys FAILED (IPU6 ISYS capture pipeline)"
  fi
}

# The same for the other drivers whose devices sit on the auxiliary bus: such a device has no "modalias" file, so the pass over /sys
# does not see it. IPU7: the camera interface of Lunar and Panther Lake. usbio and usb_ljca: USB chips that camera sensors hang on; without
# their I2C and GPIO parts the sensors do not exist.
dessert_load_camera_helpers() {
  PROC_MODULES=${DESSERT_PROC_MODULES:-/proc/modules}
  while read -r _hp _hs; do
    grep -q "^$_hp " "$PROC_MODULES" 2>/dev/null || continue
    for _hm in $_hs; do
      grep -q "^$_hm " "$PROC_MODULES" && continue
      if modprobe -q "$_hm"; then log "hwdetect: loaded $_hm (part of $_hp)"; else log "hwdetect: modprobe $_hm FAILED (part of $_hp)"; fi
    done
  done <<EOF
usbio gpio_usbio i2c_usbio
usb_ljca gpio_ljca i2c_ljca spi_ljca
intel_ipu7 intel_ipu7_isys
EOF
}

# BusyBox modprobe ignores modules.softdep. Register the PMIC child drivers before
# INT3472 probes so its MFD cells are handled in clock, regulator, GPIO order.
dessert_load_tps68470_children() {
  [ "${DESSERT_TPS_REQ:-0}" = 1 ] && return 0
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  # HP Elite x2 1012 G2 (rear OV8858): a sensor probed before the regulators exist gets dummy supplies and is never powered.
  case "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)/$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" in
    "Dell Inc./Latitude 7320 Detachable"|"HP/HP Elite x2 1012 G2") ;;
    *) return 0 ;;
  esac
  for m in clk-tps68470 tps68470-regulator gpio-tps68470; do
    if modprobe -q "$m"; then
      log "hwdetect: requested $m (INT3472 PMIC child)"
    else
      log "hwdetect: modprobe $m FAILED (INT3472 PMIC child)"
      return 1
    fi
  done
  DESSERT_TPS_REQ=1
  return 0
}

# Some SoundWire codec drivers are not autoloaded from their device modalias. Load them before coldplug
# probes the HDA/SOF controller; otherwise the machine driver can parse its topology before codec DAIs exist.
dessert_load_soundwire_codecs() {
  [ -z "$DESSERT_SDW_REQ" ] || return 0
  DESSERT_SDW_REQ=1
  # shared: serial-multi-instantiate; then Cirrus on SPI, Realtek speakers (rt13xx) and headset chips (rt7xx) on SoundWire
  if modprobe -a -q serial-multi-instantiate snd-hda-scodec-cs35l41-spi \
       snd-soc-rt1316-sdw snd-soc-rt1318-sdw snd-soc-rt1320-sdw \
       snd-soc-rt711-sdca snd-soc-rt715-sdca snd-soc-rt721-sdca 2>/dev/null; then
    log "hwdetect: SoundWire codec modules requested ($1)"
  else
    log "hwdetect: SoundWire codec module request failed ($1)"
  fi
  # TI speakers (HP OmniBook Ultra 14). A line of its own: kernels before #129 do not have it.
  if modprobe -q snd-soc-tas2783-sdw 2>/dev/null; then log "hwdetect: SoundWire: TI speaker driver loaded"; fi
  # Cirrus: the CS42L43 is a sound chip with a pin and an SPI controller of its own, which take a driver each. The CS35L56 amplifiers are behind
  # that SPI controller or on SoundWire. Without these chips the drivers do nothing.
  _cirrus="cs42l43-sdw pinctrl-cs42l43 spi-cs42l43 snd-soc-cs42l43 snd-soc-cs35l56-spi snd-soc-cs35l56-sdw"
  if modprobe -a -q $_cirrus 2>/dev/null; then log "hwdetect: SoundWire: Cirrus drivers loaded ($_cirrus)"; fi
}

# Latitude 7320 Detachable: intel_hid (INTC1051; there is no INT33D6 for intel_vbtn) is the only SW_TABLET_MODE source.
# In auto mode it creates its switch only for chassis types 31/32 and only after the first 0xCC/0xCD notify, which
# boots 8-10 (2026-11-18) never logged ("switch event received"), so Android never reached tablet state.
# enable_sw_tablet_mode=2 reads VGBS at probe, so Android sees the initial state too. The parameter is read-only (0444):
# it must be in modprobe.d before coldplug loads intel_hid. TABLET_SWITCH=0 (dessert.cfg) keeps the kernel's auto mode,
# TABLET_SWITCH=1 selects at-first-event; MODOPTS="intel_hid.enable_sw_tablet_mode=N" wins over both.
# Prints the modprobe.d line (if any).
dessert_tablet_switch_opts() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)" = "Dell Inc." ] || return 0
  [ "$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] || return 0
  case " $MODOPTS " in
    *" intel_hid.enable_sw_tablet_mode="*)
      log "hwdetect: intel_hid tablet switch from MODOPTS" >&2
      return 0 ;;
  esac
  case "${TABLET_SWITCH:-2}" in
    0) log "hwdetect: TABLET_SWITCH=0: intel_hid tablet switch left in auto mode" >&2; return 0 ;;
    1|2) ;;
    *) log "hwdetect: TABLET_SWITCH=$TABLET_SWITCH unknown, using 2" >&2; TABLET_SWITCH=2 ;;
  esac
  echo "options intel_hid enable_sw_tablet_mode=${TABLET_SWITCH:-2}"
  log "hwdetect: intel_hid enable_sw_tablet_mode=${TABLET_SWITCH:-2} (Latitude 7320 Detachable, chassis_type $(cat "$sys/class/dmi/id/chassis_type" 2>/dev/null))" >&2
}

# Latitude 7320 Detachable side buttons: the firmware can send them to Intel HID (\_SB.HIDD) as 5-button-array notifies
# (power 0xCE/0xCF, and per the DSDT 0xC6/0xC7; NEVT/BTNV, HANDOFF.md 2026-12-02). intel_hid only makes its "Intel HID 5
# button array" input when HEBC reports the array or the DMI is in its own list; neither here, so the notifies were dropped
# silently. On the laptop (update 47) only the power button arrives there; volume comes as i8042 keys (dessert_volkeys_load). enable_5_button_array=1 forces the array (intel_hid then also enables the firmware's buttons with BTNE, as
# Windows' Intel HID Event Filter does). On the 7320 off unless BUTTON_ARRAY=1 (dessert.cfg): the array's keymap reports 0xCE as an instant
# press+release and ignores 0xCF, so Android never sees the power button held (no long press, 2026-12-03); without the array
# intel_hid's "Intel HID events" input reports 0xCE down and 0xCF up at their real times. Read-only parameter: in modprobe.d
# before coldplug. A MODOPTS "intel_hid.enable_5_button_array=" wins. Prints the modprobe.d line (if any).
dessert_button_array_opts() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  _ba_model="$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null) / $(cat "$sys/class/dmi/id/product_name" 2>/dev/null)"
  # Default per model: 7320 off (power through the array loses its long press), HP Elite x2 1012 G2 on (Discord report
  # 2026-12-17: side volume buttons dead; Intel HID present without the array, the 7320's pattern; its power button is an ACPI
  # PNP0C0C button, not the array). BUTTON_ARRAY=1/0 in dessert.cfg forces either way on these models.
  case "$_ba_model" in
    "Dell Inc. / Latitude 7320 Detachable") _ba_def=0 ;;
    "HP / HP Elite x2 1012 G2") _ba_def=1 ;;
    *) return 0 ;;
  esac
  case " $MODOPTS " in *" intel_hid.enable_5_button_array="*) log "hwdetect: intel_hid button array from MODOPTS" >&2; return 0 ;; esac
  [ "${BUTTON_ARRAY:-$_ba_def}" = 1 ] || { log "hwdetect: intel_hid button array left to the firmware ($_ba_model; BUTTON_ARRAY=1 forces it)" >&2; return 0; }
  echo "options intel_hid enable_5_button_array=1"
  log "hwdetect: intel_hid enable_5_button_array=1 ($_ba_model side buttons)" >&2
}

# Latitude 7320 Detachable volume buttons: the EC sends them as i8042 scan codes on "AT Translated Set 2 keyboard", the
# keyboard cover's device, and Google's DesktopInputDeviceController (desktop-services.jar) disables that internal full
# keyboard in the TABLET device state ("Disable device: 0, on state 3", then InputReader "Ignoring disabled device";
# HANDOFF.md 2026-12-02). dessert/kmod/dessert-volkeys.ko (kernel/dessert_volkeys) moves volume up/down/mute off that device to
# "Project Dessert x86 volume buttons", which has no letter keys, so Android leaves it enabled. VOLUME_KEYS=0 (dessert.cfg) = not loaded.
dessert_volkeys_load() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)" = "Dell Inc." ] || return 0
  [ "$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] || return 0
  [ "${VOLUME_KEYS:-1}" = 0 ] && { log "hwdetect: VOLUME_KEYS=0: volume buttons stay on the i8042 keyboard"; return 0; }
  [ -f "$G/kmod/dessert-volkeys.ko" ] || { log "hwdetect: dessert-volkeys.ko missing, volume buttons stay on the i8042 keyboard"; return 0; }
  grep -q '^dessert_volkeys ' /proc/modules 2>/dev/null && return 0
  if ${DESSERT_INSMOD:-insmod} "$G/kmod/dessert-volkeys.ko" 2>/dev/null; then
    log "hwdetect: dessert-volkeys loaded (Latitude 7320 volume buttons on their own input device)"
  else
    log "hwdetect: dessert-volkeys load FAILED: $(dmesg 2>/dev/null | grep -i 'volkeys' | tail -1)"
  fi
}

# HP Elite x2 1012 G2 flashlight (tested by tools/test_torch.sh; kernel/dessert_torch, HANDOFF.md 2026-12-21): the rear camera's flash LED
# is on the WLED driver of its TPS68470, which Linux has no driver for. dessert-torch.ko drives it as HP's Windows driver does (torch
# only, up to 195 mA) as LED "white:torch"; the Updater app's Flashlight tile in Quick Settings writes its brightness, so the file
# is made writable for apps. Needs the PMIC bound by int3472-tps68470 (hwdetect pass above).
dessert_torch_load() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)" = "HP" ] || return 0
  [ "$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" = "HP Elite x2 1012 G2" ] || return 0
  [ -f "$G/kmod/dessert-torch.ko" ] || { log "hwdetect: dessert-torch.ko missing, no flashlight"; return 0; }
  if ! grep -q '^dessert_torch ' /proc/modules 2>/dev/null; then
    if ${DESSERT_INSMOD:-insmod} "$G/kmod/dessert-torch.ko" 2>/dev/null; then
      log "hwdetect: dessert-torch loaded (rear camera flash LED as white:torch)"
    else
      log "hwdetect: dessert-torch load FAILED: $(dmesg 2>/dev/null | grep -i 'dessert-torch' | tail -1)"
      return 0
    fi
  fi
  chmod 0666 "$sys/class/leds/white:torch/brightness" 2>/dev/null || log "hwdetect: white:torch brightness not found"
}

# Lid guard (tested by tools/test_lid_guard.sh; kernel/dessert_lid_guard, from OpenBook): on resume from s2idle the ACPI power
# button reports KEY_WAKEUP whatever woke the laptop (EC, USB, a timer), and Android lights the panel with the lid shut ("screen
# on in the bag"). dessert-lid-guard.ko drops that KEY_WAKEUP while a lid switch reports closed (or was closed at suspend);
# opening the lid still wakes Android through SW_LID. LID_GUARD=auto (default): loaded on machines with an ACPI lid switch except
# tablets and detachables (DMI chassis_type 30, 32: a folded keyboard cover can read as a closed lid, and the power button must
# still wake the screen); 1 = also there; 0 = never. LID_RECHECK=1 also re-reads _LID after resume and reports a lid that
# claims open but whose _LID says closed (off by default: some firmwares' _LID is wrong, see button.lid_init_state).
dessert_lid_guard_load() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  case "${LID_GUARD:-auto}" in
    0) log "hwdetect: lid guard off (LID_GUARD=0)"; return 0 ;;
    1) ;;
    *) case "$(cat "$sys/class/dmi/id/chassis_type" 2>/dev/null)" in
         30|32) log "hwdetect: lid guard not loaded (tablet/detachable chassis; LID_GUARD=1 loads it)"; return 0 ;;
       esac ;;
  esac
  grep -q 'Phys=PNP0C0D/' "${DESSERT_INPUT_DEVICES:-/proc/bus/input/devices}" 2>/dev/null || return 0
  [ -f "$G/kmod/dessert-lid-guard.ko" ] || { log "hwdetect: dessert-lid-guard.ko missing, lid guard not loaded"; return 0; }
  grep -q '^dessert_lid_guard ' /proc/modules 2>/dev/null && return 0
  _lg_arg=
  [ "${LID_RECHECK:-0}" = 1 ] && _lg_arg=recheck_lid=1
  if ${DESSERT_INSMOD:-insmod} "$G/kmod/dessert-lid-guard.ko" $_lg_arg 2>/dev/null; then
    log "hwdetect: dessert-lid-guard loaded (no screen wake with the lid closed${_lg_arg:+; _LID re-check on})"
  else
    log "hwdetect: dessert-lid-guard load FAILED: $(dmesg 2>/dev/null | grep -i 'lid_guard' | tail -1)"
  fi
}

# Alt+Shift or Ctrl+Shift as the key that switches the keyboard layout (LAYOUT_KEYS in dessert.cfg; kernel/dessert_layoutkey, tested by
# tools/test_buttons.sh and kernel/isa_emu_test/run_layoutkey_qemu.py). Not loaded unless asked for.
dessert_layoutkey_load() {
  case "${LAYOUT_KEYS:-0}" in alt|ctrl) ;; *) return 0 ;; esac
  [ -f "$G/kmod/dessert-layoutkey.ko" ] || { log "hwdetect: dessert-layoutkey.ko missing, LAYOUT_KEYS=$LAYOUT_KEYS does nothing"; return 0; }
  grep -q '^dessert_layoutkey ' /proc/modules 2>/dev/null && return 0
  if ${DESSERT_INSMOD:-insmod} "$G/kmod/dessert-layoutkey.ko" chord=$LAYOUT_KEYS 2>/dev/null; then
    log "hwdetect: dessert-layoutkey loaded ($LAYOUT_KEYS+shift switches the keyboard layout)"
  else
    log "hwdetect: dessert-layoutkey load FAILED: $(dmesg 2>/dev/null | grep -i 'layoutkey' | tail -1)"
  fi
}

# --- wwan load (tested by tools/test_wwan.sh) ---
# Built-in LTE/GPS modems: the kernel has no modem drivers, so dessert/kmod/wwan carries the kernel's own cdc-wdm, qmi_wwan,
# cdc_mbim, usbserial, usb_wwan, option, qcserial (kernel/dessert_wwan/build.sh, built for this kernel). Loaded only where a known
# modem is plugged in: Dell DW5821e (413c:81d7, Qualcomm X20; Latitude 7320 and other Latitudes). WWAN in dessert.cfg:
#   auto (default) known modems only     1  load them anyway (another modem)     0  never (USB and PCIe)
# After loading, the modem has /dev/cdc-wdmN (QMI or MBIM control) and /dev/ttyUSB* (AT, NMEA); hook.sh dessert_gps_select runs the
# GPS service on top (DESSERT_WWAN_MODEM). Logs one line with what appeared.
# PCIe modems (M.2 cards on Core Ultra and other recent laptops) have drivers in the kernel itself: iosm (Intel 7560 /
# Fibocom L860), mtk_t7xx (MediaTek T700 / Fibocom FM350) and mhi_pci_generic (Qualcomm-based Quectel, Foxconn, Sierra ...).
# They create the kernel's wwan class (/dev/wwan0mbim0, wwan0at0 ...), which pc-modemd already finds. A PCI device counts as a
# modem when one of those drivers claims its modalias in modules.alias (no list of IDs to keep here); the driver is loaded
# (plus the MHI WWAN client drivers) and DESSERT_WWAN_MODEM names it, so hook.sh starts the GPS service for it too. The
# modem's firmware may need seconds before its wwan devices appear: pc-modemd keeps looking.
dessert_wwan_pci() {
  _pa=${DESSERT_MODALIAS:-/lib/modules/$(uname -r)/modules.alias}
  [ -f "$_pa" ] || return 0
  _pal=$(awk '$1 == "alias" && $2 ~ /^pci:/ && ($3 == "iosm" || $3 == "mtk_t7xx" || $3 == "mhi_pci_generic") { print $2, $3 }' "$_pa" 2>/dev/null)
  [ -n "$_pal" ] || return 0
  _pf=
  for _pd in "$sys"/bus/pci/devices/*; do
    [ -f "$_pd/modalias" ] || continue
    _pm=$(cat "$_pd/modalias" 2>/dev/null)
    while read -r _pp _pdrv; do
      # modules.alias patterns are shell globs (pci:v00008086d00007560sv*sd*bc*sc*i*)
      case "$_pm" in $_pp)
        _pid=$(sed 's/^0x//' "$_pd/vendor" 2>/dev/null):$(sed 's/^0x//' "$_pd/device" 2>/dev/null)
        _pf="${_pf:+$_pf, }${_pd##*/} $_pid ($_pdrv)"
        ${DESSERT_MODPROBE:-modprobe} "$_pdrv" 2>/dev/null || _pf="$_pf FAILED to load"
        [ "$_pdrv" = mhi_pci_generic ] && { ${DESSERT_MODPROBE:-modprobe} mhi_wwan_ctrl 2>/dev/null; ${DESSERT_MODPROBE:-modprobe} mhi_wwan_mbim 2>/dev/null; }
        break ;;
      esac
    done <<EOF
$_pal
EOF
  done
  [ -n "$_pf" ] || return 0
  case "$_pf" in *FAILED*) ;; *) DESSERT_WWAN_MODEM="PCIe $_pf" ;; esac
  log "hwdetect: wwan: PCIe modem $_pf; wwan devices now: $(ls "$sys"/class/wwan 2>/dev/null | tr '\n' ' ')(the modem may add more as its firmware starts)"
}
dessert_wwan_load() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}; _ww=${WWAN:-auto}; _wf=
  [ "$_ww" = 0 ] && return 0
  dessert_wwan_pci
  for _wd in "$sys"/bus/usb/devices/*; do
    [ -f "$_wd/idVendor" ] || continue
    case "$(cat "$_wd/idVendor" 2>/dev/null):$(cat "$_wd/idProduct" 2>/dev/null)" in 413c:81d7) _wf="${_wf:+$_wf }413c:81d7" ;; esac
  done
  [ -n "$_wf" ] || [ "$_ww" = 1 ] || return 0
  _wk=$G/kmod/wwan
  [ -d "$_wk" ] || { log "hwdetect: wwan: modem ${_wf:-(WWAN=1)} but $_wk missing"; return 0; }
  for _wm in usbnet cdc_ether cdc_ncm; do grep -q "^$_wm " /proc/modules 2>/dev/null || ${DESSERT_MODPROBE:-modprobe} "$_wm" 2>/dev/null; done
  _wok=; _wbad=
  for _wm in cdc-wdm usbserial usb_wwan option qcserial qmi_wwan cdc_mbim; do
    grep -q "^$(echo "$_wm" | tr - _) " /proc/modules 2>/dev/null && { _wok="$_wok $_wm"; continue; }
    if ${DESSERT_INSMOD:-insmod} "$_wk/$_wm.ko" 2>/dev/null; then _wok="$_wok $_wm"; else _wbad="$_wbad $_wm"; fi
  done
  sleep 1
  # hook.sh dessert_gps_select starts the GPS service only for a modem whose drivers loaded.
  case " $_wok " in *" option "*|*" qmi_wwan "*|*" cdc_mbim "*) DESSERT_WWAN_MODEM="${DESSERT_WWAN_MODEM:+$DESSERT_WWAN_MODEM, }${_wf:-WWAN=1}" ;; esac
  log "hwdetect: wwan: modem ${_wf:-(WWAN=1)}: loaded${_wok:- none}${_wbad:+, FAILED$_wbad}; $(ls /dev/cdc-wdm* /dev/ttyUSB* 2>/dev/null | tr '\n' ' ')"
}
# --- end wwan load ---

# Button key log for logs/boot-N/keys.txt (dessert.rc service dessert_keylog): what the power, volume and other hardware buttons send.
# Logs every event of the button devices (Intel HID, Dell WMI hotkeys, ACPI power/sleep buttons, gpio-keys: none of them carries
# typed text) and, from any other device, only KEY_POWER / KEY_VOLUMEUP / KEY_VOLUMEDOWN / KEY_MUTE. Never other keys.
# $1 = output file, $2 = most event lines kept (default 600).
dessert_keylog() {
  _kl_out=$1; _kl_max=${2:-600}; _kl_nodes=
  {
    echo "button key log $(date '+%F %T %z' 2>/dev/null); devices:"
    for _kl_e in ${DESSERT_SYSFS_ROOT:-/sys}/class/input/event*; do
      _kl_n=$(cat "$_kl_e/device/name" 2>/dev/null)
      echo "/dev/input/${_kl_e##*/} $_kl_n"
      case "$_kl_n" in *"Intel HID"*|*"WMI hotkeys"|"Power Button"|"Sleep Button"|*gpio-keys*|*[Bb]utton*) _kl_nodes="$_kl_nodes /dev/input/${_kl_e##*/}:" ;; esac
    done
    echo "button devices (all events logged):${_kl_nodes:- none}"
    echo "== events"
  } > "$_kl_out"
  _kl_awk=awk; [ -x /postinstall/busybox ] && _kl_awk="/postinstall/busybox awk"
  ${DESSERT_GETEVENT:-getevent} -lt 2>/dev/null | $_kl_awk -v max="$_kl_max" -v nodes="$_kl_nodes " '
    / SYN_REPORT / { next }
    {
      dev = ""; if (match($0, /\/dev\/input\/event[0-9]+:/)) dev = substr($0, RSTART, RLENGTH)
      if (!(dev != "" && index(nodes, " " dev " ")) && $0 !~ /KEY_(POWER|VOLUMEUP|VOLUMEDOWN|MUTE)( |$)/) next
      print; fflush()
      if (++n >= max) { print "(stopped after " max " lines)"; exit }
    }' >> "$_kl_out"
}

# Pen log, logs/boot-N/pen.txt (dessert_penlog): the pen devices' axis ranges, then one line per stroke (pen or eraser near
# the screen until it leaves): hover or touch, taps, time, highest pressure, tilt and position ranges, side buttons.
# No pen device: one line and nothing else. Stops after $2 strokes (300).
dessert_penlog() {
  _pl_out=$1; _pl_max=${2:-300}; _pl_nodes=
  for _pl_e in ${DESSERT_SYSFS_ROOT:-/sys}/class/input/event*; do
    case "$(cat "$_pl_e/device/name" 2>/dev/null)" in *" Pen"|*[Ss]tylus*) _pl_nodes="$_pl_nodes /dev/input/${_pl_e##*/}" ;; esac
  done
  if [ -z "$_pl_nodes" ]; then echo "pen log $(date '+%F %T %z' 2>/dev/null): no pen device" > "$_pl_out"; return 0; fi
  {
    echo "pen log $(date '+%F %T %z' 2>/dev/null); pen devices:$_pl_nodes"
    for _pl_d in $_pl_nodes; do echo "== $_pl_d $(cat "${DESSERT_SYSFS_ROOT:-/sys}/class/input/${_pl_d##*/}/device/name" 2>/dev/null)"; ${DESSERT_GETEVENT:-getevent} -lp "$_pl_d" 2>&1; done
    echo "== strokes (time device tool kind taps seconds pressure tilt position buttons)"
  } > "$_pl_out"
  _pl_awk=awk; [ -x /postinstall/busybox ] && _pl_awk="/postinstall/busybox awk"
  ${DESSERT_GETEVENT:-getevent} -lt 2>/dev/null | $_pl_awk -v max="$_pl_max" -v nodes="$_pl_nodes " '
    function hex(h,   v, i, c) { v = 0; h = tolower(h); for (i = 1; i <= length(h); i++) { c = index("0123456789abcdef", substr(h, i, 1)); if (!c) return v; v = v * 16 + c - 1 }
      return (length(h) == 8 && v >= 2147483648) ? v - 4294967296 : v }
    function rng(k, v) { if (!((d, k "lo") in st) || v < st[d, k "lo"]) st[d, k "lo"] = v; if (!((d, k "hi") in st) || v > st[d, k "hi"]) st[d, k "hi"] = v }
    function r(k) { return ((d, k "lo") in st) ? st[d, k "lo"] ".." st[d, k "hi"] : "-" }
    function done(   b) { b = st[d, "b"]; sub(/^,/, "", b)
      printf "%s %s %s %s taps=%d %.2fs pressure=%s tilt=%s/%s x=%s y=%s buttons=%s\n", st[d, "t0"], d, st[d, "tool"], st[d, "taps"] ? "touch" : "hover",
        st[d, "taps"], st[d, "t"] - st[d, "t0s"], ((d, "p") in st) ? st[d, "p"] : "-", r("tx"), r("ty"), r("x"), r("y"), b == "" ? "-" : b
      fflush(); for (k in st) { split(k, kk, SUBSEP); if (kk[1] == d) delete st[k] }; on[d] = 0
      if (++n >= max) { print "(stopped after " max " strokes)"; exit } }
    {
      if (!match($0, /\/dev\/input\/event[0-9]+:/)) next
      d = substr($0, RSTART, RLENGTH - 1); if (!index(nodes, " " d " ")) next
      ts = $0; sub(/^\[ */, "", ts); sub(/\].*/, "", ts); ty = $(NF - 1); v = $NF
      if (on[d]) st[d, "t"] = ts
      if ((ty == "BTN_TOOL_PEN" || ty == "BTN_TOOL_RUBBER") && v == "DOWN") { if (on[d]) done(); on[d] = 1; st[d, "tool"] = ty == "BTN_TOOL_PEN" ? "pen" : "eraser"
        st[d, "t0"] = "[" ts "]"; st[d, "t0s"] = ts; st[d, "t"] = ts; st[d, "taps"] = 0; st[d, "b"] = ""; next }
      if (!on[d]) next
      if ((ty == "BTN_TOOL_PEN" || ty == "BTN_TOOL_RUBBER") && v == "UP") { done(); next }
      if (ty == "BTN_TOUCH" && v == "DOWN") st[d, "taps"]++
      else if ((ty == "BTN_STYLUS" || ty == "BTN_STYLUS2" || ty == "BTN_STYLUS3") && v == "DOWN") { bn = tolower(substr(ty, 5)); if (index(st[d, "b"] ",", "," bn ",") == 0) st[d, "b"] = st[d, "b"] "," bn }
      else if (ty == "ABS_PRESSURE") { p = hex(v); if (!((d, "p") in st) || p > st[d, "p"]) st[d, "p"] = p }
      else if (ty == "ABS_TILT_X") rng("tx", hex(v)); else if (ty == "ABS_TILT_Y") rng("ty", hex(v))
      else if (ty == "ABS_X") rng("x", hex(v)); else if (ty == "ABS_Y") rng("y", hex(v))
    }' >> "$_pl_out"
}

# Latitude 7320 Detachable: the BIOS enables SoundWire link 2 and declares an RT1308 amp there that is not fitted (Windows
# enumerates only RT711 link 0, RT1316 link 1, RT714 link 3; the mono topology does not use link 2). Started empty, link 2 logs
# "Bus clash for control word" x11 and, 3 s later, "Clock stop failed -110" before the driver powers it down anyway.
# sdw_link_skip_mask (Dessert soundwire_intel parameter, kernel/isa_emu_patch/sdw_link_skip.py) leaves it off from the start; the
# link stays in the link mask, so the same machine driver and topology are selected. A soundwire-intel.ko without the parameter
# ignores it ("unknown parameter"). MODOPTS="soundwire_intel.sdw_link_skip_mask=0" restores the upstream behaviour.
# Prints the modprobe.d line (if any).
dessert_sdw_link_opts() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)" = "Dell Inc." ] || return 0
  [ "$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" = "Latitude 7320 Detachable" ] || return 0
  case " $MODOPTS " in
    *" soundwire_intel.sdw_link_skip_mask="*|*" soundwire-intel.sdw_link_skip_mask="*)
      log "hwdetect: SoundWire link skip mask from MODOPTS" >&2
      return 0 ;;
  esac
  echo "options soundwire_intel sdw_link_skip_mask=4"
  log "hwdetect: soundwire_intel sdw_link_skip_mask=4 (Latitude 7320 Detachable: link 2 has no codec)" >&2
}

# Synaptics touchpads that are on PS/2 and on SMBus: the PS/2 driver gives them to the SMBus one (rmi_smbus) as soon as i2c_i801 is there, which
# coldplug loads. On the ThinkPad X1 Extreme Gen 2 that driver crashes the kernel, and the screen stays black (2026-12-09). The PS/2 driver is
# built in, so its setting has to be written to sysfs, and before coldplug. MODOPTS="psmouse.synaptics_intertouch=N" does it on any laptop.
dessert_synaptics_intertouch() {
  _touch=$(printf '%s\n' $MODOPTS | sed -n 's/^psmouse\.synaptics_intertouch=//p' | tail -n 1)
  _touch_dmi=$(cat "${DESSERT_SYSFS_ROOT:-/sys}"/class/dmi/id/sys_vendor "${DESSERT_SYSFS_ROOT:-/sys}"/class/dmi/id/product_version 2>/dev/null | tr '\n' /)
  if [ -z "$_touch" ] && [ "$_touch_dmi" = "LENOVO/ThinkPad X1 Extreme 2nd/" ]; then _touch=0; fi
  [ -n "$_touch" ] || return 0
  # "[ -f": in a folder that is there, "echo >" would make the file
  _touch_file=${DESSERT_SYSFS_ROOT:-/sys}/module/psmouse/parameters/synaptics_intertouch
  if [ -f "$_touch_file" ] && echo "$_touch" > "$_touch_file"; then log "hwdetect: touchpad: synaptics_intertouch=$_touch"
  else log "hwdetect: touchpad: synaptics_intertouch=$_touch was not accepted"; fi 2>/dev/null
}

# Arrow Lake-H graphics (Core Ultra 200H, 8086:7d51): on i915 Google's Vulkan driver crashes, on xe it works with the minigbm that hook.sh
# binds there (dessert_arl_gralloc; gbOS86 issue 174, LG Gram Pro 16). PSR and FBC off as in that report. ARL_XE=0 in
# dessert.cfg, or an own xe/i915 force_probe in MODOPTS, leaves the drivers alone. Prints the modprobe.d lines (if any).
dessert_arl_opts() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "${ARL_XE:-1}" = 0 ] && return 0
  case " $MODOPTS " in *" xe.force_probe="*|*" i915.force_probe="*) return 0 ;; esac
  for _ad in "$sys"/bus/pci/devices/*; do
    case "$(cat "$_ad/class" 2>/dev/null)" in 0x03*) ;; *) continue ;; esac
    [ "$(cat "$_ad/vendor" 2>/dev/null):$(cat "$_ad/device" 2>/dev/null)" = 0x8086:0x7d51 ] || continue
    echo "options xe force_probe=7d51 enable_psr=0 enable_fbc=0"
    echo "options i915 force_probe=!7d51"
    log "hwdetect: Arrow Lake-H graphics (8086:7d51): xe instead of i915" >&2
    return 0
  done
}

# HP Elite x2 1012 G2: CAMERA_REAR=0 (dessert.cfg) keeps the rear OV8858 unpowered and out of the camera graph, as before its support
# (kernel/hp1012_rear_camera.py). Prints the modprobe.d lines (if any).
dessert_hp1012_rear_opts() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  [ "${CAMERA_REAR:-1}" = 0 ] || return 0
  [ "$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)" = "HP" ] || return 0
  [ "$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)" = "HP Elite x2 1012 G2" ] || return 0
  echo "options ipu_bridge rear=0"
  echo "options intel_skl_int3472_tps68470 rear=0"
  log "hwdetect: rear camera switched off (CAMERA_REAR=0)" >&2
}

# Computers that need an option for a driver, by the names in their firmware. MODOPTS comes later and wins.
dessert_model_opts() {
  _mdir=${DESSERT_SYSFS_ROOT:-/sys}/class/dmi/id
  case "$(cat "$_mdir/sys_vendor" 2>/dev/null)/$(cat "$_mdir/board_name" 2>/dev/null)" in
    Google/*)
      # Pixel Slate: loading Hammer resets the machine. The generic HID drivers handle the cover.
      [ "$(cat "$_mdir/product_name" 2>/dev/null)" = Nocturne ] || return 0
      echo "blacklist hid_google_hammer"
      # AVS drives the MAX98373 speakers. The Skylake firmware predates the driver's version check.
      echo "options snd_intel_dspcfg dsp_driver=4"
      echo "options snd_soc_avs ignore_fw_version=1 obsolete_card_names=1" ;;
    # Aspire E5-475G (its product name is empty): black after opening the lid. Its owner needs both; with enable_dc=-1 it came back.
    Acer/AntMan_SK) echo "options i915 enable_dc=0 enable_psr=0" ;;
    # OmniBook Ultra 14 (Panther Lake): stops while starting with the screen's Panel Replay on; tried with all three off
    HP/8EB4) echo "options xe enable_psr=0 enable_panel_replay=0 enable_fbc=0" ;;
    # RTL8822CE Wi-Fi: seconds after a sleep the chip no longer left its deep power saving and answered nothing (report b9f49d98)
    "TECNO Mobile Limited/MEGABOOK K16SDA") echo "options rtw88_core disable_lps_deep=1" ;;
    *) return 0 ;;
  esac
  log "hwdetect: driver options for this model" >&2
}

# Options for drivers: what this computer is known to need, LOAD_I915=0, and MODOPTS from dessert.cfg, which has the kernel command line's
# spelling ("xe.enable_psr=0 snd_hda_intel.model=generic blacklist=nouveau"). modprobe adds them when anything loads that driver. MODOPTS
# comes last: of two values for the same option the driver takes the later one. DESSERT_MODPROBE_D= is for tests.
dessert_modopts() {
  _mod=${DESSERT_MODPROBE_D:-/etc/modprobe.d}
  mkdir -p "$_mod"
  {
    dessert_tablet_switch_opts
    dessert_button_array_opts
    dessert_sdw_link_opts
    dessert_hp1012_rear_opts
    dessert_arl_opts
    dessert_model_opts
    # WWAN=0: the search for drivers finds those of modems on PCIe without dessert_wwan_load (R3g1nald_C0pp3r, ThinkPad X13 Yoga Gen 2:
    # the modem kept the laptop from sleeping although WWAN was 0). MODOPTS cannot undo a blacklist.
    [ "${WWAN:-auto}" != 0 ] || printf 'blacklist %s\n' mhi_pci_generic iosm mtk_t7xx
    [ "${LOAD_I915:-auto}" = 0 ] && echo "blacklist i915"
    [ -n "${XE_PARAMS:-}" ] && echo "options xe $XE_PARAMS"      # the setting's name in old dessert.cfg files
    for _mo in ${MODOPTS:-}; do
      case $_mo in
        blacklist=?*) echo "blacklist ${_mo#*=}" ;;
        [!.=]*.?*=*) case ${_mo%%.*} in *=*) ;; *) echo "options ${_mo%%.*} ${_mo#*.}" ;; esac ;;
      esac
    done
  } > "$_mod/dessert.conf"
  [ -s "$_mod/dessert.conf" ] && log "hwdetect: driver options: $(tr '\n' ';' < "$_mod/dessert.conf")"
  return 0
}

# Module names whose "alias dmi*" pattern matches this machine's DMI modalias. Busybox modprobe cuts both the
# modalias and the alias pattern at the first ".", so "dmi:bvnDellInc.:..." never matched and DMI-only drivers
# (dell-laptop, dell-pc, samsung-laptop) never loaded (Latitude 7320, boot 47). Matched here as a glob instead.
dessert_dmi_modules() {
  _dmi=$(cat ${DESSERT_SYSFS_ROOT:-/sys}/class/dmi/id/modalias 2>/dev/null)
  [ -n "$_dmi" ] || return 0
  awk -v s="$_dmi" '
    $1 == "alias" && substr($2, 1, 3) == "dmi" {
      p = ""
      for (i = 1; i <= length($2); i++) {
        c = substr($2, i, 1)
        if (c == "*") p = p ".*"; else if (c ~ /[A-Za-z0-9:_ -]/) p = p c; else p = p "[" c "]"
      }
      if (s ~ ("^" p "$")) print $3
    }' ${DESSERT_MODALIAS:-/lib/modules/$(uname -r)/modules.alias} 2>/dev/null | sort -u | dessert_dmi_skip
}

# Kernel #80 added dell-smm-hwmon (fan speeds and temperatures through Dell's SMM BIOS calls), whose DMI aliases match every
# Latitude. The Latitude 7320 Detachable has no fan and ran fine without it: keep it off there, so #80 changes nothing on it.
dessert_dmi_skip() {
  if [ "$(cat ${DESSERT_SYSFS_ROOT:-/sys}/class/dmi/id/product_name 2>/dev/null)" = "Latitude 7320 Detachable" ]; then
    grep -v -x -e dell_smm_hwmon -e dell-smm-hwmon
  else
    cat
  fi
}

# --- long modaliases (tested by tools/test_power.sh) ---
# A device or processor tells what it is in a "modalias", and modules.alias says which module wants which. Busybox's modprobe compares only
# the first 55 characters. A processor's name has about 900, with its abilities as numbers at the end, so the module for its temperature
# (x86_pkg_temp_thermal wants number 01C6) was never found. Here the shell compares the whole name.
# stdin: names, one per line; prints the modules for the long ones and for those with a dot. The PC's own name (dmi) has dessert_dmi_modules.
# MODALIASES_FILE is set by the test only.
dessert_long_modaliases() (
  names=$(awk '!/^dmi:/ && (length > 55 || /[.]/)'); [ -n "$names" ] || return 0
  kinds=$(echo "$names" | cut -d: -f1 | sort -u | tr '\n' '|')
  IFS='
'; set -f
  grep -E "^alias (${kinds%|})" "${MODALIASES_FILE:-${DESSERT_MODALIAS:-/lib/modules/$(uname -r)/modules.alias}}" 2>/dev/null \
    | while IFS=' ' read -r _ wanted module; do
        for name in $names; do case $name in $wanted) echo "$module"; break;; esac; done
      done | sort -u
)
# --- end long modaliases ---

# One coldplug pass: all modaliases, de-duplicated, to a single modprobe (it reads modules.alias once), then the modules only a
# match on the whole of a long modalias finds, by name (-b: the MODOPTS blacklist still applies).
dessert_coldplug_pass() {
  dessert_load_tps68470_children || return 1
  # A SoundWire device has the file modalias only once it has a driver. Before that the name is in its uevent.
  _cp_ma=$({
    find /sys/devices -name modalias 2>/dev/null | xargs cat
    sed -n 's/^MODALIAS=//p' /sys/bus/soundwire/devices/*/uevent
  } 2>/dev/null | sort -u)
  { echo "$_cp_ma" | grep -v '^dmi:'; dessert_dmi_modules; } \
    | sort -u | xargs modprobe -a -q 2>/dev/null
  DESSERT_LONG_MODS=$(echo "$_cp_ma" | dessert_long_modaliases)
  if [ -n "$DESSERT_LONG_MODS" ]; then modprobe -a -q -b $DESSERT_LONG_MODS 2>/dev/null; fi
  dessert_load_ipu6_isys
  dessert_load_camera_helpers
}

# After a pass that loaded drivers: wait until their new devices stop appearing (the modalias count is unchanged for two 0.2 s
# polls), at most 1 s. Was a fixed 1 s per pass (~3 s of the Latitude 7320's 4 passes); a device that shows up later is still
# caught by the next pass and by dessert_wait_devices.
dessert_settle_devices() {
  _sd_last=$(find ${DESSERT_SYSFS_DEVICES:-/sys/devices} -name modalias 2>/dev/null | wc -l); _sd_same=0; _sd_t=0
  while [ $_sd_t -lt ${DESSERT_SETTLE_POLLS:-5} ]; do
    sleep ${DESSERT_SETTLE_STEP:-0.2}; _sd_t=$((_sd_t+1))
    _sd_n=$(find ${DESSERT_SYSFS_DEVICES:-/sys/devices} -name modalias 2>/dev/null | wc -l)
    if [ "$_sd_n" = "$_sd_last" ]; then _sd_same=$((_sd_same+1)); [ $_sd_same -ge 2 ] && return 0; else _sd_same=0; _sd_last=$_sd_n; fi
  done
}

# Drivers that others need before they start. On Linux udev, the "softdep" lines of a module or a request of the kernel bring them; busybox
# modprobe ignores the lines and this kernel cannot ask.
#   Realtek network cards (r8169)       realtek, or the card ends with error -49 and "no dedicated PHY driver" (issue 61, OptiPlex 3020)
#   Qualcomm Wi-Fi (ath11k, ath12k)     qrtr and qrtr_mhi to talk to the card's own processor (else error -517), michael_mic to connect
dessert_load_first() {
  for _lf in ${DESSERT_SYSFS_ROOT:-/sys}/bus/pci/devices/*; do
    case "$(cat "$_lf/vendor" "$_lf/class" 2>/dev/null | tr '\n' ' ')" in
      "0x10ec 0x0200"*) dessert_need "for the Realtek network card ${_lf##*/}" realtek ;;
      "0x17cb 0x0280"*) dessert_need "for the Qualcomm Wi-Fi card ${_lf##*/}" qrtr qrtr_mhi michael_mic ;;
    esac
  done
}

# Driver list cache: the coldplug passes exist because drivers create devices that need further drivers (pass 2-4 on the
# Latitude 7320: 112 -> 122 -> 123 -> 132 modules, ~4 s of settles and sysfs scans). The modules this machine ended up with
# last boot are written to $G/logs/module-cache.txt (load order) and loaded in one modprobe before pass 1; the passes still
# run, so anything new (a dock, a changed MODOPTS) is found as before and the next boot's list includes it. The list is used
# only for the same kernel build, module tree and machine (its first line). MODULE_CACHE=0 in dessert.cfg turns it off.
dessert_modcache_key() {
  _mk_dmi=${DESSERT_DMI_DIR:-/sys/class/dmi/id}
  echo "dessert-module-cache v1 $(uname -r) $(uname -v | tr ' ' _) $(md5sum < ${DESSERT_MODDEP:-/lib/modules/$(uname -r)/modules.dep} | cut -c1-32) $(cat $_mk_dmi/sys_vendor $_mk_dmi/product_name $_mk_dmi/product_sku 2>/dev/null | tr ' \n' '_:')"
}
dessert_modcache_load() {
  DESSERT_MODCACHE=${DESSERT_MODCACHE:-$G/logs/module-cache.txt}
  [ "${MODULE_CACHE:-1}" = 0 ] && { log "hwdetect: driver list cache off (MODULE_CACHE=0)"; return 0; }
  [ -f "$DESSERT_MODCACHE" ] || return 0
  [ "$(head -1 "$DESSERT_MODCACHE")" = "$(dessert_modcache_key)" ] || { log "hwdetect: driver list cache is for another kernel/machine, not used"; return 0; }
  _mc_n=$(tail -n +2 "$DESSERT_MODCACHE" | grep -c .)
  modprobe -a -q -b $(tail -n +2 "$DESSERT_MODCACHE") 2>/dev/null
  log "hwdetect: loaded the last boot's driver list ($_mc_n modules, now $(wc -l < ${DESSERT_PROC_MODULES:-/proc/modules}) loaded)"
}
dessert_modcache_save() {
  DESSERT_MODCACHE=${DESSERT_MODCACHE:-$G/logs/module-cache.txt}
  [ "${MODULE_CACHE:-1}" = 0 ] && return 0
  _ms_new="$DESSERT_MODCACHE.new"
  # /proc/modules lists the newest first: reversed, it is the load order (dependencies before their users).
  { dessert_modcache_key; awk '{print $1}' ${DESSERT_PROC_MODULES:-/proc/modules} | sed -n '1!G;h;$p'; } > "$_ms_new" 2>/dev/null || { rm -f "$_ms_new"; return 0; }
  if cmp -s "$_ms_new" "$DESSERT_MODCACHE"; then rm -f "$_ms_new"; else mv -f "$_ms_new" "$DESSERT_MODCACHE" && log "hwdetect: driver list cache saved ($(($(wc -l < "$DESSERT_MODCACHE") - 1)) modules)"; fi
}

# USB Wi-Fi sticks (Realtek RTL8811CU/8821CU, RTL8852BU/CU) that start as a USB disk with the Windows driver on it. usb-storage leaves them
# alone, so they need an eject from user space, as usb_modeswitch sends on Linux. Before each coldplug pass: drivers are only loaded here,
# not once Android runs, so a stick has to be plugged in when the laptop starts. USB_MODESWITCH=0 in dessert.cfg turns it off.
dessert_usb_modeswitch() {
  [ "${USB_MODESWITCH:-1}" = 0 ] && return 0
  _ms_sys=${DESSERT_SYSFS_ROOT:-/sys}
  cat "$_ms_sys"/bus/usb/devices/*/uevent 2>/dev/null | grep -q -i -E '^PRODUCT=bda/(1a2b|a192)/' || return 0
  _ms_t=$G/installer/bin/dessert-pctool
  [ -x "$_ms_t" ] || { log "hwdetect: USB Wi-Fi stick in disk mode, but dessert-pctool is missing"; return 0; }
  "$_ms_t" usbswitch 2>&1 | while read -r _ms_l; do log "hwdetect: USB Wi-Fi stick $_ms_l"; done
}

dessert_coldplug() {
  [ -f ${DESSERT_MODALIAS:-/lib/modules/$(uname -r)/modules.alias} ] || { log "hwdetect: no modules.alias, skipping coldplug"; return 1; }
  dessert_load_first
  # The PMIC children first, as in every pass (INT3472 must find them when the list loads it).
  dessert_load_tps68470_children && dessert_modcache_load
  before=$(wc -l < ${DESSERT_PROC_MODULES:-/proc/modules})
  for p in 1 2 3 4; do
    dessert_usb_modeswitch
    dessert_coldplug_pass || return 1
    # The 1 s settle is only for devices created by drivers this pass loaded. A pass that loaded nothing new has
    # nothing to wait for: the hook's second coldplug spent its whole 1.1 s here ("122 (was 122)", Latitude 7320).
    if [ "$(wc -l < ${DESSERT_PROC_MODULES:-/proc/modules})" -ne $before ]; then dessert_settle_devices; fi
    dessert_load_opmodes; mdev -s 2>/dev/null
    now=$(wc -l < ${DESSERT_PROC_MODULES:-/proc/modules})
    log "hwdetect: coldplug pass $p: $now modules loaded (was $before)"
    [ $now = $before ] && break
    before=$now
  done
  # dessert_hwdetect chains dessert_coldplug && dessert_wait_devices: this function must return 0.
  if [ -n "${DESSERT_LONG_MODS:-}" ]; then
    log "hwdetect: long modaliases matched: $(for m in $DESSERT_LONG_MODS; do
      grep -q "^$m " /proc/modules && printf '%s ' "$m" || printf '%s(not loaded) ' "$m"; done)"
  fi
  return 0
}

# Android looks for Wi-Fi under the name wlan0 only. The Marvell driver of the Surface Pro 4 to 6 and Surface Book calls it mlan0, and Wi-Fi
# switched itself off again (Surface Pro 5, 2026-11-25). A network card can get another name only while it is down.
dessert_rename_wifi() {
  _rn=${DESSERT_NET:-/sys/class/net}
  [ -e "$_rn/wlan0" ] && return 0
  for _ri in "$_rn"/mlan*; do
    [ -e "$_ri" ] || return 0
    _ri=${_ri##*/}
    ip link set dev "$_ri" down
    if ip link set dev "$_ri" name wlan0; then log "hwdetect: Wi-Fi interface $_ri is wlan0 now"
    else log "hwdetect: Wi-Fi interface $_ri cannot be renamed, Android will not see it"; fi
    return 0
  done
}

# --- device wait (tested by tools/test_wait_devices.sh) ---
# Which device classes this machine really has, so dessert_wait_devices waits only for those. Until 2026-12-01 it waited until
# Wi-Fi, Bluetooth AND sound had all appeared: a machine without one of them, or whose Wi-Fi card failed to start, lost the full
# wait twice per boot (5 s in stage0, 15 s in hook.sh: 21 s on the Latitude 7320's NVMe boot-1, where iwlwifi's probe failed with
# -110 after Windows' Fast Startup had left the card in a bad state). Prints the needed classes ("wifi bt sound", any subset).
#   wifi   a PCI network controller of class 0x0280 that is bound to a driver, or not yet probed. A card whose probe failed (in dmesg)
#          is not waited for (dessert_wifi_recover may get it back first). USB Wi-Fi is not waited for.
#   bt     a USB interface of class e0/01/01 (Bluetooth HCI).
#   sound  a PCI audio device (class 0x0401 or 0x0403).
# DESSERT_SYSFS_ROOT= and DESSERT_DMESG_FILE= are only for tests.
dessert_dmesg() { if [ -n "${DESSERT_DMESG_FILE:-}" ]; then cat "$DESSERT_DMESG_FILE"; else dmesg 2>/dev/null; fi; }
# Number of failed probes of PCI device $1 in the kernel log.
dessert_probe_failures() {
  dessert_dmesg | grep -c -e "$1: probe with driver [^ ]* failed" -e "probe of $1 failed"
}
dessert_wait_needed() {
  _wn_sys=${DESSERT_SYSFS_ROOT:-/sys}; _wn=
  for _wn_d in "$_wn_sys"/bus/pci/devices/*; do
    case "$(cat "$_wn_d/class" 2>/dev/null)" in
      0x0280*)
        if [ -e "$_wn_d/driver" ] || [ "$(dessert_probe_failures "${_wn_d##*/}")" = 0 ]; then
          case " $_wn " in *" wifi "*) ;; *) _wn="$_wn wifi";; esac
        fi;;
      0x0401*|0x0403*) case " $_wn " in *" sound "*) ;; *) _wn="$_wn sound";; esac;;
    esac
  done
  for _wn_i in "$_wn_sys"/bus/usb/devices/*:*; do
    [ "$(cat "$_wn_i/bInterfaceClass" 2>/dev/null)$(cat "$_wn_i/bInterfaceSubClass" 2>/dev/null)$(cat "$_wn_i/bInterfaceProtocol" 2>/dev/null)" = e00101 ] \
      && { _wn="$_wn bt"; break; }
  done
  echo $_wn
}
# One recovery try per Wi-Fi card whose probe failed: a PCI function reset (when the device has one), then a new probe by any
# matching driver. Reported to work for some cards left in a bad state by another OS; not confirmed for every one, hence one try
# only, logged either way. The marker file keeps stage0's and hook.sh's waits from trying twice. DESSERT_WIFI_RETRY_DIR= is for tests.
dessert_wifi_recover() {
  _wr_sys=${DESSERT_SYSFS_ROOT:-/sys}; _wr_dir=${DESSERT_WIFI_RETRY_DIR:-/tmp}
  for _wr_d in "$_wr_sys"/bus/pci/devices/*; do
    case "$(cat "$_wr_d/class" 2>/dev/null)" in 0x0280*) ;; *) continue;; esac
    _wr_a=${_wr_d##*/}
    [ -e "$_wr_d/driver" ] && continue
    [ "$(dessert_probe_failures "$_wr_a")" -gt 0 ] || continue
    [ -e "$_wr_dir/dessert-wifi-retried-$_wr_a" ] && continue
    : > "$_wr_dir/dessert-wifi-retried-$_wr_a"
    _wr_r=no
    [ -e "$_wr_d/reset" ] && echo 1 > "$_wr_d/reset" 2>/dev/null && _wr_r=yes
    sleep ${DESSERT_WIFI_RESET_SETTLE:-1}
    echo "$_wr_a" > "$_wr_sys/bus/pci/drivers_probe" 2>/dev/null
    if [ -e "$_wr_d/driver" ]; then
      log "hwdetect: Wi-Fi $_wr_a: probe had failed; reset=$_wr_r and a new probe: driver bound now"
    else
      log "hwdetect: Wi-Fi $_wr_a: probe had failed; reset=$_wr_r and a new probe failed too: no Wi-Fi this boot, not waited for (after Windows, turn off its Fast Startup)"
    fi
  done
  return 0
}
# --- end device wait ---

# Of the kinds of device this computer has, those that are not there yet.
dessert_wait_missing() {
  for _wm in $(dessert_wait_needed); do
    case $_wm in
      wifi) ls /sys/class/net | grep -q '^wl' ;;
      bt) ls /sys/class/bluetooth 2>/dev/null | grep -q . ;;
      sound) grep -qs '\[' /proc/asound/cards ;;
    esac || printf '%s ' $_wm
  done
}
# Drivers start in the background and load firmware: wait for what this computer has, SECONDS at most (15). Every second round looks for new
# devices again, because some drivers bring theirs late (sound chips on SoundWire, the parts of a Surface).
dessert_wait_devices() { # SECONDS
  _wd_t=0
  while :; do
    ls /sys/class/net | grep -q '^wlan' || { dessert_wifi_recover; dessert_load_opmodes; dessert_rename_wifi; }
    _wd_left=$(dessert_wait_missing)
    [ $_wd_t = 0 ] && log "hwdetect: waiting for: ${_wd_left:-nothing} (at most ${1:-15}s)"
    [ -n "$_wd_left" ] && [ $_wd_t -lt ${1:-15} ] || break
    [ $((_wd_t % 2)) = 1 ] && dessert_coldplug_pass
    sleep 1
    _wd_t=$((_wd_t+1))
  done
  dessert_rename_wifi
  log "hwdetect: after ${_wd_t}s: ${_wd_left:+still missing: $_wd_left;} network $(ls /sys/class/net | tr '\n' ' '); bluetooth $(ls /sys/class/bluetooth 2>/dev/null | tr '\n' ' '); sound $(sed -n 's/^ *\([0-9]* \[[^]]*\]\).*/\1/p' /proc/asound/cards 2>/dev/null | tr '\n' ' '); backlight $(ls /sys/class/backlight 2>/dev/null | tr '\n' ' ')"
}

# Thermal zones and cooling devices, so a device thermal config can be written from real data.
# Android's Pixel thermal HAL looks sensors up by zone type; Google's Lapis profile expects TSR0-TSR4,
# while e.g. the Latitude 7320's ACPI participants are TCPU, TSKN, TMEM, CHRG, AMBF, NGFF (Windows DTT).
dessert_report_thermal() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  echo "== thermal zones (zone type temp_mC policy; trips: type temp_mC)"
  for z in "$sys"/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    echo "${z##*/} $(cat "$z/type" 2>/dev/null) $(cat "$z/temp" 2>/dev/null || echo ?) $(cat "$z/policy" 2>/dev/null)"
    for t in "$z"/trip_point_*_type; do
      [ -f "$t" ] || continue
      n=${t%_type}
      echo "  ${n##*/}: $(cat "$t" 2>/dev/null) $(cat "${n}_temp" 2>/dev/null)"
    done
  done
  echo "== RAPL power limits before Android (zone constraint name power_uW window_us)"
  for z in "$sys"/class/powercap/intel-rapl*; do
    [ -d "$z" ] || continue
    for n in "$z"/constraint_*_name; do
      [ -f "$n" ] || continue
      c=${n%_name}
      echo "${z##*/} $(cat "$z/name" 2>/dev/null) ${c##*/}: $(cat "$n" 2>/dev/null) $(cat "${c}_power_limit_uw" 2>/dev/null) $(cat "${c}_time_window_us" 2>/dev/null)"
    done
  done
  echo "== cooling devices (device type cur/max)"
  for c in "$sys"/class/thermal/cooling_device*; do
    [ -d "$c" ] || continue
    echo "${c##*/} $(cat "$c/type" 2>/dev/null) $(cat "$c/cur_state" 2>/dev/null)/$(cat "$c/max_state" 2>/dev/null)"
  done
}

dessert_report_camera_bus_devices() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  echo "== camera platform devices"
  for d in "$sys"/bus/platform/devices/INT3472* "$sys"/bus/platform/devices/INT3482* "$sys"/bus/platform/devices/tps68470-*; do
    [ -e "$d" ] && echo "${d##*/} modalias=$(cat "$d/modalias" 2>/dev/null) driver=$(readlink "$d/driver" 2>/dev/null | sed 's#.*/##')"
  done
  echo "== i2c devices"
  for d in "$sys"/bus/i2c/devices/[0-9]* "$sys"/bus/i2c/devices/i2c-*; do
    [ -e "$d" ] && echo "${d##*/} name=$(cat "$d/name" 2>/dev/null) modalias=$(cat "$d/modalias" 2>/dev/null) driver=$(readlink "$d/driver" 2>/dev/null | sed 's#.*/##')"
  done
  echo "== media devices"
  for m in "$sys"/bus/media/devices/media*; do
    [ -e "$m" ] && echo "${m##*/} model=$(cat "$m/model" 2>/dev/null) path=$(readlink -f "$m" 2>/dev/null)"
  done
  return 0
}

# --- camera sensor detect (tested by tools/test_camera_sensor_detect.sh) ---
# Which MIPI camera sensors this laptop has, and whether Intel's public camera pack (tools/ipu6hal/build_public_pack.sh:
# Intel's HAL, libraries and the tuning in its repository) covers them. Read-only, for every laptop's camera.txt, so the
# first tester of a new laptop only has to boot and send logs.
#   platform  the IPU's PCI id, mapped like Intel's HAL adaptor (HalAdaptor.cpp): 9a19 Tiger Lake = ipu6; 465d, 462e, a75d
#             Alder/Raptor Lake = ipu6ep; 7d19 Meteor Lake = ipu6epmtl; 4e19 Jasper Lake = ipu6sepla (no pack)
#   sensors   ACPI camera devices on I2C (i2c-OVTI02C1:00 ...): the kernel driver modules.alias gives for the ACPI id, whether
#             it bound, and its media entity ("ov02c10 3-0036", the name the HAL matches) from /sys/class/video4linux
#   facing    the firmware's _PLD panel (physical_location/panel): front = user-facing ("-uf" profile), back = world-facing
#             ("-wf"); when the firmware gives none, the profile Intel has decides, marked "guess"
#   tuning    usb/installer/ipu6hal/intel-sensors.txt (tools/ipu6hal/make_sensor_index.py): PLATFORM PROFILE TUNINGS
# dessert_camera_sensors prints one record per sensor: SENSOR|ACPI|DRIVER|BOUND|ENTITY|PANEL|FACING|PROFILE|TUNINGS
# (PROFILE "-" when Intel has none for this platform); dessert_report_camera_sensors the readable report and the HAL's
# availableSensors line (PROFILE-PORT for ports 0-7: the HAL keeps the port the sensor is linked to).
DESSERT_IPU6_INDEX_DEFAULT=/postinstall/dessert/installer/ipu6hal/intel-sensors.txt
dessert_ipu6_platform() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  for _cd in "$sys"/bus/pci/devices/*; do
    [ "$(cat "$_cd/vendor" 2>/dev/null)" = 0x8086 ] || continue
    case "$(cat "$_cd/device" 2>/dev/null)" in
      0x9a19) echo "ipu6 ${_cd##*/} 8086:9a19 Tiger Lake" ;;
      0x465d) echo "ipu6ep ${_cd##*/} 8086:465d Alder Lake-P" ;;
      0x462e) echo "ipu6ep ${_cd##*/} 8086:462e Alder Lake-N" ;;
      0xa75d) echo "ipu6ep ${_cd##*/} 8086:a75d Raptor Lake" ;;
      0x7d19) echo "ipu6epmtl ${_cd##*/} 8086:7d19 Meteor Lake" ;;
      0x4e19) echo "ipu6sepla ${_cd##*/} 8086:4e19 Jasper Lake" ;;
      0x645d|0xb05d) echo "ipu7 ${_cd##*/} 8086:$(sed 's/^0x//' "$_cd/device") Lunar/Panther Lake" ;;
      *) continue ;;
    esac
    return 0
  done
  return 1
}
dessert_camera_sensors() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  _ci=${DESSERT_IPU6_INDEX:-$DESSERT_IPU6_INDEX_DEFAULT}
  _ca=${DESSERT_MODALIAS:-/lib/modules/$(uname -r)/modules.alias}
  # After switch_root (the dessert_cameradiag service) the module tree is only on the system partition.
  [ -f "$_ca" ] || _ca=/postinstall/dessert/modules/lib/modules/$(uname -r)/modules.alias
  _cp=$(dessert_ipu6_platform | cut -d' ' -f1)
  for _cd in "$sys"/bus/i2c/devices/i2c-*; do
    [ -d "$_cd" ] || continue
    _cn=${_cd##*/}; _hid=${_cn#i2c-}; _hid=${_hid%%:*}
    case "$_cn" in *-VCM|*-vcm) continue ;; esac
    # The kernel driver for this ACPI id (modules.alias: "alias acpi*:OVTI02C1:* ov02c10"), else the bound driver's name.
    _cm=$(awk -v h="$_hid" '$1 == "alias" && ($2 == "acpi*:" h ":*" || $2 == "acpi:" h ":") { print $3; exit }' "$_ca" 2>/dev/null)
    _cb=$(readlink "$_cd/driver" 2>/dev/null | sed 's#.*/##')
    _cs=${_cm:-$_cb}
    # Camera sensors only: a driver name Intel's index knows, or the sensor families the kernel has drivers for.
    case "$_cs" in
      ov[0-9]*|hi[0-9]*|hm[0-9]*|imx[0-9]*|gc[0-9]*|s5k*|ar0[0-9]*|og0*|mt9*|t4ka3|ov[0-9][0-9][a-z]*) ;;
      *) grep -q "^[a-z0-9]* $_cs-[uw]f " "$_ci" 2>/dev/null || continue ;;
    esac
    _ce=
    for _cv in "$sys"/class/video4linux/v4l-subdev*; do
      [ -f "$_cv/name" ] || continue
      [ "$(readlink -f "$_cv/device" 2>/dev/null)" = "$(readlink -f "$_cd" 2>/dev/null)" ] && { _ce=$(cat "$_cv/name"); break; }
    done
    _cpan=$(cat "$_cd/physical_location/panel" 2>/dev/null || cat "$_cd/firmware_node/physical_location/panel" 2>/dev/null)
    case "$_cpan" in front) _cf=front ;; back) _cf=rear ;; *) _cf=unknown ;; esac
    # Intel's profile for this platform: the one for the firmware's facing, else whichever Intel has (facing "guess").
    _cuf=$(awk -v p="$_cp" -v s="$_cs-uf" '$1 == p && $2 == s { print $3 }' "$_ci" 2>/dev/null)
    _cwf=$(awk -v p="$_cp" -v s="$_cs-wf" '$1 == p && $2 == s { print $3 }' "$_ci" 2>/dev/null)
    _cpr=-; _ct=-
    case "$_cf" in
      front) if [ -n "$_cuf" ]; then _cpr=$_cs-uf; _ct=$_cuf; elif [ -n "$_cwf" ]; then _cpr=$_cs-wf; _ct=$_cwf; fi ;;
      rear)  if [ -n "$_cwf" ]; then _cpr=$_cs-wf; _ct=$_cwf; elif [ -n "$_cuf" ]; then _cpr=$_cs-uf; _ct=$_cuf; fi ;;
      *)     if [ -n "$_cuf" ] && [ -z "$_cwf" ]; then _cpr=$_cs-uf; _ct=$_cuf; _cf="front (guess)"
             elif [ -n "$_cwf" ] && [ -z "$_cuf" ]; then _cpr=$_cs-wf; _ct=$_cwf; _cf="rear (guess)"
             elif [ -n "$_cuf" ]; then _cpr=$_cs-uf; _ct=$_cuf; _cf="unknown (both profiles: user-facing used)"; fi ;;
    esac
    echo "$_cs|$_hid|${_cm:--}|${_cb:-no}|${_ce:--}|${_cpan:-none}|$_cf|$_cpr|$_ct"
  done
}
dessert_report_camera_sensors() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  _ci=${DESSERT_IPU6_INDEX:-$DESSERT_IPU6_INDEX_DEFAULT}
  echo "== camera sensors (Intel IPU6 camera pack coverage)"
  _cpl=$(dessert_ipu6_platform) || { echo "no Intel IPU6/IPU7 camera unit on PCI: MIPI cameras need one (USB webcams do not)"; return 0; }
  read -r _cver _cbdf _cid _cname <<EOF
$_cpl
EOF
  _cdrv=$(readlink "$sys/bus/pci/devices/$_cbdf/driver" 2>/dev/null | sed 's#.*/##')
  echo "platform: $_cname ($_cid, $_cbdf, driver ${_cdrv:-none}): Intel config folder $_cver"
  case "$_cver" in
    ipu6sepla) echo "  Intel's camera libraries have no Jasper Lake build: no camera pack for this platform" ;;
    ipu7) echo "  IPU7 (Lunar/Panther Lake): the front camera runs through Dessert's own program (surface/surface-camera.sh), without Intel's pack" ;;
  esac
  [ -f "$_ci" ] || echo "  (no $_ci: tuning coverage unknown)"
  _cn=0; _ccov=0; _cav=
  _crec=$(dessert_camera_sensors)
  while IFS='|' read -r _s _h _m _b _e _p _f _pr _t; do
    [ -n "$_s" ] || continue
    _cn=$((_cn + 1))
    echo "sensor $_cn: $_s (ACPI $_h)"
    echo "  kernel driver: $([ "$_m" = - ] && echo "none in modules.alias for $_h" || echo "$_m"), bound: $_b$([ "$_b" = no ] && echo " (driver missing, not loaded, or the sensor's power controller INT3472 did not probe)")"
    echo "  media entity: $([ "$_e" = - ] && echo "none (no subdev yet)" || echo "\"$_e\"")"
    echo "  facing: $_f (firmware _PLD panel: $_p)"
    if [ "$_pr" = - ]; then
      echo "  Intel tuning: none for $_s on $_cver$(grep -o "^[a-z0-9]* $_s-[uw]f" "$_ci" 2>/dev/null | cut -d' ' -f1 | sort -u | tr '\n' ' ' | sed 's/^\(..*\) $/ (Intel has it for: \1)/')"
    else
      _ccov=$((_ccov + 1))
      echo "  Intel tuning: $_cver/sensors/$_pr.xml, module tunings $_t$(echo "$_t" | grep -q , && echo " (the HAL picks the module from the sensor's EEPROM, else the first)")"
      for _port in 0 1 2 3 4 5 6 7; do _cav="${_cav:+$_cav,}$_pr-$_port"; done
    fi
  done <<EOF
$_crec
EOF
  [ "$_cn" = 0 ] && echo "no ACPI camera sensor on I2C (none in the firmware, or the I2C controller driver did not load)"
  echo "coverage: Intel tuning for $_ccov of $_cn sensor(s) on $_cver"
  [ -n "$_cav" ] && echo "availableSensors for libcamhal_profile.xml: $_cav"
  return 0
}
# --- end camera sensor detect ---
dessert_report_camera_media_graph() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  vendor=$(cat "$sys/class/dmi/id/sys_vendor" 2>/dev/null)
  product=$(cat "$sys/class/dmi/id/product_name" 2>/dev/null)
  # Read-only (the helper only queries the topology), so every laptop with an Intel camera unit gets it: its entity names
  # and links (which CSI2 port each sensor is on) are what a new laptop's camera support starts from.
  if [ "$vendor" != "Dell Inc." ] || [ "$product" != "Latitude 7320 Detachable" ]; then
    dessert_ipu6_platform > /dev/null || { echo "== media topology capture (no Intel IPU6/IPU7; skipped)"; return 0; }
  fi
  helper=${DESSERT_CAMERA_MEDIA_GRAPH_BIN:-/postinstall/dessert/installer/bin/camera-media-graph}
  node=${DESSERT_CAMERA_MEDIA_NODE:-/dev/media0}
  echo "== read-only media topology $node"
  if [ ! -x "$helper" ]; then
    echo "ERROR: media topology helper is missing or not executable: $helper"
    return 1
  fi
  if [ ! -e "$node" ]; then
    echo "ERROR: media device is missing: $node"
    return 1
  fi
  if "$helper" "$node"; then
    return 0
  else
    rc=$?
    echo "ERROR: media topology helper failed with status $rc"
    return "$rc"
  fi
}

dessert_report_camera_acpi_state() {
  sys=$1
  id=$2
  d="$sys/bus/acpi/devices/$id"
  echo "== ACPI device power state $id"
  if [ ! -e "$d" ]; then
    echo "(ACPI device unavailable)"
    return 0
  fi
  for f in path status modalias power_state power/runtime_status power/control power/wakeup; do
    [ -r "$d/$f" ] || continue
    case "$f" in
      power/runtime_status) key=runtime_status ;;
      power/control) key=power_control ;;
      power/wakeup) key=power_wakeup ;;
      *) key=$f ;;
    esac
    echo "acpi_$key=$(cat "$d/$f" 2>/dev/null)"
  done
  if [ -L "$d/physical_node" ]; then
    echo "acpi_physical_node=$(readlink "$d/physical_node")"
  fi
  acpi_supplier_found=0
  for link in "$d"/supplier:*; do
    [ -L "$link" ] || continue
    acpi_supplier_found=1
    echo "acpi_${link##*/}=$(readlink "$link")"
  done
  [ "$acpi_supplier_found" = 1 ] || echo "acpi_supplier_links=(none)"
  return 0
}

dessert_report_camera_probe_state() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  echo "== camera probe state"
  found=0
  for d in "$sys"/bus/i2c/devices/i2c-OVTI5678:* "$sys"/bus/i2c/devices/i2c-OVTI8856:*; do
    [ -e "$d" ] || continue
    found=1
    echo "${d##*/} driver=$(readlink "$d/driver" 2>/dev/null | sed 's#.*/##')"
    for f in modalias uevent power/runtime_status power/control; do
      if [ -r "$d/$f" ]; then
        echo "-- $f"
        cat "$d/$f"
      fi
    done
    if [ -r "$d/driver_override" ]; then
      echo "driver_override=$(cat "$d/driver_override")"
    fi
    for f in status modalias; do
      if [ -r "$d/firmware_node/$f" ]; then
        echo "firmware_node_$f=$(cat "$d/firmware_node/$f")"
      fi
    done
    if [ -L "$d/firmware_node/driver" ]; then
      echo "firmware_node_driver=$(readlink "$d/firmware_node/driver" | sed 's#.*/##')"
    fi
    for f in firmware_node physical_node; do
      for link in "$d"/$f; do
        [ -L "$link" ] && echo "${link##*/}=$(readlink "$link")"
      done
    done
    supplier_found=0
    for link in "$d"/supplier:*; do
      [ -L "$link" ] || continue
      supplier_found=1
      echo "${link##*/}=$(readlink "$link")"
    done
    [ "$supplier_found" = 1 ] || echo "supplier_links=(none)"
    case "${d##*/}" in
      i2c-OVTI8856:*)
        device_path=$(readlink -f "$d" 2>/dev/null)
        if [ -n "$device_path" ]; then
          echo "i2c_sysfs_path=$device_path"
          echo "i2c_parent_path=${device_path%/*}"
        fi
        dessert_report_camera_acpi_state "$sys" "${d##*/i2c-}"
        ;;
    esac
  done
  [ "$found" = 1 ] || echo "(no matching sensor I2C devices)"
  if [ -r "$sys/bus/i2c/drivers_autoprobe" ]; then
    echo "i2c drivers_autoprobe=$(cat "$sys/bus/i2c/drivers_autoprobe")"
  fi
  for d in "$sys"/bus/i2c/drivers/ov5675 "$sys"/bus/i2c/drivers/ov8856; do
    [ -d "$d" ] && echo "registered i2c driver=${d##*/}"
  done
  deferred="${DESSERT_CAMERA_DEBUGFS:-$sys/kernel/debug}/devices_deferred"
  if [ -r "$deferred" ]; then
    echo "== camera-related deferred probes"
    if grep -iE 'OVTI5678|OVTI8856|INT3472|tps68470|ipu6' "$deferred"; then
      :
    else
      case $? in
        1) echo "(none reported)" ;;
        *) echo "ERROR: could not read deferred probes" ;;
      esac
    fi
  else
    echo "== deferred probes unavailable ($deferred)"
  fi
  return 0
}

dessert_report_camera_debug() (
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  if [ -r "$sys/kernel/debug/devices_deferred" ]; then
    dessert_report_camera_probe_state
    return
  fi
  tmp=$(mktemp -d "${DESSERT_CAMERA_TMPDIR:-/dev}/dessert-camera-debug.XXXXXX") || {
    echo "ERROR: could not create temporary debugfs mount point"
    dessert_report_camera_probe_state
    return 1
  }
  mounted=0
  cleanup_camera_debug() {
    if [ "$mounted" = 1 ]; then
      umount "$tmp" || { echo "ERROR: could not unmount temporary camera debugfs at $tmp"; return 1; }
      mounted=0
    fi
    rmdir "$tmp" || { echo "ERROR: could not remove temporary camera debugfs directory $tmp"; return 1; }
  }
  trap 'cleanup_camera_debug' EXIT
  trap 'exit 1' HUP INT TERM
  if mount -t debugfs -o ro,nosuid,nodev,noexec debugfs "$tmp"; then
    mounted=1
    DESSERT_CAMERA_DEBUGFS=$tmp dessert_report_camera_probe_state
  else
    echo "ERROR: could not mount temporary read-only debugfs"
    dessert_report_camera_probe_state
    exit 1
  fi
  cleanup_camera_debug || exit 1
  trap - EXIT
)

# Input devices and switches (tablet mode: which device reports SW_LID / SW_TABLET_MODE, the serio port atkbd is on,
# and what intel_hid resolved its tablet-switch mode to).
dessert_report_input() {
  sys=${DESSERT_SYSFS_ROOT:-/sys}
  echo "== tablet switch: chassis_type=$(cat "$sys/class/dmi/id/chassis_type" 2>/dev/null)" \
       "intel_hid enable_sw_tablet_mode=$(cat "$sys/module/intel_hid/parameters/enable_sw_tablet_mode" 2>/dev/null || echo '(intel_hid not loaded)')" \
       "intel_vbtn=$(grep -q '^intel_vbtn ' "${DESSERT_PROC_MODULES:-/proc/modules}" 2>/dev/null && echo loaded || echo 'not loaded')" \
       "intel_hid enable_5_button_array=$(cat "$sys/module/intel_hid/parameters/enable_5_button_array" 2>/dev/null || echo '-')"
  echo "modprobe.d: $(grep -h intel_hid /etc/modprobe.d/*.conf 2>/dev/null | tr '\n' ';')"
  echo "ACPI: $(ls "$sys/bus/acpi/devices" 2>/dev/null | grep -E '^(INTC1051|INTC1070|INTC1078|INT33D6|INT33D5|PNP0C0D|PNP0C60)' | tr '\n' ' ')"
  echo "== input capabilities (input name: ev sw)"
  for i in "$sys"/class/input/input*; do
    [ -e "$i/name" ] || continue
    echo "${i##*/} $(cat "$i/name" 2>/dev/null): ev=$(cat "$i/capabilities/ev" 2>/dev/null) sw=$(cat "$i/capabilities/sw" 2>/dev/null)"
  done
  echo "== serio ports (port description driver bind_mode)"
  for p in "$sys"/bus/serio/devices/serio*; do
    [ -e "$p" ] || continue
    echo "${p##*/} $(cat "$p/description" 2>/dev/null) driver=$(readlink "$p/driver" 2>/dev/null | sed 's#.*/##') bind_mode=$(cat "$p/bind_mode" 2>/dev/null)"
  done
  echo "== intel_hid / intel_vbtn dmesg"
  dmesg 2>/dev/null | grep -iE 'intel[-_]hid|intel[-_]vbtn|INTC10[57][018]|INT33D6|switch event|5 button|platform supports|Intel HID' | tail -n 20
  echo "== /proc/bus/input/devices"
  cat "${DESSERT_INPUT_DEVICES:-/proc/bus/input/devices}" 2>&1
}

# --- report ---
# hwdetect.txt: what this computer has, which driver took it, and what the drivers said. Made for people who ask for help, so whatever a
# question about drivers needs has to be in here. One line per device: its name in /sys, then name=value for what is known.
dessert_attrs() { # DEVICE FILE...: " FILE=content" for each that exists
  _ad=$1; shift
  for _af in "$@"; do [ -r "$_ad/$_af" ] && printf ' %s=%s' "${_af##*/}" "$(cat "$_ad/$_af" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"; done
}
dessert_driver() { # DEVICE
  if [ -e "$1/driver" ]; then basename "$(readlink "$1/driver")"; else echo none; fi
}
dessert_list() { # TITLE PATTERN FILE...: a section with all devices of a kind
  echo "== $1"
  _lp=$2; shift 2
  for _ld in $_lp; do
    [ -e "$_ld" ] && echo "${_ld##*/}$(dessert_attrs "$_ld" "$@") driver=$(dessert_driver "$_ld")"
  done
}
dessert_messages() { # TITLE LINES REGEX: from the kernel log
  echo "== $1"
  dmesg | grep -iE "$3" | head -n $2
}
dessert_report_computer() {
  echo "== kernel"; uname -a
  echo "== cpu"; grep -m1 '^model name' /proc/cpuinfo
  for _rf in avx avx2 fma bmi2 sha_ni gfni avx_vnni avx512f; do      # Google's programs use these; the kernel stands in for missing ones
    if grep -m1 '^flags' /proc/cpuinfo | grep -qw $_rf; then echo "$_rf yes"; else echo "$_rf NO"; fi
  done
  echo "== dmi"; (cd /sys/class/dmi/id && grep -s . sys_vendor product_name product_version bios_version board_name | sed 's/:/=/')
  echo "== pci devices without a driver"
  for _rd in /sys/bus/pci/devices/*; do
    [ -e "$_rd/driver" ] || echo "${_rd##*/}$(dessert_attrs "$_rd" class vendor device modalias)"
  done
  echo "== usb devices"
  for _rd in /sys/bus/usb/devices/*-*; do
    case $_rd in *:*) continue ;; esac      # those with a colon are a device's interfaces, which the drivers take
    echo "${_rd##*/}$(dessert_attrs "$_rd" idVendor idProduct manufacturer product) drivers=$(for _ri in "$_rd":*; do dessert_driver "$_ri"; done | sort -u | tr '\n' ' ')"
  done
  echo "== missing firmware"
  dmesg | grep -iE 'firmware.*(failed|not found|error -2)|failed to load.*(ucode|\.bin|\.sfi)' | sort -u
  echo "== driver options (MODOPTS=${MODOPTS:-})"; cat /etc/modprobe.d/dessert.conf 2>/dev/null
}
dessert_report_sensors() {
  dessert_list "iio devices" "/sys/bus/iio/devices/iio:device*" name
  for _rd in /sys/bus/iio/devices/iio:device*; do
    [ -e "$_rd" ] && echo "${_rd##*/} channels: $(ls "$_rd" | grep -E '_(raw|scale)$' | tr '\n' ' ')$(dessert_attrs "$_rd" label in_accel_mount_matrix in_mount_matrix mount_matrix) parent=$(cat "$_rd/../modalias" 2>/dev/null)"
  done
  dessert_list "HID sensor platform devices" "/sys/bus/platform/devices/HID-SENSOR-*" modalias
}
dessert_report_network() {
  echo "== net"; ls /sys/class/net
  echo "== bluetooth"; ls /sys/class/bluetooth 2>/dev/null
  echo "== rfkill"
  for _rd in /sys/class/rfkill/*; do [ -e "$_rd" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" name type soft hard)"; done
}
dessert_report_graphics() {
  echo "== gpu"
  for _rd in /sys/class/drm/card*; do
    case $_rd in *card*-*|*'*') continue ;; esac
    echo "${_rd##*/}$(dessert_attrs "$_rd/device" vendor device) driver=$(dessert_driver "$_rd/device")"
  done
  echo "== display (connectors, first modes)"
  for _rd in /sys/class/drm/card*-*; do
    [ -e "$_rd/status" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" status enabled) modes=$(head -n 6 "$_rd/modes" 2>/dev/null | tr '\n' ' ')"
  done
  echo "== backlight"
  for _rd in /sys/class/backlight/*; do [ -e "$_rd" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" type max_brightness brightness)"; done
  for _rm in xe i915; do
    [ -d /sys/module/$_rm/parameters ] || continue
    echo "== $_rm parameters"; (cd /sys/module/$_rm/parameters && grep -s '' * | sed 's/:/=/')
  done
  dessert_messages "gpu messages" 100 'amdgpu|\[drm|drm:|i915|simpledrm|xe 0000|\*error\*'
}
dessert_report_sound() {
  echo "== sound"; cat /proc/asound/cards
  echo "== sound pcm"; cat /proc/asound/pcm
  echo "== sound inputs"; grep '^N: Name' /proc/bus/input/devices | grep -iE 'sof|hda|pch|headphone|mic|hdmi'
  # A model fix in the kernel goes by the chip's id and the "Subsystem Id". "Pin Default" is what the BIOS says of a pin; the values the
  # driver uses instead come after it. The last part shows which converters the speaker pins (0x14, 0x17, 0x21) are joined to.
  echo "== sound codecs"
  for _rc in /proc/asound/card*/codec#*; do
    [ -f "$_rc" ] || continue
    echo "--- $_rc"
    grep -E '^(Codec|Address|Vendor Id|Subsystem Id|Revision Id|Default PCM|Node .*\[Pin Complex\]|  Pin Default)' "$_rc" | head -n 40
    awk '/^Node /{ show = ($2 ~ /^0x(02|03|14|17|21)$/) } show && ++n <= 80' "$_rc"
  done
  echo "== sound pins (HDA_PINS=${HDA_PINS:-})"
  for _rd in /sys/class/sound/hwC*; do
    [ -e "$_rd/user_pin_configs" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" user_pin_configs driver_pin_configs)"
  done
  # A chip the BIOS lists but nobody built in stays UNATTACHED. Its modalias is in "uevent" only, until a driver has it.
  echo "== soundwire (sdw_link_skip_mask=$(cat /sys/module/soundwire_intel/parameters/sdw_link_skip_mask 2>/dev/null))"
  for _rd in /sys/bus/soundwire/devices/*; do
    [ -e "$_rd" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" status) $(grep -s MODALIAS "$_rd/uevent") driver=$(dessert_driver "$_rd")"
  done
  dessert_list "spi devices" "/sys/bus/spi/devices/*" modalias
  dessert_messages "sound messages" 80 'sof|snd_|hdaudio|hda_|hdac|dmic|tplg|topology|dspcfg|audio|tas2[0-9x]+'
  dmesg | grep -v find_sdca_function | grep -iE 'sdw|soundwire|sdca|rt1320|rt721|asoc|cs42l43|cs35l56|cs_dsp|wm_adsp' | tail -n 80
}
dessert_hw_report() {
  [ -n "$L" ] || return 0
  {
    dessert_report_computer
    dessert_report_network
    dessert_report_sensors
    dessert_report_camera_bus_devices
    dessert_report_camera_probe_state
    echo "== video devices (cameras)"
    for _rd in /sys/class/video4linux/*; do [ -e "$_rd" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" name) driver=$(dessert_driver "$_rd/device")"; done
    dessert_report_thermal
    dessert_report_graphics
    dessert_report_sound
    dessert_messages "other driver messages" 250 'iwl[a-z]*|ath1[12]k|qrtr|mhi|mwifiex|usbnet|cdc_|rndis|qmi_wwan|bluetooth: hci|btintel|ipu[0-9]|intel-ipu|ivsc|camera|hid[_-]sensor|intel_ish|ishtp|iio|no config found|unsupported'
    dessert_report_input
    echo "== surface"; (cd "$G/firmware" && ls -l mrvl/pcie8897_uapsta.bin) 2>&1      # its Wi-Fi card's firmware; below, its keyboard
    for _rd in /sys/bus/*/devices/MSHW*; do [ -e "$_rd" ] && echo "${_rd##*/}$(dessert_attrs "$_rd" modalias) driver=$(dessert_driver "$_rd")"; done
    echo "== loaded modules"; lsmod
  } > "$L/hwdetect.txt" 2>&1
  log "hwdetect: report written (hwdetect.txt)"
}
# --- end report ---

# ---- HDA_PINS ----
# HDA_PINS in dessert.cfg says what is wired to the pins of the sound chip, where the BIOS is wrong about it: for silent speakers (issue 56).
#   HDA_PINS="0x14=0x411111f0 0x1b=0x90170110"      pin 0x14 is not used, 0x1b is a built-in speaker
#   HDA_PINS="hwC1D0:0x1b=0x90170110"               only for this chip; otherwise for all but those of HDMI
# The values are the ones that hdajackretask shows on Linux. The driver takes them when it starts anew on the chip ("reconfig"), which it
# only does while nobody uses the card, so before Android. Test: tools/test_hda_pins.sh, with DESSERT_HDA_SYS and DESSERT_HDA_STATE as other
# folders than /sys/class/sound and /dev.
dessert_hda_write() { echo "$2" > "$1"; }
dessert_hda_pins() {
  [ -n "$HDA_PINS" ] || return 0
  _hp_sys=${DESSERT_HDA_SYS:-/sys/class/sound}
  _hp_wait=10                                 # some cards first load firmware
  until ls -d "$_hp_sys"/hwC*D* > /dev/null 2>&1; do
    [ $_hp_wait -gt 0 ] || { log "hwdetect: HDA_PINS is set, but there is no HD-audio codec"; return 0; }
    sleep 1; _hp_wait=$((_hp_wait - 1))
  done
  for _hp_dir in "$_hp_sys"/hwC*D*; do
    _hp_chip=${_hp_dir##*/}
    _hp_id=$(cat "$_hp_dir/vendor_id" 2>/dev/null)
    # stage0 and hook.sh both come here
    _hp_mark=${DESSERT_HDA_STATE:-/dev}/.dessert_hda_pins.$_hp_chip
    [ "$(cat "$_hp_mark" 2>/dev/null)" != "$HDA_PINS" ] || continue
    if [ ! -e "$_hp_dir/user_pin_configs" ]; then
      log "hwdetect: HDA_PINS: $_hp_chip has no user_pin_configs (a kernel without SND_HDA_RECONFIG)"; continue
    fi
    _hp_set=
    for _hp_pin in $HDA_PINS; do
      case $_hp_pin in
        "$_hp_chip":*) _hp_pin=${_hp_pin#*:};;
        hw*:*) continue;;
        *) case $_hp_id in 0x8086*|0x1002*|0x10de*) continue;; esac;;          # HDMI: Intel, AMD, NVIDIA
      esac
      if ! echo "$_hp_pin" | grep -qxE '(0x[0-9a-fA-F]+|[0-9]+)=0x[0-9a-fA-F]{1,8}'; then
        log "hwdetect: HDA_PINS: '$_hp_pin' ignored, it is not like 0x1b=0x90170110"
      elif dessert_hda_write "$_hp_dir/user_pin_configs" "${_hp_pin%=*} ${_hp_pin#*=}"; then
        _hp_set="$_hp_set $_hp_pin"
      else
        log "hwdetect: HDA_PINS: $_hp_chip refused $_hp_pin"
      fi
    done
    [ -n "$_hp_set" ] || continue
    if dessert_hda_write "$_hp_dir/reconfig" 1; then
      log "hwdetect: HDA_PINS: $_hp_chip ($_hp_id) started anew with$_hp_set"
      echo "$HDA_PINS" > "$_hp_mark"
    else
      log "hwdetect: HDA_PINS: $_hp_chip could not start anew: is it in use?"
    fi
  done
}
# ---- end HDA_PINS ----

# A touchscreen or touchpad that was not ready when the kernel asked for its description ("Failed to fetch the HID Descriptor") is never asked
# again and stays dead until a restart. Ask once more here, and again when hook.sh runs this, some seconds later.
dessert_i2c_hid_again() {
  _ib=${DESSERT_I2C:-/sys/bus/i2c}
  [ -e "$_ib/drivers/i2c_hid_acpi/bind" ] || return 0
  for _id in "$_ib"/devices/*; do
    [ -e "$_id/modalias" ] && [ ! -e "$_id/driver" ] || continue
    case $(cat "$_id/modalias") in acpi:*PNP0C50:*|acpi:*ACPI0C50:*) ;; *) continue ;; esac
    echo "${_id##*/}" 2>/dev/null > "$_ib/drivers/i2c_hid_acpi/bind"
    if [ -e "$_id/driver" ]; then log "hwdetect: ${_id##*/} did not answer at first and works now"; else log "hwdetect: ${_id##*/} does not answer"; fi
  done
  return 0
}

dessert_hwdetect() { # SECONDS to wait for devices (15)
  if [ "${HWDETECT:-1}" = 0 ]; then log "hwdetect: off (HWDETECT=0)"; return 0; fi
  if [ -d "$G/firmware" ]; then printf %s "$G/firmware" > $DESSERT_FWPATH; fi
  if dessert_modules_mount && dessert_modopts; then
    dessert_synaptics_intertouch
    dessert_load_soundwire_codecs "before coldplug"
    if dessert_coldplug; then
      # Android cannot load drivers. USB network adapters, modems and phones that are plugged in later need theirs now.
      dessert_need "for USB network devices plugged in later" cdc_ether cdc_ncm rndis_host
      dessert_wait_devices ${1:-15}
      dessert_modcache_save
    fi
  fi
  # Without a driver of its own for the panel's light, the BIOS may offer one.
  [ -n "$(ls /sys/class/backlight 2>/dev/null)" ] || modprobe -q video
  dessert_hda_pins
  dessert_i2c_hid_again
  # stage0 runs this, then hook.sh again in the same shell. The report takes ~1 s (NVMe boot 30: 10.04 -> 10.98 s and again 11.80 ->
  # 12.80 s), so the second call rewrites it only when the set of loaded modules changed since the first.
  _hwm=$(cut -d' ' -f1 ${DESSERT_PROC_MODULES:-/proc/modules} 2>/dev/null | sort | md5sum | cut -c1-32)
  if [ -n "${DESSERT_HW_REPORTED:-}" ] && [ "$_hwm" = "$DESSERT_HW_REPORTED" ]; then
    log "hwdetect: report kept (no driver loaded since it was written)"
  else
    dessert_hw_report; DESSERT_HW_REPORTED=$_hwm
  fi
}
