import Foundation
import XCTest
@testable import RelayboxCore

/// The cockpit's input under Windows (RF-40) on every system: console events become the bytes the unchanged
/// `TerminalKey.decode` reads – the same keys as in a POSIX terminal.
final class WindowsConsoleInputTests: XCTestCase {
    /// Key-down and key-up for each UTF-16 unit of `text`, as the console sends typed characters.
    private func typed(_ text: String) -> [ConsoleEvent] {
        text.utf16.flatMap { [ConsoleEvent.key(down: true, unicode: $0), .key(down: false, unicode: $0)] }
    }

    private func translate(_ events: [ConsoleEvent], state: inout WindowsConsoleInput.State) -> [TerminalInput] {
        events.flatMap { WindowsConsoleInput.translate($0, state: &state) }
    }

    private func translate(_ events: [ConsoleEvent]) -> [TerminalInput] {
        var state = WindowsConsoleInput.State()
        return translate(events, state: &state)
    }

    private func bytes(_ inputs: [TerminalInput]) -> [UInt8] {
        inputs.compactMap { if case .byte(let b) = $0 { return b } else { return nil } }
    }

    /// The keys `TerminalKey.decode` reads from these bytes.
    private func keys(_ inputs: [TerminalInput]) -> [TerminalKey] {
        var queue = bytes(inputs)[...]
        var out: [TerminalKey] = []
        while let first = queue.popFirst() {
            if let key = TerminalKey.decode(first: first, next: { queue.popFirst() }) { out.append(key) }
        }
        return out
    }

    func testUmlautBecomesUTF8() {
        let inputs = translate(typed("ä"))
        XCTAssertEqual(bytes(inputs), [0xC3, 0xA4])
        XCTAssertEqual(keys(inputs), [.char("ä")])
        XCTAssertEqual(keys(translate(typed("Größe ß"))), "Größe ß".map { .char($0) })
    }

    func testEmojiComesAsSurrogatePairOverTwoEvents() {
        var state = WindowsConsoleInput.State()
        let units = Array("😀".utf16)
        XCTAssertEqual(units.count, 2)
        XCTAssertEqual(WindowsConsoleInput.translate(.key(down: true, unicode: units[0]), state: &state), [],
                       "the first half waits for the second")
        XCTAssertEqual(state.pendingHighSurrogate, units[0])
        let second = WindowsConsoleInput.translate(.key(down: true, unicode: units[1]), state: &state)
        XCTAssertEqual(bytes(second), Array("😀".utf8))
        XCTAssertNil(state.pendingHighSurrogate)
        XCTAssertEqual(keys(second), [.char("😀")])
    }

    func testKeyUpBetweenTheHalvesOfAPairDoesNotBreakIt() {
        let units = Array("😀".utf16)
        let inputs = translate([.key(down: true, unicode: units[0]), .key(down: false, unicode: units[0]),
                                .key(down: true, unicode: units[1]), .key(down: false, unicode: units[1])])
        XCTAssertEqual(keys(inputs), [.char("😀")])
    }

    func testLoneSurrogateHalvesBecomeReplacementCharacters() {
        let high = Array("😀".utf16)[0], low = Array("😀".utf16)[1]
        XCTAssertEqual(keys(translate([.key(down: true, unicode: high), .key(down: true, unicode: 0x61)])),
                       [.char("\u{FFFD}"), .char("a")])
        XCTAssertEqual(keys(translate([.key(down: true, unicode: low)])), [.char("\u{FFFD}")])
        XCTAssertEqual(keys(translate([.key(down: true, unicode: high), .key(down: true, unicode: high),
                                       .key(down: true, unicode: low)])),
                       [.char("\u{FFFD}"), .char("😀")])
    }

    func testArrowComesAsEscapeSequence() {
        // with ENABLE_VIRTUAL_TERMINAL_INPUT the console sends ↑ as ESC [ A, one unit per event
        let inputs = translate(typed("\u{1B}[A"))
        XCTAssertEqual(bytes(inputs), [0x1B, 0x5B, 0x41])
        XCTAssertEqual(keys(inputs), [.up])
        XCTAssertEqual(keys(translate(typed("\u{1B}[B\u{1B}[C\u{1B}[D"))), [.down, .right, .left])
    }

    func testCtrlCIsTheByte3() {
        let inputs = translate(typed("\u{03}"))
        XCTAssertEqual(bytes(inputs), [0x03])
        XCTAssertEqual(keys(inputs), [.ctrlC])
    }

    func testEnterTabAndBackspace() {
        XCTAssertEqual(keys(translate(typed("\r\t\u{7F}\u{08}"))), [.enter, .tab, .backspace, .backspace])
    }

    func testKeyUpAndKeysWithoutCharacterAreDropped() {
        XCTAssertEqual(translate([.key(down: false, unicode: 0x61)]), [])
        XCTAssertEqual(translate([.key(down: true, unicode: 0)]), [], "Shift or Ctrl alone")
        XCTAssertEqual(translate([.key(down: false, unicode: 0)]), [])
    }

    func testResizeBecomesResizeAndKeepsAWaitingHalf() {
        var state = WindowsConsoleInput.State()
        let high = Array("😀".utf16)[0], low = Array("😀".utf16)[1]
        XCTAssertEqual(WindowsConsoleInput.translate(.resize, state: &state), [.resize])
        _ = WindowsConsoleInput.translate(.key(down: true, unicode: high), state: &state)
        XCTAssertEqual(WindowsConsoleInput.translate(.resize, state: &state), [.resize])
        XCTAssertEqual(keys(WindowsConsoleInput.translate(.key(down: true, unicode: low), state: &state)), [.char("😀")])
    }

    func testBracketedPasteStaysOnePaste() {
        // a pasted multi-line text arrives marked (ESC [ 200 ~ … ESC [ 201 ~) and never runs as key commands
        let inputs = translate(typed("\u{1B}[200~q\r\nä\u{1B}[201~"))
        XCTAssertEqual(keys(inputs), [.paste("q\nä")])
    }

    func testRawModesLeaveLineEchoAndSignalsOff() {
        let input = WindowsConsoleInput.rawInputMode
        XCTAssertEqual(input & 0x0200, 0x0200, "ENABLE_VIRTUAL_TERMINAL_INPUT")
        XCTAssertEqual(input & 0x0008, 0x0008, "ENABLE_WINDOW_INPUT")
        XCTAssertEqual(input & 0x0001, 0, "ENABLE_PROCESSED_INPUT off: Ctrl-C is a byte")
        XCTAssertEqual(input & 0x0002, 0, "ENABLE_LINE_INPUT off")
        XCTAssertEqual(input & 0x0004, 0, "ENABLE_ECHO_INPUT off")
        XCTAssertEqual(input & 0x0080, 0, "ENABLE_EXTENDED_FLAGS off: QuickEdit stays as the user set it")
        XCTAssertEqual(WindowsConsoleInput.rawOutputMode, 0x0001 | 0x0004 | 0x0008)
        XCTAssertEqual(WindowsConsoleInput.rawOutputModeFallback, 0x0001 | 0x0004)
    }
}
