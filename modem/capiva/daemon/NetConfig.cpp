#include "NetConfig.h"

#include <arpa/inet.h>
#include <linux/if_addr.h>
#include <linux/if_link.h>
#include <linux/netlink.h>
#include <linux/rtnetlink.h>
#include <net/if.h>
#include <sys/socket.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

namespace pcmodem {

namespace {

constexpr size_t kBuffer = 8192;

class Netlink {
public:
    Netlink() : fd_(socket(AF_NETLINK, SOCK_RAW | SOCK_CLOEXEC, NETLINK_ROUTE)) {
        sockaddr_nl local{};
        local.nl_family = AF_NETLINK;
        if (fd_ >= 0 && bind(fd_, reinterpret_cast<sockaddr*>(&local), sizeof local) < 0) {
            close(fd_);
            fd_ = -1;
        }
    }
    ~Netlink() {
        if (fd_ >= 0) close(fd_);
    }
    bool isOpen() const { return fd_ >= 0; }

    // Sends one request and reads until its ACK; 0 or a negative errno. A dump's messages go to onMessage.
    template <typename Handler>
    int request(nlmsghdr* message, Handler onMessage) {
        message->nlmsg_seq = ++sequence_;
        if (send(fd_, message, message->nlmsg_len, 0) < 0) return -errno;
        char buffer[kBuffer];
        while (true) {
            ssize_t n = recv(fd_, buffer, sizeof buffer, 0);
            if (n < 0) return -errno;
            for (nlmsghdr* reply = reinterpret_cast<nlmsghdr*>(buffer); NLMSG_OK(reply, static_cast<size_t>(n));
                 reply = NLMSG_NEXT(reply, n)) {
                if (reply->nlmsg_seq != sequence_) continue;
                if (reply->nlmsg_type == NLMSG_DONE) return 0;
                if (reply->nlmsg_type == NLMSG_ERROR) return reinterpret_cast<nlmsgerr*>(NLMSG_DATA(reply))->error;
                onMessage(reply);
            }
        }
    }

private:
    int fd_;
    uint32_t sequence_ = 0;
};

struct Request {
    nlmsghdr header{};
    char body[512]{};
    size_t used = 0;

    template <typename T>
    T* start(uint16_t type, uint16_t flags) {
        header.nlmsg_type = type;
        header.nlmsg_flags = flags | NLM_F_REQUEST | NLM_F_ACK;
        used = NLMSG_ALIGN(sizeof(T));
        header.nlmsg_len = NLMSG_LENGTH(used);
        return reinterpret_cast<T*>(body);
    }

    void addAttribute(uint16_t type, const void* data, size_t length) {
        rtattr* attribute = reinterpret_cast<rtattr*>(body + used);
        attribute->rta_type = type;
        attribute->rta_len = RTA_LENGTH(length);
        std::memcpy(RTA_DATA(attribute), data, length);
        used += RTA_ALIGN(attribute->rta_len);
        header.nlmsg_len = NLMSG_LENGTH(used);
    }

