// RF-35 (k), way 2: `CfGetSyncRootInfoByPath` straight from the WinSDK module (`cfapi.h`, linked with cldapi.lib).
// Whether this builds at all is the answer to „lässt es sich aus Swift aufrufen“ – run-spike.ps1 notes a failed build.
import Foundation
import WinSDK

func wide(_ s: String) -> [WCHAR] { Array(s.utf16) + [0] }
func hex(_ value: Int32) -> String { "0x" + String(UInt32(bitPattern: value), radix: 16) }

for folder in [FileManager.default.temporaryDirectory.path, "C:\\"] {
    var buffer = [UInt8](repeating: 0, count: 4 + 2 * 256 * 2)
    var returned: DWORD = 0
    let result = buffer.withUnsafeMutableBytes { raw in
        wide(folder).withUnsafeBufferPointer {
            CfGetSyncRootInfoByPath($0.baseAddress, CF_SYNC_ROOT_INFO_PROVIDER, raw.baseAddress, DWORD(raw.count), &returned)
        }
    }
    print("\(folder): \(result == 0 ? "S_OK" : hex(result))")
}
