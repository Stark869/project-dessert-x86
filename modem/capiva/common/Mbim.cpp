#include "Mbim.h"

#include <arpa/inet.h>

#include <algorithm>
#include <cstdio>
#include <cstring>

namespace pcmodem::mbim {

const Uuid kServiceBasicConnect = {0xa2, 0x89, 0xcc, 0x33, 0xbc, 0xbb, 0x8b, 0x4f,
                                   0xb6, 0xb0, 0x13, 0x3e, 0xc2, 0xaa, 0xe6, 0xdf};
const Uuid kServiceQmi = {0xd1, 0xa3, 0x0b, 0xc2, 0xf9, 0x7a, 0x6e, 0x43,
                          0xbf, 0x65, 0xc7, 0xe2, 0x4f, 0xb0, 0xf0, 0xd3};
const Uuid kContextInternet = {0x7e, 0x5e, 0x2a, 0x7e, 0x4e, 0x6f, 0x72, 0x72,
                               0x73, 0x6b, 0x65, 0x6e, 0x7e, 0x5e, 0x2a, 0x7e};

namespace {

constexpr size_t kHeaderSize = 12;
constexpr size_t kFragmentHeaderSize = 8;
constexpr size_t kMaxStringBytes = 1024;

class Writer {
public:
    void u32(uint32_t value) {
        for (int shift = 0; shift < 32; shift += 8) data_.push_back(static_cast<uint8_t>(value >> shift));
    }
    void raw(const uint8_t* data, size_t size) { data_.insert(data_.end(), data, data + size); }
    void uuid(const Uuid& value) { raw(value.data(), value.size()); }
    void zeros(size_t count) { data_.insert(data_.end(), count, 0); }
    void patchU32(size_t at, uint32_t value) {
        for (int i = 0; i < 4; ++i) data_[at + i] = static_cast<uint8_t>(value >> (8 * i));
    }
    void align() { zeros((4 - data_.size() % 4) % 4); }
    size_t size() const { return data_.size(); }
    Bytes take() { return std::move(data_); }

private:
    Bytes data_;
};

class Reader {
public:
    explicit Reader(const Bytes& data) : data_(data) {}
    size_t size() const { return data_.size(); }
    bool has(size_t offset, size_t length) const {
        return offset <= data_.size() && length <= data_.size() - offset;
    }
    uint32_t u32(size_t offset) const {
        if (!has(offset, 4)) return 0;
        return data_[offset] | (data_[offset + 1] << 8) | (data_[offset + 2] << 16) |
               (static_cast<uint32_t>(data_[offset + 3]) << 24);
    }
    uint64_t u64(size_t offset) const { return u32(offset) | (static_cast<uint64_t>(u32(offset + 4)) << 32); }
    // A string field: offset and size in bytes, UTF-16LE.
    // The offset counts from the start of the structure that holds the pair (the buffer, or one element
    // of an array of structures).
    std::string string(size_t pairOffset, size_t base = 0) const {
        uint32_t offset = base + u32(pairOffset);
        uint32_t length = u32(pairOffset + 4);
        if (length == 0 || length > kMaxStringBytes || !has(offset, length)) return {};
        std::string text;
        for (uint32_t i = 0; i + 1 < length; i += 2) {
            uint16_t unit = data_[offset + i] | (data_[offset + i + 1] << 8);
            if (unit < 0x80) text.push_back(static_cast<char>(unit));
            else if (unit < 0x800) {
                text.push_back(static_cast<char>(0xc0 | (unit >> 6)));
                text.push_back(static_cast<char>(0x80 | (unit & 0x3f)));
            } else {
                text.push_back(static_cast<char>(0xe0 | (unit >> 12)));
                text.push_back(static_cast<char>(0x80 | ((unit >> 6) & 0x3f)));
                text.push_back(static_cast<char>(0x80 | (unit & 0x3f)));
            }
        }
        return text;
    }
    const uint8_t* at(size_t offset) const { return data_.data() + offset; }

private:
    const Bytes& data_;
};

// Strings go into the data buffer after the fixed fields as UTF-16LE, each aligned to 4 bytes; the
// field holds their offset and size. An empty string is offset 0 and size 0.
struct StringField {
    size_t pairAt;
    std::string text;
};

void appendUtf16(Writer& out, const std::string& text) {
    for (unsigned char c : text) {
        out.raw(&c, 1);
        out.zeros(1);
    }
    out.align();
}

void writeStringFields(Writer& out, const std::vector<StringField>& fields) {
    for (const StringField& field : fields) {
        if (field.text.empty()) continue;
        out.patchU32(field.pairAt, static_cast<uint32_t>(out.size()));
        out.patchU32(field.pairAt + 4, static_cast<uint32_t>(field.text.size() * 2));
        appendUtf16(out, field.text);
    }
}

Bytes finishMessage(Writer& message) {
    Bytes bytes = message.take();
    for (int i = 0; i < 4; ++i) bytes[4 + i] = static_cast<uint8_t>(bytes.size() >> (8 * i));
    return bytes;
}

}  // namespace

std::string describeUuid(const Uuid& uuid) {
    char text[40];
    std::snprintf(text, sizeof text,
                  "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x", uuid[0],
                  uuid[1], uuid[2], uuid[3], uuid[4], uuid[5], uuid[6], uuid[7], uuid[8], uuid[9],
                  uuid[10], uuid[11], uuid[12], uuid[13], uuid[14], uuid[15]);
    return text;
}

std::string describeStatus(uint32_t status) {
    static const char* const kNames[] = {
            "success", "busy", "failure", "sim not inserted", "bad sim", "pin required",
            "pin disabled", "not registered", "providers not found", "no device support",
            "provider not visible", "data class not available", "packet service detached",
            "max activated contexts", "not initialized", "volume limit", "invalid parameters",
            "read failure", "write failure", "unknown", "no phonebook", "parameter too long",
            "sms unknown smsc address", "sms network timeout", "sms lang not supported",
            "sms encoding not supported", "sms format not supported",
    };
    if (status < sizeof kNames / sizeof kNames[0]) return kNames[status];
    char text[24];
    std::snprintf(text, sizeof text, "status 0x%x", status);
    return text;
}

Bytes buildOpen(uint32_t transaction, uint32_t maxControlTransfer) {
    Writer w;
    w.u32(kOpen);
    w.u32(0);
    w.u32(transaction);
    w.u32(maxControlTransfer);
    return finishMessage(w);
}

Bytes buildClose(uint32_t transaction) {
    Writer w;
    w.u32(kClose);
    w.u32(0);
    w.u32(transaction);
    return finishMessage(w);
}

Bytes buildCommand(uint32_t transaction, const Uuid& service, uint32_t cid, bool isSet,
                   const Bytes& info) {
    Writer w;
    w.u32(kCommand);
    w.u32(0);
    w.u32(transaction);
    w.u32(1);  // total fragments
    w.u32(0);  // this fragment
    w.uuid(service);
    w.u32(cid);
    w.u32(isSet ? 1 : 0);
    w.u32(static_cast<uint32_t>(info.size()));
    w.raw(info.data(), info.size());
    return finishMessage(w);
}

std::optional<Header> parseHeader(const uint8_t* data, size_t size) {
    if (size < kHeaderSize) return std::nullopt;
    Bytes head(data, data + kHeaderSize);
    Reader r(head);
    return Header{r.u32(0), r.u32(4), r.u32(8)};
}

std::optional<uint32_t> parseSimpleDone(const Bytes& message) {
    if (message.size() < kHeaderSize + 4) return std::nullopt;
    return Reader(message).u32(kHeaderSize);
}

std::optional<uint32_t> parseErrorCode(const Bytes& message) { return parseSimpleDone(message); }

std::optional<CommandDone> parseCommandDone(const Bytes& message) {
    constexpr size_t kFixed = kHeaderSize + kFragmentHeaderSize + 16 + 4 + 4 + 4;
    if (message.size() < kFixed) return std::nullopt;
    Reader r(message);
    CommandDone done;
    std::memcpy(done.service.data(), r.at(kHeaderSize + kFragmentHeaderSize), 16);
    done.cid = r.u32(kHeaderSize + kFragmentHeaderSize + 16);
    done.status = r.u32(kHeaderSize + kFragmentHeaderSize + 20);
    uint32_t length = r.u32(kHeaderSize + kFragmentHeaderSize + 24);
    if (!r.has(kFixed, length)) return std::nullopt;
    done.info.assign(message.begin() + kFixed, message.begin() + kFixed + length);
    return done;
}

std::optional<Indication> parseIndication(const Bytes& message) {
    constexpr size_t kFixed = kHeaderSize + kFragmentHeaderSize + 16 + 4 + 4;
    if (message.size() < kFixed) return std::nullopt;
    Reader r(message);
    Indication indication;
    std::memcpy(indication.service.data(), r.at(kHeaderSize + kFragmentHeaderSize), 16);
    indication.cid = r.u32(kHeaderSize + kFragmentHeaderSize + 16);
    uint32_t length = r.u32(kHeaderSize + kFragmentHeaderSize + 20);
    if (!r.has(kFixed, length)) return std::nullopt;
    indication.info.assign(message.begin() + kFixed, message.begin() + kFixed + length);
    return indication;
}

Bytes buildRadioStateSet(bool isOn) {
    Writer w;
    w.u32(isOn ? 1 : 0);
    return w.take();
}

Bytes buildRegisterStateSetAutomatic() {
    Writer w;
    w.u32(0);  // provider id: offset
    w.u32(0);  // provider id: size
    w.u32(0);  // automatic
    w.u32(0);  // data class: let the device choose
    return w.take();
}

Bytes buildPacketServiceSet(bool isAttach) {
    Writer w;
    w.u32(isAttach ? 0 : 1);
    return w.take();
}

Bytes buildConnectSet(uint32_t session, bool isActivate, const std::string& apn,
                      const std::string& user, const std::string& password, AuthProtocol auth,
                      IpType ipType) {
    Writer w;
    w.u32(session);
    w.u32(isActivate ? 1 : 0);
    size_t apnAt = w.size();
    w.zeros(8);
    size_t userAt = w.size();
    w.zeros(8);
    size_t passwordAt = w.size();
    w.zeros(8);
    w.u32(0);  // compression: none
    w.u32(auth);
    w.u32(ipType);
    w.uuid(kContextInternet);
    writeStringFields(w, {{apnAt, apn}, {userAt, user}, {passwordAt, password}});
    return w.take();
}

Bytes buildConnectQuery(uint32_t session) {
    Writer w;
    w.u32(session);
    w.zeros(4 + 4 + 4 + 16 + 4);  // activation state, voice call state, ip type, context type, error
    return w.take();
}

Bytes buildIpConfigurationQuery(uint32_t session) {
    Writer w;
    w.u32(session);
    w.zeros(14 * 4);
    return w.take();
}

Bytes buildSubscribeListSet(const std::vector<std::pair<Uuid, std::vector<uint32_t>>>& entries) {
    Writer w;
    w.u32(static_cast<uint32_t>(entries.size()));
    size_t pairsAt = w.size();
    w.zeros(entries.size() * 8);
    for (size_t i = 0; i < entries.size(); ++i) {
        w.patchU32(pairsAt + i * 8, static_cast<uint32_t>(w.size()));
        w.patchU32(pairsAt + i * 8 + 4, static_cast<uint32_t>(16 + 4 + entries[i].second.size() * 4));
        w.uuid(entries[i].first);
        w.u32(static_cast<uint32_t>(entries[i].second.size()));
        for (uint32_t cid : entries[i].second) w.u32(cid);
    }
    return w.take();
}

std::optional<DeviceCaps> parseDeviceCaps(const Bytes& info) {
    if (info.size() < 32 + 4 * 8) return std::nullopt;
    Reader r(info);
    DeviceCaps caps;
    caps.deviceType = r.u32(0);
    caps.cellularClass = r.u32(4);
    caps.simClass = r.u32(12);
    caps.dataClass = r.u32(16);
    caps.maxSessions = r.u32(28);
    caps.customDataClass = r.string(32);
    caps.deviceId = r.string(40);
    caps.firmwareInfo = r.string(48);
    caps.hardwareInfo = r.string(56);
    return caps;
}

std::optional<SubscriberStatus> parseSubscriberStatus(const Bytes& info) {
    if (info.size() < 4 + 8 + 8) return std::nullopt;
    Reader r(info);
    return SubscriberStatus{r.u32(0), r.string(4), r.string(12)};
}

std::optional<RadioState> parseRadioState(const Bytes& info) {
    if (info.size() < 8) return std::nullopt;
    Reader r(info);
    return RadioState{r.u32(0), r.u32(4)};
}

std::optional<RegisterState> parseRegisterState(const Bytes& info) {
    if (info.size() < 20 + 8 * 3) return std::nullopt;
    Reader r(info);
    RegisterState state;
    state.networkError = r.u32(0);
    state.state = r.u32(4);
    state.mode = r.u32(8);
    state.availableDataClasses = r.u32(12);
    state.currentCellularClass = r.u32(16);
    state.providerId = r.string(20);
    state.providerName = r.string(28);
    return state;
}

std::optional<PacketService> parsePacketService(const Bytes& info) {
    if (info.size() < 12 + 16) return std::nullopt;
    Reader r(info);
    return PacketService{r.u32(0), r.u32(4), r.u32(8), r.u64(12), r.u64(20)};
}

std::optional<ConnectInfo> parseConnectInfo(const Bytes& info) {
    if (info.size() < 4 * 4 + 16 + 4) return std::nullopt;
    Reader r(info);
    return ConnectInfo{r.u32(0), r.u32(4), r.u32(12), r.u32(32)};
}

std::optional<IpConfiguration> parseIpConfiguration(const Bytes& info) {
    if (info.size() < 60) return std::nullopt;
    Reader r(info);
    IpConfiguration config;
    config.session = r.u32(0);
    bool hasIpv4 = r.u32(4) != 0;
    bool hasIpv6 = r.u32(8) != 0;
    uint32_t ipv4Count = r.u32(12), ipv4At = r.u32(16);
    uint32_t ipv6Count = r.u32(20), ipv6At = r.u32(24);
    uint32_t ipv4GatewayAt = r.u32(28), ipv6GatewayAt = r.u32(32);
    uint32_t ipv4DnsCount = r.u32(36), ipv4DnsAt = r.u32(40);
    uint32_t ipv6DnsCount = r.u32(44), ipv6DnsAt = r.u32(48);
    config.ipv4Mtu = r.u32(52);
    config.ipv6Mtu = r.u32(56);
    constexpr uint32_t kMaxEntries = 16;

    for (uint32_t i = 0; hasIpv4 && ipv4At && i < ipv4Count && i < kMaxEntries; ++i) {
        size_t at = ipv4At + i * 8;
        if (!r.has(at, 8)) break;
        Ipv4Address address{r.u32(at), {}};
        std::memcpy(address.address.data(), r.at(at + 4), 4);
        config.ipv4Addresses.push_back(address);
    }
    for (uint32_t i = 0; hasIpv6 && ipv6At && i < ipv6Count && i < kMaxEntries; ++i) {
        size_t at = ipv6At + i * 20;
        if (!r.has(at, 20)) break;
        Ipv6Address address{r.u32(at), {}};
        std::memcpy(address.address.data(), r.at(at + 4), 16);
        config.ipv6Addresses.push_back(address);
    }
    if (hasIpv4 && ipv4GatewayAt && r.has(ipv4GatewayAt, 4)) {
        std::array<uint8_t, 4> gateway{};
        std::memcpy(gateway.data(), r.at(ipv4GatewayAt), 4);
        config.ipv4Gateway = gateway;
    }
    if (hasIpv6 && ipv6GatewayAt && r.has(ipv6GatewayAt, 16)) {
        std::array<uint8_t, 16> gateway{};
        std::memcpy(gateway.data(), r.at(ipv6GatewayAt), 16);
        config.ipv6Gateway = gateway;
    }
    for (uint32_t i = 0; hasIpv4 && ipv4DnsAt && i < ipv4DnsCount && i < kMaxEntries; ++i) {
        if (!r.has(ipv4DnsAt + i * 4, 4)) break;
        std::array<uint8_t, 4> dns{};
        std::memcpy(dns.data(), r.at(ipv4DnsAt + i * 4), 4);
        config.ipv4Dns.push_back(dns);
    }
    for (uint32_t i = 0; hasIpv6 && ipv6DnsAt && i < ipv6DnsCount && i < kMaxEntries; ++i) {
        if (!r.has(ipv6DnsAt + i * 16, 16)) break;
        std::array<uint8_t, 16> dns{};
        std::memcpy(dns.data(), r.at(ipv6DnsAt + i * 16), 16);
        config.ipv6Dns.push_back(dns);
    }
    return config;
}

std::vector<std::string> parseProvisionedInternetApns(const Bytes& info) {
    std::vector<std::string> apns;
    if (info.size() < 4) return apns;
    Reader r(info);
    uint32_t count = r.u32(0);
    for (uint32_t i = 0; i < count && i < 32; ++i) {
        uint32_t offset = r.u32(4 + i * 8);
        uint32_t length = r.u32(8 + i * 8);
        if (!r.has(offset, length) || length < 4 + 16 + 8) continue;
        // context id, context type, then the access string pair.
        if (std::memcmp(r.at(offset + 4), kContextInternet.data(), 16) != 0) continue;
        std::string apn = r.string(offset + 4 + 16, offset);
        bool isNew = !apn.empty() && std::find(apns.begin(), apns.end(), apn) == apns.end();
        if (isNew) apns.push_back(apn);
    }
    return apns;
}

std::string describeIpv4(const std::array<uint8_t, 4>& address) {
    char text[INET_ADDRSTRLEN];
    return inet_ntop(AF_INET, address.data(), text, sizeof text) ? text : "";
}

std::string describeIpv6(const std::array<uint8_t, 16>& address) {
    char text[INET6_ADDRSTRLEN];
    return inet_ntop(AF_INET6, address.data(), text, sizeof text) ? text : "";
}

}  // namespace pcmodem::mbim
