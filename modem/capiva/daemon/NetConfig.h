// Puts the IP configuration the modem gave onto its network interface (wwan0) through rtnetlink:
// the addresses, the MTU and the link up. Routes and DNS are the framework's (ConnectivityService adds
// them from the NetworkAgent's LinkProperties).
#pragma once

#include <array>
#include <cstdint>
#include <string>
#include <vector>

namespace pcmodem {

struct AddressV4 {
    std::array<uint8_t, 4> address{};
    uint32_t prefix = 32;
};

struct AddressV6 {
    std::array<uint8_t, 16> address{};
    uint32_t prefix = 64;
};

struct LinkConfig {
    std::vector<AddressV4> ipv4;
    std::vector<AddressV6> ipv6;
    uint32_t mtu = 0;
};

// Removes every address of the interface except the IPv6 link-local ones, then adds the new ones.
bool applyLinkConfig(const std::string& interface, const LinkConfig& config, std::string* error);
// Removes the same addresses and takes the link down.
bool clearLinkConfig(const std::string& interface, std::string* error);
// Link up without addresses (the modem's data plane starts at link up).
bool setLinkUp(const std::string& interface, bool isUp, std::string* error);

}  // namespace pcmodem
