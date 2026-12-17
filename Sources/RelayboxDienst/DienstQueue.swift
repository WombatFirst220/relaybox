import Foundation
import RelayboxCore

/// The daily limit of the running dienst: read again before each claim when `dienst.conf` changed (time of change,
/// length and checksum – `DienstFileIdentity`), so `rb-dienst laeufe`, the web page or an edit by hand counts from the
/// next item on, without a restart. Only this one value is read again; everything else in `dienst.conf` only at the
/// start.
public final class DienstRunLimit: @unchecked Sendable {
    public let configURL: URL
    private let lock = NSLock()
    private var identity: DienstFileIdentity?
    private var limit: Int
    private var problem: String?

    public init(configURL: URL, initial config: DienstConfig) {
        self.configURL = configURL
        self.identity = DienstFileIdentity.of(configURL)
        self.limit = config.runsPerDay
        self.problem = config.runsPerDayProblem
    }

    /// The limit in force (0: none) and the invalid value when the file holds one (then 10 applies). A file that can't
    /// be read keeps the last value.
    public func current() -> (limit: Int, problem: String?) {
        lock.lock()
        defer { lock.unlock() }
        let now = DienstFileIdentity.of(configURL)
        if let now, now != identity, let config = DienstConfig.load(from: configURL, environment: [:]) {
            identity = now
            limit = config.runsPerDay
            problem = config.runsPerDayProblem
        }
        return (limit, problem)
    }
}

/// How many runs the dienst began today (local time of the server) and which pause notes it already wrote –
/// `DATEN/laeufe.json`, only on this server. A new day starts at zero.
public final class DienstJournal: @unchecked Sendable {
    public static let fileName = "laeufe.json"
    public let url: URL
    private let calendar: Calendar
    private let lock = NSLock()

    public init(data: URL, calendar: Calendar = .current) {
        self.url = data.appendingPathComponent(Self.fileName)
        self.calendar = calendar
    }

    private struct Day: Codable {
        var tag: String
        var begonnen: Int
        var pausen: [String]
    }

    func day(of date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func read(now: Date) -> Day {
        let today = day(of: now)
        guard let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode(Day.self, from: data),
              stored.tag == today else { return Day(tag: today, begonnen: 0, pausen: []) }
        return stored
    }

    private func write(_ day: Day) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(day)
        if FileManager.default.fileExists(atPath: url.path) {
            try PrivateFiles.replace(url, with: data)
        } else {
            try PrivateFiles.makeFolder(url.deletingLastPathComponent())
            try PrivateFiles.create(url, with: data)
        }
    }

    /// Runs begun today.
    public func runsToday(now: Date) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return read(now: now).begonnen
    }

    /// Counts one more run for today.
    public func recordStart(now: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        var day = read(now: now)
        day.begonnen += 1
        try write(day)
    }

    /// True when the pause note `key` (item and limit) was written today.
    public func hasPause(_ key: String, now: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return read(now: now).pausen.contains(key)
    }

    public func recordPause(_ key: String, now: Date) throws {
        lock.lock()
        defer { lock.unlock() }
        var day = read(now: now)
        if !day.pausen.contains(key) { day.pausen.append(key) }
        try write(day)
    }
}

/// Which released item the dienst builds next, and the claim on it (RF-57).
///
/// Only projects in `PROJEKTE` that allow the dienst in `dienst.json` (both sides of the permission – a project with
/// only one is never touched, not even cloned); only items whose newest dienst state is „released for this dienst“
/// (`DienstState`), oldest release first; one run at a time. Before each claim the daily limit is checked (read anew
/// when `dienst.conf` changed): when today's runs reached it, nothing is claimed and the next waiting item gets the
/// note `[dienst:pause:<Dienst>] …` once per day and limit – the release stays, tomorrow (or after the limit was
/// raised) it is built without a new release.
///
/// Claiming: the run file with phase `wartet` is written, then the dienst waits `SETZZEIT_SEK` and reads again. When
/// another dienst's claim lies there, a person (another machine) started building after the release, or the release
/// was taken back or a stop asked for, the dienst withdraws (deletes its file, writes no note). Otherwise
/// `[dienst:start:<Dienst>]` and `[entwickelt-mit:<KI>]` go into the item in one update, and the stage becomes
/// „Bauen“. For a shared backlog the copy is carried before and after instead of the waiting time.
public final class DienstQueue: @unchecked Sendable {
    /// A released item for this dienst.
    public struct Candidate: Equatable, Sendable {
        public var project: String
        public var item: WorkItem
        /// The release this state comes from.
        public var releasedAt: Date
    }

