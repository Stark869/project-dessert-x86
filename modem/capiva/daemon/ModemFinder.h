// Finds a laptop's built-in WWAN modem in sysfs: a USB device with a cdc_mbim or qmi_wwan interface
// (its cdc-wdmN control node and wwanN network interface), the serial ports of its other interfaces
// (option, qcserial, cdc_acm), or the character devices of the kernel's wwan class (PCIe modems).
#pragma once

#include <string>
#include <vector>

namespace pcmodem {

enum class ControlKind { Mbim, Qmi };

struct ModemPort {
    std::string device;  // "/dev/ttyUSB0"
    std::string driver;  // "option"
    int interfaceNumber = -1;
};

struct ModemInfo {
    std::string id;            // "usb 413c:81e6" or "wwan wwan0"
    std::string description;   // manufacturer and product, when the USB device names them
    std::string control;       // "/dev/cdc-wdm0"
    ControlKind controlKind = ControlKind::Mbim;
    std::string controlDriver;
    std::string networkInterface;  // "wwan0"
    std::vector<ModemPort> ports;
};

// sysRoot and devRoot are only different in the host checks.
std::vector<ModemInfo> findModems(const std::string& sysRoot = "/sys", const std::string& devRoot = "/dev");

// One line per fact, for the report.
std::vector<std::string> describeModem(const ModemInfo& modem);

}  // namespace pcmodem
