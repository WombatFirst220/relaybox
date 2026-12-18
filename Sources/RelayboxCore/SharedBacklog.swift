import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif
#if os(Windows)
import WinSDK
#endif

/// The shared backlog of a project: its items lie as files on a branch of their own in the project's repository
/// (`relaybox/backlog`) and travel with git. On this machine Relaybox keeps a small copy of only that branch in the state
/// folder (`<Zustandsordner>/backlogs/<Projekt>/`) – never in the sync folder, never in the project folder. `TaskPool`
/// reads and writes that copy (it never calls git); carrying it to and from the server is the job of `SharedBacklog`
/// at fixed moments.
///
/// Next to each copy: `<Projekt>.lock` (the lock around every way of writing into it, `withLock`) and
/// `<Projekt>.herkunft` (one line: the normalized address of the repository the copy belongs to, `normalizedRemote`).
public enum SharedBacklog {
    /// The format of the branch this version writes (`relaybox-backlog.json › format`). A copy with a higher one is only
    /// read (`TaskPool.PoolError.sharedBacklogNewer`).
    public static let format = 1
    /// The marker file at the top of the branch.
    public static let markerFileName = "relaybox-backlog.json"
    /// How long a way of writing waits for the lock of a project before it gives up (`sharedBacklogBusy`).
    public static let lockTimeout: TimeInterval = 10
    /// The largest attachment a shared backlog takes (fixed, not a setting): git forgets nothing, every file stays in the
    /// repository for good. Exactly 2 MB still fits.
    public static let maxAttachmentBytes = 2 * 1024 * 1024

    /// A size above the limit in megabytes, rounded up to one place after the comma („3,1 MB“; 2 MB and one byte is
    /// „2,1 MB“ – never „2,0 MB“, which would read as within the limit).
    public static func sizeText(_ bytes: Int) -> String {
        let tenths = Int((Double(bytes) / 1_048_576 * 10).rounded(.up))
        return "\(tenths / 10),\(tenths % 10) MB"
    }

    /// „Der Anhang ist zu groß für das gemeinsame Backlog (3,1 MB, höchstens 2 MB) – bitte verkleinern oder im Projekt
    /// ablegen.“ – the same words in `rb`, the cockpit and the app.
    public static func attachmentTooLargeMessage(bytes: Int) -> String {
        "Der Anhang ist zu groß für das gemeinsame Backlog (\(sizeText(bytes)), höchstens 2 MB) – bitte verkleinern oder im Projekt ablegen."
    }

    /// `<stateDir>/backlogs` – created with the rights 0700 (the git settings taken over into a copy can carry a token).
    public static func backlogsDir(stateDir: URL) -> URL {
        stateDir.appendingPathComponent("backlogs")
    }

    /// The copy of `project`'s backlog branch.
    public static func copyDir(project: String, stateDir: URL) -> URL {
        backlogsDir(stateDir: stateDir).appendingPathComponent(project)
    }

    /// The lock file of `project`.
    public static func lockFile(project: String, stateDir: URL) -> URL {
        backlogsDir(stateDir: stateDir).appendingPathComponent("\(project).lock")
    }

    /// The file naming the repository the copy of `project` belongs to.
    public static func originFile(project: String, stateDir: URL) -> URL {
        backlogsDir(stateDir: stateDir).appendingPathComponent("\(project).herkunft")
    }

    /// The address of a repository in one form for comparing: lower case, without scheme, user (and password or
    /// token), `.git` and `/` at the end; `user@host:path` becomes `host/path`. `https://Anna@GitHub.com/anna/Wetter.git`,
    /// `git@github.com:anna/wetter.git` and `ssh://git@github.com/anna/wetter/` all give `github.com/anna/wetter`.
    /// A local path stays a path (`file:///srv/x.git` and `/srv/x.git` give `/srv/x`). Never carries a password, so it
    /// may stand in a message.
    public static func normalizedRemote(_ remote: String) -> String {
        var s = remote.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
        if let scheme = s.range(of: "://") {
            s = String(s[scheme.upperBound...])
            let hostEnd = s.firstIndex(of: "/") ?? s.endIndex
            if let at = s[..<hostEnd].lastIndex(of: "@") {
                s = String(s[s.index(after: at)...])
            }
        } else if let colon = s.firstIndex(of: ":"), !s[..<colon].contains("/") {
            var host = String(s[..<colon])
            if let at = host.lastIndex(of: "@") { host = String(host[host.index(after: at)...]) }
            // `C:/…` is a drive of Windows, no host
            if host.count > 1 {
                let path = s[s.index(after: colon)...].drop(while: { $0 == "/" })
                s = host + "/" + path
            }
        }
        s = s.lowercased()
        while s.count > 1, s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".git") { s.removeLast(4) }
        while s.count > 1, s.hasSuffix("/") { s.removeLast() }
        return s
    }

    /// The `format` in the content of the marker file – nil when it isn't a JSON object with a whole number there.
    static func markerFormat(_ data: Data) -> Int? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let number = object["format"] as? Int { return number }
        if let number = object["format"] as? NSNumber, number.doubleValue == number.doubleValue.rounded() {
            return number.intValue
        }
        return nil
    }

    /// Creates `<stateDir>/backlogs` with the rights 0700 (also when it is there with others). Under Windows the folder
    /// takes the rights of `%LOCALAPPDATA%`. Throws `TaskPool.PoolError.stateFolder` when it can't be created.
    public static func makeBacklogsDir(stateDir: URL) throws {
        try makePrivateFolder(backlogsDir(stateDir: stateDir), stateDir: stateDir)
    }

    /// The folder holding a copy (and its `.lock` and `.herkunft`) – `<stateDir>/backlogs` for the copies of `rb`,
    /// Cockpit and app – with the rights 0700, see `makeBacklogsDir`.
    static func makePrivateFolder(_ dir: URL, stateDir: URL) throws {
        let fm = FileManager.default
        do {
            #if os(Windows)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            #else
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            #endif
        } catch {
            throw TaskPool.PoolError.stateFolder(stateDir.path, error.localizedDescription)
        }
    }

    // MARK: - Lock

    /// Runs `body` while holding the lock of `project` (`<Projekt>.lock`: `flock(LOCK_EX | LOCK_NB)`, under Windows
    /// `LockFileEx`) – the one guard around every way of writing into a shared backlog and around carrying it to the
    /// server. Waits in a loop at most `timeout` seconds, then throws `TaskPool.PoolError.sharedBacklogBusy`. The same
    /// thread may take the lock again inside `body` (a save inside an update); another thread of this process waits
    /// like another process.
    public static func withLock<T>(project: String, stateDir: URL, timeout: TimeInterval = SharedBacklog.lockTimeout,
                                   _ body: () throws -> T) throws -> T {
        try withLock(copy: copyDir(project: project, stateDir: stateDir), timeout: timeout, body)
    }

    /// The same lock, named by the copy it guards: `<Ordner der Kopie>.lock` next to it (for the copies of `rb`,
    /// Cockpit and app exactly `lockFile(project:stateDir:)`). For callers that keep a copy elsewhere (the service).
    public static func withLock<T>(copy: URL, timeout: TimeInterval = SharedBacklog.lockTimeout,
                                   _ body: () throws -> T) throws -> T {
        let folder = copy.deletingLastPathComponent()
        let project = copy.lastPathComponent
        let path = siblingFile(of: copy, suffix: "lock").path
        let me = ObjectIdentifier(Thread.current)
        if LockTable.shared.reenter(path, owner: me) {
            defer { LockTable.shared.release(path) }
            return try body()
        }
        try makePrivateFolder(folder, stateDir: folder)
        let deadline = Date().addingTimeInterval(max(0, timeout))
        while true {
            if try LockTable.shared.acquire(path, owner: me, stateDir: folder) { break }
            if Date() >= deadline { throw TaskPool.PoolError.sharedBacklogBusy(project) }
            Thread.sleep(forTimeInterval: 0.05)
        }
        defer { LockTable.shared.release(path) }
        return try body()
    }

    /// Whether `part` may become a file or folder name on the backlog branch: safe (`PoolPath.isSafeComponent`) and
    /// usable on every system (`PathRules.isPortableName`) – a colleague under Windows checks the branch out too, and
    /// git for Windows refuses `a:b.png` or `NUL.png` there.
    static func isBranchName(_ part: String) -> Bool {
        PoolPath.isValidNewName(part)
    }

    /// `<Ordner der Kopie>.<suffix>` next to the copy (`lock`, `herkunft`).
    static func siblingFile(of copy: URL, suffix: String) -> URL {
        copy.deletingLastPathComponent().appendingPathComponent("\(copy.lastPathComponent).\(suffix)")
    }

    /// The locks this process holds: which thread, how often taken, the open lock file.
    private final class LockTable: @unchecked Sendable {
        static let shared = LockTable()

        private struct Entry {
            var owner: ObjectIdentifier
            var depth: Int
            var handle: LockHandle
        }

        private let lock = NSLock()
        private var held: [String: Entry] = [:]

        /// Takes the lock once more when this thread holds it already.
        func reenter(_ path: String, owner: ObjectIdentifier) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard var entry = held[path], entry.owner == owner else { return false }
            entry.depth += 1
            held[path] = entry
            return true
        }

        /// One try: false while another thread of this process or another process holds it.
        func acquire(_ path: String, owner: ObjectIdentifier, stateDir: URL) throws -> Bool {
            lock.lock()
            defer { lock.unlock() }
            guard held[path] == nil else { return false }
            guard let handle = try SharedBacklog.tryLock(path, stateDir: stateDir) else { return false }
            held[path] = Entry(owner: owner, depth: 1, handle: handle)
            return true
        }

        func release(_ path: String) {
            lock.lock()
            defer { lock.unlock() }
            guard var entry = held[path] else { return }
            entry.depth -= 1
            if entry.depth > 0 {
                held[path] = entry
                return
            }
            held[path] = nil
            SharedBacklog.unlock(entry.handle)
        }
    }

    /// `LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY` for `LockFileEx`: exclusive, never waiting inside the call
    /// (`withLock` waits in its own loop, as with `flock(LOCK_EX | LOCK_NB)`).
    static let windowsLockFlags: UInt32 = 0x2 | 0x1

    /// Whether a failed `LockFileEx` means „another holds the lock“ (`ERROR_LOCK_VIOLATION`, 33; `ERROR_IO_PENDING`,
    /// 997, should the handle ever be asynchronous) – then `withLock` tries again; anything else is an error.
    static func windowsLockBusy(_ code: UInt32) -> Bool {
        code == 33 || code == 997
    }

    #if os(Windows)
    typealias LockHandle = HANDLE

    /// `CreateFileW` (open or create, shared with everyone – the lock is the byte range, not the open) and `LockFileEx`
    /// on the first byte without waiting. Locks belong to the handle: another handle of this process counts like another
    /// process. [unbelegt – nicht auf Windows gebaut; Windows-CI: SharedBacklogTests]
    static func tryLock(_ path: String, stateDir: URL) throws -> LockHandle? {
        let native = PathRules.windowsNativePath(path)
        let access = DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE)
        let share = DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        let handle = native.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, access, share, nil, DWORD(truncatingIfNeeded: OPEN_ALWAYS),
                        DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            let code = GetLastError()
            throw TaskPool.PoolError.stateFolder(stateDir.path, "Sperrdatei nicht zu öffnen (Fehler \(code))")
        }
        var overlapped = OVERLAPPED()
        if LockFileEx(handle, DWORD(windowsLockFlags), 0, 1, 0, &overlapped) {
            return handle
        }
        let code = UInt32(GetLastError())
        CloseHandle(handle)
        if windowsLockBusy(code) { return nil }
        throw TaskPool.PoolError.stateFolder(stateDir.path, "Sperrdatei nicht zu sperren (Fehler \(code))")
    }

    static func unlock(_ handle: LockHandle) {
        var overlapped = OVERLAPPED()
        _ = UnlockFileEx(handle, 0, 1, 0, &overlapped)
        CloseHandle(handle)
    }
    #else
    typealias LockHandle = Int32

    /// Opens (or creates) the lock file and tries `flock(LOCK_EX | LOCK_NB)` – nil when another holds it.
    static func tryLock(_ path: String, stateDir: URL) throws -> LockHandle? {
        let fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw TaskPool.PoolError.stateFolder(stateDir.path, String(cString: strerror(errno)))
        }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
        let code = errno
        close(fd)
        if code == EWOULDBLOCK || code == EAGAIN || code == EINTR { return nil }
        throw TaskPool.PoolError.stateFolder(stateDir.path, String(cString: strerror(code)))
    }

    static func unlock(_ handle: LockHandle) {
        _ = flock(handle, LOCK_UN)
        close(handle)
    }
    #endif
}

// MARK: - Results of connecting, creating and carrying a shared backlog

/// Why connecting, creating or carrying (`SharedBacklog.sync`) a shared backlog ended the way it did – for callers that
/// word things themselves or offer a button (the app) instead of showing `message`.
public enum BacklogIssue: Sendable, Equatable {
    case none
    /// the git server can't be reached (no network, VPN off, the address doesn't lead to a repository)
    case offline
    /// the git server didn't answer within `SharedBacklog.networkTimeout`
    case timedOut
    /// the git server wants a login git couldn't ask for (no terminal) or that it refused
    case needsLogin
    /// the server refuses changes to the backlog branch (`reason` says why, e.g. a rule „only by pull request“)
    case rejected
    /// the backlog branch is no longer on the server; the copy here is complete
    case branchGone
    /// the backlog was made by a newer Relaybox; nothing was changed
    case newerFormat
    /// there is no copy of the backlog on this machine yet
    case notConnected
    /// the copy on this machine belongs to another repository with a project of the same name
    case foreignCopy
    /// the settings in the pool can't be read – where the backlog lies is unknown
    case settingUnreadable
    /// another Relaybox window is carrying the same backlog right now
    case busy
    case other
}

/// The result of `SharedBacklog.connect`/`create`/`sync`. `message` is the sentence for the terminal, `appMessage` the
/// one for the app (no commands), `shortMessage` the short form for the cockpit's status line; `techHint` an extra line
/// for the terminal only (git commands), `appHint` the advice under the app's button. `reason` is what the server said
/// (behind „Details“ in the app). `received`/`sent` count items and features (with their attachments), `pending` the
/// changes waiting on this machine.
public struct BacklogSyncResult: Sendable {
    public var ok: Bool
    public var issue: BacklogIssue
    public var message: String
    public var appMessage: String
    public var shortMessage: String
    public var techHint: String?
    public var appHint: String?
    public var reason: String?
    public var received: Int
    public var sent: Int
    public var pending: Int
    /// Items of this machine that got a new number because the server had given theirs to another (RF-20).
    public var renumbered: [(from: String, to: String)]
    /// Where the pool files of a project went after its backlog moved into the repository (`SharedBacklog.adopt`,
    /// `projects/<Projekt>/privat-<Datum>`), nil when nothing was moved.
    public var backupFolder: URL?

    public init(ok: Bool, issue: BacklogIssue, message: String, appMessage: String, shortMessage: String,
                techHint: String? = nil, appHint: String? = nil, reason: String? = nil, received: Int = 0, sent: Int = 0,
                pending: Int = 0, renumbered: [(from: String, to: String)] = []) {
        self.ok = ok
        self.issue = issue
        self.message = message
        self.appMessage = appMessage
        self.shortMessage = shortMessage
        self.techHint = techHint
        self.appHint = appHint
        self.reason = reason
        self.received = received
        self.sent = sent
        self.pending = pending
        self.renumbered = renumbered
    }
}

/// A file attached to an item, for `SharedBacklog.create`.
public struct BacklogAttachment: Sendable, Equatable {
    public var itemID: String
    public var filename: String
    public var data: Data

    public init(itemID: String, filename: String, data: Data) {
        self.itemID = itemID
        self.filename = filename
        self.data = data
    }
}

/// Whether the backlog branch is on the server (`SharedBacklog.exists`).
public enum BacklogBranchLookup: Sendable {
    case present
    case absent
    /// the server couldn't be asked; the result says why
    case unknown(BacklogSyncResult)
}

#if !os(iOS)
extension SharedBacklog {
    /// How long a git call that talks to the server may take while carrying the backlog (fixed, decision 19).
    public static let networkTimeout: TimeInterval = 20
    /// How long the first fetch of a copy (`connect`) and the first upload (`create`) may take: they carry the whole
    /// backlog with every attachment, not just the latest changes – 20 seconds would cut off a big backlog over a slow
    /// VPN for good.
    public static let connectTimeout: TimeInterval = GitSync.fetchTimeout

    /// The content of `LIESMICH.md` at the top of the branch.
    static let readmeText = "Dieser Zweig ist das gemeinsame Backlog (Relaybox). Nicht von Hand ändern, nicht in andere "
        + "Zweige übernehmen.\n"
    /// The content of `.gitattributes`: no file of the branch is ever converted (line ends of item files and pictures).
    static let gitattributesText = "* -text\n"

    // MARK: Words

    /// The terminal line when a login is missing – not `GitSync.loginTechHint`, which needs a project folder there
    /// needn't be one here. Never shows a password or token of the address.
    public static func loginTechHint(remote: String) -> String {
        "Einmal im Terminal `git ls-remote -- \(displayRemote(remote))` ausführen und anmelden; git merkt sich die Anmeldung danach."
    }

    /// The same advice for the app (no commands); its button „Im Terminal anmelden“ starts `git ls-remote -- <Adresse>`.
    public static let loginAppHint = "Melde dich einmal am Git-Server an – der Knopf öffnet das Terminal und fragt dort nach der Anmeldung."

    /// The address as it may be shown: without user and password (or token) of an address with scheme
    /// (`https://anna:token@host/x` → `https://host/x`). `user@host:path` stays – it holds no password.
    public static func displayRemote(_ remote: String) -> String {
        let s = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let scheme = s.range(of: "://") else { return s }
        let rest = s[scheme.upperBound...]
        let hostEnd = rest.firstIndex(of: "/") ?? rest.endIndex
        guard let at = rest[..<hostEnd].lastIndex(of: "@") else { return s }
        return String(s[..<scheme.upperBound]) + String(rest[rest.index(after: at)...])
    }

    /// „1 Änderung“ / „2 Änderungen“.
    static func changes(_ n: Int) -> String { n == 1 ? "1 Änderung" : "\(n) Änderungen" }

