import Foundation

/// The one place that decides where the home folder, Relaybox's configuration folder and the state folder of this
/// machine are.
///
/// `NSHomeDirectory()` answers with the user database's entry on macOS and Linux alike, not with `$HOME` – a run with
/// `HOME=/tmp/h` would still read and write the real configuration. Relaybox follows `$HOME` like the shell and git do.
public enum RelayboxPaths {
    /// `$HOME` when it is set and absolute (`PathRules.isAbsolute`), otherwise `NSHomeDirectory()`. A trailing `/` is
    /// dropped.
    public static func home(environment: [String: String]) -> String {
        if let raw = environment["HOME"], PathRules.isAbsolute(raw) {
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
        if let xdg = environment["XDG_CONFIG_HOME"], PathRules.isAbsolute(xdg) {
            return URL(fileURLWithPath: xdg).appendingPathComponent("relaybox")
        }
        #endif
        return URL(fileURLWithPath: home(environment: environment)).appendingPathComponent(".config/relaybox")
    }

    /// The folder for data of this machine only – neither in the sync folder nor in a project (e.g. copies of shared
    /// backlogs): `RELAYBOX_STATE` when set (an absolute path; `~` is expanded), under Linux `$XDG_STATE_HOME/relaybox`
    /// when that is set and absolute, otherwise `~/.local/state/relaybox`. A `RELAYBOX_STATE` that is set but no
    /// absolute path (empty, relative – a typo in a script) never falls back to the real folder: it gives
    /// `unusableStateURL`, in which nothing can be read or created (`rb` stops before with `stateVariableProblem`).
    public static func stateDir(environment: [String: String]) -> URL {
        if let raw = environment["RELAYBOX_STATE"] {
            guard let path = absoluteStatePath(raw, environment: environment) else { return unusableStateURL }
            return URL(fileURLWithPath: path)
        }
        #if os(Linux)
        if let xdg = environment["XDG_STATE_HOME"], PathRules.isAbsolute(xdg) {
            return URL(fileURLWithPath: xdg).appendingPathComponent("relaybox")
        }
        #endif
        return URL(fileURLWithPath: home(environment: environment)).appendingPathComponent(".local/state/relaybox")
    }

    /// Why `RELAYBOX_STATE` can't be used (set, but no absolute path), or nil.
    public static func stateVariableProblem(environment: [String: String]) -> String? {
        guard let raw = environment["RELAYBOX_STATE"], absoluteStatePath(raw, environment: environment) == nil
        else { return nil }
        return "RELAYBOX_STATE muss ein absoluter Pfad sein (gesetzt: „\(raw)“) – sonst ohne die Variable starten."
    }

    /// Below `/dev/null` (a device, no folder) nothing can be read or created – on macOS and Linux.
    static let unusableStateURL = URL(fileURLWithPath: "/dev/null/relaybox-state")

    /// `raw` trimmed, with a leading `~` expanded to the home folder – nil when that is no absolute path.
    private static func absoluteStatePath(_ raw: String, environment: [String: String]) -> String? {
        var path = PathRules.expandTilde(raw.trimmingCharacters(in: .whitespaces), home: home(environment: environment))
        guard PathRules.isAbsolute(path) else { return nil }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// The home folder of this process (see `home(environment:)`).
    public static var home: String { home(environment: ProcessInfo.processInfo.environment) }

    /// The configuration folder of this process (see `configDir(environment:)`).
    public static var configDir: URL { configDir(environment: ProcessInfo.processInfo.environment) }

    /// The state folder of this machine for this process (see `stateDir(environment:)`).
    public static var stateDir: URL { stateDir(environment: ProcessInfo.processInfo.environment) }

    /// Why `RELAYBOX_STATE` of this process can't be used, or nil (see `stateVariableProblem(environment:)`).
    public static var stateVariableProblem: String? { stateVariableProblem(environment: ProcessInfo.processInfo.environment) }

    /// `path` for display, with the home folder shortened to `~` (`/Users/anna/Developer` → `~/Developer`); paths
    /// outside it stay as they are. Under Windows upper and lower case don't matter and `\` separates as well as `/`
    /// (`C:\Users\anna\Developer` → `~\Developer`).
    public static func tildePath(_ path: String, home: String = RelayboxPaths.home, style: PathStyle = .current) -> String {
        guard home.count > 1 else { return path }
        switch style {
        case .posix:
            if path == home { return "~" }
            if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
            return path
        case .windows:
            var base = home
            while base.count > 1, let last = base.last, style.isSeparator(last) { base.removeLast() }
            guard path.count >= base.count, path.prefix(base.count).lowercased() == base.lowercased() else { return path }
            let rest = path.dropFirst(base.count)
            if rest.isEmpty { return "~" }
            return style.isSeparator(rest.first!) ? "~" + rest : path
        }
    }
}

/// Whether a folder is in a search path such as `$PATH` – so `rb install` can say when `rb` would not be found.
public enum PathCheck {
    /// `true` when `dir` is one of the entries of `path` (`PathRules.searchPathEntries`: `:`-separated, under Windows
    /// `;`). A trailing `/` on either side doesn't matter; under Windows the entries are compared with `PathRules.equal`
    /// (case and `\`/`/` don't matter).
    public static func contains(dir: String, in path: String, style: PathStyle = .current) -> Bool {
        func trimmed(_ s: String) -> String {
            var p = s
            while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
            return p
        }
        let wanted = trimmed(dir)
        guard !wanted.isEmpty else { return false }
        return PathRules.searchPathEntries(path, style: style).contains { entry in
            style == .posix ? trimmed(entry) == wanted : PathRules.equal(entry, wanted, style: style)
        }
    }
}
