import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if os(Windows)
import WinSDK
import ucrt
#endif

/// A sync service that keeps files only online until they are needed (placeholders). Found only from what can be
/// observed – an attribute of the file, the `dataless` flag together with a folder the system names
/// (`…/Library/CloudStorage/<Dienst>-…`, `…/Library/Mobile Documents/…`), a file ending – never from a folder name a
/// person chose (`~/Dropbox` says nothing about placeholders).
public enum OnDemandService: Sendable, Hashable {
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

/// What is known about where the pool lies – for the message when it doesn't answer (`PoolPresenceNotice.stalled`).
/// Filled by `PoolFile.location`; nil fields: not known.
public struct PoolLocation: Equatable, Sendable {
    /// The sync service of the pool folder, when it can be made out.
    public var service: OnDemandService?
    /// The kind of drive, when it isn't an ordinary local one (network drive, connected cloud storage) – the raw name
    /// of the file system (`smbfs`, `fuse.rclone`, Windows `DRIVE_REMOTE`); in words: `PoolPresenceNotice.mountLabel`.
    public var mount: String?
    /// Whether the service loads files only on demand there (true), keeps them local (false), or nil: not known.
    public var onDemand: Bool?

    public init(service: OnDemandService? = nil, mount: String? = nil, onDemand: Bool? = nil) {
        self.service = service
        self.mount = mount
        self.onDemand = onDemand
    }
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
    /// Asked on the reader thread; no answer in time is nil.
    /// Windows: the folder's attributes – `FILE_ATTRIBUTE_PINNED` → true, `FILE_ATTRIBUTE_UNPINNED` → false (every
    /// cloud service that uses the system's cloud files shows its „Immer auf diesem Gerät behalten“ like that).
    public static func keptLocal(folder: URL) -> Bool? {
        if let windows = windowsQueries {
            let answer = try? onReader(folder.lastPathComponent, limit: limit) { windows.attributes(folder.path) }
            guard case .attributes(let value)? = answer else { return nil }
            return keptLocal(windowsAttributes: value)
        }
        let pair = (try? onReader(folder.lastPathComponent, limit: limit) {
            (attribute(kDrivePinAttribute, at: folder.path, followLinks: true),
             attribute(kDriveStatusAttribute, at: folder.path, followLinks: true))
        }) ?? nil
        return keptLocal(pin: pair?.0, status: pair?.1)
    }

    /// kDrive: the pin state, unless the folder itself lies only online (`O`) – kDrive 3.x keeps a `P` from before
    /// when the folder is switched to „nur online“ (RF-74), so `P` with `O` isn't „set to stay, still loading“.
    static func keptLocal(pin: String?, status: String?) -> Bool? {
        if status?.first == "O" { return false }
        return keptLocal(pin: pin)
    }

    /// The service `RELAYBOX_DEBUG_NUR_ONLINE` pretends for a path part named `name`, or nil.
    /// Asked for every file looked at: reads the one variable (`getenv`), not the whole environment.
    static func debugOnlineOnly(name: String) -> OnDemandService? {
        #if os(Windows)
        let raw = ProcessInfo.processInfo.environment[debugOnlineOnlyVariable]
        #else
        let raw = getenv(debugOnlineOnlyVariable).map { String(cString: $0) }
        #endif
        guard let raw, !raw.isEmpty else { return nil }
        return debugOnlineOnly(name: name, raw: raw)
    }

    static func debugOnlineOnly(name: String, environment: [String: String]) -> OnDemandService? {
        guard let raw = environment[debugOnlineOnlyVariable], !raw.isEmpty else { return nil }
        return debugOnlineOnly(name: name, raw: raw)
    }

    private static func debugOnlineOnly(name: String, raw: String) -> OnDemandService? {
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

    // MARK: - Reading and listing

    /// Why a pool file whose content is only zero bytes (or empty where Relaybox always writes something) isn't used.
    public static let notFullyLoadedReason = "ist noch nicht fertig geladen (leerer Inhalt)"

    /// Tests only: runs after the first look and before the file is opened.
    nonisolated(unsafe) static var beforeOpenHook: (@Sendable (URL) -> Void)?
    /// Tests only: answers the second look at the opened file (nil = look as usual).
    nonisolated(unsafe) static var descriptorPresenceOverride: (@Sendable (URL) -> FilePresence?)?

    /// The content of a pool file. A file the sync service keeps only online (or is still loading) is never opened:
    /// `PoolError.notLocal`. A missing file throws `CocoaError.fileReadNoSuchFile`; everything else that keeps it
    /// from being read safely – no rights, no regular file, only zero bytes – is `PoolError.unreadable`. Looking and
    /// reading run on the reader thread and may take `limit` seconds (`PoolError.timedOut`, see `onReader`).
    public static func read(_ url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.limit) throws -> Data {
        try read(url, root: root, limit: limit, stalls: true)
    }

    /// `read` with `stalls: false` for attachments: a big file on a slow drive is no hang – a limit that runs out
    /// doesn't make the rest of the run give up (`stalled`).
    static func read(_ url: URL, root: URL?, limit: TimeInterval, stalls: Bool) throws -> Data {
        guard let data = try readIfPresent(url, root: root, memo: nil, limit: limit, stalls: stalls) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        return data
    }

    /// Like `read`, but nil when the file doesn't exist (and no placeholder of it lies next to it).
    public static func readIfPresent(_ url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.limit) throws -> Data? {
        try readIfPresent(url, root: root, memo: nil, limit: limit)
    }

    static func readIfPresent(_ url: URL, root: URL?, memo: FolderMemo?, limit: TimeInterval = PoolFile.limit,
                              stalls: Bool = true) throws -> Data? {
        try onReader(url.lastPathComponent, limit: limit, stalls: stalls) {
            try readNow(url, root: root, memo: memo)
        }
    }

    /// The reading itself (on the reader thread).
    private static func readNow(_ url: URL, root: URL?, memo: FolderMemo?) throws -> Data? {
        let name = url.lastPathComponent
        switch try presenceNow(of: url, root: root, memo: memo) {
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(name, service)
        case .missing:
            return nil
        case .local:
            break
        }
        beforeOpenHook?(url)
        guard let data = try openAndRead(url, root: root, memo: memo) else { return nil }
        // what some services hand out for a placeholder read past them: never real content
        if !data.isEmpty, !data.contains(where: { $0 != 0 }) {
            throw TaskPool.PoolError.unreadable(name, notFullyLoadedReason)
        }
        return data
    }

    #if canImport(Darwin) || canImport(Glibc)
    /// Opens without blocking (kDrive lets such an open pass instead of stopping the process; a FIFO doesn't hang),
    /// looks at the open file once more – an open like this hands out a placeholder's empty content as if it were
    /// real – and only then reads.
    private static func openAndRead(_ url: URL, root: URL?, memo: FolderMemo?) throws -> Data? {
        let name = url.lastPathComponent
        let fd: Int32
        if let injected = openErrorOverride?(url) {
            errno = injected
            fd = -1
        } else {
            fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        }
        guard fd >= 0 else {
            let code = errno
            if code == ENOENT || code == ENOTDIR { return nil }
            if isDatalessError(code) { throw TaskPool.PoolError.notLocal(name, datalessService(url, root: root, memo: memo)) }
            throw TaskPool.PoolError.unreadable(name, reason(code))
        }
        defer { close(fd) }
        switch presence(ofDescriptor: fd, url: url, root: root, memo: memo) {
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(name, service)
        case .local, .missing:
            break
        }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw TaskPool.PoolError.unreadable(name, reason(errno)) }
        guard UInt32(info.st_mode) & 0o170000 == 0o100000 else {
            throw TaskPool.PoolError.unreadable(name, "keine gewöhnliche Datei")
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { systemRead(fd, $0.baseAddress, $0.count) }
            if count > 0 {
                data.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                return data
            } else {
                let code = errno
                if code == EINTR { continue }
                if isDatalessError(code) { throw TaskPool.PoolError.notLocal(name, datalessService(url, root: root, memo: memo)) }
                throw TaskPool.PoolError.unreadable(name, reason(code))
            }
        }
    }

    private static func systemRead(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
        #if canImport(Darwin)
        Darwin.read(fd, buffer, count)
        #else
        Glibc.read(fd, buffer, count)
        #endif
    }

