// RF-35 (a): What Foundation makes of Windows paths – the form of `URL(fileURLWithPath:).path` and friends.
// Throwaway probe (spike/windows); each probe is a program of its own, so one that doesn't build spoils no other.
import Foundation

let samples = ["C:\\Users\\a", "C:/Users/a", "C:\\Users\\a\\", "\\\\srv\\frei\\p", "/c/Users/a", "relativ\\x"]
for sample in samples {
    let url = URL(fileURLWithPath: sample)
    let native = url.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? "nil" }
    print("„\(sample)“ → path „\(url.path)“ · standardizedFileURL.path „\(url.standardizedFileURL.path)“"
          + " · appendingPathComponent(\"x\").path „\(url.appendingPathComponent("x").path)“"
          + " · withUnsafeFileSystemRepresentation „\(native)“ · absoluteString „\(url.absoluteString)“")
}
let temp = FileManager.default.temporaryDirectory
print("temporaryDirectory.path „\(temp.path)“ · lastPathComponent „\(temp.lastPathComponent)“")
print("currentDirectoryPath „\(FileManager.default.currentDirectoryPath)“")
print("homeDirectoryForCurrentUser.path „\(FileManager.default.homeDirectoryForCurrentUser.path)“")
print("NSHomeDirectory() „\(NSHomeDirectory())“")
print("(\"~/x\" as NSString).expandingTildeInPath „\(("~/x" as NSString).expandingTildeInPath)“")
let environment = ProcessInfo.processInfo.environment
for name in ["HOME", "USERPROFILE", "LOCALAPPDATA", "APPDATA", "OneDrive", "PATHEXT", "ComSpec"] {
    print("\(name) = „\(environment[name] ?? "(nicht gesetzt)")“")
}
print("operatingSystemVersionString „\(ProcessInfo.processInfo.operatingSystemVersionString)“")
