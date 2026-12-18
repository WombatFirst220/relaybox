import Foundation

/// Runs a child process and captures stdout and stderr.
///
/// Both pipes are drained at the same time, each on a background queue. Reading one
/// pipe to its end before touching the other deadlocks as soon as the child writes more than the pipe buffer
/// (about 64 KB) to the other one – e.g. `codex exec` (progress on stderr) or a first `git fetch` of many refs.
public enum Shell {
    /// macOS: runs `work` in an autorelease pool of its own. Foundation hands the `Process`, its pipes and their file
    /// handles to the calling thread's autorelease pool; a thread that lives long and never drains one (the loop of
    /// `rb-dienst` on the main thread without run loop, the pool's reader thread) would keep two descriptors per child
    /// open until it ends. Elsewhere just `work`.
    public static func drainingAutoreleased<T>(_ work: () throws -> T) rethrows -> T {
        #if canImport(Darwin)
        return try autoreleasepool { try work() }
        #else
        return try work()
        #endif
    }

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
    ///
    /// `environment` is laid over the inherited environment for this one child (`GIT_TERMINAL_PROMPT=0`); empty: the
    /// child inherits this process's environment unchanged. The program is started directly – never through
    /// the `env` program or a shell; look it up with `AIRunner.findBinary`/`findExecutable`.
    ///
    /// The system calls for ending a child and passing Ctrl-C on live in `ProcessControl` (Windows: the child runs in
    /// a job object, so the time limit and `cancel(group:)` end its helpers as well).
    /// `overlay` laid over `inherited`: a name in `overlay` wins. Under Windows names don't depend on upper and lower
    /// case – an inherited `Path` gives way to `PATH`, instead of the child getting both (which one it would see is
    /// open).
    static func mergedEnvironment(_ inherited: [String: String], _ overlay: [String: String],
                                  style: PathStyle = .current) -> [String: String] {
        var merged = inherited
        if style == .windows {
            let names = Set(overlay.keys.map { $0.uppercased() })
            merged = merged.filter { !names.contains($0.key.uppercased()) }
        }
        return merged.merging(overlay) { _, new in new }
    }

    /// What the child reads on its standard input.
    public enum Input: Sendable {
        /// This process's standard input, as always.
        case inherit
        /// Nothing (the null device): the child never waits for an answer.
        case closed
        /// These bytes, then the end of the input (`gh … --body-file -`). A child that ends without reading them all
        /// doesn't end this program (SIGPIPE stays away, `ProcessControl.feed`).
        case data(Data)
    }

    public static func run(executable: String, arguments: [String], cwd: String? = nil,
                           timeout: TimeInterval? = nil, forwardInterrupt: Bool = false,
                           cancelGroup: String? = nil, environment: [String: String] = [:],
                           stdin: Input = .inherit) -> GitSync.ShellResult {
        drainingAutoreleased {
            runChild(executable: executable, arguments: arguments, cwd: cwd, timeout: timeout,
                     forwardInterrupt: forwardInterrupt, cancelGroup: cancelGroup, environment: environment, stdin: stdin)
        }
    }

