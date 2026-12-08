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

export TARGET_ENABLE_CHECKELF=true

HELPER="${ANDROID_ROOT}/tools/extract-utils/extract_utils.sh"
if [ ! -f "${HELPER}" ]; then
    echo "Unable to find helper script at ${HELPER}"
    exit 1
fi
source "${HELPER}"

function vendor_imports() {
    cat <<EOT >>"$1"
		"device/xiaomi/onyx",
		"hardware/qcom-caf/sm8750",
		"hardware/qcom-caf/wlan",
		"hardware/xiaomi",
		"vendor/qcom/opensource/commonsys/display",
		"vendor/qcom/opensource/commonsys-intf/display",
		"vendor/qcom/opensource/dataservices",
		"vendor/qcom/opensource/display",
EOT
}

# Write filegroup modules for blobs tagged with FILEGROUP=<name>
function write_filegroups() {
    local NAME
    for NAME in $(grep -oP '(?<=;FILEGROUP=)[^;|]+' "$1" | LC_ALL=C sort -u); do
        printf 'filegroup {\n\tname: "%s",\n\tsrcs: [\n' "${NAME}" >>"${ANDROIDBP}"
        grep -E "^[^#].*;FILEGROUP=${NAME}([;|]|$)" "$1" | sed -E 's/^-//; s/[;|].*//; s/^[^:]*://' |
            LC_ALL=C sort | sed 's|.*|\t\t"proprietary/&",|' >>"${ANDROIDBP}"
        printf '\t],\n}\n\n' >>"${ANDROIDBP}"
    done
}

function lib_to_package_fixup_vendor_variants() {
    if [ "$2" != "vendor" ]; then
        return 1
    fi

    case "$1" in
        vendor.qti.diaghal-V1-ndk | \
            vendor.qti.diaghal@1.0 | \
            vendor.qti.hardware.wifidisplaysession_aidl-V1-ndk | \
            vendor.qti.ims.uceaidlservice-V1-ndk | \
            vendor.qti.ImsRtpService-V1-ndk | \
            vendor.qti.qccsyshal_aidl-V1-ndk | \
            vendor.qti.qccvndhal_aidl-V1-ndk)
            echo "${1}_vendor"
            ;;
        *)
            return 1
            ;;
    esac
}

function lib_to_package_fixup_proto() {
    case "$1" in
        libprotobuf-cpp-lite-4.25.8 | libprotobuf-cpp-full-4.25.8)
            echo "${1%-*}"
            ;;
        libprotobuf-cpp-lite-3.9.1 | libprotobuf-cpp-full-3.9.1 | \
            libprotobuf-cpp-lite-21.12 | libprotobuf-cpp-full-21.12 | \
            libprotobuf-cpp-lite | libprotobuf-cpp-full)
            if [ "$2" = "odm" ] || [ "$2" = "vendor" ]; then
                echo "$1-vendorcompat"
            else
                return 1
            fi
            ;;
        *)
            return 1
            ;;
    esac
}

function lib_to_package_fixup() {
    lib_to_package_fixup_clang_rt_ubsan_standalone "$1" ||
        lib_to_package_fixup_proto "$@" ||
        lib_to_package_fixup_vendor_variants "$@"
}

