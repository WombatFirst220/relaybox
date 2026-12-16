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
    /// Where the AI CLIs are looked for: `$PATH`, then the usual install folders (an app started by launchd sees a
    /// short `$PATH` only).
    public static var searchPaths: [String] {
        let home = RelayboxPaths.home
        let dirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        return dirs + [
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
    }

    /// The first executable `name` in `searchPaths` (default: `AIRunner.searchPaths`), or nil.
    public static func findBinary(_ name: String, searchPaths dirs: [String]? = nil) -> String? {
        for dir in dirs ?? searchPaths where !dir.isEmpty {
            let full = "\(dir)/\(name)"
            if FileManager.default.isExecutableFile(atPath: full) {
                return full
            }
        }
        return nil
    }

    /// The AI CLIs found in `searchPaths` (default: `AIRunner.searchPaths`), in the order of `DriveKind.allCases`.
    public static func installedDrives(searchPaths dirs: [String]? = nil) -> [DriveKind] {
        let dirs = dirs ?? searchPaths
        return DriveKind.allCases.filter { findBinary($0.binaryName, searchPaths: dirs) != nil }
    }

    /// Command-line arguments for each AI CLI.
    /// - interactive: start a session that keeps running, optionally with a first prompt.
    /// - one-shot (`interactive: false`): answer `prompt` and exit (print mode).
    /// Antigravity (`agy`) has no `chat` subcommand: `-i` starts with a first prompt, `-p` prints one answer.
    /// A prompt that starts with `-` (after leading spaces/line breaks) gets one space in front, so no CLI can read
    /// a free task like `rb claude "--dangerously-skip-permissions"` as one of its options.
    /// `allowCommands` (one-shot only) says whether the AI may run commands in the folder (tests). Only switches that
    /// were tried out are passed: `claude` runs nothing in print mode unless `--allowedTools Bash` follows the prompt
    /// (in front of it the prompt would be taken as its value); `agy` runs commands without asking unless
    /// `--mode plan` comes before `-p`. `codex` and `copilot` stay as they are – their own settings decide.
    public static func arguments(for drive: DriveKind, prompt: String?, interactive: Bool,
                                 allowCommands: Bool = true) -> [String] {
        let raw = prompt ?? ""
        let trimmed = String(raw.drop(while: { $0.isWhitespace }))
        let prompt = trimmed.hasPrefix("-") ? " " + trimmed : raw
        if interactive {
            guard !prompt.isEmpty else { return [] }
            switch drive {
            case .claude, .codex: return [prompt]
            case .agy, .copilot: return ["-i", prompt]
            }
        }
        switch drive {
        case .claude: return allowCommands ? ["-p", prompt, "--allowedTools", "Bash"] : ["-p", prompt]
        case .codex: return ["exec", prompt]
        case .agy: return allowCommands ? ["-p", prompt] : ["--mode", "plan", "-p", prompt]
        case .copilot: return ["-p", prompt]
        }
    }

    /// True when Relaybox passes a confirmed switch for `allowCommands` to this AI CLI (see `arguments`).
    public static func controlsCommandRights(_ drive: DriveKind) -> Bool {
        drive == .claude || drive == .agy
    }

    /// Launches the AI CLI interactively attached to the current TTY, blocking until exit.
    public static func launchInteractive(drive: DriveKind, cwd: String, initialPrompt: String? = nil) -> Int32 {
        guard let bin = findBinary(drive.binaryName) else {
            Console.writeError("Fehler: `\(drive.binaryName)` nicht im PATH gefunden.\n")
            return 127
        }
        let args = arguments(for: drive, prompt: initialPrompt, interactive: true)
        return spawnInteractive(executable: bin, args: args, cwd: cwd)
    }

    /// Runs a one-shot non-interactive prompt and captures stdout/stderr.
    public static func runPrompt(drive: DriveKind, cwd: String, prompt: String, allowCommands: Bool = true) -> GitSync.ShellResult {
        guard let bin = findBinary(drive.binaryName) else {
            return GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "`\(drive.binaryName)` nicht gefunden.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: "Projektordner fehlt auf diesem Rechner: \(cwd)")
        }
        let args = arguments(for: drive, prompt: prompt, interactive: false, allowCommands: allowCommands)
        // a review takes minutes: Ctrl-C in the terminal must end the AI as well, not only rb
        return Shell.run(executable: bin, arguments: args, cwd: cwd, forwardInterrupt: true)
    }

    private static func spawnInteractive(executable: String, args: [String], cwd: String) -> Int32 {
        // Never start an AI in whatever folder rb was called from: it would edit and commit in the wrong repository.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            Console.writeError("Projektordner fehlt auf diesem Rechner: \(cwd) – erst `rb sync` für das Projekt ausführen.\n")
            return 126
        }
        let prevCwd = FileManager.default.currentDirectoryPath
        guard FileManager.default.changeCurrentDirectoryPath(cwd) else {
            Console.writeError("Konnte nicht in den Projektordner wechseln: \(cwd)\n")
            return 126
        }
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
            // Report every failed start the same way the shell does (126 = found but could not be run),
            // not as a raw errno that callers would mistake for the AI's own exit code.
            return 126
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
