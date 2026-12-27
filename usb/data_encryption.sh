# Project Dessert x86: Android's own file encryption on /data (docs/data-encryption.md). Sourced by hook.sh in stage0, installed systems only.
#
# Google's fstab already asks for it (fileencryption=aes-256-xts:aes-256-cts), but Dessert's stage0 mounts /data itself, so init never learns that
# the files are encrypted and vold leaves encryption off. An install made with encryption on has the ext4 feature "encrypt" on DESSERT_DATA (install.sh);
# that bit in the superblock is the only switch. Without it nothing here changes anything.
# With it, init gets the two properties it would have set itself after mounting such a /data; vold then makes and loads the keys ("installkey /data").
# Tests: tools/test_data_encryption.sh (this file's decisions), tools/qemu_encryption_test.py (the whole system).

DESSERT_ENC_SYS=${DESSERT_ENC_SYS:-/sys}
DESSERT_ENC_DEVDIR=${DESSERT_ENC_DEVDIR:-/dev}

dessert_enc_label() { [ "$(dd if="$1" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 53ef ] && dd if="$1" bs=1 skip=1144 count=16 2>/dev/null | tr -d '\000'; }

# The ext4 superblock's s_feature_incompat (offset 96, little-endian) has EXT4_FEATURE_INCOMPAT_ENCRYPT 0x10000: bit 0 of its third byte
dessert_enc_has_feature() {
  [ "$(dd if="$1" bs=1 skip=1080 count=2 2>/dev/null | od -An -tx1 | tr -d ' \n')" = 53ef ] || return 1
  _eb=$(dd if="$1" bs=1 skip=1122 count=1 2>/dev/null | od -An -tu1 | tr -d ' \n')
  [ -n "$_eb" ] && [ $(( _eb & 1 )) = 1 ]
}

# The same partition stage0's find_part picks for /data: on the system's disk ($1 = its partition), by ext4 label, then by GPT name; else by label anywhere
dessert_enc_data_part() {
  _ed=$(basename "$(readlink -f "$DESSERT_ENC_SYS/class/block/${1##*/}/.." 2>/dev/null)" 2>/dev/null)
  if [ -n "$_ed" ]; then
    for _eq in "$DESSERT_ENC_SYS/class/block/$_ed"/*/partition; do
      [ -e "$_eq" ] || continue; _en=${_eq%/partition}; _en=${_en##*/}
      [ "$(dessert_enc_label "$DESSERT_ENC_DEVDIR/$_en")" = DESSERT_DATA ] && { echo "$DESSERT_ENC_DEVDIR/$_en"; return 0; }
    done
    for _eq in "$DESSERT_ENC_SYS/class/block/$_ed"/*/partition; do
      [ -e "$_eq" ] || continue; _en=${_eq%/partition}; _en=${_en##*/}
      grep -qx "PARTNAME=DESSERT_DATA" "$DESSERT_ENC_SYS/class/block/$_en/uevent" 2>/dev/null && { echo "$DESSERT_ENC_DEVDIR/$_en"; return 0; }
    done
  fi
  _ep=$(findfs LABEL=DESSERT_DATA 2>/dev/null); [ -n "$_ep" ] && { echo "$_ep"; return 0; }
  return 1
}

# DEV RCDIR: writes RCDIR/dessert-encryption.rc when DESSERT_DATA was made for encryption
dessert_enc_setup() {
  DESSERT_ENCRYPTED=0
  _edev=$(dessert_enc_data_part "$1") || return 0
  dessert_enc_has_feature "$_edev" || return 0
  cat > "$2/dessert-encryption.rc" <<'RC' || { log "hook: data encryption: cannot write the rc file: Android will not be able to open /data"; return 1; }
# /data is mounted by stage0, so init's mount_all does not report it as encrypted: said here, before mount_all --late and "installkey /data"
on early-init
    setprop ro.crypto.state encrypted
    setprop ro.crypto.type file
RC
  chmod 644 "$2/dessert-encryption.rc"
  DESSERT_ENCRYPTED=1
  log "hook: data encryption: on ($_edev has the ext4 encrypt feature; keys by vold, unlocked with the screen lock)"
}
