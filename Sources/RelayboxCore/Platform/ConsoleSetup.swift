import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import WinSDK
#endif

#if !os(iOS)
/// The console of `rb`: whether a standard stream is a terminal, reading a line, preparing the console at start.
/// The only place for these system calls, so `rb` and the cockpit stay free of them (`isatty` and friends).
extension Console {
    /// One of the three standard streams.
    public enum Stream: Sendable {
        case stdin, stdout, stderr
    }

    /// Prepares the console before a command runs. POSIX: nothing to do – the terminal already speaks UTF-8 and
    /// understands escape sequences. Windows: comes with the Windows console setup (code page, escape sequences).
    public static func prepare() {}

    /// The stream is a terminal (not a file, not a pipe). POSIX: `isatty`. Windows: the handle is a console
    /// (`GetConsoleMode` succeeds).
    public static func isTerminal(_ stream: Stream) -> Bool {
        #if os(Windows)
        let handle: HANDLE?
        switch stream {
        case .stdin: handle = GetStdHandle(STD_INPUT_HANDLE)
        case .stdout: handle = GetStdHandle(STD_OUTPUT_HANDLE)
        case .stderr: handle = GetStdHandle(STD_ERROR_HANDLE)
        }
        guard let handle, handle != INVALID_HANDLE_VALUE else { return false }
        var mode: DWORD = 0
        return GetConsoleMode(handle, &mode)
        #else
        let fd: Int32
        switch stream {
        case .stdin: fd = STDIN_FILENO
        case .stdout: fd = STDOUT_FILENO
        case .stderr: fd = STDERR_FILENO
        }
        return isatty(fd) != 0
        #endif
    }

    /// One line from stdin without its line end; nil at the end of input (no terminal, closed pipe).
    public static func readLine() -> String? {
        Swift.readLine()
    }
}
#endif
