// Project Dessert x86: GetProperty/SetProperty of AOSP's libbase on the NDK's <sys/system_properties.h>.
#pragma once
#include <sys/system_properties.h>
#include <string>

namespace android::base {
inline std::string GetProperty(const std::string& key, const std::string& fallback) {
    std::string value;
    const prop_info* pi = __system_property_find(key.c_str());
    if (!pi) return fallback;
    __system_property_read_callback(pi, [](void* cookie, const char*, const char* v, uint32_t) {
        *static_cast<std::string*>(cookie) = v;
    }, &value);
    return value.empty() ? fallback : value;
}
inline bool SetProperty(const std::string& key, const std::string& value) {
    return __system_property_set(key.c_str(), value.c_str()) == 0;
}
}  // namespace android::base
