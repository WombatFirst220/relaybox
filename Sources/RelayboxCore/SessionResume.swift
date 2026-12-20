import Foundation

/// Continuing the last AI session of an item (V-2, idea from T3 Code): Relaybox notes the session's ID at the item's
/// session note (suffix `Sitzung: <ID>`) and opens that session again instead of a new one – only on the machine the
/// session ran on (the AIs keep their sessions locally).
///
/// - `claude`: the ID is set at the start (`--session-id <UUID>`), continued with `--resume <ID>`.
/// - `codex`: the ID is learned after the session from its file under `$CODEX_HOME/sessions` (the one whose `cwd` is
///   the project folder, begun after the start), continued with `codex resume <ID>`.
/// - `agy`: the ID is learned after the session from the one conversation under
///   `~/.gemini/antigravity-cli/conversations` that changed since the start (none when several did), continued with
///   `--conversation <ID>`.
/// - `copilot`: not supported.
public enum SessionResume {
    /// How an interactive session starts.
    public enum Start: Equatable, Sendable {
        /// A new session; Relaybox learns its ID afterwards where it can.
        case fresh
        /// A new session with this ID set at the start (`claude --session-id`).
        case preset(String)
        /// Open this earlier session again.
        case resume(String)
    }

    /// True for a text that may stand as a session ID: 8 – 80 characters, only ASCII letters, digits and `-` – never
    /// anything a shell or `cmd.exe` would read (the ID is passed as an argument and comes from the pool).
    public static func isSessionID(_ value: String) -> Bool {
        (8...80).contains(value.count) && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Whether Relaybox can continue sessions of `drive`.
    public static func canResume(_ drive: DriveKind) -> Bool {
        drive != .copilot
    }

    /// The start of a new session: `claude` gets an ID of Relaybox's choosing, the others learn theirs afterwards.
    public static func freshStart(for drive: DriveKind, makeID: () -> String = { UUID().uuidString.lowercased() }) -> Start {
        drive == .claude ? .preset(makeID()) : .fresh
    }

    /// The ID known at the start (`.preset`/`.resume`), nil for `.fresh`.
    public static func knownID(_ start: Start) -> String? {
        switch start {
        case .fresh: return nil
        case .preset(let id), .resume(let id): return id
        }
    }

    // MARK: The session of an item

    /// The newest session of an item that can be continued here: its AI, ID, model and when it started.
    public struct Resumable: Equatable, Sendable {
        public let drive: DriveKind
        public let id: String
        public let model: String?
        public let date: Date
    }

    /// The newest build session at `item` that ran on `machine`, has a valid ID and an AI that can continue – nil
    /// without one (older sessions without ID, sessions of other machines, Copilot).
    public static func last(of item: WorkItem, machine: String) -> Resumable? {
        for note in item.notes.reversed() {
            guard case .sessionStarted(let kind?) = note.kind else { continue }
            guard note.machine == machine, canResume(kind), let id = note.sessionID else { continue }
            return Resumable(drive: kind, id: id, model: note.model, date: note.date)
        }
        return nil
    }

    /// The question before a start on an item with a session to continue (same AI): „Letzte Sitzung mit Claude Code
    /// (vor 2 Std.) fortsetzen?“
    public static func question(_ resumable: Resumable, now: Date = Date()) -> String {
        "Letzte Sitzung mit \(resumable.drive.label) (\(ago(resumable.date, now: now))) fortsetzen?"
    }

    /// „gerade eben“, „vor 12 Min.“, „vor 3 Std.“, „vor 2 Tagen“.
    public static func ago(_ date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "gerade eben"
        case ..<3600: return "vor \(Int(seconds / 60)) Min."
        case ..<(48 * 3600): return "vor \(Int(seconds / 3600)) Std."
        default: return "vor \(Int(seconds / 86400)) Tagen"
        }
    }

    /// Said when `rb weiter` finds nothing to continue.
    public static func nothingToResume(tag: String) -> String {
        "Zu \(tag) gibt es auf diesem Rechner keine Sitzung, die sich fortsetzen lässt – `rb start \(tag)` beginnt eine neue."
    }

    // MARK: Learning the ID afterwards

    /// The ID of the session `drive` just ran in `cwd` (begun at `since` or later), when it can be learned from the
    /// AI's own files; nil otherwise (then the next start on the item begins a new session).
    public static func discover(drive: DriveKind, cwd: String, since: Date, home: String = RelayboxPaths.home,
                                environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        switch drive {
        case .codex: return codexSession(cwd: cwd, since: since, home: home, environment: environment)
        case .agy: return agySession(since: since, home: home)
        case .claude, .copilot: return nil
        }
    }

