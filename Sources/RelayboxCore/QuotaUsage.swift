import Foundation

/// How much of the AI subscriptions is left (V-3, idea from T3 Code) – read on this machine only, from what the AIs
/// themselves say; Relaybox asks no server and stores nothing.
/// - `agy`: `agy usage --json` (groups of models with a 5-hour and a weekly limit).
/// - `codex`: the newest `rate_limits` Codex wrote into its session files (`$CODEX_HOME/sessions`) – the state at the
///   end of the last Codex session on this machine, with its time.
/// - `claude`, `copilot`: they give it only inside a session (Claude Code: `/usage`).
public enum QuotaUsage {
    /// One limit: what is left of it and when it fills up again.
    public struct Limit: Equatable, Sendable {
        /// „5 Std.“, „Woche“ or the window as the AI names it.
        public let window: String
        /// Left of the limit, 0 – 100.
        public let percentLeft: Int
        public let resetsAt: Date?

        public init(window: String, percentLeft: Int, resetsAt: Date?) {
            self.window = window
            self.percentLeft = max(0, min(100, percentLeft))
            self.resetsAt = resetsAt
        }
    }

    /// What one AI says about its limits.
    public struct Report: Equatable, Sendable {
        public let drive: DriveKind
        /// Group of models (agy: „Gemini Models“), nil when the AI has one only.
        public let group: String?
        public let limits: [Limit]
        /// When the AI said it (codex: the last session's time); nil: just now.
        public let asOf: Date?

        public init(drive: DriveKind, group: String? = nil, limits: [Limit], asOf: Date? = nil) {
            self.drive = drive
            self.group = group
            self.limits = limits
            self.asOf = asOf
        }

        /// The smallest share left – what decides whether the AI can still work.
        public var lowestLeft: Int? { limits.map(\.percentLeft).min() }
    }

    /// Why nothing is shown for an AI.
    public static func unavailable(_ drive: DriveKind) -> String {
        switch drive {
        case .claude: return "Claude Code zeigt den Verbrauch nur in der Sitzung (/usage)."
        case .copilot: return "GitHub Copilot zeigt den Verbrauch nur auf github.com."
        case .codex: return "Noch keine Codex-Sitzung auf diesem Rechner gefunden, die ihn nennt."
        case .agy: return "agy hat keinen Verbrauch geliefert (angemeldet?)."
        }
    }

    // MARK: agy

