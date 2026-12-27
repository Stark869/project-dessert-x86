#include "sensors.h"

#include <algorithm>
#include <charconv>
#include <cmath>
#include <fstream>
#include <map>
#include <optional>
#include <string_view>

namespace dessert {
namespace fs = std::filesystem;
namespace {

constexpr float NOT_SET = NAN;

std::optional<std::string> read_line(const fs::path& file) {
    std::ifstream in(file);
    std::string line;
    if (!in || (!std::getline(in, line) && in.bad())) return {};
    constexpr const char* blank = " \t\r\n\v\f";
    line.erase(0, std::min(line.find_first_not_of(blank), line.size()));
    line.erase(line.find_last_not_of(blank) + 1);
    return line;
}

std::optional<int64_t> to_number(std::string_view text) {
    int64_t value;
    auto [end, error] = std::from_chars(text.data(), text.data() + text.size(), value);
    if (error != std::errc{} || end != text.data() + text.size()) return {};
    return value;
}

std::optional<int64_t> read_number(const fs::path& file) {
    auto line = read_line(file);
    return line ? to_number(*line) : std::nullopt;
}

// The kernel counts in thousandths.
std::optional<float> read_celsius(const fs::path& file) {
    auto value = read_number(file);
    return value ? std::optional(*value / 1000.0f) : std::nullopt;
}

// The folders PREFIX0, PREFIX1, ... in the order of their numbers.
std::map<int64_t, fs::path> numbered(const fs::path& folder, std::string_view prefix) {
    std::map<int64_t, fs::path> found;
    std::error_code error;  // no folder: nothing found
    for (fs::directory_iterator item(folder, error), end; !error && item != end; item.increment(error)) {
        const std::string name = item->path().filename();
        if (!name.starts_with(prefix)) continue;
        if (auto number = to_number(std::string_view(name).substr(prefix.size())); number && *number >= 0) found[*number] = item->path();
    }
    return found;
}

std::string lower_case(std::string text) {
    for (char& c : text)
        if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    return text;
}

// A zone's trip points say where the kernel itself starts to act: "passive" slows the processor down, "hot" warns, "critical" switches the
// computer off. If a zone has none of the first two, ordinary limits are used up to the critical one.
std::array<float, LevelCount> limits_of(const fs::path& zone, Place place) {
    std::map<std::string, float> trips;
    for (int i = 0; i < 32; i++) {
        const std::string trip = "trip_point_" + std::to_string(i);
        auto type = read_line(zone / (trip + "_type"));
        auto celsius = read_celsius(zone / (trip + "_temp"));
        if (!type || !celsius) continue;
        auto [lowest, is_new] = trips.try_emplace(*type, *celsius);
        if (!is_new) lowest->second = std::min(lowest->second, *celsius);
    }
    auto trip = [&](const char* type) { return trips.contains(type) ? trips[type] : NOT_SET; };

    std::array<float, LevelCount> limits;
    limits.fill(NOT_SET);
    if (trips.contains("passive") || trips.contains("hot")) {
        limits[Light] = trip("passive");
        limits[Emergency] = trip("hot");
    } else {
        const bool touched = place == Place::Skin || place == Place::Battery;   // hands and batteries bear less than chips
        const std::array<float, 5> usual = touched ? std::array<float, 5>{40, 43, 46, 50, 55} : std::array<float, 5>{80, 85, 90, 95, 100};
        for (int i = 0; i < 5; i++)
            if (!(usual[i] >= trip("critical"))) limits[Light + i] = usual[i];
    }
    limits[Shutdown] = trip("critical");
    return limits;
}

}  // namespace

Level Sensor::level() const {
    for (int level = Shutdown; level > None; level--)
        if (celsius >= limits[level]) return static_cast<Level>(level);         // never true for NaN
    return None;
}

// The names come from ACPI tables ("TSKN", "TCPU", "CHRG", "AMBF"), drivers ("x86_pkg_temp", "iwlwifi_1") and firmware.
Place place_of(std::string zone_type) {
    const std::string type = lower_case(std::move(zone_type));
    struct Rule {
        const char* text;
        bool whole;     // the name is exactly this, not just part of it
        Place place;
    };
    static constexpr Rule rules[] = {
        {"skin", false, Place::Skin},     {"tskn", true, Place::Skin},      {"bat", false, Place::Battery},   {"chrg", true, Place::Battery},
        {"charger", false, Place::Battery}, {"gpu", false, Place::Gpu},     {"wifi", false, Place::Wifi},     {"wlan", false, Place::Wifi},
        {"ambf", true, Place::Ambient},   {"ambient", false, Place::Ambient}, {"cpu", false, Place::Cpu},     {"x86_pkg", false, Place::Cpu},
        {"coretemp", false, Place::Cpu},  {"package", false, Place::Cpu},   {"soc", false, Place::Soc},
    };
    for (const Rule& rule : rules)
        if (rule.whole ? type == rule.text : type.find(rule.text) != std::string::npos) return rule.place;
    return Place::Unknown;
}

std::vector<Sensor> read_sensors(const fs::path& folder) {
    std::vector<Sensor> sensors;
    std::map<std::string, int> names;
    for (const auto& [number, zone] : numbered(folder, "thermal_zone")) {
        auto type = read_line(zone / "type");
        auto celsius = read_celsius(zone / "temp");
        if (!type || type->empty() || !celsius || read_line(zone / "mode") == "disabled") continue;
        const Place place = place_of(*type);
        const bool taken = names[*type]++;
        sensors.push_back({taken ? *type + "-" + std::to_string(number) : *type, place, *celsius, limits_of(zone, place)});
    }
    return sensors;
}

std::vector<CoolingDevice> read_cooling_devices(const fs::path& folder) {
    std::vector<CoolingDevice> devices;
    for (const auto& [number, device] : numbered(folder, "cooling_device")) {
        auto type = read_line(device / "type");
        auto state = read_number(device / "cur_state");
        if (!type || !state) continue;
        const std::string lower = lower_case(*type);
        const bool fan = lower.find("fan") != std::string::npos;
        if (!fan && lower != "processor") continue;     // the rest are ways to slow the processor down, not devices
        devices.push_back({*type + std::to_string(number), fan ? Cooler::Fan : Cooler::Cpu, *state});
    }
    return devices;
}

}  // namespace dessert
