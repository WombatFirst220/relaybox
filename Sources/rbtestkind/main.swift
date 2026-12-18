// rbtestkind – a small child process for the tests of `Shell` (macOS, Linux, Windows). Not a product, never shipped.
//
//   rbtestkind echo <Text …>                    the texts with spaces between them and a line break
//   rbtestkind schlaf <s> [Datei]               waits s seconds, then creates <Datei> (if given)
//   rbtestkind laerm <Bytes stdout> <Bytes stderr>  first that many bytes to stderr, then to stdout
//   rbtestkind enkel <s> [Datei]                starts itself with `schlaf <s> [Datei]` (sharing stdout/stderr) and waits
//                                               for it – <Datei> appears only if the grandchild wasn't ended before; the
//                                               grandchild stays in the child's process group (like a shell's helpers)
//   rbtestkind verlasse <s> [Datei]             like `enkel`, but doesn't wait: ends at once, the grandchild goes on
//                                               holding stdout/stderr
//   rbtestkind stur <s>                         like `schlaf`, but SIGINT and SIGTERM don't end it (only SIGKILL)
//   rbtestkind argumente <…>                    every argument on a line of its own
//   rbtestkind eingabe                          copies its standard input to stdout, up to its end
//   rbtestkind umgebung <Name>                  the value of the environment variable (exit 1 when it isn't set)
//   rbtestkind halte <Datei> <s> [teilen]       opens <Datei> and holds it open s seconds – under Windows like a sync
//                                               program or virus scanner (others may read, but neither write nor
//                                               replace it; with `teilen` they may also write and delete, as a careful
//                                               sync program allows); once it is open, `<Datei>.offen` appears
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif os(Windows)
import ucrt
import WinSDK
#endif

#if !os(Windows)
// Like a shell (the tests used /bin/sh before), start with no blocked signals: under Linux a child started from a
// dispatch thread inherits that thread's blocked signals (Foundation doesn't reset them), and Ctrl-C would not reach it.
var noBlockedSignals = sigset_t()
sigemptyset(&noBlockedSignals)
sigprocmask(SIG_SETMASK, &noBlockedSignals, nil)
#endif

let arguments = Array(CommandLine.arguments.dropFirst())

func write(_ handle: FileHandle, _ text: String) {
    handle.write(Data(text.utf8))
}

func fail(_ text: String) -> Never {
    write(FileHandle.standardError, "rbtestkind: \(text)\n")
    exit(2)
}

func number(_ index: Int) -> Double {
    guard index < arguments.count, let value = Double(arguments[index]), value >= 0 else {
        fail("Zahl fehlt bei „\(arguments.first ?? "")“")
    }
    return value
}

/// `count` bytes in blocks, so a large amount doesn't sit in memory at once.
func flood(_ handle: FileHandle, _ count: Int) {
    let block = Data(repeating: UInt8(ascii: "x"), count: 64 * 1024)
    var left = count
    while left > 0 {
        let n = min(left, block.count)
        handle.write(block.prefix(n))
        left -= n
    }
}

#if os(Windows)
/// One argument for a Windows command line, quoted the way the C runtime splits it again.
func quotedForWindows(_ argument: String) -> String {
    guard argument.isEmpty || argument.contains(where: { " \t\"".contains($0) }) else { return argument }
    var quoted = "\""
    var backslashes = 0
    for character in argument {
        if character == "\\" {
            backslashes += 1
            continue
        }
        if character == "\"" {
            quoted += String(repeating: "\\", count: backslashes * 2 + 1)
        } else {
            quoted += String(repeating: "\\", count: backslashes)
        }
        backslashes = 0
        quoted.append(character)
    }
    return quoted + String(repeating: "\\", count: backslashes * 2) + "\""
}
#endif

