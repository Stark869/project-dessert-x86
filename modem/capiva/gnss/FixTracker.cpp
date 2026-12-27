#include "FixTracker.h"

#include <algorithm>

namespace pcmodem::gnss {

namespace {

constexpr int64_t kFreshMillis = 3000;
constexpr int64_t kSatelliteMaxAgeMillis = 10000;
constexpr int64_t kSatelliteReportMillis = 900;
constexpr double kMetersPerHdop = 5.0;  // a typical user range error, for lack of a better figure

}  // namespace

Update FixTracker::onSentence(const nmea::Sentence& sentence, int64_t utcNow, int64_t monotonic) {
    Update update;
    if (auto gga = nmea::parseGga(sentence)) update.location = onGga(*gga, utcNow, monotonic);
    else if (auto rmc = nmea::parseRmc(sentence)) update.location = onRmc(*rmc, utcNow, monotonic);
    else if (auto gsa = nmea::parseGsa(sentence)) onGsa(*gsa, monotonic);
    else if (auto gsv = nmea::parseGsv(sentence)) update.satellites = onGsv(*gsv, monotonic);
    return update;
}

std::optional<LocationFix> FixTracker::onGga(const nmea::Gga& gga, int64_t utcNow, int64_t monotonic) {
    lastGga_ = gga;
    lastGgaAt_ = monotonic;
    // A receiver that also sends RMC is reported through it, which has the speed and the date.
    bool isRmcFresh = monotonic - lastRmcAt_ < kFreshMillis;
    if (!gga.hasFix || isRmcFresh) return std::nullopt;
    LocationFix fix;
    fix.latitude = gga.latitude;
    fix.longitude = gga.longitude;
    fix.hasAltitude = true;
    fix.altitude = gga.altitude;
    fix.hasAccuracy = gga.hdop > 0;
    fix.accuracyMeters = std::max(1.0, gga.hdop * kMetersPerHdop);
    fix.utcMillis = utcNow;
    return fix;
}

std::optional<LocationFix> FixTracker::onRmc(const nmea::Rmc& rmc, int64_t utcNow, int64_t monotonic) {
    if (!rmc.isValid) return std::nullopt;
    lastRmcAt_ = monotonic;
    LocationFix fix;
    fix.latitude = rmc.latitude;
    fix.longitude = rmc.longitude;
    fix.hasSpeed = true;
    fix.speedMetersPerSecond = rmc.speedMetersPerSecond;
    fix.hasBearing = rmc.hasCourse;
    fix.bearingDegrees = rmc.courseDegrees;
    fix.utcMillis = rmc.utcMillis ? rmc.utcMillis : utcNow;
    bool isGgaFresh = lastGga_ && lastGga_->hasFix && monotonic - lastGgaAt_ < kFreshMillis;
    if (isGgaFresh) {
        fix.hasAltitude = true;
        fix.altitude = lastGga_->altitude;
        fix.hasAccuracy = lastGga_->hdop > 0;
        fix.accuracyMeters = std::max(1.0, lastGga_->hdop * kMetersPerHdop);
    }
    return fix;
}

void FixTracker::onGsa(const nmea::Gsa& gsa, int64_t) {
    // One GSA per constellation (or per system id in GN sentences): the used set is replaced for that one.
    nmea::Constellation constellation = gsa.prns.empty() ? nmea::Constellation::Unknown
                                                          : nmea::findConstellation(gsa.talker, gsa.prns.front(), gsa.systemId);
    for (auto it = used_.begin(); it != used_.end();) {
        it = it->constellation == constellation ? used_.erase(it) : std::next(it);
    }
    for (int prn : gsa.prns) {
        nmea::Constellation each = nmea::findConstellation(gsa.talker, prn, gsa.systemId);
        used_.insert({each, nmea::findSvid(each, prn)});
    }
}

std::optional<std::vector<SatelliteInfo>> FixTracker::onGsv(const nmea::Gsv& gsv, int64_t monotonic) {
    std::vector<SatelliteInfo>& group = building_[gsv.talker];
    if (gsv.messageNumber <= 1) group.clear();
    for (const nmea::Satellite& sat : gsv.satellites) {
        if (sat.constellation == nmea::Constellation::Unknown || sat.svid <= 0) continue;
        SatelliteInfo info;
        info.constellation = sat.constellation;
        info.svid = sat.svid;
        info.cn0 = sat.cn0;
        info.elevation = sat.elevation;
        info.azimuth = sat.azimuth;
        group.push_back(info);
    }
    if (gsv.messageNumber < gsv.totalMessages) return std::nullopt;

    for (const SatelliteInfo& info : group) {
        Seen& entry = seen_[{info.constellation, info.svid}];
        // The same satellite on two signals (NMEA 4.10): keep the stronger one.
        bool isFresh = entry.atMillis == monotonic;
        if (!isFresh || info.cn0 > entry.info.cn0) entry.info = info;
        entry.atMillis = monotonic;
    }
    group.clear();
    if (monotonic - lastSatelliteReportAt_ < kSatelliteReportMillis) return std::nullopt;
    lastSatelliteReportAt_ = monotonic;

    std::vector<SatelliteInfo> all;
    for (auto it = seen_.begin(); it != seen_.end();) {
        if (monotonic - it->second.atMillis > kSatelliteMaxAgeMillis) {
            it = seen_.erase(it);
            continue;
        }
        SatelliteInfo info = it->second.info;
        info.isUsedInFix = used_.count({info.constellation, info.svid}) > 0;
        all.push_back(info);
        ++it;
    }
    return all;
}

}  // namespace pcmodem::gnss
