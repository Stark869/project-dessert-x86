# SELinux blocking (`SELINUX_ENFORCE=1`)

Beta, **off by default**, tried in QEMU and on one laptop (Latitude 7320). SELinux is Android's second line of defence: it says what each program may touch, even as root.
Project Dessert x86 loads Google's policy but has always run it in permissive mode: refusals are logged, nothing is blocked. This option blocks.

## Turning it on
You need an installed system (not live from the stick) with update 202612242024 or newer.
1. Dessert Toolbox → gear → Experimental → Boot options → Security → **Block with SELinux (beta)**, then **Save**.
2. Restart. Blocking starts with that restart, not before.

If something stops working, turn it off the same way and restart. If the laptop does not finish starting, hold the power button until it turns off
and start it again: it then starts without blocking. After each update the first start runs without blocking; restart once more to have it back.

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
- When Dessert runs live from the stick: installed laptops only.
- For the first start after an update (`update/state` exists), so that a refusal cannot make a good update roll back.
- After a start with blocking on that did not reach the end, or in which Android's core process crashed twice: `dessert/selinux.state` says
  `failed`, and it stays off until the rules, the kernel or Google's policy change, or the option is turned off for one start. Switching the laptop off
  half-way through a start counts as a failure too.
- On a kernel without the switch (before #106), or when any step fails. `dmesg`/`stage0-dmesg.txt`: `hook: selinux:`.

## Known limits
- The rules come from logs (QEMU and 17 reports from seven laptops), and about 65 of them allow what Google's build-time check (neverallow) forbids. They are wider than
  they should be; still narrower than today, where everything is allowed.
- `kernel` stays permissive: stage0's log writers keep running in it.
- What `dessert` and `kernel` do is no longer logged (`dontaudit`, except a few classes): Android keeps 5 refusals a second, and theirs pushed out the real ones.
  **A missing refusal proves nothing** if `dmesg` has `audit_lost=`: compare what worked, not only the log.
- An app that was granted root through KernelSU is not held back: that is what root is for.
- Tried on one laptop (Latitude 7320, 2026-12-24, encrypted): the owner found everything working except the IPU6 cameras; their rules were completed afterwards (in update 202612242024), and the cameras have not been tried again yet.
- Checked only on paper: seven other laptops' reports (Latitude 7400 and 7420, Galaxy Book 960XGK, Elite x2 1012 G2, Lenovo 82QD, Surface Laptop 3, VivoBook X515JA), all Intel, and our own
  code for hardware none of them has (Validity and Chromebook fingerprint readers, ath11k Wi-Fi, modem GPS). **No log from an AMD laptop yet.** Not tried: KernelSU modules, Apps Lab.

Tests:
- `tools/test_selinux_enforce.sh`: the logic (when it turns on and off).
- `tools/qemu_selinux_test.py --usb TREE [--off] [--encrypt]`: the whole system in QEMU, with the same checks on and off: start, KernelSU, a broken app, WebView, Toolbox,
  installing an app, password, restart, and the camera service's connection to our camera bridge (`tools/selinux_test/camchan.c`). It writes the refusals and the list of services, so the two modes can be compared.
- `tools/selinux_audit.py POLICY STOCK DIR...`: checks the refusals in laptops' reports against the rules, for the hardware QEMU does not have.
