import Foundation
#if os(Windows)
import WinSDK

/// The real questions behind `Trash.moveToWindowsRecycleBin` – the only place for the recycle bin calls of Windows
/// (`GetVolumePathNameW`, `GetDriveTypeW`, `SHQueryRecycleBinW`, `SHFileOperationW`). The decisions stay in `Trash` as a
/// pure function. [Spike RF-35 (b), (g) – siehe `Trash.moveToWindowsRecycleBin`; Abnahme RF-47]
extension Trash.WindowsRecycleBin {
    public static let system = Trash.WindowsRecycleBin(
        volumeRoot: { path in
            var buffer = [WCHAR](repeating: 0, count: 1024)
            let ok = path.withCString(encodedAs: UTF16.self) { GetVolumePathNameW($0, &buffer, DWORD(buffer.count)) }
            guard ok else { return nil }
            let root = String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
            return root.isEmpty ? nil : root
        },
        driveType: { root in
            UInt32(root.withCString(encodedAs: UTF16.self) { GetDriveTypeW($0) })
        },
        hasRecycleBin: { root in
            Trash.WindowsRecycleBin.itemCount(root: root) != nil
        },
        delete: { path in
            var from = Trash.shellPathList(path)
            return from.withUnsafeMutableBufferPointer { buffer -> Trash.ShellDeleteResult in
                var operation = SHFILEOPSTRUCTW()
                operation.hwnd = nil
                operation.wFunc = UINT(Trash.shellDeleteFunction)
                operation.pFrom = UnsafePointer(buffer.baseAddress)
                operation.pTo = nil
                operation.fFlags = FILEOP_FLAGS(Trash.shellDeleteFlags)
                let code = SHFileOperationW(&operation)
                return Trash.ShellDeleteResult(code: Int32(code), aborted: operation.fAnyOperationsAborted.boolValue)
            }
        },
        exists: { path in
            // INVALID_FILE_ATTRIBUTES (0xFFFFFFFF): nothing there
            path.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) } != DWORD.max
        },
        contents: { root in
            Trash.WindowsRecycleBin.query(root: root).map { Trash.RecycleBinContents(items: $0.i64NumItems, bytes: $0.i64Size) }
        }
    )

    /// How many items the recycle bin of the drive at `root` holds; nil when the drive has none (or it doesn't answer).
    /// Also for the test under Windows: one item more after `moveToTrash`.
    public static func itemCount(root: String) -> Int64? {
        query(root: root)?.i64NumItems
    }

    /// `SHQueryRecycleBinW` for the drive at `root`; nil when it doesn't answer.
    static func query(root: String) -> SHQUERYRBINFO? {
        var info = SHQUERYRBINFO()
        info.cbSize = DWORD(MemoryLayout<SHQUERYRBINFO>.size)
        let result = root.withCString(encodedAs: UTF16.self) { SHQueryRecycleBinW($0, &info) }
        return result == 0 ? info : nil  // S_OK
    }
}
#endif
