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
    public static func run(executable: String, arguments: [String], cwd: String? = nil,
                           timeout: TimeInterval? = nil) -> GitSync.ShellResult {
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
        do {
            try p.run()
        } catch {
            return GitSync.ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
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
        if timeout == nil {
            p.waitUntilExit()
        } else {
            while exited.wait(timeout: .now() + 0.25) == .timedOut {
                if let since = expired.since, Date().timeIntervalSince(since) > 5 {
                    ended = false
                    break
                }
            }
        }
        timer?.cancel()
        if expired.isSet {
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
        return result
    }
    #endif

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
