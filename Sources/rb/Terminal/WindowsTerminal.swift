import Foundation
import RelayboxCore
#if os(Windows)
import WinSDK
import ucrt

/// Process-wide state for the console's control handler and `atexit`, which can't capture any context: the modes before
/// `enterRaw`, while the cockpit's screen is shown. The handler runs on a thread of its own – a lock is fine there.
private final class WindowsTerminalGuard: @unchecked Sendable {
    static let shared = WindowsTerminalGuard()
    private let lock = NSLock()
    private var saved: (input: DWORD, output: DWORD)?
    private var installed = false

    func remember(input: DWORD, output: DWORD) {
        lock.lock()
        saved = (input, output)
        lock.unlock()
    }

    func forget() {
        lock.lock()
        saved = nil
        lock.unlock()
    }

    /// Once: from now on closing the window, Ctrl-Break, logging off, shutting down and the end of the program put the
    /// console back.
    func install() {
        lock.lock()
        let first = !installed
        installed = true
        lock.unlock()
        guard first else { return }
        _ = SetConsoleCtrlHandler(windowsTerminalCtrlHandler, true)
        atexit { WindowsTerminalGuard.shared.restore() }
    }

    /// The console's own screen and the modes the user had – only while the cockpit's screen is shown.
    func restore() {
        lock.lock()
        let modes = saved
        saved = nil
        lock.unlock()
        guard let modes else { return }
        if let output = WindowsTerminal.handle(STD_OUTPUT_HANDLE) {
            WindowsTerminal.writeAll(output, TerminalSequences.leave)
            _ = SetConsoleMode(output, modes.output)
        }
        if let input = WindowsTerminal.handle(STD_INPUT_HANDLE) { _ = SetConsoleMode(input, modes.input) }
    }
}

/// Closing the window (`CTRL_CLOSE_EVENT`), Ctrl-Break, logging off and shutting down: the console back first, then the
/// usual reaction (FALSE – the program ends). Ctrl-C never comes here in the cockpit: without `ENABLE_PROCESSED_INPUT` it
/// is the byte 0x03.
private func windowsTerminalCtrlHandler(_ event: DWORD) -> WindowsBool {
    switch event {
    case DWORD(CTRL_BREAK_EVENT), DWORD(CTRL_CLOSE_EVENT), DWORD(CTRL_LOGOFF_EVENT), DWORD(CTRL_SHUTDOWN_EVENT):
        WindowsTerminalGuard.shared.restore()
    default:
        break
    }
    return false
}

/// The cockpit's terminal under Windows: the console in raw mode (`WindowsConsoleInput.rawInputMode`/`rawOutputMode`,
/// the old modes come back in `leaveRaw`), input by `WaitForMultipleObjects` on the input handle and a wake event plus
/// `ReadConsoleInputW` – the events become bytes through `WindowsConsoleInput.translate`, so the unchanged
/// `TerminalKey.decode` reads them –, window size from `GetConsoleScreenBufferInfo` (`srWindow`), output by `WriteFile`
/// on the console handle (no line end translation). Code page 65001 and escape sequences are switched on for every
/// command by `Console.prepare()`.
/// [Spike RF-35 (i): conhost nimmt `ENABLE_VIRTUAL_TERMINAL_INPUT` an und meldet `?2004` nach dem Einschalten als an;
/// Vorabnahme von Hand in RF-47: Start, Pfeile, Tab, Umlaute im Formular, mehrzeiliges Einfügen, Größe ändern, `q` und
/// Fenster-Schließen]
final class WindowsTerminal: TerminalDriver, @unchecked Sendable {
    /// Wakes a waiting `read(timeoutMs: nil)` from another thread (auto-reset); nil when it couldn't be made – then
    /// only input wakes the cockpit.
    private let wakeEvent: HANDLE?
    /// The modes before `enterRaw` (only touched on the cockpit's thread).
    private var savedInput: DWORD = 0
    private var savedOutput: DWORD = 0
    /// Bytes already translated but not yet read (one console event may give several – a UTF-8 character, a repeat).
    private var pending: [UInt8] = []
    private var pendingStart = 0
    /// A resize that came while bytes were read with a time limit – it waits for the next `read(timeoutMs: nil)`.
    private var pendingResize = false
    private var inputState = WindowsConsoleInput.State()

    /// `KEY_EVENT` and `WINDOW_BUFFER_SIZE_EVENT`, written out.
    private static let keyEvent: WORD = 0x0001
    private static let windowBufferSizeEvent: WORD = 0x0004
    private static let waitObject0: DWORD = 0
    private static let infinite: DWORD = 0xFFFF_FFFF

    init() {
        wakeEvent = CreateEventW(nil, false, false, nil)
    }

    deinit {
        if let wakeEvent { CloseHandle(wakeEvent) }
    }

    static func handle(_ which: DWORD) -> HANDLE? {
        guard let handle = GetStdHandle(which), handle != INVALID_HANDLE_VALUE else { return nil }
        return handle
    }

    /// Writes all of `bytes` (`WriteFile` may take them in parts).
    static func writeAll(_ handle: HANDLE, _ bytes: [UInt8]) {
        bytes.withUnsafeBufferPointer { buffer in
            var offset = 0
            while offset < buffer.count {
                var written: DWORD = 0
                let ok = WriteFile(handle, buffer.baseAddress! + offset, DWORD(buffer.count - offset), &written, nil)
                guard ok, written > 0 else { return }
                offset += Int(written)
            }
        }
    }

    var isInteractive: Bool { Console.isTerminal(.stdin) && Console.isTerminal(.stdout) }

