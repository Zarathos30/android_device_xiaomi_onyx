//
// SPDX-FileCopyrightText: 2026 zenin1504
// SPDX-License-Identifier: Apache-2.0
//

package vendor.xiaomi.hardware.misys.common;

@VintfStability
parcelable Ashmem {
    ParcelFileDescriptor fd;
    long size;
}
