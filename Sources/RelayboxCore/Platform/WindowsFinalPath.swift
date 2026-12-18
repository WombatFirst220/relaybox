import Foundation
#if os(Windows)
import WinSDK

/// The path Windows itself gives for an existing file or folder, with every link and network drive resolved
/// (`GetFinalPathNameByHandleW`, `VOLUME_NAME_DOS`) – `PathRules.resolvingSymlinks` makes a path of it
/// (`PathRules.pathFromWindowsFinalPath`). Foundation's own `resolvingSymlinksInPath` cuts `\\?\` off the answer and
/// leaves `UNC\srv\frei\p` for a network path – a relative path.
enum WindowsFinalPath {
    /// The answer as Windows gives it (`\\?\C:\p`, `\\?\UNC\srv\frei\p`); nil when the entry can't be opened.
    static func of(_ native: String) -> String? {
        // no access asked for (0): only the name is wanted; FILE_FLAG_BACKUP_SEMANTICS opens folders too
        let opened = native.withCString(encodedAs: UTF16.self) {
            CreateFileW($0, 0, DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil,
                        DWORD(truncatingIfNeeded: OPEN_EXISTING), DWORD(truncatingIfNeeded: FILE_FLAG_BACKUP_SEMANTICS), nil)
        }
        guard let handle = opened, handle != INVALID_HANDLE_VALUE else { return nil }
        defer { CloseHandle(handle) }
        let flags = DWORD(truncatingIfNeeded: VOLUME_NAME_DOS)
        let needed = GetFinalPathNameByHandleW(handle, nil, 0, flags)
        guard needed > 0 else { return nil }
        var buffer = [WCHAR](repeating: 0, count: Int(needed) + 1)
        let written = GetFinalPathNameByHandleW(handle, &buffer, DWORD(buffer.count), flags)
        guard written > 0, Int(written) < buffer.count else { return nil }
        return String(decoding: buffer.prefix(Int(written)), as: UTF16.self)
    }
}
#endif
