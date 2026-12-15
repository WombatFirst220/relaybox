import Foundation
import XCTest
@testable import RelayboxCore

final class TerminalKeyTests: XCTestCase {
    /// Decodes `bytes` as one key press and returns it plus how many bytes were left unread.
    private func decode(_ bytes: [UInt8]) -> (TerminalKey?, Int) {
        var rest = Array(bytes.dropFirst())
        let key = TerminalKey.decode(first: bytes[0]) { rest.isEmpty ? nil : rest.removeFirst() }
        return (key, rest.count)
    }

    private func esc(_ s: String) -> [UInt8] { [27] + Array(s.utf8) }

    func testArrowsAndPlainKeys() {
        XCTAssertEqual(decode(esc("[A")).0, .up)
        XCTAssertEqual(decode(esc("[D")).0, .left)
        XCTAssertEqual(decode(esc("OB")).0, .down, "SS3 arrows")
        XCTAssertEqual(decode(esc("[1;5C")).0, .right, "Ctrl+Right is still an arrow")
        XCTAssertEqual(decode([27]).0, .escape, "a lone ESC is Escape")
        XCTAssertEqual(decode([13]).0, .enter)
        XCTAssertEqual(decode([127]).0, .backspace)
        XCTAssertEqual(decode([3]).0, .ctrlC)
        XCTAssertEqual(decode(Array("ä".utf8)).0, .char("ä"))
        XCTAssertEqual(decode(Array("x".utf8)).0, .char("x"))
    }

    func testUnknownSequencesAreSwallowedWholeAndNeverEscape() {
        for seq in ["[3~", "[H", "[F", "[5~", "[6~", "[Z", "[15~", "OP"] {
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
}