    nlmsghdr* message() {
        std::memcpy(buffer_, &header, sizeof header);
        std::memcpy(buffer_ + NLMSG_HDRLEN, body, used);
        return reinterpret_cast<nlmsghdr*>(buffer_);
    }

private:
    alignas(nlmsghdr) char buffer_[sizeof(nlmsghdr) + 512]{};
};

std::string describeErrno(int error) { return std::strerror(-error); }

bool changeLink(Netlink& link, unsigned index, bool isUp, uint32_t mtu, std::string* error) {
    Request request;
    ifinfomsg* info = request.start<ifinfomsg>(RTM_NEWLINK, 0);
    info->ifi_family = AF_UNSPEC;
    info->ifi_index = static_cast<int>(index);
    info->ifi_change = IFF_UP;
    info->ifi_flags = isUp ? IFF_UP : 0;
    if (mtu) request.addAttribute(IFLA_MTU, &mtu, sizeof mtu);
    int result = link.request(request.message(), [](nlmsghdr*) {});
    if (result != 0 && error) *error = "link " + std::string(isUp ? "up" : "down") + ": " + describeErrno(result);
    return result == 0;
}

bool changeAddress(Netlink& link, uint16_t type, unsigned index, int family, const void* address,
                   size_t length, uint32_t prefix, std::string* error) {
    Request request;
    ifaddrmsg* info = request.start<ifaddrmsg>(
            type, type == RTM_NEWADDR ? static_cast<uint16_t>(NLM_F_CREATE | NLM_F_REPLACE) : 0);
    info->ifa_family = static_cast<uint8_t>(family);
    info->ifa_prefixlen = static_cast<uint8_t>(prefix);
    info->ifa_index = index;
    info->ifa_scope = RT_SCOPE_UNIVERSE;
    // The modem hands out the address: nobody else on the link, so no duplicate address detection.
    if (family == AF_INET6 && type == RTM_NEWADDR) info->ifa_flags = IFA_F_NODAD;
    request.addAttribute(IFA_LOCAL, address, length);
    request.addAttribute(IFA_ADDRESS, address, length);
    int result = link.request(request.message(), [](nlmsghdr*) {});
    if (result != 0 && error) *error = "address: " + describeErrno(result);
    return result == 0;
}

void flushAddresses(Netlink& link, unsigned index) {
    struct Found {
        int family;
        uint32_t prefix;
        std::vector<char> address;
    };
    std::vector<Found> found;
    struct {
        nlmsghdr header;
        ifaddrmsg body;
    } dump{};
    dump.header.nlmsg_len = sizeof dump;
    dump.header.nlmsg_type = RTM_GETADDR;
    dump.header.nlmsg_flags = NLM_F_REQUEST | NLM_F_DUMP;
    dump.body.ifa_family = AF_UNSPEC;
    link.request(&dump.header, [&](nlmsghdr* reply) {
        if (reply->nlmsg_type != RTM_NEWADDR) return;
        ifaddrmsg* info = reinterpret_cast<ifaddrmsg*>(NLMSG_DATA(reply));
        if (info->ifa_index != index || info->ifa_scope == RT_SCOPE_LINK) return;
        int length = static_cast<int>(IFA_PAYLOAD(reply));
        for (rtattr* attribute = IFA_RTA(info); RTA_OK(attribute, length); attribute = RTA_NEXT(attribute, length)) {
            if (attribute->rta_type != IFA_LOCAL && attribute->rta_type != IFA_ADDRESS) continue;
            char* data = static_cast<char*>(RTA_DATA(attribute));
            found.push_back({info->ifa_family, info->ifa_prefixlen, std::vector<char>(data, data + RTA_PAYLOAD(attribute))});
            return;
        }
    });
    for (const Found& address : found) {
        changeAddress(link, RTM_DELADDR, index, address.family, address.address.data(), address.address.size(),
                      address.prefix, nullptr);
    }
}

}  // namespace

bool applyLinkConfig(const std::string& interface, const LinkConfig& config, std::string* error) {
    unsigned index = if_nametoindex(interface.c_str());
    Netlink link;
    if (!index || !link.isOpen()) {
        if (error) *error = "no interface " + interface;
        return false;
    }
    flushAddresses(link, index);
    if (!changeLink(link, index, true, config.mtu, error)) return false;
    for (const AddressV4& address : config.ipv4) {
        if (!changeAddress(link, RTM_NEWADDR, index, AF_INET, address.address.data(), 4, address.prefix, error)) return false;
    }
    for (const AddressV6& address : config.ipv6) {
        if (!changeAddress(link, RTM_NEWADDR, index, AF_INET6, address.address.data(), 16, address.prefix, error)) return false;
    }
    return true;
}

bool clearLinkConfig(const std::string& interface, std::string* error) {
    unsigned index = if_nametoindex(interface.c_str());
    Netlink link;
    if (!index || !link.isOpen()) return true;  // nothing left to clear
    flushAddresses(link, index);
    return changeLink(link, index, false, 0, error);
}

bool setLinkUp(const std::string& interface, bool isUp, std::string* error) {
    unsigned index = if_nametoindex(interface.c_str());
    Netlink link;
    if (!index || !link.isOpen()) {
        if (error) *error = "no interface " + interface;
        return false;
    }
    return changeLink(link, index, isUp, 0, error);
}

}  // namespace pcmodem
