// Project Dessert x86: the part of AOSP's libbase logging the CapivaOS modem code uses (LOG(INFO|WARNING|ERROR) << ...,
// SetDefaultTag), on the NDK's liblog. libbase is a platform library, not in the NDK.
#pragma once
#include <android/log.h>
#include <sstream>
#include <string>

namespace android::base {
enum LogSeverity { VERBOSE, DEBUG, INFO, WARNING, ERROR, FATAL };
inline std::string& dessertLogTag() { static std::string tag = "dessert-modem"; return tag; }
inline void SetDefaultTag(const std::string& tag) { dessertLogTag() = tag; }
class LogMessage {
public:
    explicit LogMessage(LogSeverity severity) : severity_(severity) {}
    ~LogMessage() {
        static const int kPrio[] = {ANDROID_LOG_VERBOSE, ANDROID_LOG_DEBUG, ANDROID_LOG_INFO,
                                    ANDROID_LOG_WARN, ANDROID_LOG_ERROR, ANDROID_LOG_FATAL};
        __android_log_write(kPrio[severity_], dessertLogTag().c_str(), stream_.str().c_str());
    }
    std::ostream& stream() { return stream_; }
private:
    LogSeverity severity_;
    std::ostringstream stream_;
};
}  // namespace android::base

#define LOG(severity) ::android::base::LogMessage(::android::base::severity).stream()
