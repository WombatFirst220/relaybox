import Foundation

/// A key press decoded from the raw bytes of a terminal in raw mode.
public enum TerminalKey: Equatable, Sendable {
    case up, down, left, right, enter, tab, escape, backspace, ctrlC
    case char(Character)

    /// Decodes one key press. `first` is the byte already read; `next` returns the following byte if one arrives
    /// shortly (nil otherwise). Returns nil for input that must be ignored: unknown escape sequences (Delete, Home,
    /// End, PgUp/PgDn, Shift-Tab, F-keys …) and Alt+key – they are consumed whole, so none of their bytes can leak
    /// out as single-key commands, and none of them counts as Escape (which would quit or close a form).
    public static func decode(first: UInt8, next: () -> UInt8?) -> TerminalKey? {
        switch first {
        case 3: return .ctrlC
        case 9: return .tab
        case 10, 13: return .enter
        case 127, 8: return .backspace
        case 27: return decodeEscape(next: next)
        case 0..<32: return nil
        default: return decodeUTF8(first: first, next: next)
        }
    }

    private static func decodeEscape(next: () -> UInt8?) -> TerminalKey? {
        guard let b = next() else { return .escape }  // a lone ESC is the Escape key
        switch b {
        case UInt8(ascii: "["):
            // CSI: parameter/intermediate bytes, then one final byte in 0x40–0x7E (e.g. ESC [ 1 ; 5 D, ESC [ 3 ~)
            var count = 0
            while count < 32, let c = next() {
                if (0x40...0x7E).contains(c) { return arrow(c) }
                count += 1
            }
            return nil
        case UInt8(ascii: "O"):
            // SS3 (application cursor keys): ESC O A …
            return next().flatMap(arrow)
        case 27:
            return .escape
        default:
            // ESC + printable byte is Alt+key: ignored (and not Escape plus a stray key)
            if b >= 0xC0 { _ = decodeUTF8(first: b, next: next) }
            return nil
        }
    }

    private static func arrow(_ final: UInt8) -> TerminalKey? {
        switch final {
        case UInt8(ascii: "A"): .up
        case UInt8(ascii: "B"): .down
        case UInt8(ascii: "C"): .right
        case UInt8(ascii: "D"): .left
        default: nil
        }
    }

    private static func decodeUTF8(first: UInt8, next: () -> UInt8?) -> TerminalKey? {
        var bytes = [first]
        if first >= 0xC0 {
            let extra = (first & 0xE0) == 0xC0 ? 1 : ((first & 0xF0) == 0xE0 ? 2 : 3)
            for _ in 0..<extra {
                guard let b = next() else { break }
                bytes.append(b)
            }
        }
        if let s = String(bytes: bytes, encoding: .utf8), let ch = s.first { return .char(ch) }
        return nil
    }
}

/// Scrolling of a list that is taller than its pane.
public enum ScrollWindow {
    /// The first visible row so that `selected` stays visible, moving as little as possible from `current`.
    public static func offset(current: Int, selected: Int, count: Int, visible: Int) -> Int {
        guard visible > 0, count > visible else { return 0 }
        let sel = min(max(0, selected), count - 1)
        var off = min(max(0, current), count - visible)
        if sel < off { off = sel }
        if sel >= off + visible { off = sel - visible + 1 }
        return off
    }
}

/// Splits a command line like a shell would: whitespace separates words, '…' and "…" group them (quotes are not
/// part of the word), a backslash escapes the next character (inside "…" only \" and \\).
public enum ShellWords {
    /// Splits like a shell. An apostrophe that is never closed counts as a normal character
    /// (`neu geht's nicht` keeps it); an unclosed `"` groups the rest of the line.
    public static func split(_ line: String) -> [String] {
        split(line, literal: [])
    }

    private static func split(_ line: String, literal: Set<Character>) -> [String] {
        var words: [String] = []
        var current = ""
        var inWord = false
        var quote: Character?
        var escaped = false
        for ch in line {
            if escaped {
                if quote == "\"", ch != "\"", ch != "\\" { current.append("\\") }
                current.append(ch)
                escaped = false
                continue
            }
            switch (quote, ch) {
            case (nil, "\\"), ("\"", "\\"):
                escaped = true
                inWord = true
            case (nil, "'") where !literal.contains("'"), (nil, "\"") where !literal.contains("\""):
                quote = ch
                inWord = true
            case ("'", "'"), ("\"", "\""):
                quote = nil
            case (nil, _) where ch.isWhitespace:
                if inWord { words.append(current); current = ""; inWord = false }
            default:
                current.append(ch)
                inWord = true
            }
        }
        // an apostrophe that never closes is part of the text (German: geht's); an open " still takes the rest
        if quote == "'" { return split(line, literal: literal.union(["'"])) }
        if escaped { current.append("\\") }
        if inWord { words.append(current) }
        return words
    }
}
