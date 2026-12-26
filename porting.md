# Porting Project Dessert x86 to a new Google build

Google's lapis build is pinned in [`lapis/BUILD`](lapis/BUILD) (currently `17068098`, `CL3B.260622.301.R2`, made from Google's delta OTA before its recovery image was published). A new build changes the
files our patches were made from. This page is the whole procedure; the tools do the mechanical parts and say what a person
has to look at.

```sh
tools/check_new_build.sh            # is there a newer lapis build? (also: tools/check_new_build.sh <build id you heard about>)
# edit lapis/BUILD (BUILD_ID, VERSION, URL); lapis/recovery.zip.sha256 is optional (see below), then:
rm -rf lapis/parts && python3 tools/fetch_google_parts.py recovery.zip lapis/parts   # or the delta, below
tools/pin_parts.sh                  # lapis/parts.sha256: the partitions build.sh accepts (port_build.sh --write also does it)
tools/port_build.sh --isa           # DRY RUN: re-patch, check anchors, scan for unsupported instructions. Touches nothing.
tools/port_build.sh --write --product   # when it says 0 FAIL: writes usb/patched/*, usb/libkm_compat.so, usb/system_ext_manifest.xml, usb/patched/MANIFEST, lapis/parts.sha256
tools/patch_sysui_login.py SystemUITitan.apk   # new SystemUI (port_build.sh warns): the PIN page on monitors without HDCP, usb/patched/sysui-login.patch
sh tools/test_port_scripts.sh       # the boot scripts' patch logic under the stick's busybox: PORT_SCRIPTS_PASS
tools/deploy_stick.sh               # then boot the stick, choose 1 (Update), read stage0-dmesg.txt (below)
```

**Faster: Google's delta update instead of the recovery image.** A Googlebook gets new builds as OTA packages; the same
packages work here, and Google's update server offers a build before its recovery image is published:

```sh
tools/ota_check.py --partitions     # what Google offers lapis/parts' build: delta or full, size, target build, partition hashes
tools/ota_apply.py                  # downloads that package (16833189 -> 17068098: 120 MB), writes lapis/parts-<new build>
tools/port_build.sh lapis/parts-17068098 --isa   # dry run on the new set, as above
```

