// What rb uses of Foundation, in small: paths, files, JSON, a child process.
import Foundation

struct Note: Codable { var text: String; var at: Date }
let file = FileManager.default.temporaryDirectory.appendingPathComponent("rbspike-e.json")
let encoder = JSONEncoder()
encoder.dateEncodingStrategy = .iso8601
let data = try encoder.encode([Note(text: "Grüße", at: Date(timeIntervalSince1970: 0))])
try data.write(to: file, options: .atomic)
let back = try JSONDecoder.withISO8601().decode([Note].self, from: Data(contentsOf: file))
let child = Process()
child.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ComSpec"] ?? "C:\\Windows\\System32\\cmd.exe")
child.arguments = ["/d", "/c", "ver"]
let pipe = Pipe()
child.standardOutput = pipe
try child.run()
let version = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
child.waitUntilExit()
print("läuft · \(back.first?.text ?? "?") · \(version.trimmingCharacters(in: .whitespacesAndNewlines))")
try? FileManager.default.removeItem(at: file)

extension JSONDecoder {
    static func withISO8601() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