    /// The second look, at the open file: kDrive's status attribute and the dataless flag.
    static func presence(ofDescriptor fd: Int32, url: URL, root: URL?, memo: FolderMemo?) -> FilePresence {
        if let answer = descriptorPresenceOverride?(url) { return answer }
        #if canImport(Darwin)
        var buffer = [UInt8](repeating: 0, count: 64)
        let count = fgetxattr(fd, kDriveStatusAttribute, &buffer, buffer.count, 0, 0)
        if count >= 0, let kDrive = kDrivePresence(status: String(decoding: buffer.prefix(count), as: UTF8.self)) {
            return kDrive
        }
        var info = stat()
        if fstat(fd, &info) == 0, info.st_flags & datalessFlag != 0 {
            return .onlineOnly(datalessService(url, root: root, memo: memo))
        }
        #endif
        return .local
    }
    #elseif os(Windows)
    /// Windows: opens with every sharing mode – a sync program or virus scanner that holds the file open doesn't block
    /// reading – and with `FILE_FLAG_OPEN_NO_RECALL`, so opening never makes a cloud service load the file; then looks
    /// at the open file once more (`GetFileInformationByHandle`: a placeholder's attributes – the state may have
    /// changed since the first look, or that look failed) and only then reads. [Spike RF-35 (j), 18.12.2026: opening with
    /// `FILE_FLAG_OPEN_NO_RECALL` works and reads a file marked `OFFLINE`; ohne echten Sync-Dienst sagt das nichts über
    /// das Laden – Abnahme mit echtem Sync-Dienst RF-47]
    private static func openAndRead(_ url: URL, root: URL?, memo: FolderMemo?) throws -> Data? {
        let name = url.lastPathComponent
        if let answer = descriptorPresenceOverride?(url) {
            switch answer {
            case .onlineOnly(let service), .loading(let service): throw TaskPool.PoolError.notLocal(name, service)
            case .local, .missing: break
            }
        }
        let path = PathRules.windowsNativePath(url.path)
        let share = DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let flags = DWORD(windowsOpenFlags)
        let opened = path.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(truncatingIfNeeded: GENERIC_READ), share, nil, DWORD(truncatingIfNeeded: OPEN_EXISTING), flags, nil)
        }
        guard let handle = opened, handle != INVALID_HANDLE_VALUE else {
            let code = GetLastError()
            let attributes = path.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
            let isFolder = attributes != DWORD.max && attributes & DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_DIRECTORY) != 0
            guard let reason = windowsOpenFailure(UInt32(code), isFolder: isFolder) else { return nil }
            throw TaskPool.PoolError.unreadable(name, reason)
        }
        defer { CloseHandle(handle) }
        var info = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(handle, &info) else {
            throw TaskPool.PoolError.unreadable(name, windowsReason(UInt32(GetLastError())))
        }
        if windowsNotLocal(attributes: UInt32(info.dwFileAttributes)) {
            throw TaskPool.PoolError.notLocal(name, datalessService(url, root: root, memo: memo))
        }
        guard GetFileType(handle) == DWORD(truncatingIfNeeded: FILE_TYPE_DISK) else {
            throw TaskPool.PoolError.unreadable(name, "keine gewöhnliche Datei")
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            var count: DWORD = 0
            let ok = buffer.withUnsafeMutableBytes { ReadFile(handle, $0.baseAddress, DWORD($0.count), &count, nil) }
            guard ok else { throw TaskPool.PoolError.unreadable(name, windowsReason(UInt32(GetLastError()))) }
            if count == 0 { return data }
            data.append(contentsOf: buffer[0..<Int(count)])
        }
    }
    #else
    /// Other systems – plain reading.
    private static func openAndRead(_ url: URL, root: URL?, memo: FolderMemo?) throws -> Data? {
        let name = url.lastPathComponent
        if let answer = descriptorPresenceOverride?(url) {
            switch answer {
            case .onlineOnly(let service), .loading(let service): throw TaskPool.PoolError.notLocal(name, service)
            case .local, .missing: break
            }
        }
        do {
            return try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            throw TaskPool.PoolError.unreadable(name, error.localizedDescription)
        }
    }
    #endif

    /// What a failed open of a pool file means under Windows (`GetLastError`): nil = the file isn't there
    /// (`ERROR_FILE_NOT_FOUND`, `ERROR_PATH_NOT_FOUND`), else the everyday reason. `isFolder`: a folder is at the path
    /// (opening one as a file is refused with `ERROR_ACCESS_DENIED`). A pure function – tested on every system.
    static func windowsOpenFailure(_ code: UInt32, isFolder: Bool) -> String? {
        switch code {
        case 2, 3:  // ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND
            return nil
        case 5:  // ERROR_ACCESS_DENIED
            return isFolder ? "keine gewöhnliche Datei" : "keine Leserechte"
        default:
            return windowsReason(code)
        }
    }

    /// An everyday reason for a Windows error code (`GetLastError`).
    static func windowsReason(_ code: UInt32) -> String {
        switch code {
        case 5:  // ERROR_ACCESS_DENIED
            return "keine Leserechte"
        case 32, 33:  // ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION
            return "ein anderes Programm hält die Datei gerade gesperrt, etwa ein Sync-Programm oder Virenscanner"
        default:
            return "Windows meldet Fehler \(code)"
        }
    }

    /// The entries of a pool folder – the one place that lists pool folders. A folder that lies only online is not
    /// listed (that would make the service load it and block): `PoolError.notLocal`. A missing folder is empty; one
    /// that can't be listed is `PoolError.unreadable`.
    public static func list(_ dir: URL, root: URL? = nil, limit: TimeInterval = PoolFile.limit) throws -> [URL] {
        try list(dir, root: root, memo: nil, limit: limit)
    }

    static func list(_ dir: URL, root: URL?, memo: FolderMemo?, limit: TimeInterval = PoolFile.limit) throws -> [URL] {
        try onReader(dir.lastPathComponent, limit: limit) {
            try listNow(dir, root: root, memo: memo)
        }
    }

    /// The listing itself (on the reader thread).
    private static func listNow(_ dir: URL, root: URL?, memo: FolderMemo?) throws -> [URL] {
        let name = dir.lastPathComponent
        switch try presenceNow(of: dir, root: root, memo: memo) {
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(name, service)
        case .missing:
            return []
        case .local:
            break
        }
        if let windows = windowsQueries {
            return try windowsList(dir, queries: windows, memo: memo)
        }
        do {
            // by path, not `contentsOfDirectory(at:)`: that one doesn't follow a link at `dir` itself on macOS („Not a
            // directory“) – a pool folder reached through a link (into a sync folder) would lose its own files, and
            // `rb` and the app would count differently when one names the pool by the link and the other doesn't
            return try FileManager.default.contentsOfDirectory(atPath: dir.path).map {
                dir.appendingPathComponent($0, isDirectory: false)
            }
        } catch CocoaError.fileReadNoSuchFile {
            return []
        } catch {
            if let code = posixCode(of: error), isDatalessError(code) {
                throw TaskPool.PoolError.notLocal(name, datalessService(dir, root: root, memo: memo))
            }
            throw TaskPool.PoolError.unreadable(name, (error as NSError).localizedFailureReason ?? error.localizedDescription)
        }
    }

    /// The errno behind a Foundation error (itself or the underlying one), if there is one.
    static func posixCode(of error: Error) -> Int32? {
        let ns = error as NSError
        if ns.domain == NSPOSIXErrorDomain { return Int32(ns.code) }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
            return Int32(underlying.code)
        }
        return nil
    }

    /// The first entry below `root` that isn't local (path relative to `root`, service) – nil when everything is.
    /// Files are only looked at, never opened; a folder that isn't local isn't listed. Folders that can't be listed
    /// for another reason are left to whoever reads them next. Throws `PoolError.timedOut` when the pool doesn't
    /// answer in time – that is never „everything is local“.
    static func firstNotLocal(below root: URL) throws -> (path: String, service: OnDemandService)? {
        try notLocal(below: root, all: false).first
    }

    /// Every entry below `root` that isn't local: how many, the most frequent service and the first one (path
    /// relative to `root`). A folder that isn't local counts once (it isn't listed). Nil when everything is local.
    static func notLocalSummary(below root: URL) throws -> (count: Int, service: OnDemandService, first: String)? {
        let found = try notLocal(below: root, all: true)
        guard let first = found.first else { return nil }
        var counts: [OnDemandService: Int] = [:]
        for entry in found { counts[entry.service, default: 0] += 1 }
        // the most frequent; on a tie the one seen first
        var best = first.service
        for entry in found where counts[entry.service, default: 0] > counts[best, default: 0] { best = entry.service }
        return (found.count, best, first.path)
    }

    private static func notLocal(below root: URL, all: Bool) throws -> [(path: String, service: OnDemandService)] {
        let memo = FolderMemo()
        let rootPath = PathRules.standardizedPath(root)
        var found: [(path: String, service: OnDemandService)] = []
        func relative(_ url: URL) -> String {
            let path = PathRules.standardizedPath(url)
            return path.hasPrefix(rootPath + "/") ? String(path.dropFirst(rootPath.count + 1)) : url.lastPathComponent
        }
        /// false: stop (the first one is enough)
        func walk(_ dir: URL) throws -> Bool {
            let entries: [URL]
            do {
                entries = try list(dir, root: root, memo: memo)
            } catch TaskPool.PoolError.notLocal(_, let service) {
                found.append((relative(dir), service))
                return all
            } catch let error as TaskPool.PoolError {
                if case .timedOut = error { throw error }
                return true
            } catch {
                return true
            }
            for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let presence: FilePresence
                do {
                    presence = try self.presence(of: entry, root: root, memo: memo)
                } catch let error as TaskPool.PoolError {
                    if case .timedOut = error { throw error }
                    continue
                }
                switch presence {
                case .onlineOnly(let service), .loading(let service):
                    found.append((relative(entry), service))
                    if !all { return false }
                case .missing:
                    continue
                case .local:
                    if case .found(_, directory: true) = try statOutcome(entry), !(try walk(entry)) {
                        return false
                    }
                }
            }
            return true
        }
        do {
            switch try presence(of: root) {
            case .onlineOnly(let service), .loading(let service): return [(root.lastPathComponent, service)]
            case .local, .missing: break
            }
        } catch let error as TaskPool.PoolError {
            if case .timedOut = error { throw error }
        }
        _ = try walk(root)
        return found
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
        private var followedFolders: [String: StatOutcome] = [:]
        private var resolvedRoots: [String: String] = [:]
        private var listedAttributes: [String: UInt32] = [:]

        init() {}

        /// Windows: the attributes a listing (`FindFirstFileExW`) gave for the entries of a folder – only there
        /// `FILE_ATTRIBUTE_RECALL_ON_OPEN` appears, so a later look at one of them uses them as well.
        func noteListed(_ entries: [(path: String, attributes: UInt32)]) {
            lock.lock()
            for entry in entries { listedAttributes[entry.path] = entry.attributes }
            lock.unlock()
        }

        /// What the listing of its folder said about `path` (Windows), nil when it wasn't listed in this run.
        func listed(_ path: String) -> UInt32? {
            lock.lock()
            defer { lock.unlock() }
            return listedAttributes[path]
        }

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

        /// Like `folder`, for what a path stands for with links followed (`followedOutcome`).
        func followed(_ path: String, _ look: () -> StatOutcome) -> StatOutcome {
            lock.lock()
            if let known = followedFolders[path] {
                lock.unlock()
                return known
            }
            lock.unlock()
            let outcome = look()
            lock.lock()
            followedFolders[path] = outcome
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

    /// Whether `url` lies only online, is being loaded, is local or doesn't exist – without opening it. Runs on the
    /// reader thread (on a dead drive even `lstat` hangs): `PoolError.timedOut` after `limit` seconds.
    public static func presence(of url: URL, limit: TimeInterval = PoolFile.limit) throws -> FilePresence {
        try presence(of: url, root: nil, memo: nil, limit: limit)
    }

    /// Like `presence(of:)`; with the pool folder `root`, the folders from `root` down to the file are looked at
    /// first: inside a folder that lies only online everything is only online – the file itself is then not even
    /// looked up (looking up a name in such a folder makes the service load the folder and blocks).
    public static func presence(of url: URL, root: URL?, limit: TimeInterval = PoolFile.limit) throws -> FilePresence {
        try presence(of: url, root: root, memo: nil, limit: limit)
    }

    static func presence(of url: URL, root: URL?, memo: FolderMemo?, limit: TimeInterval = PoolFile.limit) throws -> FilePresence {
        try onReader(url.lastPathComponent, limit: limit) {
            try presenceNow(of: url, root: root, memo: memo)
        }
    }

    /// Looks at many pool files (as `presence(of:root:)`; nil: that one couldn't be looked at) – bundled: each job on
    /// the reader thread looks at files until `slice` seconds are over, instead of one job per file (handing a job to
    /// the reader thread costs more than looking at a local file). A job stays far below `limit` unless a single look
    /// hangs – then the run is `stalled` as with `presence`, and `PoolError.timedOut` comes back.
    static func presences(of urls: [URL], root: URL?, memo: FolderMemo?, slice: TimeInterval = 0.2,
                          limit: TimeInterval = PoolFile.limit) throws -> [FilePresence?] {
        var out: [FilePresence?] = []
        out.reserveCapacity(urls.count)
        while out.count < urls.count {
            let start = out.count
            out += try onReader(urls[start].lastPathComponent, limit: limit) { () -> [FilePresence?] in
                let begin = DispatchTime.now().uptimeNanoseconds
                let budget = UInt64(max(0, slice) * 1_000_000_000)
                var part: [FilePresence?] = []
                var index = start
                repeat {
                    part.append(try? presenceNow(of: urls[index], root: root, memo: memo))
                    index += 1
                } while index < urls.count && DispatchTime.now().uptimeNanoseconds - begin < budget
                return part
            }
        }
        return out
    }

    /// The looking itself (on the reader thread).
    static func presenceNow(of url: URL, root: URL?, memo: FolderMemo?) throws -> FilePresence {
        if let answer = presenceOverride?(url) { return answer }
        let name = url.lastPathComponent
        if let service = debugOnlineOnly(name: name) { return .onlineOnly(service) }
        let path = PathRules.standardizedPath(url)

        if let root, let fromFolder = try foldersPresence(above: path, root: root, memo: memo) {
            return fromFolder
        }
        if let listed = memo?.listed(path), windowsNotLocal(attributes: listed) {
            return .onlineOnly(datalessService(url, root: root, memo: memo))
        }
        if let kDrive = kDrivePresence(status: attribute(kDriveStatusAttribute, at: path, followLinks: false)) {
            // kDrive marks a folder „nur online“ (`O`) as well – but lists it at once, without loading anything; only
            // opening one of its files stops the process (probe RF-74). So a folder is looked into, its files decide
            // one by one (each carries the status itself). A File Provider folder (dataless, below) stays as it is.
            if case .found(_, directory: true) = lstatOutcome(path) {} else { return kDrive }
        }
        switch lstatOutcome(path) {
        case .failed(let code) where isDatalessError(code):
            // the system refused to load a dataless folder on the way (macOS, reader thread – see `onReader`)
            return .onlineOnly(datalessService(url, root: root, memo: memo))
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
        let rootPath = PathRules.standardizedPath(root)
        guard path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { return nil }
        let relative = path.dropFirst(rootPath.count).split(separator: "/").map(String.init)
        var folder = rootPath
        // the pool folder itself, then every folder below it down to the parent of `path`
        var folders = [folder]
        for part in relative.dropLast() {
            // not NSString's `appendingPathComponent`: it may fold the `//` of a Windows network path
            folder += folder.hasSuffix("/") ? part : "/" + part
            folders.append(folder)
        }
        for dir in folders {
            let outcome = memo?.folder(dir) { lstatOutcome(dir) } ?? lstatOutcome(dir)
            switch outcome {
            case .missing:
                return .missing
            case .failed(let code) where isDatalessError(code):
                return .onlineOnly(datalessService(URL(fileURLWithPath: dir), root: root, memo: memo))
            case .failed(let code):
                throw TaskPool.PoolError.unreadable((dir as NSString).lastPathComponent, reason(code))
            case .found(_, directory: false):
                // a link to a folder (the pool folder may be one – into a sync folder) stands for that folder; a file
                // where a folder should be – also one that lies only online, e.g. `<id>.json` – has nothing below it
                switch memo?.followed(dir, { followedOutcome(dir) }) ?? followedOutcome(dir) {
                case .found(dataless: true, directory: true):
                    return .onlineOnly(datalessService(URL(fileURLWithPath: dir), root: root, memo: memo))
                case .found(_, directory: true):
                    continue
                case .failed(let code) where isDatalessError(code):
                    return .onlineOnly(datalessService(URL(fileURLWithPath: dir), root: root, memo: memo))
                default:
                    return .missing
                }
            case .found(dataless: true, _):
                return .onlineOnly(datalessService(URL(fileURLWithPath: dir), root: root, memo: memo))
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
        let path = PathRules.standardizedPath(url)
        if let service = fileProviderService(path: path) { return service }
        let resolvedPath: String
        if let root {
            let rootPath = PathRules.standardizedPath(root)
            let resolve = { PathRules.resolvingSymlinks(root).path }
            let resolvedRoot = memo?.resolvedRoot(rootPath, resolve) ?? resolve()
            resolvedPath = path.hasPrefix(rootPath) ? resolvedRoot + path.dropFirst(rootPath.count) : path
        } else {
            resolvedPath = PathRules.resolvingSymlinks(url.deletingLastPathComponent())
                .appendingPathComponent(url.lastPathComponent).path
        }
        if resolvedPath != path, let service = fileProviderService(path: resolvedPath) { return service }
        if let windows = windowsQueries {
            return windowsSyncService(for: root ?? url.deletingLastPathComponent(), queries: windows)
        }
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
        // Windows: the attributes – they say whether the entry is only a placeholder of a cloud service (RF-41)
        if let windows = windowsQueries { return windowsStatOutcome(windows.attributes(path)) }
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
        // other systems – only whether something is there
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return .missing }
        return .found(dataless: false, directory: isDir.boolValue)
        #endif
    }

    /// `stat` of one path – links followed (what a link stands for). Only asked where `lstat` found no folder.
    static func followedOutcome(_ path: String) -> StatOutcome {
        #if canImport(Darwin) || canImport(Glibc)
        var info = stat()
        guard stat(path, &info) == 0 else {
            let code = errno
            return code == ENOENT || code == ENOTDIR || code == ELOOP ? .missing : .failed(code)
        }
        #if canImport(Darwin)
        let dataless = info.st_flags & datalessFlag != 0
        #else
        let dataless = false
        #endif
        return .found(dataless: dataless, directory: UInt32(info.st_mode) & 0o170000 == 0o040000)
        #else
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
        if code < 0 { return windowsReason(UInt32(-Int64(code))) }  // a Windows code (`windowsFailure`)
        if code == EACCES || code == EPERM { return "keine Leserechte" }
        return String(cString: strerror(code))
    }
}

// MARK: - Knocking first, asking and changing

extension PoolFile {
    /// How long writing, deleting or moving one pool entry may take (seconds).
    public static let writeLimit: TimeInterval = 15

    /// Tests only: runs on the reader thread right before a pool file is written (after the looks).
    nonisolated(unsafe) static var beforeWriteHook: (@Sendable (URL) -> Void)?

    /// The first access of every run (`rb`, the cockpit's start and `r`, the app's „Neu einlesen“): looks at the pool
    /// folder and lists it on the reader thread. When the pool doesn't answer in `limit` seconds, the run is
    /// `stalled` before anything else touches the pool (`PoolError.timedOut`). A missing pool folder is no error
    /// here (as before: whoever reads next finds nothing); a pool folder that lies only online is `notLocal`.
    public static func probe(_ poolRoot: URL, limit: TimeInterval = PoolFile.limit) throws {
        let name = poolRoot.lastPathComponent
        try onReader(name, limit: limit) {
            switch try presenceNow(of: poolRoot, root: nil, memo: nil) {
            case .onlineOnly(let service), .loading(let service):
                throw TaskPool.PoolError.notLocal(name, service)
            case .missing:
                return
            case .local:
                _ = try listNow(poolRoot, root: poolRoot, memo: nil)
            }
        }
    }

    /// Whether there is something at a pool path – the one place for such questions. `false` only on the clear
    /// answer of the file system „there is no such file“; something the sync service keeps only online (also
    /// `<Datei>.nextcloud` in place of the file) throws `PoolError.notLocal`, a time limit `PoolError.timedOut` –
    /// neither is „not there“ (Relaybox would create a second `projects.conf` or `organize.json` over it).
    public static func exists(_ url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.limit) throws -> Bool {
        try exists(url, root: root, memo: nil, limit: limit)
    }

    static func exists(_ url: URL, root: URL?, memo: FolderMemo?, limit: TimeInterval = PoolFile.limit) throws -> Bool {
        switch try presence(of: url, root: root, memo: memo, limit: limit) {
        case .missing: return false
        case .local: return true
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(url.lastPathComponent, service)
        }
    }

    /// Whether `url` (links followed – a pool folder may be a link into a sync folder) is a folder. A folder that
    /// lies only online is one; nothing there, a file there: false. Time limit: `PoolError.timedOut`.
    public static func folderExists(_ url: URL, limit: TimeInterval = PoolFile.limit) throws -> Bool {
        try onReader(url.lastPathComponent, limit: limit) {
            if let answer = presenceOverride?(url) {
                switch answer {
                case .missing: return false
                case .onlineOnly, .loading: return true
                case .local: break
                }
            }
            if debugOnlineOnly(name: url.lastPathComponent) != nil { return true }
            #if canImport(Darwin) || canImport(Glibc)
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                let code = errno
                if isDatalessError(code) { return true }
                if code == ENOENT || code == ENOTDIR { return false }
                throw TaskPool.PoolError.unreadable(url.lastPathComponent, reason(code))
            }
            return UInt32(info.st_mode) & 0o170000 == 0o040000
            #else
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
            #endif
        }
    }

    /// What `lstat` says about a pool path, asked on the reader thread (`PoolError.timedOut` after `limit`).
    static func statOutcome(_ url: URL, limit: TimeInterval = PoolFile.limit) throws -> StatOutcome {
        try onReader(url.lastPathComponent, limit: limit) { lstatOutcome(PathRules.standardizedPath(url)) }
    }

    /// The path with every link resolved, asked on the reader thread.
    static func resolvingLinks(_ url: URL, limit: TimeInterval = PoolFile.limit) throws -> URL {
        try onReader(url.lastPathComponent, limit: limit) { PathRules.resolvingSymlinks(url) }
    }

    /// When a pool file was last changed – nil when that can't be found out (also: no answer in time). Never opens it.
    public static func modified(_ url: URL) -> Date? {
        (try? onReader(url.lastPathComponent, limit: limit) {
            (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }) ?? nil
    }

    /// The size of a pool file in bytes – nil when there is none or it can't be found out in time.
    static func size(_ url: URL) -> Int64? {
        (try? onReader(url.lastPathComponent, limit: limit) {
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value
        }) ?? nil
    }

    /// Creates a pool folder (and the folders above it that are missing) – the one place for that. Nothing is created
    /// in a folder that lies only online (`PoolError.notLocal`: creating an entry there would make the service load
    /// the folder). A folder that is there already is fine.
    public static func makeFolder(_ url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.limit) throws {
        try onReader(url.lastPathComponent, limit: limit) {
            switch try presenceNow(of: url, root: root, memo: nil) {
            case .onlineOnly(let service), .loading(let service):
                throw TaskPool.PoolError.notLocal(url.lastPathComponent, service)
            case .local:
                if case .found(_, directory: true) = lstatOutcome(PathRules.standardizedPath(url)) { return }
            case .missing:
                break
            }
            try refuseIfParentNotLocal(of: url, root: root)
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                throw changeError(error, url, root: root)
            }
        }
    }

    /// Writes a pool file atomically – the one place for that. Before: the folder and – when it is there – the file
    /// are looked at; something that lies only online is never written over (`PoolError.notLocal`, nothing written:
    /// an older version would replace the one the service still has to hand out, and `X.json` would appear next to
    /// `X.json.nextcloud`). Runs on the reader thread with `limit`:
    /// - a write that never started (it waited too long in the queue) is `PoolError.timedOut` – nothing written,
    ///   nothing stalled;
    /// - a write that started and doesn't end in time is `PoolError.writeUnclear` and makes the run `stalled` – the
    ///   given-up thread may still write, so there is no second try in this run.
    public static func write(_ data: Data, to url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.writeLimit) throws {
        let name = url.lastPathComponent
        try onReader(name, limit: limit, overrun: .writeUnclear(name)) {
            try refuseIfParentNotLocal(of: url, root: root)
            switch try presenceNow(of: url, root: root, memo: nil) {
            case .onlineOnly(let service), .loading(let service):
                throw TaskPool.PoolError.notLocal(name, service)
            case .local, .missing:
                break
            }
            beforeWriteHook?(url)
            do {
                try writeAtomically(data, to: url)
            } catch {
                throw changeError(error, url, root: root)
            }
        }
    }

    /// Deletes a pool file or folder – the one place for that. Something that lies only online is never deleted
    /// (`PoolError.notLocal`) – also not inside a folder: a folder with anything in it that isn't local stays whole
    /// (deleting a placeholder deletes the copy in the cloud as well). False when there was nothing to delete. Time
    /// limit as with `write`.
    @discardableResult
    public static func remove(_ url: URL, root: URL? = nil, limit: TimeInterval = PoolFile.writeLimit) throws -> Bool {
        let name = url.lastPathComponent
        return try onReader(name, limit: limit, overrun: .writeUnclear(name)) {
            switch try presenceNow(of: url, root: root, memo: nil) {
            case .onlineOnly(let service), .loading(let service):
                throw TaskPool.PoolError.notLocal(name, service)
            case .missing:
                return false
            case .local:
                break
            }
            if case .found(_, directory: true) = lstatOutcome(PathRules.standardizedPath(url)),
               let inside = try firstNotLocal(below: url) {
                throw TaskPool.PoolError.notLocal(name + "/" + inside.path, inside.service)
            }
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                if case .missing = lstatOutcome(PathRules.standardizedPath(url)) { return false }
                throw changeError(error, url, root: root)
            }
            return true
        }
    }

    /// Moves a pool file or folder – the one place for that. Neither something that lies only online is moved nor
    /// anything moved into a folder that lies only online (`PoolError.notLocal`); a missing source throws
    /// `CocoaError.fileNoSuchFile`. Time limit as with `write`.
    public static func move(_ from: URL, to: URL, root: URL? = nil, limit: TimeInterval = PoolFile.writeLimit) throws {
        let name = from.lastPathComponent
        try onReader(name, limit: limit, overrun: .writeUnclear(name)) {
            try requireLocal(from, root: root)
            try refuseIfParentNotLocal(of: to, root: root)
            switch try presenceNow(of: to, root: root, memo: nil) {
            case .onlineOnly(let service), .loading(let service):
                throw TaskPool.PoolError.notLocal(to.lastPathComponent, service)
            case .local, .missing:
                break
            }
            do {
                try FileManager.default.moveItem(at: from, to: to)
            } catch {
                throw changeError(error, from, root: root)
            }
        }
    }

    /// Copies a pool file (moving the pool) or folder (an item's attachments into a shared backlog) – only what lies on
    /// this machine, also everything inside a folder (copying a placeholder would make the service load it), never into
    /// a folder that lies only online. A big file may take `limit` seconds; time limit otherwise as with `write`.
    static func copy(_ from: URL, to: URL, root: URL? = nil, limit: TimeInterval = PoolFile.attachmentLimit) throws {
        let name = from.lastPathComponent
        try onReader(name, limit: limit, overrun: .writeUnclear(to.lastPathComponent)) {
            try requireLocal(from, root: root)
            if case .found(_, directory: true) = lstatOutcome(PathRules.standardizedPath(from)),
               let inside = try firstNotLocal(below: from) {
                throw TaskPool.PoolError.notLocal(name + "/" + inside.path, inside.service)
            }
            try refuseIfParentNotLocal(of: to, root: nil)
            do {
                try FileManager.default.copyItem(at: from, to: to)
            } catch {
                throw changeError(error, from, root: root)
            }
        }
    }

    /// Relative paths of all regular files below `root` (hidden ones included, sorted) – folder by folder through
    /// `list`, each entry looked at on the reader thread. A folder that lies only online or can't be listed is left
    /// out (callers check `notLocalSummary` first); a time limit throws.
    static func regularFiles(below root: URL) throws -> [String] {
        let rootPath = PathRules.standardizedPath(root)
        var out: [String] = []
        func walk(_ dir: URL) throws {
            let entries: [URL]
            do {
                entries = try list(dir, root: root)
            } catch let error as TaskPool.PoolError {
                if case .timedOut = error { throw error }
                return
            }
            for entry in entries {
                switch try statOutcome(entry) {
                case .found(_, directory: true):
                    try walk(entry)
                case .found(_, directory: false):
                    let path = PathRules.standardizedPath(entry)
                    if path.hasPrefix(rootPath + "/") { out.append(String(path.dropFirst(rootPath.count + 1))) }
                case .missing, .failed:
                    continue
                }
            }
        }
        try walk(root)
        return out.sorted()
    }

    // on the reader thread:

    /// Throws `notLocal` unless `url` lies on this machine; a missing one throws `CocoaError.fileNoSuchFile`.
    private static func requireLocal(_ url: URL, root: URL?) throws {
        switch try presenceNow(of: url, root: root, memo: nil) {
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(url.lastPathComponent, service)
        case .missing:
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        case .local:
            break
        }
    }

    /// Throws `notLocal` when the folder `url` goes into lies only online (a missing one is fine – see `makeFolder`).
    private static func refuseIfParentNotLocal(of url: URL, root: URL?) throws {
        let parent = url.deletingLastPathComponent()
        guard PathRules.standardizedPath(parent) != PathRules.standardizedPath(url) else { return }
        switch try presenceNow(of: parent, root: root, memo: nil) {
        case .onlineOnly(let service), .loading(let service):
            throw TaskPool.PoolError.notLocal(parent.lastPathComponent, service)
        case .local, .missing:
            break
        }
    }

    /// A failed change: `EDEADLK` (the system refused to load a dataless entry on the way) is `notLocal`, everything
    /// else stays as Foundation said it.
    private static func changeError(_ error: Error, _ url: URL, root: URL?) -> Error {
        if let code = posixCode(of: error), isDatalessError(code) {
            return TaskPool.PoolError.notLocal(url.lastPathComponent, datalessService(url, root: root, memo: nil))
        }
        return error
    }
}