    private static func runChild(executable: String, arguments: [String], cwd: String?, timeout: TimeInterval?,
                                 forwardInterrupt: Bool, cancelGroup: String?, environment: [String: String],
                                 stdin: Input) -> GitSync.ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if !environment.isEmpty {
            p.environment = mergedEnvironment(ProcessInfo.processInfo.environment, environment)
        }
        var inputPipe: Pipe?
        switch stdin {
        case .inherit: break
        case .closed: p.standardInput = ProcessControl.nullDevice()
        case .data:
            let pipe = Pipe()
            p.standardInput = pipe
            inputPipe = pipe
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        let exited = DispatchSemaphore(value: 0)
        p.terminationHandler = ProcessControl.terminationHandler { exited.signal() }
        let cancelled = Flag()
        var runID: Int?
        do {
            if let cancelGroup {
                // started and registered in one step: `cancel(group:)` either sees the child or keeps it from starting
                runID = try CancelRegistry.shared.start(p, flag: cancelled, group: cancelGroup) {
                    guard p.isRunning else { return }
                    cancelled.set()
                    ProcessControl.terminate(p)
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
                        if p.isRunning { ProcessControl.forceKill(p) }
                    }
                }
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
        ProcessControl.attachToKillGroup(p)
        defer { ProcessControl.release(p) }
        if let inputPipe, case .data(let bytes) = stdin {
            ProcessControl.feed(bytes, to: inputPipe.fileHandleForWriting)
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
        let expired = Flag()
        // Waits for the child; false when it gave up waiting (see below).
        let waitForChild = { () -> Bool in
            var timer: DispatchSourceTimer?
            if let timeout {
                let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                t.schedule(deadline: .now() + max(0, timeout))
                t.setEventHandler {
                    guard p.isRunning else { return }
                    expired.set()
                    ProcessControl.terminate(p)
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
                        if p.isRunning { ProcessControl.forceKill(p) }
                    }
                }
                t.resume()
                timer = t
            }
            defer { timer?.cancel() }
            // A helper the child started may hold the pipes open and hang just like the child did. After the time
            // limit nothing waits for it any longer (its output is then left out). On Linux even the child's end is
            // only seen once every helper is gone – so after SIGTERM, the SIGKILL 3 s later and a short grace, the
            // result is given without it.
            if timeout == nil, cancelGroup == nil {
                #if canImport(Darwin)
                p.waitUntilExit()
                #else
                // the handler calls `waitUntilExit()` itself (`ProcessControl.terminationHandler`) – never twice at once
                exited.wait()
                #endif
                return true
            }
            while exited.wait(timeout: .now() + 0.25) == .timedOut {
                if let since = expired.since ?? cancelled.since, Date().timeIntervalSince(since) > 5 {
                    return false
                }
            }
            return true
        }
        let ended: Bool
        var interrupted = false
        if forwardInterrupt {
            (ended, interrupted) = ProcessControl.withInterruptHandling(child: p, body: waitForChild)
        } else {
            ended = waitForChild()
        }
        if expired.isSet || interrupted || cancelled.isSet {
            _ = readers.wait(timeout: .now() + (ended ? 2 : 0))
        } else {
            readers.wait()
        }
        var result = GitSync.ShellResult(
            exitCode: ended ? p.terminationStatus : ProcessControl.gaveUpExitCode,
            stdout: String(decoding: outBox.get(), as: UTF8.self),
            stderr: String(decoding: errBox.get(), as: UTF8.self)
        )
        result.timedOut = expired.isSet
        result.interrupted = interrupted
        result.cancelled = cancelled.isSet && !expired.isSet
        return result
    }

    /// Ends every running child started with `cancelGroup: group` (`run`: SIGTERM, 3 s later SIGKILL; `runLogged`: its
    /// whole process group step by step) and keeps later ones of the group from starting until `resetCancel(group:)`.
    public static func cancel(group: String) {
        CancelRegistry.shared.cancel(group: group)
    }

    /// Lets children of `group` start again after `cancel(group:)`.
    public static func resetCancel(group: String) {
        CancelRegistry.shared.reset(group: group)
    }
    #endif

    /// The running children of every cancel group, and the groups that were cancelled; under one lock. Each child
    /// comes with the way it is ended (`Shell.run`: the child; `Shell.runLogged`: its whole group).
    final class CancelRegistry: @unchecked Sendable {
        static let shared = CancelRegistry()
        private let lock = NSLock()
        private var running: [String: [Int: @Sendable () -> Void]] = [:]
        private var cancelled: Set<String> = []
        private var nextID = 0

        /// Starts `p` unless `group` is cancelled (then `flag` is set); the ID to `finish` it with, nil when it wasn't
        /// started. `stop` ends it on `cancel(group:)` and sets the caller's flag itself, if there was anything to end.
        func start(_ p: Process, flag: Flag, group: String, stop: @escaping @Sendable () -> Void) throws -> Int? {
            lock.lock()
            defer { lock.unlock() }
            guard !cancelled.contains(group) else {
                flag.set()
                return nil
            }
            try p.run()
            nextID += 1
            running[group, default: [:]][nextID] = stop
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
            for stop in children { stop() }
        }

        func reset(group: String) {
            lock.lock()
            cancelled.remove(group)
            lock.unlock()
        }
    }

    /// Filled by a reader queue; read under the lock (after a time limit the reader may still be running).
    final class DataBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func set(_ value: Data) { lock.lock(); data = value; lock.unlock() }
        func get() -> Data { lock.lock(); defer { lock.unlock() }; return data }
    }

    /// Set once from the timer queue (with the time), read while waiting for the child.
    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Date?
        func set() { lock.lock(); if value == nil { value = Date() }; lock.unlock() }
        var since: Date? { lock.lock(); defer { lock.unlock() }; return value }
        var isSet: Bool { since != nil }
    }
}
