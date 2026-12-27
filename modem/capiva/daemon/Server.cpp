#include "Server.h"

#include <fcntl.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>
#include <map>

#ifdef __ANDROID__
#include <cutils/sockets.h>
#endif

#include "Report.h"

namespace pcmodem {

namespace {

constexpr size_t kMaxPending = 512;

int takeControlSocket(const std::string& path) {
#ifdef __ANDROID__
    // init made and bound the socket (pc-modemd.rc); listening is ours to do.
    int controlFd = android_get_control_socket("pc_modemd");
    if (controlFd >= 0) {
        listen(controlFd, 4);
        return controlFd;
    }
#endif
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return -1;
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    std::strncpy(address.sun_path, path.c_str(), sizeof address.sun_path - 1);
    unlink(path.c_str());
    if (bind(fd, reinterpret_cast<sockaddr*>(&address), sizeof address) < 0 || listen(fd, 4) < 0) {
        close(fd);
        return -1;
    }
    chmod(path.c_str(), 0660);
    return fd;
}

void writeAll(int fd, const std::string& text) {
    size_t done = 0;
    while (done < text.size()) {
        ssize_t n = send(fd, text.data() + done, text.size() - done, MSG_NOSIGNAL);
        if (n <= 0) return;
        done += static_cast<size_t>(n);
    }
}

}  // namespace

bool Server::start(const std::string& path, Handlers handlers) {
    handlers_ = std::move(handlers);
    path_ = path;
    listenFd_ = takeControlSocket(path);
    if (listenFd_ < 0 || pipe2(wakeFds_, O_CLOEXEC | O_NONBLOCK) < 0) {
        report(Level::Error, "cannot serve %s: %s", path.c_str(), std::strerror(errno));
        return false;
    }
    fcntl(listenFd_, F_SETFL, fcntl(listenFd_, F_GETFL) | O_NONBLOCK);
    thread_ = std::thread([this] { serve(); });
    return true;
}

void Server::stop() {
    isStopping_ = true;
    if (wakeFds_[1] >= 0) {
        char byte = 0;
        (void)!write(wakeFds_[1], &byte, 1);
    }
    if (thread_.joinable()) thread_.join();
    for (int* fd : {&listenFd_, &wakeFds_[0], &wakeFds_[1]}) {
        if (*fd >= 0) close(*fd);
        *fd = -1;
    }
}

void Server::broadcast(const std::string& line) {
    std::lock_guard<std::mutex> lock(lock_);
    std::string text = line + "\n";
    for (Client& client : clients_) {
        if (client.fd < 0) continue;
        ssize_t n = send(client.fd, text.data(), text.size(), MSG_DONTWAIT | MSG_NOSIGNAL);
        if (n != static_cast<ssize_t>(text.size())) {
            close(client.fd);
            client.fd = -1;  // the poll loop removes it and updates the wanted state
        }
    }
}

void Server::updateWanted() {
    bool isWanted = false;
    {
        std::lock_guard<std::mutex> lock(lock_);
        clients_.erase(std::remove_if(clients_.begin(), clients_.end(), [](const Client& c) { return c.fd < 0; }),
                       clients_.end());
        for (const Client& client : clients_) isWanted = isWanted || client.isGpsOn;
        if (isWanted == isWanted_) return;
        isWanted_ = isWanted;
    }
    if (handlers_.onGpsWanted) handlers_.onGpsWanted(isWanted);
}

void Server::answerAsync(int fd, std::function<std::string()> makeText) {
    std::thread([fd, makeText = std::move(makeText)] {
        writeAll(fd, makeText ? makeText() : std::string());
        close(fd);
    }).detach();
}

void Server::serve() {
    while (!isStopping_) {
        std::vector<pollfd> waiting = {{listenFd_, POLLIN, 0}, {wakeFds_[0], POLLIN, 0}};
        {
            std::lock_guard<std::mutex> lock(lock_);
            for (const Client& client : clients_) waiting.push_back({client.fd, POLLIN, 0});
        }
        if (poll(waiting.data(), waiting.size(), 1000) < 0 && errno != EINTR) break;
        if (isStopping_) break;

        if (waiting[0].revents & POLLIN) {
            int fd = accept4(listenFd_, nullptr, nullptr, SOCK_CLOEXEC);
            if (fd >= 0) {
                std::lock_guard<std::mutex> lock(lock_);
                Client client;
                client.fd = fd;
                clients_.push_back(client);
            }
        }
        for (size_t i = 2; i < waiting.size(); ++i) {
            if (!(waiting[i].revents & (POLLIN | POLLHUP | POLLERR))) continue;
            char buffer[256];
            ssize_t n = recv(waiting[i].fd, buffer, sizeof buffer, MSG_DONTWAIT);
            std::lock_guard<std::mutex> lock(lock_);
            auto found = std::find_if(clients_.begin(), clients_.end(),
                                      [&](const Client& c) { return c.fd == waiting[i].fd; });
            if (found == clients_.end()) continue;
            if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) {
                close(found->fd);
                found->fd = -1;
                continue;
            }
            if (n < 0) continue;
            found->pending.append(buffer, static_cast<size_t>(n));
            size_t end;
            while ((end = found->pending.find('\n')) != std::string::npos && found->fd >= 0) {
                std::string command = found->pending.substr(0, end);
                found->pending.erase(0, end + 1);
                if (command == "GPS ON") found->isGpsOn = true;
                else if (command == "GPS OFF") found->isGpsOn = false;
                else if (command == "REPORT" || command == "PROBE") {
                    // A one-shot request: its own thread answers, so a slow probe stalls nobody.
                    int fd = found->fd;
                    found->fd = -1;
                    answerAsync(fd, command == "PROBE" ? handlers_.onProbe : handlers_.onReport);
                }
            }
            if (found->pending.size() > kMaxPending) found->pending.clear();
        }
        updateWanted();
    }
    std::lock_guard<std::mutex> lock(lock_);
    for (Client& client : clients_) {
        if (client.fd >= 0) close(client.fd);
    }
    clients_.clear();
}

}  // namespace pcmodem