# Things extract_utils.sh doesn't write:
# - prebuilt apps never get dexpreopted
# - Hexagon (QDSP6) ELFs skip check_elf
# - REQUIRED= on libraries, not only on apps
function fix_blueprint() {
    LIST="$1" VENDOR_DIR="${ANDROID_ROOT}/${OUTDIR}" perl -0pi -e '
        our %required;
        BEGIN {
            local $/ = "\n";
            open(my $list, "<", $ENV{LIST}) or die "$ENV{LIST}: $!";
            while (my $line = <$list>) {
                next if $line =~ /^#/ || $line !~ /;REQUIRED=([^;|\s]+)/;
                my $req = $1;
                my ($dst) = $line =~ /^-?([^;|]+)/;
                $dst =~ s/^[^:]*://;
                next if $dst =~ /\.apk$/;
                (my $name = $dst) =~ s|.*/||;
                $name =~ s/\.so$//;
                $required{$name} = $req;
            }
        }

        sub is_qdsp6 {
            open(my $fh, "<", "$ENV{VENDOR_DIR}/$_[0]") or return 0;
            binmode($fh);
            seek($fh, 18, 0);
            read($fh, my $machine, 2);
            return unpack("v", $machine) == 164;
        }

        s|^(\w+) \{\n(.*?)^\}\n|
            my ($type, $body) = ($1, $2);
            if ($type eq "android_app_import" && $body !~ /\bdex_preopt:/) {
                $body .= "\tdex_preopt: {\n\t\tenabled: false,\n\t},\n";
            }
            if ($type =~ /^cc_prebuilt_/ && $body !~ /\bcheck_elf_files:/ &&
                $body =~ /srcs: \["([^"]+)"\]/ && is_qdsp6($1)) {
                # No deps, and bits come from the lib/lib64 path, not the ELF class
                my $arch = $body =~ m{/lib64/} ? "android_arm64" : "android_arm";
                $body =~ s/^\t\tandroid_arm(?:64)?: \{/\t\t$arch: {/m;
                $body =~ s/^\t\t\tshared_libs: .*\n//mg;
                $body .= "\tcheck_elf_files: false,\n";
            }
            my ($name) = $body =~ /^\tname: "([^"]+)"/m;
            if ($type =~ /^cc_prebuilt_/ && defined $name && $required{$name} && $body !~ /\brequired:/) {
                (my $req = $required{$name}) =~ s/,/", "/g;
                $body .= "\trequired: [\"$req\"],\n";
            }
            "$type {\n$body}\n"
        |gmse;
    ' "${ANDROIDBP}"
}

# extract_utils.sh names prebuilt_rfsa modules after the file stem, so
# activity.so and activity.napp_header collide. Name them after their path.
function fix_rfsa_module_names() {
    local MAP="${EXTRACT_TMP_DIR}/rfsa-names.txt" OLD NEW

    perl -0pi -e 's|prebuilt_rfsa \{\n\tname: "([^"]+)",(.*?)src: "proprietary/([^"]+)"|
        my $new = $3; $new =~ tr#/.#__#;
        print STDERR "$1 $new\n";
        "prebuilt_rfsa {\n\tname: \"$new\",$2src: \"proprietary/$3\""
    |gse' "${ANDROIDBP}" 2>"${MAP}"

    while read -r OLD NEW; do
        OLD="${OLD}" NEW="${NEW}" perl -0pi -e 's/^(\s+)\Q$ENV{OLD}\E( \\)?$/$1$ENV{NEW}$2/m' "${PRODUCTMK}"
    done <"${MAP}"
}

# Initialize the helper
setup_vendor "${DEVICE}" "${VENDOR}" "${ANDROID_ROOT}"

# Warning headers and guards
write_headers

# MAKE_COPY_RULE_ONLY blobs must stay PRODUCT_COPY_FILES even when they look like ELF packages
LIST="${EXTRACT_TMP_DIR}/proprietary-files.txt"
LIST_COPY_ONLY="${EXTRACT_TMP_DIR}/proprietary-files-copy-only.txt"
grep -v ';MAKE_COPY_RULE_ONLY' "${MY_DIR}/proprietary-files.txt" >"${LIST}"
grep ';MAKE_COPY_RULE_ONLY' "${MY_DIR}/proprietary-files.txt" >"${LIST_COPY_ONLY}" || true

write_makefiles "${LIST}"
TARGET_ENABLE_CHECKELF=false write_makefiles "${LIST_COPY_ONLY}"
write_filegroups "${MY_DIR}/proprietary-files.txt"
fix_rfsa_module_names
fix_blueprint "${MY_DIR}/proprietary-files.txt"

append_firmware_calls_to_makefiles "${MY_DIR}/proprietary-firmware.txt"

# Finish
write_footers
