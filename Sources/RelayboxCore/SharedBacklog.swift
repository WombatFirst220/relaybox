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
        let dir = backlogsDir(stateDir: stateDir)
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
        let path = lockFile(project: project, stateDir: stateDir).path
        let me = ObjectIdentifier(Thread.current)
        if LockTable.shared.reenter(path, owner: me) {
            defer { LockTable.shared.release(path) }
            return try body()
        }
        try makeBacklogsDir(stateDir: stateDir)
        let deadline = Date().addingTimeInterval(max(0, timeout))
        while true {
            if try LockTable.shared.acquire(path, owner: me, stateDir: stateDir) { break }
            if Date() >= deadline { throw TaskPool.PoolError.sharedBacklogBusy(project) }
            Thread.sleep(forTimeInterval: 0.05)
        }
        defer { LockTable.shared.release(path) }
        return try body()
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
