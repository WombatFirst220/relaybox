import Foundation
import RelayboxCore

/// One build of the dienst for a claimed item (RF-58a–c): prepare the working copy, let the AI build without questions,
/// check the result itself, commit it locally on the branch `relaybox/dienst/<V-Nr>`, let an AI of another vendor
/// review it and – when the review gives it back – let the building AI rework it (`NACHBESSERN` rounds); then upload the
/// branch, open a proposal to take it over (GitHub, only after a passed review) and close the run with
/// `[dienst:fertig:<Dienst>] …`. The dienst never takes anything over itself – „Fertig“ sets a person.
///
/// Every program goes through exchangeable runners – git, gh and the status calls of the CLIs through `DienstPrograms`,
/// the build itself through `aiRun` (`Shell.runLogged`, log `bauen.log`) – so tests use stubs and local bare
/// repositories and never reach a real AI CLI. What happened is written into the run's journal
/// (`DATEN/protokolle/<Projekt>/<Lauf>/lauf.json`); the item gets `[dienst:fehler:<Dienst>] …` when the run can't go on
/// (then the run file in the pool is removed – the run has ended). Every note goes through `LogRedaction` first. A note
/// or the removal of the run file that can't be written into the pool (moved away, not readable) stays owed in the
/// journal and is caught up at the next round (`catchUp`).
///
/// Preparing: one fixed working copy per project (`DATEN/arbeit/<Projekt>`, cloned once), the dienst's identity for
/// commits set locally in it (`GIT_NAME`/`GIT_EMAIL`), `git fetch`, the base is the default branch of `origin`, a new
/// branch `relaybox/dienst/<V-Nr>` (`…-2` when that name is taken locally or on the server). A working copy that isn't
/// clean is rescued first – committed with everything (untracked files too) and uploaded to the dienst's own park ref
/// (`refs/relaybox/<Dienst>/<Zweig>`, never with `--force`); when the server refuses that or can't be reached, the
/// commit stays as the local branch `relaybox/dienst/rettung-<JJJJMMTT-HHMMSS>` and the item is told. Only when not
/// even the local commit works is nothing reset (the run ends). Local rescue branches older than 30 days are removed.
///
/// Building: the AI must be installed, signed in, allowed to build unattended (Copilot never) and its call tried in a
/// real run (`AIRunner.isBuildVerified`) – or `UNBELEGTE_KI="ja"`. The prompt is `BuildPrompt.text(…, unattended: true)`
/// in `AIMode.build` (claude without settings from the repository, with `KOSTEN_MAX_USD`), the AI gets the cleaned
/// environment (no `RELAYBOX_DIENST_*`). Afterwards the dienst checks for itself and never trusts the exit code alone:
/// the folder named in `ORDNER:` must be the working copy, and there must be commits after the base or changed files
/// (those are committed as `<V-Nr>: <Titel>`).
///
/// Reviewing (RF-58b): `ReviewRun` in the working copy (log `pruefen.log`), the reviewer through
/// `ReviewRun.chooseReviewer` among the AIs that are installed and signed in here – wished for is `dienst.json › pruefen`,
/// else the reviewer that applies to the project in the dienst's pool (`TaskPool.drives(project:)`); one of the same
/// vendor as a builder is never taken (another allowed one is). Passed → `[pruefung:ok:…]`, the item stays in „Bauen“.
/// Given back → `[pruefung:zurueck:…]`, then up to `NACHBESSERN` rounds: the building AI gets the reason
/// (`BuildPrompt.text(…, reviewFeedback:)`), its new commit brings a new `[entwickelt-mit:…]` note, and the review runs
/// again; after the last round the run goes on with the verdict „zurückgegeben“. No allowed reviewer ready, or the
/// review gave no verdict → `[ungeprueft] …` and `[dienst:fehler:<Dienst>] …`; the run goes on „ungeprüft“ (no proposal,
/// no deploy).
///
/// Uploading (RF-58c): `git push origin <Zweig>` – never `--force`, and only a branch below `relaybox/dienst/` (checked
/// right before the push; never the default branch, never a rescue branch). A proposal to take it over only when
/// `dienst.json › ziel` is `vorschlag`, the project's address is a GitHub repository, `gh` is installed and signed in
/// here and the review passed (`GitHubCLI.createPullRequest`, title `<V-Nr>: <Titel>`, body: description, criteria,
/// the review's summary); otherwise only the branch (enough for TFS/Azure DevOps Server). Closing: `[dienst:fertig:…]`,
/// the run file goes, the working copy goes back to the base.
///
/// Documenting (RF-97, `DienstDocument.swift`): after a passed review, unless `dienst.json › doku` is off, the documenting
/// AI (`dienst.json › dokumentieren` → the project's in the pool → the builder) reads only (`DocRun.run`, log
/// `dokumentieren.log`, `ZEIT_DOKU_MIN`); Relaybox commits the file as `Doku zu <V-Nr>`. A failure resets the working
/// copy to the reviewed state and the branch goes up without documentation (the proposal says so).
///
/// Deploying (RF-60, `DienstDeploy.swift`): after the closing note, only when the project switches it on for this dienst
/// (`dienst.json`), the server has a command for the project (`PROJEKT.<Name>.AUSLIEFERN` in `dienst.conf` – never from
/// the pool) and the review passed; `/bin/sh -c <Befehl>` in the working copy on the reviewed branch, log
/// `ausliefern.log`, time limit `ZEIT_AUSLIEFERN_MIN`. A failed deploy undoes nothing of the build.
///
/// Stopping (RF-59): while `run` goes on, a watcher reads the item every 30 seconds; `[dienst:stopp:<Dienst>]` after the
/// start (rb, the app, the web page) ends the AI with its whole process group (`Shell.cancel(group:)`), the intermediate
/// state is kept (park ref on the server, else a local rescue branch – the note says where) and the item gets
/// `[dienst:abgebrochen:<Dienst>] …`. When the dienst itself is ended (SIGTERM), the run file goes back to `wartet` with
/// one attempt more (`.interrupted`). Runs a former process left behind are taken up again (`staleRuns`, `resume`): one
/// that stood in `bauen` or `pruefen` starts once more from the beginning, `hochladen` is repeated, `ausliefern` never;
/// after the second interruption the item gets `[dienst:fehler:<Dienst>] Der Bau wurde zweimal unterbrochen. …`.
///
/// AIs and models (RF-84, `DienstDrives`): the builder and its model come with the claim (`dienst.json` → the project's
/// AI roles and models in the dienst's pool → all projects → the AI's own default); the reviewer's model follows the
/// reviewer that really runs. Each goes to its AI as an argument of its own; a broken name or one `MODELLE_ERLAUBT`
/// doesn't allow never runs (for the reviewer: „ungeprüft“). Run file and journal name both (`bauModell`,
/// `pruefModell`), the notes carry `(Modell: …)`.
public final class DienstRun: @unchecked Sendable {
    /// The cancel group of the building AI (`Shell.cancel(group:)` ends it with every helper).
    public static let cancelGroup = "rb-dienst-bau"
    /// Every branch of the dienst starts with this (uploads go nowhere else).
    public static let branchPrefix = "relaybox/dienst/"
    /// Local branches holding a rescued intermediate state.
    public static let rescuePrefix = "relaybox/dienst/rettung-"
    /// Rescue branches older than this are removed.
    public static let rescueMaxAge: TimeInterval = 30 * 24 * 3600
    /// The folder of the working copies below `DATEN`.
    public static let workFolderName = "arbeit"

    /// What the AI is started with: program, arguments, working folder, its whole environment, the log and the time
    /// limit; the result as `Shell.runLogged` gives it.
    public typealias AIRun = @Sendable (_ executable: String, _ arguments: [String], _ cwd: String,
                                        _ environment: [String: String], _ log: URL, _ timeout: TimeInterval) -> GitSync.ShellResult

    public static let loggedAIRun: AIRun = { executable, arguments, cwd, environment, log, timeout in
        Shell.runLogged(executable: executable, arguments: arguments, cwd: cwd, environment: environment,
                        replaceEnvironment: true, logURL: log, timeout: timeout, cancelGroup: DienstRun.cancelGroup)
    }

    /// The deploy command (RF-60) runs in a cancel group of its own: a stop asked for at the item ends the build, never
    /// a deploy that has begun; only the end of the dienst (SIGTERM) ends it.
    public static let deployCancelGroup = "rb-dienst-ausliefern"

    public static let loggedDeployRun: AIRun = { executable, arguments, cwd, environment, log, timeout in
        Shell.runLogged(executable: executable, arguments: arguments, cwd: cwd, environment: environment,
                        replaceEnvironment: true, logURL: log, timeout: timeout, cancelGroup: DienstRun.deployCancelGroup)
    }

    /// What the review of a run came to.
    public enum Review: Equatable, Sendable {
        /// `[pruefung:ok:<KI>]` – the summary as the reviewer wrote it.
        case passed(reviewer: DriveKind, summary: String)
        /// `[pruefung:zurueck:<KI>]` after the last rework round – the reason as the reviewer wrote it.
        case rejected(reviewer: DriveKind, summary: String)
        /// No verdict counts (`[ungeprueft]`): the sentence of the `[dienst:fehler:<Dienst>]` note.
        case unreviewed(String)
    }

