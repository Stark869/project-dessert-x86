# Working notes

What to know before changing something here. Known bugs are in the [README](README.md#-known-bugs), how things work in [`docs/technical.md`](docs/technical.md).

The dated diary of every bug and fix is kept by the maintainer and is not public. Where a file says "HANDOFF" and a date, it means that diary: open an issue if you need
what an entry says.

## Rules
- Never erase a laptop's disk without its owner typing the serial number on the laptop. No way around it, not even for tests on real machines.
- Never commit Google's system images, keys, tokens, server addresses or personal data.
- Code from elsewhere is studied and written anew, or used under its own licence and named (texts in [`LICENSES/`](LICENSES)).
- Say what a change was tested on. "Works in a virtual computer" and "works on a laptop" are two different things.

## Traps that already cost hours
- **No error is not success.** Check that the log covers the time of the event; logs on the FAT stick can be cut short.
- **Check which kernel runs:** `Linux version ... #N` in `kmsg.log`. The kernel, its modules and `usb/kmod` must come from the same build (`tools/check_kernel_payloads.sh`).
- **init:** `exec` and `service` need an explicit `seclabel`, also in permissive mode. A `$` in an `.rc` line is a property, not a shell variable.
- **Firmware:** modules loaded in stage0 read it from the stick's folder, later ones from `/postinstall/dessert/firmware`.
- **Google's audio service** compares `<soundcard>` with the ALSA card's id and refuses a section with a missing field.
- **Patched Google libraries** are only used when the original's sha256 in `usb/patched/MANIFEST` matches. A new Google build switches them off: see [`porting.md`](porting.md). Never edit them by hand.
- **Google's display service** is written for the xe driver. On i915 it silently does something else: read the `drmhwc` lines in logcat first.
- **Services that need Google's security chip** (Weaver, Gatekeeper, KeyMint) never answer here. Something that waits for one has to be hidden or replaced in `hook.sh`.
- **Test with SELinux blocking on and off** (`tools/qemu_selinux_test.py`), one virtual computer at a time.

## Open questions
- Kernel #128: the home screen crashed once in a virtual computer. The cause is not known and it did not come back in 9 more starts. If a report shows it, look at `kernel/memfd-ashmem-shim.c` first.
- Google Play services can crash at the first start (`Timed out ... status=PENDING`) and starts again by itself. Older kernels have it too, also on a real laptop.
- Still to be written anew: the power and temperature parts from itakosu55's fork, which has no licence (`cpu power` in `usb/optimize.sh`, `thermal HAL config` in `usb/hook.sh`, `long modaliases` in `usb/hwdetect.sh`, `tools/test_power.sh`). The other gbOS86 forks have not been compared yet.
