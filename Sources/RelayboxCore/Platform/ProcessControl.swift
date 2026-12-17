import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(iOS)
/// The system calls `Shell.run` needs to end a child and to pass Ctrl-C on – the only place for them, so `Shell` itself
/// stays free of POSIX calls. POSIX (macOS, Linux): signals to the child and its process group, as Relaybox always did.
/// Windows: a first fallback over Foundation only (`Process.terminate()`, no Ctrl-C forwarding); the job object, which
/// also ends the child's helpers, comes with the Windows platform layer.
enum ProcessControl {
    /// Called right after the child started, before anything waits for it. POSIX: nothing – Foundation already starts
    /// the child in its own process group, which `withInterruptHandling` addresses.
    static func attachToKillGroup(_ child: Process) {}

    /// Ends `child` for good, also when it ignores the polite request or is stopped (SIGKILL works on a stopped process).
    static func forceKill(_ child: Process) {
        #if os(Windows)
        child.terminate()
        #else
        kill(child.processIdentifier, SIGKILL)
        #endif
    }

    /// The exit code `Shell.run` reports for a child it gave up waiting for (it was asked to end and didn't say so in
    /// time): POSIX SIGTERM (15), as before.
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
    static func withInterruptHandling<T>(child: Process, body: () -> T) -> (result: T, interrupted: Bool) {
        #if os(Windows)
        return (body(), false)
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
#endif
