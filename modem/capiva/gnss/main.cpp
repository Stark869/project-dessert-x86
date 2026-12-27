// android.hardware.gnss-service.pc: the GNSS HAL of LineageOS for PCs (see Gnss.h).
#include <android-base/logging.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>

#include "Gnss.h"

using aidl::android::hardware::gnss::Gnss;

namespace {
constexpr char kDaemonSocket[] = "/dev/socket/pc_modemd";
}

int main() {
    android::base::SetDefaultTag("pc-gnss");
    ABinderProcess_setThreadPoolMaxThreadCount(1);
    ABinderProcess_startThreadPool();

    auto gnss = ndk::SharedRefBase::make<Gnss>(kDaemonSocket);
    const std::string instance = std::string(Gnss::descriptor) + "/default";
    if (AServiceManager_addService(gnss->asBinder().get(), instance.c_str()) != STATUS_OK) {
        LOG(ERROR) << "cannot register " << instance;
        return 1;
    }
    ABinderProcess_joinThreadPool();
    return 1;
}
