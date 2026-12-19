# ARM app translators

Apps built only for ARM run through a translator. `NATIVE_BRIDGE` in `dessert.cfg` (Dessert Toolbox > Boot options > ARM app translator) picks it:

| | default on | notes |
|---|---|---|
| Houdini (Intel) | Intel | with `LIBNB=1` (default) its freezes in ARM64 games are fixed in memory |
| Berberis (Google) | AMD | Houdini does not start there without libnb |

## Your own Berberis (optional)

Build 17068098 has Berberis `16.0.0+prebuilt`. The Android 17 emulator image has another copy, which fixed ARM64 game crashes on an ASUS
ExpertBook P1403CVA (gbOS86 PR #172). **Not tried by Project Dessert x86, on any laptop.** The files are Google's: they are not in this repo, in the images or in
updates, and must not be added to them. Anyone who has them can put `berberis17.tar.gz` into the `dessert/` folder of the stick; a live start
uses it at once, an install or Update copies it along. It is used only while Berberis is the translator (on Intel: `NATIVE_BRIDGE=ndk`).

```
lib64/libndk_translation.so
lib64/libberberis_exec_region.so
lib64_arm64/*.so                                        (goes to /system/lib64/berberis/arm64)
bin_arm64/app_process64  bin_arm64/linker64             (/system/bin/berberis/arm64 and /system/bin/arm64)
bin/ndk_translation_program_runner_binfmt_misc_arm64
etc/cpuinfo.arm64.txt                                   (its first CPU is repeated for every CPU of the laptop)
```

`hook.sh` (`dessert_berberis_stage`) also sets `ro.berberis.flags=accurate-sigsegv` and `berberis.mode=heavy-optimize`, as that PR does. All or
nothing: if a file is missing or a mount fails, the image's Berberis stays. The log says which: `hook: native bridge: Berberis from
dessert/berberis17.tar.gz ... in place` or `... NOT used (reason)`. To go back, delete the file. It needs up to 768 MB of memory while Android runs.

Test: `tools/test_native_bridge.sh` (a made-up bundle; not Google's files).
