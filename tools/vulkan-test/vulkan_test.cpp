// Opens a Vulkan driver the way Android's loader does, as a hardware module, and lets it fill and compute a buffer.
//   vulkan_test DRIVER.so SHADER.spv      a driver that works without a graphics chip (SwiftShader)
//   vulkan_test DRIVER.so                 only load it and count its devices (a driver whose chip is not there)
// run.py starts it among Google's libraries.
#include <dlfcn.h>
#include <hardware/hwvulkan.h>
#include <vulkan/vulkan.h>

#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <functional>
#include <iterator>
#include <string>
#include <vector>

namespace {

[[noreturn]] void fail(const char* format, ...) {
    va_list args;
    va_start(args, format);
    printf("FAILED: ");
    vprintf(format, args);
    printf("\n");
    exit(1);
}

void ok(VkResult result, const char* what) {
    if (result != VK_SUCCESS) fail("%s: VkResult %d", what, result);
}

template <class T, class... Before>
std::vector<T> list(VkResult (*ask)(Before..., uint32_t*, T*), Before... before) {
    uint32_t count = 0;
    ok(ask(before..., &count, nullptr), "asking for a number");
    std::vector<T> all(count);
    ok(ask(before..., &count, all.data()), "asking for a list");
    return all;
}

hwvulkan_device_t* open_driver(const char* path) {
    void* library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!library) fail("%s", dlerror());
    auto* module = static_cast<hw_module_t*>(dlsym(library, HAL_MODULE_INFO_SYM_AS_STR));
    if (!module) fail("no " HAL_MODULE_INFO_SYM_AS_STR);
    if (module->tag != HARDWARE_MODULE_TAG || strcmp(module->id, HWVULKAN_HARDWARE_MODULE_ID)) fail("not a Vulkan module");
    hw_device_t* device = nullptr;
    if (module->methods->open(module, HWVULKAN_DEVICE_0, &device) || !device) fail("open");
    if (device->version != HWVULKAN_DEVICE_API_VERSION_0_1) fail("version %#x of the module interface", device->version);
    printf("driver: %s, %s\n", module->name, module->author);
    return reinterpret_cast<hwvulkan_device_t*>(device);
}

// Android's own graphics (HWUI, ANGLE, SurfaceFlinger) cannot do without these
const char* const kNeeded[] = {"VK_ANDROID_external_memory_android_hardware_buffer", "VK_ANDROID_native_buffer"};
// and uses these when they are there
const char* const kUseful[] = {
    "VK_EXT_queue_family_foreign", "VK_KHR_dedicated_allocation", "VK_KHR_external_memory_fd", "VK_KHR_external_semaphore_fd",
    "VK_KHR_get_memory_requirements2", "VK_KHR_maintenance1", "VK_KHR_sampler_ycbcr_conversion",
};

constexpr uint32_t kWords = 1024;

}  // namespace

