import Foundation
import XCTest
@testable import RelayboxCore

final class TerminalKeyTests: XCTestCase {
    /// Decodes `bytes` as one key press and returns it plus how many bytes were left unread.
    private func decode(_ bytes: [UInt8]) -> (TerminalKey?, Int) {
        var pos = 1
        let key = TerminalKey.decode(first: bytes[0]) {
            guard pos < bytes.count else { return nil }
            defer { pos += 1 }
            return bytes[pos]
        }
        return (key, bytes.count - pos)
    }

    private func esc(_ s: String) -> [UInt8] { [27] + Array(s.utf8) }

    func testAQuestionKeepsItsKeysInANarrowLine() {
        let sentence = "V-1 ist bei Anna Beispiel in Arbeit (seit 17.12.)."
        let tail = " Trotzdem starten? [j/N]"
        XCTAssertEqual(TerminalText.fit(sentence, keeping: tail, width: 100), sentence + tail)
        let narrow = TerminalText.fit(sentence, keeping: tail, width: 57)  // 60 columns minus mark and margins
        XCTAssertEqual(TerminalText.width(narrow), 57)
        XCTAssertTrue(narrow.hasSuffix("… Trotzdem starten? [j/N]"), narrow)
        XCTAssertTrue(narrow.hasPrefix("V-1 ist bei Anna"), narrow)
        XCTAssertEqual(TerminalText.fit(sentence, keeping: tail, width: 10), " Trotzdem…")
        XCTAssertEqual(TerminalText.fit(sentence, keeping: tail, width: 0), "")
    }

    func testArrowsAndPlainKeys() {
        XCTAssertEqual(decode(esc("[A")).0, .up)
        XCTAssertEqual(decode(esc("[D")).0, .left)
        XCTAssertEqual(decode(esc("OB")).0, .down, "SS3 arrows")
        XCTAssertEqual(decode(esc("[1;5C")).0, .right, "Ctrl+Right is still an arrow")
        XCTAssertEqual(decode([27]).0, .escape, "a lone ESC is Escape")
        XCTAssertEqual(decode([13]).0, .enter)
        XCTAssertEqual(decode([127]).0, .backspace)
        XCTAssertEqual(decode([3]).0, .ctrlC)
        XCTAssertEqual(decode([21]).0, .clearLine, "Ctrl-U empties the input field")
        XCTAssertEqual(decode(Array("ä".utf8)).0, .char("ä"))
        XCTAssertEqual(decode(Array("x".utf8)).0, .char("x"))
    }

    func testUnknownSequencesAreSwallowedWholeAndNeverEscape() {
        for seq in ["[3~", "[2~", "[Z", "[15~", "[3;5~", "OP", "[E"] {
            let (key, left) = decode(esc(seq))
            XCTAssertNil(key, "ESC\(seq) must be ignored, not Escape")
            XCTAssertEqual(left, 0, "no byte of ESC\(seq) may leak out as a key")
        }
        // Ctrl+Left must not become Escape + a stray "D" (which would start the design flow)
        let (key, left) = decode(esc("[1;5D"))
        XCTAssertEqual(key, .left)
        XCTAssertEqual(left, 0)
        // Alt+key: ignored, nothing left over
        XCTAssertEqual(decode(esc("b")).0, nil)
        XCTAssertEqual(decode(esc("b")).1, 0)
    }

    func testPagingKeys() {
        let cases: [(String, TerminalKey)] = [
            ("[5~", .pageUp), ("[6~", .pageDown), ("[5;5~", .pageUp),
            ("[H", .home), ("[1~", .home), ("[7~", .home), ("OH", .home), ("[1;2H", .home),
            ("[F", .end), ("[4~", .end), ("[8~", .end), ("OF", .end)
        ]
        for (seq, key) in cases {
            let (k, left) = decode(esc(seq))
            XCTAssertEqual(k, key, "ESC\(seq)")
            XCTAssertEqual(left, 0, "no byte of ESC\(seq) may leak out as a key")
        }
        XCTAssertNil(decode(esc("[3~")).0, "Delete stays ignored")
    }

