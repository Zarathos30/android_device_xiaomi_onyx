/*
 * SPDX-FileCopyrightText: 2026 zenin1504
 * SPDX-License-Identifier: Apache-2.0
 */

#define LOG_TAG "misys"

#include "MiSys.h"

#include <android-base/file.h>
#include <android-base/logging.h>
#include <android-base/unique_fd.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>

#include <algorithm>
#include <cstring>

#include "MiSysPath.h"

namespace aidl::vendor::xiaomi::hardware::misys::common {

namespace {

using ::android::base::unique_fd;
using ::ndk::ScopedAStatus;

constexpr mode_t kFileMode = 0664;
constexpr mode_t kDirMode = 0775;

ScopedAStatus Errno(int err, const std::string& what) {
    LOG(ERROR) << what << ": " << strerror(err);
    return ScopedAStatus::fromServiceSpecificErrorWithMessage(err, what.c_str());
}

ScopedAStatus Denied(const std::string& path, const std::string& name) {
    LOG(ERROR) << "Path outside the camera directories: " << path << " " << name;
    return ScopedAStatus::fromExceptionCode(EX_SECURITY);
}

ScopedAStatus Unsupported() {
    return ScopedAStatus::fromExceptionCode(EX_UNSUPPORTED_OPERATION);
}

// Writes len bytes to path, replacing it, and makes it readable by the camera HAL.
ScopedAStatus WriteFile(const std::filesystem::path& path, const uint8_t* data, size_t len) {
    unique_fd fd(TEMP_FAILURE_RETRY(open(path.c_str(),
                                         O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC,
                                         kFileMode)));
    if (fd < 0) return Errno(errno, "open " + path.string());
    if (fchmod(fd.get(), kFileMode) != 0) return Errno(errno, "chmod " + path.string());
    if (!android::base::WriteFully(fd.get(), data, len)) {
        return Errno(errno, "write " + path.string());
    }
    return ScopedAStatus::ok();
}

// Maps the caller's shared memory, which must hold at least len bytes.
void* MapAshmem(const Ashmem& ashmem, int64_t len, int prot) {
    if (len < 0 || len > ashmem.size || ashmem.fd.get() < 0) {
        errno = EINVAL;
        return MAP_FAILED;
    }
    if (len == 0) return nullptr;
    return mmap(nullptr, len, prot, MAP_SHARED, ashmem.fd.get(), 0);
}

}  // namespace

#define RESOLVE_OR_DENY(var, path, name)               \
    const auto var = ::misys::ResolvePath(path, name); \
    if (!var) return Denied(path, name)

ScopedAStatus MiSys::DirListFiles(const std::string& path, std::vector<FileInfo>* _aidl_return) {
    RESOLVE_OR_DENY(dir, path, "");
    std::error_code ec;
    for (const auto& entry : std::filesystem::directory_iterator(*dir, ec)) {
        struct stat st;
        if (lstat(entry.path().c_str(), &st) != 0 || !S_ISREG(st.st_mode)) continue;
        _aidl_return->push_back({
                .name = entry.path().filename().string(),
                .mtime = st.st_mtime,
                .fileSize = st.st_size,
        });
    }
    if (ec) return Errno(ec.value(), "list " + dir->string());
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::EraseFileOrDirectory(const std::string& path, const std::string& name) {
    RESOLVE_OR_DENY(target, path, name);
    if (::misys::IsRoot(*target)) return Denied(path, name);
    std::error_code ec;
    std::filesystem::remove_all(*target, ec);
    if (ec) return Errno(ec.value(), "erase " + target->string());
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::MiSysReadFile(const std::string& path, const std::string& name,
                                   std::string* _aidl_return) {
    RESOLVE_OR_DENY(file, path, name);
    if (!android::base::ReadFileToString(file->string(), _aidl_return, /*follow_symlinks=*/false)) {
        return Errno(errno, "read " + file->string());
    }
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::MiSysWriteFile(const std::string& path, const std::string& name,
                                    const std::string& content, int32_t length, int8_t) {
    RESOLVE_OR_DENY(file, path, name);
    const size_t len = std::min(content.size(), static_cast<size_t>(std::max(length, 0)));
    return WriteFile(*file, reinterpret_cast<const uint8_t*>(content.data()), len);
}

ScopedAStatus MiSys::IsExists(const std::string& path, const std::string& name,
                              bool* _aidl_return) {
    const auto target = ::misys::ResolvePath(path, name);
    struct stat st;
    *_aidl_return = target && lstat(target->c_str(), &st) == 0;
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::MiSysCreateFolder(const std::string& path, const std::string& name) {
    return MiSysCreateFolderMode(path, name, kDirMode);
}

ScopedAStatus MiSys::MiSysReadBuffer(const std::string& path, const std::string& name,
                                     std::vector<uint8_t>* _aidl_return) {
    std::string data;
    if (auto status = MiSysReadFile(path, name, &data); !status.isOk()) return status;
    _aidl_return->assign(data.begin(), data.end());
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::MiSysWriteBuffer(const std::string& path, const std::string& name,
                                      const std::vector<uint8_t>& buffer, int64_t length) {
    RESOLVE_OR_DENY(file, path, name);
    const size_t len = std::min(buffer.size(), static_cast<size_t>(std::max<int64_t>(length, 0)));
    return WriteFile(*file, buffer.data(), len);
}

ScopedAStatus MiSys::SetVirtualCameraConfig(int32_t, int32_t, double, bool*) {
    return Unsupported();
}

ScopedAStatus MiSys::ConnectVirtualCamera(bool*) {
    return Unsupported();
}

ScopedAStatus MiSys::DisconnectVirtualCamera(bool*) {
    return Unsupported();
}

ScopedAStatus MiSys::OnFrameData(const std::vector<uint8_t>&, int32_t, bool*) {
    return Unsupported();
}

ScopedAStatus MiSys::RegisterVCameraCallback(const std::shared_ptr<IVCameraCallback>&) {
    return Unsupported();
}

ScopedAStatus MiSys::UnregisterVCameraCallback() {
    return Unsupported();
}

ScopedAStatus MiSys::GetFileSize(const std::string& path, const std::string& name,
                                 int64_t* _aidl_return) {
    RESOLVE_OR_DENY(file, path, name);
    struct stat st;
    if (lstat(file->c_str(), &st) != 0) return Errno(errno, "stat " + file->string());
    *_aidl_return = st.st_size;
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::MiSysSetProp(const std::string&, const std::string&) {
    return Unsupported();
}

ScopedAStatus MiSys::ReadFromFile(const Ashmem& ashmem, const std::string& path,
                                  const std::string& name) {
    RESOLVE_OR_DENY(file, path, name);
    std::string data;
    if (!android::base::ReadFileToString(file->string(), &data, /*follow_symlinks=*/false)) {
        return Errno(errno, "read " + file->string());
    }
    const int64_t len = std::min<int64_t>(data.size(), ashmem.size);
    void* mem = MapAshmem(ashmem, len, PROT_WRITE);
    if (mem == MAP_FAILED) return Errno(errno, "map ashmem for " + file->string());
    if (len > 0) {
        memcpy(mem, data.data(), len);
        munmap(mem, len);
    }
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::WriteToFile(const Ashmem& ashmem, const std::string& path,
                                 const std::string& name, int64_t length) {
    RESOLVE_OR_DENY(file, path, name);
    void* mem = MapAshmem(ashmem, length, PROT_READ);
    if (mem == MAP_FAILED) return Errno(errno, "map ashmem for " + file->string());
    auto status = WriteFile(*file, static_cast<const uint8_t*>(mem), length);
    if (length > 0) munmap(mem, length);
    return status;
}

ScopedAStatus MiSys::GetPartitionSize(const std::string&, const std::string&, int64_t*) {
    return Unsupported();
}

ScopedAStatus MiSys::MiSysCreateFolderMode(const std::string& path, const std::string& name,
                                           int32_t mode) {
    RESOLVE_OR_DENY(dir, path, name);
    if (mkdir(dir->c_str(), mode) != 0 && errno != EEXIST) {
        return Errno(errno, "mkdir " + dir->string());
    }
    // mkdir is masked by the umask, set the mode the caller asked for.
    if (chmod(dir->c_str(), mode) != 0) return Errno(errno, "chmod " + dir->string());
    return ScopedAStatus::ok();
}

ScopedAStatus MiSys::CopyFile(const std::string&, const std::string&) {
    return Unsupported();
}

}  // namespace aidl::vendor::xiaomi::hardware::misys::common
