#!/bin/sh
# detect_hardware.sh -- what is this computer, and what would usb/dessert.cfg need for it?
#   sh tools/detect_hardware.sh             prints a report
#   . tools/detect_hardware.sh              gives the functions detect_host_hardware (sets the DETECTED_ variables),
#                                           print_hardware_report, and apply_hardware_config CFG (writes them into a dessert.cfg)
# SYSROOT is for the test (tools/test_detect_hardware.sh): a folder in place of /.

# first line of a file, without blanks at the ends
hw_line() { sed -n '1{s/\r//g;s/^[[:space:]]*//;s/[[:space:]]*$//;p;}' "$1" 2>/dev/null; }

# the maker and the name on the box, e.g. "Lenovo IdeaPad Slim 5 14IMH9"
hw_model() {
  hw_dmi=${SYSROOT:-}/sys/class/dmi/id
  if [ ! -d "$hw_dmi" ]; then
    hw_mac=$(sysctl -n hw.model 2>/dev/null) && echo "Apple $hw_mac" || echo "Generic x86 PC"
    return
  fi
  hw_maker=$(hw_line "$hw_dmi/sys_vendor")
  hw_name=
  # Lenovo puts a four-digit number into product_name and the name into product_family; others leave nonsense in one or the other
  for hw_file in product_name product_family product_version product_name; do
    hw_text=$(hw_line "$hw_dmi/$hw_file")
    case $hw_text in
      ''|None|'Default string'|'To be filled by O.E.M.'|'System Version'|'System Product Name'|*Type1ProductConfigId*|*X=Null*) continue;;
      [0-9]*.[0-9]*) case $hw_text in *[!0-9.]*) ;; *) continue;; esac;;      # only a version
      [0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]) hw_name=${hw_name:-$hw_text}; continue;;
    esac
    hw_name=$hw_text; break
  done
  case $hw_maker in
    LENOVO) hw_maker=Lenovo;;
    *) hw_maker=$(echo "$hw_maker" | sed 's/,.*//; s/ [Ii][Nn][Cc]\..*//; s/ [Cc]orporation.*//; s/ [Cc][Oo][Mm][Pp][Uu][Tt][Ee][Rr].*//')
       case $hw_maker in DELL) hw_maker=Dell;; ACER) hw_maker=Acer;; esac;;
  esac
  case $hw_name in
    '') hw_name="${hw_maker:+$hw_maker PC}";;
    *"$hw_maker"*) ;;
    *) hw_name="$hw_maker $hw_name";;
  esac
  echo "${hw_name:-Generic x86 PC}" | tr -s ' \t' ' '
}

# PCI vendor and driver of the graphics chip that Android will draw with: the one with a screen; but never an NVIDIA chip next to another one
hw_graphics() {
  hw_found=
  for hw_card in "${SYSROOT:-}"/sys/class/drm/card[0-9] "${SYSROOT:-}"/sys/class/drm/card[0-9][0-9]; do
    [ -d "$hw_card/device" ] || continue
    hw_this=$(hw_line "$hw_card/device/vendor" | tr A-F a-f)
    hw_this="$hw_this $(basename "$(readlink "$hw_card/device/driver")" 2>/dev/null)"
    hw_points=1
    cat "$hw_card"-*/status 2>/dev/null | grep -qx connected && hw_points=3
    case $hw_this in 0x8086*|0x1002*) hw_points=$((hw_points + 1));; 0x10de*) hw_points=0;; esac
    hw_found="$hw_found$hw_points $hw_this
"
  done
  hw_found=$(echo "$hw_found" | sort -s -r -n -k1,1 | head -1 | cut -d' ' -f2-)
  # without a driver, e.g. on a server
  [ -n "$hw_found" ] || hw_found=$(lspci -n 2>/dev/null | sed -n 's/^[^ ]* 03[08][0-9]: \([0-9a-f]*\):.*/0x\1/p' | sort -r | head -1)
  echo "$hw_found"
}

