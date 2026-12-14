#!/bin/bash
#
# SPDX-FileCopyrightText: 2016 The CyanogenMod Project
# SPDX-FileCopyrightText: 2017-2024 The LineageOS Project
# SPDX-License-Identifier: Apache-2.0
#

set -e

DEVICE=onyx
VENDOR=xiaomi

# Load extract_utils and do some sanity checks
MY_DIR="${BASH_SOURCE%/*}"
if [[ ! -d "${MY_DIR}" ]]; then MY_DIR="${PWD}"; fi
MY_DIR="$(cd "${MY_DIR}" && pwd)"

ANDROID_ROOT="${MY_DIR}/../../.."

export PATCHELF_VERSION=0_18
export TARGET_ENABLE_CHECKELF=true
export TARGET_DISABLE_XML_FIXING=true

HELPER="${MY_DIR}/extract-utils/extract_utils.sh"
if [ ! -f "${HELPER}" ]; then
    echo "Unable to find helper script at ${HELPER}"
    exit 1
fi
source "${HELPER}"

FULLY_DEODEXED=1

# Default to sanitizing the vendor folder before extraction
CLEAN_VENDOR=true

ONLY_FIRMWARE=
KANG=
SECTION=

while [ "${#}" -gt 0 ]; do
    case "${1}" in
        --only-firmware)
            ONLY_FIRMWARE=true
            ;;
        -n | --no-cleanup)
            CLEAN_VENDOR=false
            ;;
        -k | --kang)
            KANG="--kang"
            ;;
        -s | --section)
            SECTION="${2}"
            shift
            CLEAN_VENDOR=false
            ;;
        *)
            SRC="${1}"
            ;;
    esac
    shift
done

if [ -z "${SRC}" ]; then
    SRC="adb"
fi

# A name that fits is patched in place (NUL padded), so the ELF layout
# stays untouched; longer ones use patchelf.
function replace_needed() {
    local FILE="${1}" FROM="${2}" TO="${3}"
    if [ "${#FROM}" -ge "${#TO}" ]; then
        FROM="${FROM}" TO="${TO}" perl -0777 -pi -e \
            's/$ENV{FROM}/$ENV{TO} . ("\0" x (length($ENV{FROM}) - length($ENV{TO})))/ge' "${FILE}"
    else
        "${PATCHELF}" --replace-needed "${FROM}" "${TO}" "${FILE}"
    fi
}

