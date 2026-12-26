// Shows what hasvk makes of Android's buffers, on an Intel chip that does not exist: this program answers in the place of the i915 kernel
// driver, of the memory allocator (minigbm) and of libnativewindow. Its own functions come before those of the libraries, because it exports
// them (-rdynamic) and Android's linker asks the program first. Nothing is drawn.
//   hasvk_test DRIVER.so CHIP      CHIP: the PCI id, in hex. run_hasvk.py starts it.
#include <dlfcn.h>
#include <drm/drm.h>
#include <drm/drm_fourcc.h>
#include <drm/i915_drm.h>
#include <errno.h>
#include <fcntl.h>
#include <hardware/gralloc.h>
#include <hardware/hwvulkan.h>
#include <linux/dma-buf.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysmacros.h>
#include <unistd.h>
#include <vndk/hardware_buffer.h>
#include <vulkan/vk_android_native_buffer.h>
#include <vulkan/vulkan.h>
#include <vulkan/vulkan_android.h>

#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

#undef version_major      // hardware.h has macros with these names
#undef version_minor

#define EXPORT extern "C" __attribute__((visibility("default")))

static int chip_id;

// ---- the kernel driver

struct Memory {
    int fd;
    uint64_t size;
    uint32_t tiling;
};
static std::map<uint32_t, Memory> memories;                 // by GEM handle
static std::map<ino_t, uint32_t> tilings;                   // of the allocator's buffers
static uint32_t last_handle, last_context;
static int chip_fd = -1;
static std::map<uint32_t, uint64_t> drawn_flags;            // of the last command: how each buffer was used

static ino_t inode(int fd) {
    struct stat s;
    fstat(fd, &s);
    return s.st_ino;
}

EXPORT int fstat(int fd, struct stat* out) {
    int result = syscall(SYS_fstat, fd, out);
    if (fd >= 0 && fd == chip_fd) out->st_rdev = makedev(226, 128);
    return result;
}

static uint32_t new_memory(uint64_t size) {
    int fd = memfd_create("gem", 0);
    ftruncate(fd, size);
    memories[++last_handle] = {fd, size, I915_TILING_NONE};
    return last_handle;
}

static int get_param(drm_i915_getparam_t* ask) {
    bool gen8 = (chip_id & 0xff00) == 0x1600, haswell = (chip_id & 0xff00) == 0x0a00;
    switch (ask->param) {
        case I915_PARAM_CHIPSET_ID: *ask->value = chip_id; return 0;
        case I915_PARAM_REVISION: *ask->value = 9; return 0;
        case I915_PARAM_HAS_ALIASING_PPGTT: *ask->value = gen8 ? 3 : 2; return 0;
        case I915_PARAM_SLICE_MASK: *ask->value = 1; return 0;
        case I915_PARAM_SUBSLICE_MASK: *ask->value = gen8 ? 7 : haswell ? 3 : 1; return 0;
        case I915_PARAM_SUBSLICE_TOTAL: *ask->value = gen8 ? 3 : haswell ? 2 : 1; return 0;
        case I915_PARAM_EU_TOTAL: *ask->value = gen8 ? 24 : haswell ? 20 : 16; return 0;
        case I915_PARAM_CMD_PARSER_VERSION: *ask->value = 10; return 0;
        case I915_PARAM_MMAP_GTT_VERSION: *ask->value = 4; return 0;
        case I915_PARAM_CS_TIMESTAMP_FREQUENCY: *ask->value = 12500000; return 0;
        default: *ask->value = 1; return 0;
    }
}

