// RF-35 (d): How does Foundation's `Process` start a `.cmd` with an argument such as `a&echo X`? A line „EINGESCHLEUST“ of
// its own in the output proves that cmd.exe ran the text after `&` as a command (command injection). For RF-38.
import Foundation

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rbspike-d-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let script = dir.appendingPathComponent("zeige.cmd")
try? Data("@echo off\r\necho ARG1=[%1]\r\necho ALLE=[%*]\r\n".utf8).write(to: script)

let cases = ["a&echo EINGESCHLEUST", "\"a\"&echo EINGESCHLEUST", "a b\"&echo EINGESCHLEUST&\"", "a^&echo EINGESCHLEUST", "%PATH%"]
for argument in cases {
    let process = Process()
    process.executableURL = script
    process.arguments = [argument]
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    do {
        try process.run()
        let stdout = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let lines = stdout.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        let injected = lines.contains("EINGESCHLEUST")
        print("Argument „\(argument)“: Exit \(process.terminationStatus) · eingeschleust: \(injected ? "JA" : "nein")"
              + " · Ausgabe „\(lines.joined(separator: " ⏎ "))“" + (stderr.isEmpty ? "" : " · Fehlerausgabe „\(stderr)“"))
    } catch {
        let ns = error as NSError
        print("Argument „\(argument)“: Start verweigert – \(ns.domain) \(ns.code) \(ns.localizedDescription)")
    }
}
try? FileManager.default.removeItem(at: dir)
