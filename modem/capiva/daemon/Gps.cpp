#include "Gps.h"

#include <poll.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <chrono>
#include <map>

#include "Nmea.h"
#include "QmiTunnel.h"
#include "Report.h"
#include "SerialPort.h"

namespace pcmodem {

namespace {

using namespace std::chrono_literals;

constexpr int kMaxLoggedLines = 8;
constexpr auto kRetryAfterFailure = 60s;

std::string printable(const std::string& text, size_t limit = 72) {
    std::string out;
    for (char c : text) {
        if (out.size() >= limit) {
            out += "...";
            break;
        }
        out.push_back(c == '\r' || c == '\n' ? ' ' : (c >= 0x20 && c < 0x7f ? c : '?'));
    }
    return out;
}

// What a strategy works with: the open serial ports, the MBIM channel and the way out of NMEA lines.
class GpsContext {
public:
    GpsContext(const ModemInfo& modem, MbimLink* link, const GpsManager::Callbacks& callbacks)
        : modem(modem), link(link), callbacks_(callbacks) {
        for (const ModemPort& port : modem.ports) {
            auto serial = std::make_unique<SerialPort>();
            if (serial->open(port.device)) ports.push_back(std::move(serial));
        }
    }

    const ModemInfo& modem;
    MbimLink* link;
    std::vector<std::unique_ptr<SerialPort>> ports;
    std::map<SerialPort*, bool> atAnswers;
    std::string stopTarget;  // what the running strategy needs to stop the engine

    void onLine(const std::string& line, const std::string& source) {
        if (!nmea::isNmeaLine(line)) return;
        int seen = ++sentences_;
        if (seen <= kMaxLoggedLines) report(Level::Info, "gps: nmea from %s: %s", source.c_str(), printable(line).c_str());
        if (callbacks_.onNmea) callbacks_.onNmea(line);
    }

    void onText(const std::string& text, const std::string& source) {
        for (const std::string& line : nmea::LineSplitter().feed(text.data(), text.size())) onLine(line, source);
    }

    int sentenceCount() const { return sentences_; }

    // Reads every port for up to ms; the sentences go out as they come.
    void pump(int ms) {
        std::vector<pollfd> waiting;
        for (auto& port : ports) waiting.push_back({port->fd(), POLLIN, 0});
        if (waiting.empty()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(ms));
            return;
        }
        if (poll(waiting.data(), waiting.size(), ms) <= 0) return;
        for (size_t i = 0; i < waiting.size(); ++i) {
            if (!(waiting[i].revents & POLLIN)) continue;
            char buffer[1024];
            ssize_t n = ::read(waiting[i].fd, buffer, sizeof buffer);
            if (n <= 0) continue;
            for (const std::string& line : splitters_[ports[i].get()].feed(buffer, static_cast<size_t>(n))) {
                onLine(line, ports[i]->path());
            }
        }
    }

    // True when a sentence arrived within ms.
    bool waitForNmea(int ms) {
        int before = sentences_;
        auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(ms);
        while (std::chrono::steady_clock::now() < until && sentences_ == before) pump(100);
        return sentences_ > before;
    }