EXPORT int ioctl(int fd, int request, ...) {
    va_list list;
    va_start(list, request);
    void* data = va_arg(list, void*);
    va_end(list);
    if (static_cast<unsigned>(request) == DMA_BUF_IOCTL_EXPORT_SYNC_FILE) {         // hasvk asks for this first of all
        static_cast<dma_buf_export_sync_file*>(data)->fd = memfd_create("fence", 0);
        return 0;
    }
    if (fd != chip_fd || chip_fd < 0) return syscall(SYS_ioctl, fd, request, data);
    auto fail = [](int error) { errno = error; return -1; };
    auto known = [&](uint32_t handle) { return memories.count(handle) != 0; };
    switch (static_cast<unsigned>(request)) {
        case DRM_IOCTL_VERSION: {
            auto* v = static_cast<drm_version*>(data);
            v->version_major = 1;
            v->version_minor = 6;
            if (v->name && v->name_len >= 4) memcpy(v->name, "i915", 4);
            v->name_len = 4;
            v->date_len = v->desc_len = 0;
            return 0;
        }
        case DRM_IOCTL_GET_CAP: static_cast<drm_get_cap*>(data)->value = 3; return 0;
        case DRM_IOCTL_I915_GETPARAM: return get_param(static_cast<drm_i915_getparam_t*>(data));
        case DRM_IOCTL_I915_QUERY: return fail(EINVAL);     // as in a kernel from before it
        case DRM_IOCTL_I915_GEM_CONTEXT_CREATE:
        case DRM_IOCTL_I915_GEM_CONTEXT_CREATE_EXT: static_cast<drm_i915_gem_context_create*>(data)->ctx_id = ++last_context; return 0;
        case DRM_IOCTL_I915_GEM_CONTEXT_GETPARAM: {
            auto* p = static_cast<drm_i915_gem_context_param*>(data);
            p->value = p->param == I915_CONTEXT_PARAM_GTT_SIZE ? ((chip_id & 0xff00) == 0x1600 ? 1ull << 48 : 1ull << 31) : 0;
            return 0;
        }
        case DRM_IOCTL_I915_GEM_GET_APERTURE: {
            auto* a = static_cast<drm_i915_gem_get_aperture*>(data);
            a->aper_size = a->aper_available_size = 2048ull << 20;
            return 0;
        }
        case DRM_IOCTL_I915_GEM_CREATE: {
            auto* c = static_cast<drm_i915_gem_create*>(data);
            c->handle = new_memory(c->size);
            return 0;
        }
        case DRM_IOCTL_I915_GEM_USERPTR: {
            auto* u = static_cast<drm_i915_gem_userptr*>(data);
            u->handle = new_memory(u->user_size);
            return 0;
        }
        case DRM_IOCTL_I915_GEM_MMAP_OFFSET: {
            auto* m = static_cast<drm_i915_gem_mmap_offset*>(data);
            if (!known(m->handle)) return fail(ENOENT);
            m->offset = uint64_t{m->handle} << 36;
            return 0;
        }
        case DRM_IOCTL_I915_GEM_SET_TILING: {
            auto* t = static_cast<drm_i915_gem_set_tiling*>(data);
            if (!known(t->handle)) return fail(ENOENT);
            memories[t->handle].tiling = t->tiling_mode;
            return 0;
        }
        case DRM_IOCTL_I915_GEM_GET_TILING: {
            auto* t = static_cast<drm_i915_gem_get_tiling*>(data);
            if (!known(t->handle)) return fail(ENOENT);
            t->tiling_mode = memories[t->handle].tiling;
            t->swizzle_mode = I915_BIT_6_SWIZZLE_NONE;
            return 0;
        }
        case DRM_IOCTL_GEM_CLOSE: {
            uint32_t handle = static_cast<drm_gem_close*>(data)->handle;
            if (!known(handle)) return fail(EINVAL);
            close(memories[handle].fd);
            memories.erase(handle);
            return 0;
        }
        case DRM_IOCTL_PRIME_FD_TO_HANDLE: {
            auto* p = static_cast<drm_prime_handle*>(data);
            struct stat s;
            if (syscall(SYS_fstat, p->fd, &s)) return fail(EBADF);
            for (auto& [handle, memory] : memories) {
                if (inode(memory.fd) == s.st_ino) {
                    p->handle = handle;
                    return 0;
                }
            }
            memories[++last_handle] = {dup(p->fd), static_cast<uint64_t>(s.st_size), tilings[s.st_ino]};
            p->handle = last_handle;
            return 0;
        }
        case DRM_IOCTL_PRIME_HANDLE_TO_FD: {
            auto* p = static_cast<drm_prime_handle*>(data);
            if (!known(p->handle)) return fail(ENOENT);
            p->fd = dup(memories[p->handle].fd);
            return 0;
        }
        case DRM_IOCTL_SYNCOBJ_CREATE: static_cast<drm_syncobj_create*>(data)->handle = ++last_handle; return 0;
        case DRM_IOCTL_I915_GEM_EXECBUFFER2:
        case DRM_IOCTL_I915_GEM_EXECBUFFER2_WR: {
            auto* e = static_cast<drm_i915_gem_execbuffer2*>(data);
            auto* objects = reinterpret_cast<drm_i915_gem_exec_object2*>(e->buffers_ptr);
            for (uint32_t i = 0; i < e->buffer_count; i++) drawn_flags[objects[i].handle] = objects[i].flags;
            return 0;
        }
        default: return 0;
    }
}

EXPORT int open(const char* path, int flags, ...) {
    va_list list;
    va_start(list, flags);
    int mode = (flags & (O_CREAT | O_TMPFILE)) ? va_arg(list, int) : 0;
    va_end(list);
    if (!strcmp(path, "/dev/dri/renderD128")) return chip_fd = syscall(SYS_openat, AT_FDCWD, "/dev/null", O_RDWR | O_CLOEXEC, 0);
    return syscall(SYS_openat, AT_FDCWD, path, flags, mode);
}
EXPORT int __open_2(const char* path, int flags) { return open(path, flags); }

