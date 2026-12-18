import Foundation
import RelayboxCore

/// What the web page of the dienst shows and changes (RF-62) – the pool, `dienst.conf` and `DATEN` of the running
/// dienst. The pages read everything anew on every request; nothing is cached here.
///
/// Changes go only through the same ways as everywhere: new items through `TaskPool.createItem` (which writes into the
/// pool or, for a shared backlog, into its copy), release, taking back and stop through the `[dienst:…]` markers, the
/// daily limit through `DienstConfig.setRunsPerDay` (only that one line of `dienst.conf`). For a shared backlog the copy
/// is carried afterwards (`carry`, in the background – the page doesn't wait for the server of the repository).
public final class DienstSite: @unchecked Sendable {
    public let name: String
    public let pool: TaskPool
    /// `PROJEKTE` – the server's side of the permission.
    public let projects: [String]
    public let config: DienstConfig
    /// `dienst.conf` (the daily limit is written there).
    public let configURL: URL
    /// `DATEN`.
    public let data: URL
    /// The daily limit in force (read anew when `dienst.conf` changed).
    public let limit: DienstRunLimit
    /// Runs begun today.
    public let journal: DienstJournal
    /// The sign-ins of the CLIs as the dienst last asked them (`status.json › anmeldungen`).
    let logins: @Sendable () -> [String: String]
    /// Why the pool can't be used right now; nil when it can.
    let poolProblem: @Sendable () -> String?
    /// Values blackened in the logs (secrets of the dienst's environment); the access code is added by the page.
    let secrets: [String]
    /// Carries a shared backlog after a change (nothing for a private project).
    let carry: @Sendable (String) -> Void

    public init(name: String, pool: TaskPool, projects: [String], config: DienstConfig, configURL: URL, data: URL,
                limit: DienstRunLimit, journal: DienstJournal, logins: @escaping @Sendable () -> [String: String],
                poolProblem: @escaping @Sendable () -> String?, secrets: [String],
                carry: @escaping @Sendable (String) -> Void) {
        self.name = name
        self.pool = pool
        self.projects = projects
        self.config = config
        self.configURL = configURL
        self.data = data
        self.limit = limit
        self.journal = journal
        self.logins = logins
        self.poolProblem = poolProblem
        self.secrets = secrets
        self.carry = carry
    }

    /// The site of the running dienst: carrying a shared backlog happens one after the other on a queue of its own.
    public static func of(_ daemon: DienstDaemon) -> DienstSite {
        let pool = daemon.pool
        // `.workItem`: macOS drains what Foundation autoreleases after each carrying, not only when the thread goes idle
        let carrying = DispatchQueue(label: "rb-dienst.web.carry", autoreleaseFrequency: .workItem)
        let secrets = LogRedaction.secretValues(environment: daemon.environment.merging(daemon.programs.environment) { _, new in new })
        return DienstSite(name: daemon.name, pool: pool, projects: daemon.config.projects, config: daemon.config,
                          configURL: daemon.configURL, data: daemon.data, limit: daemon.limit, journal: daemon.journal,
                          logins: { [weak daemon] in daemon?.currentLogins() ?? [:] },
                          poolProblem: { [weak daemon] in daemon?.poolUnreachable() },
                          secrets: secrets,
                          carry: { project in carrying.async { DienstQueue.carrier(pool: pool)(project) } })
    }

    // MARK: Projects

    /// The projects this dienst may build in: in `PROJEKTE` and allowing it in `dienst.json` – the only ones the page
    /// shows or changes anything in.
    public func allowedProjects() -> [String] {
        projects.filter { project in
            PoolPath.isSafeComponent(project) && ((try? pool.dienstPermission(project: project))?.isAllowed(name) ?? false)
        }
    }

    /// The item `id` of `project` – nil when the project isn't allowed, a name isn't safe or there is no such item.
    func item(project: String, id: String) -> WorkItem? {
        guard PoolPath.isSafeComponent(project), PoolPath.isSafeComponent(id), allowedProjects().contains(project) else { return nil }
        return pool.loadItem(id: id, project: project)
    }

    // MARK: What runs, waits, was finished

