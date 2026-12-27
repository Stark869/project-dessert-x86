#include "AccessPoint.h"

#include <algorithm>
#include <cctype>
#include <map>
#include <sstream>

#include "Props.h"
#include "Report.h"

namespace pcmodem {

namespace {

constexpr const char* kPropApn = "persist.sys.pc.modem.apn";
constexpr const char* kPropUser = "persist.sys.pc.modem.apn_user";
constexpr const char* kPropPassword = "persist.sys.pc.modem.apn_password";
constexpr const char* kPropAuth = "persist.sys.pc.modem.apn_auth";
constexpr const char* kPropMcc = "persist.sys.pc.modem.apn_mcc";
constexpr const char* kPropMnc = "persist.sys.pc.modem.apn_mnc";
constexpr const char* kPropTypes = "persist.sys.pc.modem.apn_type";
constexpr const char* kPropProtocol = "persist.sys.pc.modem.apn_protocol";
constexpr const char* kPropRoamingProtocol = "persist.sys.pc.modem.apn_roaming_protocol";

// MBIM has no "PAP or CHAP": both are tried, CHAP first.
const std::map<std::string, std::vector<mbim::AuthProtocol>> kAuthChoices = {
        {"none", {mbim::kAuthNone}},
        {"pap", {mbim::kAuthPap}},
        {"chap", {mbim::kAuthChap}},
        {"pap_chap", {mbim::kAuthChap, mbim::kAuthPap}},
};

const std::map<std::string, std::vector<mbim::IpType>> kIpChoices = {
        {"ipv4", {mbim::kIpV4}},
        {"ipv6", {mbim::kIpV6}},
        {"ipv4v6", {mbim::kIpV4V6}},
};

// Before access points had a protocol: IPv4v6, and IPv4 for the networks that refuse it.
const std::vector<mbim::IpType> kAutomaticIpTypes = {mbim::kIpV4V6, mbim::kIpV4};

std::vector<mbim::AuthProtocol> findAuths(const AccessPoint& point) {
    auto found = kAuthChoices.find(point.auth);
    if (found != kAuthChoices.end()) return found->second;
    if (point.user.empty()) return {mbim::kAuthNone};
    return kAuthChoices.at("pap_chap");
}

std::vector<mbim::IpType> findIpTypes(const std::string& protocol) {
    auto found = kIpChoices.find(protocol);
    return found == kIpChoices.end() ? kAutomaticIpTypes : found->second;
}

std::string withoutSpaces(std::string text) {
    text.erase(std::remove_if(text.begin(), text.end(), [](unsigned char c) { return std::isspace(c); }), text.end());
    std::transform(text.begin(), text.end(), text.begin(), [](unsigned char c) { return std::tolower(c); });
    return text;
}

// Android's rule: an access point carries mobile data when it lists no type, "default" or "*".
bool isForMobileData(const AccessPoint& point) {
    std::stringstream types(withoutSpaces(point.types));
    std::string type;
    bool isEmpty = true;
    while (std::getline(types, type, ',')) {
        if (type.empty()) continue;
        if (type == "default" || type == "*") return true;
        isEmpty = false;
    }
    return isEmpty;
}

bool isForSim(const AccessPoint& point, const std::string& imsi) {
    if (point.mcc.empty() || imsi.empty()) return true;
    return imsi.rfind(point.mcc + point.mnc, 0) == 0;
}

}  // namespace

AccessPoint readAccessPoint() {
    return {
            readProp(kPropApn),
            readProp(kPropUser),
            readProp(kPropPassword),
            readProp(kPropAuth),
            readProp(kPropMcc),
            readProp(kPropMnc),
            readProp(kPropTypes),
            readProp(kPropProtocol),
            readProp(kPropRoamingProtocol),
    };
}

AccessPoint selectAccessPoint(const AccessPoint& point, const std::string& imsi) {
    if (!isForMobileData(point)) {
        report(Level::Warn, "access point: type \"%s\" leaves out default: not used, automatic instead",
               point.types.c_str());
        return {};
    }
    if (!isForSim(point, imsi)) {
        report(Level::Warn, "access point: MCC %s MNC %s is not this SIM's carrier: not used, automatic instead",
               point.mcc.c_str(), point.mnc.c_str());
        return {};
    }
    if (imsi.empty() && !point.mcc.empty()) report(Level::Info, "access point: the modem hides the IMSI; MCC/MNC not checked");
    return point;
}

std::vector<ConnectAttempt> buildConnectAttempts(const AccessPoint& point, const std::vector<std::string>& apns,
                                                 bool isRoaming) {
    std::vector<ConnectAttempt> attempts;
    const std::vector<mbim::IpType> ipTypes = findIpTypes(isRoaming ? point.roamingProtocol : point.protocol);
    for (const std::string& apn : apns) {
        for (mbim::AuthProtocol auth : findAuths(point)) {
            bool isAnonymous = auth == mbim::kAuthNone;
            for (mbim::IpType ipType : ipTypes) {
                attempts.push_back({apn, isAnonymous ? "" : point.user, isAnonymous ? "" : point.password, auth, ipType});
            }
        }
    }
    return attempts;
}

std::string describeAccessPoint(const AccessPoint& point) {
    std::string text = "apn \"" + point.apn + "\"";
    const std::pair<const char*, const std::string*> fields[] = {
            {"user", &point.user},       {"auth", &point.auth},
            {"mcc", &point.mcc},         {"mnc", &point.mnc},
            {"type", &point.types},      {"protocol", &point.protocol},
            {"roaming protocol", &point.roamingProtocol},
    };
    for (const auto& [name, value] : fields) {
        if (!value->empty()) text += std::string(", ") + name + " " + *value;
    }
    if (!point.password.empty()) text += ", password set";
    return text;
}

}  // namespace pcmodem