    // Ports that answer AT with OK; asked once.
    std::vector<SerialPort*> findAtPorts() {
        std::vector<SerialPort*> found;
        for (auto& port : ports) {
            auto known = atAnswers.find(port.get());
            if (known == atAnswers.end()) {
                bool isAt = false;
                for (int attempt = 0; attempt < 2 && !isAt; ++attempt) {
                    port->drain();
                    port->write("AT\r");
                    std::string answer = port->readFor(700);
                    isAt = answer.find("OK") != std::string::npos;
                    onText(answer, port->path());
                }
                report(Level::Info, "gps: %s %s AT", port->path().c_str(), isAt ? "answers" : "does not answer");
                known = atAnswers.emplace(port.get(), isAt).first;
            }
            if (known->second) found.push_back(port.get());
        }
        return found;
    }

private:
    const GpsManager::Callbacks& callbacks_;
    std::atomic<int> sentences_{0};
    std::map<SerialPort*, nmea::LineSplitter> splitters_;
};

struct Recipe {
    std::vector<const char*> start;
    std::vector<const char*> stop;
};

struct Strategy {
    const char* name;
    bool (*start)(GpsContext&, const Recipe&);
    void (*stop)(GpsContext&, const Recipe&);
    Recipe recipe;
};

// A port that already streams NMEA (many modems do after power-up, or the firmware starts it).
bool startPassive(GpsContext& context, const Recipe&) { return context.waitForNmea(3000); }

// AT commands on each port that answers AT; the NMEA shows up on that or another port.
bool startAtCommands(GpsContext& context, const Recipe& recipe) {
    std::vector<SerialPort*> atPorts = context.findAtPorts();
    if (atPorts.empty()) {
        report(Level::Info, "gps: no port answers AT");
        return false;
    }
    for (SerialPort* port : atPorts) {
        bool isAccepted = true;
        for (const char* command : recipe.start) {
            port->drain();
            port->write(std::string(command) + "\r");
            std::string answer = port->readFor(1500);
            report(Level::Info, "gps: %s <- %s -> %s", port->path().c_str(), command, printable(answer).c_str());
            context.onText(answer, port->path());
            isAccepted = answer.find("ERROR") == std::string::npos && answer.find("OK") != std::string::npos;
            if (!isAccepted) break;
        }
        if (!isAccepted) continue;
        if (context.waitForNmea(5000)) {
            context.stopTarget = port->path();
            return true;
        }
        report(Level::Info, "gps: accepted on %s but no NMEA within 5 s", port->path().c_str());
        for (const char* command : recipe.stop) {
            port->write(std::string(command) + "\r");
            port->readFor(500);
        }
    }
    return false;
}

void stopAtCommands(GpsContext& context, const Recipe& recipe) {
    for (auto& port : context.ports) {
        if (port->path() != context.stopTarget) continue;
        for (const char* command : recipe.stop) {
            port->write(std::string(command) + "\r");
            port->readFor(500);
        }
    }
}

// A trigger text written to a port that does not speak AT (Sierra's NMEA port).
bool startRawWrite(GpsContext& context, const Recipe& recipe) {
    std::vector<SerialPort*> atPorts = context.findAtPorts();
    for (auto& port : context.ports) {
        if (std::find(atPorts.begin(), atPorts.end(), port.get()) != atPorts.end()) continue;
        for (const char* text : recipe.start) {
            report(Level::Info, "gps: %s <- %s", port->path().c_str(), text);
            port->write(std::string(text) + "\r\n");
        }
        if (context.waitForNmea(3000)) {
            context.stopTarget = port->path();
            return true;
        }
    }
    return false;
}

// QMI LOC over MBIM: the modem's own GNSS service, asked for NMEA reports. The sentences come back as
// QMI indications through MBIM, and the engine usually writes them to the NMEA port as well.
struct QmiSession {
    uint8_t client = 0;
    std::unique_ptr<QmiTunnel> tunnel;
};
QmiSession gQmi;

bool startQmiLoc(GpsContext& context, const Recipe&) {
    if (!context.link || !context.link->isAlive()) {
        report(Level::Info, "gps: qmi-loc-over-mbim needs the MBIM channel, which this modem does not have");
        return false;
    }
    gQmi.tunnel = std::make_unique<QmiTunnel>(*context.link);
    QmiTunnel& tunnel = *gQmi.tunnel;
    context.link->setIndicationHandler([&context](const mbim::Indication& indication) {
        if (indication.service != mbim::kServiceQmi) return;
        auto frame = qmi::parseFrame(indication.info);
        auto text = frame ? qmi::parseLocNmea(*frame) : std::nullopt;
        if (text) context.onText(*text, "qmi-loc");
    });
    if (!tunnel.subscribeToIndications()) report(Level::Warn, "gps: qmi: sentences will only come from the serial ports");
    auto client = tunnel.allocateClient(qmi::kServiceLoc);
    if (!client) return false;
    gQmi.client = *client;
    report(Level::Info, "gps: qmi: LOC client %u", gQmi.client);

    // The engine's mode and sentence types are a best effort; registering for NMEA and starting are not.
    uint16_t id = tunnel.nextTransaction();
    tunnel.request("set operation mode", qmi::buildLocSetOperationMode(gQmi.client, id), id);
    id = tunnel.nextTransaction();
    tunnel.request("set NMEA types", qmi::buildLocSetNmeaTypes(gQmi.client, id), id);
    id = tunnel.nextTransaction();
    if (!tunnel.request("register for NMEA", qmi::buildLocRegisterNmea(gQmi.client, id), id)) return false;
    id = tunnel.nextTransaction();
    if (!tunnel.request("start", qmi::buildLocStart(gQmi.client, id), id)) return false;
    return context.waitForNmea(8000);
}

void stopQmiLoc(GpsContext& context, const Recipe&) {
    if (gQmi.tunnel && context.link && context.link->isAlive()) {
        uint16_t id = gQmi.tunnel->nextTransaction();
        gQmi.tunnel->request("stop", qmi::buildLocStop(gQmi.client, id), id);
    }
    if (context.link) context.link->setIndicationHandler(nullptr);
    gQmi.tunnel.reset();
}

void stopNothing(GpsContext&, const Recipe&) {}

// In order: the cheapest and least intrusive first. Each row is one way some family of modems starts
// its engine; add a row for a new one. QMI LOC comes before listening: a Qualcomm modem's NMEA port
// streams empty sentences while its engine is off (the DW5829e: $GPGGA with no fix and no $GPGSV, #94),
// which listening took for a running engine. Without an MBIM channel QMI LOC gives up at once.
const std::array<Strategy, 10> kStrategies = {{
        {"qmi-loc-over-mbim", startQmiLoc, stopQmiLoc, {}},
        {"port-streams-nmea", startPassive, stopNothing, {}},
        {"at-quectel", startAtCommands, stopAtCommands, {{"AT+QGPS=1"}, {"AT+QGPSEND"}}},
        {"sierra-gps-start", startRawWrite, stopNothing, {{"$GPS_START"}, {"$GPS_STOP"}}},
        {"at-fibocom", startAtCommands, stopAtCommands, {{"AT+GTGPSPOWER=1"}, {"AT+GTGPSPOWER=0"}}},
        {"at-telit", startAtCommands, stopAtCommands, {{"AT$GPSP=1", "AT$GPSNMUN=2,1,1,1,1,1,1"}, {"AT$GPSP=0"}}},
        {"at-simcom", startAtCommands, stopAtCommands, {{"AT+CGPS=1"}, {"AT+CGPS=0"}}},
        {"at-ublox", startAtCommands, stopAtCommands, {{"AT+UGPS=1,0,127"}, {"AT+UGPS=0"}}},
        {"at-dollar-gps", startAtCommands, stopAtCommands, {{"AT$GPS=1"}, {"AT$GPS=0"}}},
        {"at-plus-gps", startAtCommands, stopAtCommands, {{"AT+GPS=1"}, {"AT+GPS=0"}}},
}};

}  // namespace

