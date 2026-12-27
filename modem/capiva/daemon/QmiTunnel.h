// QMI requests and answers carried inside MBIM's QMI service: how Qualcomm modems that speak MBIM take
// QMI commands (the same way ModemManager reaches their GNSS engine).
#pragma once

#include <atomic>
#include <optional>

#include "MbimLink.h"
#include "Qmi.h"

namespace pcmodem {

class QmiTunnel {
public:
    explicit QmiTunnel(MbimLink& link) : link_(link) {}

    // Asks the device to deliver QMI indications as MBIM indications.
    bool subscribeToIndications();
    // CTL "allocate client id" for a service; the client id, or nullopt (the reason is reported).
    std::optional<uint8_t> allocateClient(uint8_t service);
    // Sends a request built with the given transaction and waits for its answer; nullopt (reported) on
    // no answer or a QMI error.
    std::optional<qmi::Frame> request(const char* what, const qmi::Bytes& frame, uint16_t transaction);

    uint16_t nextTransaction() { return static_cast<uint16_t>(++transaction_ % 0xfff + 1); }

private:
    MbimLink& link_;
    std::atomic<uint16_t> transaction_{0};
};

}  // namespace pcmodem
