# Study: installing a new Google build straight from Google (no lab update)

2026-12-10, lab branch. Question from the owner: when Google releases a new Googlebook OS build (the Updater's alert, lab 74),
can the laptop install it by itself, without us porting it and publishing a lab update?

**Short answer: yes, for most builds, in two phases.** Our last four ports were almost only new hashes, and the laptop has
everything it needs to trust Google's update without our signature. What it cannot do is the rare real port (a patch that no
longer fits, a new Trusty service, a new CPU instruction). For those it must stop and wait for us, as it does today.

## 1. What a port changed, build by build

| Port | Patched binaries (`usb/patched/*`, `libkm_compat.so`) | `patched/MANIFEST` | Other |
|---|---|---|---|
| 16658739 → 16693588 (R4 → R5) | unchanged | build line only | – |
| 16693588 → 16833189 | unchanged | build line only | – |
| 16833189 → 17068098 | unchanged | build line + the fstab watch hash (`errors=panic` dropped, a WARN). Corrected 2026-12-10: the libcrypto originals did not change (`git diff a74fcbe~1 a74fcbe`; the laptop's port check agrees) | `DESSERT_VKINTEL_SHA` pin in hook.sh (software rendering only) |

The patched files themselves never changed. Every port was: check that the patches still fit, then write down the new
hashes. A machine can do that. Two of three ports were nothing but the build line.

## 2. Why the laptop cannot do it today

1. **Trust.** Boot (`sysupdate.sh`) installs only a set signed with our key. The set's `system.manifest` names `super.img`'s
   sha256 and the Google build, and `patched/MANIFEST` must name the same build (`SU_PAIRED`). A `super.img` the laptop builds
   for a build we never signed is refused.
2. **Target hashes.** The app's Google-delta path (`GoogleDelta`) takes each partition's expected sha256 from our signed feed
   (`google_part` lines). For an unpublished build there is no feed entry.
3. **Patches are hash-pinned.** `hook.sh`/`early_patch.sh`/`apex_patch.sh` bind a patch only over the exact original in
   `patched/MANIFEST`. With a new original, the patch is skipped (`NOT patched`). Without the libkm_compat patch, KeyMint waits
   on Trusty and boot hangs.

## 3. What the laptop already has

* **Google's update and how to apply it:** the check-in offer (lab 74), the delta download (ota-hosts lift), and
  `ota_extractor` in `dessert/installer/ota`. Lab 71 built 17068098 this way on the laptop, byte for byte.
* **Google's signing certificate:** `system/etc/security/otacerts.zip` is in the running system image, and that image came
  from a set we signed. Google signs each OTA payload's metadata, which lists every partition's new size and sha256.
  Verifying that signature against otacerts gives a trust chain: our signed set → Google's cert → Google-signed
  partition hashes → the new `super.img`. No new key is needed.
* **RSA in shell:** `su_verify_sig` already checks RSA with `bc` at boot. Google's payload signature is the same maths
  (RSA-SHA256, 2048 or 4096 bit).
* **A `super.img` layout in Java** (`SuperImage`, the Java `make_super.py`), deterministic. A laptop that builds the new
  `super.img` itself gets the same bytes our later official update would ship, so it converges back to the published channel.
* **Rollback for early failures:** a tried set that never reaches `boot-ok` is rolled back. **Not for data:** after Android
  has run a new Google build, rollback is held because `/data` may have been upgraded (`docs/system-update.md`, limits).
  But Google's own fstab already asks for `checkpoint=block` on `/data`, and our kernel has `CONFIG_DM_BOW=y`, so Android's
  userdata checkpoint (commit at `boot-ok`, else undo) is within reach.

## 4. Design: "Install Google build N" on the laptop

**Phase 1: builds where only hashes change** (R4→R5 and R5→16833189 would have gone through).

1. **App:** the Googlebook OS card gets "Install build N from Google" when the alert found a delta from the running build.
   It downloads the delta and reads its payload metadata and signature.
2. **Root service, new `google-direct` action.** Everything is checked by root, not the app (the app is an untrusted uid):
   * the payload metadata's signature against `otacerts.zip` of the *running* system;
   * `pre-build` = the running fingerprint; same Android release and branch (`CL3B.260622.*`), newer build id;
   * applies the delta (`ota_extractor`, as today) and checks each partition against the **signed payload's** sha256
     instead of our feed's;
   * makes `super.img` + `super.layout` (`SuperImage`).
3. **Port check on the laptop** (a small `port_build`): root mounts the new partitions read-only and checks:
   * every `patched/MANIFEST` original. Same hash: keep. Changed: **stop** in phase 1;
   * the anchors hook.sh depends on (the VINTF fragments it hides, the Trusty services, dessert.rc's SELinux domains) are
     still where they were;
   * the watched files (audio configs, fstab) are unchanged;
   * GPU pins, only when this laptop uses software rendering (the 7320 does not, so 17068098's pin would not block it).

   Any **stop** keeps the current system and says "build N needs a Project Dessert x86 port", which is the alert we have now.
4. **Stage a local set:** the committed signed set, plus the new `super.img`, `super.layout`, and a rewritten
   `patched/MANIFEST` (build line and hashes) and `system_ext_manifest.xml` (Google's new one minus the three Trusty
   `<hal>` blocks, as `port_build.py` does). It also carries the "Google proof": the payload metadata and signature.
5. **Boot (`sysupdate.sh`) accepts a set of a new kind, `local-google`,** only if:
   * every non-Google file is byte-identical to the committed signed set;
   * the Google proof verifies against otacerts (bc RSA);
   * each partition in `super.img` has the signed payload's sha256.

   It is then tried, committed and rolled back like any set. The app's audit shows "Google build N, installed directly
   from Google" (a new `published` state, not "modified").
6. **Data safety:** before the restart, start Android's userdata checkpoint (`vdc checkpoint startCheckpoint 1`). The
   existing `boot-ok` service commits it (`vdc checkpoint commitChanges`). A failed try then rolls back both the system and
   `/data`, which removes the "held, needs the stick" case.

**Phase 2: re-make patches on the laptop** (17068098 would have gone through).

* libcrypto: our BoringSSL replaces every copy whole. Port `compare_exports.py`'s check (every Google export present, same
  type and size, same NEEDED and SONAME) to Java. If it passes, record the new original hash. 17068098 needed exactly this.
* libkm_compat: `patch_km_compat.py` is one instruction found from an exported symbol. Port it to Java.
* libz: `patch_libz_adler.py` is a byte-pattern patch. Port it to Java, or skip the patch (the kernel's ISA emulator handles
  the instruction; the patch only avoids its cost).

**Phase 3, still ours:** new Trusty/GSC services, SELinux changes, new CPU instructions (`isa_scan` is too heavy for the
laptop), a new Android release or branch. The laptop stops in step 3 and the alert stays.

## 5. Risks and limits

* **No QEMU boot test before install.** For 17068098, `qemu_boot_test.py` caught a zygote crash loop on the
  software-rendering path. Phase 1 mitigates this by stopping on any changed anchor the laptop uses. The rest is covered
  by try + rollback, and only safely with the `/data` checkpoint.
* **No ISA scan.** A build that uses a new instruction family would crash (SIGILL) and roll back.
* **Checkpoint not proven here:** `/metadata`, vold's checkpoint, and our stage0 handling of `dm-bow` all need a hardware
  test first.
* **Size:** the delta needs about 4 GB free on `/data` and about 3.8 GB on DESSERTSYS, as the Google-delta path needs today.

## 6. Alternative: automate our side instead

Leave the laptop as it is, and let the PC run the port unattended when the alert fires:
`check_new_build.py` → `ota_apply.py` → `port_build.sh --isa` → `qemu_boot_test.py`. If that gives 0 FAIL, 0 WARN and a
hash-only diff, it commits and publishes a lab update with the lab key. This reuses every check we have (ISA scan, QEMU
boot) and needs very little new code. But it still makes a lab update, and the PC (or CI holding 4 GB of Google
partitions and the lab key) must be on.

## 6b. The /data checkpoint: what Project Dessert x86 does today (checked 2026-12-10)

* **Android's checkpoint never runs here.** `stage0_init.sh` mounts `/data` itself: plain ext4 made without the encrypt
  feature, on DESSERT_DATA. `hook.sh`'s fstab overlay then replaces Google's `/data` line with
  `LABEL=dessert-data-mounted-by-stage0`. So fs_mgr/vold never see `checkpoint=block`, and `vdc checkpoint ...` has nothing
  to act on.
* **The kernel has what's needed:** `CONFIG_DM_BOW=y`, `CONFIG_DM_SNAPSHOT=y`, `CONFIG_DM_USER=y`. Stage0 already runs
  Android's `dmctl` (`stage0_init.sh` `dmctl()`, linear targets for super).
* **Options:**
  * **A. Let Android mount `/data` again** (fstab line → DESSERT_DATA with `checkpoint=block`; strip `fileencryption`, and
    strip `formattable`, which would let fs_mgr format a `/data` it cannot mount). Uses Android's own tested code
    (`vdc checkpoint startCheckpoint/commitChanges`, restore in fs_mgr). Changes the mount path of every laptop, and
    Android's retry counter must be lined up with `SYSUPDATE_ATTEMPTS`.
  * **B. dm-bow in stage0** (recommended): only while a set with a new Google build is being tried, stage0 puts a `bow`
    target over DESSERT_DATA, mounts `/data` on it, and starts the checkpoint (`bow/state` 1).
    * `boot-ok` commits it (`bow/state` 2).
    * A failed try makes the next stage0 restore the blocks before mounting, with a small static tool: a port of vold's
      `cp_restoreCheckpoint`, about 200 lines of C. This fits our try/rollback in stage0, and normal starts are unchanged.
  * **C. dm-snapshot with the COW on DESSERTSYS:** rejected. The first start of a new build recompiles apps (GBs of writes),
    which would not fit.
* **Test path:** QEMU with our kernel (`kernel/isa_emu_test/run_qemu.py`) and a scratch ext4 image. Write, fail the try,
  restore, compare hashes. Then the laptop, after a backup of DESSERT_DATA.

**Status 2026-12-10: option B is built (lab).** `usb/data_checkpoint.sh` (hook.sh), `tools/dessert_bowrestore.c` →
`usb/installer/bin/dessert-bowrestore`, and in sysupdate.sh: `su_rollback` writes `data-action`, `boot-ok` commits live, and a
fully protected trial is no longer held. QEMU with the shipped kernel:
* `tools/test_bow_checkpoint.py`: restore, a cut restore, commit by the tool, commit by state 2, a corrupt log rolled forward,
  and a 4K-sector disk;
* `tools/test_data_checkpoint.py`: rollback, a failed try retried, confirmed by boot-ok, a plain mount in between (kept, not
  restored), and low space.

On the laptop it starts with the next tried update (lab 75 itself). Look for `hook: data checkpoint:` lines and
`logs/boot-N/data-checkpoint.txt`.

## 6c. Phase 1 progress

**Step 1, Google's proof (done 2026-12-10, lab, not yet in a published update).** Checked on Google's real
16833189 → 17068098 delta:
* the proof is `payload_metadata.bin` (header + manifest + metadata signature; its offset and size are in the zip's
  `ota-property-files`), 945 KB;
* the key is otacerts.zip's single certificate (`LapisMPKeys/releasekey`, RSA-2048, e = 3). The signature data is padded to
  512 bytes, and `unpadded_signature_size` says 256;
* the metadata signature verifies, and the signed `system` sha256 equals our `lapis/parts/system_a.img`. The signed manifest
  carries every partition's old and new size and sha256 and `max_timestamp` (downgrade check). That's all phase 1 needs,
  without our feed's `google_part` lines.

Code:
* `usb/google-ota.pub` (`tools/google_ota_key.sh`, shipped in our signed set);
* `sysupdate.sh google-proof` (`su_google_proof`: bc RSA as for our own signature, an awk protobuf reader; about 1 s in busybox);
* `core/GoogleProof.java`.

`tools/test_google_proof.sh`: 21 cases, and shell and Java must agree on each (good with e = 3, e = 65537/4096, padded,
two signatures; refused for a wrong key, a changed manifest or signature, bad sizes, version 3, a bad magic, a duplicate or
bad partition, a short hash, no partitions, no timestamp; unknown fields skipped), plus Google's real proof when it is on
the PC.

**Step 2, the Google delta without our feed (done 2026-12-10, lab, PC-tested).** `GoogleDelta.buildSuperDirect` reads the proof
at the start of `payload.bin`, checks it with `google-ota.pub` before reading anything else, and takes the partition list
from the installed `super.layout` (same names, same order). Then for each partition:
* the installed one must have the proof's signed old sha256;
* `ota_extractor` applies the delta;
* the result must have the signed new sha256, and super.img is re-read and checked partition by partition.

There is no whole-image hash (no one published one), but the bytes are the same: on Google's real 16833189 → 17068098 delta it
made a super.img byte-identical to the feed path's (`f4970675...`, about 2 min on the PC). It refuses another key, one changed
manifest byte, and a layout partition Google's update lacks ("needs a Project Dessert x86 port"), with nothing left behind. The feed path now
goes through the same code (`GoogleDelta.Target`). `tools/test_google_delta.sh` (`DIRECT_ONLY=1` for only this).

**Step 3, the port check on the laptop (done 2026-12-10, lab, PC and QEMU-tested).** `sysupdate.sh port-check SUPER LAYOUT
--out DIR` mounts the new super.img's partitions read-only as stage0 does (loop devices at each partition's offset) and checks
the following.

It stops ("needs a Project Dessert x86 port") when:
* the build is another Android release or branch, or not newer than the installed one;
* a `patched/MANIFEST` original or watched file changed;
* an anchor in `usb/port_anchors.txt` is gone. These are the same anchors as `port_build.py` (a test keeps the two lists in
  step), plus the SELinux types the dessert.rc seclabels use;
* a software-rendering pin no longer matches, but only when the laptop renders in software.

It warns about changed APEX files (their libcrypto may stay Google's).

It writes the new build's `patched/MANIFEST`: the same lines, with its own build line.

Results:
* 17068098 over an older install: hash-only, and the MANIFEST it writes is byte-identical to the shipped one.
* 16833189 as the "new" build: stopped by one thing, the fstab Google edited. All 5 patches still fit; this is also what
  the real port changed (the table in section 1 is corrected).
* Each single change on a copy of the tree is caught: a hidden rc renamed, the fstab, libz, the init.rc line, an SELinux
  type, the GPU pins, the release, the branch, the date. A changed APEX only warns.
* `tools/test_port_check.sh` (15 cases) and `tools/test_port_check_qemu.py`: the mount path as root under our kernel gives
  the same 47-line report as the extracted tree, and releases every mount and loop device.

Not checked on the laptop: new CPU instructions, which are covered by try + rollback (and the /data checkpoint).

Note: under phase 1 the real 16833189 → 17068098 port would have stopped on the fstab watch, which a person accepted on the
PC. Phase 1 is deliberately stricter than a person.

**Step 4, the local set (done 2026-12-10, lab, PC-tested).** `sysupdate.sh google-stage SUPER LAYOUT PROOF` (root) checks
Google's signature, every partition of the new super.img and the port check, and puts a "local" bundle into `update.inbox`: a
`local` file (format, the installed `system.manifest`'s sha256, seq, time), Google's `payload_metadata.bin` as `google.proof`, and
only `files/super.img`, `files/super.layout` and `files/patched/MANIFEST`. Nothing signed by us is in it.

At the next start, stage0 checks all of it again (`su_verify_local`) before Android runs:
* the bundle holds nothing else, and was made for exactly the installed set;
* Google's signature, with the installed `google-ota.pub`, whose hash the installed (our signed) set lists;
* the layout has the installed partitions in the same order, each exactly Google's signed size, and each partition in
  super.img has Google's signed sha256 (on the real 17068098 super.img: all six match, 6 s on the PC; the old one is refused);
* `patched/MANIFEST` is the installed one with only its build line changed, to super.img's own fingerprint.

It then writes the set's manifest itself (the installed one with the new build, seq and those three files) and the update goes on
like any other: switch, try, commit or rollback (with the /data checkpoint). After the commit `update/installed-local` records it;
`info` and `audit` say `local=google`, and the next published set clears it. Not covered by Google's signature: super.img's liblp
metadata and the gaps, which stage0 does not use (it maps partitions from super.layout, which is checked).

`tools/test_system_update.sh` has 24 new cases: stage, boot, commit, audit, a published set after it, rollback, refusals at stage
(another key, a changed partition, needs a port, an old seq, a partition Google lacks) and at boot (super.img, an extra file,
MANIFEST, another base, the proof, the layout, a forged manifest, a swapped key, a set without the key).

**Step 5, the app's button (done 2026-12-10, lab, PC and QEMU-tested).** When Google's update server offers the installed build
a delta to a newer build that the Project Dessert x86 feed does not bring (GoogleCheck keeps the offer), the Googlebook OS card says so and
shows "Install build N from Google". After the modification check (a changed system is refused: the local set keeps every
other file as it is, and boot checks that) and a confirmation, the download service:
1. downloads Google's delta (BLOCK_OTA lifted only for it);
2. builds super.img with `GoogleDelta.buildSuperDirect`, which also writes the new super.layout and Google's proof. On the real
   delta both are byte-identical to the published ones;
3. asks the root service for `google-stage` (new request action, the app's own folder only). NEEDS-PORT ends with "needs a
   Project Dessert x86 update first" and nothing installed.

`info` now gives the app `google_pub` and `layout`; the audit text says "installed directly from Google" for a local set.

`tools/test_google_stage_qemu.py` runs it end to end on real data under our kernel, without test shortcuts: an installed 16833189
set on a FAT32 DESSERTSYS, the app's 17068098 super.img, `google-stage`, the boot switch, the commit, info and audit, and a super.img
changed after staging refused at boot.

Not yet on the laptop: the installed set needs `google-ota.pub` and `port_anchors.txt`, which come with the next lab update.
Google's server must also offer a newer build than the installed one (today the laptop runs 17068098, the newest).

**After a direct install (done 2026-12-10, lab, PC-tested).** Two gaps closed:
* *Lab updates kept coming?* No: the app refused a Project Dessert x86 update with an older Google build than the installed one. Now it
  stages it with `--keep-google`. The laptop checks the update's patches against the installed build (port check, same-build
  mode), then at boot Google's kept proof against super.img, and keeps the Google build. See docs/system-update.md.
* *Integrity:* Google's proof was deleted after the commit, and the laptop-made record had nothing to compare with. Now
  `update/local/` keeps the proof and the signed Project Dessert x86 set the record was made from, and the audit checks the chain: our
  signature on the base set, the record = that set + the Google-side lines, Google's signature, and (`--deep`) every partition.
  Found while testing: a record edited after the install also lost the link to `installed-local`, and the audit then took it
  for a plain published set. The audit now decides "local" from the kept data.

## 7. Recommendation

1. **Phase 1 first, in the lab:** about 1-2 weeks of work. In order: Google payload signature check (Java + bc), feed-less
   `GoogleDelta`, the on-laptop port check, the `local-google` set in `sysupdate.sh`, then the userdata checkpoint.
   Test with `tools/test_system_update.sh` cases plus a hardware run. The first chance to try it for real is the next
   Google build after 17068098.
2. **The `/data` checkpoint has value on its own** (it also fixes rollback for our normal Google-build updates). Prove it
   on the laptop first, as a separate lab update.
3. **Phase 2** after phase 1 has installed one real build.
