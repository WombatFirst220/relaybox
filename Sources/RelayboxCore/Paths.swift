import Foundation

/// The one place that decides where the home folder and Relaybox's configuration folder are.
///
/// `NSHomeDirectory()` answers with the user database's entry on macOS and Linux alike, not with `$HOME` – a run with
/// `HOME=/tmp/h` would still read and write the real configuration. Relaybox follows `$HOME` like the shell and git do.
public enum RelayboxPaths {
    /// `$HOME` when it is set and absolute, otherwise `NSHomeDirectory()`. A trailing `/` is dropped.
    public static func home(environment: [String: String]) -> String {
        if let raw = environment["HOME"], raw.hasPrefix("/") {
            var path = raw
            while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
            return path
        }
        return NSHomeDirectory()
    }

    /// Relaybox's configuration folder: `~/.config/relaybox`; under Linux `$XDG_CONFIG_HOME/relaybox` when that is
    /// set and absolute.
    public static func configDir(environment: [String: String]) -> URL {
        #if os(Linux)
        if let xdg = environment["XDG_CONFIG_HOME"], xdg.hasPrefix("/") {
            return URL(fileURLWithPath: xdg).appendingPathComponent("relaybox")
        }
        #endif
        return URL(fileURLWithPath: home(environment: environment)).appendingPathComponent(".config/relaybox")
    }

    /// The home folder of this process (see `home(environment:)`).
    public static var home: String { home(environment: ProcessInfo.processInfo.environment) }

    /// The configuration folder of this process (see `configDir(environment:)`).
    public static var configDir: URL { configDir(environment: ProcessInfo.processInfo.environment) }

    /// `path` for display, with the home folder shortened to `~` (`/Users/anna/Developer` → `~/Developer`); paths
    /// outside it stay as they are.
    public static func tildePath(_ path: String, home: String = RelayboxPaths.home) -> String {
        guard home.count > 1 else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

/// Whether a folder is in a search path such as `$PATH` – so `rb install` can say when `rb` would not be found.
public enum PathCheck {
    /// `true` when `dir` is one of the `:`-separated entries of `path`. A trailing `/` on either side doesn't matter.
    public static func contains(dir: String, in path: String) -> Bool {
        func trimmed(_ s: String) -> String {
            var p = s
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            return p
        }
        let wanted = trimmed(dir)
        guard !wanted.isEmpty else { return false }
        return path.split(separator: ":", omittingEmptySubsequences: true).contains { trimmed(String($0)) == wanted }
    }
}
