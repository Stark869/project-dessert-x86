#include "Gnss.h"

#include <android-base/logging.h>

#include <time.h>

#include "Nmea.h"

namespace aidl::android::hardware::gnss {

namespace {

constexpr int kYearOfHardware = 2020;
constexpr double kElapsedUncertaintyNs = 100e6;  // NMEA is written after the fix, up to a moment later

int64_t findMillis(clockid_t clock) {
    timespec now{};
    clock_gettime(clock, &now);
    return static_cast<int64_t>(now.tv_sec) * 1000 + now.tv_nsec / 1000000;
}

int64_t findBootNanos() {
    timespec now{};
    clock_gettime(CLOCK_BOOTTIME, &now);
    return static_cast<int64_t>(now.tv_sec) * 1000000000 + now.tv_nsec;
}

struct SignalFacts {
    double carrierFrequencyHz;
    std::string codeType;
};

// The civil signal each constellation's NMEA satellites are most likely tracked on.
SignalFacts findSignalFacts(pcmodem::nmea::Constellation constellation) {
    using pcmodem::nmea::Constellation;
    switch (constellation) {
        case Constellation::Glonass: return {1602.0e6, GnssSignalType::CODE_TYPE_C};
        case Constellation::Beidou: return {1561.098e6, GnssSignalType::CODE_TYPE_I};
        case Constellation::Irnss: return {1176.45e6, GnssSignalType::CODE_TYPE_A};
        default: return {1575.42e6, GnssSignalType::CODE_TYPE_C};
    }
}

ElapsedRealtime findElapsedRealtime() {
    ElapsedRealtime elapsed;
    elapsed.flags = static_cast<int>(ElapsedRealtime::HAS_TIMESTAMP_NS) |
                    static_cast<int>(ElapsedRealtime::HAS_TIME_UNCERTAINTY_NS);
    elapsed.timestampNs = findBootNanos();
    elapsed.timeUncertaintyNs = kElapsedUncertaintyNs;
    return elapsed;
}

ndk::ScopedAStatus unsupported() {
    return ndk::ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

}  // namespace

Gnss::Gnss(const std::string& socketPath)
    : stream_(std::make_unique<pcmodem::gnss::NmeaStream>(socketPath, [this](const std::string& line) { onLine(line); })) {}

std::shared_ptr<IGnssCallback> Gnss::findCallback() {
    std::lock_guard<std::mutex> lock(lock_);
    return callback_;
}

ndk::ScopedAStatus Gnss::setCallback(const std::shared_ptr<IGnssCallback>& callback) {
    if (!callback) return ndk::ScopedAStatus::fromServiceSpecificError(ERROR_INVALID_ARGUMENT);
    {
        std::lock_guard<std::mutex> lock(lock_);
        callback_ = callback;
    }
    // No scheduling, no assistance, no measurements: the framework times the fixes itself.
    callback->gnssSetCapabilitiesCb(0);
    IGnssCallback::GnssSystemInfo info;
    info.yearOfHw = kYearOfHardware;
    info.name = "LineageOS for PCs WWAN modem GNSS";
    callback->gnssSetSystemInfoCb(info);
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::close() {
    stop();
    isSvStatusOn_ = false;
    isNmeaOn_ = false;
    std::lock_guard<std::mutex> lock(lock_);
    callback_.reset();
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::start() {
    auto callback = findCallback();
    if (!callback) return ndk::ScopedAStatus::fromServiceSpecificError(ERROR_GENERIC);
    LOG(INFO) << "GNSS start: asking pc-modemd for the engine";
    isStarted_ = true;
    stream_->setWanted(true);
    callback->gnssStatusCb(IGnssCallback::GnssStatusValue::SESSION_BEGIN);
    callback->gnssStatusCb(IGnssCallback::GnssStatusValue::ENGINE_ON);
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::stop() {
    if (!isStarted_.exchange(false)) return ndk::ScopedAStatus::ok();
    LOG(INFO) << "GNSS stop";
    stream_->setWanted(false);
    if (auto callback = findCallback()) {
        callback->gnssStatusCb(IGnssCallback::GnssStatusValue::ENGINE_OFF);
        callback->gnssStatusCb(IGnssCallback::GnssStatusValue::SESSION_END);
    }
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::startSvStatus() {
    isSvStatusOn_ = true;
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::stopSvStatus() {
    isSvStatusOn_ = false;
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::startNmea() {
    isNmeaOn_ = true;
    return ndk::ScopedAStatus::ok();
}

ndk::ScopedAStatus Gnss::stopNmea() {
    isNmeaOn_ = false;
    return ndk::ScopedAStatus::ok();
}

// The modem reports once a second whatever is asked.
ndk::ScopedAStatus Gnss::setPositionMode(const PositionModeOptions&) { return ndk::ScopedAStatus::ok(); }
ndk::ScopedAStatus Gnss::injectTime(int64_t, int64_t, int) { return ndk::ScopedAStatus::ok(); }
ndk::ScopedAStatus Gnss::injectLocation(const GnssLocation&) { return ndk::ScopedAStatus::ok(); }
ndk::ScopedAStatus Gnss::injectBestLocation(const GnssLocation&) { return ndk::ScopedAStatus::ok(); }
ndk::ScopedAStatus Gnss::deleteAidingData(GnssAidingData) { return ndk::ScopedAStatus::ok(); }

void Gnss::onLine(const std::string& line) {
    auto callback = findCallback();
    if (!callback || !isStarted_) return;
    if (line.rfind("!gps ", 0) == 0) {
        LOG(INFO) << "pc-modemd: " << line.substr(1);
        return;
    }
    if (isNmeaOn_) callback->gnssNmeaCb(findMillis(CLOCK_REALTIME), line + "\r\n");
    auto sentence = pcmodem::nmea::parseSentence(line);
    if (!sentence) return;
    pcmodem::gnss::Update update =
            tracker_.onSentence(*sentence, findMillis(CLOCK_REALTIME), findMillis(CLOCK_MONOTONIC));
    if (update.location) reportLocation(*update.location, callback);
    if (update.satellites && isSvStatusOn_) reportSatellites(*update.satellites, callback);
}

void Gnss::reportLocation(const pcmodem::gnss::LocationFix& fix, const std::shared_ptr<IGnssCallback>& callback) {
    GnssLocation location;
    location.gnssLocationFlags = GnssLocation::HAS_LAT_LONG;
    location.latitudeDegrees = fix.latitude;
    location.longitudeDegrees = fix.longitude;
    if (fix.hasAltitude) {
        location.gnssLocationFlags |= GnssLocation::HAS_ALTITUDE;
        location.altitudeMeters = fix.altitude;
    }
    if (fix.hasSpeed) {
        location.gnssLocationFlags |= GnssLocation::HAS_SPEED;
        location.speedMetersPerSec = fix.speedMetersPerSecond;
    }
    if (fix.hasBearing) {
        location.gnssLocationFlags |= GnssLocation::HAS_BEARING;
        location.bearingDegrees = fix.bearingDegrees;
    }
    if (fix.hasAccuracy) {
        location.gnssLocationFlags |= GnssLocation::HAS_HORIZONTAL_ACCURACY;
        location.horizontalAccuracyMeters = fix.accuracyMeters;
    }
    location.timestampMillis = fix.utcMillis;
    location.elapsedRealtime = findElapsedRealtime();
    callback->gnssLocationCb(location);
}

void Gnss::reportSatellites(const std::vector<pcmodem::gnss::SatelliteInfo>& satellites,
                            const std::shared_ptr<IGnssCallback>& callback) {
    std::vector<IGnssCallback::GnssSvInfo> list;
    for (const pcmodem::gnss::SatelliteInfo& satellite : satellites) {
        IGnssCallback::GnssSvInfo info;
        info.svid = satellite.svid;
        auto constellation = static_cast<GnssConstellationType>(static_cast<int>(satellite.constellation));
        SignalFacts signal = findSignalFacts(satellite.constellation);
        GnssSignalType signalType;
        signalType.constellation = constellation;
        signalType.carrierFrequencyHz = signal.carrierFrequencyHz;
        signalType.codeType = signal.codeType;
        info.signalType = signalType;
        info.elapsedRealtime = findElapsedRealtime();
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        // Older framework code reads these; signalType is what version 7 uses.
        info.constellation = constellation;
        info.carrierFrequencyHz = static_cast<int64_t>(signal.carrierFrequencyHz);
#pragma clang diagnostic pop
        info.cN0Dbhz = static_cast<float>(satellite.cn0);
        info.basebandCN0DbHz = static_cast<float>(satellite.cn0);
        info.elevationDegrees = static_cast<float>(satellite.elevation);
        info.azimuthDegrees = static_cast<float>(satellite.azimuth);
        info.svFlag = static_cast<int>(IGnssCallback::GnssSvFlags::HAS_CARRIER_FREQUENCY);
        if (satellite.isUsedInFix) info.svFlag |= static_cast<int>(IGnssCallback::GnssSvFlags::USED_IN_FIX);
        list.push_back(info);
    }
    callback->gnssSvStatusCb(list);
}

ndk::ScopedAStatus Gnss::getExtensionPsds(std::shared_ptr<IGnssPsds>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssConfiguration(std::shared_ptr<IGnssConfiguration>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssMeasurement(std::shared_ptr<IGnssMeasurementInterface>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssPowerIndication(std::shared_ptr<IGnssPowerIndication>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssBatching(std::shared_ptr<IGnssBatching>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssGeofence(std::shared_ptr<IGnssGeofence>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssNavigationMessage(std::shared_ptr<IGnssNavigationMessageInterface>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionAGnss(std::shared_ptr<IAGnss>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionAGnssRil(std::shared_ptr<IAGnssRil>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssDebug(std::shared_ptr<IGnssDebug>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssVisibilityControl(std::shared_ptr<visibility_control::IGnssVisibilityControl>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssAntennaInfo(std::shared_ptr<IGnssAntennaInfo>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionMeasurementCorrections(std::shared_ptr<measurement_corrections::IMeasurementCorrectionsInterface>*) { return unsupported(); }
ndk::ScopedAStatus Gnss::getExtensionGnssAssistanceInterface(std::shared_ptr<gnss_assistance::IGnssAssistanceInterface>*) { return unsupported(); }

}  // namespace aidl::android::hardware::gnss
