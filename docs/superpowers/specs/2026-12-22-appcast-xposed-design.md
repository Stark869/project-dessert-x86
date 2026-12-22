# App Cast LSPosed module (phone-side) — design

Date: 2026-12-22
Status: built (approach 2 of the 2026-12-03 attestation design, now implemented)
Scope: `appcast-xposed/` — an LSPosed module installed on a user's own **rooted phone**

## Intent / why

App Cast (streaming the phone's apps onto the laptop) is refused between a stock
phone and a Project Dessert x86 laptop. The 2026-12-03 investigation
(`2026-12-03-appcast-attestation-design.md`, HANDOFF 2026-12-03) pinned the wall:
when the phone links to the laptop it opens a CompanionDeviceManager secure
channel and verifies the **laptop's** peer-device attestation in `system_server`
(`com.android.server.companion.securechannel.AttestationVerifier` → the AVF
`AttestationVerificationPeerDeviceVerifier`). The laptop has no TEE on x86, so it
can only present a **software-rooted** chain; the phone throws
`AttestationVerificationException` (result 4) and detaches the transport, so the
stream never starts.

The failing check is **AOSP framework on the phone**, not a GMS flag, so no
laptop-side change and no GMS Phenotype flag can reach it. The honest fix is to
soften that one check on the owner's own phone. The owner (the maintainer) asked
for this module for Dessert users who have a rooted phone; the owner's own phone
is stock.

## What it does

An LSPosed module scoped to the `android` process (system_server). On load it
finds the attestation verifier classes and neutralises their verify methods, so
the peer-device attestation step reports success and the secure channel comes up.
Version-robust: it matches the verifier classes by name, hooks every method whose
name contains "verify", and adapts to the method's return type (clears a thrown
rejection, or returns the success code / `true`). It logs every class it hooked
and every peer it accepted.

## Goals

- A rooted phone accepts a Dessert laptop as an App Cast target.
- One self-contained module in `appcast-xposed/`, built offline like `updater-app`
  (javac/d8/aapt2/apksigner, no Gradle, no downloads), its logic host-tested.
- Robust across phone Android versions without a per-version build.

## Non-goals

- The notification/status link (already works via `usb/phonehub_fix.sh`).
- Any change to the laptop image or system updates — Dessert ships unchanged.
- A general Play Integrity / SafetyNet / keystore pass for other apps.

## Anti-goals (a failure even if streaming worked)

- **No forged Google hardware root or leaked attestation keys** (OhMyKeymint and
  the like). This module forges nothing; it makes the owner's own phone stop
  demanding hardware attestation of the owner's own laptop.
- No weakening of the phone's own attestation to others, Play Integrity, keystore,
  or lock screen. The hook is confined to the companion peer-device verifier.
- No Google OS image, key, token, or server address in this public repo.

## Scope and its honest limit

The hook sits at the companion secure-channel peer-device check, where the peer's
identity is not cheaply available, so the module accepts **any** companion peer
that reaches that check, not only a Dessert laptop. It logs each accepted peer so
the owner can see what connected. Tightening to a specific device would need the
peer's association/profile at the hook point and is left as possible future work.

## Approaches considered

1. **Phone-side LSPosed hook of the CDM/AVF verifier (CHOSEN).** The only honest
   path that reaches the actual check. Needs the phone rooted with LSPosed.
2. **Laptop-side (rejected — cannot work).** The failing check runs on the phone;
   the laptop cannot present a Google-hardware-rooted chain without a working
   Trusty VM (infeasible on x86, HANDOFF 2026-12-03) or a leaked keybox (anti-goal).
3. **Trusty security VM on the laptop (rejected for now).** Would make attestation
   genuinely hardware-backed, but dies early on x86 (no pKVM); see the prior design.

## Build, test, ship

- `appcast-xposed/build.sh [--test-key]` → `build/appcast-xposed/appcast-dessert.apk`
  (not committed; a build artifact). Release builds sign with
  `$DESSERT86_APPCAST_KEYSTORE` (default `~/.config/dessert86/appcast-xposed.p12`,
  kept outside the repo, like the Toolbox key).
- `tools/test_appcast_xposed.sh` (in the normal `run_tests.sh` set) checks the pure
  hook-selection logic with javac/java only.
- **Not verifiable here:** needs a rooted phone + a Dessert laptop; no App Cast path
  exists in QEMU. Real check = LSPosed log shows the verifier hooked, logcat shows
  the channel reach `result: 1`, and the stream starts. The exact verifier method
  signatures vary by the phone's Android version — the module adapts and logs what
  it hooked so a tester can confirm.

## Distribution

The APK is a separate download for users whose phone is rooted, e.g. attached to a
GitHub release and linked from Discord — not part of the laptop image or updates.
That step is left to the maintainer.
