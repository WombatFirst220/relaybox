import Foundation

/// One input event of the Windows console, as far as the cockpit cares – the Windows driver turns an `INPUT_RECORD` into
/// this (so the translation needs no Windows types and runs on every system). Mouse, focus and menu events don't become
/// one.
public enum ConsoleEvent: Equatable, Sendable {
    /// A key event: pressed (`down`) or released, with the UTF-16 unit it produced (0: none – Shift, Ctrl alone …). With
    /// `ENABLE_VIRTUAL_TERMINAL_INPUT` the console sends arrows and other keys as escape sequences, one unit per event.
    case key(down: Bool, unicode: UInt16)
    /// The window (screen buffer) changed its size.
    case resize
}

/// Turns console events into the bytes the cockpit reads on every system (`TerminalInput`), so the unchanged
/// `TerminalKey.decode` decodes them: UTF-16 units become UTF-8 bytes – a character outside the BMP (an emoji) comes as
/// two events (a surrogate pair) and is held back until its second half arrives. A pure function, testable everywhere.
public enum WindowsConsoleInput {
    /// What is held back between two events: the first half of a surrogate pair.
    public struct State: Equatable, Sendable {
        public var pendingHighSurrogate: UInt16?
        public init(pendingHighSurrogate: UInt16? = nil) {
            self.pendingHighSurrogate = pendingHighSurrogate
        }
    }

    /// The input of one event: key-up and events without a character produce nothing; a resize produces `.resize`
    /// (a held-back half stays held back); a character its UTF-8 bytes. A half of a surrogate pair without its other
    /// half becomes U+FFFD (never invalid UTF-8 for the decoder).
    public static func translate(_ event: ConsoleEvent, state: inout State) -> [TerminalInput] {
        switch event {
        case .resize:
            return [.resize]
        case .key(let down, let unit):
            guard down, unit != 0 else { return [] }
            var out: [TerminalInput] = []
            if UTF16.isLeadSurrogate(unit) {
                if state.pendingHighSurrogate != nil { out += bytes(of: replacement) }
                state.pendingHighSurrogate = unit
                return out
            }
            if UTF16.isTrailSurrogate(unit) {
                guard let high = state.pendingHighSurrogate else { return bytes(of: replacement) }
                state.pendingHighSurrogate = nil
                return bytes(of: String(decoding: [high, unit], as: UTF16.self))
            }
            if state.pendingHighSurrogate != nil {
                state.pendingHighSurrogate = nil
                out += bytes(of: replacement)
            }
            return out + bytes(of: String(decoding: [unit], as: UTF16.self))
        }
    }

    /// The console's input mode in the cockpit, written out (no dependence on how the SDK's macros are imported):
    /// `ENABLE_VIRTUAL_TERMINAL_INPUT` (0x0200, keys as escape sequences, bracketed paste) and `ENABLE_WINDOW_INPUT`
    /// (0x0008, a resize comes as an event) – without `ENABLE_PROCESSED_INPUT` (0x0001: Ctrl-C comes as the byte 0x03,
    /// not as a signal), `ENABLE_LINE_INPUT` (0x0002) and `ENABLE_ECHO_INPUT` (0x0004). Without
    /// `ENABLE_EXTENDED_FLAGS` the console keeps its own QuickEdit and Insert settings.
    public static let rawInputMode: UInt32 = 0x0200 | 0x0008
    /// The output mode in the cockpit: `ENABLE_PROCESSED_OUTPUT` (0x0001), `ENABLE_VIRTUAL_TERMINAL_PROCESSING`
    /// (0x0004) and `DISABLE_NEWLINE_AUTO_RETURN` (0x0008: wrapping at the end of a line waits as in a VT terminal, so
    /// the last column can be written without scrolling; a line feed then doesn't go back to the line start – the
    /// cockpit places every line itself with `ESC [ <Zeile>;1H`). Line wrap itself follows the cockpit's own escape
    /// sequences (`?7h`/`?7l`).
    public static let rawOutputMode: UInt32 = 0x0001 | 0x0004 | 0x0008
    /// The same without `DISABLE_NEWLINE_AUTO_RETURN`, for a console that doesn't know it.
    public static let rawOutputModeFallback: UInt32 = 0x0001 | 0x0004

    private static let replacement = "\u{FFFD}"

    private static func bytes(of text: String) -> [TerminalInput] {
        text.utf8.map { .byte($0) }
    }
}
