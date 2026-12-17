import Foundation

/// What a terminal driver of the cockpit delivers (`TerminalDriver.read` in `rb`): one byte of input, the window was
/// resized, something finished in the background and the screen is to be drawn anew (`wake`), or the input ended.
/// Here in the core, so platform-neutral input translation (e.g. of Windows console events) can be tested everywhere.
public enum TerminalInput: Equatable, Sendable {
    case byte(UInt8)
    case resize
    case wake
    case eof
}

/// A key press decoded from the raw bytes of a terminal in raw mode.
public enum TerminalKey: Equatable, Sendable {
    case up, down, left, right, enter, tab, escape, backspace, ctrlC
    /// Page Up / Page Down, Home (Pos1) / End: moving through long lists.
    case pageUp, pageDown, home, end
    /// Ctrl-U: empties the active input field (as in a shell).
    case clearLine
    case char(Character)
    /// Text the terminal marked as pasted (bracketed paste, `ESC [ 200 ~` … `ESC [ 201 ~`); line ends are `\n`.
    /// It is text for an input field, never a series of key commands.
    case paste(String)

    /// Upper bound for one pasted text. Bytes beyond it are read and dropped (so they can't turn into key commands).
    public static let maxPasteBytes = 1 << 20

    /// Decodes one key press. `first` is the byte already read; `next` returns the following byte if one arrives
    /// shortly (nil otherwise). Returns nil for input that must be ignored: unknown escape sequences (Delete, Insert,
    /// Shift-Tab, F-keys …) and Alt+key – they are consumed whole, so none of their bytes can leak
    /// out as single-key commands, and none of them counts as Escape (which would leave a field, close a form or step back).
    /// `nextBlocking` reads the body of a bracketed paste and may wait longer than `next` (large pastes arrive in
    /// chunks); without it `next` is used.
    public static func decode(first: UInt8, next: () -> UInt8?, nextBlocking: (() -> UInt8?)? = nil) -> TerminalKey? {
        switch first {
        case 3: return .ctrlC
        case 9: return .tab
        case 10, 13: return .enter
        case 127, 8: return .backspace
        case 21: return .clearLine
        case 27:
            if let nextBlocking { return decodeEscape(next: next, nextBlocking: nextBlocking) }
            return decodeEscape(next: next, nextBlocking: next)
        case 0..<32: return nil
        default: return decodeUTF8(first: first, next: next)
        }
    }

    /// Text of pasted bytes: UTF-8 (invalid bytes become U+FFFD), `\r\n` and `\r` become `\n`.
    public static func pasteText(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    /// Pasted text prepared for an input field: every control character (also tab, ESC, DEL) becomes one space;
    /// line breaks stay only when `multiline` (they become a space otherwise).
    public static func fieldText(_ text: String, multiline: Bool) -> String {
        var out = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if scalar == "\n" && multiline { out.append(scalar); continue }
            let v = scalar.value
            out.append(v < 0x20 || (0x7F...0x9F).contains(v) ? " " : scalar)
        }
        return String(out)
    }

