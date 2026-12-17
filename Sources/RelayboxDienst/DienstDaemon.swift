import Foundation
import RelayboxCore

/// The running dienst (`rb-dienst start`): holds the lock `DATEN/dienst.lock`, checks that no other dienst runs under
/// its name, and writes its sign of life into the pool (`<Pool>/dienst/<Name>/status.json`) at the start, on every
/// change of state and otherwise every 5 minutes. Every 30 seconds it catches up what earlier runs owe the pool, tidies
/// its logs and – one run at a time – builds the next released item (`DienstQueue`, `DienstRun`). It runs in the
/// foreground until it is ended.
public final class DienstDaemon: @unchecked Sendable {
    public static let lockFileName = "dienst.lock"
    public static let instanceFileName = "instanz"
    /// How often the sign of life is written when nothing else happens.
    public static let heartbeatInterval: TimeInterval = 5 * 60
    /// How often the sign-ins of the CLIs are asked again.
    public static let loginInterval: TimeInterval = 60 * 60
    /// How often the dienst looks for released items (and catches up owed notes) while it isn't building.
    public static let pollInterval: TimeInterval = 30

    public let name: String
    public let instance: String
    public let pool: TaskPool
    public let configURL: URL
    public let config: DienstConfig
    public let data: URL
    let programs: DienstPrograms
    private let lock: FileLock
    private var logins: [String: String] = [:]
    private var loginsAsked: Date?
    /// The last error that kept the sign of life from being written (said once in the log, not on every round).
    private(set) var lastWriteProblem: String?
    /// The daily limit, read anew when `dienst.conf` changed.
    public let limit: DienstRunLimit
    /// Runs begun today.
    public let journal: DienstJournal
    /// The environment of the dienst (the AI gets it without `RELAYBOX_DIENST_*`).
    let environment: [String: String]
    private let stateLock = NSLock()
    /// What is being built right now (for the sign of life).
    private var running: DienstStatus.Running?
    /// The last run's error sentence, for the sign of life.
    private var lastError: String?

    /// Why the dienst can't start – each with the sentence for the terminal.
    public enum StartProblem: Error, Equatable {
        case noName
        case noPool
        case noData
        case dataFolder(String)
        case poolMissing(String)
        case runningHere(String)
        case nameTaken(String)

        public var message: String {
            switch self {
            case .noName: "Der Relaybox-Dienst braucht einen Namen. Einrichten: rb-dienst einrichten"
            case .noPool: "Es ist kein Pool-Ordner eingetragen (POOL). Einrichten: rb-dienst einrichten"
            case .noData: "Für Arbeitskopien und Protokolle ist kein Ordner eingetragen (DATEN). Einrichten: rb-dienst einrichten"
            case .dataFolder(let why): "Der Daten-Ordner lässt sich nicht benutzen: \(why)"
            case .poolMissing(let path): "Pool-Ordner nicht gefunden: \(path)"
            case .runningHere(let path): "Auf diesem Server läuft der Dienst schon (Sperre \(path))."
            case .nameTaken(let name):
                "Unter dem Namen „\(name)“ läuft schon ein Relaybox-Dienst. Bitte einen anderen Namen wählen."
            }
        }
    }

    private init(name: String, instance: String, pool: TaskPool, configURL: URL, config: DienstConfig, data: URL,
                 programs: DienstPrograms, lock: FileLock, environment: [String: String]) {
        self.name = name
        self.instance = instance
        self.pool = pool
        self.configURL = configURL
        self.config = config
        self.data = data
        self.programs = programs
        self.lock = lock
        self.limit = DienstRunLimit(configURL: configURL, initial: config)
        self.journal = DienstJournal(data: data)
        self.environment = environment
    }

    /// Checks everything a start needs and takes the lock: a name, a pool that is there, the data folder; no other
    /// process here holds `DATEN/dienst.lock`; no other dienst under this name gave a sign of life in the last
    /// 15 minutes (`DienstStatus.isAlive`, another `instanz`).
    public static func prepare(configURL: URL, config: DienstConfig, programs: DienstPrograms, stateDir: URL,
                               now: Date, environment: [String: String] = ProcessInfo.processInfo.environment)
        -> Result<DienstDaemon, StartProblem> {
        guard let name = config.name else { return .failure(.noName) }
        guard let poolPath = config.pool else { return .failure(.noPool) }
        guard let dataPath = config.dataDir else { return .failure(.noData) }
        guard PathRules.isAbsolute(dataPath) else { return .failure(.dataFolder("DATEN muss ein absoluter Pfad sein.")) }
        let data = URL(fileURLWithPath: dataPath)
        do { try PrivateFiles.makeFolder(data) } catch { return .failure(.dataFolder(error.localizedDescription)) }
        let root = URL(fileURLWithPath: poolPath)
        guard (try? PoolFile.folderExists(root)) ?? true else { return .failure(.poolMissing(poolPath)) }
        let lockURL = data.appendingPathComponent(lockFileName)
        let held: FileLock
        do {
            guard let lock = try FileLock.tryAcquire(lockURL) else { return .failure(.runningHere(lockURL.path)) }
            held = lock
        } catch {
            return .failure(.dataFolder(error.localizedDescription))
        }
        let instance: String
        do { instance = try instanceID(data: data) } catch { return .failure(.dataFolder(error.localizedDescription)) }
        let pool = TaskPool(poolPath: poolPath, machineName: name, stateDir: stateDir)
        if let other = (try? pool.dienstStatuses())?.first(where: { $0.name == name }), other.isAlive(now: now),
           other.instance != nil, other.instance != instance {
            return .failure(.nameTaken(name))
        }
        return .success(DienstDaemon(name: name, instance: instance, pool: pool, configURL: configURL, config: config,
                                     data: data, programs: programs, lock: held, environment: environment))
    }

