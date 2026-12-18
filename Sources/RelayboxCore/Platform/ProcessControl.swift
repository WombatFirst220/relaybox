import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

#if !os(iOS)
/// The system calls `Shell.run` needs to end a child and to pass Ctrl-C on – the only place for them, so `Shell` itself
/// stays free of POSIX and Windows calls. POSIX (macOS, Linux): signals to the child and its process group, as Relaybox
/// always did. Windows: the child goes into a job object right after its start; ending it ends the job – the child
/// and every helper it started (Foundation's `terminate()` is `TerminateProcess` and hits only the one process).
/// [Windows: getestet in der CI (Job `test-windows`, RF-36d) – Zeitgrenze beendet Kind und Enkel]
enum ProcessControl {
    /// The termination handler for a child whose end `Shell` notices itself (`ended` runs once it ended) instead of
    /// waiting in `waitUntilExit()`. Outside Darwin it first lets go of what Foundation still holds: there `run()`
    /// adds a run loop source that keeps the `Process` – and with it the read ends of its pipes – alive until
    /// `waitUntilExit()` drops it. A child never waited for that way stays in memory with two open descriptors, for
    /// every git call of a long run (a dienst gets to thousands; the swift-corelibs-foundation of Swift 6.2 then even
    /// crashes reading `/proc/self/fd` in `run()`). Here, right after the end, `waitUntilExit()` returns at once and
    /// only drops that hold. Called on the handler's own thread – the one place for it, so it never runs twice at once.
    static func terminationHandler(_ ended: @escaping @Sendable () -> Void) -> @Sendable (Process) -> Void {
        return { process in
            #if !canImport(Darwin)
            process.waitUntilExit()
            #endif
            ended()
        }
    }

    /// The null device as a child's standard input (`Shell.Input.closed`, `runLogged`): the child reads its end at once.
    /// POSIX: `FileHandle.nullDevice`. Windows: `NUL`, opened here – Foundation's own null device (`run()` opens it as
    /// a handle the child doesn't inherit) leaves the child without a valid standard input: reading it fails, a Swift
    /// program stops with a trap (exit code 29, from 0xC000001D). An opened handle is made inheritable by `run()`.
    static func nullDevice() -> FileHandle {
        #if os(Windows)
        // opened the way Foundation opens it itself (a plain path, never `\\?\` – there `NUL` would be no device)
        return (try? FileHandle(forUpdating: URL(fileURLWithPath: "NUL", isDirectory: false))) ?? FileHandle.nullDevice
        #else
        return FileHandle.nullDevice
        #endif
    }

    /// Called right after the child started, before anything waits for it. POSIX: nothing – Foundation already starts
    /// the child in its own process group, which `withInterruptHandling` addresses. Windows: puts the child into a job
    /// object of its own (a helper it started before this moment stays outside – Foundation can't start it paused).
    static func attachToKillGroup(_ child: Process) {
        #if os(Windows)
        WindowsJobs.shared.attach(child)
        #endif
    }

    /// Called once nothing waits for the child any more (it ended or was given up). Windows: closes its job object –
    /// helpers still running go on as they would under POSIX. POSIX: nothing.
    static func release(_ child: Process) {
        #if os(Windows)
        WindowsJobs.shared.release(child)
        #endif
    }

    /// Asks `child` to end (time limit, cancelled group). POSIX: SIGTERM to the child (`Process.terminate()`), as
    /// before. Windows: ends its job – the child and its helpers; without a job only the child.
    static func terminate(_ child: Process) {
        #if os(Windows)
        if WindowsJobs.shared.terminate(child) { return }
        #endif
        child.terminate()
    }

    /// Ends `child` for good, also when it ignores the polite request or is stopped (SIGKILL works on a stopped process).
    /// Windows: ends its job, without a job the child.
    static func forceKill(_ child: Process) {
        #if os(Windows)
        if !WindowsJobs.shared.terminate(child) { child.terminate() }
        #else
        kill(child.processIdentifier, SIGKILL)
        #endif
    }

    /// The steps `Shell.runLogged` takes to end a child together with every helper it started.
    enum GroupStep: Sendable {
        case interrupt, terminate, kill
    }

