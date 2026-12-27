#!/usr/bin/env python3
"""patch_mesa_hasvk.py -- change hasvk, Mesa's driver for Intel graphics of the 4th and 5th generation, for Android 17. Runs in Mesa's
source folder, on unchanged files.

Mesa no longer develops hasvk. Its driver for newer chips, anv, has learned since then what Android asks for today; where that is the same
thing, it is done as there (src/intel/vulkan, MIT licence like all of Mesa).

Pictures for the screen: Android 14 and newer creates them first and says only at vkBindImageMemory2 which memory they are in. hasvk expects
the memory at once. Now every such picture is laid out when its memory is known, and both ways of creating one end in the same code.

Video and camera pictures: a buffer from Android's allocator (minigbm) has up to three parts, at places that only the allocator knows, and in
YV12 the two colour parts are the other way round than in Vulkan. hasvk took everything for NV12, which made video green. The allocator is
asked now; Mesa's shared code can do that, and also describes such buffers to apps better than hasvk's own.

Waiting: a buffer that is shared with other programs is marked so, and the kernel lets one wait until the other has finished drawing.

10 bit video (P010): these chips cannot read it. Such a buffer is refused now; without this the driver crashes at it.

Vulkan version: with android-strict (Mesa's default for Android) hasvk says 1.1, and Google's camera HAL needs 1.2. It is now what it is on
Linux: 1.3 for the 5th generation, 1.2 for the 4th.

Questions about buffer formats: apps may leave out VkExternalImageFormatProperties. hasvk then said that it does not know the format, and
Chrome's GPU process started again and again.

That these things are needed was found by belgianwaves (Haswell) and alesimula (Broadwell). Compared with the driver before in
tools/vulkan-test/run_hasvk.py, on simulated chips; not yet run on a real one.
"""
import re
import sys

HASVK = 'src/intel/vulkan_hasvk/'
SHARED = 'src/vulkan/runtime/vk_android.c'


def change(path, *changes):
    """changes: (what is there, what comes in its place). Each must be there exactly once."""
    text = open(path).read()
    for old, new in changes:
        if text.count(old) != 1:
            sys.exit(f'{path}: found {text.count(old)} times instead of once: {old!r}')
        text = text.replace(old, new)
    open(path, 'w').write(text)
    print('patched:', path)


def function(path, name, new=''):
    """put new in the place of a whole function"""
    text = open(path).read()
    found = list(re.finditer(r'^[\w ]+\n' + name + r'\([^;]*?^}\n', text, re.M | re.S)) or \
        list(re.finditer(r'^[\w ]+\n' + name + r'\(.*?^}\n', text, re.M | re.S))
    if len(found) != 1:
        sys.exit(f'{path}: found {name} {len(found)} times instead of once')
    open(path, 'w').write(text[:found[0].start()] + new.lstrip('\n') + text[found[0].end():])
    print('patched:', path, name)


# --- What Mesa's shared code knows of the allocator's formats

change(SHARED,
       ('#include "vk_android.h"\n', '''#include "vk_android.h"

/* minigbm's own name for YV12 with Android's rules for the length of a row */
#define DRM_FORMAT_YVU420_ANDROID fourcc_code('9', '9', '9', '7')
'''),
       ('   if (info.drm_fourcc == DRM_FORMAT_YVU420) {',
        '   if (info.drm_fourcc == DRM_FORMAT_YVU420 || info.drm_fourcc == DRM_FORMAT_YVU420_ANDROID) {'),
       ('   case DRM_FORMAT_YVU420:\n', '   case DRM_FORMAT_YUV420:\n   case DRM_FORMAT_YVU420_ANDROID:\n   case DRM_FORMAT_YVU420:\n'),
       ('   case DRM_FORMAT_XBGR8888:\n', '''   case DRM_FORMAT_RGB565:
      external_format = VK_FORMAT_R5G6B5_UNORM_PACK16;
      break;
   case DRM_FORMAT_XRGB8888:
   case DRM_FORMAT_ARGB8888:
      external_format = VK_FORMAT_B8G8R8A8_UNORM;
      break;
   case DRM_FORMAT_ABGR8888:
   case DRM_FORMAT_XBGR8888:
'''),
       ('   p->formatFeatures = format_properties.formatProperties.optimalTilingFeatures;\n',
        '''   if (p->format == VK_FORMAT_UNDEFINED && !format_properties.formatProperties.optimalTilingFeatures) {
      mesa_loge("The hardware cannot read external format %d", external_format);
      return VK_ERROR_INVALID_EXTERNAL_HANDLE;
   }

   p->formatFeatures = format_properties.formatProperties.optimalTilingFeatures;
'''))