    /// A run of this dienst that is going on (its run file in the pool).
    struct Running: Equatable {
        var project: String
        var itemID: String
        var item: WorkItem?
        var record: DienstRunRecord
    }

    func running() -> [Running] {
        var out: [Running] = []
        for project in allowedProjects() {
            for record in (try? pool.dienstRuns(project: project)) ?? [] where record.dienst == name && record.readProblem == nil {
                out.append(Running(project: project, itemID: record.itemID, item: pool.loadItem(id: record.itemID, project: project),
                                   record: record))
            }
        }
        return out.sorted { ($0.record.since ?? .distantPast, $0.project) < ($1.record.since ?? .distantPast, $1.project) }
    }

    /// The items released for this dienst, oldest release first (`DienstQueue.released`).
    func waiting() -> [DienstQueue.Candidate] {
        DienstQueue.released(pool: pool, name: name, projects: allowedProjects())
    }

    /// The runs that ended (built, failed, stopped) in allowed projects, newest first – at most `limit`.
    func finished(limit: Int = 10) -> [DienstRunJournal] {
        let allowed = Set(allowedProjects())
        let ended = DienstRunJournal.all(data: data).filter {
            allowed.contains($0.entry.projekt) && ["fertig", "fehler", "abgebrochen"].contains($0.entry.ergebnis ?? "")
        }
        return Array(ended.reversed().prefix(limit))
    }

    /// The newest run journal of the item; nil without one.
    func newestRun(project: String, itemID: String) -> DienstRunJournal? {
        DienstRunJournal.all(data: data).last { $0.entry.projekt == project && $0.entry.vorhaben == itemID }
    }

    /// The journal of run `run` of `project` – nil when the project isn't allowed, a name isn't safe or there is none.
    func run(project: String, run: String) -> DienstRunJournal? {
        guard allowedProjects().contains(project), let folder = DienstRunJournal.folder(data: data, project: project, run: run),
              let journal = DienstRunJournal.load(folder: folder), journal.entry.projekt == project else { return nil }
        return journal
    }

    // MARK: Sentences

    /// „baut seit 12 Minuten“, „wird geprüft“ … – where a run stands.
    static func phaseText(_ record: DienstRunRecord, now: Date) -> String {
        record.phaseText(now: now)
    }

    /// „geprüft ✓“, „zurückgegeben“, „ungeprüft“, „Fehler“, „abgebrochen“ – how a finished run ended.
    static func resultText(_ entry: DienstRunJournal.Entry) -> String {
        switch entry.ergebnis {
        case "fehler": return "Fehler"
        case "abgebrochen": return "abgebrochen"
        default:
            switch entry.pruefung {
            case "bestanden": return "geprüft ✓"
            case "zurückgegeben": return "zurückgegeben"
            default: return "ungeprüft"
            }
        }
    }