    /// The process group `child` leads, right after its start: POSIX its process ID – Foundation starts every child as
    /// the leader of a group of its own (macOS and Linux) –, nil if it doesn't (then only the child itself is signalled).
    /// Windows: nil – the job object from `attachToKillGroup` takes the group's place.
    static func processGroup(of child: Process) -> Int32? {
        #if os(Windows)
        return nil
        #else
        let pid = child.processIdentifier
        return getpgid(pid) == pid ? pid : nil
        #endif
    }

    /// Sends one step of the end to the child's whole group (`group` from `processGroup(of:)`): SIGINT, SIGTERM or
    /// SIGKILL to every process in it. Without a group only to the child, as long as it runs. Windows: every step ends
    /// the job – the child and its helpers – at once; there is no polite request to a job. [Windows unbelegt]
    static func signalGroup(_ child: Process, group: Int32?, _ step: GroupStep) {
        #if os(Windows)
        if !WindowsJobs.shared.terminate(child), child.isRunning { child.terminate() }
        #else
        let signalNumber: Int32
        switch step {
        case .interrupt: signalNumber = SIGINT
        case .terminate: signalNumber = SIGTERM
        case .kill: signalNumber = SIGKILL
        }
        if let group {
            kill(-group, signalNumber)
        } else if child.isRunning {
            kill(child.processIdentifier, signalNumber)
        }
        #endif
    }

    /// Whether anything of the group is still running (POSIX: a process with the group's ID exists – the ID isn't given
    /// to a new process while one does). Without a group: whether the child runs. Windows: whether a process of its job
    /// still runs (without a job: whether the child runs).
    static func groupIsAlive(_ child: Process, group: Int32?) -> Bool {
        #if os(Windows)
        if let active = WindowsJobs.shared.activeProcesses(child) { return active > 0 }
        return child.isRunning
        #else
        if let group { return kill(-group, 0) == 0 || errno == EPERM }
        return child.isRunning
        #endif
    }

    /// Whether `child` has ended – also while a helper it started still holds its output open: under Linux Foundation
    /// only reports the end once every holder of the pipes is gone. POSIX: asks the system without collecting the
    /// child (`WNOWAIT` – Foundation still collects it and gets its exit code); already collected counts as ended.
    /// Windows: asks the handle the job keeps of the child (without a job: Foundation's `isRunning`).
    static func hasEnded(_ child: Process) -> Bool {
        #if os(Windows)
        if let ended = WindowsJobs.shared.hasEnded(child) { return ended }
        return !child.isRunning
        #else
        let pid = child.processIdentifier
        var info = siginfo_t()
        guard waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 else { return errno == ECHILD }
        #if canImport(Glibc)
        return info._sifields._sigchld.si_pid == pid
        #else
        return info.si_pid == pid
        #endif
        #endif
    }

    /// The exit code of a child that ended, asked of the system – for when Foundation hasn't reported the end yet
    /// (Windows: from the job's handle of the child). POSIX: nil – there `hasEnded` leaves the child to Foundation.
    static func exitCodeOfEnded(_ child: Process) -> Int32? {
        #if os(Windows)
        return WindowsJobs.shared.exitCode(child)
        #else
        return nil
        #endif
    }

