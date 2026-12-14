//
// SPDX-FileCopyrightText: 2026 zenin1504
// SPDX-License-Identifier: Apache-2.0
//

package vendor.xiaomi.hardware.misys.common;

import vendor.xiaomi.hardware.misys.common.Ashmem;
import vendor.xiaomi.hardware.misys.common.FileInfo;
import vendor.xiaomi.hardware.misys.common.IVCameraCallback;

@VintfStability
interface IMiSysImpl {
    // The order sets the transaction codes, keep it in sync with the stock interface.
    FileInfo[] DirListFiles(String path);
    void EraseFileOrDirectory(String path, String name);
    String MiSysReadFile(String path, String name);
    void MiSysWriteFile(String path, String name, String content, int length, byte flag);
    boolean IsExists(String path, String name);
    void MiSysCreateFolder(String path, String name);
    byte[] MiSysReadBuffer(String path, String name);
    void MiSysWriteBuffer(String path, String name, in byte[] buffer, long length);
    boolean SetVirtualCameraConfig(int width, int height, double fps);
    boolean ConnectVirtualCamera();
    boolean DisconnectVirtualCamera();
    boolean OnFrameData(in byte[] data, int length);
    void RegisterVCameraCallback(IVCameraCallback callback);
    void UnregisterVCameraCallback();
    long GetFileSize(String path, String name);
    void MiSysSetProp(String key, String value);
    void ReadFromFile(in Ashmem ashmem, String path, String name);
    void WriteToFile(in Ashmem ashmem, String path, String name, long length);
    long GetPartitionSize(String path, String name);
    void MiSysCreateFolderMode(String path, String name, int mode);
    void CopyFile(String src, String dst);
}