`ota_apply.py` checks every source partition's sha256 against the one the delta was made from before it writes anything, and
every result against the payload's own hash. The patching is AOSP's `ota_extractor` (update_engine code) from a pinned AOSP
CI `otatools.zip` (~520 MB once, cached in `build/ota/`), run in the dessert-erofs container with no network. `ota_check.py`
sends only the build fingerprint, build time and device name (no IMEI, MAC or serial; `tools/test_ota_tools.py` checks
that). `./build.sh` needs no checksum of the recovery image: it checks every partition it extracts against
`lapis/parts.sha256` (sizes and sha256 of the six partitions, `tools/pin_parts.sh`), which a delta-made `lapis/parts` gives as
well as the full image. A sha256 in `lapis/recovery.zip.sha256` is checked too when one is there. The image itself must be on
dl.google.com before `./build.sh` can make a stick (Google published 17068098's hours after its delta); laptops with the Updater
take Google's delta and need only the signed delta list (`tools/google_delta_feed.py`).

`PORT_KEEP=1 tools/port_build.sh ...` keeps the unpacked build in a docker volume (`dessert-port-work`), so re-runs skip the unpacking.
`docker volume rm dessert-port-work` forgets it.

## What is generated, and how it finds its place

Nothing is located by address or pinned by hash in a script any more. Patchers find their site by pattern or exported symbol,
and the scripts on the stick read [`usb/patched/MANIFEST`](usb/patched/MANIFEST), which `port_build.py` writes.

| Substitution | Tool | How it finds the site | If it finds nothing |
|---|---|---|---|
| `libz.so` (system, vendor): `adler32_z` stays on its plain loop | `tools/patch_libz_adler.py` | the exported `adler32_z`, then the jump between the "SIMD is on" test and the call of the helper | exit 3; read `adler32_z` in `objdump -d` |
| `libcrypto.so` (system, vendor, every APEX copy): our source-built BoringSSL `usb/patched/libcrypto.so`, one file for all | `tools/boringssl_replace.py` | `tools/boringssl-android/compare_exports.py`: every Google export present with the same type/size, same NEEDED and SONAME | falls back to `tools/sha_redirect.py` (WARN). For a new Google build, rebuild with `BORINGSSL_COMMIT=` set to the upstream commit whose exports match (`git log -S<new symbol>` in boringssl.googlesource.com), run `qemu_test.py`, copy `build/boringssl/libcrypto.so` to `usb/patched/` |
| `libcrypto_httpengine.so` (tethering APEX; Cronet's own BoringSSL, 323 exports under the version `INTERSECTED_SYMBOLS`): `usb/patched/libcrypto_httpengine.so`, our source-built BoringSSL of the `httpengine` flavour (`BORINGSSL_FLAVOR=httpengine tools/boringssl-android/build.sh`) | `tools/httpengine_replace.py` | `compare_exports.py`: every export with the same type, object size and symbol version, same SONAME, nothing extra NEEDED | exit 3, FAIL: Cronet TLS (every download in Play, Chrome-based apps) runs on the kernel emulator again |
| (fallback) `libcrypto.so`: the SHA-NI functions jump to the plain ones | `tools/sha_redirect.py` | function limits from the unwind tables; the plain version uses the same constants and no vector register | exit 3 with `UNMATCHED` and the addresses |
| `libkm_compat.so`: software KeyMint for every security level | `tools/patch_km_compat.py` | the exported `KeystoreCompatService::getKeyMintDevice`, where it copies its level (`edx`) to another register | exit 3; read the function in `objdump -d` |
| `system_ext_manifest.xml`: VINTF without the Trusty KeyMint/RKP/SecureClock `<hal>`s | `port_build.py` | removes those three blocks from Google's own manifest, so it is always in sync with the build | WARN names the HAL that is no longer declared |

On the device, `hook.sh` (`dessert_bind_patches`), `early_patch.sh` and `apex_patch.sh` bind a patched file only over a file whose sha256 is
the one recorded in the MANIFEST, so a stale patch is never bound over a different library. They now log why when they do not:

```
hook: /new/system/lib64/libz.so NOT patched (original is 77f1..., patch was made for 371f...: run tools/port_build.sh)
hook: PATCH-STATUS 4 applied, 1 not applied
```

`PATCH-STATUS N applied, 0 not applied` in `stage0-dmesg.txt` is the one line that says a build is fully patched.
`apex_patch: ... left alone (sha256 ...)` lists APEX copies of libcrypto that no patch covers.

## Reading the `port_build` output

| Line | Meaning | What to do |
|---|---|---|
| `OK ... same as in usb/` | the tool made exactly the file we ship | nothing |
| `OK ... DIFFERENT from the one in usb/` | Google's file changed and the patch still fits | nothing, `--write` saves it |
| `FAIL <library>` | the patch does not fit any more; nothing is written | the table above says where to look |
| `WARN ... sha_redirect` | our BoringSSL lacks something this build needs | build a newer one (the table above) |
| `WARN expected: ... GONE` | something a start script relies on moved; the line lists similar names | change `hook.sh` and `usb/port_anchors.txt` together. A security-chip service that is no longer hidden stops the start ("Waited one second for ...") |
| `FAIL expected: ... NEW` | a library `hook.sh` knows by checksum changed | the line says what to redo. Without it, AMD and older Intel laptops have no graphics driver |
| `WARN Google changed ...` | a file that ours was made from | compare it with `usb/audio/` or `hook.sh`, take over what matters, then `--write` |
| `FAIL <partition>: <feature> ... not emulated` | instructions nobody used before | add them to `kernel/isa_emu_patch/`, or keep the programs from choosing them |
| `INFO ... Google's own copy stays` | an APEX package with a libcrypto ours does not fit | nothing, it is only slower |

## What no tool can check (needs the laptop)

1. SELinux: `dessert.rc` names `u:r:shell:s0` and `u:r:hal_gatekeeper_default:s0`; a policy change would make init refuse a service.
2. First-stage init expectations of the new build (dm-linear layout, `super.layout`, bootdisk/vbmeta faking).
3. New Trusty-backed or GSC-backed services that did not exist before (they show up as a hang waiting on one).
4. Kernel: the vendor/system DLKMs are for Google's kernel and are not used, but the userspace may need newer kernel features
   than our android17-6.18-lts tree (`port_build` prints Google's kernel version for comparison).

Boot once, choose **1 (Update)** from the stick on the installed system to collect the logs, and read, in this order:
`stage0-dmesg.txt` (`PATCH-STATUS`, `hook:` lines, `FATAL`), `kmsg.log` (confirm `Linux version ... #N`), `logcat.txt` (crash loops, `drmhwc`).
Data carries over to a newer build; going back to an older one needs a data wipe.

## After a successful port

* Commit `usb/patched/`, `usb/libkm_compat.so`, `usb/system_ext_manifest.xml`, `lapis/BUILD`, `lapis/parts.sha256` (and `lapis/recovery.zip.sha256` when known).
* Add a dated line to `HANDOFF.md` (build id, what the tool reported, what the laptop showed).
* To ship the port to installed laptops without the stick: push the port commit, then `tools/publish_system_update.sh --key KEY.pem --tree <stick's dessert/>`
  (the laptops' app finds it on GitHub; the new `super.img` comes from the stick or, with the app's experimental setting, from Google's own
  download, which `tools/super_parts.py` checks is possible: see `docs/system-update.md`). For a bundle to copy by hand:
  `tools/make_system_update.sh build --key KEY.pem --tree <stick's dessert/> --commit <the port commit> --base <the last bundle's manifest>`
  ([`docs/system-update.md`](docs/system-update.md)). The bundle carries `super.img`, `super.layout` and the patches of the same commit; the laptop
  refuses it if `super.img` is another build than `patched/MANIFEST` names.
* `usb/make_super.py`, `tools/make_dessert86_image.sh` and the installer need no change: they take whatever is in `lapis/parts`.
