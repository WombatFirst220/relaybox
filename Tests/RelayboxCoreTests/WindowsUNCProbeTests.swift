import Foundation
import XCTest
@testable import RelayboxCore

#if os(Windows)
/// Temporary probe: how Foundation treats network paths on the Windows runner.
final class WindowsUNCProbeTests: XCTestCase {
    func testProbeFoundationWithNetworkPaths() throws {
        let tempNative = PathRules.windowsNativePath(NSTemporaryDirectory())
        print("PROBE temp: \(tempNative)")
        let drive = String(tempNative.prefix(1))
        let rest = String(tempNative.dropFirst(2))
        let dir = "relaybox-probe-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: tempNative + "\\" + dir, withIntermediateDirectories: true)
        try Data("hallo".utf8).write(to: URL(fileURLWithPath: tempNative + "\\" + dir + "\\a.txt"))
        let candidates = [
            "\\\\localhost\\\(drive)$\(rest)\(dir)",
            "\\\\127.0.0.1\\\(drive)$\(rest)\(dir)",
            "\\\\?\\UNC\\localhost\\\(drive)$\(rest)\(dir)",
            "//localhost/\(drive)$\(rest.replacingOccurrences(of: "\\", with: "/"))\(dir)",
            "\\\\localhost\\\(drive)$\(rest)\(dir)\\sub\\..\\a.txt",
            "\\\\?\\\(tempNative)\(dir)",
        ]
        for raw in candidates {
            let url = URL(fileURLWithPath: raw)
            print("PROBE raw: \(raw)")
            print("PROBE   path: \(url.path)")
            print("PROBE   standardizedFileURL.path: \(url.standardizedFileURL.path)")
            print("PROBE   standardized.path: \(url.standardized.path)")
            print("PROBE   resolvingSymlinksInPath.path: \(url.resolvingSymlinksInPath().path)")
            print("PROBE   append x: \(url.appendingPathComponent("x").path)")
            print("PROBE   deleteLast: \(url.deletingLastPathComponent().path)")
            print("PROBE   pathComponents: \(url.pathComponents)")
            print("PROBE   reparse of path: \(URL(fileURLWithPath: url.path).path)")
            print("PROBE   NSString append: \((url.path as NSString).appendingPathComponent("x"))")
            var isDir: ObjCBool = false
            print("PROBE   exists(path): \(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)) dir \(isDir.boolValue)")
            print("PROBE   exists(raw): \(FileManager.default.fileExists(atPath: raw))")
            print("PROBE   contents: \(String(describing: try? FileManager.default.contentsOfDirectory(atPath: url.path)))")
            do {
                try Data("x".utf8).write(to: url.appendingPathComponent("w.txt"))
                print("PROBE   write: ok")
            } catch { print("PROBE   write: \(error)") }
        }
    }
}
#endif
