# Project Dessert x86 /data checkpoint (lab): while a system update is tried, /data (DESSERT_DATA) runs on a dm-bow device, so a rollback brings
# /data back too, and a set with a new Google build no longer has to be "held" after Android ran it (docs/google-direct-update-study.md,
# docs/system-update.md). Sourced by hook.sh in stage0, NVMe starts only. dessert.cfg: DATA_CHECKPOINT=1 (default) | 0,
# DATA_CHECKPOINT_MIN_MB (default 8192: less free space on /data -> no checkpoint, the try runs as before).
#
#   dessert_dcp_settle   before stage0's fsck and mount: a checkpoint an earlier start left on DESSERT_DATA is undone ("restore": the engine
#                     rolled the set back (update/data-action), or this start tries the same set again after a failed try) or kept
#                     ("commit": every other case; the data on the disk is then the trial's, consistent). installer/bin/dessert-bowrestore.
#   dessert_dcp_arm      on a tried start: wraps stage0's `mount ... $DATA /new/data` once. The wrapper puts a bow target over DESSERT_DATA
#                     (Android's dmctl, as stage0 does for super), mounts /data on it, trims (FITRIM tells dm-bow the free space) and
#                     starts the checkpoint (bow/state 1). sysupdate.sh boot-ok commits it live (bow/state 2) when the set is confirmed.
#
# Records on DESSERTSYS (update/): data-checkpoint = "PART START SIZE SET BOOT MOUNTKEY" of the partition holding a log (written before
# the log exists; MOUNTKEY = ext4's mount count and last mount time right after the bow mount: a log is undone only while the file system
# shows no later mount, so a start without this file in between (an older set, the stick) never gets old blocks written back), data-protected = the tried boots that ran with a checkpoint (sysupdate.sh rolls a new Google build back instead of holding it
# only when every tried boot is listed), data-action = "restore" (sysupdate.sh su_rollback). Log lines "hook: data checkpoint: ...".
#
# Only on disks with 512-byte logical blocks: dm-bow's log then sits in sector 0, which ext4 never uses, so a set without this file (a
# rollback to an older set, the stick) still mounts /data; a later start with this file finds the record and settles the log.
# Tests: tools/test_data_checkpoint.sh (this file's decisions), tools/test_bow_checkpoint.py (dm-bow and the tool, real kernel in QEMU).

DESSERT_DCP_U=${DESSERT_DCP_U:-$G/update}
DESSERT_DCP_TOOL=${DESSERT_DCP_TOOL:-$G/installer/bin/dessert-bowrestore}
DESSERT_DCP_SYS=${DESSERT_DCP_SYS:-/sys}
DESSERT_DCP_DEVDIR=${DESSERT_DCP_DEVDIR:-/dev}

dessert_dcp_log() { log "hook: data checkpoint: $*"; [ -n "$L" ] && echo "$(date '+%F %T' 2>/dev/null) $*" >> "$L/data-checkpoint.txt" 2>/dev/null; }
dessert_dcp_state() { sed -n "s/^$1=//p" "$DESSERT_DCP_U/state" 2>/dev/null | head -n 1; }
dessert_dcp_trying() { [ "$(dessert_dcp_state phase)" = trying ]; }
# ext4 superblock (byte 1024): s_mtime at +44 (u32), s_mnt_count at +52 (u16). On the raw partition: dm-bow's 512-byte log is sector 0.
dessert_dcp_mountkey() { dd if="$1" bs=1024 skip=1 count=1 2>/dev/null | od -An -tu4 -j44 -N4 | tr -d ' \n'; printf '.'; dd if="$1" bs=1024 skip=1 count=1 2>/dev/null | od -An -tu2 -j52 -N2 | tr -d ' \n'; }

# PART START SIZE -> /dev/PART when that partition still has that start and size; else (disks named in another order) the one
# partition with that start and size that holds a dm-bow log
dessert_dcp_dev() {
  _hit() { [ "$(cat "$DESSERT_DCP_SYS/class/block/$1/start" 2>/dev/null)" = "$2" ] && [ "$(cat "$DESSERT_DCP_SYS/class/block/$1/size" 2>/dev/null)" = "$3" ] \
             && [ -b "$DESSERT_DCP_DEVDIR/$1" ]; }
  [ -n "$1" ] && _hit "$1" "$2" "$3" && { echo "$DESSERT_DCP_DEVDIR/$1"; return 0; }
  _f=
  for _q in "$DESSERT_DCP_SYS"/class/block/*; do
    _q=${_q##*/}; _hit "$_q" "$2" "$3" && "$DESSERT_DCP_TOOL" status "$DESSERT_DCP_DEVDIR/$_q" >/dev/null 2>&1 && { [ -z "$_f" ] || return 1; _f=$_q; }
  done
  [ -n "$_f" ] && echo "$DESSERT_DCP_DEVDIR/$_f"
}

