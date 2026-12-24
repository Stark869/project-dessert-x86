# File encryption (beta)

Optional, off by default, for **new installs only**. The stick's installer asks once, after the disk is confirmed and before it is
formatted: type `ENCRYPT` to turn it on, press Enter for a normal install. Installs made without it never change: updates do not
encrypt and do not ask.

It is Android's own file-based encryption (FBE), with Google's settings for this image (`aes-256-xts` for contents, `aes-256-cts` for
names), not something made for Project Dessert.

## What it protects

| | |
|---|---|
| Someone takes the disk out, or starts the laptop from a stick | Can't open your apps' data and files without your screen lock password |
| The laptop is on and was unlocked once since it started | Not protected: the keys are in memory until it is turned off or restarted |
| A short PIN, or no screen lock | Little or no protection: there is no security chip here that limits guesses, so a copy of the disk can be tried as fast as a computer can |
| Forgotten password | The files are lost. Nobody can recover them |

What stays readable: the system partition (DESSERTSYS, with the logs), file sizes and dates, and what Android needs before you unlock (for
example Wi-Fi networks and alarms). That last part is encrypted too, but its key is on the same disk.

After a start, apps and files open only once you've typed the password. Fingerprint works again after that.

It can't be turned on or off later: that needs a new install, which erases apps and files. A backup made by a disk copy tool is encrypted as well.

## Updates and going back

Updates work as on any install, new Google builds included: Android moves its keys to the new version by itself. A failed update that is
rolled back takes `/data` back with it, keys included.

**Don't use an older stick's Update on an encrypted install.** Once a newer Google build has run, an older one can't use the keys any more, and a
stick from before this feature lacks `data_encryption.sh`. The laptop then restarts at the start screen instead of opening. The files are not damaged:
Update again with a current stick, and they open with the same password.

## How it works

* `usb/install.sh` (`ask_encryption`) makes DESSERT_DATA with ext4's `encrypt` feature. That bit in the superblock is the only switch.
  No `stable_inodes`: `resize2fs` refuses to shrink a filesystem that has it, and Update shrinks DESSERT_DATA to grow DESSERTSYS.
* stage0 mounts `/data` itself, so init's `mount_all` never reports it as encrypted. `usb/data_encryption.sh` (sourced by `hook.sh` in stage0)
  reads the superblock and, only when the bit is set, adds an rc file that sets `ro.crypto.state=encrypted` and `ro.crypto.type=file` at `early-init`.
  Everything else is Android's: `installkey /data`, the folders' `encryption=Require`, a device key and a key per user in vold.
* A user's key is unlocked by the lock screen credential (scrypt, then the software KeyMint and Gatekeeper). The device key needs only KeyMint.
* No metadata encryption (`keydirectory=` in Google's fstab): it would need vold to mount `/data`.
* The update checkpoint (`usb/data_checkpoint.sh`, dm-bow) works on blocks below ext4, so it does not see the encryption.
* Every list of files that make a stick or an update must have `data_encryption.sh`: an encrypted install that starts without it cannot open its
  files (they are not damaged; they open again once the file is back). `tools/test_data_encryption.sh` checks the lists.

## Tests

* `tools/test_data_encryption.sh`: which installs get it, the installer's question, the file lists, shrinking.
* `tools/qemu_encryption_test.py --usb TREE`: a whole encrypted system in QEMU: the secret is nowhere on the disk, locked after a restart, still locked
  after a wrong password, open after the right one. `--plain` runs the same on a normal install.
* `kernel/isa_emu_test/run_installer_sata.py` and `run_installer_dualboot.py`, each also with `--encrypt`: the real installer.

Results on 2026-12-22 are in HANDOFF.md. The maintainer confirmed on 2026-12-24 that it works (laptop and image not noted).
