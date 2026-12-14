// SPDX-FileCopyrightText: 2026 zenin1504
// SPDX-License-Identifier: Apache-2.0

#define LOG_TAG "MiCameraUltraHdrShim"

#include <dlfcn.h>
#include <log/log.h>

#include <atomic>
#include <cstddef>
#include <cstdint>

namespace {

// Same layout as camera_metadata_ro_entry_t.
struct Entry {
    uint32_t index;
    uint32_t tag;
    uint8_t type;
    size_t count;
    const uint8_t* data;
};
static_assert(sizeof(Entry) == 32);

// The shared_ptr<MiMetadata> arguments arrive as a pointer to the caller's copy.
using IsUltraHdrEnabledFn = bool (*)(void* policy, int cameraId, void* meta);
using UpdateHdrSettingsFn = void (*)(void* policy, void* meta);
using FindFn = Entry (*)(const void* meta, const char* name);

constexpr char kIsUltraHdrEnabled[] =
        "_ZN6policy19DeviceSessionPolicy17isUltraHdrEnabledEiNSt3__110shared_ptrI10MiMetadataEE";
constexpr char kUpdateHdrSettings[] =
        "_ZN6policy19DeviceSessionPolicy17updateHdrSettingsENSt3__110shared_ptrI10MiMetadataEE";

// HDR mode from MiuiCamera's HDR toggle: 0 off, 1 on, 2 auto, -1 not seen yet.
std::atomic<int> gHdrMode{-1};

void* PolicyLib() {
    static void* lib = dlopen("libmicamera_hal_policy.so", RTLD_NOW | RTLD_NOLOAD);
    return lib;
}

FindFn Find() {
    static auto find = reinterpret_cast<FindFn>(dlsym(PolicyLib(), "_ZNK10MiMetadata4findEPKc"));
    return find;
}

}  // namespace

// Stock enables Ultra HDR without looking at the HDR toggle, so photos taken
// with HDR off still get a gain map. Capture requests don't carry the toggle
// (MiuiCamera sends xiaomi.hdr.enabled=0 on most shots, HDR on or not), so
// track the HDR mode the HAL itself caches from xiaomi.hdr.hdrChecker.status.
extern "C" void MiCameraUpdateHdrSettings(void* policy, void* meta) __asm__(
        "_ZN6policy19DeviceSessionPolicy17updateHdrSettingsENSt3__110shared_ptrI10MiMetadataEE");
extern "C" bool MiCameraIsUltraHdrEnabled(void* policy, int cameraId, void* meta) __asm__(
        "_ZN6policy19DeviceSessionPolicy17isUltraHdrEnabledEiNSt3__110shared_ptrI10MiMetadataEE");

extern "C" void MiCameraUpdateHdrSettings(void* policy, void* meta) {
    static auto orig = reinterpret_cast<UpdateHdrSettingsFn>(dlsym(PolicyLib(), kUpdateHdrSettings));

    const void* m = meta ? *static_cast<void* const*>(meta) : nullptr;
    if (m && Find()) {
        Entry e = Find()(m, "xiaomi.hdr.hdrChecker.status");
        if (e.count && e.data) {
            int mode = e.data[0];
            if (gHdrMode.exchange(mode) != mode) ALOGI("HDR mode %d", mode);
        }
    }

    if (!orig || orig == MiCameraUpdateHdrSettings) {
        ALOGE("original updateHdrSettings not found");
        return;
    }
    orig(policy, meta);
}

extern "C" bool MiCameraIsUltraHdrEnabled(void* policy, int cameraId, void* meta) {
    static auto orig = reinterpret_cast<IsUltraHdrEnabledFn>(dlsym(PolicyLib(), kIsUltraHdrEnabled));
    static bool logged = [] {
        ALOGI("hooked isUltraHdrEnabled (orig=%p find=%p)", orig, Find());
        return true;
    }();
    (void)logged;

    if (!orig || orig == MiCameraIsUltraHdrEnabled) {
        ALOGE("original isUltraHdrEnabled not found");
        return false;
    }

    bool enabled = orig(policy, cameraId, meta);
    if (enabled && gHdrMode.load() == 0) {
        ALOGV("HDR is off, disabling Ultra HDR");
        return false;
    }
    return enabled;
}
