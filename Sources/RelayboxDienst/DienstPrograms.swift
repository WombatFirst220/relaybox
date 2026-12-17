import Foundation
import RelayboxCore

/// How the dienst finds and starts other programs (git, the AI CLIs, gh) – exchangeable, so tests use stubs and a fixed
/// search path, and a real AI CLI can never be reached by accident.
public struct DienstPrograms: Sendable {
    public typealias Result = GitSync.ShellResult

    /// Where programs are looked for; nil: the usual search path (`AIRunner.searchPaths`).
    public var searchPaths: [String]?
    /// Laid over the environment of every program started (tests: `GIT_CONFIG_*`).
    public var environment: [String: String]
    /// Runs a program to its end, its output captured (stdin closed).
    public var run: @Sendable (_ executable: String, _ arguments: [String], _ cwd: String?, _ timeout: TimeInterval,
                               _ environment: [String: String]) -> Result
    /// Runs a program attached to the terminal (a CLI's own sign-in dialog); its exit code.
    public var runAttached: @Sendable (_ executable: String, _ arguments: [String], _ cwd: String) -> Int32

    public init(searchPaths: [String]? = nil, environment: [String: String] = [:],
                run: @escaping @Sendable (String, [String], String?, TimeInterval, [String: String]) -> Result = DienstPrograms.shellRun,
                runAttached: @escaping @Sendable (String, [String], String) -> Int32 = DienstPrograms.attachedRun) {
        self.searchPaths = searchPaths
        self.environment = environment
        self.run = run
        self.runAttached = runAttached
    }

    public static let shellRun: @Sendable (String, [String], String?, TimeInterval, [String: String]) -> Result = {
        Shell.run(executable: $0, arguments: $1, cwd: $2, timeout: $3, environment: $4, stdin: .closed)
    }

    public static let attachedRun: @Sendable (String, [String], String) -> Int32 = {
        AIRunner.runAttached(executable: $0, arguments: $1, cwd: $2)
    }

    /// The path of `name`; nil when it isn't installed.
    public func find(_ name: String) -> String? {
        AIRunner.findExecutable(name, searchPaths: searchPaths)
    }

    /// Runs `name` (looked up first); nil when it isn't installed. `GIT_TERMINAL_PROMPT=0` – nothing may wait for an
    /// answer in a terminal.
    public func run(_ name: String, _ arguments: [String], cwd: String? = nil, timeout: TimeInterval = 30,
                    environment extra: [String: String] = [:]) -> Result? {
        guard let path = find(name) else { return nil }
        var env = ["GIT_TERMINAL_PROMPT": "0"]
        env.merge(environment) { _, new in new }
        env.merge(extra) { _, new in new }
        return run(path, arguments, cwd, timeout, env)
    }
}

/// The programs a dienst signs in to, in the order `rb-dienst anmelden` and `pruefen` show them. Copilot isn't among
/// them: it never builds in the dienst (the vendor of its model can't be told).
public enum DienstLoginProgram: String, CaseIterable, Sendable {
    case claude, codex, agy, gh

    public var label: String {
        switch self {
        case .claude: DriveKind.claude.label
        case .codex: DriveKind.codex.label
        case .agy: DriveKind.agy.label
        case .gh: "GitHub CLI (gh)"
        }
    }

    /// The program's own sign-in, in the terminal.
    public var loginArguments: [String] {
        switch self {
        case .claude: ["auth", "login"]
        case .codex: ["login", "--device-auth"]
        case .agy: ["login", "--no-browser"]
        case .gh: ["auth", "login"]
        }
    }

    /// Asks whether the program is signed in – without a task.
    public var statusArguments: [String] {
        switch self {
        case .claude: ["auth", "status", "--json"]
        case .codex: ["login", "status"]
        case .agy: ["login", "--status"]
        case .gh: ["auth", "status"]
        }
    }

    public var loginCommand: String { ([rawValue] + loginArguments).joined(separator: " ") }

    /// What the dienst knows about this program on this server.
    public enum State: Equatable, Sendable {
        case notInstalled
        case loggedOut(version: String?)
        case loggedIn(version: String?)

        /// The value for `status.json › anmeldungen`: `ok`, `fehlt`; nil when not installed.
        public var statusValue: String? {
            switch self {
            case .notInstalled: nil
            case .loggedOut: "fehlt"
            case .loggedIn: "ok"
            }
        }
    }

    /// Version and sign-in. `claude` may say „not signed in“ on stdout with exit 0 – its JSON decides when it can be
    /// read; for the others the exit code of the status call.
    public func state(programs: DienstPrograms) -> State {
        guard programs.find(rawValue) != nil else { return .notInstalled }
        let version = programs.run(rawValue, ["--version"], timeout: 20).flatMap { result -> String? in
            guard result.ok else { return nil }
            return Self.versionWords(result.stdout)
        }
        guard let status = programs.run(rawValue, statusArguments, timeout: 30) else { return .notInstalled }
        if self == .claude {
            var environment = ProcessInfo.processInfo.environment
            environment.merge(programs.environment) { _, new in new }
            switch ClaudeLogin.parse(statusJSON: status.stdout, environment: environment) {
            case .claudeAi, .other: return .loggedIn(version: version)
            case .loggedOut: return .loggedOut(version: version)
            case .unknown: break
            }
        }
        return status.ok && !status.timedOut ? .loggedIn(version: version) : .loggedOut(version: version)
    }

    /// The first version number in the output („2.1.349 (Claude Code)“ → „2.1.349“); else the first line, cut.
    static func versionWords(_ output: String) -> String? {
        if let numbers = ClaudeVersion.parse(output) { return numbers.map(String.init).joined(separator: ".") }
        let first = output.split(whereSeparator: \.isNewline).first.map { TerminalText.line(String($0)) }?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return first.isEmpty ? nil : String(first.prefix(40))
    }
}
