#include "SerialPort.h"

#include <fcntl.h>
#include <poll.h>
#include <termios.h>
#include <unistd.h>

#include <cerrno>
#include <cstring>

#include "Report.h"

namespace pcmodem {

bool SerialPort::open(const std::string& path) {
    close();
    fd_ = ::open(path.c_str(), O_RDWR | O_NOCTTY | O_NONBLOCK | O_CLOEXEC);
    if (fd_ < 0) {
        report(Level::Warn, "cannot open %s: %s", path.c_str(), std::strerror(errno));
        return false;
    }
    path_ = path;
    termios tio{};
    if (tcgetattr(fd_, &tio) == 0) {
        cfmakeraw(&tio);
        cfsetispeed(&tio, B115200);
        cfsetospeed(&tio, B115200);
        tio.c_cflag |= CLOCAL | CREAD;
        tio.c_cflag &= ~CRTSCTS;
        tcsetattr(fd_, TCSANOW, &tio);
    }
    return true;
}

void SerialPort::close() {
    if (fd_ >= 0) ::close(fd_);
    fd_ = -1;
}

bool SerialPort::write(const std::string& text) {
    if (fd_ < 0) return false;
    size_t done = 0;
    while (done < text.size()) {
        ssize_t n = ::write(fd_, text.data() + done, text.size() - done);
        if (n < 0 && errno == EAGAIN) {
            pollfd waiting{fd_, POLLOUT, 0};
            if (poll(&waiting, 1, 500) <= 0) return false;
            continue;
        }
        if (n <= 0) return false;
        done += static_cast<size_t>(n);
    }
    return true;
}

std::string SerialPort::readFor(int timeoutMs) {
    std::string data;
    if (fd_ < 0) return data;
    int wait = timeoutMs;
    while (true) {
        pollfd waiting{fd_, POLLIN, 0};
        if (poll(&waiting, 1, wait) <= 0) return data;
        char buffer[512];
        ssize_t n = ::read(fd_, buffer, sizeof buffer);
        if (n <= 0) return data;
        data.append(buffer, static_cast<size_t>(n));
        wait = 150;  // the rest of an answer follows quickly
        if (data.size() > 4096) return data;
    }
}

void SerialPort::drain() {
    while (!readFor(0).empty()) {
    }
}

}  // namespace pcmodem
