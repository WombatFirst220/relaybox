import Foundation

/// How paths are written on a system: POSIX (`/Users/anna/p`, macOS and Linux) or Windows (`C:\Users\anna\p`,
/// `\\server\share\p`). Values from the shared pool may come from a machine of the other kind – every check of a
/// path goes through `PathRules` with a style, so tests can run both worlds on any system.
public enum PathStyle: Sendable, Equatable {
    case posix
    case windows

    /// The style of the system this program runs on.
    public static let current: PathStyle = {
        #if os(Windows)
        return .windows
        #else
        return .posix
        #endif
    }()

    /// The other style (the one a foreign path would be written in).
    public var other: PathStyle { self == .posix ? .windows : .posix }

    /// The separator this style writes.
    public var separator: Character { self == .posix ? "/" : "\\" }

    /// True for a character that separates path parts: `/`, under Windows also `\`.
    public func isSeparator(_ c: Character) -> Bool {
        c == "/" || (self == .windows && c == "\\")
    }
}

/// The rules for paths in two worlds, as pure functions (no file system access). Rules for the pool: it always uses
/// `/` as separator; a project folder in it (`ProjectEntry.relativePath`) is a relative path with `/`, `~/…`, or the
/// absolute path of the machine that wrote it.
public enum PathRules {
    /// True for an absolute path: POSIX `/x`; Windows `C:\x`, `C:/x` (a drive letter, `:` and a separator) or
    /// `\\srv\frei` / `//srv/frei` (a network share). Under Windows `/x` and `C:x` are not absolute (they depend on the
    /// current drive or folder).
    public static func isAbsolute(_ p: String, style: PathStyle = .current) -> Bool {
        switch style {
        case .posix:
            return p.hasPrefix("/")
        case .windows:
            return hasDrivePrefix(p, separatorRequired: true) || isNetworkPath(p)
        }
    }

    /// True for a path that is absolute in the style of the other system, but not in this one – a value from the pool
    /// written by a machine of the other kind (`C:\Projekte\x` read on a Mac, `/Users/anna/x` read under Windows).
    /// Such a path is never joined to a local folder.
    public static func isForeignAbsolute(_ p: String, style: PathStyle = .current) -> Bool {
        !isAbsolute(p, style: style) && isAbsolute(p, style: style.other)
    }

    /// The parts of a path: split at `/` (Windows also at `\`), without empty parts and `.`; `..` removes the part
    /// before it. A drive (`C:`) or the server of a network share stays the first part. Absolute or not is not part
    /// of the result (see `equal`).
    /// Under Windows the long forms `\\?\UNC\srv\frei\…` and `\\?\C:\…` (also with `.` for `?`) give the same parts
    /// as `\\srv\frei\…` and `C:\…`.
    public static func components(_ p: String, style: PathStyle = .current) -> [String] {
        var out: [String] = []
        var parts = p.split(whereSeparator: style.isSeparator).map(String.init)
        if style == .windows, isNetworkPath(p), let first = parts.first, first == "?" || first == "." {
            parts.removeFirst()
            if parts.first?.uppercased() == "UNC" { parts.removeFirst() }
        }
        for part in parts where part != "." {
            if part == ".." { _ = out.popLast() } else { out.append(part) }
        }
        return out
    }

    /// True when both paths name the same place, written differently: both absolute or both relative, the same parts
    /// (`components`) – under Windows without regard to upper and lower case. Nothing is resolved on the disk.
    public static func equal(_ a: String, _ b: String, style: PathStyle = .current) -> Bool {
        guard isAbsolute(a, style: style) == isAbsolute(b, style: style) else { return false }
        let ca = components(a, style: style), cb = components(b, style: style)
        return ca.count == cb.count && zip(ca, cb).allSatisfy { samePart($0, $1, style: style) }
    }

