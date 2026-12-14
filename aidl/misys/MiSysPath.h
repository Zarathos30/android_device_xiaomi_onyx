/*
 * SPDX-FileCopyrightText: 2026 zenin1504
 * SPDX-License-Identifier: Apache-2.0
 */

#pragma once

#include <filesystem>
#include <optional>
#include <string>

namespace misys {

// Directories the camera app shares with the camera HAL, nothing else is reachable.
inline constexpr const char* kAllowedRoots[] = {
        "/data/vendor/camera",
        "/mnt/vendor/persist/camera",
};

/**
 * Joins a directory and an entry name the way MiuiCamera passes them and returns the
 * normalized path, or nothing if it leaves the allowed roots.
 */
inline std::optional<std::filesystem::path> ResolvePath(const std::string& dir,
                                                        const std::string& name) {
    if (dir.empty() || dir.front() != '/') return std::nullopt;

    std::filesystem::path path = std::filesystem::path(dir) / name;
    path = path.lexically_normal();
    // "dir/" normalizes to a trailing empty element, drop it so roots compare equal.
    if (!path.has_filename() && path.has_parent_path()) path = path.parent_path();

    for (const char* root : kAllowedRoots) {
        const std::filesystem::path rel = path.lexically_relative(root);
        if (!rel.empty() && *rel.begin() != "..") return path;
    }
    return std::nullopt;
}

inline bool IsRoot(const std::filesystem::path& path) {
    for (const char* root : kAllowedRoots) {
        if (path == root) return true;
    }
    return false;
}

}  // namespace misys
