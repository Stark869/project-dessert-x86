#include "Qmi.h"

#include <cstdio>

namespace pcmodem::qmi {

namespace {

constexpr uint8_t kMarker = 0x01;
constexpr uint8_t kFlagResponse = 0x02;    // service messages
constexpr uint8_t kFlagIndication = 0x04;  // service messages
constexpr uint8_t kCtlFlagResponse = 0x01;
constexpr uint8_t kCtlFlagIndication = 0x02;
constexpr uint8_t kTlvResult = 0x02;
constexpr uint8_t kTlvSession = 0x01;
constexpr uint8_t kLocSession = 1;
constexpr uint32_t kFixPeriodic = 1;
constexpr uint32_t kReportsDisabled = 2;
constexpr uint32_t kMinIntervalMs = 1000;

void put16(Bytes& out, uint16_t value) {
    out.push_back(static_cast<uint8_t>(value));
    out.push_back(static_cast<uint8_t>(value >> 8));
}

void put32(Bytes& out, uint32_t value) {
    put16(out, static_cast<uint16_t>(value));
    put16(out, static_cast<uint16_t>(value >> 16));
}

uint16_t get16(const Bytes& data, size_t at) { return data[at] | (data[at + 1] << 8); }

Tlv byteTlv(uint8_t type, uint8_t value) { return {type, {value}}; }

Tlv wordTlv(uint8_t type, uint32_t value) {
    Tlv tlv{type, {}};
    put32(tlv.value, value);
    return tlv;
}

Tlv longTlv(uint8_t type, uint64_t value) {
    Tlv tlv{type, {}};
    put32(tlv.value, static_cast<uint32_t>(value));
    put32(tlv.value, static_cast<uint32_t>(value >> 32));
    return tlv;
}

}  // namespace

Bytes buildRequest(uint8_t service, uint8_t client, uint16_t transaction, uint16_t message,
                   const std::vector<Tlv>& tlvs) {
    Bytes body;
    for (const Tlv& tlv : tlvs) {
        body.push_back(tlv.type);
        put16(body, static_cast<uint16_t>(tlv.value.size()));
        body.insert(body.end(), tlv.value.begin(), tlv.value.end());
    }
    bool isCtl = service == kServiceCtl;
    Bytes service_header;
    service_header.push_back(0);  // request
    if (isCtl) service_header.push_back(static_cast<uint8_t>(transaction));
    else put16(service_header, transaction);
    put16(service_header, message);
    put16(service_header, static_cast<uint16_t>(body.size()));

    Bytes frame;
    frame.push_back(kMarker);
    // The QMUX length counts everything after the marker: itself (2), flags, service, client (3).
    put16(frame, static_cast<uint16_t>(2 + 3 + service_header.size() + body.size()));
    frame.push_back(0);  // sent by the control point
    frame.push_back(service);
    frame.push_back(client);
    frame.insert(frame.end(), service_header.begin(), service_header.end());
    frame.insert(frame.end(), body.begin(), body.end());
    return frame;
}

std::optional<Frame> parseFrame(const Bytes& data) {
    constexpr size_t kQmuxEnd = 1 + 2 + 1 + 1 + 1;
    if (data.size() < kQmuxEnd + 5 || data[0] != kMarker) return std::nullopt;
    if (get16(data, 1) + 1u > data.size()) return std::nullopt;
    Frame frame;
    frame.service = data[4];
    frame.client = data[5];
    bool isCtl = frame.service == kServiceCtl;
    size_t at = kQmuxEnd;
    uint8_t flags = data[at++];
    if (isCtl) {
        frame.transaction = data[at++];
        frame.isResponse = flags & kCtlFlagResponse;
        frame.isIndication = flags & kCtlFlagIndication;
    } else {
        if (data.size() < at + 2) return std::nullopt;
        frame.transaction = get16(data, at);
        at += 2;
        frame.isResponse = flags & kFlagResponse;
        frame.isIndication = flags & kFlagIndication;
    }
    if (data.size() < at + 4) return std::nullopt;
    frame.message = get16(data, at);
    size_t tlvLength = get16(data, at + 2);
    at += 4;
    size_t end = at + tlvLength;
    if (end > data.size()) return std::nullopt;
    while (at + 3 <= end) {
        uint8_t type = data[at];
        size_t length = get16(data, at + 1);
        at += 3;
        if (at + length > end) return std::nullopt;
        frame.tlvs[type] = Bytes(data.begin() + at, data.begin() + at + length);
        at += length;
    }
    return frame;
}

std::optional<uint16_t> findResultError(const Frame& frame) {
    auto result = frame.tlvs.find(kTlvResult);
    if (result == frame.tlvs.end() || result->second.size() < 4) return std::nullopt;
    return get16(result->second, 0) == 0 ? 0 : get16(result->second, 2);
}

std::string describeError(uint16_t error) {
    switch (error) {
        case 0: return "none";
        case 1: return "malformed message";
        case 2: return "no memory";
        case 3: return "internal";
        case 4: return "aborted";
        case 5: return "client ids exhausted";
        case 6: return "unabortable transaction";
        case 7: return "invalid client id";
        case 8: return "no thresholds";
        case 9: return "invalid handle";
        case 10: return "invalid profile";
        case 11: return "invalid pin id";
        case 12: return "incorrect pin";
        case 13: return "no network found";
        case 14: return "call failed";
        case 15: return "out of call";
        case 16: return "not provisioned";
        case 17: return "missing argument";
        case 19: return "argument too long";
        case 22: return "invalid transaction id";
        case 23: return "device in use";
        case 24: return "network unsupported";
        case 25: return "device unsupported";
        case 26: return "no effect";
        case 27: return "no free profile";
        case 28: return "invalid pdp type";
        case 29: return "invalid technology preference";
        case 30: return "invalid profile type";
        case 31: return "invalid service type";
        case 32: return "invalid register action";
        case 33: return "invalid ps attach action";
        case 34: return "authentication failed";
        case 35: return "pin blocked";
        case 36: return "pin always blocked";
        case 37: return "uim uninitialized";
        case 38: return "maximum qos requests in use";
        case 39: return "incorrect flow filter";
        case 40: return "network qos unaware";
        case 41: return "invalid qos id";
        case 46: return "invalid operation";
        case 47: return "invalid error";
        case 48: return "extended internal";
        case 62: return "not supported";
        default: break;
    }
    char text[24];
    std::snprintf(text, sizeof text, "error %u", error);
    return text;
}

Bytes buildAllocateClient(uint8_t transaction, uint8_t service) {
    return buildRequest(kServiceCtl, 0, transaction, kCtlAllocateCid, {byteTlv(0x01, service)});
}

std::optional<uint8_t> parseAllocatedClient(const Frame& frame, uint8_t service) {
    auto info = frame.tlvs.find(0x01);
    if (frame.service != kServiceCtl || frame.message != kCtlAllocateCid || !frame.isResponse ||
        info == frame.tlvs.end() || info->second.size() < 2 || info->second[0] != service) {
        return std::nullopt;
    }
    return info->second[1];
}

Bytes buildLocSetOperationMode(uint8_t client, uint16_t transaction) {
    return buildRequest(kServiceLoc, client, transaction, kLocSetOperationMode,
                        {wordTlv(0x01, kLocOperationStandalone)});
}

Bytes buildLocSetNmeaTypes(uint8_t client, uint16_t transaction) {
    return buildRequest(kServiceLoc, client, transaction, kLocSetNmeaTypes,
                        {wordTlv(0x01, kLocNmeaAll)});
}

Bytes buildLocRegisterNmea(uint8_t client, uint16_t transaction) {
    return buildRequest(kServiceLoc, client, transaction, kLocRegisterEvents,
                        {longTlv(0x01, kLocEventNmea)});
}

Bytes buildLocStart(uint8_t client, uint16_t transaction) {
    return buildRequest(kServiceLoc, client, transaction, kLocStart,
                        {byteTlv(kTlvSession, kLocSession), wordTlv(0x10, kFixPeriodic),
                         wordTlv(0x12, kReportsDisabled), wordTlv(0x13, kMinIntervalMs)});
}

Bytes buildLocStop(uint8_t client, uint16_t transaction) {
    return buildRequest(kServiceLoc, client, transaction, kLocStop,
                        {byteTlv(kTlvSession, kLocSession)});
}

std::optional<std::string> parseLocNmea(const Frame& frame) {
    auto text = frame.tlvs.find(0x01);
    if (frame.service != kServiceLoc || frame.message != kLocNmeaIndication || !frame.isIndication ||
        text == frame.tlvs.end()) {
        return std::nullopt;
    }
    std::string nmea(text->second.begin(), text->second.end());
    while (!nmea.empty() && nmea.back() == '\0') nmea.pop_back();
    return nmea;
}

}  // namespace pcmodem::qmi
