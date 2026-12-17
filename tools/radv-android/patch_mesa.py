#!/usr/bin/env python3
"""Run from the Mesa source root; idempotent.

RADV's own vkGetAndroidHardwareBufferPropertiesANDROID returns format UNDEFINED / externalFormat 0 for a YV12 buffer, so Skia fails
("Failed to create valid YCbCr conversion information") and SurfaceFlinger aborts. Renaming it makes the entrypoint table fall back to
the common vk_common_ implementation, which reports YV12 as external format G8_B8_R8_3PLANE_420.

DESSERT Android's minigbm backend cannot allocate TMZ-protected buffers. Disable RADV's TMZ capability so Android does not select protected
rendering paths that the allocator cannot satisfy.

Two graphics queues: HWUI (apps) and RenderEngine (SurfaceFlinger) on Skia-Vulkan want 2 queues in the graphics family and abort
("queueCount < kRequestedQueueCount") with RADV's 1, which is why hook.sh had to keep AMD on Skia-GL. An amdgpu context has one GFX
ring per priority, so the second GENERAL queue gets its own amdgpu context and submits to ring 0 too (ring 1 does not exist for
GFX: VK_ERROR_DEVICE_LOST flood, seen by fukayatti/gbos-x86-port). Idea from alesimula/project-churro and fukayatti/gbos-x86-port,
both working on Ryzen APUs (Raven2, Renoir).

Vulkan 1.4 on Android: with android-strict (Mesa's default for Android builds) RADV reports only Vulkan 1.1. Google's camera HAL
(vulkano, VcEffects) needs 1.2 or newer. Report what RADV reports on Linux; the Android extension allow-list stays.
Idea from alesimula/project-churro."""
import sys

P = 'src/amd/vulkan/radv_android.c'
OLD = 'VkResult\nradv_GetAndroidHardwareBufferPropertiesANDROID('
NEW = 'static VkResult __attribute__((unused))\ndessert_unused_radv_GetAndroidHardwareBufferPropertiesANDROID('
TMZ_P = 'src/amd/vulkan/radv_physical_device.c'
TMZ_OLD = '''bool
radv_tmz_enabled(const struct radv_physical_device *pdev)
{
   const struct radv_instance *instance = radv_physical_device_instance(pdev);

   /* TODO: Fix GFX/SDMA rings hang on GFX9 APUs. */
   const bool radv_supports_tmz = pdev->info.gfx_level >= GFX10 || pdev->info.family == CHIP_VEGA10;

   return pdev->info.has_tmz_support && radv_supports_tmz && !(RADV_DEBUG(instance, NO_TMZ));
}'''
TMZ_NEW = '''bool
radv_tmz_enabled(const struct radv_physical_device *pdev)
{
    (void)pdev;
   return false;
}'''
TMZ_PREVIOUS = '''bool
radv_tmz_enabled(const struct radv_physical_device *pdev)
{
   return false;
}'''

def patch_once(path, old, new, previous=None):
    source = open(path).read()
    if new in source:
        print('already patched:', path)
    elif previous and previous in source:
        open(path, 'w').write(source.replace(previous, new))
        print('updated patch:', path)
    elif source.count(old) != 1:
        sys.exit(f'{path}: anchor found {source.count(old)} times')
    else:
        open(path, 'w').write(source.replace(old, new))
        print('patched:', path)


QF_P = 'src/amd/vulkan/radv_physical_device.c'
QF_OLD = '''            .queueFlags = gfx_flags | radv_queue_family_protected_flag(pdev, RADV_QUEUE_GENERAL),
            .queueCount = 1,'''
QF_NEW = '''            .queueFlags = gfx_flags | radv_queue_family_protected_flag(pdev, RADV_QUEUE_GENERAL),
            .queueCount = 2, /* DESSERT: Android's HWUI and RenderEngine need 2 graphics queues */'''

# Marker hook.sh looks for (grep) before it puts the UI on Skia-Vulkan: an older RADV with one graphics queue would abort every app.
MARK_ANCHOR = '#include "radv_physical_device.h"\n'
MARK_NEW = MARK_ANCHOR + '''/* DESSERT: hook.sh checks for this string before running the UI on Skia-Vulkan */
const char dessert_radv_marker[] __attribute__((used, retain)) = "DESSERT_RADV_GFX_QUEUES=2";
'''

QH_P = 'src/amd/vulkan/radv_queue.h'
QH_OLD = 'enum amd_ip_type radv_queue_ring(const struct radv_queue *queue);\n'
QH_NEW = QH_OLD + '''
/* DESSERT: every GENERAL queue submits to GFX ring 0 (an amdgpu context has one GFX ring); the second one on its own context. */
static inline int
radv_queue_ring_index(const struct radv_queue *queue)
{
   return queue->state.qf == RADV_QUEUE_GENERAL ? 0 : queue->vk.index_in_family;
}
'''

