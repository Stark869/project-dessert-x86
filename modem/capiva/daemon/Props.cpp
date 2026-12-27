#include "Props.h"

#include <map>
#include <mutex>

#ifdef __ANDROID__
#include <android-base/properties.h>
#endif

namespace pcmodem {

namespace {

constexpr size_t kMaxValue = 91;

std::mutex gLock;
std::map<std::string, std::string> gWritten;
#ifndef __ANDROID__
std::map<std::string, std::string> gHost;
#endif

}  // namespace

std::string readProp(const std::string& name, const std::string& fallback) {
#ifdef __ANDROID__
    return android::base::GetProperty(name, fallback);
#else
    std::lock_guard<std::mutex> lock(gLock);
    auto found = gHost.find(name);
    return found == gHost.end() ? fallback : found->second;
#endif
}

void writeProp(const std::string& name, const std::string& rawValue) {
    std::string value = rawValue.substr(0, kMaxValue);
    std::lock_guard<std::mutex> lock(gLock);
    auto known = gWritten.find(name);
    if (known != gWritten.end() && known->second == value) return;
    gWritten[name] = value;
#ifdef __ANDROID__
    android::base::SetProperty(name, value);
#else
    gHost[name] = value;
#endif
}

}  // namespace pcmodem