# --- anv_android.c: formats, and the memory of a picture for the screen

ANDROID = HASVK + 'anv_android.c'
# without these two, Mesa's shared function answers
function(ANDROID, 'anv_GetAndroidHardwareBufferPropertiesANDROID')
function(ANDROID, 'get_ahw_buffer_format_properties2')
function(ANDROID, 'vk_format_from_android', '''
VkFormat
vk_format_from_android(unsigned android_format, unsigned android_usage)
{
   const bool camera = android_usage & AHARDWAREBUFFER_USAGE_CAMERA_MASK;

   if (android_format == AHARDWAREBUFFER_FORMAT_YV12)
      return VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM;
   if (android_format == AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420 ||
       (android_format == AHARDWAREBUFFER_FORMAT_IMPLEMENTATION_DEFINED && camera))
      return VK_FORMAT_G8_B8R8_2PLANE_420_UNORM;
   if (android_format == AHARDWAREBUFFER_FORMAT_IMPLEMENTATION_DEFINED)
      return VK_FORMAT_R8G8B8A8_UNORM;
   return vk_ahb_format_to_image_format(android_format);
}
''')
SHARED_WITH_OTHERS = 'ANV_BO_ALLOC_EXTERNAL | ANV_BO_ALLOC_IMPLICIT_SYNC | ANV_BO_ALLOC_IMPLICIT_WRITE'
change(ANDROID,
       ('   case VK_FORMAT_G8_B8R8_2PLANE_420_UNORM:\n      return AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420;\n',
        '''   case VK_FORMAT_G8_B8R8_2PLANE_420_UNORM:
      return AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420;
   case VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM:
      return AHARDWAREBUFFER_FORMAT_YV12;
'''),
       ('VkResult result = anv_device_import_bo(device, dma_buf, 0,',
        f'VkResult result = anv_device_import_bo(device, dma_buf,\n                                          {SHARED_WITH_OTHERS},'))
