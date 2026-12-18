import Foundation
import RelayboxCore

// Stopping a run and taking up runs a former process left behind (RF-59).

extension DienstRun {
    // MARK: Stopping

    /// Why the running build is being stopped; nil while nobody asked.
    public var stopReason: StopReason? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return stopValue
    }

    /// Stops the running build: the AI ends with its whole process group (`Shell.cancel(group:)`) and the run keeps its
    /// intermediate state. `.terminating` wins over `.requested` (the dienst ends – the run waits for the next start).
    /// A deploy that has begun (RF-60) is ended only when the dienst itself ends – never by a stop asked for at the item.
    public func requestStop(_ reason: StopReason) {
        stateLock.lock()
        if stopValue != .terminating { stopValue = reason }
        stateLock.unlock()
        Shell.cancel(group: Self.cancelGroup)
        if reason == .terminating { Shell.cancel(group: Self.deployCancelGroup) }
    }

    /// A new run begins: an earlier stop no longer counts (unless the dienst is being ended), the AI may start again.
    func beginRun(_ claim: DienstQueue.Claim) {
        stateLock.lock()
        let terminating = stopValue == .terminating
        if !terminating { stopValue = nil }
        lastKept = nil
        lastSignOfLife = nil
        currentRecord = (claim.project, claim.record)
        stateLock.unlock()
        if !terminating {
            Shell.resetCancel(group: Self.cancelGroup)
            Shell.resetCancel(group: Self.deployCancelGroup)
        }
    }

    /// True when a `[dienst:stopp:<Dienst>]` note of this dienst came after its newest `[dienst:start:<Dienst>]` note.
    static func stopAsked(_ item: WorkItem, dienst: String) -> Bool {
        guard let start = item.notes.lastIndex(where: { note in
            if case .dienst(.start, dienst) = note.kind { return true } else { return false }
        }) else { return false }
        return item.notes[item.notes.index(after: start)...].contains { note in
            if case .dienst(.stopp, dienst) = note.kind { return true } else { return false }
        }
    }

    /// One look of the watcher: has someone asked to stop? (For a shared backlog the copy is carried first.) Otherwise,
    /// when `signOfLifeInterval` has passed since the daemon was last told, the sign of life: the daemon's status, and –
    /// in a private pool – `lebenszeichen` of the run file (a shared backlog gets the run file only at a change of phase,
    /// so its branch doesn't get a commit every few minutes).
    func watch(_ claim: DienstQueue.Claim) {
        guard stopReason == nil else { return }
        let shared = isShared(claim.project)
        if shared { carry(claim.project) }
        if let item = pool.loadItem(id: claim.item.id, project: claim.project), Self.stopAsked(item, dienst: name) {
            requestStop(.requested)
            return
        }
        stateLock.lock()
        let current = currentRecord
        let due = lastSignOfLife.map { clock().timeIntervalSince($0) >= Self.signOfLifeInterval } ?? true
        stateLock.unlock()
        guard due, let current, current.record.itemID == claim.item.id else { return }
        if shared {
            let record = current.record
            stateLock.lock()
            lastSignOfLife = clock()
            stateLock.unlock()
            phaseChanged(DienstStatus.Running(project: current.project, item: record.itemID, phase: record.phaseValue ?? ""))
            return
        }
        // read again under the writer's lock: the run may have moved on (or ended) meanwhile
        recordLock.lock()
        stateLock.lock()
        let fresh = currentRecord
        stateLock.unlock()
        recordLock.unlock()
        guard var record = fresh?.record, let project = fresh?.project, record.itemID == claim.item.id else { return }
        record.heartbeat = clock()
        writeRecord(record, project: project, signOfLife: true)
    }

    // MARK: Runs a former process left behind

    /// The run files of this dienst in `projects` – while no run goes on in this process, every one of them is left over
    /// from a former one (a crash, SIGTERM). Files that can't be read, or that name a phase of a newer version, stay alone.
    public func staleRuns(projects: [String]) -> [(project: String, record: DienstRunRecord)] {
        var out: [(String, DienstRunRecord)] = []
        for project in projects where PoolPath.isSafeComponent(project) {
            for record in (try? pool.dienstRuns(project: project)) ?? []
            where record.dienst == name && record.readProblem == nil && record.phase != nil {
                out.append((project, record))
            }
        }
        return out
    }

    /// Takes up a run a former process left behind; nil when nothing was to be built (the file was only tidied away).
    /// `wartet` (ended by SIGTERM, or claimed just before a crash) and `vorbereiten`/`bauen`/`pruefen` (a crash – the
    /// intermediate state is kept first, one attempt more) begin once more from the start; `dokumentieren` documents once
    /// more from the reviewed state and uploads; after the second interruption
    /// `[dienst:fehler:<Dienst>] Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.` and no repeat
    /// without a new release. `hochladen` is repeated; `ausliefern` never (`[dienst:ausliefern-fehler:…]`).
    public func resume(project: String, record: DienstRunRecord) -> Outcome? {
        guard let item = pool.loadItem(id: record.itemID, project: project) else {
            _ = try? pool.removeDienstRun(itemID: record.itemID, dienst: name, project: project)
            return nil
        }
        let journal = record.run.flatMap { DienstRunJournal.folder(data: data, project: project, run: $0) }
            .flatMap(DienstRunJournal.load(folder:))
        if let ended = journal?.entry.ergebnis, ["fertig", "fehler", "abgebrochen"].contains(ended) {
            // the run had ended; only its run file was left (caught up by `catchUp`, or removed here)
            if journal?.entry.notizen.contains(where: { !$0.geschrieben }) != true,
               (try? pool.removeDienstRun(itemID: record.itemID, dienst: name, project: project)) != nil {
                journal?.update { $0.laufDateiOffen = nil }
            }
            return nil
        }
        var next = record
        if Self.stopAsked(item, dienst: name), record.phase != .hochladen, record.phase != .ausliefern {
            // a stop was asked for while nobody built: the run ends as stopped
            let claim = DienstQueue.Claim(project: project, item: item,
                                          drive: record.buildDrive.flatMap(DriveKind.fromCLI) ?? .claude, record: record)
            beginRun(claim)
            if let folder = workFolder(project: project), let branch = record.branch,
               FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) {
                secureIntermediate(in: folder, branch: branch, journal: journal)
            }
            return fail("Bauen abgebrochen.", claim: claim, journal: journal, cancelled: true)
        }
        let building = DienstState.of(item).phase == .baut(name)
        switch record.phase {
        case .wartet?:
            guard building, let start = Self.startNote(item, dienst: name),
                  start.date.timeIntervalSince(record.since ?? .distantPast) > -1 else {
                // claimed, but the start never reached the item: the queue decides anew
                _ = try? pool.removeDienstRun(itemID: record.itemID, dienst: name, project: project)
                return nil
            }
        case .vorbereiten?, .bauen?, .pruefen?:
            if let folder = workFolder(project: project), FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) {
                let current = git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder).stdout
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let branch = record.branch ?? (current.isEmpty ? "relaybox/dienst/\(Self.branchTag(item.tag))" : current)
                secureIntermediate(in: folder, branch: branch, journal: journal)
            }
            guard building else {
                // the item moved on meanwhile (released back, ended by hand): nothing to build again
                _ = try? pool.removeDienstRun(itemID: record.itemID, dienst: name, project: project)
                return nil
            }
            next.attempt += 1
        case .hochladen?:
            // past the documenting step: its commit (or why it is missing) counts as it did before the interruption
            if let built = rebuilt(project: project, item: item, record: record, journal: journal, afterDocumenting: true) {
                let claim = DienstQueue.Claim(project: project, item: item, drive: built.drive,
                                              model: record.buildModel.flatMap(ModelName.init), record: record)
                beginRun(claim)
                return upload(built, claim: claim)
            }
            next.attempt += 1
        case .dokumentieren?:
            // reviewed and committed: the documentation once more from the reviewed state, then the upload
            if let built = rebuilt(project: project, item: item, record: record, journal: journal) {
                let claim = DienstQueue.Claim(project: project, item: item, drive: built.drive,
                                              model: record.buildModel.flatMap(ModelName.init), record: record)
                beginRun(claim)
                resetWorkingCopy(URL(fileURLWithPath: built.folder), branch: built.branch, to: built.head)
                return documentAndUpload(built, claim: claim)
            }
            next.attempt += 1
        case .ausliefern?:
            return deployInterrupted(project: project, item: item, record: record, journal: journal)
        case nil:
            // a phase of a newer version: left alone
            return nil
        }

        guard let drive = record.buildDrive.flatMap(DriveKind.fromCLI) ?? journal.flatMap({ DriveKind.fromCLI($0.entry.bauKI) }) else {
            let claim = DienstQueue.Claim(project: project, item: item, drive: .claude, record: next)
            return fail("Der Bau wurde unterbrochen; welche KI gebaut hat, ist nicht mehr bekannt.", claim: claim, journal: journal)
        }
        let model = record.buildModel.flatMap(ModelName.init)
        next.phaseValue = DienstRunRecord.Phase.wartet.rawValue
        next.heartbeat = clock()
        let claim = DienstQueue.Claim(project: project, item: item, drive: drive, model: model, record: next)
        guard next.attempt <= Self.maxAttempts else {
            return fail("Der Bau wurde zweimal unterbrochen. Der Zwischenstand ist gesichert.", claim: claim, journal: journal)
        }
        writeRecord(next, project: project)
        return run(claim)
    }

    /// The newest `[dienst:start:<Dienst>]` note.
    static func startNote(_ item: WorkItem, dienst: String) -> ItemNote? {
        item.notes.last { if case .dienst(.start, dienst) = $0.kind { return true } else { return false } }
    }

    /// The build of a run that stood in `hochladen` or `dokumentieren`, from its journal and run file – nil when
    /// something is missing. `afterDocumenting` (`hochladen`): the head is the documentation commit when there is one,
    /// and a documentation that failed is missing again in the proposal; otherwise the head is the reviewed commit.
    func rebuilt(project: String, item: WorkItem, record: DienstRunRecord, journal: DienstRunJournal?,
                 afterDocumenting: Bool = false) -> Built? {
        guard let journal, let folder = workFolder(project: project),
              let drive = record.buildDrive.flatMap(DriveKind.fromCLI) ?? DriveKind.fromCLI(journal.entry.bauKI),
              let base = journal.entry.basis, let baseCommit = journal.entry.basisCommit,
              let branch = record.branch ?? journal.entry.zweig, let reviewed = journal.entry.commit,
              let remote = pool.loadProjects().first(where: { $0.name == project })?.remote else { return nil }
        let review: Review
        let reviewer = (record.reviewDrive ?? journal.entry.pruefKI).flatMap(DriveKind.fromCLI)
        switch (journal.entry.pruefung, reviewer) {
        case ("bestanden"?, let reviewer?): review = .passed(reviewer: reviewer, summary: journal.entry.pruefSatz ?? "")
        case ("zurückgegeben"?, let reviewer?): review = .rejected(reviewer: reviewer, summary: journal.entry.pruefSatz ?? "")
        default: review = .unreviewed(journal.entry.fehler ?? "")
        }
        var built = Built(project: project, item: item, drive: drive, remote: remote, folder: folder.path, base: base,
                          baseCommit: baseCommit, branch: branch,
                          head: afterDocumenting ? (journal.entry.dokuCommit ?? reviewed) : reviewed,
                          answer: BuildPrompt.Result(folder: journal.entry.ordner, done: journal.entry.fertig, open: journal.entry.offen),
                          record: record, journal: journal.folder, review: review, rounds: journal.entry.runde ?? 0)
        if afterDocumenting { built.docMissing = journal.entry.dokuFehler }
        return built
    }

    /// A run that stood in `ausliefern`: never repeated. The closing note (the branch is on the server), then
    /// `[dienst:ausliefern-fehler:<Dienst>] Das Ausliefern wurde unterbrochen und nicht wiederholt.`; the run file goes.
    func deployInterrupted(project: String, item: WorkItem, record: DienstRunRecord, journal: DienstRunJournal?) -> Outcome {
        let claim = DienstQueue.Claim(project: project, item: item,
                                      drive: record.buildDrive.flatMap(DriveKind.fromCLI) ?? .claude, record: record)
        let sentence = "Das Ausliefern wurde unterbrochen und nicht wiederholt."
        if let branch = journal?.entry.hochgeladen ?? record.branch, !DienstState.isFinished(item, dienst: name) {
            note(DienstMarker.finished(dienst: name, branch: branch, proposal: journal?.entry.vorschlag), claim: claim, journal: journal)
        }
        note(DienstMarker.deliveryFailed(dienst: name, reason: sentence), claim: claim, journal: journal)
        journal?.finishStep(sentence, at: clock())
        journal?.update { entry in
            entry.ergebnis = "fertig"
            entry.fehler = sentence
        }
        removeRunFile(claim: claim, journal: journal)
        return .failed(sentence)
    }
}

extension DienstState {
    /// True when the item's newest dienst state is „fertig“ by `dienst`.
    static func isFinished(_ item: WorkItem, dienst: String) -> Bool {
        if case .fertig(dienst, _) = DienstState.of(item).phase { return true }
        return false
    }
}

/// Calls `tick` every `interval` seconds on a queue of its own until `stop` – which waits for a tick that is just
/// running, so nothing of the run is touched after it ended.
final class RunWatcher: @unchecked Sendable {
    private let queue = DispatchQueue(label: "rb-dienst-wache")
    private let timer: DispatchSourceTimer

    init(interval: TimeInterval, tick: @escaping @Sendable () -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler(handler: tick)
        timer.resume()
    }

    func stop() {
        timer.cancel()
        queue.sync {}
    }
}
