import Foundation
import RelayboxCore
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if !os(Windows)
/// Process-wide terminal state for signal handlers, which can't capture any context.
private enum TerminalGuard {
    nonisolated(unsafe) static var saved = termios()
    nonisolated(unsafe) static var rawActive = false
    nonisolated(unsafe) static var wakeReadFD: Int32 = -1
    nonisolated(unsafe) static var wakeWriteFD: Int32 = -1
    nonisolated(unsafe) static var installed = false
    /// What goes through the wake pipe: the window was resized / a shared backlog was fetched or carried (RF-25).
    static let resizeByte: UInt8 = 1
    static let backlogByte: UInt8 = 2

    /// Wakes the key loop from another thread: something finished in the background, draw anew.
    static func wake() {
        guard wakeWriteFD >= 0 else { return }
        var b = backlogByte
        _ = posixWrite(wakeWriteFD, &b, 1)
    }
    /// Ends bracketed paste, leaves the alternate screen, shows the cursor, resets colors (prepared up front: no
    /// allocation in a handler).
    nonisolated(unsafe) static var restoreBytes: [UInt8] = TerminalSequences.leave

    /// Puts the terminal back the way the user had it (raw mode off, normal screen).
    static func restore() {
        guard rawActive else { return }
        rawActive = false
        _ = restoreBytes.withUnsafeBufferPointer { posixWrite(STDOUT_FILENO, $0.baseAddress, $0.count) }
        tcsetattr(STDIN_FILENO, TCSANOW, &saved)
    }

    /// TERM/HUP/INT/QUIT restore the terminal, then end the process as the signal would have;
    /// WINCH (window resized) wakes the key loop through a pipe so the screen is redrawn at once.
    static func install() {
        guard !installed else { return }
        installed = true
        var fds: [Int32] = [-1, -1]
        if pipe(&fds) == 0 {
            for fd in fds { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
            wakeReadFD = fds[0]
            wakeWriteFD = fds[1]
        }
        for sig in [SIGTERM, SIGHUP, SIGINT, SIGQUIT] { signal(sig, tuiTerminateHandler) }
        signal(SIGWINCH, tuiResizeHandler)
        atexit { TerminalGuard.restore() }
    }
}

private func tuiTerminateHandler(_ sig: Int32) {
    TerminalGuard.restore()
    signal(sig, SIG_DFL)
    raise(sig)
}

private func tuiResizeHandler(_ sig: Int32) {
    var b: UInt8 = TerminalGuard.resizeByte
    _ = posixWrite(TerminalGuard.wakeWriteFD, &b, 1)
}

/// The system's `write`/`read` under names that the driver's own `write`/`read` don't hide.
private func posixWrite(_ fd: Int32, _ buffer: UnsafeRawPointer?, _ count: Int) -> Int {
    write(fd, buffer, count)
}

private func posixRead(_ fd: Int32, _ buffer: UnsafeMutableRawPointer?, _ count: Int) -> Int {
    read(fd, buffer, count)
}

/// The cockpit's terminal on macOS and Linux: termios raw mode, `poll` on stdin and a wake pipe (fed by SIGWINCH
/// and `wake`), window size by `ioctl(TIOCGWINSZ)`, `write` on stdout.
final class PosixTerminal: TerminalDriver, @unchecked Sendable {
    /// The mode before `enterRaw` (read anew at every `enterRaw`; only touched on the cockpit's thread).
    private var origTermios = termios()

    var isInteractive: Bool { Console.isTerminal(.stdin) && Console.isTerminal(.stdout) }

    func installExitGuard() {
        TerminalGuard.install()
    }

    func enterRaw() {
        tcgetattr(STDIN_FILENO, &origTermios)
        var raw = origTermios
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        withUnsafeMutablePointer(to: &raw.c_cc) { ptr in
            ptr.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                cc[Int(VMIN)] = 1; cc[Int(VTIME)] = 0
            }
        }
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &raw)
        TerminalGuard.saved = origTermios
        TerminalGuard.rawActive = true
        write(TerminalSequences.enter)
    }

    func leaveRaw() {
        write(TerminalSequences.leave)
        tcsetattr(STDIN_FILENO, TCSAFLUSH, &origTermios)
        TerminalGuard.rawActive = false
    }

    func size() -> (cols: Int, rows: Int) {
        var ws = winsize()
        if ioctl(STDOUT_FILENO, UInt(TIOCGWINSZ), &ws) == 0, ws.ws_col > 0, ws.ws_row > 0 {
            return (Int(ws.ws_col), Int(ws.ws_row))
        }
        return (80, 24)
    }

    func read(timeoutMs: Int32?) -> TerminalInput? {
        guard let timeoutMs else { return waitForInput() }
        var fds = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        guard poll(&fds, 1, timeoutMs) > 0 else { return nil }
        var b: UInt8 = 0
        switch posixRead(STDIN_FILENO, &b, 1) {
        case 1: return .byte(b)
        case 0: return .eof
        default: return nil
        }
    }

    /// Waits on stdin and the wake pipe; the pipe goes first (a resize among its bytes wins over a wake).
    private func waitForInput() -> TerminalInput? {
        var fds = [
            pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0),
            pollfd(fd: TerminalGuard.wakeReadFD, events: Int16(POLLIN), revents: 0)
        ]
        if poll(&fds, nfds_t(fds.count), -1) < 0 {
            return errno == EINTR ? nil : .eof
        }
        if fds[1].revents & Int16(POLLIN) != 0 {
            var drain = [UInt8](repeating: 0, count: 64)
            var resized = false
            while true {
                let n = posixRead(TerminalGuard.wakeReadFD, &drain, drain.count)
                guard n > 0 else { break }
                if drain[0..<n].contains(TerminalGuard.resizeByte) { resized = true }
            }
            return resized ? .resize : .wake
        }
        guard fds[0].revents != 0 else { return nil }
        var b: UInt8 = 0
        let n = posixRead(STDIN_FILENO, &b, 1)
        if n == 0 { return .eof }
        if n < 0 { return errno == EINTR || errno == EAGAIN ? nil : .eof }
        return .byte(b)
    }

    func write(_ bytes: [UInt8]) {
        _ = bytes.withUnsafeBufferPointer { posixWrite(STDOUT_FILENO, $0.baseAddress, $0.count) }
    }

    func wake() {
        TerminalGuard.wake()
    }
}
#endif
