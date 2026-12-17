// RF-35 (g): `SHFileOperationW` with `FOF_ALLOWUNDO` on a folder – in the temp folder (C:), on a `subst` drive and on a
// network drive (arguments: further folders). Does the folder land in the recycle bin, or is it deleted for good without
// a word? The bin's item count before/after (`SHQueryRecycleBinW`) tells. For RF-39.
import Foundation
import WinSDK

func wide(_ s: String) -> [WCHAR] { Array(s.utf16) + [0] }
func hex(_ value: Int32) -> String { "0x" + String(UInt32(bitPattern: value), radix: 16) }

/// Items in the recycle bin of the drive of `root` (nil: the question failed – then the result says so).
func binItems(_ root: String) -> (items: Int64?, note: String) {
    var info = SHQUERYRBINFO()
    info.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
    let result = SHQueryRecycleBinW(wide(root), &info)
    if result == 0 { return (info.i64NumItems, "") }
    return (nil, "SHQueryRecycleBinW \(hex(result))")
}

var folders = [FileManager.default.temporaryDirectory.path]
folders.append(contentsOf: CommandLine.arguments.dropFirst())
for base in folders {
    let dir = URL(fileURLWithPath: base).appendingPathComponent("rbspike-g-\(ProcessInfo.processInfo.processIdentifier)")
    do {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: dir.appendingPathComponent("inhalt.txt"))
    } catch {
        print("\(base): Vorbereitung fehlgeschlagen – \(error.localizedDescription)")
        continue
    }
    // the shell wants a full path with `\` (Foundation may hand out `/` or `/C:/…` – that is question (a))
    var native = (dir.withUnsafeFileSystemRepresentation { $0.map { String(cString: $0) } ?? dir.path })
        .replacingOccurrences(of: "/", with: "\\")
    if native.hasPrefix("\\"), native.dropFirst().dropFirst().first == ":" { native.removeFirst() }
    let root = String(native.prefix(3))
    let before = binItems(root)
    var from = Array(native.utf16) + [0, 0]  // a list of names ends with two zeros
    let result: Int32 = from.withUnsafeMutableBufferPointer { buffer in
        var operation = SHFILEOPSTRUCTW()
        operation.wFunc = UINT(truncatingIfNeeded: FO_DELETE)
        operation.pFrom = UnsafePointer(buffer.baseAddress)
        operation.fFlags = FILEOP_FLAGS(truncatingIfNeeded: FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI)
        let code = SHFileOperationW(&operation)
        if operation.fAnyOperationsAborted.boolValue { print("\(base): abgebrochen gemeldet") }
        return code
    }
    let after = binItems(root)
    let gone = !FileManager.default.fileExists(atPath: dir.path)
    let binText: String
    if let b = before.items, let a = after.items {
        binText = "Papierkorb vorher \(b), nachher \(a) → \(a > b ? "im Papierkorb" : "NICHT im Papierkorb (endgültig gelöscht?)")"
    } else {
        binText = "Papierkorb nicht abfragbar (\(before.note) \(after.note))"
    }
    print("\(base) (\(native)): SHFileOperationW \(hex(result)) · Ordner weg: \(gone) · \(binText)")
    try? FileManager.default.removeItem(at: dir)
}