dessert_dcp_settle() {
  _rec=$DESSERT_DCP_U/data-checkpoint; _act=$DESSERT_DCP_U/data-action
  [ -f "$_rec" ] || { rm -f "$_act"; return 0; }
  read -r _p _s _z _set _boot _key < "$_rec"
  _d=$(dessert_dcp_dev "$_p" "$_s" "$_z") || { dessert_dcp_log "the recorded partition ($_p) is gone or changed: record dropped"; rm -f "$_rec" "$_act"; sync; return 0; }
  [ -x "$DESSERT_DCP_TOOL" ] || { dessert_dcp_log "dessert-bowrestore missing: a checkpoint on $_d is left as it is"; return 1; }
  _st=$("$DESSERT_DCP_TOOL" status "$_d" 2>&1); _rc=$?
  if [ $_rc = 1 ]; then dessert_dcp_log "no checkpoint left on $_d (committed while running)"; rm -f "$_rec" "$_act"; sync; return 0; fi
  [ $_rc = 0 ] || { dessert_dcp_log "reading $_d failed: $_st"; return 1; }
  _now=$(dessert_dcp_mountkey "$_d")
  if [ "$_now" != "$_key" ]; then _m=commit; _why="/data was mounted without it since (mount key $_now, recorded $_key): keeping the data as it is"
  elif [ "$(cat "$_act" 2>/dev/null)" = restore ]; then _m=restore; _why="the update was rolled back"
  elif dessert_dcp_trying && [ "$(dessert_dcp_state set)" = "$_set" ]; then _m=restore; _why="the try on boot $_boot did not finish: trying again from the data before it"
  else _m=commit; _why="nothing asked to undo it: keeping the data as it is"; fi
  dessert_dcp_log "$_st on $_d (from boot $_boot): $_m ($_why)"
  _o=$("$DESSERT_DCP_TOOL" "$_m" "$_d" 2>&1); _rc=$?
  dessert_dcp_log "dessert-bowrestore $_m: rc=$_rc: $(echo "$_o" | tail -n 3 | tr '\n' ' ')"
  case $_rc in
    0|3) rm -f "$_rec" "$_act"; sync; return 0;;
    *) dessert_dcp_log "FAILED: /data on $_d may be part restored; the next start runs it again"; return 1;;
  esac
}

dessert_dcp_arm() {
  [ "$FROM" = nvme ] || return 0
  dessert_dcp_trying || return 0
  if [ "${DATA_CHECKPOINT:-1}" = 0 ]; then dessert_dcp_log "off (DATA_CHECKPOINT=0): this try runs without one"; return 0; fi
  [ -x "$DESSERT_DCP_TOOL" ] || { dessert_dcp_log "dessert-bowrestore missing: this try runs without one"; return 0; }
  DESSERT_DCP_ARMED=1
  mount() { dessert_dcp_mount "$@"; }
}