    /// A run that ended with a local commit and a verdict (`buildAndReview`), or that was uploaded too (`run`).
    public struct Built: Equatable, Sendable {
        public var project: String
        public var item: WorkItem
        public var drive: DriveKind
        /// The address of the project's repository (`origin` of the working copy).
        public var remote: String
        /// The working copy (`DATEN/arbeit/<Projekt>`).
        public var folder: String
        /// The default branch of `origin` and its commit the build started from.
        public var base: String
        public var baseCommit: String
        /// The local branch with the build (`relaybox/dienst/<V-Nr>`) and its last commit.
        public var branch: String
        public var head: String
        /// What the AI answered (`ORDNER:`, `FERTIG:`, `OFFEN:`).
        public var answer: BuildPrompt.Result
        /// The run file as it is in the pool now (phase `bauen`, the branch).
        public var record: DienstRunRecord
        /// The run's journal folder (`DATEN/protokolle/<Projekt>/<Lauf>`).
        public var journal: URL
        /// The verdict of the review.
        public var review: Review
        /// Rework rounds made after „zurückgegeben“.
        public var rounds: Int
        /// True once the branch is on the server and the run closed with `[dienst:fertig:…]`.
        public var uploaded = false
        /// The address of the proposal to take it over, when one was opened.
        public var proposal: String?
        /// Why the documentation after the passed review is missing (RF-97); nil when it was written or not asked for.
        public var docMissing: String? = nil
    }

    public enum Outcome: Equatable, Sendable {
        case built(Built)
        /// The run ended; the sentence went to the item as `[dienst:fehler:<Dienst>] …` (or `[dienst:abgebrochen:…]`).
        case failed(String)
        /// The dienst was ended while it built (SIGTERM): the run file waits (`wartet`, one attempt more) for the next
        /// start; the sentence is for the terminal only.
        case interrupted(String)
    }

    /// Why a run is being stopped.
    public enum StopReason: Equatable, Sendable {
        /// `[dienst:stopp:<Dienst>]` at the item (rb, the app, the web page): the run ends with `[dienst:abgebrochen:…]`.
        case requested
        /// The dienst itself is being ended (SIGTERM, Ctrl-C): the run waits for the next start.
        case terminating
    }

    /// How often the item is read while a run goes on (stop asked for?).
    public static let watchInterval: TimeInterval = 30
    /// How often the sign of life is renewed while a run goes on without a change of phase: `lebenszeichen` of the run
    /// file and the daemon's `status.json` – every 5 minutes, so a synced pool stays quiet.
    public static let signOfLifeInterval: TimeInterval = 300
    /// A run that was interrupted this often (crash, SIGTERM) isn't started again without a new release.
    public static let maxAttempts = 2

    public let name: String
    public let config: DienstConfig
    public let pool: TaskPool
    public let data: URL
    let programs: DienstPrograms
    let clock: () -> Date
    let isShared: (String) -> Bool
    let carry: (String) -> Void
    let aiRun: AIRun
    /// What the deploy command is started with (`/bin/sh -c <Befehl>`, log `ausliefern.log`).
    let deployRun: AIRun
    /// The environment of the dienst itself – the AI gets it without `RELAYBOX_DIENST_*`.
    let environment: [String: String]
    let calendar: Calendar
    /// What `LogRedaction` blackens besides the known key patterns: values of secret variables, the access code.
    let secrets: [String]
    /// `gh` for the proposal to take a branch over; nil: the `gh` of `programs`.
    let gitHubCLI: GitHubCLI?
    /// Told at every change of phase (nil: the run has ended) – the daemon writes its sign of life then.
    let phaseChanged: (DienstStatus.Running?) -> Void
    let watchInterval: TimeInterval
    let stateLock = NSLock()
    /// Held while the run file is written or removed.
    let recordLock = NSLock()
    var stopValue: StopReason?
    /// The run file as last written (the watcher renews its sign of life).
    var currentRecord: (project: String, record: DienstRunRecord)?
    /// Where the intermediate state went the last time it was kept (named in `[dienst:abgebrochen:…]`).
    var lastKept: Kept?
    /// When the daemon was last told (`phaseChanged`) – the watcher renews the sign of life only after
    /// `signOfLifeInterval`.
    var lastSignOfLife: Date?

    public init(name: String, config: DienstConfig, pool: TaskPool, data: URL, programs: DienstPrograms,
                clock: @escaping () -> Date = Date.init, isShared: ((String) -> Bool)? = nil,
                carry: ((String) -> Void)? = nil, aiRun: @escaping AIRun = DienstRun.loggedAIRun,
                deployRun: @escaping AIRun = DienstRun.loggedDeployRun,
                environment: [String: String] = ProcessInfo.processInfo.environment, calendar: Calendar = .current,
                accessCode: String? = nil, gitHub: GitHubCLI? = nil,
                phaseChanged: @escaping (DienstStatus.Running?) -> Void = { _ in },
                watchInterval: TimeInterval = DienstRun.watchInterval) {
        self.name = name
        self.config = config
        self.pool = pool
        self.data = data
        self.programs = programs
        self.clock = clock
        self.isShared = isShared ?? DienstQueue.sharedCheck(pool: pool)
        // the watcher carries too: one carrying at a time
        let carrying = NSLock()
        let carryOnce = carry ?? DienstQueue.carrier(pool: pool)
        self.carry = { project in
            carrying.lock()
            defer { carrying.unlock() }
            carryOnce(project)
        }
        self.aiRun = aiRun
        self.deployRun = deployRun
        self.environment = environment
        self.calendar = calendar
        self.secrets = LogRedaction.secretValues(environment: environment.merging(programs.environment) { _, new in new },
                                                 accessCode: accessCode)
        self.gitHubCLI = gitHub
        self.phaseChanged = phaseChanged
        self.watchInterval = watchInterval
    }

    // MARK: The run

    /// The whole run of `claim`: build, review, upload, close (`[dienst:fertig:…]`, run file gone, working copy on the
    /// base) – or the failure note.
    public func run(_ claim: DienstQueue.Claim) -> Outcome {
        beginRun(claim)
        let watcher = RunWatcher(interval: watchInterval) { [self] in watch(claim) }
        defer {
            watcher.stop()
            stateLock.lock()
            currentRecord = nil
            stateLock.unlock()
        }
        watch(claim)
        let outcome = buildAndReview(claim)
        guard case .built(let built) = outcome else { return outcome }
        if stopReason == .requested {
            // stopped after the review: nothing is uploaded (when the dienst is being ended, the short upload still
            // runs – interrupted by SIGKILL it is repeated at the next start)
            let journal = DienstRunJournal.load(folder: built.journal)
            secureIntermediate(in: URL(fileURLWithPath: built.folder), branch: built.branch, journal: journal)
            return fail("Bauen abgebrochen.", claim: claim, journal: journal, cancelled: true)
        }
        return documentAndUpload(built, claim: claim)
    }

