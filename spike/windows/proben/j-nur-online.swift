// RF-35 (j): Does `CreateFileW(…, FILE_FLAG_OPEN_NO_RECALL)` open a file kept only online without having it loaded, and
// what does `ReadFile` give then (an error or empty data)? Without a sync service only on a file with `FILE_ATTRIBUTE_OFFLINE`
// set by hand (`FILE_ATTRIBUTE_RECALL_ON_DATA_ACCESS` can only be set by a sync service's driver – tried anyway); the rest
// is RF-47. For RF-41.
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

let attributeOffline: DWORD = 0x0000_1000
let attributeRecallOnOpen: DWORD = 0x0004_0000
let attributeRecallOnDataAccess: DWORD = 0x0040_0000
let flagOpenNoRecall: DWORD = 0x0010_0000
let flagSequentialScan: DWORD = 0x0800_0000

func attributesText(_ value: DWORD) -> String {
    var names: [String] = []
    if value & attributeOffline != 0 { names.append("OFFLINE") }
    if value & attributeRecallOnOpen != 0 { names.append("RECALL_ON_OPEN") }
    if value & attributeRecallOnDataAccess != 0 { names.append("RECALL_ON_DATA_ACCESS") }
    return "0x\(String(value, radix: 16))" + (names.isEmpty ? "" : " (\(names.joined(separator: ", ")))")
}

/// Opens `path` with `flags`, looks at the handle and reads everything.
func openAndRead(_ path: String, flags: DWORD) -> String {
    let share = DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
    let handle = CreateFileW(wide(path), DWORD(truncatingIfNeeded: GENERIC_READ), share, nil,
                             DWORD(truncatingIfNeeded: OPEN_EXISTING), flags, nil)
    guard let handle, handle != INVALID_HANDLE_VALUE else { return "CreateFileW \(errorText(GetLastError()))" }
    defer { CloseHandle(handle) }
    var info = BY_HANDLE_FILE_INFORMATION()
    let looked = GetFileInformationByHandle(handle, &info)
    var data: [UInt8] = []
    var buffer = [UInt8](repeating: 0, count: 4096)
    var readText = ""
    while true {
        var count: DWORD = 0
        let ok = buffer.withUnsafeMutableBytes { ReadFile(handle, $0.baseAddress, DWORD($0.count), &count, nil) }
        if !ok { readText = " · ReadFile \(errorText(GetLastError()))"; break }
        if count == 0 { break }
        data.append(contentsOf: buffer.prefix(Int(count)))
    }
    let content = String(decoding: data, as: UTF8.self)
    return "geöffnet · Attribute am Handle \(looked ? attributesText(info.dwFileAttributes) : errorText(GetLastError()))"
        + " · gelesen \(data.count) Bytes „\(content)“\(readText)"
}

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rbspike-j-\(ProcessInfo.processInfo.processIdentifier)")
try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
let file = dir.appendingPathComponent("nur-online.txt")
try? Data("inhalt".utf8).write(to: file)
let path = file.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? file.path }

for (name, attribute) in [("OFFLINE", attributeOffline), ("RECALL_ON_DATA_ACCESS", attributeRecallOnDataAccess)] {
    let set = SetFileAttributesW(wide(path), attribute | DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_ARCHIVE))
    print("SetFileAttributesW \(name): \(set ? "angenommen" : errorText(GetLastError())) · danach \(attributesText(GetFileAttributesW(wide(path))))")
}
_ = SetFileAttributesW(wide(path), attributeOffline)
print("Mit FILE_FLAG_OPEN_NO_RECALL | FILE_FLAG_SEQUENTIAL_SCAN: \(openAndRead(path, flags: flagOpenNoRecall | flagSequentialScan))")
print("Ohne Sonderschalter: \(openAndRead(path, flags: 0))")
_ = SetFileAttributesW(wide(path), DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL))
try? FileManager.default.removeItem(at: dir)
