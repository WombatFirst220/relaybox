import Foundation
import RelayboxCore
#if canImport(Glibc)
import Glibc
#endif

/// Sets environment variables for one test and puts the old values back in `restore()`. `setenv` acts on the whole
/// process: use it only in tests that don't run in parallel with others in the same process.
final class TestEnvironment {
    private var saved: [String: String?] = [:]

    func set(_ name: String, _ value: String?) {
        if !saved.keys.contains(name) { saved[name] = ProcessInfo.processInfo.environment[name] }
        if let value { setenv(name, value, 1) } else { unsetenv(name) }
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

    func restore() {
        for (name, value) in saved {
            if let value { setenv(name, value, 1) } else { unsetenv(name) }
        }
        saved = [:]
    }
}

/// Modification date of the real configuration file (nil if there is none) – to show a test didn't touch it.
func realConfigModificationDate() -> Date? {
    let real = RelayboxPaths.configDir.appendingPathComponent("config")
    return (try? FileManager.default.attributesOfItem(atPath: real.path))?[.modificationDate] as? Date
}