/// Starts this program again with `childArguments`, sharing stdout and stderr. POSIX: with `posix_spawn` itself, so the
/// grandchild stays in this process's group – Foundation would give it a group of its own. Windows: with
/// `CreateProcessW` itself and this process's standard handles – Foundation's `Process` would give the grandchild `NUL`
/// instead, and its manager thread waits for the grandchild, so `verlasse` wouldn't end at once. Returns a way to wait
/// for it.
func startSelf(_ childArguments: [String]) -> () -> Void {
    let me = Bundle.main.executablePath ?? CommandLine.arguments[0]
    #if os(Windows)
    var startup = STARTUPINFOW()
    startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
    startup.dwFlags = DWORD(STARTF_USESTDHANDLES)
    startup.hStdInput = GetStdHandle(STD_INPUT_HANDLE)
    startup.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE)
    startup.hStdError = GetStdHandle(STD_ERROR_HANDLE)
    for handle in [startup.hStdInput, startup.hStdOutput, startup.hStdError] {
        if let handle, handle != INVALID_HANDLE_VALUE {
            _ = SetHandleInformation(handle, DWORD(HANDLE_FLAG_INHERIT), DWORD(HANDLE_FLAG_INHERIT))
        }
    }
    var info = PROCESS_INFORMATION()
    var commandLine = Array(([me] + childArguments).map(quotedForWindows).joined(separator: " ").utf16) + [0]
    guard CreateProcessW(nil, &commandLine, nil, nil, true, 0, nil, nil, &startup, &info) else {
        fail("konnte mich nicht selbst starten (\(GetLastError()))")
    }
    CloseHandle(info.hThread)
    let process = info.hProcess
    return { _ = WaitForSingleObject(process, INFINITE) }
    #else
    let argv: [UnsafeMutablePointer<CChar>?] = ([me] + childArguments).map { strdup($0) } + [nil]
    let envp: [UnsafeMutablePointer<CChar>?] = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    var pid: pid_t = 0
    let status = posix_spawn(&pid, me, nil, nil, argv, envp)
    guard status == 0 else { fail("konnte mich nicht selbst starten (\(status))") }
    return {
        var code: Int32 = 0
        while waitpid(pid, &code, 0) == -1, errno == EINTR {}
    }
    #endif
}

guard let command = arguments.first else {
    fail("Befehl fehlt (echo, schlaf, laerm, enkel, verlasse, stur, argumente, eingabe, umgebung, halte)")
}

switch command {
case "echo":
    write(FileHandle.standardOutput, arguments.dropFirst().joined(separator: " ") + "\n")
case "schlaf":
    Thread.sleep(forTimeInterval: number(1))
    if arguments.count > 2 { _ = FileManager.default.createFile(atPath: arguments[2], contents: Data("wach\n".utf8)) }
case "laerm":
    let out = Int(number(1)), err = Int(number(2))
    flood(FileHandle.standardError, err)
    flood(FileHandle.standardOutput, out)
case "enkel":
    let wait = startSelf(["schlaf", String(number(1))] + arguments.dropFirst(2))
    wait()
case "verlasse":
    _ = startSelf(["schlaf", String(number(1))] + arguments.dropFirst(2))
case "stur":
    let seconds = number(1)
    #if !os(Windows)
    signal(SIGINT, SIG_IGN)
    signal(SIGTERM, SIG_IGN)
    #endif
    Thread.sleep(forTimeInterval: seconds)
case "eingabe":
    write(FileHandle.standardOutput, String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self))
case "argumente":
    for argument in arguments.dropFirst() {
        write(FileHandle.standardOutput, argument + "\n")
    }
case "umgebung":
    guard arguments.count > 1 else { fail("Name fehlt") }
    guard let value = ProcessInfo.processInfo.environment[arguments[1]] else { exit(1) }
    write(FileHandle.standardOutput, value + "\n")
case "halte":
    guard arguments.count > 2 else { fail("Datei und Sekunden fehlen") }
    let path = arguments[1]
    let seconds = number(2)
    #if os(Windows)
    // as the Windows API wants it: `\` only, without the `/` Foundation may put in front of a drive (`/C:/…`)
    var native = path.replacingOccurrences(of: "/", with: "\\")
    let head = Array(native.prefix(3))
    if head.count == 3, head[0] == "\\", head[1].isLetter, head[2] == ":" { native.removeFirst() }
    // only FILE_SHARE_READ: replacing (MoveFileExW) or writing the file fails while it is open; `teilen` also shares
    // writing and deleting
    let share = arguments.count > 3 && arguments[3] == "teilen"
        ? DWORD(truncatingIfNeeded: FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        : DWORD(truncatingIfNeeded: FILE_SHARE_READ)
    let opened = native.withCString(encodedAs: UTF16.self) {
        CreateFileW($0, DWORD(truncatingIfNeeded: GENERIC_READ), share, nil,
                    DWORD(truncatingIfNeeded: OPEN_EXISTING), DWORD(truncatingIfNeeded: FILE_ATTRIBUTE_NORMAL), nil)
    }
    guard let handle = opened, handle != INVALID_HANDLE_VALUE else { fail("konnte \(path) nicht öffnen (\(GetLastError()))") }
    defer { CloseHandle(handle) }
    #else
    guard let handle = FileHandle(forReadingAtPath: path) else { fail("konnte \(path) nicht öffnen") }
    defer { try? handle.close() }
    #endif
    _ = FileManager.default.createFile(atPath: path + ".offen", contents: Data("offen\n".utf8))
    Thread.sleep(forTimeInterval: seconds)
default:
    fail("unbekannter Befehl „\(command)“")
}
exit(0)