# stage0_init.sh: mount -t ext4 -o noatime,nosuid,nodev $DATA /new/data. Anything else passes through.
dessert_dcp_mount() {
  if [ "$DESSERT_DCP_ARMED" = 1 ] && [ $# = 6 ] && [ "$1" = -t ] && [ "$2" = ext4 ] && [ "$3" = -o ] && [ "$6" = /new/data ] && [ -b "$5" ]; then
    unset -f mount; DESSERT_DCP_ARMED=0
    dessert_dcp_start "$4" "$5" && return 0
    command mount "$@"
    return $?
  fi
  command mount "$@"
}

dessert_dcp_find_dm() { # NAME -> sysfs dir of the dm device with that name
  for _b in "$DESSERT_DCP_SYS"/block/dm-*; do
    [ "$(cat "$_b/dm/name" 2>/dev/null)" = "$1" ] && { echo "$_b"; return 0; }
  done
  return 1
}

dessert_dcp_dmctl() { # dmctl (stage0_init.sh) needs /dev, /proc, /sys in the Android root, as stage0 does for super
  command mount --bind /dev /new/dev && command mount --bind /proc /new/proc && command mount --bind /sys /new/sys
  DESSERT_DCP_OUT=$(dmctl "$@" 2>&1); _dr=$?
  umount /new/sys 2>/dev/null; umount /new/proc 2>/dev/null; umount /new/dev 2>/dev/null
  return $_dr
}

dessert_dcp_start() { # OPTS DEV: mount DEV on /new/data through a bow device and start the checkpoint; 1 = not mounted (caller mounts DEV)
  _part=${2##*/}; _s=$(cat "$DESSERT_DCP_SYS/class/block/$_part/start" 2>/dev/null); _z=$(cat "$DESSERT_DCP_SYS/class/block/$_part/size" 2>/dev/null)
  _disk=$(basename "$(readlink -f "$DESSERT_DCP_SYS/class/block/$_part/.." 2>/dev/null)" 2>/dev/null)
  _lbs=$(cat "$DESSERT_DCP_SYS/block/$_disk/queue/logical_block_size" 2>/dev/null)
  [ -n "$_s" ] && [ -n "$_z" ] || { dessert_dcp_log "$2: no partition start/size in sysfs: this try runs without one"; return 1; }
  [ "$_lbs" = 512 ] || { dessert_dcp_log "$2 has ${_lbs:-unknown}-byte sectors (only 512 is supported yet): this try runs without one"; return 1; }
  # Android's dmctl: create NAME TARGET START_SECTOR NUM_SECTORS ARGS (lab 75 left out "0 SIZE" and was refused)
  dessert_dcp_dmctl create dessert-data bow 0 "$_z" "$2" \
    || { dessert_dcp_log "dmctl create dessert-data bow 0 $_z $2 failed: $(echo "$DESSERT_DCP_OUT" | tail -n 2 | tr '\n' ' '): this try runs without one"; return 1; }
  _b=$(dessert_dcp_find_dm dessert-data) || { dessert_dcp_log "no dm device dessert-data after dmctl"; dessert_dcp_dmctl delete dessert-data; return 1; }
  _node=$DESSERT_DCP_DEVDIR/block/${_b##*/}; _mm=$(cat "$_b/dev")
  mkdir -p "$DESSERT_DCP_DEVDIR/block"; [ -b "$_node" ] || mknod -m 600 "$_node" b "${_mm%%:*}" "${_mm##*:}"
  if ! command mount -t ext4 -o "$1" "$_node" /new/data; then
    dessert_dcp_log "mounting /data on $_node failed: removing it, plain mount"; dessert_dcp_dmctl delete dessert-data; return 1
  fi
  _free=$(df -k /new/data 2>/dev/null | awk 'NR == 2 { print int($4 / 1024) }')
  if [ "${_free:-0}" -lt "${DATA_CHECKPOINT_MIN_MB:-8192}" ]; then
    # dm-bow in state 0 passes writes through, but each takes its locked slow path: take it away and mount the plain partition
    dessert_dcp_log "/data has ${_free:-?} MB free (DATA_CHECKPOINT_MIN_MB=${DATA_CHECKPOINT_MIN_MB:-8192}): this try runs without one"
    umount /new/data && dessert_dcp_dmctl delete dessert-data && return 1
    dessert_dcp_log "could not take the bow device away: /data stays on it (pass-through)"
    return 0
  fi
  # the record first: a cut here leaves a record without a log, which the next start drops. The mount key is read through the bow
  # device (it reads the raw partition there, sector 0 aside): the superblock as this mount left it
  sync
  echo "$_part $_s $_z $(dessert_dcp_state set) $N $(dessert_dcp_mountkey "$_node")" > "$DESSERT_DCP_U/data-checkpoint.part" && mv -f "$DESSERT_DCP_U/data-checkpoint.part" "$DESSERT_DCP_U/data-checkpoint" && sync \
    || { dessert_dcp_log "cannot write update/data-checkpoint: this try runs without one"; return 0; }
  _t=$(fstrim -v /new/data 2>&1) || dessert_dcp_log "fstrim: $_t"
  if echo 1 > "$_b/bow/state" 2>/dev/null && [ "$(cat "$_b/bow/state" 2>/dev/null)" = 1 ]; then
    echo "$N" >> "$DESSERT_DCP_U/data-protected"; sync
    dessert_dcp_log "started on $2 via ${_b##*/} for set $(dessert_dcp_state set | cut -c1-12) try $(dessert_dcp_state tries), boot $N (${_free} MB free; $(echo "$_t" | tail -n 1))"
  else
    dessert_dcp_log "bow/state 1 refused: this try runs without one"
  fi
  return 0
}
