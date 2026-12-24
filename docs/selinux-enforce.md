# SELinux blocking (`SELINUX_ENFORCE=1`)

Beta, **off by default**, tried only in QEMU. SELinux is Android's second line of defence: it says what each program may touch, even as root.
Project Dessert x86 loads Google's policy but has always run it in permissive mode: refusals are logged, nothing is blocked. This option blocks.

## What it does when it is on
`usb/selinux_enforce.sh`, sourced last by `hook.sh`, in stage0:
1. compiles Google's policy files plus `selinux_enforce.cil` with Google's own `secilc` (about 3 s at each start), so a new Google build needs no
   new file from us; if it does not compile, blocking stays off;
2. binds the result over `precompiled_sepolicy`, gives Dessert's init services the domain `dessert`, and Dessert Toolbox (by its signing
   certificate) the domain `dessert_app`. Both only log: they do what they do today. Google's programs and other apps are held to the policy;
3. writes 1 to `/sys/module/kernel/parameters/dessert_selinux_enforce` (`kernel/isa_emu_patch/debug_selinux.sh`). Without that write, the kernel
   ignores `setenforce 1` as before. It is refused once a policy is loaded, so nothing inside Android can switch it.

With the option off none of this runs, and nothing is changed.

## When it turns itself off
- For the first start after an update (`update/state` exists), so that a refusal cannot make a good update roll back.
- After a start with blocking on that did not reach the end, or in which Android's core process crashed twice: `dessert/selinux.state` says
  `failed`, and it stays off until the rules, the kernel or Google's policy change, or the option is turned off for one start. Switching the laptop off
  half-way through a start counts as a failure too.
- On a kernel without the switch (before the one that brings this option), or when any step fails. `dmesg`/`stage0-dmesg.txt`: `hook: selinux:`.

## Known limits
- The rules come from logs (QEMU and four laptops), and about 65 of them allow what Google's build-time check (neverallow) forbids. They are wider than
  they should be; still narrower than today, where everything is allowed.
- `kernel` stays permissive: stage0's log writers keep running in it.
- An app that was granted root through KernelSU is not held back: that is what root is for.
- Not tried: any laptop; Wi-Fi, Bluetooth, camera, sound, sensors, fingerprint, sleep; KernelSU modules; Apps Lab.

Tests: `tools/test_selinux_enforce.sh` (the logic); the QEMU runs are described in HANDOFF.md, 2026-12-22.