// MARK: - Writing atomically – the one place

/// A Windows system error code (`GetLastError`) from writing a file – e.g. `ERROR_SHARING_VIOLATION` (32).
public struct WindowsFileError: Error, Equatable, Sendable {
    public let code: UInt32
    public init(code: UInt32) { self.code = code }
}

extension PoolFile {
    /// The waits before the second, third and fourth try of `writeAtomically` when the file is in use.
    static let inUseRetryDelays: [TimeInterval] = [0.05, 0.15, 0.4]

    /// Tests only: replaces one try of `writeAtomically` (on every system the Windows case can be played).
    nonisolated(unsafe) static var atomicAttemptHook: (@Sendable (Data, URL) throws -> Void)?

    /// Writes a file atomically – the one place for that, for pool files (inside `write`, after the checks there) and
    /// for files of this machine (configuration, `.git/info/exclude`, the backlog mirror, the trash, the copy of a
    /// shared backlog). Pool files never come here directly – only through `write`.
    ///
    /// Under Windows a sync program or virus scanner may hold the file open for a moment (`ERROR_SHARING_VIOLATION`,
    /// `ERROR_ACCESS_DENIED`): then it is tried again up to three times, after 50, 150 and 400 ms. When the last try
    /// fails too: `PoolError.fileInUse` – the old file is unchanged. macOS and Linux: one try, as always (no error there
    /// counts as „in use“); the bytes written are the same as before.
    public static func writeAtomically(_ data: Data, to url: URL) throws {
        try writeAtomically(data, to: url, delays: inUseRetryDelays, attempt: atomicAttemptHook ?? atomicAttempt,
                            sleep: { Thread.sleep(forTimeInterval: $0) })
    }

