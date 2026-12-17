import Foundation

/// A lock on a file that one process holds for as long as it likes (the Relaybox-Dienst holds `DATEN/dienst.lock`
/// for its whole run): `flock(LOCK_EX | LOCK_NB)`, under Windows `LockFileEx` – the same system calls as the lock of a
/// shared backlog (`SharedBacklog.tryLock`), never waiting inside the call. The system lets go of it when the process
/// ends, also after a crash.
public final class FileLock: @unchecked Sendable {
    public let url: URL
    private let lock = NSLock()
    private var handle: SharedBacklog.LockHandle?

    private init(url: URL, handle: SharedBacklog.LockHandle) {
        self.url = url
        self.handle = handle
    }

    /// Takes the lock on `url` (the file is created with the rights 0600 when missing; its folder must exist). nil when
    /// another process – or another `FileLock` of this process – holds it; throws when the file can't be opened.
    public static func tryAcquire(_ url: URL) throws -> FileLock? {
        guard let handle = try SharedBacklog.tryLock(url.path, stateDir: url.deletingLastPathComponent()) else { return nil }
        return FileLock(url: url, handle: handle)
    }

    /// Lets go of the lock (also when the object goes away).
    public func release() {
        lock.lock()
        defer { lock.unlock() }
        guard let handle else { return }
        self.handle = nil
        SharedBacklog.unlock(handle)
    }

    deinit { release() }
}
