// RF-35 (i): Can conhost show 24-bit colour and bracketed paste (`?2004`)? The probe opens a console of its own
// (`AllocConsole` – in the CI no console is attached), switches on escape sequences and asks conhost itself: what lands in
// the cells after a colour sequence (the sequence as text = not understood), the colour attribute it kept, the answer to
// „Primary Device Attributes“ (`ESC[c`) and to DECRQM for mode 2004 (`ESC[?2004$p`, before and after `ESC[?2004h`).
// Real pasting is only possible by hand (RF-47). For RF-37/RF-40.
import Foundation
import WinSDK

func wide(_ s: String) -> [WCHAR] { Array(s.utf16) + [0] }

func errorText(_ code: DWORD) -> String {
    var buffer = [WCHAR](repeating: 0, count: 512)
    let flags = DWORD(truncatingIfNeeded: FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS)
    let count = FormatMessageW(flags, nil, code, 0, &buffer, DWORD(buffer.count), nil)
    let text = String(decoding: buffer.prefix(Int(count)), as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
    return "Fehler \(code)" + (text.isEmpty ? "" : " (\(text))")
}

func visible(_ s: String) -> String {
    s.unicodeScalars.map { $0.value == 0x1B ? "ESC" : $0.value < 0x20 ? "^\($0.value)" : String($0) }.joined()
}

let enableProcessedOutput: DWORD = 0x0001
let enableVirtualTerminalProcessing: DWORD = 0x0004
let enableVirtualTerminalInput: DWORD = 0x0200
let keyEvent: WORD = 0x0001

// Results go to a file as well: after FreeConsole the probe's stdout may be gone with the console.
var lines: [String] = []
func note(_ s: String) { lines.append(s) }

_ = FreeConsole()
guard AllocConsole() else {
    print("AllocConsole: \(errorText(GetLastError())) – ohne eigene Konsole keine Antwort, bleibt für RF-47")
    exit(0)
}
let readWrite = DWORD(truncatingIfNeeded: GENERIC_READ) | DWORD(truncatingIfNeeded: GENERIC_WRITE)
let share = DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE)
let existing = DWORD(truncatingIfNeeded: OPEN_EXISTING)
let output = CreateFileW(wide("CONOUT$"), readWrite, share, nil, existing, 0, nil)
let input = CreateFileW(wide("CONIN$"), readWrite, share, nil, existing, 0, nil)

func send(_ text: String) {
    let units = Array(text.utf16)
    var written: DWORD = 0
    _ = units.withUnsafeBufferPointer { WriteConsoleW(output, $0.baseAddress, DWORD($0.count), &written, nil) }
}

/// What conhost answers on the input within `ms` milliseconds.
func answer(_ ms: DWORD) -> String {
    var collected: [UInt16] = []
    let end = GetTickCount64() + UInt64(ms)
    while GetTickCount64() < end {
        guard WaitForSingleObject(input, 100) == 0 else { continue }
        var records = [INPUT_RECORD](repeating: INPUT_RECORD(), count: 64)
        var count: DWORD = 0
        guard ReadConsoleInputW(input, &records, DWORD(records.count), &count) else { break }
        for record in records.prefix(Int(count)) where record.EventType == keyEvent {
            let key = record.Event.KeyEvent
            if key.bKeyDown.boolValue, key.uChar.UnicodeChar != 0 { collected.append(key.uChar.UnicodeChar) }
        }
    }
    return collected.isEmpty ? "(keine Antwort)" : visible(String(decoding: collected, as: UTF16.self))
}

if let output, output != INVALID_HANDLE_VALUE, let input, input != INVALID_HANDLE_VALUE {
    var outMode: DWORD = 0, inMode: DWORD = 0
    _ = GetConsoleMode(output, &outMode)
    _ = GetConsoleMode(input, &inMode)
    note("Ausgabe-Modus vorher 0x\(String(outMode, radix: 16)), Eingabe-Modus vorher 0x\(String(inMode, radix: 16))")
    let outOK = SetConsoleMode(output, outMode | enableProcessedOutput | enableVirtualTerminalProcessing)
    note("ENABLE_VIRTUAL_TERMINAL_PROCESSING: \(outOK ? "angenommen" : errorText(GetLastError()))")
    let inOK = SetConsoleMode(input, enableVirtualTerminalInput)
    note("ENABLE_VIRTUAL_TERMINAL_INPUT: \(inOK ? "angenommen" : errorText(GetLastError()))")

    send("\u{1B}[H\u{1B}[2J\u{1B}[38;2;255;0;0mR\u{1B}[0m\u{1B}[38;2;0;0;255mB\u{1B}[0m")
    var cells = [WCHAR](repeating: 0, count: 24)
    var read: DWORD = 0
    _ = ReadConsoleOutputCharacterW(output, &cells, DWORD(cells.count), COORD(X: 0, Y: 0), &read)
    let shown = String(decoding: cells.prefix(Int(read)), as: UTF16.self).trimmingCharacters(in: .whitespaces)
    var attributes = [WORD](repeating: 0, count: 2)
    _ = ReadConsoleOutputAttribute(output, &attributes, 2, COORD(X: 0, Y: 0), &read)
    note("24-Bit-Farbe: in den Zellen steht „\(visible(shown))“ (nur „RB“ = Folge verstanden) · Farbattribute"
         + " 0x\(String(attributes[0], radix: 16)) / 0x\(String(attributes[1], radix: 16)) (rot/blau auf alte 16 Farben abgebildet)")

    send("\u{1B}[c")
    note("Antwort auf ESC[c (Primary Device Attributes): \(answer(1500))")
    send("\u{1B}[?2004$p")
    note("DECRQM 2004 vor ESC[?2004h: \(answer(1500)) (…;1$y an, …;2$y aus, …;0$y unbekannt)")
    send("\u{1B}[?2004h")
    send("\u{1B}[?2004$p")
    note("DECRQM 2004 nach ESC[?2004h: \(answer(1500))")
    send("\u{1B}[?2004l")
} else {
    note("CONOUT$/CONIN$ ließen sich nicht öffnen: \(errorText(GetLastError()))")
}
note("System: \(ProcessInfo.processInfo.operatingSystemVersionString)")
let text = lines.joined(separator: "\n") + "\n"
if let path = ProcessInfo.processInfo.environment["SPIKE_KONSOLE_DATEI"] {
    try? Data(text.utf8).write(to: URL(fileURLWithPath: path))
}
print(text, terminator: "")