    /// `writeAtomically` with the waits, one try and the waiting injected.
    static func writeAtomically(_ data: Data, to url: URL, delays: [TimeInterval],
                                attempt: (Data, URL) throws -> Void, sleep: (TimeInterval) -> Void) throws {
        var waits = delays[...]
        while true {
            do {
                try attempt(data, url)
                return
            } catch where isInUse(error) {
                guard let wait = waits.popFirst() else { throw TaskPool.PoolError.fileInUse(url.lastPathComponent) }
                sleep(wait)
            }
        }
    }

    /// True for an error that says another program holds the file open – only Windows reports it like that.
    static func isInUse(_ error: Error) -> Bool {
        if let windows = error as? WindowsFileError { return isInUse(windowsCode: windows.code) }
        #if os(Windows)
        // another Foundation call may name the system's code as the error or as its underlying error. Not Foundation's
        // atomic write: Spike RF-35 (c) got NSCocoaErrorDomain 513 without an underlying error – the reason why
        // `atomicAttempt` replaces the file through `MoveFileExW` itself
        var current: NSError? = error as NSError
        while let ns = current {
            if ns.domain.contains("Windows") || ns.domain.contains("Win32"),
               isInUse(windowsCode: UInt32(truncatingIfNeeded: ns.code)) { return true }
            current = ns.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        #endif
        return false
    }

    /// `ERROR_SHARING_VIOLATION` (32) and `ERROR_ACCESS_DENIED` (5): the file is held open by another program (when
    /// replacing a file, Windows also says „access denied“ for a file opened without `FILE_SHARE_DELETE`).
    static func isInUse(windowsCode code: UInt32) -> Bool {
        code == 32 || code == 5
    }

    /// One try. POSIX: Foundation's atomic write (a temporary file next to it, then renamed – as always). Windows: a
    /// temporary file next to it, then put in place by `windowsReplace`, so the system's error code is known; the
    /// temporary file is removed when that fails. Not `Data.write(options: .atomic)`: Spike RF-35 (c) – over a file
    /// another process holds open, even one that shares deleting, it fails with NSCocoaErrorDomain 513 („keine
    /// Berechtigung“) and no system code, so the in-use case could not be told apart. Tested in the CI under Windows
    /// with a holder that shares only reading and one that also shares deleting.
    private static func atomicAttempt(_ data: Data, _ url: URL) throws {
        #if os(Windows)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temp)
        let source = PathRules.windowsNativePath(temp.path)
        let target = PathRules.windowsNativePath(url.path)
        if let code = windowsReplace(source, over: target) {
            try? FileManager.default.removeItem(at: temp)
            throw WindowsFileError(code: code)
        }
        #else
        try data.write(to: url, options: .atomic)
        #endif
    }

    #if os(Windows)
    /// How the last `windowsReplace` put the file in place – for the log of the Windows tests.
    nonisolated(unsafe) static var lastWindowsReplace: String?

    /// Puts `source` in place of `target` (both Windows paths); nil when it worked, else the system's error code.
    /// First renamed with POSIX semantics (`SetFileInformationByHandle` with `FileRenameInfoEx`,
    /// `FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS`; NTFS from Windows 10 1607 on): that
    /// also replaces a file another program holds open while it shares deleting – a sync program, a virus scanner.
    /// `MoveFileExW` doesn't (CI run 50239795075: „in use“ even then). When the rename fails – an older system, FAT, a
    /// network drive, or a holder that doesn't share deleting – `MoveFileExW` with `MOVEFILE_REPLACE_EXISTING |
    /// MOVEFILE_WRITE_THROUGH`, as before; its code is the answer.
    static func windowsReplace(_ source: String, over target: String) -> UInt32? {
        if posixRename(source, over: target) {
            lastWindowsReplace = "FileRenameInfoEx"
            return nil
        }
        let flags = DWORD(truncatingIfNeeded: MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)
        let moved = source.withCString(encodedAs: UTF16.self) { from in
            target.withCString(encodedAs: UTF16.self) { to in MoveFileExW(from, to, flags) }
        }
        guard moved else { return UInt32(GetLastError()) }
        lastWindowsReplace = "MoveFileExW"
        return nil
    }

    /// `FileRenameInfoEx` (22 in `FILE_INFO_BY_HANDLE_CLASS`) – written out: the WinSDK module may not carry the value.
    private static let fileRenameInfoEx = FILE_INFO_BY_HANDLE_CLASS(rawValue: 22)
    /// `FILE_RENAME_FLAG_REPLACE_IF_EXISTS | FILE_RENAME_FLAG_POSIX_SEMANTICS`
    private static let posixReplaceFlags: DWORD = 0x1 | 0x2

    /// The rename with POSIX semantics; true when it worked.
    private static func posixRename(_ source: String, over target: String) -> Bool {
        // DELETE (0x00010000): the right a rename needs
        let opened = source.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(0x0001_0000), DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE),
                        nil, DWORD(truncatingIfNeeded: OPEN_EXISTING), DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle = opened, handle != INVALID_HANDLE_VALUE else { return false }
        defer { CloseHandle(handle) }
        // FILE_RENAME_INFO: the flags (a union with ReplaceIfExists), RootDirectory, FileNameLength (bytes, without the
        // closing 0) and the name (here the full path) right behind – laid out by hand, the struct ends with `FileName[1]`
        let name = Array(target.utf16)
        let nameOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \FILE_RENAME_INFO.FileName)!
        let rootOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \FILE_RENAME_INFO.RootDirectory)!
        let lengthOffset = MemoryLayout<FILE_RENAME_INFO>.offset(of: \FILE_RENAME_INFO.FileNameLength)!
        let size = max(MemoryLayout<FILE_RENAME_INFO>.size, nameOffset + (name.count + 1) * 2)
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<FILE_RENAME_INFO>.alignment)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: size)
        buffer.storeBytes(of: posixReplaceFlags, as: DWORD.self)
        buffer.storeBytes(of: nil, toByteOffset: rootOffset, as: HANDLE?.self)
        buffer.storeBytes(of: DWORD(name.count * 2), toByteOffset: lengthOffset, as: DWORD.self)
        for (i, unit) in name.enumerated() {
            buffer.storeBytes(of: unit, toByteOffset: nameOffset + i * 2, as: UInt16.self)
        }
        return SetFileInformationByHandle(handle, fileRenameInfoEx, buffer, DWORD(size))
    }
    #endif
}

