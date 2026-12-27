// System properties: Settings' choices in, the modem's state out (persist.sys.pc.modem.* and
// vendor.pc.modem.*).
#pragma once

#include <string>

namespace pcmodem {

std::string readProp(const std::string& name, const std::string& fallback = "");
// Writes only when the value changed, and cuts it to what a property holds (91 characters).
void writeProp(const std::string& name, const std::string& value);

}  // namespace pcmodem
