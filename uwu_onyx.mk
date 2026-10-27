#
# SPDX-FileCopyrightText: The LineageOS Project
# SPDX-License-Identifier: Apache-2.0
#

# Inherit from those products. Most specific first.
$(call inherit-product, $(SRC_TARGET_DIR)/product/core_64_bit_only.mk)
$(call inherit-product, $(SRC_TARGET_DIR)/product/full_base_telephony.mk)

# uwuAOSP configuration
UWU_DEVICE_TYPE := phone
UWU_SUPPORTS_TELEPHONY := true
UWU_MAINTAINER := Zarathos30
UWU_BUILDTYPE := RELEASE
TARGET_SCREEN_WIDTH := 1080
PRODUCT_GMS_CLIENTID_BASE := android-xiaomi

# Inherit some common uwuAOSP stuff.
$(call inherit-product, vendor/uwu/config/common.mk)

# Inherit from onyx device
$(call inherit-product, device/xiaomi/onyx/device.mk)

PRODUCT_NAME := uwu_onyx
PRODUCT_DEVICE := onyx
PRODUCT_MANUFACTURER := Xiaomi
PRODUCT_BRAND := REDMI
PRODUCT_MODEL := 25053RT47C

PRODUCT_SYSTEM_NAME := onyx
PRODUCT_SYSTEM_DEVICE := onyx

PRODUCT_BUILD_PROP_OVERRIDES += \
    BuildDesc="onyx-user 17 CP2A.260605.016 OS4.0.4.0.XOLCNXM release-keys" \
    BuildFingerprint=Redmi/onyx/onyx:17/CP2A.260605.016/OS4.0.4.0.XOLCNXM:user/release-keys \
    DeviceName=$(PRODUCT_SYSTEM_DEVICE) \
    DeviceProduct=$(PRODUCT_SYSTEM_NAME)