// MARK: - Windows: placeholders of the system's cloud files (RF-41)

/// Under Windows, cloud services report their placeholders through one interface of the system (cloud files, from
/// Windows 10 1709 on): the state lies in the attributes of a file or folder. Relaybox reads them without opening
/// anything – `GetFileAttributesW` for one path, the listing of the folder (`FindFirstFileExW`) for its entries (only
/// there `FILE_ATTRIBUTE_RECALL_ON_OPEN` appears) – and asks the system for the name of the service once per pool folder
/// (`CfGetSyncRootInfoByPath`). The decisions are pure functions, the questions are injectable: every case is tested on
/// every system. Which service sets which attribute and reports which name is [unbelegt → RF-47]; Google Drive streams
/// through a drive of its own – there only the time limit helps.
extension PoolFile {
    /// `FILE_ATTRIBUTE_*` values (Microsoft, `winnt.h`) – written out, so they are the same on every system.
    enum WindowsAttribute {
        static let directory: UInt32 = 0x0000_0010
        /// The data isn't available at once (an old flag some services still set).
        static let offline: UInt32 = 0x0000_1000
        /// No local counterpart at all – the entry is virtual (appears only when listing).
        static let recallOnOpen: UInt32 = 0x0004_0000
        /// The user asked to keep it on this machine for good („Immer auf diesem Gerät behalten“).
        static let pinned: UInt32 = 0x0008_0000
        /// The user asked to free it up again („Speicherplatz freigeben“).
        static let unpinned: UInt32 = 0x0010_0000
        /// Not fully on this machine – reading the data fetches it from afar.
        static let recallOnDataAccess: UInt32 = 0x0040_0000
        /// Any of these: the entry isn't (fully) on this machine.
        static let notLocal: UInt32 = offline | recallOnOpen | recallOnDataAccess
    }

    /// `FILE_FLAG_OPEN_NO_RECALL | FILE_FLAG_SEQUENTIAL_SCAN` for opening a pool file under Windows: opening never makes
    /// the cloud service load the file (the look at the open file catches a placeholder).
    static let windowsOpenFlags: UInt32 = 0x0010_0000 | 0x0800_0000

    /// Whether these attributes say the entry lies only online: `RECALL_ON_DATA_ACCESS`, `RECALL_ON_OPEN` or `OFFLINE`.
    /// `PINNED` alone says nothing about the data being there – such an entry is local.
    static func windowsNotLocal(attributes: UInt32) -> Bool {
        attributes & WindowsAttribute.notLocal != 0
    }

    /// Whether a folder is kept on this machine for good: `PINNED` → true, `UNPINNED` → false, neither → nil.
    static func keptLocal(windowsAttributes attributes: UInt32?) -> Bool? {
        guard let attributes else { return nil }
        if attributes & WindowsAttribute.pinned != 0 { return true }
        if attributes & WindowsAttribute.unpinned != 0 { return false }
        return nil
    }

    /// What `GetFileAttributesW` said about one path.
    public enum WindowsAttributeAnswer: Sendable, Equatable {
        case attributes(UInt32)
        /// `INVALID_FILE_ATTRIBUTES` – the code `GetLastError` gave.
        case error(UInt32)
    }

    /// One entry of a folder listing with its attributes.
    public struct WindowsListedEntry: Sendable, Equatable {
        public var name: String
        public var attributes: UInt32

        public init(name: String, attributes: UInt32) {
            self.name = name
            self.attributes = attributes
        }
    }

    /// What listing a folder (`FindFirstFileExW`) gave.
    public enum WindowsListing: Sendable, Equatable {
        /// The entries, without `.` and `..`.
        case entries([WindowsListedEntry])
        /// The code `GetLastError` gave.
        case error(UInt32)
    }

    /// The questions Relaybox asks Windows about pool entries – real under Windows (`.system`, `Platform/CloudFiles.swift`),
    /// played in the tests on every system. Paths come as Relaybox has them; the real questions make Windows paths of them.
    public struct WindowsFileQueries: Sendable {
        /// `GetFileAttributesW` – never opens the entry.
        public var attributes: @Sendable (_ path: String) -> WindowsAttributeAnswer
        /// The entries of a folder with their attributes (`FindFirstFileExW`).
        public var listing: @Sendable (_ path: String) -> WindowsListing
        /// The provider name of the sync folder a path lies in (`CfGetSyncRootInfoByPath`), nil when there is none or the
        /// question fails.
        public var syncProviderName: @Sendable (_ path: String) -> String?

        public init(attributes: @escaping @Sendable (_ path: String) -> WindowsAttributeAnswer,
                    listing: @escaping @Sendable (_ path: String) -> WindowsListing,
                    syncProviderName: @escaping @Sendable (_ path: String) -> String?) {
            self.attributes = attributes
            self.listing = listing
            self.syncProviderName = syncProviderName
        }
    }

    /// Tests only: plays Windows on any system – looks, listings and the service then go through these questions.
    nonisolated(unsafe) static var windowsQueriesOverride: WindowsFileQueries?

    /// The questions to Windows – nil on the other systems (unless a test plays Windows).
    static var windowsQueries: WindowsFileQueries? {
        if let played = windowsQueriesOverride { return played }
        #if os(Windows)
        return .system
        #else
        return nil
        #endif
    }

    /// What one answer of `GetFileAttributesW` means: `ERROR_FILE_NOT_FOUND` (2), `ERROR_PATH_NOT_FOUND` (3) and
    /// `ERROR_INVALID_NAME` (123) are „there is no such file“; `ERROR_ACCESS_DENIED` (5) is no rights; anything else a
    /// failed look (never „local“). A placeholder is `dataless` – the same way as the File Provider's on macOS.
    static func windowsStatOutcome(_ answer: WindowsAttributeAnswer) -> StatOutcome {
        switch answer {
        case .attributes(let value):
            return .found(dataless: windowsNotLocal(attributes: value), directory: value & WindowsAttribute.directory != 0)
        case .error(let code):
            switch code {
            case 2, 3, 123: return .missing
            default: return .failed(windowsFailure(code))
            }
        }
    }

    /// A Windows error code where `StatOutcome.failed` holds an errno: negative, so it never meets one
    /// (`reason` gives the everyday Windows reason for it).
    static func windowsFailure(_ code: UInt32) -> Int32 {
        -Int32(truncatingIfNeeded: min(code, UInt32(Int32.max)))
    }

    /// The provider name of the sync folder a path lies in – under Windows the Cloud Files API, elsewhere nil.
    static func windowsSyncProviderName(_ path: String) -> String? {
        #if os(Windows)
        return CloudFiles.syncProviderName(path)
        #else
        return nil
        #endif
    }

    /// Lists a pool folder under Windows and remembers the attributes of its entries for this run (`FolderMemo`).
    static func windowsList(_ dir: URL, queries: WindowsFileQueries, memo: FolderMemo?) throws -> [URL] {
        switch queries.listing(dir.path) {
        case .entries(let entries):
            let urls = entries.filter { $0.name != "." && $0.name != ".." }.map { entry in
                (url: dir.appendingPathComponent(entry.name, isDirectory: entry.attributes & WindowsAttribute.directory != 0),
                 attributes: entry.attributes)
            }
            memo?.noteListed(urls.map { (PathRules.standardizedPath($0.url), $0.attributes) })
            return urls.map(\.url)
        case .error(let code):
            // ERROR_FILE_NOT_FOUND (an empty drive root), ERROR_PATH_NOT_FOUND: nothing in there
            if code == 2 || code == 3 { return [] }
            throw TaskPool.PoolError.unreadable(dir.lastPathComponent, windowsReason(code))
        }
    }

    /// The service of the sync folder `folder` lies in – asked once per folder and run (`resetStall` forgets it), from the
    /// provider name the system reports. No name (no sync folder, the question failed, `cldapi.dll` missing): the
    /// service isn't known – the message then says „der Sync-Dienst“ and „Immer auf diesem Gerät behalten“.
    static func windowsSyncService(for folder: URL, queries: WindowsFileQueries) -> OnDemandService {
        let key = PathRules.standardizedPath(folder)
        let name = providerNames.value(key) { queries.syncProviderName(key) }
        guard let name, !name.trimmingCharacters(in: .whitespaces).isEmpty else { return .other(name: nil) }
        return service(fromProviderName: name)
    }

    /// The provider names already asked for in this run (also „none“).
    private static let providerNames = OnceMemo()

    /// Forgets the provider names asked for (a new run, `resetStall`).
    static func forgetProviderNames() {
        providerNames.clear()
    }

