// Everything pc-modemd tries and gets goes through here: to logcat (tag "pc-modemd"), to a ring
// buffer that "pc-modemd --probe" prints, and to stdout when a person runs the probe.
#pragma once

#include <string>

namespace pcmodem {

enum class Level { Info, Warn, Error };

void report(Level level, const char* format, ...) __attribute__((format(printf, 2, 3)));
// Also prints each line on stdout.
void setEcho(bool isEcho);
// The last lines reported, oldest first.
std::string collectReport();

}  // namespace pcmodem
