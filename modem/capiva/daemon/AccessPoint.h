// The access point set in Settings > Network & internet > Mobile data (persist.sys.pc.modem.apn*), with the
// fields of Android's APN editor that an MBIM data session uses, and the connection attempts it gives.
#pragma once

#include <string>
#include <vector>

#include "Mbim.h"

namespace pcmodem {

struct AccessPoint {
    std::string apn;              // empty: the modem's choice, then the APNs provisioned on the SIM
    std::string user;
    std::string password;
    std::string auth;             // none, pap, chap, pap_chap; empty: PAP or CHAP with a user name, none without
    std::string mcc;              // with mnc: only for a SIM whose IMSI starts with them; empty: any SIM
    std::string mnc;
    std::string types;            // "default,supl"; used for mobile data when empty or with "default" or "*"
    std::string protocol;         // ipv4, ipv6, ipv4v6; empty: IPv4v6, then IPv4
    std::string roamingProtocol;  // the same, while the modem is registered on another network

    bool operator==(const AccessPoint&) const = default;
};

struct ConnectAttempt {
    std::string apn;
    std::string user;
    std::string password;
    mbim::AuthProtocol auth = mbim::kAuthNone;
    mbim::IpType ipType = mbim::kIpV4V6;
};

AccessPoint readAccessPoint();

// The access point to connect with on this SIM (imsi: the subscriber id, empty when the modem hides it): the
// one in Settings, or the automatic one when its MCC/MNC are another carrier's or its types leave out mobile
// data. The reason is logged.
AccessPoint selectAccessPoint(const AccessPoint& point, const std::string& imsi);

// Every APN with every authentication and IP type the access point allows, in the order they are tried.
std::vector<ConnectAttempt> buildConnectAttempts(const AccessPoint& point, const std::vector<std::string>& apns,
                                                 bool isRoaming);

// For the report: the fields that are set, without the password.
std::string describeAccessPoint(const AccessPoint& point);

}  // namespace pcmodem
