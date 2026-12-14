# Rebuild list after the Project Dessert x86 rename (2026-12-13)

**Done 2026-12-14** (kernel #73; see HANDOFF.md): every file below was rebuilt. 51 hold no old name. `dessert-linux.apk`,
`dessert-wayland.apk` and `dessert86-keytest.apk` are signed with the lab key, whose certificate is named `CN=gbOS86 Updater test key`:
that name is in their signature block, not in their code.

The rename changed every name in text and source. These prebuilt binaries were left as they
were and still carry the old name inside them, so they must be rebuilt (on the build Mac: the
kernel tree is the docker volume `dessert-ksrc`, image `dessert-kbuild`) before the first image.

| Binaries | Build with |
| --- | --- |
| `usb/out/BOOTX64.EFI` (kernel, release `6.18.21-dessert-whl`, cmdline `dessert_permissive`) | `kernel/configure_whl.py`, then `kernel/build_kernel.sh` / `kernel/isa_emu_patch/build.sh` |
| `usb/kmod/*.ko`, `usb/kmod/wwan/*.ko` (vermagic) | same kernel tree; `tools/build_volkeys.sh`, `kernel/dessert_wwan/build.sh` |
| `usb/installer/bin/**/ipu6-loopback`, `usb/installer/ipu6hal/ipu6hal_feeder` | `tools/build_ipu6_loopback.sh`, `tools/build_ipu6_loopback_gpu.sh`, `tools/ipu6hal/` |
| `usb/installer/lib/libcamera-pipeline/dessert_ipu6.so`, `dessert_test.so` | `tools/build_libcamera_dessert.sh` |
| `usb/dessert_fp` | `fingerprint/build_image.sh lapis/parts` |
| `usb/soft_gk` | `gatekeeper/build.sh` |
| `usb/modem/dessert_gnss` | `modem/build.sh` |
| `usb/installer/bin/dessert-bowrestore` | `tools/build_bowrestore.sh` |
| `usb/linux/dessert-linuxd`, `linux/containerd/build/*` | `linux/build_daemon.sh` |
| `usb/apps/dessert-linux.apk`, `usb/apps/dessert-wayland.apk` | `linux/build_app.sh`, `linux/build_compositor_app.sh` |
| `usb/display/dessert-*.apk` (4 overlays) | `tools/build_*_overlay.sh` (`tools/test_settings_updater_entry.sh` fails until the updater overlay is rebuilt) |
| `usb/apps/dessert86-keytest.apk` | `tests/keytest-app/build.sh` (source copied from upstream `latitude-7320-merge`) |

Full list (54 files):

- `linux/containerd/build/dessert-linuxd`
- `linux/containerd/build/test_accounts`
- `linux/containerd/build/test_cgroup`
- `linux/containerd/build/test_container_files`
- `linux/containerd/build/test_desktop`
- `linux/containerd/build/test_idmap`
- `linux/containerd/build/test_ids`
- `linux/containerd/build/test_inroot`
- `linux/containerd/build/test_json`
- `linux/containerd/build/test_mounts`
- `linux/containerd/build/test_reaper`
- `linux/containerd/build/test_runtime`
- `linux/containerd/build/test_server`
- `linux/containerd/build/test_session`
- `linux/containerd/build/test_setuid`
- `linux/containerd/build/test_signal`
- `linux/containerd/build/test_store`
- `linux/containerd/build/test_tar`
- `usb/apps/dessert-linux.apk`
- `usb/apps/dessert-wayland.apk`
- `usb/apps/dessert86-keytest.apk`
- `usb/display/dessert-latitude7320-brightness.apk`
- `usb/display/dessert-latitude7320-rotation-policy.apk`
- `usb/display/dessert-systemui-clocks.apk`
- `usb/display/dessert-updater-settings.apk`
- `usb/dessert_fp`
- `usb/installer/bin/1280x720/ipu6-loopback`
- `usb/installer/bin/1280x720/vulkan/ipu6-loopback`
- `usb/installer/bin/1920x1440/ipu6-loopback`
- `usb/installer/bin/1920x1440/vulkan/ipu6-loopback`
- `usb/installer/bin/640x480/ipu6-loopback`
- `usb/installer/bin/640x480/vulkan/ipu6-loopback`
- `usb/installer/bin/dessert-bowrestore`
- `usb/installer/bin/ipu6-loopback`
- `usb/installer/bin/vulkan/ipu6-loopback`
- `usb/installer/ipu6hal/ipu6hal_feeder`
- `usb/installer/lib/libcamera-pipeline/dessert_ipu6.so`
- `usb/installer/lib/libcamera-pipeline/dessert_test.so`
- `usb/kmod/btintel.ko`
- `usb/kmod/btrtl.ko`
- `usb/kmod/btusb.ko`
- `usb/kmod/dessert-volkeys.ko`
- `usb/kmod/v4l2loopback.ko`
- `usb/kmod/wwan/cdc-wdm.ko`
- `usb/kmod/wwan/cdc_mbim.ko`
- `usb/kmod/wwan/option.ko`
- `usb/kmod/wwan/qcserial.ko`
- `usb/kmod/wwan/qmi_wwan.ko`
- `usb/kmod/wwan/usb_wwan.ko`
- `usb/kmod/wwan/usbserial.ko`
- `usb/linux/dessert-linuxd`
- `usb/modem/dessert_gnss`
- `usb/out/BOOTX64.EFI`
- `usb/soft_gk`