    /// The finished result for `issue` with the sentences of the plan's table (Stapel B). `reason`: what the server
    /// said (`rejected`, and for the terminal line of `offline`); `address`: the normalized address of a foreign copy.
    static func result(_ issue: BacklogIssue, project p: String, branch: String = BacklogSetting.defaultBranch,
                       remote: String = "", reason: String? = nil, address: String = "", received: Int = 0,
                       sent: Int = 0, pending n: Int = 0, limit: TimeInterval = networkTimeout) -> BacklogSyncResult {
        var r = BacklogSyncResult(ok: issue == .none, issue: issue, message: "", appMessage: "", shortMessage: "",
                                  reason: reason, received: received, sent: sent, pending: n)
        switch issue {
        case .none:
            let what = received == 0 && sent == 0 ? "nichts Neues" : "\(received) geholt, \(sent) übertragen"
            r.message = "\(p): gemeinsames Backlog abgeglichen (\(what))."
            r.appMessage = received == 0 && sent == 0 ? "Backlog abgeglichen: nichts Neues."
                : "Backlog abgeglichen: \(received) geholt, \(sent) übertragen."
            r.shortMessage = "Backlog abgeglichen (\(what))"
        case .offline:
            r.message = "\(p): Der Git-Server ist nicht erreichbar (VPN an?)."
            if n > 0 {
                r.message += n == 1
                    ? " 1 Änderung am gemeinsamen Backlog ist hier gespeichert und wird beim nächsten „Stand holen“ übertragen."
                    : " \(n) Änderungen am gemeinsamen Backlog sind hier gespeichert und werden beim nächsten „Stand holen“ übertragen."
            }
            r.appMessage = n > 0 ? "Server nicht erreichbar (VPN an?) – \(changes(n)) \(n == 1 ? "wartet" : "warten")."
                : "Server nicht erreichbar (VPN an?)."
            r.shortMessage = n > 0 ? "Server nicht erreichbar (VPN an?) – \(n) \(n == 1 ? "wartet" : "warten")"
                : "Server nicht erreichbar (VPN an?)"
            r.techHint = reason.map(GitSync.unreachableTechHint)
        case .timedOut:
            let waiting = n > 0 ? " – \(changes(n)) \(n == 1 ? "wartet" : "warten")" : ""
            r.message = "\(p): Der Git-Server hat \(GitSync.durationText(limit)) lang nicht geantwortet\(waiting)."
            r.appMessage = n > 0 ? "Server antwortet nicht – \(n) \(n == 1 ? "wartet" : "warten")." : "Server antwortet nicht."
            r.shortMessage = n > 0 ? "Server antwortet nicht – \(n) \(n == 1 ? "wartet" : "warten")" : "Server antwortet nicht"
        case .needsLogin:
            r.message = "\(p): Anmeldung beim Git-Server nötig – das gemeinsame Backlog wurde nicht abgeglichen."
            r.techHint = loginTechHint(remote: remote)
            r.appMessage = "Die Anmeldung am Git-Server fehlt auf diesem Mac."
            r.appHint = loginAppHint
            r.shortMessage = "Anmeldung beim Git-Server nötig – nicht abgeglichen"
        case .rejected:
            let why = reason.map { " (\($0))" } ?? ""
            r.message = "\(p): Der Server nimmt Änderungen am Zweig „\(branch)“ nicht an\(why). Bitte die Verwaltung des "
                + "Repos fragen: Für diesen Zweig muss direktes Hochladen erlaubt sein. Deine Änderungen bleiben hier gespeichert."
            r.appMessage = "Der Server nimmt Änderungen am gemeinsamen Backlog nicht an. Bitte die Verwaltung des Repos "
                + "fragen. Deine Änderungen bleiben hier gespeichert."
            r.shortMessage = "Server nimmt das Backlog nicht an – Näheres: rb sync \(p)"
        case .branchGone:
            r.message = "\(p): Das gemeinsame Backlog ist auf dem Server nicht mehr da (Zweig gelöscht?). Deine Kopie ist "
                + "vollständig – wiederherstellen: rb projekt backlog \(p) gemeinsam --wiederherstellen"
            r.appMessage = "Das gemeinsame Backlog ist auf dem Server nicht mehr da. Deine Kopie ist vollständig."
            r.shortMessage = "Gemeinsames Backlog fehlt auf dem Server – rb sync \(p)"
        case .newerFormat:
            r.message = "Das gemeinsame Backlog von „\(p)“ wurde mit einer neueren Relaybox angelegt – bitte Relaybox "
                + "aktualisieren. Es wurde nichts geändert."
            r.appMessage = r.message
            r.shortMessage = "Backlog braucht eine neuere Relaybox – nichts geändert"
        case .notConnected:
            r.message = "Das gemeinsame Backlog von „\(p)“ ist auf diesem Rechner noch nicht geholt – erst „Stand holen“ "
                + "(rb sync \(p))."
            r.appMessage = "Das gemeinsame Backlog von „\(p)“ ist auf diesem Mac noch nicht geholt – erst „Stand holen“."
            r.shortMessage = "Backlog noch nicht geholt – [s] Stand holen"
        case .busy:
            r.message = "\(p): Das gemeinsame Backlog wird gerade von einem anderen Relaybox-Fenster abgeglichen – gleich nochmal."
            r.appMessage = r.message
            r.shortMessage = "Backlog wird gerade abgeglichen – gleich nochmal"
        case .foreignCopy:
            r.message = "\(p): Die Backlog-Kopie auf diesem Rechner gehört zu einem anderen Repo (\(address)) – es wurde "
                + "nichts gelesen oder geändert. Neu verbinden: rb projekt backlog \(p) gemeinsam --neu-verbinden"
            r.appMessage = "Die Backlog-Kopie von „\(p)“ auf diesem Mac gehört zu einem anderen Projekt gleichen Namens."
            r.shortMessage = "Backlog-Kopie gehört zu einem anderen Repo – rb sync \(p)"
        case .settingUnreadable:
            let sentence = "Die Einstellungen im Pool sind gerade nicht lesbar – Relaybox weiß nicht, wo das Backlog liegt, "
                + "und hat nichts geändert."
            r.message = "\(p): \(sentence)"
            r.appMessage = sentence
            r.shortMessage = "Pool-Einstellungen nicht lesbar – nichts geändert"
        case .other:
            let why = reason ?? "unbekannter Fehler"
            r.message = "\(p): Das gemeinsame Backlog ließ sich nicht abgleichen (\(why))."
            r.appMessage = "Das gemeinsame Backlog ließ sich nicht abgleichen."
            r.shortMessage = "Backlog nicht abgeglichen – Näheres: rb sync \(p)"
        }
        return r
    }

    /// A result of `.other` with its own sentences (the app's sentence defaults to the terminal's).
    static func otherResult(_ message: String, app: String? = nil, short: String, reason: String? = nil,
                            pending: Int = 0) -> BacklogSyncResult {
        BacklogSyncResult(ok: false, issue: .other, message: message, appMessage: app ?? message, shortMessage: short,
                          reason: reason, pending: pending)
    }

    // MARK: Reading git's answers

    /// The issue of a git call that talked to the server and failed: time limit, login, not reachable – else `.other`.
    /// An address that doesn't lead to a repository counts as „not reachable“: through a VPN that is off a company
    /// server's path often looks just like that.
    static func networkIssue(_ r: GitSync.ShellResult) -> BacklogIssue {
        if r.timedOut { return .timedOut }
        if GitSync.isLoginProblem(r.stderr) { return .needsLogin }
        if GitSync.isUnreachable(r.stderr) || repositoryMissing(r.stderr) { return .offline }
        return .other
    }

    /// git's words for an address without a repository behind it (a local path that isn't there, a wrong ssh path).
    static func repositoryMissing(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return text.contains("does not appear to be a git repository")
            || (text.contains("repository") && text.contains("does not exist"))
    }

    /// The server has a branch whose name is a folder of the backlog branch (`relaybox` for `relaybox/backlog`) or
    /// the other way round.
    static func isRefnameConflict(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return ["refname conflict", "exists; cannot create", "directory file conflict"].contains { text.contains($0) }
    }

