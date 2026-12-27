// QMI (Qualcomm MSM Interface) messages as QMUX frames, for the one thing the modem daemon asks of
// them: starting the modem's GNSS engine through the LOC service and reading its NMEA. The frames travel
// inside MBIM's QMI service (Mbim.h). Plain C++ with no Android headers; our own code from the
// published message layouts.
#pragma once

#include <cstdint>
#include <map>
#include <optional>
#include <string>
#include <vector>

namespace pcmodem::qmi {

using Bytes = std::vector<uint8_t>;

constexpr uint8_t kServiceCtl = 0x00;
constexpr uint8_t kServiceLoc = 0x10;

constexpr uint16_t kCtlAllocateCid = 0x0022;
constexpr uint16_t kLocRegisterEvents = 0x0021;
constexpr uint16_t kLocStart = 0x0022;
constexpr uint16_t kLocStop = 0x0023;
constexpr uint16_t kLocNmeaIndication = 0x0026;
constexpr uint16_t kLocSetNmeaTypes = 0x003e;
constexpr uint16_t kLocSetOperationMode = 0x004a;

constexpr uint64_t kLocEventNmea = 1ull << 2;
constexpr uint32_t kLocNmeaAll = 0x7ffdffff;
constexpr uint32_t kLocOperationStandalone = 4;

struct Tlv {
    uint8_t type = 0;
    Bytes value;
};

struct Frame {
    uint8_t service = 0;
    uint8_t client = 0;
    bool isResponse = false;
    bool isIndication = false;
    uint16_t transaction = 0;
    uint16_t message = 0;
    std::map<uint8_t, Bytes> tlvs;
};

Bytes buildRequest(uint8_t service, uint8_t client, uint16_t transaction, uint16_t message,
                   const std::vector<Tlv>& tlvs);
std::optional<Frame> parseFrame(const Bytes& data);

// 0 when the response's result TLV says success; the error code otherwise; nullopt without a result.
std::optional<uint16_t> findResultError(const Frame& frame);
std::string describeError(uint16_t error);

Bytes buildAllocateClient(uint8_t transaction, uint8_t service);
// The client id of an allocate response, nullopt when it is not one for that service.
std::optional<uint8_t> parseAllocatedClient(const Frame& frame, uint8_t service);

Bytes buildLocSetOperationMode(uint8_t client, uint16_t transaction);
Bytes buildLocSetNmeaTypes(uint8_t client, uint16_t transaction);
Bytes buildLocRegisterNmea(uint8_t client, uint16_t transaction);
Bytes buildLocStart(uint8_t client, uint16_t transaction);
Bytes buildLocStop(uint8_t client, uint16_t transaction);
std::optional<std::string> parseLocNmea(const Frame& frame);

}  // namespace pcmodem::qmi