    /// The build of `claim` up to the local commit and its review – nothing is uploaded, the run file stays.
    public func buildAndReview(_ claim: DienstQueue.Claim) -> Outcome {
        // an earlier stop (also of another runner – the cancel group is the whole program's) no longer counts
        if stopReason == nil { Shell.resetCancel(group: Self.cancelGroup) }
        let project = claim.project
        let item = claim.item
        var record = claim.record
        let started = clock()
        let runName = record.run ?? DienstQueue.runName(started, tag: item.tag)
        guard let folder = DienstRunJournal.folder(data: data, project: project, run: runName) else {
            return fail("Für diesen Lauf lässt sich kein Protokoll-Ordner anlegen.", claim: claim, journal: nil)
        }
        let journal: DienstRunJournal
        if let earlier = DienstRunJournal.load(folder: folder) {
            // the same run once more (after an interruption): its steps and owed notes stay
            journal = earlier
            journal.update { entry in
                entry.versuch = record.attempt
                entry.ergebnis = nil
                entry.fehler = nil
                entry.bauKI = claim.drive.cliSlug
                entry.bauModell = claim.model?.value
            }
        } else {
            journal = DienstRunJournal(folder: folder, entry: DienstRunJournal.Entry(
                lauf: runName, projekt: project, vorhaben: item.id, kennung: item.tag, dienst: name, bauKI: claim.drive.cliSlug,
                bauModell: claim.model?.value, versuch: record.attempt, begonnen: started,
                phase: DienstRunRecord.Phase.vorbereiten.rawValue, schritte: [], notizen: []))
        }

        // checked before anything is cloned: identity for the commits, the AI ready to build
        guard let gitName = config.gitName, let gitEmail = config.gitEmail else {
            return fail("Auf „\(name)“ fehlen Name und E-Mail für Commits (rb-dienst einrichten).", claim: claim, journal: journal)
        }
        let executable: String
        switch readiness(claim.drive) {
        case .failure(let problem): return fail(problem.sentence, claim: claim, journal: journal)
        case .success(let path): executable = path
        }

        if stopReason == .terminating {
            // the dienst is ending before anything was done: the run waits for the next start, no attempt used up
            return interrupt(claim: claim, journal: journal, counted: false)
        }
        journal.begin(DienstRunRecord.Phase.vorbereiten.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.vorbereiten.rawValue
        record.run = runName
        writeRecord(record, project: project)
        let prepared: Prepared
        switch prepare(project: project, item: item, gitName: gitName, gitEmail: gitEmail, journal: journal) {
        case .failure(let problem): return fail(problem.sentence, claim: claim, journal: journal)
        case .success(let value): prepared = value
        }
        if case .localBranch(let branch) = prepared.rescue {
            note(DienstMarker.rescuedLocally(dienst: name, branch: branch), claim: claim, journal: journal)
        }
        markStart(claim: claim, commit: prepared.baseCommit)

        journal.begin(DienstRunRecord.Phase.bauen.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
        record.branch = prepared.branch
        record.heartbeat = clock()
        writeRecord(record, project: project)
        switch build(claim: claim, item: item, executable: executable, prepared: prepared, journal: journal) {
        case .failure(let problem):
            return fail(problem.sentence, claim: claim, journal: journal, cancelled: problem.cancelled)
        case .success(let result):
            journal.finishStep("ok", at: clock())
            journal.update { entry in
                entry.ergebnis = "ok"
                entry.commit = result.head
                entry.ordner = result.answer.folder
                entry.fertig = result.answer.done
                entry.offen = result.answer.open
            }
            return review(claim: claim, executable: executable, prepared: prepared, first: result, record: record,
                          journal: journal)
        }
    }

    // MARK: Reviewing and reworking

    /// Reviews the build, reworks it after „zurückgegeben“ (`NACHBESSERN` rounds) and ends with the verdict.
    func review(claim: DienstQueue.Claim, executable: String, prepared: Prepared, first: BuildResult,
                record startRecord: DienstRunRecord, journal: DienstRunJournal) -> Outcome {
        var record = startRecord
        var result = first
        var round = 0
        // asked once per run: which AIs could review here
        let ready = readyReviewers()

        func finish(_ review: Review) -> Outcome {
            journal.update { entry in
                entry.ergebnis = "ok"
                entry.runde = round
                switch review {
                case .passed(_, let summary):
                    entry.pruefung = "bestanden"
                    entry.pruefSatz = LogRedaction.clean(summary, secrets: self.secrets)
                case .rejected(_, let summary):
                    entry.pruefung = "zurückgegeben"
                    entry.pruefSatz = LogRedaction.clean(summary, secrets: self.secrets)
                case .unreviewed: entry.pruefung = "ungeprüft"
                }
            }
            let current = pool.loadItem(id: claim.item.id, project: claim.project) ?? claim.item
            return .built(Built(project: claim.project, item: current, drive: claim.drive, remote: prepared.remote,
                                folder: prepared.folder.path,
                                base: prepared.base, baseCommit: prepared.baseCommit, branch: prepared.branch,
                                head: result.head, answer: result.answer, record: record, journal: journal.folder,
                                review: review, rounds: round))
        }

        /// `[ungeprueft] …` and `[dienst:fehler:<Dienst>] <sentence>` – the run goes on without a verdict.
        func unreviewed(_ sentence: String) -> Outcome {
            journal.finishStep(sentence, at: clock())
            note(Self.unreviewedNote(drive: claim.drive), claim: claim, journal: journal)
            note(DienstMarker.failed(dienst: name, sentence: sentence), claim: claim, journal: journal)
            return finish(.unreviewed(sentence))
        }

        while true {
            let item = pool.loadItem(id: claim.item.id, project: claim.project) ?? claim.item
            let sessions = DriveRules.reviewedSessions(recorded: item.developerSessions,
                                                       session: DeveloperSession(drive: claim.drive, model: claim.model?.value),
                                                       override: nil, configured: claim.drive)
            journal.begin(DienstRunRecord.Phase.pruefen.rawValue, at: clock())
            record.phaseValue = DienstRunRecord.Phase.pruefen.rawValue
            record.round = round
            record.heartbeat = clock()

            let reviewer: DriveKind
            switch chooseReviewer(project: claim.project, sessions: sessions, ready: ready) {
            case .failure(let problem):
                record.reviewDrive = nil
                writeRecord(record, project: claim.project)
                return unreviewed(problem.sentence)
            case .success(let chosen):
                reviewer = chosen
            }
            record.reviewDrive = reviewer.cliSlug
            // the model follows the reviewer that really runs
            let model: ModelName?
            switch reviewModel(project: claim.project, reviewer: reviewer) {
            case .failure(let problem):
                record.reviewModel = nil
                writeRecord(record, project: claim.project)
                return unreviewed(problem.sentence)
            case .success(let chosen):
                model = chosen
            }
            if let problem = DriveRules.reviewerModelProblem(reviewer: reviewer, model: model?.value, sessions: sessions) {
                record.reviewModel = nil
                writeRecord(record, project: claim.project)
                return unreviewed(problem)
            }
            record.reviewModel = model?.value
            writeRecord(record, project: claim.project)
            journal.update {
                $0.pruefKI = reviewer.cliSlug
                $0.pruefModell = model?.value
            }

            var devDrives: [DriveKind] = []
            for s in sessions where !devDrives.contains(s.drive) { devDrives.append(s.drive) }
            let path = ready[reviewer]?.path ?? ""
            let log = round == 0 ? "pruefen" : "pruefen-\(round + 1)"
            let timeout = TimeInterval(config.reviewMinutes * 60)
            var raw: GitSync.ShellResult?
            let report = ReviewRun.run(item: item, folder: prepared.folder.path, reviewer: reviewer, developedWith: devDrives,
                                       model: model, allowCommands: true, isInstalled: { ready[$0] != nil },
                                       runner: { drive, folder, prompt, _, model in
                let arguments = Self.reviewArguments(drive: drive, prompt: prompt, model: model)
                let result = self.aiRun(path, arguments, folder, self.aiEnvironment(), journal.logURL(log), timeout)
                raw = result
                return result
            })
            if raw?.cancelled == true {
                secureIntermediate(in: prepared.folder, branch: prepared.branch, journal: journal)
                return fail("Bauen abgebrochen. Der Zwischenstand ist gesichert.", claim: claim, journal: journal, cancelled: true)
            }

            switch report.outcome {
            case .notRun(let reason):
                return unreviewed(notRunSentence(reviewer, reason, timedOut: raw?.timedOut == true))
            case .passed(let summary):
                if let verdict = ReviewRun.note(for: report.outcome, reviewer: reviewer, model: model, machine: name) {
                    note(verdict.text, claim: claim, journal: journal)
                }
                journal.finishStep("bestanden", at: clock())
                return finish(.passed(reviewer: reviewer, summary: summary))
            case .rejected(let summary):
                if let verdict = ReviewRun.note(for: report.outcome, reviewer: reviewer, model: model, machine: name) {
                    note(verdict.text, claim: claim, journal: journal)
                }
                journal.finishStep("zurückgegeben", at: clock())
                guard round < config.reworkRounds else { return finish(.rejected(reviewer: reviewer, summary: summary)) }

                // rework: the building AI gets the reason; its new commit is reviewed again
                round += 1
                journal.begin(DienstRunRecord.Phase.bauen.rawValue, at: clock())
                record.phaseValue = DienstRunRecord.Phase.bauen.rawValue
                record.round = round
                record.heartbeat = clock()
                writeRecord(record, project: claim.project)
                let fresh = pool.loadItem(id: claim.item.id, project: claim.project) ?? item
                switch build(claim: claim, item: fresh, executable: executable, prepared: prepared, journal: journal,
                             feedback: summary, since: result.head, log: "bauen-\(round + 1)") {
                case .failure(let problem) where problem.unchanged:
                    // nothing new to review: the verdict stands
                    journal.finishStep(problem.sentence, at: clock())
                    return finish(.rejected(reviewer: reviewer, summary: summary))
                case .failure(let problem):
                    return fail(problem.sentence, claim: claim, journal: journal, cancelled: problem.cancelled)
                case .success(let reworked):
                    result = reworked
                    journal.finishStep("ok", at: clock())
                    journal.update { entry in
                        entry.commit = reworked.head
                        entry.ordner = reworked.answer.folder
                        entry.fertig = reworked.answer.done
                        entry.offen = reworked.answer.open
                    }
                    // the new code was built in a session of its own: the cross review counts it
                    note(WorkItem.sessionNote(drive: claim.drive, machine: name, model: claim.model,
                                              startCommit: Self.shortCommit(result.head)).text,
                         claim: claim, journal: journal)
                }
            }
        }
    }

    /// The AIs that could review here: installed and signed in (Copilot never reviews).
    func readyReviewers() -> [DriveKind: AIRunner.FoundTool] {
        var ready: [DriveKind: AIRunner.FoundTool] = [:]
        for drive in DriveKind.allCases where drive != .copilot {
            guard let program = DienstLoginProgram(rawValue: drive.cliSlug), let path = programs.find(drive.cliSlug),
                  case .loggedIn = program.state(programs: programs) else { continue }
            ready[drive] = AIRunner.FoundTool(path: path, kind: .executable)
        }
        return ready
    }

    /// The reviewer for work built in `sessions`: wished for is `dienst.json › pruefen`, else the reviewer that applies
    /// to the project in the dienst's pool (`DienstDrives.resolve`); one that may not review these sessions or isn't
    /// ready here gives way to another allowed one that is (`ReviewRun.chooseReviewer`). An AI the project names that
    /// this version doesn't know is never replaced silently: the sentence for the item.
    func chooseReviewer(project: String, sessions: [DeveloperSession],
                        ready: [DriveKind: AIRunner.FoundTool]) -> Result<DriveKind, DienstRunProblem> {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        let wished: DriveKind?
        switch DienstDrives.resolve(project: project, permission: permission, poolDrives: DienstDrives.poolDrives(pool, project: project, withoutPool: config.withoutPool)).review {
        case .failure(let problem): return .failure(problem)
        case .success(let kind): wished = kind
        }
        let none = DienstRunProblem("Keine Prüf-KI eines anderen Herstellers einsatzbereit.")
        // the model each AI would review with: Antigravity with a Claude model doesn't review Claude's work
        let reviewerModels: (DriveKind) -> String? = { kind in
            (try? self.reviewModel(project: project, reviewer: kind).get())??.value
        }
        switch ReviewRun.chooseReviewer(developerSessions: sessions, configured: wished, installed: ready, explicit: nil,
                                        reviewerModels: reviewerModels) {
        case .success(let reviewer): return .success(reviewer)
        case .failure(.notInstalled(_, let others)):
            guard let other = others.first(where: { ready[$0] != nil }) else { return .failure(none) }
            if let problem = DriveRules.reviewerModelProblem(reviewer: other, model: reviewerModels(other), sessions: sessions) {
                return .failure(DienstRunProblem(problem))
            }
            return .success(other)
        case .failure:
            return .failure(none)
        }
    }

    /// The model of the reviewer that runs (`DienstDrives.checkedModel`, role `pruefen`).
    func reviewModel(project: String, reviewer: DriveKind) -> Result<ModelName?, DienstRunProblem> {
        let permission = (try? pool.dienstPermission(project: project)) ?? DienstPermission()
        return DienstDrives.checkedModel(role: .pruefen, drive: reviewer, project: project, permission: permission,
                                         poolModels: DienstDrives.poolModels(pool, withoutPool: config.withoutPool), config: config)
    }

    /// The review call of the dienst: `AIRunner.arguments(…, mode: .answer(allowCommands: true, writableSandbox: true))`
    /// – the reviewer may run the tests, `codex` in a sandbox it may write in – and for `claude` no settings, hooks or
    /// MCP servers from the repository (`--setting-sources user --strict-mcp-config` before `-p`, as in the build).
    static func reviewArguments(drive: DriveKind, prompt: String, model: ModelName?) -> [String] {
        var arguments = AIRunner.arguments(for: drive, prompt: prompt, mode: .answer(allowCommands: true, writableSandbox: true),
                                           model: model)
        if drive == .claude, let p = arguments.firstIndex(of: "-p") {
            arguments.insert(contentsOf: ["--setting-sources", "user", "--strict-mcp-config"], at: p)
        }
        return arguments
    }

    /// `[ungeprueft] Fertig gebaut mit <KI-Label> – wartet auf Zweit-KI-Prüfung` (the same words as `rb start`).
    static func unreviewedNote(drive: DriveKind) -> String {
        "[ungeprueft] Fertig gebaut mit \(drive.label) – wartet auf Zweit-KI-Prüfung"
    }

    /// Why a review gave no verdict, in one sentence for `[dienst:fehler:<Dienst>]`.
    func notRunSentence(_ reviewer: DriveKind, _ reason: ReviewRun.NotRunReason, timedOut: Bool) -> String {
        let label = reviewer.label
        switch reason {
        case .notInstalled:
            return "Nicht geprüft: \(label) ist auf „\(name)“ nicht installiert."
        case .interrupted:
            return "Nicht geprüft: Das Prüfen wurde unterbrochen."
        case .failed(let exitCode, let firstError):
            if timedOut {
                return "Nicht geprüft: Das Prüfen hat länger als \(config.reviewMinutes) Minuten gedauert und wurde beendet."
            }
            var why = firstError.map { TerminalText.line($0).trimmingCharacters(in: .whitespaces) } ?? ""
            while why.hasSuffix(".") { why.removeLast() }
            if why.count > 160 { why = String(why.prefix(159)) + "…" }
            return "Nicht geprüft: \(label) hat das Prüfen mit Code \(exitCode) beendet" + (why.isEmpty ? "." : " (\(why)).")
        case .noFolder:
            return "Nicht geprüft: \(label) hat seinen Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt)."
        case .foreignFolder(let folder):
            let shown = TerminalText.line(folder)
            return "Nicht geprüft: \(label) hat in einem anderen Ordner geprüft (\(shown.count > 200 ? String(shown.prefix(199)) + "…" : shown))."
        case .noVerdict:
            return "Nicht geprüft: \(label) hat kein Ergebnis geliefert (Zeile „ERGEBNIS: OK“ oder „ERGEBNIS: ZURUECK“ fehlt)."
        }
    }

    // MARK: Ready to build?

    /// The path of the AI when it can build here; else the sentence for the item.
    func readiness(_ drive: DriveKind) -> Result<String, DienstRunProblem> {
        func notReady(_ reason: String) -> Result<String, DienstRunProblem> {
            var why = reason.trimmingCharacters(in: .whitespaces)
            while why.hasSuffix(".") { why.removeLast() }
            return .failure(DienstRunProblem("\(drive.label) ist auf „\(name)“ nicht einsatzbereit: \(why)."))
        }
        if let blocked = AIRunner.unattendedBuildProblem(drive) { return notReady(blocked) }
        guard let program = DienstLoginProgram(rawValue: drive.cliSlug), let path = programs.find(drive.cliSlug) else {
            return notReady("nicht installiert")
        }
        if !AIRunner.isBuildVerified(drive), !config.allowUnverifiedAI {
            return notReady("Der Aufruf ohne Rückfragen ist noch nicht im echten Lauf erprobt (freischalten: UNBELEGTE_KI=\"ja\")")
        }
        switch program.state(programs: programs) {
        case .notInstalled: return notReady("nicht installiert")
        case .loggedOut: return .failure(DienstRunProblem(Self.signedOutSentence(drive, dienst: name)))
        case .loggedIn: return .success(path)
        }
    }

    /// `<KI-Label> ist auf „<Dienst>“ nicht mehr angemeldet.` – checked before every run (RF-59).
    public static func signedOutSentence(_ drive: DriveKind, dienst: String) -> String {
        "\(drive.label) ist auf „\(dienst)“ nicht mehr angemeldet."
    }

    // MARK: Preparing

    /// Where an old intermediate state of the working copy went.
    enum Rescue: Equatable {
        /// Uploaded to the dienst's park ref on the server.
        case parked(String)
        /// Kept as a local branch in the working copy (the server refused or wasn't reachable).
        case localBranch(String)
    }

    struct Prepared: Equatable {
        var folder: URL
        var remote: String
        var base: String
        var baseCommit: String
        var branch: String
        var rescue: Rescue?
    }

    /// The working copy of `project`.
    public func workFolder(project: String) -> URL? {
        guard PoolPath.isSafeComponent(project) else { return nil }
        return data.appendingPathComponent(Self.workFolderName).appendingPathComponent(project)
    }

    func prepare(project: String, item: WorkItem, gitName: String, gitEmail: String,
                 journal: DienstRunJournal) -> Result<Prepared, DienstRunProblem> {
        guard let entry = pool.loadProjects().first(where: { $0.name == project }) else {
            return .failure(DienstRunProblem("Das Projekt \(project) steht nicht mehr im Pool."))
        }
        let remote = entry.remote.trimmingCharacters(in: .whitespaces)
        guard !remote.isEmpty else { return .failure(DienstRunProblem("Für \(project) ist keine Repo-Adresse eingetragen.")) }
        guard !remote.hasPrefix("-") else { return .failure(DienstRunProblem("Die Repo-Adresse von \(project) ist ungültig.")) }
        guard let folder = workFolder(project: project) else {
            return .failure(DienstRunProblem("Für \(project) lässt sich kein Arbeitsordner anlegen."))
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: folder.appendingPathComponent(".git").path) {
            let origin = git(["remote", "get-url", "origin"], in: folder)
            if !origin.ok || origin.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != remote {
                let set = git(["remote", origin.ok ? "set-url" : "add", "origin", remote], in: folder)
                guard set.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) lässt sich nicht einrichten", set)) }
            }
        } else {
            if let contents = try? fm.contentsOfDirectory(atPath: folder.path), !contents.isEmpty {
                return .failure(DienstRunProblem("Der Arbeitsordner \(folder.path) ist kein Git-Arbeitsordner."))
            }
            do { try PrivateFiles.makeFolder(folder.deletingLastPathComponent()) } catch {
                return .failure(DienstRunProblem("Der Arbeitsordner lässt sich nicht anlegen: \(error.localizedDescription)"))
            }
            let clone = git(["clone", "-q", "--", remote, folder.path], in: folder.deletingLastPathComponent(), timeout: 600)
            guard clone.ok else { return .failure(gitProblem("Das Repo von \(project) ließ sich nicht holen", clone)) }
        }
        for (key, value) in [("user.name", gitName), ("user.email", gitEmail)] {
            let set = git(["config", "--local", key, value], in: folder)
            guard set.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) lässt sich nicht einrichten", set)) }
        }
        removeOldRescueBranches(in: folder)

        var rescue: Rescue?
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        guard status.ok else {
            return .failure(gitProblem("Der Zustand des Arbeitsordners von \(project) ließ sich nicht prüfen", status))
        }
        if !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch rescueIntermediate(in: folder) {
            case .failure(let problem):
                journal.update { $0.rettung = "fehlgeschlagen: \(problem.sentence)" }
                return .failure(DienstRunProblem("Im Arbeitsordner lag ein alter Zwischenstand, der sich nicht sichern ließ "
                    + "(\(problem.sentence)). Der Arbeitsordner bleibt, wie er ist."))
            case .success(let where_):
                rescue = where_
                journal.update {
                    switch where_ {
                    case .parked(let ref): $0.rettung = ref
                    case .localBranch(let branch): $0.rettung = branch
                    }
                }
            }
        }

