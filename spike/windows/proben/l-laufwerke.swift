// RF-35 (l): What `GetDriveTypeW` and `GetVolumeInformationW` say for the system drive, a `subst` drive and a network
// drive (arguments: further roots such as `R:\`, `S:\`), asked exactly like `PoolFile.windowsDriveInfo` (first
// `GetVolumePathNameW`). `QueryDosDeviceW` shows what a drive letter stands for (a `subst` drive: `\??\C:\…`). For RF-72.
import Foundation
import WinSDK

func wide(_ s: String) -> [WCHAR] { Array(s.utf16) + [0] }

let driveTypes: [UINT: String] = [0: "UNKNOWN", 1: "NO_ROOT_DIR", 2: "REMOVABLE", 3: "FIXED", 4: "REMOTE", 5: "CDROM", 6: "RAMDISK"]

var roots = ["C:\\", FileManager.default.temporaryDirectory.path]
roots.append(contentsOf: CommandLine.arguments.dropFirst())
for root in roots {
    var volume = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
    let found = GetVolumePathNameW(wide(root), &volume, DWORD(volume.count))
    guard found else {
        print("\(root): GetVolumePathNameW Fehler \(GetLastError())")
        continue
    }
    let volumeText = String(decodingCString: volume, as: UTF16.self)
    let type = GetDriveTypeW(volume)
    var label = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
    var fileSystem = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
    let named = GetVolumeInformationW(volume, &label, DWORD(label.count), nil, nil, nil, &fileSystem, DWORD(fileSystem.count))
    let information = named
        ? "Dateisystem „\(String(decodingCString: fileSystem, as: UTF16.self))“, Name „\(String(decodingCString: label, as: UTF16.self))“"
        : "GetVolumeInformationW Fehler \(GetLastError())"
    var target = [WCHAR](repeating: 0, count: 1024)
    let letter = String(volumeText.prefix(2))
    let length = QueryDosDeviceW(wide(letter), &target, DWORD(target.count))
    let device = length > 0 ? String(decodingCString: target, as: UTF16.self) : "QueryDosDeviceW Fehler \(GetLastError())"
    print("\(root) → Laufwerk „\(volumeText)“ · GetDriveTypeW \(type) (\(driveTypes[type] ?? "?")) · \(information) · \(letter) steht für „\(device)“")
}
