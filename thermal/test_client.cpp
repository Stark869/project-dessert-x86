// Asks the temperature service everything over Binder and prints the answers, one per line; thermal/qemu_test.py compares them.
#include <aidl/android/hardware/thermal/BnThermalChangedCallback.h>
#include <aidl/android/hardware/thermal/IThermal.h>

#include <cstdio>
#include <mutex>

#include "binder_platform.h"

using namespace aidl::android::hardware::thermal;
using ndk::ScopedAStatus;

struct Callback : BnThermalChangedCallback {
    ScopedAStatus notifyThrottling(const Temperature& t) override {
        printf("told %s level %d\n", t.name.c_str(), static_cast<int>(t.throttlingStatus));
        fflush(stdout);
        return ScopedAStatus::ok();
    }
    ScopedAStatus notifyThresholdChanged(const TemperatureThreshold&) override { return ScopedAStatus::ok(); }
};

static const char* outcome(const ScopedAStatus& status) {
    switch (status.getExceptionCode()) {
        case EX_NONE: return "ok";
        case EX_ILLEGAL_ARGUMENT: return "refused";
        case EX_UNSUPPORTED_OPERATION: return "unsupported";
        default: return "FAILED";
    }
}

static void show(const char* question, const ScopedAStatus& status, const std::vector<Temperature>& list) {
    printf("%s: %s\n", question, outcome(status));
    for (const auto& t : list)
        printf("  %s type %d %.2f level %d\n", t.name.c_str(), static_cast<int>(t.type), t.value, static_cast<int>(t.throttlingStatus));
}

int main() {
    setvbuf(stdout, nullptr, _IOLBF, 0);
    ABinderProcess_setThreadPoolMaxThreadCount(0);
    auto service = IThermal::fromBinder(ndk::SpAIBinder(AServiceManager_waitForService("android.hardware.thermal.IThermal/default")));
    if (!service) return puts("no service"), 1;

    int32_t version = 0;
    service->getInterfaceVersion(&version);
    printf("version %d\n", version);

    std::vector<Temperature> temperatures;
    auto status = service->getTemperatures(&temperatures);
    show("temperatures", status, temperatures);
    status = service->getTemperaturesWithType(TemperatureType::CPU, &temperatures);
    show("processor", status, temperatures);

    std::vector<TemperatureThreshold> limits;
    status = service->getTemperatureThresholds(&limits);
    printf("limits: %s\n", outcome(status));
    for (const auto& one : limits) {
        printf("  %s", one.name.c_str());
        for (float limit : one.hotThrottlingThresholds) limit == limit ? printf(" %.2f", limit) : printf(" -");
        printf(" cold %zu\n", one.coldThrottlingThresholds.size());
    }

    std::vector<CoolingDevice> devices;
    status = service->getCoolingDevices(&devices);
    printf("cooling: %s\n", outcome(status));
    for (const auto& d : devices) printf("  %s type %d state %lld\n", d.name.c_str(), static_cast<int>(d.type), static_cast<long long>(d.value));
    status = service->getCoolingDevicesWithType(CoolingType::FAN, &devices);
    printf("fans: %s %zu\n", outcome(status), devices.size());

    float forecast;
    printf("forecast: %s\n", outcome(service->forecastSkinTemperature(60, &forecast)));

    auto callback = ndk::SharedRefBase::make<Callback>();
    printf("register: %s\n", outcome(service->registerThermalChangedCallbackWithType(callback, TemperatureType::CPU)));
    printf("again: %s\n", outcome(service->registerThermalChangedCallback(callback)));
    // with STAY the program waits for calls until it is stopped
    puts("listening");
    if (getenv("STAY")) ABinderProcess_joinThreadPool();
    printf("unregister: %s\n", outcome(service->unregisterThermalChangedCallback(callback)));
    printf("again: %s\n", outcome(service->unregisterThermalChangedCallback(callback)));
    puts("end");
}