function(ANDROID, 'anv_image_init_from_gralloc', '''
VkResult
anv_image_init_from_gralloc(struct anv_device *device,
                            struct anv_image *image,
                            const VkImageCreateInfo *base_info,
                            const VkNativeBufferANDROID *gralloc_info)
{
   struct anv_image_create_info create_info = { .vk_info = base_info };

   /* leaves the layout open, because there is a VkNativeBufferANDROID */
   VkResult result = anv_image_init(device, image, &create_info);
   if (result != VK_SUCCESS)
      return result;

   result = anv_image_bind_from_gralloc(device, image, gralloc_info);
   if (result != VK_SUCCESS)
      anv_image_finish(image);
   return result;
}
''')
function(ANDROID, 'anv_image_bind_from_gralloc', '''
/* build.sh and hook.sh know a driver with these changes by this text */
__attribute__((used, retain)) static const char dessert_hasvk_marker[] = "DESSERT_HASVK=2";

VkResult
anv_image_bind_from_gralloc(struct anv_device *device,
                            struct anv_image *image,
                            const VkNativeBufferANDROID *gralloc_info)
{
   const native_handle_t *handle = gralloc_info->handle;
   if (!handle || handle->numFds < 1 || handle->data[0] < 0)
      return vk_error(device, VK_ERROR_INVALID_EXTERNAL_HANDLE);

   /* The file descriptor stays gralloc's; the bo has its own hold on the memory. */
   struct anv_bo *bo;
   VkResult result = anv_device_import_bo(device, handle->data[0],
                                          %s,
                                          0 /* client_address */, &bo);
   if (result != VK_SUCCESS)
      return vk_errorf(device, result, "cannot import the memory of a VkNativeBufferANDROID");

   if (image->n_planes == 0) {
      result = anv_image_layout_from_bo(device, image, bo, gralloc_info->stride);
      if (result != VK_SUCCESS)
         goto fail;
   }
   assert(!image->disjoint && image->n_planes == 1);

   VkMemoryRequirements2 needs = { .sType = VK_STRUCTURE_TYPE_MEMORY_REQUIREMENTS_2 };
   anv_image_get_memory_requirements(device, image, image->vk.aspects, &needs);
   const uint64_t needed = align64(needs.memoryRequirements.size, needs.memoryRequirements.alignment);
   if (needed > bo->size) {
      result = vk_errorf(device, VK_ERROR_INVALID_EXTERNAL_HANDLE,
                         "a VkNativeBufferANDROID has %%"PRIu64" bytes, its image needs %%"PRIu64,
                         bo->size, needed);
      goto fail;
   }

   struct anv_address *address = &image->bindings[ANV_IMAGE_MEMORY_BINDING_MAIN].address;
   assert(address->bo == NULL && address->offset == 0);
   address->bo = bo;
   image->from_gralloc = true;
   return VK_SUCCESS;

fail:
   anv_device_release_bo(device, bo);
   return result;
}
''' % SHARED_WITH_OTHERS)
change(HASVK + 'anv_android.h',
       ('unsigned anv_ahb_format_for_vk_format(', '''struct anv_bo;

/* in anv_image.c: lay out an image in memory that has rows of so many pixels */
VkResult anv_image_layout_from_bo(struct anv_device *device,
                                  struct anv_image *image,
                                  struct anv_bo *bo,
                                  uint32_t pixels_per_row);

unsigned anv_ahb_format_for_vk_format('''))

# --- anv_image.c: the layout

