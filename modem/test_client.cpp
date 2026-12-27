// QEMU test client (not shipped): gets android.hardware.gnss.IGnss/default, registers a callback, starts the engine,
// and prints what the HAL reports for up to 20 s: interface version, capabilities, status, locations, satellites, NMEA.
#include <aidl/android/hardware/gnss/BnGnssCallback.h>
#include <aidl/android/hardware/gnss/IGnss.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>

#include <cstdio>
#include <unistd.h>

using namespace aidl::android::hardware::gnss;

namespace {
class Callback : public BnGnssCallback {
public:
    ndk::ScopedAStatus gnssSetCapabilitiesCb(int c) override { printf("CAPS %d\n", c); fflush(stdout); return ok(); }
    ndk::ScopedAStatus gnssStatusCb(GnssStatusValue s) override { printf("STATUS %d\n", static_cast<int>(s)); fflush(stdout); return ok(); }
    ndk::ScopedAStatus gnssSvStatusCb(const std::vector<GnssSvInfo>& l) override {
        printf("SV %zu", l.size());
        for (const auto& s : l) printf(" %d/%d/%.0f%s", static_cast<int>(s.constellation), s.svid, s.cN0Dbhz,
                                       (s.svFlag & static_cast<int>(GnssSvFlags::USED_IN_FIX)) ? "*" : "");
        printf("\n"); fflush(stdout); return ok();
    }
    ndk::ScopedAStatus gnssLocationCb(const GnssLocation& l) override {
        printf("LOCATION %.6f %.6f alt %.1f flags %d acc %.1f t %lld\n", l.latitudeDegrees, l.longitudeDegrees,
               l.altitudeMeters, l.gnssLocationFlags, l.horizontalAccuracyMeters, static_cast<long long>(l.timestampMillis));
        fflush(stdout); return ok();
    }
    ndk::ScopedAStatus gnssNmeaCb(int64_t, const std::string& n) override { printf("NMEA %s", n.c_str()); fflush(stdout); return ok(); }
    ndk::ScopedAStatus gnssAcquireWakelockCb() override { return ok(); }
    ndk::ScopedAStatus gnssReleaseWakelockCb() override { return ok(); }
    ndk::ScopedAStatus gnssSetSystemInfoCb(const GnssSystemInfo& i) override { printf("SYSINFO %s %d\n", i.name.c_str(), i.yearOfHw); fflush(stdout); return ok(); }
    ndk::ScopedAStatus gnssRequestTimeCb() override { return ok(); }
    ndk::ScopedAStatus gnssRequestLocationCb(bool, bool) override { return ok(); }
    ndk::ScopedAStatus gnssSetSignalTypeCapabilitiesCb(const std::vector<GnssSignalType>&) override { return ok(); }
private:
    static ndk::ScopedAStatus ok() { return ndk::ScopedAStatus::ok(); }
};
}  // namespace

int main() {
    if (!AServiceManager_waitForService || !ABinderProcess_startThreadPool) { puts("TEST_FAIL no platform binder calls"); return 1; }
    ABinderProcess_startThreadPool();
    ndk::SpAIBinder b(AServiceManager_waitForService("android.hardware.gnss.IGnss/default"));
    auto gnss = IGnss::fromBinder(b);
    if (!gnss) { puts("TEST_FAIL no IGnss/default"); return 1; }
    int32_t version = 0;
    gnss->getInterfaceVersion(&version);
    printf("VERSION %d\n", version);
    auto cb = ndk::SharedRefBase::make<Callback>();
    if (!gnss->setCallback(cb).isOk()) { puts("TEST_FAIL setCallback"); return 1; }
    gnss->startSvStatus();
    gnss->startNmea();
    if (!gnss->start().isOk()) { puts("TEST_FAIL start"); return 1; }
    puts("STARTED"); fflush(stdout);
    sleep(static_cast<unsigned>(getenv("GNSS_TEST_SECONDS") ? atoi(getenv("GNSS_TEST_SECONDS")) : 20));
    gnss->stop();
    puts("TEST_DONE");
    return 0;
}
