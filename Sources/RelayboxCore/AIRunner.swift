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
    /// Where the AI CLIs (and `git`, `gh`, `ssh`) are looked for: `$PATH`, then the usual install folders (an app
    /// started by launchd sees a short `$PATH` only).
    public static var searchPaths: [String] {
        searchPaths(environment: ProcessInfo.processInfo.environment, home: RelayboxPaths.home)
    }

    /// `searchPaths` for the given environment and home folder: the entries of `PATH` (split by
    /// `PathRules.searchPathEntries`, `:` resp. `;`), then – POSIX – the usual install folders. The fixed folders of
    /// Windows come with the Windows start of the AI CLIs; until then only `PATH` counts there.
    static func searchPaths(environment: [String: String], home: String, style: PathStyle = .current) -> [String] {
        let dirs = PathRules.searchPathEntries(environmentValue("PATH", in: environment, style: style) ?? "", style: style)
        guard style == .posix else { return dirs }
        return dirs + [
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
    }

    /// The value of the environment variable `name`; under Windows the name is matched without regard to case (there
    /// `PATH` is usually spelled `Path`).
    public static func environmentValue(_ name: String, in environment: [String: String], style: PathStyle = .current) -> String? {
        if let value = environment[name] { return value }
        guard style == .windows else { return nil }
        return environment.first { $0.key.uppercased() == name.uppercased() }?.value
    }

    /// A program found by `locate`: its full path and whether it is a real program (`.executable`) or – Windows
    /// only – a script link (`.cmd`/`.bat`), which runs through `cmd.exe` and must never get free text.
    public struct FoundTool: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case executable
            case script
        }
        public let path: String
        public let kind: Kind

        public init(path: String, kind: Kind) {
            self.path = path
            self.kind = kind
        }
    }

    /// The endings Windows tries when `PATHEXT` isn't set.
    public static let defaultPathExt = ".COM;.EXE;.BAT;.CMD"

    /// The first `name` in `dirs`, as pure function (`exists` is asked for each candidate path).
    /// POSIX: `<Ordner>/<name>`, always `.executable`. Windows style: a name that already ends in `.exe`, `.com`,
    /// `.cmd` or `.bat` is looked for as it is; otherwise with the endings from `pathExt` (the value of `PATHEXT`, empty
    /// or nil: `.COM;.EXE;.BAT;.CMD`) – first `.exe`/`.com` through **all** folders, only then `.cmd`/`.bat`, so a real
    /// program later in the search path wins over a script link earlier in it (npm puts `claude.cmd` there). Other
    /// endings from `PATHEXT` (`.JS`, `.VBS`, …) are never taken, nor a file without ending.
    public static func locate(_ name: String, searchPaths dirs: [String], pathExt: String? = nil,
                              style: PathStyle = .current,
                              exists: (String) -> Bool = AIRunner.isRunnableFile) -> FoundTool? {
        let dirs = dirs.filter { !$0.isEmpty }
        guard !name.isEmpty else { return nil }
        switch style {
        case .posix:
            for dir in dirs {
                let full = "\(dir)/\(name)"
                if exists(full) { return FoundTool(path: full, kind: .executable) }
            }
            return nil
        case .windows:
            func join(_ dir: String, _ file: String) -> String {
                dir.last.map(style.isSeparator) == true ? dir + file : dir + "\\" + file
            }
            let lower = name.lowercased()
            if let ending = (programEndings + scriptEndings).first(where: { lower.hasSuffix($0) }) {
                let kind: FoundTool.Kind = programEndings.contains(ending) ? .executable : .script
                for dir in dirs where exists(join(dir, name)) { return FoundTool(path: join(dir, name), kind: kind) }
                return nil
            }
            var endings = PathRules.searchPathEntries(pathExt ?? "", style: .windows)
                .map { ending in (ending.hasPrefix(".") ? ending : "." + ending).lowercased() }
            if endings.isEmpty { endings = PathRules.searchPathEntries(defaultPathExt, style: .windows).map { $0.lowercased() } }
            let groups: [(endings: [String], kind: FoundTool.Kind)] = [
                (endings.filter(programEndings.contains), .executable),
                (endings.filter(scriptEndings.contains), .script)
            ]
            for group in groups {
                for dir in dirs {
                    for ending in group.endings where exists(join(dir, name + ending)) {
                        return FoundTool(path: join(dir, name + ending), kind: group.kind)
                    }
                }
            }
            return nil
        }
    }

    /// Endings of real programs and of script links under Windows (lower case).
    static let programEndings = [".exe", ".com"]
    static let scriptEndings = [".cmd", ".bat"]

    /// True for a file that can be started (POSIX: executable; Windows: exists) – never for a folder.
    public static func isRunnableFile(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else { return false }
        #if os(Windows)
        return true
        #else
        return FileManager.default.isExecutableFile(atPath: path)
        #endif
    }

    /// `name` in `searchPaths` (default: `AIRunner.searchPaths`) with the `PATHEXT` of this process.
    public static func findTool(_ name: String, searchPaths dirs: [String]? = nil) -> FoundTool? {
        let env = ProcessInfo.processInfo.environment
        return locate(name, searchPaths: dirs ?? searchPaths, pathExt: environmentValue("PATHEXT", in: env))
    }

    /// The first executable `name` in `searchPaths` (default: `AIRunner.searchPaths`), or nil – the path of `locate`.
    public static func findBinary(_ name: String, searchPaths dirs: [String]? = nil) -> String? {
        findTool(name, searchPaths: dirs)?.path
    }

    /// Like `findBinary`, but only a real program – never a script link (Windows `.cmd`/`.bat`, which runs through
    /// `cmd.exe` and can't take arguments safely). For `git`, `gh` and `ssh`, which get paths and texts from the pool.
    public static func findExecutable(_ name: String, searchPaths dirs: [String]? = nil) -> String? {
        guard let tool = findTool(name, searchPaths: dirs), tool.kind == .executable else { return nil }
        return tool.path
    }

    /// The AI CLIs found in `searchPaths` (default: `AIRunner.searchPaths`), in the order of `DriveKind.allCases`.
    public static func installedDrives(searchPaths dirs: [String]? = nil) -> [DriveKind] {
        let dirs = dirs ?? searchPaths
        return DriveKind.allCases.filter { findBinary($0.binaryName, searchPaths: dirs) != nil }
    }

    /// The start option that hands an AI CLI its model – the one table for it (from `--help`: claude 2.1.349,
    /// codex 0.178.0, agy 1.5.32; for Copilot only from the vendor's documentation). An AI missing here takes no model
    /// as a start option: nothing is passed then (`modelArguments` gives nil, the caller says so).
    static let modelOption: [DriveKind: String] = [.claude: "--model", .codex: "-m", .agy: "--model", .copilot: "--model"]

    /// The arguments that hand `drive` its model, each an element of its own (`["--model", "opus"]`, codex
    /// `["-m", "<Modell>"]`): `[]` without a model, nil when the AI takes no model as a start option. A `ModelName` can't
    /// start with `-` or hold spaces, so it is never read as another option.
    public static func modelArguments(for drive: DriveKind, model: ModelName?) -> [String]? {
        guard let option = modelOption[drive] else { return nil }
        guard let model else { return [] }
        return [option, model.value]
    }

    /// Whether Relaybox can hand `drive` a model as a start option.
    public static func takesModel(_ drive: DriveKind) -> Bool {
        modelOption[drive] != nil
    }

    /// Said when a model is set but the AI takes none as a start option.
    public static func modelNotTakenMessage(_ drive: DriveKind) -> String {
        "\(drive.label) nimmt kein Modell als Startangabe an – sie läuft mit dem Modell, das dort eingestellt ist."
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
    /// `model` (`modelArguments`) comes before everything that carries the prompt – for `codex exec` right after
    /// `exec`; an interactive start without a prompt carries it alone. Without a model the lists are as before.
    public static func arguments(for drive: DriveKind, prompt: String?, interactive: Bool,
                                 allowCommands: Bool = true, model: ModelName? = nil) -> [String] {
        let raw = prompt ?? ""
        let trimmed = String(raw.drop(while: { $0.isWhitespace }))
        let prompt = trimmed.hasPrefix("-") ? " " + trimmed : raw
        let m = modelArguments(for: drive, model: model) ?? []
        if interactive {
            guard !prompt.isEmpty else { return m }
            switch drive {
            case .claude, .codex: return m + [prompt]
            case .agy, .copilot: return m + ["-i", prompt]
            }
        }
        switch drive {
        case .claude: return m + (allowCommands ? ["-p", prompt, "--allowedTools", "Bash"] : ["-p", prompt])
        case .codex: return ["exec"] + m + [prompt]
        case .agy: return m + (allowCommands ? ["-p", prompt] : ["--mode", "plan", "-p", prompt])
        case .copilot: return m + ["-p", prompt]
        }
    }

    /// True when Relaybox passes a confirmed switch for `allowCommands` to this AI CLI (see `arguments`).
    public static func controlsCommandRights(_ drive: DriveKind) -> Bool {
        drive == .claude || drive == .agy
    }

    /// Launches the AI CLI interactively attached to the current TTY, blocking until exit.
    /// `model` goes to the AI as its own start option (`arguments`); a design session passes the program of its
    /// `DesignDrive` (`cli`) and its first prompt – for Claude Design `--model` comes before `"/design …"`.
    /// `environment`: variables set for the AI (and every `rb` it calls) on top of this process's.
    public static func launchInteractive(drive: DriveKind, cwd: String, initialPrompt: String? = nil,
                                         model: ModelName? = nil, environment: [String: String] = [:]) -> Int32 {
        guard let bin = findBinary(drive.binaryName) else {
            Console.writeError("Fehler: `\(drive.binaryName)` nicht im PATH gefunden.\n")
            return 127
        }
        let args = arguments(for: drive, prompt: initialPrompt, interactive: true, model: model)
        return spawnInteractive(executable: bin, args: args, cwd: cwd, environment: environment)
    }

    /// Runs a one-shot non-interactive prompt and captures stdout/stderr.
    public static func runPrompt(drive: DriveKind, cwd: String, prompt: String, allowCommands: Bool = true,
                                 model: ModelName? = nil) -> GitSync.ShellResult {
        guard let bin = findBinary(drive.binaryName) else {
            return GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "`\(drive.binaryName)` nicht gefunden.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: "Projektordner fehlt auf diesem Rechner: \(cwd)")
        }
        let args = arguments(for: drive, prompt: prompt, interactive: false, allowCommands: allowCommands, model: model)
        // a review takes minutes: Ctrl-C in the terminal must end the AI as well, not only rb
        return Shell.run(executable: bin, arguments: args, cwd: cwd, forwardInterrupt: true)
    }

    private static func spawnInteractive(executable: String, args: [String], cwd: String,
                                         environment: [String: String] = [:]) -> Int32 {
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
        let envStrings = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
            .map { "\($0.key)=\($0.value)" }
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