    /// Codex: the newest session file under `$CODEX_HOME/sessions` (default `~/.codex/sessions`, folders by date)
    /// changed since `since` whose first line (`session_meta`) names `cwd` as its folder and begins no earlier than
    /// `since` (a few seconds' slack).
    static func codexSession(cwd: String, since: Date, home: String, environment: [String: String]) -> String? {
        let base = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(fileURLWithPath: home).appendingPathComponent(".codex").path
        let sessions = URL(fileURLWithPath: base).appendingPathComponent("sessions")
        let slack: TimeInterval = 5
        var best: (id: String, began: Date)?
        for file in newestFiles(below: sessions, depth: 3, ending: ".jsonl", changedSince: since.addingTimeInterval(-slack)) {
            guard let meta = firstLine(of: file).flatMap(codexMeta) else { continue }
            guard samePath(meta.cwd, cwd), meta.began >= since.addingTimeInterval(-slack), isSessionID(meta.id) else { continue }
            if best == nil || meta.began > best!.began { best = (meta.id, meta.began) }
        }
        return best?.id
    }

    /// The ID, folder and start of a Codex session from the first line of its file; nil for anything else.
    static func codexMeta(_ line: String) -> (id: String, cwd: String, began: Date)? {
        guard let data = line.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["type"] as? String == "session_meta",
              let payload = object["payload"] as? [String: Any],
              let id = (payload["id"] as? String) ?? (payload["session_id"] as? String),
              let cwd = payload["cwd"] as? String,
              let stamp = (payload["timestamp"] as? String) ?? (object["timestamp"] as? String),
              let began = isoDate(stamp) else { return nil }
        return (id, cwd, began)
    }

    /// agy: the conversation file (`<ID>.db`) under `~/.gemini/antigravity-cli/conversations` changed since `since` –
    /// only when exactly one did (two sessions at once can't be told apart).
    static func agySession(since: Date, home: String) -> String? {
        let folder = URL(fileURLWithPath: home).appendingPathComponent(".gemini/antigravity-cli/conversations")
        let changed = newestFiles(below: folder, depth: 0, ending: ".db", changedSince: since.addingTimeInterval(-2))
        guard changed.count == 1 else { return nil }
        let id = changed[0].deletingPathExtension().lastPathComponent
        return isSessionID(id) ? id : nil
    }

    // MARK: Helpers (files of the AIs on this machine – never pool files)

    /// Files ending in `ending` in `folder` (or `depth` levels below, newest-named folders first, at most the three
    /// newest per level) changed at `changedSince` or later.
    static func newestFiles(below folder: URL, depth: Int, ending: String, changedSince: Date) -> [URL] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey]) else {
            return []
        }
        if depth > 0 {
            let dirs = entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
                .sorted { $0.lastPathComponent > $1.lastPathComponent }
                .prefix(3)
            return dirs.flatMap { newestFiles(below: $0, depth: depth - 1, ending: ending, changedSince: changedSince) }
        }
        return entries.filter { url in
            guard url.lastPathComponent.hasSuffix(ending),
                  let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return false }
            return changed >= changedSince
        }
    }

    /// The first line of a file (at most 256 KB are read).
    static func firstLine(of file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 256 * 1024), !data.isEmpty else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
    }

    static func isoDate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }
        return ISO8601DateFormatter().date(from: text)
    }

    /// Two folders are the same after resolving `..` and symbolic links (under Windows without regard to case).
    static func samePath(_ a: String, _ b: String) -> Bool {
        let ra = URL(fileURLWithPath: a).standardizedFileURL.resolvingSymlinksInPath().path
        let rb = URL(fileURLWithPath: b).standardizedFileURL.resolvingSymlinksInPath().path
        return PathRules.equal(ra, rb)
    }
}

public extension ItemNote {
    /// The key of the session's ID in a note's suffix: `(Modell: opus · Sitzung: 0a1b…)`.
    static let sessionKey = "Sitzung"

    /// The ID of the AI session this build session ran in (`Sitzung: …`, `SessionResume.isSessionID`); nil without one.
    var sessionID: String? { suffixValues[Self.sessionKey] }

    /// This note with `Sitzung: <id>` added to its suffix (a bracket at the end gets the pair, otherwise one is added) –
    /// unchanged when `id` isn't a session ID or the note already names one.
    func addingSessionID(_ id: String) -> ItemNote {
        guard SessionResume.isSessionID(id), sessionID == nil else { return self }
        var copy = self
        let pair = "\(Self.sessionKey): \(id)"
        if case .sessionStarted = kind, text.hasSuffix(")"), suffixValues.isEmpty == false {
            copy.text = String(text.dropLast()) + " · \(pair))"
        } else {
            copy.text = text + " (\(pair))"
        }
        return copy
    }
}
