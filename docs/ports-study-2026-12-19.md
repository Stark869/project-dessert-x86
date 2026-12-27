# Ports study, 2026-12-19

Only what is new since `ports-study-2026-12-18.md`: gbOS86 (linuxkid473/gbos-x86) main, open PRs and fork branches pushed since 12-17, a GitHub
search (9 queries), open PRs on 10 other ports, and 12 ports that were not read before. Read as source, nothing was run.

## Worth taking, ranked

Done the same day: 1 (`WEBCAM_FRONT`), 3, and 5 as an option for people who have the files (`arm-translation.md`). **4 is not needed:** build
17068098's Terminal has no `gfxstream_supported` any more; its settings always offer "GPU-accelerated renderer" (Venus), so that overlay
would change nothing. 2 is separate work. None of it has been on a laptop of ours.

1. **Built-in webcams missing from Google's table** (kesali/googlebook-os-builder, MSI Modern 15 B7M, 30c9:0042). Google's USB camera HAL takes
   facing and lens data from `/vendor/etc/camera/internal_usb_camera_info.txtpb`, which lists 10 webcams. Any other one is external, and apps
   that ask for the front camera find none. Dessert adds an entry only for the Latitude 7320's rear camera. Idea: at boot, add a `FACING_FRONT`
   entry for a fixed (not removable) webcam that is not listed. Intel and AMD alike. Not confirmed by us on hardware: `CAMERA_DEBUG=1` shows it. Small.
2. **Cronet's BoringSSL** (gbOS86 d5b9878, 12-19). `libcrypto_httpengine.so` in the tethering APEX is a second BoringSSL that our replacement
   does not cover. On an i5-8365U a first boot spent about 59 million emulated instructions in two minutes in it: the laptop froze with the fan
   at full speed. They build it from source with the 323 exports. Every CPU without VAES (Intel 6th-10th gen, AMD before Zen 3). Not tried on
   a laptop by them yet. Medium.
3. **FocalTech 2808:6553 fingerprint** (gbOS86 #171, confirmed on a Samsung Galaxy Book4). Dessert has the a99a backend; this adds the id and a
   local name list for sensors that do not return one. Small.
4. **GPU choice in Google's Linux Terminal** (gbOS86 #173, confirmed on a Vostro 3400). An overlay shows the hidden "Graphics acceleration"
   setting when Vulkan, KVM and udmabuf work. Fits Dessert, which relies on Google's Linux. Small.
5. **Newer ARM translation** (gbOS86 #172). Optional Android 17 emulator Berberis, fixed ARM64 game crashes on an ExpertBook P1403CVA. Needs
   Google files the user supplies. Only if reports ask for it.

## Already in Dessert

gbOS86 #169 (ChromeOS EC), #165/#164 (HONOR: 6f94 ported), gbrunch #8 (`system_heap`, built into our kernel).

## Read, nothing to take

- gbOS86 cd3c1b4: releases from GitHub Actions with the signing key as a secret. Our key stays offline.
- bexino/aluminium-dualboot (one-click Windows installer for one HONOR model), theodorebeaupre-prog/gbos86-t2 (T2 Macs), NORD-LABS/gbos-tremont
  (Jasper Lake without AVX, QEMU only), rodgersmomanyi/googlebook-sb3 (Surface Book 3, own IPU4P port; its opt-in camera self-test is the
  idea behind our frame test), Giovix64/googlebook-nabu and lhf1a/googlebookos_surface_pro_x (ARM cameras), barmynon/gbos86-notes, aurtxx,
  nepotira, Sebideiuc, fizcool-debug.
- n0white d8e40ed: Surface Laptop 7 microphone gain. Take it if a Surface Laptop 7 report says the microphone is quiet.
- No new commits in project-churro since 12-03.