    /// The identity of this installation (`DATEN/instanz`) – made once, kept across restarts, so a dienst that is
    /// started again within 15 minutes doesn't take itself for another one.
    static func instanceID(data: URL) throws -> String {
        let url = data.appendingPathComponent(instanceFileName)
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !id.isEmpty { return id }
        }
        let id = UUID().uuidString.lowercased()
        try PrivateFiles.create(url, with: Data((id + "\n").utf8))
        return id
    }

    /// The sign of life as it is now.
    func status(now: Date) -> DienstStatus {
        stateLock.lock()
        let running = self.running
        let lastError = self.lastError
        let logins = self.logins
        stateLock.unlock()
        return DienstStatus(name: name, version: RelayboxVersion.current, instance: instance, heartbeat: now, running: running,
                            waiting: DienstQueue.released(pool: pool, name: name, projects: config.projects).count,
                            runsToday: journal.runsToday(now: now), runsPerDay: limit.current().limit, logins: logins,
                            lastError: lastError)
    }

    /// The queue of this dienst (claims items; the run is `runner`).
    public func queue(clock: @escaping () -> Date, sleep: @escaping (TimeInterval) -> Void) -> DienstQueue {
        DienstQueue(name: name, projects: config.projects, pool: pool, journal: journal, limit: limit,
                    settleSeconds: config.settleSeconds, clock: clock, sleep: sleep, config: config)
    }

    /// The build of a claimed item: build, review, upload, close. Every change of phase writes the sign of life.
    public func runner(clock: @escaping () -> Date) -> DienstRun {
        DienstRun(name: name, config: config, pool: pool, data: data, programs: programs, clock: clock,
                  environment: environment, accessCode: DienstAccessCode.read(DienstConfig.accessCodeURL(next: configURL)),
                  phaseChanged: { [weak self] running in
                      guard let self else { return }
                      self.stateLock.lock()
                      self.running = running
                      self.stateLock.unlock()
                      self.heartbeat(now: clock())
                  })
    }

    /// Asks the CLIs whether they are signed in, at most once an hour.
    func refreshLogins(now: Date) {
        if let asked = loginsAsked, now.timeIntervalSince(asked) < Self.loginInterval { return }
        loginsAsked = now
        var found: [String: String] = [:]
        for program in DienstLoginProgram.allCases {
            if let value = program.state(programs: programs).statusValue { found[program.rawValue] = value }
        }
        stateLock.lock()
        logins = found
        stateLock.unlock()
    }

    /// Writes the sign of life; returns the sentence when that failed (only the first of a row is returned).
    @discardableResult
    public func heartbeat(now: Date) -> String? {
        let status = status(now: now)
        stateLock.lock()
        defer { stateLock.unlock() }
        do {
            try pool.writeDienstStatus(status)
            lastWriteProblem = nil
            return nil
        } catch {
            let problem = "Das Lebenszeichen ließ sich nicht in den Pool schreiben: \(error.localizedDescription)"
            defer { lastWriteProblem = problem }
            return problem == lastWriteProblem ? nil : problem
        }
    }

    /// Runs until `shouldStop` says so (asked after each round): the sign of life at once and then every 5 minutes;
    /// at once and then every 30 seconds one round of work (`work`) – a build runs within it to its end. `sleep` waits
    /// in steps of at most a second, so a stop is seen soon. `log` gets the lines for the terminal.
    public func run(now: @escaping () -> Date, sleep: @escaping (TimeInterval) -> Void, shouldStop: () -> Bool,
                    log: (String) -> Void) {
        let queue = self.queue(clock: now, sleep: sleep)
        let runner = self.runner(clock: now)
        var last: Date?
        var polled: Date?
        while true {
            let moment = now()
            if last.map({ moment.timeIntervalSince($0) >= Self.heartbeatInterval }) ?? true {
                refreshLogins(now: moment)
                if let problem = heartbeat(now: moment) { log(problem) }
                last = moment
            }
            if polled.map({ moment.timeIntervalSince($0) >= Self.pollInterval }) ?? true {
                polled = moment
                if work(queue: queue, runner: runner, now: now, log: log) {
                    last = now()
                }
            }
            if shouldStop() { break }
            sleep(1)
        }
    }

    /// One round of work: catch up what earlier runs owe the pool, tidy the logs, then build the next released item
    /// (if any) to its end. True when a run took place (the sign of life was written along the way).
    @discardableResult
    func work(queue: DienstQueue, runner: DienstRun, now: () -> Date, log: (String) -> Void) -> Bool {
        runner.catchUp()
        DienstRunJournal.cleanUp(data: data, now: now())
        guard let claim = queue.next(now: now()) else { return false }
        log("\(claim.item.tag) (\(claim.project)): Bau beginnt mit \(claim.drive.label).")
        let outcome = runner.run(claim)
        stateLock.lock()
        running = nil
        switch outcome {
        case .built: lastError = nil
        case .failed(let sentence): lastError = sentence
        }
        stateLock.unlock()
        switch outcome {
        case .built(let built):
            log("\(claim.item.tag) (\(claim.project)): Zweig \(built.branch) hochgeladen" + (built.proposal.map { ", Vorschlag \($0)" } ?? "") + ".")
        case .failed(let sentence):
            log("\(claim.item.tag) (\(claim.project)): \(sentence)")
        }
        heartbeat(now: now())
        return true
    }

    /// Lets go of the lock.
    public func stop() { lock.release() }
}
