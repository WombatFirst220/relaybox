import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

/// What the system says about this machine and the running program – the only place for these system calls.
/// POSIX: `gethostname`, `getuid`, `_NSGetExecutablePath` (macOS), `/proc/self/exe` (Linux). Windows:
/// `GetComputerNameExW(ComputerNameDnsHostname)` and `GetModuleFileNameW` (gebaut und getestet in der CI, Job
/// `test-windows`).
public enum HostInfo {
    /// The machine's own host name as the system reports it (as `hostname` prints it); nil when it can't be asked.
    /// Unlike `ProcessInfo.hostName`, which may answer with a reverse-DNS name that changes with the network, this stays
    /// the same.
    public static func hostName() -> String? {
        #if os(Windows)
        var size: DWORD = 0
        // the first call only says how many characters (with the closing zero) the name needs
        _ = GetComputerNameExW(ComputerNameDnsHostname, nil, &size)
        guard size > 0 else { return nil }
        var buffer = [WCHAR](repeating: 0, count: Int(size) + 1)
        size = DWORD(buffer.count)
        guard GetComputerNameExW(ComputerNameDnsHostname, &buffer, &size) else { return nil }
        let name = String(decoding: buffer.prefix(Int(size)).prefix { $0 != 0 }, as: UTF16.self)
        return name.isEmpty ? nil : name
        #else
        var buffer = [CChar](repeating: 0, count: 256)
        guard gethostname(&buffer, buffer.count) == 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        #endif
    }

    /// The name of this machine in refs (`refs/relaybox/<machine>/…`): the host name (`hostName`, else
    /// `ProcessInfo.hostName`) made fit by `machineName(fromHostName:)`.
    public static var machineName: String {
        machineName(fromHostName: hostName() ?? ProcessInfo.processInfo.hostName)
    }

    /// A host name as machine name: without `.local`, dots become `-` as they always did (parked refs keep their
    /// name), cleaned up by `RelayboxConfig.sanitizedMachineName`; `machine` when nothing is left.
    /// `buero-mac.local` → `buero-mac`, `bauserver.example.ts.net` → `bauserver-example-ts-net`.
    public static func machineName(fromHostName raw: String) -> String {
        let host = raw.hasSuffix(".local") ? String(raw.dropLast(".local".count)) : raw
        let clean = RelayboxConfig.sanitizedMachineName(host.replacingOccurrences(of: ".", with: "-"))
        return clean.isEmpty ? "machine" : clean
    }

    /// The user id of this process (`getuid`) – for the freedesktop.org trash on another drive (`.Trash-<uid>`). Windows
    /// has no such number: 0 there (Relaybox uses no freedesktop trash under Windows).
    public static var userID: UInt32 {
        #if os(Windows)
        return 0
        #else
        return UInt32(getuid())
        #endif
    }

    /// The path of the running program with every link resolved; nil when the system doesn't say.
    public static func executablePath() -> String? {
        #if os(Linux)
        guard let raw = try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") else { return nil }
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
        #elseif canImport(Darwin)
        var size: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &size)
        var buffer = [CChar](repeating: 0, count: Int(size) + 1)
        guard _NSGetExecutablePath(&buffer, &size) == 0 else { return nil }
        let raw = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
        #elseif os(Windows)
        // the buffer grows until the whole path fits (a cut path returns the buffer size and ERROR_INSUFFICIENT_BUFFER)
        var buffer = [WCHAR](repeating: 0, count: Int(MAX_PATH) + 1)
        while buffer.count <= 32_768 {
            let length = Int(GetModuleFileNameW(nil, &buffer, DWORD(buffer.count)))
            if length == 0 { return nil }
            if length < buffer.count {
                let raw = String(decoding: buffer.prefix(length), as: UTF16.self)
                return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
            }
            buffer = [WCHAR](repeating: 0, count: buffer.count * 2)
        }
        return nil
        #else
        return nil
        #endif
    }
}
