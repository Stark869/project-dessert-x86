/*
 * Copyright 2026 project-dessert-x86 contributors
 * SPDX-License-Identifier: Apache-2.0
 */
#include "hid_iio_support.h"
#include "iio_utils.h"

#include <cassert>
#include <cerrno>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <limits>
#include <string>

using android::hardware::sensors::V2_1::subhal::implementation::iio_device_data;
using android::hardware::sensors::V2_1::subhal::implementation::iio_info_channel;
using android::hardware::sensors::V2_1::subhal::implementation::decode_scan_value;
using android::hardware::sensors::V2_1::subhal::implementation::enable_sensor;
using android::hardware::sensors::V2_1::subhal::implementation::convertIioTimestampToBoottime;
using android::hardware::sensors::V2_1::subhal::implementation::isHidMotionSensor;
using android::hardware::sensors::V2_1::subhal::implementation::isLatitude7320Dmi;
using android::hardware::sensors::V2_1::subhal::implementation::load_iio_devices;
using android::hardware::sensors::V2_1::subhal::implementation::latitude7320ProvisionalAxisMapping;
using android::hardware::sensors::V2_1::subhal::implementation::parse_scan_type;
using android::hardware::sensors::V2_1::subhal::implementation::scale_iio_value;
using android::hardware::sensors::V2_1::subhal::implementation::scan_elements;
using android::hardware::sensors::V2_1::subhal::implementation::set_sampling_frequency;
using android::hardware::sensors::V2_1::subhal::implementation::validHidAxisMapping;
using android::hardware::sensors::V2_1::subhal::implementation::valid_hid_scan_layout;
using android::hardware::sensors::V2_1::subhal::implementation::find_light_sensor;
using android::hardware::sensors::V2_1::subhal::implementation::hidSamplingFrequencyAttribute;
using android::hardware::sensors::V2_1::subhal::implementation::hidOnlySamplingFrequencyAttribute;
using android::hardware::sensors::V2_1::subhal::implementation::hidScanChannelWanted;
using android::hardware::sensors::V2_1::subhal::implementation::kProvisionalMagnFullScaleMicroTesla;
using android::hardware::sensors::V2_1::subhal::implementation::illuminanceChanged;
using android::hardware::sensors::V2_1::subhal::implementation::illuminanceLux;
using android::hardware::sensors::V2_1::subhal::implementation::kProvisionalGyroFullScaleRadPerSec;
using android::hardware::sensors::V2_1::subhal::implementation::light_sensor_data;
using android::hardware::sensors::V2_1::subhal::implementation::read_illuminance_lux;

using android::hardware::sensors::V2_1::subhal::implementation::isConvertibleChassis;
using android::hardware::sensors::V2_1::subhal::implementation::parseAxisOverride;
using android::hardware::sensors::V2_1::subhal::implementation::ProvisionalAxisMapping;

