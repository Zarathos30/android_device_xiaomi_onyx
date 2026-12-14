// SPDX-FileCopyrightText: 2026 zenin1504
// SPDX-License-Identifier: Apache-2.0

#define LOG_TAG "MiCameraUltraHdrShim"

#include <dlfcn.h>
#include <log/log.h>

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

using IsUltraHdrEnabledFn = bool (*)(void* policy, int cameraId, void* meta);
using FindFn = Entry (*)(const void* meta, const char* name);

constexpr char kIsUltraHdrEnabled[] =
        "_ZN6policy19DeviceSessionPolicy17isUltraHdrEnabledEiNSt3__110shared_ptrI10MiMetadataEE";

// Returns the first byte of a tag, or -1 when it isn't set.
int ByteTag(FindFn find, const void* meta, const char* name) {
    Entry e = find(meta, name);
    return e.count && e.data ? e.data[0] : -1;
}

}  // namespace

// Stock enables Ultra HDR without looking at the HDR toggle, so photos taken
// with HDR off still get a gain map. Turn it off when MiuiCamera sends HDR off
// and auto HDR off for the request.
// `meta` points at the caller's std::shared_ptr<MiMetadata>.
extern "C" bool MiCameraIsUltraHdrEnabled(void* policy, int cameraId, void* meta) __asm__(
        "_ZN6policy19DeviceSessionPolicy17isUltraHdrEnabledEiNSt3__110shared_ptrI10MiMetadataEE");

extern "C" bool MiCameraIsUltraHdrEnabled(void* policy, int cameraId, void* meta) {
    static void* lib = dlopen("libmicamera_hal_policy.so", RTLD_NOW | RTLD_NOLOAD);
    static auto orig = reinterpret_cast<IsUltraHdrEnabledFn>(dlsym(lib, kIsUltraHdrEnabled));
    static auto find = reinterpret_cast<FindFn>(dlsym(lib, "_ZNK10MiMetadata4findEPKc"));
    static bool logged = [] {
        ALOGI("hooked isUltraHdrEnabled (orig=%p find=%p)", orig, find);
        return true;
    }();
    (void)logged;

    if (!orig || orig == MiCameraIsUltraHdrEnabled) {
        ALOGE("original isUltraHdrEnabled not found");
        return false;
    }

    bool enabled = orig(policy, cameraId, meta);
    const void* m = meta ? *static_cast<void* const*>(meta) : nullptr;
    if (!enabled || !find || !m) return enabled;

    if (ByteTag(find, m, "xiaomi.hdr.enabled") == 0 &&
        ByteTag(find, m, "xiaomi.hdr.hdrChecker.enabled") <= 0) {
        ALOGV("HDR is off, disabling Ultra HDR");
        return false;
    }
    return enabled;
}