    /// Writes `data` to the child's standard input on a thread of its own, then closes it (the child sees the end of
    /// its input). A child that ends without reading everything must not end this program: POSIX blocks SIGPIPE on
    /// that thread – the signal the write then raises is meant for that thread alone and goes with it when it ends;
    /// the write just fails (macOS also switches the signal off for the pipe itself). Windows has no SIGPIPE.
    static func feed(_ data: Data, to handle: FileHandle) {
        let thread = Thread {
            #if !os(Windows)
            var blocked = sigset_t()
            sigemptyset(&blocked)
            sigaddset(&blocked, SIGPIPE)
            pthread_sigmask(SIG_BLOCK, &blocked, nil)
            #endif
            #if canImport(Darwin)
            _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
            #endif
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
        thread.start()
    }

    /// The exit code `Shell.run` reports for a child it gave up waiting for (it was asked to end and didn't say so in
    /// time): POSIX SIGTERM (15), as before; Windows 1 (also the exit code of a job it ended).
    static var gaveUpExitCode: Int32 {
        #if os(Windows)
        return 1
        #else
        return SIGTERM
        #endif
    }

    /// Runs `body` (which waits for `child`) while Ctrl-C in the terminal goes to the child instead of only this program:
    /// the first Ctrl-C asks the child's process group to stop (SIGINT), another one ends it for good (SIGKILL).
    /// Afterwards the previous reaction to Ctrl-C is back. `interrupted`: Ctrl-C came at least once. Installed only now
    /// that the child runs – the child must keep the normal reaction to Ctrl-C itself. One such run at a time (the
    /// signal setting is the whole program's).
    ///
    /// Windows: the console hands Ctrl-C to every program attached to it, the child included; a handler that answers
    /// TRUE keeps this program running meanwhile (never `SetConsoleCtrlHandler(NULL, TRUE)` – the child would inherit
    /// ignoring Ctrl-C). Another Ctrl-C ends the child's job for good. [unbelegt – ob das Kind Strg-C selbst bekommt,
    /// hängt davon ab, ob Foundation es in einer eigenen Prozessgruppe startet; RF-47]
    static func withInterruptHandling<T>(child: Process, body: () -> T) -> (result: T, interrupted: Bool) {
        #if os(Windows)
        WindowsInterrupt.shared.begin(child)
        let installed = SetConsoleCtrlHandler(windowsInterruptHandler, true)
        let result = body()
        if installed { _ = SetConsoleCtrlHandler(windowsInterruptHandler, false) }
        return (result, WindowsInterrupt.shared.end())
        #else
        let pid = child.processIdentifier
        InterruptForwarding.target = getpgid(pid) == pid ? -pid : pid
        InterruptForwarding.count = 0
        let previous = signal(SIGINT, forwardInterruptHandler)
        let result = body()
        signal(SIGINT, previous)
        let interrupted = InterruptForwarding.count > 0
        InterruptForwarding.target = 0
        return (result, interrupted)
        #endif
    }

    /// Runs `body` – the wait for an interactive AI session on the same console – while Ctrl-C and Ctrl-Break don't end
    /// this program: under Windows the console hands them to every program on it, the AI decides itself what they mean.
    /// Afterwards the usual reaction is back. POSIX: just `body` (`AIRunner` ignores SIGINT there itself, as before).
    static func whileChildOwnsConsole(_ body: () -> Void) {
        #if os(Windows)
        let installed = SetConsoleCtrlHandler(windowsKeepRunningHandler, true)
        body()
        if installed { _ = SetConsoleCtrlHandler(windowsKeepRunningHandler, false) }
        #else
        body()
        #endif
    }

    #if !os(Windows)
    /// The child Ctrl-C goes to while `withInterruptHandling` runs (negative: its whole process group), and how often
    /// Ctrl-C came. Set before the handler is installed, so the handler only reads plain values.
    fileprivate enum InterruptForwarding {
        nonisolated(unsafe) static var target: pid_t = 0
        nonisolated(unsafe) static var count: Int32 = 0
    }
    #endif
}

#if !os(Windows)
/// SIGINT while `ProcessControl.withInterruptHandling` runs: the first Ctrl-C asks the child to stop (SIGINT), another
/// one ends it for good (SIGKILL). Only async-signal-safe calls here.
private func forwardInterruptHandler(_ sig: Int32) {
    let target = ProcessControl.InterruptForwarding.target
    guard target != 0 else { return }
    ProcessControl.InterruptForwarding.count += 1
    kill(target, ProcessControl.InterruptForwarding.count > 1 ? SIGKILL : SIGINT)
}
#endif

#if os(Windows)
/// The job object of every running child of `Shell.run`, under one lock (a time limit, a cancelled group and the end
/// of the run may meet) – with a handle of the child itself: whether it ended, and its exit code, come from the system
/// directly. Foundation reports the end of every child on one thread of its own, one child after the other; a child
/// that ended doesn't wait there for another one that still runs.
final class WindowsJobs: @unchecked Sendable {
    static let shared = WindowsJobs()
    private let lock = NSLock()
    private struct Entry {
        let job: HANDLE
        let process: HANDLE
    }
    private var jobs: [ObjectIdentifier: Entry] = [:]
    /// `STILL_ACTIVE`: what `GetExitCodeProcess` says while the process runs.
    private static let stillActive: DWORD = 259

