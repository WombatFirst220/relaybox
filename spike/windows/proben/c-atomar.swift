// RF-35 (c): Does an atomic write (`Data.write(to:options: .atomic)`) replace a file another process holds open?
// Two kinds of holder: one that shares everything (FILE_SHARE_READ | WRITE | DELETE – how a careful sync program opens)
// and one that shares only reading (FILE_SHARE_READ – like a careless virus scanner). For RF-36c.
//   c-atomar.exe                         the probe
//   c-atomar.exe halte <Datei> <alle|lesen> <s>   (inner) holds <Datei> open for s seconds, then <Datei>.offen exists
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

let arguments = Array(CommandLine.arguments.dropFirst())

if arguments.first == "halte", arguments.count == 4 {
    let path = arguments[1]
    let share = arguments[2] == "alle"
        ? DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        : DWORD(truncatingIfNeeded: FILE_SHARE_READ)
    let handle = CreateFileW(wide(path), DWORD(truncatingIfNeeded: GENERIC_READ), share, nil,
                             DWORD(truncatingIfNeeded: OPEN_EXISTING), DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL), nil)
    guard let handle, handle != INVALID_HANDLE_VALUE else {
        print("halte: CreateFileW \(errorText(GetLastError()))")
        exit(1)
    }
    FileManager.default.createFile(atPath: path + ".offen", contents: Data())
    Thread.sleep(forTimeInterval: Double(arguments[3]) ?? 8)
    CloseHandle(handle)
    exit(0)
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rbspike-c-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let me = Bundle.main.executablePath ?? CommandLine.arguments[0]

for variant in ["alle", "lesen"] {
    let file = dir.appendingPathComponent("ziel-\(variant).txt")
    try? Data("alt".utf8).write(to: file)
    let holder = Process()
    holder.executableURL = URL(fileURLWithPath: me)
    holder.arguments = ["halte", file.path, variant, "8"]
    do { try holder.run() } catch {
        print("\(variant): Halter startet nicht – \(error.localizedDescription)")
        continue
    }
    let marker = file.path + ".offen"
    let until = Date().addingTimeInterval(5)
    while !FileManager.default.fileExists(atPath: marker), Date() < until, holder.isRunning {
        Thread.sleep(forTimeInterval: 0.1)
    }
    guard FileManager.default.fileExists(atPath: marker) else {
        print("\(variant): Halter hat die Datei nicht geöffnet")
        holder.terminate()
        continue
    }
    var outcome: String
    do {
        try Data("neu".utf8).write(to: file, options: .atomic)
        outcome = "ersetzt ohne Fehler"
    } catch {
        let ns = error as NSError
        let underlying = (ns.userInfo[NSUnderlyingErrorKey] as? NSError).map { " · darunter \($0.domain) \($0.code)" } ?? ""
        outcome = "Fehler \(ns.domain) \(ns.code)\(underlying) – \(ns.localizedDescription)"
    }
    let content = (try? String(contentsOf: file, encoding: .utf8)) ?? "(nicht lesbar)"
    print("Halter teilt \(variant == "alle" ? "Lesen, Schreiben und Löschen" : "nur Lesen"): \(outcome) · Inhalt danach „\(content)“")
    holder.terminate()
    holder.waitUntilExit()
}
try? FileManager.default.removeItem(at: dir)
