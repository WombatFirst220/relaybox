import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
import WinSDK
#endif

#if !os(iOS)
/// The console of `rb`: whether a standard stream is a terminal, reading a line, preparing the console at start and
/// putting it back at the end. The only place for these system calls, so `rb` and the cockpit stay free of them
/// (`isatty` and friends). Windows: [Spike RF-35 (h): im Textmodus wird jedes `\n` zu `\r\n` – darum `_O_BINARY`;
/// (i): conhost nimmt die Escape-Folgen an, 24-Bit-Farbe bildet es auf die alten 16 Farben ab; Abnahme RF-47]
extension Console {
    /// One of the three standard streams.
    public enum Stream: Sendable, Hashable {
        case stdin, stdout, stderr
    }

    /// Prepares the console before a command runs – `RBMain` calls it first, for every command. POSIX: nothing to do –
    /// the terminal already speaks UTF-8 and understands escape sequences. Windows: remembers code pages and output
    /// modes (`restore()` puts them back), switches both code pages to UTF-8 (65001) and turns on escape sequences
    /// (`ENABLE_VIRTUAL_TERMINAL_PROCESSING`) for stdout and stderr where they are a console, and puts both into binary
    /// mode – the C runtime would otherwise write every `\n` as `\r\n` (into a file or pipe as well). Whether the
    /// escape sequences work says `virtualTerminalEnabled` afterwards.
    public static func prepare() {
        #if os(Windows)
        WindowsConsole.shared.prepare()
        #endif
    }

    /// Puts back what `prepare` changed (Windows: code pages and output modes); POSIX: nothing. `RBMain` calls it
    /// right before the program ends.
    public static func restore() {
        #if os(Windows)
        WindowsConsole.shared.restoreStart()
        #endif
    }

    /// Whether the console understands escape sequences (colours, clearing a line). POSIX: always – every terminal
    /// `rb` runs in does. Windows: only when `prepare` could turn them on (an old console host can't); before `prepare`
    /// false.
    public static var virtualTerminalEnabled: Bool {
        #if os(Windows)
        return WindowsConsole.shared.virtualTerminal
        #else
        return true
        #endif
    }

    /// What a started program may change in the console (Windows: code pages, input and output modes) – taken before
    /// an AI session, put back afterwards (`restore(_:)`), so a session that leaves the console in raw mode or another
    /// code page doesn't spoil `rb`. POSIX: empty – there the terminal keeps its own settings, as before.
    public struct State: Sendable {
        #if os(Windows)
        let outputCodePage: UInt32
        let inputCodePage: UInt32
        let modes: [Stream: UInt32]
        #endif
    }

    /// The console's state now (see `State`).
    public static func saveState() -> State {
        #if os(Windows)
        return WindowsConsole.currentState()
        #else
        return State()
        #endif
    }

    /// Puts back a state taken with `saveState()`.
    public static func restore(_ state: State) {
        #if os(Windows)
        WindowsConsole.apply(state)
        #endif
    }

    /// The stream is a terminal (not a file, not a pipe). POSIX: `isatty`. Windows: the handle is a console
    /// (`GetConsoleMode` succeeds).
    public static func isTerminal(_ stream: Stream) -> Bool {
        #if os(Windows)
        guard let handle = WindowsConsole.handle(stream) else { return false }
        var mode: DWORD = 0
        return GetConsoleMode(handle, &mode)
        #else
        let fd: Int32
        switch stream {
        case .stdin: fd = STDIN_FILENO
        case .stdout: fd = STDOUT_FILENO
        case .stderr: fd = STDERR_FILENO
        }
        return isatty(fd) != 0
        #endif
    }

    /// One line from stdin without its line end; nil at the end of input (no terminal, closed pipe). Windows: from a
    /// console the line is read as UTF-16 (`ReadConsoleW`) – reading bytes under code page 65001 loses umlauts there;
    /// Ctrl-Z at the start of the line is the end of input, as in the console. From a file or pipe as on POSIX.
    public static func readLine() -> String? {
        #if os(Windows)
        if let handle = WindowsConsole.handle(.stdin), isTerminal(.stdin) {
            return WindowsConsole.readLine(handle)
        }
        #endif
        return Swift.readLine()
    }
}

/// Sentences about the console that `rb` says on its own.
public enum ConsoleNotice {
    /// Said once on stderr when the cockpit would start but none of the three standard streams is a console – Windows
    /// only (Git Bash without a pseudo console hands `rb` pipes). nil everywhere else.
    public static func notATerminal(stdin: Bool, stdout: Bool, stderr: Bool, style: PathStyle = .current) -> String? {
        guard style == .windows, !stdin, !stdout, !stderr else { return nil }
        return "Hinweis: Dieses Fenster meldet sich nicht als Terminal – das Cockpit startet in Windows Terminal, "
            + "PowerShell oder der Eingabeaufforderung."
    }

    /// The same for this process (asks the three streams).
    public static var notATerminalHere: String? {
        notATerminal(stdin: Console.isTerminal(.stdin), stdout: Console.isTerminal(.stdout),
                     stderr: Console.isTerminal(.stderr))
    }
}

