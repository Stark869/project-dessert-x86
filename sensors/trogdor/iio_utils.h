/*
 * Copyright (C) 2020 The Android Open Source Project
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * You may obtain a copy of the License at
 *
 *      http://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */
#ifndef ANDROID_SENSORS_IIO_UTILS_H
#define ANDROID_SENSORS_IIO_UTILS_H

#include <android/hardware/sensors/2.1/types.h>
#include <dirent.h>
#include <linux/ioctl.h>
#include <linux/types.h>
#include <stdint.h>
#include <sys/ioctl.h>
#include <cstddef>
#include <functional>
#include <string>
#include <vector>

namespace android {
namespace hardware {
namespace sensors {
namespace V2_1 {
namespace subhal {
namespace implementation {

using ::android::hardware::sensors::V2_1::SensorType;

extern const char* DEFAULT_IIO_DIR;

static constexpr auto DEFAULT_IIO_BUFFER_LEN = 2;
static constexpr auto DISABLE_CHANNEL = 0;
static constexpr auto ENABLE_CHANNEL = 1;

struct sensors_supported_hal {
    std::string name;
    SensorType type;
};

struct iio_info_channel {
    std::string name;
    uint8_t index;
    uint8_t storage_bytes;
    uint8_t bits_used;
    uint8_t shift;
    bool big_endian;
    bool sign;
};

struct iio_device_data {
    std::string name;
    std::string sysfspath;
    float resolution;
    float scale;
    float offset;
    SensorType type;
    std::vector<iio_info_channel> channelInfo;
    std::vector<double> sampling_freq_avl;
    uint8_t iio_dev_num;
    int64_t max_range;
    bool provisional_latitude7320_profile = false;
};

using DeviceFilterFunction = std::function<bool(iio_device_data*)>;

int load_iio_devices(std::string iio_dir, std::vector<iio_device_data>* iio_data,
                     DeviceFilterFunction filter, bool latitude7320_profile = false);
bool isLatitude7320Dmi(const std::string& sys_vendor, const std::string& product_name,
                       const std::string& board_name);
bool isLatitude7320System();
/* The HID motion-sensor profile (Latitude 7320 axis map, no XML orientation needed): the 7320 and
 * Surface Pro 8 by DMI, and every tablet/convertible/detachable chassis (DMI chassis_type 30-32). */
bool isHidProfileSystem();

/* Ambient light sensor read by polling sysfs (HID "als": in_illuminance_raw/_scale/_offset). */
struct light_sensor_data {
    std::string sysfspath;
    double scale = 0;
    double offset = 0;
};
/* First "als" IIO device with a readable illuminance value and positive scale; -ENOENT if none. */
int find_light_sensor(const std::string& iio_dir, light_sensor_data* light);
/* Current illuminance in lux (raw read from the sensor hub, then offset and scale). */
int read_illuminance_lux(const light_sensor_data& light, double* lux);

/* An accelerometer or gyroscope chip on the I2C bus (bmi160, bmi323, bmc150, kxcjk-1013, mxc4005, mpu6050, icm42600, ...),
 * read by polling in_accel_x_raw / in_anglvel_x_raw and so on: the buffer would need a trigger these boards often lack. */
struct polled_motion_data {
    std::string name;
    std::string sysfspath;
    std::string prefix; /* "in_accel_" or "in_anglvel_" */
    SensorType type;
    double scale = 0; /* to m/s2 or rad/s */
    double offset = 0;
    int64_t map[3] = {0, 1, 2};
    bool negate[3] = {false, false, false};
};
/*
 * The accelerometer that belongs to the screen, and the gyroscope of the same chip if there is one. `chosen` is the boot hook's
 * choice, "iio:deviceN X,Y,Z" (kPolledMotionPath); empty or stale: the first chip not labelled accel-base, with
 * kPolledDefaultAxes. Sensor hub (HID) and ChromeOS EC devices are never taken. -ENOENT if there is none.
 */
int find_polled_motion(const std::string& iio_dir, const std::string& chosen, std::vector<polled_motion_data>* sensors);
/* x, y, z on Android's axes and in its units, from three raw readings. */
void polled_motion_values(const polled_motion_data& sensor, const double raw[3], float values[3]);

bool applyProvisionalLatitude7320Range(iio_device_data* sensor);
int scan_elements(const std::string& device_dir, struct iio_device_data* iio_data);
int parse_scan_type(const std::string& type, iio_info_channel* channel);
int decode_scan_value(const iio_info_channel& channel, const uint8_t* data,
                      size_t size, double* value);
bool valid_hid_scan_layout(const iio_device_data& data);
double scale_iio_value(const iio_device_data& data, double raw);
int enable_sensor(const std::string& name, const bool flag);
/* Writes every *sampling_frequency attribute, or only `only_attribute` when given. */
int set_sampling_frequency(const std::string& name, const double frequency,
                           const char* only_attribute = nullptr);
}  // namespace implementation
}  // namespace subhal
}  // namespace V2_1
}  // namespace sensors
}  // namespace hardware
}  // namespace android
#endif