int main() {
    assert(isConvertibleChassis("31\n") && isConvertibleChassis("30") && isConvertibleChassis("32"));
    assert(!isConvertibleChassis("10") && !isConvertibleChassis("9") && !isConvertibleChassis(""));
    {
        ProvisionalAxisMapping m{9, 9, 9, false, false, false};
        assert(parseAxisOverride("-x,-y,-z\n", &m));
        assert(m.xMap == 0 && m.yMap == 1 && m.zMap == 2 && m.xNegate && m.yNegate && m.zNegate);
        assert(parseAxisOverride("y -x +z", &m));
        assert(m.xMap == 1 && m.yMap == 0 && m.zMap == 2 && !m.xNegate && m.yNegate && !m.zNegate);
        const ProvisionalAxisMapping before = m;
        assert(!parseAxisOverride("x,x,z", &m));
        assert(!parseAxisOverride("x,y", &m));
        assert(!parseAxisOverride("x,y,z,x", &m));
        assert(!parseAxisOverride("xy,z", &m));
        assert(!parseAxisOverride("-", &m));
        assert(!parseAxisOverride("a,b,c", &m));
        assert(m.xMap == before.xMap && m.yNegate == before.yNegate);
    }

    assert(isHidMotionSensor("accel_3d"));
    assert(isHidMotionSensor("gyro_3d"));
    assert(isHidMotionSensor("magn_3d"));
    assert(!isHidMotionSensor("cros-ec-accel"));
    assert(!isHidMotionSensor("accel_3d_extra"));
    assert(isLatitude7320Dmi("Dell Inc.", "Latitude 7320 Detachable", "0TNW0H"));
    assert(!isLatitude7320Dmi("Dell Inc.", "Latitude 7320", "0TNW0H"));
    assert(!isLatitude7320Dmi("Dell Inc.", "Latitude 7320 Detachable", "OTHER"));
    const auto provisionalMapping = latitude7320ProvisionalAxisMapping();
    assert(provisionalMapping.xMap == 0 && provisionalMapping.yMap == 1 &&
           provisionalMapping.zMap == 2);
    assert(provisionalMapping.xNegate && provisionalMapping.yNegate &&
           provisionalMapping.zNegate);
    // Gyroscope: same axes as the accelerometer, no gravity sign convention to undo.
    const auto gyroMapping = latitude7320ProvisionalAxisMapping("gyro_3d");
    assert(gyroMapping.xMap == 0 && gyroMapping.yMap == 1 && gyroMapping.zMap == 2);
    assert(!gyroMapping.xNegate && !gyroMapping.yNegate && !gyroMapping.zNegate);
    assert(latitude7320ProvisionalAxisMapping("accel_3d").xNegate);
    // Magnetometer: same axes, no sign convention (like the gyroscope).
    const auto magnMapping = latitude7320ProvisionalAxisMapping("magn_3d");
    assert(magnMapping.xMap == 0 && magnMapping.yMap == 1 && magnMapping.zMap == 2);
    assert(!magnMapping.xNegate && !magnMapping.yNegate && !magnMapping.zNegate);
    assert(std::string(hidSamplingFrequencyAttribute("magn_3d")) == "in_magn_sampling_frequency");
    assert(std::string(hidOnlySamplingFrequencyAttribute("magn_3d")) == "in_magn_sampling_frequency");
    assert(hidOnlySamplingFrequencyAttribute("accel_3d") == nullptr);
    assert(hidScanChannelWanted("magn_3d", "in_magn_x") && hidScanChannelWanted("magn_3d", "in_magn_z"));
    assert(hidScanChannelWanted("magn_3d", "in_timestamp"));
    assert(!hidScanChannelWanted("magn_3d", "in_rot_from_north_magnetic_tilt_comp"));
    assert(!hidScanChannelWanted("magn_3d", "in_magn_w") && !hidScanChannelWanted("magn_3d", "in_magn_xx"));
    assert(hidScanChannelWanted("accel_3d", "in_accel_y") && !hidScanChannelWanted("accel_3d", "in_anglvel_y"));
    assert(hidScanChannelWanted("cros-ec-accel", "anything"));
    assert(std::string(hidSamplingFrequencyAttribute("gyro_3d")) == "in_anglvel_sampling_frequency");
    assert(std::string(hidSamplingFrequencyAttribute("accel_3d")) == "in_accel_sampling_frequency");
    // Light: lux = (raw + offset) * scale, clamped at 0; reports past both 1 lux and 2%.
    assert(illuminanceLux(1500, 0.1, 0) == 150);
    assert(illuminanceLux(10, 1, -20) == 0);
    assert(!illuminanceChanged(150, 150.5));
    assert(!illuminanceChanged(1000, 1015));
    assert(illuminanceChanged(1000, 1025));
    assert(illuminanceChanged(10, 11.5));
    assert(illuminanceChanged(0, 2));
    assert(validHidAxisMapping(true, 2, 0, 1));
    assert(!validHidAxisMapping(false, 0, 1, 2));
    assert(!validHidAxisMapping(true, 0, 0, 2));
    assert(!validHidAxisMapping(true, -1, 1, 2));
    assert(!validHidAxisMapping(true, 0, 1, 3));

    int64_t boottimeTimestamp = 0;
    assert(convertIioTimestampToBoottime(1794556383383675000LL, 1794556383352298101LL,
                                         113530000000LL, &boottimeTimestamp));
    assert(boottimeTimestamp == 113561376899LL);
    assert(!convertIioTimestampToBoottime(1, 100, 50, &boottimeTimestamp));
    assert(!convertIioTimestampToBoottime(std::numeric_limits<int64_t>::max(), 0, 1,
                                          &boottimeTimestamp));
    assert(!convertIioTimestampToBoottime(1, 1, 1, nullptr));

    iio_info_channel channel{};
    double value = 0;
    assert(parse_scan_type("le:s24/32>>8\n", &channel) == 0);
    const uint8_t little_negative[] = {0, 0xfe, 0xff, 0xff};
    assert(decode_scan_value(channel, little_negative, sizeof(little_negative), &value) == 0);
    assert(value == -2);
    assert(decode_scan_value(channel, little_negative, 3, &value) != 0);
    assert(parse_scan_type("be:u12/16>>4", &channel) == 0);
    const uint8_t big_positive[] = {0xab, 0xc0};
    assert(decode_scan_value(channel, big_positive, sizeof(big_positive), &value) == 0);
    assert(value == 0xabc);
    assert(parse_scan_type("le:s32/32>>1", &channel) != 0);
    assert(parse_scan_type("le:s16/16X2>>0", &channel) != 0);
    assert(parse_scan_type("le:s0/32>>0", &channel) != 0);
    assert(parse_scan_type("le:s32/32>>0junk", &channel) != 0);
    assert(parse_scan_type("bogus", &channel) != 0);

    iio_device_data layout{};
    layout.name = "accel_3d";
    for (int i = 0; i < 4; ++i) {
        iio_info_channel c{};
        c.index = i;
        c.name = i == 3 ? "in_timestamp" : std::string("in_accel_") + "xyz"[i];
        assert(parse_scan_type(i == 3 ? "le:s64/64>>0" : "le:s24/32>>0", &c) == 0);
        layout.channelInfo.push_back(c);
    }
    assert(valid_hid_scan_layout(layout));
    layout.channelInfo[1].index = 0;
    assert(!valid_hid_scan_layout(layout));
    layout.channelInfo[1].index = 1;
    layout.channelInfo[3].storage_bytes = 4;
    assert(!valid_hid_scan_layout(layout));
    layout.channelInfo[3].storage_bytes = 8;
    layout.channelInfo[0].name = "in_accel_y";
    assert(!valid_hid_scan_layout(layout));

    char tmp[] = "/tmp/dessert-hid-iio-XXXXXX";
    const char* dir = mkdtemp(tmp);
    assert(dir);
    namespace fs = std::filesystem;
    const fs::path root(dir);
    auto device = [&](int number, const char* name, const char* scale, const char* offset) {
        const auto path = root / ("iio:device" + std::to_string(number));
        fs::create_directory(path);
        std::ofstream(path / "name") << name << '\n';
        if (scale) std::ofstream(path / "in_accel_scale") << scale << '\n';
        if (offset) std::ofstream(path / (std::string(name) == "accel_3d"
                                          ? "in_accel_offset" : "in_anglvel_offset")) << offset << '\n';
    };
    device(0, "accel_3d", "0.000009806", "10");
    device(1, "gyro_3d", "0", "0");
    device(2, "accel_3d", "nan", "0");
    device(3, "gyro_3d", nullptr, "0");
    device(4, "accel_3d", "1", nullptr);
    device(5, "accel_3d", "1", "nan");
    fs::create_directory(root / "iio:device6");
    device(7, "accel_3d", "0.000009806", "0");
    device(8, "accel_3d", "0.000009806", "0");
    std::ofstream(root / "iio:device0" / "in_accel_raw_available") << "-2147483648 1 2147483647\n";
    std::ofstream(root / "iio:device8" / "in_accel_raw_available") << "-1 0 1\n";
    std::vector<iio_device_data> found;
    assert(load_iio_devices(root.string(), &found, [](iio_device_data* sensor) {
        return isHidMotionSensor(sensor->name);
    }) == 0);
    assert(found.size() == 1);
    assert(found[0].iio_dev_num == 0);
    assert(found[0].scale > 0.0000098f && found[0].scale < 0.0000099f);
    assert(found[0].offset == 10);
    assert(scale_iio_value(found[0], -10) == 0);
    assert(scale_iio_value(found[0], 90) > 0.00098);
    fs::create_directory(root / "missing");
    fs::create_directory(root / "missing" / "iio:device9");
    std::vector<iio_device_data> missing;
    assert(load_iio_devices((root / "missing").string(), &missing,
                            [](iio_device_data*) { return true; }) == 0);
    assert(missing.empty());

    const auto profileRoot = root / "latitude7320";
    fs::create_directory(profileRoot);
    auto profileAccel = profileRoot / "iio:device0";
    fs::create_directory(profileAccel);
    std::ofstream(profileAccel / "name") << "accel_3d\n";
    std::ofstream(profileAccel / "in_accel_scale") << "0.000009806\n";
    std::ofstream(profileAccel / "in_accel_offset") << "0\n";
    std::ofstream(profileAccel / "in_accel_sampling_frequency") << "10\n";
    auto profileGyro = profileRoot / "iio:device1";
    fs::create_directory(profileGyro);
    std::ofstream(profileGyro / "name") << "gyro_3d\n";
    std::ofstream(profileGyro / "in_anglvel_scale") << "0.000000174\n";
    std::ofstream(profileGyro / "in_anglvel_offset") << "0\n";
    auto invalidRangeAccel = profileRoot / "iio:device2";
    fs::create_directory(invalidRangeAccel);
    std::ofstream(invalidRangeAccel / "name") << "accel_3d\n";
    std::ofstream(invalidRangeAccel / "in_accel_scale") << "0.000009806\n";
    std::ofstream(invalidRangeAccel / "in_accel_offset") << "0\n";
    std::ofstream(invalidRangeAccel / "in_accel_sampling_frequency") << "10\n";
    std::ofstream(invalidRangeAccel / "in_accel_raw_available") << "invalid\n";
    std::vector<iio_device_data> profiled;
    assert(load_iio_devices(profileRoot.string(), &profiled,
                            [](iio_device_data* sensor) {
                                return isHidMotionSensor(sensor->name);
                            }, true) == 0);
    assert(profiled.size() == 1);
    assert(profiled[0].name == "accel_3d");
    assert(profiled[0].provisional_latitude7320_profile);
    assert(profiled[0].resolution == 1.0f && profiled[0].max_range == 2000000);
    assert(profiled[0].sampling_freq_avl.size() == 1 &&
           profiled[0].sampling_freq_avl[0] == 10.0);
    std::vector<iio_device_data> unprofiled;
    assert(load_iio_devices(profileRoot.string(), &unprofiled,
                            [](iio_device_data* sensor) {
                                return isHidMotionSensor(sensor->name);
                            }) == 0);
    assert(unprofiled.empty());

    const auto scan = root / "iio:device0" / "scan_elements";
    fs::create_directory(scan);
    for (int i = 0; i < 4; ++i) {
        std::string name = i == 3 ? "in_timestamp" : std::string("in_accel_") + "xyz"[i];
        std::ofstream(scan / (name + "_en")) << "0\n";
        std::ofstream(scan / (name + "_index")) << i << '\n';
        std::ofstream(scan / (name + "_type"))
                << (i == 3 ? "le:s64/64>>0" : "le:s24/32>>0") << '\n';
    }
    assert(scan_elements((root / "iio:device0").string(), &found[0]) == 0);
    assert(valid_hid_scan_layout(found[0]));
    std::ofstream(scan / "in_accel_y_type") << "invalid\n";
    found[0].channelInfo.clear();
    assert(scan_elements((root / "iio:device0").string(), &found[0]) != 0);
    assert(set_sampling_frequency(root.string(), 25) < 0);
    fs::create_symlink("/dev/full", root / "in_accel_sampling_frequency");
    assert(set_sampling_frequency(root.string(), 25) < 0);
    fs::create_directory(root / "buffer");
    fs::create_symlink("/dev/full", root / "buffer" / "enable");
    assert(enable_sensor(root.string(), false) < 0);

    // A complete Latitude gyroscope gets the profile, its own frequency and a 2000 deg/s range.
    const auto gyroRoot = root / "latitude7320gyro";
    fs::create_directory(gyroRoot);
    auto gyro = gyroRoot / "iio:device3";
    fs::create_directory(gyro);
    std::ofstream(gyro / "name") << "gyro_3d\n";
    std::ofstream(gyro / "in_anglvel_scale") << "0.000000174\n";
    std::ofstream(gyro / "in_anglvel_offset") << "0\n";
    std::ofstream(gyro / "in_anglvel_sampling_frequency") << "10.000000\n";
    std::vector<iio_device_data> gyros;
    assert(load_iio_devices(gyroRoot.string(), &gyros,
                            [](iio_device_data* sensor) { return isHidMotionSensor(sensor->name); },
                            true) == 0);
    assert(gyros.size() == 1 && gyros[0].name == "gyro_3d");
    assert(gyros[0].provisional_latitude7320_profile);
    assert(gyros[0].sampling_freq_avl.size() == 1 && gyros[0].sampling_freq_avl[0] == 10.0);
    const double gyroFullScale = gyros[0].max_range * static_cast<double>(gyros[0].scale);
    assert(gyroFullScale > kProvisionalGyroFullScaleRadPerSec * 0.999 &&
           gyroFullScale < kProvisionalGyroFullScaleRadPerSec * 1.001);

    // Latitude 7320 magn_3d (boot 2026-12-18): gauss scale 0.000001 -> microtesla, not in_rot_scale;
    // only x, y, z and the timestamp enabled (the heading channel at index 3 is root-owned);
    // only in_magn_sampling_frequency written.
    const auto magnRoot = root / "latitude7320magn";
    fs::create_directory(magnRoot);
    auto magn = magnRoot / "iio:device4";
    fs::create_directory(magn);
    std::ofstream(magn / "name") << "magn_3d\n";
    std::ofstream(magn / "in_rot_scale") << "1.000000000\n";
    std::ofstream(magn / "in_magn_scale") << "0.000001000\n";
    std::ofstream(magn / "in_magn_offset") << "0\n";
    std::ofstream(magn / "in_magn_sampling_frequency") << "10.000000\n";
    fs::create_symlink("/dev/full", magn / "in_rot_sampling_frequency");
    std::vector<iio_device_data> magns;
    assert(load_iio_devices(magnRoot.string(), &magns,
                            [](iio_device_data* sensor) { return isHidMotionSensor(sensor->name); },
                            true) == 0);
    assert(magns.size() == 1 && magns[0].name == "magn_3d");
    assert(magns[0].provisional_latitude7320_profile);
    assert(magns[0].scale > 0.0000999f && magns[0].scale < 0.0001001f);
    assert(magns[0].sampling_freq_avl.size() == 1 && magns[0].sampling_freq_avl[0] == 10.0);
    const double uT = scale_iio_value(magns[0], 590888);
    assert(uT > 59.08 && uT < 59.10);
    const double magnFullScale = magns[0].max_range * static_cast<double>(magns[0].scale);
    assert(magnFullScale > kProvisionalMagnFullScaleMicroTesla * 0.999 &&
           magnFullScale < kProvisionalMagnFullScaleMicroTesla * 1.001);
    const auto magnScan = magn / "scan_elements";
    fs::create_directory(magnScan);
    const char* magnChannels[] = {"in_magn_x", "in_magn_y", "in_magn_z",
                                  "in_rot_from_north_magnetic_tilt_comp", "in_timestamp"};
    for (int i = 0; i < 5; ++i) {
        const std::string name = magnChannels[i];
        if (i == 3) fs::create_symlink("/dev/full", magnScan / (name + "_en"));
        else std::ofstream(magnScan / (name + "_en")) << "0\n";
        std::ofstream(magnScan / (name + "_index")) << i << '\n';
        std::ofstream(magnScan / (name + "_type")) << (i == 4 ? "le:s64/64>>0" : "le:s32/32>>0") << '\n';
    }
    assert(scan_elements(magn.string(), &magns[0]) == 0);
    assert(magns[0].channelInfo.size() == 4);
    assert(magns[0].channelInfo[3].name == "in_timestamp" && magns[0].channelInfo[3].index == 4);
    assert(valid_hid_scan_layout(magns[0]));
    {
        std::ifstream en(magnScan / "in_magn_y_en");
        int v = 0;
        en >> v;
        assert(v == 1);
    }
    iio_device_data badMagn = magns[0];
    badMagn.channelInfo[3].index = 2;
    assert(!valid_hid_scan_layout(badMagn));
    badMagn = magns[0];
    badMagn.name = "accel_3d";
    assert(!valid_hid_scan_layout(badMagn));
    assert(set_sampling_frequency(magn.string(), 10, "in_magn_sampling_frequency") == 0);
    assert(set_sampling_frequency(magn.string(), 10) < 0);

    // Light sensor discovery: first "als" (numeric order) with a raw value and a positive scale.
    const auto lightRoot = root / "light";
    fs::create_directory(lightRoot);
    auto als = [&](int number, const char* name, const char* raw, const char* scale,
                   const char* offset) {
        const auto path = lightRoot / ("iio:device" + std::to_string(number));
        fs::create_directory(path);
        std::ofstream(path / "name") << name << '\n';
        if (raw) std::ofstream(path / "in_illuminance_raw") << raw << '\n';
        if (scale) std::ofstream(path / "in_illuminance_scale") << scale << '\n';
        if (offset) std::ofstream(path / "in_illuminance_offset") << offset << '\n';
    };
    als(0, "accel_3d", "5", "1", "0");
    als(1, "als", "5", "0", "0");         // scale 0: unusable
    als(2, "als", nullptr, "1", "0");     // no value
    als(10, "als", "999", "1", "0");
    als(3, "als", "1500", "0.1", nullptr); // offset optional
    light_sensor_data light;
    assert(find_light_sensor(lightRoot.string(), &light) == 0);
    assert(light.sysfspath == (lightRoot / "iio:device3").string());
    assert(light.scale > 0.0999 && light.scale < 0.1001 && light.offset == 0);
    double lux = 0;
    assert(read_illuminance_lux(light, &lux) == 0 && lux > 149.9 && lux < 150.1);
    std::ofstream(lightRoot / "iio:device3" / "in_illuminance_raw") << "30\n";
    assert(read_illuminance_lux(light, &lux) == 0 && lux > 2.99 && lux < 3.01);
    const auto noLight = root / "nolight";
    fs::create_directory(noLight);
    assert(find_light_sensor(noLight.string(), &light) == -ENOENT);

    // Chips on the I2C bus: the screen's accelerometer, the gyroscope of the same chip, axes from the boot hook.
    using android::hardware::sensors::V2_1::subhal::implementation::find_polled_motion;
    using android::hardware::sensors::V2_1::subhal::implementation::polled_motion_data;
    using android::hardware::sensors::V2_1::subhal::implementation::polled_motion_values;
    using android::hardware::sensors::V2_1::SensorType;
    const auto i2c = root / "i2c", bus = root / "i2cbus";
    fs::create_directories(bus);
    auto chip = [&](int number, const char* parent, const char* name, const char* label, bool accel, bool gyro) {
        const auto real = i2c / parent / ("iio:device" + std::to_string(number));
        fs::create_directories(real);
        std::ofstream(real / "name") << name << '\n';
        if (label) std::ofstream(real / "label") << label << '\n';
        for (const char* prefix : {"in_accel_", "in_anglvel_"}) {
            if (!(prefix[3] == 'a' && prefix[4] == 'c' ? accel : gyro)) continue;
            for (const char* axis : {"x_raw", "y_raw", "z_raw"}) std::ofstream(real / (std::string(prefix) + axis)) << "1\n";
            std::ofstream(real / (std::string(prefix) + "scale")) << "0.5\n";
        }
        fs::create_directory_symlink(real, bus / real.filename());
    };
    std::vector<polled_motion_data> chips;
    chip(0, "hub", "accel_3d", nullptr, true, false);
    chip(1, "ec", "cros-ec-accel", nullptr, true, false);
    assert(find_polled_motion(bus.string(), "", &chips) == -ENOENT && chips.empty());
    chip(2, "a", "bmc150_accel", "accel-base", true, false);
    assert(find_polled_motion(bus.string(), "", &chips) == -ENOENT && chips.empty());
    chip(3, "b", "inv-icm42600-gyro", nullptr, false, true);
    chip(4, "b", "inv-icm42600-accel", nullptr, true, false);
    chip(10, "c", "bmi323-imu", nullptr, true, true);
    assert(find_polled_motion(bus.string(), "", &chips) == 0 && chips.size() == 2);
    assert(chips[0].name == "inv-icm42600-accel" && chips[0].type == SensorType::ACCELEROMETER);
    assert(chips[1].name == "inv-icm42600-gyro" && chips[1].type == SensorType::GYROSCOPE);
    const double raw[3] = {2, 4, 6};
    float out[3];
    polled_motion_values(chips[0], raw, out);
    assert(out[0] == -1 && out[1] == -2 && out[2] == 3);
    chips.clear();
    assert(find_polled_motion(bus.string(), "iio:device10 y,-x,z", &chips) == 0 && chips.size() == 2);
    assert(chips[0].name == "bmi323-imu" && chips[1].prefix == "in_anglvel_");
    polled_motion_values(chips[1], raw, out);
    assert(out[0] == 2 && out[1] == -1 && out[2] == 3);
    chips.clear();   // the hook may choose the one in the base; a device that is gone or nonsense falls back
    assert(find_polled_motion(bus.string(), "iio:device2 x,y,z", &chips) == 0 && chips.size() == 1 && !chips[0].negate[0]);
    chips.clear();
    assert(find_polled_motion(bus.string(), "iio:device7 x,y,z", &chips) == 0 && chips[0].name == "inv-icm42600-accel" && chips[0].negate[0]);
    chips.clear();
    assert(find_polled_motion(bus.string(), "iio:device10 x,x,z", &chips) == 0 && chips[0].name == "bmi323-imu" && chips[0].negate[1]);

    fs::remove_all(root);
}
