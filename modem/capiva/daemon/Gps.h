// The modem's GNSS engine. Modems start it in different ways, so GpsManager tries a table of strategies
// in order (Gps.cpp: kStrategies) until NMEA sentences arrive, logs each attempt, and then forwards the
// sentences it reads from the serial ports (or from QMI indications) to whoever listens.
#pragma once

#include <atomic>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <string>
#include <thread>

#include "MbimLink.h"
#include "ModemFinder.h"

namespace pcmodem {

class GpsManager {
public:
    struct Callbacks {
        std::function<void(const std::string& line)> onNmea;
        std::function<void(const std::string& state)> onState;  // off, starting, streaming <strategy>, failed
    };

    explicit GpsManager(Callbacks callbacks);
    GpsManager(const GpsManager&) = delete;
    GpsManager& operator=(const GpsManager&) = delete;
    ~GpsManager();

    // The modem the engine belongs to; link is null when it has no MBIM channel. Detached when it goes.
    void attach(const ModemInfo& modem, MbimLink* link);
    void detach();
    // A client wants the engine (the HAL's start) or not.
    void setWanted(bool isWanted);
    // Starts the engine for a person's probe and waits for the outcome (streaming or failed).
    void runProbe(int timeoutMs);

private:
    void loop();
    void runSession();
    void setState(const std::string& state);
    bool isWorkRequested() const { return isAttached_ && (isWanted_ || isProbing_); }

    Callbacks callbacks_;
    std::thread thread_;
    mutable std::mutex lock_;
    std::condition_variable changed_;
    bool isAttached_ = false;
    bool isWanted_ = false;
    bool isProbing_ = false;
    bool isStopping_ = false;
    std::string state_ = "off";
    ModemInfo modem_;
    MbimLink* link_ = nullptr;
};

}  // namespace pcmodem
