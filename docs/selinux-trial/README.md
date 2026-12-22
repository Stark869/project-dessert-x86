# SELinux blocking (enforcing): emulator trial, 2026-12-22

Trial only. Nothing here is used by the installer, an image or an update; `usb/` and the kernel are unchanged. Not tried on a laptop.

**Result:** with Google's policy plus `trial-rules.cil`, kernel #104 and Google build 17068098, Android starts with SELinux enforcing in QEMU: desktop, Settings,
app install, screen lock password, KernelSU root for the manager (and refusal for another app), power off, second start. Without the rules init dies at 9 s.
The only crash left is Bluetooth (no adapter in QEMU), the same as with SELinux permissive.

**How:** `dessert_permissive` (built into the kernel command line) was set to 0 in the guest's memory through QEMU's gdb port before init ran; hook.sh bound the
new policy over `/vendor/etc/selinux/precompiled_sepolicy`. The policy is compiled from Google's .cil files plus ours with `secilc`.

**What was refused, by cause** (emulator, and the logs of four laptops)
1. Patched libraries live on FAT, which has no labels (`vfat`): one rule for all domains.
2. Device nodes made by stage0 are labelled `tmpfs`; init and ueventd were not allowed to relabel them. Relabel rules plus `restorecon_recursive /dev`
   replaced dozens of others. The existing `restorecon_recursive /dev/dri` in hook.sh works only because of permissive mode.
3. Dessert's own scripts run as `u:r:shell:s0`, stage0's leftovers as `u:r:kernel:s0`: both are permissive in the trial. They need a domain of their own.
4. A tail of about 150 small rules, copied from the logs and NOT reviewed one by one. 61 of the additions break Google's neverallow rules (stock: 0).

**Missing before a laptop could try it:** a kernel where `dessert_permissive` can be turned off; a domain for our scripts; the rules reviewed; automatic return to
permissive when a start fails; the policy rebuilt for every new Google build (porting step). **Not tested:** updates and rollback, KernelSU modules, Apps Lab,
and all real hardware (Wi-Fi, Bluetooth, camera, sound, sensors, fingerprint, sleep).