/// Decoding of what `ReadConsoleW` delivers, as a pure function (testable on every system).
enum ConsoleLine {
    /// The line in `units` (UTF-16, as read from the console) without its line end (`\r\n`, `\n` or `\r`); nil for the
    /// end of input – nothing read, or Ctrl-Z (0x1A) as the first character.
    static func decode(_ units: [UInt16]) -> String? {
        guard let first = units.first, first != 0x1A else { return nil }
        var end = units.count
        while end > 0, units[end - 1] == 0x0A || units[end - 1] == 0x0D { end -= 1 }
        return String(decoding: units[0..<end], as: UTF16.self)
    }
}

#if os(Windows)
/// The Windows console: the state `prepare` found (to put it back at the end) and whether escape sequences work.
final class WindowsConsole: @unchecked Sendable {
    static let shared = WindowsConsole()
    private let lock = NSLock()
    private var start: Console.State?
    private var vt = false

    /// UTF-8 as code page (`CP_UTF8`) and the output mode bit for escape sequences – written out, so nothing depends on
    /// how the SDK's macros are imported.
    static let utf8CodePage: UINT = 65001
    static let virtualTerminalProcessing: DWORD = 0x0004
    /// `_O_BINARY` of the C runtime: no line end translation on the descriptor.
    static let binaryMode: Int32 = 0x8000

    var virtualTerminal: Bool {
        lock.lock()
        defer { lock.unlock() }
        return vt
    }

    func prepare() {
        lock.lock()
        defer { lock.unlock() }
        guard start == nil else { return }
        start = WindowsConsole.currentState()
        // stdout and stderr byte for byte, like on POSIX: `\n` stays `\n` (a console takes it as a new line all the
        // same). Not put back at the end – nothing is written after `restore()`. stdin stays in text mode, so a line
        // read from a pipe loses its `\r`.
        fflush(nil)
        _ = _setmode(1, WindowsConsole.binaryMode)
        _ = _setmode(2, WindowsConsole.binaryMode)
        _ = SetConsoleOutputCP(WindowsConsole.utf8CodePage)
        _ = SetConsoleCP(WindowsConsole.utf8CodePage)
        var anyConsole = false
        var allOn = true
        for stream in [Console.Stream.stdout, .stderr] {
            guard let handle = WindowsConsole.handle(stream) else { continue }
            var mode: DWORD = 0
            guard GetConsoleMode(handle, &mode) else { continue }  // a file or pipe: no escape sequences go there anyway
            anyConsole = true
            if mode & WindowsConsole.virtualTerminalProcessing == 0,
               !SetConsoleMode(handle, mode | WindowsConsole.virtualTerminalProcessing) {
                allOn = false
            }
        }
        vt = anyConsole && allOn
    }

    func restoreStart() {
        lock.lock()
        let state = start
        start = nil
        lock.unlock()
        if let state { WindowsConsole.apply(state) }
    }

    /// The standard handle of `stream`; nil when there is none.
    static func handle(_ stream: Console.Stream) -> HANDLE? {
        let handle: HANDLE?
        switch stream {
        case .stdin: handle = GetStdHandle(STD_INPUT_HANDLE)
        case .stdout: handle = GetStdHandle(STD_OUTPUT_HANDLE)
        case .stderr: handle = GetStdHandle(STD_ERROR_HANDLE)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    static func currentState() -> Console.State {
        var modes: [Console.Stream: UInt32] = [:]
        for stream in [Console.Stream.stdin, .stdout, .stderr] {
            guard let handle = handle(stream) else { continue }
            var mode: DWORD = 0
            if GetConsoleMode(handle, &mode) { modes[stream] = UInt32(mode) }
        }
        return Console.State(outputCodePage: UInt32(GetConsoleOutputCP()), inputCodePage: UInt32(GetConsoleCP()), modes: modes)
    }

    static func apply(_ state: Console.State) {
        // 0: there was no console to ask
        if state.outputCodePage != 0 { _ = SetConsoleOutputCP(UINT(state.outputCodePage)) }
        if state.inputCodePage != 0 { _ = SetConsoleCP(UINT(state.inputCodePage)) }
        for (stream, mode) in state.modes {
            if let handle = handle(stream) { _ = SetConsoleMode(handle, DWORD(mode)) }
        }
    }

    /// One line from the console as UTF-16 (`ReadConsoleW`), up to and with its line end.
    static func readLine(_ handle: HANDLE) -> String? {
        var units: [UInt16] = []
        var buffer = [UInt16](repeating: 0, count: 512)
        while true {
            var read: DWORD = 0
            let ok = buffer.withUnsafeMutableBufferPointer { raw -> Bool in
                ReadConsoleW(handle, raw.baseAddress, DWORD(raw.count), &read, nil)
            }
            guard ok, read > 0 else { break }
            units.append(contentsOf: buffer[0..<Int(read)])
            if units.last == 0x0A || units.first == 0x1A { break }
        }
        return ConsoleLine.decode(units)
    }
}
#endif
#endif
