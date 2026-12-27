# Camera debugging

The switch: **Dessert Toolbox > Settings > Boot options > Diagnostics > Camera debugging** (`CAMERA_DEBUG=1` in `dessert.cfg`).
Turn it on, restart, open the Camera app for 20 seconds (each camera), send a bug report from the Toolbox, turn it off.
It works on any laptop, stores text only (never a picture) and leaves nothing behind after a restart without it.

## What to read first

`logs/boot-N/camera-debug.txt` starts with `RESULT` lines that name the broken layer:

| RESULT line | Meaning | Next step |
|---|---|---|
| the kernel sees no camera | switched off (BIOS, privacy key), or an unknown sensor id | ACPI list in the same file |
| sensor X has no driver bound | no driver, or its power chip (INT3472/TPS68470) did not start | `== camera probe state`, `acpi-*.txt`, `kernel/dell5290_camera` as the example |
| videoN gives no frames even without Android | kernel, USB or the camera itself | UVC lines in `kmsg.log` |
| gives frames but Android lists no camera | Google's camera HAL | `== camera crashes`, `camera-logcat.txt` |
| no /dev/dma_heap/system | the HAL cannot allocate pictures: black preview (danbyumagic/gbrunch #8; built into our kernel) | kernel config `DMABUF_HEAPS_SYSTEM` |
| built-in webcam not in Google's table | Android may call it external, and apps that want a front camera find none | see below |
| MIPI sensors work but nothing hands their picture to Android | no bridge for this laptop | media graph and "Intel tuning" lines |

## The tools we use, and where the switch puts their output

| Tool | Answers | In the switch |
|---|---|---|
| `hwdetect.sh` `dessert_report_camera_*` | which sensor, driver, power chip, facing, Intel tuning | camera-debug.txt |
| `camera-media-graph` | sensor to CSI port wiring | camera-debug.txt, every media node |
| `camera-v4l2-probe` (new) | formats, sizes, controls; do frames arrive without Android; black or not | camera-debug.txt, USB webcams |
| USB descriptors, Google's webcam table | why a webcam is external | camera-debug.txt |
| `dumpsys media.camera` (+ `-m 3a`) | cameras Android has; exposure, focus, white balance changes | camera-debug.txt, camera-session-N.txt |
| tombstones of camera processes | HAL crashes of this boot | camera-debug.txt, camera-session-N.txt |
| camera logcat tags, `log.tag.*` DEBUG | HAL, CameraX and libcamera messages | camera-logcat.txt; libcamera debug tail per session |
| V4L2 `dev_debug`, uvcvideo `trace`, videobuf2 `debug` | every driver call and its error | kmsg.log |
| ftrace: failed I2C transfers, regulators, GPIOs | a sensor that does not answer, its power-up order | camera-session-N.txt |
| debugfs GPIO / regulator / clock state | is the sensor powered while it streams | camera-debug.txt, camera-session-N.txt |
| `/proc/interrupts`, twice | are frames arriving | camera-session-N.txt |
| ACPI DSDT/SSDT dump | camera wiring for new board data | acpi-*.txt, laptops with an Intel camera unit |

Not in the switch: `CAMERA_CAPTURE_PROBE` and `camera-fw-trace.sh` (Latitude 7320 only, drive the sensor directly and can need a
restart; the tracer's offsets are for kernel #61). Not possible: `dev_dbg` messages, because the kernel has no `DYNAMIC_DEBUG`.

## Google's webcam table

`/vendor/etc/camera/internal_usb_camera_info.txtpb` (build CL3B.260622.301.R2) lists 10 USB ids, all FACING_FRONT: 0408:4052, 0408:406a,
30c9:00fa, 30c9:013f, 04f2:b84b, 04f2:b890, 04f2:b842, 3277:0099, 5986:11ae, 174f:11b7. A webcam that is not there is external: that is the
only test in the HAL's code (kesali/googlebook-os-builder found it on an MSI Modern 15 B7M, 30c9:0042). Two cameras with the same facing: the
first one stays, the second is refused with a warning. The HAL uses only MJPG and YUYV.

Since 2026-12-19 `hook.sh` (`dessert_webcam_front`, `WEBCAM_FRONT=1`) adds the laptop's own webcam as the front camera. `stage0-dmesg.txt` says what it did:

| `hook: webcam:` | meaning |
|---|---|
| `... is the front camera now` | added |
| `... is in Google's table` | nothing to do |
| `... has 2 cameras under one USB id` | colour and infrared share an id and the HAL could take the infrared one: left external |
| `cannot tell which is the front camera: ...` | two candidates: left external |
| `... plugged in`, `... not known to be built in` | not the laptop's own |
| `... no usable picture` | only an infrared camera, or no MJPG/YUYV |

Not tried on a laptop yet. The lens data is a typical webcam's, not measured.

## Tests

`tools/test_camera_debug.sh` (made-up laptops, hook wiring) and `kernel/camera_debug_test/run_qemu.py` (the real kernel and v4l2loopback).
`tools/build_camera_probe.sh` rebuilds `camera-v4l2-probe`.
