# Moving to a new Google build

[`lapis/BUILD`](lapis/BUILD) names the Google build that Project Dessert x86 is made for. Some of Google's files are replaced by changed ones, and the scripts
of the start expect things in certain places. A new build can move both. The tools find that out; this page says in which order to use
them, and what they cannot know.

## Steps

**1. Is there one?** `tools/check_new_build.sh` asks Google. A build number you have heard of can be given to it.

**2. Get it.** There are two ways. The update that Google's own laptops get is there first, and it is much smaller:

```sh
tools/ota_check.py --partitions      # what would Google give a laptop with the build we have?
tools/ota_apply.py                   # gets it and writes lapis/parts-NUMBER
```

Every partition is compared with the checksums in the update, before and after. Google is told the build and the kind of device, nothing about you.
The program that applies it is Google's, from a fixed AOSP build (520 MB, once). The other way is the recovery image, once Google has published it:
put its number, version and address into `lapis/BUILD`, move `lapis/parts` out of the way, and

```sh
python3 tools/fetch_google_parts.py recovery.zip lapis/parts
```

`./build.sh`, and so everybody who builds a stick, always needs the recovery image. It accepts only the partitions whose checksums are in `lapis/parts.sha256`.

**3. See what fits.** This changes nothing. `--isa` also looks for instructions the kernel does not know, which takes longer:

```sh
tools/port_build.sh lapis/parts-NUMBER --isa
```

**4. Repair what does not**, with the tables below, until it reports no `FAIL`. For a new SystemUI it also says when to run `tools/patch_sysui_login.py`.

**5. Write the results and try them.**

```sh
tools/port_build.sh --write --product      # with the new partitions in lapis/parts
sh tools/test_port_scripts.sh              # do the scripts find and place the files? PORT_SCRIPTS_PASS
tools/qemu_boot_test.py                    # does it reach the desktop in a virtual computer?
tools/deploy_stick.sh                      # then a laptop: start the stick, choose 2, then 1 (Update)
```

With `PORT_KEEP=1` the unpacked files stay in the docker volume `dessert-port-work` for the next run.

## The replaced files

Each tool finds its place by what the code looks like or by a name the library exports, never by a fixed address. `--write` puts the results and
`usb/patched/MANIFEST` in place. The manifest has the checksum of every Google file that was replaced, and the scripts of the start leave any other file alone.

| File | Made by | If it does not fit |
|---|---|---|
| `libz.so` | `tools/patch_libz_adler.py`: its checksum always takes the plain way | Exit code 3. Look at `adler32_z` with `objdump -d`: a test and a jump in front of the call of the fast version |
| `libcrypto.so` | Our own build of Google's BoringSSL, if it has all that Google's exports (`tools/boringssl_replace.py`) | Google's is newer. Find the commit that added the missing name (`git log -S NAME` in BoringSSL), build it with `BORINGSSL_COMMIT=`, run its test, copy it to `usb/patched/`. Until then `tools/sha_redirect.py` changes Google's: slower, and a `WARN` |
| `libcrypto_httpengine.so` | The same source with `BORINGSSL_FLAVOR=httpengine` (`tools/httpengine_replace.py`) | The same. Without it every download in Google Play is slow |
| `libkm_compat.so` | `tools/patch_km_compat.py`: software keys for all levels of security | Exit code 3. Look at `KeystoreCompatService::getKeyMintDevice`: the level comes in `edx` and is copied |
| `system_ext_manifest.xml` | `tools/port_build.py`: Google's without the three services that need the security chip | A `WARN` names one it did not find |

## What `port_build` says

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

## What only a laptop shows

Start the stick, choose 2 and then 1, start the laptop from its disk, and copy its logs with the stick (2, then 3). In `stage0-dmesg.txt` look for:

- `PATCH-STATUS N applied, 0 not applied`: every file has found its place. `NOT patched` says which one has not, and why.
- `FATAL`: the start ended there. The way Android opens its partitions may have changed.

In `logcat.txt`:

- Programs that end again and again, or "Waited one second for ...": a new service that wants the security chip. `hook.sh` has to take it out of the list.
- `drmhwc`: the display.
- `apex_patch: ... left alone`: a `libcrypto` in a package that nobody knows yet. It only costs time.

`kmsg.log` begins with the kernel's number; make sure it is the one you wanted to test. If Android asks for something the kernel does not have,
compare with Google's version, which `port_build` prints. And try it with SELinux blocking on: Google may have changed the rules for the services we add.

Apps and data stay when the build gets newer. For the way back they have to be erased.

## Afterwards

Commit `lapis/BUILD`, `lapis/parts.sha256`, `usb/patched/`, `usb/libkm_compat.so` and `usb/system_ext_manifest.xml`, and write down in `HANDOFF.md` what was
found. Then it can go out as an update: [`docs/system-update.md`](docs/system-update.md). The laptop takes the system image and our replacements only together.
