// A modem's serial port (ttyUSB, ttyACM, wwanXatN): raw mode, one line at a time.
#pragma once

#include <string>

namespace pcmodem {

class SerialPort {
public:
    SerialPort() = default;
    SerialPort(const SerialPort&) = delete;
    SerialPort& operator=(const SerialPort&) = delete;
    ~SerialPort() { close(); }

    bool open(const std::string& path);
    void close();
    bool isOpen() const { return fd_ >= 0; }
    int fd() const { return fd_; }
    const std::string& path() const { return path_; }

    bool write(const std::string& text);
    // Whatever arrives within timeoutMs (and a little after the last byte); empty on silence.
    std::string readFor(int timeoutMs);
    void drain();

private:
    int fd_ = -1;
    std::string path_;
};

}  // namespace pcmodem
