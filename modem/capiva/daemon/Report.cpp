#include "Report.h"

#include <cstdarg>
#include <cstdio>
#include <ctime>
#include <deque>
#include <mutex>

#ifdef __ANDROID__
#include <android/log.h>
#endif

namespace pcmodem {

namespace {

constexpr size_t kMaxLines = 600;
constexpr const char* kTag = "pc-modemd";

std::mutex gLock;
std::deque<std::string> gLines;
bool gEcho = false;

std::string stamp() {
    timespec now{};
    clock_gettime(CLOCK_REALTIME, &now);
    tm parts{};
    localtime_r(&now.tv_sec, &parts);
    char text[24];
    std::snprintf(text, sizeof text, "%02d:%02d:%02d.%03d", parts.tm_hour, parts.tm_min, parts.tm_sec,
                  static_cast<int>(now.tv_nsec / 1000000));
    return text;
}

}  // namespace

void report(Level level, const char* format, ...) {
    char text[1024];
    va_list args;
    va_start(args, format);
    std::vsnprintf(text, sizeof text, format, args);
    va_end(args);

#ifdef __ANDROID__
    static constexpr int kPriorities[] = {ANDROID_LOG_INFO, ANDROID_LOG_WARN, ANDROID_LOG_ERROR};
    __android_log_write(kPriorities[static_cast<int>(level)], kTag, text);
#endif
    static constexpr const char* kLabels[] = {"I", "W", "E"};
    std::string line = stamp() + " " + kLabels[static_cast<int>(level)] + " " + kTag + ": " + text;
    std::lock_guard<std::mutex> lock(gLock);
    gLines.push_back(line);
    if (gLines.size() > kMaxLines) gLines.pop_front();
    if (gEcho) std::fprintf(stdout, "%s\n", line.c_str());
}

void setEcho(bool isEcho) {
    std::lock_guard<std::mutex> lock(gLock);
    gEcho = isEcho;
}

std::string collectReport() {
    std::lock_guard<std::mutex> lock(gLock);
    std::string all;
    for (const std::string& line : gLines) all += line + "\n";
    return all;
}

}  // namespace pcmodem
