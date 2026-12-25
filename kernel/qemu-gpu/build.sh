#!/bin/sh
# Build virtio-gpu.ko (+ virtio_dma_buf.ko) for the shipped kernel, only for QEMU boot tests (tools/qemu_boot_test.py): the laptop
# kernel has no virtual GPU driver, and Google's gralloc (minigbm) has a virtgpu backend. Built as external modules against the
# kernel tree in the dessert-ksrc volume (/build/out must be the kernel the stick runs: same Module.symvers), so the kernel itself and
# usb/modules are unchanged. Output: DEST/virtio-gpu.ko, DEST/virtio_dma_buf.ko (default build/qemu-gpu).
#   sh kernel/qemu-gpu/build.sh [DEST]
# DESSERT_QEMU_MONITOR=1 (with max_outputs=2) makes the first screen a laptop panel and the second a DisplayPort monitor; =hdcp also gives
# them the content protection properties, which nothing ever answers, as kernel/stable/0020 does for a dock (tools/qemu_login_monitor_test.py).
set -e
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
DEST=${1:-$ROOT/build/qemu-gpu}
mkdir -p "$DEST"
docker run --rm -e MON="${DESSERT_QEMU_MONITOR:-}" -v ${DESSERT_KERNEL_VOLUME:-dessert-ksrc}:/build -v "$DEST":/dest dessert-kbuild sh -ec '
  C=$(ls -d /build/inputs/clang-r* | tail -n 1)
  export PATH=$C/bin:$PATH LD_LIBRARY_PATH=$C/lib:${LD_LIBRARY_PATH:-}
  W=/build/extmod-qemu-gpu; rm -rf $W; mkdir -p $W/gpu $W/dmabuf
  cp /build/src/drivers/gpu/drm/virtio/*.c /build/src/drivers/gpu/drm/virtio/*.h $W/gpu/
  cp /build/src/drivers/virtio/virtio_dma_buf.c $W/dmabuf/
  if [ -n "$MON" ]; then
    sed -i "s/DRM_MODE_CONNECTOR_VIRTUAL/index ? DRM_MODE_CONNECTOR_DisplayPort : DRM_MODE_CONNECTOR_eDP/" $W/gpu/virtgpu_display.c
    grep -q "index ? DRM_MODE_CONNECTOR_DisplayPort" $W/gpu/virtgpu_display.c
    # QEMU without a window leaves the second screen off
    sed -i "s/^\t\tvgdev->outputs\[i\].info = resp->pmodes\[i\];/\t\tif (i) { resp->pmodes[i].enabled = cpu_to_le32(1); resp->pmodes[i].r.width = cpu_to_le32(1280); resp->pmodes[i].r.height = cpu_to_le32(800); }\n&/" $W/gpu/virtgpu_vq.c
    grep -q "if (i) { resp->pmodes" $W/gpu/virtgpu_vq.c
  fi
  if [ "$MON" = hdcp ]; then
    # its own copy of the helper: drm_display_helper.ko is not loaded for this module
    cat > $W/gpu/mon_hdcp.h <<H
static const struct drm_prop_enum_list mon_cp[] = { { 0, "Undesired" }, { 1, "Desired" }, { 2, "Enabled" } };
static const struct drm_prop_enum_list mon_ct[] = { { 0, "HDCP Type0" }, { 1, "HDCP Type1" } };
static void mon_hdcp(struct drm_connector *c)
{
	struct drm_mode_config *m = &c->dev->mode_config;

	if (!m->content_protection_property)
		m->content_protection_property = drm_property_create_enum(c->dev, 0, "Content Protection", mon_cp, 3);
	if (!m->hdcp_content_type_property)
		m->hdcp_content_type_property = drm_property_create_enum(c->dev, 0, "HDCP Content Type", mon_ct, 2);
	drm_object_attach_property(&c->base, m->content_protection_property, 0);
	drm_object_attach_property(&c->base, m->hdcp_content_type_property, 0);
}
H
    sed -i "s/^\tdrm_connector_helper_add(connector.*/&\n\tmon_hdcp(connector);/; 0,/^static /s//#include \"mon_hdcp.h\"\nstatic /" $W/gpu/virtgpu_display.c
    grep -q "^.mon_hdcp(connector)" $W/gpu/virtgpu_display.c
  fi
  printf "virtio-gpu-y := virtgpu_drv.o virtgpu_kms.o virtgpu_gem.o virtgpu_vram.o virtgpu_display.o virtgpu_vq.o virtgpu_fence.o virtgpu_object.o virtgpu_debugfs.o virtgpu_plane.o virtgpu_ioctl.o virtgpu_prime.o virtgpu_trace_points.o virtgpu_submit.o\nobj-m += virtio-gpu.o\nccflags-y += -DCONFIG_DRM_VIRTIO_GPU_KMS=1 -I\$(src)\n" > $W/gpu/Kbuild
  printf "obj-m += virtio_dma_buf.o\n" > $W/dmabuf/Kbuild
  M="make -C /build/src O=/build/out ARCH=x86_64 LLVM=$C/bin/ CC=$(ls $C/bin/clang-[0-9]* | head -n 1)"
  $M M=$W/dmabuf modules
  $M M=$W/gpu KBUILD_EXTRA_SYMBOLS=$W/dmabuf/Module.symvers modules
  cp $W/gpu/virtio-gpu.ko $W/dmabuf/virtio_dma_buf.ko /dest/
  chmod 644 /dest/*.ko; chown '"$(id -u):$(id -g)"' /dest/*.ko'
ls -la "$DEST"