    /// The reports in the JSON of `agy usage --json` (`command.data.groups[].buckets[]` with `remaining_fraction`,
    /// `window`, `reset_time`); empty when it holds none.
    public static func parseAgy(_ json: String) -> [Report] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let command = object["command"] as? [String: Any],
              let payload = command["data"] as? [String: Any],
              let groups = payload["groups"] as? [[String: Any]] else { return [] }
        return groups.compactMap { group in
            let limits: [Limit] = ((group["buckets"] as? [[String: Any]]) ?? []).compactMap { bucket in
                guard let fraction = (bucket["remaining_fraction"] as? NSNumber)?.doubleValue else { return nil }
                let window = windowLabel(bucket["window"] as? String ?? bucket["name"] as? String ?? "")
                let reset = (bucket["reset_time"] as? String).flatMap(SessionResume.isoDate)
                return Limit(window: window, percentLeft: Int((fraction * 100).rounded()), resetsAt: reset)
            }
            guard !limits.isEmpty else { return nil }
            return Report(drive: .agy, group: group["name"] as? String, limits: limits)
        }
    }

    static func windowLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "5h", "five_hour": return "5 Std."
        case "weekly", "week", "seven_day": return "Woche"
        default: return raw
        }
    }

    /// Asks agy (at most `timeout` seconds; `run` is replaced in tests).
    public static func agy(timeout: TimeInterval = 10,
                           run: (String, [String], TimeInterval) -> GitSync.ShellResult = QuotaUsage.runTool) -> [Report] {
        guard let path = AIRunner.findExecutable(DriveKind.agy.binaryName) else { return [] }
        let result = run(path, ["usage", "--json"], timeout)
        guard result.exitCode == 0 else { return [] }
        return parseAgy(result.stdout)
    }

    public static func runTool(_ path: String, _ arguments: [String], _ timeout: TimeInterval) -> GitSync.ShellResult {
        Shell.run(executable: path, arguments: arguments, cwd: RelayboxPaths.home, timeout: timeout, stdin: .closed)
    }

    // MARK: codex

    /// The newest `rate_limits` in the Codex session files under `$CODEX_HOME/sessions` (default `~/.codex`): the last
    /// such line of the newest files (only their last 512 KB are read).
    public static func codex(home: String = RelayboxPaths.home,
                             environment: [String: String] = ProcessInfo.processInfo.environment) -> Report? {
        let base = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : $0 }
            ?? URL(fileURLWithPath: home).appendingPathComponent(".codex").path
        let sessions = URL(fileURLWithPath: base).appendingPathComponent("sessions")
        let files = SessionResume.newestFiles(below: sessions, depth: 3, ending: ".jsonl", changedSince: .distantPast)
            .sorted { modified($0) > modified($1) }
            .prefix(5)
        for file in files {
            if let report = lastCodexLimits(in: tail(of: file, bytes: 512 * 1024)) { return report }
        }
        return nil
    }

    /// The report from the last line of `text` that carries `rate_limits` (Codex `token_count` events).
    static func lastCodexLimits(in text: String) -> Report? {
        for line in text.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            guard let data = line.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let payload = object["payload"] as? [String: Any]
            guard let limits = (payload?["rate_limits"] ?? object["rate_limits"]) as? [String: Any] else { continue }
            var out: [Limit] = []
            for key in ["primary", "secondary"] {
                guard let entry = limits[key] as? [String: Any],
                      let used = (entry["used_percent"] as? NSNumber)?.doubleValue else { continue }
                let minutes = (entry["window_minutes"] as? NSNumber)?.intValue
                let reset = (entry["resets_at"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
                out.append(Limit(window: minutes.map(codexWindow) ?? key, percentLeft: Int((100 - used).rounded()), resetsAt: reset))
            }
            guard !out.isEmpty else { continue }
            let asOf = (object["timestamp"] as? String).flatMap(SessionResume.isoDate)
            return Report(drive: .codex, limits: out, asOf: asOf)
        }
        return nil
    }

    static func codexWindow(_ minutes: Int) -> String {
        switch minutes {
        case 300: return "5 Std."
        case 10080: return "Woche"
        case let m where m % 1440 == 0: return "\(m / 1440) Tage"
        case let m where m % 60 == 0: return "\(m / 60) Std."
        default: return "\(minutes) Min."
        }
    }

    static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
    }

    static func tail(of file: URL, bytes: Int) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(bytes) ? size - UInt64(bytes) : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Words

    /// „noch 71 % (Woche, wieder voll am 21.12. 17:50) · 100 % (5 Std.)“
    public static func line(_ report: Report, now: Date = Date()) -> String {
        let parts = report.limits.map { limit -> String in
            var text = "\(limit.percentLeft) % (\(limit.window)"
            if limit.percentLeft < 100, let reset = limit.resetsAt, reset > now { text += ", voll ab \(shortDate(reset))" }
            return text + ")"
        }
        var text = "noch " + parts.joined(separator: " · ")
        if let asOf = report.asOf { text += " – Stand \(shortDate(asOf))" }
        return text
    }

    /// The short hint beside an AI in the picker of `rb start`: „noch 71 %“; nil without a report.
    public static func pickerHint(_ reports: [Report]) -> String? {
        guard let lowest = reports.compactMap(\.lowestLeft).min() else { return nil }
        return "noch \(lowest) %"
    }

    static func shortDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = "dd.MM. HH:mm"
        return df.string(from: date)
    }

    /// Everything known on this machine, by AI (agy may take a few seconds).
    /// `askPrograms`: false reads only files (Codex) and starts no program – for the picker of `rb start`, which must
    /// not start another AI CLI just to show a hint.
    public static func all(installed: [DriveKind], askPrograms: Bool = true) -> [DriveKind: [Report]] {
        var out: [DriveKind: [Report]] = [:]
        if askPrograms, installed.contains(.agy) { out[.agy] = agy() }
        if installed.contains(.codex) { out[.codex] = codex().map { [$0] } ?? [] }
        return out
    }
}
