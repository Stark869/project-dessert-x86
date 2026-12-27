// MBIM 1.0 (USB Mobile Broadband Interface Model): the control messages that open the device, read its
// state, attach it to the network and start an IP session, as byte buffers. Plain C++ with no Android
// headers. Our own code from the MBIM 1.0 specification; no libmbim.
#pragma once

#include <array>
#include <cstdint>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace pcmodem::mbim {

using Bytes = std::vector<uint8_t>;
using Uuid = std::array<uint8_t, 16>;

extern const Uuid kServiceBasicConnect;
extern const Uuid kServiceQmi;           // Qualcomm's QMI tunnelled over MBIM
extern const Uuid kContextInternet;

enum MessageType : uint32_t {
    kOpen = 0x00000001,
    kClose = 0x00000002,
    kCommand = 0x00000003,
    kHostError = 0x00000004,
    kOpenDone = 0x80000001,
    kCloseDone = 0x80000002,
    kCommandDone = 0x80000003,
    kFunctionError = 0x80000004,
    kIndicateStatus = 0x80000007,
};

enum BasicConnectCid : uint32_t {
    kCidDeviceCaps = 1,
    kCidSubscriberReadyStatus = 2,
    kCidRadioState = 3,
    kCidRegisterState = 9,
    kCidPacketService = 10,
    kCidSignalState = 11,
    kCidConnect = 12,
    kCidProvisionedContexts = 13,
    kCidIpConfiguration = 15,
    kCidDeviceServiceSubscribeList = 19,
};

constexpr uint32_t kCidQmiMsg = 1;
constexpr uint32_t kStatusSuccess = 0;

enum SubscriberReadyState : uint32_t {
    kSimNotInitialized = 0,
    kSimInitialized = 1,
    kSimNotInserted = 2,
    kSimBad = 3,
    kSimFailure = 4,
    kSimNotActivated = 5,
    kSimDeviceLocked = 6,
};

enum RegisterStateValue : uint32_t {
    kRegUnknown = 0,
    kRegDeregistered = 1,
    kRegSearching = 2,
    kRegHome = 3,
    kRegRoaming = 4,
    kRegPartner = 5,
    kRegDenied = 6,
};

enum PacketServiceState : uint32_t {
    kPacketUnknown = 0,
    kPacketAttaching = 1,
    kPacketAttached = 2,
    kPacketDetaching = 3,
    kPacketDetached = 4,
};

enum ActivationState : uint32_t {
    kActivationUnknown = 0,
    kActivated = 1,
    kActivating = 2,
    kDeactivated = 3,
    kDeactivating = 4,
};

enum AuthProtocol : uint32_t { kAuthNone = 0, kAuthPap = 1, kAuthChap = 2, kAuthMsChapV2 = 3 };
enum IpType : uint32_t { kIpDefault = 0, kIpV4 = 1, kIpV6 = 2, kIpV4V6 = 3, kIpV4AndV6 = 4 };

struct Header {
    uint32_t type = 0;
    uint32_t length = 0;
    uint32_t transaction = 0;
};

struct CommandDone {
    Uuid service{};
    uint32_t cid = 0;
    uint32_t status = 0;
    Bytes info;
};

struct Indication {
    Uuid service{};
    uint32_t cid = 0;
    Bytes info;
};

std::string describeUuid(const Uuid& uuid);
std::string describeStatus(uint32_t status);

Bytes buildOpen(uint32_t transaction, uint32_t maxControlTransfer);
Bytes buildClose(uint32_t transaction);
Bytes buildCommand(uint32_t transaction, const Uuid& service, uint32_t cid, bool isSet,
                   const Bytes& info = {});

std::optional<Header> parseHeader(const uint8_t* data, size_t size);
// Status of OPEN_DONE and CLOSE_DONE.
std::optional<uint32_t> parseSimpleDone(const Bytes& message);
std::optional<CommandDone> parseCommandDone(const Bytes& message);
std::optional<Indication> parseIndication(const Bytes& message);
// FUNCTION_ERROR and HOST_ERROR carry an error code after the header.
std::optional<uint32_t> parseErrorCode(const Bytes& message);

// Information buffers of the commands we send.
Bytes buildRadioStateSet(bool isOn);
Bytes buildRegisterStateSetAutomatic();
Bytes buildPacketServiceSet(bool isAttach);
Bytes buildConnectSet(uint32_t session, bool isActivate, const std::string& apn,
                      const std::string& user, const std::string& password, AuthProtocol auth,
                      IpType ipType);
Bytes buildConnectQuery(uint32_t session);
Bytes buildIpConfigurationQuery(uint32_t session);
Bytes buildSubscribeListSet(const std::vector<std::pair<Uuid, std::vector<uint32_t>>>& entries);

struct DeviceCaps {
    uint32_t deviceType = 0;
    uint32_t cellularClass = 0;
    uint32_t simClass = 0;
    uint32_t dataClass = 0;
    uint32_t maxSessions = 0;
    std::string customDataClass;
    std::string deviceId;
    std::string firmwareInfo;
    std::string hardwareInfo;
};

struct SubscriberStatus {
    uint32_t readyState = 0;
    std::string subscriberId;
    std::string iccid;
};

struct RadioState {
    uint32_t hardware = 0;  // 1 = on
    uint32_t software = 0;
};

struct RegisterState {
    uint32_t networkError = 0;
    uint32_t state = 0;
    uint32_t mode = 0;
    uint32_t availableDataClasses = 0;
    uint32_t currentCellularClass = 0;
    std::string providerId;
    std::string providerName;
};

struct PacketService {
    uint32_t networkError = 0;
    uint32_t state = 0;
    uint32_t highestDataClass = 0;
    uint64_t uplinkSpeed = 0;
    uint64_t downlinkSpeed = 0;
};

struct ConnectInfo {
    uint32_t session = 0;
    uint32_t activation = 0;
    uint32_t ipType = 0;
    uint32_t networkError = 0;
};

struct Ipv4Address {
    uint32_t prefix = 0;
    std::array<uint8_t, 4> address{};
};

struct Ipv6Address {
    uint32_t prefix = 0;
    std::array<uint8_t, 16> address{};
};

struct IpConfiguration {
    uint32_t session = 0;
    std::vector<Ipv4Address> ipv4Addresses;
    std::vector<Ipv6Address> ipv6Addresses;
    std::optional<std::array<uint8_t, 4>> ipv4Gateway;
    std::optional<std::array<uint8_t, 16>> ipv6Gateway;
    std::vector<std::array<uint8_t, 4>> ipv4Dns;
    std::vector<std::array<uint8_t, 16>> ipv6Dns;
    uint32_t ipv4Mtu = 0;
    uint32_t ipv6Mtu = 0;
};

std::optional<DeviceCaps> parseDeviceCaps(const Bytes& info);
std::optional<SubscriberStatus> parseSubscriberStatus(const Bytes& info);
std::optional<RadioState> parseRadioState(const Bytes& info);
std::optional<RegisterState> parseRegisterState(const Bytes& info);
std::optional<PacketService> parsePacketService(const Bytes& info);
std::optional<ConnectInfo> parseConnectInfo(const Bytes& info);
std::optional<IpConfiguration> parseIpConfiguration(const Bytes& info);
// Access strings of the provisioned contexts that are Internet contexts, in order, without repeats.
std::vector<std::string> parseProvisionedInternetApns(const Bytes& info);

std::string describeIpv4(const std::array<uint8_t, 4>& address);
std::string describeIpv6(const std::array<uint8_t, 16>& address);

}  // namespace pcmodem::mbim