    /// The branch on the server that stands in the way (`'refs/heads/relaybox' exists`), else the first part of
    /// `branch`.
    static func conflictingBranch(_ stderr: String, branch: String) -> String {
        if let regex = try? NSRegularExpression(pattern: #"'refs/heads/([^']+)' exists"#),
           let match = regex.firstMatch(in: stderr, range: NSRange(stderr.startIndex..., in: stderr)),
           let range = Range(match.range(at: 1), in: stderr) {
            return String(stderr[range])
        }
        return branch.split(separator: "/").first.map(String.init) ?? branch
    }

    /// The sentence when the server already has a branch in the way of the backlog branch.
    static func refnameConflictMessage(project: String, existing: String) -> String {
        "Auf dem Server gibt es schon einen Zweig „\(existing)“ – bitte einen anderen Namen wählen: rb projekt backlog "
            + "\(project) gemeinsam --zweig <Name>"
    }

    /// The branch is not (or no longer) on the server.
    static func isMissingBranch(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return text.contains("couldn't find remote ref") || (text.contains("remote branch") && text.contains("not found"))
    }

    // MARK: Taking over the git settings of the project

    /// Which of the project folder's own git settings (`git config --local --get-regexp`, one entry per line: key, a
    /// space or line break, value) the copy takes over: every entry of the sections `http`, `credential` and `url`
    /// (login and connection to a company server often hang on `http.emptyAuth`, `http.sslVerify`, `http.sslCert`,
    /// `http.proxy`, `http.<Adresse>.extraHeader`, `url.<…>.insteadOf` …) plus `core.sshCommand` and `core.askPass`.
    /// Keys with several values come once per value, in their order. A key without value is `true` (git's meaning).
    public static func configKeysToCopy(_ lines: [String]) -> [(key: String, value: String)] {
        var out: [(key: String, value: String)] = []
        for line in lines where !line.isEmpty {
            let split = line.firstIndex { $0 == " " || $0 == "\n" }
            let key = split.map { String(line[..<$0]) } ?? line
            let value = split.map { String(line[line.index(after: $0)...]) } ?? "true"
            if takesOver(key) { out.append((key, value)) }
        }
        return out
    }

    /// See `configKeysToCopy`. Section and name are case-insensitive in git; the part between (an address) isn't.
    static func takesOver(_ key: String) -> Bool {
        let lower = key.lowercased()
        guard let dot = lower.firstIndex(of: "."), lower.index(after: dot) < lower.endIndex else { return false }
        if ["http", "credential", "url"].contains(String(lower[..<dot])) { return true }
        return lower == "core.sshcommand" || lower == "core.askpass"
    }

    /// The settings a new copy gets: no line-end conversion, no signing (nobody would answer a passphrase while the
    /// backlog is carried), the name and e-mail that apply in the project folder (else the global ones), and the
    /// project folder's own settings for login and connection (`configKeysToCopy`). Their values may carry a token:
    /// they never go into a message.
    static func settingsForCopy(from projectFolder: URL?, fallbackFolder: URL) -> [(key: String, value: String)] {
        var out: [(key: String, value: String)] = [("core.autocrlf", "false"), ("commit.gpgsign", "false")]
        for key in ["user.name", "user.email"] {
            var value = ""
            if let projectFolder {
                value = git(["config", "--get", key], in: projectFolder).stdout
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if value.isEmpty {
                value = git(["config", "--global", "--get", key], in: fallbackFolder).stdout
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !value.isEmpty { out.append((key, value)) }
        }
        if let projectFolder {
            let r = git(["config", "--local", "-z", "--get-regexp", "."], in: projectFolder)
            if r.ok { out += configKeysToCopy(r.stdout.components(separatedBy: "\0")) }
        }
        return out
    }

    /// `settings` in the text of a git config file (`[http "https://tfs.example/"]` / `\textraheader = "…"`), to be
    /// appended to `.git/config` of a copy – so no value (it may carry a token) ever stands on a command line, where the
    /// process list shows it to every user of the machine. A key without section and name, or with a line break in
    /// its subsection, is left out.
    static func configFileText(_ settings: [(key: String, value: String)]) -> String {
        func quoted(_ text: String, valueEscapes: Bool) -> String {
            var out = ""
            for c in text {
                switch c {
                case "\\": out += "\\\\"
                case "\"": out += "\\\""
                case "\n" where valueEscapes: out += "\\n"
                case "\t" where valueEscapes: out += "\\t"
                default: out.append(c)
                }
            }
            return "\"" + out + "\""
        }
        var text = ""
        for (key, value) in settings {
            guard let first = key.firstIndex(of: "."), let last = key.lastIndex(of: "."), first > key.startIndex,
                  key.index(after: last) < key.endIndex else { continue }
            let section = String(key[..<first])
            let name = String(key[key.index(after: last)...])
            guard section.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else { continue }
            if first == last {
                text += "[\(section)]\n"
            } else {
                let subsection = String(key[key.index(after: first)..<last])
                guard !subsection.contains("\n"), !subsection.contains("\0") else { continue }
                text += "[\(section) \(quoted(subsection, valueEscapes: false))]\n"
            }
            text += "\t\(name) = \(quoted(value, valueEscapes: true))\n"
        }
        return text
    }

    /// Appends `settings` to `.git/config` of `copy` (`configFileText`); false when that couldn't be written.
    @discardableResult
    static func addLocalConfig(_ settings: [(key: String, value: String)], in copy: URL) -> Bool {
        let file = copy.appendingPathComponent(".git/config")
        guard let handle = try? FileHandle(forWritingTo: file) else { return false }
        defer { try? handle.close() }
        do {
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(("\n" + configFileText(settings)).utf8))
            return true
        } catch {
            return false
        }
    }

    // MARK: Small helpers

    /// git in `dir`; `environment` is added for this one call (`GIT_INDEX_FILE`). A call that talks to the server
    /// gives its `timeout` and belongs to `GitSync.networkCancelGroup` (the app's „Abbrechen“); a local one gets
    /// `localTimeout` – a hanging local git doesn't hold the lock for ever, and waiting with a time limit is much
    /// quicker than `Process.waitUntilExit` (a carrying run makes many small git calls).
    ///
    /// Every call runs with `GIT_OPTIONAL_LOCKS=0`: a `git status` that only reads (marks in the cockpit and the app,
    /// `rb ideen`, `rb status` – asked without the copy's lock) then never takes `.git/index.lock` for a moment, so a
    /// carrying under the lock in another window can't fail on it.
    static func git(_ args: [String], in dir: URL, timeout: TimeInterval? = nil,
                    environment: [String: String] = [:]) -> GitSync.ShellResult {
        var environment = environment
        if environment["GIT_OPTIONAL_LOCKS"] == nil { environment["GIT_OPTIONAL_LOCKS"] = "0" }
        return GitSync.startGit(args, cwd: dir.path, timeout: timeout ?? localTimeout,
                                cancelGroup: timeout == nil ? nil : GitSync.networkCancelGroup, environment: environment)
    }

    /// The time limit of a local git call in a copy.
    static let localTimeout: TimeInterval = 120

    // MARK: Who writes (RF-21)

    /// The name written at notes and new items of a shared backlog: `git config user.name` in the project folder
    /// (which falls back to the global setting), else in the backlog copy, else the machine's name. Never the e-mail.
    /// Local git only, no network.
    public static func authorName(projectFolder: URL?, backlogCopy: URL?, machine: String) -> String {
        for folder in [projectFolder, backlogCopy].compactMap({ $0 }) {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let name = git(["config", "--get", "user.name"], in: folder, timeout: nil).stdout
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { return name }
        }
        return machine
    }

    /// `TaskPool.AuthorLookup` asking git (`authorName`): the project folder is the project's folder on this machine
    /// below `projectsDir`.
    public static func authorLookup(projectsDir: String) -> TaskPool.AuthorLookup {
        { _, entry, copy, machine in
            authorName(projectFolder: entry.map { URL(fileURLWithPath: $0.localPath(projectsDir: projectsDir)) },
                       backlogCopy: copy, machine: machine)
        }
    }

    /// The folder holds anything at all.
    static func isNonEmptyFolder(_ dir: URL) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) else { return false }
        guard isDir.boolValue else { return true }
        return !((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty
    }

    /// `<Projekt>.herkunft` next to the copy: the normalized address of the repository it belongs to.
    public static func originFile(copy: URL) -> URL { siblingFile(of: copy, suffix: "herkunft") }

    static func writeOrigin(_ remote: String, copy: URL) throws {
        try PoolFile.writeAtomically(Data((normalizedRemote(remote) + "\n").utf8), to: originFile(copy: copy))
    }

    /// Notes the time of the last successful carrying in the copy (`relaybox.backlog.lastSync`).
    static func noteLastSync(in copy: URL, at date: Date = Date()) {
        _ = git(["config", "--local", "relaybox.backlog.lastSync", isoString(date)], in: copy)
    }

    /// When the copy was last carried successfully – nil when never (or no copy). Reads only the copy, no network.
    public static func lastSync(in copy: URL) -> Date? {
        let r = git(["config", "--local", "--get", "relaybox.backlog.lastSync"], in: copy)
        guard r.ok else { return nil }
        return ISO8601DateFormatter().date(from: r.stdout.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func isoString(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    /// How many items and features the copy holds (`tasks/*.json`, `features/*.json`).
    static func itemAndFeatureCount(in copy: URL) -> Int {
        ["tasks", "features"].reduce(0) { sum, folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: copy.appendingPathComponent(folder).path)) ?? []
            return sum + names.filter { $0.hasSuffix(".json") }.count
        }
    }

    /// Removes a half made copy after a failed `connect`/`create` (only a folder this run made).
    static func removeHalfCopy(_ copy: URL) {
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.removeItem(at: originFile(copy: copy))
    }

    // MARK: Connecting, creating, asking

    /// Fetches the backlog branch into a new copy at `copy` (like `git clone --single-branch --branch <Zweig>`), taking
    /// over the git settings of the project folder (`settingsForCopy`) – already for fetching, so an
    /// `url.<…>.insteadOf` or a login setting that stands only in the project folder works. Done in steps (`init`, the
    /// settings with `git config --local --add`, `remote add -t`, `fetch`, `checkout`) instead of `clone -c key=value`:
    /// a value may carry a token (`http.<…>.extraHeader`) and must never stand on a command line, where every user of
    /// the machine sees it in the process list. Writes the origin
    /// (`<Projekt>.herkunft`: `origin`, else `remote` – see `herkunft(entry:address:)`). The folder holding the copy
    /// gets the rights 0700. `project` names the project in the messages (default: the copy's folder name). Takes
    /// neither a `ProjectEntry` nor a pool, so the service can use it.
    public static func connect(remote: String, branch: String = BacklogSetting.defaultBranch, into copy: URL,
                               configFrom projectFolder: URL? = nil, project: String? = nil,
                               origin: String? = nil) -> BacklogSyncResult {
        let name = project ?? copy.lastPathComponent
        let folder = copy.deletingLastPathComponent()
        if let refused = refuseToMake(copy, branch: branch, project: name) { return refused }
        func local(_ what: String, _ r: GitSync.ShellResult? = nil) -> BacklogSyncResult {
            removeHalfCopy(copy)
            let reason = r.map { GitSync.errorReason($0.stderr, exitCode: $0.exitCode) } ?? what
            return otherResult("\(name): Das gemeinsame Backlog ließ sich nicht holen (\(reason)).",
                               app: "Das gemeinsame Backlog ließ sich nicht holen.",
                               short: "Backlog nicht geholt – Näheres: rb sync \(name)", reason: reason)
        }
        do {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        } catch {
            return local(error.localizedDescription)
        }
        let initialize = git(["init", "--quiet"], in: copy)
        guard initialize.ok else { return local("git init", initialize) }
        _ = git(["symbolic-ref", "HEAD", "refs/heads/\(branch)"], in: copy)
        guard addLocalConfig(settingsForCopy(from: projectFolder, fallbackFolder: folder), in: copy) else {
            return local("git config")
        }
        let addRemote = git(["remote", "add", "-t", branch, "--", "origin", remote], in: copy)
        guard addRemote.ok else { return local("git remote", addRemote) }
        let clone = git(["fetch", "--quiet", "--no-tags", "origin", "+refs/heads/\(branch):refs/remotes/origin/\(branch)"],
                        in: copy, timeout: connectTimeout)
        guard clone.ok else {
            removeHalfCopy(copy)
            if clone.cancelled {
                return otherResult(GitSync.cancelledMessage(name), short: "Abgebrochen")
            }
            if isMissingBranch(clone.stderr) {
                return otherResult("\(name): Auf dem Server gibt es kein gemeinsames Backlog (Zweig „\(branch)“) – es "
                    + "wurde nichts geholt.", app: "Auf dem Server gibt es kein gemeinsames Backlog für „\(name)“.",
                    short: "Kein gemeinsames Backlog auf dem Server")
            }
            let reason = GitSync.errorReason(clone.stderr, exitCode: clone.exitCode)
            let issue = networkIssue(clone)
            if issue == .other {
                return otherResult("\(name): Das gemeinsame Backlog ließ sich nicht holen (\(reason)).",
                                   app: "Das gemeinsame Backlog ließ sich nicht holen.",
                                   short: "Backlog nicht geholt – Näheres: rb sync \(name)", reason: reason)
            }
            return result(issue, project: name, branch: branch, remote: remote, reason: reason, limit: connectTimeout)
        }
        let checkout = git(["checkout", "--quiet", "-B", branch, "refs/remotes/origin/\(branch)"], in: copy)
        guard checkout.ok else { return local("git checkout", checkout) }
        _ = git(["config", "--local", "branch.\(branch).remote", "origin"], in: copy)
        _ = git(["config", "--local", "branch.\(branch).merge", "refs/heads/\(branch)"], in: copy)
        do {
            try writeOrigin(origin ?? remote, copy: copy)
        } catch {
            removeHalfCopy(copy)
            return otherResult("\(name): Die Backlog-Kopie ließ sich nicht vermerken (\(error.localizedDescription)).",
                               short: "Backlog-Kopie nicht vermerkt", reason: error.localizedDescription)
        }
        noteLastSync(in: copy)
        return result(.none, project: name, branch: branch, received: itemAndFeatureCount(in: copy))
    }

    /// Why no copy can be made at `copy` (a branch name that can't be one, the folder isn't free or can't be made) –
    /// nil when it can.
    static func refuseToMake(_ copy: URL, branch: String, project name: String) -> BacklogSyncResult? {
        guard BacklogSetting.isValidBranch(branch) else {
            return otherResult("\(name): „\(branch)“ kann kein Zweig sein.", short: "Ungültiger Zweig")
        }
        let folder = copy.deletingLastPathComponent()
        do {
            try makePrivateFolder(folder, stateDir: folder)
        } catch {
            return otherResult("\(name): \(error.localizedDescription)", short: "Zustandsordner nicht nutzbar",
                               reason: error.localizedDescription)
        }
        if isNonEmptyFolder(copy) {
            return otherResult("\(name): Auf diesem Rechner liegt schon eine Backlog-Kopie (\(copy.path)) – es wurde "
                + "nichts geändert.", app: "Auf diesem Mac liegt schon eine Backlog-Kopie von „\(name)“.",
                short: "Backlog-Kopie gibt es schon")
        }
        return nil
    }

    /// Makes the backlog branch: a new copy at `copy` with the marker (`relaybox-backlog.json`), `LIESMICH.md`,
    /// `.gitattributes` and the given items, features and attachments, one first commit without shared history with
    /// the code, uploaded with `git push origin HEAD:refs/heads/<Zweig>` – never with `--force`. Same settings and
    /// origin as `connect`. Has someone made the branch meanwhile, the copy fetches it and merges into it like
    /// `sync`. Fails without leaving a copy behind; a server with a branch in the way (`relaybox` for
    /// `relaybox/backlog`) gets the sentence asking for another name.
    public static func create(remote: String, branch: String = BacklogSetting.defaultBranch, into copy: URL,
                              items: [WorkItem], features: [Feature], attachments: [BacklogAttachment],
                              configFrom projectFolder: URL? = nil, project: String? = nil,
                              origin: String? = nil) -> BacklogSyncResult {
        create(remote: remote, branch: branch, into: copy, items: items, features: features, attachments: attachments,
               itemData: [:], featureData: [:], configFrom: projectFolder, project: project, origin: origin)
    }

    /// `create` with the raw content of item and feature files by id (`PrivateBacklog`): used instead of encoding them
    /// again, so keys this version doesn't know move along.
    static func create(remote: String, branch: String, into copy: URL, items: [WorkItem], features: [Feature],
                       attachments: [BacklogAttachment], itemData: [String: Data], featureData: [String: Data],
                       configFrom projectFolder: URL?, project: String?, origin: String? = nil) -> BacklogSyncResult {
        let name = project ?? copy.lastPathComponent
        let folder = copy.deletingLastPathComponent()
        if let refused = refuseToMake(copy, branch: branch, project: name) { return refused }
        func fail(_ what: String, _ r: GitSync.ShellResult? = nil) -> BacklogSyncResult {
            removeHalfCopy(copy)
            let reason = r.map { GitSync.errorReason($0.stderr, exitCode: $0.exitCode) } ?? what
            return otherResult("\(name): Das gemeinsame Backlog ließ sich nicht anlegen (\(reason)).",
                               app: "Das gemeinsame Backlog ließ sich nicht anlegen.", short: "Backlog nicht angelegt",
                               reason: reason)
        }
        do {
            try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        } catch {
            return fail(error.localizedDescription)
        }
        let initialize = git(["init", "--quiet"], in: copy)
        guard initialize.ok else { return fail("git init", initialize) }
        _ = git(["symbolic-ref", "HEAD", "refs/heads/\(branch)"], in: copy)
        guard addLocalConfig(settingsForCopy(from: projectFolder, fallbackFolder: folder), in: copy) else {
            return fail("git config")
        }
        let addRemote = git(["remote", "add", "-t", branch, "--", "origin", remote], in: copy)
        guard addRemote.ok else { return fail("git remote", addRemote) }
        _ = git(["config", "--local", "branch.\(branch).remote", "origin"], in: copy)
        _ = git(["config", "--local", "branch.\(branch).merge", "refs/heads/\(branch)"], in: copy)
        do {
            try writeBranchFiles(into: copy, items: items, features: features, attachments: attachments,
                                 itemData: itemData, featureData: featureData)
        } catch {
            return fail(error.localizedDescription)
        }
        let add = git(["add", "-A"], in: copy)
        guard add.ok else { return fail("git add", add) }
        let commit = git(identityArguments(in: copy) + ["commit", "--quiet", "--no-verify", "-m",
                                                         commitText(subject: "angelegt")], in: copy)
        guard commit.ok else { return fail("git commit", commit) }
        let push = git(["push", "--quiet", "--no-verify", "origin", "HEAD:refs/heads/\(branch)"], in: copy,
                       timeout: connectTimeout)
        guard push.ok else {
            if push.cancelled {
                removeHalfCopy(copy)
                return otherResult(GitSync.cancelledMessage(name), short: "Abgebrochen")
            }
            if isRefnameConflict(push.stderr) {
                removeHalfCopy(copy)
                let existing = conflictingBranch(push.stderr, branch: branch)
                return otherResult(refnameConflictMessage(project: name, existing: existing),
                                   app: "Auf dem Server gibt es schon einen Zweig „\(existing)“ – bitte einen anderen "
                                        + "Namen für das gemeinsame Backlog wählen.",
                                   short: "Zweig „\(existing)“ gibt es schon – anderen Namen wählen",
                                   reason: GitSync.errorReason(push.stderr, exitCode: push.exitCode))
            }
            if isRace(push.stderr) {
                // someone made the branch meanwhile: fetch it and merge ours into it, like carrying (without shared
                // history every file counts as added on both sides) – never overwrite it
                do {
                    try writeOrigin(origin ?? remote, copy: copy)
                } catch {
                    return fail(error.localizedDescription)
                }
                let merged = carry(project: name, copy: copy, branch: branch, machine: RelayboxConfig.defaultMachineName())
                if !merged.ok { removeHalfCopy(copy) }
                return merged
            }
            removeHalfCopy(copy)
            let issue = networkIssue(push)
            return result(issue == .other ? .rejected : issue, project: name, branch: branch, remote: remote,
                          reason: GitSync.errorReason(push.stderr, exitCode: push.exitCode), limit: connectTimeout)
        }
        _ = git(["update-ref", "refs/remotes/origin/\(branch)", "HEAD"], in: copy)
        do {
            try writeOrigin(origin ?? remote, copy: copy)
        } catch {
            // the branch is on the server; only the note is missing – connecting again finds it
            removeHalfCopy(copy)
            return otherResult("\(name): Das gemeinsame Backlog ist angelegt, aber die Kopie ließ sich nicht vermerken "
                + "(\(error.localizedDescription)) – bitte nochmal verbinden.", short: "Backlog angelegt, Kopie nicht vermerkt",
                reason: error.localizedDescription)
        }
        noteLastSync(in: copy)
        return result(.none, project: name, branch: branch, sent: items.count + features.count)
    }

    /// The server turned an upload down because the branch moved meanwhile (someone else was faster): git's own
    /// „fetch first“/„non-fast-forward“, or the server's lock that found another commit than announced.
    static func isRace(_ stderr: String) -> Bool {
        let text = stderr.lowercased()
        return ["fetch first", "non-fast-forward", "[rejected]", "incorrect old value", "but expected",
                "failed to lock", "stale info"].contains { text.contains($0) }
    }

    /// `-c user.name=…`/`-c user.email=…` for a commit in a copy where git knows none – so a fresh machine without a
    /// git identity can still carry the backlog. Empty when git knows them.
    static func identityArguments(in copy: URL) -> [String] {
        var args: [String] = []
        if git(["config", "--get", "user.name"], in: copy).stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args += ["-c", "user.name=Relaybox"]
        }
        if git(["config", "--get", "user.email"], in: copy).stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            args += ["-c", "user.email=relaybox@localhost"]
        }
        return args
    }

    /// `Backlog: <subject> [skip ci]` with the body line `***NO_CI***` (GitHub Actions and Azure Pipelines skip their
    /// run for such a commit).
    static func commitText(subject: String) -> String {
        "Backlog: \(subject) [skip ci]\n\n***NO_CI***"
    }

    /// Writes the files of a new branch into `copy` – the same encoder as the pool, so a file reads the same in both.
    static func writeBranchFiles(into copy: URL, items: [WorkItem], features: [Feature], attachments: [BacklogAttachment],
                                 itemData: [String: Data] = [:], featureData: [String: Data] = [:]) throws {
        let fm = FileManager.default
        let marker: [String: Any] = ["format": format, "angelegt": isoString(Date())]
        try JSONSerialization.data(withJSONObject: marker, options: [.prettyPrinted, .sortedKeys])
            .write(to: copy.appendingPathComponent(markerFileName))
        try Data(readmeText.utf8).write(to: copy.appendingPathComponent("LIESMICH.md"))
        try Data(gitattributesText.utf8).write(to: copy.appendingPathComponent(".gitattributes"))
        func checked(_ part: String) throws -> String {
            guard isBranchName(part) else { throw TaskPool.PoolError.invalidName(part) }
            return part
        }
        if !items.isEmpty {
            let dir = copy.appendingPathComponent("tasks")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for item in items {
                try (itemData[item.id] ?? TaskPool.encoder.encode(item))
                    .write(to: dir.appendingPathComponent("\(try checked(item.id)).json"))
            }
        }
        if !features.isEmpty {
            let dir = copy.appendingPathComponent("features")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for feature in features {
                try (featureData[feature.id] ?? TaskPool.encoder.encode(feature))
                    .write(to: dir.appendingPathComponent("\(try checked(feature.id)).json"))
            }
        }
        for file in attachments {
            let dir = copy.appendingPathComponent("attachments/\(try checked(file.itemID))")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try file.data.write(to: dir.appendingPathComponent(try checked(file.filename)))
        }
    }

    /// Whether the backlog branch is on the server (`git ls-remote --heads`, time limit `networkTimeout`). Asked from
    /// the project folder when there is one, so its own settings (login, `insteadOf`) apply.
    public static func exists(remote: String, branch: String = BacklogSetting.defaultBranch,
                              configFrom projectFolder: URL? = nil, project: String = "") -> BacklogBranchLookup {
        let cwd = projectFolder ?? FileManager.default.temporaryDirectory
        let r = git(["ls-remote", "--heads", "--", remote, "refs/heads/\(branch)"], in: cwd, timeout: networkTimeout)
        guard r.ok else {
            let name = project.isEmpty ? displayRemote(remote) : project
            if r.cancelled { return .unknown(otherResult(GitSync.cancelledMessage(name), short: "Abgebrochen")) }
            return .unknown(result(networkIssue(r), project: name, branch: branch, remote: remote,
                                   reason: GitSync.errorReason(r.stderr, exitCode: r.exitCode)))
        }
        let present = r.stdout.split(whereSeparator: \.isNewline).contains { $0.hasSuffix("\trefs/heads/\(branch)") }
        return present ? .present : .absent
    }

    // MARK: Offered by the repository (RF-24)

    /// Whether the project's repository offers a shared backlog: the project folder knows the branch from the server
    /// (`refs/remotes/origin/<Zweig>`, brought along by cloning and every „Stand holen“). Local git only, no network.
    public static func isOffered(inProjectFolder folder: URL, branch: String = BacklogSetting.defaultBranch) -> Bool {
        guard GitSync.isGitProject(at: folder.path), BacklogSetting.isValidBranch(branch) else { return false }
        return git(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(branch)^{commit}"], in: folder).ok
    }

    /// For `rb projekt add` and `rb sync`: „wetterstation hat ein gemeinsames Backlog im Repo. Verwenden: rb projekt
    /// backlog wetterstation gemeinsam“ – only when the project is set to private (a setting that can't be read says
    /// nothing) and its folder here knows the branch. Nil otherwise.
    public static func offeredNotice(project: String, pool: TaskPool, projectFolder: URL?) -> String? {
        guard let folder = projectFolder, let setting = pool.knownBacklogSetting(project), !setting.isShared,
              isOffered(inProjectFolder: folder) else { return nil }
        return offeredSentence(project: project)
    }

    /// The sentence of `offeredNotice`.
    public static func offeredSentence(project: String) -> String {
        "\(project) hat ein gemeinsames Backlog im Repo. Verwenden: \(sharedCommand(project: project))"
    }
}
#endif

#if !os(iOS)
extension TaskPool {
    /// The pool of `config` as `rb`, Cockpit and app use it for reading and writing: names the person at what is
    /// written into a shared backlog (`SharedBacklog.authorLookup`) and says in the mirror `.relaybox/backlog.md` how
    /// the copy of a shared backlog stands (`CopyLookup`).
    public convenience init(config: RelayboxConfig, stateDir: URL = RelayboxPaths.stateDir) {
        self.init(poolPath: config.poolPath, machineName: config.machineName, stateDir: stateDir,
                  authorLookup: SharedBacklog.authorLookup(projectsDir: config.projectsDir),
                  copyLookup: { copy in (SharedBacklog.lastSync(in: copy), SharedBacklog.pendingCount(in: copy)) })
    }
}
#endif

// MARK: - Numbers: what lies on the server stays (RF-20)

extension SharedBacklog {
    /// Gives every item that is new only here (not yet on the server) and whose number an item on the server already
    /// carries the next free number – the highest number of the result plus one, in the order `created`, then `id` –
    /// and the note „Nummer V-7 war im gemeinsamen Backlog schon vergeben – jetzt V-9“ (without author: an automatic
    /// note). The server's numbers never change: they stand in commit messages already, and the clocks of different
    /// people can't decide who was first. Numbers count for V and B together (one counter). Two new items here with
    /// the same number (an older version) are told apart the same way. `items`: `localNew` in its order, renumbered
    /// where needed; `changes`: old tag → new tag.
    public static func renumber(localNew: [WorkItem], server: [WorkItem], machine: String = "",
                                date: Date = Date()) -> (items: [WorkItem], changes: [(from: String, to: String)]) {
        var taken = Set(server.compactMap(\.number))
        var next = ((server.compactMap(\.number) + localNew.compactMap(\.number)).max() ?? 0) + 1
        var out = localNew
        var changes: [(from: String, to: String)] = []
        let order = localNew.indices.sorted {
            let a = localNew[$0], b = localNew[$1]
            return a.created != b.created ? a.created < b.created : a.id < b.id
        }
        for i in order {
            guard let number = out[i].number else { continue }
            if taken.insert(number).inserted { continue }
            let old = out[i].tag
            out[i].number = next
            taken.insert(next)
            next += 1
            out[i].notes.append(ItemNote(date: date, machine: machine,
                                         text: "Nummer \(old) war im gemeinsamen Backlog schon vergeben – jetzt \(out[i].tag)"))
            out[i].updated = date
            changes.append((old, out[i].tag))
        }
        return (out, changes)
    }

    /// `renumber` for features (F-n, a counter of their own): every feature new only here whose number a feature on
    /// the server already carries gets the next free one (order `created`, then `id`). Features have no notes – the
    /// change shows in `renumbered` and in the commit message.
    public static func renumberFeatures(localNew: [Feature], server: [Feature],
                                        date: Date = Date()) -> (features: [Feature], changes: [(from: String, to: String)]) {
        var taken = Set(server.compactMap(\.number))
        var next = ((server.compactMap(\.number) + localNew.compactMap(\.number)).max() ?? 0) + 1
        var out = localNew
        var changes: [(from: String, to: String)] = []
        let order = localNew.indices.sorted {
            let a = localNew[$0], b = localNew[$1]
            return a.created != b.created ? a.created < b.created : a.id < b.id
        }
        for i in order {
            guard let number = out[i].number else { continue }
            if taken.insert(number).inserted { continue }
            let old = out[i].tag
            out[i].number = next
            taken.insert(next)
            next += 1
            out[i].updated = date
            changes.append((old, out[i].tag))
        }
        return (out, changes)
    }

    /// The terminal line for one item or feature of this machine that got a new number while carrying (`renumbered`).
    public static func renumberedMessage(project: String, from: String, to: String) -> String {
        let what = from.hasPrefix("F-") ? "dein Feature" : "dein Vorhaben"
        return "\(project): \(from) war schon vergeben (jemand war schneller) – \(what) heißt jetzt \(to)."
    }

    /// Adds `more` to `changes`, joining chains (V-7 → V-9 in one round, V-9 → V-10 in the next gives V-7 → V-10).
    static func joinRenumbered(_ changes: [(from: String, to: String)],
                               _ more: [(from: String, to: String)]) -> [(from: String, to: String)] {
        var out = changes
        for change in more {
            if let i = out.firstIndex(where: { $0.to == change.from }) {
                out[i].to = change.to
            } else {
                out.append(change)
            }
        }
        return out
    }
}

// MARK: - Carrying: fetch, merge per item, upload (RF-19)

/// What a commit of the backlog did to an item or feature – for its message.
public enum BacklogChange: Sendable, Equatable {
    case created, changed, removed

    var word: String {
        switch self {
        case .created: "angelegt"
        case .changed: "geändert"
        case .removed: "entfernt"
        }
    }
}

#if !os(iOS)
extension SharedBacklog {
    /// How often `sync` fetches, merges and uploads again when someone else was faster, before it gives up for now.
    public static let maxRounds = 3

    /// Test hook: runs after the merged commit was made and noted, before the copy's branch is moved to it. Throwing
    /// stands for a crash there (RF-19 tests).
    nonisolated(unsafe) static var afterMergeCommitHook: (() throws -> Void)?

    /// One entry of a tree: mode and object.
    struct TreeEntry: Equatable {
        var mode: String
        var oid: String
    }

    /// Carries the shared backlog of `project` (its copy at `copy`, normally `copyDir(project:stateDir:)` of `pool`):
    /// commits what changed here, fetches the branch (time limit `networkTimeout`), merges per item when both sides
    /// changed – never git's text merge – and uploads, never with `--force`; at most `maxRounds` rounds when someone
    /// else uploads meanwhile. All of it under the copy's lock (`withLock`). Without network nothing is lost: the
    /// copy keeps what waits (`pending`) and the next run carries it. The copy's branch moves to a merged commit only
    /// once that commit is complete (`.git/relaybox-merge` notes the move; a run that broke off in it is repaired by
    /// the next). `projectFolder`: when the pool has no address for the project, the copy's origin is compared with
    /// that folder's. The caller then writes the mirror (`pool.syncBacklogFile`).
    public static func sync(project: String, in copy: URL, branch: String = BacklogSetting.defaultBranch,
                            pool: TaskPool, projectFolder: URL? = nil) -> BacklogSyncResult {
        let place = pool.place(project)
        if PathRules.standardizedPath(place.root) == PathRules.standardizedPath(copy) || !place.isShared {
            switch place.readProblem {
            case .backlogSettingUnreadable?: return result(.settingUnreadable, project: project, branch: branch)
            case .sharedBacklogForeign(_, let address)?:
                return result(.foreignCopy, project: project, branch: branch, address: address)
            case .sharedBacklogMissing?: return result(.notConnected, project: project, branch: branch)
            default: break
            }
        }
        if let projectFolder, FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path),
           (pool.loadProjects().first { $0.name == project }?.remote ?? "").isEmpty {
            let mine = originURL(of: copy)
            let theirs = originURL(of: projectFolder)
            if !mine.isEmpty, !theirs.isEmpty, normalizedRemote(mine) != normalizedRemote(theirs) {
                return result(.foreignCopy, project: project, branch: branch, address: normalizedRemote(mine))
            }
        }
        let outcome = carry(project: project, copy: copy, branch: branch, machine: pool.machineName)
        pool.forgetBacklogPlaces()
        return outcome
    }

    /// `sync` without looking at a pool: under the lock of `copy`. `machine` names our attachment when both sides
    /// put a different file under the same name.
    ///
    /// The first fetch happens before the lock is taken (RF-25): fetching only changes `refs/remotes/origin/<Zweig>`,
    /// never the files – so a server that doesn't answer (VPN off) never keeps a write into the copy waiting for the
    /// lock, in the cockpit and in the app, which carry in the background while one goes on working. Not reachable,
    /// no answer, login missing, branch gone: said at once, without the lock (what changed here stays in the copy and
    /// counts as waiting). Any other failure of that fetch: the run under the lock fetches again.
    static func carry(project: String, copy: URL, branch: String, machine: String,
                      lockTimeout: TimeInterval = SharedBacklog.lockTimeout) -> BacklogSyncResult {
        var fetched = false
        if FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path), !isNewerFormatCopy(copy) {
            let fetch = fetchServer(copy, branch: branch)
            if fetch.ok {
                fetched = true
            } else if let early = fetchFailure(fetch, project: project, copy: copy, branch: branch) {
                return early
            }
        }
        do {
            return try withLock(copy: copy, timeout: lockTimeout) {
                carryLocked(project: project, copy: copy, branch: branch, machine: machine, fetched: fetched)
            }
        } catch TaskPool.PoolError.sharedBacklogBusy {
            return result(.busy, project: project, branch: branch)
        } catch {
            return otherResult("\(project): \(error.localizedDescription)", short: "Backlog nicht abgeglichen",
                               reason: error.localizedDescription)
        }
    }

