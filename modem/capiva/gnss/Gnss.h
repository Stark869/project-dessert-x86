// android.hardware.gnss for a PC whose GNSS engine sits in a WWAN modem: start and stop go to pc-modemd,
// the NMEA it forwards becomes locations (RMC, GGA), satellite status (GSV, GSA) and NMEA callbacks.
// Everything else (assistance, measurements, batching...) reports unsupported.
#pragma once

#include <aidl/android/hardware/gnss/BnGnss.h>

#include <atomic>
#include <memory>
#include <mutex>

#include "FixTracker.h"
#include "NmeaStream.h"

namespace aidl::android::hardware::gnss {

class Gnss : public BnGnss {
public:
    explicit Gnss(const std::string& socketPath);

    ndk::ScopedAStatus setCallback(const std::shared_ptr<IGnssCallback>& callback) override;
    ndk::ScopedAStatus close() override;
    ndk::ScopedAStatus start() override;
    ndk::ScopedAStatus stop() override;
    ndk::ScopedAStatus startSvStatus() override;
    ndk::ScopedAStatus stopSvStatus() override;
    ndk::ScopedAStatus startNmea() override;
    ndk::ScopedAStatus stopNmea() override;
    ndk::ScopedAStatus setPositionMode(const PositionModeOptions& options) override;
    ndk::ScopedAStatus injectTime(int64_t timeMs, int64_t timeReferenceMs, int uncertaintyMs) override;
    ndk::ScopedAStatus injectLocation(const GnssLocation& location) override;
    ndk::ScopedAStatus injectBestLocation(const GnssLocation& location) override;
    ndk::ScopedAStatus deleteAidingData(GnssAidingData aidingDataFlags) override;

    ndk::ScopedAStatus getExtensionPsds(std::shared_ptr<IGnssPsds>* extension) override;
    ndk::ScopedAStatus getExtensionGnssConfiguration(std::shared_ptr<IGnssConfiguration>* extension) override;
    ndk::ScopedAStatus getExtensionGnssMeasurement(std::shared_ptr<IGnssMeasurementInterface>* extension) override;
    ndk::ScopedAStatus getExtensionGnssPowerIndication(std::shared_ptr<IGnssPowerIndication>* extension) override;
    ndk::ScopedAStatus getExtensionGnssBatching(std::shared_ptr<IGnssBatching>* extension) override;
    ndk::ScopedAStatus getExtensionGnssGeofence(std::shared_ptr<IGnssGeofence>* extension) override;
    ndk::ScopedAStatus getExtensionGnssNavigationMessage(
            std::shared_ptr<IGnssNavigationMessageInterface>* extension) override;
    ndk::ScopedAStatus getExtensionAGnss(std::shared_ptr<IAGnss>* extension) override;
    ndk::ScopedAStatus getExtensionAGnssRil(std::shared_ptr<IAGnssRil>* extension) override;
    ndk::ScopedAStatus getExtensionGnssDebug(std::shared_ptr<IGnssDebug>* extension) override;
    ndk::ScopedAStatus getExtensionGnssVisibilityControl(
            std::shared_ptr<visibility_control::IGnssVisibilityControl>* extension) override;
    ndk::ScopedAStatus getExtensionGnssAntennaInfo(std::shared_ptr<IGnssAntennaInfo>* extension) override;
    ndk::ScopedAStatus getExtensionMeasurementCorrections(
            std::shared_ptr<measurement_corrections::IMeasurementCorrectionsInterface>* extension) override;
    ndk::ScopedAStatus getExtensionGnssAssistanceInterface(
            std::shared_ptr<gnss_assistance::IGnssAssistanceInterface>* extension) override;

private:
    void onLine(const std::string& line);
    void reportLocation(const pcmodem::gnss::LocationFix& fix, const std::shared_ptr<IGnssCallback>& callback);
    void reportSatellites(const std::vector<pcmodem::gnss::SatelliteInfo>& satellites,
                          const std::shared_ptr<IGnssCallback>& callback);
    std::shared_ptr<IGnssCallback> findCallback();

    std::mutex lock_;
    std::shared_ptr<IGnssCallback> callback_;
    pcmodem::gnss::FixTracker tracker_;
    std::atomic<bool> isStarted_{false};
    std::atomic<bool> isSvStatusOn_{false};
    std::atomic<bool> isNmeaOn_{false};
    // Last: its thread calls onLine, so everything above must exist first.
    std::unique_ptr<pcmodem::gnss::NmeaStream> stream_;
};

}  // namespace aidl::android::hardware::gnss
