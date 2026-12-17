// RF-35 (k), way 1: `CfGetSyncRootInfoByPath` (cldapi.dll) looked up at run time (`LoadLibraryW`/`GetProcAddress`) – works
// even when `cfapi.h` isn't part of the WinSDK module. Expected for a folder outside every sync folder: an error code,
// no crash. Way 2 (the header) is k-cfapi-direkt.swift. For RF-41/RF-72.
import Foundation
import WinSDK

func wide(_ s: String) -> [WCHAR] { Array(s.utf16) + [0] }
func hex(_ value: Int32) -> String { "0x" + String(UInt32(bitPattern: value), radix: 16) }

typealias CfGetSyncRootInfoByPathFunction = @convention(c) (
    UnsafePointer<WCHAR>?, Int32, UnsafeMutableRawPointer?, DWORD, UnsafeMutablePointer<DWORD>?
) -> Int32
let syncRootInfoProvider: Int32 = 2  // CF_SYNC_ROOT_INFO_PROVIDER

guard let library = LoadLibraryW(wide("cldapi.dll")) else {
    print("LoadLibraryW(cldapi.dll) Fehler \(GetLastError())")
    exit(0)
}
guard let address = GetProcAddress(library, "CfGetSyncRootInfoByPath") else {
    print("GetProcAddress(CfGetSyncRootInfoByPath) Fehler \(GetLastError())")
    exit(0)
}
let function = unsafeBitCast(address, to: CfGetSyncRootInfoByPathFunction.self)
print("cldapi.dll geladen, CfGetSyncRootInfoByPath gefunden")

var folders = [FileManager.default.temporaryDirectory.path, "C:\\", ProcessInfo.processInfo.environment["USERPROFILE"] ?? "C:\\Users"]
if let oneDrive = ProcessInfo.processInfo.environment["OneDrive"] { folders.append(oneDrive) }
for folder in folders {
    // CF_SYNC_ROOT_PROVIDER_INFO: ProviderStatus (4 bytes), ProviderName[256], ProviderVersion[256] (WCHAR)
    var buffer = [UInt8](repeating: 0, count: 4 + 2 * 256 * 2)
    var returned: DWORD = 0
    let result = buffer.withUnsafeMutableBytes { raw in
        wide(folder).withUnsafeBufferPointer { function($0.baseAddress, syncRootInfoProvider, raw.baseAddress, DWORD(raw.count), &returned) }
    }
    if result == 0 {
        let name = buffer.withUnsafeBytes { raw -> String in
            let units = (0..<256).map { raw.load(fromByteOffset: 4 + 2 * $0, as: UInt16.self) }.prefix { $0 != 0 }
            return String(decoding: units, as: UTF16.self)
        }
        print("\(folder): S_OK · Anbieter „\(name)“ (\(returned) Bytes)")
    } else {
        print("\(folder): \(hex(result)) (0x80070186 = ERROR_CLOUD_FILE_NOT_UNDER_SYNC_ROOT)")
    }
}