    func testBracketedPasteIsOneTextNotKeys() {
        let (key, left) = decode(esc("[200~") + Array("Titel\nx y\n".utf8) + esc("[201~"))
        XCTAssertEqual(key, .paste("Titel\nx y\n"))
        XCTAssertEqual(left, 0, "the end marker is consumed")
        // what follows the paste is a key again
        let (k2, left2) = decode(esc("[200~") + Array("x".utf8) + esc("[201~") + Array("q".utf8))
        XCTAssertEqual(k2, .paste("x"))
        XCTAssertEqual(left2, 1)
        // carriage returns (what terminals send for line breaks) become \n, UTF-8 is kept
        XCTAssertEqual(decode(esc("[200~") + Array("a\r\nb\rä".utf8) + esc("[201~")).0, .paste("a\nb\nä"))
        XCTAssertEqual(decode(esc("[200~") + esc("[201~")).0, .paste(""))
    }

    func testPasteWithoutEndMarkerKeepsWhatWasRead() {
        let (key, left) = decode(esc("[200~") + Array("xy\nfj".utf8))
        XCTAssertEqual(key, .paste("xy\nfj"), "no single keys come out of an unfinished paste")
        XCTAssertEqual(left, 0)
        // an incomplete end marker is text, not Escape
        XCTAssertEqual(decode(esc("[200~") + Array("a".utf8) + esc("[201")).0, .paste("a\u{1B}[201"))
    }

    func testOtherTildeSequencesStayIgnored() {
        XCTAssertNil(decode(esc("[3~")).0)
        XCTAssertNil(decode(esc("[201~")).0, "a stray end marker is no key")
        XCTAssertNil(decode(esc("[2000~")).0)
    }

    func testPasteBodyUsesTheBlockingReader() {
        var head = Array("[200~".utf8)
        var body = Array("abc".utf8) + esc("[201~")
        let key = TerminalKey.decode(first: 27, next: { head.isEmpty ? nil : head.removeFirst() },
                                     nextBlocking: { body.isEmpty ? nil : body.removeFirst() })
        XCTAssertEqual(key, .paste("abc"))
        XCTAssertTrue(body.isEmpty)
    }

    func testOversizedPasteIsCutAndDrainedToTheEnd() {
        let big = [UInt8](repeating: UInt8(ascii: "a"), count: TerminalKey.maxPasteBytes + 10)
        let (key, left) = decode(esc("[200~") + big + Array("xq".utf8) + esc("[201~") + Array("z".utf8))
        guard case .paste(let text) = key else { return XCTFail("expected a paste") }
        XCTAssertEqual(text.utf8.count, TerminalKey.maxPasteBytes)
        XCTAssertEqual(left, 1, "bytes past the limit are dropped, not handed out as keys")
    }

    func testFieldText() {
        XCTAssertEqual(TerminalKey.fieldText("a\nb\tc\u{1B}d", multiline: false), "a b c d")
        XCTAssertEqual(TerminalKey.fieldText("a\nb\tc", multiline: true), "a\nb c")
        XCTAssertEqual(TerminalKey.fieldText("ä\u{7F}ö", multiline: false), "ä ö")
    }
}

final class ScrollWindowTests: XCTestCase {
    func testSelectionStaysVisible() {
        XCTAssertEqual(ScrollWindow.offset(current: 0, selected: 5, count: 10, visible: 20), 0, "fits: no scrolling")
        XCTAssertEqual(ScrollWindow.offset(current: 0, selected: 19, count: 40, visible: 20), 0)
        XCTAssertEqual(ScrollWindow.offset(current: 0, selected: 20, count: 40, visible: 20), 1, "one past the bottom")
        XCTAssertEqual(ScrollWindow.offset(current: 10, selected: 15, count: 40, visible: 20), 10, "inside: keep")
        XCTAssertEqual(ScrollWindow.offset(current: 10, selected: 3, count: 40, visible: 20), 3, "above: scroll up")
        XCTAssertEqual(ScrollWindow.offset(current: 30, selected: 39, count: 25, visible: 20), 5, "list shrank")
    }
}

