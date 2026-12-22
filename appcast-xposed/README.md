# Dessert App Cast — LSPosed module (for your phone)

Makes a **rooted Android phone** accept a Project Dessert x86 laptop as an **App Cast**
(phone app streaming) target. It is installed on the **phone**, not on the laptop.

## Why it is needed

When your phone links to the laptop, it checks the laptop's security attestation.
A Dessert laptop (x86, no secure chip) can only present a *software* attestation, so a
normal phone rejects it and the stream never starts. This check runs on the **phone**,
in the Android framework — nothing on the laptop can change it. This module relaxes that
one check on your own phone, for your own laptop.

## What it does and does not touch

- It affects **only** the companion-device secure-channel attestation check (the one App
  Cast / "Link devices" uses).
- It does **not** change your phone's own attestation to other services, Play Integrity,
  the keystore, SafetyNet, or your lock screen.
- It uses **no Google keys or binaries** — it forges nothing. It simply makes your phone
  stop demanding hardware attestation of your laptop.

**Honest limitation:** at the point it hooks, it accepts any companion device that reaches
that check, not only a Dessert laptop. It writes a log line for each device it accepts, so
you can see what connected (LSPosed log, or `logcat -s AppCastBridge`).

## Requirements

- A phone with an unlocked bootloader, root (Magisk / KernelSU / APatch) and **LSPosed**
  (Zygisk-LSPosed). Stock, locked phones cannot run it — there is no way around that.
- Project Dessert x86 on the laptop, with App Cast visible (Toolbox → Settings →
  Experimental → Boot options → Device → **Phone app casting**, or `HIDE_APPCAST=0`).

## Build

Needs a JDK 17+ and the Android SDK (platform `android-35`, build-tools). No Gradle, no
downloads.

```bash
appcast-xposed/build.sh --test-key
```

The APK is written to `build/appcast-xposed/appcast-dessert.apk`. For a signed release
build, drop `--test-key` (it signs with `$DESSERT86_APPCAST_KEYSTORE`, made on first use
and kept outside the repo).

## Install (on the phone)

1. Copy the APK to the phone and install it.
2. Open **LSPosed → Modules**, enable **Dessert App Cast**.
3. In its scope, tick **System Framework** (the `android` system process).
4. **Reboot** the phone.
5. On the laptop, start App Cast / "Link devices" and pair as usual.

To confirm it loaded: LSPosed log, or `logcat -s AppCastBridge` on the phone, should show
`hooked ... AttestationVerifier` and, on pairing, a line accepting the laptop.

## It is not tested on hardware

There is no rooted phone in this project's test setup, and App Cast cannot be exercised in
the emulator, so this module is **unverified on real hardware**. The exact framework method
names vary by the phone's Android version; the module adapts and logs what it hooked. If it
logs "found no known attestation verifier on this build", report the phone's Android
version so the class list can be extended. See
`docs/superpowers/specs/2026-12-22-appcast-xposed-design.md`.
