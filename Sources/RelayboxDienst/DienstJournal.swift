import Foundation
import RelayboxCore

// The journal of the dienst under `DATEN` – only on this server, never in the pool or a repository:
//   DATEN/laeufe.json                               runs begun today and the pause notes written (`DienstJournal`)
//   DATEN/protokolle/<Projekt>/<Lauf>/lauf.json     one run: phases, branch, outcome, notes still owed (`DienstRunJournal`)
//   DATEN/protokolle/<Projekt>/<Lauf>/bauen.log     what the building AI wrote (`Shell.runLogged`; a rework: bauen-2.log …)
//   DATEN/protokolle/<Projekt>/<Lauf>/pruefen.log   what the reviewing AI wrote (pruefen-2.log … after a rework)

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

/// The journal of one run (`DATEN/protokolle/<Projekt>/<Lauf>/lauf.json`, folder 0700, file 0600) with the logs of
/// its steps beside it (`bauen.log`, `pruefen.log`, after a rework `bauen-2.log`, `pruefen-2.log` …). Written at every change of phase, so after a crash the
/// dienst sees where a run stood; a note that couldn't be written into the pool stays here as owed (`notizen`).
public final class DienstRunJournal: @unchecked Sendable {
    public static let folderName = "protokolle"
    public static let fileName = "lauf.json"

    /// One step of the run.
    public struct Step: Codable, Equatable, Sendable {
        public var phase: String
        public var seit: Date
        public var ende: Date?
        /// A sentence about how the step ended (`ok`, or why not).
        public var ergebnis: String?
    }

    /// A note for the item; `geschrieben` false while it couldn't be written into the pool.
    public struct Note: Codable, Equatable, Sendable {
        public var text: String
        public var am: Date
        public var geschrieben: Bool
    }

    /// The content of `lauf.json`.
    public struct Entry: Codable, Equatable, Sendable {
        public var lauf: String
        public var projekt: String
        public var vorhaben: String
        public var kennung: String
        public var dienst: String
        public var bauKI: String
        /// The models handed to the building AI and the reviewer (nil: the AI's own default).
        public var bauModell: String?
        public var pruefModell: String?
        public var versuch: Int
        public var begonnen: Date
        public var phase: String
        /// `ok` (built, the next phase may follow); once the run has ended `fertig`, `fehler` or `abgebrochen`.
        public var ergebnis: String?
        /// The sentence of `[dienst:fehler]` when the run ended with one.
        public var fehler: String?
        public var basis: String?
        public var basisCommit: String?
        public var zweig: String?
        /// The commit the build ended on.
        public var commit: String?
        /// Where an old intermediate state of the working folder went (park ref on the server or local branch).
        public var rettung: String?
        /// The reviewer (`pruefKI`), the verdict (`bestanden`, `zurückgegeben`, `ungeprüft`), its summary (blackened)
        /// and the rework rounds made.
        public var pruefKI: String?
        public var pruefung: String?
        public var pruefSatz: String?
        public var runde: Int?
        /// The branch once it is on the server, and the address of the proposal to take it over.
        public var hochgeladen: String?
        public var vorschlag: String?
        /// The deploy step (RF-60): `ausgeliefert`, or the sentence of `[dienst:ausliefern-fehler:…]`; nil when nothing
        /// was deployed.
        public var ausgeliefert: String?
        /// The documentation after a passed review (RF-97): the AI and its model, the file written (relative to the
        /// project) and the commit with it – or the sentence why there is none.
        public var dokuKI: String?
        public var dokuModell: String?
        public var doku: String?
        public var dokuCommit: String?
        public var dokuFehler: String?
        /// True while the run has ended but its run file couldn't be taken out of the pool yet (caught up later).
        public var laufDateiOffen: Bool?
        /// `ORDNER:`, `FERTIG:` and `OFFEN:` of the AI's answer (the newest build).
        public var ordner: String?
        public var fertig: String?
        public var offen: String?
        public var schritte: [Step]
        public var notizen: [Note]
    }

    public let folder: URL
    public private(set) var entry: Entry
    private let lock = NSLock()

    /// The folder of run `run` of `project`; nil when either name can't be a folder name.
    public static func folder(data: URL, project: String, run: String) -> URL? {
        guard PoolPath.isSafeComponent(project), PoolPath.isSafeComponent(run) else { return nil }
        return data.appendingPathComponent(folderName).appendingPathComponent(project).appendingPathComponent(run)
    }

    public init(folder: URL, entry: Entry) {
        self.folder = folder
        self.entry = entry
    }

    public var url: URL { folder.appendingPathComponent(Self.fileName) }

    /// The log of a step (`bauen.log` …) in the run's folder.
    public func logURL(_ step: String) -> URL { folder.appendingPathComponent("\(step).log") }

    /// Every run journal below `DATEN/protokolle`, oldest start first.
    public static func all(data: URL) -> [DienstRunJournal] {
        runFolders(data: data).compactMap(load(folder:)).sorted { ($0.entry.begonnen, $0.folder.path) < ($1.entry.begonnen, $1.folder.path) }
    }

