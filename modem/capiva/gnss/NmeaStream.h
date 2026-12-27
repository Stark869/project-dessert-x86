// The HAL's end of pc-modemd's socket: while the GNSS engine is wanted it keeps a connection open
// (reconnecting when the daemon restarts), says "GPS ON" and hands over each line that comes back.
#pragma once

#include <condition_variable>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace pcmodem::gnss {

class NmeaStream {
public:
    using LineHandler = std::function<void(const std::string& line)>;

    NmeaStream(std::string path, LineHandler onLine);
    NmeaStream(const NmeaStream&) = delete;
    NmeaStream& operator=(const NmeaStream&) = delete;
    ~NmeaStream();

    void setWanted(bool isWanted);

private:
    void loop();
    int connectToDaemon() const;
    void readUntilDone(int fd);

    std::string path_;
    LineHandler onLine_;
    std::mutex lock_;
    std::condition_variable changed_;
    bool isWanted_ = false;
    bool isStopping_ = false;
    std::thread thread_;
};

}  // namespace pcmodem::gnss
