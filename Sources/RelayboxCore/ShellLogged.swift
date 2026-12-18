import Foundation

#if !os(iOS)
extension Shell {
    /// How many bytes of stdout and of stderr `runLogged` gives back – the end of each; the rest is only in the log.
    public static let loggedTailBytes = 64 * 1024

    /// The steps of ending a group, and how long `runLogged` waits on the way (tests make them short).
    struct GroupEscalation: Sendable {
        /// SIGINT first; this much later SIGTERM …
        var terminateAfter: TimeInterval = 10
        /// … and this much after SIGTERM SIGKILL.
        var killAfter: TimeInterval = 5
        /// After SIGKILL the result is given at the latest this much later, even if something still holds the output.
        var giveUpAfter: TimeInterval = 5
        /// The child ended on its own but a helper still holds its output open: after this long the group is ended.
        var helperGrace: TimeInterval = 5

        static let standard = GroupEscalation()
    }

    /// Runs a child unattended and writes its stdout and stderr as they come into the file `logURL` (appended; created
    /// with the rights 0600 – a log may hold more than its reader should see; its folder is created if missing). Only
    /// the last `loggedTailBytes` of each go back in the result, so a run that writes a lot never sits in memory.
    /// The child gets no input (stdin is the null device).
    ///
    /// The child leads a process group of its own (Foundation starts it that way). At the time limit or on
    /// `cancel(group:)` the **whole group** is ended – the child and every helper it started: first SIGINT, 10 s later
    /// SIGTERM, another 5 s later SIGKILL (`ProcessControl`; Windows: the job object ends at once). The same happens
    /// when the child ended on its own but a helper it left behind still holds its output open (after 5 s) – nothing
    /// of a finished run keeps running unseen. The result says `timedOut` or `cancelled`, as with `run`.
    ///
    /// `environment` is laid over the inherited environment; with `replaceEnvironment` it is the child's **whole**
    /// environment (the cleaned environment of a build: nothing of this process's own variables reaches it). The
    /// program is started directly – never through `env` or a shell.
    ///
    /// The log can't be created: nothing is started, the result says so (exit code -1).
    public static func runLogged(executable: String, arguments: [String], cwd: String? = nil,
                                 environment: [String: String] = [:], replaceEnvironment: Bool = false,
                                 logURL: URL, timeout: TimeInterval? = nil,
                                 cancelGroup: String? = nil) -> GitSync.ShellResult {
        runLogged(executable: executable, arguments: arguments, cwd: cwd, environment: environment,
                  replaceEnvironment: replaceEnvironment, logURL: logURL, timeout: timeout, cancelGroup: cancelGroup,
                  escalation: .standard)
    }

    static func runLogged(executable: String, arguments: [String], cwd: String?, environment: [String: String],
                          replaceEnvironment: Bool, logURL: URL, timeout: TimeInterval?, cancelGroup: String?,
                          escalation: GroupEscalation) -> GitSync.ShellResult {
        drainingAutoreleased {
            runLoggedChild(executable: executable, arguments: arguments, cwd: cwd, environment: environment,
                           replaceEnvironment: replaceEnvironment, logURL: logURL, timeout: timeout,
                           cancelGroup: cancelGroup, escalation: escalation)
        }
    }