    /// The folders of the runs (`DATEN/protokolle/<Projekt>/<Lauf>`).
    static func runFolders(data: URL) -> [URL] {
        let fm = FileManager.default
        let root = data.appendingPathComponent(folderName)
        var out: [URL] = []
        for project in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: project.path, isDirectory: &isDir), isDir.boolValue else { continue }
            for run in (try? fm.contentsOfDirectory(at: project, includingPropertiesForKeys: nil)) ?? [] {
                guard fm.fileExists(atPath: run.path, isDirectory: &isDir), isDir.boolValue else { continue }
                out.append(run)
            }
        }
        return out
    }

    /// Logs older than this go (`cleanUp`).
    public static let maxAge: TimeInterval = 30 * 24 * 3600
    /// When all logs together are larger than this, the oldest go until they fit (`cleanUp`).
    public static let maxBytes: Int64 = 500 * 1024 * 1024

    /// Tidies `DATEN/protokolle`: a run whose last change lies more than `maxAge` back goes; then, while everything
    /// together is larger than `maxBytes`, the oldest runs go. Never the run in `keeping`, and – below the age limit –
    /// never a run that still owes the pool something (notes, the removal of its run file). Gives the number removed.
    @discardableResult
    public static func cleanUp(data: URL, now: Date, maxAge: TimeInterval = DienstRunJournal.maxAge,
                               maxBytes: Int64 = DienstRunJournal.maxBytes, keeping: URL? = nil) -> Int {
        let fm = FileManager.default
        struct Run { var folder: URL; var changed: Date; var bytes: Int64; var owes: Bool; var current: Bool }
        var runs: [Run] = []
        let kept = keeping?.resolvingSymlinksInPath().standardizedFileURL.path
        for folder in runFolders(data: data) {
            var changed = Date.distantPast
            var bytes: Int64 = 0
            for file in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                let attributes = (try? fm.attributesOfItem(atPath: file.path)) ?? [:]
                if let date = attributes[.modificationDate] as? Date, date > changed { changed = date }
                bytes += (attributes[.size] as? NSNumber)?.int64Value ?? 0
            }
            let entry = load(folder: folder)?.entry
            let owes = entry.map { $0.notizen.contains { !$0.geschrieben } || $0.laufDateiOffen == true } ?? false
            let current = folder.resolvingSymlinksInPath().standardizedFileURL.path == kept
            runs.append(Run(folder: folder, changed: changed, bytes: bytes, owes: owes, current: current))
        }
        runs.sort { ($0.changed, $0.folder.path) < ($1.changed, $1.folder.path) }
        var removed = 0
        var left: [Run] = []
        for run in runs {
            if !run.current, now.timeIntervalSince(run.changed) > maxAge, (try? fm.removeItem(at: run.folder)) != nil {
                removed += 1
            } else {
                left.append(run)
            }
        }
        var total = left.reduce(Int64(0)) { $0 + $1.bytes }
        for run in left where total > maxBytes && !run.owes && !run.current {
            guard (try? fm.removeItem(at: run.folder)) != nil else { continue }
            total -= run.bytes
            removed += 1
        }
        // project folders left empty go too
        for project in (try? fm.contentsOfDirectory(at: data.appendingPathComponent(folderName), includingPropertiesForKeys: nil)) ?? []
        where ((try? fm.contentsOfDirectory(atPath: project.path)) ?? ["x"]).isEmpty {
            try? fm.removeItem(at: project)
        }
        return removed
    }

    /// Reads the `lauf.json` in `folder`; nil when there is none or it can't be read.
    public static func load(folder: URL) -> DienstRunJournal? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)),
              let entry = try? decoder.decode(Entry.self, from: data) else { return nil }
        return DienstRunJournal(folder: folder, entry: entry)
    }

    private static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    /// Changes the entry and writes it at once.
    @discardableResult
    public func update(_ change: (inout Entry) -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        change(&entry)
        return (try? save()) != nil
    }

    /// A new phase: the step before it ends (with `ok` unless it says otherwise), the new one begins.
    public func begin(_ phase: String, at date: Date) {
        update { entry in
            if let last = entry.schritte.indices.last, entry.schritte[last].ende == nil {
                entry.schritte[last].ende = date
                if entry.schritte[last].ergebnis == nil { entry.schritte[last].ergebnis = "ok" }
            }
            entry.phase = phase
            entry.schritte.append(Step(phase: phase, seit: date))
        }
    }

    /// Ends the open step with `result`.
    public func finishStep(_ result: String, at date: Date) {
        update { entry in
            guard let last = entry.schritte.indices.last, entry.schritte[last].ende == nil else { return }
            entry.schritte[last].ende = date
            entry.schritte[last].ergebnis = result
        }
    }

    private func save() throws {
        try PrivateFiles.makeFolder(folder)
        let data = try Self.encoder.encode(entry)
        if FileManager.default.fileExists(atPath: url.path) {
            try PrivateFiles.replace(url, with: data)
        } else {
            try PrivateFiles.create(url, with: data)
        }
    }
}