IMAGE = HASVK + 'anv_image.c'
change(IMAGE,
       ('#include "vk_format.h"\n', '''#include "vk_format.h"
#if DETECT_OS_ANDROID && ANDROID_API_LEVEL >= 26
#include "vk_android.h"
#include "vk_common_entrypoints.h"
#endif
'''),
       # The parts of a picture may be in any order in the memory (as in anv).
       ('''
      /* We require that surfaces be added in memory-order. This simplifies the
       * layout validation required by
       * VkImageDrmFormatModifierExplicitCreateInfoEXT,
       */
      if (unlikely(offset < container->size)) {
         return vk_errorf(device,
                          VK_ERROR_INVALID_DRM_FORMAT_MODIFIER_PLANE_LAYOUT_EXT,
                          "VkImageDrmFormatModifierExplicitCreateInfoEXT::"
                          "pPlaneLayouts[]::offset is too small");
      }
''', ''),
       ('   if (__builtin_add_overflow(offset, size, &container->size)) {',
        '   uint64_t end;\n   if (__builtin_add_overflow(offset, size, &end)) {'),
       ('   container->alignment = MAX2(container->alignment, alignment);\n',
        '   container->size = MAX2(container->size, end);\n   container->alignment = MAX2(container->alignment, alignment);\n'),
       ('   assert(test_range->offset >= memory_range_end(*accum_range));\n', ''),
       # The length of a row is given in pixels and is a different number of bytes for every part (as in anv).
       ('''   isl_surf_usage_flags_t isl_extra_usage_flags)
{
   const struct intel_device_info *devinfo = device->info;
   VkResult result;

   u_foreach_bit(b, image->vk.aspects) {
      VkImageAspectFlagBits aspect = 1 << b;
''', '''   isl_surf_usage_flags_t isl_extra_usage_flags)
{
   const struct intel_device_info *devinfo = device->info;
   const uint32_t pixels_per_row = stride;
   VkResult result;

   /* Android's YV12 has Cr before Cb, Vulkan's format with three planes Cb before Cr. */
   const bool cr_first = image->from_ahb && image->vk.format == VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM;

   u_foreach_bit(b, image->vk.aspects) {
      VkImageAspectFlagBits aspect = 1 << b;
      if (cr_first && aspect != VK_IMAGE_ASPECT_PLANE_0_BIT)
         aspect ^= VK_IMAGE_ASPECT_PLANE_1_BIT | VK_IMAGE_ASPECT_PLANE_2_BIT;
'''),
       ('''         anv_get_format_plane(devinfo, image->vk.format, plane, image->vk.tiling);

      VkImageUsageFlags vk_usage''', '''         anv_get_format_plane(devinfo, image->vk.format, plane, image->vk.tiling);

      if (pixels_per_row) {
         stride = pixels_per_row * (isl_format_get_layout(plane_format.isl_format)->bpb / 8) /
                  MAX2(plane_format.denominator_scales[0], 1);
      }

      VkImageUsageFlags vk_usage'''),
       # A picture whose places are given is also used for more than hasvk told the layout code.
       ('''                                   primary_layout->rowPitch,
                                   isl_tiling_flags,
                                   isl_extra_usage_flags);''', '''                                   primary_layout->rowPitch,
                                   isl_tiling_flags,
                                   choose_isl_surf_usage(image->vk.create_flags,
                                                         vk_image_usage(&image->vk, aspect),
                                                         isl_extra_usage_flags, aspect));'''),
       # Pictures for the screen wait for their memory (the first half is as in anv).
       ('   image->n_planes = anv_get_format_planes(image->vk.format);\n   image->from_wsi =', '''#ifdef VK_USE_PLATFORM_ANDROID_KHR
   if (vk_find_struct_const(pCreateInfo->pNext, IMAGE_SWAPCHAIN_CREATE_INFO_KHR) ||
       vk_find_struct_const(pCreateInfo->pNext, NATIVE_BUFFER_ANDROID))
      return VK_SUCCESS;
#endif

   image->n_planes = anv_get_format_planes(image->vk.format);
   image->from_wsi ='''))
