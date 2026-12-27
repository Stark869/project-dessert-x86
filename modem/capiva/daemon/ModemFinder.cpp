#include "ModemFinder.h"

#include <dirent.h>
#include <unistd.h>

#include <algorithm>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <map>
#include <regex>

namespace pcmodem {

namespace {

std::vector<std::string> listNames(const std::string& dir) {
    std::vector<std::string> names;
    DIR* handle = opendir(dir.c_str());
    if (!handle) return names;
    for (dirent* entry = readdir(handle); entry; entry = readdir(handle)) {
        if (entry->d_name[0] != '.') names.emplace_back(entry->d_name);
    }
    closedir(handle);
    std::sort(names.begin(), names.end());
    return names;
}

std::string readText(const std::string& path) {
    std::ifstream file(path);
    std::string text;
    std::getline(file, text);
    while (!text.empty() && (text.back() == '\n' || text.back() == ' ')) text.pop_back();
    return text;
}

std::string baseName(const std::string& path) {
    size_t slash = path.find_last_of('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

std::string readLinkName(const std::string& path) {
    char target[512];
    ssize_t n = readlink(path.c_str(), target, sizeof target - 1);
    if (n <= 0) return "";
    target[n] = '\0';
    return baseName(target);
}

bool isSerialName(const std::string& name) {
    return name.rfind("ttyUSB", 0) == 0 || name.rfind("ttyACM", 0) == 0;
}

// ttyUSB0 sits in the interface directory (and holds tty/ttyUSB0); ttyACM0 sits under tty/.
std::vector<std::string> findSerialNames(const std::string& interfaceDir) {
    std::vector<std::string> found;
    for (const std::string& name : listNames(interfaceDir)) {
        if (isSerialName(name)) found.push_back(name);
    }
    for (const std::string& name : listNames(interfaceDir + "/tty")) {
        if (isSerialName(name)) found.push_back(name);
    }
    return found;
}

struct InterfaceFacts {
    std::string dir;
    std::string driver;
    int number = -1;
    std::vector<std::string> controls;  // cdc-wdmN
    std::vector<std::string> networks;  // wwanN
    std::vector<std::string> serials;
};

InterfaceFacts readInterface(const std::string& dir) {
    InterfaceFacts facts;
    facts.dir = dir;
    facts.driver = readLinkName(dir + "/driver");
    std::string number = readText(dir + "/bInterfaceNumber");
    facts.number = number.empty() ? -1 : std::atoi(number.c_str());
    facts.controls = listNames(dir + "/usbmisc");
    facts.networks = listNames(dir + "/net");
    facts.serials = findSerialNames(dir);
    return facts;
}

bool isControlDriver(const std::string& driver) { return driver == "cdc_mbim" || driver == "qmi_wwan"; }

std::vector<ModemInfo> findUsbModems(const std::string& sysRoot, const std::string& devRoot) {
    std::vector<ModemInfo> modems;
    const std::string usb = sysRoot + "/bus/usb/devices";
    static const std::regex kDevice("^[0-9]+-[0-9.]+$");
    for (const std::string& device : listNames(usb)) {
        if (!std::regex_match(device, kDevice)) continue;
        std::vector<InterfaceFacts> interfaces;
        for (const std::string& name : listNames(usb + "/" + device)) {
            if (name.rfind(device + ":", 0) == 0) interfaces.push_back(readInterface(usb + "/" + device + "/" + name));
        }
        auto control = std::find_if(interfaces.begin(), interfaces.end(), [](const InterfaceFacts& f) {
            return isControlDriver(f.driver) && !f.controls.empty();
        });
        if (control == interfaces.end()) continue;

        ModemInfo modem;
        modem.id = "usb " + readText(usb + "/" + device + "/idVendor") + ":" +
                   readText(usb + "/" + device + "/idProduct");
        modem.description = readText(usb + "/" + device + "/manufacturer") + " " +
                            readText(usb + "/" + device + "/product");
        modem.control = devRoot + "/" + control->controls.front();
        modem.controlDriver = control->driver;
        modem.controlKind = control->driver == "qmi_wwan" ? ControlKind::Qmi : ControlKind::Mbim;
        for (const InterfaceFacts& facts : interfaces) {
            if (modem.networkInterface.empty() && !facts.networks.empty()) modem.networkInterface = facts.networks.front();
            for (const std::string& serial : facts.serials) {
                modem.ports.push_back({devRoot + "/" + serial, facts.driver, facts.number});
            }
        }
        std::sort(modem.ports.begin(), modem.ports.end(), [](const ModemPort& a, const ModemPort& b) {
            return a.interfaceNumber != b.interfaceNumber ? a.interfaceNumber < b.interfaceNumber : a.device < b.device;
        });
        modems.push_back(std::move(modem));
    }
    return modems;
}

// The kernel's wwan class: wwan0mbim0, wwan0at0, wwan0nmea0 ... one modem per "wwanN" prefix.
std::vector<ModemInfo> findWwanClassModems(const std::string& sysRoot, const std::string& devRoot) {
    std::map<std::string, ModemInfo> byPrefix;
    static const std::regex kName("^(wwan[0-9]+)(mbim|qmi|at|nmea)([0-9]+)$");
    for (const std::string& name : listNames(sysRoot + "/class/wwan")) {
        std::smatch parts;
        if (!std::regex_match(name, parts, kName)) continue;
        ModemInfo& modem = byPrefix[parts[1]];
        modem.id = "wwan " + parts[1].str();
        std::string kind = parts[2];
        if (kind == "mbim" || kind == "qmi") {
            modem.control = devRoot + "/" + name;
            modem.controlKind = kind == "qmi" ? ControlKind::Qmi : ControlKind::Mbim;
            modem.controlDriver = "wwan";
        } else {
            modem.ports.push_back({devRoot + "/" + name, "wwan", -1});
        }
        if (modem.networkInterface.empty() && !listNames(sysRoot + "/class/net/" + parts[1].str()).empty()) {
            modem.networkInterface = parts[1];
        }
    }
    std::vector<ModemInfo> modems;
    for (auto& entry : byPrefix) modems.push_back(std::move(entry.second));
    return modems;
}

}  // namespace

std::vector<ModemInfo> findModems(const std::string& sysRoot, const std::string& devRoot) {
    std::vector<ModemInfo> modems = findUsbModems(sysRoot, devRoot);
    for (ModemInfo& modem : findWwanClassModems(sysRoot, devRoot)) modems.push_back(std::move(modem));
    return modems;
}

std::vector<std::string> describeModem(const ModemInfo& modem) {
    std::vector<std::string> lines;
    lines.push_back("modem " + modem.id + " " + modem.description);
    lines.push_back("  control " + modem.control + " (" + modem.controlDriver + ", " +
                    (modem.controlKind == ControlKind::Mbim ? "MBIM" : "QMI") + ")");
    lines.push_back("  network interface " + (modem.networkInterface.empty() ? "none" : modem.networkInterface));
    for (const ModemPort& port : modem.ports) {
        char text[160];
        std::snprintf(text, sizeof text, "  port %s driver %s interface %d", port.device.c_str(),
                      port.driver.c_str(), port.interfaceNumber);
        lines.push_back(text);
    }
    return lines;
}

}  // namespace pcmodem
