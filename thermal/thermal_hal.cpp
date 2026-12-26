// dessert_thermal_hal -- android.hardware.thermal.IThermal/default, version 3: tells Android the temperatures the kernel measures.
//
// It takes the place of Google's service, which knows only the sensors of Google's laptop. It measures and reports; slowing down and
// switching off is done by the kernel and by Android, whether this program runs or not.
//
//   dessert_thermal_hal [FOLDER]      FOLDER instead of /sys/class/thermal, for tests
//   DESSERT_THERMAL_TRACE=1           messages also on stderr, for thermal/qemu_test.py, where nothing collects Android's log
#define LOG_TAG "dessert-thermal-hal"

#include <aidl/android/hardware/thermal/BnThermal.h>
#include <android/log.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <mutex>
#include <optional>
#include <thread>
#include <utility>

#include "binder_platform.h"
#include "sensors.h"

namespace {

using namespace std::chrono_literals;
using ndk::ScopedAStatus;
namespace hal = aidl::android::hardware::thermal;

constexpr auto PAUSE = 10s;     // between two looks at the sensors while somebody wants to be told

// sensors.h has Android's numbers without including Android's headers
#define SAME(ours, theirs) static_assert(static_cast<int>(dessert::ours) == static_cast<int>(hal::theirs))
SAME(Place::Unknown, TemperatureType::UNKNOWN);
SAME(Place::Cpu, TemperatureType::CPU);
SAME(Place::Gpu, TemperatureType::GPU);
SAME(Place::Battery, TemperatureType::BATTERY);
SAME(Place::Skin, TemperatureType::SKIN);
SAME(Place::Soc, TemperatureType::SOC);
SAME(Place::Wifi, TemperatureType::WIFI);
SAME(Place::Ambient, TemperatureType::AMBIENT);
SAME(None, ThrottlingSeverity::NONE);
SAME(Shutdown, ThrottlingSeverity::SHUTDOWN);
SAME(Cooler::Fan, CoolingType::FAN);
SAME(Cooler::Cpu, CoolingType::CPU);

bool tracing() {
    static const bool on = getenv("DESSERT_THERMAL_TRACE");
    return on;
}

[[gnu::format(printf, 2, 3)]] void say(android_LogPriority priority, const char* format, ...) {
    char text[512];
    va_list args;
    va_start(args, format);
    vsnprintf(text, sizeof(text), format, args);
    va_end(args);
    __android_log_write(priority, LOG_TAG, text);
    if (tracing()) fprintf(stderr, "hal: %s\n", text);
}

ScopedAStatus refuse(const char* why) {
    return ScopedAStatus::fromExceptionCodeWithMessage(EX_ILLEGAL_ARGUMENT, why);
}

// The callbacks somebody registered. The thermal service is told off for registering one twice, or for removing one that is not there.
template <class Callback, class Kind>
class Listeners {
  public:
    struct Listener {
        std::shared_ptr<Callback> callback;
        std::optional<Kind> only;       // empty: everything
    };

    ScopedAStatus add(const std::shared_ptr<Callback>& callback, std::optional<Kind> only) {
        if (!callback) return refuse("no callback");
        if (find(callback) != list_.end()) return refuse("this callback is registered already");
        list_.push_back({callback, only});
        return ScopedAStatus::ok();
    }
    ScopedAStatus remove(const std::shared_ptr<Callback>& callback) {
        if (!callback) return refuse("no callback");
        auto listener = find(callback);
        if (listener == list_.end()) return refuse("this callback is not registered");
        list_.erase(listener);
        return ScopedAStatus::ok();
    }
    const std::vector<Listener>& all() const { return list_; }

  private:
    auto find(const std::shared_ptr<Callback>& callback) {
        // every call gets a new object for the same remote callback, but the binder below it is the same
        return std::find_if(list_.begin(), list_.end(), [&](const Listener& l) { return l.callback->asBinder() == callback->asBinder(); });
    }
    std::vector<Listener> list_;
};

hal::Temperature temperature_of(const dessert::Sensor& sensor) {
    return {.type = static_cast<hal::TemperatureType>(sensor.place), .name = sensor.name, .value = sensor.celsius,
            .throttlingStatus = static_cast<hal::ThrottlingSeverity>(sensor.level())};
}

hal::TemperatureThreshold threshold_of(const dessert::Sensor& sensor) {
    return {.type = static_cast<hal::TemperatureType>(sensor.place), .name = sensor.name,
            .hotThrottlingThresholds = {sensor.limits.begin(), sensor.limits.end()},
            .coldThrottlingThresholds = std::vector<float>(dessert::LevelCount, NAN)};      // no laptop is too cold
}

hal::CoolingDevice cooling_device_of(const dessert::CoolingDevice& device) {
    return {.type = static_cast<hal::CoolingType>(device.kind), .name = device.name, .value = device.state};
}

class ThermalService : public hal::BnThermal {
    using Temperatures = std::vector<hal::Temperature>;
    using Thresholds = std::vector<hal::TemperatureThreshold>;
    using CoolingDevices = std::vector<hal::CoolingDevice>;
    using ThermalCallback = std::shared_ptr<hal::IThermalChangedCallback>;
    using CoolingCallback = std::shared_ptr<hal::ICoolingDeviceChangedCallback>;

  public:
    explicit ThermalService(std::string folder) : folder_(std::move(folder)) {}

