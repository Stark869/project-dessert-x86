/*
 * Copyright 2026 project-dessert-x86 contributors
 * SPDX-License-Identifier: Apache-2.0
 */
#pragma once

#include <cstdint>
#include <limits>
#include <string_view>

namespace android::hardware::sensors::V2_1::subhal::implementation {

struct ProvisionalAxisMapping {
    int64_t xMap;
    int64_t yMap;
    int64_t zMap;
    bool xNegate;
    bool yNegate;
    bool zNegate;
};

inline bool isHidMotionSensor(std::string_view name) {
    return name == "accel_3d" || name == "gyro_3d" || name == "magn_3d";
}

/* IIO channel prefix of a HID motion sensor's x/y/z values (in_accel_x, in_anglvel_x, in_magn_x). */
inline const char* hidChannelPrefix(std::string_view name) {
    if (name == "gyro_3d") return "in_anglvel_";
    if (name == "magn_3d") return "in_magn_";
    return "in_accel_";
}

/*
 * Scan channels the HAL enables. HID magn_3d also offers a compass heading
 * (in_rot_from_north_magnetic_tilt_comp, root-owned, index 3 before the timestamp): only x, y, z
 * and the timestamp are read, so the buffer has the same layout as the accelerometer's.
 */
inline bool hidScanChannelWanted(std::string_view sensor, std::string_view channel) {
    if (!isHidMotionSensor(sensor) || channel == "in_timestamp") return true;
    const std::string_view prefix = hidChannelPrefix(sensor);
    return channel.size() == prefix.size() + 1 && channel.substr(0, prefix.size()) == prefix &&
           channel.back() >= 'x' && channel.back() <= 'z';
}

/* HID magnetometers report gauss (IIO); Android wants microtesla. */
constexpr double kMicroTeslaPerGauss = 100.0;

/*
 * Latitude 7320 axis mappings. The accelerometer's was derived from Windows pose captures and
 * confirmed by auto-rotation: HID (like Windows) reports gravity with the opposite sign to
 * Android (-1 g on the axis facing up) on the same axes, so all three are negated. Angular
 * velocity has no such sign convention difference, so the gyroscope keeps the axes unchanged.
 */
inline ProvisionalAxisMapping latitude7320ProvisionalAxisMapping(std::string_view name = "accel_3d") {
    /* The magnetic field, like angular velocity, has no sign convention to undo: HID and Android
     * share the device axes (X right, Y up, Z out of the screen). Unverified on hardware. */
    if (name == "gyro_3d" || name == "magn_3d") return {0, 1, 2, false, false, false};
    return {0, 1, 2, true, true, true};
}

/*
 * Accelerometer axis override for convertibles whose sensor sits in another orientation than the
 * Latitude 7320's. The hook writes SENSOR_AXES from dessert.cfg to kAccelAxesOverridePath. Three
 * tokens, one per Android axis X, Y, Z, each the HID axis it takes (x, y or z) with an optional
 * sign: the default mapping is "-x,-y,-z". Tokens may be separated by commas or spaces; each HID
 * axis must be used once. Returns false (mapping untouched) for anything else.
 */
constexpr const char* kAccelAxesOverridePath = "/vendor/etc/sensors/dessert-accel-axes";

inline bool parseAxisOverride(std::string_view spec, ProvisionalAxisMapping* mapping) {
    int64_t maps[3];
    bool negates[3];
    int count = 0;
    bool used[3] = {false, false, false};
    size_t i = 0;
    while (i < spec.size()) {
        const char c = spec[i];
        if (c == ',' || c == ' ' || c == '\t' || c == '\n' || c == '\r') { i++; continue; }
        if (count == 3) return false;
        bool negate = false;
        if (c == '-' || c == '+') {
            negate = c == '-';
            if (++i >= spec.size()) return false;
        }
        const char axis = spec[i];
        if (axis < 'x' || axis > 'z') return false;
        const int index = axis - 'x';
        if (used[index]) return false;
        used[index] = true;
        maps[count] = index;
        negates[count] = negate;
        count++;
        i++;
        if (i < spec.size() && spec[i] != ',' && spec[i] != ' ' && spec[i] != '\t' &&
            spec[i] != '\n' && spec[i] != '\r') return false;
    }
    if (count != 3 || !mapping) return false;
    *mapping = {maps[0], maps[1], maps[2], negates[0], negates[1], negates[2]};
    return true;
}

/* Written by the boot hook for an I2C accelerometer: "iio:deviceN X,Y,Z", the axes as above. */
constexpr const char* kPolledMotionPath = "/vendor/etc/sensors/dessert-polled-motion";
/* A chip mounted the way Linux takes for granted: upright it reads -1 g on y, and face up +1 g on z. */
constexpr const char* kPolledDefaultAxes = "-x,-y,z";

/* DMI chassis types with a screen that turns: 30 tablet, 31 convertible, 32 detachable. */
inline bool isConvertibleChassis(std::string_view chassis_type) {
    while (!chassis_type.empty() && (chassis_type.back() == '\n' || chassis_type.back() == ' '))
        chassis_type.remove_suffix(1);
    return chassis_type == "30" || chassis_type == "31" || chassis_type == "32";
}

inline const char* hidSamplingFrequencyAttribute(std::string_view name) {
    if (name == "gyro_3d") return "in_anglvel_sampling_frequency";
    if (name == "magn_3d") return "in_magn_sampling_frequency";
    return "in_accel_sampling_frequency";
}

/*
 * The one sampling-frequency attribute to write, or nullptr for all of them. magn_3d has a second,
 * in_rot_sampling_frequency (same hub setting, root-owned), that the HAL (system) cannot write.
 */
inline const char* hidOnlySamplingFrequencyAttribute(std::string_view name) {
    return name == "magn_3d" ? "in_magn_sampling_frequency" : nullptr;
}

/* Provisional gyroscope full scale when the device exposes none: +-2000 deg/s in rad/s. */
constexpr double kProvisionalGyroFullScaleRadPerSec = 34.906585;

/* Provisional magnetometer full scale when the device exposes none: +-1300 uT (typical laptop hubs). */
constexpr double kProvisionalMagnFullScaleMicroTesla = 1300.0;

/* Ambient light: lux from the IIO raw value, never negative. */
inline double illuminanceLux(double raw, double scale, double offset) {
    const double lux = (raw + offset) * scale;
    return lux > 0 ? lux : 0;
}

/*
 * Report a new light value when it moved by more than 1 lux and more than 2% (the larger
 * threshold wins): no event per 1-lux flicker in bright light, none for noise near dark.
 */
inline bool illuminanceChanged(double last, double now) {
    const double delta = now > last ? now - last : last - now;
    const double relative = (last > now ? last : now) * 0.02;
    return delta > 1.0 && delta > relative;
}

inline bool validHidAxisMapping(bool rotate, int64_t x, int64_t y, int64_t z) {
    return rotate && x >= 0 && x < 3 && y >= 0 && y < 3 && z >= 0 && z < 3 &&
           x != y && y != z && x != z;
}

inline bool convertIioTimestampToBoottime(int64_t timestampNs, int64_t realtimeNs,
                                          int64_t boottimeNs, int64_t* convertedNs) {
    if (!convertedNs || timestampNs < 0 || realtimeNs < 0 || boottimeNs < 0) return false;

    if (boottimeNs >= realtimeNs) {
        const int64_t offset = boottimeNs - realtimeNs;
        if (timestampNs > std::numeric_limits<int64_t>::max() - offset) return false;
        *convertedNs = timestampNs + offset;
    } else {
        const int64_t offset = realtimeNs - boottimeNs;
        if (timestampNs < offset) return false;
        *convertedNs = timestampNs - offset;
    }
    return true;
}

}  // namespace android::hardware::sensors::V2_1::subhal::implementation
