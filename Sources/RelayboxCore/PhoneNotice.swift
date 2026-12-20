import Foundation

/// A notice on the phone when an AI session in the terminal waits for the user or has finished a longer step (V-6,
/// idea from T3 Code). Off until the user enters an address on this machine (`rb meldungen an <Adresse>`, the config
/// file of this machine – never the pool): Relaybox sends a short text there with an HTTP POST (ntfy style: the text as
/// body, the title in the `Title` header) – e.g. an ntfy topic, self-hosted or on ntfy.sh. No server of Relaybox's own,
/// no coupling of machines.
///
/// How a session tells Relaybox (only sessions Relaybox starts, only where the AI CLI offers a way):
/// - `claude`: hooks for this session only (`--settings`): `UserPromptSubmit` → `rb melden start`, `Stop` →
///   `rb melden fertig`, `Notification` (`permission_prompt`) → `rb melden wartet`.
/// - `codex`: `notify` (`-c notify=[…]`) after each finished turn → `rb melden fertig`.
/// - `agy`, `copilot`: no way known – no notices.
/// - Windows: none yet (the hooks run through a shell there whose quoting isn't checked).
///
/// Only steps of at least `minimumWork` seconds send a notice – a quick answer while the user sits at the keyboard
/// doesn't ping the phone. Texts name the AI, the project and the item – nothing from the session itself.
public enum PhoneNotice {
    /// The key in the config file of this machine.
    public static let configKey = "MELDUNG"
    /// The environment of a session Relaybox starts with notices on: its own ID (for the timer), the text it names.
    public static let idVariable = "RELAYBOX_MELDUNG_ID"
    public static let subjectVariable = "RELAYBOX_MELDUNG_TEXT"
    public static let driveVariable = "RELAYBOX_MELDUNG_KI"
    /// A step must have taken this long for a notice (seconds).
    public static let minimumWork: TimeInterval = 60

    // MARK: The address

