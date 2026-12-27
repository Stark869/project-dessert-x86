# SELinux blocking (SELINUX_ENFORCE=1 in dessert.cfg, off by default), docs/selinux-enforce.md. Sourced at the end of hook.sh, in stage0.
# Everything here is undone by a restart: the policy is a bind mount and the kernel switch lives in memory. Whatever goes wrong before the
# last line, Android starts the way it always did (SELinux logs, blocks nothing).
#   dessert/selinux.state   "trying KEY N" from a start with blocking on until the next start; "failed KEY N" after a start that did not
#                           finish. KEY covers the rules, this script, the kernel and Google's policy: after a failure blocking stays off until one of
#                           them changes, or the option is turned off for one start.
# Dessert Toolbox's signing certificate (public, tools/apk_cert.py usb/dessert86-updater.apk): only an app signed with it gets the app domain.
DESSERT_SELINUX_CERT=308203ec30820254a00302010202090085306f113204c6d1300d06092a864886f70d01010b050030233121301f0603550403131850726f6a65637420446573736572742078383620617070733020170d3236313231343038343333325a180f32303534303530313038343333325a30233121301f0603550403131850726f6a6563742044657373657274207838362061707073308201a2300d06092a864886f70d01010105000382018f003082018a0282018100d9973908d17314ff227fc6bde1ab3f64923b81640fca8329cea21adfbbbbdc9467b747eb83bdc015f3d5944006a332c3ca306d2a0ccaf74ddc0b81cb2feac3c17c0b6ef5057eacbfba4a206b3e37e873b7cfc477337b201f941cb29238f14f80b21bf246363ecc0ae91ecbd903fdc2bc5f4ab45ebdb30d6e7cb5cca4c3960975f934347a6614f652c462826f6b5f44e7afa0c885c897a195b8b3146a964542a105269123f323bc2817065cfe09099eadf2094356e535aaa5267e4cab785d1faf7fa8f12185106a6e7bc51bfa7d500260184c64f2013af6dedfa880faec911e0be88d7256c065880cfc55313ce347c001ba14cc67b2e9587b301e879ca51e6557f3358ead0353138e28fc5d50191382861527b7c0664a22e922a689bc9fe540d55d273714fc7f6e0e256ba2796a958723b8b3222316e495e8cdf10e0ac0f56ac8aa79a520f20c43db4d1f434ab56f98eac7a0edf9984e100519946fb6fcd9a025e568ff2c16cadd7828020b170ca772d47e5c061c12c531ff928cee07f44a096b0203010001a321301f301d0603551d0e0416041458815b8edf95052b85d45fb70b908e157527fa54300d06092a864886f70d01010b05000382018100492bca1df84067331d9b3c0f1b11560058db51a727204f8ea47b9f714661578fc003ff4663d0488f8ad1d04d9975aee999b4144acfd91499d1cc4c59bbaf2832f09899c4641552b8393ab8901b6aa582b9815dc1676e8c11a32f462b37b2b8754c6800dd65b58487594a79512171908a8d753e08b51eb0c9f4b0126df79a0558c37dac5b4eebda4e1f9aeec167fe944ba941255551b74ddcb3f356d1355acbfa20f60c0565333ec9177c2f685aa0eb46f161663e0f7b7098d22790cacff97106a8e59db412d0677444999b604860ef2291bcbc41a5a75e87cfd7985ec1a08fd8b61ecf9762d475c3ca91d19295c6988dcb063a88b4aa7b004b58f9888d602264e7d92e2d21914198e5e774e7dbe1f81124de5d33031f1f0976b44bc2e8eda25ce11f5e3a1e5cec5279f20e66ed2d57ca529f79c4d35751e4ce43b2093bae12a5f2c9c6cb5f9382434656bfa2c3654b50c4bb97fedc5dd25c9b39fbaac81bb2c9cc1eb3d26bee1534ecf37a0298256265386f0ba528b8959e178602c1dba27209
dessert_selinux_key() { # $1 = Android root
  { cat "$G/selinux_enforce.cil" "$G/selinux_enforce.sh" "$1"/system/etc/selinux/plat_sepolicy_and_mapping.sha256 "$1"/vendor/etc/selinux/precompiled_sepolicy 2>/dev/null
    uname -rv; } | sha256sum | cut -c1-16
}
dessert_selinux_compile() { # $1 = Android root, $2 = output, in /dev; Google's own compiler, the way init calls it
  _v=$(sed -n '1{s/[^0-9]//g;p;}' "$1/vendor/etc/selinux/plat_sepolicy_vers.txt")
  [ -n "$_v" ] || { echo "no plat_sepolicy_vers.txt"; return 1; }
  set -- "$1" "$2" /system/etc/selinux/plat_sepolicy.cil "/system/etc/selinux/mapping/$_v.cil" /vendor/etc/selinux/plat_pub_versioned.cil /vendor/etc/selinux/vendor_sepolicy.cil
  for _f in "$3" "$4" "$5" "$6"; do [ -f "$1$_f" ] || { echo "missing $_f"; return 1; }; done
  for _f in "/system/etc/selinux/mapping/$_v.compat.cil" "/system/etc/selinux/plat_sepolicy_genfs_$(tr -dc 0-9 < "$1/vendor/etc/selinux/genfs_labels_version.txt" 2>/dev/null).cil" /system_ext/etc/selinux/system_ext_sepolicy.cil \
            "/system_ext/etc/selinux/mapping/$_v.cil" "/system_ext/etc/selinux/mapping/$_v.compat.cil" /product/etc/selinux/product_sepolicy.cil \
            "/product/etc/selinux/mapping/$_v.cil" /odm/etc/selinux/odm_sepolicy.cil; do
    [ -f "$1$_f" ] && set -- "$@" "$_f"
  done
  _root=$1; _out=$2; shift 2
  # The compiler writes to /dev: Android's own is an empty read-only folder until switch_root, so lend it ours.
  mount --bind /dev "$_root/dev" || { echo "cannot lend /dev"; return 1; }
  LD_LIBRARY_PATH=/system/lib64/bootstrap:/system/lib64 chroot "$_root" /system/bin/bootstrap/linker64 /system/bin/secilc -m -M true -G -N \
    -c 30 -o "$_out" -f /dev/null "$@" /dev/.dessert-selinux/dessert.cil 2>&1 | tail -5
  umount "$_root/dev" || umount -l "$_root/dev"
  [ -s "$_out" ]
}
dessert_selinux_enforce() { # $1 = Android root
  _st=$G/selinux.state; _p=${DESSERT_ENFORCE_PARAM:-/sys/module/kernel/parameters/dessert_selinux_enforce}
  if [ "${SELINUX_ENFORCE:-0}" != 1 ]; then [ ! -f "$_st" ] || rm -f "$_st"; return 0; fi
  if [ ! -w "$_p" ]; then log "hook: selinux: blocking NOT on: this kernel cannot turn it on"; return 0; fi
  # Running from the stick: /data is in memory and its folders have no labels, so apps would be refused their own files.
  if [ "${FROM:-nvme}" != nvme ]; then log "hook: selinux: blocking NOT on: not an installed system"; return 0; fi
  if [ ! -f "$G/selinux_enforce.cil" ]; then log "hook: selinux: blocking NOT on: selinux_enforce.cil missing"; return 0; fi
  if [ -f "$G/update/state" ]; then log "hook: selinux: blocking NOT on for this start: an update is being tried"; return 0; fi
  _key=$(dessert_selinux_key "$1"); read -r _s _k _n 2>/dev/null < "$_st" || _s=
  # The boot it was tried in still has its log folder and never reached boot_completed: that start failed (or was switched off half-way).
  # Or it did, and Android's core process then crashed twice or more: as good as not started.
  if [ "$_s" = trying ] && [ -d "$G/logs/boot-$_n" ]; then
    _c=$(cat "$G/logs/boot-$_n"/crash.txt* 2>/dev/null | grep -acE '>>> (system_server|zygote64|surfaceflinger) <<<|FATAL EXCEPTION IN SYSTEM PROCESS' || true)
    if [ ! -f "$G/logs/boot-$_n/boot-completed" ] || [ "${_c:-0}" -ge 2 ]; then _s=failed; echo "failed $_k $_n" > "$_st"; sync; fi
  fi
  if [ "$_s" = failed ] && [ "$_k" = "$_key" ]; then
    log "hook: selinux: blocking NOT on: the start with it on (boot-$_n) did not finish or kept crashing; turn SELINUX_ENFORCE off for one start to try again"; return 0
  fi
  _d=/dev/.dessert-selinux; mkdir -p "$_d" && cp "$G/selinux_enforce.cil" "$_d/dessert.cil" || { log "hook: selinux: blocking NOT on: no work folder"; return 0; }
  if ! _o=$(dessert_selinux_compile "$1" "$_d/policy"); then
    log "hook: selinux: blocking NOT on: the policy did not compile: $(printf '%s' "$_o" | tr '\n' ' ' | cut -c1-300)"; rm -rf "$_d"; return 0
  fi
  mkdir -p /tmp/selinux && mv "$_d/policy" /tmp/selinux/policy; rm -rf "$_d"
  _i=$1/system/etc/init; _e=$1/system/etc/selinux
  if ! _o=$(dessert_selinux_files "$1" 2>&1); then
    log "hook: selinux: blocking NOT on: could not put the files in place: $(printf '%s' "$_o" | tr '\n' ' ' | cut -c1-200)"
    # All or nothing: Google's policy knows none of our domains, so nothing may keep naming them.
    for _f in "$1/vendor/etc/selinux/precompiled_sepolicy" "$_e/plat_seapp_contexts" "$_e/plat_mac_permissions.xml"; do
      if grep -q " $_f " /proc/mounts; then umount "$_f"; fi
    done
    rm -f "$_i/dessert_selinux.rc"; [ ! -s /tmp/selinux/dessert.rc ] || cat /tmp/selinux/dessert.rc > "$_i/dessert.rc"
    return 0
  fi
  # Not part of dessert.rc: single exec lines in Google's own init files (bind mounts hook.sh made). One that stays as it is only runs blocked.
  for _f in $(grep -rl 'u:r:shell:s0.*/postinstall/' "$_i" "$1/vendor/etc/init" 2>/dev/null); do
    sed '/\/postinstall\//s/u:r:shell:s0/u:r:dessert:s0/' "$_f" > /tmp/selinux/rc && cat /tmp/selinux/rc > "$_f" || log "hook: selinux: $_f keeps the shell label"
  done
  echo "trying $_key $N" > "$_st"; sync
  if echo 1 > "$_p" 2>/dev/null && [ "$(cat "$_p")" = 1 ]; then log "hook: selinux: blocking ON (policy $(wc -c < /tmp/selinux/policy) bytes, key $_key)"
  else rm -f "$_st"; log "hook: selinux: blocking NOT on: the kernel refused (our policy is loaded, it only logs)"; fi
}
dessert_selinux_files() { # $1 = Android root; the policy, the domains of Dessert's services and of the Toolbox app, and the device labels
  _t=/tmp/selinux
  cp "$_i/dessert.rc" $_t/dessert.rc && sed 's/u:r:shell:s0/u:r:dessert:s0/' $_t/dessert.rc > $_t/rc || return 1
  # Toolbox in its own app domain (selinux_enforce.cil): without it, it could not reach the updater service. Android refuses its whole app
  # list, and does not start, when a line names an app without the seinfo that its signature gives it.
  sed "s#<policy>#&<signer signature=\"$DESSERT_SELINUX_CERT\"><seinfo value=\"dessert\"/></signer>#" "$_e/plat_mac_permissions.xml" > $_t/mac || return 1
  grep -q 'seinfo value="dessert"' $_t/mac || { echo "no <policy> in plat_mac_permissions.xml"; return 1; }
  # Game Bar the same: it connects to its helper's socket (domain dessert) and reads the CPU's sensors.
  { cat "$_e/plat_seapp_contexts" && for _a in updater gamebar; do
      echo "user=_app seinfo=dessert isPrivApp=false name=org.dessert86.$_a domain=dessert_app type=app_data_file levelFrom=all"; done; } > $_t/seapp || return 1
  chmod 644 $_t/mac $_t/seapp $_t/policy
  mount --bind $_t/policy "$1/vendor/etc/selinux/precompiled_sepolicy" && mount --bind $_t/seapp "$_e/plat_seapp_contexts" \
    && mount --bind $_t/mac "$_e/plat_mac_permissions.xml" || return 1
  cat $_t/rc > "$_i/dessert.rc" && printf 'on early-init\n    restorecon_recursive /dev\n' > "$_i/dessert_selinux.rc"
}
