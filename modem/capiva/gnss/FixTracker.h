// From NMEA sentences to what a GNSS HAL reports: a location from RMC and GGA, a satellite list from
// GSV and GSA. Plain C++ with no Android headers (the HAL turns the results into AIDL types).
#pragma once

#include <cstdint>
#include <map>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

#include "Nmea.h"

namespace pcmodem::gnss {

struct LocationFix {
    double latitude = 0;
    double longitude = 0;
    bool hasAltitude = false;
    double altitude = 0;
    bool hasSpeed = false;
    double speedMetersPerSecond = 0;
    bool hasBearing = false;
    double bearingDegrees = 0;
    bool hasAccuracy = false;
    double accuracyMeters = 0;
    int64_t utcMillis = 0;
};

struct SatelliteInfo {
    nmea::Constellation constellation = nmea::Constellation::Unknown;
    int svid = 0;
    double cn0 = 0;
    double elevation = 0;
    double azimuth = 0;
    bool isUsedInFix = false;
};

struct Update {
    std::optional<LocationFix> location;
    std::optional<std::vector<SatelliteInfo>> satellites;
};

class FixTracker {
public:
    // Times in milliseconds: utcNow is the wall clock, monotonic only ever grows.
    Update onSentence(const nmea::Sentence& sentence, int64_t utcNowMillis, int64_t monotonicMillis);

private:
    struct SatelliteKey {
        nmea::Constellation constellation;
        int svid;
        bool operator<(const SatelliteKey& other) const {
            return std::pair(static_cast<int>(constellation), svid) <
                   std::pair(static_cast<int>(other.constellation), other.svid);
        }
    };
    struct Seen {
        SatelliteInfo info;
        int64_t atMillis = 0;
    };

    std::optional<LocationFix> onGga(const nmea::Gga& gga, int64_t utcNow, int64_t monotonic);
    std::optional<LocationFix> onRmc(const nmea::Rmc& rmc, int64_t utcNow, int64_t monotonic);
    void onGsa(const nmea::Gsa& gsa, int64_t monotonic);
    std::optional<std::vector<SatelliteInfo>> onGsv(const nmea::Gsv& gsv, int64_t monotonic);

    std::optional<nmea::Gga> lastGga_;
    int64_t lastGgaAt_ = -1000000;
    int64_t lastRmcAt_ = -1000000;
    std::set<SatelliteKey> used_;
    std::map<std::string, std::vector<SatelliteInfo>> building_;
    std::map<SatelliteKey, Seen> seen_;
    int64_t lastSatelliteReportAt_ = -1000000;
};

}  // namespace pcmodem::gnss
