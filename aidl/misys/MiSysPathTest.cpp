/*
 * SPDX-FileCopyrightText: 2026 zenin1504
 * SPDX-License-Identifier: Apache-2.0
 */

#include <gtest/gtest.h>

#include "MiSysPath.h"

using misys::IsRoot;
using misys::ResolvePath;

TEST(MiSysPath, AcceptsAllowedRoots) {
    EXPECT_EQ(ResolvePath("/data/vendor", "camera")->string(), "/data/vendor/camera");
    EXPECT_EQ(ResolvePath("/mnt/vendor/persist/camera/", "")->string(),
              "/mnt/vendor/persist/camera");
    EXPECT_EQ(ResolvePath("/data/vendor/camera/watermarks", "mivi_1.json")->string(),
              "/data/vendor/camera/watermarks/mivi_1.json");
    EXPECT_EQ(ResolvePath("/mnt/vendor/persist/camera/", "logo.png")->string(),
              "/mnt/vendor/persist/camera/logo.png");
}

TEST(MiSysPath, RejectsEscapes) {
    EXPECT_FALSE(ResolvePath("/data/vendor", "camera2"));
    EXPECT_FALSE(ResolvePath("/data/vendor/camera", "../wifi"));
    EXPECT_FALSE(ResolvePath("/data/vendor/camera/a", "../../x"));
    EXPECT_FALSE(ResolvePath("/data/vendor/camera", "/etc/passwd"));
    EXPECT_FALSE(ResolvePath("data/vendor/camera", "x"));
    EXPECT_FALSE(ResolvePath("", "x"));
    EXPECT_FALSE(ResolvePath("/mnt/vendor/persist", "camera_x"));
}

TEST(MiSysPath, DetectsRoots) {
    EXPECT_TRUE(IsRoot(*ResolvePath("/data/vendor/camera/", "")));
    EXPECT_FALSE(IsRoot(*ResolvePath("/data/vendor/camera", "a")));
}