EXPORT void* mmap64(void* at, size_t size, int protection, int flags, int fd, off64_t offset) {
    if (fd >= 0 && fd == chip_fd) {
        auto found = memories.find(offset >> 36);
        if (found == memories.end()) return errno = EINVAL, MAP_FAILED;
        fd = found->second.fd;
        offset = 0;
    }
    return reinterpret_cast<void*>(syscall(SYS_mmap, at, size, protection, flags, fd, offset));
}
EXPORT void* mmap(void* at, size_t size, int protection, int flags, int fd, off_t offset) {
    return mmap64(at, size, protection, flags, fd, offset);
}

// ---- the allocator

struct Info {               // what minigbm answers to perform(4)
    uint32_t fourcc;
    int count, fds[4];
    uint64_t modifier;
    int offset[4], stride[4];
};

struct AHardwareBuffer {
    AHardwareBuffer_Desc desc;
    native_handle_t* handle;
    Info info;
    int references;
};
static std::vector<AHardwareBuffer*> buffers;

constexpr uint32_t kYv12Android = fourcc_code('9', '9', '9', '7');

static uint32_t up(uint32_t value, uint32_t to) { return (value + to - 1) / to * to; }

struct Kind {
    const char* name;
    uint32_t hal, fourcc;
    int bytes;              // a pixel of the first part
    uint64_t usage = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE | AHARDWAREBUFFER_USAGE_GPU_COLOR_OUTPUT;
};

static AHardwareBuffer* allocate(const Kind& kind, uint32_t width, uint32_t height, uint32_t tiling, bool with_modifier, bool half_missing = false) {
    auto* b = new AHardwareBuffer{};
    b->references = 1;
    Info& info = b->info;
    info.fourcc = kind.fourcc;
    info.modifier = !with_modifier ? DRM_FORMAT_MOD_INVALID : tiling == I915_TILING_X ? I915_FORMAT_MOD_X_TILED
                    : tiling == I915_TILING_Y ? I915_FORMAT_MOD_Y_TILED : DRM_FORMAT_MOD_LINEAR;
    uint32_t row = up(width * kind.bytes, tiling == I915_TILING_X ? 512 : tiling == I915_TILING_Y ? 128 : 64);
    uint32_t rows = up(height, tiling == I915_TILING_X ? 8 : tiling == I915_TILING_Y ? 32 : 4);
    uint32_t end = row * rows;
    info.count = 1;
    info.stride[0] = row;
    auto part = [&](uint32_t stride, uint32_t lines) {
        info.offset[info.count] = end;
        info.stride[info.count++] = stride;
        end += stride * lines;
    };
    switch (kind.fourcc) {
        case DRM_FORMAT_NV12: case DRM_FORMAT_P010: part(row, up(rows / 2, 32)); break;
        case kYv12Android: case DRM_FORMAT_YVU420: case DRM_FORMAT_YUV420: part(row / 2, rows / 2); part(row / 2, rows / 2); break;
    }
    int fd = memfd_create("buffer", 0);
    ftruncate(fd, up(end, 4096) / (half_missing ? 2 : 1));
    tilings[inode(fd)] = tiling;
    b->handle = native_handle_create(1, 0);
    b->handle->data[0] = fd;
    for (int i = 0; i < info.count; i++) info.fds[i] = fd;
    b->desc = {.width = width, .height = height, .layers = 1, .format = kind.hal, .usage = kind.usage, .stride = row / kind.bytes};
    buffers.push_back(b);
    return b;
}

EXPORT native_handle_t* native_handle_create(int fds, int ints) {
    auto* h = static_cast<native_handle_t*>(calloc(1, sizeof(native_handle_t) + sizeof(int) * (fds + ints)));
    h->version = sizeof(native_handle_t);
    h->numFds = fds;
    h->numInts = ints;
    return h;
}
EXPORT void AHardwareBuffer_describe(const AHardwareBuffer* b, AHardwareBuffer_Desc* out) { *out = b->desc; }
EXPORT const native_handle_t* AHardwareBuffer_getNativeHandle(const AHardwareBuffer* b) { return b->handle; }
EXPORT void AHardwareBuffer_acquire(AHardwareBuffer* b) { b->references++; }
EXPORT void AHardwareBuffer_release(AHardwareBuffer* b) { b->references--; }
EXPORT int AHardwareBuffer_allocate(const AHardwareBuffer_Desc* want, AHardwareBuffer** out) {
    printf("    the driver allocates format %#x, usage %#llx\n", want->format, static_cast<unsigned long long>(want->usage));
    uint32_t fourcc = want->format == AHARDWAREBUFFER_FORMAT_YV12 ? kYv12Android
                      : want->format == AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420 ? DRM_FORMAT_NV12 : DRM_FORMAT_ABGR8888;
    *out = allocate({"", want->format, fourcc, fourcc == DRM_FORMAT_ABGR8888 ? 4 : 1, want->usage}, want->width, want->height, I915_TILING_NONE, true);
    return 0;
}

