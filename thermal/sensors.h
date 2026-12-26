// What the kernel knows about temperatures and fans (/sys/class/thermal), in the terms of Android's thermal service. No Android code in here:
// sensors_test.cpp runs it on a PC. The files are described in the kernel's Documentation/driver-api/thermal/sysfs-api.rst.
#pragma once

#include <array>
#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace dessert {

// The values are Android's: TemperatureType, ThrottlingSeverity and CoolingType of android.hardware.thermal version 3.
enum class Place { Unknown = -1, Cpu = 0, Gpu = 1, Battery = 2, Skin = 3, Soc = 13, Wifi = 14, Ambient = 18 };
enum Level { None, Light, Moderate, Severe, Critical, Emergency, Shutdown, LevelCount };
enum class Cooler { Fan = 0, Cpu = 2 };

struct Sensor {
    std::string name;                       // what the kernel calls it; a second one of the same name gets its number behind it
    Place place;
    float celsius;
    std::array<float, LevelCount> limits;   // from this temperature on it is that level; NaN: there is no such level
    Level level() const;                    // now
};

struct CoolingDevice {
    std::string name;
    Cooler kind;
    int64_t state;                          // 0: idle
};

// Whatever cannot be read is left out: many laptops have zones without a temperature.
std::vector<Sensor> read_sensors(const std::filesystem::path& folder);
std::vector<CoolingDevice> read_cooling_devices(const std::filesystem::path& folder);
Place place_of(std::string zone_type);

}  // namespace dessert
