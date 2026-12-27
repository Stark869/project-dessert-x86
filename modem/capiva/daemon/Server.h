// The daemon's local socket (/dev/socket/pc_modemd, made by init): the GNSS HAL connects to it, asks for
// the GNSS engine ("GPS ON", "GPS OFF") and reads NMEA lines and "!gps <state>" lines. "REPORT" and
// "PROBE" (pc-modemd --probe) are answered with the report text and the connection is closed.
#pragma once

#include <atomic>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace pcmodem {

class Server {
public:
    struct Handlers {
        std::function<void(bool isWanted)> onGpsWanted;
        std::function<std::string()> onProbe;   // runs a GNSS attempt, then returns the report
        std::function<std::string()> onReport;
    };

    Server() = default;
    Server(const Server&) = delete;
    Server& operator=(const Server&) = delete;
    ~Server() { stop(); }

    // Takes the socket init made, or makes it itself at path.
    bool start(const std::string& path, Handlers handlers);
    void stop();
    // To every connected client; slow clients are dropped.
    void broadcast(const std::string& line);

private:
    struct Client {
        int fd = -1;
        bool isGpsOn = false;
        std::string pending;
    };

    void serve();
    void answerAsync(int fd, std::function<std::string()> makeText);
    void updateWanted();

    int listenFd_ = -1;
    int wakeFds_[2] = {-1, -1};
    std::atomic<bool> isStopping_{false};
    std::thread thread_;
    std::mutex lock_;
    std::vector<Client> clients_;
    bool isWanted_ = false;
    Handlers handlers_;
    std::string path_;
};

}  // namespace pcmodem