detect_host_hardware() {
  DETECTED_DEVICE_MODEL=$(hw_model)

  if [ -r "${SYSROOT:-}/proc/cpuinfo" ]; then
    DETECTED_CPU_NAME=$(sed -n '/^model name/{s/^[^:]*:[[:space:]]*//p;q;}' "${SYSROOT:-}/proc/cpuinfo")
    hw_flags=$(sed -n '/^flags/{p;q;}' "${SYSROOT:-}/proc/cpuinfo")
  else                                                        # a Mac
    DETECTED_CPU_NAME=$(sysctl -n machdep.cpu.brand_string 2>/dev/null)
    hw_flags=$(sysctl -n machdep.cpu.features machdep.cpu.leaf7_features 2>/dev/null | tr 'A-Z\n' 'a-z ' | sed 's/avx1\.0/avx/')
  fi
  DETECTED_CPU_AVX=0; case " $hw_flags " in *' avx '*) DETECTED_CPU_AVX=1;; esac
  DETECTED_CPU_AVX2=0; case " $hw_flags " in *' avx2 '*) DETECTED_CPU_AVX2=1;; esac

  # the laptop decides most of it itself when it starts (hook.sh)
  DETECTED_GPU_SW=auto DETECTED_GPU_VK=auto DETECTED_LOAD_I915=auto
  hw_gpu=$(hw_graphics)
  case $hw_gpu in
    0x8086*)
      DETECTED_GPU_VENDOR=Intel DETECTED_GPU_NAME="Intel HD/UHD Graphics"
      case "$hw_gpu $DETECTED_CPU_NAME" in *' xe '*|*Ultra*|*Arc*) DETECTED_GPU_NAME="Intel Xe Graphics / Arc";; esac;;
    0x1002*) DETECTED_GPU_VENDOR=AMD DETECTED_GPU_NAME="AMD Radeon Graphics" DETECTED_GPU_VK=radv;;
    0x10de*) DETECTED_GPU_VENDOR=NVIDIA DETECTED_GPU_NAME="NVIDIA GeForce / RTX" DETECTED_GPU_SW=1 DETECTED_GPU_VK=swiftshader;;
    *) DETECTED_GPU_VENDOR=Generic/Other DETECTED_GPU_NAME="x86 Display Controller";;
  esac

  # the screen's best size comes first in its list
  DETECTED_RESOLUTION=
  for hw_screen in "${SYSROOT:-}"/sys/class/drm/card*-*; do
    [ "$(hw_line "$hw_screen/status")" = connected ] && DETECTED_RESOLUTION=$(hw_line "$hw_screen/modes")
    [ -z "$DETECTED_RESOLUTION" ] || break
  done
  hw_width=${DETECTED_RESOLUTION%%x*}
  DETECTED_DENSITY=320                    # dots per inch as Android sees it: how large everything is drawn
  for hw_step in 2880:240 2560:220 1920:180 1600:160 1366:140; do
    [ "${hw_width:-1920}" -le "${hw_step%:*}" ] && DETECTED_DENSITY=${hw_step#*:}
  done

  # the first disk that is not on USB
  DETECTED_TARGET_DISK=$(lsblk -dnr -o NAME,TYPE,TRAN 2>/dev/null |
    awk '$2 == "disk" && $3 != "usb" && $1 ~ /^(nvme|sd[a-z]$|mmcblk)/ { print "/dev/" $1; exit }')
}

# hw_set CFG NAME VALUE: replace the line, also a commented one, or add it
hw_set() {
  hw_value=$(printf '%s' "$3" | sed 's/[\\&|]/\\&/g')
  if grep -q "^#*$2=" "$1"; then sed -i.bak "s|^#*$2=.*|$2=$hw_value|" "$1" && rm -f "$1.bak"; else printf '%s=%s\n' "$2" "$3" >> "$1"; fi
}

apply_hardware_config() {
  [ -f "$1" ] || { echo "apply_hardware_config: no file $1" >&2; return 1; }
  # the file is read by a shell: nothing in the name may mean something there
  [ -z "$DETECTED_DEVICE_MODEL" ] || hw_set "$1" DEVICE_MODEL "\"$(printf '%s' "$DETECTED_DEVICE_MODEL" | tr -d '"$`\\')\""
  [ -z "$DETECTED_DENSITY" ] || hw_set "$1" DENSITY "$DETECTED_DENSITY"
  [ -z "$DETECTED_RESOLUTION" ] || hw_set "$1" RESOLUTION "\"$DETECTED_RESOLUTION\""
  [ -z "$DETECTED_GPU_SW" ] || hw_set "$1" GPU_SOFTWARE "$DETECTED_GPU_SW"
  [ -z "$DETECTED_GPU_VK" ] || hw_set "$1" GPU_VULKAN "$DETECTED_GPU_VK"
  [ -z "$DETECTED_LOAD_I915" ] || hw_set "$1" LOAD_I915 "$DETECTED_LOAD_I915"
}

print_hardware_report() {
  hw_fit="yes, Dessert can run on it"
  [ "$DETECTED_CPU_AVX2" = 1 ] || hw_fit="NO: Android 17 for PCs does not start without it"
  cat <<REPORT

This computer
  Model       $DETECTED_DEVICE_MODEL
  Processor   ${DETECTED_CPU_NAME:-unknown}
  AVX2        $hw_fit
  Graphics    $DETECTED_GPU_NAME (GPU_SOFTWARE=$DETECTED_GPU_SW GPU_VULKAN=$DETECTED_GPU_VK LOAD_I915=$DETECTED_LOAD_I915)
  Screen      ${DETECTED_RESOLUTION:-none found} (DENSITY=$DETECTED_DENSITY)
  Disk        ${DETECTED_TARGET_DISK:-none found}

REPORT
}

case $0 in detect_hardware.sh|*/detect_hardware.sh) detect_host_hardware; print_hardware_report;; esac