    /// Creates a job object and puts `child` into it; nothing when one of the steps fails (then only the child itself
    /// can be ended, as before).
    func attach(_ child: Process) {
        guard let job = CreateJobObjectW(nil, nil) else { return }
        let access = DWORD(truncatingIfNeeded: PROCESS_SET_QUOTA) | DWORD(truncatingIfNeeded: PROCESS_TERMINATE)
            | DWORD(truncatingIfNeeded: SYNCHRONIZE) | DWORD(truncatingIfNeeded: PROCESS_QUERY_LIMITED_INFORMATION)
        guard let process = OpenProcess(access, false, DWORD(truncatingIfNeeded: child.processIdentifier)) else {
            CloseHandle(job)
            return
        }
        guard AssignProcessToJobObject(job, process) else {
            CloseHandle(process)
            CloseHandle(job)
            return
        }
        lock.lock()
        jobs[ObjectIdentifier(child)] = Entry(job: job, process: process)
        lock.unlock()
    }

    /// Ends every process in the job of `child`; false when it has none.
    func terminate(_ child: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = jobs[ObjectIdentifier(child)] else { return false }
        return TerminateJobObject(entry.job, UINT(ProcessControl.gaveUpExitCode))
    }

    /// Whether `child` itself ended; nil without a job.
    func hasEnded(_ child: Process) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = jobs[ObjectIdentifier(child)] else { return nil }
        return WaitForSingleObject(entry.process, 0) == 0  // WAIT_OBJECT_0
    }

    /// The exit code of `child` once it ended; nil while it runs or without a job.
    func exitCode(_ child: Process) -> Int32? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = jobs[ObjectIdentifier(child)], WaitForSingleObject(entry.process, 0) == 0 else { return nil }
        var code: DWORD = 0
        guard GetExitCodeProcess(entry.process, &code), code != Self.stillActive else { return nil }
        return Int32(bitPattern: UInt32(code))
    }

    /// How many processes of the job of `child` still run (the child and its helpers); nil without a job or answer.
    func activeProcesses(_ child: Process) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = jobs[ObjectIdentifier(child)] else { return nil }
        var info = JOBOBJECT_BASIC_ACCOUNTING_INFORMATION()
        let size = DWORD(MemoryLayout<JOBOBJECT_BASIC_ACCOUNTING_INFORMATION>.size)
        guard QueryInformationJobObject(entry.job, JobObjectBasicAccountingInformation, &info, size, nil) else {
            return nil
        }
        return Int(info.ActiveProcesses)
    }

    func release(_ child: Process) {
        lock.lock()
        let entry = jobs.removeValue(forKey: ObjectIdentifier(child))
        lock.unlock()
        if let entry {
            CloseHandle(entry.process)
            CloseHandle(entry.job)
        }
    }
}

/// The child Ctrl-C concerns while `ProcessControl.withInterruptHandling` runs, and how often it came. The console
/// calls the handler on a thread of its own – a lock is fine there (unlike a POSIX signal handler).
final class WindowsInterrupt: @unchecked Sendable {
    static let shared = WindowsInterrupt()
    private let lock = NSLock()
    private var child: Process?
    private var count = 0

    func begin(_ child: Process) {
        lock.lock()
        self.child = child
        count = 0
        lock.unlock()
    }

    /// Ctrl-C (or Ctrl-Break) came: the first time the child got it from the console itself; another one ends it.
    func received() {
        lock.lock()
        count += 1
        let again = count > 1
        let target = child
        lock.unlock()
        if again, let target { ProcessControl.forceKill(target) }
    }

    /// Ends the run: whether Ctrl-C came.
    func end() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        child = nil
        return count > 0
    }
}

/// Ctrl-C and Ctrl-Break during an interactive AI session: this program goes on (TRUE) – the AI got them from the console
/// as well; closing the window, logging off and shutting down keep the usual reaction (FALSE).
private func windowsKeepRunningHandler(_ event: DWORD) -> WindowsBool {
    guard event == DWORD(CTRL_C_EVENT) || event == DWORD(CTRL_BREAK_EVENT) else { return false }
    return true
}

/// Ctrl-C and Ctrl-Break while a child runs: counted (TRUE – this program goes on); closing the window, logging off and
/// shutting down keep the usual reaction (FALSE).
private func windowsInterruptHandler(_ event: DWORD) -> WindowsBool {
    guard event == DWORD(CTRL_C_EVENT) || event == DWORD(CTRL_BREAK_EVENT) else { return false }
    WindowsInterrupt.shared.received()
    return true
}
#endif
#endif
