// The MBIM control channel of one modem (/dev/cdc-wdmN): one reader thread matches answers to the
// transactions of any number of callers, so the data session and the GNSS engine can share the device
// without fighting over it.
#pragma once

#include <atomic>
#include <condition_variable>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>

#include "Mbim.h"

namespace pcmodem {

class MbimLink {
public:
    using IndicationHandler = std::function<void(const mbim::Indication&)>;

    MbimLink() = default;
    MbimLink(const MbimLink&) = delete;
    MbimLink& operator=(const MbimLink&) = delete;
    ~MbimLink() { close(); }

    // Opens the node and the MBIM session (OPEN, OPEN_DONE).
    bool open(const std::string& device);
    void close();
    // False once the node vanished or stopped answering.
    bool isAlive() const { return fd_ >= 0 && !isBroken_; }

    void setIndicationHandler(IndicationHandler handler);

    // One command and its COMMAND_DONE; nullopt on timeout, a broken link or a function error. The
    // MBIM status inside the answer is the caller's to read.
    std::optional<mbim::CommandDone> command(const mbim::Uuid& service, uint32_t cid, bool isSet,
                                             const mbim::Bytes& info, int timeoutMs = 15000);

private:
    struct Pending {
        bool isDone = false;
        mbim::Bytes message;
    };

    void readLoop();
    void dispatchAll(const mbim::Bytes& data);
    void dispatch(const mbim::Bytes& message);
    std::optional<mbim::Bytes> transact(const mbim::Bytes& message, uint32_t transaction, int timeoutMs);
    uint32_t nextTransaction() { return ++transaction_; }

    int fd_ = -1;
    size_t maxMessage_ = 4096;
    std::atomic<bool> isBroken_{false};
    std::atomic<bool> isStopping_{false};
    std::atomic<uint32_t> transaction_{0};
    std::thread reader_;
    std::mutex lock_;
    std::condition_variable answered_;
    std::map<uint32_t, Pending> pending_;
    std::mutex handlerLock_;
    IndicationHandler handler_;
    std::mutex writeLock_;
};

}  // namespace pcmodem
