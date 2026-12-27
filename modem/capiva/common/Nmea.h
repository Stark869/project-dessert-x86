// NMEA 0183 sentences from a modem's GNSS engine: splitting a byte stream into lines, checking the
// checksum and reading GGA, RMC, GSA and GSV. Plain C++ with no Android headers, shared by the daemon
// (which only needs to know that sentences arrive) and the GNSS HAL (which turns them into locations).
#pragma once

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace pcmodem::nmea {

// Values match android.hardware.gnss.GnssConstellationType.
enum class Constellation : int {
    Unknown = 0,
    Gps = 1,
    Sbas = 2,
    Glonass = 3,
    Qzss = 4,
    Beidou = 5,
    Galileo = 6,
    Irnss = 7,
};

struct Sentence {
    std::string talker;  // "GP", "GL", "GN", ...
    std::string type;    // "GGA", "RMC", ...
    std::vector<std::string> fields;  // after the sentence id, before the checksum
};

struct Gga {
    bool hasFix = false;
    double latitude = 0;
    double longitude = 0;
    double altitude = 0;
    double hdop = 0;
    int quality = 0;
    int satellites = 0;
};

struct Rmc {
    bool isValid = false;
    double latitude = 0;
    double longitude = 0;
    double speedMetersPerSecond = 0;
    bool hasCourse = false;
    double courseDegrees = 0;
    int64_t utcMillis = 0;  // 0 when the sentence has no date
};

struct Satellite {
    Constellation constellation = Constellation::Unknown;
    int svid = 0;
    double elevation = 0;
    double azimuth = 0;
    double cn0 = 0;  // 0 when the satellite is not tracked
};

struct Gsv {
    std::string talker;
    int totalMessages = 0;
    int messageNumber = 0;
    int satellitesInView = 0;
    std::vector<Satellite> satellites;
};

struct Gsa {
    std::string talker;
    int systemId = 0;  // NMEA 4.11 GNSS system id, 0 when absent
    std::vector<int> prns;
};

uint8_t checksumOf(std::string_view body);

// "$GPGGA,...*5A": the checksum is required and must match.
std::optional<Sentence> parseSentence(std::string_view line);
bool isNmeaLine(std::string_view line);

std::optional<Gga> parseGga(const Sentence& sentence);
std::optional<Rmc> parseRmc(const Sentence& sentence);
std::optional<Gsv> parseGsv(const Sentence& sentence);
std::optional<Gsa> parseGsa(const Sentence& sentence);

// The talker (and, for GN sentences, the PRN's range) tell which constellation a satellite belongs to;
// svid is the number Android uses for that constellation.
Constellation findConstellation(const std::string& talker, int prn, int systemId = 0);
int findSvid(Constellation constellation, int prn);

// Cuts a byte stream into lines, whatever the terminator, and drops what is not text.
class LineSplitter {
public:
    std::vector<std::string> feed(const char* data, size_t size);

private:
    std::string pending_;
};

}  // namespace pcmodem::nmea