    private static func decodeEscape(next: () -> UInt8?, nextBlocking: () -> UInt8?) -> TerminalKey? {
        guard let b = next() else { return .escape }  // a lone ESC is the Escape key
        switch b {
        case UInt8(ascii: "["):
            // CSI: parameter/intermediate bytes, then one final byte in 0x40–0x7E (e.g. ESC [ 1 ; 5 D, ESC [ 3 ~)
            var params: [UInt8] = []
            while params.count < 32, let c = next() {
                if (0x40...0x7E).contains(c) {
                    if c == UInt8(ascii: "~") {
                        if params == Array("200".utf8) { return readPaste(next: nextBlocking) }
                        return tildeKey(params)
                    }
                    return arrow(c)
                }
                params.append(c)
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

    /// Reads a bracketed paste up to its end marker `ESC [ 201 ~` (or until no more bytes come).
    private static func readPaste(next: () -> UInt8?) -> TerminalKey {
        let end: [UInt8] = [27] + Array("[201~".utf8)
        let keep = maxPasteBytes + end.count
        var bytes: [UInt8] = []
        var tail: [UInt8] = []  // the last bytes read, to spot the end marker also once `bytes` is full
        while let b = next() {
            tail.append(b)
            if tail.count > end.count { tail.removeFirst() }
            if tail == end {
                // the marker's first bytes went into `bytes` (the final "~" did not)
                if bytes.count < keep { bytes.removeLast(min(end.count - 1, bytes.count)) }
                break
            }
            if bytes.count < keep { bytes.append(b) }
        }
        if bytes.count > maxPasteBytes { bytes.removeLast(bytes.count - maxPasteBytes) }
        return .paste(pasteText(bytes))
    }

    /// Final byte of `ESC [ … X` or `ESC O X` (modifiers in the parameters don't matter): arrows, Home (`H`), End (`F`).
    private static func arrow(_ final: UInt8) -> TerminalKey? {
        switch final {
        case UInt8(ascii: "A"): .up
        case UInt8(ascii: "B"): .down
        case UInt8(ascii: "C"): .right
        case UInt8(ascii: "D"): .left
        case UInt8(ascii: "H"): .home
        case UInt8(ascii: "F"): .end
        default: nil
        }
    }

    /// `ESC [ n ~` (with an optional `;modifier`): 5/6 Page Up/Down, 1/7 Home, 4/8 End; every other number (3 Delete,
    /// 2 Insert, F-keys …) is ignored.
    private static func tildeKey(_ params: [UInt8]) -> TerminalKey? {
        let number = params.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false).first.map(Array.init) ?? []
        switch String(decoding: number, as: UTF8.self) {
        case "5": return .pageUp
        case "6": return .pageDown
        case "1", "7": return .home
        case "4", "8": return .end
        default: return nil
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

/// Text from the pool, git, `gh` or an AI made safe for the terminal: control characters (C0 U+0000–U+001F, DEL
/// U+007F, C1 U+0080–U+009F) could set the window title, clear the screen or overwrite the clipboard (OSC 52).
/// Each becomes one space; everything visible (umlauts, dashes, emoji) stays as it is. Relaybox's own color codes
/// are added after this, never passed through it.
public enum TerminalText {
    /// A one-line field (title, name, criterion, attachment, message): every control character becomes a space.
    public static func line(_ s: String) -> String { clean(s, keepBreaks: false) }

    /// A multi-line field (description, note, review output): like `line`, but `\n` and `\t` stay.
    public static func block(_ s: String) -> String { clean(s, keepBreaks: true) }

    private static func isControl(_ v: UInt32) -> Bool { v < 0x20 || (0x7F...0x9F).contains(v) }

    private static func clean(_ s: String, keepBreaks: Bool) -> String {
        guard s.unicodeScalars.contains(where: { isControl($0.value) }) else { return s }
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars {
            if keepBreaks, scalar == "\n" || scalar == "\t" { out.append(scalar); continue }
            out.append(isControl(scalar.value) ? " " : scalar)
        }
        return String(out)
    }
}

/// Widths in terminal columns (not characters): East Asian wide characters and emoji take 2 columns; combining marks,
/// variation selectors and zero-width joiners take none. Tables of our own (no `wcwidth`, no ICU), so macOS and Linux
/// agree. Terminals differ for some emoji – this is the common case.
extension TerminalText {
    /// Columns of plain text (no colour codes).
    public static func width(_ s: String) -> Int {
        s.reduce(0) { $0 + width(of: $1) }
    }

    /// Columns of one grapheme cluster: the sum of its scalars, at most 2; with the emoji selector U+FE0F always 2.
    public static func width(of ch: Character) -> Int {
        var sum = 0
        for scalar in ch.unicodeScalars {
            if scalar.value == 0xFE0F { return 2 }
            sum += scalarWidth(scalar)
        }
        return min(2, sum)
    }

    private static let wideRanges: [ClosedRange<UInt32>] = [
        0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
        0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1FAFF, 0x20000...0x3FFFD
    ]

    private static func scalarWidth(_ scalar: Unicode.Scalar) -> Int {
        let v = scalar.value
        if (0xFE00...0xFE0F).contains(v) || (0x200B...0x200D).contains(v) { return 0 }
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format: return 0
        default: break
        }
        return wideRanges.contains { $0.contains(v) } ? 2 : 1
    }

    /// The longest start of `s` that fits into `width` columns (a wide character is never halved).
    public static func prefix(_ s: String, width: Int) -> String {
        var out = ""
        var used = 0
        for ch in s {
            let w = Self.width(of: ch)
            if used + w > width { break }
            out.append(ch)
            used += w
        }
        return out
    }

    /// The longest end of `s` that fits into `width` columns (a wide character is never halved).
    public static func suffix(_ s: String, width: Int) -> String {
        var out: [Character] = []
        var used = 0
        for ch in s.reversed() {
            let w = Self.width(of: ch)
            if used + w > width { break }
            out.append(ch)
            used += w
        }
        return String(out.reversed())
    }

    /// Plain text (no colour codes) cut to `width` columns – with `ellipsis` cut text ends with „…“. With a `fill`
    /// the result is exactly `width` columns: shorter text is filled up with it, and where a wide character doesn't fit
    /// any more, `fill` takes its place. Without one (`fill: nil`) it is at most `width` columns.
    public static func fit(_ s: String, width: Int, fill: Character? = " ", ellipsis: Bool = true) -> String {
        guard width > 0 else { return "" }
        let full = self.width(s)
        func filled(_ text: String, used: Int) -> String {
            guard let fill else { return text }
            return text + String(repeating: fill, count: max(0, width - used))
        }
        if full <= width { return filled(s, used: full) }
        let head = prefix(s, width: ellipsis ? width - 1 : width)
        let body = ellipsis ? head + "…" : head
        return filled(body, used: self.width(body))
    }

    /// `s` and then `tail` in at most `width` columns: when both don't fit, `s` is cut (ending with „…“) and `tail`
    /// stays whole – for a question whose keys must stay visible („… Trotzdem starten? [j/N]“). Only when `tail` alone
    /// is too wide is it cut itself.
    public static func fit(_ s: String, keeping tail: String, width: Int) -> String {
        guard width > 0 else { return "" }
        let tailWidth = self.width(tail)
        if self.width(s) + tailWidth <= width { return s + tail }
        guard tailWidth < width else { return fit(tail, width: width, fill: nil) }
        return fit(s, width: width - tailWidth, fill: nil) + tail
    }

    /// `s` broken into lines of at most `width` columns: at spaces (runs of spaces and tabs count as one), a word
    /// longer than a line is cut hard (a wide character is never halved), every `\n` starts a new line (an empty line
    /// stays empty). Empty input gives no lines.
    public static func wrap(_ s: String, width: Int) -> [String] {
        guard !s.isEmpty else { return [] }
        let width = max(1, width)
        var out: [String] = []
        for paragraph in s.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = ""
            var used = 0
            for word in paragraph.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                var rest = String(word)
                var w = self.width(rest)
                if used > 0, used + 1 + w <= width {
                    line += " " + rest
                    used += 1 + w
                    continue
                }
                if used > 0 { out.append(line); line = ""; used = 0 }
                while w > width {
                    var head = prefix(rest, width: width)
                    if head.isEmpty { head = String(rest.first!) }  // a wide character in a one-column line
                    out.append(head)
                    rest.removeFirst(head.count)
                    w = self.width(rest)
                }
                line = rest
                used = w
            }
            out.append(line)
        }
        return out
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

/// Whether terminal output may be coloured at all (before asking whether the stream is a terminal).
/// Conventions: `NO_COLOR` set to a non-empty value turns colour off (an empty `NO_COLOR` does not, see
/// no-color.org); `TERM=dumb` turns it off as well. `rb` and the cockpit both ask here.
public enum TerminalColor {
    public static func allowed(environment: [String: String]) -> Bool {
        if let noColor = environment["NO_COLOR"], !noColor.isEmpty { return false }
        if environment["TERM"] == "dumb" { return false }
        return true
    }

    /// Whether `rb` colours a stream: colour is `allowed`, the stream is a terminal, and the console understands escape
    /// sequences – POSIX always; Windows only when `Console.prepare` could turn them on (`vtEnabled`), otherwise the
    /// sequences would stand as text in an old console window.
    public static func usable(environment: [String: String], isTerminal: Bool, platform: PathStyle = .current,
                              vtEnabled: Bool = Console.virtualTerminalEnabled) -> Bool {
        guard allowed(environment: environment), isTerminal else { return false }
        return platform == .posix || vtEnabled
    }
}

/// How many colours the cockpit uses, decided once at start.
/// - `full`: its own 24-bit palette – only when `COLORTERM` says the terminal can (`truecolor` or `24bit`).
/// - `basic`: the 16 ANSI colours without own backgrounds (selection and bars in inverse video) – every other terminal,
///   also over SSH, where `COLORTERM` is often not passed on.
/// - `none`: only bold and inverse – when colour is not allowed (`TerminalColor.allowed`: `NO_COLOR`, `TERM=dumb`).
/// Windows (`platform: .windows`): `full` when `Console.prepare` could turn on escape sequences (`vtEnabled` – Windows
/// Terminal and the console host of Windows 10/11 show 24-bit colour; `COLORTERM` is rarely set there), otherwise `none`
/// (the sequences would stand as text). `NO_COLOR` and `TERM=dumb` count there as well.
public enum TerminalColorMode: Equatable, Sendable {
    case full, basic, none

    public static func detect(environment: [String: String], platform: PathStyle = .current,
                              vtEnabled: Bool = Console.virtualTerminalEnabled) -> TerminalColorMode {
        guard TerminalColor.allowed(environment: environment) else { return .none }
        if platform == .windows { return vtEnabled ? .full : .none }
        let colorTerm = (environment["COLORTERM"] ?? "").lowercased()
        if colorTerm.contains("truecolor") || colorTerm.contains("24bit") { return .full }
        return .basic
    }
}

/// The key bar at the bottom of the cockpit: the keys of the active pane on the left, the always-needed keys
/// (help, quit) on the right.
public enum KeyBar {
    /// One line of exactly `width` characters. `right` (entries two spaces apart) is right-aligned and always shown;
    /// of `left` (after one leading space, two spaces apart) only as many entries as fit in their order, each whole or
    /// not at all, with at least two spaces before `right`. If even `right` doesn't fit, its first entries are dropped
    /// (the last one, „quit“, stays as long as possible) and finally it is cut.
    public static func fit(left: [String], right: [String], width: Int) -> String {
        guard width > 0 else { return "" }
        var rightEntries = right
        var rightText = rightEntries.joined(separator: "  ")
        while rightText.count > width, rightEntries.count > 1 {
            rightEntries.removeFirst()
            rightText = rightEntries.joined(separator: "  ")
        }
        if rightText.count > width { rightText = String(rightText.prefix(width)) }
        let room = width - rightText.count - (rightText.isEmpty ? 0 : 2)  // two spaces before the right part
        var leftText = ""
        for entry in left {
            let candidate = leftText.isEmpty ? " \(entry)" : "\(leftText)  \(entry)"
            if candidate.count > room { break }
            leftText = candidate
        }
        return leftText + String(repeating: " ", count: max(0, width - leftText.count - rightText.count)) + rightText
    }
}

/// The note „Filter „…““ in a pane header of the cockpit.
public enum FilterLabel {
    /// `before` + „Filter „<filter>““ + `after` in at most `width` columns: if it is too long, the filter text is
    /// shortened with „…“ (at least one character of it stays). nil if even that doesn't fit.
    public static func fit(before: String, filter: String, after: String, width: Int) -> String? {
        let full = "\(before)Filter „\(filter)“\(after)"
        if TerminalText.width(full) <= width { return full }
        let fixed = TerminalText.width(before) + "Filter „…“".count + TerminalText.width(after)
        let keep = width - fixed
        let head = TerminalText.prefix(filter, width: keep)
        guard keep >= 1, !head.isEmpty, keep < TerminalText.width(filter) else { return nil }
        return "\(before)Filter „\(head)…“\(after)"
    }
}