    /// True for an address notices may go to: `https://` or `http://`, at most 500 characters, no blanks, quotes or
    /// control characters.
    public static func isValidAddress(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespaces)
        let lower = value.lowercased()
        guard lower.hasPrefix("https://") || lower.hasPrefix("http://"), value.count <= 500, value.count > 8 else { return false }
        return !value.unicodeScalars.contains { $0.value < 0x21 || $0.value == 0x7F || $0 == "\"" || $0 == "'" || $0 == "\\" }
    }

    /// The address entered on this machine, nil when none (or an unusable one) is entered.
    public static func address(configFile: [String: String] = RelayboxConfig.loadFile()) -> String? {
        guard let raw = configFile[configKey]?.trimmingCharacters(in: .whitespaces), isValidAddress(raw) else { return nil }
        return raw
    }

    /// The address as shown: scheme and host, the rest (often a secret topic) hidden – „https://ntfy.sh/…“.
    public static func shownAddress(_ address: String) -> String {
        guard let url = URL(string: address), let scheme = url.scheme, let host = url.host else { return "…" }
        let port = url.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)/…"
    }

    // MARK: Hooks of a session

    /// Whether sessions of `drive` can send notices here.
    public static func supports(_ drive: DriveKind, style: PathStyle = .current) -> Bool {
        style == .posix && (drive == .claude || drive == .codex)
    }

    /// The arguments that let a session of `drive` call `rb melden …` – `rb` is the path of this program. Nil when the
    /// AI offers no way (`supports`) or the path holds a character the hook line can't carry safely.
    public static func arguments(for drive: DriveKind, rb: String, style: PathStyle = .current) -> [String]? {
        guard supports(drive, style: style), isSafeProgramPath(rb) else { return nil }
        switch drive {
        case .claude: return ["--settings", claudeSettings(rb: rb)]
        case .codex: return ["-c", "notify=[\"\(rb)\",\"melden\",\"fertig\"]"]
        case .agy, .copilot: return nil
        }
    }

    /// A program path that may stand in a hook line: absolute, no quote, backslash or control character.
    static func isSafeProgramPath(_ path: String) -> Bool {
        PathRules.isAbsolute(path, style: .posix)
            && !path.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F || $0 == "\"" || $0 == "'" || $0 == "\\" }
    }

    /// The JSON of `--settings` with the three hooks (the path in single quotes for the shell Claude Code runs them in).
    static func claudeSettings(rb: String) -> String {
        func hook(_ event: String) -> [String: Any] { ["type": "command", "command": "'\(rb)' melden \(event)"] }
        let settings: [String: Any] = [
            "hooks": [
                "UserPromptSubmit": [["hooks": [hook("start")]]],
                "Stop": [["hooks": [hook("fertig")]]],
                "Notification": [["matcher": "permission_prompt", "hooks": [hook("wartet")]]],
            ]
        ]
        let data = (try? JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// The environment of a session with notices: a new ID, the subject („Projekt · V-3 Titel“) and the AI.
    public static func environment(drive: DriveKind, project: String, item: WorkItem?,
                                   makeID: () -> String = { UUID().uuidString.lowercased() }) -> [String: String] {
        var subject = project
        if let item { subject += " · \(item.tag) \(TerminalText.line(item.title))" }
        return [idVariable: makeID(), subjectVariable: String(subject.prefix(200)), driveVariable: drive.cliSlug]
    }

    // MARK: `rb melden <Ereignis>` (called by the hooks)

    public enum Event: String, Sendable {
        /// The user sent a prompt – the timer starts.
        case start
        /// The AI finished its step and waits for the next prompt.
        case fertig
        /// The AI needs a permission.
        case wartet
    }

    /// What `rb melden` does for `event`: send or not, and the time to keep for the next one.
    public struct Decision: Equatable, Sendable {
        public let send: Bool
        /// The new start of the timer; nil: keep the stored one.
        public let newStart: Date?
    }

    /// `start` resets the timer; `fertig` sends when the step took at least `minimumWork` (a missing start – Codex has
    /// no start hook – counts from the session's start, which `rb` keeps) and starts the timer again; `wartet` sends on
    /// the same rule and keeps the timer.
    public static func decide(_ event: Event, storedStart: Date?, now: Date = Date()) -> Decision {
        let worked = storedStart.map { now.timeIntervalSince($0) >= minimumWork } ?? false
        switch event {
        case .start: return Decision(send: false, newStart: now)
        case .fertig: return Decision(send: worked, newStart: now)
        case .wartet: return Decision(send: worked, newStart: nil)
        }
    }

    /// Title and text of a notice.
    public static func message(_ event: Event, drive: String?, subject: String?) -> (title: String, body: String) {
        let ai = drive.flatMap(DriveKind.fromCLI)?.label ?? "Die KI"
        let what: String
        switch event {
        case .wartet: what = "\(ai) braucht eine Freigabe"
        case .fertig, .start: what = "\(ai) ist fertig und wartet auf dich"
        }
        let subject = subject.map(TerminalText.line).flatMap { $0.isEmpty ? nil : $0 }
        return ("Relaybox", subject.map { "\(what) – \($0)" } ?? what)
    }

    /// The file that keeps the timer of the session `id` (in the state folder of this machine).
    public static func timerFile(id: String, stateDir: URL = RelayboxPaths.stateDir) -> URL? {
        guard SessionResume.isSessionID(id) else { return nil }
        return stateDir.appendingPathComponent("meldungen").appendingPathComponent(id)
    }

    public static func readTimer(_ file: URL) -> Date? {
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let seconds = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    public static func writeTimer(_ file: URL, _ date: Date) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? PoolFile.writeAtomically(Data(String(date.timeIntervalSince1970).utf8), to: file)
    }

    /// Handles one call of `rb melden <Ereignis>` inside a session: reads the timer, decides, keeps the new start and
    /// sends. Quiet in every case (a hook must never disturb the session): returns what it did for tests.
    @discardableResult
    public static func handle(_ event: Event, environment: [String: String] = ProcessInfo.processInfo.environment,
                              configFile: [String: String] = RelayboxConfig.loadFile(), stateDir: URL = RelayboxPaths.stateDir,
                              now: Date = Date(),
                              send: (String, String, String) -> Bool = PhoneNotice.post) -> Bool {
        guard let id = environment[idVariable], let file = timerFile(id: id, stateDir: stateDir),
              let address = address(configFile: configFile) else { return false }
        let decision = decide(event, storedStart: readTimer(file), now: now)
        if let start = decision.newStart { writeTimer(file, start) }
        guard decision.send else { return false }
        let (title, body) = message(event, drive: environment[driveVariable], subject: environment[subjectVariable])
        return send(address, title, body)
    }

    /// Sends `body` with `title` to `address` (`curl`, 10 s at most); true when the server took it.
    public static func send(address: String, title: String, body: String) -> Bool {
        guard isValidAddress(address), let curl = AIRunner.findExecutable("curl") else { return false }
        let result = Shell.run(executable: curl,
                               arguments: ["-fsS", "-m", "10", "-H", "Title: \(TerminalText.line(title))",
                                           "--data-binary", "@-", address],
                               timeout: 15, stdin: .data(Data(body.utf8)))
        return result.exitCode == 0
    }

    public static func post(_ address: String, _ title: String, _ body: String) -> Bool {
        send(address: address, title: title, body: body)
    }
}