    /// The name in a `CF_SYNC_ROOT_PROVIDER_INFO` as `CfGetSyncRootInfoByPath` filled it: after the status (4 bytes)
    /// `ProviderName` – 256 UTF-16 characters, ended by a zero. Nil when it is empty or the buffer is too short.
    static func providerName(fromProviderInfo bytes: [UInt8]) -> String? {
        guard bytes.count >= cfProviderNameOffset + 2 else { return nil }
        let end = min(bytes.count, cfProviderNameOffset + 2 * (cfMaxProviderNameLength + 1))
        var units: [UInt16] = []
        var i = cfProviderNameOffset
        while i + 1 < end {
            let unit = UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8  // little endian, as on every Windows machine
            if unit == 0 { break }
            units.append(unit)
            i += 2
        }
        let name = String(decoding: units, as: UTF16.self).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// `CF_SYNC_ROOT_INFO_PROVIDER` (`CF_SYNC_ROOT_INFO_CLASS`).
    static let cfSyncRootInfoProvider: Int32 = 2
    /// `CF_MAX_PROVIDER_NAME_LENGTH` and `CF_MAX_PROVIDER_VERSION_LENGTH`.
    static let cfMaxProviderNameLength = 255
    /// Where `ProviderName` starts in `CF_SYNC_ROOT_PROVIDER_INFO` (after `ProviderStatus`, a 4-byte enum).
    static let cfProviderNameOffset = 4
    /// The size of `CF_SYNC_ROOT_PROVIDER_INFO`: status, name and version.
    static let cfProviderInfoSize = cfProviderNameOffset + 2 * 2 * (cfMaxProviderNameLength + 1)
}

/// Answers asked once per key (nil answers included). Thread-safe.
final class OnceMemo: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [String: String?] = [:]

    func value(_ key: String, _ ask: () -> String?) -> String? {
        lock.lock()
        if let answer = known[key] {
            lock.unlock()
            return answer
        }
        lock.unlock()
        let answer = ask()
        lock.lock()
        known[key] = .some(answer)
        lock.unlock()
        return answer
    }

    func clear() {
        lock.lock()
        known = [:]
        lock.unlock()
    }
}

// MARK: - Where the pool lies

extension PoolFile {
    /// How long finding out where the pool lies may take (`location`, the suggestions for a pool folder).
    public static let locationLimit: TimeInterval = 2

    /// The questions `location` asks the system – injectable, so every case can be tested on any system.
    public struct LocationQueries: Sendable {
        /// The pool folder with every link resolved.
        public var resolve: @Sendable (URL) -> URL
        /// An extended attribute of a folder (macOS), nil when there is none.
        public var attribute: @Sendable (_ name: String, _ path: String) -> String?
        /// macOS: the name of the file system a path lies on (`statfs().f_fstypename`: `apfs`, `smbfs`, `macfuse` …).
        public var fileSystemType: @Sendable (_ path: String) -> String?
        /// Linux: the content of `/proc/self/mountinfo`.
        public var mountInfo: @Sendable () -> String?
        /// Windows: the provider name of the sync folder a path lies in (Cloud Files API – RF-41), nil when none.
        public var syncProviderName: @Sendable (_ path: String) -> String?
        /// Windows: whether the drive of a path is a network drive, and the name of its file system.
        public var windowsDrive: @Sendable (_ path: String) -> (remote: Bool, fileSystem: String?)?
        /// Windows: the attributes of a folder (`GetFileAttributesW`), nil when there are none – „angeheftet“ means the
        /// folder stays on this machine.
        public var windowsAttributes: @Sendable (_ path: String) -> UInt32?

        public init(resolve: @escaping @Sendable (URL) -> URL,
                    attribute: @escaping @Sendable (_ name: String, _ path: String) -> String?,
                    fileSystemType: @escaping @Sendable (_ path: String) -> String?,
                    mountInfo: @escaping @Sendable () -> String?,
                    syncProviderName: @escaping @Sendable (_ path: String) -> String?,
                    windowsDrive: @escaping @Sendable (_ path: String) -> (remote: Bool, fileSystem: String?)?,
                    windowsAttributes: @escaping @Sendable (_ path: String) -> UInt32? = { _ in nil }) {
            self.resolve = resolve
            self.attribute = attribute
            self.fileSystemType = fileSystemType
            self.mountInfo = mountInfo
            self.syncProviderName = syncProviderName
            self.windowsDrive = windowsDrive
            self.windowsAttributes = windowsAttributes
        }

        /// The real questions on the running system.
        public static let system = LocationQueries(
            resolve: { PathRules.resolvingSymlinks($0) },
            attribute: { name, path in PoolFile.attribute(name, at: path, followLinks: true) },
            fileSystemType: { PoolFile.fileSystemTypeName($0) },
            mountInfo: {
                #if os(Linux)
                return try? String(contentsOfFile: "/proc/self/mountinfo", encoding: .utf8)
                #else
                return nil
                #endif
            },
            syncProviderName: { PoolFile.windowsSyncProviderName($0) },
            windowsDrive: { PoolFile.windowsDriveInfo($0) },
            windowsAttributes: { path in
                guard case .attributes(let value)? = PoolFile.windowsQueries?.attributes(path) else { return nil }
                return value
            }
        )
    }

    /// Where the pool lies, from what can be observed (never from a folder name a person chose – `~/Dropbox` says
    /// nothing): the sync service, the kind of drive when it isn't an ordinary local one, and whether files are loaded
    /// only on demand there. `availability` (when the caller has it): a placeholder seen in the pool names the service
    /// and means „on demand“.
    ///
    /// Asked on a thread of its own with `limit` – not on the reader thread: it must answer also when the run is
    /// `stalled` (the message about a pool that doesn't answer uses it), and a question on a dead drive must not hang
    /// itself. No answer in time: everything nil.
    public static func location(of poolRoot: URL, limit: TimeInterval = PoolFile.locationLimit,
                                availability: TaskPool.PoolAvailability? = nil, system: HostSystem = .current,
                                queries: LocationQueries = .system) -> PoolLocation {
        withinLimit(limit) {
            evaluateLocation(of: poolRoot, availability: availability, system: system, queries: queries)
        } ?? PoolLocation()
    }

    /// The evaluation itself (see `location`).
    static func evaluateLocation(of poolRoot: URL, availability: TaskPool.PoolAvailability?, system: HostSystem,
                                 queries: LocationQueries) -> PoolLocation {
        let resolved = PathRules.standardizedPath(queries.resolve(poolRoot))
        var location = PoolLocation()
        // 1. the service
        if let service = fileProviderService(path: resolved) ?? fileProviderService(path: PathRules.standardizedPath(poolRoot)) {
            location.service = service
        } else if system == .macOS,
                  queries.attribute(kDrivePinAttribute, resolved) != nil || queries.attribute(kDriveStatusAttribute, resolved) != nil {
            location.service = .kDrive
        } else if system == .windows, let provider = queries.syncProviderName(resolved), !provider.isEmpty {
            location.service = service(fromProviderName: provider)
        } else if let seen = availability?.service {
            location.service = seen
        }
        // 2. the kind of drive
        switch system {
        case .macOS:
            location.mount = queries.fileSystemType(resolved).flatMap(macOSMountKind)
        case .linux:
            location.mount = queries.mountInfo().flatMap { mountKind(mountInfo: $0, path: resolved) }
        case .windows:
            location.mount = queries.windowsDrive(resolved).flatMap { windowsMountKind(remote: $0.remote, fileSystem: $0.fileSystem) }
        }
        // 3. on demand?
        if let availability, availability.notLocalCount > 0 || availability.loadingCount > 0 {
            location.onDemand = true
        } else if system == .macOS, keptLocal(pin: queries.attribute(kDrivePinAttribute, resolved),
                                              status: queries.attribute(kDriveStatusAttribute, resolved)) == true {
            location.onDemand = false
        } else if system == .windows, keptLocal(windowsAttributes: queries.windowsAttributes(resolved)) == true {
            location.onDemand = false
        }
        return location
    }

    /// What a kDrive pin state says about keeping a folder on this machine (see `keptLocal(folder:)`).
    static func keptLocal(pin: String?) -> Bool? {
        guard let pin, let first = pin.first else { return nil }
        switch first {
        case "P": return true
        case "U", "E": return false
        default: return nil
        }
    }

    /// The service a Windows sync provider name stands for („OneDrive – Persönlich“ → OneDrive); a provider Relaybox
    /// doesn't know keeps its name.
    public static func service(fromProviderName name: String) -> OnDemandService {
        let low = name.lowercased()
        let known: [(String, OnDemandService)] = [
            ("onedrive", .oneDrive), ("dropbox", .dropbox), ("icloud", .iCloud), ("google", .googleDrive),
            ("nextcloud", .nextcloud), ("owncloud", .ownCloud), ("kdrive", .kDrive), ("box", .box),
        ]
        for (word, service) in known where low.contains(word) { return service }
        return .other(name: name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name)
    }

    /// macOS: the file system's name when it isn't an ordinary local one, else nil.
    static func macOSMountKind(_ type: String) -> String? {
        let local: Set<String> = ["apfs", "hfs", "exfat", "msdos"]
        let low = type.lowercased()
        return low.isEmpty || local.contains(low) ? nil : low
    }

    /// Windows: `DRIVE_REMOTE` for a network drive, otherwise the name of the file system when it isn't an ordinary
    /// local one (`NTFS`, `ReFS`, `exFAT`, `FAT32`), else nil.
    static func windowsMountKind(remote: Bool, fileSystem: String?) -> String? {
        if remote { return windowsRemoteDrive }
        guard let fileSystem, !fileSystem.isEmpty else { return nil }
        let local: Set<String> = ["ntfs", "refs", "exfat", "fat32", "fat"]
        return local.contains(fileSystem.lowercased()) ? nil : fileSystem
    }

    /// The raw kind a Windows network drive gets (`PoolPresenceNotice.mountLabel` says „Netzlaufwerk“).
    static let windowsRemoteDrive = "DRIVE_REMOTE"

    /// Linux: the file system of the longest mount point in `mountInfo` (`/proc/self/mountinfo`) that holds `path` –
    /// nil when it is an ordinary local one (`ext4`, `btrfs`, `xfs`, `zfs`, `tmpfs`, `overlay` …). FUSE file systems
    /// keep their kind (`fuse.rclone`).
    public static func mountKind(mountInfo: String, path: String) -> String? {
        var best: (point: String, type: String)?
        for line in mountInfo.split(separator: "\n") {
            let fields = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard fields.count >= 7, let dash = fields.firstIndex(of: "-"), dash + 1 < fields.count, dash > 4 else { continue }
            let point = unescapeMountField(fields[4])
            guard isInside(path, mountPoint: point) else { continue }
            if best == nil || point.count >= best!.point.count { best = (point, fields[dash + 1]) }
        }
        guard let type = best?.type else { return nil }
        let local: Set<String> = [
            "ext2", "ext3", "ext4", "btrfs", "xfs", "zfs", "tmpfs", "overlay", "f2fs", "jfs", "reiserfs", "vfat", "exfat",
            "ntfs", "ntfs3", "fuseblk", "bcachefs", "ramfs",
        ]
        return local.contains(type.lowercased()) ? nil : type
    }

