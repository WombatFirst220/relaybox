import Foundation
#if os(Windows)
import WinSDK

/// The real questions behind `PoolFile.WindowsFileQueries` – the only place for the cloud files calls of Windows
/// (`GetFileAttributesW`, `FindFirstFileExW`, `CfGetSyncRootInfoByPath`). The decisions stay in `PoolFile` as pure
/// functions. [Spike RF-35 (k): `CfGetSyncRootInfoByPath` steht nicht im Swift-Modul `WinSDK`, lässt sich aber zur
/// Laufzeit aus `cldapi.dll` laden; für einen gewöhnlichen Ordner kam 0x80070001 statt
/// `ERROR_CLOUD_FILE_NOT_UNDER_SYNC_ROOT` – darum gilt jedes Fehlschlagen als „kein Sync-Ordner“. (j) siehe
/// `PoolFile.openAndRead`. Abnahme mit echten Sync-Diensten RF-47]
extension PoolFile.WindowsFileQueries {
    public static let system = PoolFile.WindowsFileQueries(
        attributes: { path in
            let native = PathRules.windowsNativePath(path)
            let value = native.withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) }
            // INVALID_FILE_ATTRIBUTES (0xFFFFFFFF)
            guard value != DWORD.max else { return .error(UInt32(GetLastError())) }
            return .attributes(UInt32(value))
        },
        listing: { path in
            var native = PathRules.windowsNativePath(path)
            if !native.hasSuffix("\\") { native += "\\" }
            native += "*"
            var data = WIN32_FIND_DATAW()
            // FindExInfoBasic: no short names; FIND_FIRST_EX_LARGE_FETCH (2): fewer round trips on a big folder
            let found = native.withCString(encodedAs: UTF16.self) {
                FindFirstFileExW($0, FindExInfoBasic, &data, FindExSearchNameMatch, nil, DWORD(2))
            }
            guard let handle = found, handle != INVALID_HANDLE_VALUE else { return .error(UInt32(GetLastError())) }
            defer { FindClose(handle) }
            var entries: [PoolFile.WindowsListedEntry] = []
            while true {
                let name = withUnsafeBytes(of: data.cFileName) { raw in
                    String(decoding: raw.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self)
                }
                if name != "." && name != ".." {
                    entries.append(PoolFile.WindowsListedEntry(name: name, attributes: UInt32(data.dwFileAttributes)))
                }
                guard FindNextFileW(handle, &data) else { break }
            }
            let code = UInt32(GetLastError())
            guard code == 18 else { return .error(code) }  // ERROR_NO_MORE_FILES
            return .entries(entries)
        },
        syncProviderName: { CloudFiles.syncProviderName($0) }
    )
}

/// `CfGetSyncRootInfoByPath` from `cldapi.dll` – loaded at run time from the system folder (Windows 10 1709 on), so
/// `rb` neither needs the header in Swift's Windows module nor fails to start where the library is missing.
enum CloudFiles {
    /// `HRESULT CfGetSyncRootInfoByPath(LPCWSTR, CF_SYNC_ROOT_INFO_CLASS, PVOID, DWORD, DWORD *)`
    typealias GetSyncRootInfoByPath = @convention(c) (UnsafePointer<UInt16>?, Int32, UnsafeMutableRawPointer?, UInt32,
                                                      UnsafeMutablePointer<UInt32>?) -> Int32

    /// The address of the function, 0 when the library or the function isn't there.
    private static let address: UInt = {
        // LOAD_LIBRARY_SEARCH_SYSTEM32 (0x800): only from the system folder, never from the current folder
        let module = "cldapi.dll".withCString(encodedAs: UTF16.self) { LoadLibraryExW($0, nil, DWORD(0x0000_0800)) }
        guard let module, let function = GetProcAddress(module, "CfGetSyncRootInfoByPath") else { return 0 }
        return UInt(bitPattern: unsafeBitCast(function, to: Int.self))
    }()

    /// The provider name of the sync folder `path` lies in, nil when it lies in none or the question fails.
    static func syncProviderName(_ path: String) -> String? {
        guard address != 0 else { return nil }
        let function = unsafeBitCast(Int(bitPattern: address), to: GetSyncRootInfoByPath.self)
        let native = PathRules.windowsNativePath(path)
        var buffer = [UInt8](repeating: 0, count: PoolFile.cfProviderInfoSize)
        var returned: UInt32 = 0
        let result = native.withCString(encodedAs: UTF16.self) { name in
            buffer.withUnsafeMutableBytes { bytes in
                function(name, PoolFile.cfSyncRootInfoProvider, bytes.baseAddress, UInt32(bytes.count), &returned)
            }
        }
        guard result >= 0 else { return nil }  // a failed HRESULT – e.g. not below a sync root
        return PoolFile.providerName(fromProviderInfo: buffer)
    }
}
#endif