int main(int argc, char** argv) {
    setvbuf(stdout, nullptr, _IOLBF, 0);
    if (argc < 2) fail("no driver given");
    hwvulkan_device_t* driver = open_driver(argv[1]);

    VkApplicationInfo application{.sType = VK_STRUCTURE_TYPE_APPLICATION_INFO, .apiVersion = VK_API_VERSION_1_1};
    VkInstanceCreateInfo instance_info{.sType = VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, .pApplicationInfo = &application};
    VkInstance instance;
    ok(driver->CreateInstance(&instance_info, nullptr, &instance), "vkCreateInstance");

// the functions come from the driver, not from a library
#define FUNCTION(name)                                                                       \
    auto name = reinterpret_cast<PFN_##name>(driver->GetInstanceProcAddr(instance, #name)); \
    if (!name) fail("no " #name)

    FUNCTION(vkEnumeratePhysicalDevices);
    auto chips = list<VkPhysicalDevice, VkInstance>(vkEnumeratePhysicalDevices, instance);
    printf("devices: %zu\n", chips.size());
    if (argc < 3) {
        printf("LOADED\n");
        return 0;
    }
    if (chips.size() != 1) fail("expected one device");
    VkPhysicalDevice chip = chips[0];

    FUNCTION(vkGetPhysicalDeviceProperties);
    VkPhysicalDeviceProperties about;
    vkGetPhysicalDeviceProperties(chip, &about);
    printf("device: %s, Vulkan %u.%u\n", about.deviceName, VK_API_VERSION_MAJOR(about.apiVersion), VK_API_VERSION_MINOR(about.apiVersion));
    if (about.deviceType != VK_PHYSICAL_DEVICE_TYPE_CPU) fail("not the processor");
    if (about.apiVersion < VK_API_VERSION_1_1) fail("older than Vulkan 1.1");

    FUNCTION(vkEnumerateDeviceExtensionProperties);
    auto extensions = list<VkExtensionProperties, VkPhysicalDevice, const char*>(vkEnumerateDeviceExtensionProperties, chip, nullptr);
    auto has = [&](const char* name) {
        return std::any_of(extensions.begin(), extensions.end(), [&](auto& e) { return !strcmp(e.extensionName, name); });
    };
    printf("extensions: %zu\n", extensions.size());
    for (const char* name : kNeeded) {
        if (!has(name)) fail("no %s", name);
    }
    for (const char* name : kUseful) {
        if (!has(name)) printf("  without %s\n", name);
    }

    FUNCTION(vkGetPhysicalDeviceQueueFamilyProperties);
    uint32_t count = 1;
    VkQueueFamilyProperties family{};
    vkGetPhysicalDeviceQueueFamilyProperties(chip, &count, &family);
    constexpr VkQueueFlags kBoth = VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT;
    if (count != 1 || (family.queueFlags & kBoth) != kBoth) fail("the first queue cannot draw and compute");

    float priority = 1;
    VkDeviceQueueCreateInfo queue_info{.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, .queueCount = 1, .pQueuePriorities = &priority};
    VkDeviceCreateInfo device_info{.sType = VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, .queueCreateInfoCount = 1, .pQueueCreateInfos = &queue_info};
    VkDevice device;
    FUNCTION(vkCreateDevice);
    ok(vkCreateDevice(chip, &device_info, nullptr, &device), "vkCreateDevice");
    FUNCTION(vkGetDeviceQueue);
    VkQueue queue;
    vkGetDeviceQueue(device, 0, 0, &queue);

    // a buffer this program can look into
    VkBufferCreateInfo buffer_info{.sType = VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO, .size = kWords * 4,
                                   .usage = VK_BUFFER_USAGE_TRANSFER_DST_BIT | VK_BUFFER_USAGE_STORAGE_BUFFER_BIT};
    VkBuffer buffer;
    FUNCTION(vkCreateBuffer);
    ok(vkCreateBuffer(device, &buffer_info, nullptr, &buffer), "vkCreateBuffer");
    VkMemoryRequirements needs;
    FUNCTION(vkGetBufferMemoryRequirements);
    vkGetBufferMemoryRequirements(device, buffer, &needs);
    VkPhysicalDeviceMemoryProperties kinds;
    FUNCTION(vkGetPhysicalDeviceMemoryProperties);
    vkGetPhysicalDeviceMemoryProperties(chip, &kinds);
    constexpr VkMemoryPropertyFlags kVisible = VK_MEMORY_PROPERTY_HOST_VISIBLE_BIT | VK_MEMORY_PROPERTY_HOST_COHERENT_BIT;
    uint32_t kind = 0;
    while (kind < kinds.memoryTypeCount && !(needs.memoryTypeBits >> kind & 1 && (kinds.memoryTypes[kind].propertyFlags & kVisible) == kVisible)) kind++;
    if (kind == kinds.memoryTypeCount) fail("no memory that the program can read");
    VkMemoryAllocateInfo memory_info{.sType = VK_STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO, .allocationSize = needs.size, .memoryTypeIndex = kind};
    VkDeviceMemory memory;
    FUNCTION(vkAllocateMemory);
    ok(vkAllocateMemory(device, &memory_info, nullptr, &memory), "vkAllocateMemory");
    FUNCTION(vkBindBufferMemory);
    ok(vkBindBufferMemory(device, buffer, memory, 0), "vkBindBufferMemory");
    void* mapped;
    FUNCTION(vkMapMemory);
    ok(vkMapMemory(device, memory, 0, VK_WHOLE_SIZE, 0, &mapped), "vkMapMemory");
    auto* words = static_cast<volatile uint32_t*>(mapped);

    VkCommandPoolCreateInfo commands_info{.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO};
    VkCommandPool pool;
    FUNCTION(vkCreateCommandPool);
    ok(vkCreateCommandPool(device, &commands_info, nullptr, &pool), "vkCreateCommandPool");
    FUNCTION(vkAllocateCommandBuffers);
    FUNCTION(vkBeginCommandBuffer);
    FUNCTION(vkEndCommandBuffer);
    FUNCTION(vkQueueSubmit);
    FUNCTION(vkQueueWaitIdle);
    // record some commands, run them, and look at every word
    auto run = [&](const char* what, const std::function<void(VkCommandBuffer)>& record, uint32_t (*expected)(uint32_t)) {
        VkCommandBufferAllocateInfo info{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO, .commandPool = pool,
                                         .level = VK_COMMAND_BUFFER_LEVEL_PRIMARY, .commandBufferCount = 1};
        VkCommandBuffer commands;
        ok(vkAllocateCommandBuffers(device, &info, &commands), "vkAllocateCommandBuffers");
        VkCommandBufferBeginInfo begin{.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO};
        ok(vkBeginCommandBuffer(commands, &begin), "vkBeginCommandBuffer");
        record(commands);
        ok(vkEndCommandBuffer(commands), "vkEndCommandBuffer");
        VkSubmitInfo submit{.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &commands};
        ok(vkQueueSubmit(queue, 1, &submit, VK_NULL_HANDLE), "vkQueueSubmit");
        ok(vkQueueWaitIdle(queue), "vkQueueWaitIdle");
        for (uint32_t i = 0; i < kWords; i++) {
            if (words[i] != expected(i)) fail("%s: word %u is %#x instead of %#x", what, i, words[i], expected(i));
        }
        printf("%s: right\n", what);
    };

    FUNCTION(vkCmdFillBuffer);
    run("filling a buffer", [&](VkCommandBuffer commands) { vkCmdFillBuffer(commands, buffer, 0, VK_WHOLE_SIZE, 0x5eed1234); },
        [](uint32_t) -> uint32_t { return 0x5eed1234; });

    // the shader writes 7 * i + 1 into word i; the driver has to translate it for the processor first
    std::ifstream file(argv[2], std::ios::binary);
    std::string shader{std::istreambuf_iterator<char>(file), {}};
    VkShaderModuleCreateInfo shader_info{.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = shader.size(),
                                         .pCode = reinterpret_cast<const uint32_t*>(shader.data())};
    VkShaderModule shader_module;
    FUNCTION(vkCreateShaderModule);
    ok(vkCreateShaderModule(device, &shader_info, nullptr, &shader_module), "vkCreateShaderModule");
    VkDescriptorSetLayoutBinding binding{.descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .descriptorCount = 1,
                                         .stageFlags = VK_SHADER_STAGE_COMPUTE_BIT};
    VkDescriptorSetLayoutCreateInfo set_info{.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = 1,
                                             .pBindings = &binding};
    VkDescriptorSetLayout set_layout;
    FUNCTION(vkCreateDescriptorSetLayout);
    ok(vkCreateDescriptorSetLayout(device, &set_info, nullptr, &set_layout), "vkCreateDescriptorSetLayout");
    VkPipelineLayoutCreateInfo layout_info{.sType = VK_STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO, .setLayoutCount = 1,
                                           .pSetLayouts = &set_layout};
    VkPipelineLayout layout;
    FUNCTION(vkCreatePipelineLayout);
    ok(vkCreatePipelineLayout(device, &layout_info, nullptr, &layout), "vkCreatePipelineLayout");
    VkComputePipelineCreateInfo pipeline_info{
        .sType = VK_STRUCTURE_TYPE_COMPUTE_PIPELINE_CREATE_INFO,
        .stage = {.sType = VK_STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VK_SHADER_STAGE_COMPUTE_BIT,
                  .module = shader_module, .pName = "main"},
        .layout = layout};
    VkPipeline pipeline;
    FUNCTION(vkCreateComputePipelines);
    ok(vkCreateComputePipelines(device, VK_NULL_HANDLE, 1, &pipeline_info, nullptr, &pipeline), "vkCreateComputePipelines");
    VkDescriptorPoolSize size{VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, 1};
    VkDescriptorPoolCreateInfo sets_info{.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO, .maxSets = 1, .poolSizeCount = 1,
                                         .pPoolSizes = &size};
    VkDescriptorPool sets;
    FUNCTION(vkCreateDescriptorPool);
    ok(vkCreateDescriptorPool(device, &sets_info, nullptr, &sets), "vkCreateDescriptorPool");
    VkDescriptorSetAllocateInfo one_set{.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO, .descriptorPool = sets,
                                        .descriptorSetCount = 1, .pSetLayouts = &set_layout};
    VkDescriptorSet set;
    FUNCTION(vkAllocateDescriptorSets);
    ok(vkAllocateDescriptorSets(device, &one_set, &set), "vkAllocateDescriptorSets");
    VkDescriptorBufferInfo whole{buffer, 0, VK_WHOLE_SIZE};
    VkWriteDescriptorSet write{.sType = VK_STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET, .dstSet = set, .descriptorCount = 1,
                               .descriptorType = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER, .pBufferInfo = &whole};
    FUNCTION(vkUpdateDescriptorSets);
    vkUpdateDescriptorSets(device, 1, &write, 0, nullptr);
    FUNCTION(vkCmdBindPipeline);
    FUNCTION(vkCmdBindDescriptorSets);
    FUNCTION(vkCmdDispatch);
    run("computing with a shader",
        [&](VkCommandBuffer commands) {
            vkCmdBindPipeline(commands, VK_PIPELINE_BIND_POINT_COMPUTE, pipeline);
            vkCmdBindDescriptorSets(commands, VK_PIPELINE_BIND_POINT_COMPUTE, layout, 0, 1, &set, 0, nullptr);
            vkCmdDispatch(commands, kWords / 64, 1, 1);         // the shader works on 64 at a time
        },
        [](uint32_t i) { return 7 * i + 1; });
    printf("WORKS\n");
}