GpsManager::GpsManager(Callbacks callbacks) : callbacks_(std::move(callbacks)) {
    thread_ = std::thread([this] { loop(); });
}

GpsManager::~GpsManager() {
    {
        std::lock_guard<std::mutex> lock(lock_);
        isStopping_ = true;
    }
    changed_.notify_all();
    thread_.join();
}

void GpsManager::attach(const ModemInfo& modem, MbimLink* link) {
    {
        std::lock_guard<std::mutex> lock(lock_);
        modem_ = modem;
        link_ = link;
        isAttached_ = true;
    }
    changed_.notify_all();
}

void GpsManager::detach() {
    {
        std::lock_guard<std::mutex> lock(lock_);
        isAttached_ = false;
        link_ = nullptr;
    }
    changed_.notify_all();
}

void GpsManager::setWanted(bool isWanted) {
    report(Level::Info, "gps: %s by a client", isWanted ? "requested" : "released");
    {
        std::lock_guard<std::mutex> lock(lock_);
        isWanted_ = isWanted;
    }
    changed_.notify_all();
}

void GpsManager::runProbe(int timeoutMs) {
    std::unique_lock<std::mutex> lock(lock_);
    isProbing_ = true;
    changed_.notify_all();
    auto isDone = [this] { return state_.rfind("streaming", 0) == 0 || state_ == "failed" || !isAttached_; };
    changed_.wait_for(lock, std::chrono::milliseconds(timeoutMs), isDone);
    // Let the engine run a moment past the first sentence, so the report shows a few of them.
    changed_.wait_for(lock, 4s, [this] { return !isAttached_; });
    isProbing_ = false;
    changed_.notify_all();
    changed_.wait_for(lock, 10s, [this] { return state_ == "off" || !isAttached_; });
}