    // Tells the listeners when a sensor reaches another level. Sleeps for good while there are none. Does not return.
    [[noreturn]] void watch() {
        std::map<std::string, dessert::Level> levels;
        std::unique_lock hold(lock_);
        while (true) {
            if (thermal_.all().empty()) {
                levels.clear();
                wake_.wait(hold, [this] { return !thermal_.all().empty(); });
            }
            const auto listeners = thermal_.all();
            hold.unlock();      // a callback may call us
            for (const auto& sensor : sensors()) {
                const dessert::Level now = sensor.level(), before = std::exchange(levels[sensor.name], now);
                if (now == before) continue;
                say(ANDROID_LOG_INFO, "%s: %.1f C, level %d, was %d", sensor.name.c_str(), sensor.celsius, now, before);
                const auto temperature = temperature_of(sensor);
                for (const auto& listener : listeners)
                    if (!listener.only || *listener.only == temperature.type) listener.callback->notifyThrottling(temperature);
            }
            std::this_thread::sleep_for(PAUSE);
            hold.lock();
        }
    }

    ScopedAStatus getTemperatures(Temperatures* out) override { return list(sensors(), temperature_of, {}, out); }
    ScopedAStatus getTemperaturesWithType(hal::TemperatureType type, Temperatures* out) override {
        return list(sensors(), temperature_of, type, out);
    }
    ScopedAStatus getTemperatureThresholds(Thresholds* out) override { return list(sensors(), threshold_of, {}, out); }
    ScopedAStatus getTemperatureThresholdsWithType(hal::TemperatureType type, Thresholds* out) override {
        return list(sensors(), threshold_of, type, out);
    }
    ScopedAStatus getCoolingDevices(CoolingDevices* out) override {
        return list(dessert::read_cooling_devices(folder_), cooling_device_of, {}, out);
    }
    ScopedAStatus getCoolingDevicesWithType(hal::CoolingType type, CoolingDevices* out) override {
        return list(dessert::read_cooling_devices(folder_), cooling_device_of, type, out);
    }

    ScopedAStatus registerThermalChangedCallback(const ThermalCallback& callback) override { return listen(callback, {}); }
    ScopedAStatus registerThermalChangedCallbackWithType(const ThermalCallback& callback, hal::TemperatureType type) override {
        return listen(callback, type);
    }
    ScopedAStatus unregisterThermalChangedCallback(const ThermalCallback& callback) override {
        std::lock_guard hold(lock_);
        return thermal_.remove(callback);
    }
    // Android registers one of these as well. Nothing is ever sent to it: whoever wants to know how fast a fan turns asks.
    ScopedAStatus registerCoolingDeviceChangedCallbackWithType(const CoolingCallback& callback, hal::CoolingType type) override {
        std::lock_guard hold(lock_);
        return cooling_.add(callback, type);
    }
    ScopedAStatus unregisterCoolingDeviceChangedCallback(const CoolingCallback& callback) override {
        std::lock_guard hold(lock_);
        return cooling_.remove(callback);
    }

    ScopedAStatus forecastSkinTemperature(int32_t, float*) override { return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION); }

  private:
    std::vector<dessert::Sensor> sensors() const { return dessert::read_sensors(folder_); }

    template <class From, class Convert, class To>
    static ScopedAStatus list(const std::vector<From>& all, Convert convert, std::optional<decltype(To::type)> only, std::vector<To>* out) {
        out->clear();
        for (const From& one : all)
            if (To converted = convert(one); !only || converted.type == *only) out->push_back(std::move(converted));
        return ScopedAStatus::ok();
    }

    ScopedAStatus listen(const ThermalCallback& callback, std::optional<hal::TemperatureType> only) {
        std::lock_guard hold(lock_);
        auto status = thermal_.add(callback, only);
        wake_.notify_all();
        return status;
    }

    const std::string folder_;
    std::mutex lock_;
    std::condition_variable wake_;
    Listeners<hal::IThermalChangedCallback, hal::TemperatureType> thermal_;
    Listeners<hal::ICoolingDeviceChangedCallback, hal::CoolingType> cooling_;
};

}  // namespace

int main(int argc, char** argv) {
    const std::string folder = argc > 1 ? argv[1] : "/sys/class/thermal";
    if (tracing()) __android_log_set_logger(__android_log_stderr_logger);

    std::string names;
    for (const auto& sensor : dessert::read_sensors(folder)) names += " " + sensor.name;
    say(ANDROID_LOG_INFO, "sensors in %s:%s", folder.c_str(), names.empty() ? " none" : names.c_str());

    if (!AServiceManager_addService || !ABinderProcess_setThreadPoolMaxThreadCount || !ABinderProcess_joinThreadPool) {
        say(ANDROID_LOG_ERROR, "libbinder_ndk.so here is not Android's own");
        return 1;
    }
    ABinderProcess_setThreadPoolMaxThreadCount(0);      // one call at a time
    auto service = ndk::SharedRefBase::make<ThermalService>(folder);
    const std::string name = std::string(hal::IThermal::descriptor) + "/default";
    if (int error = AServiceManager_addService(service->asBinder().get(), name.c_str())) {
        say(ANDROID_LOG_ERROR, "servicemanager refused %s: %d", name.c_str(), error);
        return 1;
    }
    std::thread([service] { service->watch(); }).detach();
    ABinderProcess_joinThreadPool();
    return 1;       // it never comes back
}