function(IMAGE, 'resolve_ahw_image', '''
VkResult
anv_image_layout_from_bo(struct anv_device *device,
                         struct anv_image *image,
                         struct anv_bo *bo,
                         uint32_t pixels_per_row)
{
   enum isl_tiling tiling;
   VkResult result = anv_device_get_bo_tiling(device, bo, &tiling);
   if (result != VK_SUCCESS)
      return vk_errorf(device, result, "cannot find out the tiling of an Android buffer");

   image->vk.tiling = tiling == ISL_TILING_LINEAR ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL;
   image->n_planes = anv_get_format_planes(image->vk.format);
   return add_all_surfaces_implicit_layout(device, image, NULL, pixels_per_row,
                                           1u << tiling, ISL_SURF_USAGE_DISABLE_AUX_BIT);
}

#if DETECT_OS_ANDROID && ANDROID_API_LEVEL >= 26
/* The format, for an image that was created without one. */
static VkFormat
format_of_ahw(struct anv_device *device, struct AHardwareBuffer *ahw)
{
   VkAndroidHardwareBufferFormatPropertiesANDROID format = {
      .sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_FORMAT_PROPERTIES_ANDROID,
   };
   VkAndroidHardwareBufferPropertiesANDROID properties = {
      .sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_PROPERTIES_ANDROID,
      .pNext = &format,
   };
   if (vk_common_GetAndroidHardwareBufferPropertiesANDROID(anv_device_to_handle(device), ahw,
                                                           &properties) == VK_SUCCESS &&
       format.externalFormat != VK_FORMAT_UNDEFINED)
      return format.externalFormat;

   AHardwareBuffer_Desc desc;
   AHardwareBuffer_describe(ahw, &desc);
   return vk_format_from_android(desc.format, desc.usage);
}

/* Lay the image out as the allocator says. False if it does not say, or if the hardware cannot do it. */
static bool
layout_from_gralloc(struct anv_device *device, struct anv_image *image, struct anv_device_memory *mem)
{
   VkImageDrmFormatModifierExplicitCreateInfoEXT places;
   VkSubresourceLayout planes[ISL_MODIFIER_MAX_PLANES];
   if (vk_android_get_ahb_layout(mem->ahw, &places, planes, ARRAY_SIZE(planes)) != VK_SUCCESS ||
       places.drmFormatModifierPlaneCount != image->n_planes)
      return false;

   const struct isl_drm_modifier_info *modifier =
      places.drmFormatModifier == DRM_FORMAT_MOD_INVALID ? NULL : isl_drm_modifier_get_info(places.drmFormatModifier);
   enum isl_tiling tiling;
   if (modifier) {
      tiling = modifier->tiling;
      image->vk.tiling = VK_IMAGE_TILING_DRM_FORMAT_MODIFIER_EXT;
      image->vk.drm_format_mod = modifier->modifier;
   } else {
      if (anv_device_get_bo_tiling(device, mem->bo, &tiling) != VK_SUCCESS)
         return false;
      image->vk.tiling = tiling == ISL_TILING_LINEAR ? VK_IMAGE_TILING_LINEAR : VK_IMAGE_TILING_OPTIMAL;
   }
   if (add_all_surfaces_explicit_layout(device, image, NULL, &places, 1u << tiling,
                                        ISL_SURF_USAGE_DISABLE_AUX_BIT) == VK_SUCCESS)
      return true;

   /* as if nothing had been tried */
   image->vk.drm_format_mod = DRM_FORMAT_MOD_INVALID;
   for (int i = 0; i < ANV_IMAGE_MEMORY_BINDING_END; i++)
      image->bindings[i].memory_range = (struct anv_image_memory_range) { .binding = i };
   return false;
}
#endif

static void
resolve_ahw_image(struct anv_device *device,
                  struct anv_image *image,
                  struct anv_device_memory *mem)
{
#if DETECT_OS_ANDROID && ANDROID_API_LEVEL >= 26
   if (image->vk.format == VK_FORMAT_UNDEFINED)
      vk_image_set_format(&image->vk, format_of_ahw(device, mem->ahw));
   image->n_planes = anv_get_format_planes(image->vk.format);

   if (!layout_from_gralloc(device, image, mem)) {
      AHardwareBuffer_Desc desc;
      AHardwareBuffer_describe(mem->ahw, &desc);
      ASSERTED VkResult result = anv_image_layout_from_bo(device, image, mem->bo, desc.stride);
      assert(result == VK_SUCCESS);
   }
   check_memory_bindings(device, image);
#endif
}
''')

# --- The Vulkan version, and questions about formats

change(HASVK + 'anv_device.c',
       ('#ifdef ANDROID_STRICT\n#define ANV_API_VERSION ', '#if 0 /* Dessert: as on Linux */\n#define ANV_API_VERSION '),
       ('#if DETECT_OS_ANDROID\n      .apiVersion = ', '#if 0 /* Dessert: as on Linux */\n      .apiVersion = '))
change(HASVK + 'anv_formats.c',
       ('''         if (ahw_supported && external_props) {
            external_props->externalMemoryProperties = android_image_props;
''', '''         if (ahw_supported && !external_props)
            break; /* Dessert: the caller does not want to know more */
         if (ahw_supported) {
            external_props->externalMemoryProperties = android_image_props;
'''))