    /// `fetched`: the server's branch was fetched a moment ago (before the lock) – the first round doesn't fetch again.
    static func carryLocked(project p: String, copy: URL, branch: String, machine: String,
                            fetched: Bool = false) -> BacklogSyncResult {
        var renumbered: [(from: String, to: String)] = []
        var outcome = carryRounds(project: p, copy: copy, branch: branch, machine: machine, fetched: fetched,
                                  renumbered: &renumbered)
        outcome.renumbered = renumbered
        return outcome
    }

    /// The steps of `carryLocked`; `renumbered` collects the items of this machine that got a new number on the way
    /// (also when the upload fails afterwards: the copy holds them with the new number then).
    static func carryRounds(project p: String, copy: URL, branch: String, machine: String, fetched: Bool = false,
                            renumbered: inout [(from: String, to: String)]) -> BacklogSyncResult {
        guard FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path) else {
            return result(.notConnected, project: p, branch: branch)
        }
        let remote = originURL(of: copy)
        removeStaleIndexLock(in: copy)
        repairInterruptedMerge(in: copy)
        if let data = try? Data(contentsOf: copy.appendingPathComponent(markerFileName)),
           let found = markerFormat(data), found > format {
            return result(.newerFormat, project: p, branch: branch, pending: pendingCount(in: copy))
        }
        // 1. what changed here becomes one commit – the copy is the queue for „no network“
        if let problem = commitLocalChanges(in: copy) {
            return otherResult("\(p): Die Änderungen am gemeinsamen Backlog ließen sich hier nicht festhalten (\(problem)).",
                               app: "Die Änderungen am gemeinsamen Backlog ließen sich nicht festhalten.",
                               short: "Backlog-Änderungen nicht festgehalten", reason: problem, pending: pendingCount(in: copy))
        }
        let serverRef = "refs/remotes/origin/\(branch)"
        var received = Set<String>()
        func failed(_ r: GitSync.ShellResult) -> BacklogSyncResult {
            let pending = pendingCount(in: copy)
            if r.cancelled { return otherResult(GitSync.cancelledMessage(p), short: "Abgebrochen", pending: pending) }
            return result(networkIssue(r), project: p, branch: branch, remote: remote,
                          reason: GitSync.errorReason(r.stderr, exitCode: r.exitCode), pending: pending)
        }
        func done(sent: Int) -> BacklogSyncResult {
            noteLastSync(in: copy)
            return result(.none, project: p, branch: branch, received: unitKeys(Array(received), otherFiles: false).count,
                          sent: sent, pending: 0)
        }
        for round in 1...maxRounds {
            // 2. fetch (in the first round already done before the lock, when it worked there)
            if round > 1 || !fetched {
                let fetch = fetchServer(copy, branch: branch)
                guard fetch.ok else {
                    if !fetch.cancelled, isMissingBranch(fetch.stderr) {
                        return result(.branchGone, project: p, branch: branch, pending: pendingCount(in: copy))
                    }
                    return failed(fetch)
                }
            }
            guard let theirs = revParse(serverRef, in: copy), let ours = revParse("HEAD", in: copy) else {
                return otherResult("\(p): Der Stand des gemeinsamen Backlogs ließ sich nicht lesen.",
                                   short: "Backlog-Stand nicht lesbar", pending: pendingCount(in: copy))
            }
            if let raw = blobData("\(theirs):\(markerFileName)", in: copy), let found = markerFormat(raw), found > format {
                return result(.newerFormat, project: p, branch: branch, pending: pendingCount(in: copy))
            }
            // 3. who is ahead?
            if ours == theirs { return done(sent: 0) }
            if isAncestor(ours, of: theirs, in: copy) {
                let before = lsTree(ours, in: copy), after = lsTree(theirs, in: copy)
                let reset = git(["reset", "--quiet", "--hard", theirs], in: copy)
                guard reset.ok else { return failed(reset) }
                received.formUnion(changedPaths(before, after))
                return done(sent: 0)
            }
            if !isAncestor(theirs, of: ours, in: copy) {
                // 4. apart: merge per file
                do {
                    let merged = try merge(ours: ours, theirs: theirs, in: copy, machine: machine)
                    received.formUnion(merged.theirsChanged)
                    renumbered = joinRenumbered(renumbered, merged.renumbered)
                } catch {
                    return otherResult("\(p): Das gemeinsame Backlog ließ sich nicht zusammenführen (\(error.localizedDescription)) "
                                       + "– deine Änderungen bleiben hier gespeichert.",
                                       app: "Das gemeinsame Backlog ließ sich nicht zusammenführen – deine Änderungen "
                                            + "bleiben hier gespeichert.",
                                       short: "Backlog nicht zusammengeführt", reason: error.localizedDescription,
                                       pending: pendingCount(in: copy))
                }
            }
            // 5. upload – never with --force
            let push = git(["push", "--quiet", "--no-verify", "origin", "HEAD:refs/heads/\(branch)"], in: copy,
                           timeout: networkTimeout)
            if push.ok {
                let sent = unitKeys(changedPaths(lsTree(theirs, in: copy), lsTree("HEAD", in: copy)), otherFiles: false).count
                _ = git(["update-ref", serverRef, "HEAD"], in: copy)
                return done(sent: sent)
            }
            if !push.cancelled, !push.timedOut, isRace(push.stderr), !isRefnameConflict(push.stderr) { continue }
            if push.cancelled || push.timedOut || networkIssue(push) != .other { return failed(push) }
            return result(.rejected, project: p, branch: branch, remote: remote,
                          reason: GitSync.errorReason(push.stderr, exitCode: push.exitCode), pending: pendingCount(in: copy))
        }
        let n = pendingCount(in: copy)
        let waiting = "\(changes(n)) \(n == 1 ? "wartet" : "warten")"
        return otherResult("\(p): Das gemeinsame Backlog ändert sich gerade zu schnell – \(waiting), später nochmal.",
                           app: "Das gemeinsame Backlog ändert sich gerade zu schnell – \(waiting), später nochmal.",
                           short: "Backlog ändert sich gerade zu schnell – später nochmal", pending: n)
    }

    /// Step 2: the server's branch into `refs/remotes/origin/<Zweig>` (time limit `networkTimeout`).
    static func fetchServer(_ copy: URL, branch: String) -> GitSync.ShellResult {
        git(["fetch", "--quiet", "--no-tags", "origin", "+refs/heads/\(branch):refs/remotes/origin/\(branch)"], in: copy,
            timeout: networkTimeout)
    }

    /// The copy's marker names a newer format (only read here – said under the lock without going on the network).
    static func isNewerFormatCopy(_ copy: URL) -> Bool {
        guard let data = try? Data(contentsOf: copy.appendingPathComponent(markerFileName)),
              let found = markerFormat(data) else { return false }
        return found > format
    }

    /// The result of a fetch before the lock that failed in a way another try under the lock wouldn't change
    /// (cancelled, branch gone, not reachable, no answer, login) – nil for any other failure.
    static func fetchFailure(_ fetch: GitSync.ShellResult, project p: String, copy: URL,
                             branch: String) -> BacklogSyncResult? {
        if fetch.cancelled {
            return otherResult(GitSync.cancelledMessage(p), short: "Abgebrochen", pending: pendingCount(in: copy))
        }
        if isMissingBranch(fetch.stderr) {
            return result(.branchGone, project: p, branch: branch, pending: pendingCount(in: copy))
        }
        let issue = networkIssue(fetch)
        guard issue != .other else { return nil }
        return result(issue, project: p, branch: branch, remote: originURL(of: copy),
                      reason: GitSync.errorReason(fetch.stderr, exitCode: fetch.exitCode), pending: pendingCount(in: copy))
    }

    // MARK: Step 1: commit what changed here

    /// `git add -A` and – when there is anything – one commit named after the items it touches. nil when done (or
    /// nothing to do), else git's reason.
    static func commitLocalChanges(in copy: URL) -> String? {
        let add = git(["add", "-A"], in: copy)
        guard add.ok else { return GitSync.errorReason(add.stderr, exitCode: add.exitCode) }
        let quiet = git(["diff", "--cached", "--quiet"], in: copy)
        if quiet.exitCode == 0 { return nil }
        guard quiet.exitCode == 1 else { return GitSync.errorReason(quiet.stderr, exitCode: quiet.exitCode) }
        let tree = git(["write-tree"], in: copy)
        guard tree.ok else { return GitSync.errorReason(tree.stderr, exitCode: tree.exitCode) }
        let message = commitMessage(describe(from: lsTree("HEAD", in: copy),
                                             to: lsTree(tree.stdout.trimmingCharacters(in: .whitespacesAndNewlines), in: copy),
                                             in: copy))
        let commit = git(identityArguments(in: copy) + ["commit", "--quiet", "--no-verify", "-m", message], in: copy)
        return commit.ok ? nil : GitSync.errorReason(commit.stderr, exitCode: commit.exitCode)
    }

    /// The message of a commit of the backlog: `Backlog: V-12 angelegt, B-3 geändert [skip ci]` (at most five tags,
    /// then „und <n> weitere“; without any „abgeglichen“) with the body line `***NO_CI***`.
    public static func commitMessage(_ changes: [(tag: String, change: BacklogChange)]) -> String {
        guard !changes.isEmpty else { return commitText(subject: "abgeglichen") }
        var subject = changes.prefix(5).map { "\($0.tag) \($0.change.word)" }.joined(separator: ", ")
        if changes.count > 5 { subject += " und \(changes.count - 5) weitere" }
        return commitText(subject: subject)
    }

    /// The items and features that differ between two trees, with their tags (read from the files), in the order of
    /// their tags (V-2 before V-10).
    static func describe(from old: [String: TreeEntry], to new: [String: TreeEntry],
                         in copy: URL) -> [(tag: String, change: BacklogChange)] {
        var units: [String: (path: String?, change: BacklogChange)] = [:]
        for path in changedPaths(old, new) {
            guard let unit = unitKey(path) else { continue }
            let fileOfUnit = !unit.hasPrefix("item:") || (path.hasPrefix("tasks/") && !path.contains(".konflikt-"))
            if fileOfUnit {
                let change: BacklogChange = old[path] == nil ? .created : (new[path] == nil ? .removed : .changed)
                units[unit] = (path, change)
            } else if units[unit] == nil {
                units[unit] = (nil, .changed)
            }
        }
        var out: [(tag: String, change: BacklogChange)] = []
        for (unit, entry) in units {
            if unit.hasPrefix("datei:") {
                // another file of the branch (`dienst.json` …): its path
                let path = String(unit.dropFirst("datei:".count))
                out.append((path, old[path] == nil ? .created : (new[path] == nil ? .removed : .changed)))
                continue
            }
            let kind = unit.hasPrefix("feature:") ? "feature" : "item"
            let id = String(unit.drop { $0 != ":" }.dropFirst())
            let path = entry.path ?? (kind == "item" ? "tasks/\(id).json" : "features/\(id).json")
            let oid = (entry.change == .removed ? old[path] : new[path] ?? old[path])?.oid
            var tag = String(id.prefix(8))
            if let oid, let data = blobData(oid, in: copy) {
                if kind == "item", let item = TaskPool.decodeItem(data, fileDate: nil) { tag = item.tag }
                if kind == "feature", let feature = try? TaskPool.decoder.decode(Feature.self, from: data) { tag = feature.tag }
            }
            out.append((tag, entry.change))
        }
        return out.sorted { tagOrder($0.tag) < tagOrder($1.tag) }
    }

    /// Sorts `V-2` before `V-10`: letter, number, text.
    static func tagOrder(_ tag: String) -> (String, Int, String) {
        let parts = tag.split(separator: "-", maxSplits: 1)
        if parts.count == 2, let n = Int(parts[1]) { return (String(parts[0]), n, tag) }
        return ("~", Int.max, tag)
    }

    // MARK: Reading the copy

    /// `remote.origin.url` of a repository (empty without one).
    static func originURL(of dir: URL) -> String {
        let r = git(["remote", "get-url", "origin"], in: dir)
        return r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    static func revParse(_ rev: String, in copy: URL) -> String? {
        let r = git(["rev-parse", "--verify", "--quiet", "\(rev)^{commit}"], in: copy)
        let oid = r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.ok && !oid.isEmpty ? oid : nil
    }

    static func isAncestor(_ a: String, of b: String, in copy: URL) -> Bool {
        git(["merge-base", "--is-ancestor", a, b], in: copy).exitCode == 0
    }

    /// Every file of a tree (`git ls-tree -r -z --full-tree`) – empty when the tree can't be read.
    static func lsTree(_ rev: String, in copy: URL) -> [String: TreeEntry] {
        let r = git(["ls-tree", "-r", "-z", "--full-tree", rev], in: copy)
        guard r.ok else { return [:] }
        var out: [String: TreeEntry] = [:]
        for record in r.stdout.split(separator: "\0") {
            guard let tab = record.firstIndex(of: "\t") else { continue }
            let head = record[..<tab].split(separator: " ")
            guard head.count == 3, head[1] == "blob" else { continue }
            out[String(record[record.index(after: tab)...])] = TreeEntry(mode: String(head[0]), oid: String(head[2]))
        }
        return out
    }

    /// The content of an object (`<oid>` or `<rev>:<Pfad>`) – only for text files (items, features, settings).
    static func blobData(_ object: String, in copy: URL) -> Data? {
        let r = git(["cat-file", "blob", object], in: copy)
        return r.ok ? Data(r.stdout.utf8) : nil
    }

    static func changedPaths(_ a: [String: TreeEntry], _ b: [String: TreeEntry]) -> [String] {
        Set(a.keys).union(b.keys).filter { a[$0] != b[$0] }.sorted()
    }

    /// What a path belongs to: `item:<id>` (its file, a conflict file next to it, its attachments), `feature:<id>`,
    /// `datei:<Pfad>` for any other file except the branch's own (marker, LIESMICH, .gitattributes) – nil for those.
    static func unitKey(_ path: String) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if parts.count == 2, parts[0] == "tasks", parts[1].hasSuffix(".json") {
            var stem = String(parts[1].dropLast(5))
            if let conflict = stem.range(of: ".konflikt-") { stem = String(stem[..<conflict.lowerBound]) }
            return "item:\(stem)"
        }
        if parts.count == 3, parts[0] == "attachments" { return "item:\(parts[1])" }
        if parts.count == 2, parts[0] == "features", parts[1].hasSuffix(".json") { return "feature:\(parts[1].dropLast(5))" }
        if [markerFileName, "LIESMICH.md", ".gitattributes"].contains(path) { return nil }
        return "datei:\(path)"
    }

    /// The units of `paths` (see `unitKey`); without other files only items and features.
    static func unitKeys(_ paths: [String], otherFiles: Bool) -> Set<String> {
        Set(paths.compactMap(unitKey).filter { otherFiles || !$0.hasPrefix("datei:") })
    }

    /// What waits in the copy to be uploaded: open changes and commits the server doesn't have – without network.
    static func pendingUnits(in copy: URL) -> Set<String> {
        guard FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path) else { return [] }
        var paths: [String] = []
        let status = git(["status", "--porcelain", "-z", "--untracked-files=all", "--no-renames"], in: copy)
        for record in status.stdout.split(separator: "\0") where record.count > 3 {
            paths.append(String(record.dropFirst(3)))
        }
        let branch = git(["symbolic-ref", "--short", "-q", "HEAD"], in: copy).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if !branch.isEmpty, revParse("refs/remotes/origin/\(branch)", in: copy) != nil {
            let diff = git(["diff", "--name-only", "-z", "--no-renames", "refs/remotes/origin/\(branch)", "HEAD"], in: copy)
            paths += diff.stdout.split(separator: "\0").map(String.init)
        } else {
            paths += git(["ls-files", "-z"], in: copy).stdout.split(separator: "\0").map(String.init)
        }
        return unitKeys(paths, otherFiles: true)
    }

    /// How many changes (items, features, other files) wait in the copy to be uploaded. Without network.
    public static func pendingCount(in copy: URL) -> Int {
        pendingUnits(in: copy).count
    }

    /// The ids of the items whose changes wait in the copy. Without network.
    public static func pendingItemIDs(in copy: URL) -> [String] {
        pendingUnits(in: copy).filter { $0.hasPrefix("item:") }.map { String($0.dropFirst(5)) }.sorted()
    }

    // MARK: Step 4: merge per file, safe against a crash

    /// Merges `ours` and `theirs` per file into one commit `M` whose only parent is `theirs` and moves the copy's
    /// branch to it. The branch stays on `ours` until `M` is complete; the move is noted in `.git/relaybox-merge`.
    /// Items new only here whose number the server gave to another item get the next free one (`renumber`, RF-20).
    /// Returns the paths the server's side changed and the items renumbered here.
    static func merge(ours: String, theirs: String, in copy: URL,
                      machine: String) throws -> (commit: String, theirsChanged: [String], renumbered: [(from: String, to: String)]) {
        let gitDir = copy.appendingPathComponent(".git")
        let baseCommit = git(["merge-base", ours, theirs], in: copy)
        let baseOID = baseCommit.ok ? baseCommit.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        let base = baseOID.isEmpty ? [:] : lsTree(baseOID, in: copy)
        let mine = lsTree(ours, in: copy)
        let server = lsTree(theirs, in: copy)
        guard !server.isEmpty, !mine.isEmpty else { throw MergeError("Stand nicht lesbar") }

        // (a) the result in memory
        var plan = MergePlan(result: server, machine: safeFileNamePart(machine))
        for path in Set(base.keys).union(mine.keys).union(server.keys).sorted() {
            let b = base[path], l = mine[path], r = server[path]
            if l == b { continue }                       // only the server changed it (or nobody): theirs
            if r == b { plan.result[path] = l; continue } // only we changed it: ours (nil = removed)
            if l == r { continue }
            guard let l else { continue }                // removed here, changed there: the changed one stays
            guard let r else { plan.result[path] = l; continue }
            plan.mergeBoth(path: path, base: b, ours: l, theirs: r, in: copy)
        }
        plan.renumberNewItems(base: base, mine: mine, server: server, in: copy)
        plan.renumberNewFeatures(base: base, mine: mine, server: server, in: copy)
        plan.addRenamedAttachments(in: copy)

        // (b) objects for the new files
        let scratch = gitDir.appendingPathComponent("relaybox-merge-objects")
        let indexFile = gitDir.appendingPathComponent("relaybox-merge-index")
        defer {
            try? FileManager.default.removeItem(at: scratch)
            try? FileManager.default.removeItem(at: indexFile)
        }
        try? FileManager.default.removeItem(at: scratch)
        try? FileManager.default.removeItem(at: indexFile)
        if !plan.newData.isEmpty {
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            let paths = plan.newData.keys.sorted()
            var files: [String] = []
            for (i, path) in paths.enumerated() {
                let file = scratch.appendingPathComponent("\(i)")
                try plan.newData[path]!.write(to: file)
                files.append(file.path)
            }
            let hashed = git(["hash-object", "-w", "--no-filters", "--"] + files, in: copy)
            let oids = hashed.stdout.split(whereSeparator: \.isNewline).map(String.init)
            guard hashed.ok, oids.count == paths.count else { throw MergeError(GitSync.errorReason(hashed.stderr)) }
            for (path, oid) in zip(paths, oids) {
                plan.result[path] = TreeEntry(mode: plan.result[path]?.mode ?? "100644", oid: oid)
            }
        }

        // (c) the tree, in an index of its own
        let env = ["GIT_INDEX_FILE": indexFile.path]
        let read = git(["read-tree", theirs], in: copy, environment: env)
        guard read.ok else { throw MergeError(GitSync.errorReason(read.stderr)) }
        let added = plan.result.keys.sorted().filter { plan.result[$0] != server[$0] }
        let removed = server.keys.sorted().filter { plan.result[$0] == nil }
        for chunk in stride(from: 0, to: added.count, by: 200).map({ Array(added[$0..<min($0 + 200, added.count)]) }) {
            var args = ["update-index", "--add"]
            for path in chunk {
                let entry = plan.result[path]!
                args += ["--cacheinfo", "\(entry.mode),\(entry.oid),\(path)"]
            }
            let update = git(args, in: copy, environment: env)
            guard update.ok else { throw MergeError(GitSync.errorReason(update.stderr)) }
        }
        if !removed.isEmpty {
            let update = git(["update-index", "--force-remove", "--"] + removed, in: copy, environment: env)
            guard update.ok else { throw MergeError(GitSync.errorReason(update.stderr)) }
        }
        let tree = git(["write-tree"], in: copy, environment: env)
        guard tree.ok else { throw MergeError(GitSync.errorReason(tree.stderr)) }

        // (d) the commit with one parent: the server's
        let message = commitMessage(describe(from: server, to: plan.result, in: copy))
        let commit = git(identityArguments(in: copy) + ["commit-tree", tree.stdout.trimmingCharacters(in: .whitespacesAndNewlines),
                                                         "-p", theirs, "-m", message], in: copy)
        let merged = commit.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard commit.ok, !merged.isEmpty else { throw MergeError(GitSync.errorReason(commit.stderr)) }

        // (e) only now move the branch (noted, so a crash in it is repaired by the next run)
        let note = mergeNoteFile(in: copy)
        try PoolFile.writeAtomically(Data("\(ours)\n\(merged)\n".utf8), to: note)
        try afterMergeCommitHook?()
        let reset = git(["reset", "--quiet", "--hard", merged], in: copy)
        guard reset.ok else { throw MergeError(GitSync.errorReason(reset.stderr)) }
        try? FileManager.default.removeItem(at: note)
        return (merged, changedPaths(base, server), plan.renumbered)
    }

    struct MergeError: LocalizedError {
        let reason: String
        init(_ reason: String) { self.reason = reason }
        var errorDescription: String? { reason }
    }

    /// `.git/relaybox-merge`: two lines, the commit the branch stood on and the merged one it is being moved to.
    static func mergeNoteFile(in copy: URL) -> URL {
        copy.appendingPathComponent(".git/relaybox-merge")
    }

    /// A move of the branch to a merged commit that broke off (`.git/relaybox-merge` is still there): every file the
    /// move would change and that still has the content of where it came from is set to where it went (the branch
    /// moved already) – or the other way round (the branch didn't move yet; the next merge does it again). A file
    /// with a third content was changed afterwards and stays as it is.
    /// How old a `.git/index.lock` must be before carrying takes it for left over.
    static let staleIndexLockAge: TimeInterval = 30

    /// Removes a `.git/index.lock` left over by a git that was stopped (time limit, a crash) – it would keep every
    /// further step from working, and nothing offers to repair it. Called under the copy's lock: every git that writes
    /// in the copy runs under it, and the ones that only read take no lock (`GIT_OPTIONAL_LOCKS=0`); only a file older
    /// than `staleIndexLockAge` goes, in case an older version still reads without that.
    static func removeStaleIndexLock(in copy: URL, now: Date = Date()) {
        let lock = copy.appendingPathComponent(".git/index.lock")
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: lock.path),
              let changed = attributes[.modificationDate] as? Date,
              now.timeIntervalSince(changed) > staleIndexLockAge else { return }
        try? FileManager.default.removeItem(at: lock)
    }

    static func repairInterruptedMerge(in copy: URL) {
        let note = mergeNoteFile(in: copy)
        guard let text = try? String(contentsOf: note, encoding: .utf8) else { return }
        defer { try? FileManager.default.removeItem(at: note) }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.count >= 2, let head = revParse("HEAD", in: copy) else { return }
        let from: String, to: String
        if head == lines[1] {
            (from, to) = (lines[0], lines[1])
        } else if head == lines[0] {
            (from, to) = (lines[1], lines[0])
        } else {
            return
        }
        let old = lsTree(from, in: copy), new = lsTree(to, in: copy)
        for path in changedPaths(old, new) {
            let file = copy.appendingPathComponent(path)
            let now: String?
            if FileManager.default.fileExists(atPath: file.path) {
                let r = git(["hash-object", "--no-filters", "--", path], in: copy)
                now = r.ok ? r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            } else {
                now = nil
            }
            guard now == old[path]?.oid else { continue }
            if new[path] != nil {
                _ = git(["checkout", to, "--", path], in: copy)
            } else {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    /// A machine name as part of a file name (no folder separators).
    static func safeFileNamePart(_ text: String) -> String {
        let cleaned = String(text.map { "/\\:".contains($0) ? "-" : $0 })
        return cleaned.isEmpty ? "rechner" : cleaned
    }

    /// The merged result of step 4 while it is being formed.
    struct MergePlan {
        /// Every file of the result: starts as the server's tree.
        var result: [String: TreeEntry]
        var machine: String
        /// Contents of files the merge made itself (hashed into objects later).
        var newData: [String: Data] = [:]
        /// Attachments of ours renamed next to the server's file of the same name: to add to their item.
        var renamedAttachments: [(itemID: String, name: String)] = []
        /// Items of ours that got a new number (RF-20).
        var renumbered: [(from: String, to: String)] = []

        init(result: [String: TreeEntry], machine: String) {
            self.result = result
            self.machine = machine
        }

        /// Both sides changed the file, differently.
        mutating func mergeBoth(path: String, base: TreeEntry?, ours: TreeEntry, theirs: TreeEntry, in copy: URL) {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, parts[0] == "tasks", parts[1].hasSuffix(".json"), !parts[1].contains(".konflikt-") {
                mergeItem(path: path, id: String(parts[1].dropLast(5)), ours: ours, theirs: theirs, in: copy)
            } else if parts.count == 2, parts[0] == "features", parts[1].hasSuffix(".json") {
                pickFeature(path: path, ours: ours, theirs: theirs, in: copy)
            } else if parts.count == 3, parts[0] == "attachments" {
                renameAttachment(itemID: parts[1], name: parts[2], ours: ours)
            } else if path == "dienst.json" {
                mergeServiceSettings(path: path, base: base, ours: ours, theirs: theirs, in: copy)
            }
            // dienst-laeufe/*, doku.json, the branch's own files and everything unknown: the server's
        }

        /// `TaskPool.mergeAll` of both versions, the number always the server's; keys this version doesn't know stay
        /// from the newer file. One unreadable: the readable one. Both: the server's, ours as
        /// `tasks/<id>.konflikt-<Rechner>.json` next to it.
        mutating func mergeItem(path: String, id: String, ours: TreeEntry, theirs: TreeEntry, in copy: URL) {
            let oursData = SharedBacklog.blobData(ours.oid, in: copy)
            let theirsData = SharedBacklog.blobData(theirs.oid, in: copy)
            let mine = oursData.flatMap { TaskPool.decodeItem($0, fileDate: nil) }
            let server = theirsData.flatMap { TaskPool.decodeItem($0, fileDate: nil) }
            switch (mine, server) {
            case let (mine?, server?):
                var merged = TaskPool.mergeAll([mine, server])
                merged.number = server.number
                guard let fresh = try? TaskPool.encoder.encode(merged) else { return }
                let newerIsMine = TaskPool.isNewer(mine, than: server)
                let newer = (newerIsMine ? oursData : theirsData).flatMap(SharedBacklog.jsonObject)
                let older = (newerIsMine ? theirsData : oursData).flatMap(SharedBacklog.jsonObject)
                newData[path] = SharedBacklog.overlaid(fresh, newer: newer, older: older, known: WorkItem.codingKeyNames,
                                                       nested: ["notes": ItemNote.codingKeyNames,
                                                                "criteria": Criterion.codingKeyNames])
            case (_?, nil):
                result[path] = ours
            case (nil, _?):
                break
            case (nil, nil):
                var name = "tasks/\(id).konflikt-\(machine).json"
                var n = 2
                while result[name] != nil { name = "tasks/\(id).konflikt-\(machine)-\(n).json"; n += 1 }
                result[name] = ours
            }
        }

        /// The newer `updated` wins; without a date on either side the server's. One unreadable: the readable one.
        mutating func pickFeature(path: String, ours: TreeEntry, theirs: TreeEntry, in copy: URL) {
            let mine = SharedBacklog.blobData(ours.oid, in: copy).flatMap { try? TaskPool.decoder.decode(Feature.self, from: $0) }
            let server = SharedBacklog.blobData(theirs.oid, in: copy).flatMap { try? TaskPool.decoder.decode(Feature.self, from: $0) }
            switch (mine, server) {
            case let (mine?, server?):
                if let a = mine.updated, let b = server.updated, a > b { result[path] = ours }
            case (_?, nil):
                result[path] = ours
            default:
                break
            }
        }

        /// The server's file keeps the name; ours becomes `<Name>-<Rechner>.<Endung>` and is added to its item.
        mutating func renameAttachment(itemID: String, name: String, ours: TreeEntry) {
            let dot = name.lastIndex(of: ".").flatMap { $0 == name.startIndex ? nil : $0 }
            let stem = dot.map { String(name[..<$0]) } ?? name
            let ext = dot.map { String(name[$0...]) } ?? ""
            var candidate = "\(stem)-\(machine)\(ext)"
            var n = 2
            while result["attachments/\(itemID)/\(candidate)"] != nil {
                candidate = "\(stem)-\(machine)-\(n)\(ext)"
                n += 1
            }
            result["attachments/\(itemID)/\(candidate)"] = ours
            renamedAttachments.append((itemID, candidate))
        }

        /// RF-20: the items added here since the common state (`base`) that the server doesn't have keep their number
        /// unless an item on the server carries it already – then `SharedBacklog.renumber` gives them the next free
        /// one. The server's items are read from the copy's files where they are the same as ours (the copy is clean
        /// and on `ours` here), else from git.
        mutating func renumberNewItems(base: [String: TreeEntry], mine: [String: TreeEntry], server: [String: TreeEntry],
                                       in copy: URL) {
            let newPaths = mine.keys.filter { SharedBacklog.isItemFile($0) && base[$0] == nil && server[$0] == nil }.sorted()
            guard !newPaths.isEmpty else { return }
            func data(_ path: String, _ entry: TreeEntry) -> Data? {
                if let made = newData[path] { return made }
                if mine[path] == entry, let onDisk = try? Data(contentsOf: copy.appendingPathComponent(path)) { return onDisk }
                return SharedBacklog.blobData(entry.oid, in: copy)
            }
            let theirs = server.keys.filter(SharedBacklog.isItemFile).sorted().compactMap { path in
                data(path, server[path]!).flatMap { TaskPool.decodeItem($0, fileDate: nil) }
            }
            var raw: [String: Data] = [:]
            var ours: [(path: String, item: WorkItem)] = []
            for path in newPaths {
                guard let entry = result[path], let bytes = data(path, entry),
                      let item = TaskPool.decodeItem(bytes, fileDate: nil) else { continue }
                raw[path] = bytes
                ours.append((path, item))
            }
            let (items, changes) = SharedBacklog.renumber(localNew: ours.map(\.item), server: theirs, machine: machine)
            guard !changes.isEmpty else { return }
            for (index, item) in items.enumerated() where item.number != ours[index].item.number {
                let path = ours[index].path
                guard let fresh = try? TaskPool.encoder.encode(item) else { continue }
                newData[path] = SharedBacklog.overlaid(fresh, newer: raw[path].flatMap(SharedBacklog.jsonObject), older: nil,
                                                       known: WorkItem.codingKeyNames,
                                                       nested: ["notes": ItemNote.codingKeyNames,
                                                                "criteria": Criterion.codingKeyNames])
            }
            renumbered += changes
        }

        /// The same for features (`SharedBacklog.renumberFeatures`): a feature added here that the server doesn't have
        /// keeps its number unless a feature on the server carries it already.
        mutating func renumberNewFeatures(base: [String: TreeEntry], mine: [String: TreeEntry], server: [String: TreeEntry],
                                          in copy: URL) {
            let newPaths = mine.keys.filter { SharedBacklog.isFeatureFile($0) && base[$0] == nil && server[$0] == nil }.sorted()
            guard !newPaths.isEmpty else { return }
            func data(_ path: String, _ entry: TreeEntry) -> Data? {
                if let made = newData[path] { return made }
                if mine[path] == entry, let onDisk = try? Data(contentsOf: copy.appendingPathComponent(path)) { return onDisk }
                return SharedBacklog.blobData(entry.oid, in: copy)
            }
            func decode(_ bytes: Data) -> Feature? { try? TaskPool.decoder.decode(Feature.self, from: bytes) }
            let theirs = server.keys.filter(SharedBacklog.isFeatureFile).sorted().compactMap { path in
                data(path, server[path]!).flatMap(decode)
            }
            var raw: [String: Data] = [:]
            var ours: [(path: String, feature: Feature)] = []
            for path in newPaths {
                guard let entry = result[path], let bytes = data(path, entry), let feature = decode(bytes) else { continue }
                raw[path] = bytes
                ours.append((path, feature))
            }
            let (features, changes) = SharedBacklog.renumberFeatures(localNew: ours.map(\.feature), server: theirs)
            guard !changes.isEmpty else { return }
            for (index, feature) in features.enumerated() where feature.number != ours[index].feature.number {
                let path = ours[index].path
                guard let fresh = try? TaskPool.encoder.encode(feature) else { continue }
                newData[path] = SharedBacklog.overlaid(fresh, newer: raw[path].flatMap(SharedBacklog.jsonObject), older: nil,
                                                       known: Feature.codingKeyNames, nested: [:])
            }
            renumbered += changes
        }

        /// Adds the renamed attachments to their items (in the merged or the server's file).
        mutating func addRenamedAttachments(in copy: URL) {
            for itemID in Set(renamedAttachments.map(\.itemID)).sorted() {
                let path = "tasks/\(itemID).json"
                guard let data = newData[path] ?? result[path].flatMap({ SharedBacklog.blobData($0.oid, in: copy) }),
                      var item = TaskPool.decodeItem(data, fileDate: nil) else { continue }
                for added in renamedAttachments where added.itemID == itemID && !item.attachments.contains(added.name) {
                    item.attachments.append(added.name)
                }
                guard let fresh = try? TaskPool.encoder.encode(item) else { continue }
                newData[path] = SharedBacklog.overlaid(fresh, newer: SharedBacklog.jsonObject(data), older: nil,
                                                       known: WorkItem.codingKeyNames,
                                                       nested: ["notes": ItemNote.codingKeyNames,
                                                                "criteria": Criterion.codingKeyNames])
            }
        }

        /// `dienst.json` (Stapel D): per service the entry of the side that changed it – when both did, the one with
        /// the newer `am`; every other key the server's. One side unreadable: the readable one.
        mutating func mergeServiceSettings(path: String, base: TreeEntry?, ours: TreeEntry, theirs: TreeEntry, in copy: URL) {
            let mine = SharedBacklog.blobData(ours.oid, in: copy).flatMap(SharedBacklog.jsonObject)
            let server = SharedBacklog.blobData(theirs.oid, in: copy).flatMap(SharedBacklog.jsonObject)
            guard let server else {
                if mine != nil { result[path] = ours }
                return
            }
            guard let mine else { return }
            let before = base.flatMap { SharedBacklog.blobData($0.oid, in: copy) }.flatMap(SharedBacklog.jsonObject)
            let mineServices = mine["dienste"] as? [String: Any] ?? [:]
            let serverServices = server["dienste"] as? [String: Any] ?? [:]
            let baseServices = before?["dienste"] as? [String: Any] ?? [:]
            var services: [String: Any] = [:]
            for key in Set(mineServices.keys).union(serverServices.keys) {
                let m = mineServices[key], s = serverServices[key], b = baseServices[key]
                let chosen: Any?
                if SharedBacklog.sameJSON(m, b) {
                    chosen = s
                } else if SharedBacklog.sameJSON(s, b) {
                    chosen = m
                } else if m == nil || s == nil {
                    chosen = m ?? s
                } else {
                    chosen = SharedBacklog.serviceDate(m) > SharedBacklog.serviceDate(s) ? m : s
                }
                if let chosen { services[key] = chosen }
            }
            var out = server
            if !services.isEmpty || server["dienste"] != nil { out["dienste"] = services }
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                newData[path] = data
            }
        }
    }

    /// `tasks/<id>.json` – the file of an item (not a conflict file next to it).
    static func isFeatureFile(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == "features" && parts[1].hasSuffix(".json") && !parts[1].contains(".konflikt-")
    }

    static func isItemFile(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[0] == "tasks" && parts[1].hasSuffix(".json") && !parts[1].contains(".konflikt-")
    }

    static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Two JSON values (or both missing) are the same.
    static func sameJSON(_ a: Any?, _ b: Any?) -> Bool {
        switch (a, b) {
        case (nil, nil): return true
        case let (a?, b?):
            let wrap: (Any) -> Data? = { try? JSONSerialization.data(withJSONObject: ["v": $0], options: [.sortedKeys]) }
            return wrap(a) == wrap(b)
        default: return false
        }
    }

    /// The `am` of an entry of `dienst.json` – the distant past when it can't be read.
    static func serviceDate(_ entry: Any?) -> Date {
        guard let text = (entry as? [String: Any])?["am"] as? String else { return .distantPast }
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return plain.date(from: text) ?? fractional.date(from: text) ?? .distantPast
    }

    /// `fresh` (this version's encoding of a merged item) laid over the raw JSON of the newer file: keys this version
    /// doesn't know stay; in the lists `nested` an entry keeps its unknown keys from whichever file had it (the newer
    /// first). Without anything unknown the bytes are exactly `fresh`.
    static func overlaid(_ fresh: Data, newer: [String: Any]?, older: [String: Any]?, known: [String],
                         nested: [String: [String]]) -> Data {
        guard var old = newer ?? older, let new = jsonObject(fresh) else { return fresh }
        if let newer, let older {
            for key in nested.keys {
                let first = newer[key] as? [Any] ?? []
                let ids = Set(first.compactMap { ($0 as? [String: Any])?["id"] as? String })
                let more = (older[key] as? [Any] ?? []).filter {
                    guard let id = ($0 as? [String: Any])?["id"] as? String else { return false }
                    return !ids.contains(id)
                }
                if !first.isEmpty || !more.isEmpty { old[key] = first + more }
            }
        }
        let merged = TaskPool.overlay(new, on: old, known: known, nested: nested)
        let canonical: ([String: Any]) -> Data? = { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        if let a = canonical(merged), let b = canonical(new), a == b { return fresh }
        return (try? JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys])) ?? fresh
    }
}
#endif

