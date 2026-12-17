import Foundation

/// The one place that decides where the home folder, Relaybox's configuration folder and the state folder of this
/// machine are.
///
/// `NSHomeDirectory()` answers with the user database's entry on macOS and Linux alike, not with `$HOME` – a run with
/// `HOME=/tmp/h` would still read and write the real configuration. Relaybox follows `$HOME` like the shell and git do.
public enum RelayboxPaths {
    /// The home folder for `style` (default: this system). POSIX: `$HOME` when it is set and absolute
    /// (`PathRules.isAbsolute`), otherwise `NSHomeDirectory()`. Windows: `HOME` only when it is an absolute Windows path
    /// (`C:\Users\anna` – Git Bash sets `HOME=/c/Users/anna`, which is no Windows path and is ignored), otherwise
    /// `USERPROFILE`, otherwise `NSHomeDirectory()`. Separators at the end are dropped (not from a drive root `C:\`).
    public static func home(environment: [String: String], style: PathStyle = .current) -> String {
        switch style {
        case .posix:
            if let raw = environment["HOME"], PathRules.isAbsolute(raw, style: .posix) {
                return withoutTrailingSeparators(raw, style: .posix)
            }
        case .windows:
            for name in ["HOME", "USERPROFILE"] {
                if let raw = value(name, in: environment, style: .windows), PathRules.isAbsolute(raw, style: .windows) {
                    return withoutTrailingSeparators(raw, style: .windows)
                }
            }
        }
        return NSHomeDirectory()
    }

    /// Relaybox's configuration folder: `~/.config/relaybox`; under Linux `$XDG_CONFIG_HOME/relaybox` when that is
    /// set and absolute; under Windows `%LOCALAPPDATA%\Relaybox` (see `configDirPath(environment:style:)`).
    public static func configDir(environment: [String: String]) -> URL {
        switch PathStyle.current {
        case .posix: return posixConfigDir(environment: environment)
        case .windows: return URL(fileURLWithPath: configDirPath(environment: environment, style: .windows))
        }
    }

    /// `configDir` as a path, for `style` – a pure function, so tests run the Windows choice on any system. Windows:
    /// `%LOCALAPPDATA%\Relaybox` when `LOCALAPPDATA` is an absolute Windows path, otherwise
    /// `<home>\AppData\Local\Relaybox` (`home(environment:style:)`, usually `USERPROFILE`).
    public static func configDirPath(environment: [String: String], style: PathStyle = .current) -> String {
        switch style {
        case .posix:
            return posixConfigDir(environment: environment).path
        case .windows:
            return PathRules.join(windowsLocalAppData(environment: environment), "Relaybox", style: .windows)
        }
    }

    private static func posixConfigDir(environment: [String: String]) -> URL {
        #if os(Linux)
        if let xdg = environment["XDG_CONFIG_HOME"], PathRules.isAbsolute(xdg, style: .posix) {
            return URL(fileURLWithPath: xdg).appendingPathComponent("relaybox")
        }
        #endif
        return URL(fileURLWithPath: home(environment: environment, style: .posix)).appendingPathComponent(".config/relaybox")
    }

    /// `%LOCALAPPDATA%` when it is an absolute Windows path, otherwise `<home>\AppData\Local`.
    private static func windowsLocalAppData(environment: [String: String]) -> String {
        if let raw = value("LOCALAPPDATA", in: environment, style: .windows), PathRules.isAbsolute(raw, style: .windows) {
            return withoutTrailingSeparators(raw, style: .windows)
        }
        return PathRules.join(home(environment: environment, style: .windows), "AppData\\Local", style: .windows)
    }

    /// The folder for data of this machine only – neither in the sync folder nor in a project (e.g. copies of shared
    /// backlogs): `RELAYBOX_STATE` when set (an absolute path; `~` is expanded), under Linux `$XDG_STATE_HOME/relaybox`
    /// when that is set and absolute, under Windows `%LOCALAPPDATA%\Relaybox\state`, otherwise
    /// `~/.local/state/relaybox`. A `RELAYBOX_STATE` that is set but no absolute path (empty, relative – a typo in a
    /// script) never falls back to the real folder: it gives `unusableStateURL`, in which nothing can be read or
    /// created (`rb` stops before with `stateVariableProblem`).
    public static func stateDir(environment: [String: String]) -> URL {
        switch PathStyle.current {
        case .posix:
            if environment["RELAYBOX_STATE"] != nil {
                guard let path = stateDirPath(environment: environment, style: .posix) else { return unusableStateURL }
                return URL(fileURLWithPath: path)
            }
            return posixStateDir(environment: environment)
        case .windows:
            guard let path = stateDirPath(environment: environment, style: .windows) else { return unusableStateURL }
            return URL(fileURLWithPath: path)
        }
    }

