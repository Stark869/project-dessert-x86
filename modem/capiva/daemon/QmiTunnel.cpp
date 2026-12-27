#include "QmiTunnel.h"

#include "Report.h"

namespace pcmodem {

bool QmiTunnel::subscribeToIndications() {
    auto done = link_.command(mbim::kServiceBasicConnect, mbim::kCidDeviceServiceSubscribeList, true,
                              mbim::buildSubscribeListSet({{mbim::kServiceQmi, {mbim::kCidQmiMsg}}}), 5000);
    if (!done || done->status != mbim::kStatusSuccess) {
        report(Level::Warn, "qmi: indication subscription refused: %s",
               done ? mbim::describeStatus(done->status).c_str() : "no answer");
        return false;
    }
    return true;
}

std::optional<qmi::Frame> QmiTunnel::request(const char* what, const qmi::Bytes& frame, uint16_t transaction) {
    auto done = link_.command(mbim::kServiceQmi, mbim::kCidQmiMsg, true, frame, 8000);
    if (!done) {
        report(Level::Warn, "qmi: %s: no answer", what);
        return std::nullopt;
    }
    if (done->status != mbim::kStatusSuccess) {
        report(Level::Warn, "qmi: %s: MBIM says %s", what, mbim::describeStatus(done->status).c_str());
        return std::nullopt;
    }
    auto answer = qmi::parseFrame(done->info);
    if (!answer || !answer->isResponse || answer->transaction != (transaction & (answer->service == qmi::kServiceCtl ? 0xff : 0xffff))) {
        report(Level::Warn, "qmi: %s: answer is not the response (%zu bytes)", what, done->info.size());
        return std::nullopt;
    }
    auto error = qmi::findResultError(*answer);
    if (error && *error != 0) {
        report(Level::Warn, "qmi: %s: %s", what, qmi::describeError(*error).c_str());
        return std::nullopt;
    }
    return answer;
}

std::optional<uint8_t> QmiTunnel::allocateClient(uint8_t service) {
    uint16_t transaction = nextTransaction() & 0xff;
    if (transaction == 0) transaction = 1;
    auto answer = request("allocate client", qmi::buildAllocateClient(static_cast<uint8_t>(transaction), service), transaction);
    if (!answer) return std::nullopt;
    auto client = qmi::parseAllocatedClient(*answer, service);
    if (!client) report(Level::Warn, "qmi: allocate client: answer names no client for service 0x%02x", service);
    return client;
}

}  // namespace pcmodem