    /// `\040` (space), `\011` (tab), `\012` (newline), `\134` (backslash) in a field of `mountinfo`.
    static func unescapeMountField(_ field: String) -> String {
        guard field.contains("\\") else { return field }
        var out = ""
        var chars = Array(field)
        var i = 0
        while i < chars.count {
            if chars[i] == "\\", i + 3 < chars.count, let code = UInt8(String(chars[(i + 1)...(i + 3)]), radix: 8) {
                out.append(Character(UnicodeScalar(code)))
                i += 4
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        chars = []
        return out
    }

    /// Whether `path` lies at or below `mountPoint` (whole path parts only: `/mnt/wolke2` is not in `/mnt/wolke`).
    static func isInside(_ path: String, mountPoint: String) -> Bool {
        if mountPoint == "/" { return path.hasPrefix("/") }
        let point = mountPoint.hasSuffix("/") ? String(mountPoint.dropLast()) : mountPoint
        return path == point || path.hasPrefix(point + "/")
    }

    /// macOS: `statfs().f_fstypename` of a path.
    static func fileSystemTypeName(_ path: String) -> String? {
        #if canImport(Darwin)
        var info = statfs()
        guard statfs(path, &info) == 0 else { return nil }
        return withUnsafePointer(to: &info.f_fstypename) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MFSTYPENAMELEN)) { String(cString: $0) }
        }
        #else
        return nil
        #endif
    }

    /// Windows: network drive or not, and the file system's name, of the volume a path lies on.
    /// Spike RF-35 (l): a network drive reports `DRIVE_REMOTE`; for a `subst` drive `GetVolumePathNameW` fails (error
    /// 87) – then the drive letter itself is asked (`PathRules.windowsVolumeRoot`).
    static func windowsDriveInfo(_ path: String) -> (remote: Bool, fileSystem: String?)? {
        #if os(Windows)
        var volume = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
        let native = PathRules.windowsNativePath(path)
        let found = native.withCString(encodedAs: UTF16.self) { GetVolumePathNameW($0, &volume, DWORD(volume.count)) }
        if !found {
            guard let root = PathRules.windowsVolumeRoot(native) else { return nil }
            volume = Array(root.utf16) + [0]
        }
        let remote = GetDriveTypeW(volume) == UINT(DRIVE_REMOTE)
        var name = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
        let named = GetVolumeInformationW(volume, nil, 0, nil, nil, nil, &name, DWORD(name.count))
        let fileSystem = named ? String(decodingCString: name, as: UTF16.self) : nil
        return (remote, fileSystem)
        #else
        return nil
        #endif
    }

    /// Runs `work` on a thread of its own and waits at most `limit` seconds for it – nil when it doesn't end in time
    /// (the thread is left to itself). macOS: the thread never makes a sync service load a dataless entry.
    /// At most this many of those threads at a time: a thread that hangs on a dead drive stays – every further
    /// question gets nil at once instead of leaving one more thread behind (the app asks on every activation).
    static let withinLimitThreadCap = 4

    /// The threads of `withinLimit` that haven't ended yet.
    static var withinLimitThreads: Int { limitThreads.count }

    private static let limitThreads = ThreadCounter()

    static func withinLimit<T>(_ limit: TimeInterval, _ work: @escaping @Sendable () -> T) -> T? {
        reportIfMainThread("Ort des Pools")
        guard limitThreads.enter(cap: withinLimitThreadCap) else { return nil }
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            defer { limitThreads.leave() }
            #if canImport(Darwin)
            _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            #endif
            box.result = .success(work())
            done.signal()
        }
        thread.name = "relaybox.pool-location"
        thread.start()
        guard done.wait(timeout: .now() + max(0, limit)) == .success else { return nil }
        return try? box.result?.get()
    }
}

// MARK: - Having files loaded (`rb pool laden`)

extension PoolFile {
    /// How long one child that reads a file for `rb pool laden` may take (seconds).
    public static let fetchLimit: TimeInterval = 60

    /// A program that reads one pool entry in a child process, so the sync service loads it (output thrown away).
    public struct FetchCommand: Equatable, Sendable {
        public var executable: String
        public var arguments: [String]

        public init(executable: String, arguments: [String]) {
            self.executable = executable
            self.arguments = arguments
        }
    }

    /// Characters `cmd.exe` gives a meaning of its own – a path with one of them is never handed to it.
    static let cmdSpecialCharacters: Set<Character> = ["\"", "%", "!", "^", "&", "|", "<", ">", "(", ")"]

    /// How a child reads `path` (a file) or lists it (a folder): macOS and Linux `cat <Datei>` / `ls <Ordner>` (found
    /// with `findBinary`), Windows `cmd.exe /d /c type <Datei>` / `cmd.exe /d /c dir /b <Ordner>` (`findBinary("cmd.exe")`,
    /// the path in Windows form with `\`).
    /// Never a shell line: the path is one argument of its own. Under Windows only for an absolute path without a
    /// character `cmd.exe` would read as a command (`& | < > ^ % ! ( ) "`) or a control character – the path comes from
    /// listing the pool, but its names come from the shared pool. Nil: no program found, or not safe.
    public static func fetchCommand(forPath path: String, isFolder: Bool, system: HostSystem = .current,
                                    findBinary: (String) -> String?) -> FetchCommand? {
        guard !path.isEmpty, !path.contains(where: { $0.isNewline || $0.asciiValue.map { $0 < 0x20 } == true }) else {
            return nil
        }
        switch system {
        case .macOS, .linux:
            guard path.hasPrefix("/"), let program = findBinary(isFolder ? "ls" : "cat") else { return nil }
            return FetchCommand(executable: program, arguments: ["--", path])
        case .windows:
            // `cmd.exe` reads a `/` as the start of a switch (`type C:/Pool/x` fails): always the Windows form, also for
            // the `/C:/…` Foundation may give
            let native = PathRules.windowsNativePath(path)
            let chars = Array(native)
            let absolute = (chars.count >= 3 && chars[0].isLetter && chars[1] == ":" && chars[2] == "\\")
                || native.hasPrefix("\\\\")
            guard absolute, !native.contains(where: { cmdSpecialCharacters.contains($0) }),
                  let cmd = findBinary("cmd.exe") else { return nil }
            return FetchCommand(executable: cmd, arguments: isFolder ? ["/d", "/c", "dir", "/b", native] : ["/d", "/c", "type", native])
        }
    }

    /// Where `fetchCommand` looks for `cat`, `ls` and `cmd.exe` on this system.
    public static func defaultFetchBinary(_ name: String) -> String? {
        #if os(Windows)
        if name.lowercased() == "cmd.exe" {
            let comspec = ProcessInfo.processInfo.environment["ComSpec"] ?? ""
            if !comspec.isEmpty { return comspec }
            let root = ProcessInfo.processInfo.environment["SystemRoot"] ?? "C:\\Windows"
            return root + "\\System32\\cmd.exe"
        }
        return nil
        #else
        return AIRunner.findBinary(name, searchPaths: AIRunner.searchPaths + ["/bin"])
        #endif
    }

    /// Why one entry wasn't loaded.
    public enum FetchProblem: Equatable, Sendable {
        /// The child didn't finish within the time limit and was ended (the service may have stopped it).
        case timedOut
        /// The child ended with an error: its first line.
        case failed(String)
        /// No program to read with (`cat`, `cmd.exe`), or a path that isn't safe to hand to it.
        case noProgram
    }

    /// What `fetch` did.
    public struct FetchReport: Equatable, Sendable {
        /// Entries to load (without placeholder files of Nextcloud/ownCloud).
        public var total = 0
        /// Read by a child – loaded.
        public var loaded = 0
        /// iCloud Drive: loading asked for (`startDownloadingUbiquitousItem`); it goes on by itself.
        public var started = 0
        /// Folders among the loaded ones – what lies in them may still be only online.
        public var folders = 0
        /// Placeholder files of Nextcloud's or ownCloud's virtual files: only their own program loads them.
        public var placeholders = 0
        public var placeholderService: OnDemandService?
        /// The entry that wasn't loaded (then nothing after it was tried).
        public var failedLabel: String?
        public var failedService: OnDemandService?
        public var problem: FetchProblem?

        public init() {}
    }

    /// Has the sync service load every entry: iCloud Drive by asking the system (`startDownload`, doesn't block; when
    /// that is refused, like the others), every other service by a child that reads the entry (`runner` with
    /// `fetchCommand`, at most `limit` seconds) – reading in a child is the one way that makes every service load,
    /// and a child the service stops (kDrive sends `SIGSTOP`) never stops `rb`: after the time limit `Shell.run`
    /// ends it for good (`SIGKILL`). The first entry that isn't loaded ends the run – nothing after it is tried.
    /// Placeholder files of Nextcloud/ownCloud are only counted (no child: nothing outside their program loads them).
    /// `progress(done, total)` after every entry.
    public static func fetch(_ entries: [TaskPool.NotLocalEntry], system: HostSystem = .current,
                             limit: TimeInterval = PoolFile.fetchLimit,
                             findBinary: (String) -> String? = PoolFile.defaultFetchBinary,
                             startDownload: (@Sendable (URL) -> Bool)? = PoolFile.defaultStartDownload,
                             runner: (FetchCommand, TimeInterval) -> GitSync.ShellResult = PoolFile.runFetchCommand,
                             progress: (Int, Int) -> Void = { _, _ in }) -> FetchReport {
        var report = FetchReport()
        let placeholders = entries.filter(\.isPlaceholderFile)
        report.placeholders = placeholders.count
        report.placeholderService = placeholders.first?.service
        let work = entries.filter { !$0.isPlaceholderFile }
        report.total = work.count
        var done = 0
        for entry in work {
            if entry.service == .iCloud, let startDownload, startDownload(entry.url) {
                report.started += 1
            } else {
                guard let command = fetchCommand(forPath: entry.url.path, isFolder: entry.isFolder, system: system,
                                                 findBinary: findBinary) else {
                    report.failedLabel = entry.label
                    report.failedService = entry.service
                    report.problem = .noProgram
                    return report
                }
                let result = runner(command, limit)
                guard !result.timedOut, result.ok else {
                    report.failedLabel = entry.label
                    report.failedService = entry.service
                    let reason = result.stderr.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
                    report.problem = result.timedOut ? .timedOut : .failed(reason)
                    return report
                }
                report.loaded += 1
                if entry.isFolder { report.folders += 1 }
            }
            done += 1
            progress(done, work.count)
        }
        return report
    }

    /// Asks iCloud Drive to load `url` (macOS; returns at once). False when the system refuses (not an iCloud file).
    public static let defaultStartDownload: (@Sendable (URL) -> Bool)? = {
        #if os(macOS)
        return { url in (try? FileManager.default.startDownloadingUbiquitousItem(at: url)) != nil }
        #else
        return nil
        #endif
    }()

    /// Runs a `FetchCommand` with a time limit (the output is captured and thrown away).
    public static func runFetchCommand(_ command: FetchCommand, _ limit: TimeInterval) -> GitSync.ShellResult {
        #if os(iOS)
        return GitSync.ShellResult(exitCode: -1, stdout: "", stderr: "")
        #else
        return Shell.run(executable: command.executable, arguments: command.arguments, timeout: limit)
        #endif
    }
}

// MARK: - Time limit: one reader thread