void GpsManager::setState(const std::string& state) {
    {
        std::lock_guard<std::mutex> lock(lock_);
        if (state_ == state) return;
        state_ = state;
    }
    report(Level::Info, "gps: state %s", state.c_str());
    if (callbacks_.onState) callbacks_.onState(state);
    changed_.notify_all();
}

void GpsManager::loop() {
    while (true) {
        {
            std::unique_lock<std::mutex> lock(lock_);
            changed_.wait(lock, [this] { return isStopping_ || isWorkRequested(); });
            if (isStopping_) return;
        }
        runSession();
    }
}

void GpsManager::runSession() {
    ModemInfo modem;
    MbimLink* link;
    {
        std::lock_guard<std::mutex> lock(lock_);
        modem = modem_;
        link = link_;
    }
    setState("starting");
    GpsContext context(modem, link, callbacks_);
    report(Level::Info, "gps: %zu serial port(s) open, %zu strategies to try", context.ports.size(), kStrategies.size());

    const Strategy* running = nullptr;
    for (const Strategy& strategy : kStrategies) {
        {
            std::lock_guard<std::mutex> lock(lock_);
            if (!isWorkRequested()) break;
        }
        report(Level::Info, "gps: trying %s", strategy.name);
        bool isStarted = strategy.start(context, strategy.recipe);
        report(Level::Info, "gps: %s %s", strategy.name, isStarted ? "gave NMEA sentences" : "gave nothing");
        if (isStarted) {
            running = &strategy;
            break;
        }
        strategy.stop(context, strategy.recipe);
    }

    if (running) {
        setState(std::string("streaming ") + running->name);
        while (true) {
            context.pump(300);
            std::lock_guard<std::mutex> lock(lock_);
            if (!isWorkRequested() || isStopping_) break;
        }
        running->stop(context, running->recipe);
        report(Level::Info, "gps: stopped %s after %d sentences", running->name, context.sentenceCount());
        setState("off");
        return;
    }

    bool isAnyRequest;
    {
        std::lock_guard<std::mutex> lock(lock_);
        isAnyRequest = isWorkRequested();
    }
    if (isAnyRequest) {
        report(Level::Warn, "gps: no strategy produced NMEA sentences; trying again in %lld s",
               static_cast<long long>(kRetryAfterFailure.count()));
        setState("failed");
        std::unique_lock<std::mutex> lock(lock_);
        changed_.wait_for(lock, kRetryAfterFailure, [this] { return isStopping_ || !isWorkRequested(); });
        if (!isWorkRequested()) {
            lock.unlock();
            setState("off");
        }
        return;
    }
    setState("off");
}

}  // namespace pcmodem
