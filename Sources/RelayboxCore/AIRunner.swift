import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Writes to the standard streams without touching the C globals `stdout`/`stderr`,
/// which Swift 6 rejects as not concurrency-safe on Linux (Glibc).
public enum Console {
    public static func writeError(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }

    /// Flushes all C stdio output streams (`print` buffers through stdio).
    public static func flush() {
        fflush(nil)
    }
}

/// Launches AI CLIs (`claude`, `codex`, `agy`, `copilot`) interactively in a project folder
/// with clean TTY handoff (`posix_spawn` + `waitpid`), and runs non-interactive prompts.
public enum AIRunner {
    #if !os(iOS)
    public static func findBinary(_ name: String) -> String? {
        let home = NSHomeDirectory()
        var dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        dirs += [
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
        for dir in dirs where !dir.isEmpty {
            let full = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    public static func installedDrives() -> [DriveKind] {
        DriveKind.allCases.filter { findBinary($0.binaryName) != nil }
    }

    /// Launches the AI CLI interactively attached to the current TTY, blocking until exit.
    public static func launchInteractive(drive: DriveKind, cwd: String, initialPrompt: String? = nil) -> Int32 {
        guard let bin = findBinary(drive.binaryName) else {
            Console.writeError("Fehler: `\(drive.binaryName)` nicht im PATH gefunden.\n")
            return 127
        }
        var args: [String] = []
        if let prompt = initialPrompt, !prompt.isEmpty {
            switch drive {
            case .claude: args.append(prompt)
            case .codex: args.append(prompt)
            case .agy: args += ["chat", prompt]
            case .copilot: args += ["-i", prompt]
            }
        }
        return spawnInteractive(executable: bin, args: args, cwd: cwd)
    }

    /// Runs a one-shot non-interactive prompt and captures stdout/stderr.
    public static func runPrompt(drive: DriveKind, cwd: String, prompt: String) -> GitSync.ShellResult {
        guard let bin = findBinary(drive.binaryName) else {
            return GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "`\(drive.binaryName)` nicht gefunden.")
        }
        var args: [String] = []
        switch drive {
        case .claude: args = ["-p", prompt]
        case .codex: args = ["exec", prompt]
        case .agy: args = ["chat", "-p", prompt]
        case .copilot: args = ["-p", prompt]
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: cwd)
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return GitSync.ShellResult(
                exitCode: p.terminationStatus,
                stdout: String(decoding: outData, as: UTF8.self),
                stderr: String(decoding: errData, as: UTF8.self)
            )
        } catch {
            return GitSync.ShellResult(exitCode: -1, stdout: "", stderr: error.localizedDescription)
        }
    }

    private static func spawnInteractive(executable: String, args: [String], cwd: String) -> Int32 {
        let prevCwd = FileManager.default.currentDirectoryPath
        _ = FileManager.default.changeCurrentDirectoryPath(cwd)
        defer { _ = FileManager.default.changeCurrentDirectoryPath(prevCwd) }

        let prevInt = signal(SIGINT, SIG_IGN)
        defer { signal(SIGINT, prevInt) }

        let argvStrings = [executable] + args
        let cArgs: [UnsafeMutablePointer<CChar>?] = argvStrings.map { strdup($0) } + [nil]
        defer { for ptr in cArgs { if let ptr { free(ptr) } } }
        // Build envp from ProcessInfo instead of the C global `environ` (not concurrency-safe under Swift 6 on Linux).
        let envStrings = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
        let cEnv: [UnsafeMutablePointer<CChar>?] = envStrings.map { strdup($0) } + [nil]
        defer { for ptr in cEnv { if let ptr { free(ptr) } } }

        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, nil, nil, cArgs, cEnv)
        guard status == 0 else {
            return status
        }
        var waitStatus: Int32 = 0
        while waitpid(pid, &waitStatus, 0) < 0 && errno == EINTR {}
        if (waitStatus & 0x7f) == 0 {
            return (waitStatus >> 8) & 0xff
        }
        return 1
    }
    #endif
}