    /// The claim on an item: it is in „Bauen“ with the start notes, the run file has phase `wartet`.
    public struct Claim: Equatable, Sendable {
        public var project: String
        public var item: WorkItem
        public var drive: DriveKind
        public var record: DienstRunRecord
    }

    public let name: String
    public let projects: [String]
    public let pool: TaskPool
    public let journal: DienstJournal
    public let limit: DienstRunLimit
    let settleSeconds: Int
    let clock: () -> Date
    let sleep: (TimeInterval) -> Void
    let isShared: (String) -> Bool
    let carry: (String) -> Void

    public init(name: String, projects: [String], pool: TaskPool, journal: DienstJournal, limit: DienstRunLimit,
                settleSeconds: Int, clock: @escaping () -> Date = Date.init,
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) },
                isShared: ((String) -> Bool)? = nil, carry: ((String) -> Void)? = nil) {
        self.name = name
        self.projects = projects
        self.pool = pool
        self.journal = journal
        self.limit = limit
        self.settleSeconds = settleSeconds
        self.clock = clock
        self.sleep = sleep
        self.isShared = isShared ?? { SharedBacklog.status(project: $0, pool: pool).isShared }
        self.carry = carry ?? { project in
            let status = SharedBacklog.status(project: project, pool: pool)
            guard status.isShared, status.issue == nil else { return }
            _ = SharedBacklog.sync(project: project, in: SharedBacklog.copyDir(project: project, stateDir: pool.stateDir),
                                   branch: status.branch, pool: pool)
        }
    }

    // MARK: What waits

    /// The items released for `name` in the projects of `projects` that allow `name`, oldest release first: not
    /// discarded, not „Fertig“, no stop asked for, no other dienst's run file for it, and no person who started
    /// building after the release (a session note of another machine).
    public static func released(pool: TaskPool, name: String, projects: [String]) -> [Candidate] {
        var out: [Candidate] = []
        for project in projects where PoolPath.isSafeComponent(project) {
            guard let permission = try? pool.dienstPermission(project: project), permission.isAllowed(name) else { continue }
            let runs = (try? pool.dienstRuns(project: project)) ?? []
            for item in pool.loadItems(project: project) {
                guard let candidate = candidate(item, project: project, name: name, runs: runs) else { continue }
                out.append(candidate)
            }
        }
        return out.sorted { ($0.releasedAt, $0.project, $0.item.id) < ($1.releasedAt, $1.project, $1.item.id) }
    }

    static func candidate(_ item: WorkItem, project: String, name: String, runs: [DienstRunRecord]) -> Candidate? {
        guard !item.isDiscarded, item.stage != .done else { return nil }
        let state = DienstState.of(item)
        guard state.phase == .freigegeben(name), !state.stopRequested, let released = releaseNote(item, name: name) else { return nil }
        if runs.contains(where: { $0.itemID == item.id && $0.dienst != name }) { return nil }
        if startedByOther(item, name: name, after: released.date) { return nil }
        return Candidate(project: project, item: item, releasedAt: released.date)
    }

    /// The newest `[dienst:freigabe:<name>]` note.
    static func releaseNote(_ item: WorkItem, name: String) -> ItemNote? {
        item.notes.last { if case .dienst(.freigabe, name) = $0.kind { return true } else { return false } }
    }

    /// A build session of another machine after `date` – a person started building.
    static func startedByOther(_ item: WorkItem, name: String, after date: Date) -> Bool {
        item.notes.contains { note in
            guard case .sessionStarted = note.kind else { return false }
            return note.date > date && note.machine != name
        }
    }

    // MARK: Claiming

    /// The key of a pause note in the journal: item and limit – once per item, day and limit in force.
    static func pauseKey(_ candidate: Candidate, limit: Int) -> String { "\(candidate.project)/\(candidate.item.id)@\(limit)" }

    /// The next claim, or nil (nothing to do, the daily limit is reached, every candidate withdrawn).
    public func next(now: Date) -> Claim? {
        let candidates = Self.released(pool: pool, name: name, projects: projects)
        guard let first = candidates.first else { return nil }
        let limitNow = limit.current().limit
        let today = journal.runsToday(now: now)
        if limitNow > 0, today >= limitNow {
            let key = Self.pauseKey(first, limit: limitNow)
            if !journal.hasPause(key, now: now) {
                let note = ItemNote(date: clock(), machine: name, text: DienstMarker.paused(dienst: name, runsToday: today))
                if (try? pool.update(id: first.item.id, project: first.project) { $0.notes.append(note) }) != nil {
                    try? journal.recordPause(key, now: now)
                    if isShared(first.project) { carry(first.project) }
                }
            }
            return nil
        }
        for candidate in candidates {
            if let claim = claim(candidate, now: now) { return claim }
        }
        return nil
    }

    /// The AI that builds in `project`: `dienst.json › bauen`, else the builder that applies to the project in the
    /// dienst's pool (`TaskPool.drives(project:)`). The sentence for the item when it can't build here.
    func buildDrive(project: String) -> Result<DriveKind, DienstRunProblem> {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        let drive: DriveKind
        if let raw = permission.buildDrive?.trimmingCharacters(in: .whitespaces), !raw.isEmpty {
            guard let kind = permission.buildDriveKind else {
                return .failure(DienstRunProblem("Für Bauen ist in \(project) eine KI eingetragen, die hier nicht geht."))
            }
            drive = kind
        } else {
            let effective = pool.drives(project: project)
            if effective.problem(.bauen) != nil {
                return .failure(DienstRunProblem("Für Bauen ist in \(project) eine KI eingetragen, die hier nicht geht."))
            }
            drive = effective.config.develop
        }
        // Copilot: its own sentence (the vendor of its model can't be told) – whether the AI is installed, signed in and
        // confirmed is checked when the run begins
        if let problem = AIRunner.unattendedBuildProblem(drive) { return .failure(DienstRunProblem(problem)) }
        return .success(drive)
    }

    /// `<JJJJMMTT-HHMMSS>-<V-Nr>` (local time).
    static func runName(_ date: Date, tag: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "\(formatter.string(from: date))-\(tag)"
    }

    private func claim(_ candidate: Candidate, now: Date) -> Claim? {
        let project = candidate.project
        let shared = isShared(project)
        if shared {
            carry(project)
            guard recheck(candidate) != nil else { return nil }
        }
        let drive: DriveKind
        switch buildDrive(project: project) {
        case .failure(let problem):
            let note = ItemNote(date: clock(), machine: name, text: DienstMarker.failed(dienst: name, sentence: problem.sentence))
            _ = try? pool.update(id: candidate.item.id, project: project) { $0.notes.append(note) }
            if shared { carry(project) }
            return nil
        case .success(let kind):
            drive = kind
        }
        let started = clock()
        var record = DienstRunRecord(itemID: candidate.item.id, dienst: name, run: Self.runName(started, tag: candidate.item.tag),
                                     phase: .wartet, since: started, heartbeat: started, buildDrive: drive.cliSlug)
        do { try pool.writeDienstRun(record, project: project) } catch { return nil }
        if shared { carry(project) } else { sleep(TimeInterval(settleSeconds)) }
        guard recheck(candidate) != nil else {
            withdraw(candidate, shared: shared)
            return nil
        }
        let at = clock()
        let startNote = ItemNote(date: at, machine: name, text: DienstMarker.start(dienst: name, drive: drive))
        let session = WorkItem.sessionNote(drive: drive, machine: name)
        let sessionNote = ItemNote(id: session.id, date: at, machine: name, text: session.text)
        let updated: WorkItem?
        do {
            updated = try pool.update(id: candidate.item.id, project: project) { item in
                item.notes.append(startNote)
                item.notes.append(sessionNote)
                item.stage = .build
            }
        } catch {
            withdraw(candidate, shared: shared)
            return nil
        }
        guard let updated else {
            withdraw(candidate, shared: shared)
            return nil
        }
        try? journal.recordStart(now: now)
        record.heartbeat = at
        if shared { carry(project) }
        return Claim(project: project, item: updated, drive: drive, record: record)
    }

    /// The candidate read anew; nil when it is no longer one (released back, stopped, another claim, a person started).
    private func recheck(_ candidate: Candidate) -> Candidate? {
        guard let item = pool.loadItem(id: candidate.item.id, project: candidate.project) else { return nil }
        let runs = (try? pool.dienstRuns(project: candidate.project)) ?? []
        guard let fresh = Self.candidate(item, project: candidate.project, name: name, runs: runs),
              fresh.releasedAt == candidate.releasedAt else { return nil }
        return fresh
    }

    private func withdraw(_ candidate: Candidate, shared: Bool) {
        _ = try? pool.removeDienstRun(itemID: candidate.item.id, dienst: name, project: candidate.project)
        if shared { carry(candidate.project) }
    }
}

/// A sentence for `[dienst:fehler:<Dienst>] …`.
public struct DienstRunProblem: Error, Equatable, Sendable {
    public var sentence: String
    public init(_ sentence: String) { self.sentence = sentence }
}
