import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(iOS) && !os(Windows)
/// SIGTERM (the service manager, `docker stop`) and SIGINT (Ctrl-C in the terminal) as an event instead of the end of
/// the program – for a program that runs long and must end cleanly: the Relaybox-Dienst stops its AI, keeps the
/// intermediate state and then ends itself (RF-59). The only place for these signals outside `ProcessControl`.
///
/// A handler of its own (never `SIG_IGN`, never a blocked signal mask): both would be inherited by every program the
/// dienst starts, and git or an AI CLI would no longer end on SIGTERM. A handler falls back to the default in a started
/// program. The handler only writes one byte into a pipe (allowed in a signal handler); a thread of its own reads it and
/// calls the Swift handler. Not on Windows (there is no `rb-dienst` there).
public enum TerminationSignals {
    private static let lock = NSLock()
    nonisolated(unsafe) fileprivate static var writeEnd: Int32 = -1
    nonisolated(unsafe) private static var handler: (@Sendable () -> Void)?

    /// From now on SIGTERM and SIGINT call `handler` (on a thread of its own) instead of ending the program.
    public static func handle(_ handler: @escaping @Sendable () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        Self.handler = handler
        if writeEnd < 0 {
            var ends: [Int32] = [-1, -1]
            guard pipe(&ends) == 0 else { return }
            for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }
            writeEnd = ends[1]
            let readEnd = ends[0]
            let reader = Thread {
                var byte: UInt8 = 0
                while read(readEnd, &byte, 1) > 0 {
                    lock.lock()
                    let current = Self.handler
                    lock.unlock()
                    current?()
                }
            }
            reader.name = "rb-signale"
            reader.start()
        }
        signal(SIGTERM, terminationSignalHandler)
        signal(SIGINT, terminationSignalHandler)
    }
}

/// A connection the other side closed must never end a long-running program (the web page of the Relaybox-Dienst,
/// RF-61): SIGPIPE gets a handler that does nothing – writing then fails with `EPIPE` instead. A handler, not `SIG_IGN`:
/// an ignored signal would be inherited by every program the dienst starts (and `yes | head` in a deploy command would
/// no longer end); a handled one falls back to the default in a started program.
public enum BrokenPipe {
    private static let once: Void = { signal(SIGPIPE, brokenPipeHandler) }()

    public static func survive() { _ = once }
}

private func brokenPipeHandler(_ number: Int32) {}

/// Only async-signal-safe work: one byte into the pipe.
private func terminationSignalHandler(_ number: Int32) {
    var byte: UInt8 = 1
    _ = write(TerminationSignals.writeEnd, &byte, 1)
}
#endif
