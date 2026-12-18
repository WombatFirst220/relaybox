import Foundation
import RelayboxCore
#if canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
#endif

/// Sets environment variables for one test and puts the old values back in `restore()`. `setenv` (Windows:
/// `_putenv_s`) acts on the whole process: use it only in tests that don't run in parallel with others in the same
/// process.
final class TestEnvironment {
    private var saved: [String: String?] = [:]

    func set(_ name: String, _ value: String?) {
        if !saved.keys.contains(name) { saved[name] = ProcessInfo.processInfo.environment[name] }
        Self.setVariable(name, value)
    }

    /// Sets (or with nil removes) one environment variable of this process. Windows: `_putenv_s`; an empty value
    /// removes the variable there – Windows knows no empty environment variables.
    static func setVariable(_ name: String, _ value: String?) {
        #if os(Windows)
        _ = _putenv_s(name, value ?? "")
        #else
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
        #endif
    }

    /// True when the tests run as root (Linux containers): root reads files without rights. Never under Windows.
    static var runsAsRoot: Bool {
        #if os(Windows)
        return false
        #else
        return getuid() == 0
        #endif
    }

    /// True when taking away the rights of a file (`posixPermissions` 0) makes it unreadable: not as root, never under
    /// Windows (there these rights don't lock anything).
    static var rightsWork: Bool { !runsAsRoot && PathStyle.current == .posix }

    /// The address of a local folder in `url.<address>.insteadOf` – with `/` at the end when it stands for the start
    /// of many addresses (`https://github.com/` → a folder of bare repositories): its path (macOS, Linux – as always);
    /// under Windows a `file:///C:/…` address, because git doesn't read `C:\…` as the start of an address there.
    static func insteadOfAddress(_ folder: URL, slash: Bool = true) -> String {
        #if os(Windows)
        let address = URL(fileURLWithPath: folder.path, isDirectory: true).absoluteString
        return slash ? address : String(address.dropLast())
        #else
        return slash ? folder.path + "/" : folder.path
        #endif
    }

    /// Points `RELAYBOX_CONFIG` at `file` and clears `RELAYBOX_POOL`/`RELAYBOX_PROJECTS`, so a test reads and writes
    /// only its own configuration – never the real `~/.config/relaybox/config`.
    func isolateConfig(at file: URL) {
        set("RELAYBOX_CONFIG", file.path)
        set("RELAYBOX_POOL", nil)
        set("RELAYBOX_PROJECTS", nil)
    }

    /// Points `RELAYBOX_STATE` at `folder`, so a test reads and writes only its own state folder – never the real
    /// `~/.local/state/relaybox`.
    func isolateState(at folder: URL) {
        set("RELAYBOX_STATE", folder.path)
    }

    /// The test child `rbtestkind` (`Sources/rbtestkind`), which SwiftPM builds before the tests (the test target depends
    /// on it): under macOS next to the test bundle, under Linux and Windows next to the test program
    /// (`rbtestkind.exe`). Missing: the test stops with a clear sentence instead of being skipped.
    static func testChildPath() throws -> String {
        #if os(macOS)
        let folder = Bundle(for: TestBundleMarker.self).bundleURL.deletingLastPathComponent()
        #else
        let folder = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
        #endif
        #if os(Windows)
        let name = "rbtestkind.exe"
        #else
        let name = "rbtestkind"
        #endif
        let path = folder.appendingPathComponent(name).path
        guard FileManager.default.isExecutableFile(atPath: path) else { throw TestChildMissing(path: path) }
        return path
    }

    struct TestChildMissing: Error, CustomStringConvertible, LocalizedError {
        let path: String
        var description: String {
            "Das Test-Hilfsprogramm rbtestkind fehlt (\(path)) – `swift test` baut es vor den Tests, sonst `swift build --product rbtestkind`."
        }
        var errorDescription: String? { description }
    }

    func restore() {
        for (name, value) in saved {
            Self.setVariable(name, value)
        }
        saved = [:]
    }
}

/// Only there to find the test bundle (`Bundle(for:)`).
private final class TestBundleMarker: NSObject {}

/// Modification date of the real configuration file (nil if there is none) – to show a test didn't touch it.
func realConfigModificationDate() -> Date? {
    let real = RelayboxPaths.configDir.appendingPathComponent("config")
    return (try? FileManager.default.attributesOfItem(atPath: real.path))?[.modificationDate] as? Date
}
