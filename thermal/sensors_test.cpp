// sensors.cpp on made-up sensor folders:   thermal/test.sh
#include "sensors.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <initializer_list>
#include <utility>

using namespace dessert;
namespace fs = std::filesystem;

static fs::path root;
static int failed;

static void expect(bool good, const char* what) {
    if (good) return;
    printf("FAIL %s\n", what);
    failed++;
}
#define EXPECT(condition) expect(condition, #condition)

static void put(const std::string& folder, std::initializer_list<std::pair<const char*, const char*>> files) {
    fs::create_directories(root / folder);
    for (auto [name, text] : files) std::ofstream(root / folder / name) << text << "\n";
}

// "NaN" in the wanted list: no such level
static bool limits_are(const Sensor& sensor, std::array<float, LevelCount> wanted) {
    for (int i = 0; i < LevelCount; i++)
        if (std::isnan(wanted[i]) ? !std::isnan(sensor.limits[i]) : std::fabs(sensor.limits[i] - wanted[i]) > 0.001f) return false;
    return true;
}

static void nothing_there() {
    EXPECT(read_sensors(root / "missing").empty());
    EXPECT(read_cooling_devices(root / "missing").empty());
    EXPECT(read_sensors(root).empty());
}

static void what_is_read() {
    put("thermal_zone0", {{"type", "INT3400 Thermal"}});                                    // no temperature at all
    put("thermal_zone1", {{"type", "TMEM"}, {"temp", "unknown"}});
    put("thermal_zone2", {{"type", "AMBF"}, {"temp", "30000"}, {"mode", "disabled"}});
    put("thermal_zone3", {{"type", ""}, {"temp", "30000"}});
    put("thermal_zone4", {{"type", " AMBF "}, {"temp", " -5500"}, {"mode", "enabled"}});
    put("thermal_zone10", {{"type", "GEN1"}, {"temp", "20000"}});
    put("thermal_zone9", {{"type", "GEN1"}, {"temp", "10000"}});
    put("thermal_zonex", {{"type", "GEN1"}, {"temp", "10000"}});
    put("cooling_device0", {{"type", "Processor"}, {"cur_state", "0"}});
    put("cooling_device1", {{"type", "Fan"}, {"cur_state", "3"}});
    put("cooling_device2", {{"type", "intel_powerclamp"}, {"cur_state", "-1"}});
    put("cooling_device3", {{"type", "Fan"}});
    put("cooling_device11", {{"type", "dell-smm-fan1"}, {"cur_state", "2"}});

    auto sensors = read_sensors(root);
    EXPECT(sensors.size() == 3);
    if (sensors.size() != 3) return;
    EXPECT(sensors[0].name == "AMBF" && sensors[0].place == Place::Ambient && sensors[0].celsius == -5.5f);
    EXPECT(sensors[1].name == "GEN1" && sensors[1].celsius == 10);                          // 9 comes before 10
    EXPECT(sensors[2].name == "GEN1-10" && sensors[2].celsius == 20);

    auto devices = read_cooling_devices(root);
    EXPECT(devices.size() == 3);
    if (devices.size() != 3) return;
    EXPECT(devices[0].name == "Processor0" && devices[0].kind == Cooler::Cpu && devices[0].state == 0);
    EXPECT(devices[1].name == "Fan1" && devices[1].kind == Cooler::Fan && devices[1].state == 3);
    EXPECT(devices[2].name == "dell-smm-fan111" && devices[2].kind == Cooler::Fan);
}

static void levels() {
    const float no = NAN;
    // the kernel's own limits; of two "passive" ones the lower counts, "active" (a fan) does not matter
    put("thermal_zone0", {{"type", "TSKN"}, {"temp", "38050"},
                          {"trip_point_0_type", "active"}, {"trip_point_0_temp", "35000"},
                          {"trip_point_1_type", "passive"}, {"trip_point_1_temp", "50000"},
                          {"trip_point_2_type", "passive"}, {"trip_point_2_temp", "45050"},
                          {"trip_point_3_type", "hot"}, {"trip_point_3_temp", "83050"}});
    // only a critical one: the usual limits below it
    put("thermal_zone1", {{"type", "acpitz"}, {"temp", "92000"}, {"trip_point_0_type", "critical"}, {"trip_point_0_temp", "97000"}});
    put("thermal_zone2", {{"type", "x86_pkg_temp"}, {"temp", "100000"}});
    put("thermal_zone3", {{"type", "BAT0"}, {"temp", "46000"}});
    auto sensors = read_sensors(root);
    EXPECT(sensors.size() == 4);
    if (sensors.size() != 4) return;
    EXPECT(limits_are(sensors[0], {no, 45.05f, no, no, no, 83.05f, no}) && sensors[0].level() == None);
    EXPECT(limits_are(sensors[1], {no, 80, 85, 90, 95, no, 97}) && sensors[1].level() == Severe);
    EXPECT(limits_are(sensors[2], {no, 80, 85, 90, 95, 100, no}) && sensors[2].level() == Emergency);
    EXPECT(limits_are(sensors[3], {no, 40, 43, 46, 50, 55, no}) && sensors[3].level() == Severe);
    for (auto [temperature, level] : {std::pair{"45049", None}, {"45050", Light}, {"83049", Light}, {"90000", Emergency}}) {
        put("thermal_zone0", {{"temp", temperature}});
        EXPECT(read_sensors(root)[0].level() == level);
    }
    put("thermal_zone1", {{"temp", "97000"}});
    EXPECT(read_sensors(root)[1].level() == Shutdown);
}

static void places() {
    for (auto [name, place] : {std::pair{"TCPU", Place::Cpu}, {"x86_pkg_temp", Place::Cpu}, {"TSKN", Place::Skin}, {"skin-front", Place::Skin},
                               {"CHRG", Place::Battery}, {"BAT1", Place::Battery}, {"amdgpu", Place::Gpu}, {"iwlwifi_1", Place::Wifi},
                               {"AMBF", Place::Ambient}, {"soc_thermal", Place::Soc}, {"nvme", Place::Unknown}, {"TMEM", Place::Unknown}})
        expect(place_of(name) == place, name);
}

int main(int, char** argv) {
    root = argv[1];
    for (auto test : {nothing_there, what_is_read, levels, places}) {
        fs::remove_all(root);
        fs::create_directories(root);
        test();
    }
    if (!failed) puts("THERMAL_SENSORS_TEST_PASS");
    return failed != 0;
}