        let fetch = git(["fetch", "-q", "origin"], in: folder, timeout: 300)
        guard fetch.ok, !fetch.timedOut else { return .failure(gitProblem("Das Repo von \(project) ließ sich nicht abgleichen", fetch)) }
        guard let base = defaultBranch(in: folder) else {
            return .failure(DienstRunProblem("Der Standardzweig von \(project) ließ sich nicht bestimmen."))
        }
        let baseRev = git(["rev-parse", "--verify", "--quiet", "refs/remotes/origin/\(base)^{commit}"], in: folder)
        let baseCommit = baseRev.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard baseRev.ok, !baseCommit.isEmpty else {
            return .failure(DienstRunProblem("Der Standardzweig von \(project) ließ sich nicht bestimmen."))
        }
        let branch = freeBranch(for: item, in: folder)
        let checkout = git(["checkout", "-q", "-f", "-B", branch, baseCommit], in: folder)
        guard checkout.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) ließ sich nicht auf den Stand bringen", checkout)) }
        let clean = git(["clean", "-fdq"], in: folder)
        guard clean.ok else { return .failure(gitProblem("Der Arbeitsordner von \(project) ließ sich nicht aufräumen", clean)) }
        pool.syncBacklogFile(project: ProjectEntry(name: project, remote: remote),
                             projectsDir: folder.deletingLastPathComponent().path)
        journal.update { entry in
            entry.basis = base
            entry.basisCommit = baseCommit
            entry.zweig = branch
        }
        return .success(Prepared(folder: folder, remote: remote, base: base, baseCommit: baseCommit, branch: branch,
                                 rescue: rescue))
    }

    /// The default branch of `origin`: what the server names as its `HEAD`, else what the clone remembers.
    func defaultBranch(in folder: URL) -> String? {
        let remote = git(["ls-remote", "--symref", "origin", "HEAD"], in: folder, timeout: 60)
        if remote.ok, let branch = Self.symrefBranch(remote.stdout) { return branch }
        let local = git(["symbolic-ref", "--quiet", "--short", "refs/remotes/origin/HEAD"], in: folder)
        let short = local.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard local.ok, short.hasPrefix("origin/") else { return nil }
        let branch = String(short.dropFirst("origin/".count))
        return branch.isEmpty ? nil : branch
    }

    /// `ref: refs/heads/main\tHEAD` (first line of `git ls-remote --symref origin HEAD`) → `main`.
    static func symrefBranch(_ output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard parts.count >= 3, parts[0] == "ref:", parts.last == "HEAD", parts[1].hasPrefix("refs/heads/") else { continue }
            let branch = String(parts[1].dropFirst("refs/heads/".count))
            return branch.isEmpty ? nil : branch
        }
        return nil
    }

    /// The part of a branch name that stands for the item: its tag with every character other than letters, digits,
    /// `-`, `_` and `.` made a `-` (never starting with `.` or `-`).
    static func branchTag(_ tag: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        var out = String(String.UnicodeScalarView(tag.unicodeScalars.map { allowed.contains($0) ? $0 : "-" }))
        while out.hasPrefix(".") || out.hasPrefix("-") { out.removeFirst() }
        while out.hasSuffix(".") { out.removeLast() }
        out = out.replacingOccurrences(of: "..", with: "-")
        return out.isEmpty ? "vorhaben" : out
    }

    /// `relaybox/dienst/<V-Nr>` – or `…-2`, `…-3` … when the name is taken here or on the server (a repeat).
    func freeBranch(for item: WorkItem, in folder: URL) -> String {
        let base = Self.branchPrefix + Self.branchTag(item.tag)
        var candidate = base
        var n = 1
        while exists("refs/heads/\(candidate)", in: folder) || exists("refs/remotes/origin/\(candidate)", in: folder) {
            n += 1
            candidate = "\(base)-\(n)"
        }
        return candidate
    }

    func exists(_ ref: String, in folder: URL) -> Bool {
        git(["rev-parse", "--verify", "--quiet", ref], in: folder).ok
    }

    // MARK: Rescuing an old intermediate state

    /// Commits everything in the working copy (untracked files too, never the backlog mirror) on the branch it is on,
    /// then uploads it to the dienst's park ref; when the server refuses or can't be reached, keeps it as a local
    /// rescue branch. Fails – and nothing must be reset – only when the commit (or the local branch) can't be made.
    func rescueIntermediate(in folder: URL) -> Result<Rescue, DienstRunProblem> {
        let stage = stageAll(in: folder)
        guard stage.ok else { return .failure(DienstRunProblem(reasonText(stage))) }
        let commit = git(["commit", "-q", "--no-verify", "-m", "relaybox: Stand gesichert (\(name))"], in: folder)
        guard commit.ok else { return .failure(DienstRunProblem(reasonText(commit))) }
        let current = git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder)
        let branch = current.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if current.ok, !branch.isEmpty {
            let ref = GitSync.parkRef(machine: name, branch: branch)
            let push = git(["push", "-q", "origin", "HEAD:\(ref)"], in: folder, timeout: 120)
            if push.ok, !push.timedOut { return .success(.parked(ref)) }
        }
        return makeRescueBranch(in: folder).map { .localBranch($0) }
    }

    /// Removes local rescue branches whose time in the name lies more than 30 days back.
    func removeOldRescueBranches(in folder: URL) {
        let list = git(["for-each-ref", "--format=%(refname:short)", "refs/heads/" + Self.branchPrefix], in: folder)
        guard list.ok else { return }
        let formatter = Self.stampFormatter(calendar)
        let now = clock()
        for line in list.stdout.split(whereSeparator: \.isNewline) {
            let branch = String(line).trimmingCharacters(in: .whitespaces)
            guard branch.hasPrefix(Self.rescuePrefix) else { continue }
            let stamp = String(branch.dropFirst(Self.rescuePrefix.count).prefix(15))
            guard let date = formatter.date(from: stamp), now.timeIntervalSince(date) > Self.rescueMaxAge else { continue }
            _ = git(["branch", "-q", "-D", branch], in: folder)
        }
    }

    /// `JJJJMMTT-HHMMSS` in the server's local time.
    static func stampFormatter(_ calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }

    // MARK: Building

    struct BuildResult: Equatable {
        var head: String
        var answer: BuildPrompt.Result
    }

    /// One build (also a rework round): `feedback` is the review's reason for giving it back, `since` the commit the
    /// build must go beyond (default: the base), `log` the name of its log in the run's folder.
    func build(claim: DienstQueue.Claim, item: WorkItem, executable: String, prepared: Prepared, journal: DienstRunJournal,
               feedback: String? = nil, since: String? = nil, log: String = "bauen") -> Result<BuildResult, DienstRunProblem> {
        let drive = claim.drive
        let folder = prepared.folder
        let timeout = TimeInterval(config.buildMinutes * 60)
        let resultFile = journal.folder.appendingPathComponent(log == "bauen" ? "antwort.txt" : "antwort-\(log).txt")
        let prompt = BuildPrompt.text(item: item, unattended: true, reviewFeedback: feedback)
        let arguments = AIRunner.arguments(for: drive, prompt: prompt,
                                           mode: .build(folder: folder.path, timeout: timeout, resultFile: resultFile,
                                                        maxBudgetUSD: config.maxCostUSD),
                                           model: claim.model)
        do { try PrivateFiles.makeFolder(journal.folder) } catch {
            return .failure(DienstRunProblem("Das Protokoll des Laufs lässt sich nicht anlegen: \(error.localizedDescription)"))
        }
        let result = aiRun(executable, arguments, folder.path, aiEnvironment(), journal.logURL(log), timeout)
        let written = drive == .codex ? (try? String(contentsOf: resultFile, encoding: .utf8)) : nil
        let answer = BuildPrompt.parseResult(Self.answerText(drive: drive, stdout: result.stdout, resultFile: written))

        if result.timedOut {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            return .failure(DienstRunProblem("Das Bauen hat länger als \(config.buildMinutes) Minuten gedauert und wurde beendet. "
                + "Der Zwischenstand ist gesichert."))
        }
        if result.cancelled {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            var problem = DienstRunProblem("Bauen abgebrochen. Der Zwischenstand ist gesichert.")
            problem.cancelled = true
            return .failure(problem)
        }
        if drive == .claude, Self.budgetReached(claudeOutput: result.stdout) {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            let amount = config.maxCostUSD.map(Self.amountText) ?? "?"
            return .failure(DienstRunProblem("Die Kostengrenze von \(amount) USD wurde erreicht. Der Zwischenstand ist gesichert."))
        }
        if let reported = answer.folder, !ReviewVerdict.sameFolder(reported, folder.path) {
            let shown = TerminalText.line(reported)
            return .failure(DienstRunProblem("Die KI hat in einem anderen Ordner gearbeitet (\(shown.count > 200 ? String(shown.prefix(199)) + "…" : shown))."))
        }
        if !result.ok {
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            return .failure(DienstRunProblem("\(drive.label) hat das Bauen mit Code \(result.exitCode) beendet. Der Zwischenstand ist gesichert."))
        }
        if answer.folder == nil {
            // never only the exit code: without the folder named, nobody knows where it worked (agy in a strange folder)
            secureIntermediate(in: folder, branch: prepared.branch, journal: journal)
            return .failure(DienstRunProblem("Die KI hat ihren Arbeitsordner nicht genannt (Zeile „ORDNER: …“ fehlt). "
                + "Der Zwischenstand ist gesichert."))
        }

        // the AI's own commits stay; what it left uncommitted becomes one commit `<V-Nr>: <Titel>`
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        guard status.ok else { return .failure(gitProblem("Der Zustand des Arbeitsordners ließ sich nicht prüfen", status)) }
        if !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let stage = stageAll(in: folder)
            guard stage.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht committen", stage)) }
            let commit = git(["commit", "-q", "--no-verify", "-m", Self.commitMessage(item)], in: folder)
            guard commit.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht committen", commit)) }
        }
        // the build belongs on the run's branch, also when the AI switched to another one
        let current = git(["symbolic-ref", "--quiet", "--short", "HEAD"], in: folder)
        if current.stdout.trimmingCharacters(in: .whitespacesAndNewlines) != prepared.branch {
            let move = git(["checkout", "-q", "-B", prepared.branch], in: folder)
            guard move.ok else { return .failure(gitProblem("Der Zweig des Laufs ließ sich nicht setzen", move)) }
        }
        let count = git(["rev-list", "--count", "\(since ?? prepared.baseCommit)..HEAD"], in: folder)
        guard count.ok else { return .failure(gitProblem("Die Änderungen ließen sich nicht zählen", count)) }
        guard (Int(count.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0) > 0 else {
            var problem = DienstRunProblem("Die KI hat nichts geändert.")
            problem.unchanged = true
            return .failure(problem)
        }
        let head = git(["rev-parse", "HEAD"], in: folder).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return .success(BuildResult(head: head, answer: answer))
    }

    /// `<V-Nr>: <Titel>` on one line.
    static func commitMessage(_ item: WorkItem) -> String {
        let title = TerminalText.line(item.title).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? item.tag : "\(item.tag): \(title)"
    }

    /// An amount of dollars as written in the sentence: `5`, `2.5`.
    static func amountText(_ amount: Double) -> String {
        amount == amount.rounded() && abs(amount) < 1e9 ? String(Int(amount)) : String(amount)
    }

    /// The environment the AI gets: the dienst's own without `RELAYBOX_DIENST_*`, with the programs' overlay (tests)
    /// and `GIT_TERMINAL_PROMPT=0`.
    func aiEnvironment() -> [String: String] {
        var env = environment.filter { !$0.key.uppercased().hasPrefix("RELAYBOX_DIENST_") }
        env.merge(programs.environment) { _, new in new }
        env["GIT_TERMINAL_PROMPT"] = "0"
        return env.filter { !$0.key.uppercased().hasPrefix("RELAYBOX_DIENST_") }
    }

    /// The text of the AI's answer: for `claude` (`--output-format json`) the `result` of its JSON, for `agy` the
    /// answer field of its JSON when there is one (its format isn't confirmed in a real run – RF-67), for `codex` the
    /// file it wrote with `-o`; otherwise what it wrote on stdout.
    static func answerText(drive: DriveKind, stdout: String, resultFile: String?) -> String {
        switch drive {
        case .codex:
            if let resultFile, !resultFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return resultFile }
            return stdout
        case .claude, .agy, .copilot:
            for object in jsonObjects(stdout).reversed() {
                for key in ["result", "response", "text", "output"] {
                    if let text = object[key] as? String { return text }
                }
            }
            return stdout
        }
    }

    /// True when `claude` says it stopped at the cost limit (`--max-budget-usd`): its JSON result has a `subtype` that
    /// names the budget (`error_max_budget_usd`). How exactly it says so is confirmed only by the trial run (RF-67).
    static func budgetReached(claudeOutput: String) -> Bool {
        jsonObjects(claudeOutput).contains { object in
            guard let subtype = object["subtype"] as? String else { return false }
            return subtype.lowercased().contains("budget")
        }
    }

    /// The JSON objects in `output`: the whole of it, or else each line that is one (newest last).
    static func jsonObjects(_ output: String) -> [[String: Any]] {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = trimmed.data(using: .utf8), let any = try? JSONSerialization.jsonObject(with: data) {
            if let object = any as? [String: Any] { return [object] }
            if let list = any as? [Any] { return list.compactMap { $0 as? [String: Any] } }
        }
        return trimmed.split(whereSeparator: \.isNewline).compactMap { line in
            guard let data = String(line).data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }
    }

    /// Where an intermediate state was kept.
    enum Kept: Equatable {
        /// On the server under the dienst's park ref.
        case parked(String)
        /// Only here, in a local rescue branch (the server refused or wasn't reachable).
        case localBranch(String)
        /// It couldn't be committed – it lies in the working copy as it is.
        case notSaved
    }

    /// Commits what is left in the working copy on the run's branch and uploads it to the dienst's park ref (never
    /// with `--force`); when that doesn't work, a local rescue branch `relaybox/dienst/rettung-<Zeit>` holds it (as in
    /// preparing). Says where it went (also to the journal and to `[dienst:abgebrochen:…]`).
    @discardableResult
    func secureIntermediate(in folder: URL, branch: String, journal: DienstRunJournal?) -> Kept {
        let kept = keep(in: folder, branch: branch)
        stateLock.lock()
        lastKept = kept
        stateLock.unlock()
        journal?.update { entry in
            switch kept {
            case .parked(let ref): entry.rettung = ref
            case .localBranch(let rescue): entry.rettung = rescue
            case .notSaved: entry.rettung = "nicht gesichert"
            }
        }
        return kept
    }

    private func keep(in folder: URL, branch: String) -> Kept {
        let status = git(["status", "--porcelain"] + GitSync.pathspecWithoutBacklog, in: folder)
        if status.ok, !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard stageAll(in: folder).ok,
                  git(["commit", "-q", "--no-verify", "-m", "relaybox: Zwischenstand (\(name))"], in: folder).ok else {
                return .notSaved
            }
        }
        let ref = GitSync.parkRef(machine: name, branch: branch)
        let push = git(["push", "-q", "origin", "HEAD:\(ref)"], in: folder, timeout: 120)
        if push.ok, !push.timedOut { return .parked(ref) }
        switch makeRescueBranch(in: folder) {
        case .success(let rescue): return .localBranch(rescue)
        case .failure: return .localBranch(branch)
        }
    }

    /// A local branch `relaybox/dienst/rettung-<JJJJMMTT-HHMMSS>` (`-2` … when taken) at `HEAD`.
    func makeRescueBranch(in folder: URL) -> Result<String, DienstRunProblem> {
        let stamp = Self.stampFormatter(calendar).string(from: clock())
        var rescueBranch = Self.rescuePrefix + stamp
        var n = 1
        while exists("refs/heads/\(rescueBranch)", in: folder) {
            n += 1
            rescueBranch = "\(Self.rescuePrefix)\(stamp)-\(n)"
        }
        let made = git(["branch", rescueBranch, "HEAD"], in: folder)
        guard made.ok else { return .failure(DienstRunProblem(reasonText(made))) }
        return .success(rescueBranch)
    }

    // MARK: Uploading and closing (RF-58c)

    /// True for a branch the dienst may upload: below `relaybox/dienst/`, not a rescue branch, not the base, a name git
    /// takes as it is (no `..`, no blanks, no `:`) – checked right before every push.
    static func mayUpload(_ branch: String, base: String) -> Bool {
        guard branch.hasPrefix(branchPrefix), !branch.hasPrefix(rescuePrefix), branch != base,
              branch.count > branchPrefix.count, !branch.contains(".."), !branch.hasSuffix("/"), !branch.hasSuffix(".lock") else {
            return false
        }
        let forbidden = CharacterSet(charactersIn: " ~^:?*[\\").union(.whitespacesAndNewlines).union(.controlCharacters)
        return branch.unicodeScalars.allSatisfy { !forbidden.contains($0) } && !branch.contains("@{")
    }

    /// Uploads the branch of `built`, opens the proposal to take it over when everything for it is there, and closes
    /// the run.
    func upload(_ built: Built, claim: DienstQueue.Claim) -> Outcome {
        let journal = DienstRunJournal.load(folder: built.journal) ?? DienstRunJournal(folder: built.journal, entry:
            DienstRunJournal.Entry(lauf: built.record.run ?? built.journal.lastPathComponent, projekt: built.project,
                                   vorhaben: built.item.id, kennung: built.item.tag, dienst: name, bauKI: built.drive.cliSlug,
                                   versuch: built.record.attempt, begonnen: clock(), phase: "", schritte: [], notizen: []))
        var record = built.record
        journal.begin(DienstRunRecord.Phase.hochladen.rawValue, at: clock())
        record.phaseValue = DienstRunRecord.Phase.hochladen.rawValue
        record.heartbeat = clock()
        writeRecord(record, project: built.project)

        let branch = built.branch
        guard Self.mayUpload(branch, base: built.base) else {
            return fail("Der Zweig \(TerminalText.line(branch)) liegt nicht unter \(Self.branchPrefix) – der Dienst lädt ihn nicht hoch.",
                        claim: claim, journal: journal)
        }
        let folder = URL(fileURLWithPath: built.folder)
        let push = git(["push", "-q", "origin", "refs/heads/\(branch):refs/heads/\(branch)"], in: folder, timeout: 300)
        guard push.ok, !push.timedOut else {
            return fail("Der Zweig \(branch) ließ sich nicht hochladen (\(reasonText(push))). Er liegt nur im Arbeitsordner auf „\(name)“.",
                        claim: claim, journal: journal)
        }
        journal.update { $0.hochgeladen = branch }

        var proposal: String?
        if case .passed(let reviewer, let summary) = built.review {
            switch openProposal(built, reviewer: reviewer, summary: summary, reviewModel: record.reviewModel,
                                docMissing: built.docMissing) {
            case .none: break
            case .opened(let url):
                proposal = url
                journal.update { $0.vorschlag = url }
            case .notOpened(let sentence):
                note(DienstMarker.failed(dienst: name, sentence: sentence), claim: claim, journal: journal)
            }
        }
        // the deploy step (RF-60) is decided before the closing note: a missing command is a failure note and must stand
        // before `[dienst:fertig:…]` (after it, it would hide the finished state)
        let delivery = deliveryPlan(built)
        if case .missingCommand = delivery {
            note(DienstMarker.failed(dienst: name, sentence: Self.missingDeployCommandSentence(project: built.project, dienst: name)),
                 claim: claim, journal: journal)
        }
        journal.finishStep("ok", at: clock())
        note(DienstMarker.finished(dienst: name, branch: branch, proposal: proposal), claim: claim, journal: journal)
        if case .run(let command) = delivery {
            deliver(command, built: built, record: &record, claim: claim, journal: journal)
        }
        journal.update { entry in
            entry.ergebnis = "fertig"
            entry.phase = "fertig"
        }
        removeRunFile(claim: claim, journal: journal)
        // the working copy goes back to the base; the branch stays (a repeat gets the next free name)
        _ = git(["checkout", "-q", "-f", "--detach", built.baseCommit], in: folder)

        var done = built
        done.uploaded = true
        done.proposal = proposal
        done.record = record
        done.item = pool.loadItem(id: claim.item.id, project: claim.project) ?? built.item
        return .built(done)
    }

    enum Proposal: Equatable {
        /// Not asked for, not passed, no GitHub repository: only the branch, without a word.
        case none
        case opened(String)
        /// Asked for and possible, but it didn't work: the sentence for the item.
        case notOpened(String)
    }

    /// The proposal to take `built` over (`GitHubCLI.createPullRequest`): only when `dienst.json › ziel` is `vorschlag`
    /// and the project's address is a GitHub repository; `gh` must be installed and signed in here.
    func openProposal(_ built: Built, reviewer: DriveKind, summary: String, reviewModel: String?,
                      docMissing: String? = nil) -> Proposal {
        let permission = (try? pool.dienstPermission(project: built.project)) ?? DienstPermission()
        guard permission.target == .vorschlag, let slug = GitHubSlug.parse(remote: built.remote) else { return .none }
        let onlyBranch = " Hochgeladen ist nur der Zweig."
        switch DienstLoginProgram.gh.state(programs: programs) {
        case .notInstalled:
            return .notOpened("Auf „\(name)“ fehlt das Programm für GitHub – der Vorschlag zum Übernehmen ließ sich nicht anlegen."
                + onlyBranch)
        case .loggedOut:
            return .notOpened("Auf „\(name)“ ist niemand bei GitHub angemeldet (rb-dienst anmelden gh) – der Vorschlag zum "
                + "Übernehmen ließ sich nicht anlegen." + onlyBranch)
        case .loggedIn:
            break
        }
        let title = LogRedaction.clean(Self.commitMessage(built.item), secrets: secrets)
        let body = LogRedaction.clean(Self.proposalBody(item: built.item, dienst: name, drive: built.drive,
                                                        model: built.record.buildModel, reviewer: reviewer,
                                                        reviewModel: reviewModel, summary: summary, docMissing: docMissing),
                                     secrets: secrets)
        switch gitHub().createPullRequest(slug: slug, head: built.branch, base: built.base, title: title, body: body) {
        case .success(let url): return .opened(url)
        case .failure(let problem): return .notOpened(problem.appMessage + onlyBranch)
        }
    }

    /// The body of the proposal: description, criteria, the review's summary, a missing documentation
    /// (`Doku fehlt: …`, RF-97) – and who built it.
    static func proposalBody(item: WorkItem, dienst: String, drive: DriveKind, model: String?, reviewer: DriveKind,
                             reviewModel: String?, summary: String, docMissing: String? = nil) -> String {
        var parts: [String] = []
        let details = TerminalText.block(item.details).trimmingCharacters(in: .whitespacesAndNewlines)
        if !details.isEmpty { parts.append(details) }
        if !item.criteria.isEmpty {
            parts.append("**Abnahmekriterien**\n\n" + item.criteria.map { "- \(TerminalText.line($0.text))" }.joined(separator: "\n"))
        }
        let reviewWho = reviewer.label + (reviewModel.map { ", Modell \($0)" } ?? "")
        let said = TerminalText.block(summary).trimmingCharacters(in: .whitespacesAndNewlines)
        parts.append("**Prüfung** (\(reviewWho)): bestanden" + (said.isEmpty ? "" : "\n\n\(said)"))
        if let docMissing { parts.append(docMissingText(TerminalText.line(docMissing))) }
        let buildWho = drive.label + (model.map { ", Modell \($0)" } ?? "")
        parts.append("Gebaut vom Relaybox-Dienst „\(dienst)“ mit \(buildWho) (\(item.tag)). Übernehmen entscheidet ein Mensch.")
        return parts.joined(separator: "\n\n") + "\n"
    }

    /// `gh` of this server through the dienst's programs (prompts off, no colours); the injected one in tests.
    func gitHub() -> GitHubCLI {
        if let gitHubCLI { return gitHubCLI }
        guard let gh = programs.find("gh") else {
            return GitHubCLI(isInstalled: false) { _ in GitSync.ShellResult(exitCode: 127, stdout: "", stderr: "gh nicht gefunden") }
        }
        var env = programs.environment
        env["GH_PROMPT_DISABLED"] = "1"
        env["NO_COLOR"] = "1"
        env["GIT_TERMINAL_PROMPT"] = "0"
        let environment = env
        return GitHubCLI { args, input in
            Shell.run(executable: gh, arguments: args, timeout: 120, environment: environment,
                      stdin: input.map { .data($0) } ?? .closed)
        }
    }

    // MARK: Catching up what the pool didn't take

    /// Writes the notes that runs of this dienst couldn't write into the pool (moved away, not readable), in their
    /// order and with their time, and removes run files that are still owed. Gives the number of notes written.
    @discardableResult
    public func catchUp() -> Int {
        guard pool.writeProblem() == nil else { return 0 }
        var count = 0
        for journal in DienstRunJournal.all(data: data) where journal.entry.dienst == name {
            let entry = journal.entry
            guard entry.notizen.contains(where: { !$0.geschrieben }) || entry.laufDateiOffen == true else { continue }
            var stuck = false
            for (index, owed) in entry.notizen.enumerated() where !owed.geschrieben {
                let note = ItemNote(date: owed.am, machine: name, text: owed.text)
                do {
                    _ = try pool.update(id: entry.vorhaben, project: entry.projekt) { $0.notes.append(note) }
                } catch {
                    stuck = true
                    break
                }
                journal.update { $0.notizen[index].geschrieben = true }
                count += 1
            }
            if stuck { continue }
            if journal.entry.laufDateiOffen == true {
                guard (try? pool.removeDienstRun(itemID: entry.vorhaben, dienst: name, project: entry.projekt)) != nil else { continue }
                journal.update { $0.laufDateiOffen = nil }
            }
            if isShared(entry.projekt) { carry(entry.projekt) }
        }
        return count
    }

    // MARK: Helpers

    /// `git add -A` without the backlog mirror (as `GitSync.stageAllExceptBacklog`, through the dienst's runner).
    func stageAll(in folder: URL) -> GitSync.ShellResult {
        let add = git(["add", "-A", "--", "."], in: folder)
        guard add.ok else { return add }
        if git(["ls-files", "--error-unmatch", "--", GitSync.backlogMirror], in: folder).ok {
            _ = git(["reset", "-q", "--", GitSync.backlogMirror], in: folder)
        }
        return add
    }

    /// Runs git through the dienst's programs; without git the result says so (exit code 127).
    func git(_ arguments: [String], in folder: URL, timeout: TimeInterval = 60) -> GitSync.ShellResult {
        programs.run("git", arguments, cwd: folder.path, timeout: timeout)
            ?? GitSync.ShellResult(exitCode: 127, stdout: "", stderr: GitSync.gitMissingMessage)
    }

    /// `<Satz> (<Grund von git>).`
    func gitProblem(_ sentence: String, _ result: GitSync.ShellResult) -> DienstRunProblem {
        DienstRunProblem("\(sentence) (\(reasonText(result))).")
    }

    /// git's reason in one line, at most 160 characters.
    func reasonText(_ result: GitSync.ShellResult) -> String {
        var reason = result.timedOut ? "keine Antwort in der Zeitgrenze"
            : TerminalText.line(GitSync.errorReason(result.stderr, exitCode: result.exitCode))
        if reason.count > 160 { reason = String(reason.prefix(159)) + "…" }
        return reason
    }

    /// Writes the run file; the daemon is told (and writes `status.json`) only at a change of phase or item – or when
    /// the watcher renews the sign of life (`signOfLife`).
    func writeRecord(_ record: DienstRunRecord, project: String, signOfLife: Bool = false) {
        // one writer at a time: the watcher never puts back an older phase or a file that was just removed
        recordLock.lock()
        defer { recordLock.unlock() }
        stateLock.lock()
        let before = currentRecord
        currentRecord = (project, record)
        let changed = before?.project != project || before?.record.itemID != record.itemID
            || before?.record.phaseValue != record.phaseValue
        if changed || signOfLife { lastSignOfLife = clock() }
        stateLock.unlock()
        if changed || signOfLife {
            phaseChanged(DienstStatus.Running(project: project, item: record.itemID, phase: record.phaseValue ?? ""))
        }
        do {
            try pool.writeDienstRun(record, project: project)
            if isShared(project) { carry(project) }
        } catch {
            // the run goes on; the pool shows the phase again at the next change
        }
    }

    /// Appends `text` (blackened by `LogRedaction`) to the item; kept in the journal as owed when the pool can't be
    /// written – and so is every later note of the run, so they reach the item in their order (`catchUp`).
    /// The first 12 hex digits of `commit` for `ab:` at a session note – nil for anything else.
    static func shortCommit(_ commit: String) -> String? {
        let short = String(commit.prefix(12))
        return ItemNote.isStartCommit(short) ? short : nil
    }

    /// The session note of the claim was written before anything was cloned: now that the base is known, it gets the
    /// state the build starts from (`ab:`, RF-89) – only this dienst's newest session note, only when it has none yet
    /// (a run taken up again after a restart keeps its value). Not writable: it stays without (the file list of the
    /// documentation then says „nicht sicher zuordenbar“), the run goes on.
    func markStart(claim: DienstQueue.Claim, commit: String) {
        guard let short = Self.shortCommit(commit) else { return }
        func session(in item: WorkItem) -> Int? {
            guard let index = item.notes.lastIndex(where: { note in
                guard note.machine == name, case .sessionStarted(let drive?) = note.kind else { return false }
                return drive == claim.drive
            }), item.notes[index].startCommit == nil else { return nil }
            return index
        }
        // read first: nothing is written when the note already has its value
        guard let current = pool.loadItem(id: claim.item.id, project: claim.project), session(in: current) != nil else { return }
        var changed = false
        _ = try? pool.update(id: claim.item.id, project: claim.project) { item in
            guard let index = session(in: item) else { return }
            let note = item.notes[index]
            item.notes[index].text = ItemNote.sessionNoteText(drive: claim.drive, text: note.restWithoutSuffix,
                                                              model: note.model.flatMap(ModelName.init), startCommit: short)
            changed = true
        }
        if changed, isShared(claim.project) { carry(claim.project) }
    }

    func note(_ text: String, claim: DienstQueue.Claim, journal: DienstRunJournal?) {
        let date = clock()
        let clean = LogRedaction.clean(text, secrets: secrets)
        let owedBefore = journal?.entry.notizen.contains { !$0.geschrieben } ?? false
        var written = false
        if !owedBefore {
            let note = ItemNote(date: date, machine: name, text: clean)
            written = (try? pool.update(id: claim.item.id, project: claim.project) { $0.notes.append(note) }) != nil
            if written, isShared(claim.project) { carry(claim.project) }
        }
        journal?.update { $0.notizen.append(DienstRunJournal.Note(text: clean, am: date, geschrieben: written)) }
    }

    /// Takes the run file out of the pool; when that doesn't work (moved away, not readable) the journal keeps it owed.
    func removeRunFile(claim: DienstQueue.Claim, journal: DienstRunJournal?) {
        recordLock.lock()
        defer { recordLock.unlock() }
        stateLock.lock()
        currentRecord = nil
        stateLock.unlock()
        let owedNotes = journal?.entry.notizen.contains { !$0.geschrieben } ?? false
        let removed = !owedNotes && (try? pool.removeDienstRun(itemID: claim.item.id, dienst: name, project: claim.project)) != nil
        journal?.update { $0.laufDateiOffen = removed ? nil : true }
        if removed, isShared(claim.project) { carry(claim.project) }
        phaseChanged(nil)
    }

    /// Ends the run: `[dienst:fehler:<Dienst>] <sentence>` into the item, the run file out of the pool.
    /// A run that was stopped from outside (`Shell.cancel(group:)`) gets `[dienst:abgebrochen:<Dienst>] …` instead.
    func fail(_ sentence: String, claim: DienstQueue.Claim, journal: DienstRunJournal?,
                      cancelled: Bool = false) -> Outcome {
        if cancelled, stopReason == .terminating { return interrupt(claim: claim, journal: journal) }
        let marker = cancelled ? cancelledMarker() : DienstMarker.failed(dienst: name, sentence: sentence)
        let sentence = LogRedaction.clean(cancelled ? Self.markerRest(marker) : sentence, secrets: secrets)
        journal?.finishStep(sentence, at: clock())
        journal?.update { entry in
            entry.ergebnis = cancelled ? "abgebrochen" : "fehler"
            entry.fehler = sentence
        }
        note(marker, claim: claim, journal: journal)
        removeRunFile(claim: claim, journal: journal)
        return .failed(sentence)
    }

    /// The text of a note after its marker.
    static func markerRest(_ marker: String) -> String {
        guard marker.hasPrefix("["), let end = marker.firstIndex(of: "]") else { return marker }
        return marker[marker.index(after: end)...].trimmingCharacters(in: .whitespaces)
    }

    /// `[dienst:abgebrochen:<Dienst>] Bauen abgebrochen. Der Zwischenstand ist gesichert (<wo>).` – where it lies as
    /// the last `secureIntermediate` said.
    func cancelledMarker() -> String {
        stateLock.lock()
        let kept = lastKept
        stateLock.unlock()
        switch kept {
        case .parked(let ref):
            return DienstMarker.text(.abgebrochen, dienst: name,
                                     "Bauen abgebrochen. Der Zwischenstand ist gesichert (auf dem Server unter \(ref)).")
        case .localBranch(let branch):
            return DienstMarker.text(.abgebrochen, dienst: name,
                                     "Bauen abgebrochen. Der Zwischenstand ist gesichert (nur auf „\(name)“ im lokalen Zweig \(branch)).")
        case .notSaved:
            return DienstMarker.text(.abgebrochen, dienst: name,
                                     "Bauen abgebrochen. Der Zwischenstand ließ sich nicht sichern; er liegt im Arbeitsordner auf „\(name)“.")
        case nil:
            return DienstMarker.cancelled(dienst: name)
        }
    }

    /// The dienst is being ended: the run file goes back to `wartet` with one attempt more (none when nothing had been
    /// done yet: `counted` false) – the next start takes it up again (`resume`). Nothing is written to the item.
    func interrupt(claim: DienstQueue.Claim, journal: DienstRunJournal?, counted: Bool = true) -> Outcome {
        stateLock.lock()
        var record = currentRecord?.record ?? claim.record
        stateLock.unlock()
        record.phaseValue = DienstRunRecord.Phase.wartet.rawValue
        if counted { record.attempt += 1 }
        record.heartbeat = clock()
        writeRecord(record, project: claim.project)
        journal?.finishStep("unterbrochen", at: clock())
        journal?.update { entry in
            entry.ergebnis = "unterbrochen"
            entry.phase = DienstRunRecord.Phase.wartet.rawValue
            entry.versuch = record.attempt
        }
        phaseChanged(nil)
        return .interrupted("Der Dienst wurde beendet; \(claim.item.tag) wird beim nächsten Start noch einmal gebaut.")
    }
}