// MARK: - Switching a project's backlog: pool ⇄ repository (RF-22)

/// What moving a project's backlog into the repository would do (`SharedBacklog.adoptPlan`) – the numbers for the
/// question before it (RF-23a, RF-26).
public struct AdoptPlan: Sendable, Equatable {
    public var project: String
    /// The address of the repository (`remote.origin.url` of the project folder, else the address in the pool).
    public var remote: String
    public var branch: String
    /// What lies privately in the pool now.
    public var items: Int
    public var features: Int
    public var attachments: Int
    /// The backlog branch is on the server already – then its copy is fetched while planning.
    public var branchExists: Bool
    /// What the shared backlog holds already (only with `branchExists`).
    public var serverItems: Int
    public var serverFeatures: Int
    /// Where the copy lies (`SharedBacklog.copyDir`).
    public var copy: URL
    /// Planning fetched the copy itself: `discard` removes it again when the answer is „no“.
    public var madeCopy: Bool
    /// Attachments too large for the shared backlog (`SharedBacklog.maxAttachmentBytes`) as „skizze.png (V-3)“ – they
    /// stay in the backup folder in the pool, their item gets a note. Not counted in `attachments`.
    public var tooLarge: [String]

    /// There is something of this person's own in the pool (items or features).
    public var hasOwnItems: Bool { items > 0 || features > 0 }