    /// `stateDir` as a path, for `style` – nil when `RELAYBOX_STATE` is set but no absolute path. A pure function, so
    /// tests run the Windows choice on any system.
    public static func stateDirPath(environment: [String: String], style: PathStyle = .current) -> String? {
        if let raw = value("RELAYBOX_STATE", in: environment, style: style) {
            return absoluteStatePath(raw, environment: environment, style: style)
        }
        switch style {
        case .posix:
            return posixStateDir(environment: environment).path
        case .windows:
            return PathRules.join(configDirPath(environment: environment, style: .windows), "state", style: .windows)
        }
    }

    /// The POSIX state folder without `RELAYBOX_STATE`: `$XDG_STATE_HOME/relaybox` (Linux), else `~/.local/state/relaybox`.
    private static func posixStateDir(environment: [String: String]) -> URL {
        #if os(Linux)
        if let xdg = environment["XDG_STATE_HOME"], PathRules.isAbsolute(xdg, style: .posix) {
            return URL(fileURLWithPath: xdg).appendingPathComponent("relaybox")
        }
        #endif
        return URL(fileURLWithPath: home(environment: environment, style: .posix)).appendingPathComponent(".local/state/relaybox")
    }

    /// Why `RELAYBOX_STATE` can't be used (set, but no absolute path), or nil.
    public static func stateVariableProblem(environment: [String: String], style: PathStyle = .current) -> String? {
        guard let raw = value("RELAYBOX_STATE", in: environment, style: style),
              absoluteStatePath(raw, environment: environment, style: style) == nil
        else { return nil }
        return "RELAYBOX_STATE muss ein absoluter Pfad sein (gesetzt: „\(raw)“) – sonst ohne die Variable starten."
    }

    /// A folder in which nothing can be read or created: below `/dev/null` (a device, no folder) on macOS and Linux,
    /// below the device `NUL` under Windows.
    static let unusableStateURL: URL = {
        #if os(Windows)
        return URL(fileURLWithPath: "\\\\.\\NUL\\relaybox-state")
        #else
        return URL(fileURLWithPath: "/dev/null/relaybox-state")
        #endif
    }()

    /// `raw` trimmed, with a leading `~` expanded to the home folder – nil when that is no absolute path.
    private static func absoluteStatePath(_ raw: String, environment: [String: String], style: PathStyle) -> String? {
        let path = PathRules.expandTilde(raw.trimmingCharacters(in: .whitespaces),
                                         home: home(environment: environment, style: style), style: style)
        guard PathRules.isAbsolute(path, style: style) else { return nil }
        return withoutTrailingSeparators(path, style: style)
    }

    /// `path` without separators at the end – `/` stays `/`, a drive root `C:\` stays as it is.
    private static func withoutTrailingSeparators(_ path: String, style: PathStyle) -> String {
        var p = path
        while p.count > 1, let last = p.last, style.isSeparator(last), !PathRules.isDriveRoot(p) { p.removeLast() }
        return p
    }

    /// The value of an environment variable. Under Windows names don't depend on upper and lower case
    /// (`LocalAppData` is `LOCALAPPDATA`); an exact match wins.
    static func value(_ name: String, in environment: [String: String], style: PathStyle) -> String? {
        if let exact = environment[name] { return exact }
        guard style == .windows else { return nil }
        let wanted = name.uppercased()
        return environment.first { $0.key.uppercased() == wanted }?.value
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
    /// (`C:\Users\anna\Developer`, also `/C:/Users/anna/Developer` → `~\Developer`).
    public static func tildePath(_ path: String, home: String = RelayboxPaths.home, style: PathStyle = .current) -> String {
        guard home.count > 1 else { return path }
        switch style {
        case .posix:
            if path == home { return "~" }
            if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
            return path
        case .windows:
            // compared in the form Windows writes (`\`, without Foundation's `/` before the drive): `C:/Users/a/x` and
            // `/C:/Users/a/x` lie in the home `C:\Users\a` as well
            let native = PathRules.windowsNativePath(path)
            var base = PathRules.windowsNativePath(home)
            while base.count > 1, base.last == "\\" { base.removeLast() }
            guard native.count >= base.count, native.prefix(base.count).lowercased() == base.lowercased() else { return path }
            let rest = native.dropFirst(base.count)
            if rest.isEmpty { return "~" }
            return rest.first == "\\" ? "~" + rest : path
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