    /// True when `path` lies below `folder` (strictly inside: the folder itself is not inside it) – compared part by
    /// part like `equal`.
    public static func isInside(_ path: String, folder: String, style: PathStyle = .current) -> Bool {
        guard isAbsolute(path, style: style) == isAbsolute(folder, style: style) else { return false }
        return isInside(components(path, style: style), folder: components(folder, style: style), style: style)
    }

    /// `isInside` for paths already split into parts.
    public static func isInside(_ path: [String], folder: [String], style: PathStyle = .current) -> Bool {
        path.count > folder.count && zip(path, folder).allSatisfy { samePart($0, $1, style: style) }
    }

    /// Two path parts are the same: exactly under POSIX, without regard to case under Windows.
    static func samePart(_ a: String, _ b: String, style: PathStyle) -> Bool {
        style == .posix ? a == b : a.lowercased() == b.lowercased()
    }

    /// The entries of a search path such as `PATH`: separated by `:` (POSIX) or `;` (Windows), empty entries left out.
    /// Under Windows an entry in quotes (`"C:\Program Files\x"`) loses them.
    public static func searchPathEntries(_ value: String, style: PathStyle = .current) -> [String] {
        let separator: Character = style == .posix ? ":" : ";"
        return value.split(separator: separator, omittingEmptySubsequences: true).compactMap { raw in
            var entry = String(raw)
            if style == .windows {
                entry = entry.trimmingCharacters(in: .whitespaces)
                if entry.count >= 2, entry.hasPrefix("\""), entry.hasSuffix("\"") { entry = String(entry.dropFirst().dropLast()) }
            }
            return entry.isEmpty ? nil : entry
        }
    }