    public init(project: String, remote: String, branch: String = BacklogSetting.defaultBranch, items: Int = 0,
                features: Int = 0, attachments: Int = 0, branchExists: Bool = false, serverItems: Int = 0,
                serverFeatures: Int = 0, copy: URL, madeCopy: Bool = false, tooLarge: [String] = []) {
        self.project = project
        self.remote = remote
        self.branch = branch
        self.items = items
        self.features = features
        self.attachments = attachments
        self.branchExists = branchExists
        self.serverItems = serverItems
        self.serverFeatures = serverFeatures
        self.copy = copy
        self.madeCopy = madeCopy
        self.tooLarge = tooLarge
    }
}

/// A result that keeps a switch from going on (planning, leaving …) – its sentences are those of `BacklogSyncResult`.
public struct BacklogFailure: Error, Sendable {
    public var result: BacklogSyncResult
    public init(_ result: BacklogSyncResult) { self.result = result }
}

#if !os(iOS)
extension SharedBacklog {
    /// Takes a folder to the trash (tests: somewhere else).
    public typealias Trasher = @Sendable (URL) -> Trash.Outcome

    /// The address of the project's repository: `remote.origin.url` of the project folder, else the address in the
    /// pool (empty: none).
    public static func address(projectFolder: URL?, entry: ProjectEntry?) -> String {
        if let projectFolder, FileManager.default.fileExists(atPath: projectFolder.path) {
            let origin = originURL(of: projectFolder)
            if !origin.isEmpty { return origin }
        }
        return entry?.remote ?? ""
    }

    /// What `<Projekt>.herkunft` names for a copy fetched from `address`: the address in the pool when the project has
    /// one – that is what `TaskPool.place` compares it with, and the project folder's `origin` may name the same
    /// repository in another form (`ssh://host:22/…`, an SSH alias, a moved repository) – else `address`.
    public static func herkunft(entry: ProjectEntry?, address: String) -> String {
        if let remote = entry?.remote, !remote.isEmpty { return remote }
        return address
    }

    /// „1 Vorhaben“ / „12 Vorhaben“ – the word is the same; for symmetry with `changes`.
    static func itemsText(_ n: Int) -> String { "\(n) Vorhaben" }

    /// How many items and features a copy holds.
    static func counts(in copy: URL) -> (items: Int, features: Int) {
        func count(_ folder: String) -> Int {
            ((try? FileManager.default.contentsOfDirectory(atPath: copy.appendingPathComponent(folder).path)) ?? [])
                .filter { $0.hasSuffix(".json") && !$0.contains(".konflikt-") }.count
        }
        return (count("tasks"), count("features"))
    }

    /// The setting of `project`, or the result saying why it can't be read.
    static func setting(of project: String, pool: TaskPool) -> Result<BacklogSetting, BacklogFailure> {
        do {
            return .success(try pool.backlogSetting(of: project))
        } catch {
            return .failure(BacklogFailure(result(.settingUnreadable, project: project)))
        }
    }

    // MARK: Into the repository

    /// Counts what lies privately in the pool for `project` and asks the server whether its backlog branch exists
    /// (`exists`, time limit `networkTimeout`). When it does, the copy is fetched right away (`connect`; a copy of
    /// the same repository already here is brought up to date instead) and what the shared backlog holds is counted.
    /// Changes neither the pool nor the setting. Fails when the project is shared already, has no address, a file of
    /// it can't be read (nothing may stay behind unnoticed) or the server can't be asked.
    public static func adoptPlan(project: String, pool: TaskPool, projectFolder: URL? = nil,
                                 branch: String = BacklogSetting.defaultBranch) -> Result<AdoptPlan, BacklogFailure> {
        guard BacklogSetting.isValidBranch(branch) else {
            return .failure(BacklogFailure(otherResult("\(project): „\(branch)“ kann kein Zweig sein.", short: "Ungültiger Zweig")))
        }
        switch setting(of: project, pool: pool) {
        case .failure(let failure): return .failure(failure)
        case .success(let current) where current.isShared:
            return .failure(BacklogFailure(otherResult("„\(project)“ führt sein Backlog schon gemeinsam im Projekt-Repo.",
                                                       short: "Backlog ist schon gemeinsam")))
        case .success: break
        }
        let own: PrivateBacklog
        do {
            own = try pool.readPrivateBacklog(project: project)
        } catch {
            return .failure(BacklogFailure(unreadablePool(project, error)))
        }
        let entry = pool.loadProjects().first { $0.name == project }
        let remote = address(projectFolder: projectFolder, entry: entry)
        guard !remote.isEmpty else {
            return .failure(BacklogFailure(otherResult(
                "„\(project)“ hat keine Adresse eines Git-Servers – ein gemeinsames Backlog liegt im Projekt-Repo und braucht eine.",
                short: "Projekt ohne Git-Server")))
        }
        let copy = copyDir(project: project, stateDir: pool.stateDir)
        let split = splitTooLarge(own)
        var plan = AdoptPlan(project: project, remote: remote, branch: branch, items: own.items.count,
                             features: own.features.count, attachments: split.fitting.attachments.count, branchExists: false,
                             serverItems: 0, serverFeatures: 0, copy: copy, madeCopy: false,
                             tooLarge: split.tooLarge.map { file in
                                 let tag = own.items.first { $0.id == file.itemID }?.tag
                                 return tag.map { "\(file.filename) (\($0))" } ?? file.filename
                             })
        switch exists(remote: remote, branch: branch, configFrom: projectFolder, project: project) {
        case .unknown(let r): return .failure(BacklogFailure(r))
        case .absent: return .success(plan)
        case .present: plan.branchExists = true
        }
        if FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path) {
            // a copy from an earlier try: only when it belongs to this repository, brought up to date
            let origin = originURL(of: copy)
            guard normalizedRemote(origin) == normalizedRemote(remote) else {
                return .failure(BacklogFailure(result(.foreignCopy, project: project, branch: branch,
                                                      address: normalizedRemote(origin))))
            }
            let fresh = carry(project: project, copy: copy, branch: branch, machine: pool.machineName)
            guard fresh.ok else { return .failure(BacklogFailure(fresh)) }
            try? writeOrigin(herkunft(entry: entry, address: remote), copy: copy)
        } else {
            if isNonEmptyFolder(copy) { removeHalfCopy(copy) }  // a folder without git is no copy (a crash while fetching)
            let fetched = connect(remote: remote, branch: branch, into: copy, configFrom: projectFolder, project: project,
                                  origin: herkunft(entry: entry, address: remote))
            guard fetched.ok else { return .failure(BacklogFailure(fetched)) }
            plan.madeCopy = true
        }
        (plan.serverItems, plan.serverFeatures) = counts(in: copy)
        return .success(plan)
    }

    /// The answer to the question was „no“: removes a copy that `adoptPlan` fetched itself (nothing else changed).
    public static func discard(_ plan: AdoptPlan) {
        if plan.madeCopy { removeHalfCopy(plan.copy) }
    }

    /// Moves the backlog of `project` into the repository as `plan` says:
    /// - **no branch yet:** `create` with every item, feature and attachment of the pool (numbers stay); only after
    ///   the upload succeeded the setting becomes „gemeinsam“ and the pool files move to the backup folder
    ///   (`projects/<Projekt>/privat-<JJJJ-MM-TT>`, never read). Fails the upload, pool and setting stay as they were
    ///   and no copy is left.
    /// - **branch there, nothing of one's own:** the copy fetched while planning, setting „gemeinsam“.
    /// - **branch there, own items:** `addOwn` puts them into the shared backlog (numbers the server gave to others
    ///   change, `renumber`) and carries them – only when that succeeded the setting changes and the pool files move
    ///   to the backup folder; otherwise everything stays as it was. Without `addOwn` they move to the backup folder
    ///   and the setting changes (`backupFolder` says where they lie).
    public static func adopt(plan: AdoptPlan, pool: TaskPool, addOwn: Bool = true, projectFolder: URL? = nil,
                             date: Date = Date()) -> BacklogSyncResult {
        let p = plan.project
        if case .failure(let failure) = setting(of: p, pool: pool) { return failure.result }
        let own: PrivateBacklog
        do {
            // too large attachments stay behind in the backup folder; their items say so in a note
            // attachments with a name Windows can't create (from before names were checked) get one it can
            own = portableAttachmentNames(
                splitTooLarge(try pool.readPrivateBacklog(project: p), project: p, machine: pool.machineName, date: date).fitting,
                machine: pool.machineName, date: date)
        } catch {
            return unreadablePool(p, error)
        }
        let shared = BacklogSetting(isShared: true, branch: plan.branch)
        let origin = herkunft(entry: pool.loadProjects().first { $0.name == p }, address: plan.remote)
        if !plan.branchExists {
            var made = create(remote: plan.remote, branch: plan.branch, into: plan.copy, items: own.items,
                              features: own.features, attachments: own.attachments, itemData: own.itemData,
                              featureData: own.featureData, configFrom: projectFolder, project: p, origin: origin)
            guard made.ok else { return made }
            if let failed = switchSetting(shared, project: p, pool: pool) { return failed }
            made.message = "\(p): Backlog liegt jetzt im Projekt-Repo (\(itemsText(own.items.count)) übertragen)."
            made.appMessage = "Das Backlog von „\(p)“ liegt jetzt im Projekt-Repo (\(itemsText(own.items.count)) übertragen)."
            made.shortMessage = "Backlog liegt jetzt im Projekt-Repo"
            return movedToBackup(made, project: p, pool: pool, date: date)
        }
        if !FileManager.default.fileExists(atPath: plan.copy.appendingPathComponent(".git").path) {
            let fetched = connect(remote: plan.remote, branch: plan.branch, into: plan.copy, configFrom: projectFolder,
                                  project: p, origin: origin)
            guard fetched.ok else { return fetched }
        }
        let server = counts(in: plan.copy)
        guard !own.isEmpty, addOwn else {
            if let failed = switchSetting(shared, project: p, pool: pool) { return failed }
            var done = result(.none, project: p, branch: plan.branch, received: server.items + server.features)
            done.message = "\(p): gemeinsames Backlog verbunden (\(itemsText(server.items)))."
            done.appMessage = "Gemeinsames Backlog von „\(p)“ verbunden (\(itemsText(server.items)))."
            done.shortMessage = "Gemeinsames Backlog verbunden"
            return movedToBackup(done, project: p, pool: pool, date: date)
        }
        // own items into the shared backlog: written into the copy under its lock, then carried; a failure on the way
        // puts the copy back where it was
        let before = revParse("HEAD", in: plan.copy)
        var renumbered: [(from: String, to: String)] = []
        var carried: BacklogSyncResult
        do {
            carried = try withLock(copy: plan.copy) {
                renumbered = try addToCopy(own, copy: plan.copy, machine: pool.machineName)
                return carryLocked(project: p, copy: plan.copy, branch: plan.branch, machine: pool.machineName)
            }
        } catch TaskPool.PoolError.sharedBacklogBusy {
            return result(.busy, project: p, branch: plan.branch)
        } catch {
            putBack(plan, to: before)
            return otherResult("\(p): Die eigenen Vorhaben ließen sich nicht ins gemeinsame Backlog legen "
                               + "(\(error.localizedDescription)) – es wurde nichts umgestellt.",
                               app: "Die eigenen Vorhaben ließen sich nicht ins gemeinsame Backlog legen – es wurde nichts umgestellt.",
                               short: "Eigene Vorhaben nicht dazugelegt", reason: error.localizedDescription)
        }
        guard carried.ok else {
            putBack(plan, to: before)
            carried.message += " Es wurde nichts umgestellt – deine Vorhaben liegen weiter privat im Pool."
            carried.appMessage += " Es wurde nichts umgestellt."
            carried.renumbered = []
            return carried
        }
        if let failed = switchSetting(shared, project: p, pool: pool) { return failed }
        carried.renumbered = joinRenumbered(renumbered, carried.renumbered)
        carried.message = "\(p): gemeinsames Backlog verbunden – \(itemsText(own.items.count)) dazugelegt."
        carried.appMessage = "Gemeinsames Backlog von „\(p)“ verbunden – \(itemsText(own.items.count)) dazugelegt."
        carried.shortMessage = "Gemeinsames Backlog verbunden"
        return movedToBackup(carried, project: p, pool: pool, date: date)
    }

    /// Splits what lies privately in the pool into what may go into a shared backlog and the attachments too large for
    /// it (`maxAttachmentBytes`). With `project`, each item with a too large attachment loses it from its list and gets
    /// a note saying where it stays (the backup folder of `date`); unknown keys of the item's file stay.
    static func splitTooLarge(_ own: PrivateBacklog, project: String? = nil, machine: String = "",
                              date: Date = Date()) -> (fitting: PrivateBacklog, tooLarge: [BacklogAttachment]) {
        let tooLarge = own.attachments.filter { $0.data.count > maxAttachmentBytes }
        guard !tooLarge.isEmpty else { return (own, []) }
        var fitting = own
        fitting.attachments = own.attachments.filter { $0.data.count <= maxAttachmentBytes }
        guard let project else { return (fitting, tooLarge) }
        let backup = "projects/\(project)/\(TaskPool.privateBackupName(date: date))"
        let nested = ["notes": ItemNote.codingKeyNames, "criteria": Criterion.codingKeyNames]
        for index in fitting.items.indices {
            let mine = tooLarge.filter { $0.itemID == fitting.items[index].id }
            guard !mine.isEmpty else { continue }
            var item = fitting.items[index]
            for file in mine {
                item.attachments.removeAll { $0 == file.filename }
                item.notes.append(ItemNote(date: date, machine: machine,
                                           text: tooLargeNote(filename: file.filename, bytes: file.data.count, backup: backup)))
            }
            fitting.items[index] = item
            if let fresh = try? TaskPool.encoder.encode(item) {
                fitting.itemData[item.id] = overlaid(fresh, newer: fitting.itemData[item.id].flatMap(jsonObject), older: nil,
                                                     known: WorkItem.codingKeyNames, nested: nested)
            }
        }
        return (fitting, tooLarge)
    }

    /// Attachments of the private backlog whose name can't be created on every system (`Frage?.png`, `a:b.png`,
    /// `NUL.png` – allowed before names were checked, refused on the branch by `isBranchName`) are taken over under a
    /// name that can (`portableAttachmentName`); their item lists the new name and gets a note saying so. The files in
    /// the pool keep their names (they move to the backup folder as they are).
    static func portableAttachmentNames(_ own: PrivateBacklog, machine: String = "", date: Date = Date()) -> PrivateBacklog {
        guard own.attachments.contains(where: { !isBranchName($0.filename) }) else { return own }
        var out = own
        var renamed: [String: [(from: String, to: String)]] = [:]
        for index in out.attachments.indices where !isBranchName(out.attachments[index].filename) {
            let file = out.attachments[index]
            let taken = Set(out.attachments.filter { $0.itemID == file.itemID }.map { $0.filename.lowercased() })
                .union((out.items.first { $0.id == file.itemID }?.attachments ?? []).map { $0.lowercased() })
            let name = portableAttachmentName(file.filename, taken: taken)
            out.attachments[index].filename = name
            renamed[file.itemID, default: []].append((file.filename, name))
        }
        let nested = ["notes": ItemNote.codingKeyNames, "criteria": Criterion.codingKeyNames]
        for index in out.items.indices {
            guard let mine = renamed[out.items[index].id] else { continue }
            var item = out.items[index]
            for change in mine {
                if let at = item.attachments.firstIndex(of: change.from) {
                    item.attachments[at] = change.to
                } else if !item.attachments.contains(change.to) {
                    item.attachments.append(change.to)
                }
                item.notes.append(ItemNote(date: date, machine: machine,
                                           text: renamedAttachmentNote(from: change.from, to: change.to)))
            }
            out.items[index] = item
            if let fresh = try? TaskPool.encoder.encode(item) {
                out.itemData[item.id] = overlaid(fresh, newer: out.itemData[item.id].flatMap(jsonObject), older: nil,
                                                 known: WorkItem.codingKeyNames, nested: nested)
            }
        }
        return out
    }

    /// A name for an attachment that works on every system: each of `< > : " | ? * / \` and every control character
    /// becomes `_`, dots and spaces at the end go, a device name of Windows (`NUL.png`) gets a `_` in front; a name
    /// in `taken` (lower case – Windows doesn't tell `A.png` from `a.png`) gets `-2`, `-3` … before its ending.
    static func portableAttachmentName(_ name: String, taken: Set<String>) -> String {
        var base = String(String.UnicodeScalarView(name.unicodeScalars.map { scalar in
            scalar.value < 0x20 || scalar.value == 0x7F || "<>:\"|?*/\\".unicodeScalars.contains(scalar) ? "_" : scalar
        }))
        while let last = base.last, last == "." || last == " " { base.removeLast() }
        if base.isEmpty || base == "." || base == ".." { base = "Anhang" }
        if !isBranchName(base) { base = "_" + base }
        guard taken.contains(base.lowercased()) else { return base }
        let dot = base.lastIndex(of: ".").flatMap { $0 == base.startIndex ? nil : $0 }
        let stem = dot.map { String(base[..<$0]) } ?? base
        let ext = dot.map { String(base[$0...]) } ?? ""
        var n = 2
        while taken.contains("\(stem)-\(n)\(ext)".lowercased()) { n += 1 }
        return "\(stem)-\(n)\(ext)"
    }

    /// The note at an item whose attachment got another name when its backlog moved into the repository.
    static func renamedAttachmentNote(from old: String, to new: String) -> String {
        "Der Anhang „\(old)“ heißt im gemeinsamen Backlog „\(new)“ – den alten Namen kann Windows nicht anlegen."
    }

    /// The note at an item whose attachment stayed in the pool when its backlog moved into the repository.
    static func tooLargeNote(filename: String, bytes: Int, backup: String) -> String {
        "Der Anhang „\(filename)“ (\(sizeText(bytes))) ist zu groß für das gemeinsame Backlog (höchstens 2 MB) – "
            + "er blieb beim Umstellen im Pool unter \(backup)/attachments."
    }

    /// The sentence when the pool folder of a project couldn't be read completely.
    static func unreadablePool(_ project: String, _ error: Error) -> BacklogSyncResult {
        otherResult("\(project): Im Pool ist nicht alles lesbar (\(error.localizedDescription)) – es wurde nichts umgestellt.",
                    app: "Im Pool ist nicht alles lesbar – es wurde nichts umgestellt.",
                    short: "Pool nicht ganz lesbar – nichts umgestellt", reason: error.localizedDescription)
    }

    /// Sets the backlog setting; nil when done, else the result to give back.
    static func switchSetting(_ setting: BacklogSetting, project: String, pool: TaskPool) -> BacklogSyncResult? {
        do {
            try pool.setBacklogSetting(setting, for: project)
            pool.forgetBacklogPlaces()
            return nil
        } catch {
            return otherResult("\(project): Die Einstellung ließ sich nicht speichern (\(error.localizedDescription)).",
                               app: "Die Einstellung ließ sich nicht speichern.", short: "Einstellung nicht gespeichert",
                               reason: error.localizedDescription)
        }
    }

    /// Moves the pool files of `project` to the backup folder after a successful switch and says where they lie.
    static func movedToBackup(_ done: BacklogSyncResult, project p: String, pool: TaskPool, date: Date) -> BacklogSyncResult {
        var out = done
        do {
            out.backupFolder = try pool.moveToPrivateBackup(project: p, date: date)
        } catch {
            out.message += " Die Dateien im Pool ließen sich nicht beiseitelegen (\(error.localizedDescription)) – "
                + "sie liegen noch unter projects/\(p) im Pool."
            out.appMessage += " Die bisherigen Dateien im Pool ließen sich nicht beiseitelegen."
        }
        return out
    }

    /// Puts `own` into the copy: items new there keep their number unless the server gave it to another
    /// (`renumber`); one that is there already is merged with it (`TaskPool.mergeAll`, the server's number). Features
    /// and attachments the copy has already stay as they are. Returns the renumbered items.
    static func addToCopy(_ own: PrivateBacklog, copy: URL, machine: String) throws -> [(from: String, to: String)] {
        let fm = FileManager.default
        let tasks = copy.appendingPathComponent("tasks")
        var server: [String: WorkItem] = [:]
        for name in ((try? fm.contentsOfDirectory(atPath: tasks.path)) ?? []) where name.hasSuffix(".json") && !name.contains(".konflikt-") {
            if let data = try? Data(contentsOf: tasks.appendingPathComponent(name)),
               let item = TaskPool.decodeItem(data, fileDate: nil) { server[item.id] = item }
        }
        let fresh = own.items.filter { server[$0.id] == nil }
        let (numbered, changes) = renumber(localNew: fresh, server: Array(server.values), machine: machine)
        try fm.createDirectory(at: tasks, withIntermediateDirectories: true)
        func checked(_ part: String) throws -> String {
            guard isBranchName(part) else { throw TaskPool.PoolError.invalidName(part) }
            return part
        }
        let nested = ["notes": ItemNote.codingKeyNames, "criteria": Criterion.codingKeyNames]
        for (index, item) in numbered.enumerated() {
            let raw = own.itemData[item.id]
            let data = item.number == fresh[index].number && raw != nil ? raw!
                : overlaid(try TaskPool.encoder.encode(item), newer: raw.flatMap(jsonObject), older: nil,
                           known: WorkItem.codingKeyNames, nested: nested)
            try data.write(to: tasks.appendingPathComponent("\(try checked(item.id)).json"))
        }
        for item in own.items {
            guard let there = server[item.id] else { continue }
            var merged = TaskPool.mergeAll([item, there])
            merged.number = there.number
            try TaskPool.encoder.encode(merged).write(to: tasks.appendingPathComponent("\(try checked(item.id)).json"))
        }
        var featureChanges: [(from: String, to: String)] = []
        if !own.features.isEmpty {
            let dir = copy.appendingPathComponent("features")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            var there: [Feature] = []
            for name in ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []) where name.hasSuffix(".json") && !name.contains(".konflikt-") {
                if let data = try? Data(contentsOf: dir.appendingPathComponent(name)),
                   let feature = try? TaskPool.decoder.decode(Feature.self, from: data) { there.append(feature) }
            }
            let thereIDs = Set(there.map(\.id))
            let freshFeatures = own.features.filter { !thereIDs.contains($0.id) }
            let renumberedFeatures: [Feature]
            (renumberedFeatures, featureChanges) = renumberFeatures(localNew: freshFeatures, server: there)
            for (index, feature) in renumberedFeatures.enumerated() {
                let file = dir.appendingPathComponent("\(try checked(feature.id)).json")
                guard !fm.fileExists(atPath: file.path) else { continue }
                let raw = own.featureData[feature.id]
                let data = feature.number == freshFeatures[index].number && raw != nil ? raw!
                    : overlaid(try TaskPool.encoder.encode(feature), newer: raw.flatMap(jsonObject), older: nil,
                               known: Feature.codingKeyNames, nested: [:])
                try data.write(to: file)
            }
        }
        for attachment in own.attachments {
            let dir = copy.appendingPathComponent("attachments/\(try checked(attachment.itemID))")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent(try checked(attachment.filename))
            guard !fm.fileExists(atPath: file.path) else { continue }
            try attachment.data.write(to: file)
        }
        return changes + featureChanges
    }

    /// After a failed `adopt` with own items: the copy back to `head` (what it was after planning) – or gone, when
    /// planning made it.
    static func putBack(_ plan: AdoptPlan, to head: String?) {
        if plan.madeCopy {
            removeHalfCopy(plan.copy)
            return
        }
        if let head { _ = git(["reset", "--quiet", "--hard", head], in: plan.copy) }
        _ = git(["clean", "-fdq"], in: plan.copy)
    }

    // MARK: Back into the pool

    /// Moves the backlog of `project` back into the pool: only when nothing waits in the copy (else „Erst übertragen
    /// …“), copies its items, features and attachments into `projects/<Projekt>/` of the pool, sets the setting to
    /// „privat“, takes the copy to the trash (never deleted) and removes `<Projekt>.herkunft`. The shared backlog on
    /// the server stays for the others.
    public static func leave(project p: String, pool: TaskPool,
                             trash: Trasher = { Trash.moveToTrash($0) }) -> BacklogSyncResult {
        let place = pool.place(p)
        switch place.readProblem {
        case .backlogSettingUnreadable?: return result(.settingUnreadable, project: p)
        case .sharedBacklogForeign(_, let address)?: return result(.foreignCopy, project: p, address: address)
        case .sharedBacklogMissing?: return result(.notConnected, project: p)
        default: break
        }
        guard place.isShared else {
            return otherResult("„\(p)“ führt sein Backlog schon privat im Pool.", short: "Backlog ist schon privat")
        }
        let copy = place.root
        let copied: Int
        var kept: String?
        do {
            // all under the copy's lock, the trash too: a window that still takes the backlog for shared can't write
            // into the copy between copying it into the pool and taking it away
            copied = try withLock(copy: copy) { () throws -> Int in
                let n = pendingCount(in: copy)
                if n > 0 {
                    let waiting = "\(changes(n)) \(n == 1 ? "wartet" : "warten") noch"
                    throw BacklogFailure(otherResult("Erst übertragen: \(waiting) (rb sync \(p)).",
                                                     app: "Erst übertragen: \(waiting). Hol einmal den Stand.",
                                                     short: "Erst übertragen: \(n) \(n == 1 ? "wartet" : "warten")", pending: n))
                }
                let copied = try pool.copyIntoPool(project: p, from: copy)
                try pool.setBacklogSetting(.private, for: p)
                kept = trashCopy(copy, trash: trash)
                return copied
            }
        } catch let failure as BacklogFailure {
            return failure.result
        } catch TaskPool.PoolError.sharedBacklogBusy {
            return result(.busy, project: p)
        } catch {
            return otherResult("\(p): Das Backlog ließ sich nicht in den Pool holen (\(error.localizedDescription)).",
                               app: "Das Backlog ließ sich nicht in den Pool holen.", short: "Backlog nicht in den Pool geholt",
                               reason: error.localizedDescription)
        }
        pool.forgetBacklogPlaces()
        var done = result(.none, project: p)
        done.message = "\(p): Backlog wieder privat im Pool (\(itemsText(copied)) kopiert)."
        done.appMessage = "Das Backlog von „\(p)“ liegt wieder privat im Pool (\(itemsText(copied)) kopiert)."
        done.shortMessage = "Backlog wieder privat"
        if let kept {
            done.message += " Die Backlog-Kopie ließ sich nicht in den Papierkorb legen (\(kept)) – sie liegt noch unter \(copy.path)."
        }
        return done
    }

    /// Takes a copy to the trash and removes its `<Projekt>.herkunft`; the reason when it stayed, else nil.
    static func trashCopy(_ copy: URL, trash: Trasher) -> String? {
        var kept: String?
        if FileManager.default.fileExists(atPath: copy.path) {
            switch trash(copy) {
            case .trashed, .deletedForGood: break  // gone either way; the backlog itself is in the pool now
            case .left(let why), .leftForGood(let why): kept = why
            }
        }
        if kept == nil { try? FileManager.default.removeItem(at: originFile(copy: copy)) }
        return kept
    }

    // MARK: Repairs

    /// For a copy of another repository (`foreignCopy`): only when nothing waits in it (else „In der Backlog-Kopie
    /// warten noch …“), takes it to the trash and fetches the project's backlog anew (`connect`). A copy whose `origin`
    /// is the project's repository after all (only its `<Projekt>.herkunft` named it in another form) stays as it is,
    /// with what waits in it; only the note is written anew.
    public static func reconnect(project p: String, pool: TaskPool, projectFolder: URL? = nil,
                                 trash: Trasher = { Trash.moveToTrash($0) }) -> BacklogSyncResult {
        let current: BacklogSetting
        switch setting(of: p, pool: pool) {
        case .failure(let failure): return failure.result
        case .success(let found): current = found
        }
        guard current.isShared else {
            return otherResult("„\(p)“ führt sein Backlog privat im Pool – es gibt nichts neu zu verbinden.",
                               short: "Backlog ist privat")
        }
        let entry = pool.loadProjects().first { $0.name == p }
        let remote = address(projectFolder: projectFolder, entry: entry)
        guard !remote.isEmpty else {
            return otherResult("„\(p)“ hat keine Adresse eines Git-Servers.", short: "Projekt ohne Git-Server")
        }
        let origin = herkunft(entry: entry, address: remote)
        let copy = copyDir(project: p, stateDir: pool.stateDir)
        do {
            return try withLock(copy: copy) {
                let isCopy = FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path)
                let copyOrigin = isCopy ? normalizedRemote(originURL(of: copy)) : ""
                if !copyOrigin.isEmpty, copyOrigin == normalizedRemote(remote) || copyOrigin == normalizedRemote(origin) {
                    try writeOrigin(origin, copy: copy)
                    pool.forgetBacklogPlaces()
                    var done = result(.none, project: p, branch: current.branch)
                    done.message = "\(p): Backlog-Kopie gehört zum Repo des Projekts – wieder verbunden."
                    done.appMessage = "Die Backlog-Kopie von „\(p)“ ist wieder verbunden."
                    done.shortMessage = "Backlog wieder verbunden"
                    return done
                }
                if FileManager.default.fileExists(atPath: copy.path) {
                    let foreign = foreignAddress(of: copy)
                    let n = pendingCount(in: copy)
                    if n > 0 {
                        return otherResult("In der Backlog-Kopie warten noch \(changes(n)) für ein anderes Repo "
                                           + "(\(foreign)) – erst dort übertragen.",
                                           short: "Kopie hat noch \(n) für ein anderes Repo", pending: n)
                    }
                    if let kept = trashCopy(copy, trash: trash) {
                        return otherResult("\(p): Die alte Backlog-Kopie ließ sich nicht in den Papierkorb legen (\(kept)).",
                                           short: "Alte Kopie nicht im Papierkorb", reason: kept)
                    }
                }
                try? FileManager.default.removeItem(at: originFile(copy: copy))
                let fetched = connect(remote: remote, branch: current.branch, into: copy, configFrom: projectFolder,
                                      project: p, origin: origin)
                pool.forgetBacklogPlaces()
                return fetched
            }
        } catch TaskPool.PoolError.sharedBacklogBusy {
            return result(.busy, project: p, branch: current.branch)
        } catch {
            return otherResult("\(p): \(error.localizedDescription)", short: "Backlog nicht neu verbunden",
                               reason: error.localizedDescription)
        }
    }

    /// The address a copy belongs to, for messages: its `<Projekt>.herkunft`, else its `origin`.
    static func foreignAddress(of copy: URL) -> String {
        if let line = (try? String(contentsOf: originFile(copy: copy), encoding: .utf8))?
            .components(separatedBy: .newlines).first?.trimmingCharacters(in: .whitespaces), !line.isEmpty {
            return line
        }
        return normalizedRemote(originURL(of: copy))
    }

    /// For a backlog branch gone from the server (`branchGone`): uploads this machine's copy as the branch again –
    /// never with `--force`; has someone made it meanwhile, the copy merges into it like `sync`.
    public static func restore(project p: String, pool: TaskPool) -> BacklogSyncResult {
        let place = pool.place(p)
        switch place.readProblem {
        case .backlogSettingUnreadable?: return result(.settingUnreadable, project: p)
        case .sharedBacklogForeign(_, let address)?: return result(.foreignCopy, project: p, address: address)
        case .sharedBacklogMissing?: return result(.notConnected, project: p)
        default: break
        }
        guard place.isShared, case .success(let current) = setting(of: p, pool: pool) else {
            return otherResult("„\(p)“ führt sein Backlog privat im Pool – es gibt nichts wiederherzustellen.",
                               short: "Backlog ist privat")
        }
        let copy = place.root
        let branch = current.branch
        do {
            return try withLock(copy: copy) {
                if let problem = commitLocalChanges(in: copy) {
                    return otherResult("\(p): Die Änderungen am gemeinsamen Backlog ließen sich hier nicht festhalten (\(problem)).",
                                       short: "Backlog-Änderungen nicht festgehalten", reason: problem)
                }
                let push = git(["push", "--quiet", "--no-verify", "origin", "HEAD:refs/heads/\(branch)"], in: copy,
                               timeout: connectTimeout)
                if push.ok {
                    _ = git(["update-ref", "refs/remotes/origin/\(branch)", "HEAD"], in: copy)
                    noteLastSync(in: copy)
                    let n = counts(in: copy)
                    var done = result(.none, project: p, branch: branch, sent: n.items + n.features)
                    done.message = "\(p): gemeinsames Backlog wiederhergestellt (\(itemsText(n.items)))."
                    done.appMessage = "Das gemeinsame Backlog von „\(p)“ ist wiederhergestellt (\(itemsText(n.items)))."
                    done.shortMessage = "Gemeinsames Backlog wiederhergestellt"
                    return done
                }
                if push.cancelled { return otherResult(GitSync.cancelledMessage(p), short: "Abgebrochen") }
                let reason = GitSync.errorReason(push.stderr, exitCode: push.exitCode)
                if isRefnameConflict(push.stderr) {
                    let existing = conflictingBranch(push.stderr, branch: branch)
                    return otherResult(refnameConflictMessage(project: p, existing: existing),
                                       short: "Zweig „\(existing)“ gibt es schon – anderen Namen wählen", reason: reason)
                }
                // someone restored it meanwhile: merge into theirs, never overwrite it
                if !push.timedOut, isRace(push.stderr) {
                    return carryLocked(project: p, copy: copy, branch: branch, machine: pool.machineName)
                }
                let issue = networkIssue(push)
                return result(issue == .other ? .rejected : issue, project: p, branch: branch, remote: originURL(of: copy),
                              reason: reason, pending: pendingCount(in: copy), limit: connectTimeout)
            }
        } catch TaskPool.PoolError.sharedBacklogBusy {
            return result(.busy, project: p, branch: branch)
        } catch {
            return otherResult("\(p): \(error.localizedDescription)", short: "Backlog nicht wiederhergestellt",
                               reason: error.localizedDescription)
        }
    }

    /// Items that lie privately in the pool although the project's backlog is shared (written there by an older
    /// Relaybox on another machine) – 0 for a private project or when the setting can't be read.
    public static func strayPrivateItems(project: String, pool: TaskPool) -> Int {
        guard (try? pool.backlogSetting(of: project))?.isShared == true else { return 0 }
        return pool.privateItemCount(project: project)
    }
}
#endif

