// pc-modemd: the one root process that owns a laptop's built-in LTE/GNSS modem (see the device README,
// "Mobile data and GPS"). Run by init; "pc-modemd --probe" prints what it found and got.
#include <signal.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#include <cstdio>
#include <cstring>
#include <memory>

#include "Controller.h"
#include "Gps.h"
#include "Props.h"
#include "Report.h"
#include "Server.h"

namespace {

constexpr const char* kSocketPath = "/dev/socket/pc_modemd";
constexpr int kProbeGpsTimeoutMs = 90000;

pcmodem::Controller* gController = nullptr;

void onSignal(int) {
    if (gController) gController->stop();
}

// Sends one request to the running daemon and prints its answer; false when no daemon answers.
bool askRunningDaemon(const char* request) {
    int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0) return false;
    sockaddr_un address{};
    address.sun_family = AF_UNIX;
    std::strncpy(address.sun_path, kSocketPath, sizeof address.sun_path - 1);
    if (connect(fd, reinterpret_cast<sockaddr*>(&address), sizeof address) < 0) {
        close(fd);
        return false;
    }
    std::fprintf(stderr, "pc-modemd: asking the running daemon (a GNSS test can take up to 100 s)...\n");
    std::string command = std::string(request) + "\n";
    if (write(fd, command.data(), command.size()) < 0) {
        close(fd);
        return false;
    }
    char buffer[4096];
    ssize_t n;
    while ((n = read(fd, buffer, sizeof buffer)) > 0) std::fwrite(buffer, 1, static_cast<size_t>(n), stdout);
    close(fd);
    return true;
}

int runStandaloneProbe() {
    std::fprintf(stderr, "pc-modemd: no daemon is running; probing the modem from here\n");
    pcmodem::setEcho(true);
    pcmodem::GpsManager gps({});
    pcmodem::Controller controller(gps, true);
    controller.probe();
    return 0;
}

int runDaemon() {
    signal(SIGPIPE, SIG_IGN);
    pcmodem::Server server;
    pcmodem::GpsManager gps({
            [&server](const std::string& line) { server.broadcast(line); },
            [&server](const std::string& state) {
                pcmodem::writeProp("vendor.pc.modem.gps", state);
                server.broadcast("!gps " + state);
            },
    });
    pcmodem::Controller controller(gps, false);
    gController = &controller;
    signal(SIGTERM, onSignal);
    signal(SIGINT, onSignal);

    pcmodem::Server::Handlers handlers;
    handlers.onGpsWanted = [&gps](bool isWanted) { gps.setWanted(isWanted); };
    handlers.onReport = [] { return pcmodem::collectReport(); };
    handlers.onProbe = [&gps] {
        pcmodem::report(pcmodem::Level::Info, "probe requested: running the GNSS strategies");
        gps.runProbe(kProbeGpsTimeoutMs);
        return pcmodem::collectReport();
    };
    if (!server.start(kSocketPath, handlers)) return 1;
    pcmodem::report(pcmodem::Level::Info, "pc-modemd started");
    controller.run();
    pcmodem::report(pcmodem::Level::Info, "pc-modemd stopped");
    server.stop();
    return 0;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc > 1 && std::strcmp(argv[1], "--probe") == 0) {
        return askRunningDaemon("PROBE") ? 0 : runStandaloneProbe();
    }
    if (argc > 1 && std::strcmp(argv[1], "--report") == 0) {
        return askRunningDaemon("REPORT") ? 0 : (std::fprintf(stderr, "pc-modemd: no daemon is running\n"), 1);
    }
    if (argc > 1) {
        std::fprintf(stderr, "usage: pc-modemd [--probe | --report]\n");
        return 2;
    }
    return runDaemon();
}