    func installExitGuard() {
        WindowsTerminalGuard.shared.install()
    }

    func enterRaw() {
        guard let input = Self.handle(STD_INPUT_HANDLE), let output = Self.handle(STD_OUTPUT_HANDLE) else { return }
        var inMode: DWORD = 0
        var outMode: DWORD = 0
        _ = GetConsoleMode(input, &inMode)
        _ = GetConsoleMode(output, &outMode)
        savedInput = inMode
        savedOutput = outMode
        WindowsTerminalGuard.shared.remember(input: inMode, output: outMode)
        _ = SetConsoleMode(input, DWORD(WindowsConsoleInput.rawInputMode))
        if !SetConsoleMode(output, DWORD(WindowsConsoleInput.rawOutputMode)) {
            _ = SetConsoleMode(output, DWORD(WindowsConsoleInput.rawOutputModeFallback))
        }
        // as TCSAFLUSH on POSIX: what was typed before doesn't run as key commands
        _ = FlushConsoleInputBuffer(input)
        pending.removeAll()
        pendingStart = 0
        pendingResize = false
        inputState = WindowsConsoleInput.State()
        write(TerminalSequences.enter)
    }

    func leaveRaw() {
        write(TerminalSequences.leave)
        if let input = Self.handle(STD_INPUT_HANDLE) {
            _ = SetConsoleMode(input, savedInput)
            _ = FlushConsoleInputBuffer(input)
        }
        if let output = Self.handle(STD_OUTPUT_HANDLE) { _ = SetConsoleMode(output, savedOutput) }
        WindowsTerminalGuard.shared.forget()
    }

    func size() -> (cols: Int, rows: Int) {
        var info = CONSOLE_SCREEN_BUFFER_INFO()
        if let output = Self.handle(STD_OUTPUT_HANDLE), GetConsoleScreenBufferInfo(output, &info) {
            let cols = Int(info.srWindow.Right) - Int(info.srWindow.Left) + 1
            let rows = Int(info.srWindow.Bottom) - Int(info.srWindow.Top) + 1
            if cols > 0, rows > 0 { return (cols, rows) }
        }
        return (80, 24)
    }

    func read(timeoutMs: Int32?) -> TerminalInput? {
        if let b = nextPendingByte() { return .byte(b) }
        guard let input = Self.handle(STD_INPUT_HANDLE) else { return .eof }
        guard let timeoutMs else { return waitForInput(input) }
        let deadline = GetTickCount64() + UInt64(max(0, timeoutMs))
        while true {
            let now = GetTickCount64()
            let left = deadline > now ? DWORD(truncatingIfNeeded: deadline - now) : 0
            guard WaitForSingleObject(input, left) == Self.waitObject0 else { return nil }
            guard readEvents(input) else { return .eof }
            if let b = nextPendingByte() { return .byte(b) }
            // only events without a character (key-up, mouse, a resize kept for later): wait for the rest of the time
            if GetTickCount64() >= deadline { return nil }
        }
    }

    /// Waits on the input and the wake event; input goes first (bytes, then a resize – over a wake, as on POSIX).
    private func waitForInput(_ input: HANDLE) -> TerminalInput? {
        while true {
            if pendingResize {
                pendingResize = false
                return .resize
            }
            var handles: [HANDLE?] = [input]
            if let wakeEvent { handles.append(wakeEvent) }
            let result = WaitForMultipleObjects(DWORD(handles.count), &handles, false, Self.infinite)
            if result == Self.waitObject0 + 1 { return .wake }
            guard result == Self.waitObject0 else { return .eof }  // WAIT_FAILED: no console to read from
            guard readEvents(input) else { return .eof }
            if let b = nextPendingByte() { return .byte(b) }
            // nothing usable yet (key-up, mouse, focus): a resize is answered at the top, else wait again
        }
    }

    /// Reads what the console holds (at most 128 events) and translates it; false when reading failed.
    private func readEvents(_ input: HANDLE) -> Bool {
        var records = [INPUT_RECORD](repeating: INPUT_RECORD(), count: 128)
        var count: DWORD = 0
        guard ReadConsoleInputW(input, &records, DWORD(records.count), &count) else { return false }
        for record in records.prefix(Int(count)) {
            let event: ConsoleEvent
            var times = 1
            switch record.EventType {
            case Self.keyEvent:
                let key = record.Event.KeyEvent
                event = .key(down: key.bKeyDown.boolValue, unicode: key.uChar.UnicodeChar)
                times = max(1, Int(key.wRepeatCount))  // a held key may come as one event with a count
            case Self.windowBufferSizeEvent:
                event = .resize
            default:
                continue
            }
            for _ in 0..<times {
                for item in WindowsConsoleInput.translate(event, state: &inputState) {
                    switch item {
                    case .byte(let b): pending.append(b)
                    case .resize: pendingResize = true
                    case .wake, .eof: break
                    }
                }
            }
        }
        return true
    }

    private func nextPendingByte() -> UInt8? {
        guard pendingStart < pending.count else { return nil }
        let b = pending[pendingStart]
        pendingStart += 1
        if pendingStart == pending.count {
            pending.removeAll(keepingCapacity: true)
            pendingStart = 0
        }
        return b
    }

    func write(_ bytes: [UInt8]) {
        guard let output = Self.handle(STD_OUTPUT_HANDLE) else { return }
        Self.writeAll(output, bytes)
    }

    func wake() {
        if let wakeEvent { _ = SetEvent(wakeEvent) }
    }
}
#endif