// MARK: - Words for switching and showing (RF-23a) – the same sentences in `rb` and the app (RF-26)

extension SharedBacklog {
    /// A project name as it can be copied into a command (quoted when it holds a space or the like).
    static func commandWord(_ project: String) -> String { ItemAmbiguity.word(project) }

    /// `rb projekt backlog <Projekt> gemeinsam`, with `--zweig <Name>` when the branch isn't the usual one.
    public static func sharedCommand(project: String, branch: String = BacklogSetting.defaultBranch) -> String {
        let zweig = branch == BacklogSetting.defaultBranch ? "" : " --zweig \(commandWord(branch))"
        return "rb projekt backlog \(commandWord(project)) gemeinsam\(zweig)"
    }

    /// `rb projekt backlog <Projekt> privat`.
    public static func privateCommand(project: String) -> String {
        "rb projekt backlog \(commandWord(project)) privat"
    }

    /// „1 Feature“ / „2 Features“.
    static func featuresText(_ n: Int) -> String { n == 1 ? "1 Feature" : "\(n) Features" }
    /// „1 Anhang“ / „3 Anhänge“.
    static func attachmentsText(_ n: Int) -> String { n == 1 ? "1 Anhang" : "\(n) Anhänge" }

    /// „a“, „a und b“, „a, b und c“.
    static func joinedList(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " und " + parts[parts.count - 1]
    }

    /// The title of the question before a backlog moves into the repository (no branch there yet).
    public static func adoptQuestion(project: String) -> String {
        "Backlog von „\(project)“ ins Projekt-Repo legen?"
    }

    /// The line after the points in the terminal.
    public static let adoptConfirmPrompt = "Fortfahren?"

    /// The five points of the question before a backlog moves into the repository – `rb` and the app show the same.
    /// `forApp`: the point about the branch in the app's words („Zweig …“ only behind „Details“ there).
    public static func adoptNotice(plan: AdoptPlan, forApp: Bool = false) -> [String] {
        var things: [String] = []
        if plan.items > 0 { things.append(itemsText(plan.items)) }
        if plan.features > 0 { things.append(featuresText(plan.features)) }
        if plan.attachments > 0 { things.append(attachmentsText(plan.attachments)) }
        let total = plan.items + plan.features + plan.attachments
        let moving: String
        if things.isEmpty {
            moving = "Noch liegt nichts im Backlog – das gemeinsame Backlog beginnt leer."
        } else {
            let numbers = plan.items == 0 ? "" : plan.items == 1 ? " (die Nummer bleibt)" : " (Nummern bleiben)"
            moving = "\(joinedList(things)) \(total == 1 ? "zieht" : "ziehen") um\(numbers)."
        }
        let subject = total == 0 ? "Das Backlog liegt" : total == 1 ? "Es liegt" : "Sie liegen"
        let place = forApp ? "\(subject) dann im Projekt-Repo, getrennt vom Code."
            : "\(subject) dann auf einem eigenen Zweig „\(plan.branch)“ im Repo."
        var points = [
            moving,
            place,
            "Alle, die das Repo lesen können, sehen das Backlog; alle, die schreiben können, ändern es.",
            forApp ? "Dein Name (aus git) und der Name dieses Macs stehen an deinen Notizen."
                : "Dein Name (aus git) und der Name dieses Rechners stehen an deinen Notizen.",
            "Dein Eingang und deine KI-Rollen bleiben privat.",
        ]
        if !plan.tooLarge.isEmpty {
            let one = plan.tooLarge.count == 1
            points.insert("\(one ? "1 Anhang ist" : "\(plan.tooLarge.count) Anhänge sind") zu groß für das gemeinsame "
                + "Backlog (höchstens 2 MB) und \(one ? "bleibt" : "bleiben") im Pool: \(plan.tooLarge.joined(separator: ", ")).",
                at: 1)
        }
        return points
    }

    /// What lies privately in the pool, as the subject of a sentence: „Deine 4 privaten Vorhaben“, „Dein privates
    /// Vorhaben und 2 Features“ (`withPrivate: false`: „Deine 4 Vorhaben“).
    static func ownSubject(items: Int, features: Int, withPrivate: Bool = true) -> String {
        let one = withPrivate ? "privates " : ""
        let many = withPrivate ? "privaten " : ""
        switch (items, features) {
        case (0, 1): return "Dein \(one)Feature"
        case (0, let f): return "Deine \(f) \(many)Features"
        case (1, 0): return "Dein \(one)Vorhaben"
        case (1, let f): return "Dein \(one)Vorhaben und \(featuresText(f))"
        case (let n, 0): return "Deine \(n) \(many)Vorhaben"
        case (let n, let f): return "Deine \(n) \(many)Vorhaben und \(featuresText(f))"
        }
    }

