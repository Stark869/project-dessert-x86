// Host check of pc-modemd's ModemFinder (tools/test_modem_finder.sh): prints describeModem() for every modem found under
// SYSROOT/DEVROOT, the simulated sysfs the test builds.
#include <cstdio>
#include "../capiva/daemon/ModemFinder.h"
int main(int argc, char** argv) {
    if (argc != 3) { std::fprintf(stderr, "usage: finder SYSROOT DEVROOT\n"); return 2; }
    auto modems = pcmodem::findModems(argv[1], argv[2]);
    std::printf("modems %zu\n", modems.size());
    for (const auto& m : modems) for (const auto& line : pcmodem::describeModem(m)) std::printf("%s\n", line.c_str());
    return 0;
}