final class ShellWordsTests: XCTestCase {
    func testQuotesGroupWordsAndAreDropped() {
        XCTAssertEqual(ShellWords.split(#"neu "Login kaputt" -d "Beim Start""#), ["neu", "Login kaputt", "-d", "Beim Start"])
        XCTAssertEqual(ShellWords.split("neu 'Dark Mode'  bug"), ["neu", "Dark Mode", "bug"])
        XCTAssertEqual(ShellWords.split("neu geht's nicht"), ["neu", "geht's", "nicht"])
        XCTAssertEqual(ShellWords.split(#"neu "Max' Idee" jetzt"#), ["neu", "Max' Idee", "jetzt"])
        XCTAssertEqual(ShellWords.split(#"neu Kunde\ A "sagt \"hallo\"""#), ["neu", "Kunde A", #"sagt "hallo""#])
        XCTAssertEqual(ShellWords.split(#"neu "" x"#), ["neu", "", "x"])
        XCTAssertEqual(ShellWords.split("  sync   "), ["sync"])
        XCTAssertEqual(ShellWords.split(#"neu "offen"#), ["neu", "offen"], "unterminated quote takes the rest")
        XCTAssertEqual(ShellWords.split(#"a "C:\pfad""#), ["a", #"C:\pfad"#])
    }

    func testTerminalTextDropsControlCharactersButKeepsVisibleText() {
        let line = TerminalText.line("a\u{1b}]0;x\u{07}b\nc")
        XCTAssertFalse(line.unicodeScalars.contains { $0.value == 0x1B || $0.value == 0x07 || $0 == "\n" }, line)
        XCTAssertEqual(line, "a ]0;x b c")
        XCTAssertEqual(TerminalText.line("a\tb\u{7f}c\u{9b}d"), "a b c d")

        let block = TerminalText.block("Zeile 1\n\tEingerückt\u{9b}2J\u{7f}\u{1b}[2J")
        XCTAssertEqual(block, "Zeile 1\n\tEingerückt 2J  [2J")
        XCTAssertFalse(block.unicodeScalars.contains { $0.value == 0x9B || $0.value == 0x7F || $0.value == 0x1B })

        // visible text stays byte for byte: umlauts, dashes, emoji, bidi characters
        for s in ["Größe – „Ä“ ✓ 🚀 ß", "Ende\u{202E}rückwärts", ""] {
            XCTAssertEqual(TerminalText.line(s), s)
            XCTAssertEqual(TerminalText.block(s), s)
        }
    }

    func testNewItemsAreStoredWithoutControlCharacters() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("relaybox-tt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let pool = TaskPool(poolPath: dir.path, machineName: "m")
        try pool.addProject(ProjectEntry(name: "demo", remote: ""))
        let item = try pool.createItem(project: "demo", title: "Titel \u{1b}]0;GEKAPERT\u{07} Ende", details: "Zeile\n\tmit \u{1b}[2J")
        XCTAssertEqual(item.title, "Titel  ]0;GEKAPERT  Ende")
        XCTAssertEqual(item.details, "Zeile\n\tmit  [2J")
        XCTAssertEqual(pool.loadItems(project: "demo").first?.title, item.title)
    }
}

final class TerminalWidthTests: XCTestCase {
    func testWidthCountsScreenColumns() {
        XCTAssertEqual(TerminalText.width("abc"), 3)
        XCTAssertEqual(TerminalText.width("äöü–…"), 5)
        XCTAssertEqual(TerminalText.width("天気"), 4, "East Asian wide characters take two columns")
        XCTAssertEqual(TerminalText.width("🌧️"), 2, "emoji with variation selector")
        XCTAssertEqual(TerminalText.width("🌧"), 2)
        XCTAssertEqual(TerminalText.width("☀️"), 2, "a narrow symbol plus U+FE0F is shown as emoji")
        XCTAssertEqual(TerminalText.width("e\u{301}"), 1, "combining accent")
        XCTAssertEqual(TerminalText.width("👨\u{200D}👩\u{200D}👧"), 2, "family emoji joined with ZWJ")
        XCTAssertEqual(TerminalText.width("한국"), 4)
        XCTAssertEqual(TerminalText.width(""), 0)
    }

    func testFitKeepsWideCharactersWholeAndEndsWithEllipsis() {
        let cut = TerminalText.fit("天気予報", width: 5)
        XCTAssertEqual(TerminalText.width(cut), 5)
        XCTAssertEqual(cut, "天気…")
        // a wide character that doesn't fit is not halved: the gap is filled
        XCTAssertEqual(TerminalText.fit("天気予報", width: 4), "天… ")
        XCTAssertEqual(TerminalText.fit("ab", width: 4, fill: "─"), "ab──")
        XCTAssertEqual(TerminalText.fit("abcdef", width: 4, fill: "─", ellipsis: false), "abcd")
        XCTAssertEqual(TerminalText.fit("Emoji 🌧️ im Titel", width: 20), "Emoji 🌧️ im Titel   ")
        XCTAssertEqual(TerminalText.fit("abc", width: 0), "")
        XCTAssertEqual(TerminalText.prefix("a天b", width: 2), "a")
        XCTAssertEqual(TerminalText.suffix("a天b", width: 2), "b")
        XCTAssertEqual(TerminalText.suffix("a天b", width: 3), "天b")
        // the „at most“ form used by `rb status`
        XCTAssertEqual(TerminalText.fit("天気予報", width: 5, fill: nil), "天気…")
        XCTAssertEqual(TerminalText.fit("天気予報", width: 4, fill: nil), "天…")
        XCTAssertEqual(TerminalText.fit("abc", width: 5, fill: nil), "abc")
    }

    func testWrapBreaksAtSpacesKeepsLineBreaksAndCutsLongWords() {
        XCTAssertEqual(TerminalText.wrap("eins zwei drei vier", width: 9), ["eins zwei", "drei vier"])
        XCTAssertEqual(TerminalText.wrap("eins   zwei\tdrei", width: 20), ["eins zwei drei"], "runs of spaces and tabs count as one")
        XCTAssertEqual(TerminalText.wrap("a\n\nb", width: 10), ["a", "", "b"], "line breaks stay, an empty line too")
        XCTAssertEqual(TerminalText.wrap("ab Donaudampfschiff", width: 6), ["ab", "Donaud", "ampfsc", "hiff"])
        XCTAssertEqual(TerminalText.wrap("天気予報", width: 5), ["天気", "予報"], "a wide character is never halved")
        XCTAssertEqual(TerminalText.wrap("", width: 10), [])
        XCTAssertEqual(TerminalText.wrap("genau", width: 5), ["genau"])
        for line in TerminalText.wrap("Emoji 🌧️ im ziemlich langen Titel mit Überlänge", width: 8) {
            XCTAssertLessThanOrEqual(TerminalText.width(line), 8, line)
        }
    }
}

final class TerminalColorTests: XCTestCase {
    func testColorFollowsNoColorAndDumbTerminalConventions() {
        XCTAssertTrue(TerminalColor.allowed(environment: [:]))
        XCTAssertTrue(TerminalColor.allowed(environment: ["TERM": "xterm-256color"]))
        XCTAssertFalse(TerminalColor.allowed(environment: ["NO_COLOR": "1"]))
        // an empty NO_COLOR does not count (no-color.org)
        XCTAssertTrue(TerminalColor.allowed(environment: ["NO_COLOR": ""]))
        XCTAssertFalse(TerminalColor.allowed(environment: ["TERM": "dumb"]))
        XCTAssertFalse(TerminalColor.allowed(environment: ["TERM": "dumb", "NO_COLOR": ""]))
    }

    func testCockpitColorModeFromEnvironment() {
        func mode(_ environment: [String: String]) -> TerminalColorMode {
            TerminalColorMode.detect(environment: environment, platform: .posix)
        }
        XCTAssertEqual(mode(["NO_COLOR": "1", "COLORTERM": "truecolor"]), .none)
        XCTAssertEqual(mode(["TERM": "xterm-256color", "COLORTERM": "truecolor"]), .full)
        XCTAssertEqual(mode(["TERM": "xterm-256color", "COLORTERM": "24bit"]), .full)
        XCTAssertEqual(mode(["TERM": "xterm-256color"]), .basic, "no COLORTERM: 16 colours")
        XCTAssertEqual(mode(["TERM": "xterm"]), .basic)
        XCTAssertEqual(mode(["TERM": "dumb", "COLORTERM": "truecolor"]), .none)
        // an empty NO_COLOR is ignored
        XCTAssertEqual(mode(["NO_COLOR": "", "COLORTERM": "truecolor"]), .full)
        XCTAssertEqual(mode(["NO_COLOR": ""]), .basic)
        // POSIX doesn't ask whether escape sequences could be turned on
        XCTAssertEqual(TerminalColorMode.detect(environment: ["COLORTERM": "truecolor"], platform: .posix, vtEnabled: false), .full)
        XCTAssertEqual(TerminalColorMode.detect(environment: [:], platform: .posix, vtEnabled: false), .basic)
    }

    func testCockpitColorModeUnderWindows() {
        // every combination of NO_COLOR, TERM, COLORTERM and whether escape sequences could be turned on
        for noColor in [nil, "", "1"] {
            for term in [nil, "xterm-256color", "dumb"] {
                for colorTerm in [nil, "truecolor"] {
                    for vt in [true, false] {
                        var environment: [String: String] = [:]
                        environment["NO_COLOR"] = noColor
                        environment["TERM"] = term
                        environment["COLORTERM"] = colorTerm
                        let expected: TerminalColorMode
                        if noColor == "1" || term == "dumb" {
                            expected = .none
                        } else {
                            expected = vt ? .full : .none  // COLORTERM doesn't matter: the console decides
                        }
                        XCTAssertEqual(TerminalColorMode.detect(environment: environment, platform: .windows, vtEnabled: vt),
                                       expected, "\(environment) vt=\(vt)")
                    }
                }
            }
        }
    }

    func testPlainOutputColourNeedsATerminalAndUnderWindowsEscapeSequences() {
        for platform in [PathStyle.posix, .windows] {
            for vt in [true, false] {
                for terminal in [true, false] {
                    for environment in [[:], ["NO_COLOR": "1"], ["TERM": "dumb"], ["NO_COLOR": ""]] {
                        let expected = terminal && TerminalColor.allowed(environment: environment) && (platform == .posix || vt)
                        XCTAssertEqual(TerminalColor.usable(environment: environment, isTerminal: terminal, platform: platform,
                                                            vtEnabled: vt),
                                       expected, "\(platform) vt=\(vt) terminal=\(terminal) \(environment)")
                    }
                }
            }
        }
    }
}

final class PathCheckTests: XCTestCase {
    func testFolderInSearchPath() {
        let path = "/usr/local/bin:/home/x/.local/bin:/usr/bin"
        XCTAssertTrue(PathCheck.contains(dir: "/home/x/.local/bin", in: path, style: .posix))
        XCTAssertTrue(PathCheck.contains(dir: "/home/x/.local/bin/", in: path, style: .posix))
        XCTAssertTrue(PathCheck.contains(dir: "/home/x/.local/bin", in: "/usr/bin:/home/x/.local/bin/", style: .posix))
        XCTAssertFalse(PathCheck.contains(dir: "/home/x/.local/bin", in: "/usr/local/bin:/usr/bin", style: .posix))
        XCTAssertFalse(PathCheck.contains(dir: "/home/x/.local/bin", in: "/home/x/.local/bin2:/home/x/.local", style: .posix))
        XCTAssertFalse(PathCheck.contains(dir: "/home/x/.local/bin", in: "", style: .posix))
        XCTAssertFalse(PathCheck.contains(dir: "", in: "::/usr/bin", style: .posix))
    }

    func testFolderInWindowsSearchPath() {
        let path = "C:\\Windows\\system32;C:\\Users\\anna\\AppData\\Local\\Programs\\Relaybox\\;D:\\Werkzeuge"
        let folder = "C:\\Users\\anna\\AppData\\Local\\Programs\\Relaybox"
        XCTAssertTrue(PathCheck.contains(dir: folder, in: path, style: .windows), "a \\ at the end doesn't matter")
        XCTAssertTrue(PathCheck.contains(dir: folder + "\\", in: path, style: .windows))
        XCTAssertTrue(PathCheck.contains(dir: folder.uppercased(), in: path, style: .windows), "case doesn't matter")
        XCTAssertTrue(PathCheck.contains(dir: "c:/users/anna/appdata/local/programs/relaybox", in: path, style: .windows))
        XCTAssertTrue(PathCheck.contains(dir: "D:\\Werkzeuge", in: path, style: .windows))
        // `;` separates under Windows, `:` doesn't
        XCTAssertFalse(PathCheck.contains(dir: "D:\\Werkzeuge", in: "C:\\Windows:D:\\Werkzeuge", style: .windows))
        XCTAssertFalse(PathCheck.contains(dir: folder, in: "C:\\Windows;C:\\Users\\anna", style: .windows))
        XCTAssertFalse(PathCheck.contains(dir: folder, in: path, style: .posix))
    }
}

final class KeyBarTests: XCTestCase {
    /// The lists of the cockpit's item pane (`RelayboxTUI.itemKeys`, `alwaysKeys`).
    private let itemKeys = [
        "[↑↓] Wählen", "[Tab] Projekte", "[o] Details", "[n] Neu", "[f] Fertig", "[Enter] KI starten",
        "[Leer] Markieren", "[p] Prüfen", "[x] Löschen", "[/] Filter", "[a] Ausarbeiten", "[d] Design", "[t] Doku"
    ]
    private let right = ["[?] Hilfe", "[q] Ende"]

    /// The left entries a bar shows (split at the two-space gaps), without the right part.
    private func leftEntries(_ bar: String) -> [String] {
        String(bar.dropLast("[?] Hilfe  [q] Ende".count)).trimmingCharacters(in: .whitespaces)
            .components(separatedBy: "  ").filter { !$0.isEmpty }
    }

    func testBarHasExactWidthEndsWithQuitAndShowsOnlyWholeEntries() {
        for width in [30, 80, 100, 200] {
            let bar = KeyBar.fit(left: itemKeys, right: right, width: width)
            XCTAssertEqual(bar.count, width, "width \(width)")
            XCTAssertTrue(bar.hasSuffix("[?] Hilfe  [q] Ende"), "width \(width): \(bar)")
            let shown = leftEntries(bar)
            XCTAssertEqual(shown, Array(itemKeys.prefix(shown.count)), "width \(width): whole entries in order")
            if !shown.isEmpty {
                // at least two spaces between the left entries and the right part
                XCTAssertTrue(bar.contains(shown.last! + "  "), "width \(width)")
            }
        }
        XCTAssertEqual(leftEntries(KeyBar.fit(left: itemKeys, right: right, width: 200)), itemKeys, "all entries at 200")
        XCTAssertEqual(KeyBar.fit(left: itemKeys, right: right, width: 80),
                       " [↑↓] Wählen  [Tab] Projekte  [o] Details  [n] Neu" + String(repeating: " ", count: 11) + "[?] Hilfe  [q] Ende")
        XCTAssertEqual(leftEntries(KeyBar.fit(left: itemKeys, right: right, width: 30)), [], "30: only help and quit")
    }

    func testTooNarrowKeepsQuitAsLongAsPossible() {
        XCTAssertEqual(KeyBar.fit(left: itemKeys, right: right, width: 12), "    [q] Ende")
        XCTAssertEqual(KeyBar.fit(left: itemKeys, right: right, width: 5), "[q] E")
        XCTAssertEqual(KeyBar.fit(left: itemKeys, right: right, width: 0), "")
    }
}

final class FilterLabelTests: XCTestCase {
    func testFilterNoteIsShortenedToTheWidthOrLeftOut() {
        let before = "› BACKLOG · wetterstation · "
        XCTAssertEqual(FilterLabel.fit(before: before, filter: "regen", after: " (1 von 4)", width: 60),
                       "› BACKLOG · wetterstation · Filter „regen“ (1 von 4)")
        // 52 characters in a 51-wide pane: the filter text is shortened, the count stays
        let short = FilterLabel.fit(before: before, filter: "regen", after: " (1 von 4)", width: 51)
        XCTAssertEqual(short, "› BACKLOG · wetterstation · Filter „reg…“ (1 von 4)")
        XCTAssertEqual(short?.count, 51)
        // not even one character of the filter fits: nil (the caller leaves the note out)
        XCTAssertNil(FilterLabel.fit(before: before, filter: "regen", after: " (1 von 4)", width: 40))
        XCTAssertEqual(FilterLabel.fit(before: "› PROJEKTE · ", filter: "wet", after: "", width: 26), "› PROJEKTE · Filter „wet“")
    }
}