Q_P = 'src/amd/vulkan/radv_queue.c'
Q_INIT_OLD = '''   VkResult result = vk_queue_init(&queue->vk, &device->vk, create_info, idx);
   if (result != VK_SUCCESS)
      return result;
'''
Q_INIT_NEW = Q_INIT_OLD + '''
   /* DESSERT: the second GENERAL queue gets a private amdgpu context (own scheduler entity and fences) on GFX ring 0 */
   if (queue->state.qf == RADV_QUEUE_GENERAL && idx > 0) {
      struct radeon_winsys_ctx *ctx;
      result = device->ws->ctx_create(device->ws, queue->priority, &ctx);
      if (result != VK_SUCCESS)
         goto fail;
      queue->hw_ctx = ctx;
   }
'''
Q_FINI_OLD = '''   radv_queue_state_finish(&queue->state, device);
   vk_queue_finish(&queue->vk);
}
'''
Q_FINI_NEW = '''   radv_queue_state_finish(&queue->state, device);
   vk_queue_finish(&queue->vk);

   /* DESSERT: the private context of a second GENERAL queue (radv_queue_init) */
   if (queue->state.qf == RADV_QUEUE_GENERAL && queue->hw_ctx && queue->hw_ctx != device->hw_ctx[queue->priority])
      device->ws->ctx_destroy(queue->hw_ctx);
}
'''
Q_FAIL_OLD = '''fail:
   vk_queue_finish(&queue->vk);
   return result;
}
'''
Q_FAIL_NEW = '''fail:
   /* DESSERT: drop the private context of a second GENERAL queue */
   if (queue->state.qf == RADV_QUEUE_GENERAL && queue->hw_ctx && queue->hw_ctx != device->hw_ctx[queue->priority])
      device->ws->ctx_destroy(queue->hw_ctx);
   vk_queue_finish(&queue->vk);
   return result;
}
'''
RING_FILES = [Q_P, 'src/amd/vulkan/tools/radv_debug_hang.c']

API_P = 'src/amd/vulkan/radv_instance.h'
API_OLD = '''#ifdef ANDROID_STRICT
#define RADV_API_VERSION VK_MAKE_VERSION(1, 1, VK_HEADER_VERSION)
#else
#define RADV_API_VERSION     VK_MAKE_VERSION(1, 4, VK_HEADER_VERSION)
#define RADV_API_VERSION_1_3 VK_MAKE_VERSION(1, 3, VK_HEADER_VERSION)
#endif
'''
API_NEW = '''/* DESSERT: Vulkan 1.4 (1.3 before GFX8) on Android too, as on Linux: Google's camera HAL needs 1.2+ */
#define RADV_API_VERSION     VK_MAKE_VERSION(1, 4, VK_HEADER_VERSION)
#define RADV_API_VERSION_1_3 VK_MAKE_VERSION(1, 3, VK_HEADER_VERSION)
'''


def ring_index(path):
    """queue_index / ctx_wait_idle ring argument: queue->vk.index_in_family -> radv_queue_ring_index(queue)."""
    source = open(path).read()
    new = source.replace('.queue_index = queue->vk.index_in_family,', '.queue_index = radv_queue_ring_index(queue),')
    new = new.replace('ring, queue->vk.index_in_family)', 'ring, radv_queue_ring_index(queue))')
    if 'queue->vk.index_in_family' in new.replace('return queue->state.qf == RADV_QUEUE_GENERAL ? 0 : queue->vk.index_in_family;', ''):
        sys.exit(f'{path}: an index_in_family use is left that the ring patch does not know')
    if new == source:
        if 'radv_queue_ring_index(queue)' not in source:
            sys.exit(f'{path}: no ring index anchor')
        print('already patched:', path)
    else:
        open(path, 'w').write(new)
        print('patched:', path)


DRIVER = sys.argv[1] if len(sys.argv) > 1 else 'amd'
if DRIVER == 'amd':
    patch_once(P, OLD, NEW)
    patch_once(TMZ_P, TMZ_OLD, TMZ_NEW, TMZ_PREVIOUS)
    patch_once(QF_P, QF_OLD, QF_NEW)
    patch_once(QF_P, MARK_ANCHOR, MARK_NEW)
    patch_once(QH_P, QH_OLD, QH_NEW)
    patch_once(Q_P, Q_INIT_OLD, Q_INIT_NEW)
    patch_once(Q_P, Q_FINI_OLD, Q_FINI_NEW)
    patch_once(Q_P, Q_FAIL_OLD, Q_FAIL_NEW)
    for f in RING_FILES:
        ring_index(f)
    patch_once(API_P, API_OLD, API_NEW)
else:
    print('no patches for', DRIVER)
