// What a modem needs before its MBIM channel answers, for the modules whose firmware is left half set up
// after the kernel binds them. Each quirk names the modem it is for (USB id and driver); others are left alone.
#pragma once

#include <string>

#include "ModemFinder.h"

namespace pcmodem {

// Runs every quirk that matches this modem, each one logged. Called before every MBIM open. sysRoot is only
// different in the host checks.
void applyModemQuirks(const ModemInfo& modem, const std::string& sysRoot = "/sys");

}  // namespace pcmodem
