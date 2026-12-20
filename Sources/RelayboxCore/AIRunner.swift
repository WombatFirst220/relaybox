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
    /// `PathRules.searchPathEntries`, `:` resp. `;`), then the usual install folders – POSIX `~/.local/bin`, npm, nvm,
    /// Homebrew, `/usr/local/bin`, `/usr/bin`; Windows `windowsInstallFolders` (a folder whose variable isn't set is
    /// left out).
    static func searchPaths(environment: [String: String], home: String, style: PathStyle = .current) -> [String] {
        let dirs = PathRules.searchPathEntries(environmentValue("PATH", in: environment, style: style) ?? "", style: style)
        guard style == .posix else { return dirs + windowsInstallFolders(environment: environment, home: home) }
        return dirs + [
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.nvm/current/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin"
        ]
    }

    /// The install folders of the AI CLIs, `git` and `gh` under Windows, looked at after `PATH`:
    /// `%USERPROFILE%\.local\bin` (Claude Code), `%LOCALAPPDATA%\agy\bin`, `%APPDATA%\npm`,
    /// `%LOCALAPPDATA%\Microsoft\WinGet\Links`, `%ProgramFiles%\Git\cmd`, `%ProgramFiles%\GitHub CLI`. `home` stands for
    /// `%USERPROFILE%` (`RelayboxPaths.home`); only absolute Windows paths count.
    static func windowsInstallFolders(environment: [String: String], home: String) -> [String] {
        func below(_ variable: String?, _ relative: String) -> String? {
            guard let base = variable, PathRules.isAbsolute(base, style: .windows) else { return nil }
            return PathRules.join(base, relative, style: .windows)
        }
        let value = { (name: String) in environmentValue(name, in: environment, style: .windows) }
        return [
            below(home, ".local\\bin"),
            below(value("LOCALAPPDATA"), "agy\\bin"),
            below(value("APPDATA"), "npm"),
            below(value("LOCALAPPDATA"), "Microsoft\\WinGet\\Links"),
            below(value("ProgramFiles"), "Git\\cmd"),
            below(value("ProgramFiles"), "GitHub CLI")
        ].compactMap { $0 }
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

    // MARK: - Starting safely (Windows: script links)

    /// How an AI CLI is started, decided by `launchDecision`.
    public enum LaunchDecision: Equatable, Sendable {
        /// Start this program with these arguments (each its own element).
        case start(executable: String, arguments: [String])
        /// Don't start; say this sentence.
        case refuse(String)
    }

    /// The longest command line Relaybox hands Windows (the system takes 32 767 characters; the rest is room).
    public static let windowsCommandLineLimit = 32_000

    /// The characters `cmd.exe` interprets on a command line – none of them may reach it in an argument of a script
    /// link (`&`, `|`, `<`, `>`, `^`, `%`, `!`, `"`, round brackets – and whitespace, which splits arguments there).
    /// `ModelName` allows none of them (test).
    public static let cmdInterpretedCharacters: Set<Character> = ["&", "|", "<", ">", "^", "%", "!", "\"", "(", ")"]

    /// True when `text` holds a character `cmd.exe` interprets or whitespace.
    static func hasCmdInterpretedCharacter(_ text: String) -> Bool {
        text.contains { cmdInterpretedCharacters.contains($0) || $0.isWhitespace }
    }

    /// The characters a script link's own path may not hold: what `cmd.exe` interprets (also inside the quotes Windows
    /// puts around a path with spaces – they then break its quote rule) plus `@ , ; =`, which split the first word when
    /// the path has no spaces.
    static let cmdUnsafePathCharacters: Set<Character> = cmdInterpretedCharacters.union(["@", ",", ";", "="])

    /// How to start `tool` with `arguments` – a pure function, the same on every system (`style`).
    /// - a real program (`.executable`): as it is; under Windows only while the command line stays within
    ///   `windowsCommandLineLimit`.
    /// - a script link (`.script`, Windows `.cmd`/`.bat`) without free text: through `interpreter`
    ///   (`cmd.exe /d /c <Pfad> <Argumente>` – `/d`: no AutoRun commands). Model arguments (`modelArguments`) are no free
    ///   text and stay (never left out, decision 66) – they hold none of `cmdInterpretedCharacters`; an argument that
    ///   does is refused like a prompt.
    /// - a script link with free text (a prompt from the pool) or a path `cmd.exe` would misread: refused – `cmd.exe`
    ///   follows quoting rules of its own that no program can meet for any text („BatBadBut“).
    public static func launchDecision(tool: FoundTool, arguments: [String], hasFreeText: Bool,
                                      style: PathStyle = .current, interpreter: String = "cmd.exe") -> LaunchDecision {
        guard style == .windows else { return .start(executable: tool.path, arguments: arguments) }
        let name = toolName(tool.path)
        var executable = tool.path
        var args = arguments
        if tool.kind == .script {
            if hasFreeText || arguments.contains(where: hasCmdInterpretedCharacter) {
                return .refuse(scriptOnlyMessage(name: name, file: tool.path))
            }
            if tool.path.contains(where: cmdUnsafePathCharacters.contains) {
                return .refuse(unsafeScriptPathMessage(name: name, file: tool.path))
            }
            executable = interpreter
            args = ["/d", "/c", tool.path] + arguments
        }
        let length = windowsCommandLine(executable: executable, arguments: args).utf16.count
        if length > windowsCommandLineLimit { return .refuse(tooLongMessage(length)) }
        return .start(executable: executable, arguments: args)
    }

    /// Whether `tool` can take a prompt: a real program always; a script link under Windows never (`launchDecision`).
    public static func canTakePrompt(_ tool: FoundTool, style: PathStyle = .current) -> Bool {
        !(style == .windows && tool.kind == .script)
    }

    /// The name of the program at `path` without folder and ending (`C:\…\npm\codex.cmd` → `codex`).
    static func toolName(_ path: String) -> String {
        let file = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? path
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex else { return file }
        return String(file[..<dot])
    }

    /// The line that says how to get a real program instead of a script link.
    public static func installProgramHint(names: [String]) -> String {
        "Bitte \(names.map { "`\($0)`" }.joined(separator: ", ")) über das Installationsprogramm des Herstellers oder über "
            + "winget installieren"
    }

    /// Said when a prompt would have to go to a script link.
    public static func scriptOnlyMessage(name: String, file: String) -> String {
        "`\(name)` ist auf diesem Rechner nur als Skript-Verknüpfung installiert (\(file)). Damit kann rb keinen Auftragstext "
            + "sicher übergeben. \(installProgramHint(names: [name])) – oder die Sitzung ohne Auftrag starten (`rb \(name)`)."
    }

    /// Said when the path of a script link holds characters `cmd.exe` would misread.
    public static func unsafeScriptPathMessage(name: String, file: String) -> String {
        "`\(name)` ist auf diesem Rechner nur als Skript-Verknüpfung installiert, in einem Ordner mit Zeichen, die die "
            + "Eingabeaufforderung deutet (\(file)). Damit kann rb `\(name)` nicht sicher starten. "
            + "\(installProgramHint(names: [name]))."
    }

    /// Said when the command line would be too long for Windows.
    public static func tooLongMessage(_ length: Int) -> String {
        "Der Auftrag ist für Windows zu lang (\(length) Zeichen, höchstens 32 000). Bitte das Vorhaben kürzen oder die "
            + "Sitzung ohne Auftrag starten."
    }

    /// The command line Windows gets for `executable` and `arguments`: each element quoted as the C runtime reads it
    /// back (`CommandLineToArgvW` – as Foundation's `Process` builds it), separated by a space.
    static func windowsCommandLine(executable: String, arguments: [String]) -> String {
        ([executable] + arguments).map(windowsQuoted).joined(separator: " ")
    }

    /// One argument for a Windows command line: as it is when it holds no space, tab, line break or `"` (and isn't
    /// empty); otherwise in `"…"` with `"` as `\"` and the backslashes in front of a `"` (or the closing one) doubled.
    static func windowsQuoted(_ argument: String) -> String {
        let special: Set<Unicode.Scalar> = [" ", "\t", "\n", "\r", "\u{0B}", "\""]
        if !argument.isEmpty, !argument.unicodeScalars.contains(where: special.contains) { return argument }
        var out = "\""
        var backslashes = 0
        for scalar in argument.unicodeScalars {
            if scalar == "\\" {
                backslashes += 1
                continue
            }
            if scalar == "\"" {
                out += String(repeating: "\\", count: backslashes * 2 + 1) + "\""
            } else {
                out += String(repeating: "\\", count: backslashes) + String(scalar)
            }
            backslashes = 0
        }
        return out + String(repeating: "\\", count: backslashes * 2) + "\""
    }

    /// `cmd.exe` of this Windows: `%ComSpec%` when it is an absolute path to a `cmd.exe`, else
    /// `%SystemRoot%\System32\cmd.exe`, else `C:\Windows\System32\cmd.exe`.
    static func commandInterpreter(environment: [String: String]) -> String {
        if let spec = environmentValue("ComSpec", in: environment, style: .windows),
           PathRules.isAbsolute(spec, style: .windows), spec.lowercased().hasSuffix("cmd.exe") {
            return spec
        }
        let root = environmentValue("SystemRoot", in: environment, style: .windows)
            .flatMap { PathRules.isAbsolute($0, style: .windows) ? $0 : nil } ?? "C:\\Windows"
        return PathRules.join(root, "System32\\cmd.exe", style: .windows)
    }

    /// The decision for this process: `style` of this system, `cmd.exe` from its environment.
    static func launchDecisionHere(tool: FoundTool, arguments: [String], hasFreeText: Bool) -> LaunchDecision {
        launchDecision(tool: tool, arguments: arguments, hasFreeText: hasFreeText,
                       interpreter: commandInterpreter(environment: ProcessInfo.processInfo.environment))
    }

    /// The AI CLIs found here, each with what was found (`findTool`).
    public static func foundTools(searchPaths dirs: [String]? = nil) -> [DriveKind: FoundTool] {
        let dirs = dirs ?? searchPaths
        var found: [DriveKind: FoundTool] = [:]
        for drive in DriveKind.allCases {
            if let tool = findTool(drive.binaryName, searchPaths: dirs) { found[drive] = tool }
        }
        return found
    }

    /// The sentence when `drive` is found here only as a script link and so can't take a prompt; nil when it can (or
    /// isn't found – that has its own sentence).
    public static func promptProblem(_ drive: DriveKind, tools: [DriveKind: FoundTool]? = nil,
                                     style: PathStyle = .current) -> String? {
        guard let tool = (tools ?? foundTools())[drive], !canTakePrompt(tool, style: style) else { return nil }
        return scriptOnlyMessage(name: drive.binaryName, file: tool.path)
    }

    /// The reviewer, chosen by `reviewerPick`.
    public enum ReviewerPick: Equatable, Sendable {
        /// This AI reviews.
        case chosen(DriveKind)
        /// No AI may review this work (cross-review rule).
        case noneAllowed
        /// Every allowed AI that is installed here is only a script link (Windows): none can take the review's prompt.
        case noneCanTakePrompt(scriptOnly: [DriveKind])
    }

    /// The reviewer for work built in `sessions`: like `DriveRules.defaultReviewer(forSessions:configured:)` – the
    /// configured one if it may review, else the first allowed in the usual order. An allowed AI that is found here only
    /// as a script link (`canTakePrompt` false, Windows) counts as not usable: then only allowed AIs installed as real
    /// programs are chosen from (the configured one first). On macOS and Linux there are no script links – the choice
    /// is exactly as before (also when the chosen AI isn't installed: that has its own sentence).
    /// `reviewerModels`: the model each AI would review with – Antigravity with a Claude model is no reviewer of Claude's
    /// work (`DriveRules.canReview(…reviewerModel:)`).
    public static func reviewerPick(sessions: [DeveloperSession], configured: DriveKind?,
                                    confirmedCopilotFamily: DriveRules.ProviderFamily? = nil,
                                    reviewerModels: (DriveKind) -> String? = { _ in nil },
                                    tools: [DriveKind: FoundTool], style: PathStyle = .current) -> ReviewerPick {
        let allowed = DriveRules.allowedReviewDrives(sessions: sessions, confirmedCopilotFamily: confirmedCopilotFamily,
                                                     reviewerModels: reviewerModels)
        let scriptOnly = allowed.filter { tools[$0].map { !canTakePrompt($0, style: style) } ?? false }
        guard !scriptOnly.isEmpty else {
            return DriveRules.defaultReviewer(forSessions: sessions, configured: configured, confirmedCopilotFamily: confirmedCopilotFamily,
                                              reviewerModels: reviewerModels).map(ReviewerPick.chosen) ?? .noneAllowed
        }
        let usable = allowed.filter { tools[$0] != nil && !scriptOnly.contains($0) }
        if let configured, usable.contains(configured) { return .chosen(configured) }
        if let first = DriveRules.reviewerPreference.first(where: usable.contains) { return .chosen(first) }
        if let first = usable.first { return .chosen(first) }
        return .noneCanTakePrompt(scriptOnly: scriptOnly)
    }

    /// Said when no allowed reviewer can take the prompt (`ReviewerPick.noneCanTakePrompt`): the sentence and the line
    /// how to install them as programs.
    public static func noReviewerCanTakePromptMessage(scriptOnly: [DriveKind]) -> (message: String, hint: String) {
        let names = scriptOnly.map(\.binaryName)
        let verb = names.count == 1 ? "ist" : "sind"
        return ("Keine Prüf-KI eines anderen Herstellers kann hier einen Auftrag annehmen (\(names.joined(separator: ", ")) "
                + "\(verb) nur als Skript-Verknüpfung installiert).",
                installProgramHint(names: names) + ".")
    }

    /// The start option that hands an AI CLI its model – the one table for it (from `--help`: claude 2.1.349,
    /// codex 0.178.0, agy 1.5.32; for Copilot only from the vendor's documentation). Tried in a real run (RF-86,
    /// 18.12.2026: claude 2.1.349, codex 0.179.0, agy 1.5.32): one answer and an interactive start take the model; an
    /// unknown name ends each with an exit code other than 0. An AI missing here takes no model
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

    /// How an AI CLI is started (`arguments(for:prompt:mode:model:)`).
    public enum AIMode: Equatable, Sendable {
        /// A session that keeps running in the terminal, optionally with a first prompt.
        case interactive
        /// Answer the prompt and exit (print mode). `allowCommands`: whether the AI may run commands in the folder
        /// (tests). `writableSandbox`: `codex` gets `-s workspace-write` – for the review in the Relaybox-Dienst, whose
        /// tests write build output (codex only reads by default); the other AIs: no effect.
        case answer(allowCommands: Bool, writableSandbox: Bool = false)
        /// Build unattended – no questions back; only the Relaybox-Dienst starts this (`rb` and the app never: test).
        /// `folder`: the working folder (`codex -C`), `timeout`: the limit of the run (`agy --print-timeout`),
        /// `resultFile`: where `codex` puts its last message (`-o`), `maxBudgetUSD`: `claude --max-budget-usd`.
        case build(folder: String, timeout: TimeInterval, resultFile: URL?, maxBudgetUSD: Double? = nil)
    }

    /// Command-line arguments for each AI CLI – the older form: `interactive` true is `.interactive`, false
    /// `.answer(allowCommands:)` (see `arguments(for:prompt:mode:model:)`); `model` is passed through.
    public static func arguments(for drive: DriveKind, prompt: String?, interactive: Bool,
                                 allowCommands: Bool = true, model: ModelName? = nil) -> [String] {
        arguments(for: drive, prompt: prompt, mode: interactive ? .interactive : .answer(allowCommands: allowCommands),
                  model: model)
    }

    /// Command-line arguments for each AI CLI.
    /// - `.interactive`: start a session that keeps running, optionally with a first prompt.
    /// - `.answer`: answer `prompt` and exit (print mode).
    /// - `.build`: build unattended (the calls of the Relaybox-Dienst, from `--help` – claude 2.1.349, codex 0.178.0,
    ///   agy 1.5.32 – and the vendors' documentation; tried in a real run as `isBuildVerified` says):
    ///   `claude -p <Auftrag> --setting-sources user --strict-mcp-config --permission-mode acceptEdits
    ///   --allowedTools Bash,Read,Edit,Write --permission-prompts none --output-format json [--max-budget-usd <n>]`
    ///   (no settings, hooks or MCP servers from the repo), `codex exec -s workspace-write -C <Ordner> [-o <Datei>]
    ///   <Auftrag>`, `agy --mode accept-edits --print-timeout <s>s --output-format json -p <Auftrag>` (with `--settings` `agyAllCommands` after the mode); Copilot can't
    ///   build unattended (`unattendedBuildProblem`) – its list is the harmless answer without tool rights.
    /// Antigravity (`agy`) has no `chat` subcommand: `-i` starts with a first prompt, `-p` prints one answer.
    /// A prompt that starts with `-` (after leading spaces/line breaks) gets one space in front, so no CLI can read
    /// a free task like `rb claude "--dangerously-skip-permissions"` as one of its options.
    /// `allowCommands` (`.answer` only) says whether the AI may run commands in the folder (tests). Only switches that
    /// were tried out are passed: `claude` runs nothing in print mode unless `--allowedTools Bash` follows the prompt
    /// (in front of it the prompt would be taken as its value); `agy` runs commands without asking unless
    /// `--mode plan` comes before `-p`. `codex` and `copilot` stay as they are – their own settings decide.
    /// `model` (`modelArguments`) comes before everything that carries the prompt, in every mode – for `codex exec`
    /// right after `exec`; an interactive start without a prompt carries it alone. Without a model the lists are as
    /// before.
    public static func arguments(for drive: DriveKind, prompt: String?, mode: AIMode,
                                 model: ModelName? = nil) -> [String] {
        let prompt = optionSafePrompt(prompt)
        let m = modelArguments(for: drive, model: model) ?? []
        switch mode {
        case .interactive:
            return interactiveArguments(for: drive, prompt: prompt, model: model)
        case .answer(let allowCommands, let writableSandbox):
            switch drive {
            case .claude: return m + (allowCommands ? ["-p", prompt, "--allowedTools", "Bash"] : ["-p", prompt])
            case .codex: return ["exec"] + m + (writableSandbox ? ["-s", codexWriteSandbox] : []) + [prompt]
            case .agy: return m + (allowCommands ? ["--settings", agyAllCommands, "-p", prompt] : ["--mode", "plan", "-p", prompt])
            case .copilot: return m + ["-p", prompt]
            }
        case .build(let folder, let timeout, let resultFile, let maxBudgetUSD):
            switch drive {
            case .claude:
                var args = m + ["-p", prompt, "--setting-sources", "user", "--strict-mcp-config",
                                "--permission-mode", "acceptEdits", "--allowedTools", "Bash,Read,Edit,Write",
                                "--permission-prompts", "none", "--output-format", "json"]
                if let budget = budgetText(maxBudgetUSD) { args += ["--max-budget-usd", budget] }
                return args
            case .codex:
                return ["exec"] + m + ["-s", codexWriteSandbox, "-C", folder]
                    + (resultFile.map { ["-o", $0.path] } ?? []) + [prompt]
            case .agy:
                return m + ["--mode", "accept-edits", "--settings", agyAllCommands, "--print-timeout", printTimeoutText(timeout),
                            "--output-format", "json", "-p", prompt]
            case .copilot:
                return m + ["-p", prompt]
            }
        }
    }

    /// The variable the image of the Relaybox-Dienst sets (`packaging/dienst/Dockerfile`): this process runs in a container
    /// that is itself the boundary.
    /// A prompt that starts with `-` (after blanks) gets a leading blank, so no AI CLI reads it as an option.
    static func optionSafePrompt(_ prompt: String?) -> String {
        let raw = prompt ?? ""
        let trimmed = String(raw.drop(while: { $0.isWhitespace }))
        return trimmed.hasPrefix("-") ? " " + trimmed : raw
    }

    /// The arguments of an interactive session: the model, `extra` (rights level, notices – fixed switches, never free
    /// text), how the session starts (`SessionResume.Start`) and the first prompt.
    /// - new: claude/codex `[prompt]`, agy/copilot `-i <prompt>`; claude with a preset ID adds `--session-id <ID>`.
    /// - continue: claude `--resume <ID>`, codex `resume … <ID>` (subcommand first), agy `--conversation <ID>`;
    ///   Copilot can't continue – it starts new.
    public static func interactiveArguments(for drive: DriveKind, prompt: String?, model: ModelName? = nil,
                                            session: SessionResume.Start = .fresh, extra: [String] = []) -> [String] {
        let prompt = optionSafePrompt(prompt)
        let m = modelArguments(for: drive, model: model) ?? []
        let id = SessionResume.knownID(session).flatMap { SessionResume.isSessionID($0) ? $0 : nil }
        let start = m + extra
        if case .resume = session, let id {
            switch drive {
            case .claude: return start + ["--resume", id] + (prompt.isEmpty ? [] : [prompt])
            case .codex: return ["resume"] + start + [id] + (prompt.isEmpty ? [] : [prompt])
            case .agy: return start + ["--conversation", id] + (prompt.isEmpty ? [] : ["-i", prompt])
            case .copilot: break
            }
        }
        let preset: [String] = drive == .claude && session != .fresh ? (id.map { ["--session-id", $0] } ?? []) : []
        guard !prompt.isEmpty else { return start + preset }
        switch drive {
        case .claude, .codex: return start + preset + [prompt]
        case .agy, .copilot: return start + ["-i", prompt]
        }
    }

    public static let containerVariable = "RELAYBOX_IM_CONTAINER"

    /// The sandbox `codex` gets where it may write (the dienst's build and review): `workspace-write`, in the dienst's
    /// container `danger-full-access`. Tried in the real run (RF-67, codex 0.179.0, container without extra rights): its
    /// own sandbox (bubblewrap) can't create a namespace there („No permissions to create a new namespace“), so every
    /// command and every file change is refused – the container is the boundary instead, as for `claude` and `agy`.
    public static func codexWriteSandbox(environment: [String: String]) -> String {
        environment[containerVariable] == "1" ? "danger-full-access" : "workspace-write"
    }

    /// `codexWriteSandbox(environment:)` for this process.
    static var codexWriteSandbox: String { codexWriteSandbox(environment: ProcessInfo.processInfo.environment) }

    /// What `agy` gets when it may run commands (`.answer(allowCommands: true)`, `.build`) – for this session only, never
    /// saved. Tried in the real run (RF-67, agy 1.6.0 in the container, and 1.5.32): without an allow rule its print mode
    /// can't ask and refuses every command – in every mode (`accept-edits`, `auto`, none), and then throws the whole
    /// answer away (exit 0, empty answer, `denied_actions` in the JSON). It ran commands only where the user's own agy
    /// settings allowed them. `command(*)` allows all, like `--allowedTools Bash` for `claude`; `command` alone doesn't.
    public static let agyAllCommands = "{\"permissions\":{\"allow\":[\"command(*)\"]}}"

    /// The cost limit as `claude` takes it: a whole amount without decimals (`5`), else with a point (`2.5`); nothing
    /// for a missing, zero, negative or broken amount.
    static func budgetText(_ amount: Double?) -> String? {
        guard let amount, amount.isFinite, amount > 0 else { return nil }
        if amount == amount.rounded(), amount < 1e9 { return String(Int(amount)) }
        return String(amount)
    }

    /// The time limit as `agy --print-timeout` takes it: whole seconds, rounded up, at least `1s` (`0s` would mean no
    /// limit); no usable limit (not finite, not positive, above a week): `0s` – the run's own limit (`Shell.runLogged`)
    /// still holds.
    static func printTimeoutText(_ timeout: TimeInterval) -> String {
        guard timeout.isFinite, timeout > 0, timeout <= 7 * 24 * 3600 else { return "0s" }
        return "\(max(1, Int(timeout.rounded(.up))))s"
    }

    /// Why `drive` can't build unattended (the Relaybox-Dienst says this sentence); nil when it can.
    public static func unattendedBuildProblem(_ drive: DriveKind) -> String? {
        switch drive {
        case .copilot: return "GitHub Copilot kann der Dienst nicht einsetzen – der Hersteller des Modells ist nicht erkennbar."
        case .claude, .codex, .agy: return nil
        }
    }

    /// Whether the unattended build call of `drive` (`.build`) was tried in a real run – the Relaybox-Dienst only uses one
    /// that wasn't with `UNBELEGTE_KI="ja"`. RF-67 (18.12.2026, in the container of `packaging/dienst`): `claude` 2.1.345
    /// built without a question, named its folder, and ran neither a hook nor an MCP server of the repository; `agy` 1.6.0
    /// built with `agyAllCommands` (without it, any command empties its answer); `codex` 0.179.0 built with
    /// `codexWriteSandbox` in the container (with `workspace-write` its sandbox can't start there).
    static let buildVerified: [DriveKind: Bool] = [.claude: true, .codex: true, .agy: true, .copilot: false]

    /// See `buildVerified`.
    public static func isBuildVerified(_ drive: DriveKind) -> Bool {
        buildVerified[drive] ?? false
    }

    /// Whether the reading call of `drive` (`readOnlyArguments`) was tried in a real run (RF-99, 18.12.2026): `claude`
    /// 2.1.349 and `codex` 0.179.0 answered in the format and changed nothing – also with a task that asked them to
    /// change a file and, for `claude`, a repository whose `.claude/settings.json` allowed Edit, Write and Bash with
    /// `acceptEdits`. `agy` 1.5.32 in plan mode ends after its first step without the documentation (a refused action
    /// empties its answer, or it answers only „inspecting the files“) – the Relaybox-Dienst lets an AI that isn't
    /// verified document only with `UNBELEGTE_KI="ja"`, as for building.
    static let readOnlyVerified: [DriveKind: Bool] = [.claude: true, .codex: true, .agy: false, .copilot: false]

    /// See `readOnlyVerified`.
    public static func isReadOnlyVerified(_ drive: DriveKind) -> Bool {
        readOnlyVerified[drive] ?? false
    }

    /// True when Relaybox passes a confirmed switch for `allowCommands` to this AI CLI (see `arguments`).
    public static func controlsCommandRights(_ drive: DriveKind) -> Bool {
        drive == .claude || drive == .agy
    }

    /// Launches the AI CLI interactively attached to the current TTY, blocking until exit.
    /// `model` goes to the AI as its own start option (`arguments`); a design session passes the program of its
    /// `DesignDrive` (`cli`) and its first prompt – for Claude Design `--model` comes before `"/design …"`.
    /// `environment`: variables set for the AI (and every `rb` it calls) on top of this process's.
    /// Under Windows a script link (`.cmd`/`.bat`) gets no prompt (`launchDecision`): the sentence goes to stderr and
    /// nothing starts (126).
    public static func launchInteractive(drive: DriveKind, cwd: String, initialPrompt: String? = nil,
                                         model: ModelName? = nil, session: SessionResume.Start = .fresh,
                                         extra: [String] = [], environment: [String: String] = [:],
                                         searchPaths dirs: [String]? = nil) -> Int32 {
        guard let tool = findTool(drive.binaryName, searchPaths: dirs) else {
            Console.writeError("Fehler: `\(drive.binaryName)` nicht im PATH gefunden.\n")
            return 127
        }
        let args = interactiveArguments(for: drive, prompt: initialPrompt, model: model, session: session, extra: extra)
        switch launchDecisionHere(tool: tool, arguments: args, hasFreeText: !(initialPrompt ?? "").isEmpty) {
        case .refuse(let message):
            Console.writeError("Fehler: \(message)\n")
            return 126
        case .start(let executable, let startArgs):
            return spawnInteractive(executable: executable, args: startArgs, cwd: cwd, environment: environment)
        }
    }

    /// Runs a one-shot non-interactive prompt and captures stdout/stderr.
    /// Under Windows a script link (`.cmd`/`.bat`) gets no prompt (`launchDecision`): exit code 126, the sentence in
    /// `stderr`.
    /// `timeout`: the AI is ended once it runs longer (`Shell.run`; the result then says `timedOut`); nil: no limit.
    public static func runPrompt(drive: DriveKind, cwd: String, prompt: String, allowCommands: Bool = true,
                                 model: ModelName? = nil, timeout: TimeInterval? = nil,
                                 searchPaths dirs: [String]? = nil) -> GitSync.ShellResult {
        guard let tool = findTool(drive.binaryName, searchPaths: dirs) else {
            return GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "`\(drive.binaryName)` nicht gefunden.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: "Projektordner fehlt auf diesem Rechner: \(cwd)")
        }
        let args = arguments(for: drive, prompt: prompt, interactive: false, allowCommands: allowCommands, model: model)
        switch launchDecisionHere(tool: tool, arguments: args, hasFreeText: true) {
        case .refuse(let message):
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: message)
        case .start(let executable, let startArgs):
            // a review takes minutes: Ctrl-C in the terminal must end the AI as well, not only rb
            return Shell.run(executable: executable, arguments: startArgs, cwd: cwd, timeout: timeout, forwardInterrupt: true)
        }
    }

    /// The tools `claude` is forbidden in a reading run (`readOnlyArguments`) – everything that writes or runs.
    public static let readOnlyDeniedClaudeTools = ["Bash", "Edit", "Write", "NotebookEdit"]

    /// The arguments of a run that may only read (the documentation AI, `DocRun`) – the one place for them; nil for an
    /// AI Relaybox can't forbid writing (Copilot, `DriveRules.canDocument`). From `--help` (claude 2.1.349, codex
    /// 0.178.0, agy 1.5.32), not yet tried in a real run (RF-99):
    /// - `claude --model <m> -p <Auftrag> --disallowedTools Bash Edit Write NotebookEdit` – the list takes several
    ///   values and so stands behind the prompt, like `--allowedTools`; it is given explicitly because settings of the
    ///   user or the repository may allow those tools otherwise. Never `--allowedTools`.
    /// - `codex exec -m <m> -s read-only <Auftrag>`.
    /// - `agy --model <m> --mode plan --print-timeout <s>s -p <Auftrag>` (`timeout` as `printTimeoutText`; Relaybox's own
    ///   limit holds as well).
    /// The model (`modelArguments`) comes first as in `arguments`; a prompt starting with `-` gets a space in front.
    /// `unattended` (the Relaybox-Dienst, RF-97): `claude` additionally gets `--setting-sources user --strict-mcp-config`
    /// before `-p`, as in the dienst's build – so hooks and MCP servers of the repository never run on the server.
    public static func readOnlyArguments(for drive: DriveKind, prompt: String, model: ModelName?,
                                         timeout: TimeInterval, unattended: Bool = false) -> [String]? {
        guard DriveRules.canDocument(drive) else { return nil }
        let trimmed = String(prompt.drop(while: { $0.isWhitespace }))
        let prompt = trimmed.hasPrefix("-") ? " " + trimmed : prompt
        let m = modelArguments(for: drive, model: model) ?? []
        switch drive {
        case .claude:
            let guarded = unattended ? ["--setting-sources", "user", "--strict-mcp-config"] : []
            return m + guarded + ["-p", prompt, "--disallowedTools"] + readOnlyDeniedClaudeTools
        case .codex: return ["exec"] + m + ["-s", "read-only", prompt]
        case .agy: return m + ["--mode", "plan", "--print-timeout", printTimeoutText(timeout), "-p", prompt]
        case .copilot: return nil
        }
    }

    /// Runs one answer of `drive` that may only read (`readOnlyArguments`) in `cwd`: with the time limit `timeout`, the
    /// standard input closed (the AI never waits for an answer), Ctrl-C in the terminal ends the AI as well
    /// (`forwardInterrupt`). Exit code 127 when the AI isn't found, 126 when the folder is missing, the AI can't be told
    /// to only read (the sentence of `DriveRules.documentProblem`) or a script link refuses the prompt (Windows).
    public static func runReadOnly(drive: DriveKind, cwd: String, prompt: String, model: ModelName?, timeout: TimeInterval,
                                   forwardInterrupt: Bool = true, searchPaths dirs: [String]? = nil) -> GitSync.ShellResult {
        guard let args = readOnlyArguments(for: drive, prompt: prompt, model: model, timeout: timeout) else {
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: DriveRules.documentProblem(drive) ?? "")
        }
        guard let tool = findTool(drive.binaryName, searchPaths: dirs) else {
            return GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "`\(drive.binaryName)` nicht gefunden.")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: "Projektordner fehlt auf diesem Rechner: \(cwd)")
        }
        switch launchDecisionHere(tool: tool, arguments: args, hasFreeText: true) {
        case .refuse(let message):
            return GitSync.ShellResult(exitCode: 126, stdout: "", stderr: message)
        case .start(let executable, let startArgs):
            return Shell.run(executable: executable, arguments: startArgs, cwd: cwd, timeout: timeout,
                             forwardInterrupt: forwardInterrupt, stdin: .closed)
        }
    }

    /// Starts any program (not an AI with a prompt) attached to this terminal and waits for it – for the sign-in of a
    /// CLI in its own dialog (`rb-dienst anmelden`: `claude auth login`, `gh auth login` …). The program gets the
    /// terminal as foreground (it may ask and read); `cwd` must be an existing folder. Look the program up with
    /// `findExecutable`/`findBinary`. 126 when it can't be started.
    public static func runAttached(executable: String, arguments: [String], cwd: String,
                                   environment: [String: String] = [:]) -> Int32 {
        spawnInteractive(executable: executable, args: arguments, cwd: cwd, environment: environment)
    }

    private static func spawnInteractive(executable: String, args: [String], cwd: String,
                                         environment: [String: String] = [:]) -> Int32 {
        // Never start an AI in whatever folder rb was called from: it would edit and commit in the wrong repository.
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: cwd, isDirectory: &isDir), isDir.boolValue else {
            Console.writeError("Projektordner fehlt auf diesem Rechner: \(cwd) – erst `rb sync` für das Projekt ausführen.\n")
            return 126
        }
        #if os(Windows)
        // Windows: Foundation's Process in the project folder with rb's standard handles (the console); the console's
        // code pages and modes are put back afterwards – a session may leave them changed. Ctrl-C goes to the AI (the
        // console hands it to every program on it); rb keeps waiting meanwhile. [unbelegt – Abnahme RF-47]
        let consoleBefore = Console.saveState()
        defer { Console.restore(consoleBefore) }
        let child = Process()
        child.executableURL = URL(fileURLWithPath: executable)
        child.arguments = args
        child.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
        child.environment = ProcessInfo.processInfo.environment.merging(environment) { _, new in new }
        do {
            try child.run()
        } catch {
            return 126
        }
        ProcessControl.whileChildOwnsConsole { child.waitUntilExit() }
        return child.terminationStatus
        #else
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
        #endif
    }
    #endif
}
