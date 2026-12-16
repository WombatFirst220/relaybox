import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// A sync service that keeps files only online until they are needed (placeholders). Found only from what can be
/// observed – an attribute of the file, the `dataless` flag together with a folder the system names
/// (`…/Library/CloudStorage/<Dienst>-…`, `…/Library/Mobile Documents/…`), a file ending – never from a folder name a
/// person chose (`~/Dropbox` says nothing about placeholders).
public enum OnDemandService: Sendable, Equatable {
    case kDrive, iCloud, oneDrive, dropbox, googleDrive, box, nextcloud, ownCloud
    /// A placeholder was seen, but the service isn't one of the above: `name` is what was observed (e.g. the folder
    /// below `CloudStorage`), or nil.
    case other(name: String?)
}

/// What lies at a pool path, found without opening it.
public enum FilePresence: Equatable, Sendable {
    case local
    case onlineOnly(OnDemandService)
    case loading(OnDemandService)
    /// The clear answer of the file system „there is no such file“ – and no placeholder (`<Datei>.nextcloud`) next to it.
    case missing
}

/// The one place that looks at pool files before they are opened. Opening a file that a sync service keeps only
/// online can stop the reading thread (iCloud, OneDrive, Dropbox, network drives) or even the whole process (kDrive
/// „Lite Sync“ sends `SIGSTOP` until the file is downloaded) – so a placeholder is recognized first, wherever its
/// state can be seen from outside, and never opened.
public enum PoolFile {
    // MARK: - Names and attributes

    /// kDrive „Lite Sync“ keeps the state of a file in this attribute: `F` local, `O` only online, `H<n>` loading.
    static let kDriveStatusAttribute = "com.infomaniak.drive.desktopclient.litesync.status"
    /// … and whether a folder is kept on this machine: `P` always local, `U` not set, `E` excluded.
    static let kDrivePinAttribute = "com.infomaniak.drive.desktopclient.litesync.pinstate"
    /// `st_flags` bit of an entry that consists only of attributes so far (Apple's File Provider: iCloud Drive,
    /// OneDrive, Dropbox, Google Drive, Box …).
    static let datalessFlag: UInt32 = 0x4000_0000
    /// Endings of the placeholder files Nextcloud and ownCloud leave instead of a file kept only online.
    static let placeholderSuffixes: [(suffix: String, service: OnDemandService)] = [
        (".nextcloud", .nextcloud), (".owncloud", .ownCloud),
    ]
    /// `RELAYBOX_DEBUG_NUR_ONLINE=<Teil des Dateinamens>[:<dienst>]` – every pool path whose last part contains `Teil`
    /// counts as kept only online (to show the notices without a real sync service).
    public static let debugOnlineOnlyVariable = "RELAYBOX_DEBUG_NUR_ONLINE"

    /// The state a kDrive status attribute stands for – nil when it says nothing (local, empty, no attribute).
    static func kDrivePresence(status: String?) -> FilePresence? {
        guard let status, let first = status.first else { return nil }
        switch first {
        case "O": return .onlineOnly(.kDrive)
        case "H": return .loading(.kDrive)
        default: return nil
        }
    }

    /// The service of a File Provider folder the system named, found anywhere in `path` (the folder may lie on
    /// another drive; user name and home don't matter): `…/Library/Mobile Documents/…` is iCloud Drive,
    /// `…/Library/CloudStorage/<Dienst>-<Konto>/…` the service before the first `-`. Nil when neither is in the path.
    static func fileProviderService(path: String) -> OnDemandService? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 2 else { return nil }
        for i in 0..<(parts.count - 1) where parts[i] == "Library" {
            if parts[i + 1] == "Mobile Documents" { return .iCloud }
            if parts[i + 1] == "CloudStorage", i + 2 < parts.count {
                let folder = parts[i + 2]
                let head = String(folder.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                switch head.lowercased() {
                case "onedrive": return .oneDrive
                case "dropbox": return .dropbox
                case "googledrive": return .googleDrive
                case "box": return .box
                case "nextcloud": return .nextcloud
                case "owncloud": return .ownCloud
                case "kdrive": return .kDrive
                default: return .other(name: head.isEmpty ? nil : head)
                }
            }
        }
        return nil
    }

    /// `….nextcloud` → Nextcloud, `….owncloud` → ownCloud (a placeholder file of their virtual files), else nil.
    static func suffixService(fileName: String) -> OnDemandService? {
        let low = fileName.lowercased()
        for entry in placeholderSuffixes where low.hasSuffix(entry.suffix) && low.count > entry.suffix.count {
            return entry.service
        }
        return nil
    }

