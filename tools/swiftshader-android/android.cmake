# Read twice by SwiftShader's CMake files, see build.sh. The names are from src/Android.bp in SwiftShader.
if(NOT TARGET vk_swiftshader)
    set(LINUX TRUE)         # apart from the below, Android is a Linux
    add_compile_definitions(
        ANDROID_PLATFORM_SDK_VERSION=10000
        HAVE_GRALLOC1
        "LOG_TAG=\"swiftshader\""
        SWIFTSHADER_EXTERNAL_MEMORY_ANDROID_HARDWARE_BUFFER
        VK_USE_PLATFORM_ANDROID_KHR)
else()
    target_sources(vk_swiftshader PRIVATE VkDeviceMemoryExternalAndroid.cpp)
    foreach(library log cutils hardware nativewindow sync)
        target_link_libraries(vk_swiftshader PRIVATE /google/lib${library}.so)
    endforeach()
    target_link_options(vk_swiftshader PRIVATE "-Wl,--version-script=${CMAKE_CURRENT_SOURCE_DIR}/android_vk_swiftshader.lds")
endif()
