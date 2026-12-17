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

    #if os(Windows)
    typealias LockHandle = HANDLE

    /// [unbelegt – nicht auf Windows gebaut; RF-36, RF-47] `CreateFileW` (öffnen oder anlegen, mit anderen teilen) und
    /// `LockFileEx` ohne Warten auf das erste Byte; `ERROR_LOCK_VIOLATION` heißt: ein anderer hält sie.
    static func tryLock(_ path: String, stateDir: URL) throws -> LockHandle? {
        let native = URL(fileURLWithPath: path).withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } } ?? path
        let handle = native.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE),
                        DWORD(FILE_SHARE_READ) | DWORD(FILE_SHARE_WRITE) | DWORD(FILE_SHARE_DELETE),
                        nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else {
            throw TaskPool.PoolError.stateFolder(stateDir.path, "Sperrdatei nicht zu öffnen (Fehler \(GetLastError()))")
        }
        var overlapped = OVERLAPPED()
        if LockFileEx(handle, DWORD(LOCKFILE_EXCLUSIVE_LOCK) | DWORD(LOCKFILE_FAIL_IMMEDIATELY), 0, 1, 0, &overlapped) {
            return handle
        }
        let code = GetLastError()
        CloseHandle(handle)
        if code == DWORD(ERROR_LOCK_VIOLATION) || code == DWORD(ERROR_IO_PENDING) { return nil }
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
        "Einmal im Terminal `git ls-remote \(displayRemote(remote))` ausführen und anmelden; git merkt sich die Anmeldung danach."
    }

    /// The same advice for the app (no commands); its button „Im Terminal anmelden“ starts `git ls-remote <Adresse>`.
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
                value = GitSync.runGit(["config", "--get", key], cwd: projectFolder.path).stdout
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if value.isEmpty {
                value = GitSync.runGit(["config", "--global", "--get", key], cwd: fallbackFolder.path).stdout
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !value.isEmpty { out.append((key, value)) }
        }
        if let projectFolder {
            let r = GitSync.runGit(["config", "--local", "-z", "--get-regexp", "."], cwd: projectFolder.path)
            if r.ok { out += configKeysToCopy(r.stdout.components(separatedBy: "\0")) }
        }
        return out
    }

    // MARK: Small helpers

    /// git in `dir`; `environment` is added for this one call (`GIT_INDEX_FILE`). Calls with a time limit belong to
    /// `GitSync.networkCancelGroup` (the app's „Abbrechen“).
    static func git(_ args: [String], in dir: URL, timeout: TimeInterval? = nil,
                    environment: [String: String] = [:]) -> GitSync.ShellResult {
        if environment.isEmpty { return GitSync.runGit(args, cwd: dir.path, timeout: timeout) }
        let assignments = environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        return Shell.run(executable: "/usr/bin/env", arguments: assignments + ["git"] + args, cwd: dir.path,
                         timeout: timeout, cancelGroup: timeout == nil ? nil : GitSync.networkCancelGroup)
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
        try Data((normalizedRemote(remote) + "\n").utf8).write(to: originFile(copy: copy), options: .atomic)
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

    /// Fetches the backlog branch into a new copy at `copy` (`git clone --single-branch --branch <Zweig>`), taking over
    /// the git settings of the project folder (`settingsForCopy`) – already for the clone itself, so an
    /// `url.<…>.insteadOf` or a login setting that stands only in the project folder works. Writes the origin
    /// (`<Projekt>.herkunft`). The folder holding the copy gets the rights 0700. `project` names the project in the
    /// messages (default: the copy's folder name). Takes neither a `ProjectEntry` nor a pool, so the service can use it.
    public static func connect(remote: String, branch: String = BacklogSetting.defaultBranch, into copy: URL,
                               configFrom projectFolder: URL? = nil, project: String? = nil) -> BacklogSyncResult {
        let name = project ?? copy.lastPathComponent
        let folder = copy.deletingLastPathComponent()
        if let refused = refuseToMake(copy, branch: branch, project: name) { return refused }
        let settings = settingsForCopy(from: projectFolder, fallbackFolder: folder)
        var args = ["clone", "--quiet", "--single-branch", "--no-tags", "--branch", branch]
        // `-c` takes `key=value` – a key holding „=“ (an address with a query) is set right after the clone instead
        let later = settings.filter { $0.key.contains("=") }
        for (key, value) in settings where !key.contains("=") { args += ["-c", "\(key)=\(value)"] }
        args += ["--", remote, copy.path]
        let clone = git(args, in: folder, timeout: connectTimeout)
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
        for (key, value) in later { _ = git(["config", "--local", "--add", key, value], in: copy) }
        do {
            try writeOrigin(remote, copy: copy)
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
    /// origin as `connect`. Fails without leaving a copy behind; a server with a branch in the way (`relaybox` for
    /// `relaybox/backlog`) gets the sentence asking for another name.
    public static func create(remote: String, branch: String = BacklogSetting.defaultBranch, into copy: URL,
                              items: [WorkItem], features: [Feature], attachments: [BacklogAttachment],
                              configFrom projectFolder: URL? = nil, project: String? = nil) -> BacklogSyncResult {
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
        for (key, value) in settingsForCopy(from: projectFolder, fallbackFolder: folder) {
            _ = git(["config", "--local", "--add", key, value], in: copy)
        }
        let addRemote = git(["remote", "add", "-t", branch, "--", "origin", remote], in: copy)
        guard addRemote.ok else { return fail("git remote", addRemote) }
        _ = git(["config", "--local", "branch.\(branch).remote", "origin"], in: copy)
        _ = git(["config", "--local", "branch.\(branch).merge", "refs/heads/\(branch)"], in: copy)
        do {
            try writeBranchFiles(into: copy, items: items, features: features, attachments: attachments)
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
                removeHalfCopy(copy)
                return otherResult("\(name): Inzwischen hat jemand das gemeinsame Backlog angelegt – bitte nochmal "
                    + "verbinden. Es wurde nichts geändert.",
                    app: "Inzwischen hat jemand das gemeinsame Backlog angelegt – bitte nochmal verbinden.",
                    short: "Backlog inzwischen angelegt – nochmal verbinden")
            }
            removeHalfCopy(copy)
            let issue = networkIssue(push)
            return result(issue == .other ? .rejected : issue, project: name, branch: branch, remote: remote,
                          reason: GitSync.errorReason(push.stderr, exitCode: push.exitCode), limit: connectTimeout)
        }
        _ = git(["update-ref", "refs/remotes/origin/\(branch)", "HEAD"], in: copy)
        do {
            try writeOrigin(remote, copy: copy)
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
    static func writeBranchFiles(into copy: URL, items: [WorkItem], features: [Feature],
                                 attachments: [BacklogAttachment]) throws {
        let fm = FileManager.default
        let marker: [String: Any] = ["format": format, "angelegt": isoString(Date())]
        try JSONSerialization.data(withJSONObject: marker, options: [.prettyPrinted, .sortedKeys])
            .write(to: copy.appendingPathComponent(markerFileName))
        try Data(readmeText.utf8).write(to: copy.appendingPathComponent("LIESMICH.md"))
        try Data(gitattributesText.utf8).write(to: copy.appendingPathComponent(".gitattributes"))
        func checked(_ part: String) throws -> String {
            guard PoolPath.isSafeComponent(part) else { throw TaskPool.PoolError.invalidName(part) }
            return part
        }
        if !items.isEmpty {
            let dir = copy.appendingPathComponent("tasks")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for item in items {
                try TaskPool.encoder.encode(item).write(to: dir.appendingPathComponent("\(try checked(item.id)).json"))
            }
        }
        if !features.isEmpty {
            let dir = copy.appendingPathComponent("features")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for feature in features {
                try TaskPool.encoder.encode(feature).write(to: dir.appendingPathComponent("\(try checked(feature.id)).json"))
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
}
#endif