    private static func runLoggedChild(executable: String, arguments: [String], cwd: String?, environment: [String: String],
                                       replaceEnvironment: Bool, logURL: URL, timeout: TimeInterval?, cancelGroup: String?,
                                       escalation: GroupEscalation) -> GitSync.ShellResult {
        let log: LogSink
        do {
            log = try LogSink(url: logURL)
        } catch {
            return GitSync.ShellResult(exitCode: -1, stdout: "",
                                       stderr: "Das Protokoll \(logURL.path) lässt sich nicht anlegen: \(error.localizedDescription)")
        }
        defer { log.close() }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
        if replaceEnvironment {
            p.environment = environment
        } else if !environment.isEmpty {
            p.environment = mergedEnvironment(ProcessInfo.processInfo.environment, environment)
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardInput = ProcessControl.nullDevice()
        p.standardOutput = outPipe
        p.standardError = errPipe
        let exited = Flag()
        p.terminationHandler = ProcessControl.terminationHandler { exited.set() }
        let cancelled = Flag()
        let expired = Flag()
        let stopper = GroupStopper(process: p, escalation: escalation)
        var runID: Int?
        do {
            if let cancelGroup {
                runID = try CancelRegistry.shared.start(p, flag: cancelled, group: cancelGroup) {
                    guard !stopper.isDone else { return }
                    cancelled.set()
                    stopper.begin()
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
        stopper.started(group: ProcessControl.processGroup(of: p))
        defer { if let cancelGroup, let runID { CancelRegistry.shared.finish(runID, group: cancelGroup) } }
        ProcessControl.attachToKillGroup(p)
        defer { ProcessControl.release(p) }

        let outTail = TailBuffer(limit: loggedTailBytes)
        let errTail = TailBuffer(limit: loggedTailBytes)
        let readers = DispatchGroup()
        for (pipe, tail) in [(outPipe, outTail), (errPipe, errTail)] {
            let handle = pipe.fileHandleForReading
            readers.enter()
            DispatchQueue.global(qos: .utility).async {
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty { break }
                    log.write(chunk)
                    tail.append(chunk)
                }
                readers.leave()
            }
        }

        var timer: DispatchSourceTimer?
        if let timeout {
            let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
            t.schedule(deadline: .now() + max(0, timeout))
            t.setEventHandler {
                guard !stopper.isDone else { return }
                expired.set()
                stopper.begin()
            }
            t.resume()
            timer = t
        }
        defer { timer?.cancel() }

        // Wait until the child ended and its output is closed. A helper that keeps the output open after the child's
        // own end is ended with the group (after `helperGrace`); once the steps are through, nothing waits any longer.
        var endedAt: Date?
        var gaveUp = false
        while true {
            let outputClosed = readers.wait(timeout: .now() + 0.1) == .success
            let ended = exited.isSet || ProcessControl.hasEnded(p)
            if ended, outputClosed { break }
            if ended, endedAt == nil { endedAt = Date() }
            if let endedAt, Date().timeIntervalSince(endedAt) > escalation.helperGrace { stopper.begin() }
            if let since = stopper.beganAt,
               Date().timeIntervalSince(since) > escalation.terminateAfter + escalation.killAfter + escalation.giveUpAfter {
                gaveUp = true
                break
            }
        }
        // Under Linux Foundation reports the end only after the output closed – give it a moment (Windows: not needed
        // once the system already gave the exit code).
        if !gaveUp {
            let until = Date().addingTimeInterval(2)
            while !exited.isSet, ProcessControl.exitCodeOfEnded(p) == nil, Date() < until { Thread.sleep(forTimeInterval: 0.02) }
        }
        stopper.finish()

        var result = GitSync.ShellResult(
            exitCode: exited.isSet ? p.terminationStatus : (ProcessControl.exitCodeOfEnded(p) ?? ProcessControl.gaveUpExitCode),
            stdout: outTail.text(),
            stderr: errTail.text()
        )
        result.timedOut = expired.isSet
        result.cancelled = cancelled.isSet && !expired.isSet
        return result
    }

    /// Ends the child's group step by step (`GroupEscalation`), once. The later steps only go out while something of
    /// the group still runs – also after `runLogged` gave its result, so a helper that ignores SIGINT is still ended.
    final class GroupStopper: @unchecked Sendable {
        private let lock = NSLock()
        private let process: Process
        private let escalation: GroupEscalation
        private var group: Int32?
        private var groupKnown = false
        private var began: Date?
        private var done = false

        init(process: Process, escalation: GroupEscalation) {
            self.process = process
            self.escalation = escalation
        }

        /// The child runs; `group` is its process group (nil: only the child).
        func started(group: Int32?) {
            lock.lock()
            self.group = group
            groupKnown = true
            lock.unlock()
        }

        var beganAt: Date? { lock.lock(); defer { lock.unlock() }; return began }

        /// The run gave its result: a time limit or a cancel coming now has nothing left to end.
        var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }

        func finish() {
            lock.lock()
            done = true
            lock.unlock()
        }

        func begin() {
            lock.lock()
            guard began == nil else { lock.unlock(); return }
            began = Date()
            let process = self.process
            // a cancel right after the start, before `started(group:)`: look the group up here
            let group = groupKnown ? self.group : ProcessControl.processGroup(of: process)
            lock.unlock()
            ProcessControl.signalGroup(process, group: group, .interrupt)
            let queue = DispatchQueue.global(qos: .utility)
            queue.asyncAfter(deadline: .now() + escalation.terminateAfter) {
                if ProcessControl.groupIsAlive(process, group: group) {
                    ProcessControl.signalGroup(process, group: group, .terminate)
                }
            }
            queue.asyncAfter(deadline: .now() + escalation.terminateAfter + escalation.killAfter) {
                if ProcessControl.groupIsAlive(process, group: group) {
                    ProcessControl.signalGroup(process, group: group, .kill)
                }
            }
        }
    }

    /// The log file of `runLogged`: chunks from both readers, one at a time.
    final class LogSink: @unchecked Sendable {
        private let lock = NSLock()
        private var handle: FileHandle?

        init(url: URL) throws {
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !fm.fileExists(atPath: url.path) {
                #if os(Windows)
                let attributes: [FileAttributeKey: Any]? = nil
                #else
                let attributes: [FileAttributeKey: Any]? = [.posixPermissions: 0o600]
                #endif
                guard fm.createFile(atPath: url.path, contents: nil, attributes: attributes) else {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: url.path])
                }
            }
            let handle = try FileHandle(forWritingTo: url)
            _ = try handle.seekToEnd()
            self.handle = handle
        }

        /// Writes `chunk` at the end; once writing fails (disk full), the rest is left out – the run goes on.
        func write(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            guard let handle else { return }
            do {
                try handle.write(contentsOf: chunk)
            } catch {
                self.handle = nil
                try? handle.close()
            }
        }

        func close() {
            lock.lock()
            defer { lock.unlock() }
            try? handle?.close()
            handle = nil
        }
    }

    /// The last `limit` bytes of a stream; older bytes are dropped as new ones come.
    final class TailBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var data = Data()
        private var trimmed = false

        init(limit: Int) {
            self.limit = limit
        }

        func append(_ chunk: Data) {
            lock.lock()
            defer { lock.unlock() }
            data.append(chunk)
            if data.count > 2 * limit {
                data = Data(data.suffix(limit))
                trimmed = true
            }
        }

        /// The kept end as text; a character cut in half at the start (UTF-8 continuation bytes) is left out.
        func text() -> String {
            lock.lock()
            var kept = Data(data.suffix(limit))
            let cut = trimmed || data.count > limit
            lock.unlock()
            if cut {
                var dropped = 0
                while dropped < 3, let first = kept.first, first & 0xC0 == 0x80 {
                    kept.removeFirst()
                    dropped += 1
                }
            }
            return String(decoding: kept, as: UTF8.self)
        }
    }
}
#endif
