import Foundation

// The small files of the Relaybox-Dienst that rb, the app and the dienst share (RF-52):
//   <Projektwurzel>/dienst.json                               permission and settings – written by rb, app, web page
//   <Projektwurzel>/dienst-laeufe/<VorhabenID>.<Dienst>.json  claim/run – written only by that dienst
//   <Pool>/dienst/<Dienst>/status.json                        sign of life – written only by that dienst
// The project root is `TaskPool.projectRoot` (the pool, or the copy of a shared backlog). Everything goes through
// `PoolFile`, every name through `PoolPath`/`DienstMarker.validName`. Read tolerantly; unknown keys stay when written.

/// ISO 8601 times in these files: written without fractions, read with or without.
enum DienstTime {
    static func format(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func parse(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}

/// Decodes whatever stands there without ever failing – for entries of a map, where one broken entry must not cost the
/// others.
private struct LenientObject<Keys: CodingKey>: Decodable {
    let container: KeyedDecodingContainer<Keys>?
    init(from decoder: Decoder) throws { container = try? decoder.container(keyedBy: Keys.self) }
    func value<T: Decodable>(_ type: T.Type, _ key: Keys) -> T? { container?.lenient(type, key) }
}

// MARK: - dienst.json

/// Which dienste may build a project, and how (`<Projektwurzel>/dienst.json`). The project's half of the two-sided
/// permission – the dienst must also list the project in its own `PROJEKTE=` (decision 39). The daily limit and every
/// command are **not** here: a command in this file (e.g. a key `ausliefernBefehl`) is never read – anyone who can write
/// the shared backlog could set it.
public struct DienstPermission: Equatable, Sendable {
    public static let fileName = "dienst.json"
    public static let format = 1

    /// What the dienst hands in at the end: a branch plus a proposal to take it over (default), or only the branch.
    public enum Target: String, CaseIterable, Equatable, Sendable {
        case vorschlag
        case zweig
    }

    /// One dienst's entry in `dienste`.
    public struct Grant: Equatable, Sendable {
        /// True only for `"erlaubt": true`.
        public var allowed: Bool
        /// The machine that set it (`von`).
        public var by: String?
        /// When (`am`).
        public var at: Date?
        /// The switch for the deploy step (`ausliefern`) – only the switch; the command stays on the server.
        public var deploy: Bool

        public init(allowed: Bool, by: String? = nil, at: Date? = nil, deploy: Bool = false) {
            self.allowed = allowed
            self.by = by
            self.at = at
            self.deploy = deploy
        }
    }

    /// The entries with a clean name (`DienstMarker.validName` gives it back unchanged); others stay in the file as
    /// they are but say nothing.
    public private(set) var services: [String: Grant] = [:]
    /// The AI the dienst builds with (`bauen`); nil or empty: the one that applies to the project in the dienst's pool.
    public var buildDrive: String? { didSet { touchedKeys.insert(Key.bauen.rawValue) } }
    /// The AI that reviews (`pruefen`); nil or empty as with `buildDrive`.
    public var reviewDrive: String? { didSet { touchedKeys.insert(Key.pruefen.rawValue) } }
    /// The AI that documents after a passed review (`dokumentieren`, RF-97); nil or empty: the project's documenting AI
    /// in the dienst's pool, else the builder of the run.
    public var documentDrive: String? { didSet { touchedKeys.insert(Key.dokumentieren.rawValue) } }
    /// `doku` as written (nil: not set – on).
    public private(set) var documentValue: Bool?
    /// `ziel` as written (nil: not set – `vorschlag`).
    public private(set) var targetValue: String?
    /// The models of the dienst (`modelle`): role → AI short name → model, the same form as `organize.json › modelle`.
    /// Kept as written (also a broken name – `ModelName` checks it when the dienst resolves it); `""` means the AI's own
    /// default, also when the pool has another. Visible to everyone who reads the project – the server's own
    /// `MODELLE_ERLAUBT` decides what may run.
    public private(set) var models: [DriveRole: [String: String]] = [:]

    /// The file as it was read (nil: there was none) – everything this version doesn't change is taken from it.
    var original: Data?
    /// What was changed since reading: top-level keys and dienst names.
    private(set) var touchedKeys: Set<String> = []
    private(set) var touchedServices: Set<String> = []
    /// The model entries changed since reading (role word, AI short name).
    private(set) var touchedModels: Set<[String]> = []

    enum Key: String, CodingKey { case version, dienste, bauen, pruefen, ziel, modelle, doku, dokumentieren }
    enum GrantKey: String, CodingKey { case erlaubt, von, am, ausliefern }

    public init() {}

    /// Reads the content of `dienst.json`; throws `PoolError.unreadable` for content that is no JSON object.
    public init(data: Data) throws {
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any],
              let object = try? JSONDecoder().decode(LenientObject<Key>.self, from: data) else {
            throw TaskPool.PoolError.unreadable(Self.fileName, "kein gültiges JSON")
        }
        original = data
        for (name, entry) in object.value([String: LenientObject<GrantKey>].self, .dienste) ?? [:]
        where DienstMarker.isValidName(name) {
            services[name] = Grant(allowed: entry.value(Bool.self, .erlaubt) ?? false,
                                   by: entry.value(String.self, .von),
                                   at: DienstTime.parse(entry.value(String.self, .am)),
                                   deploy: entry.value(Bool.self, .ausliefern) ?? false)
        }
        // set through the storage, so reading marks nothing as changed
        buildDrive = object.value(String.self, .bauen)
        reviewDrive = object.value(String.self, .pruefen)
        documentDrive = object.value(String.self, .dokumentieren)
        documentValue = object.value(Bool.self, .doku)
        targetValue = object.value(String.self, .ziel)
        let raw = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        models = ModelSettings(rawGlobal: raw?[Key.modelle.rawValue], rawPerProject: nil).global
        touchedKeys = []
    }

    /// The dienste this project allows, sorted.
    public var allowedServices: [String] { services.filter(\.value.allowed).keys.sorted() }

    public func isAllowed(_ dienst: String) -> Bool { services[dienst]?.allowed == true }

    /// The deploy switch for `dienst` – only together with the permission.
    public func deployEnabled(for dienst: String) -> Bool { isAllowed(dienst) && services[dienst]?.deploy == true }

    /// `ziel`: an unknown value (a newer version) counts as the default.
    public var target: Target {
        get { targetValue.flatMap(Target.init(rawValue:)) ?? .vorschlag }
        set { targetValue = newValue.rawValue; touchedKeys.insert(Key.ziel.rawValue) }
    }

    /// Whether the dienst writes the documentation after a passed review (`doku`, RF-97) – on unless the project switches
    /// it off. The personal `dokuWann` of `rb` never counts in the dienst: releasing the run is the consent.
    public var documentEnabled: Bool {
        get { documentValue ?? true }
        set { documentValue = newValue; touchedKeys.insert(Key.doku.rawValue) }
    }

    /// The AI to build with, when the project names one this version knows (`bauen`).
    public var buildDriveKind: DriveKind? { Self.kind(buildDrive) }
    /// The AI to review with, when the project names one this version knows (`pruefen`).
    public var reviewDriveKind: DriveKind? { Self.kind(reviewDrive) }
    /// The AI to document with, when the project names one this version knows (`dokumentieren`).
    public var documentDriveKind: DriveKind? { Self.kind(documentDrive) }

    private static func kind(_ name: String?) -> DriveKind? {
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return DriveKind.fromCLI(name)
    }

    /// Allows `dienst`, noting the machine and the time. False (nothing changed) for a name that isn't clean.
    @discardableResult
    public mutating func allow(_ dienst: String, by machine: String, at date: Date = Date()) -> Bool {
        guard DienstMarker.isValidName(dienst) else { return false }
        var grant = services[dienst] ?? Grant(allowed: false)
        grant.allowed = true
        grant.by = machine
        grant.at = date
        set(grant, for: dienst)
        return true
    }

    /// Takes the permission back (the entry stays, with `erlaubt: false`; the deploy switch is off from then on).
    public mutating func forbid(_ dienst: String, by machine: String? = nil, at date: Date = Date()) {
        guard var grant = services[dienst], grant.allowed else { return }
        grant.allowed = false
        if let machine {
            grant.by = machine
            grant.at = date
        }
        set(grant, for: dienst)
    }

    /// Turns the deploy switch of `dienst` on or off; false (nothing changed) while the dienst isn't allowed.
    @discardableResult
    public mutating func setDeploy(_ on: Bool, for dienst: String) -> Bool {
        guard var grant = services[dienst], grant.allowed else { return false }
        grant.deploy = on
        set(grant, for: dienst)
        return true
    }

    private mutating func set(_ grant: Grant, for dienst: String) {
        guard services[dienst] != grant else { return }
        services[dienst] = grant
        touchedServices.insert(dienst)
    }

    /// The model the dienst names for `role` when `drive` runs it (`modelle › <Rolle> › <KI>`), as written; nil when
    /// there is no entry.
    public func model(role: DriveRole, drive: String) -> String? { models[role]?[drive] }

    /// Sets the model of the dienst for `role` and `drive` (`modelle › <Rolle> › <KI>`): a model name, `""` for the AI's
    /// own default (also when the dienst's pool names another), nil to remove the entry (then the models of the
    /// dienst's pool apply). Only this one entry is written – unknown roles, AIs and keys stay. False (nothing changed)
    /// for text that is no model name.
    @discardableResult
    public mutating func setModel(_ model: String?, role: DriveRole, drive: DriveKind) -> Bool {
        let value = model?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let value, !value.isEmpty, ModelName(value) == nil { return false }
        guard models[role]?[drive.cliSlug] != value else { return true }
        var entries = models[role] ?? [:]
        entries[drive.cliSlug] = value
        models[role] = entries.isEmpty ? nil : entries
        touchedModels.insert([role.rawValue, drive.cliSlug])
        return true
    }

    /// True when something was changed since reading.
    public var hasChanges: Bool { !touchedKeys.isEmpty || !touchedServices.isEmpty || !touchedModels.isEmpty }

    /// The file to write: the one read, with only what was changed written over it – unknown keys (at the top and in
    /// each dienst's entry) and entries with names this version doesn't take stay as they were.
    public func encoded() -> Data {
        var raw = original.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        if !(raw[Key.version.rawValue] is Int) || (raw[Key.version.rawValue] as? Int ?? 0) < Self.format {
            raw[Key.version.rawValue] = Self.format
        }
        var dienste = raw[Key.dienste.rawValue] as? [String: Any] ?? [:]
        for name in touchedServices {
            guard let grant = services[name] else { continue }
            var entry = dienste[name] as? [String: Any] ?? [:]
            entry[GrantKey.erlaubt.rawValue] = grant.allowed
            entry[GrantKey.von.rawValue] = grant.by
            entry[GrantKey.am.rawValue] = grant.at.map(DienstTime.format)
            entry[GrantKey.ausliefern.rawValue] = grant.deploy
            dienste[name] = entry
        }
        raw[Key.dienste.rawValue] = dienste
        if touchedKeys.contains(Key.bauen.rawValue) { raw[Key.bauen.rawValue] = Self.cleaned(buildDrive) }
        if touchedKeys.contains(Key.pruefen.rawValue) { raw[Key.pruefen.rawValue] = Self.cleaned(reviewDrive) }
        if touchedKeys.contains(Key.dokumentieren.rawValue) { raw[Key.dokumentieren.rawValue] = Self.cleaned(documentDrive) }
        if touchedKeys.contains(Key.doku.rawValue) { raw[Key.doku.rawValue] = documentValue }
        if touchedKeys.contains(Key.ziel.rawValue) { raw[Key.ziel.rawValue] = targetValue }
        for path in touchedModels.sorted(by: { $0.joined(separator: "/") < $1.joined(separator: "/") }) {
            guard path.count == 2, let role = DriveRole(rawValue: path[0]) else { continue }
            TaskPool.setNested(&raw, [Key.modelle.rawValue] + path, models[role]?[path[1]])
        }
        return (try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }

    private static func cleaned(_ name: String?) -> String? {
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else { return nil }
        return name
    }

    public static func == (a: DienstPermission, b: DienstPermission) -> Bool {
        a.services == b.services && a.buildDrive == b.buildDrive && a.reviewDrive == b.reviewDrive && a.targetValue == b.targetValue
            && a.models == b.models && a.documentDrive == b.documentDrive && a.documentValue == b.documentValue
    }
}

// MARK: - <Pool>/dienst/<Dienst>/status.json

/// A dienst's sign of life in the pool (written by that dienst on every change of state, otherwise every 5 minutes).
public struct DienstStatus: Equatable, Sendable {
    public static let folderName = "dienst"
    public static let fileName = "status.json"
    /// A dienst counts as running while its sign of life is younger than this.
    public static let aliveWindow: TimeInterval = 15 * 60

    /// What the dienst is building right now.
    public struct Running: Equatable, Sendable {
        public var project: String
        public var item: String
        public var phase: String

        public init(project: String, item: String, phase: String) {
            self.project = project
            self.item = item
            self.phase = phase
        }
    }

    /// The dienst's name (its folder).
    public var name: String
    /// `fassung` – the version of `rb-dienst`.
    public var version: String?
    /// `instanz` – one start of the dienst.
    public var instance: String?
    /// `lebenszeichen`.
    public var heartbeat: Date?
    /// `laeuft`.
    public var running: Running?
    /// `wartend` – released items waiting.
    public var waiting: Int
    /// `laeufeHeute`.
    public var runsToday: Int
    /// `laeufeProTag` – the daily limit in force on the server (0: none); nil when the file doesn't say.
    public var runsPerDay: Int?
    /// `anmeldungen` – per program `ok`, `fehlt` or `laeuft-ab:<Datum>`.
    public var logins: [String: String]
    /// `letzterFehler`.
    public var lastError: String?
    /// Why `status.json` couldn't be read (only online, not in time, no JSON …); nil when it could.
    public var readProblem: String?

    public init(name: String, version: String? = nil, instance: String? = nil, heartbeat: Date? = nil,
                running: Running? = nil, waiting: Int = 0, runsToday: Int = 0, runsPerDay: Int? = nil,
                logins: [String: String] = [:], lastError: String? = nil, readProblem: String? = nil) {
        self.name = name
        self.version = version
        self.instance = instance
        self.heartbeat = heartbeat
        self.running = running
        self.waiting = waiting
        self.runsToday = runsToday
        self.runsPerDay = runsPerDay
        self.logins = logins
        self.lastError = lastError
        self.readProblem = readProblem
    }

    /// True while the last sign of life is younger than 15 minutes (`aliveWindow`). Without one – or when the file
    /// couldn't be read – false.
    public func isAlive(now: Date = Date()) -> Bool {
        guard let heartbeat else { return false }
        return now.timeIntervalSince(heartbeat) < Self.aliveWindow
    }

    enum Key: String, CodingKey {
        case fassung, instanz, lebenszeichen, laeuft, wartend, laeufeHeute, laeufeProTag, anmeldungen, letzterFehler
    }

    enum RunningKey: String, CodingKey { case projekt, vorhaben, phase }

    /// Reads a `status.json`; content that is no JSON object gives a status with `readProblem`.
    public init(name: String, data: Data) {
        self.init(name: name)
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any],
              let object = try? JSONDecoder().decode(LenientObject<Key>.self, from: data) else {
            readProblem = "kein gültiges JSON"
            return
        }
        version = object.value(String.self, .fassung)
        instance = object.value(String.self, .instanz)
        heartbeat = DienstTime.parse(object.value(String.self, .lebenszeichen))
        if let run = object.value(LenientObject<RunningKey>.self, .laeuft), let project = run.value(String.self, .projekt),
           let item = run.value(String.self, .vorhaben) {
            running = Running(project: project, item: item, phase: run.value(String.self, .phase) ?? "")
        }
        waiting = max(0, object.value(Int.self, .wartend) ?? 0)
        runsToday = max(0, object.value(Int.self, .laeufeHeute) ?? 0)
        runsPerDay = object.value(Int.self, .laeufeProTag).map { max(0, $0) }
        logins = object.value([String: String].self, .anmeldungen) ?? [:]
        lastError = object.value(String.self, .letzterFehler)
    }

    /// The content of `status.json` as the dienst writes it.
    public func encoded() -> Data {
        var raw: [String: Any] = [
            Key.wartend.rawValue: waiting,
            Key.laeufeHeute.rawValue: runsToday,
            Key.anmeldungen.rawValue: logins,
        ]
        raw[Key.fassung.rawValue] = version
        raw[Key.instanz.rawValue] = instance
        raw[Key.lebenszeichen.rawValue] = heartbeat.map(DienstTime.format)
        raw[Key.laeufeProTag.rawValue] = runsPerDay
        raw[Key.letzterFehler.rawValue] = lastError
        if let running {
            raw[Key.laeuft.rawValue] = [RunningKey.projekt.rawValue: running.project, RunningKey.vorhaben.rawValue: running.item,
                                        RunningKey.phase.rawValue: running.phase]
        }
        return (try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}

// MARK: - <Projektwurzel>/dienst-laeufe/<VorhabenID>.<Dienst>.json

/// A dienst's claim on an item while it runs (written only by that dienst; deleted at the end).
public struct DienstRunRecord: Equatable, Sendable {
    public static let folderName = "dienst-laeufe"

    public enum Phase: String, CaseIterable, Equatable, Sendable {
        case wartet, vorbereiten, bauen, pruefen, dokumentieren, hochladen, ausliefern
    }

    /// The item (first part of the file name).
    public var itemID: String
    /// The dienst (second part of the file name).
    public var dienst: String
    /// `lauf` – e.g. `20261216-201502-V-12`.
    public var run: String?
    /// `phase` as written.
    public var phaseValue: String?
    /// `seit`.
    public var since: Date?
    /// `lebenszeichen`.
    public var heartbeat: Date?
    /// `zweig`.
    public var branch: String?
    /// `bauKI`.
    public var buildDrive: String?
    /// `pruefKI`.
    public var reviewDrive: String?
    /// `bauModell` – the model handed to the building AI (nil: the AI's own default).
    public var buildModel: String?
    /// `pruefModell` – the model handed to the reviewer.
    public var reviewModel: String?
    /// `dokuKI` and `dokuModell` – the documenting AI after a passed review (RF-97) and the model handed to it.
    public var documentDrive: String?
    public var documentModel: String?
    /// `runde` – rework rounds so far.
    public var round: Int
    /// `versuch`.
    public var attempt: Int
    /// Why the file couldn't be read; nil when it could.
    public var readProblem: String?

    public init(itemID: String, dienst: String, run: String? = nil, phase: Phase? = nil, since: Date? = nil,
                heartbeat: Date? = nil, branch: String? = nil, buildDrive: String? = nil, reviewDrive: String? = nil,
                buildModel: String? = nil, reviewModel: String? = nil, round: Int = 0, attempt: Int = 1,
                readProblem: String? = nil) {
        self.itemID = itemID
        self.dienst = dienst
        self.run = run
        self.phaseValue = phase?.rawValue
        self.since = since
        self.heartbeat = heartbeat
        self.branch = branch
        self.buildDrive = buildDrive
        self.reviewDrive = reviewDrive
        self.buildModel = buildModel
        self.reviewModel = reviewModel
        self.round = round
        self.attempt = attempt
        self.readProblem = readProblem
    }

    /// The phase, when this version knows it.
    public var phase: Phase? { phaseValue.flatMap(Phase.init(rawValue:)) }

    /// `<VorhabenID>.<Dienst>.json`; nil when either name isn't safe.
    public static func fileName(itemID: String, dienst: String) -> String? {
        guard PoolPath.isSafeComponent(itemID), !itemID.contains("."), DienstMarker.isValidName(dienst) else { return nil }
        return "\(itemID).\(dienst).json"
    }

    /// The item and the dienst of a file name (`<VorhabenID>.<Dienst>.json` – the item's id has no dot); nil for
    /// anything else.
    static func parseFileName(_ fileName: String) -> (itemID: String, dienst: String)? {
        guard fileName.hasSuffix(".json"), let dot = fileName.firstIndex(of: ".") else { return nil }
        let itemID = String(fileName[..<dot])
        let dienst = String(fileName[fileName.index(after: dot)...].dropLast(".json".count))
        guard !itemID.isEmpty, PoolPath.isSafeComponent(itemID), DienstMarker.isValidName(dienst) else { return nil }
        return (itemID, dienst)
    }

    enum Key: String, CodingKey {
        case lauf, phase, seit, lebenszeichen, zweig, bauKI, pruefKI, bauModell, pruefModell, dokuKI, dokuModell, runde, versuch
    }

    /// Reads a run file; content that is no JSON object gives a record with `readProblem`.
    public init(itemID: String, dienst: String, data: Data) {
        self.init(itemID: itemID, dienst: dienst)
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any],
              let object = try? JSONDecoder().decode(LenientObject<Key>.self, from: data) else {
            readProblem = "kein gültiges JSON"
            return
        }
        run = object.value(String.self, .lauf)
        phaseValue = object.value(String.self, .phase)
        since = DienstTime.parse(object.value(String.self, .seit))
        heartbeat = DienstTime.parse(object.value(String.self, .lebenszeichen))
        branch = object.value(String.self, .zweig)
        buildDrive = object.value(String.self, .bauKI)
        reviewDrive = object.value(String.self, .pruefKI)
        buildModel = object.value(String.self, .bauModell)
        reviewModel = object.value(String.self, .pruefModell)
        documentDrive = object.value(String.self, .dokuKI)
        documentModel = object.value(String.self, .dokuModell)
        round = max(0, object.value(Int.self, .runde) ?? 0)
        attempt = max(1, object.value(Int.self, .versuch) ?? 1)
    }

    /// The content of the run file as the dienst writes it.
    public func encoded() -> Data {
        var raw: [String: Any] = [Key.runde.rawValue: round, Key.versuch.rawValue: attempt]
        raw[Key.lauf.rawValue] = run
        raw[Key.phase.rawValue] = phaseValue
        raw[Key.seit.rawValue] = since.map(DienstTime.format)
        raw[Key.lebenszeichen.rawValue] = heartbeat.map(DienstTime.format)
        raw[Key.zweig.rawValue] = branch
        raw[Key.bauKI.rawValue] = buildDrive
        raw[Key.pruefKI.rawValue] = reviewDrive
        raw[Key.bauModell.rawValue] = buildModel
        raw[Key.pruefModell.rawValue] = reviewModel
        raw[Key.dokuKI.rawValue] = documentDrive
        raw[Key.dokuModell.rawValue] = documentModel
        return (try? JSONSerialization.data(withJSONObject: raw, options: [.prettyPrinted, .sortedKeys])) ?? Data("{}".utf8)
    }
}

// MARK: - Reading and writing through the pool

public extension TaskPool {
    /// The permission file of `project` – in the pool, or in the copy of a shared backlog (`projectRoot`).
    func dienstPermissionURL(project: String) throws -> URL {
        try Self.checkName(project)
        return try projectRoot(project).appendingPathComponent(DienstPermission.fileName)
    }

    /// The permission of `project`; empty when there is no file. Throws when it can't be read (only online, no answer
    /// in time, no JSON) – never „nothing allowed“ in its place.
    func dienstPermission(project: String) throws -> DienstPermission {
        try Self.checkName(project)
        let place = place(project)
        if let problem = place.readProblem { throw problem }
        return try readDienstPermission(at: place.root.appendingPathComponent(DienstPermission.fileName), root: place.fileRoot)
    }

    private func readDienstPermission(at url: URL, root: URL) throws -> DienstPermission {
        let data: Data?
        do {
            data = try PoolFile.readIfPresent(url, root: root)
        } catch let error as PoolError {
            throw error
        } catch {
            throw PoolError.unreadable(DienstPermission.fileName, error.localizedDescription)
        }
        guard let data else { return DienstPermission() }
        return try DienstPermission(data: data)
    }

    /// Read-modify-write of `project`'s permission: read fresh right before writing (under the lock of a shared
    /// backlog), apply `change`, write only when something changed. A file that can't be read is never written over.
    @discardableResult
    func updateDienstPermission(project: String, _ change: (inout DienstPermission) throws -> Void) throws -> DienstPermission {
        try refuseIfMoved(writing: DienstPermission.fileName)
        try Self.checkName(project)
        return try writing([project]) {
            let place = place(project)
            let url = place.root.appendingPathComponent(DienstPermission.fileName)
            var permission = try readDienstPermission(at: url, root: place.fileRoot)
            try change(&permission)
            guard permission.hasChanges else { return permission }
            try PoolFile.makeFolder(place.root, root: place.fileRoot)
            try PoolFile.write(permission.encoded(), to: url, root: place.fileRoot)
            return try readDienstPermission(at: url, root: place.fileRoot)
        }
    }

    /// The signs of life of every dienst in this pool (`<Pool>/dienst/<Dienst>/status.json`), sorted by name. A folder
    /// without `status.json` is left out; one whose file can't be read is there with `readProblem`. Throws only when
    /// the folder `dienst` itself can't be looked at.
    func dienstStatuses() throws -> [DienstStatus] {
        let dir = rootURL.appendingPathComponent(DienstStatus.folderName)
        guard case .found(_, directory: true) = try PoolFile.statOutcome(dir) else { return [] }
        var out: [DienstStatus] = []
        for entry in try PoolFile.list(dir, root: rootURL) {
            let name = entry.lastPathComponent
            guard DienstMarker.isValidName(name),
                  case .found(_, directory: true) = (try? PoolFile.statOutcome(entry)) ?? .missing else { continue }
            let url = entry.appendingPathComponent(DienstStatus.fileName)
            do {
                guard let data = try PoolFile.readIfPresent(url, root: rootURL) else { continue }
                out.append(DienstStatus(name: name, data: data))
            } catch {
                out.append(DienstStatus(name: name, readProblem: error.localizedDescription))
            }
        }
        return out.sorted { $0.name < $1.name }
    }

    /// Writes the sign of life of one dienst (`<Pool>/dienst/<Name>/status.json`) – only the dienst of that name calls
    /// this. Throws for a name that isn't clean and when the pool can't be written (moved, only online, no answer).
    func writeDienstStatus(_ status: DienstStatus) throws {
        guard DienstMarker.isValidName(status.name) else {
            throw PoolError.unreadable(DienstStatus.fileName, "kein gültiger Name für einen Dienst")
        }
        try refuseIfMoved(writing: DienstStatus.fileName)
        let dir = rootURL.appendingPathComponent(DienstStatus.folderName).appendingPathComponent(status.name)
        try PoolFile.makeFolder(dir, root: rootURL)
        try PoolFile.write(status.encoded(), to: dir.appendingPathComponent(DienstStatus.fileName), root: rootURL)
    }

    /// Writes the run file of `record` into `project` (`<Projektwurzel>/dienst-laeufe/<VorhabenID>.<Dienst>.json`) –
    /// only the dienst named in it calls this; under the lock of a shared backlog. Throws for names that aren't safe
    /// and when the place can't be written.
    func writeDienstRun(_ record: DienstRunRecord, project: String) throws {
        guard let name = DienstRunRecord.fileName(itemID: record.itemID, dienst: record.dienst) else {
            throw PoolError.unreadable(DienstRunRecord.folderName, "kein gültiger Name für eine Lauf-Datei")
        }
        try refuseIfMoved(writing: name)
        try Self.checkName(project)
        try writing([project]) {
            let place = place(project)
            if let problem = place.writeProblem ?? place.readProblem { throw problem }
            let dir = place.root.appendingPathComponent(DienstRunRecord.folderName)
            try PoolFile.makeFolder(dir, root: place.fileRoot)
            try PoolFile.write(record.encoded(), to: dir.appendingPathComponent(name), root: place.fileRoot)
        }
    }

    /// Deletes the run file of `itemID` and `dienst` in `project`; true when there was one.
    @discardableResult
    func removeDienstRun(itemID: String, dienst: String, project: String) throws -> Bool {
        guard let name = DienstRunRecord.fileName(itemID: itemID, dienst: dienst) else { return false }
        try refuseIfMoved(writing: name)
        try Self.checkName(project)
        return try writing([project]) {
            let place = place(project)
            if let problem = place.writeProblem ?? place.readProblem { throw problem }
            let url = place.root.appendingPathComponent(DienstRunRecord.folderName).appendingPathComponent(name)
            return try PoolFile.remove(url, root: place.fileRoot)
        }
    }

    /// The run files of `project` (`<Projektwurzel>/dienst-laeufe/`), sorted by item and dienst. Files with other names
    /// are left out; one that can't be read is there with `readProblem`. Throws when the project's place or the folder
    /// can't be looked at.
    func dienstRuns(project: String) throws -> [DienstRunRecord] {
        try Self.checkName(project)
        let place = place(project)
        if let problem = place.readProblem { throw problem }
        let dir = place.root.appendingPathComponent(DienstRunRecord.folderName)
        guard case .found(_, directory: true) = try PoolFile.statOutcome(dir) else { return [] }
        var out: [DienstRunRecord] = []
        for entry in try PoolFile.list(dir, root: place.fileRoot) {
            guard let names = DienstRunRecord.parseFileName(entry.lastPathComponent) else { continue }
            do {
                guard let data = try PoolFile.readIfPresent(entry, root: place.fileRoot) else { continue }
                out.append(DienstRunRecord(itemID: names.itemID, dienst: names.dienst, data: data))
            } catch {
                out.append(DienstRunRecord(itemID: names.itemID, dienst: names.dienst, readProblem: error.localizedDescription))
            }
        }
        return out.sorted { ($0.itemID, $0.dienst) < ($1.itemID, $1.dienst) }
    }
}
