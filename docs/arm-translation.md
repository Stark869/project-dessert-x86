# ARM app translators

Apps built only for ARM run through a translator. `NATIVE_BRIDGE` in `dessert.cfg` (Dessert Toolbox > Boot options > ARM app translator) picks it:

| | default on | notes |
|---|---|---|
| Houdini (Intel) | Intel | with `LIBNB=1` (default) its freezes in ARM64 games are fixed in memory |
| Berberis (Google) | AMD | Houdini does not start there without libnb |

## The missing JNI table

Build 17068098 has Berberis `16.0.0+prebuilt`, and two of its files do not fit together. `libndk_translation.so` attaches its versions of the JNI
functions to a table named `native_bridge_jni_trampolines` (415 places of 8 bytes) in the ARM64 library
`/system/lib64/berberis/arm64/libnative_bridge_vdso.so`. That file does not have the table, so every app with an ARM library that has a `JNI_OnLoad`
stopped: Settings search, Genshin Impact and others (`jni_trampolines.cc:319: CHECK failed: 0 != 0`, issue 117).

`usb/berberis_vdso.so` is a library of our own with the table, written from what the translator asks for; none of it is Google's code
(`tools/berberis-vdso/vdso.S`, `build.sh`). `hook.sh` (`dessert_berberis_vdso`) puts it over Google's while Berberis is the translator, but only
when the translator wants the table and Google's file lacks it. The log then says `Berberis got its missing JNI table`.

`python3 tools/berberis-vdso/test/run.py` starts Google's translator in a virtual computer, loads an ARM library and calls all 229 JNI functions
from it. With `--google` it uses Google's file and must end in the crash above.
`tools/qemu_arm_apps_test.py` does the same with an ARM-only app in the whole system, with and without our file.

## Your own Berberis (optional)

The Android 17 emulator image (`x86_64-37.0_r08.zip`) has a matched copy, which fixed ARM64 game crashes on an ASUS ExpertBook P1403CVA
(gbOS86 PR #172) and fixed Settings search (`SettingsIntelligence`) and ARM64 apps on AMD Ryzen hardware. The files are Google's: they are not
in this repo, in the images or in updates, and must not be added to them. Anyone who has them can put `berberis17.tar.gz` into the `dessert/`
folder of the stick; a live start uses it at once, an install or Update copies it along. It is used only while Berberis is the translator (on
Intel: `NATIVE_BRIDGE=ndk`).

To build `berberis17.tar.gz` locally on macOS, Linux, or Windows (pure Python 3.8+, no Docker or root needed):

```sh
python3 tools/make_berberis17.py --download
# or from a local emulator zip / system.img:
python3 tools/make_berberis17.py --input path/to/x86_64-37.0_r08.zip
```

Expected archive layout:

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

Tests: `tools/test_native_bridge.sh` (a made-up bundle; not Google's files) and `python3 tools/test_make_berberis17.py` (synthetic ext4 image).
