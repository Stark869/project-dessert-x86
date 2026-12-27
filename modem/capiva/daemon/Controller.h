// The modem's life in the daemon: find it, open MBIM, check the SIM and the radio, register, attach,
// connect with the APN, put the IP configuration on wwan0, and keep it that way (reconnect when the
// network drops, go quiet without a SIM). The GNSS engine is GpsManager's, on the same MBIM channel.
#pragma once

#include <atomic>
#include <condition_variable>
#include <mutex>
#include <string>

#include "AccessPoint.h"
#include "Gps.h"
#include "MbimLink.h"
#include "ModemFinder.h"

namespace pcmodem {

struct DataSettings {
    bool isEnabled = true;
    AccessPoint accessPoint;  // Settings' access point; its APN empty: the modem and the SIM choose

    bool operator==(const DataSettings&) const = default;
};

class Controller {
public:
    // isProbe: a person's one-shot run (pc-modemd --probe without a daemon): nothing is configured on
    // the interface and no property is written.
    Controller(GpsManager& gps, bool isProbe) : gps_(gps), isProbe_(isProbe) {}

    // The daemon's loop; returns when stop() is called.
    void run();
    void stop();
    // The one-shot run behind --probe: every step once, with the GNSS engine, then undone.
    void probe();

private:
    void runModem(const ModemInfo& modem);
    void runDataLoop(const ModemInfo& modem);
    bool findModem(ModemInfo* modem);
    bool isSimReady();
    bool ensureRadioOn();
    bool ensureRegistered();
    bool ensureAttached();
    bool connectData(const ModemInfo& modem, const DataSettings& settings);
    bool tryConnect(const ConnectAttempt& attempt);
    bool readIpConfiguration(const ModemInfo& modem);
    bool isConnectionUp();
    void disconnectData(const ModemInfo& modem);
    void readCaps();
    std::vector<std::string> findAutomaticApns();
    std::vector<ConnectAttempt> findConnectAttempts(const DataSettings& settings);

    bool runSteps(const ModemInfo& modem, const DataSettings& settings);
    void publish(const std::string& state, const std::string& detail = "");
    bool publishConnection(const std::string& interface);
    void clearConnectionProps();
    bool sleepFor(int ms);
    bool isRunning() const { return !isStopping_; }

    GpsManager& gps_;
    bool isProbe_;
    MbimLink link_;
    std::atomic<bool> isStopping_{false};
    std::mutex sleepLock_;
    std::condition_variable sleepChanged_;
    std::string state_;
    std::string operatorName_;
    std::string connectedApn_;
    std::string imsi_;  // the SIM's subscriber id, for the access point's MCC/MNC
    bool isRoaming_ = false;  // registered on another carrier's network: the roaming protocol applies
    bool isConnected_ = false;
    bool isConfigured_ = false;  // wwan0 carries the modem's addresses
    bool isWaiting_ = false;     // a SIM or a switch the person has to deal with: not a failure to back off from
    mbim::IpConfiguration ip_;
};

DataSettings readDataSettings();

}  // namespace pcmodem
