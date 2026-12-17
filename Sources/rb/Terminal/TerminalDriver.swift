import Foundation
import RelayboxCore

/// Everything the cockpit (`RelayboxTUI`) needs from the terminal, so the cockpit itself holds no system calls:
/// raw mode, window size, reading input, writing output and putting the terminal back when the program ends.
/// POSIX (macOS, Linux): `PosixTerminal`; Windows: `WindowsTerminal`. Writing may come from another thread (a progress
/// line while the pool loads), waking too (`wake`), so a driver is `Sendable`.
protocol TerminalDriver: AnyObject, Sendable {
    /// Both stdin and stdout are a terminal – otherwise the cockpit doesn't start (`rb` shows the status instead).
    var isInteractive: Bool { get }
    /// Raw mode on (keys come one by one, no echo, Ctrl-C as a byte), then the cockpit's screen
    /// (`TerminalSequences.enter`).
    func enterRaw()
    /// The terminal's own screen back (`TerminalSequences.leave`), then the mode the user had before `enterRaw`.
    func leaveRaw()
    /// The window size; 80 × 24 only when the terminal doesn't tell.
    func size() -> (cols: Int, rows: Int)
    /// `timeoutMs` nil: waits for the next input – a byte, a resized window, a `wake` or the end of input; nil means
    /// nothing usable (an interrupted wait). With a time limit: only the next byte of input (the rest of an escape
    /// sequence or a paste) if it arrives in time – nil when the time ran out; a resize or wake stays for the next wait.
    func read(timeoutMs: Int32?) -> TerminalInput?
    /// Writes `bytes` to the terminal as they are (no line end translation).
    func write(_ bytes: [UInt8])
    /// From the first call on, ending the program (also by a signal or closing the window) puts the terminal back.
    func installExitGuard()
    /// Wakes a waiting `read(timeoutMs: nil)` from another thread with `.wake` (something finished in the background).
    func wake()
}

/// The escape sequences around the cockpit's screen, the same on every system.
enum TerminalSequences {
    /// Alternate screen, cursor hidden, bracketed paste on (the terminal marks pasted text, so it can't run as key
    /// commands).
    static let enter: [UInt8] = Array("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?2004h".utf8)
    /// Bracketed paste off, line wrap on, cursor shown, normal screen, colours reset.
    static let leave: [UInt8] = Array("\u{1B}[?2004l\u{1B}[?7h\u{1B}[?25h\u{1B}[?1049l\u{1B}[0m".utf8)
}

enum TerminalDrivers {
    /// The driver for this system: `PosixTerminal` on macOS and Linux, `WindowsTerminal` (the console) under Windows.
    static func standard() -> TerminalDriver {
        #if os(Windows)
        return WindowsTerminal()
        #else
        return PosixTerminal()
        #endif
    }
}