extension PoolFile {
    /// How long one look, read or listing of a pool file may take (seconds).
    public static let defaultLimit: TimeInterval = 5
    /// Attachments may take longer: a big picture on a slow network drive is no hang.
    public static let attachmentLimit: TimeInterval = 60
    /// At most this many reader threads may hang at once; after that the run stays `stalled`.
    static let maxHangingReaders = 8
    /// `RELAYBOX_DEBUG_LESEPAUSE=<Sek>` – the first job of every reader thread waits that long first (shows a slow or
    /// blocking sync folder without a real one; from the limit on it runs into the time limit).
    public static let readPauseVariable = "RELAYBOX_DEBUG_LESEPAUSE"

    /// Called with the name of the pool entry whenever the pool is touched from the main thread (nil: nobody asks).
    /// The Mac app's Debug build sets it to an `assert`: no access to the pool may hold up its window – not even a
    /// question whether a file exists. `rb` and the tests leave it nil (they read on the main thread on purpose).
    nonisolated(unsafe) public static var onMainThread: (@Sendable (String) -> Void)?

    static func reportIfMainThread(_ name: String) {
        guard let report = onMainThread, Thread.isMainThread else { return }
        report(name)
    }

    /// Tests only: replaces `defaultLimit` for every call that doesn't name a limit.
    nonisolated(unsafe) static var limitOverride: TimeInterval?
    /// Tests only: makes `open` fail with this errno (nil = open as usual).
    nonisolated(unsafe) static var openErrorOverride: (@Sendable (URL) -> Int32?)?

    /// The limit for calls that don't name one.
    public static var limit: TimeInterval { limitOverride ?? defaultLimit }

    /// A limit ran out in this run: every further look, read or listing throws `PoolError.timedOut` at once, without
    /// touching the pool – until `resetStall()`.
    public static var stalled: Bool { ReaderPool.shared.isStalled }

    /// Lets the pool be tried again (the app's „Neu einlesen“, `r` in the cockpit): clears `stalled` and starts a new
    /// reader thread – unless `maxHangingReaders` threads hang already (then it stays `stalled`).
    public static func resetStall() {
        forgetProviderNames()
        ReaderPool.shared.resetStall()
    }

    /// Tests only: a fresh reader thread (it reads `RELAYBOX_DEBUG_LESEPAUSE` anew), nothing stalled.
    static func resetReaderForTests() {
        forgetProviderNames()
        ReaderPool.shared.resetForTests()
    }

    /// Whether this errno means „the system refused to load a dataless entry“: the reader thread turned loading
    /// off (macOS, `IOPOL_MATERIALIZE_DATALESS_FILES_OFF`), and `lstat`, `open`, `read` or a listing then fail with
    /// `EDEADLK` instead of making the File Provider service load – the entry lies only online.
    static func isDatalessError(_ code: Int32) -> Bool {
        #if canImport(Darwin)
        return code == EDEADLK
        #else
        return false
        #endif
    }

    /// Runs `work` on the one reader thread and waits at most `limit` seconds for it – counted from the moment it is
    /// its turn, not from queueing. Every access to the pool goes through here, so `rb`, the cockpit and the app never
    /// hang on a file the sync service doesn't hand out, a dead network drive or a service Relaybox doesn't know.
    /// - A job that waited `limit` seconds in the queue without starting is taken out and never runs:
    ///   `PoolError.timedOut`, nothing stalled (nothing blocked – the queue was only full).
    /// - A job that runs longer than `limit`: `PoolError.timedOut`; the thread is given up (it may go on hanging) and,
    ///   with `stalls`, the run is `stalled`. Without `stalls` (attachments) a new reader takes over the queue.
    /// - `stalled` already: `PoolError.timedOut` at once.
    /// Called on the reader thread itself (a job that needs another look), `work` just runs.
    /// `overrun`: what a job that started and ran out of time throws instead of `timedOut` (writing: `writeUnclear` –
    /// the given-up thread may still write; a job taken out of the queue never ran and stays `timedOut`).
    static func onReader<T>(_ name: String, limit: TimeInterval, stalls: Bool = true, overrun: TaskPool.PoolError? = nil,
                            _ work: @escaping () throws -> T) throws -> T {
        if PoolReader.isCurrentThread { return try work() }
        reportIfMainThread(name)
        let box = ResultBox<T>()
        let job = ReaderJob { box.result = Result { try work() } }
        guard ReaderPool.shared.submit(job) else { throw TaskPool.PoolError.timedOut(name) }
        var deadline = DispatchTime.now() + max(0, limit)
        while true {
            if job.done.wait(timeout: deadline) == .success {
                guard let result = box.result else { throw TaskPool.PoolError.timedOut(name) }  // taken out, never ran
                return try result.get()
            }
            switch job.current {
            case (.waiting, _):
                if job.takeOutIfWaiting() { throw TaskPool.PoolError.timedOut(name) }
                // it started just now: wait for it from its start on
                deadline = DispatchTime.now()
            case (.running(let start), let reader):
                let end = start + max(0, limit)
                if end > DispatchTime.now() {
                    deadline = end
                    continue
                }
                if let reader { ReaderPool.shared.giveUp(reader, stalls: stalls) }
                throw overrun ?? TaskPool.PoolError.timedOut(name)
            case (.done, _), (.takenOut, _):
                deadline = DispatchTime.now() + max(0, limit)  // the semaphore says so at once
            }
        }
    }
}

/// How many threads of one kind are running – with a cap.
final class ThreadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0

    /// One more, unless `cap` are running already.
    func enter(cap: Int) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard running < cap else { return false }
        running += 1
        return true
    }

    func leave() {
        lock.lock()
        running -= 1
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return running
    }
}

/// The result of one job, written on the reader thread before `done` is signalled.
final class ResultBox<T>: @unchecked Sendable {
    var result: Result<T, Error>?
}

/// One job for the reader thread. Its state has its own lock: a job may move to another reader before it starts.
final class ReaderJob: @unchecked Sendable {
    enum State: Equatable {
        case waiting
        case running(since: DispatchTime)
        case done
        case takenOut
    }

    let work: () -> Void
    let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var state = State.waiting
    private var runner: PoolReader?

    init(_ work: @escaping () -> Void) {
        self.work = work
    }

    /// The state and the reader that runs the job (once it runs).
    var current: (State, PoolReader?) {
        lock.lock()
        defer { lock.unlock() }
        return (state, runner)
    }

    /// Marks the job as running on `reader` – false when it was taken out meanwhile (it must not run then).
    func start(on reader: PoolReader) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .waiting else { return false }
        state = .running(since: DispatchTime.now())
        runner = reader
        return true
    }

    /// Takes the job out while it hasn't started – false when it has.
    func takeOutIfWaiting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard state == .waiting else { return false }
        state = .takenOut
        return true
    }

    func finish() {
        lock.lock()
        state = .done
        runner = nil
        lock.unlock()
        done.signal()
    }
}

/// One reader thread with its queue. Once given up (it hangs) or retired, it ends after its current job.
final class PoolReader: @unchecked Sendable {
    private static let threadKey = "relaybox.pool-reader"
    private let condition = NSCondition()
    private var queue: [ReaderJob] = []
    private var finished = false
    private var hangs = false
    /// Seconds the first job waits (`RELAYBOX_DEBUG_LESEPAUSE`), read when the reader is made.
    private let firstPause: TimeInterval

    init() {
        #if os(Windows)
        let raw = ProcessInfo.processInfo.environment[PoolFile.readPauseVariable]
        #else
        let raw = getenv(PoolFile.readPauseVariable).map { String(cString: $0) }
        #endif
        if let raw, let seconds = Double(raw), seconds > 0 {
            firstPause = seconds
        } else {
            firstPause = 0
        }
        let thread = Thread { [self] in run() }
        thread.name = Self.threadKey
        thread.start()
    }

    /// Whether the calling thread is a reader thread.
    static var isCurrentThread: Bool {
        Thread.current.threadDictionary[threadKey] != nil
    }

    func enqueue(_ jobs: [ReaderJob]) {
        condition.lock()
        queue.append(contentsOf: jobs)
        condition.signal()
        condition.unlock()
    }

    /// Ends this reader after its current job and hands back the jobs that haven't started. `hanging`: it is given
    /// up because a job takes too long (counted until the thread really ends).
    func finish(hanging: Bool) -> [ReaderJob] {
        condition.lock()
        defer { condition.unlock() }
        finished = true
        hangs = hanging
        let left = queue
        queue = []
        condition.signal()
        return left
    }

    private func run() {
        Thread.current.threadDictionary[Self.threadKey] = true
        #if canImport(Darwin)
        // never make a File Provider service load a dataless file or folder from here: `EDEADLK` instead
        // (only this thread – a child process like `rb pool laden` may still load)
        _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        #endif
        var pause = firstPause
        while true {
            condition.lock()
            while queue.isEmpty && !finished { condition.wait() }
            if finished {
                let hung = hangs
                condition.unlock()
                if hung { ReaderPool.shared.hangingReaderEnded() }
                return
            }
            let job = queue.removeFirst()
            condition.unlock()
            guard job.start(on: self) else { continue }  // its caller stopped waiting
            if pause > 0 {
                Thread.sleep(forTimeInterval: pause)
                pause = 0
            }
            // macOS: what Foundation hands to the autorelease pool (listings, file handles) goes after each job – this
            // thread lives as long as the program and never drains one by itself
            Shell.drainingAutoreleased { job.work() }
            job.finish()
        }
    }
}

/// The process's reader thread, `stalled` and the count of hanging readers.
final class ReaderPool: @unchecked Sendable {
    static let shared = ReaderPool()

    private let lock = NSLock()
    private var current: PoolReader?
    private var stalled = false
    private var hanging = 0

    var isStalled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stalled
    }

    /// Queues `job` on the current reader (started when needed) – false when the run is `stalled`.
    func submit(_ job: ReaderJob) -> Bool {
        lock.lock()
        guard !stalled else {
            lock.unlock()
            return false
        }
        let reader = current ?? PoolReader()
        current = reader
        lock.unlock()
        reader.enqueue([job])
        return true
    }

    /// A job on `reader` ran out of time: the reader is given up. With `stalls` (or when too many hang) the run is
    /// `stalled` and the waiting jobs are taken out; otherwise a new reader takes them over.
    func giveUp(_ reader: PoolReader, stalls: Bool) {
        lock.lock()
        defer { lock.unlock() }
        guard current === reader else {
            if stalls { stalled = true }  // given up already by another caller
            return
        }
        current = nil
        hanging += 1
        let left = reader.finish(hanging: true)
        if stalls || hanging >= PoolFile.maxHangingReaders { stalled = true }
        if stalled {
            for job in left where job.takeOutIfWaiting() { job.done.signal() }
        } else if !left.isEmpty {
            let next = PoolReader()
            current = next
            next.enqueue(left)
        }
    }

    func hangingReaderEnded() {
        lock.lock()
        hanging = max(0, hanging - 1)
        lock.unlock()
    }

    func resetStall() {
        lock.lock()
        defer { lock.unlock() }
        guard stalled, hanging < PoolFile.maxHangingReaders else { return }
        stalled = false
    }

    func resetForTests() {
        lock.lock()
        defer { lock.unlock() }
        if let reader = current { _ = reader.finish(hanging: false) }
        current = nil
        stalled = false
        hanging = 0
    }
}