static int perform(const gralloc_module_t*, int what, ...) {
    va_list list;
    va_start(list, what);
    auto* handle = va_arg(list, const native_handle_t*);
    void* out = va_arg(list, void*);
    va_end(list);
    for (auto* b : buffers) {
        if (b->handle != handle) continue;
        if (what == 4) return *static_cast<Info*>(out) = b->info, 0;
        if (what == 6) return static_cast<int32_t*>(out)[0] = (1 << 16) | (2 << 27), static_cast<int32_t*>(out)[1] = 3, 0;     // BT.709, limited
    }
    return -EINVAL;
}

EXPORT int hw_get_module(const char* id, const hw_module_t** out) {
    static gralloc_module_t module;
    if (strcmp(id, GRALLOC_HARDWARE_MODULE_ID)) return -ENOENT;
    module.common.tag = HARDWARE_MODULE_TAG;
    module.common.id = GRALLOC_HARDWARE_MODULE_ID;
    module.common.name = "CrOS Gralloc";
    module.perform = perform;
    *out = &module.common;
    return 0;
}

// ---- the test

[[noreturn]] static void fail(const char* what, int result = 0) {
    printf("FAILED: %s %d\n", what, result);
    exit(1);
}
static void ok(VkResult result, const char* what) {
    if (result != VK_SUCCESS) fail(what, result);
}

static hwvulkan_device_t* driver;
static VkInstance instance;
static VkPhysicalDevice chip;
static VkDevice device;
static VkQueue queue;
static VkCommandBuffer commands;

#define I(name) reinterpret_cast<PFN_##name>(driver->GetInstanceProcAddr(instance, #name))
#define D(name) reinterpret_cast<PFN_##name>(I(vkGetDeviceProcAddr)(device, #name))

// WITH_MODIFIER: the driver has laid it out by the allocator's modifier, and the parts have other names then.
static void show_layout(VkImage image, int parts, bool with_modifier) {
    VkMemoryRequirements needs;
    D(vkGetImageMemoryRequirements)(device, image, &needs);
    printf("    needs %llu, alignment %llu\n", (unsigned long long)needs.size, (unsigned long long)needs.alignment);
    for (int i = 0; i < parts; i++) {
        VkImageAspectFlags part = with_modifier ? VK_IMAGE_ASPECT_MEMORY_PLANE_0_BIT_EXT << i : parts == 1 ? VK_IMAGE_ASPECT_COLOR_BIT : VK_IMAGE_ASPECT_PLANE_0_BIT << i;
        VkImageSubresource which{part, 0, 0};
        VkSubresourceLayout at;
        D(vkGetImageSubresourceLayout)(device, image, &which, &at);
        printf("    part %d: offset %llu, row %llu\n", i, (unsigned long long)at.offset, (unsigned long long)at.rowPitch);
    }
}