    /// Device names Windows reserves – with or without an ending (`NUL.txt`), in any case.
    static let reservedNames: Set<String> = {
        var names: Set<String> = ["CON", "PRN", "AUX", "NUL"]
        for digit in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "¹", "²", "³"] {
            names.insert("COM" + digit)
            names.insert("LPT" + digit)
        }
        return names
    }()

    /// True for a name that can be a file or folder on every system: not empty, not `.` or `..`, none of the characters
    /// `< > : " | ? * / \`, no control characters, no dot or space at the end, not one of Windows' device names (`CON`,
    /// `PRN`, `AUX`, `NUL`, `COM1`–`COM9`, `LPT1`–`LPT9` – also with an ending, `NUL.txt`). For names Relaybox creates
    /// (a new project); names already in the pool are read as before (`PoolPath.isSafeComponent`).
    public static func isPortableName(_ s: String) -> Bool {
        guard !s.isEmpty, s != ".", s != "..", !s.hasSuffix("."), !s.hasSuffix(" ") else { return false }
        for scalar in s.unicodeScalars {
            if scalar.value < 0x20 || scalar.value == 0x7F { return false }
            if "<>:\"|?*/\\".unicodeScalars.contains(scalar) { return false }
        }
        let base = s.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? s
        return !reservedNames.contains(base.trimmingCharacters(in: .whitespaces).uppercased())
    }

    /// True for `~` alone or `~` followed by a separator of the style (`~/…`; Windows also `~\…`).
    public static func isTildePath(_ p: String, style: PathStyle = .current) -> Bool {
        guard p.hasPrefix("~") else { return false }
        let rest = p.dropFirst()
        return rest.isEmpty || style.isSeparator(rest.first!)
    }

    /// `~` and `~/…` (Windows also `~\…`) with the home folder in front; every other path as it is.
    public static func expandTilde(_ p: String, home: String, style: PathStyle = .current) -> String {
        guard isTildePath(p, style: style) else { return p }
        return home + p.dropFirst()
    }

    /// `relative` below `base`. POSIX: Foundation's `appendingPathComponent` (as Relaybox always did). Windows: the
    /// parts of `relative` with `\` behind `base` – only for paths of the style, never for a foreign absolute one.
    public static func join(_ base: String, _ relative: String, style: PathStyle = .current) -> String {
        switch style {
        case .posix:
            return URL(fileURLWithPath: base).appendingPathComponent(relative).path
        case .windows:
            let parts = components(relative, style: .windows)
            guard !parts.isEmpty else { return base }
            var head = base
            while head.count > 1, let last = head.last, style.isSeparator(last), !isDriveRoot(head) { head.removeLast() }
            let glue = head.last.map(style.isSeparator) == true ? "" : "\\"
            return head + glue + parts.joined(separator: "\\")
        }
    }

    /// The parts of a path written with `/` only, as the pool stores them (`a/b`).
    public static func poolForm(_ parts: [String]) -> String {
        parts.joined(separator: "/")
    }

    /// A path as the Windows API wants it (`CreateFileW` and friends): `\` as separator, without the `/` Foundation may
    /// put in front of a drive (`/C:/Users/a` → `C:\Users\a`); a network path stays one (`//srv/frei` → `\\srv\frei`).
    public static func windowsNativePath(_ path: String) -> String {
        var native = path.replacingOccurrences(of: "/", with: "\\")
        let head = Array(native.prefix(3))
        if head.count == 3, head[0] == "\\", head[1].isASCII, head[1].isLetter, head[2] == ":" { native.removeFirst() }
        return native
    }

    /// The root of the drive a Windows path lies on, as the Windows API wants it (`GetDriveTypeW`,
    /// `SHQueryRecycleBinW`): `C:\Users\a` → `C:\`, `\\srv\frei\x` → `\\srv\frei\`; nil for a path without drive or share.
    /// The long forms count as the short ones: `\\?\C:\x` → `C:\`, `\\?\UNC\srv\frei\x` → `\\srv\frei\`.
    public static func windowsVolumeRoot(_ path: String) -> String? {
        let native = windowsNativePath(path)
        if hasDrivePrefix(native, separatorRequired: true) { return String(native.prefix(2)) + "\\" }
        guard isNetworkPath(native) else { return nil }
        let parts = components(native, style: .windows)
        guard let first = parts.first else { return nil }
        if hasDrivePrefix(first, separatorRequired: false), first.count == 2, deviceHead(native) != nil { return first + "\\" }
        guard parts.count >= 2 else { return nil }
        return "\\\\\(parts[0])\\\(parts[1])\\"
    }

    // MARK: - Network paths (Windows)
    //
    // Spike RF-35 (a): Foundation folds the two separators at the start of a network path into one –
    // `URL(fileURLWithPath: "\\\\srv\\frei\\p").standardizedFileURL.path` is `/srv/frei/p`, a folder on the current drive –
    // and its `resolvingSymlinksInPath` makes `UNC/srv/frei/p` (relative!) of what Windows answers (`\\?\UNC\…`). Pool
    // and project paths therefore go through these three instead of Foundation's; for every other path, and outside
    // Windows always, they give exactly what Foundation gives.

    /// `url.standardizedFileURL.path` – under Windows a network path keeps its head (`//srv/frei`, `//?/UNC/srv/frei`,
    /// `//?/C:`): `.`, `..` and doubled separators go behind it, written with `/` as Foundation writes paths there.
    public static func standardizedPath(_ url: URL, style: PathStyle = .current) -> String {
        if style == .windows, let kept = standardizedNetworkPath(url.path) { return kept }
        return url.standardizedFileURL.path
    }

    /// `url.standardizedFileURL` – under Windows a network path keeps its head (`standardizedPath`).
    public static func standardizedFileURL(_ url: URL, style: PathStyle = .current) -> URL {
        if style == .windows, let kept = standardizedNetworkPath(url.path) {
            return URL(fileURLWithPath: kept, isDirectory: url.hasDirectoryPath)
        }
        return url.standardizedFileURL
    }

    /// `url.resolvingSymlinksInPath()` – under Windows asked of the system itself (`GetFinalPathNameByHandleW`, the
    /// answer through `pathFromWindowsFinalPath`): a network path and a network drive (`S:` → `\\srv\frei`) stay
    /// usable. A path that doesn't exist (or can't be opened) comes back standardized.
    public static func resolvingSymlinks(_ url: URL) -> URL {
        #if os(Windows)
        if let final = WindowsFinalPath.of(windowsNativePath(standardizedPath(url))) {
            return URL(fileURLWithPath: pathFromWindowsFinalPath(final), isDirectory: url.hasDirectoryPath)
        }
        return standardizedFileURL(url)
        #else
        return url.resolvingSymlinksInPath()
        #endif
    }

    /// A network path (`\\srv\frei\…`, `//srv/frei/…`, `\\?\UNC\srv\frei\…`, `\\?\C:\…`; `\` or `/`) with `.`,
    /// `..` and doubled separators gone behind its head, which stays as it is – `..` never climbs above the share (or
    /// the drive of a long form). Written with `/`. Nil for every other path.
    public static func standardizedNetworkPath(_ p: String) -> String? {
        guard isNetworkPath(p) else { return nil }
        var parts = p.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map(String.init)
        // the head: `?` or `.` and the drive (`//?/C:`), `?`/`.`, `UNC`, server and share, or server and share
        var headCount = 2
        if let device = deviceHead(p) { headCount = device }
        guard parts.count >= headCount else { return "//" + parts.joined(separator: "/") }
        let head = parts[..<headCount]
        parts.removeFirst(headCount)
        var rest: [String] = []
        for part in parts where part != "." {
            if part == ".." { _ = rest.popLast() } else { rest.append(part) }
        }
        return "//" + (head + rest).joined(separator: "/")
    }

    /// What Windows answers for the final path of an open file (`GetFinalPathNameByHandleW`, `VOLUME_NAME_DOS`) as a
    /// path Foundation and Relaybox take: `\\?\UNC\srv\frei\p` → `//srv/frei/p`, `\\?\C:\p` → `C:/p`; else only
    /// `/` for `\`.
    public static func pathFromWindowsFinalPath(_ final: String) -> String {
        var path = final.replacingOccurrences(of: "\\", with: "/")
        if path.hasPrefix("//?/UNC/") || path.hasPrefix("//?/unc/") {
            path = "//" + path.dropFirst("//?/UNC/".count)
        } else if path.hasPrefix("//?/"), hasDrivePrefix(String(path.dropFirst(4)), separatorRequired: false) {
            path.removeFirst(4)
        }
        return path
    }

    /// The number of parts in the head of a long form (`\\?\…`, `\\.\…`): 4 for `\\?\UNC\srv\frei`, 2 for
    /// `\\?\C:`; nil for an ordinary network path.
    static func deviceHead(_ p: String) -> Int? {
        let parts = p.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        guard isNetworkPath(p), let first = parts.first, first == "?" || first == "." else { return nil }
        return parts.count > 1 && parts[1].uppercased() == "UNC" ? 4 : 2
    }

    // MARK: - Windows details

    /// A drive letter and `:` at the start (`C:`); with `separatorRequired` followed by `\` or `/`.
    static func hasDrivePrefix(_ p: String, separatorRequired: Bool) -> Bool {
        let chars = Array(p.prefix(3))
        guard chars.count >= 2, chars[0].isASCII, chars[0].isLetter, chars[1] == ":" else { return false }
        guard separatorRequired else { return true }
        return chars.count == 3 && (chars[2] == "\\" || chars[2] == "/")
    }

    /// `C:\` or `C:/` alone.
    static func isDriveRoot(_ p: String) -> Bool {
        p.count == 3 && hasDrivePrefix(p, separatorRequired: true)
    }

    /// `\\server\…` or `//server/…` (two separators, then a name).
    static func isNetworkPath(_ p: String) -> Bool {
        let chars = Array(p.prefix(3))
        guard chars.count == 3 else { return false }
        let sep: (Character) -> Bool = { $0 == "\\" || $0 == "/" }
        return sep(chars[0]) && sep(chars[1]) && !sep(chars[2])
    }
}
