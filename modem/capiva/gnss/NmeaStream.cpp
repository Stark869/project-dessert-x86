#include "NmeaStream.h"

#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <chrono>
#include <cstring>

#include "Nmea.h"

namespace pcmodem::gnss {

namespace {

constexpr std::chrono::seconds kRetryEvery{2};
constexpr int kPollMillis = 300;

}  // namespace

NmeaStream::NmeaStream(std::string path, LineHandler onLine)
    : path_(std::move(path)), onLine_(std::move(onLine)) {
    thread_ = std::thread([this] { loop(); });
}

NmeaStream::~NmeaStream() {
    {
        std::lock_guard<std::mutex> lock(lock_);
        isStopping_ = true;
    }
    changed_.notify_all();
    thread_.join();
}

void NmeaStream::setWanted(bool isWanted) {
    {
        std::lock_guard<std::mutex> lock(lock_);
        isWanted_ = isWanted;
    }
    changed_.notify_all();
}

int NmeaStream::connectToDaemon() const {
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    std::strncpy(address.sun_path, path_.c_str(), sizeof address.sun_path - 1);
    if (connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof address) < 0) {
        close(fd);
        return -1;
    }
    return fd;
}

void NmeaStream::loop() {
    while (true) {
        {
            std::unique_lock<std::mutex> lock(lock_);
            changed_.wait(lock, [this] { return isStopping_ || isWanted_; });
            if (isStopping_) return;
        }
        int fd = connectToDaemon();
        if (fd < 0) {
            std::unique_lock<std::mutex> lock(lock_);
            changed_.wait_for(lock, kRetryEvery, [this] { return isStopping_ || !isWanted_; });
            continue;
        }
        static constexpr char kOn[] = "GPS ON\n";
        static constexpr char kOff[] = "GPS OFF\n";
        (void)!write(fd, kOn, sizeof kOn - 1);
        readUntilDone(fd);
        (void)!write(fd, kOff, sizeof kOff - 1);
        close(fd);
    }
}

// Reads until the engine is no longer wanted or the daemon hangs up.
void NmeaStream::readUntilDone(int fd) {
    nmea::LineSplitter splitter;
    while (true) {
        {
            std::lock_guard<std::mutex> lock(lock_);
            if (isStopping_ || !isWanted_) return;
        }
        pollfd waiting{fd, POLLIN, 0};
        if (poll(&waiting, 1, kPollMillis) <= 0) continue;
        char buffer[1024];
        ssize_t n = read(fd, buffer, sizeof buffer);
        if (n <= 0) return;
        for (const std::string& line : splitter.feed(buffer, static_cast<size_t>(n))) onLine_(line);
    }
}

}  // namespace pcmodem::gnss
