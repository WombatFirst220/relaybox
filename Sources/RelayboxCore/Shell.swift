import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Runs a child process and captures stdout and stderr.
///
/// Both pipes are drained at the same time, each on a background queue. Reading one
/// pipe to its end before touching the other deadlocks as soon as the child writes more than the pipe buffer
/// (about 64 KB) to the other one – e.g. `codex exec` (progress on stderr) or a first `git fetch` of many refs.
public enum Shell {
    #if !os(iOS)
    /// With `timeout` (seconds) the child is ended once it runs longer: first politely (SIGTERM), 3 s later for good
    /// (SIGKILL); the result then says `timedOut`. Only the started process is ended – meant for git, whose helpers
    /// usually go with it; one that keeps running (and holds the pipes) no longer holds up the result.
    ///
    /// With `forwardInterrupt` a Ctrl-C in the terminal ends the child instead of only the caller: Foundation starts
    /// the child in its own process group, so the terminal's SIGINT would otherwise leave it running on its own.
    /// While the child runs, SIGINT is passed on to its group (a second Ctrl-C ends it for good); the result then
    /// says `interrupted`. Only for the terminal (`rb`): the signal setting is the whole program's.
    ///
    /// With `cancelGroup` the child can be stopped from elsewhere: `cancel(group:)` ends every running child of the
    /// group (like the time limit: SIGTERM, 3 s later SIGKILL) and every later one of the group isn't started at all,
    /// until `resetCancel(group:)`. The result then says `cancelled`.
    public static func run(executable: String, arguments: [String], cwd: String? = nil,
                           timeout: TimeInterval? = nil, forwardInterrupt: Bool = false,
                           cancelGroup: String? = nil) -> GitSync.ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in exited.signal() }
        let cancelled = Flag()
        var runID: Int?
        do {
            if let cancelGroup {
                // started and registered in one step: `cancel(group:)` either sees the child or keeps it from starting
                runID = try CancelRegistry.shared.start(p, flag: cancelled, group: cancelGroup)
                if runID == nil {
                    var result = GitSync.ShellResult(exitCode: -1, stdout: "", stderr: "abgebrochen")
                    result.cancelled = true
                    return result
                }
            } else {
                try p.run()
            }
        } catch {
            return GitSync.ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
        defer { if let cancelGroup, let runID { CancelRegistry.shared.finish(runID, group: cancelGroup) } }
        // Set up only now that the child runs: it must keep the normal reaction to Ctrl-C itself.
        var previousInterrupt: (@convention(c) (Int32) -> Void)?
        if forwardInterrupt {
            let pid = p.processIdentifier
            InterruptForwarding.target = getpgid(pid) == pid ? -pid : pid
            InterruptForwarding.count = 0
            previousInterrupt = signal(SIGINT, forwardInterruptHandler)
        }
        let expired = Flag()
        var timer: DispatchSourceTimer?
        if let timeout {
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            t.schedule(deadline: .now() + max(0, timeout))
            t.setEventHandler {
                guard p.isRunning else { return }
                expired.set()
                p.terminate()
                let pid = p.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
                    if p.isRunning { kill(pid, SIGKILL) }
                }
            }
            t.resume()
            timer = t
        }
        // Both pipes are read on their own queue while this one waits for the child.
        let outBox = DataBox()
        let errBox = DataBox()
        let readers = DispatchGroup()
        for (pipe, box) in [(outPipe, outBox), (errPipe, errBox)] {
            let handle = pipe.fileHandleForReading
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                box.set(handle.readDataToEndOfFile())
                readers.leave()
            }
        }
        // A helper the child started may hold the pipes open and hang just like the child did. After the time limit
        // nothing waits for it any longer (its output is then left out). On Linux even the child's end is only seen
        // once every helper is gone – so after SIGTERM, the SIGKILL 3 s later and a short grace, the result is given
        // without it.
        var ended = true
        if timeout == nil, cancelGroup == nil {
            p.waitUntilExit()
        } else {
            while exited.wait(timeout: .now() + 0.25) == .timedOut {
                if let since = expired.since ?? cancelled.since, Date().timeIntervalSince(since) > 5 {
                    ended = false
                    break
                }
            }
        }
        timer?.cancel()
        var interrupted = false
        if forwardInterrupt {
            signal(SIGINT, previousInterrupt)
            interrupted = InterruptForwarding.count > 0
            InterruptForwarding.target = 0
        }
        if expired.isSet || interrupted || cancelled.isSet {
            _ = readers.wait(timeout: .now() + (ended ? 2 : 0))
        } else {
            readers.wait()
        }
        var result = GitSync.ShellResult(
            exitCode: ended ? p.terminationStatus : SIGTERM,
            stdout: String(decoding: outBox.get(), as: UTF8.self),
            stderr: String(decoding: errBox.get(), as: UTF8.self)
        )
        result.timedOut = expired.isSet
        result.interrupted = interrupted
        result.cancelled = cancelled.isSet && !expired.isSet
        return result
    }

    /// Ends every running child started with `cancelGroup: group` (SIGTERM, 3 s later SIGKILL) and keeps later ones
    /// of the group from starting until `resetCancel(group:)`.
    public static func cancel(group: String) {
        CancelRegistry.shared.cancel(group: group)
    }

    /// Lets children of `group` start again after `cancel(group:)`.
    public static func resetCancel(group: String) {
        CancelRegistry.shared.reset(group: group)
    }
    #endif

    /// The running children of every cancel group, and the groups that were cancelled; under one lock.
    private final class CancelRegistry: @unchecked Sendable {
        static let shared = CancelRegistry()
        private let lock = NSLock()
        private var running: [String: [Int: (process: Process, flag: Flag)]] = [:]
        private var cancelled: Set<String> = []
        private var nextID = 0

        /// Starts `p` unless `group` is cancelled; the ID to `finish` it with, nil when it wasn't started.
        func start(_ p: Process, flag: Flag, group: String) throws -> Int? {
            lock.lock()
            defer { lock.unlock() }
            guard !cancelled.contains(group) else {
                flag.set()
                return nil
            }
            try p.run()
            nextID += 1
            running[group, default: [:]][nextID] = (p, flag)
            return nextID
        }

        func finish(_ id: Int, group: String) {
            lock.lock()
            running[group]?[id] = nil
            lock.unlock()
        }

        func cancel(group: String) {
            lock.lock()
            cancelled.insert(group)
            let children = Array((running[group] ?? [:]).values)
            lock.unlock()
            for child in children where child.process.isRunning {
                child.flag.set()
                child.process.terminate()
                let pid = child.process.processIdentifier
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
                    if child.process.isRunning { kill(pid, SIGKILL) }
                }
            }
        }

        func reset(group: String) {
            lock.lock()
            cancelled.remove(group)
            lock.unlock()
        }
    }

    /// The child Ctrl-C goes to while `run(…forwardInterrupt: true)` waits for it (negative: its whole process group),
    /// and how often Ctrl-C came. Set before the handler is installed, so the handler only reads plain values.
    /// One such run at a time (the terminal's `rb pruefen`).
    fileprivate enum InterruptForwarding {
        nonisolated(unsafe) static var target: pid_t = 0
        nonisolated(unsafe) static var count: Int32 = 0
    }

    /// Filled by a reader queue; read under the lock (after a time limit the reader may still be running).
    private final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// Set once from the timer queue (with the time), read while waiting for the child.
    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date?
        func set() { lock.lock(); if value == nil { value = Date() }; lock.unlock() }
        var since: Date? { lock.lock(); defer { lock.unlock() }; return value }
        var isSet: Bool { since != nil }
    }
}

/// SIGINT while a child runs under `Shell.run(…forwardInterrupt: true)`: the first Ctrl-C asks it to stop (SIGINT),
/// another one ends it for good (SIGKILL). Only async-signal-safe calls here.
private func forwardInterruptHandler(_ sig: Int32) {
    let target = Shell.InterruptForwarding.target
    guard target != 0 else { return }
    Shell.InterruptForwarding.count += 1
    kill(target, Shell.InterruptForwarding.count > 1 ? SIGKILL : SIGINT)
}
