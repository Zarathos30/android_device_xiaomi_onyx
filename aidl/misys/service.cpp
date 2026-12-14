/*
 * SPDX-FileCopyrightText: 2026 zenin1504
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "misys"

#include <android-base/logging.h>
#include <android/binder_manager.h>
#include <android/binder_process.h>

#include "MiSys.h"

using aidl::vendor::xiaomi::hardware::misys::common::MiSys;

int main() {
    ABinderProcess_setThreadPoolMaxThreadCount(0);

    auto misys = ndk::SharedRefBase::make<MiSys>();
    const std::string instance = std::string(MiSys::descriptor) + "/default";
    if (AServiceManager_addService(misys->asBinder().get(), instance.c_str()) != STATUS_OK) {
        LOG(FATAL) << "Failed to register " << instance;
    }

    ABinderProcess_joinThreadPool();
    return EXIT_FAILURE;  // should not be reached
}