    /// The line of a sign-in as the page „Dienst“ shows it (`status.json › anmeldungen`: `ok`, `fehlt`,
    /// `laeuft-ab:<Datum>`).
    static func loginText(_ value: String) -> String {
        if value == "ok" { return "angemeldet" }
        if value.hasPrefix("laeuft-ab:") {
            let raw = String(value.dropFirst("laeuft-ab:".count))
            if let date = ISO8601DateFormatter.loginDate(raw) {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "de_DE")
                formatter.dateFormat = "dd.MM.yyyy"
                // a day without a time stays that day, wherever the server is
                if !raw.contains("T") { formatter.timeZone = TimeZone(identifier: "UTC") }
                return "Anmeldung läuft am \(formatter.string(from: date)) ab"
            }
            return "Anmeldung läuft am \(TerminalText.line(raw)) ab"
        }
        return "nicht angemeldet – bitte auf dem Server anmelden"
    }

    /// The name of a program in `anmeldungen`.
    static func loginLabel(_ key: String) -> String {
        DienstLoginProgram(rawValue: key)?.label ?? TerminalText.line(key)
    }

    /// „Läufe heute: 3 von 10“ / „Läufe heute: 3 (keine Grenze)“.
    static func runsTodayText(today: Int, limit: Int) -> String {
        limit == 0 ? "Läufe heute: \(today) (keine Grenze)" : "Läufe heute: \(today) von \(limit)"
    }

    /// The lines „Bauen: Claude Code · Modell opus“, „Prüfen: …“ and „Dokumentieren: …“ of a project, as the dienst would run it now (RF-84) –
    /// or the sentence why it wouldn't.
    func driveLines(project: String) -> [String] {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        let resolved = DienstDrives.resolve(project: project, permission: permission, poolDrives: DienstDrives.poolDrives(pool, project: project, withoutPool: config.withoutPool))
        let models = DienstDrives.poolModels(pool, withoutPool: config.withoutPool)
        func line(_ role: DriveRole, _ drive: DriveKind) -> String {
            switch DienstDrives.checkedModel(role: role, drive: drive, project: project, permission: permission,
                                             poolModels: models, config: config) {
            case .success(let model): return DienstDrives.line(role: role, drive: drive, model: model)
            case .failure(let problem): return "\(role.label): \(drive.label) – \(problem.sentence)"
            }
        }
        var lines: [String] = []
        switch resolved.build {
        case .success(let drive): lines.append(line(.bauen, drive))
        case .failure(let problem): lines.append("\(DriveRole.bauen.label): \(problem.sentence)")
        }
        switch resolved.review {
        case .success(let drive?): lines.append(line(.pruefen, drive))
        case .success(nil): lines.append("\(DriveRole.pruefen.label): eine KI eines anderen Herstellers")
        case .failure(let problem): lines.append("\(DriveRole.pruefen.label): \(problem.sentence)")
        }
        // documenting (RF-97): only when the project doesn't switch it off for the dienst
        if permission.documentEnabled {
            switch resolved.document {
            case .success(let drive): lines.append(line(.doku, drive))
            case .failure(let problem): lines.append("\(DriveRole.doku.label): \(problem.sentence)")
            }
        }
        return lines
    }

    // MARK: Logs

    /// The steps whose logs the page shows, with their names on the switch.
    static let logSteps: [(step: String, label: String)] = [("bauen", "Bauen"), ("pruefen", "Prüfen"), ("dokumentieren", "Doku"),
                                                                ("ausliefern", "Ausliefern")]
    /// Lines of a log the page shows (the last ones).
    static let logLines = 200
    /// At most this much of the end of a log is read.
    static let logTailBytes = 512 * 1024

    /// The newest log of `step` in the run's folder (`bauen.log`, after a rework `bauen-2.log` …) and its round; nil
    /// when there is none.
    static func newestLog(in folder: URL, step: String) -> (url: URL, round: Int)? {
        let fm = FileManager.default
        var found: (URL, Int)?
        for file in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let round: Int
            if file == "\(step).log" {
                round = 1
            } else if file.hasPrefix("\(step)-"), file.hasSuffix(".log"),
                      let number = Int(file.dropFirst(step.count + 1).dropLast(4)), number > 1 {
                round = number
            } else {
                continue
            }
            if found.map({ round > $0.1 }) ?? true { found = (folder.appendingPathComponent(file), round) }
        }
        return found.map { (url: $0.0, round: $0.1) }
    }

    /// The last `lines` lines of the file at `url` (at most `maxBytes` read from its end), blackened and without
    /// control characters; nil when it can't be read.
    static func tail(of url: URL, lines: Int = logLines, maxBytes: Int = logTailBytes, secrets: [String]) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        do { try handle.seek(toOffset: start) } catch { return nil }
        guard let data = try? handle.readToEnd() ?? Data() else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        // read from the middle of a line: that part goes
        if start > 0, let firstBreak = text.firstIndex(of: "\n") { text = String(text[text.index(after: firstBreak)...]) }
        var all = text.components(separatedBy: "\n")
        if all.last == "" { all.removeLast() }
        let kept = all.suffix(lines).joined(separator: "\n")
        return LogRedaction.clean(kept, secrets: secrets)
    }
}

extension ISO8601DateFormatter {
    /// `2027-01-31T08:00:00Z` or `2027-01-31` → that moment; nil for anything else.
    static func loginDate(_ text: String) -> Date? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds],
                                                      [.withFullDate]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }
}