// How the kernel is told that the driver draws into the memory.
static void draw(VkImage image, AHardwareBuffer* buffer) {
    drawn_flags.clear();
    VkCommandBufferBeginInfo begin{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
    ok(D(vkBeginCommandBuffer)(commands, &begin), "vkBeginCommandBuffer");
    VkClearColorValue red{{1, 0, 0, 1}};
    VkImageSubresourceRange all{VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
    D(vkCmdClearColorImage)(commands, image, VK_IMAGE_LAYOUT_GENERAL, &red, 1, &all);
    ok(D(vkEndCommandBuffer)(commands), "vkEndCommandBuffer");
    VkSubmitInfo submit{.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &commands};
    VkResult result = D(vkQueueSubmit)(queue, 1, &submit, VK_NULL_HANDLE);
    printf("    drawn: %d", result);
    for (auto& [handle, flags] : drawn_flags) {
        if (memories.count(handle) && inode(memories[handle].fd) == inode(buffer->handle->data[0])) {
            printf(", %s, %s", flags & EXEC_OBJECT_WRITE ? "written" : "NOT WRITTEN", flags & EXEC_OBJECT_ASYNC ? "NOBODY WAITS" : "others wait");
        }
    }
    printf("\n");
}

static int parts_of(uint32_t fourcc) {
    return fourcc == DRM_FORMAT_NV12 || fourcc == DRM_FORMAT_P010 ? 2
           : fourcc == DRM_FORMAT_YUV420 || fourcc == DRM_FORMAT_YVU420 || fourcc == kYv12Android ? 3 : 1;
}

static void app_buffer(const Kind& kind, uint32_t width, uint32_t height, uint32_t tiling, bool with_modifier) {
    printf("buffer %s %ux%u tiling %u%s\n", kind.name, width, height, tiling, with_modifier ? "" : " without modifier");
    auto* b = allocate(kind, width, height, tiling, with_modifier);
    VkAndroidHardwareBufferFormatPropertiesANDROID format{.sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_FORMAT_PROPERTIES_ANDROID};
    VkAndroidHardwareBufferPropertiesANDROID about{.sType = VK_STRUCTURE_TYPE_ANDROID_HARDWARE_BUFFER_PROPERTIES_ANDROID, .pNext = &format};
    VkResult result = D(vkGetAndroidHardwareBufferPropertiesANDROID)(device, b, &about);
    printf("  properties %d: size %llu, types %#x, format %d, external %llu, features %#x, model %d, range %d, chroma %d %d\n", result,
           (unsigned long long)about.allocationSize, about.memoryTypeBits, format.format, (unsigned long long)format.externalFormat,
           format.formatFeatures, format.suggestedYcbcrModel, format.suggestedYcbcrRange, format.suggestedXChromaOffset, format.suggestedYChromaOffset);
    if (result != VK_SUCCESS) return;

    for (bool external : {false, true}) {
        if (!external && format.format == VK_FORMAT_UNDEFINED) continue;
        VkExternalFormatANDROID other{.sType = VK_STRUCTURE_TYPE_EXTERNAL_FORMAT_ANDROID, .externalFormat = external ? format.externalFormat : 0};
        VkExternalMemoryImageCreateInfo memory_kind{.sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO, .pNext = &other,
            .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID};
        VkImageCreateInfo want{.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .pNext = &memory_kind, .imageType = VK_IMAGE_TYPE_2D,
            .format = external ? VK_FORMAT_UNDEFINED : format.format, .extent = {width, height, 1}, .mipLevels = 1, .arrayLayers = 1,
            .samples = VK_SAMPLE_COUNT_1_BIT, .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = VK_IMAGE_USAGE_SAMPLED_BIT};
        bool drawable = !external && parts_of(kind.fourcc) == 1;
        if (drawable) want.usage |= VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
        VkImage image;
        ok(D(vkCreateImage)(device, &want, nullptr, &image), "vkCreateImage");
        VkMemoryDedicatedAllocateInfo only{.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, .image = image};
        VkImportAndroidHardwareBufferInfoANDROID import{.sType = VK_STRUCTURE_TYPE_IMPORT_ANDROID_HARDWARE_BUFFER_INFO_ANDROID, .pNext = &only, .buffer = b};
        VkMemoryAllocateInfo allocate_info{.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .pNext = &import, .allocationSize = about.allocationSize};
        VkDeviceMemory memory;
        ok(D(vkAllocateMemory)(device, &allocate_info, nullptr, &memory), "vkAllocateMemory");
        VkBindImageMemoryInfo bind{.sType = VK_STRUCTURE_TYPE_BIND_IMAGE_MEMORY_INFO, .image = image, .memory = memory};
        printf("  %s image, bound: %d\n", external ? "external" : "ordinary", D(vkBindImageMemory2)(device, 1, &bind));
        show_layout(image, parts_of(kind.fourcc), with_modifier);

        // the shader's view of it
        VkSamplerYcbcrConversion conversion = VK_NULL_HANDLE;
        VkSamplerYcbcrConversionInfo use{.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_INFO};
        if (external) {
            VkSamplerYcbcrConversionCreateInfo c{.sType = VK_STRUCTURE_TYPE_SAMPLER_YCBCR_CONVERSION_CREATE_INFO, .pNext = &other,
                .ycbcrModel = format.suggestedYcbcrModel, .ycbcrRange = format.suggestedYcbcrRange, .components = format.samplerYcbcrConversionComponents};
            ok(D(vkCreateSamplerYcbcrConversion)(device, &c, nullptr, &conversion), "vkCreateSamplerYcbcrConversion");
            use.conversion = conversion;
        }
        VkImageViewCreateInfo look{.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .pNext = external ? &use : nullptr, .image = image,
            .viewType = VK_IMAGE_VIEW_TYPE_2D, .format = want.format, .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
        VkImageView view;
        ok(D(vkCreateImageView)(device, &look, nullptr, &view), "vkCreateImageView");
        if (drawable) draw(image, b);
        D(vkDestroyImageView)(device, view, nullptr);
        if (conversion) D(vkDestroySamplerYcbcrConversion)(device, conversion, nullptr);
        D(vkDestroyImage)(device, image, nullptr);
        D(vkFreeMemory)(device, memory, nullptr);
    }
    if (b->references != 1) printf("  REFERENCES %d\n", b->references);
}

// A picture for the screen. LATE: the memory is only known at vkBindImageMemory2 (Android 14 and newer).
static void screen_buffer(const Kind& kind, VkFormat format, uint32_t width, uint32_t height, uint32_t tiling, bool late, bool half_missing = false) {
    printf("screen %s %ux%u tiling %u, memory %s%s\n", kind.name, width, height, tiling, late ? "later" : "at once", half_missing ? ", too small" : "");
    auto* b = allocate(kind, width, height, tiling, true, half_missing);
    size_t before = memories.size();
    VkNativeBufferANDROID native{.sType = VK_STRUCTURE_TYPE_NATIVE_BUFFER_ANDROID, .handle = b->handle, .stride = static_cast<int>(b->desc.stride),
                                 .format = static_cast<int>(kind.hal), .usage = static_cast<int>(kind.usage)};
    VkImageSwapchainCreateInfoKHR chain{.sType = VK_STRUCTURE_TYPE_IMAGE_SWAPCHAIN_CREATE_INFO_KHR};
    VkImageCreateInfo want{.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .pNext = late ? static_cast<void*>(&chain) : &native, .imageType = VK_IMAGE_TYPE_2D,
        .format = format, .extent = {width, height, 1}, .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT,
        .tiling = VK_IMAGE_TILING_OPTIMAL,
        .usage = VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | VK_IMAGE_USAGE_TRANSFER_DST_BIT | VK_IMAGE_USAGE_SAMPLED_BIT};
    VkImage image = VK_NULL_HANDLE;
    VkResult result = D(vkCreateImage)(device, &want, nullptr, &image);
    printf("  created: %d\n", result);
    if (result == VK_SUCCESS && late) {
        VkBindImageMemoryInfo bind{.sType = VK_STRUCTURE_TYPE_BIND_IMAGE_MEMORY_INFO, .pNext = &native, .image = image};
        printf("  bound: %d\n", result = D(vkBindImageMemory2)(device, 1, &bind));
    }
    if (result == VK_SUCCESS) {
        show_layout(image, 1, false);
        VkImageViewCreateInfo look{.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO, .image = image, .viewType = VK_IMAGE_VIEW_TYPE_2D,
            .format = format, .subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1}};
        VkImageView view;
        ok(D(vkCreateImageView)(device, &look, nullptr, &view), "vkCreateImageView");
        draw(image, b);
        D(vkDestroyImageView)(device, view, nullptr);
    }
    D(vkDestroyImage)(device, image, nullptr);
    if (memories.size() != before) printf("  LEFT OVER: %zu\n", memories.size() - before);
}

// The driver makes the buffer itself, for another program.
static void own_buffer(VkFormat format, int parts) {
    printf("own buffer, format %d\n", format);
    VkExternalMemoryImageCreateInfo memory_kind{.sType = VK_STRUCTURE_TYPE_EXTERNAL_MEMORY_IMAGE_CREATE_INFO,
        .handleTypes = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID};
    VkImageCreateInfo want{.sType = VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO, .pNext = &memory_kind, .imageType = VK_IMAGE_TYPE_2D, .format = format,
        .extent = {640, 480, 1}, .mipLevels = 1, .arrayLayers = 1, .samples = VK_SAMPLE_COUNT_1_BIT, .usage = VK_IMAGE_USAGE_SAMPLED_BIT};
    VkImage image;
    ok(D(vkCreateImage)(device, &want, nullptr, &image), "vkCreateImage");
    VkMemoryDedicatedAllocateInfo only{.sType = VK_STRUCTURE_TYPE_MEMORY_DEDICATED_ALLOCATE_INFO, .image = image};
    VkExportMemoryAllocateInfo out{.sType = VK_STRUCTURE_TYPE_EXPORT_MEMORY_ALLOCATE_INFO, .pNext = &only, .handleTypes = memory_kind.handleTypes};
    VkMemoryAllocateInfo allocate_info{.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .pNext = &out, .allocationSize = 4096};     // the image counts
    VkDeviceMemory memory;
    ok(D(vkAllocateMemory)(device, &allocate_info, nullptr, &memory), "vkAllocateMemory");
    VkBindImageMemoryInfo bind{.sType = VK_STRUCTURE_TYPE_BIND_IMAGE_MEMORY_INFO, .image = image, .memory = memory};
    printf("  bound: %d\n", D(vkBindImageMemory2)(device, 1, &bind));
    show_layout(image, parts, true);
    D(vkDestroyImage)(device, image, nullptr);
    D(vkFreeMemory)(device, memory, nullptr);
}

static void ask_format(VkFormat format, VkExternalMemoryHandleTypeFlagBits handle, bool with_answer) {
    VkPhysicalDeviceExternalImageFormatInfo external{.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_EXTERNAL_IMAGE_FORMAT_INFO, .handleType = handle};
    VkPhysicalDeviceImageFormatInfo2 ask{.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_IMAGE_FORMAT_INFO_2, .pNext = &external, .format = format,
        .type = VK_IMAGE_TYPE_2D, .tiling = VK_IMAGE_TILING_OPTIMAL, .usage = VK_IMAGE_USAGE_SAMPLED_BIT};
    VkExternalImageFormatProperties answer{.sType = VK_STRUCTURE_TYPE_EXTERNAL_IMAGE_FORMAT_PROPERTIES};
    VkImageFormatProperties2 all{.sType = VK_STRUCTURE_TYPE_IMAGE_FORMAT_PROPERTIES_2, .pNext = with_answer ? &answer : nullptr};
    VkResult result = I(vkGetPhysicalDeviceImageFormatProperties2)(chip, &ask, &all);
    printf("format %d as %#x: %d, layers %u, memory features %#x\n", format, handle, result, all.imageFormatProperties.maxArrayLayers,
           answer.externalMemoryProperties.externalMemoryFeatures);
}

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IOLBF, 0);
    if (argc != 3) fail("usage: hasvk_test DRIVER.so CHIP");
    chip_id = strtol(argv[2], nullptr, 16);
    void* library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) printf("%s\n", dlerror()), fail("dlopen");
    auto* module = static_cast<hw_module_t*>(dlsym(library, HAL_MODULE_INFO_SYM_AS_STR));
    if (!module || module->methods->open(module, HWVULKAN_DEVICE_0, reinterpret_cast<hw_device_t**>(&driver))) fail("open");

    VkApplicationInfo application{.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_1};
    VkInstanceCreateInfo instance_info{.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &application};
    ok(driver->CreateInstance(&instance_info, nullptr, &instance), "vkCreateInstance");
    uint32_t count = 1;
    ok(I(vkEnumeratePhysicalDevices)(instance, &count, &chip), "vkEnumeratePhysicalDevices");
    if (count != 1) fail("chips:", count);
    VkPhysicalDeviceProperties about;
    I(vkGetPhysicalDeviceProperties)(chip, &about);
    uint32_t instance_version = 0;
    if (auto ask = reinterpret_cast<PFN_vkEnumerateInstanceVersion>(driver->GetInstanceProcAddr(nullptr, "vkEnumerateInstanceVersion"))) ask(&instance_version);
    printf("chip: %s, Vulkan %u.%u, instance %u.%u\n", about.deviceName, VK_API_VERSION_MAJOR(about.apiVersion), VK_API_VERSION_MINOR(about.apiVersion),
           VK_API_VERSION_MAJOR(instance_version), VK_API_VERSION_MINOR(instance_version));

    const char* extensions[] = {"VK_ANDROID_external_memory_android_hardware_buffer", "VK_ANDROID_native_buffer", "VK_EXT_queue_family_foreign"};
    float priority = 1;
    VkDeviceQueueCreateInfo queue_info{.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueCount = 1, .pQueuePriorities = &priority};
    VkPhysicalDeviceSamplerYcbcrConversionFeatures ycbcr{.sType = VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_SAMPLER_YCBCR_CONVERSION_FEATURES, .samplerYcbcrConversion = VK_TRUE};
    VkDeviceCreateInfo device_info{.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .pNext = &ycbcr, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue_info,
        .enabledExtensionCount = 3, .ppEnabledExtensionNames = extensions};
    ok(I(vkCreateDevice)(chip, &device_info, nullptr, &device), "vkCreateDevice");
    D(vkGetDeviceQueue)(device, 0, 0, &queue);
    VkCommandPoolCreateInfo pool_info{.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO, .flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT};
    VkCommandPool pool;
    ok(D(vkCreateCommandPool)(device, &pool_info, nullptr, &pool), "vkCreateCommandPool");
    VkCommandBufferAllocateInfo command_info{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool, .commandBufferCount = 1};
    ok(D(vkAllocateCommandBuffers)(device, &command_info, &commands), "vkAllocateCommandBuffers");

    constexpr auto kAhb = VK_EXTERNAL_MEMORY_HANDLE_TYPE_ANDROID_HARDWARE_BUFFER_BIT_ANDROID;
    for (VkFormat f : {VK_FORMAT_R8G8B8A8_UNORM, VK_FORMAT_R5G6B5_UNORM_PACK16, VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM}) {
        for (bool with_answer : {true, false}) ask_format(f, kAhb, with_answer);
    }
    ask_format(VK_FORMAT_R8G8B8A8_UNORM, VK_EXTERNAL_MEMORY_HANDLE_TYPE_D3D12_HEAP_BIT, false);     // the wrong kind is still refused

    constexpr uint64_t kVideo = AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE, kCamera = kVideo | AHARDWAREBUFFER_USAGE_CAMERA_WRITE;
    constexpr uint32_t kAny = AHARDWAREBUFFER_FORMAT_IMPLEMENTATION_DEFINED, k420 = AHARDWAREBUFFER_FORMAT_Y8Cb8Cr8_420;
    const Kind rgba{"RGBA", AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM, DRM_FORMAT_ABGR8888, 4}, rgbx{"RGBX", AHARDWAREBUFFER_FORMAT_R8G8B8X8_UNORM, DRM_FORMAT_XBGR8888, 4},
        bgra{"BGRA", AHARDWAREBUFFER_FORMAT_B8G8R8A8_UNORM, DRM_FORMAT_ARGB8888, 4}, rgb565{"RGB565", AHARDWAREBUFFER_FORMAT_R5G6B5_UNORM, DRM_FORMAT_RGB565, 2},
        ten{"RGBA 10 bit", AHARDWAREBUFFER_FORMAT_R10G10B10A2_UNORM, DRM_FORMAT_ABGR2101010, 4}, half{"RGBA 16 bit", AHARDWAREBUFFER_FORMAT_R16G16B16A16_FLOAT, DRM_FORMAT_ABGR16161616F, 8};
    const Kind flat[] = {{"YV12 as 420", k420, kYv12Android, 1, kVideo}, {"YV12", AHARDWAREBUFFER_FORMAT_YV12, kYv12Android, 1, kVideo}, {"YVU420", k420, DRM_FORMAT_YVU420, 1, kVideo},
        {"YUV420", k420, DRM_FORMAT_YUV420, 1, kVideo}, {"NV12", k420, DRM_FORMAT_NV12, 1, kVideo}, {"camera NV12", kAny, DRM_FORMAT_NV12, 1, kCamera}, {"P010", 0x36, DRM_FORMAT_P010, 2, kVideo}};
    const Kind any[] = {{"any, RGBA", kAny, DRM_FORMAT_ABGR8888, 4}, {"any, RGBX", kAny, DRM_FORMAT_XBGR8888, 4}, {"any, BGRA", kAny, DRM_FORMAT_ARGB8888, 4},
        {"any, BGRX", kAny, DRM_FORMAT_XRGB8888, 4}, {"any, RGB565", kAny, DRM_FORMAT_RGB565, 2}};
    const bool old = getenv("OLD_DRIVER");      // the one of hasvk-r1 crashes at P010, and at screens with RGB565
    const uint32_t sizes[][2] = {{64, 64}, {642, 362}, {1280, 720}, {1920, 1080}};
    for (auto [w, h] : sizes) {
        for (const Kind* k : {&rgba, &rgbx, &bgra, &rgb565, &ten, &half}) {
            for (uint32_t tiling : {I915_TILING_NONE, I915_TILING_X, I915_TILING_Y}) {
                for (bool with_modifier : {true, false}) app_buffer(*k, w, h, tiling, with_modifier);
            }
        }
        for (const Kind& k : any) app_buffer(k, w, h, I915_TILING_X, true);
        for (const Kind& k : flat) {
            if (k.fourcc == DRM_FORMAT_P010 && old) continue;
            for (bool with_modifier : {true, false}) app_buffer(k, w, h, I915_TILING_NONE, with_modifier);
        }
        for (uint32_t tiling : {I915_TILING_NONE, I915_TILING_X}) {
            for (bool late : {false, true}) {
                screen_buffer(rgba, VK_FORMAT_R8G8B8A8_UNORM, w, h, tiling, late);
                screen_buffer(rgba, VK_FORMAT_R8G8B8A8_SRGB, w, h, tiling, late);
                screen_buffer(rgbx, VK_FORMAT_R8G8B8A8_UNORM, w, h, tiling, late);
                if (!old) screen_buffer(rgb565, VK_FORMAT_R5G6B5_UNORM_PACK16, w, h, tiling, late);
                screen_buffer(ten, VK_FORMAT_A2B10G10R10_UNORM_PACK32, w, h, tiling, late);
                screen_buffer(half, VK_FORMAT_R16G16B16A16_SFLOAT, w, h, tiling, late);
                screen_buffer(rgba, VK_FORMAT_R8G8B8A8_UNORM, w, h, tiling, late, true);
            }
        }
    }
    own_buffer(VK_FORMAT_R8G8B8A8_UNORM, 1);
    own_buffer(VK_FORMAT_G8_B8R8_2PLANE_420_UNORM, 2);
    own_buffer(VK_FORMAT_G8_B8_R8_3PLANE_420_UNORM, 3);
    D(vkDestroyCommandPool)(device, pool, nullptr);
    D(vkDestroyDevice)(device, nullptr);
    I(vkDestroyInstance)(instance, nullptr);
    printf("END\n");
}
