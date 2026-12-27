#include "MbimLink.h"

#include <fcntl.h>
#include <linux/ioctl.h>
#include <poll.h>
#include <sys/ioctl.h>
#include <unistd.h>

#include <cerrno>
#include <chrono>
#include <cstring>

#include "Report.h"

namespace pcmodem {

namespace {

// <linux/usb/cdc-wdm.h>: the largest message the device takes, in a __u16.
#define PC_IOCTL_WDM_MAX_COMMAND _IOR('H', 0xA0, unsigned short)
constexpr size_t kDefaultMax = 4096;

}  // namespace

bool MbimLink::open(const std::string& device) {
    close();
    fd_ = ::open(device.c_str(), O_RDWR | O_NONBLOCK | O_CLOEXEC);
    if (fd_ < 0) {
        report(Level::Error, "cannot open %s: %s", device.c_str(), std::strerror(errno));
        return false;
    }
    unsigned short max = 0;
    maxMessage_ = ioctl(fd_, PC_IOCTL_WDM_MAX_COMMAND, &max) == 0 && max >= 64 ? max : kDefaultMax;
    isBroken_ = false;
    isStopping_ = false;
    reader_ = std::thread([this] { readLoop(); });

    uint32_t transaction = nextTransaction();
    auto answer = transact(mbim::buildOpen(transaction, static_cast<uint32_t>(maxMessage_)), transaction, 5000);
    auto status = answer ? mbim::parseSimpleDone(*answer) : std::nullopt;
    if (!status || *status != mbim::kStatusSuccess) {
        report(Level::Error, "MBIM open on %s failed: %s", device.c_str(),
               status ? mbim::describeStatus(*status).c_str() : "no answer");
        close();
        return false;
    }
    report(Level::Info, "MBIM open on %s (max message %zu bytes)", device.c_str(), maxMessage_);
    return true;
}

void MbimLink::close() {
    if (fd_ < 0 && !reader_.joinable()) return;
    if (isAlive()) {
        // The device closes its session with CLOSE; a broken one has nobody to answer.
        uint32_t transaction = nextTransaction();
        transact(mbim::buildClose(transaction), transaction, 1000);
    }
    isStopping_ = true;
    if (reader_.joinable()) reader_.join();
    if (fd_ >= 0) ::close(fd_);
    fd_ = -1;
    std::lock_guard<std::mutex> lock(lock_);
    pending_.clear();
}

void MbimLink::setIndicationHandler(IndicationHandler handler) {
    std::lock_guard<std::mutex> lock(handlerLock_);
    handler_ = std::move(handler);
}

std::optional<mbim::CommandDone> MbimLink::command(const mbim::Uuid& service, uint32_t cid, bool isSet,
                                                   const mbim::Bytes& info, int timeoutMs) {
    uint32_t transaction = nextTransaction();
    auto answer = transact(mbim::buildCommand(transaction, service, cid, isSet, info), transaction, timeoutMs);
    if (!answer) return std::nullopt;
    auto header = mbim::parseHeader(answer->data(), answer->size());
    if (header && header->type != mbim::kCommandDone) {
        report(Level::Warn, "MBIM function error for cid %u: %s", cid,
               mbim::describeStatus(mbim::parseErrorCode(*answer).value_or(0)).c_str());
        return std::nullopt;
    }
    return mbim::parseCommandDone(*answer);
}

std::optional<mbim::Bytes> MbimLink::transact(const mbim::Bytes& message, uint32_t transaction, int timeoutMs) {
    if (fd_ < 0 || isBroken_) return std::nullopt;
    {
        std::lock_guard<std::mutex> lock(lock_);
        pending_[transaction] = Pending{};
    }
    {
        std::lock_guard<std::mutex> lock(writeLock_);
        pollfd waiting{fd_, POLLOUT, 0};
        bool isWritten = poll(&waiting, 1, 2000) > 0 &&
                         ::write(fd_, message.data(), message.size()) == static_cast<ssize_t>(message.size());
        if (!isWritten) {
            report(Level::Warn, "MBIM write failed: %s", std::strerror(errno));
            std::lock_guard<std::mutex> lock(lock_);
            pending_.erase(transaction);
            return std::nullopt;
        }
    }
    std::unique_lock<std::mutex> lock(lock_);
    bool isAnswered = answered_.wait_for(lock, std::chrono::milliseconds(timeoutMs), [&] {
        return pending_[transaction].isDone || isBroken_;
    });
    Pending result = std::move(pending_[transaction]);
    pending_.erase(transaction);
    if (!isAnswered || !result.isDone) return std::nullopt;
    return std::move(result.message);
}

void MbimLink::readLoop() {
    mbim::Bytes buffer(maxMessage_ + 64);
    while (!isStopping_) {
        pollfd waiting{fd_, POLLIN, 0};
        int ready = poll(&waiting, 1, 300);
        if (ready < 0 && errno == EINTR) continue;
        bool isGone = ready > 0 && (waiting.revents & (POLLERR | POLLHUP | POLLNVAL));
        if (ready > 0 && (waiting.revents & POLLIN)) {
            ssize_t n = ::read(fd_, buffer.data(), buffer.size());
            if (n > 0) {
                dispatchAll(mbim::Bytes(buffer.begin(), buffer.begin() + n));
                continue;
            }
            isGone = n == 0 || (errno != EAGAIN && errno != EINTR);
        }
        if (isGone) {
            report(Level::Warn, "MBIM node is gone");
            isBroken_ = true;
            std::lock_guard<std::mutex> lock(lock_);
            answered_.notify_all();
            return;
        }
    }
}

// A node hands over one message per read, but a stream-like one (a test pty) can join several.
void MbimLink::dispatchAll(const mbim::Bytes& data) {
    size_t at = 0;
    while (at < data.size()) {
        auto header = mbim::parseHeader(data.data() + at, data.size() - at);
        if (!header || header->length < 12 || at + header->length > data.size()) return;
        dispatch(mbim::Bytes(data.begin() + at, data.begin() + at + header->length));
        at += header->length;
    }
}

void MbimLink::dispatch(const mbim::Bytes& message) {
    auto header = mbim::parseHeader(message.data(), message.size());
    if (!header || header->length > message.size()) return;
    if (header->type == mbim::kIndicateStatus) {
        IndicationHandler handler;
        {
            std::lock_guard<std::mutex> lock(handlerLock_);
            handler = handler_;
        }
        auto indication = mbim::parseIndication(message);
        if (handler && indication) handler(*indication);
        return;
    }
    std::lock_guard<std::mutex> lock(lock_);
    auto waiting = pending_.find(header->transaction);
    if (waiting == pending_.end()) return;
    waiting->second.message = message;
    waiting->second.isDone = true;
    answered_.notify_all();
}

}  // namespace pcmodem