    /// The question when the project has a shared backlog already and something of one's own lies in the pool.
    public static func addOwnQuestion(plan: AdoptPlan) -> String {
        let one = plan.items + plan.features == 1
        let numbers = plan.items == 0 ? ""
            : one ? " Es bekommt dort eine neue Nummer, falls seine schon vergeben ist;"
            : " Sie bekommen dort neue Nummern, falls ihre schon vergeben sind;"
        let names = numbers.isEmpty ? " Dein Name (aus git) und der Name dieses Rechners stehen dann an deinen Notizen."
            : " dein Name (aus git) und der Name dieses Rechners stehen dann an deinen Notizen."
        return "\(plan.project) hat schon ein gemeinsames Backlog (\(itemsText(plan.serverItems))). "
            + "\(ownSubject(items: plan.items, features: plan.features)) dazulegen?\(numbers)\(names)"
    }

    /// After „no“ to `addOwnQuestion`: where the own items lie now (`folder`: as it may be shown, e.g. inside the pool).
    public static func keptAsideMessage(items: Int, features: Int, folder: String) -> String {
        let one = items + features == 1
        return "\(ownSubject(items: items, features: features, withPrivate: false)) \(one ? "bleibt" : "bleiben") im Pool "
            + "unter \(folder) liegen."
    }

    /// The sentence after switching: who stands at the notes from now on.
    public static let nameNotice = "Dein Name (aus git) und der Name dieses Rechners stehen an deinen Notizen."

    /// The line for the others after a backlog moved into the repository.
    public static func colleaguesHint(project: String, branch: String = BacklogSetting.defaultBranch) -> String {
        "Kolleginnen und Kollegen: \(sharedCommand(project: project, branch: branch))"
    }

    /// The question before a shared backlog goes back into the pool (`items`: how many the copy holds).
    public static func leaveQuestion(project: String, items: Int) -> String {
        "Backlog von „\(project)“ wieder privat führen? Der aktuelle Stand (\(itemsText(items))) wird in deinen Pool "
            + "kopiert. Das gemeinsame Backlog im Repo bleibt für die anderen bestehen – Änderungen von dort kommen bei "
            + "dir nicht mehr an."
    }

    // MARK: The app's sheets and marks (RF-26)

    /// Title of the sheet before a backlog moves into the repository (no branch there yet).
    public static func adoptAppTitle(project: String) -> String { "Backlog von „\(project)“ gemeinsam führen?" }

    /// Title of the sheet when the repository has a shared backlog already and something of one's own lies here.
    public static func addOwnAppTitle(project: String) -> String { "„\(project)“ hat schon ein gemeinsames Backlog" }

    /// The text of that sheet: „Im Projekt-Repo liegen schon 37 Vorhaben. Du hast hier 4 eigene Vorhaben. Legst du sie
    /// dazu, bekommen sie dort neue Nummern und sind für alle im Projekt sichtbar – mit deinem Namen (aus git) und dem
    /// Namen dieses Macs an deinen Notizen.“
    public static func addOwnAppText(plan: AdoptPlan) -> String {
        var own: [String] = []
        if plan.items > 0 { own.append(plan.items == 1 ? "1 eigenes Vorhaben" : "\(plan.items) eigene Vorhaben") }
        if plan.features > 0 { own.append(plan.features == 1 ? "1 eigenes Feature" : "\(plan.features) eigene Features") }
        let one = plan.items + plan.features == 1
        let then: String
        switch (plan.items > 0, one) {
        case (true, true): then = "bekommt es dort eine neue Nummer und ist"
        case (true, false): then = "bekommen sie dort neue Nummern und sind"
        case (false, true): then = "ist es"
        case (false, false): then = "sind sie"
        }
        return "Im Projekt-Repo liegen schon \(itemsText(plan.serverItems)). Du hast hier \(joinedList(own)). "
            + "Legst du \(one ? "es" : "sie") dazu, \(then) für alle im Projekt sichtbar – mit deinem Namen (aus git) und "
            + "dem Namen dieses Macs an deinen Notizen."
    }

    /// After „Nur verbinden“: the own items stay in the pool (the board shows the shared backlog from now on).
    public static func keptAsideAppMessage(items: Int, features: Int) -> String {
        let one = items + features == 1
        return "\(ownSubject(items: items, features: features, withPrivate: false)) \(one ? "bleibt" : "bleiben") im Pool "
            + "liegen und \(one ? "erscheint" : "erscheinen") hier nicht mehr."
    }

    /// After connecting to a shared backlog without anything of one's own (the app's words).
    public static let nameAppNotice = "Dein Name (aus git) und der Name dieses Macs stehen an deinen Notizen."

    /// Title of the sheet before a shared backlog goes back into the pool.
    public static func leaveAppTitle(project: String) -> String { "Backlog von „\(project)“ wieder privat führen?" }

    /// The text of that sheet (`items`: how many the copy holds).
    public static func leaveAppText(items: Int) -> String {
        "Der aktuelle Stand (\(itemsText(items))) wird in deinen Pool kopiert. Das gemeinsame Backlog bleibt für die "
            + "anderen bestehen – Änderungen von dort kommen bei dir nicht mehr an."
    }

    /// Why „Privat führen“ is greyed out while changes wait.
    public static func leaveBlockedAppText(pending: Int) -> String {
        "Erst übertragen: \(changes(pending)) \(pending == 1 ? "wartet" : "warten") noch. Hol einmal den Stand."
    }

    /// Title and text of the sheet „Neu verbinden“ (the copy here belongs to another repository).
    public static func reconnectAppTitle(project: String) -> String { "Backlog von „\(project)“ neu verbinden?" }
    public static func reconnectAppText(project: String) -> String {
        "Die Backlog-Kopie auf diesem Mac gehört zu einem anderen Projekt gleichen Namens. Relaybox legt sie in den "
            + "Papierkorb und holt das Backlog von „\(project)“ neu."
    }

    /// Tooltip and VoiceOver words of the marks in the app.
    public static let sharedSymbolHelp = "Gemeinsames Backlog im Projekt-Repo"
    public static let waitingCardHelp = "Noch nicht ins gemeinsame Backlog übertragen – die Nummer kann sich dabei noch ändern"
    /// „1 wartet“ / „2 warten“ – the mark at a project.
    public static func waitingWords(_ n: Int) -> String { n == 1 ? "1 wartet" : "\(n) warten" }

    /// Behind the project after `rb zuordnen` into a shared backlog.
    public static let assignedSharedWords = "gemeinsames Backlog – für alle im Projekt sichtbar"

    /// After `rb vorschlagen` in a shared project (end of input = no).
    public static func proposalsQuestion(count: Int) -> String {
        count == 1 ? "1 vorgeschlagene Idee ins gemeinsame Backlog übertragen?"
            : "\(count) vorgeschlagene Ideen ins gemeinsame Backlog übertragen?"
    }

    /// After „no“ to `proposalsQuestion`: the ideas lie in the private inbox.
    public static func proposalsKeptMessage(count: Int) -> String {
        let lie = count == 1 ? "Die Idee liegt" : "Die \(count) Ideen liegen"
        return "\(lie) in deinem Eingang (rb ideen --alle) – von dort lassen sie sich später zuordnen (rb zuordnen <V-Nr> <Projekt>)."
    }

    /// The notice about items an older Relaybox wrote into the pool although the backlog is shared – nil for none.
    public static func strayNotice(project: String, count: Int) -> String? {
        guard count > 0 else { return nil }
        let lie = count == 1 ? "liegt" : "liegen"
        return "\(itemsText(count)) von \(project) \(lie) noch privat im Pool (von einem Rechner mit älterer Relaybox) – "
            + "ins gemeinsame Backlog übernehmen: \(sharedCommand(project: project))"
    }
}

/// Where a project's backlog lies and how its copy on this machine is – for `rb projekt backlog`, `rb ideen`,
/// `rb status` and the mirror `.relaybox/backlog.md` (RF-23). Found without network.
public struct BacklogStatus: Sendable, Equatable {
    public var isShared: Bool
    public var branch: String
    /// What keeps the backlog from being read or written here (`settingUnreadable`, `notConnected`, `foreignCopy`,
    /// `newerFormat`) – nil when nothing does.
    public var issue: BacklogIssue?
    /// The address a foreign copy belongs to (`foreignCopy`).
    public var foreignAddress: String
    /// When the copy was last carried successfully (nil: never, or no copy).
    public var lastSync: Date?
    /// How many changes wait in the copy to be uploaded.
    public var pending: Int
    /// The ids of the items among them.
    public var pendingItemIDs: [String]

    public init(isShared: Bool, branch: String = BacklogSetting.defaultBranch, issue: BacklogIssue? = nil,
                foreignAddress: String = "", lastSync: Date? = nil, pending: Int = 0, pendingItemIDs: [String] = []) {
        self.isShared = isShared
        self.branch = branch
        self.issue = issue
        self.foreignAddress = foreignAddress
        self.lastSync = lastSync
        self.pending = pending
        self.pendingItemIDs = pendingItemIDs
    }

    public static let `private` = BacklogStatus(isShared: false)

    /// „16.12. 10:02“ in `timeZone` (normally this machine's).
    public static func timeText(_ date: Date, timeZone: TimeZone = .current) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.timeZone = timeZone
        df.dateFormat = "dd.MM. HH:mm"
        return df.string(from: date)
    }

    /// „privat im Pool“ / „gemeinsam im Projekt-Repo“ – where the backlog lies (unknown: the settings can't be read).
    public var placeWords: String {
        if issue == .settingUnreadable { return "unbekannt (Pool-Einstellungen nicht lesbar)" }
        return isShared ? "gemeinsam im Projekt-Repo" : "privat im Pool"
    }

    /// The second line of the head of the mirror `.relaybox/backlog.md` of a shared project: „Gemeinsames Backlog
    /// (Zweig relaybox/backlog) · abgeglichen 16.12. 10:02 · 2 Änderungen warten auf Übertragung“. `known: false`
    /// (nobody asked the copy): only where it lies.
    public func mirrorLine(known: Bool = true, timeZone: TimeZone = .current) -> String {
        var parts = ["Gemeinsames Backlog (Zweig \(branch))"]
        if known {
            parts.append(lastSync.map { "abgeglichen \(Self.timeText($0, timeZone: timeZone))" } ?? "noch nie abgeglichen")
            if pending > 0 {
                parts.append(pending == 1 ? "1 Änderung wartet auf Übertragung" : "\(pending) Änderungen warten auf Übertragung")
            }
        }
        return parts.joined(separator: " · ")
    }

    /// How long a reading command trusts the last carrying of a shared backlog before it says how old it is.
    public static let staleAfter: TimeInterval = 3600

    /// For `rb ideen`: a line when the shared backlog was last carried more than `staleAfter` ago (or never) –
    /// reading commands never go on the network. Nil when it is fresh, private or has an `issue`.
    public func staleLine(project: String, now: Date = Date(), timeZone: TimeZone = .current) -> String? {
        guard isShared, issue == nil else { return nil }
        let fetch = "Neuestes holen: rb sync \(SharedBacklog.commandWord(project))"
        guard let lastSync else { return "Gemeinsames Backlog: noch nie abgeglichen – \(fetch)" }
        guard now.timeIntervalSince(lastSync) > Self.staleAfter else { return nil }
        return "Gemeinsames Backlog: Stand von \(Self.timeText(lastSync, timeZone: timeZone)) – \(fetch)"
    }

    /// For the column „Vorhaben“ of `rb status`: „gemeinsam“, „gemeinsam, 2 warten“, „gemeinsam, noch nicht geholt“ –
    /// nil for a private backlog.
    public var statusWords: String? {
        guard isShared else { return nil }
        switch issue {
        case .notConnected?: return "gemeinsam, noch nicht geholt"
        case .foreignCopy?: return "gemeinsam, Kopie gehört zu einem anderen Repo"
        default: break
        }
        return pending == 0 ? "gemeinsam" : "gemeinsam, \(pending) \(pending == 1 ? "wartet" : "warten")"
    }

    /// The details of a shared backlog in one line: „Zweig relaybox/backlog · abgeglichen 16.12. 10:02 · 2 Änderungen
    /// warten auf Übertragung“ (never carried: „noch nie abgeglichen“; nothing waiting: no last part). Empty for a
    /// private one.
    public func detailLine(timeZone: TimeZone = .current) -> String {
        guard isShared else { return "" }
        var parts = ["Zweig \(branch)"]
        parts.append(lastSync.map { "abgeglichen \(Self.timeText($0, timeZone: timeZone))" } ?? "noch nie abgeglichen")
        if pending > 0 {
            parts.append(pending == 1 ? "1 Änderung wartet auf Übertragung" : "\(pending) Änderungen warten auf Übertragung")
        }
        return parts.joined(separator: " · ")
    }
}

/// The cockpit's message line after fetching or carrying shared backlogs (RF-25): per result its short form
/// (`shortMessage`), with the project's name in front only when there are several; too wide, it is cut at the back with
/// „…“ – the number of waiting changes stays at the end.
public enum BacklogCockpitLine {
    /// What is worth a line: everything that went wrong, and a success that fetched or carried something.
    public static func worthSaying(_ result: BacklogSyncResult) -> Bool {
        !result.ok || result.received > 0 || result.sent > 0
    }

    /// The line for `results` in at most `width` columns (control characters already taken out).
    public static func text(_ results: [(project: String, result: BacklogSyncResult)], width: Int) -> String {
        let named = results.count > 1
        let line = results.map { (named ? "\($0.project): " : "") + $0.result.shortMessage }
            .joined(separator: " · ")
        let clean = TerminalText.line(line)
        guard TerminalText.width(clean) > width else { return clean }
        let pending = results.filter { !$0.result.ok }.reduce(0) { $0 + $1.result.pending }
        guard pending > 0 else { return TerminalText.fit(clean, width: width, fill: nil) }
        let tail = " – \(pending) \(pending == 1 ? "wartet" : "warten")"
        // one result says its count at its end already: that goes, the count stands at the end of the cut line
        var head = clean
        if !named, head.hasSuffix(tail) { head = String(head.dropLast(tail.count)) }
        let room = width - TerminalText.width(tail)
        guard room >= 2 else { return TerminalText.fit(String(tail.dropFirst(3)), width: width, fill: nil) }
        return TerminalText.fit(head, width: room, fill: nil) + tail
    }
}

#if !os(iOS)
extension SharedBacklog {
    /// Where the backlog of `project` lies and how its copy is: the setting as `pool` read it, the copy's last carrying
    /// and what waits in it. Only local git calls, never the network – fine for reading commands.
    public static func status(project: String, pool: TaskPool) -> BacklogStatus {
        let place = pool.place(project)
        guard let setting = pool.knownBacklogSetting(project) else {
            return BacklogStatus(isShared: false, issue: .settingUnreadable)
        }
        guard place.isShared else { return .private }
        var status = BacklogStatus(isShared: true, branch: setting.branch)
        switch place.readProblem {
        case .sharedBacklogMissing?:
            status.issue = .notConnected
            return status
        case .sharedBacklogForeign(_, let address)?:
            status.issue = .foreignCopy
            status.foreignAddress = address
            return status
        default: break
        }
        if case .sharedBacklogNewer? = place.writeProblem { status.issue = .newerFormat }
        status.lastSync = lastSync(in: place.root)
        let units = pendingUnits(in: place.root)
        status.pending = units.count
        status.pendingItemIDs = units.filter { $0.hasPrefix("item:") }.map { String($0.dropFirst(5)) }.sorted()
        return status
    }

    /// Set (to `1`) for an AI session whose results are asked about first (`rb vorschlagen`): the `rb` calls inside it
    /// don't carry the shared backlogs at their end.
    public static let holdBackVariable = "RELAYBOX_NICHT_UEBERTRAGEN"

    /// „Stand holen“ for the shared backlog of `project` (RF-23b): a copy that isn't on this machine yet is fetched
    /// (`connect`, under the copy's lock), otherwise the copy is carried (`sync`). Nil for a private project; a
    /// setting that can't be read or a copy of another repository give their result without touching anything.
    public static func bringUpToDate(project: String, pool: TaskPool, projectFolder: URL? = nil) -> BacklogSyncResult? {
        let place = pool.place(project)
        switch place.readProblem {
        case .backlogSettingUnreadable?:
            return result(.settingUnreadable, project: project)
        case .sharedBacklogForeign(_, let address)?:
            return result(.foreignCopy, project: project, branch: pool.knownBacklogSetting(project)?.branch
                          ?? BacklogSetting.defaultBranch, address: address)
        case .sharedBacklogMissing?:
            let branch = pool.knownBacklogSetting(project)?.branch ?? BacklogSetting.defaultBranch
            let entry = pool.loadProjects().first { $0.name == project }
            let remote = address(projectFolder: projectFolder, entry: entry)
            guard !remote.isEmpty else {
                return otherResult("„\(project)“ hat keine Adresse eines Git-Servers – das gemeinsame Backlog lässt sich nicht holen.",
                                   short: "Projekt ohne Git-Server")
            }
            let copy = copyDir(project: project, stateDir: pool.stateDir)
            defer { pool.forgetBacklogPlaces() }
            do {
                return try withLock(copy: copy) {
                    // another window may have fetched it meanwhile
                    if FileManager.default.fileExists(atPath: copy.appendingPathComponent(".git").path) {
                        return carryLocked(project: project, copy: copy, branch: branch, machine: pool.machineName)
                    }
                    if isNonEmptyFolder(copy) { removeHalfCopy(copy) }  // a folder without git is no copy (a crash while fetching)
                    return connect(remote: remote, branch: branch, into: copy, configFrom: projectFolder, project: project,
                                   origin: herkunft(entry: entry, address: remote))
                }
            } catch TaskPool.PoolError.sharedBacklogBusy {
                return result(.busy, project: project, branch: branch)
            } catch {
                return otherResult("\(project): \(error.localizedDescription)", short: "Backlog nicht geholt",
                                   reason: error.localizedDescription)
            }
        default:
            break
        }
        guard place.isShared else { return nil }
        let branch = pool.knownBacklogSetting(project)?.branch ?? BacklogSetting.defaultBranch
        return sync(project: project, in: place.root, branch: branch, pool: pool, projectFolder: projectFolder)
    }

    /// The result „not reachable“ for the shared backlog of `project` without asking the server again – for `rb sync`
    /// right after the same server didn't answer for the code (one wait instead of two). Nil when the project isn't
    /// shared or its copy can't be used here (then `bringUpToDate` says why without the network anyway).
    public static func unreachableResult(project: String, pool: TaskPool) -> BacklogSyncResult? {
        unreachableResult(project: project, status: status(project: project, pool: pool))
    }

    /// The same for a status known already (the app's marks).
    public static func unreachableResult(project: String, status: BacklogStatus) -> BacklogSyncResult? {
        guard status.isShared, status.issue == nil else { return nil }
        return result(.offline, project: project, branch: status.branch, pending: status.pending)
    }

    /// The sentence for a status with an `issue` (the table's terminal sentence) – nil without one.
    public static func issueMessage(_ status: BacklogStatus, project: String) -> String? {
        issueResult(status, project: project)?.message
    }

    /// Whether `project` is set to a shared backlog, as `pool` read the setting once – no git, no network (false when
    /// the setting can't be read).
    public static func isShared(project: String, pool: TaskPool) -> Bool {
        pool.knownBacklogSetting(project)?.isShared ?? false
    }

    /// The whole result (all three sentences) for a status with an `issue` – nil without one. For the cockpit, which
    /// says what keeps a shared backlog from being fetched without asking the server (RF-25).
    public static func issueResult(_ status: BacklogStatus, project: String) -> BacklogSyncResult? {
        guard let issue = status.issue else { return nil }
        return result(issue, project: project, branch: status.branch, address: status.foreignAddress, pending: status.pending)
    }
}
#endif