# Rewrite every "mov w0, #0x100" in the given symbols to "mov w0, #0xd30",
# since the size of GraphicBuffer changed from 0x100 to 0xd30.
function blob_fixup_graphic_buffer_size() {
    local FILE="${1}"
    shift
    local SYMBOLS
    SYMBOLS=$(IFS=,; echo "${*}")

    "${OBJDUMP}" --disassemble-symbols="${SYMBOLS}" "${FILE}" |
        awk 'NF >= 6 && $3 == "mov" && $4 == "w0," && $5 == "#0x100" { sub(":", "", $1); print $1 }' |
        while read -r OFFSET; do
            printf '\x00\xa6\x81\x52' | dd of="${FILE}" bs=1 seek=$((16#${OFFSET})) conv=notrunc status=none
        done
}

# Replace the first match of a hex byte pattern ("??" matches any byte).
# shortcut: patterns containing 0a can't match (grep is line based), use a different anchor if one ever needs it.
function sig_replace() {
    local FILE="${1}" PATTERN="" OFFSET
    local BYTE
    for BYTE in ${2}; do
        if [ "${BYTE}" = "??" ]; then PATTERN+="."; else PATTERN+="\\x${BYTE}"; fi
    done
    OFFSET=$(LC_ALL=C grep -obUaP "${PATTERN}" "${FILE}" | head -n1 | cut -d: -f1)
    [ -n "${OFFSET}" ] || return 0
    printf "$(sed 's/ *\([0-9a-fA-F]\{2\}\)/\\x\1/g' <<<"${3}")" |
        dd of="${FILE}" bs=1 seek="${OFFSET}" conv=notrunc status=none
}

# Only decode what the patches touch, revert patches that are already
# applied, then apply them all.
function apktool_patch() {
    local APK_PATH="${1}"
    local PATCHES_PATH="${MY_DIR}/${2}"
    local PATCHES AFFECTED UNPACK_ARGS=(--no-res --no-src)
    PATCHES=$(find "${PATCHES_PATH}" -maxdepth 1 -name '*.patch' | LC_ALL=C sort)
    AFFECTED=$(while IFS= read -r PATCH; do
        git --work-tree /dev/null apply --numstat "${PATCH}" | cut -f3
    done <<<"${PATCHES}")

    if grep -qE '^(res/|AndroidManifest\.xml$)' <<<"${AFFECTED}"; then
        UNPACK_ARGS=("${UNPACK_ARGS[@]/--no-res/}")
    fi
    if grep -q '^smali' <<<"${AFFECTED}"; then
        UNPACK_ARGS=("${UNPACK_ARGS[@]/--no-src/}")
    fi

    local TMP_DIR
    TMP_DIR=$(mktemp -dp "${EXTRACT_TMP_DIR}")
    "${JAVA}" -jar "${APKTOOL}" d "${APK_PATH}" -o "${TMP_DIR}" -f ${UNPACK_ARGS[@]}

    (
        set -e
        cd "${TMP_DIR}"
        git init -q
        git -c user.name=extract -c user.email=extract@localhost commit -q --allow-empty -m 'Initial commit'
        while IFS= read -r FILE; do
            [ -e "${FILE}" ] && git add -- "${FILE}"
        done <<<"${AFFECTED}"
        git -c user.name=extract -c user.email=extract@localhost commit -q --allow-empty -m 'Base'

        while IFS= read -r PATCH; do
            if git apply --reverse "${PATCH}" 2>/dev/null; then
                git add -A -- $(git --work-tree /dev/null apply --numstat "${PATCH}" | cut -f3)
                git -c user.name=extract -c user.email=extract@localhost commit -q -m "Revert: ${PATCH}"
            fi
        done < <(tac <<<"${PATCHES}")

        while IFS= read -r PATCH; do
            echo "Applying patch ${PATCH}"
            git apply --reject "${PATCH}"
            git add -A -- $(git --work-tree /dev/null apply --numstat "${PATCH}" | cut -f3)
            git -c user.name=extract -c user.email=extract@localhost commit -q -m "Apply: ${PATCH}"
        done <<<"${PATCHES}"
    ) || return 1

    "${JAVA}" -jar "${APKTOOL}" b "${TMP_DIR}" -o "${APK_PATH}"
    "${STRIPZIP}" "${APK_PATH}"
}

# extract_firmware() runs simg2img on anything file(1) calls "Android ...",
# which breaks on pvmfw.img (a boot image), so copy dump images as is.
function extract_firmware_from_dir() {
    local OUTPUT_DIR="${ANDROID_ROOT}/${OUTDIR}/radio"
    local IMG FILE

    if [ "${CLEAN_VENDOR}" = true ]; then
        rm -rf "${OUTPUT_DIR:?}"
    fi
    mkdir -p "${OUTPUT_DIR}"

    echo "Extracting firmware in ${1} from ${2}:"
    for IMG in $(grep -vE '^(#|[[:space:]]*$)' "${1}" | sed -E 's/[;|].*//; s/^[^:]*://'); do
        printf '  - %s\n' "radio/${IMG}"
        for FILE in "${2}/${IMG}" "${2}/radio/${IMG}" ""; do
            [ -f "${FILE}" ] && break
        done
        if [ -z "${FILE}" ]; then
            colored_echo red "    !! ${IMG}: file not found in source"
            continue
        fi
        cp "${FILE}" "${OUTPUT_DIR}/${IMG}"
        chmod 644 "${OUTPUT_DIR}/${IMG}"
    done
}

function blob_fixup() {
    case "${1}" in
        odm/bin/hw/vendor.xiaomi.hw.touchfeature-service | \
            odm/lib64/libadaptivehdr.so | \
            odm/lib64/libcolortempmode.so | \
            odm/lib64/libdither.so | \
            odm/lib64/libflatmode.so | \
            odm/lib64/libhistprocess.so | \
            odm/lib64/libmiBrightness.so | \
            odm/lib64/libmiSensorCtrl.so | \
            odm/lib64/libpaperMode.so | \
            odm/lib64/librhytheyecare.so | \
            odm/lib64/libsdr2hdr.so | \
            odm/lib64/libsre.so | \
            odm/lib64/libtruetone.so | \
            odm/lib64/libvideomode.so | \
            vendor/lib64/hw/camera.qcom.so | \
            vendor/lib64/libgnss.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.hardware.sensors-V2-ndk.so" "android.hardware.sensors-V3-ndk.so"
            ;;
        odm/bin/hw/vendor.xiaomi.sensor.citsensorservice.aidl)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.hardware.graphics.common-V5-ndk.so" "android.hardware.graphics.common-V7-ndk.so"
            replace_needed "${2}" "android.hardware.sensors-V2-ndk.so" "android.hardware.sensors-V3-ndk.so"
            replace_needed "${2}" "libtinyxml2.so" "libtinyxml2-v34.so"
            ;;
        odm/etc/camera/enhance_motiontuning.xml | \
            odm/etc/camera/motiontuning.xml)
            [ "$2" = "" ] && return 0
            sed -i "s/xml=version/xml version/g" "${2}"
            ;;
        odm/lib64/anc.hal.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libion.so" "${2}"
            ;;
        odm/lib64/camera/components/com.mi.node.tsskinbeautifier.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                ChiNodeEntry
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.anchor.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineawbideal.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineb2y.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineformatconvertor.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinehdrraw2y.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineheic.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinei2y.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinejpeg.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinemfnr.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinemlawb.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinetintless.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlinetintlesshdr.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineyuvreprocess.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.offlineyuvsplit.so | \
            odm/lib64/libmiXmlParser.so | \
            vendor/bin/hw/vendor.qti.camera.provider-service_64 | \
            vendor/bin/hw/vendor.qti.hardware.display.composer-service | \
            vendor/bin/poweropt-service | \
            vendor/lib64/libaodoptfeature.so | \
            vendor/lib64/libapengine.so | \
            vendor/lib64/libaudiocloudctrl.so | \
            vendor/lib64/libcamxcoreutils.so | \
            vendor/lib64/libcamxods.so | \
            vendor/lib64/liblearningmodule.so | \
            vendor/lib64/libmicamera_aidl_provider.so | \
            vendor/lib64/libpowercore.so | \
            vendor/lib64/libpsmoptfeature.so | \
            vendor/lib64/libsdmclient.so | \
            vendor/lib64/libsimulation.so | \
            vendor/lib64/libstandbyfeature.so | \
            vendor/lib64/soundfx/libquasar.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libtinyxml2.so" "libtinyxml2-v34.so"
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.beautydeformation.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN23BeautyDeformationPlugin13processBufferEP11ImageParamsS1_S1_NSt3__110shared_ptrI10MiMetadataEES1_S1_
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.filter.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN12FilterPlugin14processRequestEP18ProcessRequestInfo
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.gainmap.so | \
            odm/lib64/camera/plugins/com.xiaomi.plugin.jpegrAggr.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libultrahdr.so" "libultrahdr_prebuilt.so"
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.skinbeautifierpreview.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN27SkinBeautifierPreviewPlugin13processBufferEP11ImageParamsS1_NSt3__110shared_ptrI10MiMetadataEEP18ProcessRequestInfo
            ;;
        odm/lib64/camera/plugins/com.xiaomi.plugin.tsskinbeautifier.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN20SkinBeautifierPlugin13processBufferEP11ImageParamsS1_NSt3__110shared_ptrI10MiMetadataEES1_S1_
            ;;
        odm/lib64/hw/displayfeature.default.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.hardware.sensors-V2-ndk.so" "android.hardware.sensors-V3-ndk.so"
            replace_needed "${2}" "libtinyxml2.so" "libtinyxml2-v34.so"
            ;;
        odm/lib64/libAncHumanPreviewBokeh.so | \
            odm/lib64/libMiEmojiEffect.so | \
            odm/lib64/libMiVideoFilter.so | \
            odm/lib64/libTrueSight.so | \
            odm/lib64/libwa_widelens_undistort.so | \
            vendor/lib64/libMiPhotoFilter.so)
            [ "$2" = "" ] && return 0
            for SYMBOL in AHardwareBuffer_allocate AHardwareBuffer_describe AHardwareBuffer_isSupported \
                AHardwareBuffer_lock AHardwareBuffer_lockPlanes AHardwareBuffer_release AHardwareBuffer_unlock; do
                "${PATCHELF}" --clear-symbol-version "${SYMBOL}" "${2}"
            done
            ;;
        odm/lib64/libaudioroute_ext.so | \
            vendor/lib64/libagm.so | \
            vendor/lib64/libar-pal.so | \
            vendor/lib64/libmcs.so | \
            vendor/lib64/libmikaraoke.so | \
            vendor/lib64/libtiantongpal.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libaudioroute.so" "libaudioroute-v34.so"
            ;;
        system/lib64/libcamera_algoup_jni.xiaomi.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libgui_shim_miuicamera.so" "${2}"
            sig_replace "${2}" "08 AD 40 F9" "08 A9 40 F9"
            ;;
        system/lib64/libcamera_mianode_jni.xiaomi.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libgui_shim_miuicamera.so" "${2}"
            ;;
        system/lib64/libmicampostproc_client.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --remove-needed "libhidltransport.so" "${2}"
            ;;
        system/priv-app/MiuiCamera/MiuiCamera.apk)
            [ "$2" = "" ] && return 0
            apktool_patch "${2}" "miuicamera/patches"
            ;;
        system_ext/etc/vintf/manifest/vendor.qti.qesdsys.service.xml)
            [ "$2" = "" ] && return 0
            perl -0pi -e 's/^.*?(?=<manifest)//s' "${2}"
            ;;
        vendor/bin/system_dlkm_modprobe.sh)
            [ "$2" = "" ] && return 0
            sed -i 's|for kernel_ver_dir in ${system_dlkm_dir}/\*;|for kernel_ver_dir in ${system_dlkm_dir} ${system_dlkm_dir}/*;|g' "${2}"
            ;;
        vendor/etc/media_codecs_tuna_v0.xml)
            [ "$2" = "" ] && return 0
            sed -i -E '/media_codecs_(google_audio|google_c2|google_telephony|google_video|vendor_audio)/d' "${2}"
            ;;
        vendor/etc/seccomp_policy/qesdksec.policy)
            [ "$2" = "" ] && return 0
            grep -q "^lseek:" "${2}" || echo "lseek: 1" >> "${2}"
            ;;
        vendor/etc/sensors/hals.conf)
            [ "$2" = "" ] && return 0
            sed -i '/vl53l8/d' "${2}"
            sed -i 's/sensors\.qsh\.so/sensors.qsh_wrapper.so/g' "${2}"
            ;;
        vendor/lib64/android.hardware.bluetooth.audio-impl_prebuilt.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libbluetooth_audio_session_aidl.so" "libbluetooth_audio_session_aidl_prebuilt.so"
            ;;
        vendor/lib64/camera/components/com.qti.node.dewarp.so | \
            vendor/lib64/hw/com.qti.chi.override.so | \
            vendor/lib64/libcamximageformatutils.so | \
            vendor/lib64/libchifeature2.so | \
            vendor/lib64/libqvrservice.so | \
            vendor/lib64/vendor.qti.hardware.camera.offlinecamera-service-impl.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.hardware.graphics.allocator-V1-ndk.so" "android.hardware.graphics.allocator-V2-ndk.so"
            ;;
        vendor/lib64/libswspatializeraidl_ext.so | \
            vendor/lib64/soundfx/libdlbvolaidl.so | \
            vendor/lib64/soundfx/libhwdapaidl.so | \
            vendor/lib64/soundfx/libmiwndnsprocessingaidl.so | \
            vendor/lib64/soundfx/libspatializeraidl.so | \
            vendor/lib64/soundfx/libswgamedapaidl.so | \
            vendor/lib64/soundfx/libswspatializeraidl.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libaudio_aidl_conversion_common_ndk.so" "libaudio_aidl_conversion_common_ndk_prebuilt.so"
            replace_needed "${2}" "android.media.audio.common.types-V6-ndk.so" "android.media.audio.common.types-V6-ndk_prebuilt.so"
            ;;
        vendor/lib64/hw/android.hardware.bluetooth.audio_sw.so | \
            vendor/lib64/libaudio_aidl_conversion_common_ndk_prebuilt.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.media.audio.common.types-V6-ndk.so" "android.media.audio.common.types-V6-ndk_prebuilt.so"
            ;;
        vendor/lib64/hw/libaudioeffecthal.qti.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.media.audio.common.types-V6-ndk.so" "android.media.audio.common.types-V3-ndk.so"
            replace_needed "${2}" "libtinyxml2.so" "libtinyxml2-v34.so"
            ;;
        vendor/lib64/libVoiceSdk.so | \
            vendor/lib64/libcapiv2uvvendor.so | \
            vendor/lib64/liblistensoundmodel2vendor.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libtensorflowlite_c.so" "libtensorflowlite_c_vendor.so"
            ;;
        vendor/lib64/libaudioserviceexampleimpl.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libaudioutils_shim.so" "${2}"
            replace_needed "${2}" "android.hardware.bluetooth.audio-impl.so" "android.hardware.bluetooth.audio-impl_prebuilt.so"
            replace_needed "${2}" "libbluetooth_audio_session_aidl.so" "libbluetooth_audio_session_aidl_prebuilt.so"
            replace_needed "${2}" "libaudio_aidl_conversion_common_ndk.so" "libaudio_aidl_conversion_common_ndk_prebuilt.so"
            replace_needed "${2}" "android.media.audio.common.types-V6-ndk.so" "android.media.audio.common.types-V3-ndk.so"
            ;;
        vendor/lib64/libcameraopt.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libprocessgroup_shim.so" "${2}"
            ;;
        vendor/lib64/libcom.xiaomi.grallocutils.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _Z21allocateGraphicBufferjjim \
                _Z29createGraphicBufferFromHandlejjimjPK13native_handle \
                _ZN12GrallocUtils19createGrallocBufferEjjimjPK13native_handleP16GrallocBufHandle
            ;;
        vendor/lib64/libcom.xiaomi.mawutils.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN18MAWBufferAllocator18AllocGraphicBufferEjjijPPcRi
            ;;
        vendor/lib64/libgpu_tonemapper.so)
            [ "$2" = "" ] && return 0
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN15EGLImageWrapper4wrapEPKv
            ;;
        vendor/lib64/libmicamera_hal_core.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libtinyxml2.so" "libtinyxml2-v34.so"
            blob_fixup_graphic_buffer_size "${2}" \
                _ZN5mihal11ImageBufferC2EjjimNSt3__112basic_stringIcNS1_11char_traitsIcEENS1_9allocatorIcEEEE \
                _ZN5mihal11ImageBufferC2EjjimPK13native_handle \
                _ZN5mihal7SessionC2ERKNS0_10CreateInfoE \
                _ZN5mihal12StreamWraper14requestBuffersEjRNSt3__16vectorIPNS_18StreamBufferWraperENS1_9allocatorIS4_EEEE \
                _ZThn8_N5mihal12VendorCamera19getStreamByStreamIdEi
            ;;
        vendor/lib64/libmicamera_hal_policy.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libmicamera_uhdr_shim.so" "${2}"
            ;;
        vendor/lib64/libqcodec2_core.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libcodec2_shim.so" "${2}"
            replace_needed "${2}" "android.hardware.graphics.common-V5-ndk.so" "android.hardware.graphics.common-V7-ndk.so"
            ;;
        vendor/lib64/libqcrilNrVoiceModule.so)
            [ "$2" = "" ] && return 0
            sig_replace "${2}" "a1 00 80 52 22" "a1 00 80 52 02"
            ;;
        system_ext/lib64/libwfddisplayconfig.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "vendor.qti.hardware.display.config-V16-ndk.so" "vendor.qti.hardware.display.config-V12-ndk.so"
            ;;
        vendor/lib64/libqti-perfd.so | \
            vendor/lib64/libwfddisplayconfig_vendor.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "vendor.qti.hardware.display.config-V5-ndk.so" "vendor.qti.hardware.display.config-V12-ndk.so"
            ;;
        system_ext/lib64/libwfdservice.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.media.audio.common.types-V4-cpp.so" "android.media.audio.common.types-V5-cpp.so"
            ;;
        vendor/lib64/libultrahdr_prebuilt.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "libjpegdecoder.so" "libjpegdecoder_prebuilt.so"
            replace_needed "${2}" "libjpegencoder.so" "libjpegencoder_prebuilt.so"
            ;;
        vendor/lib64/libwfdmmsrc_proprietary.so)
            [ "$2" = "" ] && return 0
            replace_needed "${2}" "android.media.audio.common.types-V2-ndk.so" "android.media.audio.common.types-V3-ndk.so"
            ;;
        vendor/lib64/vendor.libdpmframework.so)
            [ "$2" = "" ] && return 0
            "${PATCHELF}" --add-needed "libhidlbase_shim.so" "${2}"
            ;;
        *)
            return 1
            ;;
    esac

    return 0
}

function blob_fixup_dry() {
    blob_fixup "$1" ""
}

# Initialize the helper
setup_vendor "${DEVICE}" "${VENDOR}" "${ANDROID_ROOT}" false "${CLEAN_VENDOR}"

# The MiuiCamera patches are made with apktool 2.9.3
export APKTOOL="${MY_DIR}/extract-utils/apktool.jar"

if [ -z "${ONLY_FIRMWARE}" ]; then
    extract "${MY_DIR}/proprietary-files.txt" "${SRC}" "${KANG}" --section "${SECTION}"
fi

if [ -z "${SECTION}" ]; then
    if [ -d "${SRC}" ]; then
        extract_firmware_from_dir "${MY_DIR}/proprietary-firmware.txt" "${SRC}"
    else
        extract_firmware "${MY_DIR}/proprietary-firmware.txt" "${SRC}"
    fi
fi

"${MY_DIR}/setup-makefiles.sh"
