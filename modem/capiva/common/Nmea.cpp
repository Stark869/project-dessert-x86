#include "Nmea.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <ctime>
#include <map>

namespace pcmodem::nmea {

namespace {

constexpr size_t kMaxLine = 256;
constexpr double kKnotsToMetersPerSecond = 0.514444;

std::vector<std::string> splitFields(std::string_view text) {
    std::vector<std::string> fields;
    size_t start = 0;
    while (true) {
        size_t comma = text.find(',', start);
        if (comma == std::string_view::npos) {
            fields.emplace_back(text.substr(start));
            return fields;
        }
        fields.emplace_back(text.substr(start, comma - start));
        start = comma + 1;
    }
}

std::optional<double> readNumber(const std::vector<std::string>& fields, size_t index) {
    if (index >= fields.size() || fields[index].empty()) return std::nullopt;
    char* end = nullptr;
    double value = std::strtod(fields[index].c_str(), &end);
    if (end == fields[index].c_str() || std::isnan(value)) return std::nullopt;
    return value;
}

std::optional<int> readInt(const std::vector<std::string>& fields, size_t index) {
    auto value = readNumber(fields, index);
    if (!value) return std::nullopt;
    return static_cast<int>(*value);
}

// ddmm.mmmm plus N/S or E/W.
std::optional<double> readCoordinate(const std::vector<std::string>& fields, size_t valueIndex,
                                     size_t hemisphereIndex) {
    auto raw = readNumber(fields, valueIndex);
    if (!raw || hemisphereIndex >= fields.size() || fields[hemisphereIndex].empty()) {
        return std::nullopt;
    }
    double degrees = std::floor(*raw / 100.0);
    double result = degrees + (*raw - degrees * 100.0) / 60.0;
    char hemisphere = fields[hemisphereIndex][0];
    return (hemisphere == 'S' || hemisphere == 'W') ? -result : result;
}

int64_t readUtcMillis(const std::string& time, const std::string& date) {
    if (time.size() < 6 || date.size() != 6) return 0;
    auto two = [](const std::string& text, size_t at) {
        return (text[at] - '0') * 10 + (text[at + 1] - '0');
    };
    std::tm parts{};
    parts.tm_hour = two(time, 0);
    parts.tm_min = two(time, 2);
    parts.tm_sec = two(time, 4);
    parts.tm_mday = two(date, 0);
    parts.tm_mon = two(date, 2) - 1;
    int year = two(date, 4);
    parts.tm_year = year < 80 ? 100 + year : year;
    int64_t millis = static_cast<int64_t>(timegm(&parts)) * 1000;
    if (time.size() > 7 && time[6] == '.') {
        millis += static_cast<int64_t>(std::strtod(time.c_str() + 6, nullptr) * 1000.0);
    }
    return millis;
}

int hexValue(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

}  // namespace

uint8_t checksumOf(std::string_view body) {
    uint8_t sum = 0;
    for (char c : body) sum ^= static_cast<uint8_t>(c);
    return sum;
}

std::optional<Sentence> parseSentence(std::string_view line) {
    while (!line.empty() && (line.back() == '\r' || line.back() == '\n' || line.back() == ' ')) {
        line.remove_suffix(1);
    }
    if (line.size() < 9 || line.front() != '$') return std::nullopt;
    size_t star = line.rfind('*');
    if (star == std::string_view::npos || star + 3 != line.size()) return std::nullopt;
    int high = hexValue(line[star + 1]);
    int low = hexValue(line[star + 2]);
    if (high < 0 || low < 0) return std::nullopt;
    std::string_view body = line.substr(1, star - 1);
    if (checksumOf(body) != static_cast<uint8_t>(high * 16 + low)) return std::nullopt;

    std::vector<std::string> parts = splitFields(body);
    const std::string& id = parts.front();
    if (id.size() < 5 || id[0] == 'P') return std::nullopt;  // proprietary sentences are not read
    Sentence sentence;
    sentence.talker = id.substr(0, id.size() - 3);
    sentence.type = id.substr(id.size() - 3);
    sentence.fields.assign(parts.begin() + 1, parts.end());
    return sentence;
}

bool isNmeaLine(std::string_view line) {
    if (parseSentence(line)) return true;
    // Proprietary sentences ($PQXFI, $PSTIS) still show that the engine talks.
    if (line.size() < 9 || line.front() != '$') return false;
    size_t star = line.rfind('*');
    if (star == std::string_view::npos || star < 2) return false;
    int high = star + 1 < line.size() ? hexValue(line[star + 1]) : -1;
    int low = star + 2 < line.size() ? hexValue(line[star + 2]) : -1;
    if (high < 0 || low < 0) return false;
    return checksumOf(line.substr(1, star - 1)) == static_cast<uint8_t>(high * 16 + low);
}

std::optional<Gga> parseGga(const Sentence& s) {
    if (s.type != "GGA" || s.fields.size() < 9) return std::nullopt;
    Gga gga;
    gga.quality = readInt(s.fields, 5).value_or(0);
    auto latitude = readCoordinate(s.fields, 1, 2);
    auto longitude = readCoordinate(s.fields, 3, 4);
    gga.hasFix = gga.quality > 0 && latitude && longitude;
    gga.latitude = latitude.value_or(0);
    gga.longitude = longitude.value_or(0);
    gga.satellites = readInt(s.fields, 6).value_or(0);
    gga.hdop = readNumber(s.fields, 7).value_or(0);
    gga.altitude = readNumber(s.fields, 8).value_or(0);
    return gga;
}

std::optional<Rmc> parseRmc(const Sentence& s) {
    if (s.type != "RMC" || s.fields.size() < 9) return std::nullopt;
    Rmc rmc;
    auto latitude = readCoordinate(s.fields, 2, 3);
    auto longitude = readCoordinate(s.fields, 4, 5);
    rmc.isValid = s.fields[1] == "A" && latitude && longitude;
    rmc.latitude = latitude.value_or(0);
    rmc.longitude = longitude.value_or(0);
    rmc.speedMetersPerSecond = readNumber(s.fields, 6).value_or(0) * kKnotsToMetersPerSecond;
    auto course = readNumber(s.fields, 7);
    rmc.hasCourse = course.has_value();
    rmc.courseDegrees = course.value_or(0);
    rmc.utcMillis = readUtcMillis(s.fields[0], s.fields[8]);
    return rmc;
}

std::optional<Gsv> parseGsv(const Sentence& s) {
    if (s.type != "GSV" || s.fields.size() < 3) return std::nullopt;
    Gsv gsv;
    gsv.talker = s.talker;
    gsv.totalMessages = readInt(s.fields, 0).value_or(0);
    gsv.messageNumber = readInt(s.fields, 1).value_or(0);
    gsv.satellitesInView = readInt(s.fields, 2).value_or(0);
    // Blocks of PRN, elevation, azimuth and SNR; NMEA 4.10 adds one signal id after the last block.
    for (size_t at = 3; at + 3 < s.fields.size(); at += 4) {
        auto prn = readInt(s.fields, at);
        if (!prn) continue;
        Satellite sat;
        sat.constellation = findConstellation(s.talker, *prn);
        sat.svid = findSvid(sat.constellation, *prn);
        sat.elevation = readNumber(s.fields, at + 1).value_or(0);
        sat.azimuth = readNumber(s.fields, at + 2).value_or(0);
        sat.cn0 = readNumber(s.fields, at + 3).value_or(0);
        gsv.satellites.push_back(sat);
    }
    return gsv;
}

std::optional<Gsa> parseGsa(const Sentence& s) {
    if (s.type != "GSA" || s.fields.size() < 17) return std::nullopt;
    Gsa gsa;
    gsa.talker = s.talker;
    for (size_t at = 2; at < 14; ++at) {
        auto prn = readInt(s.fields, at);
        if (prn && *prn > 0) gsa.prns.push_back(*prn);
    }
    gsa.systemId = s.fields.size() > 17 ? readInt(s.fields, 17).value_or(0) : 0;
    return gsa;
}

Constellation findConstellation(const std::string& talker, int prn, int systemId) {
    static const std::map<int, Constellation> kSystemIds = {
            {1, Constellation::Gps},     {2, Constellation::Glonass}, {3, Constellation::Galileo},
            {4, Constellation::Beidou},  {5, Constellation::Qzss},
    };
    static const std::map<std::string, Constellation> kTalkers = {
            {"GP", Constellation::Gps},     {"GL", Constellation::Glonass},
            {"GA", Constellation::Galileo}, {"GB", Constellation::Beidou},
            {"BD", Constellation::Beidou},  {"GQ", Constellation::Qzss},
            {"QZ", Constellation::Qzss},    {"GI", Constellation::Irnss},
    };
    if (auto system = kSystemIds.find(systemId); system != kSystemIds.end()) return system->second;
    if (auto known = kTalkers.find(talker); known != kTalkers.end()) {
        // GPS talkers also number SBAS (33-64 as 87-118, or 120-158) and QZSS (193-202).
        bool isSbas = known->second == Constellation::Gps && ((prn >= 33 && prn <= 64) || (prn >= 120 && prn <= 158));
        bool isQzss = known->second == Constellation::Gps && prn >= 193 && prn <= 202;
        return isSbas ? Constellation::Sbas : isQzss ? Constellation::Qzss : known->second;
    }
    // GN and anything else: the PRN's range decides.
    if (prn >= 1 && prn <= 32) return Constellation::Gps;
    if (prn >= 33 && prn <= 64) return Constellation::Sbas;
    if (prn >= 65 && prn <= 96) return Constellation::Glonass;
    if (prn >= 120 && prn <= 158) return Constellation::Sbas;
    if (prn >= 193 && prn <= 202) return Constellation::Qzss;
    return Constellation::Unknown;
}

int findSvid(Constellation constellation, int prn) {
    switch (constellation) {
        case Constellation::Sbas:
            return prn >= 33 && prn <= 64 ? prn + 87 : prn;
        case Constellation::Glonass:
            return prn >= 65 && prn <= 96 ? prn - 64 : prn;
        default:
            return prn;
    }
}

std::vector<std::string> LineSplitter::feed(const char* data, size_t size) {
    std::vector<std::string> lines;
    for (size_t i = 0; i < size; ++i) {
        char c = data[i];
        if (c != '\r' && c != '\n') {
            bool isText = c >= 0x20 && c < 0x7f;
            if (isText && pending_.size() < kMaxLine) {
                pending_.push_back(c);
            } else if (!isText) {
                pending_.clear();
            }
            continue;
        }
        if (!pending_.empty()) lines.push_back(std::move(pending_));
        pending_.clear();
    }
    return lines;
}

}  // namespace pcmodem::nmea