    /// Whether the sync service keeps `folder` on this machine for good: kDrive `P` → true, `U`/`E` → false; nil when
    /// nothing says so (other services, other systems).
    public static func keptLocal(folder: URL) -> Bool? {
        guard let pin = attribute(kDrivePinAttribute, at: folder.path, followLinks: true), let first = pin.first else {
            return nil
        }
        switch first {
        case "P": return true
        case "U", "E": return false
        default: return nil
        }
    }

    /// The service `RELAYBOX_DEBUG_NUR_ONLINE` pretends for a path part named `name`, or nil.
    static func debugOnlineOnly(name: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> OnDemandService? {
        guard let raw = environment[debugOnlineOnlyVariable], !raw.isEmpty else { return nil }
        var part = raw
        var service = OnDemandService.kDrive
        if let colon = raw.lastIndex(of: ":"), let named = debugService(String(raw[raw.index(after: colon)...])) {
            part = String(raw[..<colon])
            service = named
        }
        guard !part.isEmpty, name.contains(part) else { return nil }
        return service
    }

    private static func debugService(_ word: String) -> OnDemandService? {
        switch word.lowercased() {
        case "kdrive": .kDrive
        case "icloud": .iCloud
        case "onedrive": .oneDrive
        case "dropbox": .dropbox
        case "googledrive": .googleDrive
        case "box": .box
        case "nextcloud": .nextcloud
        case "owncloud": .ownCloud
        case "unbekannt": .other(name: nil)
        default: nil
        }
    }

    // MARK: - Looking without opening

    /// What `lstat` said about one path.
    enum StatOutcome: Sendable, Equatable {
        /// „There is no such file“ (also: a part of the path is no folder).
        case missing
        /// `lstat` itself failed (errno) – that is never „local“.
        case failed(Int32)
        case found(dataless: Bool, directory: Bool)
    }

    /// What one run already learned about folders (and the resolved pool folder), so a scan over many files looks
    /// at each folder once. Thread-safe.
    final class FolderMemo: @unchecked Sendable {
        private let lock = NSLock()
        private var folders: [String: StatOutcome] = [:]
        private var resolvedRoots: [String: String] = [:]

        init() {}

        func folder(_ path: String, _ look: () -> StatOutcome) -> StatOutcome {
            lock.lock()
            if let known = folders[path] {
                lock.unlock()
                return known
            }
            lock.unlock()
            let outcome = look()
            lock.lock()
            folders[path] = outcome
            lock.unlock()
            return outcome
        }

        func resolvedRoot(_ path: String, _ resolve: () -> String) -> String {
            lock.lock()
            if let known = resolvedRoots[path] {
                lock.unlock()
                return known
            }
            lock.unlock()
            let resolved = resolve()
            lock.lock()
            resolvedRoots[path] = resolved
            lock.unlock()
            return resolved
        }
    }

    /// Tests only: answers `presence` for a path (nil = look as usual).
    nonisolated(unsafe) static var presenceOverride: (@Sendable (URL) -> FilePresence?)?
    /// Tests only: answers `lstat` for a path (nil = ask the system).
    nonisolated(unsafe) static var lstatOverride: (@Sendable (String) -> StatOutcome?)?
    /// Tests only: answers „does this entry belong to iCloud Drive?“ (nil = ask the system).
    nonisolated(unsafe) static var ubiquitousOverride: (@Sendable (URL) -> Bool?)?

    /// Whether `url` lies only online, is being loaded, is local or doesn't exist – without opening it.
    public static func presence(of url: URL) throws -> FilePresence {
        try presence(of: url, root: nil, memo: nil)
    }

    /// Like `presence(of:)`; with the pool folder `root`, the folders from `root` down to the file are looked at
    /// first: inside a folder that lies only online everything is only online – the file itself is then not even
    /// looked up (looking up a name in such a folder makes the service load the folder and blocks).
    public static func presence(of url: URL, root: URL?) throws -> FilePresence {
        try presence(of: url, root: root, memo: nil)
    }

    static func presence(of url: URL, root: URL?, memo: FolderMemo?) throws -> FilePresence {
        if let answer = presenceOverride?(url) { return answer }
        let name = url.lastPathComponent
        if let service = debugOnlineOnly(name: name) { return .onlineOnly(service) }
        let path = url.standardizedFileURL.path

        if let root, let fromFolder = try foldersPresence(above: path, root: root, memo: memo) {
            return fromFolder
        }
        if let kDrive = kDrivePresence(status: attribute(kDriveStatusAttribute, at: path, followLinks: false)) {
            return kDrive
        }
        switch lstatOutcome(path) {
        case .failed(let code):
            throw TaskPool.PoolError.unreadable(name, reason(code))
        case .found(dataless: true, _):
            return .onlineOnly(datalessService(url, root: root, memo: memo))
        case .found:
            if let service = suffixService(fileName: name) { return .onlineOnly(service) }
            return .local
        case .missing:
            // Nextcloud/ownCloud: instead of a file kept only online there is `<Datei>.nextcloud` next to it
            for entry in placeholderSuffixes {
                if case .found = lstatOutcome(path + entry.suffix) { return .onlineOnly(entry.service) }
            }
            return .missing
        }
    }

    /// The presence the folders from `root` down to the parent of `path` impose: `.onlineOnly` when one of them lies
    /// only online, `.missing` when one doesn't exist, nil when all are local folders (or `path` isn't below `root`).
    private static func foldersPresence(above path: String, root: URL, memo: FolderMemo?) throws -> FilePresence? {
        let rootPath = root.standardizedFileURL.path
        guard path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { return nil }
        let relative = path.dropFirst(rootPath.count).split(separator: "/").map(String.init)
        var folder = rootPath
        // the pool folder itself, then every folder below it down to the parent of `path`
        var folders = [folder]
        for part in relative.dropLast() {
            folder = (folder as NSString).appendingPathComponent(part)
            folders.append(folder)
        }
        for dir in folders {
            let outcome = memo?.folder(dir) { lstatOutcome(dir) } ?? lstatOutcome(dir)
            switch outcome {
            case .missing:
                return .missing
            case .failed(let code):
                throw TaskPool.PoolError.unreadable((dir as NSString).lastPathComponent, reason(code))
            case .found(dataless: true, _):
                return .onlineOnly(datalessService(URL(fileURLWithPath: dir), root: root, memo: memo))
            case .found(_, directory: false):
                return .missing  // a file where a folder should be: there is nothing below it
            case .found:
                continue
            }
        }
        return nil
    }

    /// The service of a dataless entry: from the folders the system names (in the path as given, then with the pool
    /// folder's links resolved once), else iCloud when the system says the entry belongs to it (iCloud „Schreibtisch &
    /// Dokumente“ keeps the pool under `~/Documents` or `~/Desktop`), else unknown.
    static func datalessService(_ url: URL, root: URL?, memo: FolderMemo?) -> OnDemandService {
        let path = url.standardizedFileURL.path
        if let service = fileProviderService(path: path) { return service }
        let resolvedPath: String
        if let root {
            let rootPath = root.standardizedFileURL.path
            let resolve = { root.resolvingSymlinksInPath().path }
            let resolvedRoot = memo?.resolvedRoot(rootPath, resolve) ?? resolve()
            resolvedPath = path.hasPrefix(rootPath) ? resolvedRoot + path.dropFirst(rootPath.count) : path
        } else {
            resolvedPath = url.deletingLastPathComponent().resolvingSymlinksInPath()
                .appendingPathComponent(url.lastPathComponent).path
        }
        if resolvedPath != path, let service = fileProviderService(path: resolvedPath) { return service }
        if isUbiquitous(url) { return .iCloud }
        return .other(name: nil)
    }

    static func isUbiquitous(_ url: URL) -> Bool {
        if let answer = ubiquitousOverride?(url) { return answer }
        #if canImport(Darwin)
        return (try? url.resourceValues(forKeys: [.isUbiquitousItemKey]))?.isUbiquitousItem == true
        #else
        return false
        #endif
    }

    /// `lstat` of one path (or the test's answer).
    static func lstatOutcome(_ path: String) -> StatOutcome {
        if let answer = lstatOverride?(path) { return answer }
        #if canImport(Darwin) || canImport(Glibc)
        var info = stat()
        guard lstat(path, &info) == 0 else {
            let code = errno
            return code == ENOENT || code == ENOTDIR ? .missing : .failed(code)
        }
        #if canImport(Darwin)
        let dataless = info.st_flags & datalessFlag != 0
        #else
        let dataless = false
        #endif
        return .found(dataless: dataless, directory: UInt32(info.st_mode) & 0o170000 == 0o040000)
        #else
        // other systems (Windows: RF-41) – only whether something is there
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return .missing }
        return .found(dataless: false, directory: isDir.boolValue)
        #endif
    }

    /// The value of an extended attribute as text (macOS), nil when there is none.
    static func attribute(_ name: String, at path: String, followLinks: Bool) -> String? {
        #if canImport(Darwin)
        let options: Int32 = followLinks ? 0 : XATTR_NOFOLLOW
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = getxattr(path, name, &buffer, buffer.count, 0, options)
        guard count >= 0 else { return nil }
        return String(decoding: buffer.prefix(count), as: UTF8.self)
        #else
        return nil
        #endif
    }

    /// An everyday reason for an errno.
    static func reason(_ code: Int32) -> String {
        if code == EACCES || code == EPERM { return "keine Leserechte" }
        return String(cString: strerror(code))
    }
}
